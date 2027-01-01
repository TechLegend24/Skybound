// Areas saved on this Mac, to fly there without internet.
// Only maps that may be kept are saved: aerial photos of the U.S. Geological Survey inside the USA and the cloudless Sentinel-2
// map elsewhere. The pictures saved are the open ones: Sentinel-2, and the Geological Survey's in the USA. OpenFreeMap allows areas of up to 3,000 squares and
// 50 MB each, fetched at most four at a time.
import Combine
import Foundation
import Network

final class Offline: ObservableObject, @unchecked Sendable {
    static let shared = Offline()
    enum Kind: String { case picture = "p", height = "h", map = "v" }
    struct Area: Codable, Identifiable, Equatable {
        var id: String, name: String, lon: Double, lat: Double, km: Double, saved = Date(), bytes = 0, left = 0, fewer = false // left: squares still to come. fewer: buildings stop short of the edge
    }
    struct Job: Equatable { var id: String, name: String, done = 0, total = 0, bytes = 0 }
    /// How far around the middle an area reaches, in kilometres.
    static let sizes: [(km: Double, name: String)] = [(10, "Small"), (22, "Medium"), (40, "Large")]
    static let mostMaps = 3000, mostMapBytes = 48_000_000
    static let credit = "Saved pictures: U.S. Geological Survey, EOxCloudless (cloudless.eox.at) by EOX, contains modified Copernicus Sentinel data 2025"

    @Published private(set) var areas: [Area] = []
    @Published private(set) var job: Job?
    @Published private(set) var note = ""
    let folder: URL
    private var task: Task<Void, Never>?
    private let lock = NSLock(), watch = NWPathMonitor()
    private var folders: [URL] = [], noPath = false, failures = 0, lost = false // behind the lock
    var probing = true // asks now and then whether the internet is back

    init(_ folder: URL? = nil) {
        self.folder = folder ?? ProcessInfo.processInfo.environment["SKYBOUND_OFFLINE"].map { URL(fileURLWithPath: $0) } ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Skybound/Offline areas")
        reload()
        watch.pathUpdateHandler = { [weak self] p in guard let self else { return }; lock.lock(); noPath = p.status != .satisfied; failures = 0; lock.unlock() }
        watch.start(queue: .global(qos: .utility))
    }

    // MARK: flying

