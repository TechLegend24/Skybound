#!/usr/bin/env python3
"""Turns Resources/Shaders.metal into Vulkan shaders, so that both versions of the game are drawn by the same source.

    python3 PC/shaders.py Resources/Shaders.metal out-folder      needs glslangValidator and spirv-opt

It reads the part of Metal's language that the game uses, and stops with an error at anything else, rather than guess.
Each shader becomes one .spv file, and shaders.json says which Metal slot each of its buffers and pictures came from.

Where things go in descriptor set 0: vertex buffers at their own index, fragment buffers from 8, vertex pictures from 16,
fragment pictures from 24. Compute shaders use the vertex places. Samplers are set 1, or 2 for a fragment shader, in the order listed in shaders.json.
"""
import json, os, re, subprocess, sys
from concurrent.futures import ThreadPoolExecutor

SKIP = {"terrainAllVS", "terrainAllFS"}  # draw all land in one call, through pointers and picture handles. The renderer has another way where these are missing
TYPES = {"float": "float", "float2": "vec2", "float3": "vec3", "float4": "vec4", "int": "int", "int2": "ivec2", "uint": "uint", "uint2": "uvec2", "uint3": "uvec3",
         "bool": "bool", "uchar": "uint8_t", "packed_float2": "vec2", "packed_float3": "vec3", "float2x2": "mat2", "float3x3": "mat3", "float4x4": "mat4", "void": "void"}
PICTURES = {"texture2d": ("texture2D", "sampler2D", "vec2", "ivec2"), "texture3d": ("texture3D", "sampler3D", "vec3", "ivec3"), "depth2d": ("texture2D", "sampler2D", "vec2", "ivec2")}
CALLS = {"atan2": "atan", "unpack_snorm4x8_to_float": "unpackSnorm4x8", "dfdx": "dFdx", "dfdy": "dFdy", "fmod": "m_fmod", "pow": "m_pow", "clamp": "m_clamp"}
RESERVED = set("in out inout flat smooth sample patch half fixed input output common active filter buffer shared texture sampler resource precise union partition "
               "packed uniform varying attribute centroid noperspective layout superp goto inline volatile public static extern external interface long short double unsigned asm class template this using namespace cast image1D subroutine length".split())
