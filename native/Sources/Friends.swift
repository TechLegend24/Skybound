// Flying with others on the same Wi-Fi. Each Mac announces itself, finds the rest, and tells them 20 times a second
// where its aircraft is. There is no server, and nothing is sent beyond the local network unless the player types in an address elsewhere
// or turns on playing over the internet, which is in Internet.swift.
import Foundation
import Network
import simd

/// What one Mac tells the others. Anything on the network could send one, so `read` checks every part.
struct Word: Codable, Equatable {
    var v = 1, id = "", n = 0, t = 0.0, name = "", state = "menu" // n counts up; t is the sender's own clock; state: menu, fly, still (paused), down (crashed) or gone
    var craft = "prop", at = "", p: [Double] = [], m: [Double] = [], f: [Double] = [], u: [Double] = [], gear = 1.0, power = 0.0, ground = false // at: where the flight began; m: metres a second
    var light = "midday", sky = "clouds", wind = "calm", sun: [Double] = []
    var stuck: Double? // seconds their game has been frozen. Older versions leave it out
    var deaf: [String]? // the starts of the ids of players they have stopped hearing

    var solid: Bool? // may be flown into: in the air, playing and past the first seconds. Older versions leave it out, and are flown through
    var hit: String? // with state down: the start of the id of the player they collided with, so that both go down

    static let most = 1300 // bytes, so that it always fits in one packet
    var pos: D3 { D3(p[0], p[1], p[2]) }
    var vel: D3 { D3(m[0], m[1], m[2]) }
    var seen: Bool { state == "fly" || state == "still" } // there is an aircraft to draw

    /// Letters the game can draw, on one line and not too long.
    static func tidy(_ s: String, _ most: Int = 16) -> String {
        let plain = (s.applyingTransform(.toLatin, reverse: false) ?? s).folding(options: .diacriticInsensitive, locale: nil)
        let kept = String(plain.unicodeScalars.filter { (32...126).contains($0.value) }.map(Character.init))
        return String(kept.split(separator: " ").joined(separator: " ").prefix(most)).trimmingCharacters(in: .whitespaces)
    }
    static func read(_ d: Data) -> Word? {
        guard d.count <= most, var w = try? JSONDecoder().decode(Word.self, from: d), w.v == 1, (4...40).contains(w.id.count), w.id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }), w.t.isFinite, abs(w.t) < 1e10, w.n >= 0,
              ["menu", "fly", "still", "down", "gone"].contains(w.state) else { return nil }
        w.name = tidy(w.name); if w.name.isEmpty { w.name = "Pilot" }
        w.deaf = w.deaf.map { $0.prefix(8).map { String($0.prefix(8)) } }
        w.hit = w.hit.map { String($0.prefix(8)) }
        w.stuck = w.stuck.flatMap { $0.isFinite && $0 > 0 ? min($0, 1e6) : nil }
        w.at = tidy(w.at, 40)
        guard Spec.every.contains(where: { $0.key == w.craft }), Light(rawValue: w.light) != nil, ["clear", "clouds", "overcast", "mist", "rain", "snow", "storm", "live"].contains(w.sky), ["calm", "breeze", "strong"].contains(w.wind) else { return nil }
        w.gear = w.gear.isFinite ? clamp(w.gear, 0, 1) : 1; w.power = w.power.isFinite ? clamp(w.power, 0, 1) : 0
        guard w.sun.isEmpty || w.sun.count == 3 && w.sun.allSatisfy(\.isFinite) && abs(length(D3(w.sun[0], w.sun[1], w.sun[2])) - 1) < 0.01 else { return nil }
        guard w.seen else { w.p = []; w.m = []; w.f = []; w.u = []; return w }
        guard [w.p, w.m, w.f, w.u].allSatisfy({ $0.count == 3 && $0.allSatisfy { $0.isFinite && abs($0) < 1e8 } }) else { return nil }
        let far = length(w.pos), f = D3(w.f[0], w.f[1], w.f[2]), side = cross(f, D3(w.u[0], w.u[1], w.u[2]))
        guard far > 6.3e6, far < 9e6, length(w.vel) < 3e5, abs(length(f) - 1) < 0.05, length(side) > 0.5 else { return nil }
        return w
    }
}

