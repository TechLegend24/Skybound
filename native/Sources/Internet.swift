// Flying with others over the internet, with no server: every player is equal and talks straight to the others.
// Two players swap codes, each holding the address a public lookup server sees them at, and call each other. The players then tell each other where everyone is, so that all call each other
// at the same moment, which most home routers let through. Where two still cannot meet, a player who hears both passes it on.
import CryptoKit
import Darwin
import Foundation
import SystemConfiguration

/// An address and port on the internet.
struct Spot: Hashable {
    var ip: UInt32, port: UInt16
    var text: String { "\(ip >> 24).\(ip >> 16 & 255).\(ip >> 8 & 255).\(ip & 255):\(port)" }
    init(ip: UInt32, port: UInt16) { self.ip = ip; self.port = port }
    init?(_ s: String) {
        let a = s.split(separator: ":", omittingEmptySubsequences: false); guard a.count == 2, let p = UInt16(a[1]), p > 0 else { return nil }
        let b = a[0].split(separator: ".", omittingEmptySubsequences: false).map { UInt8($0) }; guard b.count == 4, b.allSatisfy({ $0 != nil }) else { return nil }
        self.init(ip: b.reduce(0) { $0 << 8 | UInt32($1!) }, port: p)
    }
    /// Whether it can be reached from anywhere, rather than only inside a home, a provider's network or this Mac.
    var open: Bool {
        let a = ip >> 24, b = ip >> 16 & 255, c = ip >> 8 & 255
        return !(a == 0 || a == 10 || a == 127 || a >= 224 || a == 100 && (64...127).contains(b) || a == 169 && b == 254 || a == 172 && (16...31).contains(b) || a == 192 && b == 168 || a == 192 && b == 0 && (c == 0 || c == 2) || a == 198 && (b == 18 || b == 19 || b == 51 && c == 100) || a == 203 && b == 0 && c == 113)
    }
}

/// What a player reads out to a friend: where to call, and the group's secret. 24 letters and digits.
struct Invite: Equatable {
    var spot: Spot, secret: Data // 8 bytes
    private static let letters = Array("0123456789ABCDEFGHJKMNPQRSTVWXYZ")
    var code: String {
        var b = [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: spot.ip >> $0) } + [UInt8(spot.port >> 8), UInt8(spot.port & 255)] + secret; b.append(Self.check(b))
        var out = "", bits = 0, have = 0
        for x in b { bits = bits << 8 | Int(x); have += 8; while have >= 5 { have -= 5; out.append(Self.letters[bits >> have & 31]) }; bits &= (1 << have) - 1 }
        return stride(from: 0, to: 24, by: 4).map { String(Array(out)[$0..<$0 + 4]) }.joined(separator: "-")
    }
    private static func check(_ b: [UInt8]) -> UInt8 { Array(SHA256.hash(data: b))[0] }
    init(spot: Spot, secret: Data) { self.spot = spot; self.secret = secret }
    init?(_ s: String) {
        guard s.count < 200 else { return nil }
        let t = s.uppercased().filter { !$0.isWhitespace && $0 != "-" }.map { $0 == "O" ? "0" : $0 == "I" || $0 == "L" ? "1" : $0 }; guard t.count == 24 else { return nil }
        var b: [UInt8] = [], bits = 0, have = 0
        for c in t { guard let i = Self.letters.firstIndex(of: c) else { return nil }; bits = bits << 5 | i; have += 5; if have >= 8 { have -= 8; b.append(UInt8(bits >> have & 255)) }; bits &= (1 << have) - 1 }
        guard b.count == 15, Self.check(Array(b[0..<14])) == b[14] else { return nil }
        spot = Spot(ip: b[0..<4].reduce(0) { $0 << 8 | UInt32($1) }, port: UInt16(b[4]) << 8 | UInt16(b[5])); secret = Data(b[6..<14])
        guard spot.port > 0 else { return nil }
    }
}