# Written in a dialect of their own, so given by hand. The text they stand for is checked, so a change in the Metal file is not missed.
BY_HAND = {"sound": ("uint3 b = as_type<uint3>(c); c = select(c, float3(1e4), b == 0x7f800000u); c = clamp(select(c, float3(0), (b & 0x7f800000u) == 0x7f800000u && b != 0x7f800000u), 0.0, 1e4); float m = max(c.r, max(c.g, c.b)); return m > most ? c * (most / m) : c;", """
vec3 sound(vec3 c, float most) {
    uvec3 b = floatBitsToUint(c); c = mix(c, vec3(1e4), equal(b, uvec3(0x7f800000u)));
    bvec3 broken = equal(b & 0x7f800000u, uvec3(0x7f800000u)), endless = equal(b, uvec3(0x7f800000u));
    c = clamp(mix(c, vec3(0), bvec3(broken.x && !endless.x, broken.y && !endless.y, broken.z && !endless.z)), 0.0, 1e4);
    float m = max(c.r, max(c.g, c.b)); return m > most ? c * (most / m) : c;
}""")}
GROUPS = {"noiseCS": (4, 4, 4), "seaCS": (8, 8, 1), "treeCS": (1, 1, 1)} # how many threads work together
MACROS = {
    "aoFS AT": ("({ int2 k = clamp(q + (o), int2(0), top); float d_ = f.size.z / max(depth.read(uint2(k)), 1e-7); float3(((float2(k) + 0.5) / f.size.xy * 2 - 1) * lens * d_, d_); })", "q, top, lens, depth",
                "float3 AT_ao(int2 q, int2 top, float2 lens, depth2d<float> depth, int2 o) { int2 k = clamp(q + o, int2(0), top); float d_ = f.size.z / max(depth.read(uint2(k)), 1e-7); return float3(((float2(k) + 0.5) / f.size.xy * 2 - 1) * lens * d_, d_); }"),
    "mirrorFS AT": ("({ int2 k_ = clamp(int2(q) + (o), int2(0), top); float2 m_ = (float2(k_) + 0.5) / f.size.xy * float2(2, -2) + float2(-1, 1); (f.camDir.xyz + f.camRight.xyz * m_.x + f.camUp.xyz * m_.y) * f.size.z / max(depth.read(uint2(k_)), 1e-7); })", "q, top, depth",
                    "float3 AT_mirror(uint2 q, int2 top, depth2d<float> depth, int2 o) { int2 k_ = clamp(int2(q) + o, int2(0), top); float2 m_ = (float2(k_) + 0.5) / f.size.xy * float2(2, -2) + float2(-1, 1); return (f.camDir.xyz + f.camRight.xyz * m_.x + f.camUp.xyz * m_.y) * f.size.z / max(depth.read(uint2(k_)), 1e-7); }"),
    "mirrorFS SEE": ("({ float4 c_ = f.viewProj * float4(rel + r * (t), 1); float2 u_ = c_.xy / c_.w * float2(0.5, -0.5) + 0.5; float3(u_, c_.w); })", "rel, r",
                     "float3 SEE_mirror(float3 rel, float3 r, float t) { float4 c_ = f.viewProj * float4(rel + r * t, 1); float2 u_ = c_.xy / c_.w * float2(0.5, -0.5) + 0.5; return float3(u_, c_.w); }"),
}
HEAD = """#version 460
#extension GL_EXT_scalar_block_layout : require
#extension GL_EXT_samplerless_texture_functions : require
#extension GL_EXT_shader_explicit_arithmetic_types_int8 : require
#extension GL_EXT_shader_8bit_storage : require
float saturate(float x) { return clamp(x, 0.0, 1.0); } vec2 saturate(vec2 x) { return clamp(x, 0.0, 1.0); } vec3 saturate(vec3 x) { return clamp(x, 0.0, 1.0); }
float length_squared(vec2 v) { return dot(v, v); } float length_squared(vec3 v) { return dot(v, v); }
float m_fmod(float a, float b) { return a - b * trunc(a / b); }
float m_pow(float a, float b) { return pow(a, b); } vec3 m_pow(vec3 a, float b) { return pow(a, vec3(b)); }
float m_clamp(float x, float a, float b) { return clamp(x, a, b); } int m_clamp(int x, int a, int b) { return clamp(x, a, b); } ivec2 m_clamp(ivec2 x, ivec2 a, ivec2 b) { return clamp(x, a, b); }
vec2 m_clamp(vec2 x, float a, float b) { return clamp(x, a, b); } vec2 m_clamp(vec2 x, float a, vec2 b) { return clamp(x, vec2(a), b); }
vec3 m_clamp(vec3 x, float a, float b) { return clamp(x, a, b); } vec3 m_clamp(vec3 x, vec3 a, vec3 b) { return clamp(x, a, b); }
bvec2 v_lt(vec2 a, float b) { return lessThan(a, vec2(b)); } bvec3 v_lt(vec3 a, vec3 b) { return lessThan(a, b); }
bvec2 v_gt(vec2 a, float b) { return greaterThan(a, vec2(b)); } bvec3 v_gt(vec3 a, vec3 b) { return greaterThan(a, b); } bvec3 v_ne(vec3 a, float b) { return notEqual(a, vec3(b)); }
"""

def fail(why): sys.exit("shaders.py: " + why)

# ---- reading ----------------------------------------------------------------
TOKEN = re.compile(r"\s*(\[\[\w+(?:\(\d+\))?\]\]|0x[0-9a-fA-F]+u?|(?:\d+\.\d*|\.\d+|\d+)(?:[eE][-+]?\d+)?[uf]?|[A-Za-z_]\w*|<<=|>>=|<<|>>|<=|>=|==|!=|&&|\|\||\+\+|--|[-+*/%&|^]=|::|[-+*/%<>=!&|^~?:;,.(){}\[\]])")
def tokens(s):
    out, i, s = [], 0, s.rstrip()
    while i < len(s):
        m = TOKEN.match(s, i)
        if not m: fail("cannot read: " + s[i:i + 60])
        out.append(m[1]); i = m.end()
    return out

