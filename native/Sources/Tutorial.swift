// An optional first lesson: take off, turn, look around, use the autopilot, slow down and land again.
import Foundation
import simd

struct Lesson {
    enum Step: Int, CaseIterable { case power, liftoff, climb, level, left, right, view, auto, back, slow, land }
    /// Calm water ahead, a flat coast beside it and a long runway.
    static let place = Place(id: "tutorial", name: "Gold Coast", region: "Australia", lon: 153.505, lat: -28.165, hdg: 151, agl: 500, runway: Runway(name: "Gold Coast runway 14", lon: 153.50072, lat: -28.15654, hdg: 150.76))
    var step = Step.power
    var resume: Step? // after a crash: where to carry on once up again
    var done = 0.0, heading: Double?, view = 0, clear = 0.0 // done: how much of this step, 0 to 1
    var turned = 0.0

    mutating func go(to s: Step, view v: Int) { step = s; done = 0; turned = 0; heading = nil; view = v; clear = 0 }
    /// The step after this one, or nothing after the last.
    var next: Step? {
        if step == .climb, let r = resume { return r }
        return Step(rawValue: step.rawValue + 1)
    }
}

extension Game {
    func startTutorial() { openMenu(); beginTutorial(); startFlight() }

    /// Sees how far along the present step is, and goes on to the next.
    func teach(_ dt: Double) {
        guard let l = lesson, let p = plane, p.crashed == nil else { return }
        let agl = env.alt - (env.ground ?? 0) - p.spec.gearHeight, climb = dot(p.vel, local.up), at = p.attitude(local); var now = l
        if p.onGround, length(p.vel) < 1.5, l.step.rawValue > Lesson.Step.liftoff.rawValue, l.step != .land { // came down again
            now.resume = l.step == .climb ? l.resume : l.step; now.go(to: .power, view: view); teaching(now); return
        }
        switch l.step {
        case .power: now.done = p.throttle / 0.95
        case .liftoff: now.done = p.onGround ? min(0.9, p.ias / (p.spec.vs * 1.15) * 0.9) : agl > 6 ? 1 : 0.95
        case .climb: now.done = agl / 300
        case .level: now.clear = p.throttle < 0.85 && abs(climb) < 3 && !p.onGround ? l.clear + dt : 0; now.done = now.clear / 2
        case .left, .right:
            if let h = l.heading { let d = Airport.off(at.heading, h); now.turned = max(0, l.turned + (l.step == .right ? d : -d)) }
            now.heading = at.heading; now.done = now.turned / 80
        case .view: now.done = view != l.view ? 1 : 0
        case .auto: now.clear = auto ? l.clear + dt : 0; now.done = now.clear / 4
        case .back: now.done = auto ? 0 : 1
        case .slow: now.done = (p.flaps >= 0.5 ? 0.6 : 0) + (p.throttle < 0.55 ? 0.4 : 0)
        case .land: now.done = 0
        }
        if now.done >= 1, l.step != .land { sound.chime([780, 1170]); say(["Good", "Nicely done", "That is it"][l.step.rawValue % 3]); onward(now) } else { teaching(now) }
    }
    private func onward(_ l: Lesson) {
        guard let n = l.next else { return }
        var l = l; if l.step == .climb { l.resume = nil }
        l.go(to: n, view: view); teaching(l)
        if n == .land { steerHome() }
    }
    func skipStep() {
        guard mode == .fly, let l = lesson, let p = plane else { return }
        if l.step == .land { say("This is the last step. Land, or press \(control("Esc", "Start")) to end the tutorial", 4); return }
        if p.onGround, l.step != .power { say("You need to be flying for the rest", 3); return }
        if l.step == .auto || l.step == .back, auto { stopAuto() }
        if l.step == .auto { var k = l; k.step = .back; onward(k) } else { onward(l) } // nothing to take back
    }
    /// Stopped after touching down on the last step.
    func taught(_ l: Landing) -> Bool {
        guard let now = lesson else { return false }
        guard now.step == .land else { return true } // back to the start of the runway lesson, which `teach` sees to
        note("tutorial", 1); sound.chime([660, 880, 1320])
        present(.finished, "You can fly", (l.runway.isEmpty ? "Down safely, though not on the runway. The landing challenge is good practice." : "That landing earns \(l.total) of 100.") + "\n\nNext, pick any place in the menu and press Fly. Missions have tours and deliveries, and pausing shows every control.")
        return true
    }

