// Downloads that do not get stuck: one that stalls is given up early and asked for once more.
import Foundation

extension URLSession {
    /// Calls back once, from a background queue. A clear answer from the server, even "not found", is not asked for again.
    func fetch(_ url: URL, first: Double = 6, again: Double = 15, _ done: @escaping (Data?, URLResponse?) -> Void) {
        var r = URLRequest(url: url); r.timeoutInterval = first
        dataTask(with: r) { [self] d, a, _ in
            if let code = (a as? HTTPURLResponse)?.statusCode, code < 500, d != nil { return done(d, a) }
            var r = URLRequest(url: url); r.timeoutInterval = again
            dataTask(with: r) { d, a, _ in done(d, a) }.resume()
        }.resume()
    }
}

/// What the main thread takes in from the loaders. In flight only a few pieces a frame, so that a burst of arrivals never holds up a picture.
enum Inbox {
    static var limit = 3, taken = 0 // pieces a frame; how many were taken in the last one
    private static var list: [() -> Void] = [], next = 0, asked = false
    static var waiting: Int { list.count - next }
    static func add(_ f: @escaping () -> Void) {
        list.append(f)
        if !asked { asked = true; DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: rescue) }
    }
    private static var frames = 0, seen = 0
    /// Without pictures being drawn nothing would be taken in, and nobody would mind a pause.
    private static func rescue() { if frames == seen { take(.max) }; seen = frames; asked = waiting > 0; if asked { DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: rescue) } }
    static func frame() { frames += 1; take(limit) }
    private static func take(_ most: Int) {
        taken = 0; while taken < most, next < list.count { let f = list[next]; next += 1; taken += 1; f() }
        if next == list.count { list.removeAll(keepingCapacity: true); next = 0 } else if next > 256 { list.removeFirst(next); next = 0 }
    }
}