/// Who is in the group and how to reach them. It knows nothing of sockets, so tests can put it behind pretend routers.
final class Mesh {
    struct Peer { var spot: Spot?, heard = -1e9, named = 0.0, n = 0, open: Spot?, seen: Spot?, hears: Set<String> = [], tries: [Spot] = [], since = 0.0, told = -1e9, tally = 0, tallied = 0.0 } // spot: where it was last heard from. named: when anyone last knew of it
    private struct Hello: Codable { var id: String, n: Int, open: String?, hears: [String], at: [String: String], mine: Data, size: Int, seen: String?, had: [Data]? } // had: secrets of codes this player gave out or came in by. mine: the secret of the sender's group, and size how many others are in it
    struct Call { var to: Invite, at: Double, called = -1e9, who: String? = nil } // a friend's code put in here
    static let most = 7, fresh = 4.0, forgotten = 30.0
    let me: String
    var send: (Data, Spot) -> Void = { _, _ in }, word: (Data) -> Void = { _ in }
    var local = false // for tests: addresses inside a home count too
    var open: Spot? // where this Mac can be called, if its router allows it
    var home: () -> [Spot] = { [] } // where a call reaches everyone on this Mac's own network. Many routers do not send a call to the home's own internet address back in
    var seen: Spot?, strict = false // seen: where the lookup servers see this Mac. strict: they do not agree, so friends would see it somewhere else again
    private(set) var secret: Data, peers: [String: Peer] = [:], calls: [Call] = []
    private var keys: [(secret: Data, key: SymmetricKey)] = [], n = 0 // this group's first, then those it had before, as codes given out earlier must go on working
    private var hint = 0 // how large the group is that this Mac has just gone over to

