// The live screens in the cockpit: flight display, navigation, engines, map, radar. Drawn off the main thread.
import CoreGraphics
import Foundation
import Metal
import simd

/// What the instruments show.
struct Readout {
    struct Spot { var turn, km: Double, name: String, chosen: Bool, up = 0.0 } // turn: degrees right of the nose. up: metres above
    var ias = 0.0, mach = 0.0, tas = 0.0, alt = 0.0, agl = 0.0, climb = 0.0 // knots, feet, feet a minute
    var pitch = 0.0, bank = 0.0, heading = 0.0, power = 0.0, fuel = 1.0, g = 1.0, gear = 1.0, flaps = 0.0, boost = 0.0
    var stall = false, auto = false, fixedGear = false, prop = false, vs = 60.0, vmax = 300.0, left = 0.0, time = 0.0, engines = 2 // knots; kilometres left in the tank
    var windFrom = 0.0, wind = 0.0, lon = 0.0, lat = 0.0
    var fields: [Spot] = [], craft: [Spot] = []
}

final class Screens {
    enum Style { case boeing, airbus, garmin, fighter, future }
    enum Page { case flight, navigation, engines, map, radar, systems, ball, compass, wide }
    struct Slot { var page: Page, w: CGFloat, h: CGFloat, style: Style } // in points; at most 640 by 512
    static let W = 2560, H = 512, each = 640
    private let device: MTLDevice, ink: Ink, context: CGContext
    private var sheets: [MTLTexture] = [], shown = 0, busy = false, turn = 0
    private let work = DispatchQueue(label: "cockpit screens", qos: .userInitiated)
    private(set) var slots: [Slot] = []
    var texture: MTLTexture? { sheets.isEmpty ? nil : sheets[shown] }
    init?(_ d: MTLDevice) {
        guard let c = CGContext(data: nil, width: Self.W, height: Self.H, bitsPerComponent: 8, bytesPerRow: Self.W * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        device = d; context = c; ink = Ink(c)
        let t = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm_srgb, width: Self.W, height: Self.H, mipmapped: false); t.usage = .shaderRead
        sheets = (0..<3).compactMap { _ in d.makeTexture(descriptor: t) }; if sheets.count < 3 { return nil }
    }
    func use(_ s: [Slot]) { work.sync { slots = s; turn = 0 } }
    /// Where a slot is on the sheet, from 0 to 1.
    static func place(_ n: Int, _ s: Slot) -> CGRect { CGRect(x: CGFloat(n * each) / CGFloat(W), y: 0, width: s.w / CGFloat(W), height: s.h / CGFloat(H)) }

    /// Draws the newest values, unless it is still at it. The flight display every time, the others in turn.
    func update(_ r: Readout, wait: Bool) {
        if wait { work.sync { draw(r, all: true) }; shown = (shown + 1) % 3; return }
        if busy { return }; busy = true
        work.async { [self] in draw(r, all: false); DispatchQueue.main.async { [self] in shown = (shown + 1) % 3; busy = false } }
    }
    private func draw(_ r: Readout, all: Bool) {
        turn += 1
        for (n, s) in slots.enumerated() {
            let quick = s.page == .flight || s.page == .ball || s.page == .wide || s.page == .compass; if !all, !quick, turn % 4 != n % 4, turn > 6 { continue }
            context.saveGState(); context.clip(to: CGRect(x: CGFloat(n * Self.each), y: CGFloat(Self.H) - s.h, width: s.w, height: s.h)); context.translateBy(x: CGFloat(n * Self.each), y: CGFloat(Self.H) - s.h)
            ink.fill(CGRect(x: 0, y: 0, width: s.w, height: s.h), Ink.hex(0x020304)); page(s, r); context.restoreGState()
        }
        if let d = context.data { sheets[(shown + 1) % 3].replace(region: MTLRegionMake2D(0, 0, Self.W, Self.H), mipmapLevel: 0, withBytes: d, bytesPerRow: Self.W * 4) }
    }
    private func page(_ s: Slot, _ r: Readout) {
        switch s.page {
        case .flight: flight(s.w, s.h, r, s.style)
        case .navigation: navigation(s.w, s.h, r, s.style)
        case .engines: engines(s.w, s.h, r, s.style)
        case .map: map(s.w, s.h, r)
        case .radar: radar(s.w, s.h, r)
        case .systems: systems(s.w, s.h, r, s.style)
        case .ball: ball(s.w, s.h, r)
        case .compass: compass(s.w, s.h, r)
        case .wide: wide(s.w, s.h, r)
        }
    }
    // Colours that every maker shares.
    private static let white = Ink.hex(0xf2f4f2), green = Ink.hex(0x3ff06a), cyan = Ink.hex(0x35d8f5), magenta = Ink.hex(0xff62f0), amber = Ink.hex(0xffb020), red = Ink.hex(0xff3a30), grey = Ink.hex(0x8c9296), dim = Ink.hex(0x3c4246), yellow = Ink.hex(0xffe23a)

