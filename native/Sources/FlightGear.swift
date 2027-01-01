// Reads aircraft and scenery models made for FlightGear: property list XML, AC3D shapes and SGI or PNG textures.
// Nothing is downloaded: it only reads folders the player chooses. The flight model stays Skybound's own.
import Foundation
import simd

/// A FlightGear property tree.
final class PropertyNode {
    let name: String; var text = "", children: [PropertyNode] = [], include: String?
    init(_ n: String) { name = n }
    subscript(_ path: String) -> PropertyNode? { var n: PropertyNode? = self; for p in path.split(separator: "/") { let key = p.split(separator: "[")[0], i = p.contains("[") ? Int(p.split(separator: "[")[1].dropLast()) ?? 0 : 0; n = n?.all(String(key)).dropFirst(i).first }; return n }
    func all(_ n: String) -> [PropertyNode] { children.filter { $0.name == n } }
    var string: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    var number: Double? { let s = string; return s == "true" ? 1 : s == "false" ? 0 : Double(s) }
    func number(_ path: String, _ other: Double = 0) -> Double { self[path]?.number ?? other }

    /// Reads a file and whatever it includes.
    static func read(_ url: URL, _ files: FlightGearFiles, depth: Int = 0) throws -> PropertyNode {
        final class Reader: NSObject, XMLParserDelegate {
            var stack = [PropertyNode("root")], root: PropertyNode?, wanted: [PropertyNode] = []
            func parser(_ p: XMLParser, didStartElement e: String, namespaceURI: String?, qualifiedName: String?, attributes a: [String: String]) {
                let n = PropertyNode(e); if let f = a["include"] { n.include = f; wanted.append(n) }
                stack.last!.children.append(n); stack.append(n); if root == nil { root = n }
            }
            func parser(_ p: XMLParser, didEndElement e: String, namespaceURI: String?, qualifiedName: String?) { if stack.count > 1 { stack.removeLast() } }
            func parser(_ p: XMLParser, foundCharacters s: String) { stack.last!.text += s }
        }
        let r = Reader(), p = XMLParser(data: try Data(contentsOf: url)); p.shouldResolveExternalEntities = false; p.delegate = r
        guard p.parse() || r.root != nil, let n = r.root else { throw p.parserError ?? CocoaError(.fileReadCorruptFile) }
        for w in r.wanted where depth < 8 { // only once this file is done, as the parser cannot start another inside itself
            if let u = files.find(w.include!, near: url.deletingLastPathComponent()), let x = try? read(u, files, depth: depth + 1) { w.fill(from: x) }
        }
        return n
    }
    /// Adds what an included file says, except where this one says otherwise.
    private func fill(from x: PropertyNode) {
        var seen: [String: Int] = [:]; let mine = Dictionary(grouping: children, by: \.name)
        for c in x.children { let i = seen[c.name, default: 0]; seen[c.name] = i + 1; if let m = mine[c.name], i < m.count { m[i].fill(from: c) } else { children.append(c) } }
    }
}

/// Where FlightGear's relative paths lead.
struct FlightGearFiles {
    var home: URL, roots: [URL] = [] // home: the aircraft's own folder. roots: other places that hold Aircraft or Models folders
    /// A folder of pictures that a model names.
    func folder(_ path: String, near: URL) -> URL? {
        let bits = path.replacingOccurrences(of: "\\", with: "/").split(separator: "/").map(String.init)
        let own = bits.first == "Aircraft" && bits.count > 2 ? [home.appendingPathComponent(bits.dropFirst(2).joined(separator: "/"))] : []
        return (own + [near.appendingPathComponent(path)] + roots.map { $0.appendingPathComponent(path) }).first { var yes: ObjCBool = false; return FileManager.default.fileExists(atPath: $0.path, isDirectory: &yes) && yes.boolValue }?.standardizedFileURL
    }
    func find(_ path: String, near: URL) -> URL? {
        let p = path.replacingOccurrences(of: "\\", with: "/").trimmingCharacters(in: .whitespacesAndNewlines); if p.isEmpty { return nil }
        var tries = [near.appendingPathComponent(p), home.appendingPathComponent(p)] + roots.map { $0.appendingPathComponent(p) }
        let bits = p.split(separator: "/").map(String.init)
        if bits.count > 2, bits[0] == "Aircraft" { // the folder may have been given another name
            tries.insert(home.appendingPathComponent(bits.dropFirst(2).joined(separator: "/")), at: 0); tries.insert(home.deletingLastPathComponent().appendingPathComponent(bits.dropFirst().joined(separator: "/")), at: 0)
        }
        if let last = bits.last { tries.append(near.appendingPathComponent(last)) }
        return tries.first { var folder: ObjCBool = false; return FileManager.default.fileExists(atPath: $0.path, isDirectory: &folder) && !folder.boolValue }?.standardizedFileURL
    }
}

