// Streams satellite pictures and elevation, and picks which tiles to draw.
// Tiles are Web Mercator squares. Everything here runs on the main thread except
// downloading, decoding and mesh building.
import CoreGraphics
import Foundation
import ImageIO
import Metal
import simd

struct TileKey: Hashable {
    var z: Int, x: Int, y: Int
    var parent: TileKey { TileKey(z: z - 1, x: x >> 1, y: y >> 1) }
    /// How far across it is, in metres on the ground.
    var metres: Double { 40_075_017 / Double(1 << z) * cos(centre.lat * rad) }
    func child(_ i: Int) -> TileKey { TileKey(z: z + 1, x: x * 2 + (i & 1), y: y * 2 + (i >> 1)) }
    func ancestor(_ level: Int) -> TileKey { TileKey(z: level, x: x >> (z - level), y: y >> (z - level)) }
    /// Elevation comes from three levels up, so one elevation tile serves 64 picture tiles.
    /// Greenland's finer heights have holes filled with rough guesses, up to 500 m away from the real peaks beside them. Only the coarse ones are whole.
    var sound: TileKey {
        guard z > 10 else { return self }
        let c = ancestor(10).centre, west: Double = c.lat < 75.5 ? -58 : c.lat < 78.8 ? -73 : c.lat < 80.5 ? -67 : -62
        return c.lat > 59 && c.lat < 84.5 && c.lon > west && c.lon < -10 && !(c.lat < 67.5 && c.lon > -27) ? ancestor(10) : self
    }
    var heightKey: TileKey { ancestor(clamp(z - 3, 0, 15)) }
    var centre: (lon: Double, lat: Double) { let n = Double(1 << z); return Earth.lonLat(u: (Double(x) + 0.5) / n, v: (Double(y) + 0.5) / n) }
}

final class HeightTile {
    let key: TileKey; private(set) var h: [Float]
    var used = 0
    init(key: TileKey, h: [Float]) { self.key = key; self.h = h }
    /// Before anything uses the heights: level water, and trim the ground under landmarks that have their own steps.
    func correct(_ m: GroundMask?, _ levels: Globe.Levels) {
        let n = Double(1 << key.z)
        let kinds = m?.kinds(key)
        if let kinds { flattenWater(&h, kinds); flattenDryLakes(&h, kinds, level: levels.dry) }
        guard key.z >= 11 else { return }
        levels.town?.level(&h, key, kinds)
        let origin = SIMD2(Double(key.x), Double(key.y)) / n
        if !levels.airports.isEmpty { let water = m?.kinds(key); for a in levels.airports { a.level(&h, origin: origin, scale: n * 256, water: water) } }
        for r in levels.runways { r.level(&h, origin: origin, scale: n * 256, size: 156543.03 / n * cos(key.centre.lat * rad)) }
        for l in Landmarks.all where l.floor < 1000 {
            let c = Earth.mercator(lon: l.lon, lat: l.lat), x = (c.u * n - Double(key.x)) * 256, y = (c.v * n - Double(key.y)) * 256, r = Double(l.clear) * 1.5 / (156543 / n * cos(l.lat * rad))
            guard x > -r, y > -r, x < 256 + r, y < 256 + r else { continue }
            for j in max(0, Int(y - r))...max(0, min(255, Int(y + r))) { for i in max(0, Int(x - r))...max(0, min(255, Int(x + r))) where hypot(Double(i) - x, Double(j) - y) < r { h[j * 256 + i] = min(h[j * 256 + i], l.floor) } }
        }
    }
    /// Height at a Web Mercator position; clamps to this tile's edge.
    func sample(_ u: Double, _ v: Double) -> Double {
        let n = Double(1 << key.z)
        let px = clamp((u * n - Double(key.x)) * 256 - 0.5, 0, 254.999), py = clamp((v * n - Double(key.y)) * 256 - 0.5, 0, 254.999)
        let x = Int(px), y = Int(py), fx = px - Double(x), fy = py - Double(y), i = y * 256 + x
        let a = Double(h[i]) * (1 - fx) + Double(h[i + 1]) * fx, b = Double(h[i + 256]) * (1 - fx) + Double(h[i + 257]) * fx
        return a * (1 - fy) + b * fy
    }
}

final class Node {
    let key: TileKey
    var texture: MTLTexture?, mesh: MTLBuffer?
    var centre: D3, radius: Double
    var used = 0, shownAt = 0.0, grain: Float = 0, guessed = 0 // guessed: the frame in which its height was last worked out, until it has loaded
    var busy = false, failedUntil = 0.0, gone = false
    var parentTexture: MTLTexture?, parentUV = F4(0, 0, 1, 1)
    var mask: GroundMask?, maskUV = F4(0, 0, 1, 0) // w = 1 when there is a mask
    var ready: Bool { mesh != nil }
    init(key: TileKey, centre: D3, radius: Double) { self.key = key; self.centre = centre; self.radius = radius }
}

struct Source {
    let id: String, name: String, credit: String
    var layers: [Layer] = []
    struct Layer { let url: String, max: Int; var box: (w: Double, s: Double, e: Double, n: Double)?; var needsKey = false, min = 8; var credit = "", patchy = false, fresh = false } // patchy: blank outside its country, so even partly blank pictures are passed over. fresh: the service asks that copies not be kept past their date // min: the regional servers are slow, so Sentinel-2 covers the distance

