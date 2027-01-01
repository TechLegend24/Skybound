// Any controller macOS supports, including USB Xbox 360 style pads.
import CoreHaptics
import GameController

struct PadState { var axes = [Double](repeating: 0, count: 4), buttons = [Double](repeating: 0, count: 16); func down(_ i: Int) -> Bool { buttons[i] > 0.5 } }
enum Pad {
    static let names = ["A", "B", "X", "Y", "LB", "RB", "LT", "RT", "Back", "Start", "LS", "RS", "Up", "Down", "Left", "Right"]
    /// What everything does, for the pause menu. Follows `padInput` and `steer` in Game.
    static let guide: [(String, String)] = [
        ("Left stick", "Pitch and roll"), ("Right stick", "Look around"), ("Press left stick", "Big map"), ("Press right stick", "Look ahead again"),
        ("RT, LT", "Throttle up, down"), ("RT and LT", "Turbo, hold both"), ("RB, LB", "Rudder right, left"), ("RB and LB", "Autopilot: hold, to airport, off"), ("A", "Change camera"), ("B", "Brakes, airbrake"), ("Y", "Landing gear"),
        ("X", "Hide the display"), ("D-pad ← →", "Choose an airport"), ("D-pad ↑", "Flaps up. Fast forward on autopilot"), ("D-pad ↓", "Flaps down. Skip ahead on a route"),
        ("Map open", "Right stick zooms"), ("Back", "Restart. Multiplayer if paused"), ("Start", "Pause, resume")]
    static func read() -> PadState? {
        let all = GCController.controllers().filter { $0.extendedGamepad != nil }
        guard let g = (all.first { $0 == GCController.current } ?? all.first)?.extendedGamepad else { return nil }
        let b: [GCControllerButtonInput?] = [g.buttonA, g.buttonB, g.buttonX, g.buttonY, g.leftShoulder, g.rightShoulder, g.leftTrigger, g.rightTrigger,
                                             g.buttonOptions, g.buttonMenu, g.leftThumbstickButton, g.rightThumbstickButton, g.dpad.up, g.dpad.down, g.dpad.left, g.dpad.right]
        return PadState(axes: [g.leftThumbstick.xAxis.value, -g.leftThumbstick.yAxis.value, g.rightThumbstick.xAxis.value, -g.rightThumbstick.yAxis.value].map(Double.init), buttons: b.map { Double($0?.value ?? 0) })
    }
    /// Off unless chosen in Options, as some controllers never stop once their motors have started.
    static var shakes = false { didSet { if !shakes { still() } } }
    private(set) static var asked = 0 // for the tests
    private static var engine: CHHapticEngine?, player: CHHapticPatternPlayer?, turn = 0
    /// Shakes the controller, if it can, and then tells the motors to stop instead of trusting them to.
    static func rumble(_ strength: Double, _ seconds: Double) {
        guard strength > 0.02 else { return }
        asked += 1
        if shakes { play([(min(1, strength), seconds), (faint, 0.3)]) }
    }
    /// Too weak to turn a motor. Some pads hold on to the last strength they were given, so this is always the last.
    private static let faint = 0.01
    /// Quiets motors that something else left running, such as an earlier copy of the game.
    static func quiet() { play([(faint, 0.4)]) }
    private static func play(_ steps: [(strength: Double, seconds: Double)]) {
        guard let c = GCController.controllers().first(where: { $0 == GCController.current }) ?? GCController.controllers().first(where: { $0.extendedGamepad != nil }) else { return }
        still(); turn += 1
        guard let e = c.haptics?.createEngine(withLocality: .default) else { return }
        engine = e; let mine = turn
        e.start { error in DispatchQueue.main.async {
            guard error == nil, mine == turn, engine === e else { return }
            var at = 0.0; let events = steps.map { s in defer { at += s.seconds }; return CHHapticEvent(eventType: .hapticContinuous, parameters: [CHHapticEventParameter(parameterID: .hapticIntensity, value: Float(s.strength)), CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.4)], relativeTime: at, duration: s.seconds) }
            guard let p = try? CHHapticPattern(events: events, parameters: []), let play = try? e.makePlayer(with: p) else { return still() }
            player = play; try? play.start(atTime: CHHapticTimeImmediate)
            DispatchQueue.main.asyncAfter(deadline: .now() + at) { if mine == turn { still() } }
        } }
    }
    static func still() { try? player?.stop(atTime: CHHapticTimeImmediate); player = nil; engine?.stop(); engine = nil }
    static func curve(_ v: Double) -> Double { abs(v) < 0.12 ? 0 : (v < 0 ? -1 : 1) * pow((abs(v) - 0.12) / 0.88, 1.6) }
}