/// An AC3D file: a tree of named objects.
final class AC3D {
    struct Material { var color = F4(1, 1, 1, 1), shine: Float = 0 }
    final class Object { var name = "", texture = "", points: [F3] = [], tris: [(material: Int, v: [Float])] = [], line: [F3] = [], kids: [Object] = [] } // v: triangles of x y z, nx ny nz, u v
    var materials: [Material] = [], root = Object()

    init(_ d: Data) throws {
        var b = [UInt8](d); b.append(10); b.append(0); let end = b.count - 1
        guard b.count > 6, b[0] == 65, b[1] == 67, b[2] == 51, b[3] == 68 else { throw CocoaError(.fileReadCorruptFile) } // AC3D
        root = try b.withUnsafeBufferPointer { b -> Object in
            var at = 0
            let chars = UnsafeRawPointer(b.baseAddress!).assumingMemoryBound(to: CChar.self)
            func skipLine() { while at < end, b[at] != 10 { at += 1 }; at += 1 }
            func blanks() { while at < end, b[at] == 32 || b[at] == 9 || b[at] == 13 { at += 1 } }
            func white() { while at < end, b[at] <= 32 { at += 1 } }
            func word() -> String { blanks(); if at < end, b[at] == 34 { let s = at + 1; at = s; while at < end, b[at] != 34, b[at] != 10 { at += 1 }; let t = String(decoding: b[s..<at], as: UTF8.self); if at < end, b[at] == 34 { at += 1 }; return t }
                let s = at; while at < end, b[at] > 32 { at += 1 }; return String(decoding: b[s..<at], as: UTF8.self) }
            func number() -> Float { white(); if at >= end { return 0 }; var e: UnsafeMutablePointer<CChar>?; let x = strtof(chars + at, &e); let n = e! - UnsafeMutablePointer(mutating: chars + at); if n == 0 { _ = word(); return 0 }; at += n; return x.isFinite ? x : 0 }
            func count() -> Int { let n = Int(clamp(number(), 0, 5e6)); return n }
            func object(_ matrix: float3x3, _ origin: F3, _ depth: Int) throws -> Object {
                let o = Object(); _ = word(); skipLine()
                var m = matrix, c = origin, crease: Float = 61, rep = P2(1, 1), off = P2(0, 0), raw: [F3] = []
                while at < end {
                    white(); let key = word()
                    switch key {
                    case "name": o.name = word(); skipLine()
                    case "data": let n = count(); skipLine(); at = min(end, at + n); skipLine()
                    case "texture": let t = word(); if o.texture.isEmpty { o.texture = t }; skipLine()
                    case "texrep": rep = P2(number(), number()); skipLine()
                    case "texoff": off = P2(number(), number()); skipLine()
                    case "crease": crease = number(); skipLine()
                    case "loc": let l = F3(number(), number(), number()); c = origin + matrix * l; skipLine()
                    case "rot": let r = (0..<9).map { _ in number() }; m = matrix * float3x3(F3(r[0], r[1], r[2]), F3(r[3], r[4], r[5]), F3(r[6], r[7], r[8])); skipLine()
                    case "numvert": let n = count(); skipLine(); raw.reserveCapacity(n)
                        for _ in 0..<n { if at >= end { throw CocoaError(.fileReadCorruptFile) }; let p = c + m * F3(number(), number(), number()); raw.append(F3(p.x, -p.z, p.y)); skipLine() } // to FlightGear's axes: x back, y right, z up
                        o.points = raw
                    case "numsurf": let n = count(); skipLine(); var faces: [(mat: Int, smooth: Bool, refs: [Int], uv: [P2])] = []; faces.reserveCapacity(n)
                        for _ in 0..<n {
                            var mat = 0, flags = 0
                            while at < end { white(); let k = word()
                                if k == "SURF" { let t = word(); flags = t.hasPrefix("0x") ? Int(t.dropFirst(2), radix: 16) ?? 0 : Int(t) ?? 0; skipLine() } else if k == "mat" { mat = count(); skipLine() }
                                else if k == "refs" { let c = count(); skipLine(); var refs = [Int](), uv = [P2](); refs.reserveCapacity(c); uv.reserveCapacity(c)
                                    for _ in 0..<c { if at >= end { throw CocoaError(.fileReadCorruptFile) }; let i = count(), t = P2(number(), number()); skipLine(); if i < raw.count { refs.append(i); uv.append(t * rep + off) } }
                                    if flags & 15 == 0 { if refs.count > 2 { faces.append((mat, flags & 16 != 0, refs, uv)) } } else if o.line.isEmpty { o.line = refs.map { raw[$0] } }
                                    break } else { throw CocoaError(.fileReadCorruptFile) } }
                        }
                        o.tris = Self.shape(raw, faces, crease)
                    case "kids": let n = count(); skipLine()
                        for _ in 0..<n { white(); if at >= end { break }; guard word() == "OBJECT", depth < 60 else { throw CocoaError(.fileReadCorruptFile) }; o.kids.append(try object(m, c, depth + 1)) }
                        return o
                    default: skipLine() }
                }
                return o
            }
            skipLine()
            while at < end { white(); let k = word()
                if k == "MATERIAL" { _ = word(); var m = Material(), key = word(), guardrail = 0
                    while guardrail < 12, !key.isEmpty { guardrail += 1
                        switch key { case "rgb": let r = number(), g = number(), b = number(); m.color.x = pow(max(r, 0), 2.2); m.color.y = pow(max(g, 0), 2.2); m.color.z = pow(max(b, 0), 2.2)
                        case "amb", "emis", "spec": for _ in 0..<3 { _ = number() }
                        case "shi": m.shine = number(); case "trans": m.color.w = 1 - clamp(number(), 0, 1); default: break }
                        blanks(); if b[at] == 10 { break }; key = word() }
                    materials.append(m); skipLine()
                } else if k == "OBJECT" { return try object(matrix_identity_float3x3, .zero, 0) } else { skipLine() } }
            throw CocoaError(.fileReadCorruptFile)
        }
        if materials.isEmpty { materials = [Material()] }
    }