    static func tiled(_ u: String) -> String { u + "/tile/{z}/{y}/{x}" }
    static let eoxCredit = "EOxCloudless https://cloudless.eox.at by EOX IT Services GmbH (contains modified Copernicus Sentinel data 2025), CC BY-NC-SA 4.0"
    /// The cloudless Sentinel-2 map covers the world, about 10 m to a point. Nothing finer exists, so closer views stretch it.
    static let sentinel = Layer(url: "https://tiles.maps.eox.at/wmts/1.0.0/s2cloudless-2025_3857/default/g/{z}/{y}/{x}.jpg", max: 14, min: 0)
    static let year = Calendar(identifier: .gregorian).component(.year, from: Date()) // several licences ask when the pictures were fetched
    /// National aerial photographs whose terms allow them to be shown with credit and no account. Smallest countries first, as the boxes overlap.
    static let national: [Layer] = [
        Layer(url: "https://wmts1.geoportail.lu/opendata/wmts/ortho_latest/GLOBAL_WEBMERCATOR_4_V3/{z}/{x}/{y}.jpeg", max: 19, box: (5.73, 49.44, 6.54, 50.19), min: 12, credit: "Luxembourg: ACT, geoportail.lu (open data)", patchy: true),
        Layer(url: "https://ipi.eprostor.gov.si/wms-si-gurs-dts/wms?SERVICE=WMS&VERSION=1.1.1&REQUEST=GetMap&STYLES=&SRS=EPSG:3857&WIDTH=256&HEIGHT=256&FORMAT=image/jpeg&BBOX={bbox}&LAYERS=SI.GURS.ZPDZ:DOF025_3857", max: 19, box: (13.37, 45.42, 16.61, 46.88), min: 12, credit: "Ortofoto: Geodetska uprava Republike Slovenije (CC BY 4.0)", patchy: true),
        Layer(url: "https://wmts.geo.admin.ch/1.0.0/ch.swisstopo.swissimage/default/current/3857/{z}/{x}/{y}.jpeg", max: 19, box: (5.9, 45.8, 10.5, 47.85), min: 12, credit: "© swisstopo", patchy: true, fresh: true),
        Layer(url: "https://ags.cuzk.gov.cz/arcgis1/rest/services/ORTOFOTO_WM/MapServer/tile/{z}/{y}/{x}", max: 19, box: (12.09, 48.55, 18.87, 51.06), min: 12, credit: "© ČÚZK (CC BY 4.0)", patchy: true),
        Layer(url: "https://tiles.maaamet.ee/tm/wmts/1.0.0/foto/default/GMC/{z}/{y}/{x}.jpg", max: 19, box: (21.7, 57.5, 28.22, 59.85), min: 12, credit: "Orthophoto \(Source.year): Republic of Estonia Land and Spatial Development Board", patchy: true),
        Layer(url: "https://maps.wien.gv.at/basemap/bmaporthofoto30cm/normal/google3857/{z}/{y}/{x}.jpeg", max: 19, box: (9.5, 46.35, 17.2, 49.05), min: 12, credit: "Data source: basemap.at (CC BY 4.0)", patchy: true),
        Layer(url: "https://geoservices.bayern.de/od/wms/dop/v1/dop20?SERVICE=WMS&VERSION=1.1.1&REQUEST=GetMap&STYLES=&SRS=EPSG:3857&WIDTH=256&HEIGHT=256&FORMAT=image/jpeg&BBOX={bbox}&LAYERS=by_dop20c", max: 19, box: (8.97, 47.27, 13.84, 50.57), min: 12, credit: "Bayerische Vermessungsverwaltung – www.geodaten.bayern.de (CC BY 4.0)", patchy: true),
        Layer(url: "https://opendata.lgln.niedersachsen.de/doorman/noauth/dop_wms?SERVICE=WMS&VERSION=1.1.1&REQUEST=GetMap&STYLES=&SRS=EPSG:3857&WIDTH=256&HEIGHT=256&FORMAT=image/jpeg&BBOX={bbox}&LAYERS=ni_dop20", max: 19, box: (6.65, 51.29, 11.6, 53.9), min: 12, credit: "LGLN (\(Source.year)) CC BY 4.0", patchy: true),
        Layer(url: "https://isk.geobasis-bb.de/mapproxy/dop20c/service/wms?SERVICE=WMS&VERSION=1.1.1&REQUEST=GetMap&STYLES=&SRS=EPSG:3857&WIDTH=256&HEIGHT=256&FORMAT=image/jpeg&BBOX={bbox}&LAYERS=bebb_dop20c", max: 19, box: (11.26, 51.36, 14.77, 53.56), min: 12, credit: "© GeoBasis-DE/LGB, © Geoportal Berlin, dl-de/by-2-0 (modified)", patchy: true),
        Layer(url: "https://www.geoproxy.geoportal-th.de/geoproxy/services/DOP20?SERVICE=WMS&VERSION=1.1.1&REQUEST=GetMap&STYLES=&SRS=EPSG:3857&WIDTH=256&HEIGHT=256&FORMAT=image/jpeg&BBOX={bbox}&LAYERS=th_dop", max: 19, box: (9.87, 50.2, 12.66, 51.65), min: 12, credit: "© GDI-Th (CC BY 4.0)", patchy: true),
        Layer(url: "https://www.gds-srv.hessen.de/cgi-bin/lika-services/ogc-free-images.ows?SERVICE=WMS&VERSION=1.1.1&REQUEST=GetMap&STYLES=&SRS=EPSG:3857&WIDTH=256&HEIGHT=256&FORMAT=image/jpeg&BBOX={bbox}&LAYERS=he_dop20_rgb", max: 19, box: (7.77, 49.39, 10.24, 51.66), min: 12, credit: "Hessen: HVBG open geodata", patchy: true),
        Layer(url: "https://geo4.service24.rlp.de/wms/rp_dop20.fcgi?SERVICE=WMS&VERSION=1.1.1&REQUEST=GetMap&STYLES=&SRS=EPSG:3857&WIDTH=256&HEIGHT=256&FORMAT=image/jpeg&BBOX={bbox}&LAYERS=rp_dop20", max: 19, box: (6.11, 48.96, 8.51, 50.95), min: 12, credit: "© GeoBasis-DE / LVermGeoRP (\(Source.year)), dl-de/by-2-0 (modified)", patchy: true),
        Layer(url: "https://owsproxy.lgl-bw.de/owsproxy/ows/WMS_LGL-BW_ATKIS_DOP_20_C?SERVICE=WMS&VERSION=1.1.1&REQUEST=GetMap&STYLES=&SRS=EPSG:3857&WIDTH=256&HEIGHT=256&FORMAT=image/jpeg&BBOX={bbox}&LAYERS=IMAGES_DOP_20_RGB", max: 19, box: (7.5, 47.53, 10.5, 49.8), min: 12, credit: "LGL-BW (\(Source.year)) dl-de/by-2-0 (modified)", patchy: true),
        Layer(url: "https://service.pdok.nl/hwh/luchtfotorgb/wmts/v1_0/Actueel_ortho25/EPSG:3857/{z}/{x}/{y}.jpeg", max: 19, box: (3.3, 50.75, 7.25, 53.6), min: 12, credit: "PDOK / Beeldmateriaal Nederland (CC BY 4.0)", patchy: true),
        Layer(url: "https://data.geopf.fr/wmts?SERVICE=WMTS&REQUEST=GetTile&VERSION=1.0.0&LAYER=ORTHOIMAGERY.ORTHOPHOTOS&STYLE=normal&FORMAT=image/jpeg&TILEMATRIXSET=PM&TILEMATRIX={z}&TILEROW={y}&TILECOL={x}", max: 19, box: (-5.2, 41.3, 9.6, 51.15), min: 12, credit: "IGN-F, France (Licence Ouverte 2.0)", patchy: true),
        Layer(url: "https://www.ign.es/wmts/pnoa-ma?service=WMTS&request=GetTile&version=1.0.0&layer=OI.OrthoimageCoverage&style=default&format=image/jpeg&tilematrixset=GoogleMapsCompatible&tilematrix={z}&tilerow={y}&tilecol={x}", max: 19, box: (-9.4, 35.9, 4.4, 43.85), min: 12, credit: "PNOA, CC BY 4.0 scne.es", patchy: true),
        Layer(url: "https://cyberjapandata.gsi.go.jp/xyz/seamlessphoto/{z}/{x}/{y}.jpg", max: 18, box: (129, 30, 146, 45.6), min: 14, credit: "GSI Tiles, Japan (processed)", patchy: true),
    ]
    /// Services used with the player's own key. Their terms are between the player and them: nothing is kept on disk and the pictures are not altered.
    struct Service { let id, name, address, credit, from: String }
    static let services = [
        Service(id: "esrikey", name: "Esri World Imagery (your key)", address: "https://ibasemaps-api.arcgis.com/arcgis/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}?token={key}", credit: "Powered by Esri. Sources: Esri, Vantor, Earthstar Geographics and the GIS User Community", from: "location.arcgis.com"),
        Service(id: "maptiler", name: "MapTiler Satellite (your key)", address: "https://api.maptiler.com/tiles/satellite-v2/{z}/{x}/{y}.jpg?key={key}", credit: "© MapTiler © OpenStreetMap contributors", from: "cloud.maptiler.com"),
        Service(id: "mapbox", name: "Mapbox Satellite (your key)", address: "https://api.mapbox.com/v4/mapbox.satellite/{z}/{x}/{y}.jpg90?access_token={key}", credit: "© Mapbox © Maxar", from: "mapbox.com. Flying needs its paid licence"),
        Service(id: "azure", name: "Azure Maps imagery (your key)", address: "https://atlas.microsoft.com/map/tile?api-version=2024-04-01&tilesetId=microsoft.imagery&zoom={z}&x={x}&y={y}&tileSize=256&subscription-key={key}", credit: "© Microsoft and its imagery suppliers", from: "portal.azure.com"),
    ]
    static func service(_ id: String) -> Service? { services.first { $0.id == id } }
    /// A tile address typed in Options. Only a secure one with the three places to fill in.
    static func usable(_ address: String) -> Bool { address.hasPrefix("https://") && ["{z}", "{x}", "{y}"].allSatisfy(address.contains) }
    /// One picture of a stretch of ground, in Web Mercator metres: the Geological Survey's in the USA, Sentinel-2 elsewhere.
    static func still(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double, _ w: Int, _ h: Int) -> URL {
        let lon = (x0 + x1) / 2 / 20_037_508.34 * 180, lat = atan(sinh((y0 + y1) / 2 / 6_378_137)) * 180 / .pi, box = "\(x0),\(y0),\(x1),\(y1)"
        if Offline.usgs(lon, lat) { return URL(string: "https://basemap.nationalmap.gov/arcgis/rest/services/USGSImageryOnly/MapServer/export?bbox=\(box)&bboxSR=3857&imageSR=3857&size=\(w),\(h)&format=jpg&f=image")! }
        return URL(string: "https://tiles.maps.eox.at/wms?service=WMS&version=1.1.1&request=GetMap&layers=s2cloudless-2025_3857&styles=&srs=EPSG:3857&bbox=\(box)&width=\(w)&height=\(h)&format=image/jpeg")!
    }
    static let all: [Source] = [
        Source(id: "usgs", name: "National aerial where open, Sentinel-2 elsewhere", credit: "Imagery: U.S. Geological Survey; " + eoxCredit, layers: national + [
            Layer(url: tiled("https://basemap.nationalmap.gov/arcgis/rest/services/USGSImageryOnly/MapServer"), max: 16, box: (-125, 24.4, -66.9, 49.4)),
            Layer(url: tiled("https://basemap.nationalmap.gov/arcgis/rest/services/USGSImageryOnly/MapServer"), max: 16, box: (-170, 54.5, -130, 71.5)),
            Layer(url: tiled("https://basemap.nationalmap.gov/arcgis/rest/services/USGSImageryOnly/MapServer"), max: 16, box: (-160.6, 18.8, -154.7, 22.4)),
            sentinel]),
        Source(id: "custom", name: "Your own tile address", credit: "Imagery: from your own tile address; " + eoxCredit, layers: [sentinel]),
        Source(id: "sentinel", name: "Sentinel-2 cloudless everywhere", credit: "Imagery: " + eoxCredit, layers: [sentinel]),
        Source(id: "anz", name: "Tasmania and New Zealand aerial", credit: "Imagery: State of Tasmania (CC BY-NC-ND), LINZ (CC BY 4.0); " + eoxCredit, layers: [
            Layer(url: tiled("https://services.thelist.tas.gov.au/arcgis/rest/services/Basemaps/Orthophoto/MapServer"), max: 18, box: (143.7, -43.8, 148.6, -39.4), min: 15),
            Layer(url: "https://basemaps.linz.govt.nz/v1/tiles/aerial/WebMercatorQuad/{z}/{x}/{y}.webp?api={key}", max: 19, box: (166, -47.5, 179, -34), needsKey: true, min: 15),
            sentinel]),
    ] + services.map { Source(id: $0.id, name: $0.name, credit: $0.credit + "; " + eoxCredit, layers: [sentinel]) }
    static func named(_ id: String) -> Source { all.first { $0.id == id } ?? all[0] }
    /// What to print on screen: the makers of the maps that cover the ground here and a little around, and of the world map.
    func credit(_ lon: Double, _ lat: Double) -> String {
        var names: [String] = []
        for l in layers where !l.credit.isEmpty {
            if let b = l.box, lon < b.w - 0.5 || lon > b.e + 0.5 || lat < b.s - 0.5 || lat > b.n + 0.5 { continue }
            if !names.contains(l.credit) { names.append(l.credit) }
        }
        return id == "usgs" ? "Imagery: " + (names + [Source.eoxCredit]).joined(separator: "; ") : credit
    }
    /// The same, but a company or an address of the player's own is named only once a picture of theirs has arrived. Until then the ground is Sentinel-2.
    func shown(_ lon: Double, _ lat: Double, arrived: Bool, refused: Bool) -> String {
        let mine = id == "custom" || Source.service(id) != nil
        if !mine || arrived { return credit(lon, lat) }
        return "Imagery: " + Source.eoxCredit + (refused ? (id == "custom" ? "  ·  Your tile address refused the request" : "  ·  Your map key was refused") : "")
    }
}