LEVELS = [["||"], ["&&"], ["|"], ["^"], ["&"], ["==", "!="], ["<", ">", "<=", ">="], ["<<", ">>"], ["+", "-"], ["*", "/", "%"]]
ASSIGN = {"=", "+=", "-=", "*=", "/=", "%=", "&=", "|=", "^=", "<<=", ">>="}

class Function:
    def __init__(self, kind, ret, name, params, body): self.kind, self.ret, self.name, self.params, self.body = kind, ret, name, params, body

class Reader:
    def __init__(self, toks, structs): self.t, self.i, self.structs = toks, 0, structs
    def peek(self, k=0): return self.t[self.i + k] if self.i + k < len(self.t) else ""
    def next(self): self.i += 1; return self.t[self.i - 1]
    def take(self, x):
        if self.peek() != x: fail(f"expected {x} but found {' '.join(self.t[max(0, self.i - 12):self.i + 6])}")
        self.i += 1
    def maybe(self, x):
        if self.peek() == x: self.i += 1; return True
        return False
    def known(self, x): return x in TYPES or x in self.structs or x in PICTURES

    def kind(self):
        """A type as it is written before a name: what it is, and whether it points at a buffer, refers to one or may be written to."""
        words = set()
        while self.peek() in ("const", "constant", "device", "thread", "static", "constexpr"): words.add(self.next())
        name = self.next()
        if not self.known(name): fail("unknown type " + name)
        access = ""
        if name in PICTURES:
            self.take("<"); self.take("float")
            if self.maybe(","): self.take("access"); self.take("::"); access = self.next()
            self.take(">")
        mark = self.next() if self.peek() in ("*", "&") else ""
        return {"name": name, "words": words, "mark": mark, "access": access}

    def params(self):
        out = []; self.take("(")
        while not self.maybe(")"):
            k = self.kind(); k["id"] = self.next(); k["slot"] = self.next() if self.peek().startswith("[[") else ""; out.append(k); self.maybe(",")
        return out

    # expressions become nested tuples
    def expr(self):
        left = self.choice()
        if self.peek() in ASSIGN: op = self.next(); return ("set", op, left, self.expr())
        return left
    def choice(self):
        c = self.level(0)
        if self.maybe("?"): a = self.expr(); self.take(":"); return ("if", c, a, self.choice())
        return c
    def level(self, n):
        if n == len(LEVELS): return self.unary()
        left = self.level(n + 1)
        while self.peek() in LEVELS[n]: op = self.next(); left = ("op", op, left, self.level(n + 1))
        return left
    def unary(self):
        if self.peek() in ("-", "!", "+", "~", "++", "--"): op = self.next(); return ("pre", op, self.unary())
        return self.postfix()
    def args(self, end):
        out = []
        while not self.maybe(end): out.append(self.expr()); self.maybe(",")
        return out
    def postfix(self):
        t = self.next()
        if t == "(": e = ("group", self.expr()); self.take(")")
        elif t == "{": e = ("list", self.args("}"))
        elif re.match(r"[\d.]", t): e = ("num", t)
        elif re.match(r"[A-Za-z_]", t): e = ("call", t, self.args(")")) if self.maybe("(") else ("id", t)
        else: fail("unexpected " + " ".join(self.t[max(0, self.i - 12):self.i + 6]))
        while True:
            if self.maybe("."):
                n = self.next(); e = ("method", e, n, self.args(")")) if self.maybe("(") else ("dot", e, n)
            elif self.maybe("["): e = ("at", e, self.expr()); self.take("]")
            elif self.peek() in ("++", "--"): e = ("post", self.next(), e)
            else: return e

    def block(self):
        out = []; self.take("{")
        while not self.maybe("}"): out.append(self.statement())
        return ("block", out)
    def declares(self):
        if self.peek() in ("const", "constant", "device", "thread", "constexpr"): return True
        return self.known(self.peek()) and re.match(r"[A-Za-z_]|[*&]", self.peek(1)) is not None
    def declaration(self):
        if self.peek() == "constexpr": # a sampler of its own
            self.take("constexpr"); self.take("sampler"); name = self.next(); self.take("("); how, deep = [], 1
            while deep: t = self.next(); deep += (t == "(") - (t == ")"); how.append(t)
            self.take(";"); return ("sampler", name, "".join(how[:-1]))
        k, out = self.kind(), []
        while True:
            name, n = self.next(), None
            if self.maybe("["): n = self.expr(); self.take("]")
            out.append((name, n, self.expr() if self.maybe("=") else None))
            if not self.maybe(","): break
        self.take(";"); return ("let", k, out)
    def statement(self):
        t = self.peek()
        if t == "{": return self.block()
        if t == ";": self.next(); return ("block", [])
        if t == "if":
            self.next(); self.take("("); c = self.expr(); self.take(")"); a = self.statement(); return ("when", c, a, self.statement() if self.maybe("else") else None)
        if t == "for":
            self.next(); self.take("("); start = self.declaration(); c = self.expr(); self.take(";"); step = self.expr(); self.take(")"); return ("for", start, c, step, self.statement())
        if t in ("break", "continue"): self.next(); self.take(";"); return ("word", t)
        if t == "return":
            self.next(); e = None if self.peek() == ";" else self.expr(); self.take(";"); return ("return", e)
        if self.declares(): return self.declaration()
        e = self.expr(); self.take(";"); return ("do", e)