    /// What the card at the top says.
    @_optimize(none) func card() -> HudData.Card? { // so much text takes the compiler minutes to optimise, for nothing
        guard let l = lesson, let p = plane else { return nil }
        let metric = opts.units == "metric", up = opts.invert ? "↑" : "↓", agl = env.alt - (env.ground ?? 0) - p.spec.gearHeight
        func speed(_ v: Double) -> String { metric ? "\(Int((v * 3.6 / 10).rounded()) * 10) km/h" : "\(Int((v * 1.94384 / 5).rounded()) * 5) kt" }
        let c = HudData.Card(title: "Tutorial, step \(l.step.rawValue + 1) of \(Lesson.Step.allCases.count)", done: clamp(l.done, 0, 1), foot: "\(control("Return", "D-pad right")) skips a step. \(control("Esc", "Start")) pauses, and ends the tutorial")
        let raise = control("Hold \(up)", opts.invert ? "Push the left stick" : "Pull the left stick back")
        switch l.step {
        case .power: c.text = "\(control("Hold W", "Hold RT")) for full power"; c.more = "\(control("A and D", "LB and RB")) steer while you are on the ground"
        case .liftoff:
            let fast = p.ias > p.spec.vs * 1.1
            c.text = fast ? "\(raise) to lift off" : "Gather speed"; c.more = fast ? "Gently. Let go once the wheels leave the ground" : "Lift off at \(speed(p.spec.vs * 1.15)). The scale on the left shows your speed"
        case .climb: c.text = "Climb to \(metric ? "300 m" : "1,000 ft") above the ground"; c.more = "\(raise) a little, then let go. Your height is on the right"
        case .level: c.text = "\(control("Hold S", "Hold LT")) until power is about 70%"; c.more = "Then \(control(opts.invert ? "press ↓" : "press ↑", opts.invert ? "pull the stick" : "push the stick")) until you stop climbing, and let go"
        case .left: c.text = "\(control("Hold ←", "Push the left stick left")) to turn left"; c.more = "The wings level themselves when you let go"
        case .right: c.text = "Now \(control("hold →", "push the left stick right")) to turn right"; c.more = "\(raise) as well to turn more tightly"
        case .view: c.text = "\(control("Press C", "Press A")) for another view"; c.more = control("Drag with the mouse to look around", "The right stick looks around")
        case .auto: c.text = "\(control("Press P", "Press both bumpers")) for the autopilot"; c.more = "It holds your course and height while you look around"
        case .back: c.text = "\(control("Press an arrow key", "Move the left stick")) to take over again"; c.more = "Steering always switches the autopilot off"
        case .slow: c.text = "\(control("Hold S", "Hold LT")) until power is about 40%, then \(control("press F", "press D-pad down")) for flaps"; c.more = "Flaps let you fly slowly, which makes landing much easier"
        case .land:
            if p.onGround { c.text = "\(control("Hold Space", "Hold B")) to stop"; c.more = "\(control("Hold S", "Hold LT")) too, so the engine idles" }
            else if guide == nil { c.text = "Turn back towards the runway"; c.more = "The way there shows in a moment" }
            else { // the landing coach's advice, where the player is already looking
                c.text = cue.text.isEmpty ? "Follow the blue arrow to the runway" : cue.text; c.urgent = cue.urgent
                c.more = homing ? "Fly through the blue frames. Touch down gently, wings level" : "Or \(control("press P", "press both bumpers")) twice: the autopilot flies you there and you land"
            }
        }
        if !p.onGround, l.step.rawValue > Lesson.Step.climb.rawValue, l.step != .land, !auto, agl < 110 { c.text = "You are low. \(raise) to climb"; c.more = "\(control("W", "RT")) adds power"; c.urgent = true }
        return c
    }
}
