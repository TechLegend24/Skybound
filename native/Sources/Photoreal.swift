// Google's Photorealistic 3D Tiles: real cities as textured shapes. Needs the player's own Google key.
// Follows the 3D Tiles format: a tree of boxes, each replaced by sharper ones as you come near.
// Nothing is saved to disk, and only the first request of a session is billed.
import Foundation
import JavaScriptCore
import Metal
import simd

typealias D4x4 = simd_double4x4

/// One box of the tree. Positions are Google's, which measure height from the ellipsoid and not from the sea.
final class PhotoTile {
    let centre: D3, axes: [D3], radius: Double, error: Double, place: D4x4
    var url: URL?, nested: Bool, session: String?
    var children: [PhotoTile] = []
    var shape: PhotoShape?, opened = false, busy = false, failed = 0, retry = 0.0, used = 0
    init(centre: D3, axes: [D3], error: Double, place: D4x4, url: URL?, session: String?) {
        self.centre = centre; self.axes = axes; self.error = error; self.place = place; self.url = url; self.session = session
        radius = length(axes[0] + axes[1] + axes[2]) > 0 ? sqrt(axes.reduce(0) { $0 + length_squared($1) }) : 1
        nested = url?.path.hasSuffix(".json") ?? false
    }
    func distance(_ p: D3) -> Double {
        let d = p - centre; var s = 0.0
        for a in axes { let l = max(length(a), 1e-6), o = max(abs(dot(d, a)) / l - l, 0); s += o * o }
        return sqrt(s)
    }
    func outside(_ planes: [D3], _ eye: D3) -> Bool { let d = centre - eye; return planes.contains { p in dot(d, p) < -axes.reduce(0) { $0 + abs(dot($1, p)) } } }
}

/// A tile's triangles and pictures, ready to draw, with a grid of its triangles for height and collision checks.
final class PhotoShape {
    struct Part { let vertices, indices: MTLBuffer, count: Int, texture: MTLTexture? }
    var parts: [Part] = [], bytes = 0, credit = "", centre = D3.zero
    var up = D3(0, 0, 1), east = D3(0, 1, 0), north = D3(1, 0, 0), height = 0.0
    static let cells = 32
    private var points: [F3] = [], triangles: [SIMD3<UInt32>] = [], starts: [Int32] = [], items: [Int32] = [], low = SIMD2<Float>.zero, size = SIMD2<Float>(1, 1)

    func index(_ p: [F3], _ t: [SIMD3<UInt32>]) {
        points = p.map { let d = D3(Double($0.x), Double($0.y), Double($0.z)); return F3(Float(dot(d, east)), Float(dot(d, north)), Float(dot(d, up))) }; triangles = t
        guard let f = points.first else { return }
        var a = SIMD2(f.x, f.y), b = a; for q in points { a = min(a, SIMD2(q.x, q.y)); b = max(b, SIMD2(q.x, q.y)) }
        low = a; size = max(b - a, SIMD2(0.01, 0.01)) / Float(Self.cells)
        let n = Self.cells * Self.cells; var count = [Int32](repeating: 0, count: n + 1)
        func each(_ t: SIMD3<UInt32>, _ f: (Int) -> Void) {
            let p = points[Int(t.x)], q = points[Int(t.y)], r = points[Int(t.z)], (x0, y0) = cell(min(p.x, q.x, r.x), min(p.y, q.y, r.y)), (x1, y1) = cell(max(p.x, q.x, r.x), max(p.y, q.y, r.y))
            for y in y0...y1 { for x in x0...x1 { f(y * Self.cells + x) } }
        }
        for t in triangles { each(t) { count[$0 + 1] += 1 } }
        for i in 0..<n { count[i + 1] += count[i] }
        starts = count; items = [Int32](repeating: 0, count: Int(count[n]))
        for (i, t) in triangles.enumerated() { each(t) { items[Int(count[$0])] = Int32(i); count[$0] += 1 } }
    }
    private func cell(_ x: Float, _ y: Float) -> (Int, Int) { (clamp(Int((x - low.x) / size.x), 0, Self.cells - 1), clamp(Int((y - low.y) / size.y), 0, Self.cells - 1)) }
    private func local(_ p: D3) -> F3 { let d = p - centre; return F3(Float(dot(d, east)), Float(dot(d, north)), Float(dot(d, up))) }
    private func covers(_ q: F3) -> Bool { !starts.isEmpty && q.x >= low.x - 0.5 && q.y >= low.y - 0.5 && q.x <= low.x + 0.5 + size.x * Float(Self.cells) && q.y <= 0.5 + low.y + size.y * Float(Self.cells) }

