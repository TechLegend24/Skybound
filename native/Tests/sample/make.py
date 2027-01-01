# Writes a small made-up aircraft in FlightGear's formats, for checking the reader. Run: python3 Tests/sample/make.py
import math, os, struct
here = os.path.join(os.path.dirname(os.path.abspath(__file__)), "tester"); M = os.path.join(here, "Models")
def obj(name, verts, surfs, tex=None, extra="", smooth=False, mat=0, kind=0):
    s = 'OBJECT poly\nname "%s"\ndata 5\nhello\n%s%s' % (name, 'texture "%s"\n' % tex if tex else "", extra)
    s += "numvert %d\n" % len(verts) + "".join("%g %g %g\n" % v for v in verts) + "numsurf %d\n" % len(surfs)
    for f in surfs: s += "SURF 0x%x\nmat %d\nrefs %d\n" % ((0x10 if smooth else 0) | 0x20 | kind, mat, len(f)) + "".join("%d %g %g\n" % t for t in f)
    return s + "kids 0\n"
def box(name, a, b, **k): # AC3D axes: x back, y up, z left
    v = [(x, y, z) for x in (a[0], b[0]) for y in (a[1], b[1]) for z in (a[2], b[2])]
    return obj(name, v, [[(i, u, w) for i, (u, w) in zip(f, ((0, 0), (1, 0), (1, 1), (0, 1)))] for f in ((0, 1, 3, 2), (4, 6, 7, 5), (0, 4, 5, 1), (2, 3, 7, 6), (0, 2, 6, 4), (1, 5, 7, 3))], **k)
def hull(name):
    v, f, N = [], [], 20; rings = [(0, .1), (.6, .5), (2, .62), (4, .6), (8, .12)]
    for x, r in rings: v += [(x, 1.4 + r * math.sin(i / N * 2 * math.pi), r * math.cos(i / N * 2 * math.pi)) for i in range(N)]
    for a in range(len(rings) - 1):
        for i in range(N): j = (i + 1) % N; f.append([(a * N + i, rings[a][0] / 8, i / N), (a * N + j, rings[a][0] / 8, (i + 1) / N), (a * N + N + j, rings[a + 1][0] / 8, (i + 1) / N), (a * N + N + i, rings[a + 1][0] / 8, i / N)])
    return obj(name, v, f, tex="skin.rgb", smooth=True)
mats = 'MATERIAL "white" rgb 0.9 0.9 0.9  amb 0.2 0.2 0.2  emis 0 0 0  spec 0.5 0.5 0.5  shi 64  trans 0\nMATERIAL "red" rgb 0.8 0.1 0.1  amb 0.2 0.2 0.2  emis 0 0 0  spec 0 0 0  shi 0  trans 0\nMATERIAL "glass" rgb 0.2 0.3 0.4  amb 0.2 0.2 0.2  emis 0 0 0  spec 1 1 1  shi 120  trans 0.7\n'
kids = [hull("hull"), box("wing", (2.2, 1.2, -5), (3.5, 1.32, 5)), box("LeftAileron", (3.52, 1.22, 2.5), (3.9, 1.30, 4.9), mat=1), box("RightAileron", (3.52, 1.22, -4.9), (3.9, 1.30, -2.5), mat=1),
        box("tail", (7.2, 1.45, -1.6), (7.8, 1.52, 1.6)), box("Elevator", (7.82, 1.46, -1.6), (8.2, 1.51, 1.6), mat=1), obj("fin", [(6.8, 1.5, 0), (8, 1.5, 0), (8, 3, 0), (7.6, 3, 0), (7.4, 2, 0)], [[(i, 0, 0) for i in range(5)]], mat=1),
        box("canopy", (2.4, 1.9, -.4), (3.8, 2.4, .4), mat=2), box("Blade", (-.12, .4, -.08), (-.06, 2.4, .08)), obj("Disc", [(-.09, 1.4 + math.sin(i * math.pi / 8), math.cos(i * math.pi / 8)) for i in range(16)], [[(i, 0, 0) for i in range(16)]], mat=2),
        box("LegL", (2.6, 0, 1.4), (2.8, 1.25, 1.55)), box("LegR", (2.6, 0, -1.55), (2.8, 1.25, -1.4)), obj("LegHinge", [(2.7, 1.25, -2), (2.7, 1.25, 2)], [[(0, 0, 0), (1, 0, 0)]], kind=2), box("FarAway", (0, 0, -9), (9, 9, 9)), box("Hidden", (0, 0, -9), (9, 9, 9))]