def read(source):
    source = re.sub(r"//[^\n]*|/\*.*?\*/", "", source, flags=re.S)
    macros, lines, seen = {}, [], ""
    for l in source.split("\n"):
        f = re.match(r"(?:fragment|vertex|kernel)\s+\w+\s+(\w+)", l); seen = f[1] if f else seen
        d = re.match(r"\s*#define (\w+)\(\w+\) (.*)", l)
        if d:
            key = f"{seen} {d[1]}"
            if key not in MACROS or MACROS[key][0] != d[2].strip(): fail(f"the macro {key} has changed: put it right in MACROS too")
            macros[(seen, d[1])] = key; continue
        if not l.lstrip().startswith("#") and not l.startswith("using"): lines.append(l)
    text = "\n".join(lines) + "\n" + "\n".join("static " + m[2] for m in MACROS.values())
    r, structs, funcs, consts, samplers, flags = Reader(tokens(text), {}), {}, {}, [], {}, {}
    r.structs = structs
    while r.i < len(r.t):
        t = r.peek()
        if t == "struct":
            r.next(); name = r.next(); r.take("{"); fields = []
            while not r.maybe("}"):
                k = r.kind()
                while True:
                    n = r.next(); mark = r.next() if r.peek().startswith("[[") else ""; fields.append((k, n, mark))
                    if not r.maybe(","): break
                r.take(";")
            r.take(";"); structs[name] = fields
        elif t == "constexpr": d = r.declaration(); samplers[d[1]] = d[2]
        elif t == "constant":
            k = r.kind(); first = r.next()
            if r.peek().startswith("[["): flags[first] = (k["name"], int(re.search(r"\d+", r.next())[0])); r.take(";"); continue
            r.i -= 1; out = []
            while True:
                n = r.next(); r.take("="); out.append((n, None, r.expr()))
                if not r.maybe(","): break
            r.take(";"); consts.append(("let", {**k, "words": {"const"}}, out))
        else:
            kind = r.next() if t in ("vertex", "fragment", "kernel") else "static"
            ret = r.kind()["name"]; name = r.next(); params = r.params()
            if name in BY_HAND:
                start = r.i; r.block()
                if r.t[start + 1:r.i - 1] != tokens(BY_HAND[name][0].replace("as_type<uint3>", "as_type < uint3 >")): fail(f"{name} has changed: put it right in BY_HAND too")
                funcs[name] = Function("hand", ret, name, params, None)
            else: funcs[name] = Function(kind, ret, name, params, r.block())
    return structs, funcs, consts, samplers, flags, macros

# ---- writing ----------------------------------------------------------------
def safe(n): return n + "_r" if n in RESERVED else n

