// Watching the last few minutes again, and taking pictures with the flight stopped.
import AppKit
import Metal
#if canImport(SwiftUI)
import SwiftUI
#else
import Combine // the menus below are Apple-only
#endif
import simd

/// The last three minutes of a flight, twenty times a second.
struct Tape {
    static let step = 0.05, most = 3600
    private(set) var frames: [(t: Double, a: Aircraft)] = []
    private var clock = 0.0
    var start: Double { frames.first?.t ?? 0 }
    var end: Double { frames.last?.t ?? 0 }
    var length: Double { end - start }
    mutating func clear() { frames = []; clock = 0 }
    mutating func record(_ a: Aircraft, _ dt: Double) {
        clock += dt
        guard frames.isEmpty || clock - end >= Self.step - 1e-9 else { return }
        frames.append((clock, a))
        if frames.count > Self.most + 200 { frames.removeFirst(200) }
    }
    /// The aircraft at a moment, part way between the two nearest records.
    func at(_ t: Double) -> Aircraft? {
        guard let first = frames.first, let last = frames.last else { return nil }
        if t <= first.t { return first.a }
        if t >= last.t { return last.a }
        var lo = 0, hi = frames.count - 1
        while hi - lo > 1 { let m = (lo + hi) / 2; if frames[m].t <= t { lo = m } else { hi = m } }
        let x = frames[lo], y = frames[hi], k = (t - x.t) / max(y.t - x.t, 1e-6)
        var a = x.a
        a.pos += (y.a.pos - x.a.pos) * k; a.vel += (y.a.vel - x.a.vel) * k
        a.f = normalize(x.a.f + (y.a.f - x.a.f) * k); a.u = normalize(reject(x.a.u + (y.a.u - x.a.u) * k, a.f))
        a.gearPos += (y.a.gearPos - x.a.gearPos) * k; a.flapPos += (y.a.flapPos - x.a.flapPos) * k
        a.power += (y.a.power - x.a.power) * k; a.boost += (y.a.boost - x.a.boost) * k
        return a
    }
}

/// A replay or a photo in progress, with what to put back afterwards.
struct Showing {
    var back: Game.Mode, panel: (title: String, text: String), plane: Aircraft, local: Local, env: Surroundings, view: Int
    var t = 0.0, playing = true, speed = 1.0, camera = 0, tower: D3?
    var yaw = 0.0, pitch = 0.15, far = 0.0, lens = 60.0, inside = false, bare = false, fromReplay = false // the photo camera
    static let cameras = ["Chase", "Cockpit", "Wing", "Far", "Fly-by", "Tower"]
}

extension Game {
    var canReplay: Bool { plane != nil && tape.length > 3 }
    var canPhoto: Bool { plane != nil && [.paused, .finished, .crashed, .replay].contains(mode) }

    private func begin() -> Showing? {
        guard let p = plane else { return nil }
        return Showing(back: mode, panel: panel, plane: p, local: local, env: env, view: view)
    }

    func startReplay() {
        guard canReplay, var s = begin() else { return }
        s.t = max(tape.start, tape.end - 30); s.camera = view == 1 ? 0 : view; s.tower = towerSpot()
        showing = s; showPanel = false; mode = .replay; clearEffects(); hush()
        replayCamera(s.camera)
    }

    /// Beside the runway where the flight ended, or else beside where it ended.
    private func towerSpot() -> D3? {
        guard let a = tape.frames.last?.a else { return nil }
        let l = Local(a.pos), here = SIMD2(l.lon, l.lat)
        var at = Earth.move(here.x, here.y, heading: a.attitude(l).heading + 90, by: 120)
        if let r = airfields.strips.min(by: { Strip.metres(($0.a + $0.b) / 2, here) < Strip.metres(($1.a + $1.b) / 2, here) }), Strip.metres((r.a + r.b) / 2, here) < 4000 {
            let mid = (r.a + r.b) / 2; at = Earth.move(mid.x, mid.y, heading: Strip.bearing(r.a, r.b) + 90, by: 130)
        }
        let ground = surface(lon: at.0, lat: at.1) ?? l.alt - 20
        return Earth.ecef(lon: at.0, lat: at.1, h: ground + 22)
    }

    func replayCamera(_ i: Int) {
        guard showing != nil else { return }
        showing!.camera = (i + Showing.cameras.count) % Showing.cameras.count
        view = showing!.camera == 5 ? 3 : showing!.camera; resetCamera()
    }
    func replayToggle() { guard let s = showing else { return }; if s.t >= tape.end - 0.01 { showing!.t = tape.start; showing!.playing = true } else { showing!.playing.toggle() } }
    func replaySeek(_ t: Double) { guard showing != nil else { return }; showing!.t = clamp(t, tape.start, tape.end); resetCamera(); clearEffects() }