final class Globe: @unchecked Sendable { // changed only on the main thread
    static let quads = 32, side = quads + 1
    static let elevationCredit = "Elevation: Terrain Tiles (Mapzen, SRTM, USGS 3DEP and others) on AWS"
    let device: MTLDevice
    private let upload: MTLCommandQueue
    let session: URLSession
    private let work = DispatchQueue(label: "skybound.tiles", qos: .userInitiated, attributes: .concurrent)
    private let decodeSlots = DispatchSemaphore(value: 6)
    let indices: MTLBuffer, indexCount: Int
    let vectors: VectorTiles, masks: GroundMasks

    private var nodes: [TileKey: Node] = [:]
    private var heights: [TileKey: HeightTile] = [:]
    private var heightWaiters: [TileKey: [(HeightTile?) -> Void]] = [:]
    private var heightRetry: [TileKey: Double] = [:]
    private var inFlight = 0
    private(set) var frame = 0
    private var wanted: [(node: Node, priority: Double)] = [], spare: [(node: Node, priority: Double)] = []
    var around = true // also load the land out of view, for its shadows
    private(set) var generation = 0
    var finest = 19 // no squares smaller than this
    var refine = true // sharpen the photos and add fine ground texture as they are drawn
    private(set) var pending = 0
    private(set) var drawn: [Node] = []
    var source = Source.all[0] { didSet { if source.id != oldValue.id { forgetOwn(); reset() } } }
    var linzKey = "" { didSet { if linzKey != oldValue && source.id == "anz" { reset() } } }
    var custom = "" { didSet { if custom != oldValue && source.id == "custom" { forgetOwn(); reset() } } }
    var keys: [String: String] = [:] { didSet { if keys != oldValue && Source.service(source.id) != nil { forgetOwn(); reset() } } }
    private var ownArrived = false, ownRefused = false, ownAsked = 0 // ownAsked: answers to an earlier key or address are not counted
    private func forgetOwn() { ownArrived = false; ownRefused = false; ownAsked += 1 }
    func credit(_ lon: Double, _ lat: Double) -> String { source.shown(lon, lat, arrived: ownArrived, refused: ownRefused) }
    /// The player's own map, asked before any other: the typed address, or a service with its key filled in.
    private var ownAddress: String? {
        if source.id == "custom" { return Source.usable(custom) ? custom : nil }
        guard let s = Source.service(source.id), let key = keys[s.id]?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty, let safe = key.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-._~"))) else { return nil }
        return s.address.replacingOccurrences(of: "{key}", with: safe)
    }
    private let unkept = URLSession(configuration: .ephemeral) // for your own address: whether copies may be kept is not known, so none are
    private var grain: [TileKey: Float] = [:] // metres of ground behind the smallest thing a picture really shows, where that is coarse
    var detail = 1.15 // screen pixels per picture pixel before a sharper tile is used
    let maxInFlight = 48, maxNodes = 2200 // room for what other views have just shown

