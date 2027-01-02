// The airport layout: a plan of the field from above, to choose the runway to start on.
import Foundation
#if canImport(SwiftUI)
import SwiftUI
#else
import Combine // the menus below are Apple-only
#endif
import simd

struct AirportChart {
    var name = "", strips: [Strip] = [], taxi: [[SIMD2<Double>]] = [], aprons: [[SIMD2<Double>]] = [], loading = true
    /// One end of a runway, where a take-off can begin.
    struct End { let strip: Int, fromB: Bool, approach: Approach }
    var ends: [End] {
        strips.indices.sorted { strips[$0].length > strips[$1].length }.flatMap { i in [false, true].map { End(strip: i, fromB: $0, approach: Approach(strip: strips[i], fromB: $0)) } }
    }
    /// The taxiways and aprons in one square of the map.
    static func ground(_ k: TileKey, _ data: Data) -> (taxi: [[SIMD2<Double>]], aprons: [[SIMD2<Double>]]) {
        var taxi: [[SIMD2<Double>]] = [], aprons: [[SIMD2<Double>]] = []; let n = Double(1 << k.z)
        func place(_ p: SIMD2<Double>) -> SIMD2<Double> { let g = Earth.lonLat(u: (Double(k.x) + p.x / 4096) / n, v: (Double(k.y) + p.y / 4096) / n); return SIMD2(g.lon, g.lat) }
        MapTile.read(data, ["aeroway"]) { f in
            switch (f.tags["class"]?.text ?? "", f.kind) {
            case ("taxiway", 2): taxi += f.paths.filter { $0.count > 1 }.map { $0.map(place) }
            case ("apron", 3): aprons += f.paths.filter { $0.count > 2 }.map { $0.map(place) }
            default: break
            }
        }
        return (taxi, aprons)
    }
}

extension Game {
    func openChart() {
        showChart = true; chart = AirportChart(); chartAsked += 1
        let asked = chartAsked, p = place
        let at = startsOn.map { SIMD2($0.lon, $0.lat) } ?? p.runway.map { SIMD2($0.lon, $0.lat) } ?? SIMD2(p.lon, p.lat)
        Task { @MainActor [weak self] in
            guard let globe = self?.globe else { return }
            let scout = Airfields(globe)
            for _ in 0..<100 { scout.update(lon: at.x, lat: at.y, heading: 0, rows: 1); if scout.settled { break }; try? await Task.sleep(nanoseconds: 150_000_000) }
            guard let self, asked == self.chartAsked else { return }
            guard let port = Airport.grouped(scout.strips).min(by: { Strip.metres($0.at, at) < Strip.metres($1.at, at) }), Strip.metres(port.at, at) < 40_000 else { self.chart?.loading = false; return }
            var c = AirportChart(name: port.name, strips: port.strips)
            self.chart = c // the runways at once, then the taxiways when they arrive
            let points = port.strips.flatMap { [$0.a, $0.b] }.map { Earth.mercator(lon: $0.x, lat: $0.y) }
            let pad = 600 / (40_075_016.686 * cos(port.at.y * rad)), n = 16384.0
            let x0 = Int((points.map(\.u).min()! - pad) * n), x1 = Int((points.map(\.u).max()! + pad) * n)
            let y0 = Int((points.map(\.v).min()! - pad) * n), y1 = Int((points.map(\.v).max()! + pad) * n)
            if x1 >= x0, y1 >= y0, (x1 - x0 + 1) * (y1 - y0 + 1) <= 100 {
                let keys = (y0...y1).flatMap { y in (x0...x1).map { TileKey(z: 14, x: ($0 + 16384) % 16384, y: clamp(y, 0, 16383)) } }
                let tiles = await withTaskGroup(of: (TileKey, Data?).self) { group in
                    for k in keys { group.addTask { @MainActor in (k, await withCheckedContinuation { done in globe.vectors.fetch(k) { d, _ in done.resume(returning: d) } }) } }
                    var out: [(TileKey, Data?)] = []; for await t in group { out.append(t) }; return out
                }
                for (k, d) in tiles { if let d { let g = AirportChart.ground(k, d); c.taxi += g.taxi; c.aprons += g.aprons } }
            }
            guard asked == self.chartAsked else { return }
            c.loading = false; self.chart = c
        }
    }
    /// The start that belongs to a runway end: the one in the menu's list if it is the same place.
    func runway(at end: AirportChart.End) -> Runway {
        let a = end.approach, name = chart?.name ?? ""
        let same = starts.map { ($0, Strip.metres(SIMD2($0.lon, $0.lat), a.at)) }.filter { $0.1 < 150 && abs(Airport.off($0.0.hdg, a.heading)) < 20 }.min { $0.1 < $1.1 }
        return same?.0 ?? Runway(name: (name.isEmpty ? "Runway " : name + " runway ") + a.number, lon: a.at.x, lat: a.at.y, hdg: a.heading, length: a.strip.length)
    }
    /// Which end of the chart the flight starts from, if any.
    var chartChoice: Int? {
        guard let s = startsOn, let ends = chart?.ends else { return nil }
        let near = ends.enumerated().map { ($0.offset, Strip.metres(SIMD2(s.lon, s.lat), $0.element.approach.at), abs(Airport.off(s.hdg, $0.element.approach.heading))) }
        return near.filter { $0.1 < 600 && $0.2 < 20 }.min { $0.1 < $1.1 }?.0
    }
    func nextChartEnd(_ by: Int) {
        guard let ends = chart?.ends, !ends.isEmpty else { return }
        let i = chartChoice.map { ($0 + by + ends.count) % ends.count } ?? (by > 0 ? 0 : ends.count - 1)
        start(on: runway(at: ends[i]))
    }
}