    private func whole(_ v: Double, _ step: Double = 1) -> String { v.isFinite && abs(v) < 1e15 ? String(Int((v / step).rounded() * step)) : "-" }
    /// Sky, ground and pitch lines behind everything else, around a middle point. size: points a degree.
    private func horizon(_ r: Readout, _ area: CGRect, _ cx: CGFloat, _ cy: CGFloat, _ size: CGFloat, _ style: Style, round: CGFloat) {
        let c = context; c.saveGState(); c.addPath(CGPath(roundedRect: area, cornerWidth: round, cornerHeight: round, transform: nil)); c.clip()
        c.translateBy(x: cx, y: cy); c.rotate(by: CGFloat(r.bank * rad)); let lift = -CGFloat(r.pitch) * size
        let sky: Int, land: Int; switch style { case .airbus: sky = 0x2a9be0; land = 0x8a5a24; case .garmin: sky = 0x1f6fd0; land = 0x6b4a1e; case .fighter: sky = 0x1b4f9c; land = 0x5a3c1a; case .future: sky = 0x0c3a5c; land = 0x2a2230; case .boeing: sky = 0x1a86d8; land = 0x7c4f1c }
        let big: CGFloat = 1600; ink.fill(CGRect(x: -big, y: lift, width: 2 * big, height: big), Ink.hex(sky)); ink.fill(CGRect(x: -big, y: lift - big, width: 2 * big, height: big), Ink.hex(land))
        if style == .garmin || style == .future { // lighter towards the horizon
            for k in 0..<6 { ink.fill(CGRect(x: -big, y: lift, width: 2 * big, height: CGFloat(6 - k) * 13), CGColor(srgbRed: 0.75, green: 0.88, blue: 1, alpha: 0.075)) }
        }
        ink.line(-big, lift, big, lift, Self.white, 2.5)
        let near = Int((r.pitch / 2.5).rounded())
        for k in (near - 9)...(near + 9) where k != 0 && abs(k) <= 36 {
            let y = lift + CGFloat(k) * 2.5 * size, half: CGFloat = k % 4 == 0 ? 52 : k % 2 == 0 ? 28 : 13; if abs(y) > area.height * 0.36 { continue }
            ink.line(-half, y, half, y, Self.white, 2)
            if k % 4 == 0 { let t = String(abs(k) * 5 / 2); ink.text(t, -half - 8, y, 13, Self.white, .right); ink.text(t, half + 8, y, 13, Self.white, .left) }
        }
        c.restoreGState()
    }
    private func bankScale(_ r: Readout, _ cx: CGFloat, _ cy: CGFloat, _ R: CGFloat) {
        for a in [-60, -45, -30, -20, -10, 10, 20, 30, 45, 60] as [CGFloat] { let p = Ink.polar(cx, cy, R, a), q = Ink.polar(cx, cy, R + (abs(a) == 30 || abs(a) == 60 ? 16 : 9), a); ink.line([p, q], Self.white, 2) }
        ink.shape([CGPoint(x: cx, y: cy + R), CGPoint(x: cx - 8, y: cy + R + 14), CGPoint(x: cx + 8, y: cy + R + 14)], Self.white)
        let b = -CGFloat(r.bank); ink.shape([Ink.polar(cx, cy, R - 1, b), Ink.polar(cx, cy, R - 15, b - 4.4), Ink.polar(cx, cy, R - 15, b + 4.4)], abs(r.bank) > 45 ? Self.amber : Self.white)
    }
    /// A moving scale with the present value in a box. right: whether the figures stand to the right of the line.
    private func tape(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ v: Double, step: Double, every: Int, span: Double, right: Bool, _ style: Style, box: CGFloat = 20, marks: [(Double, Double, CGColor)] = []) {
        let c = context, mid = y + h / 2, k = h / CGFloat(span), edge = right ? x : x + w; c.saveGState(); c.clip(to: CGRect(x: x - 14, y: y, width: w + 28, height: h))
        ink.fill(CGRect(x: x, y: y, width: w, height: h), style == .garmin || style == .future ? CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.45) : Ink.hex(style == .airbus ? 0x4a5056 : 0x3a3f46))
        for (a, b, color) in marks { let lo = mid + CGFloat(a - v) * k, hi = mid + CGFloat(b - v) * k; ink.fill(CGRect(x: right ? x - 7 : x + w, y: lo, width: 7, height: hi - lo), color) }
        let first = Int(((v - span / 2) / step).rounded(.down)), last = Int(((v + span / 2) / step).rounded(.up))
        for n in first...last where Double(n) * step >= (step < 50 ? 0 : -2000) {
            let q = mid + CGFloat(Double(n) * step - v) * k, big = n % every == 0; ink.line(edge, q, edge + (right ? 1 : -1) * (big ? 11 : 7), q, Self.white, 2)
            if big { ink.text(String(Int(Double(n) * step)), right ? edge + 16 : edge - 16, q, step < 50 ? 14 : 12.5, Self.white, right ? .left : .right) }
        }
        c.restoreGState()
        let bw = w + 4, by = mid - box, frame = CGRect(x: right ? x + 6 : x - 10, y: by, width: bw, height: 2 * box); ink.fill(frame, Ink.hex(0x000000)); ink.box(frame.minX, frame.minY, frame.width, frame.height, style == .airbus ? Self.yellow : Self.white, 2)
        ink.text(whole(v, step < 50 ? 1 : 10), frame.maxX - 8, mid, step < 50 ? 20 : 17, style == .airbus ? Self.green : Self.white, .right)
    }

    @_optimize(none) private func flight(_ w: CGFloat, _ h: CGFloat, _ r: Readout, _ style: Style) {
        let full = style == .garmin || style == .future, cx = w * (full ? 0.46 : 0.47), cy = h * 0.52
        let area = full ? CGRect(x: 0, y: 0, width: w, height: h) : CGRect(x: w * 0.215, y: h * 0.23, width: w * 0.51, height: h * 0.60)
        horizon(r, area, cx, cy, h * (style == .garmin ? 0.013 : 0.0145), style, round: full ? 0 : style == .airbus ? 70 : 22); bankScale(r, cx, cy, h * 0.245)
        let wing: CGColor = style == .airbus || full ? Self.yellow : Ink.hex(0x101010) // the aircraft itself
        for q in [CGFloat(-1), 1] {
            let p = [CGPoint(x: cx + q * 34, y: cy - 13), CGPoint(x: cx + q * 34, y: cy + 3), CGPoint(x: cx + q * 86, y: cy + 3), CGPoint(x: cx + q * 86, y: cy - 3), CGPoint(x: cx + q * 41, y: cy - 3), CGPoint(x: cx + q * 41, y: cy - 13)]; ink.shape(p, wing); ink.line(p, Self.white, 1.4, closed: true)
        }
        ink.fill(CGRect(x: cx - 4, y: cy - 4, width: 8, height: 8), wing); ink.box(cx - 4, cy - 4, 8, 8, Self.white, 1.4)
        let slow = r.vs, over = r.vmax
        tape(w * 0.045, h * 0.17, w * 0.13, h * 0.68, r.ias, step: 10, every: 2, span: style == .garmin ? 70 : 120, right: false, style, marks: [(-100, slow, Self.red), (slow, slow * 1.12, Self.amber), (over, over + 3000, Self.red)] + (style == .garmin ? [(slow * 1.12, over * 0.8, Ink.hex(0x22b04a)), (over * 0.8, over, Self.yellow)] : []))
        tape(w * 0.765, h * 0.17, w * 0.145, h * 0.68, r.alt, step: 100, every: 2, span: 900, right: true, style)
        // The rate of climb, on its own narrow scale.
        let vx = w * 0.955, vy = h * 0.51, most: CGFloat = h * 0.25; for (k, t) in [(-1.0, "6"), (-0.62, "2"), (-0.36, "1"), (0, ""), (0.36, "1"), (0.62, "2"), (1, "6")] { ink.line(vx, vy + CGFloat(k) * most, vx + 7, vy + CGFloat(k) * most, Self.white, 1.6); ink.text(t, vx + 17, vy + CGFloat(k) * most, 10, Self.white) }
        let a = min(abs(r.climb) / 1000, 6), bend = a < 1 ? a * 0.36 : a < 2 ? 0.36 + (a - 1) * 0.26 : 0.62 + (a - 2) * 0.095, to = vy + CGFloat(r.climb < 0 ? -bend : bend) * most; ink.line(vx + 26, vy, vx + 2, to, style == .airbus ? Self.green : Self.white, 3)
        if abs(r.climb) > 400 { ink.text(whole(abs(r.climb), 100), w * 0.955, r.climb > 0 ? h * 0.83 : h * 0.20, 12, Self.white) }
        // Which way it points.
        let hy = h * 0.075, hw = w * 0.51, hx = cx, c = context; ink.fill(CGRect(x: hx - hw / 2, y: hy - 22, width: hw, height: 38), Ink.hex(0x33383e, full ? 0.7 : 1)); c.saveGState(); c.clip(to: CGRect(x: hx - hw / 2, y: hy - 22, width: hw, height: 60))
        let from = Int(r.heading / 5) - 6; for k in from...(from + 13) { let d = (CGFloat(k) * 5 - CGFloat(r.heading)) * hw / 60; ink.line(hx + d, hy + 16, hx + d, hy + (k % 2 == 0 ? 6 : 10), Self.white, 1.8); if k % 2 == 0 { let v = ((k * 5) % 360 + 360) % 360; ink.text(v % 90 == 0 ? ["N", "E", "S", "W"][v / 90] : String(v / 10), hx + d, hy - 7, k % 6 == 0 ? 15 : 12, Self.white) } }
        c.restoreGState(); ink.shape([CGPoint(x: hx, y: hy + 14), CGPoint(x: hx - 9, y: hy + 28), CGPoint(x: hx + 9, y: hy + 28)], style == .airbus ? Self.yellow : Self.white)
        // What the autopilot is doing, along the top.
        let my = h * 0.94, on = r.auto ? Self.green : Self.white; for x in [0.36, 0.60] as [CGFloat] where !full { ink.line(w * x, h * 0.90, w * x, h * 0.985, Self.dim, 1.6) }
        if full { ink.fill(CGRect(x: 0, y: h * 0.905, width: w, height: h * 0.095), Ink.hex(0x0b0e12)) }
        ink.text(r.auto ? "SPEED" : "MAN", w * 0.23, my, 14, on); ink.text(r.auto ? "HDG" : "-", w * 0.48, my, 14, on); ink.text(r.auto ? "ALT HOLD" : "-", w * 0.74, my, 14, on)
        if r.auto { ink.text(style == .airbus ? "AP1" : "CMD", cx, h * 0.865, 15, Self.green) }
        ink.text(String(format: "%.2f", r.mach) + (style == .airbus ? "" : " M"), w * 0.11, h * 0.115, 14, style == .airbus ? Self.green : Self.white)
        if r.agl < 2500 { ink.text(whole(r.agl, r.agl > 100 ? 10 : 1), cx, h * 0.265, 18, r.agl < 200 ? Self.amber : style == .boeing ? Self.white : Self.green) }
        if r.stall { ink.text("STALL", cx, cy + h * 0.13, 26, Self.red) }
    }
    /// The round scale of the compass, turned so that the nose is on top.
    private func rose(_ x: CGFloat, _ y: CGFloat, _ R: CGFloat, _ hdg: Double, from a: Int = -180, to b: Int = 180, size: CGFloat = 14, _ k: CGColor = Screens.white) {
        for t in 0..<72 { var d = Double(t * 5) - hdg; d = (d + 540).truncatingRemainder(dividingBy: 360) - 180; if d < Double(a) || d > Double(b) { continue }
            ink.line([Ink.polar(x, y, R, CGFloat(d)), Ink.polar(x, y, R - (t % 2 == 0 ? 13 : 7), CGFloat(d))], k, 1.8)
            if t % 6 == 0 { let p = Ink.polar(x, y, R - 25, CGFloat(d)); context.saveGState(); context.translateBy(x: p.x, y: p.y); context.rotate(by: -CGFloat(d * rad)); ink.text(t % 18 == 0 ? ["N", "E", "S", "W"][t / 18] : String(t / 2), 0, 0, size, k); context.restoreGState() } }
    }
    private func own(_ x: CGFloat, _ y: CGFloat, _ k: CGColor, _ s: CGFloat = 1) { ink.line(x, y + 14 * s, x, y - 20 * s, k, 3 * s); ink.line(x - 15 * s, y, x + 15 * s, y, k, 3 * s); ink.line(x - 7 * s, y - 17 * s, x + 7 * s, y - 17 * s, k, 3 * s) }
    /// How far the picture reaches, so that the nearest places are on it.
    private func reach(_ r: Readout) -> Double { let far = r.fields.first { $0.chosen }?.km ?? r.fields.first?.km ?? 30; return [10.0, 20, 40, 80, 160, 320].first { $0 * 1.852 > far * 1.08 } ?? 640 } // sea miles
    private func places(_ r: Readout, _ x: CGFloat, _ y: CGFloat, _ k: CGFloat, _ most: CGFloat, _ style: Style) {
        for q in r.fields { let d = CGFloat(q.km / 1.852) * k; if d > most { continue }; let p = Ink.polar(x, y, d, CGFloat(q.turn)), c = q.chosen ? Self.magenta : style == .airbus ? Self.green : Self.cyan
            if q.chosen { context.setLineDash(phase: 0, lengths: style == .airbus ? [12, 7] : []); ink.line([CGPoint(x: x, y: y), p], style == .airbus ? Self.green : Self.magenta, 2.6); context.setLineDash(phase: 0, lengths: []) }
            ink.ring(p.x, p.y, 7, c, 2.4); ink.line(p.x, p.y + 11, p.x, p.y - 11, c, 1.6); ink.text(String(q.name.prefix(12)).uppercased(), p.x + 14, p.y + 7, 12, c, .left) }
        for q in r.craft { let d = CGFloat(q.km / 1.852) * k; if d > most { continue }; let p = Ink.polar(x, y, d, CGFloat(q.turn)); ink.line([CGPoint(x: p.x, y: p.y + 7), CGPoint(x: p.x + 6, y: p.y), CGPoint(x: p.x, y: p.y - 7), CGPoint(x: p.x - 6, y: p.y)], Self.white, 1.8, closed: true); let u = Int((q.up * 3.28084 / 100).rounded()); ink.text((u < 0 ? "-" : "+") + String(format: "%02d", abs(u)), p.x, p.y + (u < 0 ? -16 : 16), 10, Self.white) }
    }
    private func navigation(_ w: CGFloat, _ h: CGFloat, _ r: Readout, _ style: Style) {
        let x = w / 2, y = h * 0.17, R = h * 0.64, far = reach(r), k = R / CGFloat(far)
        ink.arc(x, y, R, -62, 62, Self.white, 2); context.setLineDash(phase: 0, lengths: [5, 6]); ink.arc(x, y, R / 2, -62, 62, Self.grey, 1.5); context.setLineDash(phase: 0, lengths: []); rose(x, y, R + 13, r.heading, from: -60, to: 60)
        ink.text(whole(far / 2), Ink.polar(x, y, R / 2, -52).x - 14, Ink.polar(x, y, R / 2, -52).y, 12, Self.cyan)
        context.saveGState(); context.clip(to: CGRect(x: 0, y: 0, width: w, height: h * 0.86)); places(r, x, y, k, R, style); context.restoreGState()
        own(x, y, style == .airbus ? Self.yellow : Self.white, 1.1); ink.line(x, y + 20, x, y + R, style == .airbus ? Self.green : Self.white, 1.4)
        let v = (Int(r.heading.rounded()) % 360 + 360) % 360; ink.fill(CGRect(x: x - 34, y: h * 0.925, width: 68, height: 30), Ink.hex(0)); ink.box(x - 34, h * 0.925, 68, 30, style == .airbus ? Self.yellow : Self.white, 2); ink.text(String(format: "%03d", v), x, h * 0.925 + 15, 19, style == .airbus ? Self.green : Self.white)
        ink.text("GS", 16, h * 0.95, 11, Self.white, .left); ink.text(whole(r.tas), 40, h * 0.95, 16, Self.green, .left); ink.text("TAS", 92, h * 0.95, 11, Self.white, .left); ink.text(whole(r.tas), 126, h * 0.95, 16, Self.green, .left)
        ink.text(String(format: "%03d°/%02d", Int(r.windFrom), Int(r.wind * 1.94384)), 16, h * 0.895, 14, Self.green, .left)
        if r.wind > 0.5 { let a = CGFloat(r.windFrom - r.heading), p = CGPoint(x: 34, y: h * 0.82), q = Ink.polar(p.x, p.y, 15, a), t = Ink.polar(p.x, p.y, -15, a); ink.line([q, t], Self.green, 2.4); ink.line([Ink.polar(t.x, t.y, 9, a - 32), t, Ink.polar(t.x, t.y, 9, a + 32)], Self.green, 2.4) }
        if let f = r.fields.first(where: { $0.chosen }) { ink.text(String(f.name.prefix(14)).uppercased(), w - 14, h * 0.95, 14, Self.magenta, .right); ink.text(String(format: "%.1f NM", f.km / 1.852), w - 14, h * 0.90, 14, Self.white, .right); let m = f.km / 1.852 / max(r.tas, 30) * 60; ink.text(m < 600 ? String(format: "%d MIN", Int(m.rounded(.up))) : "", w - 14, h * 0.85, 13, Self.white, .right) }
    }
    /// A round gauge with its figure beside the hand.
    private func gauge(_ x: CGFloat, _ y: CGFloat, _ R: CGFloat, _ v: Double, _ s: String, limit: Double, _ style: Style, name: String = "") {
        let full: CGFloat = 210, a = 90 + CGFloat(clamp(v, 0, 1.05)) * full, k = v > limit ? Self.amber : style == .airbus ? Self.green : Self.white
        if style == .boeing || style == .future { context.setFillColor(Ink.hex(0x3b444c)); context.beginPath(); context.move(to: CGPoint(x: x, y: y)); context.addArc(center: CGPoint(x: x, y: y), radius: R, startAngle: 0, endAngle: (90 - a) * .pi / 180, clockwise: true); context.closePath(); context.fillPath() }
        ink.arc(x, y, R, 90, 90 + full, Self.white, 2.6); ink.arc(x, y, R, 90 + full * CGFloat(limit), 90 + full * 1.02, Self.red, 5)
        for t in 0...5 { let q = 90 + full * CGFloat(t) / 5; ink.line([Ink.polar(x, y, R, q), Ink.polar(x, y, R - 8, q)], Self.white, 1.8) }
        ink.line([CGPoint(x: x, y: y), Ink.polar(x, y, R * 0.96, a)], k, 4); ink.fill(CGRect(x: x + 2, y: y + 5, width: R * 1.02, height: 25), Ink.hex(0)); ink.box(x + 2, y + 5, R * 1.02, 25, style == .airbus ? Self.grey : Self.white, 1.6); ink.text(s, x + R * 0.98, y + 17.5, 16, k, .right); ink.text(name, x, y - R - 12, 11, Self.cyan)
    }
    @_optimize(none) private func engines(_ w: CGFloat, _ h: CGFloat, _ r: Readout, _ style: Style) {
        let n = r.prop ? 1 : min(r.engines, 2), R = h * 0.115, idle = r.prop ? 0.28 : 0.21, k = idle + (1 - idle) * r.power
        for e in 0..<n {
            let x = n == 1 ? w * 0.30 : w * (e == 0 ? 0.27 : 0.70), s = e == 0 ? 0.0 : 0.003
            if r.prop { gauge(x, h * 0.80, R, k, whole(700 + 2000 * r.power, 10), limit: 0.985, style, name: "RPM"); gauge(w * 0.72, h * 0.80, R, 0.25 + 0.72 * r.power, String(format: "%.1f", 10 + 19.5 * r.power), limit: 0.99, style, name: "MAN IN") }
            else { gauge(x, h * 0.83, R, k + s, String(format: "%.1f", (k + s) * 100), limit: 0.985, style); gauge(x, h * 0.56, R, 0.36 + 0.5 * r.power + r.boost * 0.12 + s, whole(390 + 470 * r.power + r.boost * 90 + s * 900), limit: 0.94, style) }
        }
        if !r.prop { ink.text(style == .airbus ? "N1 %" : "N1", w * 0.485, h * 0.82, 12, Self.cyan); ink.text("EGT", w * 0.485, h * 0.55, 12, Self.cyan) }
        else { for (i, (t, v, s)) in [("OIL °F", 0.55 + 0.1 * r.power, whole(172 + 18 * r.power)), ("OIL PSI", 0.52 + 0.14 * r.power, whole(48 + 14 * r.power)), ("CHT °F", 0.45 + 0.3 * r.power, whole(300 + 78 * r.power)), ("EGT °F", 0.5 + 0.3 * r.power, whole(1180 + 220 * r.power, 5))].enumerated() { let y = h * (0.575 - CGFloat(i) * 0.075); ink.text(t, 18, y, 12, Self.cyan, .left); ink.line(w * 0.32, y - 3, w * 0.74, y - 3, Ink.hex(0x22b04a), 5); let p = w * (0.32 + 0.42 * CGFloat(v)); ink.shape([CGPoint(x: p, y: y - 3), CGPoint(x: p - 7, y: y + 9), CGPoint(x: p + 7, y: y + 9)], Self.white); ink.text(s, w - 16, y, 14, Self.white, .right) } }
        ink.line(12, h * 0.275, w - 12, h * 0.275, Self.dim, 1.6)
        let low = r.fuel < 0.2; ink.text("FUEL", 18, h * 0.225, 12, Self.cyan, .left); ink.text(whole(r.fuel * 100) + "%", w * 0.40, h * 0.225, 16, low ? Self.amber : Self.green, .right); if r.left > 0 { ink.text(whole(r.left / 1.852, 10) + " NM", w * 0.40, h * 0.165, 13, Self.white, .right) }
        ink.box(18, h * 0.085, w * 0.36, 13, Self.white, 1.6); ink.fill(CGRect(x: 19.5, y: h * 0.085 + 1.5, width: (w * 0.36 - 3) * CGFloat(clamp(r.fuel, 0, 1)), height: 10), low ? Self.amber : Self.green)
        ink.text("FLAPS", w * 0.50, h * 0.225, 12, Self.cyan, .left); ink.text(r.flaps < 0.03 ? "UP" : whole(r.flaps * 40), w - 18, h * 0.225, 16, Self.green, .right)
        ink.text("GEAR", w * 0.50, h * 0.12, 12, Self.cyan, .left); wheels(w * 0.78, h * 0.115, r, 1)
    }
    private func wheels(_ x: CGFloat, _ y: CGFloat, _ r: Readout, _ s: CGFloat) { let down = r.gear > 0.99, moving = r.gear > 0.01 && !down; for (a, b) in [(0, 15), (-26, -9), (26, -9)] as [(CGFloat, CGFloat)] { let q = CGRect(x: x + a * s - 10 * s, y: y + b * s - 9 * s, width: 20 * s, height: 18 * s); if down { ink.fill(q, Ink.hex(0x1fae4a), round: 3) }; ink.box(q.minX, q.minY, q.width, q.height, down ? Self.green : moving ? Self.amber : Self.dim, 2, round: 3) } }

    private func map(_ w: CGFloat, _ h: CGFloat, _ r: Readout) { // a moving map, with a strip for the engine at the left
        let s = w * 0.23, x = s + (w - s) / 2, y = h * 0.42, far = reach(r), k = h * 0.42 / CGFloat(far); ink.fill(CGRect(x: s, y: 0, width: w - s, height: h), Ink.hex(0x0a1a12))
        for n in -8...8 { let g = CGFloat(n) * h * 0.14, a = CGFloat(-r.heading) , u = Ink.polar(x, y, g, a + 90), d = Ink.polar(0, 0, h, a), v = Ink.polar(x, y, g, a), e = Ink.polar(0, 0, h, a + 90); context.saveGState(); context.clip(to: CGRect(x: s, y: 0, width: w - s, height: h)); ink.line(u.x - d.x, u.y - d.y, u.x + d.x, u.y + d.y, Ink.hex(0x1c3a2a), 1.2); ink.line(v.x - e.x, v.y - e.y, v.x + e.x, v.y + e.y, Ink.hex(0x1c3a2a), 1.2); context.restoreGState() }
        ink.ring(x, y, h * 0.42, Self.grey, 1.6); ink.ring(x, y, h * 0.21, Self.dim, 1.4); rose(x, y, h * 0.42, r.heading, size: 12); context.saveGState(); context.clip(to: CGRect(x: s, y: 0, width: w - s, height: h)); places(r, x, y, k, h * 0.75, .garmin); context.restoreGState(); own(x, y, Self.white, 1)
        ink.text(whole(far) + " NM", x + h * 0.30, y + h * 0.34, 12, Self.white, .left); ink.fill(CGRect(x: s, y: h * 0.925, width: w - s, height: h * 0.075), Ink.hex(0x0b0e12)); ink.text("GS \(whole(r.tas))KT", s + 14, h * 0.963, 13, Self.white, .left); if let f = r.fields.first(where: { $0.chosen }) { ink.text(String(f.name.prefix(16)).uppercased() + String(format: "  %.1fNM", f.km / 1.852), w - 14, h * 0.963, 13, Self.magenta, .right) }
        ink.fill(CGRect(x: 0, y: 0, width: s, height: h), Ink.hex(0x0b0d10)); ink.line(s, 0, s, h, Self.grey, 1.6); gauge(s * 0.46, h * 0.86, s * 0.30, 0.28 + 0.72 * r.power, whole(700 + 2000 * r.power, 10), limit: 0.985, .garmin)
        for (i, (t, v, q)) in [("POWER %", r.power, whole(r.power * 100)), ("MAN IN", 0.25 + 0.72 * r.power, String(format: "%.1f", 10 + 19.5 * r.power)), ("OIL °F", 0.6, whole(172 + 18 * r.power)), ("FUEL %", r.fuel, whole(r.fuel * 100)), ("FLAPS %", r.flaps, whole(r.flaps * 100))].enumerated() { let b = h * (0.63 - CGFloat(i) * 0.125); ink.text(t, 10, b, 10.5, Self.cyan, .left); ink.text(q, s - 10, b, 13, i == 3 && r.fuel < 0.2 ? Self.amber : Self.white, .right); ink.line(10, b - 19, s - 10, b - 19, i == 3 ? Self.grey : Ink.hex(0x22b04a), 4); let p = 10 + (s - 20) * CGFloat(clamp(v, 0, 1)); ink.shape([CGPoint(x: p, y: b - 19), CGPoint(x: p - 6, y: b - 9), CGPoint(x: p + 6, y: b - 9)], Self.white) }
    }
    private func radar(_ w: CGFloat, _ h: CGFloat, _ r: Readout) { // what is ahead, by direction and distance
        let g = Self.green, soft = Ink.hex(0x1c7a38), x = w / 2, b = h * 0.14, t = h * 0.86, side = (t - b) / 2; ink.box(x - side, b, 2 * side, t - b, soft, 1.6)
        for k in 1..<4 { let q = b + (t - b) * CGFloat(k) / 4; ink.line(x - side, q, x - side + 12, q, g, 1.6); ink.line(x + side, q, x + side - 12, q, g, 1.6) }; ink.line(x, b, x, b + 12, g, 1.6); ink.line(x, t, x, t - 12, g, 1.6)
        let sweep = CGFloat(sin(r.time * 1.6)) * side * 0.97; for k in 0..<5 { ink.line(x + sweep - CGFloat(k) * 4 * CGFloat(cos(r.time * 1.6) < 0 ? -1 : 1), b, x + sweep - CGFloat(k) * 4 * CGFloat(cos(r.time * 1.6) < 0 ? -1 : 1), t, Ink.hex(0x3ff06a, 0.55 / CGFloat(k + 1)), 2.4) }
        for q in r.craft where abs(q.turn) < 60 && q.km < 74 { let p = CGPoint(x: x + CGFloat(q.turn / 60) * side, y: b + CGFloat(q.km / 74) * (t - b)); ink.fill(CGRect(x: p.x - 7, y: p.y - 4.5, width: 14, height: 9), g); ink.text(whole(max(0, q.up * 3.28084 + r.alt) / 1000), p.x, p.y + 15, 11, g) }
        let c = context; c.saveGState(); c.translateBy(x: x, y: h / 2); c.rotate(by: CGFloat(r.bank * rad)); let y = -CGFloat(r.pitch) * 3.2; for q in [CGFloat(-1), 1] { ink.line([CGPoint(x: q * 22, y: y), CGPoint(x: q * 74, y: y), CGPoint(x: q * 74, y: y - 9)], g, 2) }; c.restoreGState()
        ink.text(whole(r.ias), x - side, h * 0.92, 15, g, .left); ink.text(whole(r.alt, 10), x + side, h * 0.92, 15, g, .right); ink.text("40", x + side - 18, t - 16, 12, g); ink.text(String(format: "M %.2f", r.mach), x - side, h * 0.075, 13, g, .left); ink.text(String(format: "%.1f G", r.g), x + side, h * 0.075, 13, g, .right); ink.text("RWS", x, h * 0.92, 13, g); ink.text(String(format: "%03d", (Int(r.heading.rounded()) % 360 + 360) % 360), x, h * 0.075, 13, g)
    }
    private func systems(_ w: CGFloat, _ h: CGFloat, _ r: Readout, _ style: Style) {
        let jet = style == .fighter, k = jet ? Self.green : Self.white, list: [(String, String, Bool)] = [("POWER", whole(r.power * 100) + " %", false), ("TURBO", r.boost > 0.05 ? "ON" : "READY", r.boost > 0.05), ("FUEL", whole(r.fuel * 100) + " %", r.fuel < 0.2), ("RANGE", r.left > 0 ? whole(r.left / 1.852, 10) + " NM" : "UNLIMITED", false), ("FLAPS", r.flaps < 0.03 ? "UP" : whole(r.flaps * 40), false), ("LOAD", String(format: "%.1f G", r.g), false), ("MACH", String(format: "%.2f", r.mach), false)]
        ink.text(jet ? "ENG / FUEL" : "SYSTEMS", w / 2, h * 0.93, 15, jet ? Self.green : Self.cyan); ink.line(w * 0.07, h * 0.885, w * 0.93, h * 0.885, Self.dim, 1.6)
        for (i, q) in list.enumerated() { let y = h * (0.82 - CGFloat(i) * 0.083); ink.text(q.0, w * 0.08, y, 14, jet ? Self.green : Self.cyan, .left); ink.text(q.1, w * 0.92, y, 16, q.2 ? Self.amber : k, .right) }
        if !r.fixedGear { ink.text("WHEELS", w * 0.08, h * 0.13, 14, jet ? Self.green : Self.cyan, .left); wheels(w * 0.72, h * 0.13, r, 1.15) }
    }
    /// The gyro horizon of older panels: a ball behind round glass.
    private func ball(_ w: CGFloat, _ h: CGFloat, _ r: Readout) {
        let x = w / 2, y = h / 2, R = min(w, h) / 2, c = context; c.saveGState(); c.addEllipse(in: CGRect(x: x - R, y: y - R, width: 2 * R, height: 2 * R)); c.clip(); c.translateBy(x: x, y: y); c.rotate(by: CGFloat(r.bank * rad)); let k = R / 48, lift = -CGFloat(clamp(r.pitch, -90, 90)) * k
        ink.fill(CGRect(x: -900, y: lift, width: 1800, height: 1800), Ink.hex(0x4a90c4)); ink.fill(CGRect(x: -900, y: lift - 1800, width: 1800, height: 1800), Ink.hex(0x3d2a1a)); ink.line(-900, lift, 900, lift, Self.white, 4)
        for n in -8...8 where n != 0 { let q = lift + CGFloat(n) * 10 * k, half = R * (n % 3 == 0 ? 0.36 : 0.22); ink.line(-half, q, half, q, Self.white, 2.6); if n % 3 == 0 { ink.text(String(abs(n) * 10), -half - R * 0.10, q, R * 0.085, Self.white); ink.text(String(abs(n) * 10), half + R * 0.10, q, R * 0.085, Self.white) } }
        for a in [-60, -30, -20, -10, 0, 10, 20, 30, 60] as [CGFloat] { ink.line([Ink.polar(0, 0, R, a), Ink.polar(0, 0, R * (a == 0 ? 0.84 : 0.90), a)], Self.white, a == 0 ? 5 : 3) }
        c.restoreGState() // light falls on a ball unevenly
        for n in 0..<10 { ink.ring(x, y, R - CGFloat(n) * R * 0.022, CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.30 * CGFloat(10 - n) / 10), R * 0.024) }
        ink.line([CGPoint(x: x - R * 0.62, y: y), CGPoint(x: x - R * 0.22, y: y), CGPoint(x: x - R * 0.12, y: y - R * 0.10)], Ink.hex(0xff8a1e), R * 0.045); ink.line([CGPoint(x: x + R * 0.62, y: y), CGPoint(x: x + R * 0.22, y: y), CGPoint(x: x + R * 0.12, y: y - R * 0.10)], Ink.hex(0xff8a1e), R * 0.045); ink.disc(x, y, R * 0.03, Ink.hex(0xff8a1e))
        ink.shape([CGPoint(x: x, y: y + R * 0.80), CGPoint(x: x - R * 0.06, y: y + R * 0.68), CGPoint(x: x + R * 0.06, y: y + R * 0.68)], Ink.hex(0xff8a1e))
    }
    private func compass(_ w: CGFloat, _ h: CGFloat, _ r: Readout) {
        let x = w / 2, y = h / 2, R = min(w, h) / 2; ink.disc(x, y, R, Ink.hex(0x0c0d0e))
        for t in 0..<72 { let d = CGFloat(Double(t * 5) - r.heading); ink.line([Ink.polar(x, y, R * 0.96, d), Ink.polar(x, y, R * (t % 2 == 0 ? 0.83 : 0.89), d)], Self.white, t % 2 == 0 ? 3.4 : 2); if t % 6 == 0 { let p = Ink.polar(x, y, R * 0.67, d); context.saveGState(); context.translateBy(x: p.x, y: p.y); context.rotate(by: -d * .pi / 180); ink.text(t % 18 == 0 ? ["N", "E", "S", "W"][t / 18] : String(t / 2), 0, 0, R * 0.15, Self.white); context.restoreGState() } }
        if let f = r.fields.first(where: { $0.chosen }) { let d = CGFloat(f.turn); ink.shape([Ink.polar(x, y, R * 0.98, d), Ink.polar(x, y, R * 0.80, d - 6), Ink.polar(x, y, R * 0.80, d + 6)], Self.magenta) }
        let k = Ink.hex(0xff8a1e); ink.shape([CGPoint(x: x, y: y + R * 0.98), CGPoint(x: x - R * 0.06, y: y + R * 0.82), CGPoint(x: x + R * 0.06, y: y + R * 0.82)], k); own(x, y + R * 0.02, k, R / 62)
        for n in 0..<5 { ink.ring(x, y, R - CGFloat(n) * R * 0.02, CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.12 * CGFloat(5 - n)), R * 0.022) }
    }
    /// One screen right across, for the made-up fast jets.
    @_optimize(none) private func wide(_ w: CGFloat, _ h: CGFloat, _ r: Readout) {
        let teal = Ink.hex(0x4ff0e0), soft = Ink.hex(0x1d5c66); horizon(r, CGRect(x: w * 0.30, y: 0, width: w * 0.40, height: h), w * 0.5, h * 0.5, h * 0.02, .future, round: 0); bankScale(r, w * 0.5, h * 0.5, h * 0.33)
        ink.line([CGPoint(x: w * 0.5 - 60, y: h * 0.5), CGPoint(x: w * 0.5 - 22, y: h * 0.5), CGPoint(x: w * 0.5, y: h * 0.5 - 16), CGPoint(x: w * 0.5 + 22, y: h * 0.5), CGPoint(x: w * 0.5 + 60, y: h * 0.5)], teal, 4)
        for x in [0.30, 0.70] as [CGFloat] { ink.line(w * x, 0, w * x, h, soft, 2) }
        // Left: how fast and how hard it works. Right: how high and where to.
        for (cx, v, big, small, name) in [(w * 0.15, clamp(r.ias / max(r.vmax, 1), 0, 1), whole(r.ias), String(format: "MACH %.2f", r.mach), "KNOTS"), (w * 0.85, clamp(r.alt / 100_000, 0, 1), whole(r.alt, 10), whole(r.climb, 100) + " FPM", "FEET")] as [(CGFloat, Double, String, String, String)] {
            let R = min(h * 0.40, w * 0.115), cy = h * 0.52; ink.arc(cx, cy, R, -135, 135, soft, 9); ink.arc(cx, cy, R, -135, -135 + 270 * CGFloat(max(v, 0.004)), teal, 9); ink.text(big, cx, cy + 4, big.count > 5 ? 23 : 29, Self.white); ink.text(name, cx, cy + 36, 11, teal); ink.text(small, cx, cy - 32, 13, Self.white)
        }
        ink.text("PWR \(whole(r.power * 100))", w * 0.03, h * 0.07, 12, teal, .left); ink.text("FUEL \(whole(r.fuel * 100))", w * 0.27, h * 0.07, 12, r.fuel < 0.2 ? Self.amber : teal, .right); ink.text(String(format: "%.1f G", r.g), w * 0.73, h * 0.07, 12, teal, .left); ink.text(r.auto ? "AUTO" : "MANUAL", w * 0.97, h * 0.07, 12, r.auto ? Self.green : teal, .right)
        ink.text(String(format: "%03d", (Int(r.heading.rounded()) % 360 + 360) % 360), w * 0.5, h * 0.07, 17, Self.white); if r.boost > 0.05 { ink.text("TURBO", w * 0.15, h * 0.93, 14, Self.amber) }; if r.stall { ink.text("STALL", w * 0.5, h * 0.72, 22, Self.red) }
    }
}
