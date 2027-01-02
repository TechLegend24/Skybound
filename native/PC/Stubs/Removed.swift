// Google's 3D world and internet play are left out of the Linux and Windows version, as their terms were not cleared.
// These keep their names, doing nothing, so that the shared files that mention them need no changes.
import Foundation
import Metal
import simd

final class PhotoTile { var shape: PhotoShape? }
final class PhotoShape {
    struct Part { let vertices, indices: MTLBuffer, count: Int, texture: MTLTexture? }
    var parts: [Part] = [], centre = D3.zero
}
final class Photoreal {
    enum State: Equatable { case idle, asking, ready, failed(String) }
    let state = State.idle, drawn: [PhotoTile] = [], pending = 0, covered = false, ready = false, active = false, credit = ""
    var on = false, detail = 16.0, key = ""
    init(globe: Globe, resources: URL) {}
    func begin() {}
    func giveUp(_ why: String) {}
    func ground(lon: Double, lat: Double, below: Double? = nil) -> Double? { nil }
    func lift(_ p: D3) -> D3 { p }
    func select(eye: D3, planes: [D3], pixelsPerRadian: Double, eyeAlt: Double, height: Double) {}
    func settle(lon: Double, lat: Double, quick: Bool) {}
    func wall(_ from: D3, _ to: D3) -> Bool { false }
}
struct Invite { init?(_ s: String) { return nil } }
final class Wide {
    struct Status: Equatable { var on = false, code: String?, straight = 0, passed = 0, calling = 0.0, strict = false, trouble = "" }
    var heard: ((Data) -> Void)?, changed: ((Status) -> Void)?, on = false
    init(me: String) {}
    func start() {}
    func stop() {}
    func join(_ i: Invite, _ now: Double) {}
    func join(_ i: Invite) {}
    func broadcast(_ d: Data) {}
}
enum Bench { static func save(_ texture: MTLTexture, _ queue: MTLCommandQueue, _ url: URL) {} }