    /// Splits faces into triangles and works out smooth normals.
    static func shape(_ p: [F3], _ faces: [(mat: Int, smooth: Bool, refs: [Int], uv: [P2])], _ crease: Float) -> [(material: Int, v: [Float])] {
        let area = faces.map { f -> F3 in var n = F3.zero; for i in 1..<f.refs.count - 1 { n += cross(p[f.refs[i]] - p[f.refs[0]], p[f.refs[i + 1]] - p[f.refs[0]]) }; return n }
        let unit = area.map { length($0) > 1e-14 ? normalize($0) : .zero }
        var near = [[Int32]](repeating: [], count: p.count); for (i, f) in faces.enumerated() where f.smooth { for r in f.refs { near[r].append(Int32(i)) } }
        let least = cos(clamp(crease, 0, 180) * .pi / 180) - 1e-4; var out: [Int: [Float]] = [:]
        for (i, f) in faces.enumerated() where unit[i] != .zero {
            let n = f.refs.map { r -> F3 in guard f.smooth, near[r].count < 400 else { return unit[i] }; var s = F3.zero; for q in near[r] where dot(unit[Int(q)], unit[i]) >= least { s += area[Int(q)] }; return length(s) > 1e-14 ? normalize(s) : unit[i] }
            for t in triangles(f.refs.map { p[$0] }, unit[i]) { for k in [t.0, t.1, t.2] { let q = p[f.refs[k]]; out[f.mat, default: []] += [q.x, q.y, q.z, n[k].x, n[k].y, n[k].z, f.uv[k].x, 1 - f.uv[k].y] } }
        }
        return out.keys.sorted().map { ($0, out[$0]!) }
    }
    /// Triangles filling a flat outline, cutting off one corner at a time when it is not convex.
    static func triangles(_ p: [F3], _ n: F3) -> [(Int, Int, Int)] {
        let c = p.count; if c == 3 { return [(0, 1, 2)] }
        func turn(_ a: Int, _ b: Int, _ c: Int) -> Float { dot(cross(p[b] - p[a], p[c] - p[b]), n) }
        if c > 200 || (0..<c).allSatisfy({ turn($0, ($0 + 1) % c, ($0 + 2) % c) >= -1e-9 }) { return (1..<c - 1).map { (0, $0, $0 + 1) } }
        var left = Array(0..<c), out: [(Int, Int, Int)] = []
        while left.count > 3 {
            let m = left.count; guard let i = (0..<m).first(where: { i in
                let a = left[(i + m - 1) % m], b = left[i], c = left[(i + 1) % m]; guard turn(a, b, c) > 0 else { return false }
                return !left.contains { q in q != a && q != b && q != c && dot(cross(p[b] - p[a], p[q] - p[a]), n) >= 0 && dot(cross(p[c] - p[b], p[q] - p[b]), n) >= 0 && dot(cross(p[a] - p[c], p[q] - p[c]), n) >= 0 }
            }) else { break }
            out.append((left[(i + m - 1) % m], left[i], left[(i + 1) % m])); left.remove(at: i)
        }
        for i in 1..<max(left.count - 1, 1) { out.append((left[0], left[i], left[i + 1])) }
        return out
    }
}