    init(me: String, secret: Data = Mesh.fresh8()) { self.me = me; self.secret = secret; keys = [(secret, Self.key(secret))] }
    static func fresh8() -> Data { SymmetricKey(size: .bits128).withUnsafeBytes { Data($0.prefix(8)) } }
    private static func key(_ s: Data) -> SymmetricKey { HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: s), salt: Data("Skybound".utf8), info: Data("group 1".utf8), outputByteCount: 32) }
    func join(_ i: Invite, _ now: Double) { calls.removeAll { $0.to.spot == i.spot }; calls = Array((calls + [Call(to: i, at: now)]).suffix(Self.most)) }
    /// When the newest call that nobody has answered was begun.
    func waiting(_ now: Double) -> Double? { calls.last.flatMap { $0.who == nil ? $0.at : nil } }
    private var size: Int { max(peers.count, hint) }
    private func turn(to s: Data, _ large: Int, _ now: Double) { // over to the other group, and those here are told to come along
        let old = secret, with = direct(now); secret = s; hint = large; keys.removeAll { $0.secret == s }; keys = Array(([(s, Self.key(s))] + keys).prefix(9))
        for _ in 0..<2 { for i in with { if let a = peers[i]?.spot { greet(a, now, under: old) } } }
    }

    private func usable(_ s: Spot) -> Bool { local || s.open }
    func direct(_ now: Double) -> [String] { peers.filter { now - $0.value.heard < Self.fresh }.map(\.key) }
    /// Heard from directly, or through someone else.
    func reached(_ now: Double) -> (straight: Int, passed: Int) {
        let d = direct(now), all = Set(d.flatMap { peers[$0]!.hears }).subtracting(d).subtracting([me]); return (d.count, all.count) }
    /// A code that lets someone in. If this Mac's own is of little use, that of a player who can be called.
    func code(_ now: Double) -> String? { let other = direct(now).sorted().compactMap { peers[$0]!.open }.first; return (open ?? (strict ? other : nil) ?? seen ?? other).map { Invite(spot: $0, secret: secret).code } }

    private func seal(_ kind: UInt8, _ d: Data, to s: Spot, under k: Data? = nil) { let key = k == nil || k == secret ? keys[0].key : Self.key(k!); if let b = try? ChaChaPoly.seal(Data([kind]) + d, using: key).combined { send(Data([0xB5]) + b, s) } }
    private func greet(_ s: Spot, _ now: Double, under k: Data? = nil) {
        n += 1; let d = direct(now)
        let h = Hello(id: me, n: n, open: open?.text, hears: d, at: Dictionary(uniqueKeysWithValues: d.compactMap { i in (peers[i]!.spot.flatMap { usable($0) ? $0 : nil } ?? peers[i]!.seen).map { (i, $0.text) } }), mine: secret, size: size, seen: seen?.text, had: keys.map(\.secret))
        if let x = try? JSONEncoder().encode(h) { seal(0, x, to: s, under: k) }
    }
    func tick(_ now: Double) {
        for (id, p) in peers where max(p.heard, p.named) < now - Self.forgotten { peers[id] = nil }
        calls.removeAll { now - $0.at > 1200 }; if !peers.isEmpty, peers.count >= hint { hint = 0 }
        for (i, c) in calls.enumerated() where c.who == nil && now - c.called > (now - c.at < 20 ? 0.4 : 2) { calls[i].called = now; greet(c.to.spot, now, under: c.to.secret)
            if c.to.spot.ip == seen?.ip || c.to.spot.ip == open?.ip { for s in home() { greet(s, now, under: c.to.secret) } } } // goes on until the friend has put this Mac's code in too
        for (id, p) in peers {
            if now - p.heard < Self.fresh, let s = p.spot { if now - p.told > 0.9 { peers[id]!.told = now; greet(s, now) } }
            else if now - p.told > (now - p.since < 25 ? 0.4 : 4) { peers[id]!.told = now; for s in Set(p.tries + [p.spot, p.open].compactMap { $0 }) where usable(s) || s == p.spot { greet(s, now) } } // both call at once, and each call opens the caller's own router
        }
    }
    func broadcast(_ d: Data, _ now: Double) { for i in direct(now) { seal(1, d, to: peers[i]!.spot!) } }
    func take(_ d: Data, from: Spot, _ now: Double) {
        guard d.count > 30, d.count < 2000, d.first == 0xB5, let box = try? ChaChaPoly.SealedBox(combined: d.dropFirst()), let (x, k) = unseal(box), let kind = x.first else { return }
        let body = Data(x.dropFirst())
        if kind == 0 { hello(body, from, now, k) } else if kind == 1 { said(body, from, now) } else if kind == 2 { word(body) }
    }
    private func unseal(_ b: ChaChaPoly.SealedBox) -> (Data, Data)? {
        for k in keys { if let x = try? ChaChaPoly.open(b, using: k.key) { return (x, k.secret) } }
        for c in calls { if let x = try? ChaChaPoly.open(b, using: Self.key(c.to.secret)) { return (x, c.to.secret) } }; return nil
    }
    private func hello(_ d: Data, _ from: Spot, _ now: Double, _ k: Data) {
        guard let h = try? JSONDecoder().decode(Hello.self, from: d), Self.proper(h.id), h.id != me, h.hears.count <= 8, h.at.count <= 8, h.mine.count == 8, (0...8).contains(h.size) else { return }
        guard peers[h.id] != nil || peers.count < Self.most else { return }
        var p = peers[h.id] ?? Peer(since: now); guard h.n > p.n else { return } // an old message sent again must not move anyone
        let new = now - p.heard > Self.fresh, own = secret, mine = size
        for i in calls.indices where calls[i].to.spot == from || calls[i].to.secret == h.mine || h.had?.prefix(9).contains(calls[i].to.secret) == true { calls[i].who = h.id }
        p.n = h.n; p.spot = from; p.heard = now; p.named = now; p.open = h.open.flatMap(Spot.init).flatMap { usable($0) ? $0 : nil }; p.seen = h.seen.flatMap(Spot.init).flatMap { usable($0) ? $0 : nil }; p.hears = Set(h.hears.filter(Self.proper)); peers[h.id] = p
        for (id, a) in h.at where id != me && Self.proper(id) {
            guard peers[id] != nil || peers.count < Self.most, let s = Spot(a), usable(s) else { continue }
            var q = peers[id] ?? Peer(since: now); q.named = now
            if !q.tries.contains(s) { q.tries = Array((q.tries + [s]).suffix(3)); q.since = now }; peers[id] = q
        }
        if h.mine != own { // two groups become one: the smaller goes over, and if they are the same size, the one whose secret comes later
            if h.size > mine || h.size == mine && h.mine.lexicographicallyPrecedes(own) { turn(to: h.mine, h.size, now) } else { greet(from, now, under: h.mine) }
        }
        if new { peers[h.id]!.told = now; greet(from, now) }
    }
    static func proper(_ s: String) -> Bool { (4...40).contains(s.count) && s.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) } }
    private func said(_ d: Data, _ from: Spot, _ now: Double) {
        guard let id = peers.first(where: { $0.value.spot == from })?.key else { return }
        if now - peers[id]!.tallied > 1 { peers[id]!.tallied = now; peers[id]!.tally = 0 }
        peers[id]!.tally += 1; guard peers[id]!.tally <= 90 else { return } // far more than a real player sends
        peers[id]!.heard = now; word(d)
        let near = direct(now)
        for to in near where to != id && !peers[to]!.hears.contains(id) { // only one of those who hear both passes it on
            if !near.contains(where: { $0 < me && $0 != id && $0 != to && peers[$0]!.hears.isSuperset(of: [id, to]) }) { seal(2, d, to: peers[to]!.spot!) }
        }
    }
}

