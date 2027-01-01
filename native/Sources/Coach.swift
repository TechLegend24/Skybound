// Works out the one thing to do next on the way to a runway.
import Foundation

struct Coach {
    struct Cue: Equatable { var text: String, good = false, urgent = false }
    /// Metres, metres a second and degrees. right: of the centreline. over: wheels above the runway's end. high: above the ideal path.
    var out = 0.0, right = 0.0, high = 0.0, over = 0.0, length = 0.0, slope = 0.0524, reach = 9000.0
    var track = 0.0, speed = 0.0, ias = 0.0, sink = 0.0 // track: how far right of the runway's direction you are going
    var turn = 0.0 // to the place to steer for, before you are lined up
    var vs = 26.0, big = false, engine = true, lined = false, steep = false, gear = true, flaps = 0.0, metric = false, pad = false

    /// How far off the path counts as the edge of the dial.
    var wide: Double { max(60, out * 0.1) }
    var tall: Double { max(15, (out + 300) * 0.025) }
    var aimSpeed: Double { vs * (!engine ? 1.45 : out > 4500 ? 1.5 : 1.3) }
    /// Ideal height above the runway's end here, and how fast to come down.
    var aimHeight: Double { max(0, (out + Approach.touch) * slope) }
    var aimSink: Double { out < 500 && over < (big ? 14 : 8) ? min(speed * slope, Landing.gentle) : speed * slope } // gentler for the last few metres
    /// Degrees to turn, right being positive, to come smoothly onto the centreline.
    var steer: Double { lined ? clamp(-right / (9 * max(speed, 25)) / rad, -25, 25) - track : turn }

    static func height(_ m: Double, _ metric: Bool) -> String { let x = abs(m) * (metric ? 1 : 3.28084); return "\(Int((x / 10).rounded()) * 10) \(metric ? "m" : "ft")" }
    private func way(_ a: Double) -> String { "\(Int(abs(a).rounded()))° \(a > 0 ? "right" : "left")" }

    var cue: Cue {
        func key(_ k: String, _ p: String) -> String { "(\(pad ? p : k))" }
        if steep { return Cue(text: "Too high to land from here, follow the arrow round", urgent: true) }
        guard lined else { return abs(turn) < 8 ? Cue(text: "Straight on, to line up with the runway", good: true) : abs(turn) > 150 ? Cue(text: "Turn around to line up") : Cue(text: "Turn \(way(turn)) to line up") }
        if engine, ias < vs * 1.12, over > 3 { return Cue(text: "Too slow, add power", urgent: true) }
        if !gear, out < 5000 { return Cue(text: "Put the wheels down \(key("G", "Y"))", urgent: true) }
        if out < -length * 0.45, over > 2, engine { return Cue(text: "Too far along, add power and go round", urgent: true) }
        if out < 500, over < (big ? 14 : 8) { return Cue(text: engine ? "Power off, ease the nose up" : "Ease the nose up", urgent: true) }
        if abs(right) > wide * 2.5 || abs(steer) > (out < 1500 ? 3 : 6) { return Cue(text: "Turn \(way(steer))") }
        if !engine, ias < vs * 1.2 { return Cue(text: "Too slow, lower the nose", urgent: true) }
        if out > reach { return Cue(text: high < -tall ? "Lined up, hold this height" : "Lined up, the path starts closer in", good: true) }
        if high > tall * 0.4 { return sink > aimSink * 1.25 + 0.3 ? Cue(text: "\(Self.height(high, metric)) high, coming down to the path", good: true) : Cue(text: "\(Self.height(high, metric)) too high, come down faster") }
        if high < -tall * 0.4 {
            if !engine { return Cue(text: "Low, fly straight to the runway", urgent: true) }
            return sink < aimSink * 0.7 ? Cue(text: "\(Self.height(high, metric)) low, coming up to the path", good: true) : Cue(text: high < -tall ? "Too low, climb" : "\(Self.height(high, metric)) too low, level off", urgent: high < -tall)
        }
        if ias > aimSpeed * 1.25, out < 8000 { return Cue(text: engine ? "Too fast, reduce power" : "Too fast, use the airbrake \(key("Space", "B"))") }
        if flaps < 0.1, out < 4000 { return Cue(text: "Put the flaps down \(key("F", "D-pad down"))") }
        return Cue(text: "On the path, keep it there", good: true)
    }
}