/// SGI pictures (.rgb, .rgba, .sgi, .bw), which many FlightGear models use.
enum SGIPicture {
    static func read(_ d: Data) -> (w: Int, h: Int, rgba: [UInt8])? {
        let b = [UInt8](d); guard b.count > 512, b[0] == 1, b[1] == 218, b[3] == 1 else { return nil }
        func u16(_ i: Int) -> Int { Int(b[i]) << 8 | Int(b[i + 1]) }
        func u32(_ i: Int) -> Int { i + 3 < b.count ? u16(i) << 16 | u16(i + 2) : .max }
        let dim = u16(4), w = u16(6), h = dim < 2 ? 1 : u16(8), z = dim < 3 ? 1 : u16(10); guard w > 0, h > 0, z > 0, z <= 4, w <= 8192, h <= 8192 else { return nil }
        var out = [UInt8](repeating: 255, count: w * h * 4)
        for c in 0..<z { for y in 0..<h {
            let row = (h - 1 - y) * w * 4, to: [Int] = z < 3 ? (c == 0 ? [0, 1, 2] : [3]) : [c]
            func put(_ x: Int, _ v: UInt8) { if x < w { for t in to { out[row + x * 4 + t] = v } } }
            if b[2] == 0 { let s = 512 + (c * h + y) * w; guard s + w <= b.count else { return nil }; for x in 0..<w { put(x, b[s + x]) } }
            else { var i = u32(512 + (c * h + y) * 4), x = 0; guard i < b.count else { return nil }
                while i < b.count, x < w { let k = b[i], n = Int(k & 127); i += 1; if n == 0 { break }
                    if k & 128 != 0 { guard i + n <= b.count else { return nil }; for _ in 0..<n { put(x, b[i]); i += 1; x += 1 } } else { guard i < b.count else { return nil }; for _ in 0..<n { put(x, b[i]); x += 1 }; i += 1 } } }
        } }
        return (w, h, out)
    }
}

/// A FlightGear model, taken apart into pieces that each follow a chain of movements.
final class FlightGearModel {
    final class Node { var name: String, moves: [Move] = [], kids: [Node] = [], shape: AC3D.Object?, file: Shape?; init(_ n: String) { name = n } }
    final class Shape { let ac: AC3D, folder: URL; var skin: URL?; init(_ a: AC3D, _ f: URL) { ac = a; folder = f } }
    struct Piece { var v: [Float], color: F4, shine: Float, texture: URL?, moves: [Move], name: String }

    let files: FlightGearFiles, defaults: PropertyNode?
    var missing = 0, pieces: [Piece] = [], loaded = 0
    private var shapes: [URL: Shape] = [:], apart = false

    init(_ url: URL, _ files: FlightGearFiles, defaults: PropertyNode? = nil, apart: Bool = false) throws { // apart: keeps every object separate, for the tests
        self.files = files; self.defaults = defaults; self.apart = apart
        let top = try model(url, 0); collect(top, [])
        if pieces.isEmpty { throw FlightGear.Problem("There is no AC3D shape in this model") }
    }