/// The group on a real network: one socket for everyone, on a queue of its own so that a busy picture holds nothing up.
final class Wide {
    struct Status: Equatable { var on = false, door = Door.State.asking, code: String?, straight = 0, passed = 0, calling = 0.0, strict = false, trouble = "" } // calling: seconds since a friend's code was put in, while nobody has answered
    static let home: UInt16 = 47_475
    private let q = DispatchQueue(label: "skybound.internet", qos: .userInitiated), mesh: Mesh
    private var fd: Int32 = -1, reader: DispatchSourceRead?, timer: DispatchSourceTimer?, door: Door?, was = Status(), port = Wide.home, doorState = Door.State.asking, busy = (at: 0.0, n: 0), began = 0.0
    private var desks: [Desk] = [] // the lookup servers
    private struct Desk { var at: Spot, asked = -1e9, ask = Data(), said: Spot? = nil, saidAt = -1e9 }
    var lookup = [("stun.cloudflare.com", 3478), ("stun.l.google.com", 19302), ("stun.nextcloud.com", 3478)] // they only say which address a question came from. Tests put their own here
    var heard: ((Data) -> Void)?, changed: ((Status) -> Void)? // both on the main thread
    var plain = false, anywhere = false // for tests: this Mac only, and no router is asked. anywhere: only the second of these