    init(device: MTLDevice) {
        self.device = device
        upload = device.makeCommandQueue()!
        let c = URLSessionConfiguration.default
        // Test runs side by side each get their own cache, as the system cache does not cope with sharing.
        let cache = ProcessInfo.processInfo.environment["SKYBOUND_CACHE"].map { URL(fileURLWithPath: $0) } ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("local.skybound.metal/tiles")
        c.urlCache = URLCache(memoryCapacity: 32 << 20, diskCapacity: 2 << 30, directory: cache)
        c.requestCachePolicy = .returnCacheDataElseLoad
        c.httpMaximumConnectionsPerHost = 12
        c.timeoutIntervalForRequest = 20
        session = URLSession(configuration: c)
        vectors = VectorTiles(session); masks = GroundMasks(device, vectors)
        (indices, indexCount) = Self.makeIndices(device)
    }

    private func reset() { generation += 1; worldAsked = [:]; worldBusy = 0; nodes.removeAll(); drawn = []; wanted = []; mapTiles.removeAll(); grain.removeAll() }
    var now: Double { CACurrentMediaTimeShim() }

    // MARK: choosing tiles

    /// Works out what to draw from here. planes: inward-facing frustum planes through the eye.
    func select(eye: D3, planes: [D3], pixelsPerRadian: Double, eyeAlt: Double, groundGuess: Double) {
        frame += 1; masks.frame = frame
        if frame % 30 == 0, Offline.shared.away != wasAway { // the internet went or came back, so what was missing may be there now
            wasAway.toggle(); for n in nodes.values where n.gone { n.gone = false }; for n in nodes.values { n.failedUntil = 0 }; heightRetry = [:]
            if !wasAway, usedSaved { usedSaved = false; renew = nodes.values.filter { $0.texture != nil && $0.key.z > 3 }.sorted { ($0.used, $0.key.z) < ($1.used, $1.key.z) }; mapTiles = [:]; worldAsked = [:] }
            if wasAway { renew = [] }
        }
        for _ in 0..<2 where !renew.isEmpty && inFlight < maxInFlight / 2 { let n = renew.removeLast(); online(n.key) { [weak self] t, _ in if let t { n.texture = t; if n.key.z < 15 { n.grain = self?.grain.removeValue(forKey: n.key) ?? 0 } } } }
        wanted.removeAll(keepingCapacity: true); spare.removeAll(keepingCapacity: true)
        drawn.removeAll(keepingCapacity: true)
        let horizon = sqrt(2 * Earth.a * max(eyeAlt, 5)) * 1.05
        let t = now

        func visible(_ n: Node) -> Bool {
            let d = n.centre - eye, dist = length(d)
            if dist - n.radius > horizon + 340_000 { return false }
            // Hidden behind the curve of the earth: its highest point sits below our horizon line.
            if dist > n.radius + horizon {
                let past = dist - n.radius - horizon, drop = past * past / (2 * Earth.a)
                if drop > 9000 { return false }
            }
            for p in planes where dot(d, p) < -n.radius { return false }
            return true
        }
        func distance(_ n: Node) -> Double { max(length(n.centre - eye) - n.radius, eyeAlt - groundGuess - 0, 3) }

        /// True when this area is fully covered by something ready to draw.
        func visit(_ key: TileKey, _ parent: Node?, _ out: inout [Node]) -> Bool {
            let n = node(key, parent, groundGuess); if !n.ready, key.z >= 9, frame - n.guessed > 20 { place(n, parent, groundGuess) }
            guard visible(n) else { return true }
            n.used = frame
            let dist = max(length(n.centre - eye) - n.radius, 3)
            let texel = 156543.03 * cos(key.centre.lat * rad) / Double(1 << key.z)
            let split = key.z < finest && !n.gone && (key.z < 3 || texel / dist * pixelsPerRadian > detail)
            let importance = texel / dist * pixelsPerRadian
            if !n.ready && key.z >= 3 { wanted.append((n, key.z < 9 ? 1000 - Double(key.z) : split ? importance * 0.35 : importance)) }
            if split {
                let mark = out.count
                var all = true
                for i in 0..<4 {
                    let k = key.child(i)
                    if let c = nodes[k], c.gone { all = false } else if !visit(k, n, &out) { all = false }
                }
                if all { return true }
                if n.ready { out.removeSubrange(mark...); out.append(n); return true }
                return false
            }
            if n.ready { out.append(n); return true }
            return false
        }
        // The land all around, in view or not, as mountains behind us can shade what lies ahead.
        if around, eyeAlt - groundGuess < 5000 {
            let g = Earth.geodetic(eye), m = Earth.mercator(lon: g.lon, lat: g.lat), n = Double(1 << 12), size = 40_075_017 / n * cos(g.lat * rad), r = Int((22_000 / size).rounded(.up)), cx = Int(m.u * n), cy = Int(m.v * n)
            if abs(g.lat) < 80 { for y in (cy - r)...(cy + r) where y >= 0 && y < 1 << 12 { for x in (cx - r)...(cx + r) where hypot(Double(x) + 0.5 - m.u * n, Double(y) + 0.5 - m.v * n) * size < 24_000 {
                let k = node(TileKey(z: 12, x: x & 4095, y: y), nil, groundGuess); k.used = frame; if !k.ready && !k.gone { spare.append((k, 0.05)) }
            } } }
        }
        var out: [Node] = []
        Perf.time("g.visit") { for y in 0..<2 { for x in 0..<2 { _ = visit(TileKey(z: 1, x: x, y: y), nil, &out) } } }
        for n in out where n.shownAt == 0 {
            n.shownAt = t
            // Fade in from whatever coarser picture covered this spot.
            var k = n.key
            while k.z > 3 {
                k = k.parent
                if let a = nodes[k], let tex = a.texture, a.shownAt > 0 {
                    let s = 1 / Float(1 << (n.key.z - k.z)), m = (1 << (n.key.z - k.z)) - 1
                    n.parentTexture = tex; n.parentUV = F4(Float(n.key.x & m) * s, Float(n.key.y & m) * s, s, s)
                    break
                }
            }
        }
        for n in out where n.parentTexture != nil && t - n.shownAt > 0.45 { n.parentTexture = nil }
        drawn = out.sorted { length_squared($0.centre - eye) < length_squared($1.centre - eye) }
        Perf.time("g.start") { start() }
        if frame % 10 == 5 { Perf.time("g.trim") { trim() } }
    }
    /// The ground near a point, to cast shadows from: the finest that covers each square fully, down to about 60 m between points.
    func hills(around c: D3, reach: Double) -> [Node] {
        var out: [Node] = []
        func add(_ n: Node) {
            if n.ready, length(n.centre - c) > reach + n.radius { return }
            if n.key.z < 14 { let k = (0..<4).compactMap { nodes[n.key.child($0)] }.filter { $0.ready }; if k.count == 4 { k.forEach(add); return } }
            if n.ready { out.append(n) }
        }
        for n in nodes.values where n.key.z == 12 { add(n) }
        return out.sorted { ($0.key.z, $0.key.x, $0.key.y) < ($1.key.z, $1.key.x, $1.key.y) }
    }