#if canImport(SwiftUI)
/// The part of the world the plan shows, in the same projection as the satellite picture behind it.
private struct Frame {
    var u = 0.0, v = 0.0, scale = 1.0, size = CGSize.zero, metre = 0.0 // the middle, points per unit of the map, points per metre
    init(_ strips: [Strip], _ size: CGSize) {
        self.size = size
        let p = strips.flatMap { [$0.a, $0.b] }.map { Earth.mercator(lon: $0.x, lat: $0.y) }
        guard let lat = strips.first?.a.y else { return }
        let lo = (p.map(\.u).min()!, p.map(\.v).min()!), hi = (p.map(\.u).max()!, p.map(\.v).max()!), around = 40_075_016.686 * cos(lat * rad)
        u = (lo.0 + hi.0) / 2; v = (lo.1 + hi.1) / 2
        scale = min(Double(size.width - 130) / max(hi.0 - lo.0, 300 / around), Double(size.height - 130) / max(hi.1 - lo.1, 300 / around))
        metre = scale / around
    }
    func point(_ p: SIMD2<Double>) -> CGPoint { let m = Earth.mercator(lon: p.x, lat: p.y); return CGPoint(x: (m.u - u) * scale + size.width / 2, y: (m.v - v) * scale + size.height / 2) }
    var picture: URL? {
        let world = 40_075_016.686, w = Double(size.width) / scale / 2, h = Double(size.height) / scale / 2, more = min(2, 2048 / Double(max(size.width, size.height)))
        return Source.still((u - w - 0.5) * world, (0.5 - v - h) * world, (u + w - 0.5) * world, (0.5 - v + h) * world, Int(Double(size.width) * more), Int(Double(size.height) * more))
    }
}

