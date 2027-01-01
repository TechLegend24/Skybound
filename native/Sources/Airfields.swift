// Finds the runways around the aircraft in the free vector map, for the round map and the runway pointer.
import Foundation
import simd

final class Airfields {
    private let globe: Globe
    private var tiles: [TileKey: [Strip]] = [:], names: [TileKey: [(at: SIMD2<Double>, name: String, coded: Bool)]] = [:], busy: Set<TileKey> = [], retry: [TileKey: Double] = [:]
    private var centre: TileKey?
    private(set) var strips: [Strip] = []
    var settled: Bool { busy.isEmpty && !tiles.isEmpty && centre != nil }
    init(_ globe: Globe) { self.globe = globe }

    /// Loads the map squares around a point, about 45 km each way at middle latitudes, and one more row in the direction of flight.
    func update(lon: Double, lat: Double, heading: Double, rows: Int = 2) {
        guard abs(lat) < 84 else { return }
        let n = 1024.0, m = Earth.mercator(lon: lon, lat: lat), c = TileKey(z: 10, x: Int(m.u * n), y: Int(m.v * n))
        var changed = c != centre
        for dy in -rows...rows { for dx in -rows...rows {
            if max(abs(dx), abs(dy)) == 2, Double(dx) * sin(heading * rad) - Double(dy) * cos(heading * rad) < 1.2 { continue }
            let k = TileKey(z: 10, x: (c.x + dx + 1024) % 1024, y: clamp(c.y + dy, 0, 1023))
            if tiles[k] != nil || busy.contains(k) || (retry[k] ?? 0) > globe.now { continue }
            busy.insert(k)
            globe.vectors.fetch(k) { [weak self] data, ok in
                guard ok else { self?.busy.remove(k); self?.retry[k] = (self?.globe.now ?? 0) + 15; return }
                DispatchQueue.global(qos: .utility).async {
                    let found = Self.read(k, data ?? Data())
                    DispatchQueue.main.async { guard let self else { return }; self.busy.remove(k); self.tiles[k] = found.strips; self.names[k] = found.names; self.centre = nil }
                }
            }
        } }
        if centre == nil { changed = true }
        guard changed else { return }
        centre = c
        for k in tiles.keys where min(abs(k.x - c.x), 1024 - abs(k.x - c.x)) > 3 || abs(k.y - c.y) > 3 { tiles[k] = nil; names[k] = nil }
        let labels = names.values.flatMap { $0 }
        strips = Strip.joined(tiles.values.flatMap { $0 }).filter { $0.length > 450 }.map { s in
            var s = s; let mid = (s.a + s.b) / 2
            if let l = labels.min(by: { Strip.metres($0.at, mid) + ($0.coded ? 0 : 4000) < Strip.metres($1.at, mid) + ($1.coded ? 0 : 4000) }), Strip.metres(l.at, mid) < 5000 { s.airport = l.name }
            return s
        }
    }
    /// Both ends of every runway at the airport closest to a point, the longest runway first, to start a flight from.
    static func ends(_ strips: [Strip], near p: SIMD2<Double>, within most: Double) -> [Runway] {
        let ports = Airport.grouped(strips).map { ($0, Strip.metres($0.at, p)) }
        guard let (port, far) = ports.min(by: { $0.1 < $1.1 }), far < most else { return [] }
        return port.strips.sorted { $0.length > $1.length }.flatMap { s in [false, true].map { b in
            let a = Approach(strip: s, fromB: b); return Runway(name: (port.name.isEmpty ? "Runway " : port.name + " runway ") + a.number, lon: a.at.x, lat: a.at.y, hdg: a.heading, length: s.length)
        } }
    }
    /// Within this many metres of a runway.
    func close(_ p: SIMD2<Double>, _ m: Double) -> Bool {
        strips.contains { s in guard abs(s.a.y - p.y) < 0.08 else { return false }; let q = Approach(strip: s, fromB: false).place(p); return abs(q.right) < m && q.out < m && q.out > -s.length - m }
    }
    func onRunway(_ p: SIMD2<Double>) -> Bool {
        strips.contains { s in guard abs(s.a.y - p.y) < 0.06 else { return false }; let q = Approach(strip: s, fromB: false).place(p); return abs(q.right) < 45 && q.out < 60 && q.out > -s.length - 60 }
    }

    static func read(_ k: TileKey, _ data: Data) -> (strips: [Strip], names: [(at: SIMD2<Double>, name: String, coded: Bool)], outlines: [[SIMD2<Double>]], sides: Set<TileKey>) {
        var outlines: [[SIMD2<Double>]] = [], sides: Set<TileKey> = [] // sides: the squares next door that hold the rest of an airport
        var strips: [Strip] = [], names: [(at: SIMD2<Double>, name: String, coded: Bool)] = []; let n = Double(1 << k.z)
        func place(_ p: SIMD2<Double>) -> SIMD2<Double> { let g = Earth.lonLat(u: (Double(k.x) + p.x / 4096) / n, v: (Double(k.y) + p.y / 4096) / n); return SIMD2(g.lon, g.lat) }
        MapTile.read(data, ["aeroway", "aerodrome_label"]) { f in
            if f.layer == "aeroway" {
                let kind = f.tags["class"]?.text; guard f.kind == 2 && kind == "runway" || f.kind == 3 && kind == "aerodrome" else { return }
                for p in f.paths.joined() { let x = p.x <= 0 ? -1 : p.x >= 4096 ? 1 : 0, y = p.y <= 0 ? -1 : p.y >= 4096 ? 1 : 0; if x != 0 || y != 0 { sides.insert(TileKey(z: k.z, x: (k.x + x + (1 << k.z)) % (1 << k.z), y: clamp(k.y + y, 0, (1 << k.z) - 1))) } }
                if f.kind == 3 { outlines += f.paths.map { $0.map(place) }; return }
                for p in f.paths where p.count > 1 { strips.append(Strip(a: place(p[0]), b: place(p[p.count - 1]), ref: f.tags["ref"]?.text ?? "")) }
            } else if let p = f.paths.first?.first {
                let full = f.tags["name_en"]?.text ?? f.tags["name"]?.text ?? "", low = full.lowercased()
                if full.isEmpty || low.contains("helip") || low.contains("seaplane") { return }
                let coded = f.tags["iata"] != nil || f.tags["icao"] != nil // real airports have a code; offices and clubs on the same map layer do not
                var name = full; for w in [" International Airport", " Regional Airport", " Municipal Airport", " Airport", " Aerodrome", " Airfield"] { name = name.replacingOccurrences(of: w, with: "") }
                if name.count > 22, let code = f.tags["iata"]?.text, !code.isEmpty { name = code }
                name = name.replacingOccurrences(of: "–", with: "-").replacingOccurrences(of: "—", with: "-").replacingOccurrences(of: "’", with: "'")
                names.append((place(p), name.applyingTransform(.toLatin, reverse: false).flatMap { $0.applyingTransform(.stripDiacritics, reverse: false) } ?? name, coded))
            }
        }
        sides.remove(k); return (strips, names, outlines, sides)
    }
}