    /// Instead of `select` while Google's tiles cover the world.
    func rest() { frame += 1; masks.frame = frame; wanted = []; drawn = []; pending = 0; if frame % 60 == 0 { trim() } }

    private func node(_ key: TileKey, _ parent: Node?, _ guess: Double) -> Node {
        if let n = nodes[key] { return n }
        let c = key.centre, size = 40_075_017 / Double(1 << key.z) * cos(c.lat * rad)
        let h = parent?.ready == true ? Earth.geodetic(parent!.centre).h : guess
        let n = Node(key: key, centre: Earth.ecef(lon: c.lon, lat: c.lat, h: h), radius: key.z < 9 ? Earth.reach(z: key.z, x: key.x, y: key.y) + 9500 // room for the highest mountains
            : size * 0.78 + min(size * 0.5, 2500))
        nodes[key] = n; if key.z >= 9 { place(n, parent, guess) }
        return n
    }
    /// Where a square lies before it has loaded, from the best heights so far. Taken for lower or higher than it is, a square in the mountains
    /// would count as out of view, never be asked for, and leave a hole.
    private func place(_ n: Node, _ parent: Node?, _ guess: Double) {
        let c = n.key.centre, h = ground(lon: c.lon, lat: c.lat) ?? (parent?.ready == true ? Earth.geodetic(parent!.centre).h : guess)
        n.centre = Earth.ecef(lon: c.lon, lat: c.lat, h: h); n.guessed = frame
    }

    private func start() {
        let t = now
        pending = wanted.count + inFlight
        guard inFlight < maxInFlight else { return }
        var begun = 0 // starting a download costs the main thread more than taking one in
        for w in wanted.sorted(by: { $0.priority > $1.priority }) + spare where !w.node.busy && w.node.failedUntil < t {
            load(w.node); begun += 1
            if inFlight >= maxInFlight || begun >= Inbox.limit + 1 { break }
        }
    }

    private func trim() {
        if frame % 60 == 5 { masks.trim() }
        if nodes.count > maxNodes { // a few at a time, as letting go of many at once holds up a frame
             for n in nodes.values.filter({ $0.used < frame - 900 && !$0.busy }).sorted(by: { $0.used < $1.used }).prefix(min(16, nodes.count - maxNodes)) { nodes[n.key] = nil }
        }
        if heights.count > 350 { for h in heights.values.sorted(by: { $0.used < $1.used }).prefix(min(8, heights.count - 350)) { heights[h.key] = nil } }
    }

    // MARK: loading

    private func load(_ n: Node) {
        n.busy = true; inFlight += 1
        let gen = generation
        var tex: MTLTexture?, height: HeightTile?, mask: GroundMask?, left = 3, missing = false
        func finish() {
            left -= 1
            guard left == 0 else { return }
            guard gen == generation, let tex, let height else {
                inFlight -= 1; n.busy = false
                if missing { n.gone = true } else { n.failedUntil = now + 3 }
                return
            }
            work.async { [self] in
                let m = Self.buildMesh(n.key, height, device)
                DispatchQueue.main.async { Inbox.add { [self] in
                    inFlight -= 1; n.busy = false
                    if let mask { let s = 1 / Float(1 << (n.key.z - mask.key.z)), k = (1 << (n.key.z - mask.key.z)) - 1; n.mask = mask; n.maskUV = F4(Float(n.key.x & k) * s, Float(n.key.y & k) * s, s, 1) }
                    n.grain = grain.removeValue(forKey: n.key) ?? 0; n.texture = tex; n.mesh = m.buffer; n.centre = m.centre; n.radius = m.radius
                } }
            }
        }
        picture(n.key) { t, gone in tex = t; missing = gone; finish() }
        needHeight(n.key.heightKey) { h in height = h; finish() }
        if n.key.z >= 6 { masks.need(GroundMask.key(n.key.heightKey)) { m in mask = m; finish() } } else { finish() }
    }