    /// Puts the aircraft where it was at this moment of the recording.
    func replayFrame(_ dt: Double) {
        guard var s = showing else { return }
        if s.playing { s.t = min(tape.end, s.t + dt * s.speed); if s.t >= tape.end { s.playing = false } }
        showing = s
        guard let a = tape.at(s.t) else { return }
        plane = a; local = Local(a.pos); env.up = local.up; env.alt = local.alt; env.ground = surface(lon: local.lon, lat: local.lat, below: local.alt) ?? env.ground
        aimCamera(min(dt * max(s.speed, 1), 0.1))
        if s.camera == 5, let eye = s.tower {
            let to = a.pos - eye, gap = max(length(to), 1), d = to / gap, up = Local(eye).up
            scene.camera = Camera(pos: eye, dir: d, up: normalize(reject(up, d)), fov: clamp(2 * atan(a.spec.length * 3.2 / gap) / rad, 3, 55))
        }
    }

    func startPhoto() {
        guard canPhoto else { return }
        if mode != .replay { guard let s = begin() else { return }; showing = s; showPanel = false }
        guard var s = showing, let p = plane else { return }
        // Start from where the camera already is.
        let to = p.pos - scene.camera.pos, l = local
        s.inside = scene.cockpit; s.yaw = s.inside ? 0 : atan2(dot(to, l.east), dot(to, l.north)) / rad - p.attitude(l).heading
        s.pitch = s.inside ? 0.05 : clamp(-asin(clamp(dot(normalize(to), l.up), -1, 1)), -0.2, 1.4)
        s.far = clamp(length(to), p.spec.length * 0.8, p.spec.length * 30); s.lens = s.inside ? scene.camera.fov : clamp(scene.camera.fov, 15, 100)
        s.fromReplay = mode == .replay
        showing = s; mode = .photo; hush()
    }

    func photoCamera() {
        guard let s = showing, let p = plane else { return }
        if s.inside {
            let seat = F3(p.spec.eye)
            let eye = p.pos + p.f * Double(seat.z) + p.u * Double(seat.y) - p.right * Double(seat.x)
            var d = rotate(p.f, p.u, s.yaw * rad), u = p.u
            let side = cross(d, u); d = rotate(d, side, -s.pitch); u = rotate(u, side, -s.pitch)
            scene.camera = Camera(pos: eye, dir: d, up: u, fov: s.lens)
        } else {
            let heading = p.attitude(local).heading + s.yaw
            var eye = p.pos - local.direction(heading) * (s.far * cos(s.pitch)) + local.up * (s.far * sin(s.pitch))
            let e = Local(eye); if let g = surface(lon: e.lon, lat: e.lat, below: e.alt + 2), e.alt < g + 1 { eye += e.up * (g + 1 - e.alt) }
            let d = normalize(p.pos - eye)
            scene.camera = Camera(pos: eye, dir: d, up: normalize(reject(local.up, d)), fov: s.lens)
        }
    }

    func movePhoto(yaw: Double = 0, pitch: Double = 0, closer: Double = 1, lens: Double = 1) {
        guard var s = showing, let p = plane else { return }
        s.yaw += yaw; s.pitch = clamp(s.pitch + pitch, s.inside ? -1.0 : -0.3, s.inside ? 1.2 : 1.45)
        s.far = clamp(s.far * closer, p.spec.length * 0.7, p.spec.length * 40); s.lens = clamp(s.lens * lens, 10, 100)
        showing = s
    }
    func photoInside(_ inside: Bool) { guard showing != nil else { return }; showing!.inside = inside; showing!.yaw = 0; showing!.pitch = inside ? 0.05 : 0.15; showing!.lens = inside ? min(opts.gfx.fov + 14, 100) : opts.gfx.fov }

    /// Leaves a photo for where it was taken from, or a replay for the panel it was opened from.
    func closeShowing() {
        guard let s = showing else { return }
        if mode == .photo && s.fromReplay { mode = .replay; view = s.camera == 5 ? 3 : s.camera; resetCamera(); return }
        plane = s.plane; local = s.local; env = s.env; view = s.view; resetCamera(); clearEffects()
        showing = nil; mode = s.back; panel = s.panel; showPanel = true
        if mode != .crashed { aimCamera(0) }
    }