    private func shape(_ url: URL) throws -> Node {
        let s: Shape; if let x = shapes[url] { s = x } else { s = Shape(try AC3D(try Data(contentsOf: url, options: .mappedIfSafe)), url.deletingLastPathComponent()); shapes[url] = s }
        func node(_ o: AC3D.Object) -> Node { let n = Node(o.name); if !o.tris.isEmpty || !o.line.isEmpty { n.shape = o; n.file = s }; n.kids = o.kids.map(node); return n }
        return node(s.ac.root)
    }
    private func model(_ url: URL, _ depth: Int) throws -> Node {
        loaded += 1; guard depth < 10, loaded < 600 else { throw FlightGear.Problem("This model refers to itself") }
        if url.pathExtension.lowercased() == "ac" { return try shape(url) }
        guard url.pathExtension.lowercased() == "xml" else { throw FlightGear.Problem("Only AC3D shapes can be read, and this one is .\(url.pathExtension)") }
        let x = try PropertyNode.read(url, files), folder = url.deletingLastPathComponent(), top = Node("")
        if let p = x["path"]?.string, !p.isEmpty { if let u = files.find(p, near: folder) { let n = try model(u, depth + 1); if let t = x["texture-path"]?.string, !t.isEmpty { shapes[u]?.skin = files.folder(t, near: folder) }; n.moves = Self.offsets(x["offsets"]) + n.moves; top.kids.append(n) } else { missing += 1 } }
        for m in x.all("model") {
            guard let p = m["path"]?.string, let u = files.find(p, near: folder) else { missing += 1; continue }
            guard let n = try? model(u, depth + 1) else { missing += 1; continue }
            let holder = Node(m["name"]?.string ?? ""); holder.moves = Self.offsets(m["offsets"]); if let c = m["condition"] { holder.moves.insert(Move(kind: .show(test(c))), at: 0) }
            holder.kids = [n]; top.kids.append(holder)
        }
        for a in x.all("animation") { apply(a, top) }
        return top
    }
    /// A fixed shift and turn, as FlightGear orders them: roll, then pitch, then heading.
    static func offsets(_ o: PropertyNode?) -> [Move] {
        guard let o else { return [] }; let at = F3(Float(o.number("x-m")), Float(o.number("y-m")), Float(o.number("z-m")))
        func turn(_ k: String, _ axis: F3) -> Move? { let a = o.number(k); return a == 0 ? nil : Move(kind: .turn, factor: 0, offset: Float(a), axis: axis) }
        return (at == .zero ? [] : [Move(kind: .slide, factor: 0, offset: length(at), axis: normalize(at))]) + [turn("heading-deg", F3(0, 0, 1)), turn("pitch-deg", F3(0, 1, 0)), turn("roll-deg", F3(1, 0, 0))].compactMap { $0 }
    }
    private func line(_ name: String, _ n: Node) -> [F3]? { if n.name == name, let l = n.shape?.line, l.count > 1 { return l }; for k in n.kids { if let l = line(name, k) { return l } }; return nil }

    /// Wraps the named objects in a group that carries the movement, the way FlightGear does it.
    private func apply(_ a: PropertyNode, _ top: Node) {
        let kind = a["type"]?.string ?? "", names = Set(a.all("object-name").map(\.string)); var made: [Move] = []
        if let c = a["condition"], ["select", ""].contains(kind) { made.append(Move(kind: .show(test(c)))) }
        func vector(_ n: PropertyNode?, _ s: String = "") -> F3 { F3(Float(n?.number("x" + s) ?? 0), Float(n?.number("y" + s) ?? 0), Float(n?.number("z" + s) ?? 0)) }
        var m = Move(); m.signal = a["property"].map { signal($0.string) } ?? .init(gain: 0); m.factor = Float(a.number("factor", 1))
        if let t = a["interpolation"] { m.table = t.all("entry").map { (Float($0.number("ind")), Float($0.number("dep"))) }.sorted { $0.0 < $1.0 }; if m.table.count < 2 { m.offset = m.table.first?.1 ?? 0; m.factor = 0; m.table = [] } }
        var axis = vector(a["axis"]), centre = vector(a["center"], "-m")
        if a["axis/x1-m"] != nil || a["axis/x2-m"] != nil || a["axis/y1-m"] != nil || a["axis/z1-m"] != nil { let p = vector(a["axis"], "1-m"), q = vector(a["axis"], "2-m"); axis = q - p; if a["center"] == nil { centre = (p + q) / 2 } }
        if let n = a["axis/object-name"]?.string, let l = line(n, top) { axis = l[1] - l[0]; if a["center"] == nil { centre = (l[0] + l[1]) / 2 } }
        let long = length(axis); m.axis = long > 1e-6 ? axis / long : F3(0, 0, 1); m.centre = centre
        switch kind {
        case "rotate": guard long > 1e-6 else { return }; if m.table.isEmpty { m.offset += Float(a.number("offset-deg")) * (a["factor"] == nil ? 1 : m.factor == 0 ? 1 : 1) }
            if let x = a["min-deg"]?.number { m.low = Float(x) }; if let x = a["max-deg"]?.number { m.high = Float(x) }
            if m.signal.drive == .spin { m.signal.gain = 1; m.factor = 57.29578 } ; made.append(m)
        case "spin": guard long > 1e-6 else { return }; m.signal = .init(drive: .spin); m.factor = a.number("factor", 1) < 0 ? -57.29578 : 57.29578; m.table = []; made.append(m)
        case "translate": guard long > 1e-6 else { return }; m.kind = .slide; m.offset += Float(a.number("offset-m")); if let x = a["min-m"]?.number { m.low = Float(x) }; if let x = a["max-m"]?.number { m.high = Float(x) }; made.append(m)
        case "range": if a.number("min-m") > 0, a["min-property"] == nil { made.append(Move(kind: .show(.any([])))) } // the far-away version
        default: break }
        let label = a["name"]?.string ?? ""; guard !made.isEmpty || !label.isEmpty else { return }
        func wrap(_ n: Node) {
            for k in n.kids { wrap(k) }
            let hit = n.kids.filter { names.contains($0.name) && !$0.name.isEmpty }; guard !hit.isEmpty else { return }
            let g = Node(label); g.moves = made; g.kids = hit; let first = n.kids.firstIndex { names.contains($0.name) }!; n.kids.removeAll { k in hit.contains { $0 === k } }; n.kids.insert(g, at: min(first, n.kids.count))
        }
        if names.isEmpty { let g = Node(label); g.moves = made; g.kids = top.kids; top.kids = [g] } else { wrap(top) }
    }