    /// Tries the sharpest of the chosen source's maps first. `gone` means nobody has a picture this sharp here.
    func picture(_ key: TileKey, _ done: @escaping (MTLTexture?, Bool) -> Void) {
        if Offline.shared.away, Offline.shared.any {
            return work.async { [self] in
                if let t = saved(key) { DispatchQueue.main.async { [self] in usedSaved = true; done(t, false) } }
                else if Offline.shared.covers(key) { DispatchQueue.main.async { done(nil, true) } }
                else { DispatchQueue.main.async { [self] in online(key) { t, _ in done(t, t == nil) } } } // not saved: no use asking again until the internet is back
            }
        }
        online(key) { [self] t, gone in
            if t != nil || gone || !Offline.shared.any { return done(t, gone) }
            work.async { [self] in let t = saved(key); DispatchQueue.main.async { [self] in if t != nil { usedSaved = true }; done(t, false) } }
        }
    }
    private(set) var usedSaved = false // some of what is on screen comes from a saved area
    private var wasAway = false, renew: [Node] = [] // squares to fetch anew now that the internet is back
    private func saved(_ key: TileKey) -> MTLTexture? {
        guard let d = Offline.shared.read(.picture, key), let p = decodeSlots.wrap({ Self.pixels(d, rejectBlank: false) }) else { return nil }
        return makeTexture(p.px, p.w, p.h)
    }
    private func online(_ key: TileKey, _ done: @escaping (MTLTexture?, Bool) -> Void) {
        let c = key.centre
        var urls: [String] = []
        let mine = ownAddress, own = mine != nil
        if let mine { urls.append(mine) }
        var patchy = Set<String>(), fresh = Set<String>()
        for l in source.layers where key.z <= l.max && (!l.needsKey || !linzKey.isEmpty) {
            if let b = l.box, c.lon < b.w || c.lon > b.e || c.lat < b.s || c.lat > b.n { continue }
            if l.box != nil && key.z < l.min { continue }
            urls.append(l.url); if l.patchy { patchy.insert(l.url) }; if l.fresh { fresh.insert(l.url) }
        }
        let asked = ownAsked
        func attempt(_ i: Int) {
            guard i < urls.count else { DispatchQueue.main.async { done(nil, true) }; return }
            let s = urls[i].replacingOccurrences(of: "{z}", with: "\(key.z)").replacingOccurrences(of: "{x}", with: "\(key.x)").replacingOccurrences(of: "{y}", with: "\(key.y)")
                .replacingOccurrences(of: "{key}", with: linzKey.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "")
            guard let address = URL(string: s.replacingOccurrences(of: "{bbox}", with: key.mercator)) else { attempt(i + 1); return }
            var ask = URLRequest(url: address); if fresh.contains(urls[i]) { ask.cachePolicy = .useProtocolCachePolicy }
            (own && i == 0 ? unkept : session).dataTask(with: ask) { [self] data, response, error in
                let code = (response as? HTTPURLResponse)?.statusCode ?? 0; Offline.shared.heard(code != 0)
                if error != nil || code >= 500 || code == 0 { DispatchQueue.main.async { done(nil, false) }; return }
                if own && i == 0 && (code == 401 || code == 403) { DispatchQueue.main.async { [self] in if asked == ownAsked { ownRefused = true } } }
                guard code == 200, let data else { attempt(i + 1); return }
                work.async { [self] in
                    decodeSlots.wait(); defer { decodeSlots.signal() }
                    guard let p = Self.pixels(data, rejectBlank: i < urls.count - 1, patchy: patchy.contains(urls[i])) else { attempt(i + 1); return }
                    guard let t = makeTexture(p.px, p.w, p.h) else { attempt(i + 1); return }
                    DispatchQueue.main.async { [self] in if own && i == 0 && asked == ownAsked { ownArrived = true }; if key.z < 15 { grain[key] = Float(key.metres / Double(p.w)) }; done(t, false) }
                }
            }.resume()
        }
        attempt(0)
    }