    /// Where saved pictures go.
    static var pictures: URL { FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask)[0].appendingPathComponent("Skybound") }

    /// Draws the view at the window's full size and saves it. Called with the picture about to be shown.
    func takePhoto(_ renderer: Renderer, _ scene: Scene, width: Int, height: Int) {
        wantsPhoto = false
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false); d.usage = [.renderTarget, .shaderRead]; d.storageMode = .private
        guard let target = renderer.device.makeTexture(descriptor: d), let queue = renderer.device.makeCommandQueue() else { return say("Could not take the picture", 3) }
        for _ in 0..<2 { _ = renderer.render(scene, width: width - width % 2, height: height - height % 2, to: target, wait: true) } // twice, so that nothing is smeared by the last move
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss.SSS"
        let url = Self.pictures.appendingPathComponent("Skybound \(f.string(from: Date())).png")
        try? FileManager.default.createDirectory(at: Self.pictures, withIntermediateDirectories: true)
        Bench.save(target, queue, url)
        photoNote = FileManager.default.fileExists(atPath: url.path) ? "Saved to Pictures, in the Skybound folder" : "Could not save the picture"
        sound.chime([880, 1320])
    }

    /// Keys during a replay or a photo. Returns true when the key was used.
    func showingKey(_ k: UInt16, repeated: Bool) -> Bool {
        guard let s = showing else { return false }
        if k == Key.escape { if !repeated { closeShowing() }; return true }
        if mode == .replay {
            switch k {
            case Key.space: if !repeated { replayToggle() }
            case Key.left: replaySeek(s.t - 5)
            case Key.right: replaySeek(s.t + 5)
            case Key.c: if !repeated { replayCamera(s.camera + 1) }
            case Key.p: if !repeated { startPhoto() }
            default: return false
            }
        } else {
            switch k {
            case Key.left: movePhoto(yaw: -4)
            case Key.right: movePhoto(yaw: 4)
            case Key.up: movePhoto(pitch: 0.05)
            case Key.down: movePhoto(pitch: -0.05)
            case Key.plus: movePhoto(closer: 0.92)
            case Key.minus: movePhoto(closer: 1.087)
            case Key.c: if !repeated { photoInside(!s.inside) }
            case Key.h: if !repeated { showing!.bare.toggle() }
            case Key.space, 36: if !repeated { wantsPhoto = true }
            default: return false
            }
        }
        return true
    }
}

#if canImport(SwiftUI)
/// The controls along the bottom during a replay or a photo.
struct ShowingView: View {
    @ObservedObject var game: Game
    @State private var last = CGSize.zero
    var body: some View {
        ZStack(alignment: .bottom) {
            Color.clear.contentShape(Rectangle()).gesture(DragGesture(minimumDistance: 1).onChanged { v in
                let dx = v.translation.width - last.width, dy = v.translation.height - last.height; last = v.translation
                if game.mode == .photo { game.movePhoto(yaw: -dx * 0.3, pitch: dy * 0.005) } else { game.drag(dx, dy) }
            }.onEnded { _ in last = .zero; game.dragEnd() })
            if let s = game.showing, !s.bare { bar(s).padding(14).background(Color.ink.opacity(0.88), in: RoundedRectangle(cornerRadius: 12)).padding(.bottom, 18).padding(.horizontal, 24) }
        }
    }
    @ViewBuilder private func bar(_ s: Showing) -> some View {
        if game.mode == .replay {
            VStack(spacing: 10) {
                HStack(spacing: 12) {
                    Button(s.playing ? "Pause" : "Play") { game.replayToggle() }.buttonStyle(Push(primary: true)).fixedSize().frame(minWidth: 74)
                    Slider(value: Binding(get: { game.showing?.t ?? 0 }, set: { game.replaySeek($0) }), in: game.tape.start...max(game.tape.end, game.tape.start + 1))
                    Text("\(Self.clock(s.t - game.tape.start)) / \(Self.clock(game.tape.length))").font(.system(size: 13).monospacedDigit()).foregroundStyle(Color.dim)
                }
                HStack(spacing: 8) {
                    Picker("Camera", selection: Binding(get: { s.camera }, set: { game.replayCamera($0) })) { ForEach(0..<Showing.cameras.count, id: \.self) { Text(Showing.cameras[$0]).tag($0) } }.pickerStyle(.segmented).frame(maxWidth: 400)
                    Picker("Speed", selection: Binding(get: { s.speed }, set: { game.showing?.speed = $0 })) { Text("¼×").tag(0.25); Text("½×").tag(0.5); Text("1×").tag(1.0); Text("2×").tag(2.0); Text("4×").tag(4.0) }.pickerStyle(.segmented).frame(maxWidth: 240)
                    Button("Photo") { game.startPhoto() }.buttonStyle(Push())
                    Button("Done") { game.closeShowing() }.buttonStyle(Push())
                }.labelsHidden()
            }.frame(maxWidth: 860)
        } else {
            VStack(spacing: 10) {
                HStack(spacing: 14) {
                    Picker("View", selection: Binding(get: { s.inside }, set: { game.photoInside($0) })) { Text("Outside").tag(false); Text("Cockpit").tag(true) }.pickerStyle(.segmented).labelsHidden().frame(width: 180)
                    Text("Zoom").font(.system(size: 13))
                    Slider(value: Binding(get: { 100 - (game.showing?.lens ?? 60) }, set: { game.showing?.lens = 100 - $0 }), in: 0...90).frame(width: 160)
                    if !s.inside { Button("Closer") { game.movePhoto(closer: 0.8) }.buttonStyle(Push()); Button("Back off") { game.movePhoto(closer: 1.25) }.buttonStyle(Push()) }
                    Button("Save picture") { game.wantsPhoto = true }.buttonStyle(Push(primary: true))
                    Button("Done") { game.closeShowing() }.buttonStyle(Push())
                }
                Text(game.photoNote.isEmpty ? "Drag or use the arrows to move. H hides these controls, Space saves." : game.photoNote).font(.system(size: 12)).foregroundStyle(Color.dim)
            }
        }
    }
    static func clock(_ t: Double) -> String { let s = max(0, Int(t)); return String(format: "%d:%02d", s / 60, s % 60) }
}
#endif