extension Word {
    /// Ready to send. A number that cannot be written, or a message too long for one packet, must not keep the rest back: then it says only that this player is here.
    func packed() -> Data {
        if let d = try? JSONEncoder().encode(self), d.count <= Self.most { return d }
        var w = Word(); w.id = id; w.n = n; w.t = t; w.name = Self.tidy(name); w.state = state == "gone" ? "gone" : "menu"
        return (try? JSONEncoder().encode(w)) ?? Data()
    }
}

/// Another player, as last heard from.
struct Friend: Identifiable {
    var missed = false // the player here has been told that they fell silent
    private(set) var word: Word, heard: Double, f = D3.zero, u = D3.zero
    private var late = 0.0, shift = D3.zero, shiftAt = 0.0 // late: how far their clock is behind ours, with the shortest delay seen
    var id: String { word.id }
    var name: String { word.name }

    init(_ w: Word, _ now: Double) { word = w; heard = now; late = now - w.t; face(w) }
    private mutating func face(_ w: Word) { if w.seen { f = D3(w.f[0], w.f[1], w.f[2]); u = D3(w.u[0], w.u[1], w.u[2]) } }

    /// How long nothing has come from them. Their aircraft is hidden after a while, but they stay on the list.
    func silent(_ now: Double) -> Double { max(0, now - heard) }
    func shown(_ now: Double) -> Bool { word.seen && silent(now) < Friends.hidden }
    /// This Mac was busy itself, so the time does not count against them.
    mutating func excuse(_ s: Double) { heard += s }

    /// Between two messages the aircraft flies straight on. If they fall silent it stops there.
    private func reckoned(_ now: Double) -> D3 { word.pos + word.vel * clamp(now - late - word.t, 0, 1) }
    func pos(_ now: Double) -> D3 { reckoned(now) + shift * exp(-max(0, now - shiftAt) / 0.12) }
    /// Takes in a newer message without a jump. Older ones, which can overtake each other, are left out.
    mutating func hear(_ w: Word, _ now: Double) -> Bool {
        guard w.n > word.n else { return false }
        let had = word.seen ? pos(now) : nil, delay = now - w.t
        late = delay < late || delay - late > 5 ? delay : late + (delay - late) * 0.002 // clocks drift apart slowly
        if !word.seen { face(w) }
        word = w; heard = now; shift = .zero; shiftAt = now
        if w.seen, let had { let gap = had - reckoned(now); if length(gap) < max(60, length(w.vel) * 0.5) { shift = gap } } // further than that is a new flight
        return true
    }
    mutating func turn(_ dt: Double) {
        guard word.seen else { return }
        let k = 1 - exp(-dt * 14), a = f + (D3(word.f[0], word.f[1], word.f[2]) - f) * k, b = u + (D3(word.u[0], word.u[1], word.u[2]) - u) * k
        guard length(a) > 0.2, length(cross(a, b)) > 0.1 else { return face(word) }
        f = normalize(a); u = normalize(reject(b, f))
    }
}