    /// What a FlightGear property means here. Unknown ones keep the value the aircraft starts with.
    func signal(_ path: String) -> Move.Signal {
        let p = path.lowercased().replacingOccurrences(of: "\\[\\d+\\]", with: "", options: .regularExpression).trimmingCharacters(in: CharacterSet(charactersIn: "/")), last = String(p.split(separator: "/").last ?? "")
        func has(_ s: String) -> Bool { p.contains(s) }
        switch last {
        case "left-aileron-pos-norm", "aileron-pos-norm": return .init(drive: .aileron)
        case "right-aileron-pos-norm": return .init(drive: .aileron, gain: -1)
        case "elevator-pos-norm", "elevator", "stabilator-pos-norm": return .init(drive: .elevator, gain: -1)
        case "aileron": return .init(drive: .aileron)
        case "rudder-pos-norm", "rudder": return .init(drive: .rudder)
        case "flap-pos-norm", "flaps", "slat-pos-norm", "flap-pos-norm-inboard", "flap-pos-norm-outboard": return .init(drive: .flaps)
        case "speedbrake-pos-norm", "spoiler-pos-norm", "spoilers-pos-norm", "speedbrake": return .init(drive: .airbrake)
        case "position-norm" where has("gear"), "gear-down", "gear-pos-norm": return .init(drive: .gear)
        case "wow": return .init(drive: .onGround)
        case "compression-norm": return .init(drive: .onGround, gain: 0.3)
        case "compression-m", "compression-ft": return .init(drive: .onGround, gain: 0.05)
        case "rpm": return has("gear") || has("rotors") ? .init(gain: 0) : .init(gain: 2400)
        case "n1", "n2": return .init(drive: .power, gain: 90)
        case "throttle", "throttle-pos-norm": return .init(drive: .throttle)
        case "running", "serviceable": return .init()
        case "nozzle-pos-norm", "exhaust-nozzle-pos-norm": return .init(drive: .power)
        case "airspeed-kt", "indicated-speed-kt": return .init(drive: .speed)
        case "altitude-ft", "indicated-altitude-ft": return .init(drive: .altitude)
        case "heading-deg", "indicated-heading-deg": return .init(drive: .heading)
        case "pitch-deg", "indicated-pitch-deg": return .init(drive: .pitch)
        case "roll-deg", "indicated-roll-deg": return .init(drive: .roll)
        case "elapsed-sec": return .init(drive: .time)
        case "sun-angle-rad": return .init(drive: .night, gain: 2)
        case "internal": return .init(drive: .inside)
        case "nav-lights", "beacon", "strobe", "landing-lights", "logo-lights", "taxi-light", "cabin-lights": return .init(drive: .night)
        default: return .init(gain: Float(defaults?[p]?.number ?? defaults?[path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))]?.number ?? 0)) }
    }
    func test(_ c: PropertyNode) -> Move.Test { .all(c.children.map(leaf)) }
    private func leaf(_ c: PropertyNode) -> Move.Test {
        func two() -> (Move.Signal, Move.Signal)? {
            let s = c.children.filter { $0.name == "property" || $0.name == "value" }; guard s.count > 1 else { return nil }
            func side(_ n: PropertyNode) -> Move.Signal? { n.name == "property" ? signal(n.string) : n.number.map { .init(gain: Float($0)) } }
            guard let a = side(s[0]), let b = side(s[1]) else { return nil }; return (a, b)
        }
        func words() -> Bool { let s = c.children.filter { $0.name == "property" || $0.name == "value" }.map { $0.name == "value" ? $0.string : defaults?[$0.string.trimmingCharacters(in: CharacterSet(charactersIn: "/"))]?.string ?? "" }; return s.count > 1 && s[0] == s[1] }
        switch c.name {
        case "and", "condition": return .all(c.children.map(leaf))
        case "or": return .any(c.children.map(leaf))
        case "not": return .not(.all(c.children.map(leaf)))
        case "property": return .on(signal(c.string))
        case "less-than": return two().map { .less($0, $1) } ?? .any([])
        case "greater-than": return two().map { .less($1, $0) } ?? .any([])
        case "less-than-equals": return two().map { .not(.less($1, $0)) } ?? .any([])
        case "greater-than-equals": return two().map { .not(.less($0, $1)) } ?? .any([])
        case "equals": return two().map { .same($0, $1) } ?? (words() ? .all([]) : .any([]))
        case "not-equals": return two().map { .not(.same($0, $1)) } ?? (words() ? .any([]) : .all([]))
        default: return .all([]) }
    }

    /// Flattens the tree, joining pieces that move together and look the same.
    private func collect(_ top: Node, _ start: [Move]) {
        var at: [String: Int] = [:], chains = 0
        func walk(_ n: Node, _ moves: [Move], _ chain: Int, _ name: String) {
            var mine = moves, id = chain, called = n.name.isEmpty ? name : n.name
            for m in n.moves { if case .show(.any(let t)) = m.kind, t.isEmpty { return }; mine.append(m) }
            if !n.moves.isEmpty { chains += 1; id = chains }; if called.isEmpty { called = name }
            if let o = n.shape, let f = n.file { for t in o.tris {
                let m = f.ac.materials[min(t.material, f.ac.materials.count - 1)], pic = o.texture.isEmpty ? nil : f.skin.flatMap { files.find(o.texture, near: $0) } ?? files.find(o.texture, near: f.folder), key = "\(apart ? called : "") \(id) \(t.material) \(ObjectIdentifier(f)) \(pic?.path ?? "")"
                if let i = at[key] { pieces[i].v += t.v } else { at[key] = pieces.count; pieces.append(Piece(v: t.v, color: m.color, shine: m.shine, texture: pic, moves: mine, name: called)) }
            } }
            for k in n.kids { walk(k, mine, id, called) }
        }
        walk(top, start, 0, "")
    }

    /// The box around everything that shows, with these values, after `m`.
    func bounds(_ v: [Float], where keep: (Piece) -> Bool = { _ in true }) -> (F3, F3)? {
        var lo = F3(repeating: .infinity), hi = -lo
        for p in pieces where keep(p) { guard let m = Model.Part.place(p.moves, v) else { continue }
            for i in stride(from: 0, to: p.v.count, by: 8) { let q = m * F4(p.v[i], p.v[i + 1], p.v[i + 2], 1), r = F3(q.x, q.y, q.z); lo = simd_min(lo, r); hi = simd_max(hi, r) } }
        return lo.x <= hi.x ? (lo, hi) : nil
    }
}

