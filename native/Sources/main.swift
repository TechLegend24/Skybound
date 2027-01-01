// Skybound for Mac: one window, one Metal surface, menus on top.
import AppKit
import GameController
import QuartzCore
import SwiftUI

final class SkyView: NSView {
    let game: Game
    private var layerM: CAMetalLayer { layer as! CAMetalLayer }
    private var link: CADisplayLink?, last = 0.0, skip = 0, fresh = 0, was = Game.Mode.menu // fresh: pictures drawn since the screen last changed
    init(_ game: Game) {
        self.game = game
        super.init(frame: .zero)
        wantsLayer = true
    }
    required init?(coder: NSCoder) { nil }
    override func makeBackingLayer() -> CALayer {
        let l = CAMetalLayer()
        l.device = game.renderer.device; l.pixelFormat = .bgra8Unorm; l.colorspace = CGColorSpace(name: CGColorSpace.sRGB); l.framebufferOnly = true; l.maximumDrawableCount = 3; l.isOpaque = true
        return l
    }
    override func viewDidMoveToWindow() {
        guard window != nil, link == nil else { return }
        let d = displayLink(target: self, selector: #selector(tick))
        d.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 60, preferred: 60)
        d.add(to: .main, forMode: .common)
        link = d
    }
    override func layout() { super.layout(); fit() }
    override func viewDidChangeBackingProperties() { fit() }
    private func fit() {
        let s = window?.backingScaleFactor ?? 2, z = CGSize(width: max(2, bounds.width * s), height: max(2, bounds.height * s))
        layerM.contentsScale = s
        if layerM.drawableSize != z { layerM.drawableSize = z; fresh = 0 }
        game.viewSize = SIMD2(max(1, bounds.width), max(1, bounds.height)); game.scale = s
    }
    /// The screen stops calling when the window cannot be seen. A flight goes on all the same, without pictures.
    func unseen() {
        let now = CACurrentMediaTime()
        guard game.mode == .fly || game.mode == .loading, !game.testing, last > 0, now - last > 0.2 else { return }
        var left = min(1, now - last); last = now
        while left > 0 { _ = game.frame(min(0.1, left)); left -= 0.1 }
    }
    @objc private func tick(_ d: CADisplayLink) {
        // Idle gently when nothing is moving.
        skip += 1
        let every = game.mode == .menu ? (NSApp.isActive ? 2 : 4) : game.mode == .paused || game.mode == .finished || game.mode == .error ? 3 : 1
        guard skip % every == 0 else { return }
        autoreleasepool {
            let now = CACurrentMediaTime(), dt = last > 0 ? now - last : 1 / 60.0
            last = now
            // Never faster than the screen the window is on, and held there, as a screen that varies its rate would else drop to half.
            let most = window?.screen?.maximumFramesPerSecond ?? 60, want = game.opts.gfx.fps > 0 ? min(game.opts.gfx.fps, most) : most
            if want != rate { rate = want; let r = Float(rate); link?.preferredFrameRateRange = CAFrameRateRange(minimum: r, maximum: r, preferred: r) }
            let scene = game.frame(min(0.1, dt)), logic = (CACurrentMediaTime() - now) * 1000
            if game.mode != was { was = game.mode; fresh = 0 }
            fresh += 1
            // While paused the picture stays as it is, and a hidden window needs none at all.
            if game.still && fresh > 6 && fresh % 20 != 0 { return }
            if let w = window, !w.occlusionState.contains(.visible), game.mode != .loading, !game.testing { return }
            if game.wantsPhoto && game.mode == .photo { game.takePhoto(game.renderer, scene, width: Int(layerM.drawableSize.width), height: Int(layerM.drawableSize.height)) }
            guard let drawable = layerM.nextDrawable() else { return }
            let size = game.renderSize(drawable.texture.width, drawable.texture.height)
            let cpu = game.renderer.render(scene, width: size.0, height: size.1, to: drawable.texture, drawable: drawable)
            game.measured(interval: dt, cpu: cpu + logic, budget: 1000 / Double(rate))
            if Bench.pacing { Bench.beat(dt * 1000, game.renderer.lastGpuMs, cpu + logic); Perf.parts = [:] }
        }
    }
    override var acceptsFirstResponder: Bool { true }
    private var moved = 0.0, rate = 0
    override func mouseDown(with e: NSEvent) { moved = 0 }
    override func mouseDragged(with e: NSEvent) { moved += abs(e.deltaX) + abs(e.deltaY); game.drag(e.deltaX, e.deltaY) }
    override func mouseUp(with e: NSEvent) { game.dragEnd(); if moved < 4 { let p = convert(e.locationInWindow, from: nil); game.click(SIMD2(p.x, bounds.height - p.y)) } }
    override func scrollWheel(with e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil); if !game.bigMap, abs(e.scrollingDeltaY) > 0.5, game.overMap(SIMD2(p.x, bounds.height - p.y)) { return game.peek(e.scrollingDeltaY > 0) }
        if game.mode == .fly, game.bigMap { game.zoomMap(e.scrollingDeltaY * (e.hasPreciseScrollingDeltas ? 0.01 : 0.15)) } }
}
/// Lets the mouse through to the world while flying.
final class Overlay: NSHostingView<RootView> {
    override func hitTest(_ p: NSPoint) -> NSView? { let m = rootView.game.mode; return m == .fly || (m == .crashed && !rootView.game.showPanel) ? nil : super.hitTest(p) }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var window: NSWindow!, game: Game!, monitor: Any?, activity: NSObjectProtocol?