final class Friends {
    enum News { case joined(String), left(String), crashed(String), struck(String, D3), // struck: they say they flew into this player, and where they were
         lost(String), back(String) }
    static let most = 8, silence = 4.0, hidden = 8.0, told = 15.0, vanished = 10.0, strange = 60.0, forgotten = 900.0 // seconds
    var kind = "_skybound._udp" // tests use a name of their own, so that they never turn up in a real game
    let me = UUID().uuidString.replacingOccurrences(of: "-", with: "") // new each time, so it says nothing about this Mac
    private(set) var all: [Friend] = [], on = false, trouble = ""
    var news: ((News) -> Void)?
    private var listener: NWListener?, browser: NWBrowser?, found: [String: NWEndpoint] = [:], timer: Timer?, last: Word?, lastSent = -1e9, tidied = 0.0, count = 0, retryAt = 0.0
    private final class Flow { let link: NWConnection, to: String?, old: Bool; var heard: Double, who: String, talks = false, ready = false, tally = 0, since = 0.0, waiting = 0, mute = false // old: by IPv4. talks: something has come back on it. waiting: messages macOS has not taken yet. mute: for tests, loses all it is given
        init(_ l: NWConnection, to: String?, old: Bool, _ now: Double) { link = l; self.to = to; self.old = old; who = to ?? ""; heard = now } }
    private var flows: [Flow] = []
    /// How many lines something has come back on, by IPv4 and by IPv6.
    var lines: (v4: Int, v6: Int) { (flows.filter { $0.talks && $0.old }.count, flows.filter { $0.talks && !$0.old }.count) }
    private static let mute = "Found another Mac, but it is not answering. Guest and public Wi-Fi often keep computers apart.", quiet = 10.0
    private var foundAt: Double?
    /// For tests: only this kind of address works, as on a network that loses the other.
    var only: NWProtocolIP.Options.Version?
    /// The port others can call by address. Another copy of the game on this Mac has to make do with any other.
    static let home: UInt16 = 47_474
    var port = Friends.home, blind = false // blind: for tests, neither announced nor looking for others
    private(set) var ownPort: UInt16?
    private var taken = 0; var known: Set<String> = [] // known: players announced on the network at some time
    /// Someone to call by address, for when the Macs do not find each other by themselves.
    private(set) var hand: (text: String, host: NWEndpoint.Host, port: UInt16, at: Double)?
    private static let byHand = "by hand"
    /// Reads "192.168.1.20", "192.168.1.20:47474", "air.local" or "[fd00::1]:47474".
    static func address(_ s: String) -> (host: NWEndpoint.Host, port: UInt16)? {
        var h = s.trimmingCharacters(in: .whitespacesAndNewlines), p = home
        guard !h.isEmpty, h.count <= 120, h.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || ".:-_[]%".contains($0)) }) else { return nil }
        if h.hasPrefix("[") { guard let e = h.firstIndex(of: "]") else { return nil }; let rest = h[h.index(after: e)...]; h = String(h[h.index(after: h.startIndex)..<e]); if !rest.isEmpty { guard rest.hasPrefix(":"), let n = UInt16(rest.dropFirst()), n > 0 else { return nil }; p = n }; guard IPv6Address(h) != nil else { return nil } }
        else if h.filter({ $0 == ":" }).count == 1 { let q = h.split(separator: ":", omittingEmptySubsequences: false); guard let n = UInt16(q[1]), n > 0, !q[0].isEmpty else { return nil }; h = String(q[0]); p = n }
        if h.contains(":") { return IPv6Address(h).map { (.ipv6($0), p) } }
        if h.allSatisfy({ $0.isNumber || $0 == "." }) { return h.split(separator: ".").count == 4 ? IPv4Address(h).map { (.ipv4($0), p) } : nil }
        return h.contains("..") || h.hasPrefix(".") ? nil : (.name(h, nil), p)
    }
    /// Starts or stops calling an address. False when it cannot be one.
    @discardableResult func call(_ s: String) -> Bool {
        for w in flows where w.to == Self.byHand { drop(w) }; hand = nil
        if s.trimmingCharacters(in: .whitespaces).isEmpty { return true }
        guard let a = Self.address(s) else { return false }
        hand = (s.trimmingCharacters(in: .whitespacesAndNewlines), a.host, a.port, Self.now); if on, listener != nil { reach() }; return true
    }
    /// How the call by address is going: nil when there is none.
    var called: (ok: Bool, secs: Double)? { hand.map { h in (flows.contains { $0.to == Self.byHand && $0.talks && Self.now - $0.heard < Self.silence }, Self.now - h.at) } }
    /// This Mac's addresses on local networks and private network apps, for the others to type in.
    static func addresses() -> [String] {
#if canImport(Darwin)
        var list: UnsafeMutablePointer<ifaddrs>?, out: [(Int, String)] = []; guard getifaddrs(&list) == 0 else { return [] }; defer { freeifaddrs(list) }
        var p = list; while let i = p { defer { p = i.pointee.ifa_next }
            guard let a = i.pointee.ifa_addr, a.pointee.sa_family == UInt8(AF_INET), i.pointee.ifa_flags & UInt32(IFF_UP | IFF_LOOPBACK) == UInt32(IFF_UP) else { continue }
            let name = String(cString: i.pointee.ifa_name); guard name.hasPrefix("en") || name.hasPrefix("utun") else { continue }
            var b = [CChar](repeating: 0, count: Int(NI_MAXHOST)); guard getnameinfo(a, socklen_t(a.pointee.sa_len), &b, socklen_t(b.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
            let s = String(cString: b); if !s.hasPrefix("169.254."), !out.contains(where: { $0.1 == s }) { out.append((name.hasPrefix("en") ? 0 : 1, s)) }
        }
        return out.sorted { $0.0 < $1.0 }.map(\.1)
#else
        return [] // local play is not written for Linux and Windows yet
#endif
    }
    /// For tests on one Mac: this port here, that one there, and nothing announced.
    var direct: (mine: UInt16, theirs: UInt16)?
    static var now: Double { ProcessInfo.processInfo.systemUptime }
    /// Speaks up when the main thread is stuck, so that a frozen picture does not look like leaving.
    private let guardian = Guardian()
    /// The same messages over the internet, once the player turns that on.
    lazy var wide: Wide = { let w = Wide(me: me); w.heard = { [weak self] d in guard let s = self, s.on, let x = Word.read(d), x.id != s.me else { return }; s.hear(x, Self.now) }; guardian.also = { [weak w] in w?.broadcast($0) }; wideMade = true; return w }()
    private var wideMade = false
    private var tended = 0.0
    private var steady = 0.0, sent = 0, faults = 0, mended = -1e9, mends = 0, since: [String: (at: Double, sent: Int)] = [:] // steady: sending without a break since then. since: when each player fell silent
    /// For tests: everything sent on the lines open now is lost, without a word from the system.
    func clog() { flows.forEach { $0.mute = true } }
    /// What the lines are doing, for the record.
    private var state: String { "\(flows.count) lines, \(flows.filter(\.ready).count) ready, \(flows.map(\.waiting).max() ?? 0) waiting, \(faults) refused, \(found.count) found\(trouble.isEmpty ? "" : ", trouble")" }
    /// Someone says that nothing from here reaches them, though it is being sent: these lines are no good, so open new ones.
    private func mend(_ id: String, _ now: Double) {
        guard now - steady > 3, now - mended > 5, flows.contains(where: { $0.who == id || $0.to == id }) else { return } // over the internet the group sees to that itself
        mends = now - mended > 60 ? 1 : mends + 1; mended = now
        Log.note("another player does not hear this game, though it is sending: \(state). Opening new lines")
        if mends % 4 == 0 { close(); open(); return } // new lines alone do not help, so start afresh
        for w in flows where w.who == id || w.to == id { drop(w) }
        reach()
    }

    // Everything here runs on the main thread, network callbacks included.
    func start() {
        guard !on else { return }
        on = true; trouble = ""; tended = Self.now; open(); guardian.start()
        let t = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in self?.tend() }
        RunLoop.main.add(t, forMode: .common); timer = t
    }
    func stop() {
        guard on else { return }
        if var w = last { w.state = "gone"; last = nil; send(w) }
        if wideMade { wide.stop() }; on = false; guardian.stop(); timer?.invalidate(); timer = nil; close(); all = []; trouble = ""
    }
    private func close() {
        listener?.cancel(); browser?.cancel(); listener = nil; browser = nil; found = [:]; foundAt = nil; ownPort = nil
        let old = flows; flows = []; DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { old.forEach { $0.link.cancel() } } // time for the goodbye to leave
    }
    private func open() {
        let p = NWParameters.udp; p.allowLocalEndpointReuse = direct != nil
        if let d = direct { p.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: d.mine)!) }
        guard let l = direct != nil || taken > 2 ? try? NWListener(using: p) : try? NWListener(using: p, on: NWEndpoint.Port(rawValue: port)!) else { trouble = "Could not open a connection for other players"; retryAt = Self.now + 5; return }
        if direct == nil, !blind { l.service = NWListener.Service(name: me, type: kind) }
        l.newConnectionHandler = { [weak self] c in guard let s = self, s.listener === l, s.flows.count < 64 else { return c.cancel() }; s.add(c, to: nil, old: Self.isOld(c.endpoint)) }
        l.stateUpdateHandler = { [weak self] s in guard let self, self.listener === l else { return }; switch s {
            case .ready: self.ownPort = l.port?.rawValue; self.taken = 0
            case .failed(let e), .waiting(let e): if case .posix(let c) = e, c == .EADDRINUSE { self.taken += 1; self.close(); self.retryAt = Self.now + 0.7 } else if case .failed = s { self.fail(e) } else { self.trouble = Self.explain(e) }
            default: break } }
        listener = l; l.start(queue: .main)
        if let d = direct { found = ["direct": .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: d.theirs)!)]; return }
        if blind { return reach() }
        let b = NWBrowser(for: .bonjour(type: kind, domain: "local."), using: NWParameters())
        b.browseResultsChangedHandler = { [weak self] list, _ in
            guard let self, self.browser === b else { return }
            self.found = [:]
            for r in list { if case .service(let name, _, _, _) = r.endpoint, name != self.me, self.found.count < Self.most * 2 { self.found[name] = r.endpoint; if self.known.count < 500 { self.known.insert(name) } } }
            self.reach()
        }
        b.stateUpdateHandler = { [weak self] s in
            guard let self, self.browser === b else { return }
            switch s { case .ready: self.trouble = ""; case .waiting(let e): self.trouble = Self.explain(e); case .failed(let e): self.fail(e); default: break }
        }
        browser = b; b.start(queue: .main)
    }
    private static func explain(_ e: NWError) -> String {
        if case .dns(let c) = e, c == -65570 { return "macOS is keeping Skybound off your network. Turn it on in System Settings, Privacy & Security, Local Network." }
        return "Waiting for a network. Join the same Wi-Fi as the others."
    }
    private func fail(_ e: NWError) { close(); trouble = Self.explain(e); retryAt = Self.now + 3 }

    private static func isOld(_ e: NWEndpoint) -> Bool { if case .hostPort(let h, _) = e, case .ipv4 = h { return true }; return false }
    /// Opens lines to everyone found who does not have them. They do the same, so messages get through even if one Mac's firewall turns callers away.
    /// One line by IPv4 and one by IPv6: some Wi-Fi quietly loses one of the two, and with UDP nothing says so.
    private func reach() {
        for (name, end) in found { for v in [NWProtocolIP.Options.Version.v4, .v6] where only == nil || only == v {
            guard flows.count < 64, !flows.contains(where: { $0.to == name && $0.old == (v == .v4) }) else { continue }
            let p = NWParameters.udp; (p.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options)?.version = v
            add(NWConnection(to: end, using: p), to: name, old: v == .v4)
        } }
        if let h = hand { for v in [NWProtocolIP.Options.Version.v4, .v6] {
            if case .ipv4 = h.host, v == .v6 { continue }; if case .ipv6 = h.host, v == .v4 { continue }
            guard flows.count < 64, !flows.contains(where: { $0.to == Self.byHand && $0.old == (v == .v4) }) else { continue }
            let p = NWParameters.udp; (p.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options)?.version = v
            add(NWConnection(host: h.host, port: NWEndpoint.Port(rawValue: h.port)!, using: p), to: Self.byHand, old: v == .v4)
        } }
    }
    private func add(_ c: NWConnection, to: String?, old: Bool) {
        let w = Flow(c, to: to, old: old, Self.now); flows.append(w)
        c.stateUpdateHandler = { [weak self, weak w] s in
            guard let self, let w else { return }
            switch s { case .ready: w.ready = true; case .failed: self.drop(w); default: w.ready = false }
        }
        c.start(queue: .main); listen(w)
    }
    private func drop(_ w: Flow) { w.ready = false; w.link.cancel(); flows.removeAll { $0 === w } }
    private func listen(_ w: Flow) {
        w.link.receiveMessage { [weak self, weak w] d, _, _, e in
            guard let self, let w, self.flows.contains(where: { $0 === w }) else { return }
            let now = Self.now
            if let d {
                if now - w.since > 1 { w.since = now; w.tally = 0 }
                w.tally += 1
                if w.tally <= 90, let x = Word.read(d), x.id != self.me { w.heard = now; w.talks = true; w.who = x.id; self.hear(x, now) } // far more than a real player sends is ignored
            }
            if e != nil { self.drop(w) } else { self.listen(w) } // tend() opens it again
        }
    }

    func hear(_ w: Word, _ now: Double) {
        guard let i = all.firstIndex(where: { $0.id == w.id }) else {
            guard w.state != "gone", gone[w.id] == nil, all.count < Self.most else { return }
            all.append(Friend(w, now)); all.sort { $0.name < $1.name }; news?(.joined(w.name)); return
        }
        let was = all[i].word.state, spot = all[i].word.seen ? all[i].pos(now) : D3.zero
        guard all[i].hear(w, now) else { return }
        if let s = since.removeValue(forKey: w.id) { Log.note(String(format: "a player is heard again after %.0f s", now - s.at)) }
        if w.deaf?.contains(String(me.prefix(8))) == true { mend(w.id, now) }
        if all[i].missed { all[i].missed = false; if w.state != "gone" { news?(.back(w.name)) } }
        if w.state == "gone" { leave(all[i]) } else if w.state == "down", was == "fly" { news?(w.hit == String(me.prefix(8)) ? .struck(w.name, spot) : .crashed(w.name)) }
    }
    /// One aircraft as two lines, nose to tail and tip to tip, with some thickness.
    struct Frame { var at: D3, f: D3, right: D3, size: Double // size: its length
        var body: Double { size * 0.06 + 0.4 } }
    /// Whether two aircraft touch while the first moves by `path` as seen from the second, ending where they are given.
    static func clash(_ a: Frame, _ b: Frame, path: D3, margin: Double = 0) -> Bool {
        let gap = a.at - b.at, long = dot(path, path), back = long > 1e-9 ? clamp(dot(gap, path) / long, 0, 1) : 0
        let reach: Double = (a.size + b.size) * 0.5 + margin + 3
        guard length(gap - path * back) < reach else { return false }
        let n = min(400, max(1, Int((length(path) / 1.2).rounded(.up)))), ah = a.size * 0.45, bh = b.size * 0.45
        for i in 0...n {
            let g = gap - path * (Double(i) / Double(n)); if length(g) > reach { continue }
            if apart(g, a.f * ah, b.f * bh) < a.body + b.body + margin || apart(g, a.f * ah, b.right * bh) < a.body + 0.4 + margin || apart(g, a.right * ah, b.f * bh) < b.body + 0.4 + margin || apart(g, a.right * ah, b.right * bh) < 0.8 + margin { return true }
        }
        return false
    }
    /// The least distance between two lines, given from the middle to one end, whose middles are `g` apart.
    static func apart(_ g: D3, _ u: D3, _ v: D3) -> Double {
        let a: Double = dot(u, u), b: Double = dot(u, v), c: Double = dot(v, v), d: Double = dot(u, g), e: Double = dot(v, g), k: Double = a * c - b * b
        var s: Double = k > 1e-9 * a * c ? clamp((b * e - c * d) / k, -1, 1) : 0
        let t: Double = clamp((b * s + e) / c, -1, 1); s = clamp((b * t - d) / a, -1, 1)
        return length(g + u * s - v * t)
    }
    private func leave(_ f: Friend) { if f.word.state == "gone" { gone[f.id] = Self.now }; all.removeAll { $0.id == f.id }; news?(.left(f.name)) }
    private var gone: [String: Double] = [:] // said goodbye just now: a message still on its way must not bring them back

    private func tend() {
        let now = Self.now, gap = now - tended; tended = now
        guard on else { return }
        if gap > 1 { for i in all.indices { all[i].excuse(gap) }; for w in flows { w.heard += gap } } // messages that came while this Mac was busy are still waiting to be read
        if listener == nil { if now > retryAt { open() }; return }
        for f in all where f.silent(now) > 5 && since[f.id] == nil { // what this Mac was doing meanwhile tells which side it was
            since[f.id] = (now - f.silent(now), sent); Log.note("nothing heard from a player for 5 s. This game: \(last?.state ?? "not started"), \(sent) messages sent so far, \(state)")
        }
        since = since.filter { s in all.contains { $0.id == s.key } }
        prune(now)
        for w in flows where w.waiting > 60 { Log.note("macOS is holding messages back on a line: \(state)"); drop(w) }
        for w in flows where now - w.heard > 12 { drop(w) }
        if now - tidied > 2 { tidied = now; reach() }
        if found.isEmpty { foundAt = nil } else if foundAt == nil { foundAt = now }
        if all.isEmpty, let t = foundAt, now - t > Self.quiet { if trouble.isEmpty { trouble = Self.mute } } else if trouble == Self.mute { trouble = "" }
        // The game may have stopped drawing because its window is hidden: say so rather than fall silent.
        if now - lastSent > 0.45, var w = last { if w.state == "fly" { w.state = "still"; w.m = [0, 0, 0] }; w.t = now; send(w) }
    }
    /// Someone silent has only left if they said so, or if their game is no longer announced on the network.
    func prune(_ now: Double) {
        for i in all.indices where !all[i].missed && all[i].silent(now) > Self.told && (listed(all[i].id) || !known.contains(all[i].id)) { all[i].missed = true; news?(.lost(all[i].name)) }
        for f in all { let s = f.silent(now); if s > Self.forgotten || s > (known.contains(f.id) ? Self.vanished : Self.strange) && !listed(f.id) { leave(f) } }
        gone = gone.filter { now - $0.value < 5 }
    }
    private func listed(_ id: String) -> Bool { direct != nil || found[id] != nil }

    /// Called for every picture drawn; tells the others when it is time to.
    func tell(_ w: @autoclosure () -> Word) {
        guard on, Self.now - lastSent > (last?.state == "fly" ? 0.045 : 0.4) || last == nil else { return }
        var x = w(); x.id = me; x.t = Self.now; if x.state != last?.state { Log.note("now \(["fly": "flying", "still": "paused", "down": "crashed"][x.state] ?? "in the menu")") }; last = x; send(x)
    }
    private func send(_ w: Word) {
        if Self.now - lastSent > 1.5 { steady = Self.now }; lastSent = Self.now; count = guardian.next(); sent += 1
        var w = w; w.n = count; let deaf = all.filter { (3...120).contains($0.silent(lastSent)) }.map { String($0.id.prefix(8)) }; if !deaf.isEmpty { w.deaf = deaf }
        let d = w.packed()
        let fine = Set(flows.filter { $0.talks && lastSent - $0.heard < 2 }.map(\.who)) // lines that stay silent are only tried now and then once another works
        for f in flows where f.ready && (count % 10 == 0 || w.state == "gone" || !fine.contains(f.who) || f.talks && lastSent - f.heard < 2) {
            if f.mute { continue }; f.waiting += 1
            f.link.send(content: d, completion: .contentProcessed { [weak self, weak f] e in f?.waiting -= 1; if e != nil { self?.faults += 1 } })
        }
        if wideMade { wide.broadcast(d) }
        guardian.sent(w, flows.filter(\.ready).map(\.link))
    }
    func turn(_ dt: Double) { for i in all.indices { all[i].turn(dt) } }
}