    /// There is no internet at the moment, so saved squares come first.
    var away: Bool { lock.lock(); defer { lock.unlock() }; return noPath || lost }
    /// How a download went. Several in a row without any answer count as no internet, until a small request gets through again.
    func heard(_ answered: Bool) {
        lock.lock(); failures = answered ? 0 : failures + 1; let gone = failures >= 5 && !lost; if gone { lost = true }; lock.unlock()
        if gone, probing { probe() }
    }
    private func probe() {
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 6) { [weak self] in
            guard let self else { return }
            var r = URLRequest(url: URL(string: "https://s3.amazonaws.com/elevation-tiles-prod/terrarium/0/0/0.png")!); r.cachePolicy = .reloadIgnoringLocalCacheData; r.timeoutInterval = 8
            URLSession.shared.dataTask(with: r) { [weak self] _, a, _ in guard let self else { return }; if a != nil { back() } else { probe() } }.resume()
        }
    }
    func back() { lock.lock(); lost = false; failures = 0; lock.unlock() }
    var any: Bool { lock.lock(); defer { lock.unlock() }; return !folders.isEmpty }
    /// A saved square, from any thread. An empty one was saved as "nothing here".
    func read(_ kind: Kind, _ k: TileKey) -> Data? {
        lock.lock(); let all = folders; lock.unlock()
        for f in all { if let d = try? Data(contentsOf: f.appendingPathComponent(Self.file(kind, k))) { return kind == .map && !d.isEmpty ? try? (d as NSData).decompressed(using: .zlib) as Data : d } }
        return nil
    }
    /// True where a coarser saved picture covers this square, and nothing sharper was saved.
    func covers(_ k: TileKey) -> Bool {
        lock.lock(); let all = folders; lock.unlock()
        guard k.z > 9, !all.isEmpty else { return false }
        for z in stride(from: k.z - 1, through: 9, by: -1) { let n = Self.file(.picture, k.ancestor(z)); if all.contains(where: { FileManager.default.fileExists(atPath: $0.appendingPathComponent(n).path) }) { return true } }
        return false
    }
    static func file(_ kind: Kind, _ k: TileKey) -> String { "\(kind.rawValue)-\(k.z)-\(k.x)-\(k.y)" }

    // MARK: what to save

    /// Every square of one level within so many metres of a point, the closest first.
    static func disc(_ z: Int, lon: Double, lat: Double, _ reach: Double) -> [TileKey] {
        let n = 1 << z, m = Earth.mercator(lon: lon, lat: lat), x = m.u * Double(n), y = m.v * Double(n), r = reach / (40_075_017 / Double(n) * cos(lat * rad))
        if r * 2 + 1 >= Double(n) { return (0..<n).flatMap { b in (0..<n).map { TileKey(z: z, x: $0, y: b) } } }
        var out: [(TileKey, Double)] = []
        for b in max(0, Int((y - r).rounded(.down)))...min(n - 1, max(0, Int((y + r).rounded(.down)))) { for a in Int((x - r).rounded(.down))...Int((x + r).rounded(.down)) {
            let dx = max(Double(a) - x, 0, x - Double(a + 1)), dy = max(Double(b) - y, 0, y - Double(b + 1))
            if hypot(dx, dy) <= r { out.append((TileKey(z: z, x: ((a % n) + n) % n, y: b), hypot(Double(a) + 0.5 - x, Double(b) + 0.5 - y))) }
        } }
        return out.sorted { $0.1 < $1.1 }.map(\.0)
    }
    struct Plan { var pictures: [TileKey] = [], heights: [TileKey] = [], maps: [TileKey] = [], fewer = false; var count: Int { pictures.count + heights.count + maps.count } }
    static func plan(lon: Double, lat: Double, km: Double) -> Plan {
        var p = Plan(); let r = km * 1000, tile = { (z: Int) in 40_075_017 / Double(1 << z) * cos(lat * rad) }
        for z in 0...13 { p.pictures += disc(z, lon: lon, lat: lat, z < 4 ? 1e9 : r + 4 * tile(z)) } // the horizon needs coarse squares from much further out
        p.pictures += disc(14, lon: lon, lat: lat, r)
        if usgs(lon, lat) { p.pictures += disc(15, lon: lon, lat: lat, min(r, 18_000)) + disc(16, lon: lon, lat: lat, min(r, 10_000)) }
        var seen = Set<TileKey>()
        for z in 0...13 { p.heights += disc(z, lon: lon, lat: lat, r + 2 * tile(z)).map(\.sound).filter { seen.insert($0).inserted } }
        p.heights += disc(14, lon: lon, lat: lat, r).map(\.sound).filter { seen.insert($0).inserted }
        let wide = (3...11).flatMap { disc($0, lon: lon, lat: lat, r + 2 * tile($0)) }; var near = r
        func fine() -> [TileKey] { disc(12, lon: lon, lat: lat, near + 2 * tile(12)) + disc(13, lon: lon, lat: lat, near + 2 * tile(13)) + disc(14, lon: lon, lat: lat, near) }
        p.maps = wide + fine(); while p.maps.count > mostMaps, near > 1000 { near *= 0.94; p.fewer = true; p.maps = wide + fine() } // far north the squares are small, so the buildings stop sooner
        return p
    }
    static func usgs(_ lon: Double, _ lat: Double) -> Bool { Source.named("usgs").layers.contains { l in l.url.contains("nationalmap") && (l.box.map { lon > $0.w && lon < $0.e && lat > $0.s && lat < $0.n } ?? false) } }
    /// About how much it takes on disk, in megabytes.
    static func megabytes(_ p: Plan) -> Double { (Double(p.pictures.count) * (p.pictures.last?.z ?? 0 > 14 ? 32 : 14) + Double(p.heights.count) * 65 + min(Double(p.maps.count) * 14, 48_000)) / 1000 }

    // MARK: saving

    func save(name: String, lon: Double, lat: Double, km: Double, _ vectors: VectorTiles) {
        guard job == nil else { return }
        let id = String(format: "%.3f_%.3f_%.0f", lat, lon, km), at = folder.appendingPathComponent(id), plan = Self.plan(lon: lon, lat: lat, km: km)
        var area = Area(id: id, name: name, lon: lon, lat: lat, km: km); area.left = plan.count; area.fewer = plan.fewer
        let room = (try? folder.deletingLastPathComponent().deletingLastPathComponent().resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage ?? .max
        guard Double(room) > Self.megabytes(plan) * 2e6 + 1e9 else { note = "There is not enough free space on this Mac."; return }
        do { try FileManager.default.createDirectory(at: at, withIntermediateDirectories: true); try Self.keep(area, at) } catch { note = "Could not write to the disk."; return }
        note = ""; job = Job(id: id, name: name, total: plan.count); reload()
        let start = area
        task = Task.detached(priority: .utility) { [self] in
            let t = Tally(), c = URLSessionConfiguration.ephemeral; c.timeoutIntervalForRequest = 20; c.httpMaximumConnectionsPerHost = 4; c.httpAdditionalHeaders = ["User-Agent": "Skybound/2.0"]
            let net = URLSession(configuration: c); defer { net.finishTasksAndInvalidate() }
            let tell = Task { while !Task.isCancelled { try? await Task.sleep(nanoseconds: 300_000_000); let n = t.now; await MainActor.run { if self.job?.id == id { self.job!.done = n.done; self.job!.bytes = n.bytes } } } }
            async let a: Void = Self.fetch(plan.maps, 4, t) { k in // OpenFreeMap: four at once, no more
                if t.now.maps >= Self.mostMapBytes { t.short(); return true }
                let f = at.appendingPathComponent(Self.file(.map, k)); if let n = Self.size(f) { t.add(n, map: true); return true }
                guard let u = await vectors.address(k), let (d, code) = await Self.get(net, u) else { return false }
                guard code == 200 || code == 204 || code == 404 else { return false }
                let z = code == 200 && !d.isEmpty ? (try? (d as NSData).compressed(using: .zlib) as Data) ?? Data() : Data()
                guard (try? z.write(to: f, options: .atomic)) != nil else { return false }; t.add(z.count, map: true); return true
            }
            async let b: Void = Self.fetch(plan.heights, 6, t) { k in
                let f = at.appendingPathComponent(Self.file(.height, k)); if let n = Self.size(f) { t.add(n); return true }
                guard let (d, code) = await Self.get(net, URL(string: "https://s3.amazonaws.com/elevation-tiles-prod/terrarium/\(k.z)/\(k.x)/\(k.y).png")!), code == 200, (try? d.write(to: f, options: .atomic)) != nil else { return false }
                t.add(d.count); return true
            }
            async let e: Void = Self.fetch(plan.pictures, 4, t) { k in
                let f = at.appendingPathComponent(Self.file(.picture, k)); if let n = Self.size(f) { t.add(n); return true }
                let clear = "https://tiles.maps.eox.at/wmts/1.0.0/s2cloudless-2025_3857/default/g/\(k.z)/\(k.y)/\(k.x).jpg", own = "https://basemap.nationalmap.gov/arcgis/rest/services/USGSImageryOnly/MapServer/tile/\(k.z)/\(k.y)/\(k.x)"
                let c = k.centre; var urls: [String] = []; if k.z >= 8, Self.usgs(c.lon, c.lat) { urls.append(own) }; if k.z <= 14 { urls.append(clear) }
                var sure = true
                for u in urls {
                    guard let (d, code) = await Self.get(net, URL(string: u)!), code < 500, code != 429 else { sure = false; continue }
                    if code == 200, Globe.usable(d, rejectBlank: u == own) { guard (try? d.write(to: f, options: .atomic)) != nil else { return false }; t.add(d.count); return true }
                }
                return sure // nobody has it, so the coarser one serves
            }
            _ = await (a, b, e); tell.cancel()
            let n = t.now, stopped = Task.isCancelled; var area = start; area.saved = Date(); area.bytes = n.bytes; area.left = plan.count - n.done; area.fewer = area.fewer || n.short
            let done = area; try? Self.keep(done, at)
            await MainActor.run {
                self.job = nil; self.reload()
                self.note = done.left == 0 ? "\(name) is saved. It works without internet now." : stopped ? "Stopped. Press Continue to save the rest." : "\(done.left.formatted()) squares did not arrive. Press Continue to try them again."
            }
        }
    }
    func stop() { task?.cancel() }
    func delete(_ a: Area) {
        guard job?.id != a.id, !a.id.isEmpty, !a.id.contains("/"), a.id != ".." else { return }
        try? FileManager.default.removeItem(at: folder.appendingPathComponent(a.id)); note = ""; reload()
    }
    func reload() {
        let all = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []).compactMap { f in (try? Data(contentsOf: f.appendingPathComponent("area.json"))).flatMap { try? JSONDecoder().decode(Area.self, from: $0) }.flatMap { $0.id == f.lastPathComponent ? ($0, f) : nil } }.sorted { $0.0.saved > $1.0.saved }
        lock.lock(); folders = all.map(\.1); lock.unlock(); areas = all.map(\.0)
    }
    private static func keep(_ a: Area, _ at: URL) throws { try JSONEncoder().encode(a).write(to: at.appendingPathComponent("area.json"), options: .atomic) }
    private static func size(_ f: URL) -> Int? { (try? FileManager.default.attributesOfItem(atPath: f.path))?[.size] as? Int }
    private static func get(_ net: URLSession, _ u: URL) async -> (Data, Int)? { guard let (d, r) = try? await net.data(from: u), let h = r as? HTTPURLResponse else { return nil }; return (d, h.statusCode) }

    /// Works through a list, so many at once, asking up to three times for each. Gives up when nothing arrives any more.
    private static func fetch(_ keys: [TileKey], _ most: Int, _ t: Tally, _ one: @escaping @Sendable (TileKey) async -> Bool) async {
        let list = Line(keys)
        await withTaskGroup(of: Void.self) { g in for _ in 0..<most { g.addTask {
            while !Task.isCancelled, !list.lost, let k = list.next() {
                var ok = false
                for i in 0..<3 where !ok && !Task.isCancelled { if i > 0 { try? await Task.sleep(nanoseconds: UInt64(i) * 1_500_000_000) }; if Task.isCancelled { break }; ok = await one(k) }
                if ok { t.finish() }; list.result(ok)
            }
        } } }
    }
    private final class Line: @unchecked Sendable {
        private let lock = NSLock(), keys: [TileKey]; private var i = 0, bad = 0
        init(_ k: [TileKey]) { keys = k }
        func next() -> TileKey? { lock.lock(); defer { lock.unlock() }; guard i < keys.count else { return nil }; i += 1; return keys[i - 1] }
        func result(_ ok: Bool) { lock.lock(); bad = ok ? 0 : bad + 1; lock.unlock() }
        var lost: Bool { lock.lock(); defer { lock.unlock() }; return bad >= 12 }
    }
    private final class Tally: @unchecked Sendable {
        private let lock = NSLock(); private var n = (done: 0, bytes: 0, maps: 0, short: false)
        var now: (done: Int, bytes: Int, maps: Int, short: Bool) { lock.lock(); defer { lock.unlock() }; return n }
        func add(_ b: Int, map: Bool = false) { lock.lock(); n.bytes += b; if map { n.maps += b }; lock.unlock() }
        func finish() { lock.lock(); n.done += 1; lock.unlock() }
        func short() { lock.lock(); n.short = true; lock.unlock() }
    }
}