    /// Height of every surface above or below a point, relative to that point.
    func surfaces(_ p: D3, _ found: (Double) -> Void) {
        let q = local(p); guard covers(q) else { return }
        let (x, y) = cell(q.x, q.y), c = y * Self.cells + x
        for k in starts[c]..<starts[c + 1] {
            let t = triangles[Int(items[Int(k)])], a = points[Int(t.x)] - q, b = points[Int(t.y)] - q, c = points[Int(t.z)] - q
            let u = b.x * c.y - c.x * b.y, v = c.x * a.y - a.x * c.y, w = a.x * b.y - b.x * a.y, s = u + v + w
            let slack = abs(s) * 0.03, sign: Float = s < 0 ? -1 : 1 // a little overlap closes the seams between tiles
            guard abs(s) > 1e-6, u * sign >= -slack, v * sign >= -slack, w * sign >= -slack else { continue }
            found(Double((u * a.z + v * b.z + w * c.z) / s))
        }
    }
    /// Whether a short flight path goes through a wall. Flat surfaces count as ground and are left to the landing checks.
    func wall(_ from: D3, _ to: D3) -> Bool {
        let a = local(from), b = local(to), d = b - a; guard covers(a) || covers(b) else { return false }
        let (x0, y0) = cell(min(a.x, b.x), min(a.y, b.y)), (x1, y1) = cell(max(a.x, b.x), max(a.y, b.y))
        for y in y0...y1 { for x in x0...x1 { let c = y * Self.cells + x; for k in starts[c]..<starts[c + 1] {
            let t = triangles[Int(items[Int(k)])], p = points[Int(t.x)], e = points[Int(t.y)] - p, f = points[Int(t.z)] - p, n = cross(e, f), l = length(n)
            guard l > 0.02, abs(n.z) < l * 0.5 else { continue }
            let h = cross(d, f), det = dot(e, h); if abs(det) < 1e-9 { continue }
            let s = a - p, u = dot(s, h) / det, g = cross(s, e), v = dot(d, g) / det, w = dot(f, g) / det
            if u >= 0 && v >= 0 && u + v <= 1 && w >= 0 && w <= 1 { return true }
        } } }
        return false
    }
}

