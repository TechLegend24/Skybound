// All sound is made from scratch, so there are no audio files. The game sets targets;
// the audio thread glides towards them.
import AVFoundation

final class Sound {
    private struct Levels { var out: Float = 0, wind: Float = 0, windHz: Float = 700, rumble: Float = 0, rumbleHz: Float = 220, a: Float = 0, aHz: Float = 40, aCut: Float = 420, b: Float = 0, bHz: Float = 60, horn: Float = 0, rain: Float = 0, prop = true
        /// Without anything that is not a number: one of those would stay in the filters for good, and can silence every app on the same headphones.
        var clean: Levels {
            var l = self; let d = Levels(); func fix(_ k: WritableKeyPath<Levels, Float>) { if !l[keyPath: k].isFinite { l[keyPath: k] = d[keyPath: k] } }
            for k in [\Levels.out, \.wind, \.windHz, \.rumble, \.rumbleHz, \.a, \.aHz, \.aCut, \.b, \.bHz, \.horn, \.rain] { fix(k) }; return l
        }
    }
    private struct Note { var hz: Float, start: Int, gain: Float, length: Float, noise: Bool, slot: Int }
    private final class State { var target = Levels(), now = Levels(), notes: [Note] = [], made = 0, lock = os_unfair_lock_s(), clock = 0, bad = 0 }
    private let state = State(), engine = AVAudioEngine()
    private var running = false, rate: Float = 48000, node: AVAudioSourceNode?, watch: NSObjectProtocol?, told = 0
    var on = true

