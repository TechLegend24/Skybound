// The instruments, drawn as one batch of shapes and letters on the graphics chip.
import AppKit
import CoreText
import Metal
import QuartzCore
import simd

struct HudVertex { var pos, uv: SIMD2<Float>; var color, param: F4 }
struct HudBatch { var vertices: [HudVertex] = [], texture: MTLTexture?, clip = F4.zero, scale: Float = 1 }

func formatTime(_ t: Double) -> String { String(format: "%d:%05.2f", Int(t) / 60, t.truncatingRemainder(dividingBy: 60)) }

struct HudData {
    var metric = false, ias = 0.0, alt = 0.0, agl = 0.0, climb = 0.0, heading = 0.0, pitch = 0.0, bank = 0.0, g = 1.0, throttle = 0.0, power = 0.0, boost = 0.0, charge = 1.0
    var tas = 0.0, mach = 0.0 // true speed in metres a second, shown when it is far from what the dial says
    var near = false, sun = D3(0, 0, 1) // near: the small map shows the country below, not the whole Earth; sun: which way it is
    var taxi: Double? // how fast it rolls, in metres a second, while the throttle sets a steady speed
    var plainMap = false // no other company's pictures beside Google's
    var fuel: Double?, reach = 0.0 // reach: how far that goes, in metres
    var gearFixed = false, gearDown = true, gearMoving = false, flaps = 0.0, brake = false, onGround = false, cockpit = false, pixelsPerDegree = 10.0
    var alpha = 0.0, beta = 0.0, warning = ""
    var kind = "" // which aircraft, for its own instruments
    struct Race { var time = 0.0, next = 0, total = 0, best: Double?, target: Target? }
    struct Target { var x = 0.0, y = 0.0, z = 0.0, dist = 0.0, size = 0.0 }
    var race: Race?
    struct Quest { var title = "", lines: [String] = [], time = 0.0, target: Target?, timed = false }
    var quest: Quest?
    /// A step of the tutorial. A class, as this structure is copied a lot and every string in it slows the compiler down.
    final class Card { var title = "", text = "", more = "", done = 0.0, foot = "", urgent = false; init(title: String, done: Double, foot: String) { self.title = title; self.done = done; self.foot = foot } }
    var card: Card?
    var stats: [(String, String)] = []
    struct Field { var name = "", heading = 0.0, dist = 0.0, bearing = 0.0, length = 0.0, x = 0.0, y = 0.0, z = 0.0 // x, y: where it is on screen, -1 to 1
        var out = 0.0, right = 0.0, high = 0.0, reach = 0.0, lined = false, steep = false // metres to go, right of the centreline, above the path
        var line: [SIMD2<Double>] = [], gates: [[F3]] = [], edges: [(F3, F3)] = []
        var active = false, coach = Coach(), cue = Coach.Cue(text: ""), across = 0.0, mark: [(F3, F3)] = [], touch: F3?, safe = false, slick = "" } // across: wind from the right, metres a second
    struct Port { var name, number: String, dist, off, turn, length: Double, lined, chosen: Bool, at: SIMD2<Double>, screen: F3 } // off: degrees from the nose to the airport; turn: to the runway's direction
    var sights: [(name: String, screen: F3, dist: Double)] = [], others: [SIMD2<Double>] = []
    var mates: [(name: String, screen: F3, dist: Double, at: SIMD2<Double>)] = [] // other players
    var dim = 0.0 // how dark it goes before the eyes under heavy g
    var pace = "" // Infinity's Mach number
    var ports: [Port] = [], pad = false, holding = false, auto = false, yours = false, haste = 1, wind: (from: Double, speed: Double)?
    var field: Field?, strips: [Strip] = [], chosen: Strip?
    var lon = 0.0, lat = 0.0, rings: [Ring] = [], nextRing = 0
    var big = false, level = 11.0, places: [(name: String, at: SIMD2<Double>)] = [], finds: [(name: String, at: SIMD2<Double>)] = [], stops: [(name: String, at: SIMD2<Double>)] = [], way: [SIMD2<Double>] = []
}

final class Hud {
    static func rgb(_ h: Int, _ a: Float = 1) -> F4 { F4(Float(h >> 16 & 255) / 255, Float(h >> 8 & 255) / 255, Float(h & 255) / 255, a) }
    static let mate = rgb(0xe6d2ff), sky = rgb(0x7fdcff), paper = rgb(0xf4f7f2), orange = rgb(0xff7a3d), shade = rgb(0x08101a, 0.5)
    enum Align { case left, center, right }

    private struct Glyph { var fill, edge: F4, size: SIMD2<Float> }
    private struct Font { var glyphs: [Character: Glyph] = [:], advance: Float = 0, pad: Float = 0 }
    private var fonts: [Int: Font] = [:], atlas: MTLTexture?, scale: Float = 0
    private let device: MTLDevice, globe: Globe
    private var v: [HudVertex] = [], tags: [(x: Double, y: Double, half: Double)] = []
    /// Where a label can go without covering one already placed: at y, or a line or more higher.
    private var style = Style(), peak = 1.0, low = 1.0, peakOf = ""
    private func clear(_ str: String, _ x: Double, _ y: Double, _ size: Double = 12) -> Double {
        let half = Double(str.count) * size * 0.31 + 5; var y = y
        while let t = tags.first(where: { abs($0.x - x) < $0.half + half && abs($0.y - y) < 15 }) { y = t.y - 16 }
        tags.append((x, y, half)); return y
    }
    init(device: MTLDevice, globe: Globe) { self.device = device; self.globe = globe }

    /// A part of the window taken by instruments, which names floating over the world keep off.
    struct Panel { var x0, y0, x1, y1: Double }
    private var panels: [Panel] = []
    /// How much of a floating label shows: all of it in the open, fading over the last few points before a panel, nothing once it would touch one.
    static func veil(_ panels: [Panel], x: Double, y: Double, half: Double, tall: Double = 8, fade: Double = 30) -> Double {
        var a = 1.0
        for p in panels {
            let dx = max(p.x0 - (x + half), (x - half) - p.x1, 0), dy = max(p.y0 - (y + tall), (y - tall) - p.y1, 0)
            a = min(a, clamp((hypot(dx, dy) - 2) / fade, 0, 1)); if a <= 0 { return 0 }
        }
        return a * a * (3 - 2 * a)
    }
    /// Where the instruments are now, all of them a little generous.
    static func panels(_ d: HudData, _ w: Double, _ h: Double, map: Area) -> [Panel] {
        let cx = w / 2, cy = h / 2, tapeH = min(300, h - 540), off = min(w * 0.33, 420), compass = min(420, w * 0.4) / 2 + 18, landing = d.field?.active ?? false
        var out = [Panel(x0: cx - compass, y0: 0, x1: cx + compass, y1: 80), Panel(x0: 0, y0: h - 34, x1: w, y1: h)]
        if tapeH > 40 {
            out.append(Panel(x0: cx - off - 104, y0: cy - tapeH / 2 - 8, x1: cx - off + 4, y1: cy + tapeH / 2 + 48))
            if !d.big { out.append(Panel(x0: cx + off - 4, y0: cy - tapeH / 2 - 28, x1: cx + off + 112, y1: cy + tapeH / 2 + 28)); if d.agl < 762 { out.append(Panel(x0: cx + off + 4, y0: cy + tapeH / 2 + 28, x1: cx + off + 180, y1: cy + tapeH / 2 + 48)) } }
        }
        if let f = d.field { out.append(Panel(x0: 14, y0: 14, x1: f.active ? 560 : 440, y1: 82)) } // the guidance to the runway
        if shows(d) { out.append(Panel(x0: 14, y0: 86, x1: 424, y1: 112 + Double(d.ports.count) * 38)) }
        if d.race != nil { out.append(Panel(x0: 14, y0: 14, x1: 230, y1: 106)) }
        if let q = d.quest { let y = q.timed ? 14.0 : d.field == nil ? 14 : 86; out.append(Panel(x0: 14, y0: y, x1: 28 + Double(([q.title] + q.lines).map(\.count).max() ?? 0) * 9, y1: (q.timed ? 104 : y + 48) + Double(q.lines.count) * 20)) }
        if d.card != nil { out.append(Panel(x0: cx - 300, y0: 116, x1: cx + 300, y1: 232)) }
        if !d.stats.isEmpty { out.append(Panel(x0: w - 286, y0: 20, x1: w - 24, y1: 38 + Double(d.stats.count) * 18)) }
        out.append(Panel(x0: 14, y0: h - 44 - Hud.statusTall(d), x1: 192, y1: h)) // power, fuel, gear and flaps
        if landing { out.append(Panel(x0: 200, y0: h - 226, x1: 600, y1: h)) } else if !d.cockpit { out.append(Panel(x0: 200, y0: h - 150, x1: 306, y1: h)) }
        if let c = cluster(d, w, h) { out.append(c) }
        out.append(Panel(x0: map.x - map.hw - 4, y0: map.y - map.hh - 4, x1: map.x + map.hw + 4, y1: map.y + map.hh + 4))
        return out
    }
    /// Whether the list of the closest airports is up. It is out of the way for the landing itself.
    static func shows(_ d: HudData) -> Bool { !d.ports.isEmpty && !high(d) && !(d.field.map { $0.active && $0.lined && $0.dist < 6000 } ?? false) }
    /// High up with no runway being flown to: the list of airports and the boxes in the sky are only in the way.
    static func high(_ d: HudData) -> Bool { d.agl > 3000 && !(d.field?.active ?? false) }
    static func statusTall(_ d: HudData) -> Double { d.fuel == nil ? 92 : 128 }
    /// The glass that instruments sit on.
    private func glass(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ a: Float = 0.52) { box(x, y, w, h, Self.rgb(0x0a1420, a), round: 10) }
    /// A name over something in the world. Gives how much of it shows, for whatever is drawn with it.
    @discardableResult private func float(_ str: String, _ x: Double, _ y: Double, _ size: Double, _ c: F4) -> Float {
        let half = Double(str.count) * size * 0.31 + 5
        guard Self.veil(panels, x: x, y: y, half: half) > 0 else { return 0 }
        let at = clear(str, x, y, size), a = Float(Self.veil(panels, x: x, y: at, half: half)); if a <= 0 { return 0 }
        text(str, x, at, Int(size), .center, F4(c.x, c.y, c.z, c.w * a)); return a
    }