/// Unpacks Draco-compressed shapes with Google's own decoder, run by the system's JavaScript engine.
final class Draco {
    private let js: JSContext, run: JSValue
    init?(_ resources: URL) {
        guard let c = JSContext(), let wasm = try? Data(contentsOf: resources.appendingPathComponent("draco_decoder.wasm")), let code = try? String(contentsOf: resources.appendingPathComponent("draco_decoder.js"), encoding: .utf8), let bytes = Self.buffer(wasm, c) else { return nil }
        js = c; c.setObject(bytes, forKeyedSubscript: "wasm" as NSString)
        c.evaluateScript("var console={log(){},warn(){},error(){}},M=null;")
        c.evaluateScript(code)
        c.evaluateScript("""
        DracoDecoderModule({instantiateWasm(i,done){const w=new WebAssembly.Instance(new WebAssembly.Module(new Uint8Array(wasm)),i);done(w);return w.exports}}).then(m=>{M=m});
        function unpack(b,pos,uv){const s=new Int8Array(b),d=new M.Decoder(),m=new M.Mesh();try{const st=d.DecodeArrayToMesh(s,s.length,m);if(!st.ok())return null;
        const np=m.num_points(),nf=m.num_faces(),out={};
        const get=(id,n)=>{const a=d.GetAttributeByUniqueId(m,id),z=np*n*4,p=M._malloc(z);d.GetAttributeDataArrayForAllPoints(m,a,M.DT_FLOAT32,z,p);const r=M.HEAPU8.slice(p,p+z).buffer;M._free(p);return r};
        out.p=get(pos,3);if(uv>=0)out.u=get(uv,2);const z=nf*12,p=M._malloc(z);d.GetTrianglesUInt32Array(m,z,p);out.i=M.HEAPU8.slice(p,p+z).buffer;M._free(p);return out}finally{M.destroy(m);M.destroy(d)}}
        """)
        guard let f = c.objectForKeyedSubscript("unpack"), let m = c.objectForKeyedSubscript("M"), m.isObject else { return nil }
        run = f
    }
    private static func buffer(_ d: Data, _ c: JSContext) -> JSValue? {
        let p = UnsafeMutableRawPointer.allocate(byteCount: max(d.count, 1), alignment: 16); d.copyBytes(to: p.assumingMemoryBound(to: UInt8.self), count: d.count)
        guard let r = JSObjectMakeArrayBufferWithBytesNoCopy(c.jsGlobalContextRef, p, d.count, { p, _ in p?.deallocate() }, nil, nil) else { return nil }
        return JSValue(jsValueRef: r, in: c)
    }
    func decode(_ d: Data, position: Int, uv: Int?) -> (p: [Float], u: [Float], i: [UInt32])? {
        guard let b = Self.buffer(d, js), let r = run.call(withArguments: [b, position, uv ?? -1]), r.isObject else { js.exception = nil; return nil }
        func read<T>(_ k: String, _ zero: T) -> [T] {
            guard let v = r.objectForKeyedSubscript(k), v.isObject, let o = JSValueToObject(js.jsGlobalContextRef, v.jsValueRef, nil), let p = JSObjectGetArrayBufferBytesPtr(js.jsGlobalContextRef, o, nil) else { return [] }
            let n = JSObjectGetArrayBufferByteLength(js.jsGlobalContextRef, o, nil)
            return [T](unsafeUninitializedCapacity: n / MemoryLayout<T>.stride) { q, c in UnsafeMutableRawBufferPointer(q).copyMemory(from: UnsafeRawBufferPointer(start: p, count: n)); c = n / MemoryLayout<T>.stride }
        }
        return (read("p", Float(0)), read("u", Float(0)), read("i", UInt32(0)))
    }
}

final class Photoreal {
    enum State: Equatable { case idle, asking, ready, failed(String) }
    private let globe: Globe, device: MTLDevice, session: URLSession, base: URL
    private var root: PhotoTile?, rootAt = 0.0, refusals = 0, asks = 0
    private(set) var state = State.idle
    private(set) var drawn: [PhotoTile] = [], pending = 0, covered = false, memory = 0
    private var frame = 0, inFlight = 0, wanted: [(PhotoTile, Double)] = [], held: [PhotoTile] = []
    private var workers: [(queue: DispatchQueue, box: Box)], next = 0
    private final class Box { var draco: Draco? }
    private let resources: URL
    private var creditAt = 0.0, lines = ""
    var on = false, detail = 16.0 // detail: largest error allowed on screen, in pixels
    var key = "" { didSet { if key != oldValue { forget(); state = .idle } } }
    /// Google's height minus the game's height above the sea, found by comparing the two grounds.
    private(set) var shift = 0.0
    private var settled = false, shiftAt = 0.0
    var active: Bool { guard on, !key.isEmpty else { return false }; if case .failed = state { return false }; return true }