struct ChartView: View {
    @ObservedObject var game: Game
    @State private var over: Int?
    private func long(_ m: Double) -> String {
        game.opts.units == "metric" ? "\(Int((m / 10).rounded()) * 10) m" : "\((Int((m * 3.28084 / 100).rounded()) * 100).formatted(.number.locale(Locale(identifier: "en_US")))) ft"
    }
    var body: some View {
        let chart = game.chart ?? AirportChart(), ends = chart.ends, chosen = game.chartChoice
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                Text(chart.name.isEmpty ? "Airport layout" : chart.name).font(.system(size: 26, weight: .bold)).lineLimit(1)
                if chart.loading { Text("Loading the layout").font(.system(size: 14)).foregroundStyle(Color.dim) }
                Spacer()
                Button("Done") { game.showChart = false }.buttonStyle(Push()).keyboardShortcut(.cancelAction)
                Button("Fly") { game.startFlight() }.buttonStyle(Push(primary: true)).keyboardShortcut(.defaultAction)
            }
            if chart.strips.isEmpty {
                Text(chart.loading ? "" : "There is no runway on the map near here, so you start in the air.").font(.system(size: 15)).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack(alignment: .top, spacing: 16) {
                    GeometryReader { g in plan(chart, ends, chosen, Frame(chart.strips, g.size)) }.background(Color(0x17283a)).clipShape(RoundedRectangle(cornerRadius: 10))
                    list(chart, ends, chosen).frame(width: 250)
                }
            }
            Text("Click a runway number to start there. The arrow shows the way you take off. North is up." + (game.padConnected ? " Controller: D-pad chooses, A flies, B closes." : "")).font(.system(size: 13)).foregroundStyle(Color.dim)
        }.padding(24).frame(maxWidth: 1180, maxHeight: 760).background(Color.ink.opacity(0.97), in: RoundedRectangle(cornerRadius: 14)).padding(30)
            .frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.ink.opacity(0.6))
    }

    private func plan(_ chart: AirportChart, _ ends: [AirportChart.End], _ chosen: Int?, _ f: Frame) -> some View {
        // Numbers sit just off each end, moved further out where they would cover one another.
        var spots: [CGPoint] = []
        for e in ends {
            let a = f.point(e.approach.at), b = f.point(e.fromB ? e.approach.strip.a : e.approach.strip.b)
            let d = max(1, hypot(b.x - a.x, b.y - a.y)), dx = (a.x - b.x) / d, dy = (a.y - b.y) / d
            var out: CGFloat = 20, p = CGPoint(x: a.x + dx * out, y: a.y + dy * out)
            while out < 120, spots.contains(where: { abs($0.x - p.x) < 38 && abs($0.y - p.y) < 24 }) { out += 22; p = CGPoint(x: a.x + dx * out, y: a.y + dy * out) }
            spots.append(p)
        }
        let bar = [100.0, 200, 500, 1000, 2000].last { $0 * f.metre < 140 } ?? 100
        return ZStack {
            AsyncImage(url: f.picture) { $0.resizable() } placeholder: { Color.clear }.frame(width: f.size.width, height: f.size.height).opacity(0.62)
            Canvas { c, _ in
                for ring in chart.aprons { var p = Path(); p.addLines(ring.map(f.point)); p.closeSubpath(); c.fill(p, with: .color(Color.paper.opacity(0.22))) }
                for line in chart.taxi { var p = Path(); p.addLines(line.map(f.point)); c.stroke(p, with: .color(Color(0xffc857, 0.85)), style: StrokeStyle(lineWidth: max(1.5, 16 * f.metre), lineCap: .round, lineJoin: .round)) }
                let wide = max(6, 45 * f.metre)
                for (i, s) in chart.strips.enumerated() {
                    var p = Path(); p.addLines([f.point(s.a), f.point(s.b)])
                    let lit = chosen.map { ends[$0].strip == i } ?? false || over.map { ends.indices.contains($0) && ends[$0].strip == i } ?? false
                    c.stroke(p, with: .color(lit ? .brand : Color.paper.opacity(0.55)), lineWidth: wide + 3)
                    c.stroke(p, with: .color(Color(0x1c2126)), lineWidth: wide)
                    c.stroke(p, with: .color(Color.paper.opacity(0.9)), style: StrokeStyle(lineWidth: 1, dash: [7, 6]))
                }
                if let chosen, ends.indices.contains(chosen) { // an arrow down the runway from where you stand
                    let e = ends[chosen], a = f.point(e.approach.at), b = f.point(e.fromB ? e.approach.strip.a : e.approach.strip.b)
                    let d = max(1, hypot(b.x - a.x, b.y - a.y)), x = (b.x - a.x) / d, y = (b.y - a.y) / d, long = min(90, d * 0.6)
                    let tip = CGPoint(x: a.x + x * long, y: a.y + y * long)
                    var p = Path(); p.addLines([a, tip]); c.stroke(p, with: .color(.brand), lineWidth: 4)
                    var h = Path(); h.addLines([tip, CGPoint(x: tip.x - x * 14 - y * 8, y: tip.y - y * 14 + x * 8), CGPoint(x: tip.x - x * 14 + y * 8, y: tip.y - y * 14 - x * 8)]); h.closeSubpath(); c.fill(h, with: .color(.brand))
                    c.fill(Path(ellipseIn: CGRect(x: a.x - 6, y: a.y - 6, width: 12, height: 12)), with: .color(.brand))
                }
                var scale = Path(); scale.addLines([CGPoint(x: 16, y: f.size.height - 16), CGPoint(x: 16 + bar * f.metre, y: f.size.height - 16)]); c.stroke(scale, with: .color(.paper), lineWidth: 2)
            }.frame(width: f.size.width, height: f.size.height)
            Text(game.opts.units == "metric" ? (bar < 1000 ? "\(Int(bar)) m" : "\(Int(bar / 1000)) km") : "\((Int((bar * 3.28084 / 100).rounded()) * 100)) ft")
                .font(.system(size: 12, weight: .semibold)).shadow(color: .black, radius: 2).position(x: 16 + bar * f.metre / 2, y: f.size.height - 28)
            ForEach(Array(ends.enumerated()), id: \.offset) { i, e in
                Button { game.start(on: game.runway(at: e)) } label: {
                    Text(e.approach.number).font(.system(size: 13, weight: .bold)).foregroundStyle(i == chosen ? Color(0x1a0b03) : .paper).padding(.horizontal, 7).padding(.vertical, 3)
                        .background(i == chosen ? Color.brand : Color.ink.opacity(i == over ? 1 : 0.85), in: RoundedRectangle(cornerRadius: 6))
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.paper.opacity(i == over ? 0.9 : 0.35)))
                }.buttonStyle(.plain).onHover { over = $0 ? i : nil }.position(spots[i])
            }
        }.frame(width: f.size.width, height: f.size.height).clipped()
    }

    private func list(_ chart: AirportChart, _ ends: [AirportChart.End], _ chosen: Int?) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                row("In the air", "No runway", on: game.startsOn == nil) { game.start(on: nil) }
                ForEach(Array(ends.enumerated()), id: \.offset) { i, e in
                    row("Runway " + e.approach.number, long(e.approach.strip.length) + String(format: ", heading %03.0f°", e.approach.heading) + (e.approach.strip.length < Planner.need(game.pick.aircraft) ? "\nShort for this aircraft" : ""), on: i == chosen) { game.start(on: game.runway(at: e)) }
                        .onHover { over = $0 ? i : nil }
                }
            }
        }
    }
    private func row(_ title: String, _ about: String, on: Bool, _ tap: @escaping () -> Void) -> some View {
        Button(action: tap) {
            VStack(alignment: .leading, spacing: 2) { Text(title).font(.system(size: 15, weight: .semibold)); Text(about).font(.system(size: 12)).foregroundStyle(on ? Color(0x3a1a08) : .dim) }
                .foregroundStyle(on ? Color(0x1a0b03) : .paper).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12).padding(.vertical, 8)
                .background(on ? Color.brand : Color.paper.opacity(0.08), in: RoundedRectangle(cornerRadius: 8)).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}
#endif