def sampling(how):
    """Metal's words for how a picture is looked at, as plain facts."""
    x = dict(p.split("::", 1) if "::" in p else re.match(r"(\w+)\((\d+)\)", p).groups() for p in how.split(","))
    known = {"filter", "mip_filter", "address", "s_address", "t_address", "compare_func", "max_anisotropy"}
    if set(x) - known or x["filter"] != "linear" or x.get("compare_func", "less_equal") != "less_equal" or x.get("mip_filter", "linear") != "linear": fail("unknown sampler " + how)
    for k in ("address", "s_address", "t_address"):
        if x.get(k, "repeat") not in ("repeat", "clamp_to_edge"): fail("unknown sampler " + how)
    return {"repeatX": x.get("s_address", x.get("address")) == "repeat", "repeatY": x.get("t_address", x.get("address")) == "repeat", "smoothSizes": "mip_filter" in x, "compares": "compare_func" in x, "steep": int(x.get("max_anisotropy", 1))}

class Writer:
    """Writes one entry point with everything it calls."""
    def __init__(self, unit, entry):
        self.structs, self.funcs, self.consts, self.samplers, self.flags, self.macros = unit; self.entry = self.funcs[entry]
        self.used, self.needs, self.order, self.types = [], set(), [], set()
        self.texts = {}; self.local = {}
        self.buffers = {p["id"]: p for p in self.entry.params if self.is_buffer(p)}
    @staticmethod
    def is_buffer(p): return p["mark"] in ("*", "&") and ("constant" in p["words"] or "device" in p["words"])

    def call(self, name):
        if name not in self.funcs: return
        f = self.funcs[name]
        if name not in self.texts:
            self.texts[name] = None
            self.texts[name] = BY_HAND[name][1] if f.kind == "hand" else self.function(f)
            self.order.append(name)
        elif self.texts[name] is None: fail("a function calls itself: " + name)
    def sampler(self, name):
        how = self.local.get(name) or self.samplers.get(name) or fail("unknown sampler " + name)
        if how not in self.used: self.used.append(how)
        return how
    def type(self, n):
        if n in self.structs: self.types.add(n); return n
        return TYPES[n]

    def function(self, f):
        self.scope, self.local, self.now = {p["id"]: p for p in f.params}, {}, f
        return f"{self.type(f.ret)} {safe(f.name)}(" + ", ".join(self.param(p) for p in f.params if not self.is_buffer(p) and p["access"] != "write") + ") " + self.stmt(f.body)
    def param(self, p):
        if p["name"] in PICTURES:
            return f"{PICTURES[p['name']][0]} {safe(p['id'])}"
        return ("inout " if p["mark"] == "&" and "const" not in p["words"] else "") + f"{self.type(p['name'])} {safe(p['id'])}"

    def typeof(self, e):
        """The type of a plain name or a field of one, as that is all that needs to be known. Parts of vectors give nothing."""
        if e[0] == "id":
            k = self.scope.get(e[1]); return k["name"] if k and not k.get("many") else None
        if e[0] == "dot":
            s = self.typeof(e[1])
            for k, n, _ in self.structs.get(s, []):
                if n == e[2]: return k["name"]
        return None
    def truth(self, e):
        inner = e
        while inner[0] == "group": inner = inner[1]
        if inner[0] == "op" and inner[1] in ("<", ">", "<=", ">=", "==", "!=", "&&", "||") or inner[0] == "pre" and inner[1] == "!": return self.e(e)
        return f"bool({self.e(e)})"
    def cast(self, kind, e):
        if e[0] == "list":
            if kind in self.structs: return f"{self.type(kind)}(" + ", ".join(self.cast(k["name"], x) for (k, _, _), x in zip(self.structs[kind], e[1])) + ")"
            fail("a list for a " + kind)
        return self.e(e) if kind in self.structs or e[0] == "call" and e[1] == kind else f"{self.type(kind)}({self.e(e)})"

    def e(self, e):
        k = e[0]
        if k == "num": return e[1].rstrip("f") if not e[1].startswith("0x") else e[1]
        if k == "id":
            if e[1] in self.flags and e[1] not in self.scope: self.needs.add(e[1])
            return safe(e[1])
        if k == "group": return f"({self.e(e[1])})"
        if k == "if": return f"({self.truth(e[1])} ? {self.e(e[2])} : {self.e(e[3])})"
        if k == "op":
            if e[1] in ("&&", "||"): return f"({self.truth(e[2])} {e[1]} {self.truth(e[3])})"
            return f"({self.e(e[2])} {e[1]} {self.e(e[3])})"
        if k == "pre": return f"(!{self.truth(e[2])})" if e[1] == "!" else f"({e[1]}{self.e(e[2])})"
        if k == "post": return f"{self.e(e[2])}{e[1]}"
        if k == "at": return f"{self.e(e[1])}[{self.e(e[2])}]"
        if k == "dot": return f"{self.e(e[1])}.{safe(e[2])}"
        if k == "set":
            t = self.typeof(e[2]) if e[1] == "=" else None
            return f"{self.e(e[2])} {e[1]} " + (self.cast(t, e[3]) if t else self.e(e[3]))
        if k == "call": return self.calls(e[1], e[2])
        if k == "method": return self.picture(e[1], e[2], e[3])
        fail("cannot write " + str(k))
    def calls(self, name, args):
        if name in ("any", "all") and len(args) == 1 and args[0][0] == "op":
            n = {"<": "v_lt", ">": "v_gt", "!=": "v_ne"}.get(args[0][1]) or fail("comparison of vectors with " + args[0][1])
            return f"{name}({n}({self.e(args[0][2])}, {self.e(args[0][3])}))"
        macro = self.macros.get((self.now.name, name))
        if macro:
            f = name + "_" + self.now.name[:-2]; args = [("id", x.strip()) for x in MACROS[macro][1].split(",")] + args; name = f
        if name in TYPES: return f"{TYPES[name]}(" + ", ".join(map(self.e, args)) + ")"
        f = self.funcs.get(name)
        if f:
            keep = (self.scope, self.local, self.now); self.call(name); self.scope, self.local, self.now = keep
            if len(args) != len(f.params): fail(f"{name} called with {len(args)} things")
            given = []
            for p, a in zip(f.params, args):
                if self.is_buffer(p): # buffers are seen by every function, so they are not handed on, and must go by one name throughout
                    if a != ("id", p["id"]) or p["id"] not in self.buffers or self.buffers[p["id"]]["name"] != p["name"]: fail(f"{self.now.name} hands {name} a buffer under another name: {p['id']}")
                else: given.append(self.e(a) if p["name"] in PICTURES or p["mark"] else self.cast(p["name"], a))
            return f"{safe(name)}(" + ", ".join(given) + ")"
        return f"{CALLS.get(name, name)}(" + ", ".join(map(self.e, args)) + ")"
    def picture(self, what, name, args):
        p = self.scope.get(what[1]) if what[0] == "id" else None
        if not p or p["name"] not in PICTURES: fail("not a picture: " + str(what))
        t, x, (_, both, place, whole) = p["id"], safe(p["id"]), PICTURES[p["name"]]
        if name in ("get_width", "get_height"): return f"{'imageSize' if p['access'] == 'write' else 'textureSize'}({x}{'' if p['access'] == 'write' else ', 0'}).{'x' if name == 'get_width' else 'y'}"
        if name == "read": return f"texelFetch({x}, {whole}({self.e(args[0])}), 0)" + (".x" if p["name"] == "depth2d" else "")
        if name == "write": return f"imageStore({x}, {whole}({self.e(args[1])}), {self.e(args[0])})"
        if args[0][0] != "id": fail("a sampler without a name")
        s = f"S{self.used.index(self.sampler(args[0][1]))}"; at = f"{place}({self.e(args[1])})"
        if name == "sample_compare": return f"textureLod(sampler2DShadow({x}, {s}), vec3({self.e(args[1])}, {self.e(args[2])}), 0.0)"
        if name == "calculate_unclamped_lod": return f"textureQueryLod({both}({x}, {s}), {at}).y"
        if name != "sample": fail("unknown use of a picture: " + name)
        if len(args) == 2: return f"texture({both}({x}, {s}), {at})"
        how, more = args[2][1], ", ".join(map(self.e, args[2][2]))
        return {"level": "textureLod", "bias": "texture", "gradient2d": "textureGrad"}[how] + f"({both}({x}, {s}), {at}, {'float(' + more + ')' if how != 'gradient2d' else more})"

    def let(self, s):
        k, out = s[1], []
        for name, n, value in s[2]:
            word = "const " if "const" in k["words"] and k["mark"] != "&" else ""; t = self.type(k["name"])
            if n is not None:
                text = f"{word}{t} {safe(name)}[{self.e(n)}] = {t}[{self.e(n)}](" + ", ".join(self.cast(k["name"], x) for x in value[1]) + ")"
            else: text = f"{word}{t} {safe(name)}" + (" = " + self.cast(k["name"], value) if value else "")
            self.scope = {**self.scope, name: {"name": k["name"], "id": name, "many": n is not None}}; out.append(text + ";")
        return " ".join(out)
    def stmt(self, s):
        k = s[0]
        if k == "block":
            keep = self.scope; out = "{ " + "\n    ".join(map(self.stmt, s[1])) + " }"; self.scope = keep; return out
        if k == "let": return self.let(s)
        if k == "sampler": self.local = {**self.local, s[1]: s[2]}; return ""
        if k == "when": return f"if ({self.truth(s[1])}) {self.stmt(s[2])}" + (f" else {self.stmt(s[3])}" if s[3] else "")
        if k == "for":
            keep = self.scope; out = f"for ({self.let(s[1])} {self.truth(s[2])}; {self.e(s[3])}) {self.stmt(s[4])}"; self.scope = keep; return out
        if k == "word": return s[1] + ";"
        if k == "return": return "return;" if s[1] is None else f"return {self.cast(self.now.ret, s[1])};"
        if s[1] == ("call", "discard_fragment", []): return "discard;"
        return self.e(s[1]) + ";"

    def write(self):
        f = self.entry; self.scope, self.local, self.now = {}, {}, f
        body = self.function(f); shade = f.kind == "fragment"; slots, give, head, tail, lines = [], [], [], [], []
        for p in f.params:
            n, m = p["slot"], re.search(r"\((\d+)\)", p["slot"]); i = int(m[1]) if m else 0
            if n.startswith("[[buffer"):
                at = i + (8 if shade else 0); t = self.type(p["name"]); many = p["mark"] == "*"; w = "device" in p["words"] and "const" not in p["words"]
                head.append(f"layout(scalar, set = 0, binding = {at}) {('' if w else 'readonly ') + 'buffer' if many else 'uniform'} B{i} {{ {t} {safe(p['id'])}{'[]' if many else ''}; }};")
                slots.append({"slot": i, "binding": at, "type": "storage" if many else "uniform", "solid": False})
            elif n.startswith("[[texture"):
                at = i + (24 if shade else 16); x = PICTURES[p["name"]][0]
                if p["access"] == "write":
                    head.append(f"layout(set = 0, binding = {at}) writeonly uniform image{x[-2:]} {safe(p['id'])};"); slots.append({"slot": i, "binding": at, "type": "image", "solid": x == "texture3D"})
                else: head.append(f"layout(set = 0, binding = {at}) uniform {x} T_{p['id']};"); give.append(f"T_{p['id']}"); slots.append({"slot": i, "binding": at, "type": "texture", "solid": x == "texture3D"})
            elif n == "[[vertex_id]]": give.append("uint(gl_VertexIndex)")
            elif n == "[[instance_id]]": give.append("uint(gl_InstanceIndex)")
            elif n == "[[thread_position_in_grid]]": give.append({"uint": "gl_GlobalInvocationID.x", "uint2": "gl_GlobalInvocationID.xy", "uint3": "gl_GlobalInvocationID"}[p["name"]])
            elif n == "[[stage_in]]":
                lines.append(f"{self.type(p['name'])} i_;")
                for at, (k, name, mark) in enumerate(self.structs[p["name"]]):
                    if mark == "[[position]]": lines.append(f"i_.{safe(name)} = gl_FragCoord;"); continue
                    flat = "flat " if mark == "[[flat]]" or k["name"] == "uint" else ""; head.append(f"layout(location = {at}) {flat}in {self.type(k['name'])} i_{name};"); lines.append(f"i_.{safe(name)} = i_{name};")
                give.append("i_")
            else: fail(f"{f.name} takes something unknown: {p['id']} {n}")
        call = f"{safe(f.name)}({', '.join(give)})"
        if f.kind == "kernel":
            size = GROUPS.get(f.name) or fail("give a group size for " + f.name)
            x, y, z = size; head.insert(0, f"layout(local_size_x = {x}, local_size_y = {y}, local_size_z = {z}) in;"); lines.append(call + ";")
        elif f.ret in self.structs:
            lines.append(f"{f.ret} o_ = {call};")
            for at, (k, name, mark) in enumerate(self.structs[f.ret]):
                if mark == "[[position]]": lines.append(f"gl_Position = o_.{safe(name)};"); continue
                c = re.search(r"color\((\d+)\)", mark); at = int(c[1]) if c else at
                flat = "flat " if mark == "[[flat]]" or k["name"] == "uint" else ""; head.append(f"layout(location = {at}) {flat}out {self.type(k['name'])} o_{name};"); lines.append(f"o_{name} = o_.{safe(name)};")
        elif shade: head.append("layout(location = 0) out vec4 o_;"); lines.append(f"o_ = {call};")
        else: lines.append(f"gl_Position = {call};")
        done, shapes = set(), []
        def shape(n): # those it is made of come first
            if n in done: return
            done.add(n)
            for k, _, _ in self.structs[n]:
                if k["name"] in self.structs: shape(k["name"])
            shapes.append(f"struct {n} {{ " + " ".join(f"{self.type(k['name'])} {safe(m)};" for k, m, _ in self.structs[n]) + " };")
        self.scope = {}; consts = [self.let(c) for c in self.consts]
        for n in sorted(self.types): shape(n)
        flags = [f"layout(constant_id = {self.flags[n][1]}) const {self.flags[n][0]} {n} = false;" for n in sorted(self.needs)]
        sets = [f"layout(set = {2 if shade else 1}, binding = {i}) uniform sampler{'Shadow' if 'compare_func' in h else ''} S{i};" for i, h in enumerate(self.used)]
        text = HEAD + "\n".join(consts + flags + shapes + sets + head + [self.texts[n] for n in self.order] + [body, "void main() {\n    " + "\n    ".join(lines) + "\n}"]) + "\n"
        return text, {"name": f.name, "stage": {"vertex": "vert", "fragment": "frag", "kernel": "comp"}[f.kind], "slots": slots, "samplers": [sampling(h) for h in self.used], "group": list(GROUPS.get(f.name, ()))}