    init(me: String) { mesh = Mesh(me: me) }
    func start(port want: UInt16 = Wide.home) {
        q.async { [self] in
            guard fd < 0 else { return }
            let s = socket(AF_INET, SOCK_DGRAM, 0); guard s >= 0 else { return }
            var ok = false; port = want
            for p in [want, want &+ 1, want &+ 2, 0] { var a = Self.raw(Spot(ip: plain && !anywhere ? 0x7F00_0001 : 0, port: p)); ok = withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(s, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0 } }; if ok { port = p; break } }
            guard ok else { Darwin.close(s); return tell { $0.trouble = "Could not open a connection to the internet" } }
            if port == 0 { var a = sockaddr_in(), l = socklen_t(MemoryLayout<sockaddr_in>.size); _ = withUnsafeMutablePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(s, $0, &l) } }; port = UInt16(bigEndian: a.sin_port) }
            _ = fcntl(s, F_SETFL, O_NONBLOCK); fd = s; mesh.local = plain; began = Friends.now; find()
            mesh.send = { [weak self] d, to in self?.put(d, to) }
            var yes: Int32 = 1; setsockopt(s, SOL_SOCKET, SO_BROADCAST, &yes, 4); mesh.home = { Self.nearby() }
            mesh.word = { [weak self] d in DispatchQueue.main.async { self?.heard?(d) } }
            let r = DispatchSource.makeReadSource(fileDescriptor: s, queue: q); r.setEventHandler { [weak self] in self?.read() }; r.setCancelHandler { Darwin.close(s) }; reader = r; r.resume()
            let t = DispatchSource.makeTimerSource(queue: q); t.schedule(deadline: .now(), repeating: 0.2); t.setEventHandler { [weak self] in guard let s = self, s.fd >= 0 else { return }; s.mesh.tick(Friends.now); s.ask(); s.tell() }; timer = t; t.resume()
            if plain { doorState = .refused; if lookup.isEmpty { mesh.open = Spot(ip: 0x7F00_0001, port: port) } }
            else { doorState = .asking; let d = Door(port); door = d; d.found = { [weak self] st in guard let s = self else { return }; s.q.async { guard s.door === d else { return }; s.doorState = st; if case .open(let x) = st { s.mesh.open = x } else { s.mesh.open = nil } } }; d.start() }
        }
    }
    func stop() { q.async { [self] in guard fd >= 0 else { return }; fd = -1; reader?.cancel(); reader = nil; timer?.cancel(); timer = nil; door?.stop(); door = nil; mesh.open = nil; mesh.seen = nil; desks = []; tell() } }
    /// Waits for the router's port to be closed again, for a moment at most, when the game quits.
    func finish() { let d = q.sync { door }; stop(); q.sync {}; d?.wait(1.5) }
    func join(_ i: Invite) { q.async { [self] in mesh.join(i, Friends.now) } }
    func broadcast(_ d: Data) { q.async { [self] in if fd >= 0 { mesh.broadcast(d, Friends.now) } } }

    private func tell(_ f: (inout Status) -> Void = { _ in }) {
        let now = Friends.now, r = mesh.reached(now); var s = Status(on: fd >= 0, door: doorState, code: fd >= 0 && (doorState != .asking || now - began > 6) ? mesh.code(now) : nil, straight: r.straight, passed: r.passed)
        s.strict = mesh.strict && mesh.open == nil
        if let t = mesh.waiting(now) { s.calling = max(1, ((now - t) / 5).rounded(.down) * 5) }
        if s.on, s.code == nil, doorState != .asking, now - began > 9 { s.trouble = "Could not find this Mac's internet address. Check the connection. Some work and school networks do not allow this." }
        f(&s); if s != was { was = s; DispatchQueue.main.async { self.changed?(s) } }
    }
    /// Looks up where the lookup servers are, away from this queue because it can take a while.
    private func find() {
        let names = lookup, mark = began
        DispatchQueue.global(qos: .utility).async { [weak self] in
            for (h, p) in names {
                var hint = addrinfo(), r: UnsafeMutablePointer<addrinfo>?; hint.ai_family = AF_INET; hint.ai_socktype = SOCK_DGRAM
                guard getaddrinfo(h, String(p), &hint, &r) == 0, let a = r?.pointee.ai_addr else { continue }
                let s = a.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { Spot(ip: UInt32(bigEndian: $0.pointee.sin_addr.s_addr), port: UInt16(p)) }; freeaddrinfo(r)
                self?.q.async { guard let me = self, me.fd >= 0, me.began == mark, !me.desks.contains(where: { $0.at == s }) else { return }; me.desks.append(Desk(at: s)); me.ask() }
            }
        }
    }
    /// Asks from the game's own socket, so that the answer is the port friends will see, and again and again so that the routers keep it.
    private func ask() {
        let now = Friends.now; if desks.isEmpty, !lookup.isEmpty, now - began > 10 { began = now; return find() } // no connection yet
        for i in desks.indices where now - desks[i].asked > (desks[i].saidAt < desks[i].asked ? 2 : 20) { desks[i].asked = now; desks[i].ask = Stun.ask(); put(desks[i].ask, desks[i].at) }
    }
    private func answer(_ d: Data, _ from: Spot) -> Bool {
        guard d.first == 1, let i = desks.firstIndex(where: { $0.at == from }) else { return false }
        guard let s = Stun.read(d, to: desks[i].ask), s.open || plain else { return true }
        desks[i].said = s; desks[i].saidAt = Friends.now
        let fresh = desks.filter { Friends.now - $0.saidAt < 45 }.compactMap(\.said); mesh.strict = Set(fresh).count > 1
        if mesh.seen.map({ !fresh.contains($0) }) ?? true { mesh.seen = s }; return true // stays the same while any of them still sees it there
    }
    /// The whole of each network this Mac is on, at the ports the game uses.
    private static func nearby() -> [Spot] {
        var list: UnsafeMutablePointer<ifaddrs>?, out: Set<UInt32> = []; guard getifaddrs(&list) == 0 else { return [] }; defer { freeifaddrs(list) }
        var p = list; while let i = p { defer { p = i.pointee.ifa_next }
            guard let a = i.pointee.ifa_addr, a.pointee.sa_family == UInt8(AF_INET), i.pointee.ifa_flags & UInt32(IFF_UP | IFF_BROADCAST | IFF_LOOPBACK | IFF_POINTOPOINT) == UInt32(IFF_UP | IFF_BROADCAST), String(cString: i.pointee.ifa_name).hasPrefix("en"), let b = i.pointee.ifa_dstaddr else { continue }
            out.insert(b.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { UInt32(bigEndian: $0.pointee.sin_addr.s_addr) }) }
        return out.flatMap { ip in (home...home + 2).map { Spot(ip: ip, port: $0) } }
    }
    private static func raw(_ s: Spot) -> sockaddr_in { var a = sockaddr_in(); a.sin_len = UInt8(MemoryLayout<sockaddr_in>.size); a.sin_family = sa_family_t(AF_INET); a.sin_port = s.port.bigEndian; a.sin_addr.s_addr = s.ip.bigEndian; return a }
    private func put(_ d: Data, _ to: Spot) {
        guard fd >= 0 else { return }; var a = Self.raw(to)
        _ = d.withUnsafeBytes { b in withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { sendto(fd, b.baseAddress, b.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } } }
    }
    private func read() {
        var b = [UInt8](repeating: 0, count: 2048)
        for _ in 0..<200 {
            var a = sockaddr_in(), l = socklen_t(MemoryLayout<sockaddr_in>.size)
            let n = withUnsafeMutablePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { recvfrom(fd, &b, b.count, 0, $0, &l) } }
            guard n > 0 else { return }
            let now = Friends.now; if now - busy.at > 1 { busy = (now, 0) }; busy.n += 1
            if busy.n < 3000 { let d = Data(b[0..<n]), from = Spot(ip: UInt32(bigEndian: a.sin_addr.s_addr), port: UInt16(bigEndian: a.sin_port)); if !answer(d, from) { mesh.take(d, from: from, now) } } // a flood is thrown away unread
        }
    }
}