    func start() {
        guard !running else { return }
        // The engine stops by itself when headphones come or go, or change their rate. It has to be set up anew then.
        if watch == nil { watch = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in guard let self, self.running, !self.engine.isRunning else { return }; self.running = false; self.start() } }
        if let n = node { engine.stop(); engine.detach(n); node = nil }
        let out = engine.outputNode.outputFormat(forBus: 0).sampleRate
        rate = out > 0 ? Float(out) : 48000
        let format = AVAudioFormat(standardFormatWithSampleRate: Double(rate), channels: 1)!
        let new = Self.source(state, rate, format)
        engine.attach(new); engine.connect(new, to: engine.mainMixerNode, format: format); node = new
        do { try engine.start(); running = true } catch { print("No sound:", error.localizedDescription) }
    }

    private static func source(_ s: State, _ rate: Float, _ format: AVAudioFormat) -> AVAudioSourceNode {
        var seed: UInt32 = 1, pa: Float = 0, pb: Float = 0, ph: Float = 0, la: Float = 0, lb: Float = 0
        var w1: Float = 0, w2: Float = 0, r1: Float = 0, r2: Float = 0, low = [Float](repeating: 0, count: 32), d1: Float = 0, d2: Float = 0, patter: Float = 0
        return AVAudioSourceNode(format: format) { _, _, count, list in
            let buf = UnsafeMutableAudioBufferListPointer(list)[0].mData!.assumingMemoryBound(to: Float.self)
            os_unfair_lock_lock(&s.lock)
            let goal = s.target, notes = s.notes, clock = s.clock
            s.clock += Int(count)
            s.notes.removeAll { Float(clock - $0.start) / rate > $0.length }
            os_unfair_lock_unlock(&s.lock)
            var n = s.now, bad = 0
            n.prop = goal.prop
            let k: Float = 1 - exp(-1 / (0.08 * rate)), quick: Float = 1 - exp(-1 / (0.005 * rate)), T: Float = 2 * .pi / rate
            for i in 0..<Int(count) {
                n.out += (goal.out - n.out) * k; n.wind += (goal.wind - n.wind) * k; n.windHz += (goal.windHz - n.windHz) * k
                n.rumble += (goal.rumble - n.rumble) * k; n.rumbleHz += (goal.rumbleHz - n.rumbleHz) * k
                n.a += (goal.a - n.a) * k; n.aHz += (goal.aHz - n.aHz) * k; n.aCut += (goal.aCut - n.aCut) * k
                n.b += (goal.b - n.b) * k; n.bHz += (goal.bHz - n.bHz) * k; n.horn += (goal.horn - n.horn) * quick; n.rain += (goal.rain - n.rain) * k
                seed = seed &* 1664525 &+ 1013904223
                let noise = Float(Int32(bitPattern: seed)) / 2147483648
                // Band-passed wind and low-passed rumble
                let fw = min(1, n.windHz * T); w1 += fw * (noise - w1 - w2 * 1.4); w2 += fw * w1
                let fr = min(1, n.rumbleHz * T); r1 += fr * (noise - r1); r2 += fr * (r1 - r2)
                pa += n.aHz / rate; pa -= floor(pa); pb += n.bHz / rate; pb -= floor(pb); ph += 620 / rate; ph -= floor(ph)
                la += min(1, n.aCut * T) * ((pa * 2 - 1) - la)
                let tone: Float
                if n.prop { lb += min(1, 300 * T) * ((pb * 2 - 1) - lb); tone = lb } else { tone = sin(pb * 2 * .pi) }
                // Rain: a soft hiss, and single drops landing on the skin
                d1 += min(1, 5200 * T) * (noise - d1); d2 += min(1, 1100 * T) * (d1 - d2); if abs(noise) > 0.9985 { patter = noise }; patter *= 0.985
                var x = (w1 * n.wind + (d1 - d2) * n.rain * 0.34 + patter * n.rain * 0.10 + r2 * 1.6 * n.rumble + la * n.a + tone * n.b + (ph < 0.5 ? n.horn : -n.horn)) * n.out
                for q in notes {
                    let t = Float(clock + i - q.start) / rate
                    guard t >= 0, t < q.length else { continue }
                    let env = min(1, t / 0.01) * exp(-t * 6 / q.length) * q.gain
                    if q.noise { low[q.slot] += min(1, q.hz * T) * (noise - low[q.slot]); x += low[q.slot] * env * 2.2 } else { x += sin(t * q.hz * 2 * .pi) * env }
                }
                if !x.isFinite { // never pass it on: start again from silence
                    bad += 1; x = 0; n = Levels(); n.prop = goal.prop; pa = 0; pb = 0; ph = 0; la = 0; lb = 0; w1 = 0; w2 = 0; r1 = 0; r2 = 0; d1 = 0; d2 = 0; patter = 0
                    for j in 0..<low.count { low[j] = 0 }
                }
                buf[i] = tanh(x)
            }
            s.now = n; if bad > 0 { os_unfair_lock_lock(&s.lock); s.bad += bad; os_unfair_lock_unlock(&s.lock) }
            return noErr
        }
    }

    private func set(_ f: (inout Levels) -> Void) { os_unfair_lock_lock(&state.lock); f(&state.target); let l = state.target.clean; state.target = l; let bad = state.bad; os_unfair_lock_unlock(&state.lock); if bad > told { told = bad; Log.note("the sound had \(bad) samples that were not numbers, and was started again") } }
    func quiet() { set { $0.out = 0 } }
    func update(_ s: Aircraft, active: Bool, pitch: Float = 1, loud: Float = 1, rain: Float = 0, low: Float = 0) { // pitch and loud: changed by the fly-by camera
        guard running else { return }
        let v = Float(min(1.5, s.ias / s.spec.vmax)), pw = Float(s.power + 0.2 * s.boost)
        set { t in
            t.out = on && active ? 0.55 * loud : 0
            guard active else { return }
            t.prop = s.spec.id == "prop"
            t.wind = 0.25 * v * v + (s.airbrake ? 0.08 : 0); t.windHz = 400 + 1400 * v
            // Flaps and wheels roar in the air, wings about to stall hiss and thud, and close to the ground it all sounds deeper.
            let edge = Float(s.edge), slow = Float(min(1.4, s.ias / (s.spec.vs * 1.4))), out = Float(s.flapPos) * 0.075 + (s.spec.gearFixed ? 0 : Float(s.gearPos) * 0.045)
            t.wind += (out + 0.10 * edge + 0.03 * low) * slow * slow; t.windHz += 350 * edge - 130 * Float(s.flapPos) - 120 * low
            if t.prop {
                let f = 34 + 58 * pw + 10 * v
                t.aHz = f; t.bHz = f * 1.507; t.a = 0.16 + 0.14 * pw; t.b = 0.08 + 0.1 * pw; t.aCut = 260 + 520 * pw; t.rumble = 0.08; t.rumbleHz = 220
            } else {
                t.a = 0; t.bHz = 900 + 1500 * pw; t.b = 0.012 + 0.012 * pw; t.rumble = 0.2 + 0.75 * pw; t.rumbleHz = 160 + 620 * pw
            }
            if s.spec.fast, s.glow > 0.82 { let k = Float((s.glow - 0.82) / 0.18); t.rumble += 0.5 * k; t.rumbleHz -= 260 * k } // afterburner: deeper and louder
            if edge > 0 { t.rumble += 0.55 * edge * (0.5 + 0.5 * Float(sin(CACurrentMediaTimeShim() * 38))) }
            if s.onGround { t.rumble += min(0.7, Float(length(s.vel)) * 0.012) } // wheels
            let moving = s.gearPos > 0.02 && s.gearPos < 0.98 || abs(s.flaps - s.flapPos) > 0.02
            if moving, !t.prop { t.a = 0.05; t.aHz = 210; t.aCut = 900 } // motors
            t.aHz *= pitch; t.bHz *= pitch; t.rumbleHz *= pitch
            t.rain = rain * (0.7 + 0.6 * min(v, 1))
            t.horn = s.stall && !s.onGround && Int(CACurrentMediaTimeShim() * 5) % 2 == 1 ? 0.05 : 0
        }
    }
    private func play(_ notes: [(Float, Float, Float, Float, Bool)]) { // pitch, delay, volume, length, noise
        guard on, running else { return }
        os_unfair_lock_lock(&state.lock)
        state.notes += notes.map { state.made += 1; return Note(hz: $0.0, start: state.clock + Int($0.1 * rate), gain: $0.2, length: $0.3, noise: $0.4, slot: state.made % 32) }
        os_unfair_lock_unlock(&state.lock)
    }
    func chime(_ f: [Float]) { play(f.enumerated().map { ($1, Float($0) * 0.09, 0.14, 0.4, false) }) }
    func screech(_ sink: Double) { play([(3800, 0, Float(0.12 + min(0.25, sink * 0.08)), 0.45, true), (3000, 0.16, 0.12, 0.35, true)]) }
    /// Thunder from some metres away. It comes as late as sound takes to arrive, and only close by does it crack.
    func thunder(_ far: Double) {
        guard far < 15_000 else { return }; let late = Float(far / 340), near = Float(clamp(1 - far / 15_000, 0.08, 1)), loud = 0.25 + 1.1 * near * near
        play((far < 3500 ? [(2600, late, 0.7 * loud, 0.35, true)] : []) + (0..<5).map { i in (Float.random(in: 70...150) + 260 * near * near, late + Float(i) * .random(in: 0.35...0.7), loud * .random(in: 1.8...3.2), .random(in: 1.6...3.2), true) })
    }
    func thump(_ loud: Bool) { play([loud ? (500, 0, 1, 1.7, true) : (260, 0, 0.35, 0.35, true)]) }
}
