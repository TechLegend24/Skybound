// Two players on this Mac find each other over the real network, by each kind of address. Needs Wi-Fi or a cable, so it is not part of test.sh.
import Foundation
import Network

func word(_ name: String) -> Word { var w = Word(); w.name = name; return w }
var bad = 0
func run(_ what: String, _ a: NWProtocolIP.Options.Version?, _ b: NWProtocolIP.Options.Version?, _ good: (Friends, Friends) -> Bool) {
    let x = Friends(), y = Friends(); for f in [x, y] { f.kind = "_skytest\(Int.random(in: 100...999))._udp" }; y.kind = x.kind; x.only = a; y.only = b
    var left = 0; y.news = { if case .left = $0 { left += 1 } }
    x.start(); y.start(); let from = Date(); var met: Double?
    while -from.timeIntervalSinceNow < 7 { x.tell(word("Ann")); y.tell(word("Ben")); RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02)); if met == nil, x.all.count == 1, y.all.count == 1 { met = -from.timeIntervalSinceNow } }
    let ok = met != nil && x.all.first?.name == "Ben" && y.all.first?.name == "Ann" && good(x, y) && x.trouble.isEmpty
    print(ok ? "ok  " : "FAIL", what, "met after", met.map { String(format: "%.1f s", $0) } ?? "never", "lines", x.lines, y.lines, x.trouble)
    x.stop(); let t = Date(); while -t.timeIntervalSinceNow < 1.2 { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02)) }
    let bye = left == 1 && y.all.isEmpty; print(bye ? "ok  " : "FAIL", "   and says goodbye"); y.stop(); if !ok || !bye { bad += 1 }
}
run("by IPv4 only", .v4, .v4) { $0.lines.v4 > 0 && $0.lines.v6 == 0 && $1.lines.v4 > 0 }
run("by IPv6 only", .v6, .v6) { $0.lines.v6 > 0 && $0.lines.v4 == 0 && $1.lines.v6 > 0 }
run("by both", nil, nil) { $0.lines.v4 > 0 && $0.lines.v6 > 0 && $1.lines.v4 > 0 }
run("only one side gets through, by IPv4", .v4, .any) { $0.lines.v4 > 0 && $1.lines.v4 > 0 } // the other is an older version whose own calls get lost
exit(bad == 0 ? 0 : 1)