    func applicationDidFinishLaunching(_ note: Notification) {
        buildMenu()
        let bench = CommandLine.arguments.contains("--bench")
        do { game = Game(renderer: try Renderer(resources: Bundle.main.resourceURL!), testing: bench) } catch {
            if bench { print("could not start:", error); fflush(stdout); exit(1) }
            let a = NSAlert(error: error); a.messageText = "Skybound could not start"; a.runModal(); NSApp.terminate(nil); return
        }
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1440, height: 860), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = "Skybound"; window.minSize = NSSize(width: 960, height: 620); window.collectionBehavior = .fullScreenPrimary
        window.appearance = NSAppearance(named: .darkAqua); window.isReleasedWhenClosed = false; window.delegate = self
        let sky = SkyView(game), over = Overlay(rootView: RootView(game: game)), box = NSView()
        over.sizingOptions = []
        for v in [sky, over] { v.translatesAutoresizingMaskIntoConstraints = false; box.addSubview(v); NSLayoutConstraint.activate([v.leadingAnchor.constraint(equalTo: box.leadingAnchor), v.trailingAnchor.constraint(equalTo: box.trailingAnchor), v.topAnchor.constraint(equalTo: box.topAnchor), v.bottomAnchor.constraint(equalTo: box.bottomAnchor)]) }
        window.contentView = box
        window.center()
        if bench { // tests go on the screen named in SKYBOUND_SCREEN, so they stay out of the way
            let at = ProcessInfo.processInfo.environment["SKYBOUND_SCREEN"].flatMap { n in NSScreen.screens.first { $0.localizedName.contains(n) } }
            if let n = ProcessInfo.processInfo.environment["SKYBOUND_SCREEN"], at == nil { print("no screen called \(n)"); exit(1) }
            let o = (at ?? NSScreen.screens[0]).frame.origin; window.setFrame(NSRect(x: o.x + 20, y: o.y + 20, width: 1200, height: 760), display: true)
            if ProcessInfo.processInfo.environment["SKYBOUND_PACE"] != nil { let k = window.screen?.backingScaleFactor ?? 2; window.setContentSize(NSSize(width: 1920 / k, height: 1200 / k)) } // the size of a full 1920 x 1200 screen; print("window on", window.screen?.localizedName ?? "?")
        } else { window.setFrameAutosaveName("Main") }
        window.makeKeyAndOrderFront(nil); window.makeFirstResponder(sky)
        NSApp.activate(ignoringOtherApps: true)
        activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleDisplaySleepDisabled, .latencyCritical], reason: "Flying")
        GCController.shouldMonitorBackgroundEvents = true // the controller still flies with another app in front
        let away = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak sky] _ in MainActor.assumeIsolated { sky?.unseen() } }
        RunLoop.main.add(away, forMode: .common)
        if !bench { // so that a silence in multiplayer can be explained afterwards
            Log.on = true; Log.note("started"); let c = NSWorkspace.shared.notificationCenter
            for (n, s) in [(NSWorkspace.willSleepNotification, "the Mac went to sleep"), (NSWorkspace.didWakeNotification, "the Mac woke up"), (NSWorkspace.screensDidSleepNotification, "the screen went off"), (NSWorkspace.screensDidWakeNotification, "the screen came on")] { c.addObserver(forName: n, object: nil, queue: .main) { _ in Log.note(s) } }
        }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .scrollWheel]) { [weak self] e in
            guard let self, e.window === self.window, !e.modifierFlags.contains(.command) else { return e }
            if e.type == .scrollWheel { guard self.game.mode == .photo else { return e }; self.game.movePhoto(closer: exp(-e.scrollingDeltaY * (e.hasPreciseScrollingDeltas ? 0.004 : 0.08))); return nil }
            if e.type == .keyUp { self.game.keyUp(e.keyCode); return e }
            return self.game.keyDown(e.keyCode, repeated: e.isARepeat) ? nil : e
        }
        if bench { Bench.run(game, over) }
    }
    func windowDidResignKey(_ n: Notification) { game?.keys = [] } // the flight goes on while you are elsewhere. Keys let go of, so none sticks down
    func applicationWillTerminate(_ n: Notification) { Pad.still(); if let g = game { g.saveOnQuit(); g.friends.stop(); if g.wideOn { g.friends.wide.finish() } } }
    func applicationShouldTerminateAfterLastWindowClosed(_ app: NSApplication) -> Bool { true }

    private func buildMenu() {
        let bar = NSMenu()
        func add(_ title: String, _ items: [NSMenuItem]) { let top = NSMenuItem(), menu = NSMenu(title: title); items.forEach(menu.addItem); top.submenu = menu; bar.addItem(top) }
        func item(_ t: String, _ a: Selector, _ k: String) -> NSMenuItem { NSMenuItem(title: t, action: a, keyEquivalent: k) }
        let full = item("Enter Full Screen", #selector(NSWindow.toggleFullScreen(_:)), "f"); full.keyEquivalentModifierMask = [.command, .control]
        add("Skybound", [item("About Skybound", #selector(NSApplication.orderFrontStandardAboutPanel(_:)), ""), .separator(), item("Hide Skybound", #selector(NSApplication.hide(_:)), "h"), item("Quit Skybound", #selector(NSApplication.terminate(_:)), "q")])
        add("Edit", [item("Cut", #selector(NSText.cut(_:)), "x"), item("Copy", #selector(NSText.copy(_:)), "c"), item("Paste", #selector(NSText.paste(_:)), "v"), item("Select All", #selector(NSText.selectAll(_:)), "a")])
        add("Window", [full, item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"), item("Close", #selector(NSWindow.performClose(_:)), "w")])
        NSApp.mainMenu = bar
    }
}

let app = NSApplication.shared
if let i = CommandLine.arguments.firstIndex(of: "--shot") { Bench.shots(Array(CommandLine.arguments[(i + 1)...])) } // never returns
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