/// The question "where do you see me?" and its answer, as in RFC 8489. It holds nothing but a random number.
enum Stun {
    static let cookie: [UInt8] = [0x21, 0x12, 0xA4, 0x42]
    static func ask() -> Data { Data([0, 1, 0, 0] + cookie + (0..<12).map { _ in UInt8.random(in: 0...255) }) }
    static func read(_ d: Data, to q: Data) -> Spot? {
        let b = [UInt8](d); guard q.count == 20, b.count >= 20, b[0] == 1, b[1] == 1, Array(b[4..<20]) == [UInt8](q)[4..<20].map({ $0 }) else { return nil }
        var i = 20, plain: Spot?
        while i + 4 <= b.count {
            let kind = Int(b[i]) << 8 | Int(b[i + 1]), n = Int(b[i + 2]) << 8 | Int(b[i + 3]); guard i + 4 + n <= b.count else { break }
            if kind == 0x20 || kind == 1, n >= 8, b[i + 5] == 1 {
                let v = Array(b[(i + 6)..<(i + 12)]), x = kind == 1 ? v : zip(v, [0x21, 0x12] + cookie).map { $0 ^ $1 }, s = Spot(ip: x[2..<6].reduce(0) { $0 << 8 | UInt32($1) }, port: UInt16(x[0]) << 8 | UInt16(x[1]))
                if s.port > 0 { if kind == 0x20 { return s }; plain = s }
            }
            i += 4 + (n + 3) / 4 * 4
        }
        return plain
    }
}

/// Asks this home's router to let calls to one port through to this Mac, for an hour at a time, and closes it again afterwards.
final class Door {
    enum State: Equatable { case asking, open(Spot), refused, behind } // behind: it opened, but another router stands in front of it
    var found: ((State) -> Void)?
    var pretend: String? // for tests: this in place of the home's router
    private let q = DispatchQueue(label: "skybound.router", qos: .utility), port: UInt16
    private var over = false, undo: (() -> Void)?, again: DispatchWorkItem?
    init(_ p: UInt16) { port = p }
    func start() { q.async { self.go() } }
    func stop() { q.async { [self] in over = true; again?.cancel(); undo?(); undo = nil } }
    func wait(_ s: Double) { let g = DispatchSemaphore(value: 0); q.async { g.signal() }; _ = g.wait(timeout: .now() + s) }
    private func go() {
        guard !over else { return }
        var s = State.refused
        if let gw = pretend ?? Self.router() { if let x = pmp(gw) ?? upnp(gw) { s = x.open ? .open(x) : .behind } }
        if case .open = s { Log.note("the router opened a port") } else { Log.note(s == .behind ? "the router opened a port, but another router is in front of it" : "the router did not open a port") }
        found?(s); let w = DispatchWorkItem { [weak self] in self?.go() }; again = w; q.asyncAfter(deadline: .now() + (s == .refused ? 300 : 1500), execute: w) // well before the hour is up
    }
    static func router() -> String? {
        guard let s = SCDynamicStoreCreate(nil, "Skybound" as CFString, nil, nil), let d = SCDynamicStoreCopyValue(s, "State:/Network/Global/IPv4" as CFString) as? [String: Any] else { return nil }
        return d["Router"] as? String
    }
    private static func u16(_ v: UInt16) -> [UInt8] { [UInt8(v >> 8), UInt8(v & 255)] }

