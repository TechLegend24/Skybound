// The other player's game freezes, is suspended and is killed, over the real network. Needs Wi-Fi or a cable, so it is not part of test.sh. Takes about a minute.
import Foundation

let args = CommandLine.arguments, me = Friends(), start = Date()
func word(_ name: String) -> Word { var w = Word(); w.name = name; return w }
func turn(_ secs: Double, _ name: String, until: () -> Bool = { false }) { let t = Date(); while -t.timeIntervalSinceNow < secs, !until() { me.tell(word(name)); RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02)) } }
if args.count > 3, args[1] == "hand" { me.blind = true; me.port = 47_610; me.call("\(args[3]):47611"); me.start(); turn(60, "Ben"); exit(0) } // found by address alone
if args.count > 2, args[1] == "clogged" { me.kind = args[2]; me.port = 47_612; me.start(); turn(6, "Ben"); me.clog(); turn(60, "Ben"); exit(0) } // its lines swallow everything from then on
if args.count > 2, args[1] == "other" { me.kind = args[2]; me.start(); turn(5, "Ben"); Thread.sleep(forTimeInterval: 14); turn(120, "Ben"); exit(0) }

var news: [String] = [], bad = 0
func check(_ what: String, _ ok: Bool) { print(ok ? "ok  " : "FAIL", what, String(format: "at %.0f s", -start.timeIntervalSinceNow), news); if !ok { bad += 1 } }
me.kind = "_skytest\(Int.random(in: 1000...9999))._udp"; me.port = 47_611
me.news = { switch $0 { case .joined: news.append("joined"); case .left: news.append("left"); case .lost: news.append("lost"); case .back: news.append("back"); case .crashed, .struck: news.append("crashed") } }
func helper(_ a: [String]) -> Process { let p = Process(); p.executableURL = URL(fileURLWithPath: args[0]); p.arguments = a; try! p.run(); return p }
if args.count > 1, args[1] == "lookup" { // the real lookup servers, asked for this Mac's address. No router is asked to open anything
    let w = Wide(me: "tester1"); w.plain = true; w.anywhere = true; var st = Wide.Status(); w.changed = { st = $0 }; w.start(port: 47_640)
    let t = Date(); while st.code == nil, -t.timeIntervalSinceNow < 15 { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05)) }
    let a = st.code; RunLoop.main.run(until: Date(timeIntervalSinceNow: 25)); check("a code from the lookup, \(st.strict ? "strict" : "ordinary") network, the same 25 s later", a != nil && a == st.code && Invite(a!)!.spot.open); w.stop(); w.finish(); exit(bad == 0 ? 0 : 1)
}
if args.count > 1, args[1] == "samehome" { // two by code on the real network this Mac is on, as two Macs in one home would. No router is asked to open anything
    let w = [Wide(me: "tester1"), Wide(me: "tester2")]; var st = [Wide.Status(), Wide.Status()]
    for i in 0..<2 { w[i].plain = true; w[i].anywhere = true; w[i].changed = { st[i] = $0 }; w[i].start(port: Wide.home + 1 + UInt16(i)) }
    func go(_ s: Double, _ done: () -> Bool = { false }) { let t = Date(); while !done(), -t.timeIntervalSinceNow < s { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05)) } }
    go(12) { st.allSatisfy { $0.code != nil } }; let c = st.map(\.code); check("both have a code", c.allSatisfy { $0 != nil })
    w[0].join(Invite(c[1]!)!); go(2); w[1].join(Invite(c[0]!)!); go(8) { st.allSatisfy { $0.straight == 1 } }; go(6); check("and meet", st.allSatisfy { $0.straight == 1 && $0.calling == 0 }); w.forEach { $0.finish() }; exit(bad == 0 ? 0 : 1)
}
if args.count > 1, args[1] == "internet" { // three games in the internet's way, on this Mac: the second and third both join by the first one's code
    let g = [Friends(), Friends(), Friends()]; var code: String?, seen = [0, 0, 0]
    for (i, f) in g.enumerated() { f.kind = "_skytest\(i)x\(Int.random(in: 100...999))._udp"; f.port = UInt16(47_620 + i); f.blind = true; f.wide.plain = true; f.wide.lookup = []; f.wide.changed = { s in seen[i] = s.straight; if i == 0, let c = s.code { code = c } }; f.start(); f.wide.start(port: UInt16(47_630 + i * 10)) }
    func go(_ secs: Double, _ who: [Int], until: () -> Bool = { false }) { let t = Date(); while -t.timeIntervalSinceNow < secs, !until() { for i in who { g[i].tell(word("P\(i)")) }; RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02)) } }
    go(3, [0, 1, 2]) { code != nil }; check("there is a code", code.flatMap(Invite.init) != nil)
    for i in [1, 2] { g[i].wide.join(Invite(code!)!) }
    go(8, [0, 1, 2]) { g.allSatisfy { $0.all.count == 2 } && seen == [2, 2, 2] }; check("all three meet, straight: \(seen)", g.allSatisfy { $0.all.count == 2 } && seen == [2, 2, 2])
    g[0].stop(); go(8, [1, 2]); check("the first leaves and the others go on", g[1].all.map(\.name) == ["P2"] && g[2].all.map(\.name) == ["P1"] && g[1].all[0].silent(Friends.now) < 1)
    g[1].stop(); g[2].stop(); go(0.3, []); exit(bad == 0 ? 0 : 1)
}
if args.count > 1, args[1] == "router" { // asks the pretend router in Tests/lost/router.py to open a port, and to close it again
    var said: [Door.State] = []; let d = Door(47_475); d.pretend = "127.0.0.1"; d.found = { s in DispatchQueue.main.async { said.append(s) } }; d.start()
    let t = Date(); while said.isEmpty, -t.timeIntervalSinceNow < 15 { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05)) }
    d.stop(); d.wait(3); check("the router answers \(said)", said.count == 1 && said[0] == (args[2] == "behind" ? .behind : args[2] == "refused" ? .refused : .open(Spot("8.8.4.4:47475")!))); exit(bad == 0 ? 0 : 1)
}
if args.count > 1, args[1] == "address" { // neither is announced: only the other's address is known
    me.blind = true; let p = helper(["hand", me.kind, Friends.addresses().first ?? "127.0.0.1"]); me.start(); turn(6, "Ann") { !me.all.isEmpty }; check("joins by address", news == ["joined"])
    var worst = 0.0; turn(15, "Ann") { worst = max(worst, me.all.first?.silent(Friends.now) ?? 99); return false }; check(String(format: "and stays: longest silence %.1f s", worst), news == ["joined"] && worst < 1.5)
    p.terminate(); turn(20, "Ann"); check("gone without a word: lost, not left", news == ["joined", "lost"]); me.stop(); exit(bad == 0 ? 0 : 1)
}
if args.count > 1, args[1] == "clog" { // the other's lines go dead without any error
    let p = helper(["clogged", me.kind]); me.start(); turn(6, "Ann") { !me.all.isEmpty }; check("they meet", news == ["joined"])
    var worst = 0.0; turn(25, "Ann") { worst = max(worst, me.all.first?.silent(Friends.now) ?? 99); return false }; check(String(format: "dead lines are replaced: longest silence %.1f s", worst), news == ["joined"] && worst > 2 && worst < 8 && (me.all.first?.silent(Friends.now) ?? 99) < 1.5)
    p.terminate(); me.stop(); exit(bad == 0 ? 0 : 1)
}
let other = Process(); other.executableURL = URL(fileURLWithPath: args[0]); other.arguments = ["other", me.kind]; try! other.run()
me.start(); turn(5, "Ann") { !me.all.isEmpty }; check("they meet", news == ["joined"])
var worst = 0.0, frozen = 0.0
turn(13, "Ann") { if let f = me.all.first { worst = max(worst, f.silent(Friends.now)); frozen = max(frozen, f.word.stuck ?? 0) }; return false }
check(String(format: "a frozen game goes on answering: longest silence %.1f s, says it is frozen for %.0f s", worst, frozen), news == ["joined"] && worst < 3 && frozen > 5)
turn(9, "Ann") { me.all.first?.word.stuck == nil }; check("and is well again", me.all.first?.word.stuck == nil && news == ["joined"])
kill(other.processIdentifier, SIGSTOP); turn(20, "Ann"); check("a suspended one is lost, but has not left", news == ["joined", "lost"] && me.all.count == 1)
kill(other.processIdentifier, SIGCONT); turn(6, "Ann") { news.last == "back" }; check("and comes back", news == ["joined", "lost", "back"] && me.all.count == 1)
kill(other.processIdentifier, SIGKILL); turn(16, "Ann") { me.all.isEmpty }; check("a killed one has left", news.last == "left" && me.all.isEmpty)
me.stop(); exit(bad == 0 ? 0 : 1)
