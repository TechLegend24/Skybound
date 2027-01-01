// The inside of the cockpit as it is flown: the room from Rooms.swift, with its hands, lamps, controls and live screens.
import Foundation
import Metal
import simd

final class Cockpit {
    /// One thing to draw. kind: as in Stuff.
    struct Piece { var part: Model.Part, u: ModelU }
    private struct Room { var fixed: [Model.Part], moving: [(parts: [Model.Part], way: Moving.Way)], hands: [(what: Int, face: Face, r: Float)], lamps: [(what: Int, face: Face, w: Float, h: Float)], slots: [Screens.Slot], open: Float, art: MTLTexture? }
    private var rooms: [String: Room] = [:], order: [String] = [], now = "", due = -1.0
    private let device: MTLDevice, queue: MTLCommandQueue
    private lazy var screens = Screens(device)
    private lazy var long: [Model.Part] = hand(wide: 0.026)
    private lazy var short: [Model.Part] = hand(wide: 0.055)
    private lazy var hub: [Model.Part] = { var k = Shell(); k.turned(.black, Face(F3.zero), [(0.13, 0), (0.12, 0.10), (0.09, 0.13), (0, 0.13)], sides: 20); return k.parts(device) }()
    private lazy var lamp: [Model.Part] = { var k = Shell(); k.flat(Stuff(1, 1, 1, rough: 0.3, kind: .lamp), [F3(-0.5, -0.5, 0), F3(0.5, -0.5, 0), F3(0.5, 0.5, 0), F3(-0.5, 0.5, 0)]); return k.parts(device) }()
    init(_ d: MTLDevice, _ q: MTLCommandQueue) { device = d; queue = q }

    private func hand(wide w: Float) -> [Model.Part] { // for a dial of radius 1
        var k = Shell(); let paint = Stuff(0xf4f4ee, rough: 0.5), far: Float = w > 0.04 ? 0.56 : 0.86, f = Face(F3.zero), z: Float = w > 0.04 ? 0.05 : 0.08
        k.flat(paint, [f.at(-w, -0.02, z), f.at(w, -0.02, z), f.at(w * (w > 0.04 ? 1.4 : 0.7), far * 0.8, z), f.at(0, far, z), f.at(-w * (w > 0.04 ? 1.4 : 0.7), far * 0.8, z)]); k.flat(.black, [f.at(-w * 1.3, -0.24, z), f.at(w * 1.3, -0.24, z), f.at(w, -0.02, z), f.at(-w, -0.02, z)]); return k.parts(device)
    }
    private func room(_ s: Spec) -> Room {
        if let r = rooms[s.key] { return r }
        let r = make(s); keep(r, s.key); return r
    }
    private func keep(_ r: Room, _ key: String) {
        guard rooms[key] == nil else { return }
        if order.count >= 2 { rooms[order.removeFirst()] = nil } // the printed sheets are large, so only two are kept
        rooms[key] = r; order.append(key)
    }
    private var warming = ""
    /// Builds the cockpit of an aircraft off the main thread, so that it is there when the view changes.
    func warm(_ s: Spec) {
        guard rooms[s.key] == nil, warming != s.key else { return }
        warming = s.key; DispatchQueue.global(qos: .userInitiated).async { [self] in let r = make(s); DispatchQueue.main.async { [self] in keep(r, s.key); if warming == s.key { warming = "" } } }
    }
    private func make(_ s: Spec) -> Room {
        let b = Builder.room(s), art = b.press.print(device, queue); if b.press.full { print("cockpit: no room left on the printed sheet for \(s.key)") }
        return Room(fixed: b.k.parts(device, art: art), moving: b.moving.map { ($0.shape.parts(device, art: art), $0.way) }, hands: b.hands, lamps: b.lamps, slots: b.slots, open: b.open, art: art)
    }
    static func columns(_ x: F3, _ y: F3, _ z: F3, _ o: F3) -> float4x4 { float4x4(F4(x, 0), F4(y, 0), F4(z, 0), F4(o, 1)) }

