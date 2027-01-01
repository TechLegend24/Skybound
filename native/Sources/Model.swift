// Aircraft shapes with their paint and moving parts. Reads the .glb files made by Tools/planes.swift.
import Foundation
import ImageIO
import Metal
import MetalKit
import simd

/// What the moving parts of an aircraft follow.
enum Drive: Int, CaseIterable {
    case one, gear, aileron, elevator, rudder, flaps, airbrake, throttle, power, spin, onGround, speed, altitude, heading, pitch, roll, night, time, inside, reverse
    /// Values for this moment. Controls run from -1 to 1, positions from 0 to 1, angles in degrees, speed in knots and height in feet.
    static func values(_ p: Aircraft, _ l: Local, spin: Double, night: Bool, time: Double, inside: Bool) -> [Float] {
        let a = p.attitude(l); return [1, p.gearPos, p.stick.y, p.stick.x, p.stick.z, p.flapPos, p.airbrake ? 1 : 0, p.throttle, p.glow, spin, p.onGround ? 1 : 0, p.ias * 1.94384, l.alt * 3.28084, a.heading, a.pitch, a.bank, night ? 1 : 0, time, inside ? 1 : 0, p.reverse].map(Float.init)
    }
    static func passing(gear: Double, spin: Double, night: Bool, time: Double, reverse: Double = 0) -> [Float] { var v = [Float](repeating: 0, count: allCases.count); for (d, x) in [(one, 1), (Drive.gear, gear), (throttle, 0.6), (power, 0.6), (Drive.spin, spin), (speed, 250), (Drive.night, night ? 1 : 0), (Drive.time, time), (Drive.reverse, reverse)] as [(Drive, Double)] { v[d.rawValue] = Float(x) }; return v }
}

/// One movement of a part, or a rule for showing it.
struct Move {
    /// When a part shows. Leaves compare two values.
    indirect enum Test { case all([Test]), any([Test]), not(Test), less(Signal, Signal), same(Signal, Signal), on(Signal)
        func holds(_ v: [Float]) -> Bool {
            switch self {
            case .all(let t): return t.allSatisfy { $0.holds(v) }
            case .any(let t): return t.contains { $0.holds(v) }
            case .not(let t): return !t.holds(v)
            case .less(let a, let b): return a.value(v) < b.value(v)
            case .same(let a, let b): return abs(a.value(v) - b.value(v)) < 1e-4
            case .on(let a): return abs(a.value(v)) > 1e-6
            }
        }
    }
    struct Signal { var drive = Drive.one, gain: Float = 1; func value(_ v: [Float]) -> Float { v[drive.rawValue] * gain } }
    enum Kind { case turn, slide, show(Test), fixed(float4x4) }
    var kind = Kind.turn, signal = Signal(), factor: Float = 1, offset: Float = 0, low = -Float.greatestFiniteMagnitude, high = Float.greatestFiniteMagnitude
    var table: [(Float, Float)] = [], axis = F3(0, 0, 1), centre = F3.zero

    func amount(_ v: [Float]) -> Float {
        let x = signal.value(v)
        guard let first = table.first, let last = table.last else { return clamp(x * factor + offset, low, high) }
        if x <= first.0 { return first.1 }; if x >= last.0 { return last.1 }
        let i = table.firstIndex { $0.0 > x }!, a = table[i - 1], b = table[i]; return a.1 + (b.1 - a.1) * (x - a.0) / max(b.0 - a.0, 1e-9)
    }
    func matrix(_ v: [Float]) -> float4x4 {
        switch kind {
        case .show: return matrix_identity_float4x4
        case .slide: var m = matrix_identity_float4x4; m.columns.3 = F4(axis * amount(v), 1); return m
        case .fixed(let m): return m
        case .turn:
            var m = float4x4(simd_quatf(angle: (amount(v) * .pi / 180).truncatingRemainder(dividingBy: 2 * .pi), axis: axis)); let c = m * F4(centre, 0); m.columns.3 = F4(centre - F3(c.x, c.y, c.z), 1); return m
        }
    }
}

final class Model {
    struct Part { let vertices, indices: MTLBuffer, count: Int, type: MTLIndexType, color: F4, metal, rough: Float, node: String
        var kind: Float = 0, skin = false, texture: MTLTexture? = nil, painted = false, moves: [Move] = [] // skin: vertices also carry a place in the texture. painted: our own paint, whose clear areas are glass
        /// Where this part is now, or nothing when it is hidden.
        func place(_ v: [Float]) -> float4x4? { Self.place(moves, v) }
        static func place(_ moves: [Move], _ v: [Float]) -> float4x4? {
            if moves.isEmpty { return matrix_identity_float4x4 }
            for m in moves { if case .show(let t) = m.kind, !t.holds(v) { return nil } }
            return moves.reduce(matrix_identity_float4x4) { $0 * $1.matrix(v) }
        }
    }
    var parts: [Part] = []
    var tip = F3.zero // the left wing tip
    private(set) var wheel: F3? // the lowest point of the left main wheels
    init(parts: [Part], tip: F3) { self.parts = parts; self.tip = tip }