    /// How many letters are missing at any size on a screen of this sharpness, for the tests.
    func lacking(_ s: Float) -> Int { build(s); return fonts.values.reduce(0) { $0 + Self.letters - $1.glyphs.count } + (10 - fonts.count) * Self.letters }
    private static let letters = 106 // how many different ones build() draws
    /// Draws every letter once at each size used, sharp for this screen.
    private func build(_ s: Float) {
        scale = s; fonts = [:]
        let W = 2048, sizes = [11, 12, 13, 14, 15, 17, 18, 19, 24, 30], chars = (32...126).map { Character(UnicodeScalar($0)!) } + ["°", "−", "·", "©", "←", "↑", "→", "↓", "–", "Č", "Ú"]
        func face(_ size: Int) -> (font: NSFont, adv: Float, pad: Float, cw: Int, ch: Int) {
            let font = NSFont.monospacedSystemFont(ofSize: CGFloat(Float(size) * s), weight: size == 11 ? .regular : size >= 17 ? .bold : .semibold)
            let adv = Float(("0" as NSString).size(withAttributes: [.font: font]).width), pad = (3 * s).rounded(.up)
            return (font, adv, pad, Int(adv + pad * 2) + 1, Int(Float(font.ascender - font.descender) + pad * 2) + 1)
        }
        // As tall as all the letters need. A sharper screen needs far more, and letters that do not fit would be left out of words.
        let H = sizes.reduce(0) { sum, size in let f = face(size), across = W / f.cw; return sum + (chars.count * 2 + across - 1) / across * f.ch }
        guard let c = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return }
        c.setFillColor(gray: 0, alpha: 1); c.fill(CGRect(x: 0, y: 0, width: W, height: H))
        c.setAllowsFontSmoothing(false)
        var x = 0, y = 0
        for size in sizes {
            let (font, adv, pad, cw, ch) = face(size)
            var f = Font(advance: adv / s, pad: pad / s)
            for k in chars {
                var uv: [F4] = []
                for edge in [false, true] {
                    if x + cw > W { x = 0; y += ch }
                    guard y + ch <= H else { break }
                    let line = CTLineCreateWithAttributedString(NSAttributedString(string: String(k), attributes: [.font: font, .foregroundColor: NSColor.white,
                        .strokeColor: NSColor.white, .strokeWidth: edge ? -(300 / size) : 0]))
                    c.textPosition = CGPoint(x: CGFloat(Float(x) + pad), y: CGFloat(H - y - ch) + CGFloat(pad) - font.descender)
                    CTLineDraw(line, c)
                    uv.append(F4(Float(x) / Float(W), Float(y) / Float(H), Float(x + cw) / Float(W), Float(y + ch) / Float(H)))
                    x += cw
                }
                if uv.count == 2 { f.glyphs[k] = Glyph(fill: uv[0], edge: uv[1], size: SIMD2(Float(cw) / s, Float(ch) / s)) }
            }
            x = 0; y += ch
            fonts[size] = f
        }
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r8Unorm, width: W, height: H, mipmapped: false)
        atlas = device.makeTexture(descriptor: d)
        atlas?.replace(region: MTLRegionMake2D(0, 0, W, H), mipmapLevel: 0, withBytes: c.data!, bytesPerRow: W)
    }

    // MARK: shapes

    private func quad(_ p: [SIMD2<Float>], _ uv: [SIMD2<Float>], _ c: F4, _ param: F4) { for i in [0, 1, 2, 1, 3, 2] { v.append(HudVertex(pos: p[i], uv: uv[i], color: c, param: param)) } }
    private func box(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ c: F4, round r: Double = 0) {
        let p = [SIMD2(Float(x), Float(y)), SIMD2(Float(x + w), Float(y)), SIMD2(Float(x), Float(y + h)), SIMD2(Float(x + w), Float(y + h))]
        let u = Float(w / 2), k = Float(h / 2)
        quad(p, [SIMD2(-u, -k), SIMD2(u, -k), SIMD2(-u, k), SIMD2(u, k)], c, r > 0 ? F4(6, u, k, Float(r)) : F4(0, 0, 0, 0))
    }
    private func stroke(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double, _ half: Float, _ c: F4) {
        let a = SIMD2(Float(x0), Float(y0)), b = SIMD2(Float(x1), Float(y1)), d = b - a, l = max(length(d), 0.001), n = SIMD2(-d.y, d.x) / l, w = half + 1
        quad([a + n * w, b + n * w, a - n * w, b - n * w], [SIMD2(w, 0), SIMD2(w, 1), SIMD2(-w, 0), SIMD2(-w, 1)], c, F4(2, half, 0, 0))
    }
    private func line(_ p: Double...) {
        for i in stride(from: 0, to: p.count, by: 4) { stroke(p[i], p[i + 1], p[i + 2], p[i + 3], 1.9, F4(0.03, 0.06, 0.1, 0.35)) }
        for i in stride(from: 0, to: p.count, by: 4) { stroke(p[i], p[i + 1], p[i + 2], p[i + 3], 0.8, style.ink) }
    }
    private func ring(_ x: Double, _ y: Double, _ r: Double, _ half: Float, _ c: F4) {
        let e = Float(r) + half + 2, o = SIMD2(Float(x), Float(y)), k = [SIMD2<Float>(-e, -e), SIMD2(e, -e), SIMD2(-e, e), SIMD2(e, e)]
        quad(k.map { $0 + o }, k, c, F4(3, half, Float(r), 0))
    }
    private func triangle(_ a: SIMD2<Float>, _ b: SIMD2<Float>, _ c: SIMD2<Float>, _ col: F4) { for p in [a, b, c] { v.append(HudVertex(pos: p, uv: .zero, color: col, param: .zero)) } }
    func text(_ str: String, _ x: Double, _ y: Double, _ size: Int = 15, _ align: Align = .left, _ color: F4 = Hud.paper) {
        guard let f = fonts[size], let h = f.glyphs["0"]?.size.y else { return }
        let w = Float(str.count) * f.advance
        // Whole pixels keep letters crisp.
        let x0 = ((Float(x) - (align == .left ? 0 : align == .center ? w / 2 : w)) * scale).rounded() / scale, y0 = ((Float(y) - h / 2) * scale).rounded() / scale
        for edge in [true, false] {
            var px = x0
            for ch in str {
                if ch != " ", let g = f.glyphs[ch] {
                    let a = SIMD2(px - f.pad, y0), b = a + g.size, t = edge ? g.edge : g.fill
                    quad([a, SIMD2(b.x, a.y), SIMD2(a.x, b.y), b], [SIMD2(t.x, t.y), SIMD2(t.z, t.y), SIMD2(t.x, t.w), SIMD2(t.z, t.w)], edge ? F4(0.03, 0.06, 0.1, 0.55) : color, F4(1, 0, 0, 0))
                }
                px += f.advance
            }
        }
    }

    // MARK: each aircraft's own

    /// How one aircraft's instruments look: the colour of its markings, its highlight and glass, the corners, and what sits at the bottom.
    struct Style { var name = "", ink = Hud.paper, accent = Hud.orange, back = Hud.rgb(0x0a1420), round = 10.0, panel = Cluster.glass, engines = 1, red = 27.0 }
    /// Small aircraft screens, war-time dials, fighter, airliner engine arcs, and very fast.
    enum Cluster { case glass, dials, combat, engines, speed }
    static func style(_ kind: String) -> Style {
        func s(_ name: String, _ ink: Int, _ accent: Int, _ back: Int, _ round: Double, _ panel: Cluster, _ engines: Int = 1, _ red: Double = 27) -> Style { Style(name: name, ink: rgb(ink), accent: rgb(accent), back: rgb(back), round: round, panel: panel, engines: engines, red: red) }
        switch kind {
        case "prop": return s("PROP PLANE", 0xf2f5f8, 0xff8a3d, 0x0a1420, 10, .glass)
        case "c172": return s("CESSNA 172", 0xffffff, 0x35e0e8, 0x10161e, 4, .glass, 1, 27)
        case "sr22": return s("CIRRUS SR22", 0xffffff, 0xff5fd2, 0x0d0f1c, 14, .glass, 1, 27)
        case "extra": return s("EXTRA 300", 0xffffff, 0xffe14a, 0x1c0d12, 6, .glass, 1, 27)
        case "spit": return s("SPITFIRE IX", 0xf0e2bd, 0xd9a441, 0x18140c, 3, .dials, 1, 30)
        case "p51": return s("P-51 MUSTANG", 0xe8efd8, 0xf2c14e, 0x11170f, 3, .dials, 1, 30)
        case "jet": return s("FIGHTER JET", 0x9dffb0, 0x9dffb0, 0x06140c, 2, .combat)
        case "f16": return s("F-16 FALCON", 0x7dff8a, 0xd8ff7d, 0x04120a, 0, .combat)
        case "f18": return s("F/A-18 HORNET", 0x8dffd0, 0xffd45c, 0x04141a, 0, .combat, 2)
        case "f15": return s("F-15 EAGLE", 0xc8ff6a, 0xffb347, 0x101404, 0, .combat, 2)
        case "f22": return s("F-22 RAPTOR", 0x9fe8ff, 0x58ffc9, 0x050b14, 0, .combat, 2)
        case "airliner": return s("AIRLINER", 0xf2f5f8, 0x57e389, 0x0a1420, 10, .engines, 2)
        case "a320": return s("A320", 0xf2fff4, 0x45f06a, 0x0b1116, 5, .engines, 2)
        case "a388": return s("A380", 0xf2fff4, 0x45f06a, 0x101522, 12, .engines, 4)
        case "b738": return s("737-800", 0xffffff, 0xff66e0, 0x14110d, 3, .engines, 2)
        case "b744": return s("747-400", 0xffffff, 0xff66e0, 0x17130e, 5, .engines, 4)
        case "b77w": return s("777-300ER", 0xffffff, 0xff66e0, 0x0c1320, 8, .engines, 2)
        case "b789": return s("787-9", 0xffffff, 0x66d9ff, 0x081024, 14, .engines, 2)
        case "conc": return s("CONCORDE", 0xfff1d6, 0xffa53d, 0x1a1008, 3, .engines, 4)
        case "sr71": return s("SR-71", 0xffc46b, 0xff6a3d, 0x140804, 2, .speed, 2)
        case "hyper": return s("HYPERSONIC", 0xffd9c2, 0xff7a45, 0x1a0b10, 16, .speed, 2)
        case "endless": return s("INFINITY", 0xe6d6ff, 0xb18cff, 0x100a24, 16, .speed, 2)
        default: return Style()
        }
    }
    static func faded(_ c: F4, _ a: Float) -> F4 { F4(c.x, c.y, c.z, a) }
    /// Where the aircraft's own panel goes: bottom middle, where there is room for it.
    static func cluster(_ d: HudData, _ w: Double, _ h: Double) -> Panel? {
        guard !d.kind.isEmpty, !d.big, h >= 640 else { return nil }
        let half = 170.0, x = w / 2
        guard x - half > ((d.field?.active ?? false) ? 608 : d.cockpit ? 200 : 312), x + half < w - 220 else { return nil }
        return Panel(x0: x - half, y0: h - 150, x1: x + half, y1: h - 46)
    }
    private func gauge(_ x: Double, _ y: Double, _ r: Double, _ part: Double, _ value: String, _ name: String, red: Bool = false) {
        let from = 140.0, sweep = 260.0, p = clamp(part, 0, 1)
        func at(_ a: Double, _ k: Double) -> (Double, Double) { (x + cos(a * rad) * k, y + sin(a * rad) * k) }
        for i in 0...26 { let t = Double(i) / 26, a = from + sweep * t, q = at(a, r), o = at(a, r - (i % 13 == 0 ? 7 : 4)); stroke(q.0, q.1, o.0, o.1, 0.7, t > 0.88 ? Self.rgb(0xff5a4a) : t <= p ? style.accent : Self.faded(style.ink, 0.45)) }
        let tip = at(from + sweep * p, r - 9); stroke(x, y, tip.0, tip.1, 1.4, red ? Self.rgb(0xff5a4a) : style.ink); ring(x, y, 2.5, 1.5, style.accent)
        text(value, x, y + r * 0.52, 13, .center, red ? Self.rgb(0xff5a4a) : style.ink); text(name, x, y + r + 5, 11, .center, Self.faded(style.ink, 0.75))
    }
    private func lamp(_ name: String, _ x: Double, _ y: Double, _ on: Bool, _ c: F4? = nil) {
        let W = Double(name.count) * Double(fonts[11]?.advance ?? 7) + 12
        box(x - W / 2, y - 9, W, 18, on ? Self.faded(c ?? style.accent, 0.9) : Self.faded(style.ink, 0.10), round: min(style.round, 4))
        text(name, x, y, 11, .center, on ? Self.rgb(0x07101a) : Self.faded(style.ink, 0.55))
    }
    @inline(never) private func cluster(_ d: HudData, _ p: Panel) {
        let cx = (p.x0 + p.x1) / 2, top = p.y0, mid = top + 62, burner = d.boost > 0.3
        if abs(d.g) < 1.02 && d.onGround || d.kind != peakOf { peak = 1; low = 1; peakOf = d.kind }
        peak = max(peak, d.g); low = min(low, d.g)
        box(p.x0, top, p.x1 - p.x0, p.y1 - top, Self.faded(style.back, 0.68), round: style.round)
        box(p.x0 + 14, top, p.x1 - p.x0 - 28, 2, style.accent)
        text(style.name, cx, top + 13, 12, .center, style.accent)
        let knots = d.ias * 1.94384, feet = d.alt * 3.28084
        switch style.panel {
        case .dials: // round dials on a war-time panel
            gauge(cx - 112, mid, 32, knots / 450, "\(Int(knots.rounded()))", "AIRSPEED")
            gauge(cx - 37, mid, 32, (800 + d.power * 2200) / 3200, "\(Int((800 + d.power * 2200) / 100))", "RPM x100")
            gauge(cx + 37, mid, 32, 0.5 + (d.throttle * 24 - 8) / 40, String(format: "%+.0f", d.throttle * 24 - 8), "BOOST", red: d.throttle > 0.97)
            gauge(cx + 112, mid, 32, 0.5 + d.climb * 196.85 / 8000, "\(Int(d.climb * 196.85 / 100))", "CLIMB")
        case .glass:
            let rpm = 700 + d.power * (style.red * 100 - 700)
            gauge(cx - 108, mid, 32, rpm / (style.red * 100 + 200), "\(Int(rpm / 10) * 10)", "RPM", red: rpm > style.red * 100 - 20)
            if d.kind == "extra" { // aerobatics: how hard it has pulled and pushed
                gauge(cx, mid, 32, (d.g + 6) / 15, String(format: "%.1f", d.g), "G", red: d.g > 7 || d.g < -5)
                text(String(format: "max %+.1f", peak), cx + 104, mid - 12, 13, .center, style.ink); text(String(format: "min %+.1f", low), cx + 104, mid + 10, 13, .center, style.ink)
            } else {
                gauge(cx, mid, 32, 0.5 + d.climb * 196.85 / 4000, "\(Int((d.climb * 196.85 / 50).rounded()) * 50)", "VS FPM")
                lamp("FLAPS \(Int((d.flaps * 100).rounded()))", cx + 108, mid - 18, d.flaps > 0); lamp(d.kind == "sr22" ? "CHUTE" : "CARB", cx + 108, mid + 4, false); lamp("BRAKE", cx + 108, mid + 26, d.brake, Self.orange)
            }
        case .combat:
            gauge(cx - 112, mid, 32, (d.g + 3) / 12, String(format: "%.1f", d.g), "G", red: d.g > 7.5)
            gauge(cx - 37, mid, 32, d.alpha / 30, String(format: "%.0f°", d.alpha), "AOA", red: d.alpha > 24)
            text(String(format: "M %.2f", d.mach), cx + 38, mid - 14, 18, .center, style.ink); text(String(format: "peak %.1f g", peak), cx + 38, mid + 10, 11, .center, style.ink)
            text("\(style.engines == 2 ? "2x " : "")\(Int((d.power * 100).rounded()))%", cx + 38, mid + 28, 13, .center, style.accent)
            lamp("A/B", cx + 122, mid - 18, burner, Self.orange); lamp(d.kind == "f22" ? "STEALTH" : d.kind == "f18" ? "HOOK" : "ARM", cx + 122, mid + 4, d.kind == "f22" && d.gearDown == false); lamp("BRK", cx + 122, mid + 26, d.brake, Self.orange)
        case .engines: // one arc for each engine
            let n = style.engines, gap = n == 4 ? 62.0 : 84, first = cx - 36 - gap * Double(n - 1) / 2, n1 = 22 + d.power * 78
            for i in 0..<n { gauge(first + gap * Double(i), mid, n == 4 ? 27 : 32, n1 / 110, "\(Int(n1.rounded()))", n == 4 ? "ENG \(i + 1)" : "N1 ENG \(i + 1)") }
            if d.kind == "conc" { lamp("REHEAT", cx + 130, mid - 18, burner, Self.orange); text(String(format: "M %.2f", d.mach), cx + 130, mid + 6, 14, .center, style.ink); lamp("NOSE", cx + 130, mid + 28, d.gearDown) }
            else { lamp("FLAPS \(Int((d.flaps * 100).rounded()))", cx + 122, mid - 18, d.flaps > 0); lamp("GEAR", cx + 122, mid + 4, d.gearDown); lamp("SPOILER", cx + 122, mid + 26, d.brake, Self.orange) }
        case .speed:
            let air = max(216.65, 288.15 - 0.0065 * d.alt), skin = air * (1 + 0.18 * d.mach * d.mach) - 273.15
            gauge(cx - 110, mid, 32, d.power, "\(Int((d.power * 100).rounded()))", "THRUST %", red: burner)
            text(String(format: "%.2f", d.mach), cx, mid - 10, 30, .center, style.ink); text("MACH", cx, mid + 17, 11, .center, style.accent)
            text("FL\(max(0, Int(feet / 100)))", cx, mid + 33, 13, .center, style.ink)
            gauge(cx + 110, mid, 32, skin / 600, "\(Int(skin))°", "SKIN C", red: skin > 420)
        }
    }

    // MARK: instruments

    /// width and height in points. `data` nil draws only the credit and message.
    func draw(_ data: HudData?, width w: Double, height h: Double, scale s: Double, google: Bool = false, credit: String, toast: (String, Double)?, flash: Double) -> [HudBatch] {
        if Float(s) != scale { build(Float(s)) }
        tags.removeAll(keepingCapacity: true); v.removeAll(keepingCapacity: true)
        var out: [HudBatch] = []
        style = Self.style(data?.kind ?? "")
        func flush(_ texture: MTLTexture? = nil, clip: F4 = .zero) { if !v.isEmpty { out.append(HudBatch(vertices: v, texture: texture ?? atlas, clip: clip, scale: scale)); v.removeAll(keepingCapacity: true) } }
        if let d = data {
            // The big map takes the right side of the window, below the stats if there is room.
            var d = d, top = d.stats.isEmpty ? 64.0 : Double(d.stats.count) * 18 + 50, area = Area(x: w - 114, y: h - 124, hw: 90, hh: 90, round: true)
            if d.big {
                if h - 40 - top < 340 { d.stats = []; top = 64 }
                let W = min(clamp(w * 0.42, 380, 760), w - 594); area = Area(x: w - 24 - W / 2, y: (top + h - 40) / 2, hw: W / 2, hh: (h - 40 - top) / 2, round: false)
            }
            if d.dim > 0 { // from the edges in
                quad([SIMD2(0, 0), SIMD2(Float(w), 0), SIMD2(0, Float(h)), SIMD2(Float(w), Float(h))], [SIMD2(-1, -1), SIMD2(1, -1), SIMD2(-1, 1), SIMD2(1, 1)], Self.rgb(0x05070a, Float(d.dim * 0.88)), F4(8, 0, 0, 0))
            }
            panels = Self.panels(d, w, h, map: area)
            main(d, w, h)
            flush()
            map(d, area, flush)
        }
        if google { text("Google Maps", 14, h - 32 - Double(max(0, (credit.count - 1) / max(20, Int((w - 28) / Double(fonts[11]?.advance ?? 7))))) * 15, 15) }
        if !credit.isEmpty { // wraps onto more lines rather than running off the edge
            let fits = max(20, Int((w - 28) / Double(fonts[11]?.advance ?? 7)))
            var lines = [""]
            for word in credit.split(separator: " ") { if lines.last!.count + word.count + 1 > fits { lines.append("") }; lines[lines.count - 1] += (lines.last!.isEmpty ? "" : " ") + word }
            for (i, l) in lines.reversed().enumerated() { text(l, 14, h - 13 - Double(i) * 15, 11) }
        }
        if let (msg, a) = toast, a > 0 {
            let tw = Double(msg.count) * Double(fonts[18]?.advance ?? 11) + 36
            let mid = max(tw / 2 + 8, min(w / 2, (data.map { $0.big ? area.x - area.hw : $0.stats.isEmpty ? w : w - 286 } ?? w) - tw / 2 - 8)) // clear of the stats and the big map
            let ty = data?.card != nil ? 240 : h * 0.21 // below the tutorial's card
            box(mid - tw / 2, ty, tw, 42, Self.rgb(0x0d1b2a, Float(0.82 * a)), round: 8)
            text(msg, mid, ty + 21, 18, .center, F4(Self.paper.x, Self.paper.y, Self.paper.z, Float(a)))
        }
        if flash > 0 { box(0, 0, w, h, Self.rgb(0xffd9b0, Float(flash))) }
        flush()
        return out
    }

    private func main(_ d: HudData, _ w: Double, _ h: Double) {
        let cx = w / 2, cy = h / 2, m = d.metric
        let spd = d.ias * (m ? 3.6 : 1.94384), alt = d.alt * (m ? 1 : 3.28084), agl = d.agl * (m ? 1 : 3.28084)
        let tapeH = min(300, h - 540), off = min(w * 0.33, 420)
        tape(cx - off, cy, tapeH, spd, m ? 20 : 10, 5, -1)
        text(m ? "km/h" : "kt", cx - off - 12, cy + tapeH / 2 + 18, 13, .right)
        if d.mach >= 0.6 { text(String(format: "Mach %.2f", d.mach), cx - off - 12, cy - tapeH / 2 - 18, 13, .right, Self.sky) }
        let true_ = d.tas * (m ? 3.6 : 1.94384), differs = abs(true_ - spd) > max(40, spd * 0.15)
        if differs { text("true \(Int(true_.rounded()))", cx - off - 12, cy + tapeH / 2 + 38, 13, .right, Self.sky) }
        if !d.big { // the big map shows these along its top instead
            tape(cx + off, cy, tapeH, alt, m ? 50 : 100, m ? 4 : 5, 1)
            text(m ? "m" : "ft", cx + off + 12, cy + tapeH / 2 + 18, 13)
            text(climbing(d), cx + off + 12, cy - tapeH / 2 - 18, 13)
            if agl < (m ? 800 : 2500) { text("\(max(0, Int(agl.rounded()))) above ground", cx + off + 12, cy + tapeH / 2 + 38, 13, .left, agl < 60 && !d.gearDown ? Self.orange : Self.paper) }
        }
        compass(cx, 34, min(420, w * 0.4), d.heading)
        if !d.pace.isEmpty { text(d.pace, cx, 88, 18, .center, Self.orange) }
        if let g = d.wind { // the arrow shows which way it pushes you
            text("Wind \(d.metric ? "\(Int((g.speed * 3.6).rounded())) km/h" : "\(Int((g.speed * 1.944).rounded())) kt")", cx - off - 12, cy + tapeH / 2 + (differs ? 58 : 38), 13, .right); arrow(cx - off - (d.metric ? 126 : 112), cy + tapeH / 2 + (differs ? 58 : 38), (g.from + 180 - d.heading - 90) * rad, 0.45, Self.paper)
        }
        if d.auto {
            let t = d.yours ? "TAKE OVER TO LAND" : d.haste > 1 ? "AUTOPILOT \(d.haste)x" : "AUTOPILOT", size = d.yours ? 18 : 13, wide = Double(t.count) * Double(fonts[size]?.advance ?? 9) + 26
            glass(cx - wide / 2, 100, wide, 25); text(t, cx, 112.5, size, .center, d.yours ? Self.orange : Self.sky)
        }
        if d.cockpit { ladder(cx, cy, d) } else if !(d.field?.active ?? false) { horizon(253, h - 100, d) }
        status(d, h)
        if let spot = Self.cluster(d, w, h) { cluster(d, spot) }
        if !d.warning.isEmpty { text(d.warning, cx, cy - tapeH / 2 + 6, 24, .center, Self.orange) }
        if let r = d.race {
            text(formatTime(r.time), 28, 38, 30)
            text("Ring \(min(r.next + 1, r.total)) of \(r.total)", 28, 68, 15)
            text(r.best.map { "Best " + formatTime($0) } ?? "No best time yet", 28, 92, 15)
            if let t = r.target { target(t, w, h, m) }
        }
        if let q = d.quest {
            if q.timed { // a tour: the clock, as in a race
                text(formatTime(q.time), 28, 38, 30); text(q.title, 28, 68, 15); for (i, l) in q.lines.enumerated() { text(l, 28, 92 + Double(i) * 20, 13) }
            } else {
                let y = d.field == nil ? 28.0 : 100
                text(q.title, 28, y, 15); for (i, l) in q.lines.enumerated() { text(l, 28, y + 23 + Double(i) * 20, 13) }
            }
            if let t = q.target { target(t, w, h, m) }
        }
        if let c = d.card { card(c, d.big ? max(208, cx - 220) : cx) }
        if let f = d.field { field(f, d, w, h); if f.active { landing(f, d, 200, h - 226) } }
        if Self.shows(d) { airports(d, w, h) }
        for g in d.sights { // unfound sights: a small diamond and name
            let x = w / 2 * Double(1 + g.screen.x), y = h / 2 * Double(1 - g.screen.y)
            guard g.screen.z > 0, x > 0, x < w, y > 40, y < h else { continue }
            let name = g.name + " " + (d.metric ? String(format: "%.1f km", g.dist / 1000) : String(format: "%.1f nm", g.dist / 1852))
            var gold = Self.rgb(0xffc857); gold.w = float(name, x, y - 38, 12, gold); if gold.w <= 0 { continue }
            for (a, b) in [((0.0, -6.0), (6.0, 0.0)), ((6, 0), (0, 6)), ((0, 6), (-6, 0)), ((-6, 0), (0, -6))] { stroke(x + a.0, y - 20 + a.1, x + b.0, y - 20 + b.1, 1.2, gold) }
        }
        for g in d.mates.sorted(by: { $0.dist > $1.dist }) { // other players: a name over each, or an arrow to those out of sight
            let far = d.metric || g.dist < 300 ? (g.dist < 1000 ? "\(Int(g.dist.rounded())) m" : String(format: "%.1f km", g.dist / 1000)) : String(format: "%.1f nm", g.dist / 1852), name = g.name + " " + far
            let sx = Double(g.screen.x), sy = Double(g.screen.y)
            if g.screen.z > 0, abs(sx) < 0.92, abs(sy) < 0.9 {
                let x = w / 2 * (1 + sx), y = h / 2 * (1 - sy), up = clamp(9000 / max(g.dist, 1), 16, 90)
                if g.dist > 700 { for (a, b) in [((0.0, -7.0), (7.0, 0.0)), ((7, 0), (0, 7)), ((0, 7), (-7, 0)), ((-7, 0), (0, -7))] { stroke(x + a.0, y + a.1, x + b.0, y + b.1, 1.3, Self.mate) } }
                float(name, x, y - up, 13, Self.mate)
            } else if g.dist < 40_000 {
                let a = atan2(-(g.screen.z > 0 ? sy : -abs(sy)), sx == 0 ? 0.001 : sx), x = w / 2 + cos(a) * (w / 2 - 90) * 0.62, y = h / 2 + sin(a) * (h / 2 - 90) * 0.8
                arrow(x, y, a, 0.8, Self.mate); text(name, x - cos(a) * 34, y - sin(a) * 26, 13, .center, Self.mate)
            }
        }
        if !d.stats.isEmpty {
            let bw = 262.0, bh = Double(d.stats.count) * 18 + 18
            box(w - 24 - bw, 20, bw, bh, Self.rgb(0x0d1b2a, 0.62), round: 8)
            for (i, r) in d.stats.enumerated() { text(r.0, w - 12 - bw, 38 + Double(i) * 18, 12); text(r.1, w - 12 - bw + 74, 38 + Double(i) * 18, 12) }
        }
    }

    /// Power, fuel, wheels and flaps together in the bottom corner.
    @inline(never) private func status(_ d: HudData, _ h: Double) {
        let tall = Self.statusTall(d), x = 16.0, W = 174.0, top = h - 40 - tall, track = F4(Self.paper.x, Self.paper.y, Self.paper.z, 0.16)
        box(x, top, W, tall, Self.faded(style.back, 0.55), round: style.round); box(x + 10, top, W - 20, 2, style.accent)
        var y = top + 17
        func meter(_ name: String, _ value: String, _ part: Double, _ color: F4) {
            text(name, x + 12, y, 12); text(value, x + W - 12, y, 13, .right, color)
            box(x + 12, y + 11, W - 24, 5, track, round: 2.5); if part > 0.01 { box(x + 12, y + 11, max(5, (W - 24) * min(part, 1)), 5, color, round: 2.5) }
        }
        if let t = d.taxi { let v = Int((abs(t) * (d.metric ? 3.6 : 1.94384)).rounded()), unit = d.metric ? "km/h" : "kt"; meter(v == 0 ? "Stopped" : t < 0 ? "Backing" : "Taxi", "\(v) \(unit)", d.throttle, Self.sky) }
        else { meter(d.boost > 0.3 ? "Turbo" : "Power", "\(Int((d.throttle * 100).rounded()))%", d.power, d.boost > 0.3 ? Self.orange : Self.paper) }
        if d.charge < 0.999 { box(x + 12, y + 18, (W - 24) * d.charge, 2, Self.orange) } // what is left of the turbo
        y += 36
        if let f = d.fuel {
            let tone = f < 0.08 ? Self.rgb(0xff5a4a) : f < 0.2 ? Self.orange : Self.sky, far = Int(min(d.reach / (d.metric ? 1000 : 1852), 19_990) / 10) * 10
            meter(f <= 0 ? "No fuel" : "Fuel \(Int((f * 100).rounded(.up)))%", "\(far) \(d.metric ? "km" : "nm")", f, tone); y += 36
        }
        text(d.gearFixed ? "Gear fixed" : d.gearMoving ? "Gear moving" : d.gearDown ? "Gear down" : "Gear up", x + 12, y, 12, .left, d.gearMoving ? Self.orange : d.gearDown ? Self.sky : Self.paper)
        text(d.flaps > 0 ? "Flaps \(Int((d.flaps * 100).rounded()))%" : "Flaps up", x + W - 12, y, 12, .right, d.flaps > 0 ? Self.sky : Self.paper)
        y += 22
        text(String(format: "%.1f g", d.g), x + 12, y, 12)
        if d.brake { text(d.onGround ? "Brakes on" : "Airbrake", x + W - 12, y, 12, .right, Self.orange) }
    }
    private func climbing(_ d: HudData) -> String {
        let v = abs(d.climb) < 0.03 ? 0 : d.climb * (d.metric ? 1 : 196.85), sign = v >= 0 ? "+" : "−"
        return sign + (d.metric ? String(format: "%.1f m/s", abs(v)) : "\(Int((abs(v) / 10).rounded()) * 10) fpm")
    }

    private func tape(_ x: Double, _ y: Double, _ H: Double, _ value: Double, _ unit: Double, _ major: Int, _ side: Double) {
        guard H > 40 else { return }
        let px = 11.0
        box(side > 0 ? x - 6 : x - 66, y - H / 2 - 6, 72, H + 12, Self.faded(style.back, 0.34), round: style.round)
        line(x, y - H / 2, x, y + H / 2)
        let lo = max(0, Int((value / unit - H / 2 / px).rounded(.up))), hi = Int((value / unit + H / 2 / px).rounded(.down))
        if lo <= hi { for i in lo...hi {
            let ty = y - (Double(i) - value / unit) * px, big = i % major == 0
            line(x, ty, x + side * (big ? 12 : 6), ty)
            if big && abs(ty - y) > 22 { text(String(i * Int(unit)), x + side * 18, ty, 13, side > 0 ? .left : .right, style.ink) }
        } }
        let shown = String(Int(value.rounded())), wide = max(78, Double(shown.count) * Double(fonts[19]?.advance ?? 11) + 20), bx = side > 0 ? x + 10 : x - 10 - wide
        box(bx, y - 16, wide, 32, style.accent, round: style.round / 2); box(bx + 1.5, y - 14.5, wide - 3, 29, style.back, round: style.round / 2 - 1)
        text(shown, bx + wide - 9, y, 19, .right, style.ink)
    }

    private func compass(_ x: Double, _ y: Double, _ W: Double, _ heading: Double) {
        let px = W / 90, names = [0: "N", 90: "E", 180: "S", 270: "W", 45: "NE", 135: "SE", 225: "SW", 315: "NW"]
        box(x - W / 2 - 6, y - 24, W + 12, 70, Self.faded(style.back, 0.36), round: style.round)
        var a = Int(((heading - 45) / 5).rounded(.up)) * 5
        while Double(a) <= heading + 45 {
            let tx = x + (Double(a) - heading) * px, n = ((a % 360) + 360) % 360
            line(tx, y, tx, y + (n % 15 == 0 ? 10 : 6))
            if n % 15 == 0 { text(names[n] ?? String(n), tx, y - 12, 13, .center, style.ink) }
            a += 5
        }
        text(String(format: "%03d°", Int(heading.rounded()) % 360), x, y + 33, 17, .center, style.accent)
    }

    /// Leads to the closest runway: an arrow to steer by, a tick on the compass, boxes in the sky to fly through, and gauges for the last part.
    private func field(_ f: HudData.Field, _ d: HudData, _ w: Double, _ h: Double) {
        let turn = f.active && f.lined ? f.coach.steer : (f.bearing - d.heading + 540).truncatingRemainder(dividingBy: 360) - 180
        let dist = d.metric ? String(format: "%.1f km", f.dist / 1000) : String(format: "%.1f nm", f.dist / 1852)
        func see(_ a: F3, _ b: F3, _ half: Float, _ c: F4) { // cut off behind the camera and well outside the window
            guard a.z > 2, b.z > 2, max(abs(a.x), abs(a.y)) < 4, max(abs(b.x), abs(b.y)) < 4 else { return }
            stroke(w / 2 * Double(1 + a.x), h / 2 * Double(1 - a.y), w / 2 * Double(1 + b.x), h / 2 * Double(1 - b.y), half, c)
        }
        let quiet = Self.high(d)
        if !quiet { for (a, b) in f.edges { see(a, b, 1, F4(Self.sky.x, Self.sky.y, Self.sky.z, 0.7)) } }
        for (a, b) in f.mark { see(a, b, 1.6, Self.sky) } // the two blocks to touch down on
        if let t = f.touch, t.z > 2, abs(t.x) < 0.95, abs(t.y) < 0.95 { // where you come down if you change nothing
            let x = w / 2 * Double(1 + t.x), y = h / 2 * Double(1 - t.y), c = f.safe ? Self.sky : Self.orange
            ring(x, y, 11, 2.4, F4(0.03, 0.06, 0.1, 0.5)); ring(x, y, 11, 1.4, c); ring(x, y, 1.5, 1.5, c)
        }
        for g in quiet ? [] : f.gates.reversed() {
            let near = clamp(1.15 - g[0].z / 9000, 0.25, 1) * clamp((g[0].z - 40) / 200, 0, 1)
            for i in 0..<4 { see(g[i], g[(i + 1) % 4], 0.6, F4(Self.sky.x, Self.sky.y, Self.sky.z, near * 0.55)) }
        }
        let words = max(Double(f.name.count) * Double(fonts[17]?.advance ?? 10), 278)
        glass(14, 14, min(f.active ? 546 : words + 86, 546), 68)
        ring(50, 48, 24, 1, F4(Self.paper.x, Self.paper.y, Self.paper.z, 0.6)); arrow(50, 48, (turn - 90) * rad, 0.8, Self.sky)
        text(f.lined ? "Runway \(dist)" : "Guiding you to, \(dist)", 86, 28, 12); text(f.name, 86, 48, 17, .left, Self.sky)
        let W = min(420, w * 0.4), tick = w / 2 + clamp(turn, -45, 45) * W / 90
        triangle(SIMD2(Float(tick), 47), SIMD2(Float(tick - 7), 58), SIMD2(Float(tick + 7), 58), Self.sky)
        if f.active {
            let k = abs(f.across), long = d.metric ? "\(Int(f.length / 10) * 10) m" : "\(Int(f.length * 0.0328084) * 100) ft"
            text("\(long) long" + (f.slick.isEmpty ? "" : ", \(f.slick), brake early") + (k > 1.5 ? ", \(d.metric ? "\(Int((k * 3.6).rounded())) km/h" : "\(Int((k * 1.944).rounded())) kt") wind from the \(f.across > 0 ? "right" : "left")" : ""), 86, 70, 13)
        } else {
            let way = abs(turn) < 8 ? "straight ahead" : abs(turn) > 150 ? "turn around" : turn > 0 ? "turn right" : "turn left"
            text("\(f.steep && f.dist < 6000 ? "Too high, go round" : "Follow the arrow"): \(String(format: "%03d°", Int(f.bearing.rounded()) % 360)), \(way)", 86, 70, 13)
        }
        if !quiet && f.z > 0 && abs(f.x) < 0.95 && abs(f.y) < 0.9 && f.dist > 1500 {
            let x = w / 2 * (1 + f.x), y = h / 2 * (1 - f.y)
            let a = float(f.name, x, y - 44, 14, Self.sky); if a > 0 { stroke(x, y - 34, x, y - 4, 1, F4(Self.sky.x, Self.sky.y, Self.sky.z, a)) }
        }
    }

    /// One step of the tutorial, under the compass.
    @inline(never) private func card(_ c: HudData.Card, _ x: Double) {
        func wide(_ t: String, _ size: Int) -> Double { Double(t.count) * Double(fonts[size]?.advance ?? 9) }
        let most: Double = max(max(wide(c.text, 18), wide(c.more, 13)), max(wide(c.foot, 11), 380)), W: Double = most + 44, y = 122.0, left: Double = x - W / 2, bar: Double = W - 44
        box(left, y, W, 106, Self.rgb(0x0d1b2a, 0.82), round: 10)
        text(c.title, x, y + 17, 12, .center, Self.sky); text(c.text, x, y + 41, 18, .center, c.urgent ? Self.orange : Self.paper); text(c.more, x, y + 64, 13, .center)
        box(left + 22, y + 79, bar, 3, F4(Self.paper.x, Self.paper.y, Self.paper.z, 0.2)); if c.done > 0 { box(left + 22, y + 79, bar * c.done, 3, Self.sky) }
        text(c.foot, x, y + 94, 11, .center, F4(Self.paper.x, Self.paper.y, Self.paper.z, 0.75))
    }
    /// The landing panel: what to do next, a dial to fly by, and your numbers beside the ideal ones.
    private func landing(_ f: HudData.Field, _ d: HudData, _ left: Double, _ y: Double) {
        let c = f.coach, m = d.metric
        box(left, y, 400, 190, Self.rgb(0x0d1b2a, 0.72), round: 10)
        let head = d.auto ? Coach.Cue(text: d.holding ? "Autopilot is holding this course" : d.yours ? "Lined up. Steer to take over" : "The autopilot is flying", good: !d.yours, urgent: d.yours) : f.cue, color = head.urgent ? Self.orange : head.good ? Self.sky : Self.paper
        text(head.text, left + 200, y + 24, head.text.count > 41 ? 13 : head.text.count > 36 ? 15 : 17, .center, color)
        box(left + 14, y + 44, 372, 1, F4(Self.paper.x, Self.paper.y, Self.paper.z, 0.2))
        let gx = left + 70, gy = y + 116, R = 56.0, faint = F4(Self.paper.x, Self.paper.y, Self.paper.z, 0.35)
        if c.lined { // you are the cross in the middle; the box is where the path is
            box(gx - R, gy - R, R * 2, R * 2, Self.rgb(0x08101a, 0.55), round: 6)
            for k in [-0.5, 0.5] { stroke(gx + R * k, gy - 4, gx + R * k, gy + 4, 0.7, faint); stroke(gx - 4, gy + R * k, gx + 4, gy + R * k, 0.7, faint) }
            stroke(gx - R + 4, gy, gx + R - 4, gy, 0.5, faint); stroke(gx, gy - R + 4, gx, gy + R - 4, 0.5, faint)
            let ax = clamp(-f.right / c.wide, -1, 1), ay = f.out > 0 ? clamp(-f.high / c.tall, -1, 1) : 0, near = abs(ax) < 0.2 && abs(ay) < 0.4, col = near ? Self.sky : Self.orange
            let px = gx + ax * (R - 15), py = gy - ay * (R - 11)
            for (a, b, p, q) in [(-13.0, -9.0, 13.0, -9.0), (13, -9, 13, 9), (13, 9, -13, 9), (-13, 9, -13, -9)] { stroke(px + a, py + b, px + p, py + q, 1.4, col) }
            for (a, b, p, q) in [(-16.0, 0.0, -5.0, 0.0), (5, 0, 16, 0), (0, -9, 0, -4)] { stroke(gx + a, gy + b, gx + p, gy + q, 1.6, Self.paper) }
            ring(gx, gy, 2, 2, Self.paper)
        } else { // which way to turn, with the nose at the top, and how the runway lies
            ring(gx, gy, R - 4, 1, faint)
            let a = (c.lined ? 0 : c.turn - 90) * rad, r = (f.heading - d.heading - 90) * rad, ux = cos(r), uy = sin(r)
            stroke(gx - ux * 20, gy - uy * 20, gx + ux * 20, gy + uy * 20, 4, faint)
            triangle(SIMD2(Float(gx), Float(gy - R - 2)), SIMD2(Float(gx - 5), Float(gy - R + 8)), SIMD2(Float(gx + 5), Float(gy - R + 8)), Self.paper)
            arrow(gx + cos(a) * (R - 20), gy + sin(a) * (R - 20), a, 0.75, Self.sky)
        }
        func fine(_ ok: Bool) -> F4 { ok ? Self.sky : Self.orange }
        func row(_ i: Int, _ name: String, _ value: String, _ aim: String = "", _ color: F4 = Self.paper) { let ry = y + 66 + Double(i) * 25; text(name, left + 138, ry, 12); text(value, left + 204, ry, 15, .left, color); if !aim.isEmpty { text("aim \(aim)", left + 390, ry, 12, .right) } }
        func speed(_ v: Double) -> String { m ? "\(Int((v * 3.6).rounded())) km/h" : "\(Int((v * 1.94384).rounded())) kt" }
        func fall(_ v: Double) -> String { m ? String(format: "%.1f m/s", v) : "\(Int((v * 19.685).rounded()) * 10) fpm" }
        row(0, "Distance", f.out < 0 && c.lined ? "over it" : f.dist < 1000 ? m ? "\(Int(f.dist / 10) * 10) m" : "\(Int(f.dist * 0.0328084) * 100) ft" : m ? String(format: "%.1f km", f.dist / 1000) : String(format: "%.1f nm", f.dist / 1852))
        let final = c.lined && f.out > 0
        row(1, "Height", Coach.height(max(0, c.over), m), final ? Coach.height(c.aimHeight, m) : "", final ? fine(abs(f.high) < c.tall * 0.6) : Self.paper)
        row(2, "Speed", speed(c.ias), speed(c.aimSpeed), c.lined && f.out < 8000 ? fine(c.ias > c.vs * 1.12 && c.ias < c.aimSpeed * 1.25) : Self.paper)
        row(3, c.sink < 0 ? "Climb" : "Descent", fall(abs(c.sink)), final && f.out < f.reach ? fall(c.aimSink) : "", final && f.out < 4000 ? fine(abs(c.sink - c.aimSink) < max(1.2, c.aimSink * 0.6)) : Self.paper)
        row(4, "Ready", d.gearDown ? d.flaps > 0.4 ? "Wheels, flaps" : "Wheels only" : d.flaps > 0.4 ? "Flaps only" : "Not yet", "", fine(d.gearDown && d.flaps > 0.4))
    }

    /// The closest airports in the direction of flight. Each small dial shows the runway as it lies compared with your nose, which points up.
    private func airports(_ d: HudData, _ w: Double, _ h: Double) {
        glass(14, 86, 410, 26 + Double(d.ports.count) * 38)
        text("\(d.ports.allSatisfy { abs($0.off) <= 70 } ? "Airports ahead" : "Closest airports") · \(d.pad ? "D-pad left or right" : "press \(d.ports.count == 1 ? "1" : d.ports.count == 2 ? "1 or 2" : "1, 2 or 3")")", 26, 99, 12, .left, F4(Self.paper.x, Self.paper.y, Self.paper.z, 0.7))
        func way(_ a: Double) -> String { abs(a) < 3 ? "ahead" : "\(Int(abs(a).rounded()))° \(a > 0 ? "right" : "left")" }
        for (i, p) in d.ports.enumerated() {
            let y = 125 + Double(i) * 38, c = p.chosen ? Self.sky : Self.paper, a = (p.turn - 90) * rad, ux = cos(a), uy = sin(a)
            ring(50, y, 15, 1, F4(c.x, c.y, c.z, 0.6))
            stroke(50 - ux * 12, y - uy * 12, 50 + ux * 12, y + uy * 12, 3.2, F4(0.03, 0.06, 0.1, 0.6)); stroke(50 - ux * 11, y - uy * 11, 50 + ux * 11, y + uy * 11, 2, c)
            triangle(SIMD2(50, Float(y - 20)), SIMD2(46, Float(y - 14)), SIMD2(54, Float(y - 14)), Self.orange)
            text("\(i + 1)", 24, y, 15, .center, c)
            text(p.name, 78, y - 9, 14, .left, c)
            let far = d.metric ? String(format: "%.1f km", p.dist / 1000) : String(format: "%.1f nm", p.dist / 1852), long = d.metric ? "\(Int(p.length / 10) * 10) m" : "\(Int(p.length * 0.0328084) * 100) ft"
            text(p.lined ? "\(far) · \(way(p.off)) · lined up, runway \(p.number)" : "\(far) · \(way(p.off)) · runway \(p.number), \(long)", 78, y + 8, 12, .left, p.lined ? Self.sky : Self.paper)
            let s = p.screen
            if !p.chosen && s.z > 0 && abs(s.x) < 0.95 && abs(s.y) < 0.9 { let x = w / 2 * Double(1 + s.x), y = h / 2 * Double(1 - s.y); let v = float("\(i + 1) \(p.name)", x, y - 36, 12, Self.paper); if v > 0 { stroke(x, y - 26, x, y - 4, 0.8, F4(Self.paper.x, Self.paper.y, Self.paper.z, v)) } }
        }
    }

    private func horizon(_ x: Double, _ y: Double, _ d: HudData) {
        let e: Float = 48, o = SIMD2(Float(x), Float(y)), k = [SIMD2<Float>(-e, -e), SIMD2(e, -e), SIMD2(-e, e), SIMD2(e, e)]
        quad(k.map { $0 + o }, k, Self.paper, F4(4, Float(-d.pitch * 1.5), Float(sin(d.bank * rad)), Float(cos(d.bank * rad))))
        ring(x, y, 46, 1, style.ink)
        for (a, b, c, e) in [(-24.0, 0.0, -9.0, 0.0), (-9, 0, 0, 6), (0, 6, 9, 0), (9, 0, 24, 0)] { stroke(x + a, y + b, x + c, y + e, 1.5, style.accent) }
    }

    private func ladder(_ x: Double, _ y: Double, _ d: HudData) {
        let px = d.pixelsPerDegree, c = cos(-d.bank * rad), s = sin(-d.bank * rad)
        func at(_ a: Double, _ b: Double) -> (Double, Double) { (x + a * c - b * s, y + a * s + b * c) }
        func seg(_ a: Double, _ b: Double, _ e: Double, _ f: Double) { let p = at(a, b), q = at(e, f); line(p.0, p.1, q.0, q.1) }
        for p in stride(from: -90.0, through: 90, by: 5) {
            let ly = (d.pitch - p) * px
            if abs(ly) > 185 { continue }
            let W = p == 0 ? 190.0 : 62
            seg(-W, ly, -26, ly); seg(26, ly, W, ly)
            if p != 0 { let q = at(-W - 8, ly); text(String(Int(abs(p))), q.0, q.1, 13, .right); let k = p > 0 ? 7.0 : -7; seg(-W, ly, -W, ly + k); seg(W, ly, W, ly + k) }
        }
        line(x - 22, y, x - 8, y, x + 8, y, x + 22, y, x, y - 3, x, y + 3)
        ring(x + d.beta * px, y + d.alpha * px, 7, 1, style.accent) // where the aircraft is actually going
    }

    private func target(_ t: HudData.Target, _ w: Double, _ h: Double, _ metric: Bool) {
        let dist = metric || t.dist < 300 ? (t.dist < 1000 ? "\(Int(t.dist.rounded())) m" : String(format: "%.1f km", t.dist / 1000)) : String(format: "%.1f nm", t.dist / 1852)
        if t.z > 0 && abs(t.x) < 0.9 && abs(t.y) < 0.85 {
            let x = w / 2 * (1 + t.x), y = h / 2 * (1 - t.y)
            if t.dist > 500 { for (a, b, c, e) in [(-15.0, -15.0, 15.0, -15.0), (15, -15, 15, 15), (15, 15, -15, 15), (-15, 15, -15, -15)] { stroke(x + a, y + b, x + c, y + e, 1.25, Self.orange) } }
            text(dist, x, y - max(28, t.size * h / 2 + 16), 14, .center)
            return
        }
        let a = atan2(-(t.z > 0 ? t.y : -abs(t.y)), t.x == 0 ? 0.001 : t.x), x = w / 2 + cos(a) * (w / 2 - 90) * 0.62, y = h / 2 + sin(a) * (h / 2 - 90) * 0.8
        arrow(x, y, a, 1, Self.orange)
        text(dist, x - cos(a) * 34, y - sin(a) * 28, 14, .center)
    }
    private func arrow(_ x: Double, _ y: Double, _ a: Double, _ k: Double, _ c: F4) {
        func p(_ u: Double, _ w: Double) -> SIMD2<Float> { SIMD2(Float(x + (u * cos(a) - w * sin(a)) * k), Float(y + (u * sin(a) + w * cos(a)) * k)) }
        triangle(p(20, 0), p(-10, -13), p(-3, 0), c); triangle(p(20, 0), p(-3, 0), p(-10, 13), c)
    }

    struct Area { var x = 0.0, y = 0.0, hw = 0.0, hh = 0.0, round = true
        func holds(_ p: SIMD2<Double>, _ m: Double = 0) -> Bool { round ? hypot(p.x - x, p.y - y) < hw - m : abs(p.x - x) < hw - m && abs(p.y - y) < hh - m } }
    private var area = Area(), orb = Orb(lon: 0, lat: 0, radius: 1), size = 1.0, drawn = 0.0, drawnAt = 0.0 // size: points around the whole world here; drawn: the ball's size now, on its way to where it should be
    func onMap(_ p: SIMD2<Double>) -> Bool { area.holds(p) }
    /// The place under a point on the map.
    func mapPlace(_ p: SIMD2<Double>) -> SIMD2<Double>? { area.holds(p) ? orb.place(p - SIMD2(area.x, area.y)) : nil }
    /// Where a place is drawn, if the map reaches that far.
    func onScreen(_ q: SIMD2<Double>) -> SIMD2<Double>? { let p = orb.at(q.x, q.y) + SIMD2(area.x, area.y); return area.holds(p) ? p : nil }

    /// The ball grows and shrinks smoothly between the whole Earth and the country below.
    private func ball(_ d: HudData) -> Double {
        let narrow = max(cos(d.lat * rad), 0.15), near = { (level: Double) in 128 * pow(2, level) / (2 * .pi * narrow) }, now = CACurrentMediaTime(), dt = now - drawnAt; drawnAt = now
        if d.big { drawn = 0; return max(near(d.level), min(area.hw, area.hh - 32) * 0.92) }
        let aim = d.near ? near(d.agl > 5000 ? 10 : d.agl > 2000 ? 11 : 12) : area.hw - 6
        drawn = drawn == 0 || dt > 1 ? aim : exp(log(drawn) + (log(aim) - log(drawn)) * (1 - exp(-min(dt, 0.1) * 3.2))); if abs(log(aim / drawn)) < 0.004 { drawn = aim }
        return drawn
    }
    /// The Earth itself: the whole ball from afar, and over it sharper pictures of what is near.
    @inline(never) private func earth(_ d: HudData, _ level: Double, _ clip: F4, _ flush: (MTLTexture?, F4) -> Void) {
        let x = area.x, y = area.y, R = area.hw, H = area.hh, r = orb.radius, l = Local(Earth.ecef(lon: d.lon, lat: d.lat, h: 0))
        box(x - R, y - H, R * 2, H * 2, Self.rgb(level < 7.5 ? 0x060b14 : 0x16283f)); flush(nil, clip)
        if level < 7.5 {
            let e = Float(1.12), k: [SIMD2<Float>] = [SIMD2(-e, e), SIMD2(e, e), SIMD2(-e, -e), SIMD2(e, -e)], o = SIMD2(Float(x), Float(y)), world = d.plainMap ? nil : globe.world; if !d.plainMap { globe.askWorld() }
            quad(k.map { o + SIMD2($0.x, -$0.y) * Float(r) }, k, F4(Float(dot(d.sun, l.east)), Float(dot(d.sun, l.north)), Float(dot(d.sun, l.up)), world != nil && !globe.worldBlank ? 1 : 0), F4(7, Float(d.lon * rad), Float(d.lat * rad), Float(r)))
            flush(globe.worldBlank ? nil : world, clip)
        }
        guard !d.plainMap, level > 3.3 else { return }
        let z = clamp(Int(level.rounded()), 4, 15), n = 1 << z, cells = z >= 8 ? 1 : z >= 6 ? 3 : 6, near = orb.tiles(z, within: area.round ? R : hypot(R, H)), settled = d.big || abs(level - (d.agl > 5000 ? 10 : d.agl > 2000 ? 11 : 12)) < 0.6, plain = clamp((level - 6) / 3, 0, 1)
        var p = [SIMD2<Float>](), c = [F4](), front = [Bool](), count = 0
        for ty in near.y { for tx in near.x {
            let col = ((tx % n) + n) % n, mid = Earth.lonLat(u: (Double(tx) + 0.5) / Double(n), v: (Double(ty) + 0.5) / Double(n)), half = 1.6 * .pi / Double(n) // half: how far its corners reach, as an angle
            let s = orb.side(mid.lon, mid.lat); guard s.z > -half, abs(s.x) * r < R + half * r, abs(s.y) * r < H + half * r, count < 260 else { continue }
            let key = TileKey(z: z, x: col, y: ty); var u0 = SIMD2<Float>(0, 0), part: Float = 1, tex = settled ? globe.mapTile(key) : globe.mapTileReady(key)
            if tex == nil { for up in 1...min(4, z) { // a blurred piece of a wider picture until the sharp one arrives
                if let t = globe.mapTileReady(TileKey(z: z - up, x: col >> up, y: ty >> up)) { tex = t; part = 1 / Float(1 << up); u0 = SIMD2(Float(col & ((1 << up) - 1)), Float(ty & ((1 << up) - 1))) * part; break }
            } }
            guard let tex else { continue }
            count += 1; p.removeAll(keepingCapacity: true); c.removeAll(keepingCapacity: true); front.removeAll(keepingCapacity: true)
            for j in 0...cells { for i in 0...cells {
                let g = Earth.lonLat(u: (Double(tx) + Double(i) / Double(cells)) / Double(n), v: (Double(ty) + Double(j) / Double(cells)) / Double(n)), q = orb.side(g.lon, g.lat)
                p.append(SIMD2(Float(x + q.x * r), Float(y - q.y * r))); front.append(q.z > 0.02)
                let b = Float(plain >= 1 ? 1 : plain + (1 - plain) * Orb.light(l.east * q.x + l.north * q.y + l.up * q.z, d.sun)); c.append(F4(b, b, b, 1))
            } }
            let w = cells + 1, step = part / Float(cells)
            for j in 0..<cells { for i in 0..<cells {
                let q = [j * w + i, j * w + i + 1, (j + 1) * w + i, (j + 1) * w + i + 1]; guard front[q[0]], front[q[1]], front[q[2]], front[q[3]] else { continue }
                for k in [0, 1, 2, 1, 3, 2] { v.append(HudVertex(pos: p[q[k]], uv: u0 + SIMD2(Float(i + (k & 1)), Float(j + (k >> 1))) * step, color: c[q[k]], param: F4(5, 0, 0, 0))) }
            } }
            flush(tex, clip)
        } }
    }

    /// A dashed circle around you: as far as the fuel in the tank will take you.
    private func range(_ d: HudData, _ at: (SIMD2<Double>) -> (x: Double, y: Double)) {
        guard d.reach > 0, d.reach < 19_000_000 else { return } // further than the other side of the Earth is everywhere
        let here = SIMD2(d.lon, d.lat)
        func point(_ i: Int) -> SIMD2<Double>? { let q = Route.move(here, Double(i) * 2, d.reach); return orb.side(q.x, q.y).z > 0.03 ? q : nil } // not what is round the back
        for i in 0..<180 where i % 3 != 2 {
            guard let a = point(i), let b = point(i + 1) else { continue }
            let p = at(a), q = at(b)
            guard area.holds(SIMD2(p.x, p.y)), area.holds(SIMD2(q.x, q.y)) else { continue }
            stroke(p.x, p.y, q.x, q.y, 3, Self.rgb(0x08101a, 0.6)); stroke(p.x, p.y, q.x, q.y, 1.5, Self.rgb(0x7ee0a1))
        }
        if d.big, let top = point(0) { let p = at(top); if area.holds(SIMD2(p.x, p.y), 20) { text("Fuel range", p.x, p.y - 6, 13, .center, Self.rgb(0x7ee0a1)) } }
    }

    /// North-up map on a ball: small and round, or large with names.
    private func map(_ d: HudData, _ place: Area, _ flush: (MTLTexture?, F4) -> Void) {
        area = place
        let x = area.x, y = area.y, R = area.hw, H = area.hh, clip = F4(Float(x), Float(y), Float(R), area.round ? 0 : Float(H))
        orb = Orb(lon: d.lon, lat: d.lat, radius: ball(d)); size = orb.radius * 2 * .pi * max(cos(d.lat * rad), 0.15)
        let level = log2(size / 128), wide = level < 7; earth(d, level, clip, flush)
        func at(_ q: SIMD2<Double>) -> (x: Double, y: Double) { let p = orb.at(q.x, q.y); return (x + p.x, y + p.y) }
        func seen(_ p: (x: Double, y: Double), _ e: Double) -> Bool { area.holds(SIMD2(p.x, p.y), e) }
        if d.fuel != nil { range(d, at) }
        for (a, b) in zip(d.way, d.way.dropFirst()) { let p = at(a), q = at(b); if max(abs(p.x - x), abs(p.y - y), abs(q.x - x), abs(q.y - y)) < 1e5 { stroke(p.x, p.y, q.x, q.y, 2.4, Self.rgb(0x08101a, 0.6)); stroke(p.x, p.y, q.x, q.y, 1.3, Self.orange) } }
        for s in d.strips where level > 8 || s == d.chosen && !wide { // kept long enough to see
            let a = at(s.a), b = at(s.b), mx = (a.x + b.x) / 2, my = (a.y + b.y) / 2, l = max(hypot(b.x - a.x, b.y - a.y), 0.01), ux = (b.x - a.x) / l, uy = (b.y - a.y) / l, half = max(l / 2, 5)
            guard abs(mx - x) < R + half, abs(my - y) < H + half else { continue }
            let p = (mx - ux * half, my - uy * half), q = (mx + ux * half, my + uy * half)
            stroke(p.0, p.1, q.0, q.1, 3, Self.rgb(0x08101a, 0.75)); stroke(p.0, p.1, q.0, q.1, 1.6, s == d.chosen ? Self.sky : Self.paper)
        }
        if let l = d.field?.line, l.count == 2 { // the line to join, drawn out from the runway
            let a = at(l[0]), b = at(l[1]); for k in stride(from: 0, to: 40, by: 2) { let i = Double(k) / 40, j = Double(k + 1) / 40; stroke(a.x + (b.x - a.x) * i, a.y + (b.y - a.y) * i, a.x + (b.x - a.x) * j, a.y + (b.y - a.y) * j, d.big ? 1.4 : 1, Self.sky) }
        }
        if !wide { for o in d.others { let q = at(o); if seen(q, 5) { box(q.x - 2.5, q.y - 2.5, 5, 5, Self.rgb(0x7ee0a1), round: 2.5) } } }
        for f in d.mates { let q = at(f.at); if seen(q, 5) { box(q.x - 4, q.y - 4, 8, 8, Self.rgb(0x08101a, 0.8), round: 4); box(q.x - 3, q.y - 3, 6, 6, Self.mate, round: 3) } }
        if !d.big { // airports, numbered as in the list: on the rim, in the direction to fly, when off the map or too close together to tell apart
            var used: [SIMD2<Double>] = []
            for (i, p) in d.ports.enumerated() {
                let q = at(p.at), to = SIMD2(q.x - x, q.y - y), l = max(length(to), 1e-6); var k = level < 9 ? R - 14 : min(l, R - 14)
                while k > 30, used.contains(where: { length($0 - to / l * k) < 13 }) { k -= 6 }
                let s = to / l * k; used.append(s); text("\(i + 1)", x + s.x, y + s.y, 12, .center, p.chosen ? Self.sky : Self.paper)
            }
        }
        if let c = d.chosen { // off the map: a marker on its rim
            let q = at((c.a + c.b) / 2), dx = q.x - x, dy = q.y - y
            if !seen(q, 6) || !d.big && level < 9 && !d.ports.contains(where: \.chosen) { let a = atan2(dy, dx), k = area.round ? (R - 9) / max(hypot(dx, dy), 1e-6) : min((R - 14) / max(abs(dx), 0.01), (H - 48) / max(abs(dy), 0.01)); arrow(x + dx * k, y + dy * k, a, d.big ? 0.8 : 0.5, Self.sky) }
        }
        let pts = d.rings.dropFirst(d.nextRing).map { at(SIMD2($0.lon, $0.lat)) }
        if !wide { for (a, b) in zip(pts, pts.dropFirst()) { stroke(a.x, a.y, b.x, b.y, 0.75, F4(Self.paper.x, Self.paper.y, Self.paper.z, 0.8)) } }
        for (i, p) in pts.enumerated() where seen(p, 0) && !wide { ring(p.x, p.y, i == 0 ? 2.5 : 1.5, i == 0 ? 2.5 : 1.5, i == 0 ? Self.orange : Self.paper) }
        if d.big { names(d, at, seen) }
        let a = (d.heading - 90) * rad
        let k = d.big || !wide ? 1 : 0.8; arrow(x, y, a, 0.72 * k, Self.paper); arrow(x, y, a, 0.52 * k, Self.orange)
        if d.big { bar(d) }
        flush(nil, clip)
        if area.round { ring(x, y, R, 1, F4(Self.paper.x, Self.paper.y, Self.paper.z, 0.75)) }
        flush(nil, .zero)
    }

    /// Half the height an airport takes up on the map, in points.
    func airfieldSize(_ lat: Double) -> Double { clamp(1400 / (40_075_016 * cos(lat * rad)) * size, 10, 70) }

    /// Names on the big map, the ones that matter most first. One that would cover another is left out.
    private func names(_ d: HudData, _ at: (SIMD2<Double>) -> (x: Double, y: Double), _ seen: ((x: Double, y: Double), Double) -> Bool) {
        var used: [(x: Double, y: Double, half: Double)] = [(area.x, area.y, 14)]
        func label(_ name: String, _ place: SIMD2<Double>, _ c: F4, dot: Bool = false, always: Bool = false, above: Double = 14) {
            let q = at(place), y = q.y - above; guard seen(q, 8), y > area.y - area.hh + 42, q.y < area.y + area.hh - 34, !name.isEmpty else { return }
            if dot { ring(q.x, q.y, 2, 2, c) }
            let short = name.count > 34 ? String(name.prefix(32)) + ".." : name, half = Double(short.count) * 3.9 + 4, x = clamp(q.x, area.x - area.hw + half, area.x + area.hw - half)
            guard always || !used.contains(where: { abs($0.x - x) < $0.half + half && abs($0.y - y) < 15 }) else { return }
            used.append((x, y, half)); text(short, x, y, 12, .center, c)
        }
        for f in d.mates { label(f.name, f.at, Self.mate, always: true) }
        let field = airfieldSize(d.lat) + 6
        for s in d.stops { label(s.name, s.at, Self.orange, dot: true) }
        guard size > 128 * 128 else { return } // airports near you would all be in one spot
        for p in d.ports { label("\(d.ports.firstIndex { $0.at == p.at }! + 1) \(p.name)", p.at, p.chosen ? Self.sky : Self.paper, always: p.chosen, above: field) }
        for p in d.places where !d.ports.contains(where: { Strip.metres($0.at, p.at) < 1500 }) { label(p.name, p.at, Self.paper, above: field) }
        for f in d.finds where d.level > 8 { label(f.name, f.at, Self.rgb(0xffc857), dot: true) }
    }

    /// Height along the top of the big map, a scale and the controls along the bottom.
    private func bar(_ d: HudData) {
        let l = area.x - area.hw, t = area.y - area.hh, W = area.hw * 2, b = area.y + area.hh, m = d.metric
        box(l, t, W, 32, Self.rgb(0x0d1b2a, 0.8)); box(l, b - 30, W, 30, Self.rgb(0x0d1b2a, 0.8))
        text("\(Int((d.alt * (m ? 1 : 3.28084)).rounded())) \(m ? "m" : "ft")", l + 14, t + 16, 15); text(climbing(d), l + 118, t + 16, 13)
        text("\(max(0, Int((d.agl * (m ? 1 : 3.28084)).rounded()))) above ground", l + W - 14, t + 16, 13, .right)
        let unit = m ? 1000.0 : 1852, point = 40_075_016 * cos(d.lat * rad) / size, most = 110 * point / unit // the widest scale that fits
        let ten = pow(10, floor(log10(most))), nice = most / ten >= 5 ? ten * 5 : most / ten >= 2 ? ten * 2 : ten, wide = nice * unit / point
        stroke(l + 14, b - 12, l + 14 + wide, b - 12, 1, Self.paper); for e in [0, wide] { stroke(l + 14 + e, b - 17, l + 14 + e, b - 8, 1, Self.paper) }
        text((nice < 1 ? String(format: "%g", nice) : "\(Int(nice))") + (m ? " km" : " nm"), l + 22 + wide, b - 15, 12)
        text(d.pad ? "Right stick zooms, left stick press closes" : W > 460 ? "Scroll to zoom, N closes" : "N closes", l + W - 14, b - 15, 12, .right)
    }
}