    /// Everything to draw. base places the aircraft; glow: how bright screens and lamps are.
    func parts(_ p: Aircraft, _ base: float4x4, _ r: Readout, glow: Float, night: Float, wait: Bool) -> [Piece] {
        let m = room(p.spec); if now != p.spec.key { now = p.spec.key; screens?.use(m.slots); due = -1 }
        if !m.slots.isEmpty, wait || r.time > due || r.time < due - 1 { due = r.time + 0.045; screens?.update(r, wait: wait || due < 0.1) }
        var at = matrix_identity_float4x4; at.columns.3 = F4(F3(p.spec.eye), 1); let home = base * at; var out: [Piece] = []; out.reserveCapacity(80)
        func put(_ list: [Model.Part], _ t: float4x4) { for var q in list { let k = Stuff.Kind(rawValue: q.kind) ?? .plain; if k == .screen { q.texture = screens?.texture }; out.append(Piece(part: q, u: ModelU(model: t, color: F4(q.color.x, q.color.y, q.color.z, k == .print ? night : glow), pbr: F4(q.metal, q.rough, m.open, q.kind)))) } }
        put(m.fixed, home)
        let x = F3(1, 0, 0), y = F3(0, 1, 0), z = F3(0, 0, 1)
        for q in m.moving {
            var t = matrix_identity_float4x4
            switch q.way {
            case .stick(let foot): let l = F3(Float(-p.stick.y), 0, Float(-p.stick.x)) * 0.20; t = Self.columns(x, F3(l.x, 1, l.z), z, -l * foot)
            case .yoke(let c): // turned, and pushed or pulled
                let a = Float(-p.stick.y) * 0.95, h = F3(-c.x, c.y, c.z), u = x * cos(a) - y * sin(a), v = y * cos(a) + x * sin(a); t = Self.columns(u, v, z, h - u * h.x - v * h.y - z * h.z + z * (Float(-p.stick.x) * 0.055))
            case .lever(let c): let push = Float(p.throttle - 0.5) * 0.85; t = Self.columns(x, F3(0, 1, push), z, F3(0, 0, -push * c.y))
            case .gear: t.columns.3 = F4(0, p.gear ? -0.017 : 0.017, 0, 1)
            case .flaps: t.columns.3 = F4(0, 0, 0.065 - 0.13 * Float(p.flaps), 1)
            }
            put(q.parts, home * t)
        }
        let feet = r.alt, most = p.spec.id == "prop" ? 2000.0 : 6000
        for q in m.hands {
            func turn(_ deg: Double, _ list: [Model.Part]) { put(list, home * q.face.turned(Float(deg)).matrix(q.r)) }
            switch q.what {
            case 0: turn(-135 + 270 * clamp(r.ias / Builder.scale(p.spec).top, 0, 1), long)
            case 2: turn(feet.truncatingRemainder(dividingBy: 10_000) * 0.036, short); turn(feet.truncatingRemainder(dividingBy: 1000) * 0.36, long)
            case 4: turn(-90 + clamp(r.climb / most, -1, 1) * 140, long)
            case 5: turn(-135 + 270 * (p.spec.id == "prop" ? 0.26 + 0.64 * r.power : r.power), long)
            case 6: turn(-135 + 270 * r.fuel, long)
            case 7: turn(-135 + 270 * clamp((r.g + 3) / 12, 0, 1), long)
            case 8: turn(-135 + 270 * (0.42 + 0.36 * r.power + 0.1 * r.boost), long)
            default: turn(-135 + 270 * (0.42 + 0.18 * r.power), long)
            }
            turn(0, hub)
        }
        // Lamps: three for the wheels, then stall, little fuel, turbo and the autopilot.
        let off = F3(0.030, 0.032, 0.034), wheels = r.gear > 0.99 ? F3(0.08, 1.2, 0.22) : r.gear > 0.01 ? F3(1.4, 0.55, 0.05) : off
        for q in m.lamps {
            let c: F3 = q.what < 3 ? wheels : q.what == 3 ? (r.stall ? F3(1.8, 0.08, 0.04) : off) : q.what == 4 ? (r.fuel < 0.2 ? F3(1.5, 0.6, 0.05) : off) : q.what == 5 ? (r.boost > 0.05 ? F3(0.2, 0.9, 1.5) : off) : r.auto ? F3(0.10, 1.1, 0.35) : off
            let f = q.face.matrix(), t = home * f * float4x4(diagonal: F4(q.w, q.h, 1, 1)); for part in lamp { out.append(Piece(part: part, u: ModelU(model: t, color: F4(c, glow), pbr: F4(0, 0.3, m.open, Stuff.Kind.lamp.rawValue)))) }
        }
        return out
    }
}