    private static let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
    func makeTexture(_ data: Data) -> MTLTexture? { Self.pixels(data, rejectBlank: false).flatMap { makeTexture($0.px, $0.w, $0.h) } }
    private static func pixels(_ data: Data, rejectBlank: Bool, patchy: Bool = false) -> (px: [UInt8], w: Int, h: Int)? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil), let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
        let w = img.width, h = img.height
        var px = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: sRGB, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        if rejectBlank { // a tile that is empty or plain white means "outside our area"
            var clear = 0, white = 0
            for i in stride(from: 0, to: px.count, by: 4 * 97) { if px[i + 3] < 250 { clear += 1 } else if px[i] > 252 && px[i + 1] > 252 && px[i + 2] > 252 { white += 1 } }
            let n = px.count / (4 * 97)
            if clear > n / 50 || white > (patchy ? n / 8 : n * 9 / 10) { return nil }
        }
        return (px, w, h)
    }
    func makeTexture(_ px: [UInt8], _ w: Int, _ h: Int) -> MTLTexture? {
        let mips = Int(log2(Double(max(w, h)))) + 1
        if let t = Compress.texture(device, px, w, h, srgb: true) { return t }
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm_srgb, width: w, height: h, mipmapped: true)
        d.usage = .shaderRead; d.storageMode = .open; d.mipmapLevelCount = mips
        guard let t = device.makeTexture(descriptor: d) else { return nil }
        t.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: px, bytesPerRow: w * 4)
        if let cb = upload.makeCommandBuffer(), let b = cb.makeBlitCommandEncoder() { b.generateMipmaps(for: t); b.endEncoding(); cb.commit(); cb.waitUntilCompleted() }
        return t
    }

    /// The raw heights of a square, from the internet or else from a saved area. Calls back on any queue.
    private func heightData(_ k: TileKey, _ done: @escaping (Data?) -> Void) {
        func saved() { work.async { done(Offline.shared.read(.height, k)) } }
        if Offline.shared.away, Offline.shared.any { return work.async { [self] in if let d = Offline.shared.read(.height, k) { done(d) } else { ask(k, done) } } }
        ask(k) { d in if let d { done(d) } else { saved() } }
    }
    private func ask(_ k: TileKey, _ done: @escaping (Data?) -> Void) {
        session.fetch(URL(string: "https://s3.amazonaws.com/elevation-tiles-prod/terrarium/\(k.z)/\(k.x)/\(k.y).png")!) { d, r in
            let code = (r as? HTTPURLResponse)?.statusCode ?? 0; Offline.shared.heard(code != 0); done(code == 200 ? d : nil)
        }
    }
    static func usable(_ d: Data, rejectBlank: Bool) -> Bool { pixels(d, rejectBlank: rejectBlank) != nil }
    func needHeight(_ fine: TileKey, _ done: @escaping (HeightTile?) -> Void) {
        let key = fine.sound
        if let h = heights[key] { h.used = frame; done(h); return }
        if heightWaiters[key] != nil { heightWaiters[key]!.append(done); return }
        if let t = heightRetry[key], t > now { done(nil); return }
        heightWaiters[key] = [done]
        var mask: GroundMask?, tile: HeightTile?, left = 2
        func finish() {
            left -= 1
            guard left == 0 else { return }
            guard let tile else { heightRetry[key] = now + 3; heightWaiters.removeValue(forKey: key)?.forEach { $0(nil) }; return }
            func use(_ levels: Levels) {
                work.async { [self] in
                    tile.correct(mask, levels)
                    DispatchQueue.main.async { [self] in tile.used = frame; heights[key] = tile; heightWaiters.removeValue(forKey: key)?.forEach { $0(tile) } }
                }
            }
            guard key.z >= 11 else { return use(Levels()) }
            needTown(key.ancestor(10)) { [self] town in
                func both(_ l: Levels) { var l = l; l.town = town; guard mask?.sea.contains(dryLake) == true else { return use(l) }; needDry(key) { l.dry = $0; use(l) } }
                if mask?.hasRunway == true { needLevels(key.ancestor(10), both) } else { both(Levels()) }
            }
        }
        if key.z >= 3 { masks.need(GroundMask.key(key)) { mask = $0; finish() } } else { finish() }
        heightData(key) { data in
            self.work.async {
                var got: HeightTile?
                if let data { got = Self.decodeHeight(key, data) }
                DispatchQueue.main.async { tile = got; finish() }
            }
        }
    }
    /// The level ground of the airports in a large map square. Every height tile there uses the same, so they meet without a step.
    struct Levels { var runways: [RunwayCurve] = [], airports: [AirportGround] = [], town: Town?, dry: Float? }
    /// The level of the dry lake that covers a square, measured over all of it, as each square's own middle height differs by a metre or two.
    private var dries: [TileKey: Float?] = [:]
    private func needDry(_ key: TileKey, _ done: @escaping (Float?) -> Void) {
        let c = key.centre; if abs(c.lon + 67.5) < 0.9, abs(c.lat + 20.2) < 0.6 { return done(3659.5) } // Uyuni lies across the edge of every large square
        let k = key.ancestor(7); if let l = dries[k] { return done(l) }
        masks.need(k) { [self] m in needHeight(k) { [self] t in
            guard let m, let t else { return done(nil) }
            var all: [Float] = []; for i in 0..<65536 where m.sea[i] == dryLake { all.append(t.h[i]) }
            all.sort(); let l: Float? = all.count > 12 && all[all.count * 9 / 10] - all[all.count / 10] < 14 ? all[all.count / 2] : nil; dries[k] = .some(l); done(l)
        } }
    }
    private var towns: [TileKey: Town?] = [:], townWaiters: [TileKey: [(Town?) -> Void]] = [:]
    private func needTown(_ key: TileKey, _ done: @escaping (Town?) -> Void) {
        if let t = towns[key] { return done(t) }
        if townWaiters[key] != nil { townWaiters[key]!.append(done); return }
        townWaiters[key] = [done]; let wide = key.ancestor(9)
        func finish(_ t: Town?, _ sure: Bool) { if sure { if towns.count > 60 { towns.removeAll() }; towns[key] = .some(t) }; townWaiters.removeValue(forKey: key)?.forEach { $0(t) } }
        vectors.fetch(key) { [self] data, ok in
            guard ok, let data else { return finish(nil, ok) }
            heightData(wide) { [self] d in
                work.async {
                    let h = d.flatMap { Self.decodeHeight(wide, $0) }, t = h.flatMap { Town(key, data, $0) }
                    DispatchQueue.main.async { finish(t, h != nil) }
                }
            }
        }
    }
    private var levels: [TileKey: Levels] = [:], levelWaiters: [TileKey: [(Levels) -> Void]] = [:]
    private func needLevels(_ key: TileKey, _ done: @escaping (Levels) -> Void) {
        if let c = levels[key] { return done(c) }
        if levelWaiters[key] != nil { levelWaiters[key]!.append(done); return }
        levelWaiters[key] = [done]
        func finish(_ c: Levels?) { if let c { levels[key] = c }; levelWaiters.removeValue(forKey: key)?.forEach { $0(c ?? Levels()) } }
        vectors.fetch(key) { [self] data, ok in
            guard ok else { return finish(nil) }
            let own = Airfields.read(key, data ?? Data()); var strips = own.strips, outlines = own.outlines, left = own.sides.count, bad = false
            if left == 0 { return fit(key, strips, outlines, finish) }
            for k in own.sides { vectors.fetch(k) { [self] d, ok in // an airport across the edge is levelled as one, the same from both sides
                if ok { let more = Airfields.read(k, d ?? Data()); strips += more.strips; outlines += more.outlines } else { bad = true }
                left -= 1; if left == 0 { if bad { finish(nil) } else { fit(key, strips, outlines, finish) } }
            } }
        }
    }
    private func fit(_ key: TileKey, _ pieces: [Strip], _ outlines: [[SIMD2<Double>]], _ done: @escaping (Levels?) -> Void) {
        func merc(_ p: SIMD2<Double>) -> SIMD2<Double> { let m = Earth.mercator(lon: p.x, lat: p.y); return SIMD2(m.u, m.v) }
        let N = 4096.0, ports = AirfieldGroup.make(Strip.joined(pieces).filter { $0.length > 200 }.map { (a: merc($0.a), b: merc($0.b), m: $0.length) }, outlines.map { $0.map(merc) }, metre: 1 / (40_075_017 * cos(key.centre.lat * rad)))
            .filter { $0.touches(z: key.z, x: key.x, y: key.y) }
        func tile(_ p: SIMD2<Double>) -> TileKey { TileKey(z: 12, x: Int(p.x * N), y: Int(p.y * N)) } // level 12
        let need = Set(ports.flatMap { $0.spots.map(tile) }); var tiles: [TileKey: HeightTile] = [:], left = need.count, bad = false
        func work() {
            if bad { return done(nil) }
            let ready = tiles
            self.work.async {
                var out = Levels()
                for p in ports { let l = p.level { q in ready[tile(q)]?.sample(q.x, q.y) }; out.runways += l.runways; if let g = l.ground { out.airports.append(g) } }
                DispatchQueue.main.async { done(out) }
            }
        }
        if need.isEmpty { return work() }
        for k in need {
            heightData(k) { d in
                let t = d.flatMap { Self.decodeHeight(k, $0) }
                DispatchQueue.main.async { if let t { tiles[k] = t } else { bad = true }; left -= 1; if left == 0 { work() } }
            }
        }
    }
    /// Reads the raw bytes, since any colour conversion would corrupt the heights.
    private static func decodeHeight(_ key: TileKey, _ data: Data) -> HeightTile? {
        guard let s = CGImageSourceCreateWithData(data as CFData, nil), let img = CGImageSourceCreateImageAtIndex(s, 0, nil),
              img.width == 256, img.height == 256, img.bitsPerComponent == 8, img.bitsPerPixel >= 24, let raw = img.dataProvider?.data, let p = CFDataGetBytePtr(raw) else { return nil }
        var h = [Float](repeating: 0, count: 65536)
        let b = img.bitsPerPixel / 8, row = img.bytesPerRow
        for y in 0..<256 { for x in 0..<256 { let o = y * row + x * b; h[y * 256 + x] = Float(p[o]) * 256 + Float(p[o + 1]) + Float(p[o + 2]) / 256 - 32768 } }
        despike(&h, metres: 156_543.03 / Double(1 << key.z) * cos(key.centre.lat * rad))
        return HeightTile(key: key, h: h)
    }

    /// Ground height from the finest elevation loaded here. The sea is flat at zero.
    func ground(lon: Double, lat: Double) -> Double? {
        let m = Earth.mercator(lon: lon, lat: lat)
        for z in stride(from: 15, through: 5, by: -1) {
            let n = Double(1 << z), k = TileKey(z: z, x: Int(m.u * n), y: Int(m.v * n))
            if let h = heights[k] { h.used = frame; return max(0, h.sample(m.u, m.v)) }
        }
        return nil
    }
    func ground(under p: D3) -> Double? { let g = Earth.geodetic(p); return ground(lon: g.lon, lat: g.lat) }
    /// Keeps the best elevation loaded around a point so landings match the picture.
    func keepGround(lon: Double, lat: Double, level: Int = 15) {
        let m = Earth.mercator(lon: lon, lat: lat), n = Double(1 << level)
        needHeight(TileKey(z: level, x: Int(m.u * n), y: Int(m.v * n))) { _ in }
    }
    func sample(_ points: [(Double, Double)], level: Int) async -> [Double] {
        let n = Double(1 << level)
        let keys = Set(points.map { p -> TileKey in let m = Earth.mercator(lon: p.0, lat: p.1); return TileKey(z: level, x: Int(m.u * n), y: Int(m.v * n)) })
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            DispatchQueue.main.async { [self] in
                var left = keys.count
                for k in keys { needHeight(k) { _ in left -= 1; if left == 0 { c.resume() } } }
            }
        }
        return await MainActor.run { points.map { p in ground(lon: p.0, lat: p.1) ?? 0 } }
    }

    // MARK: meshes

    private static func makeIndices(_ device: MTLDevice) -> (MTLBuffer, Int) {
        var ix: [UInt16] = []
        let s = side
        func quad(_ a: Int, _ b: Int, _ c: Int, _ d: Int) { ix += [a, b, c, b, d, c].map(UInt16.init) }
        for y in 0..<quads { for x in 0..<quads { let i = y * s + x; quad(i, i + 1, i + s, i + s + 1) } }
        // Skirts hang from the edges and hide cracks between detail levels.
        for e in 0..<4 { for k in 0..<quads {
            let top: (Int) -> Int = { [$0, (s - 1) * s + $0, $0 * s, $0 * s + s - 1][e] }, low = s * s + e * s
            quad(top(k), top(k + 1), low + k, low + k + 1)
        } }
        return (device.makeBuffer(bytes: ix, length: ix.count * 2, options: .storageModeShared)!, ix.count)
    }

    private struct Vertex { var px, py, pz, water, nx, ny, nz: Float; var uv: UInt32 }

    private static func buildMesh(_ key: TileKey, _ height: HeightTile, _ device: MTLDevice) -> (buffer: MTLBuffer?, centre: D3, radius: Double) {
        let s = side, n = Double(1 << key.z), c = key.centre
        let size = 40_075_017 / n * cos(c.lat * rad), cell = size / Double(quads)
        var h = [Double](repeating: 0, count: (s + 2) * (s + 2)), depth = [Float](repeating: 0, count: s * s)
        for j in -1...s { for i in -1...s {
            let raw = height.sample((Double(key.x) + Double(i) / Double(quads)) / n, (Double(key.y) + Double(j) / Double(quads)) / n)
            h[(j + 1) * (s + 2) + i + 1] = max(0, raw)
            if i >= 0 && i < s && j >= 0 && j < s { // 0 to 1: at or below sea level, so probably water. 1 to 2: too deep to be low-lying land.
                depth[j * s + i] = Float((abs(raw) < 0.05 ? 1 : clamp(-raw / 1.5, 0, 1)) + clamp((-raw - 8) / 4, 0, 1)) }
        } }
        let centre = Earth.ecef(lon: c.lon, lat: c.lat, h: h[(s / 2 + 1) * (s + 2) + s / 2 + 1])
        var v: [Vertex] = []; v.reserveCapacity(s * s + 4 * s)
        var ups: [D3] = []; ups.reserveCapacity(s * s)
        var radius = 0.0
        for j in 0..<s { for i in 0..<s {
            let ll = Earth.lonLat(u: (Double(key.x) + Double(i) / Double(quads)) / n, v: (Double(key.y) + Double(j) / Double(quads)) / n)
            let k = (j + 1) * (s + 2) + i + 1
            let up = Earth.up(lon: ll.lon, lat: ll.lat), east = D3(-sin(ll.lon * rad), cos(ll.lon * rad), 0), north = cross(up, east)
            let p = Earth.ecef(lon: ll.lon, lat: ll.lat, h: h[k]) - centre
            let nrm = normalize(up - east * ((h[k + 1] - h[k - 1]) / (2 * cell)) - north * ((h[k - s - 2] - h[k + s + 2]) / (2 * cell)))
            radius = max(radius, length(p))
            let uv = UInt32(Double(i) / Double(quads) * 65535) | UInt32(Double(j) / Double(quads) * 65535) << 16
            v.append(Vertex(px: Float(p.x), py: Float(p.y), pz: Float(p.z), water: depth[j * s + i], nx: Float(nrm.x), ny: Float(nrm.y), nz: Float(nrm.z), uv: uv))
            ups.append(up)
        } }
        let drop = clamp(size * 0.12, 6, 6000)
        for e in 0..<4 { for k in 0..<s {
            let i = [k, (s - 1) * s + k, k * s, k * s + s - 1][e]
            var q = v[i]; let d = F3(ups[i] * drop)
            q.px -= d.x; q.py -= d.y; q.pz -= d.z
            v.append(q)
        } }
        return (device.makeBuffer(bytes: v, length: v.count * MemoryLayout<Vertex>.stride, options: .storageModeShared), centre, radius + 1)
    }

    // MARK: round map

    private var mapTiles: [TileKey: MTLTexture] = [:], mapBusy: Set<TileKey> = []
    func mapTile(_ key: TileKey) -> MTLTexture? {
        if let t = mapTiles[key] ?? nodes[key]?.texture { return t }
        if !mapBusy.contains(key) && mapBusy.count < 6 {
            mapBusy.insert(key)
            picture(key) { [self] t, _ in mapBusy.remove(key); if mapTiles.count > 260 { mapTiles = mapTiles.filter { $0.key.z == key.z && abs($0.key.x - key.x) < 12 && abs($0.key.y - key.y) < 12 } }; mapTiles[key] = t }
        }
        return nil
    }
    /// The same, but never asks for one that is missing.
    func mapTileReady(_ key: TileKey) -> MTLTexture? { mapTiles[key] ?? nodes[key]?.texture }
    // MARK: the whole Earth, for the globe

    /// 64 wide pictures side by side. The renderer paints each one in as it arrives.
    static let worldLevel = 3
    private(set) lazy var world: MTLTexture? = {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 2048, height: 2048, mipmapped: true); d.usage = [.shaderRead, .renderTarget]; d.storageMode = .private
        return device.makeTexture(descriptor: d)
    }()
    private(set) var worldParts = 0
    var worldFresh: [(TileKey, MTLTexture)] = [], worldBlank = true // blank: nothing painted yet
    private var worldAsked: [TileKey: Double] = [:], worldBusy = 0
    func askWorld() {
        guard worldBusy < 4, worldAsked.count < 64 || worldAsked.values.contains(where: { $0 < now }) else { return }
        let n = 1 << Self.worldLevel, mine = generation
        for y in [3, 4, 2, 5, 1, 6, 0, 7] { for x in 0..<n where worldBusy < 4 {
            let k = TileKey(z: Self.worldLevel, x: x, y: y); if let t = worldAsked[k], t > now { continue }
            worldAsked[k] = now + 60; worldBusy += 1
            picture(k) { [weak self] t, _ in
                guard let self, self.generation == mine else { return }
                self.worldBusy -= 1; if let t { self.worldAsked[k] = .infinity; self.worldFresh.append((k, t)); self.worldParts += 1 }
            }
        } }
    }
    func loadedPicture(_ key: TileKey) -> MTLTexture? { nodes[key]?.texture }
    var nodeCount: Int { nodes.count }
}

import QuartzCore
extension DispatchSemaphore { func wrap<T>(_ f: () -> T) -> T { wait(); defer { signal() }; return f() } }
func CACurrentMediaTimeShim() -> Double { CACurrentMediaTime() }

extension TileKey {
    /// This square's edges in Web Mercator metres, as a map server that draws to order wants them: west, south, east, north.
    var mercator: String {
        let half = 20_037_508.342789244, wide = 2 * half / Double(1 << z), west = -half + Double(x) * wide, north = half - Double(y) * wide
        return String(format: "%.2f,%.2f,%.2f,%.2f", west, north - wide, west + wide, north)
    }
}