    init(globe: Globe, resources: URL) {
        self.globe = globe; device = globe.device; self.resources = resources
        let c = URLSessionConfiguration.ephemeral // Google asks apps to follow its cache headers and not to keep a store of tiles
        c.requestCachePolicy = .useProtocolCachePolicy; c.httpMaximumConnectionsPerHost = 16; c.timeoutIntervalForRequest = 20
        session = URLSession(configuration: c)
        // A stand-in server on this Mac can be used for checks. The key goes nowhere else.
        let fake = ProcessInfo.processInfo.environment["SKYBOUND_GOOGLE"].flatMap(URL.init(string:)).flatMap { ["127.0.0.1", "localhost"].contains($0.host ?? "") ? $0 : nil }
        base = fake ?? URL(string: "https://tile.googleapis.com")!
        workers = (0..<4).map { (DispatchQueue(label: "skybound.photoreal.\($0)", qos: .userInitiated), Box()) }
    }
    private func forget() { root = nil; drawn = []; held = []; memory = 0; covered = false; settled = false; refusals = 0; generation += 1 }
    private var generation = 0
    /// A new flight: heights are compared afresh there, and a failure gets one more try.
    func begin() { settled = false; covered = false; shiftAt = 0; asks = 0; if case .failed = state { state = root == nil ? .idle : .ready; refusals = 0 } }
    func giveUp(_ why: String) { state = .failed(why); drawn = []; covered = false }

    // MARK: requests

    private func address(_ u: URL, _ token: String?) -> URL? {
        guard u.host == base.host, u.port == base.port, var c = URLComponents(url: u, resolvingAgainstBaseURL: true) else { return nil }
        var q = c.queryItems ?? []
        if let token, !q.contains(where: { $0.name == "session" }) { q.append(URLQueryItem(name: "session", value: token)) }
        q.append(URLQueryItem(name: "key", value: key)); c.queryItems = q
        return c.url
    }
    private func ask() {
        guard state != .asking, asks < 2, let u = address(base.appendingPathComponent("v1/3dtiles/root.json"), nil) else { return }
        asks += 1; state = .asking; let gen = generation, top = base
        session.dataTask(with: u) { [weak self] data, response, _ in
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            let tile = code == 200 ? data.flatMap { Self.tileset($0, top.appendingPathComponent("v1/3dtiles/root.json"), nil, matrix_identity_double4x4) } : nil
            DispatchQueue.main.async {
                guard let self, gen == self.generation else { return }
                if let tile { self.root = tile; self.rootAt = self.globe.now; self.state = .ready; self.refusals = 0; self.held = []; self.memory = 0; return }
                switch code {
                case 0: self.giveUp("no answer from Google")
                case 400, 401: self.giveUp("Google did not accept the key")
                case 403: self.giveUp("the key is not allowed to use the Map Tiles API")
                case 429: self.giveUp("the key has used up its daily limit")
                default: self.giveUp("Google answered with error \(code)")
                }
            }
        }.resume()
    }