/// Watches the main thread from another one. When that has sent nothing for a while, this repeats that the player is still here.
final class Guardian {
    private let lock = NSLock(), queue = DispatchQueue(label: "skybound.guardian", qos: .userInitiated)
    var also: ((Data) -> Void)? // set once, before anything is sent there
    private var timer: DispatchSourceTimer?, word: Word?, links: [NWConnection] = [], at = 0.0, n = 0, frozen = false
    static let patience = 1.2
    func next() -> Int { lock.withLock { n += 1; return n } }
    func sent(_ w: Word, _ l: [NWConnection]) {
        let was: Double? = lock.withLock { let was = frozen ? Friends.now - at : nil; word = w.state == "gone" ? nil : w; links = l; at = Friends.now; frozen = false; return was }
        if let was { Log.note(String(format: "the game was frozen for %.1f s", was)) }
    }
    func start() {
        let t = DispatchSource.makeTimerSource(queue: queue); t.schedule(deadline: .now() + 0.5, repeating: 0.5); t.setEventHandler { [weak self] in self?.look() }
        lock.withLock { timer?.cancel(); timer = t; at = Friends.now }; t.resume()
    }
    func stop() { lock.withLock { timer?.cancel(); timer = nil; word = nil; links = []; frozen = false } }
    private func look() {
        let now = Friends.now
        let out: (Data, [NWConnection], Bool)? = lock.withLock {
            guard timer != nil, var w = word, now - at > Self.patience else { return nil }
            if w.state == "fly" { w.state = "still"; w.m = [0, 0, 0] }
            n += 1; w.n = n; w.t = now; w.stuck = now - at; let new = !frozen; frozen = true
            return (w.packed(), links, new)
        }
        guard let out else { return }
        if out.2 { Log.note("the game stopped answering") }
        for l in out.1 { l.send(content: out.0, completion: .idempotent) }; also?(out.0)
    }
}

/// A short record on this Mac of when the game froze, slept or lost touch with someone. No names, places or addresses, and nothing is sent anywhere.
enum Log {
    static let file = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Skybound.txt")
    static var on = false // tests write nothing
    private static let queue = DispatchQueue(label: "skybound.log")
    static func note(_ s: String) {
        guard on else { return }
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd HH:mm:ss"; let line = f.string(from: Date()) + "  " + s + "\n"
        queue.async {
            var all = (try? String(contentsOf: file, encoding: .utf8)) ?? ""; if all.count > 40_000 { all = String(all.suffix(20_000)) }
            try? (all + line).write(to: file, atomically: true, encoding: .utf8)
        }
    }
}