enum FlightGear {
    struct Problem: LocalizedError { let text: String; init(_ t: String) { text = t }; var errorDescription: String? { text } }
    struct Craft: Codable, Equatable, Identifiable { var path, name, base: String, length = 10.0, height = 3.0; var id: String { path }
        mutating func fly(like b: String) { height *= middle(b) / middle(base); base = b }
    } // base: whose flight model it uses. height: from the wheels to the middle

    /// Aircraft in a folder: one aircraft's own folder, or one that holds many.
    static func find(_ folder: URL) -> [URL] {
        if folder.pathExtension.lowercased() == "xml" || folder.pathExtension.lowercased() == "ac" { return [folder] }
        var out: [URL] = [], seen = 0
        guard let e = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [] }
        for case let u as URL in e { seen += 1; if seen > 60_000 { break }; if e.level > 3 { e.skipDescendants() }; if u.lastPathComponent.hasSuffix("-set.xml") { out.append(u) } }
        return out.sorted { $0.path < $1.path }
    }

    /// Reads an aircraft and works out how it should fly and how big it is.
    static func aircraft(_ url: URL, apart: Bool = false) throws -> (craft: Craft, model: FlightGearModel) {
        let home = url.deletingLastPathComponent(); var files = FlightGearFiles(home: home, roots: [home.deletingLastPathComponent(), home.deletingLastPathComponent().deletingLastPathComponent()])
        var name = url.deletingPathExtension().lastPathComponent.replacingOccurrences(of: "-set", with: ""), start = url, set: PropertyNode?
        if url.lastPathComponent.hasSuffix("-set.xml") {
            let x = try PropertyNode.read(url, files); set = x
            guard let p = x["sim/model/path"]?.string, let u = files.find(p, near: home) else { throw Problem("\(name) does not say where its model is, or the file is missing") }
            start = u; if let d = x["sim/description"]?.string, !d.isEmpty { name = d }
        } else { files.roots.append(home) }
        let m = try FlightGearModel(start, files, defaults: set, apart: apart); var v = [Float](repeating: 0, count: Drive.allCases.count); v[Drive.one.rawValue] = 1; v[Drive.gear.rawValue] = 1
        guard let (lo, hi) = m.bounds(v) else { throw Problem("Nothing in \(name) can be shown") }
        let size = hi - lo, span = max(size.y, 1), long = Double(clamp(size.x, 3, 90))
        let base = fliesLike(set.map { engines($0, files) } ?? "", long: long, span: Double(span), propeller: m.pieces.contains { $0.name.lowercased().contains("prop") })
        return (Craft(path: url.path, name: String(name.prefix(40)), base: base, length: long, height: Double(clamp(size.z * Float(middle(base)), 0.5, 7))), m)
    }
    /// How far up the aircraft its balance point sits, measured from the wheels.
    static func middle(_ base: String) -> Double { base == "airliner" ? 0.31 : 0.45 }

    /// What an aircraft's files say about its engines: its flight model, the engine files that names, and its tags.
    static func engines(_ set: PropertyNode, _ files: FlightGearFiles) -> String {
        var words = ""
        if let a = set["sim/aero"]?.string, let f = files.find(a + ".xml", near: files.home), let t = try? String(contentsOf: f, encoding: .utf8) {
            words = t; let named = try! NSRegularExpression(pattern: "<(?:engine|thruster)\\s+file\\s*=\\s*\"([^\"]+)\"")
            let names = Set(named.matches(in: t, range: NSRange(t.startIndex..., in: t)).compactMap { Range($0.range(at: 1), in: t).map { String(t[$0]) } })
            for n in names.sorted() { for d in ["Engines/", "Engine/", "engines/", "engine/", ""] {
                if let f = files.find(d + n + ".xml", near: files.home), let e = try? String(contentsOf: f, encoding: .utf8) { words += "\n" + e; break }
            } }
        }
        return (words + "\n" + (set["sim/tags"]?.all("tag").map { "tag:" + $0.string }.joined(separator: "\n") ?? "")).lowercased()
    }
    /// The closest of our four aircraft. Propellers and jets go by the engines; big ones count as airliners, except fast ones with one or two engines, such as an SR-71. Those and rocket planes are hypersonic.
    static func fliesLike(_ words: String, long: Double, span: Double, propeller: Bool) -> String {
        func has(_ any: String...) -> Bool { any.contains { words.contains($0) } }
        let big = span > 22 || long > 24, prop = has("<propeller", "<piston_engine", "<turboprop_engine", "<electric_engine", "tag:propeller"), rocket = has("<rocket_engine", "<rocket"), jet = rocket || has("<turbine_engine", "<jet", "tag:jet")
        let burner = words.range(of: "<augmented>\\s*1", options: .regularExpression) != nil || has("afterburner"), count = words.components(separatedBy: "<engine file").count + words.components(separatedBy: "<jet").count - 2
        if !prop, rocket || big && count <= 2 && (burner || has("tag:supersonic")) { return "hyper" }
        if !prop, !big, burner || has("tag:fighter", "tag:supersonic") { return "jet" }
        if big { return "airliner" }
        if prop || (!jet && propeller) { return "prop" }
        return jet || long > 11 ? "jet" : "prop"
    }
    /// The same guess for an aircraft added earlier, without reading its shapes again.
    static func guess(_ c: Craft) -> String? {
        let u = URL(fileURLWithPath: c.path), home = u.deletingLastPathComponent(), files = FlightGearFiles(home: home, roots: [home.deletingLastPathComponent(), home.deletingLastPathComponent().deletingLastPathComponent()])
        guard u.lastPathComponent.hasSuffix("-set.xml"), let x = try? PropertyNode.read(u, files) else { return nil }
        let words = engines(x, files); return words.contains("<") ? fliesLike(words, long: c.length, span: 0, propeller: false) : nil
    }
    /// From FlightGear's axes to ours, with the wheels at the right height and the middle of the aircraft at its balance point.
    static func stand(_ m: FlightGearModel, _ c: Craft) -> [Move] {
        var v = [Float](repeating: 0, count: Drive.allCases.count); v[Drive.one.rawValue] = 1; v[Drive.gear.rawValue] = 1
        let (lo, hi) = m.bounds(v) ?? (.zero, .zero), at = F3((lo.y + hi.y) / 2, Float(-c.height) - lo.z, lo.x + (hi.x - lo.x) * 0.43)
        return [Move(kind: .fixed(float4x4(F4(0, 0, -1, 0), F4(-1, 0, 0, 0), F4(0, 1, 0, 0), F4(at, 1))))]
    }
}