group = 'OBJECT group\nname "moved"\nloc 1 0 0\nrot 1 0 0 0 1 0 0 0 1\nkids 1\n' + box("lamp", (-.1, 2.0, -.1), (.1, 2.2, .1), mat=1)
open(os.path.join(M, "tester.ac"), "w").write("AC3Db\n" + mats + "OBJECT world\nkids %d\n" % (len(kids) + 1) + "".join(kids) + group)
open(os.path.join(M, "pilot.ac"), "w").write("AC3Db\n" + mats + "OBJECT world\nkids 1\n" + box("Pilot", (-.2, 0, -.2), (.2, .6, .2), mat=1))
W, H = 64, 32; px = lambda x, y, c: ((255, 120, 20) if (x // 8 + y // 8) % 2 else (20, 40, 160))[c] # an SGI picture, run-length packed
rows, off, size, at = b"", [], [], 512 + W * 0 + H * 3 * 8
for c in range(3):
    for y in range(H):
        r, x = b"", 0
        while x < W:
            n = 1
            while x + n < W and n < 127 and px(x + n, y, c) == px(x, y, c): n += 1
            r += bytes([n, px(x, y, c)]); x += n
        r += b"\0"; off.append(at + len(rows)); size.append(len(r)); rows += r
open(os.path.join(M, "skin.rgb"), "wb").write(struct.pack(">HBBHHHHII", 474, 1, 1, 3, W, H, 3, 0, 255).ljust(512, b"\0") + b"".join(struct.pack(">I", o) for o in off) + b"".join(struct.pack(">I", s) for s in size) + rows)
A = lambda t, names, body: "<animation><type>%s</type>%s%s</animation>\n" % (t, "".join("<object-name>%s</object-name>" % n for n in names), body)
P = lambda p, f: "<property>%s</property><factor>%s</factor>" % (p, f)
open(os.path.join(M, "tester.xml"), "w").write('<?xml version="1.0"?>\n<PropertyList>\n<path>tester.ac</path>\n<model><name>PilotModel</name><path>Aircraft/original-name/Models/pilot.ac</path><offsets><x-m>3.1</x-m><z-m>1.7</z-m><heading-deg>90</heading-deg></offsets></model>\n<model><path>Aircraft/Instruments-3d/not-here.xml</path></model>\n'
  + A("rotate", ["LeftAileron"], P("surface-positions/left-aileron-pos-norm", 20) + "<center><x-m>3.5</x-m><y-m>-3.7</y-m><z-m>1.26</z-m></center><axis><x>0</x><y>1</y><z>0</z></axis>")
  + A("rotate", ["RightAileron"], P("surface-positions/right-aileron-pos-norm", 20) + "<axis><x1-m>3.5</x1-m><y1-m>2.5</y1-m><z1-m>1.26</z1-m><x2-m>3.5</x2-m><y2-m>4.9</y2-m><z2-m>1.26</z2-m></axis>")
  + A("rotate", ["Elevator"], P("/surface-positions/elevator-pos-norm", 25) + "<center><x-m>7.8</x-m><z-m>1.48</z-m></center><axis><y>1</y></axis>")
  + "<animation><name>Legs</name><object-name>LegL</object-name><object-name>LegR</object-name></animation>\n"
  + A("rotate", ["Legs"], "<property>gear/gear[1]/position-norm</property><interpolation><entry><ind>0</ind><dep>90</dep></entry><entry><ind>1</ind><dep>0</dep></entry></interpolation><axis><object-name>LegHinge</object-name></axis>")
  + A("select", ["Legs"], "<condition><greater-than><property>gear/gear[1]/position-norm</property><value>0.1</value></greater-than></condition>")
  + A("spin", ["Blade"], P("engines/engine/rpm", 1) + "<center><z-m>1.4</z-m></center><axis><x>1</x></axis>") + A("select", ["Blade"], "<condition><less-than><property>engines/engine/rpm</property><value>900</value></less-than></condition>")
  + A("select", ["Disc"], "<condition><not><less-than><property>engines/engine/rpm</property><value>900</value></less-than></not></condition>") + A("range", ["FarAway"], "<min-m>500</min-m><max-m>9000</max-m>")
  + A("select", ["Hidden"], "<condition><property>sim/tester/extra</property></condition>") + "</PropertyList>\n")
open(os.path.join(here, "common.xml"), "w").write("<PropertyList><sim><model><path>Aircraft/original-name/Models/tester.xml</path></model><tester><extra type=\"bool\">false</extra></tester></sim></PropertyList>\n")
open(os.path.join(here, "tester-set.xml"), "w").write('<?xml version="1.0"?>\n<PropertyList include="common.xml">\n<sim><description>Tester 200</description><aero>tester</aero></sim></PropertyList>\n')
open(os.path.join(here, "tester.xml"), "w").write("<airplane><propeller x=\"0\"/></airplane>\n")