def main():
    source, out = sys.argv[1], sys.argv[2]; os.makedirs(out, exist_ok=True); unit = read(open(source, encoding="utf-8").read()); all_, jobs = [], []
    for f in unit[1].values():
        if f.kind in ("vertex", "fragment", "kernel") and f.name not in SKIP:
            text, about = Writer(unit, f.name).write(); path = os.path.join(out, f"{f.name}.{about['stage']}"); open(path, "w", encoding="utf-8").write(text); all_.append(about); jobs.append((f.name, about["stage"], path))
    json.dump(all_, open(os.path.join(out, "shaders.json"), "w"), indent=1); print(f"{len(all_)} shaders written")
    if "--no-compile" in sys.argv: return
    def build(j):
        name, stage, path = j; raw, spv = path + ".raw", os.path.join(out, name + ".spv")
        a = subprocess.run(["glslangValidator", "-V", "--target-env", "vulkan1.3", "-S", stage, "-o", raw, path], capture_output=True, text=True)
        if a.returncode: return name, a.stdout
        b = subprocess.run(["spirv-opt", "--target-env=vulkan1.3", "--scalar-block-layout", "-O", raw, "-o", spv], capture_output=True, text=True)
        if b.returncode: return name, b.stderr
        c = subprocess.run(["spirv-val", "--target-env", "vulkan1.3", "--scalar-block-layout", spv], capture_output=True, text=True); os.remove(raw)
        return name, c.stderr if c.returncode else None
    with ThreadPoolExecutor(os.cpu_count()) as pool: results = list(pool.map(build, jobs))
    bad = [(n, w) for n, w in results if w]
    for n, w in bad: print(f"== {n}\n" + "\n".join(w.strip().split("\n")[:8]))
    size = sum(os.path.getsize(os.path.join(out, n + ".spv")) for n, w in results if not w)
    print(f"{len(results) - len(bad)} of {len(results)} compiled, {size // 1024} KB"); sys.exit(1 if bad else 0)
main()