    private static func matrix(_ a: Any?) -> D4x4? { guard let v = (a as? [NSNumber])?.map(\.doubleValue), v.count == 16 else { return nil }; return D4x4(columns: (SIMD4(v[0], v[1], v[2], v[3]), SIMD4(v[4], v[5], v[6], v[7]), SIMD4(v[8], v[9], v[10], v[11]), SIMD4(v[12], v[13], v[14], v[15]))) }
    static func tileset(_ data: Data, _ from: URL, _ token: String?, _ place: D4x4) -> PhotoTile? {
        guard let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let r = j["root"] as? [String: Any] else { return nil }
        return tile(r, from, token, place)
    }
    private static func tile(_ j: [String: Any], _ from: URL, _ token: String?, _ parent: D4x4) -> PhotoTile? {
        let place = matrix(j["transform"]).map { parent * $0 } ?? parent
        guard let v = j["boundingVolume"] as? [String: Any] else { return nil }
        var centre = D3.zero, axes: [D3] = []
        func turn(_ x: Double, _ y: Double, _ z: Double, _ w: Double) -> D3 { let p = place * SIMD4(x, y, z, w); return D3(p.x, p.y, p.z) }
        if let b = (v["box"] as? [NSNumber])?.map(\.doubleValue), b.count == 12 { centre = turn(b[0], b[1], b[2], 1); axes = [3, 6, 9].map { turn(b[$0], b[$0 + 1], b[$0 + 2], 0) } }
        else if let s = (v["sphere"] as? [NSNumber])?.map(\.doubleValue), s.count == 4 { centre = turn(s[0], s[1], s[2], 1); axes = [turn(s[3], 0, 0, 0), turn(0, s[3], 0, 0), turn(0, 0, s[3], 0)] }
        else { return nil }
        let content = j["content"] as? [String: Any], uri = (content?["uri"] ?? content?["url"]) as? String, url = uri.flatMap { URL(string: $0, relativeTo: from)?.absoluteURL }
        let own = url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: true)?.queryItems?.first { $0.name == "session" }?.value } ?? token
        let t = PhotoTile(centre: centre, axes: axes, error: (j["geometricError"] as? NSNumber)?.doubleValue ?? 0, place: place, url: url, session: own)
        t.children = (j["children"] as? [[String: Any]] ?? []).compactMap { tile($0, from, own, place) }
        return t
    }

    private func load(_ t: PhotoTile) {
        guard let u = t.url, let full = address(u, t.session) else { t.failed = 9; return }
        t.busy = true; inFlight += 1
        let gen = generation, w = workers[next]; next = (next + 1) % workers.count
        session.dataTask(with: full) { [weak self] data, response, _ in
            guard let self else { return }
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            w.queue.async {
                autoreleasepool {
                    var inner: PhotoTile?, shape: PhotoShape?
                    if code == 200, let data {
                        if t.nested { inner = Self.tileset(data, u, t.session, t.place) } else { shape = self.build(data, t.place, w.box, index: t.error < 400) }
                    }
                    DispatchQueue.main.async {
                        self.inFlight -= 1; t.busy = false
                        guard gen == self.generation else { return }
                        if let inner { t.children = [inner]; t.opened = true; self.refusals = 0 }
                        else if let shape { t.shape = shape; self.held.append(t); self.memory += shape.bytes; self.refusals = 0 }
                        else {
                            t.failed += 1; t.retry = self.globe.now + (code == 429 ? 10 : pow(2, Double(t.failed)))
                            if [400, 401, 403].contains(code) { self.refused() }
                        }
                    }
                }
            }
        }.resume()
    }
    /// A session lasts about three hours. After that a new first request, which is billed, is needed.
    private func refused() {
        refusals += 1
        guard refusals >= 6, state == .ready else { return }
        if globe.now - rootAt > 1800 { asks = 0; generation += 1; inFlight = 0; root = nil; state = .idle } else { giveUp("Google stopped accepting requests") }
    }

    // MARK: reading a tile

    private func build(_ d: Data, _ place: D4x4, _ box: Box, index: Bool) -> PhotoShape? {
        func u32(_ o: Int) -> Int { d.withUnsafeBytes { Int($0.loadUnaligned(fromByteOffset: o, as: UInt32.self)) } }
        guard d.count > 28, u32(0) == 0x46546C67 else { return nil }
        let size = u32(12), bin = 20 + size + 8
        guard bin <= d.count, let j = try? JSONSerialization.jsonObject(with: d.subdata(in: 20..<20 + size)) as? [String: Any], let meshes = j["meshes"] as? [[String: Any]], let nodes = j["nodes"] as? [[String: Any]], let views = j["bufferViews"] as? [[String: Any]] else { return nil }
        let accessors = j["accessors"] as? [[String: Any]] ?? [], materials = j["materials"] as? [[String: Any]] ?? [], textures = j["textures"] as? [[String: Any]] ?? [], images = j["images"] as? [[String: Any]] ?? []
        func view(_ i: Int) -> Data? {
            guard views.indices.contains(i), let n = views[i]["byteLength"] as? Int else { return nil }
            let o = bin + (views[i]["byteOffset"] as? Int ?? 0); return n >= 0 && o + n <= d.count ? d.subdata(in: o..<o + n) : nil
        }
        func floats(_ i: Int, _ n: Int) -> [Float]? {
            guard accessors.indices.contains(i), let v = accessors[i]["bufferView"] as? Int, let b = view(v), let count = accessors[i]["count"] as? Int, accessors[i]["componentType"] as? Int == 5126 else { return nil }
            let step = views[v]["byteStride"] as? Int ?? n * 4, at = accessors[i]["byteOffset"] as? Int ?? 0
            guard count > 0, at + (count - 1) * step + n * 4 <= b.count else { return nil }
            return b.withUnsafeBytes { p in (0..<count * n).map { p.loadUnaligned(fromByteOffset: at + $0 / n * step + $0 % n * 4, as: Float.self) } }
        }
        func whole(_ i: Int) -> [UInt32]? {
            guard accessors.indices.contains(i), let v = accessors[i]["bufferView"] as? Int, let b = view(v), let count = accessors[i]["count"] as? Int else { return nil }
            let kind = accessors[i]["componentType"] as? Int ?? 5125, at = accessors[i]["byteOffset"] as? Int ?? 0, z = kind == 5121 ? 1 : kind == 5123 ? 2 : 4
            guard at + count * z <= b.count else { return nil }
            return b.withUnsafeBytes { p in (0..<count).map { k in z == 1 ? UInt32(p[at + k]) : z == 2 ? UInt32(p.loadUnaligned(fromByteOffset: at + k * 2, as: UInt16.self)) : p.loadUnaligned(fromByteOffset: at + k * 4, as: UInt32.self) } }
        }
        let out = PhotoShape(); out.credit = (j["asset"] as? [String: Any])?["copyright"] as? String ?? ""
        var all: [F3] = [], tris: [SIMD3<UInt32>] = [], first = true, pictures: [Int: MTLTexture] = [:]
        let upright = D4x4(columns: (SIMD4(1, 0, 0, 0), SIMD4(0, 0, 1, 0), SIMD4(0, -1, 0, 0), SIMD4(0, 0, 0, 1))) // glTF has y up, the earth z
        func mesh(_ m: Int, _ world: D4x4) {
            for p in meshes[m]["primitives"] as? [[String: Any]] ?? [] where (p["mode"] as? Int ?? 4) == 4 {
                guard let at = p["attributes"] as? [String: Int] else { continue }
                var P: [Float] = [], U: [Float] = [], I: [UInt32] = []
                if let x = (p["extensions"] as? [String: Any])?["KHR_draco_mesh_compression"] as? [String: Any], let v = x["bufferView"] as? Int, let b = view(v), let ids = x["attributes"] as? [String: Int], let pos = ids["POSITION"] {
                    if box.draco == nil { box.draco = Draco(resources) }
                    guard let r = box.draco?.decode(b, position: pos, uv: ids["TEXCOORD_0"]) else { continue }
                    (P, U, I) = r
                } else {
                    guard let a = at["POSITION"], let q = floats(a, 3) else { continue }
                    P = q; U = at["TEXCOORD_0"].flatMap { floats($0, 2) } ?? []; I = (p["indices"] as? Int).flatMap(whole) ?? (0..<UInt32(q.count / 3)).map { $0 }
                }
                let n = P.count / 3; guard n > 0, I.count >= 3, !I.contains(where: { $0 >= n }) else { continue }
                func spot(_ i: Int) -> D3 { let q = world * SIMD4(Double(P[i * 3]), Double(P[i * 3 + 1]), Double(P[i * 3 + 2]), 1); return D3(q.x, q.y, q.z) }
                if first { first = false; out.centre = spot(n / 2); let l = Local(out.centre); out.up = l.up; out.east = l.east; out.north = l.north; out.height = l.alt }
                var v = [Float](); v.reserveCapacity(n * 5); let start = UInt32(all.count)
                for i in 0..<n { let q = F3(spot(i) - out.centre); v += [q.x, q.y, q.z, U.count > i * 2 + 1 ? U[i * 2] : 0, U.count > i * 2 + 1 ? U[i * 2 + 1] : 0]; if index { all.append(q) } }
                if index { for k in stride(from: 0, to: I.count - 2, by: 3) { tris.append(SIMD3(I[k] + start, I[k + 1] + start, I[k + 2] + start)) } }
                var picture: MTLTexture?
                if let m = p["material"] as? Int, materials.indices.contains(m), let t = ((materials[m]["pbrMetallicRoughness"] as? [String: Any])?["baseColorTexture"] as? [String: Any])?["index"] as? Int, textures.indices.contains(t), let s = textures[t]["source"] as? Int, images.indices.contains(s) {
                    if pictures[s] == nil, let v = images[s]["bufferView"] as? Int, let b = view(v) { pictures[s] = globe.makeTexture(b); out.bytes += pictures[s]?.allocatedSize ?? 0 }
                    picture = pictures[s]
                }
                guard let vb = device.makeBuffer(bytes: v, length: v.count * 4, options: .storageModeShared), let ib = device.makeBuffer(bytes: I, length: I.count * 4, options: .storageModeShared) else { continue }
                out.parts.append(.init(vertices: vb, indices: ib, count: I.count / 3 * 3, texture: picture)); out.bytes += vb.length + ib.length
            }
        }
        func node(_ i: Int, _ parent: D4x4, _ deep: Int) {
            guard nodes.indices.contains(i), deep < 16 else { return }
            let n = nodes[i]; var m = Self.matrix(n["matrix"]) ?? matrix_identity_double4x4
            if n["matrix"] == nil {
                let t = (n["translation"] as? [NSNumber])?.map(\.doubleValue) ?? [0, 0, 0], r = (n["rotation"] as? [NSNumber])?.map(\.doubleValue) ?? [0, 0, 0, 1], s = (n["scale"] as? [NSNumber])?.map(\.doubleValue) ?? [1, 1, 1]
                m = D4x4(simd_quatd(ix: r[0], iy: r[1], iz: r[2], r: r[3])) * D4x4(diagonal: SIMD4(s[0], s[1], s[2], 1)); m.columns.3 = SIMD4(t[0], t[1], t[2], 1)
            }
            let w = parent * m
            if let k = n["mesh"] as? Int, meshes.indices.contains(k) { mesh(k, w) }
            for c in n["children"] as? [Int] ?? [] { node(c, w, deep + 1) }
        }
        let scenes = j["scenes"] as? [[String: Any]] ?? [], top = scenes.isEmpty ? Array(nodes.indices) : scenes[clamp(j["scene"] as? Int ?? 0, 0, scenes.count - 1)]["nodes"] as? [Int] ?? []
        for i in top { node(i, place * upright, 0) }
        guard !out.parts.isEmpty else { return nil }
        if index { out.index(all, tris); out.bytes += all.count * 16 + tris.count * 24 }
        return out
    }

    // MARK: choosing

    /// The camera in Google's heights.
    func lift(_ p: D3) -> D3 { p + normalize(p) * shift }

    func select(eye real: D3, planes: [D3], pixelsPerRadian: Double, eyeAlt: Double, height: Double) {
        frame += 1; drawn.removeAll(keepingCapacity: true); wanted.removeAll(keepingCapacity: true)
        if root == nil { if state == .idle || state == .ready { state = .idle; ask() }; pending = 1; covered = false; return }
        let eye = lift(real), reach = sqrt(2 * Earth.a * max(eyeAlt, 5)) * 1.05 + 340_000
        let under = clamp(height * 1.4, 250, 12_000) // the ground below is needed for heights and landings even when the camera looks elsewhere
        func visit(_ t: PhotoTile, _ out: inout [PhotoTile]) -> Bool {
            let dist = max(t.distance(eye), 1)
            if dist > reach || (dist > under && t.outside(planes, eye)) { return true }
            t.used = frame
            let size = t.error * pixelsPerRadian / dist, has = t.url != nil && !t.nested
            if t.nested && !t.opened { if t.failed < 5 { wanted.append((t, size * 4)); return false }; return true }
            if !has { var all = true; for c in t.children where !visit(c, &out) { all = false }; return all }
            let split = size > detail && !t.children.isEmpty
            // Boxes far too coarse for this view are skipped on the way down.
            if t.shape == nil && t.failed < 5 && (!split || size < detail * 6) { wanted.append((t, size)) }
            if split {
                let mark = out.count; var all = true
                for c in t.children where !visit(c, &out) { all = false }
                if all { return true }
                if t.shape != nil { out.removeSubrange(mark...); out.append(t); return true }
                return false
            }
            if t.shape != nil { out.append(t); return true }
            return t.failed >= 5
        }
        var out: [PhotoTile] = []
        let whole = visit(root!, &out)
        drawn = out.sorted { $0.distance(eye) < $1.distance(eye) }
        covered = whole && !drawn.isEmpty
        let t = globe.now
        pending = wanted.count
        if inFlight < 24 { for (w, _) in wanted.sorted(by: { $0.1 > $1.1 }) where !w.busy && w.retry < t { load(w); if inFlight >= 24 { break } } }
        if frame % 30 == 0 && memory > 1100 << 20 {
            let old = held.filter { $0.used < frame - 60 }.sorted { $0.used < $1.used }; var gone = Set<ObjectIdentifier>()
            for h in old { if memory < 900 << 20 { break }; memory -= h.shape?.bytes ?? 0; h.shape = nil; gone.insert(ObjectIdentifier(h)) }
            held.removeAll { gone.contains(ObjectIdentifier($0)) }
        }
        if t > creditAt { creditAt = t + 0.5; lines = Self.credits(drawn.compactMap { $0.shape?.credit }) }
    }
    static func credits(_ all: [String]) -> String {
        var n: [String: Int] = [:]
        for c in all { for p in Set(c.split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) }) where !p.isEmpty { n[p, default: 0] += 1 } }
        return n.sorted { ($1.value, $0.key) < ($0.value, $1.key) }.map(\.key).joined(separator: "; ")
    }
    var credit: String { lines.applyingTransform(.stripDiacritics, reverse: false) ?? lines }

    // MARK: heights and collisions

    private func near(_ p: D3, _ gap: Double = 0) -> [PhotoShape] { drawn.compactMap { t in guard let s = t.shape, length(t.centre - p) < t.radius + 3000 + gap else { return nil }; return s } }
    /// Altitude of the surface under a point: the highest one that is not above it. With no height given, the very top.
    func ground(lon: Double, lat: Double, below: Double? = nil) -> Double? {
        let h = below ?? 0, p = lift(Earth.ecef(lon: lon, lat: lat, h: h)); var best: Double?, over: Double?
        for s in near(p) { s.surfaces(p) { d in if below == nil || d < 3 { best = max(best ?? d, d) } else { over = min(over ?? d, d) } } }
        return (best ?? over).map { $0 + h }
    }
    func wall(_ a: D3, _ b: D3) -> Bool { let p = lift(a), q = lift(b); return near(p, 50).contains { $0.wall(p, q) } }

    /// Compares Google's ground with the elevation data at points around the aircraft. Most points are not on roofs, so the lower middle is used.
    func settle(lon: Double, lat: Double, quick: Bool) {
        guard covered, globe.now > shiftAt else { return }
        shiftAt = globe.now + (quick ? 0.15 : 3)
        var gaps: [Double] = []
        for i in 0..<48 {
            let a = Double(i) * 137.5, r = 2500 * sqrt((Double(i) + 0.5) / 48), (x, y) = Earth.move(lon, lat, heading: a, by: r)
            globe.keepGround(lon: x, lat: y, level: 13)
            if let g = globe.ground(lon: x, lat: y), let s = ground(lon: x, lat: y) { gaps.append(s - g) }
        }
        guard gaps.count >= 8 else { return }
        let off = gaps.sorted()[gaps.count * 2 / 5]
        if quick || !settled { shift += off; if abs(off) < 0.5 { settled = true } } else { shift += clamp(off, -0.6, 0.6) }
    }
    var ready: Bool { covered && settled }
}
