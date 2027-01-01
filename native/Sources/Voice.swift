// The cockpit voice: heights on the way down, and warnings. Uses the Mac's own speech.
import AVFoundation

final class Voice {
    private let speaker = AVSpeechSynthesizer(), voice = AVSpeechSynthesisVoice(language: "en-US")
    private var last = Double.infinity, warned: [String: Double] = [:]
    var on = true
    private func say(_ s: String, now: Bool = false) {
        if speaker.isSpeaking { if !now { return }; speaker.stopSpeaking(at: .immediate) }
        let u = AVSpeechUtterance(string: s); u.voice = voice; u.rate = 0.56; u.volume = 0.8; speaker.speak(u)
    }
    /// The number to call when passing down from one height to another, if any.
    static func call(from a: Double, to b: Double, metric: Bool) -> Int? {
        let k = metric ? 1 : 3.28084, marks = metric ? [150, 100, 50, 30, 20, 10, 5] : [500, 200, 100, 50, 40, 30, 20, 10]
        return marks.last { a * k > Double($0) && b * k <= Double($0) }
    }
    func heights(_ agl: Double, sinking: Bool, metric: Bool) {
        defer { last = agl }
        if on, sinking, last - agl < 60, let n = Self.call(from: last, to: agl, metric: metric) { say("\(n)", now: true) }
    }
    func warn(_ s: String, _ now: Double) {
        guard on, !s.isEmpty, now > warned[s] ?? 0 else { return }
        warned[s] = now + 3; say(["PULL UP": "Pull up", "STALL": "Stall", "GEAR UP": "Too low. Gear"][s] ?? s)
    }
    func tell(_ s: String) { if on { say(s) } }
    func reset() { last = .infinity; warned = [:] }
}