    private func pmp(_ gw: String) -> Spot? {
        guard let to = Spot(gw + ":5351") else { return nil }
        func ask(_ m: [UInt8], _ size: Int) -> [UInt8]? { for _ in 0..<2 { if let r = Self.exchange(m, to, 0.7), r.count >= size, r[0] == 0, r[1] == m[1] + 128, r[2] == 0, r[3] == 0 { return r } }; return nil }
        func map(_ secs: UInt32) -> [UInt8] { [0, 1, 0, 0] + Self.u16(port) + Self.u16(secs == 0 ? 0 : port) + Self.u16(UInt16(secs >> 16)) + Self.u16(UInt16(secs & 0xFFFF)) }
        guard let a = ask([0, 0], 12), let m = ask(map(3600), 16) else { return nil }
        let bye = map(0); undo = { _ = Self.exchange(bye, to, 0.4) }
        return Spot(ip: a[8..<12].reduce(0) { $0 << 8 | UInt32($1) }, port: UInt16(m[10]) << 8 | UInt16(m[11]))
    }
    /// One question, one answer, and only from the one asked.
    private static func exchange(_ m: [UInt8], _ to: Spot, _ secs: Double, many: Bool = false) -> [UInt8]? {
        let s = socket(AF_INET, SOCK_DGRAM, 0); guard s >= 0 else { return nil }; defer { Darwin.close(s) }
        var a = sockaddr_in(); a.sin_len = UInt8(MemoryLayout<sockaddr_in>.size); a.sin_family = sa_family_t(AF_INET); a.sin_port = to.port.bigEndian; a.sin_addr.s_addr = to.ip.bigEndian
        var t = timeval(tv_sec: Int(secs), tv_usec: Int32((secs - Double(Int(secs))) * 1e6)); setsockopt(s, SOL_SOCKET, SO_RCVTIMEO, &t, socklen_t(MemoryLayout<timeval>.size))
        guard withUnsafePointer(to: &a, { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { sendto(s, m, m.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }) == m.count else { return nil }
        let end = Friends.now + secs; var b = [UInt8](repeating: 0, count: 4096)
        while Friends.now < end { var f = sockaddr_in(), l = socklen_t(MemoryLayout<sockaddr_in>.size)
            let n = withUnsafeMutablePointer(to: &f) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { recvfrom(s, &b, b.count, 0, $0, &l) } }
            if n <= 0 { return nil }; if UInt32(bigEndian: f.sin_addr.s_addr) == to.ip { return Array(b[0..<n]) } }
        return nil
    }

    private func upnp(_ gw: String) -> Spot? {
        guard let to = Spot(gw + ":1900"), let host = Spot(gw + ":1") else { return nil }
        for kind in ["1", "2"] {
            let ask = "M-SEARCH * HTTP/1.1\r\nHOST: 239.255.255.250:1900\r\nMAN: \"ssdp:discover\"\r\nMX: 1\r\nST: urn:schemas-upnp-org:device:InternetGatewayDevice:\(kind)\r\n\r\n"
            guard let r = Self.exchange(Array(ask.utf8), to, 2), let place = Self.part(String(decoding: r, as: UTF8.self), "(?im)^location:\\s*http://(\\S+)"), let (at, path) = Self.split(place), at.ip == host.ip, let page = Self.http(at, "GET", path, "", "") else { continue } // only this router itself is ever spoken to
            for s in page.components(separatedBy: "<service>").dropFirst() {
                guard let type = Self.part(s, "<serviceType>\\s*(urn:schemas-upnp-org:service:WAN(?:IP|PPP)Connection:\\d)\\s*<"), var c = Self.part(s, "<controlURL>\\s*([^<\\s]+)\\s*<") else { continue }
                if c.hasPrefix("http://") { guard let (x, p) = Self.split(String(c.dropFirst(7))), x == at else { continue }; c = p } else if !c.hasPrefix("/") { c = "/" + c }
                func soap(_ act: String, _ body: String) -> String? { Self.http(at, "POST", c, "Content-Type: text/xml; charset=\"utf-8\"\r\nSOAPAction: \"\(type)#\(act)\"\r\n", "<?xml version=\"1.0\"?><s:Envelope xmlns:s=\"http://schemas.xmlsoap.org/soap/envelope/\" s:encodingStyle=\"http://schemas.xmlsoap.org/soap/encoding/\"><s:Body><u:\(act) xmlns:u=\"\(type)\">\(body)</u:\(act)></s:Body></s:Envelope>") }
                guard let e = soap("GetExternalIPAddress", ""), let ip = Self.part(e, "<NewExternalIPAddress>\\s*([\\d.]+)"), let out = Spot("\(ip):\(port)"), let mine = Self.mine(host) else { continue }
                let key = "<NewRemoteHost></NewRemoteHost><NewExternalPort>\(port)</NewExternalPort><NewProtocol>UDP</NewProtocol>"
                func add(_ secs: Int) -> Bool { soap("AddPortMapping", key + "<NewInternalPort>\(port)</NewInternalPort><NewInternalClient>\(mine)</NewInternalClient><NewEnabled>1</NewEnabled><NewPortMappingDescription>Skybound</NewPortMappingDescription><NewLeaseDuration>\(secs)</NewLeaseDuration>")?.contains("AddPortMappingResponse") == true }
                guard add(3600) || add(0) else { continue } // some routers only open ports for good, until told to close them
                undo = { _ = soap("DeletePortMapping", key) }; return out
            }
        }
        return nil
    }
    static func part(_ s: String, _ pattern: String) -> String? {
        guard let r = try? NSRegularExpression(pattern: pattern), let m = r.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)), let x = Range(m.range(at: 1), in: s) else { return nil }; return String(s[x]) }
    /// "192.168.1.1:5000/desc.xml" in two.
    static func split(_ s: String) -> (Spot, String)? { let i = s.firstIndex(of: "/") ?? s.endIndex, h = String(s[..<i]); guard let a = Spot(h.contains(":") ? h : h + ":80") else { return nil }; return (a, i == s.endIndex ? "/" : String(s[i...])) }
    /// This Mac's own address on the way to the router.
    private static func mine(_ to: Spot) -> String? {
        let s = socket(AF_INET, SOCK_DGRAM, 0); guard s >= 0 else { return nil }; defer { Darwin.close(s) }
        var a = sockaddr_in(), l = socklen_t(MemoryLayout<sockaddr_in>.size); a.sin_len = UInt8(l); a.sin_family = sa_family_t(AF_INET); a.sin_port = UInt16(9).bigEndian; a.sin_addr.s_addr = to.ip.bigEndian
        guard withUnsafePointer(to: &a, { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(s, $0, l) } }) == 0, withUnsafeMutablePointer(to: &a, { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(s, $0, &l) } }) == 0 else { return nil }
        return Spot(ip: UInt32(bigEndian: a.sin_addr.s_addr), port: 1).text.components(separatedBy: ":")[0]
    }
    private static func http(_ at: Spot, _ how: String, _ path: String, _ heads: String, _ body: String) -> String? {
        let s = socket(AF_INET, SOCK_STREAM, 0); guard s >= 0 else { return nil }; defer { Darwin.close(s) }
        var t = timeval(tv_sec: 2, tv_usec: 0), one: Int32 = 1; for o in [SO_RCVTIMEO, SO_SNDTIMEO] { setsockopt(s, SOL_SOCKET, o, &t, socklen_t(MemoryLayout<timeval>.size)) }; setsockopt(s, SOL_SOCKET, SO_NOSIGPIPE, &one, 4)
        var a = sockaddr_in(); a.sin_len = UInt8(MemoryLayout<sockaddr_in>.size); a.sin_family = sa_family_t(AF_INET); a.sin_port = at.port.bigEndian; a.sin_addr.s_addr = at.ip.bigEndian
        guard withUnsafePointer(to: &a, { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(s, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }) == 0 else { return nil }
        let m = Array("\(how) \(path) HTTP/1.1\r\nHost: \(at.text)\r\nConnection: close\r\n\(heads)Content-Length: \(body.utf8.count)\r\n\r\n\(body)".utf8); guard Darwin.send(s, m, m.count, 0) == m.count else { return nil }
        var out: [UInt8] = [], b = [UInt8](repeating: 0, count: 8192); let end = Friends.now + 4
        while out.count < 300_000, Friends.now < end { let n = recv(s, &b, b.count, 0); if n <= 0 { break }; out += b[0..<n]; let x = String(decoding: out, as: UTF8.self); if x.contains("</root>") || x.contains(":Envelope>") && x.contains("</s:Envelope>") { break } }
        let x = String(decoding: out, as: UTF8.self); return x.hasPrefix("HTTP/1.") && x.contains(" 200") ? x : nil
    }
}