    init(_ url: URL, _ device: MTLDevice) throws {
        let d = try Data(contentsOf: url)
        func u32(_ o: Int) -> Int { Int(d[o]) | Int(d[o + 1]) << 8 | Int(d[o + 2]) << 16 | Int(d[o + 3]) << 24 }
        let size = u32(12), bin = 20 + size + 8
        guard let j = try JSONSerialization.jsonObject(with: d.subdata(in: 20..<20 + size)) as? [String: Any],
              let accessors = j["accessors"] as? [[String: Any]], let views = j["bufferViews"] as? [[String: Any]], let nodes = j["nodes"] as? [[String: Any]],
              let meshes = j["meshes"] as? [[String: Any]], let materials = j["materials"] as? [[String: Any]] else { throw CocoaError(.fileReadCorruptFile) }
        func bytes(_ i: Int) -> (Data, Int, Int) {
            let a = accessors[i], v = views[a["bufferView"] as! Int], o = bin + (v["byteOffset"] as? Int ?? 0) + (a["byteOffset"] as? Int ?? 0)
            let kind = a["componentType"] as! Int, n = a["count"] as! Int, each = (kind == 5123 ? 2 : 4) * (["VEC3": 3, "VEC2": 2][a["type"] as! String] ?? 1)
            return (d.subdata(in: o..<o + n * each), n, kind)
        }
        let paint = url.deletingPathExtension().appendingPathExtension("png"), texture = FileManager.default.fileExists(atPath: paint.path) ? try Self.texture(paint, device) : nil
        func vector(_ x: Any?) -> F3 { let v = (x as? [NSNumber] ?? [0, 0, 0]).map(\.floatValue); return F3(v[0], v[1], v[2]) }
        for n in nodes {
            guard let mesh = n["mesh"] as? Int, let name = n["name"] as? String else { continue }
            let at = vector(n["translation"])
            let moves = ((n["extras"] as? [String: Any])?["moves"] as? [[String: Any]] ?? []).compactMap { m -> Move? in
                guard let drive = Drive.allCases.first(where: { "\($0)" == m["drive"] as? String }) else { return nil }
                return Move(kind: m["kind"] as? String == "slide" ? .slide : .turn, signal: .init(drive: drive), factor: (m["factor"] as! NSNumber).floatValue, offset: (m["offset"] as? NSNumber)?.floatValue ?? 0, axis: vector(m["axis"]), centre: vector(m["centre"]))
            }
            for p in meshes[mesh]["primitives"] as! [[String: Any]] {
                let a = p["attributes"] as! [String: Int], (pos, count, _) = bytes(a["POSITION"]!), (nor, _, _) = bytes(a["NORMAL"]!), uv = a["TEXCOORD_0"].map { bytes($0).0 }, (idx, ni, kind) = bytes(p["indices"] as! Int)
                var v = Data(capacity: count * 32)
                for i in 0..<count {
                    let q = pos.subdata(in: i * 12..<i * 12 + 12).withUnsafeBytes { b in F3(b.loadUnaligned(fromByteOffset: 0, as: Float.self), b.loadUnaligned(fromByteOffset: 4, as: Float.self), b.loadUnaligned(fromByteOffset: 8, as: Float.self)) } + at
                    withUnsafeBytes(of: (q.x, q.y, q.z)) { v.append(contentsOf: $0) }; v.append(nor.subdata(in: i * 12..<i * 12 + 12)); if let uv { v.append(uv.subdata(in: i * 8..<i * 8 + 8)) }
                    if q.x > tip.x, !name.hasPrefix("stab") { tip = q }
                    if name == "gearL", q.y < (wheel?.y ?? .infinity) { wheel = q }
                }
                let m = materials[p["material"] as! Int], pbr = m["pbrMetallicRoughness"] as! [String: Any], c = (pbr["baseColorFactor"] as! [NSNumber]).map(\.floatValue), painted = (m["extras"] as? [String: Any])?["paint"] as? Bool ?? false
                parts.append(Part(vertices: v.withUnsafeBytes { device.makeBuffer(bytes: $0.baseAddress!, length: v.count, options: .storageModeShared)! },
                                  indices: idx.withUnsafeBytes { device.makeBuffer(bytes: $0.baseAddress!, length: idx.count, options: .storageModeShared)! },
                                  count: ni, type: kind == 5123 ? .uint16 : .uint32, color: F4(c[0], c[1], c[2], c[3]),
                                  metal: (pbr["metallicFactor"] as? NSNumber)?.floatValue ?? 0, rough: (pbr["roughnessFactor"] as? NSNumber)?.floatValue ?? 1, node: name,
                                  skin: uv != nil, texture: painted ? texture : nil, painted: painted, moves: moves))
            }
        }
    }
    /// Makes a FlightGear aircraft ready to draw.
    convenience init(_ m: FlightGearModel, stand: [Move], _ queue: MTLCommandQueue) {
        var pictures: [URL: MTLTexture] = [:], parts: [Part] = [], tip = F3.zero, v = [Float](repeating: 0, count: Drive.allCases.count); v[0] = 1; v[Drive.gear.rawValue] = 1
        for p in m.pieces {
            var data: [Float] = [], index: [UInt32] = [], seen: [[Float]: UInt32] = [:]; data.reserveCapacity(p.v.count / 3); index.reserveCapacity(p.v.count / 8)
            for i in stride(from: 0, to: p.v.count, by: 8) { let k = Array(p.v[i..<i + 8]); if let q = seen[k] { index.append(q) } else { let q = UInt32(data.count / 8); seen[k] = q; index.append(q); data += k } }
            var t: MTLTexture?; if let u = p.texture { t = pictures[u] ?? Self.picture(u, queue); pictures[u] = t }
            guard !index.isEmpty, let a = queue.device.makeBuffer(bytes: data, length: data.count * 4, options: .storageModeShared), let b = queue.device.makeBuffer(bytes: index, length: index.count * 4, options: .storageModeShared) else { continue }
            let moves = stand + p.moves; if let q = Part.place(moves, v) { for i in stride(from: 0, to: data.count, by: 8) { let r = q * F4(data[i], data[i + 1], data[i + 2], 1); if r.x > tip.x { tip = F3(r.x, r.y, r.z) } } }
            parts.append(Part(vertices: a, indices: b, count: index.count, type: .uint32, color: p.color, metal: 0.05, rough: p.color.w < 0.9 ? 0.05 : clamp(0.75 - p.shine / 220, 0.25, 0.75), node: "", skin: true, texture: t, moves: moves))
        }
        self.init(parts: parts, tip: tip)
    }
    static func picture(_ url: URL, _ queue: MTLCommandQueue) -> MTLTexture? {
        if url.pathExtension.lowercased() == "dds" { return nil } // packed upside down, so the plain colour looks better
        guard let d = try? Data(contentsOf: url) else { return nil }
        let sgi = SGIPicture.read(d); if sgi == nil, let t = try? texture(url, queue.device) { return t }
        guard let p = sgi.map({ (w: $0.w, h: $0.h, rgba: $0.rgba) }) ?? redrawn(d) else { return nil }
        let x = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm_srgb, width: p.w, height: p.h, mipmapped: true); x.usage = .shaderRead
        guard let t = queue.device.makeTexture(descriptor: x) else { return nil }
        t.replace(region: MTLRegionMake2D(0, 0, p.w, p.h), mipmapLevel: 0, withBytes: p.rgba, bytesPerRow: p.w * 4)
        if t.mipmapLevelCount > 1, let c = queue.makeCommandBuffer(), let b = c.makeBlitCommandEncoder() { b.generateMipmaps(for: t); b.endEncoding(); c.commit() }
        return t
    }
    /// Metal's loader refuses pictures that use a table of colours, so draw those into a plain one.
    private static func redrawn(_ d: Data) -> (w: Int, h: Int, rgba: [UInt8])? {
        guard let s = CGImageSourceCreateWithData(d as CFData, nil), let i = CGImageSourceCreateImageAtIndex(s, 0, nil), i.width <= 8192, i.height <= 8192 else { return nil }
        var out = [UInt8](repeating: 0, count: i.width * i.height * 4)
        let ok = out.withUnsafeMutableBytes { b -> Bool in
            guard let c = CGContext(data: b.baseAddress, width: i.width, height: i.height, bitsPerComponent: 8, bytesPerRow: i.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            c.draw(i, in: CGRect(x: 0, y: 0, width: i.width, height: i.height)); return true
        }
        guard ok else { return nil }
        for k in stride(from: 0, to: out.count, by: 4) where out[k + 3] > 0 && out[k + 3] < 255 { for c in 0..<3 { out[k + c] = UInt8(min(255, Int(out[k + c]) * 255 / Int(out[k + 3]))) } }
        return (i.width, i.height, out)
    }
    static func texture(_ url: URL, _ device: MTLDevice) throws -> MTLTexture {
        try MTKTextureLoader(device: device).newTexture(URL: url, options: [.SRGB: true, .generateMipmaps: true, .textureUsage: MTLTextureUsage.shaderRead.rawValue, .textureStorageMode: MTLStorageMode.private.rawValue])
    }
}
