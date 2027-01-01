// The game: input, flights, races, cameras and what the instruments show.
import AppKit
import Foundation
import simd

struct Ring { var pos, dir, up: D3; var radius, lon, lat: Double }
/// The fine controls on the Graphics page. Each preset is one set of these.
struct Graphics: Codable, Equatable {
    var lines = 1200, adapt = true, fps = 0, smooth = 4        // lines: height of the picture before it is enlarged, 0 = the window's own. fps: 0 = as fast as the display
    var ground = 1.1, cliffs = true                           // ground: screen pixels per photo pixel, so less is sharper
    var cityRange = 9.0, cityDetail = 2.0, treeRange = 3.0    // km, smallest building drawn in pixels, km
    var clouds = 1, shadows = 2                               // 0 to 2, and 0 = none to 3
    var bright = 0.0, colour = 1.0, fov = 62.0
    var light = 2                                             // 0 = plain, 1 = glow and sun rays, 2 = also contact shading and the shadows of mountains, 3 = finer
    var motion = 1, shafts = 1, mirrors = 2                   // motion blur: 0 to 2; light in the air: 0 to 2; mirrors: 1 = water and wet ground, 2 = also glass and aircraft
    var skies = true                                          // photographed skies
    static let presets: [(id: String, name: String, at: Double, set: Graphics)] = [("low", "Fastest", 0.0), ("mid", "Balanced", 0.4), ("high", "Sharp", 0.75), ("max", "Best picture", 1.0)].map { ($0.0, $0.1, $0.2, Graphics.dial($0.2)) }
    /// One slider for everything: 0 is the most frames, 1 the best picture.
    static func dial(_ p: Double) -> Graphics {
        func step<T>(_ list: [(Double, T)]) -> T { list.last { p >= $0.0 - 0.001 }!.1 }
        var g = Graphics()
        g.lines = step([(0, 540), (0.1, 720), (0.2, 900), (0.35, 1200), (0.65, 1440), (0.75, 1600), (0.9, 0)])
        g.ground = step([(0, 1.7), (0.2, 1.35), (0.4, 1.1), (0.6, 1.0), (0.9, 0.8)]); g.cliffs = p > 0.14
        g.cityRange = (p < 0.4 ? 4 + p / 0.4 * 5 : 9 + (p - 0.4) / 0.6 * 11).rounded(); g.cityDetail = step([(0, 3.0), (0.3, 2.0), (0.9, 1.2)]); g.treeRange = ((p < 0.4 ? 1 + p / 0.4 * 2 : 3 + (p - 0.4) / 0.6 * 3) * 2).rounded() / 2
        g.clouds = step([(0, 0), (0.25, 1), (0.6, 2)]); g.shadows = step([(0, 1), (0.35, 2), (0.7, 3)]); g.light = step([(0, 0), (0.15, 1), (0.35, 2), (0.7, 3)]); g.fps = 0
        g.shafts = step([(0, 0), (0.35, 1), (0.7, 2)]); g.mirrors = step([(0, 0), (0.15, 1), (0.35, 2)])
        return g
    }
    /// The same choice of quality, keeping the settings that are a matter of taste.
    func with(_ preset: String) -> Graphics {
        guard var g = Self.presets.first(where: { $0.id == preset })?.set else { return self }
        g.fps = fps; g.smooth = smooth; g.bright = bright; g.colour = colour; g.fov = fov; g.motion = motion; g.skies = skies; g.adapt = adapt; return g
    }
    /// Which preset this is, or "custom".
    var name: String { Self.presets.first { with($0.id) == self }?.id ?? "custom" }
    /// Moved to a place on the slider. Unlike a preset this also picks the frame rate.
    func dialled(_ p: Double) -> Graphics { var g = Self.dial(p); g.smooth = smooth; g.bright = bright; g.colour = colour; g.fov = fov; g.motion = motion; g.skies = skies; g.adapt = adapt; return g }
    /// How much to shrink a window this many pixels high, so that the picture is drawn `lines` high in the window's own shape.
    func shrink(_ height: Int) -> Double { lines == 0 ? 1 : min(1, Double(lines) / Double(max(height, 1))) }
    /// The resolutions to offer on a screen of this shape (width over height), with the one in use always among them.
    static func sizes(_ aspect: Double, using: Int) -> [(Int, String)] {
        let wide = aspect > 1.7 // 16:9 and wider screens have no use for the 16:10 heights
        var out: [(Int, String)] = []
        for lines in [540, 720, 900, 1080, 1200, 1440, 1600] where lines == using || !(wide && (lines == 1200 || lines == 1600)) {
            let across: Int = Int((Double(lines) * aspect / 2).rounded()) * 2
            out.append((lines, "\(across) x \(lines)"))
        }
        out.append((0, "Full window"))
        return out
    }
}
struct Options: Codable, Equatable {
    var gfx = Graphics()
    var assist = true, invert = false, clouds = true, sound = true, stats = true, quality = "mid", units = "aviation", imagery = "usgs", linz = "", custom = "", keys = [String: String](), refine = true, buildings = true, trees = true, finder = true, google = "", googleOn = true, fuel = true, traffic = true, voice = true, sights = true, rumble = false, real = true, lightning = true, multi = false, callsign = "", friendAt = "", sunRate = 1.0, dial = 0.4
    /// The slider between frame rate and picture. Fine controls changed by hand leave it where it was.
    var slider: Double { get { Graphics.presets.first { $0.id == quality }?.at ?? dial } set { let p = (newValue * 20).rounded() / 20; dial = p; gfx = gfx.dialled(p); quality = gfx.name } }
    var sliderName: String { Graphics.presets.first { $0.id == quality }?.name ?? (gfx == gfx.dialled(dial) ? "\(Int((dial * 100).rounded()))%" : "Custom") }
}
struct Pick: Codable, Equatable { var place = "canyon", aircraft = "prop", race = false, runway = false, light = "midday", landing = false, sky = "clouds", wind = "calm", grade: Int? // how hard the landing challenge is; Hard until chosen
    var level: Challenge.Level { get { landing ? Challenge.Level(rawValue: grade ?? 1) ?? .hard : .easy } set { grade = newValue.rawValue } }
    var mode: String { get { race ? "race" : landing ? "land" : "free" } set { race = newValue == "race"; landing = newValue == "land" } }
}

final class Game: ObservableObject {
    enum Mode { case menu, loading, fly, paused, crashed, finished, error, replay, photo }
    static let views = ["Chase", "Cockpit", "Wing", "Far", "Fly-by"], dt = 1.0 / 120

    @Published var mode = Mode.menu
    @Published var opts = Options() { didSet {
        guard opts != oldValue else { return }
        // Choosing a preset sets the fine controls, and touching one of those makes it a custom set.
        if opts.quality != oldValue.quality { let g = opts.gfx.with(opts.quality); if g != opts.gfx { opts.gfx = g } } else if opts.gfx != oldValue.gfx, opts.quality != opts.gfx.name { opts.quality = opts.gfx.name }
        save(opts, "options"); apply()
    } }
    @Published var pick = Pick() { didSet { if pick != oldValue { var p = pick; if p.place == "custom" { p.place = "canyon" }; if usual == nil { save(p, "pick") }; if pick.place != oldValue.place { placeChanged() } } } }
    @Published var best: [String: Double] = [:]
    @Published var custom: Place?
    @Published private(set) var ends: [Runway] = [] // runways at the chosen place
    @Published private(set) var chosenEnd: Runway?
    @Published private(set) var finding = false
    private var endsAsked = 0
    @Published var progress = 0.0
    @Published var loadingText = ""
    @Published var panel = (title: "", text: "")
    @Published var showOptions = false
    @Published var graphicsPage = false
    @Published var showPanel = false
    @Published var showChart = false
    @Published var chart: AirportChart?
    var chartAsked = 0
    @Published var showSights = false
    @Published var landed: LandingCard?
    @Published var jumpPorts = false // which list the jump browser shows
    var short: Port? // the airport of a flight that begins on final approach
    @Published var showMissions = false
    @Published var showPlanner = false
    @Published var showOffline = false
    @Published var showLogbook = false
    @Published var showing: Showing? // a replay or a photo
    @Published var wantsPhoto = false
    @Published var photoNote = ""
    @Published var trips: [Trip] = []
    @Published var saved: SavedFlight?
    var carried = false // the flight being flown is the saved one, carried on
    var tape = Tape()
    private var leg: Leg?
    var resuming: SavedFlight?
    @Published private(set) var handNote = ""
    /// Playing over the internet. Off at every launch, because it opens a port on the router.
    @Published var wideOn = false { didSet { if wideOn != oldValue { setWide() } } }
    @Published private(set) var wide = Wide.Status()
    private func setWide() {
        guard wideOn, opts.multi else { if wide.on { friends.wide.stop() }; return }
        friends.wide.changed = { [weak self] in self?.wide = $0 }; friends.wide.start()
    }
    /// Takes in a friend's code. False when it cannot be one.
    func joinGroup(_ s: String) -> Bool { guard let i = Invite(s) else { return false }; wideOn = true; friends.wide.join(i); return true }
    @Published private(set) var ownAddress = ""
    @Published var showFriends = false { didSet { if !showFriends { nameSelf() } } }
    struct Mate: Identifiable, Equatable { let id, name, note: String, flying: Bool }
    @Published private(set) var mates: [Mate] = [] // the other players, for the list
    @Published private(set) var matesNote = ""
    @Published var matePick = 0 // the one a controller has selected
    let planner = Planner()
    @Published var chosen = 0 // the mission a controller has selected in the list
    @Published private(set) var mission: Mission?
    @Published var stars: Int? // earned by the mission just finished
    var usual: Pick? // the menu choices to go back to after a mission
    private(set) var quest = Progress()
    private(set) var dare: Challenge? // the landing challenge being flown
    private(set) var lesson: Lesson? // the tutorial, while it is on
    func teaching(_ l: Lesson) { lesson = l }
    func beginTutorial() { usual = pick; chase = nil; lesson = Lesson(); pick = Pick(place: pick.place, aircraft: "prop", light: "midday", sky: "clear", wind: "calm") }
    /// Guides to the runway the tutorial began on.
    func steerHome() { guard let r = Lesson.place.runway else { return }; picked = Route.move(SIMD2(r.lon, r.lat), r.hdg, 1200); guided = nil; guide = nil; aheadAt = 0 }
    var guideGround: Double { guide.flatMap { surface(lon: $0.at.x, lat: $0.at.y) } ?? env.ground ?? 0 }
    var homing: Bool { guide.map { let g = field($0); return g.lined && g.out < 9000 } ?? false }
    @Published var padConnected = false

    let renderer: Renderer, hud: Hud, sound = Sound(), testing: Bool
    var globe: Globe { renderer.globe }
    var city: City { renderer.city }
    var photo: Photoreal { renderer.photo }
    /// Google's 3D tiles are used in flight, never in the menu, so that browsing places costs nothing.
    var photoreal: Bool { mode != .menu && photo.active && !Offline.shared.away }
    /// Altitude of the ground, or with Google's tiles of whatever is under a point.
    func surface(lon: Double, lat: Double, below: Double? = nil) -> Double? { (photoreal ? photo.ground(lon: lon, lat: lat, below: below) : nil) ?? globe.ground(lon: lon, lat: lat) }
    private(set) lazy var airfields = Airfields(globe)
    private(set) lazy var aprons = Aprons(globe)
    private var portsNear: [Airport] = [], portsDue = 0.0, vapour = Vapour()
    private var grass: Bool { !photoreal && !hurried && mode != .menu } // whether anything is put on the ground at airports. Google's shapes already hold what was there
    private(set) var guide: Approach?, guideEnd = 0.0
    var detour: (hdg: Double, climb: Double, until: Double)? // the autopilot's way round high ground
    // Autopilot, wind and landing scores
    private(set) var auto = false, lastLanding: Landing?
    var nearing = false, yours = false // the autopilot is close to the airport; it is lined up and waiting for the player to take over
    var autoLanding = false, autoHeading: Double?, haste = 1, around = (now: false, count: 0) // around: going round again after a bad approach; haste: how many times faster than life the autopilot is flying
    var barred: SIMD2<Double>?, circling = 0.0, backing = false, spiral: SIMD2<Double>?, joining = false // spiral: open ground or water to circle down over; joining: turning in from there; backing: going out to lose height; the runway end the autopilot could not get down to, and since when it has been trying
    var spy: ((Game) -> Camera?)? // used by the checks in Bench.swift
    private(set) var wind = Wind(), steady = SIMD2(0.0, 0.0) // steady: the wind where the aircraft is, without the gusts
    private lazy var roads = Roads(globe)
    let traffic = Traffic(), voice = Voice(), friends = Friends()
    private(set) var chase: Friend? // the player this flight began beside
    private var matesDue = 0.0, whence = ""
    private(set) lazy var boats = Boats(globe)
    private var spot: (eye: D3, side: Double)?, sightDue = 0.0, sightsNear: [Sight] = [], buffet = 0.0, nod = 0.0
    private(set) var holding: (hdg: Double, alt: Double, ias: Double)? // the autopilot flies straight on instead of to an airport
    private var live: Weather?, coming: Weather?, asked = (at: SIMD2<Double>(0, 0), when: -1e9), strain = 0.0, supersonic = false
    private var skyNow: String { pick.sky == "live" ? live?.sky ?? "clouds" : pick.sky }
    /// What falls from the sky: from the live weather, or made up for the sky chosen in the menu.
    private var falls: Weather?, boltDue = 6.0, boltAge = 9.0, lastEye: D3?
    private var low: Bool { ["overcast", "rain", "snow", "storm"].contains(skyNow) } // the clouds hang lower
    private var sunAt: D3? // towards the sun, turning with the earth
    private var askedAt = -1e9; var shaky = false // for pictures of it
    private var veiled = false // cloud down to a hundred metres or two above the runway
    private var shortest = Double.infinity // a landing challenge may use a runway that would otherwise be too short
    private var landing: Landing?, landedAt = 0.0, toldAt = -1.0 // toldAt: the landing already told that it does not finish the job yet
    private(set) var ahead: [Airport] = [], picked: SIMD2<Double>?
    private let runwayLights = RunwayLights()
    private var guideAt = 0.0, aheadAt = 0.0, airports: [Airport] = [], guided: SIMD2<Double>?
    var plane: Aircraft?, env = Surroundings(up: D3(0, 0, 1), alt: 0, ground: 0), local = Local()
    var scene = Scene()
    var view = 0, hudHidden = false, bigMap = false
    private(set) var mapLevel = 11.0 // how close in the big map is: each step doubles the size of things
    private var way: [SIMD2<Double>] = [], wayDue = 0.0, cueAt = 0.0
    private(set) var cue = Coach.Cue(text: "") // the landing advice showing now
    var advice: Coach.Cue { cue }
    func zoomMap(_ d: Double) { mapLevel = clamp(mapLevel + d, 1.5, 15) }
    /// Zooming the small map: true for the country below, false for the whole Earth. Close until then.
    private(set) var closeUp: Bool?
    func overMap(_ p: SIMD2<Double>) -> Bool { mode == .fly && !hudHidden && plane != nil && hud.onMap(p) }
    func peek(_ close: Bool) { closeUp = close }
    /// A click while flying, measured from the top left: opens the map, or picks an airport on it.
    func click(_ p: SIMD2<Double>) {
        guard mode == .fly, !hudHidden, plane != nil else { return }
        guard bigMap else { if hud.onMap(p) { bigMap = true }; return }
        guard hud.onMap(p) else { bigMap = false; return }
        guard let at = hud.mapPlace(p), mission == nil, race == nil, opts.finder, let a = airports.min(by: { Strip.metres($0.at, at) < Strip.metres($1.at, at) }), hud.onScreen(a.at).map({ length($0 - p) < max(28, hud.airfieldSize(a.at.y)) }) ?? false else { return }
        picked = a.at; guide = nil; barred = nil; say("Guiding to \(a.name.isEmpty ? "that airfield" : a.name)")
    }
    var viewSize = SIMD2(1440.0, 860.0), scale = 2.0

    struct Race { var key: String, rings: [Ring], next = 0, time = 0.0, running = false, penalty = 0.0 }
    var race: Race?
    var keys: Set<UInt16> = [], stick = Stick()
    var autopilot: ((Game) -> Stick)? // used by the checks in Bench.swift
    private var look = (yaw: 0.0, pitch: 0.0, idle: 0.0), dragging = false
    private var cam: (f: D3, u: D3)?, wreckAngle: Double?, menuAngle = 0.0, menuGround = 0.0
    private var pad: PadState?, held = [Bool](repeating: false, count: 16)
    private var flight = 0, loadStart = 0.0, loadPeak = 1, loadCalm = 0, loadDone: (() -> Void)?
    private(set) var toast = (text: "", until: 0.0)
    private var flash = 0.0, shown: (() -> Void)?, shownAt = 0.0
    private var fire: [(pos: D3, vel: D3, age: Double, life: Double, size: Double, hot: Bool)] = [], fireTime = 9.0
    private struct Wisp { var pos, vel: D3, age = 0.0, life, size, grow, thick: Double, tint = F3(1, 0.98, 0.97) }
    private var trail: [Wisp] = [], skid = 0.0, dustOwed = 0.0, trailLast = D3.zero, trailOwed = 0.0, sprayOwed = 0.0
    // Frame timing
    private(set) var times: [Double] = [], cpuMs = 0.0
    private var statRows: [(String, String)] = [], statsDue = 0.0
    private(set) var renderScale = 1.0; private var sharp = 1.1, slowFor = 0.0, fineFor = 0.0, patience = 5.0, raised = false

    init(renderer: Renderer, testing: Bool = false) {
        self.renderer = renderer; self.testing = testing
        hud = Hud(device: renderer.device, globe: renderer.globe)
        if !testing { trips = Logbook.read(); saved = SavedFlight.read(); opts = readFilled("options", Options()) ?? opts; if opts.quality != "custom" { opts.gfx = opts.gfx.with(opts.quality) }; pick = readFilled("pick", Pick()) ?? pick; best = read("best") ?? best; planner.recent = read("routes") ?? []; hangar = read("hangar") ?? []; looks = read("looks") ?? [:]; recheck() }
        friends.news = { [weak self] n in
            guard let s = self else { return }
            s.matesDue = 0
            switch n { case .joined(let x): s.say("\(x) is here", 3); case .left(let x): s.say("\(x) left", 3); case .crashed(let x): s.say("\(x) crashed", 3); case .struck(let x, let at): s.struck(x, at); case .lost(let x): s.say("\(x) is not answering. Still trying", 4); case .back(let x): s.say("\(x) is back", 3) }
        }
        apply(); placeChanged()
    }
    @Published var hangar: [FlightGear.Craft] = [] { didSet { save(hangar, "hangar") } }
    @Published var looks: [String: String] = [:] { didSet { save(looks, "looks") } } // by aircraft, the FlightGear one drawn in its place
    @Published var hangarNote = ""
    private func save<T: Encodable>(_ v: T, _ key: String) { if !testing, let d = try? JSONEncoder().encode(v) { UserDefaults.standard.set(d, forKey: key) } }
    private func read<T: Decodable>(_ key: String) -> T? { UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(T.self, from: $0) } }

    /// Settings saved by an older version lack the newer entries, so fill those in.
    private func readFilled<T: Codable>(_ key: String, _ fresh: T) -> T? {
        guard let d = UserDefaults.standard.data(forKey: key), let old = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let e = try? JSONEncoder().encode(fresh), let new = try? JSONSerialization.jsonObject(with: e) as? [String: Any],
              let all = try? JSONSerialization.data(withJSONObject: new.merging(old) { a, b in (b as? [String: Any]).flatMap { b in (a as? [String: Any])?.merging(b) { $1 } } ?? b }) else { return nil }
        return try? JSONDecoder().decode(T.self, from: all)
    }

    func apply() {
        Pad.shakes = opts.rumble && !testing; sound.on = opts.sound; voice.on = opts.sound && opts.voice && !testing; if !opts.traffic { traffic.clear() }
        globe.source = Source.named(opts.imagery); globe.linzKey = opts.linz; globe.custom = opts.custom; globe.keys = opts.keys; globe.refine = opts.refine && opts.imagery != "anz" && Source.service(opts.imagery) == nil // Tasmania's pictures may not be altered
        let g = opts.gfx; sharp = g.ground; renderer.tune(g); globe.around = g.light > 1 && g.shadows > 0
        city.on = opts.buildings; city.trees = opts.trees; city.treeRange = g.treeRange * 1000; city.range = g.cityRange * 1000; city.smallest = g.cityDetail; city.photoLimit = g.ground > 1.5 ? 2 : 3
        photo.key = opts.google.trimmingCharacters(in: .whitespacesAndNewlines); photo.on = opts.googleOn; photo.detail = g.ground > 1.5 ? 24 : g.ground > 1.05 ? 16 : 11
        renderScale = 1
        if opts.multi { if !friends.on, opts.callsign.isEmpty { nameSelf() }; if (friends.hand?.text ?? "") != opts.friendAt { friends.call(opts.friendAt) }; friends.start() } else if friends.on { friends.stop(); wideOn = false; listMates() }
    }
    /// A name is never taken from the Mac, as that is often the owner's own.
    private func nameSelf() { let n = Word.tidy(opts.callsign), full = n.isEmpty ? "Pilot \(Int.random(in: 10...99))" : n; if opts.multi || !n.isEmpty, full != opts.callsign { opts.callsign = full } }
    var place: Place { pick.place == "custom" ? custom ?? places[0] : places.first { $0.id == pick.place } ?? places[0] }
    var allPlaces: [Place] { (custom.map { [$0] } ?? []) + places }
    var menuColumns = 5 // cards across the menu, as wide as the window is now
    /// Moves the choice of place over the grid of cards: along the rows, or straight up and down.
    func movePlace(_ across: Int, _ down: Int) {
        let list = allPlaces, n = list.count, wide = max(1, menuColumns)
        guard var i = list.firstIndex(where: { $0.id == place.id }) else { return }
        if across != 0 { i = ((i + across) % n + n) % n }
        if down != 0, (0...(n - 1) / wide).contains(i / wide + down) { i = min(max(i + down * wide, 0), n - 1) }
        pick.place = list[i].id
    }
    func raceKey(_ p: Place) -> String { (p.id == "custom" ? String(format: "%.3f,%.3f", p.lat, p.lon) : p.id) + "/" + pick.aircraft }

    // MARK: where to start

    /// The runways to start from: the place's own, then the others at that airport.
    var starts: [Runway] {
        guard let own = place.runway else { return ends }
        if place.id == "custom" { return ends.isEmpty ? [own] : ends }
        return [own] + ends.filter { Strip.metres(SIMD2($0.lon, $0.lat), SIMD2(own.lon, own.lat)) > 250 || abs(Airport.off($0.hdg, own.hdg)) > 20 }
    }
    /// The runway a flight starts on, or none for the air.
    var startsOn: Runway? { pick.runway && pick.mode == "free" ? chosenEnd ?? place.runway : nil }
    func start(on r: Runway?) { chosenEnd = r; pick.runway = r != nil }
    /// For the controller: the next start in the list, with the air before the first.
    private func nextStart(_ by: Int) {
        guard pick.mode == "free", !starts.isEmpty else { return }
        let n = starts.count + 1, i = startsOn.flatMap { s in starts.firstIndex(of: s) }.map { $0 + 1 } ?? 0, k = (i + by + n) % n
        start(on: k == 0 ? nil : starts[k - 1])
    }
    @MainActor private func runways(near p: SIMD2<Double>, within most: Double) async -> [Runway] {
        let scout = Airfields(globe)
        for _ in 0..<100 { scout.update(lon: p.x, lat: p.y, heading: 0, rows: 1); if scout.settled { break }; try? await Task.sleep(nanoseconds: 150_000_000) }
        return Airfields.ends(scout.strips, near: p, within: most)
    }
    /// Looks up the runways once the choice of place has settled.
    private func findEnds() {
        chosenEnd = nil; ends = []; endsAsked += 1; let n = endsAsked, p = place
        if testing { return }
        finding = true
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard let self, n == self.endsAsked else { return }
            let r = await self.runways(near: p.runway.map { SIMD2($0.lon, $0.lat) } ?? SIMD2(p.lon, p.lat), within: p.runway == nil ? 40_000 : 6000)
            if n == self.endsAsked { self.ends = r; self.finding = false }
        }
    }

    private func placeChanged() {
        findEnds()
        let p = place
        if pick.runway && p.runway == nil { pick.runway = false }
        Task {
            guard let h = await globe.sample([(p.lon, p.lat)], level: 10).first else { return }
            await MainActor.run { if self.place == p { self.menuGround = h } }
        }
    }
    /// Something the player has to act on: said for longer, with a chime.
    func call(_ text: String) { say(text, 6); sound.chime([660, 880]) }
    func hush() { toast.until = 0 }
    func say(_ text: String, _ seconds: Double = 1.6) { toast = (text, globe.now + seconds) }

    // MARK: keys and controller

    enum Key { static let left: UInt16 = 123, right: UInt16 = 124, down: UInt16 = 125, up: UInt16 = 126, j: UInt16 = 38, a: UInt16 = 0, e: UInt16 = 14, s: UInt16 = 1, d: UInt16 = 2, f: UInt16 = 3, h: UInt16 = 4, g: UInt16 = 5, c: UInt16 = 8, v: UInt16 = 9, x: UInt16 = 7, w: UInt16 = 13, r: UInt16 = 15, p: UInt16 = 35, t: UInt16 = 17, m: UInt16 = 46, n: UInt16 = 45, plus: UInt16 = 24, minus: UInt16 = 27, space: UInt16 = 49, escape: UInt16 = 53 }

    /// Returns true when the key was for the game.
    func keyDown(_ k: UInt16, repeated: Bool) -> Bool {
        if showOptions { if k == Key.escape { showOptions = false; return true }; return false }
        if showLogbook { if k == Key.escape { showLogbook = false; return true }; return false }
        if mode == .replay || mode == .photo { return showingKey(k, repeated: repeated) }
        if showChart {
            if k == Key.escape { showChart = false; return true }
            if [Key.left, Key.up, Key.right, Key.down].contains(k) { nextChartEnd(k == Key.right || k == Key.down ? 1 : -1); return true }
            return false
        }
        if showMissions { if k == Key.escape { showMissions = false; return true }; return false }
        if showOffline { if k == Key.escape { showOffline = false; return true }; return false }
        if showFriends { if k == Key.escape { showFriends = false; return true }; return false }
        if mode == .menu { // arrow keys move over the cards, unless you are typing
            guard [Key.left, Key.right, Key.up, Key.down].contains(k), !showSights, !showPlanner, !(NSApp?.keyWindow?.firstResponder is NSText) else { return false }
            movePlace(k == Key.right ? 1 : k == Key.left ? -1 : 0, k == Key.down ? 1 : k == Key.up ? -1 : 0); return true
        }
        if k == Key.escape { if !repeated { togglePause() }; return true }
        if mode != .fly { if k == Key.r && (mode == .crashed || mode == .finished) { startFlight(); return true }; return false }
        if !repeated { keys.insert(k); action(k) }
        return true
    }
    func keyUp(_ k: UInt16) { keys.remove(k) }

    private func action(_ k: UInt16) {
        switch k {
        case Key.g: if var p = plane, !p.spec.gearFixed, !p.onGround { p.gear.toggle(); plane = p; say(p.gear ? "Gear down" : "Gear up") }
        case Key.f: if let x = plane?.flaps { plane!.flaps = min(1, x + 0.5) }
        case Key.v: if let x = plane?.flaps { plane!.flaps = max(0, x - 0.5) }
        case Key.c: view = (view + 1) % Self.views.count; spot = nil; look.yaw = 0; look.pitch = 0; cam = nil; say(Self.views[view])
        case Key.h: hudHidden.toggle()
        case Key.m: opts.sound.toggle(); say(opts.sound ? "Sound on" : "Sound off")
        case Key.r: startFlight()
        case 18, 19, 20: choose(Int(k) - 18) // the 1, 2 and 3 keys
        case Key.p: toggleAuto()
        case Key.x:
            if !auto { say("Fast forward works with the autopilot on", 2.5) } else if nearing { say("Normal speed near the airport", 2) } else if rush >= most { haste = 1; say("Normal speed") } else { haste = rush * 4; say("Fast forward, \(haste)x", 2) }
        case Key.j: skip()
        case Key.t: opts.stats.toggle()
        case 36 where lesson != nil: skipStep() // Return
        case Key.n: bigMap.toggle()
        case Key.plus: if bigMap { zoomMap(1) } else { peek(true) }
        case Key.minus: if bigMap { zoomMap(-1) } else { peek(false) }
        default: break
        }
    }

    private func readPad() {
        let had = pad != nil
        pad = Pad.read()
        if had != (pad != nil) { padConnected = pad != nil; if pad != nil, !testing { Pad.quiet() }; say(pad != nil ? "Controller connected" : "Controller disconnected", 2.5); if pad == nil && mode == .fly { togglePause() } }
        guard let pad else { held = held.map { _ in false }; return }
        let now = (0..<16).map(pad.down), was = held
        held = now
        guard had, !showOptions else { return }
        func hit(_ i: Int) -> Bool { now[i] && !was[i] }
        if showLogbook { if hit(1) || hit(3) { showLogbook = false }; return }
        if mode == .photo {
            movePhoto(yaw: Pad.curve(pad.axes[0]) * 1.5 + Pad.curve(pad.axes[2]) * 1.5, pitch: Pad.curve(pad.axes[1]) * 0.02, closer: 1 + Pad.curve(pad.axes[3]) * 0.02, lens: 1 + (pad.buttons[6] - pad.buttons[7]) * 0.015)
            if hit(1) { closeShowing() } else if hit(0) { wantsPhoto = true } else if hit(2) { showing?.bare.toggle() } else if hit(3) { photoInside(!(showing?.inside ?? false)) }
            return
        }
        if mode == .replay {
            if hit(1) { closeShowing() } else if hit(0) { replayToggle() } else if hit(3) { replayCamera((showing?.camera ?? 0) + 1) } else if hit(2) { startPhoto() } else if hit(14) { replaySeek((showing?.t ?? 0) - 5) } else if hit(15) { replaySeek((showing?.t ?? 0) + 5) }
            return
        }
        if hit(11) || (hit(10) && mode != .fly) { look.yaw = 0; look.pitch = 0 }
        if showOffline { if hit(1) || hit(3) { showOffline = false }; return }
        if showChart {
            if hit(1) || hit(3) { showChart = false } else if hit(0) || hit(9) { startFlight() } else if hit(12) || hit(14) { nextChartEnd(-1) } else if hit(13) || hit(15) { nextChartEnd(1) }
            return
        }
        if showFriends {
            matePick = clamp(matePick + (hit(13) ? 1 : 0) - (hit(12) ? 1 : 0), 0, max(0, mates.count - 1))
            if hit(1) || hit(3) || hit(8) { showFriends = false } else if hit(0), mates.indices.contains(matePick) { join(mates[matePick].id) }
            return
        }
        switch mode {
        case .fly:
            if hit(9) { togglePause(); return }
            if hit(10) { bigMap.toggle() }
            if pad.down(4) && pad.down(5) && (hit(4) || hit(5)) { toggleAuto() }
            if lesson != nil { if hit(15) { skipStep() } } else if hit(14) { choose(next: -1) } else if hit(15) { choose(next: 1) }
            for (i, k) in [(0, Key.c), (2, Key.h), (3, Key.g), (8, Key.r), (12, auto ? Key.x : Key.v), (13, auto && mission?.kind == .route ? Key.j : Key.f)] where hit(i) { action(k) } // the autopilot sets the flaps, so up is free
        case .menu where showMissions:
            let all = Mission.all, move = (hit(15) ? 1 : 0) - (hit(14) ? 1 : 0) + ((hit(13) ? 1 : 0) - (hit(12) ? 1 : 0)) * 3
            chosen = clamp(chosen + move, 0, all.count - 1)
            if hit(0) || hit(9) { start(all[chosen]) } else if hit(1) || hit(3) { showMissions = false }
        case .menu where showPlanner: if hit(1) { showPlanner = false }
        case .menu:
            if hit(3) { showMissions = true; return }
            if hit(11) && pick.mode == "free" { openChart(); return }
            if hit(8) { showFriends = true; return }
            if hit(0) || hit(9) { startFlight(); return }
            let across = (hit(15) ? 1 : 0) - (hit(14) ? 1 : 0), down = (hit(13) ? 1 : 0) - (hit(12) ? 1 : 0)
            if across != 0 || down != 0 { movePlace(across, down) }
            if hit(4) || hit(5) { nextStart(hit(5) ? 1 : -1) }
            if hit(2), let i = Spec.every.firstIndex(where: { $0.key == pick.aircraft }) { pick.aircraft = Spec.every[(i + 1) % Spec.every.count].key }
        case .loading: break
        default:
            guard showPanel else { return }
            if hit(0) || hit(9) { if mode == .paused { resume() } else { startFlight() } } else if hit(1) { leave() } else if hit(8), mode == .paused { showFriends = true }
        }
    }

    /// Nothing on screen is changing, so there is no need to draw it again.
    var still: Bool { (mode == .paused || mode == .finished || mode == .error) && !dragging && flash == 0 && toast.until < globe.now && globe.pending == 0 && city.due == 0 && !(photoreal && photo.pending > 0) }
    func gaze(down: Double) { look.pitch = down }
    func drag(_ dx: Double, _ dy: Double) { guard mode == .fly || mode == .paused else { return }; dragging = true; look.yaw -= dx * 0.005; look.pitch = clamp(look.pitch + dy * 0.004, -0.6, 1.3); look.idle = 0 }
    func dragEnd() { dragging = false }

    private func readInput(_ dt: Double) {
        func k(_ c: UInt16) -> Double { keys.contains(c) ? 1 : 0 }
        let flip = opts.invert ? -1.0 : 1
        // Keys are all-or-nothing, so ease them in and cap them while assist is on.
        var pitch = (k(Key.down) - k(Key.up)) * flip * (opts.assist ? 0.5 : 0.85), roll = (k(Key.right) - k(Key.left)) * 0.85
        var yaw = k(Key.d) - k(Key.a), throttle = k(Key.w) - k(Key.s), brake = keys.contains(Key.space), turbo = keys.contains(Key.e)
        if let p = pad {
            pitch += Pad.curve(p.axes[1]) * flip; roll += Pad.curve(p.axes[0]); yaw += p.buttons[5] - p.buttons[4]; if p.down(6) && p.down(7) { turbo = true } else { throttle += p.buttons[7] - p.buttons[6] }
            brake = brake || p.down(1)
            let x = Pad.curve(p.axes[2]); var y = Pad.curve(p.axes[3])
            if bigMap { zoomMap(-y * dt * 2.5); y = 0 }
            if x != 0 || y != 0 { look.yaw -= x * dt * 2.5; look.pitch = clamp(look.pitch + y * dt * 2, -0.6, 1.3); look.idle = 0 }
        }
        stick.pitch = approach(stick.pitch, clamp(pitch, -1, 1), dt * 3); stick.roll = approach(stick.roll, clamp(roll, -1, 1), dt * 5)
        stick.yaw = approach(stick.yaw, clamp(yaw, -1, 1), dt * 4); stick.brake = brake; stick.turbo = turbo && !auto && mission?.kind != .glide
        let grounded = plane!.onGround, power = plane!.throttle
        plane!.airbrake = brake && !grounded
        switch dare?.fault { // what is broken on Extreme
        case .flaps: plane!.flaps = 0
        case .brakes: if grounded, scene.time.truncatingRemainder(dividingBy: 1) > 0.5 { stick.brake = false }
        default: break
        }
        let speed = length(plane!.vel), rolling = grounded && speed < 20 && power + throttle * 0.001 < Aircraft.taxiThrottle // finer while taxiing
        if !grounded || speed > 3.5 || throttle > 0.05 { mayBack = false } else if speed < 0.4, throttle > -0.05 { mayBack = true } // let go once it has stopped, so that slowing down never turns into backing up
        stick.back = mayBack && throttle < -0.3 && power <= 0.001 && !auto
        if stick.back, !toldBack { toldBack = true; say("Backing up. \(control("A and D", "LB and RB")) steer", 2.5) }
        plane!.throttle = mission?.kind == .glide ? 0 : clamp(power + throttle * dt * (rolling ? 0.25 : 0.55), 0, dare?.fault == .power ? 0.5 : 1)
        if auto && (max(abs(pitch), abs(roll)) > 0.3 || abs(throttle) > 0.3 || brake) { stopAuto(); say("Autopilot off, you have control", 2.5) }
    }

    private var mayBack = false, toldBack = false, toldTaxi = false
    /// Names a control for whatever is in the player's hands: the key, or the button while a controller is connected.
    func control(_ key: String, _ button: String) -> String { padConnected ? button : key }
    var takeOffHint: String { control("Hold W, then press the \(opts.invert ? "up" : "down") arrow to lift off", "Hold RT, then \(opts.invert ? "push the left stick forward" : "pull the left stick back") to lift off") }

    /// Hands the flying over, or takes it back. Moving the stick or throttle also takes it back.
    func toggleAuto() {
        guard mode == .fly, let p = plane else { return }
        if auto, holding != nil { // the second press
            holding = nil; autoHeading = nil; detour = nil
            say(guide.map { "Autopilot: flying to \($0.strip.airport.isEmpty ? $0.name : $0.strip.airport). You land it" } ?? "Autopilot: no runway near, flying on until there is one", 3); return
        }
        if auto { stopAuto(); say("Autopilot off, you have control", 2.5); return }
        if mission?.kind == .glide { say("The engine is gone, so this one is yours to fly", 2.5); return }
        if race != nil || pick.landing { say("No autopilot in \(race != nil ? "races" : "the landing challenge")", 2.5); return }
        if p.onGround { say("Taking off is yours. \(takeOffHint)", 4); return }
        if env.alt - (env.ground ?? 0) < 90 { say("Too low for the autopilot. Climb above \(opts.units == "metric" ? "90 m" : "300 ft") first", 3); return }
        auto = true; nearing = false; yours = false; barred = nil; circling = 0; backing = false; spiral = nil; joining = false; autoHeading = nil; detour = nil; around = (false, 0); holding = nil
        if let m = mission, let to = m.kind == .tour ? m.stops[min(quest.next, m.stops.count - 1)] : m.goal {
            say(m.kind == .tour ? "Autopilot: flying to \(to.name). It earns one star at most" : m.kind == .route ? "Autopilot: flying to \(to.name). You land it. \(control("X", "D-pad up")) goes faster, \(control("J", "D-pad down")) skips ahead" : "Autopilot: flying to \(to.name). You land it", 3.5); return
        }
        holdCourse()
        say("Autopilot: holding this course and height. \(control("Press P", "Press both bumpers")) again to fly to the airport", 4)
    }

    /// Straight on, as it is flying now.
    private func holdCourse() {
        guard let p = plane else { return }
        let flat = reject(p.vel, local.up), track = length(flat) > 15 ? atan2(dot(flat, local.east), dot(flat, local.north)) / rad : p.attitude(local).heading
        holding = (track, max(env.alt, (env.ground ?? 0) + 150), clamp(p.ias, p.spec.vs * 1.6, p.spec.vmax * 0.9))
    }

    // MARK: weather

    /// Asks for the real weather here, and again every so often along the way.
    private func askWeather() {
        guard pick.sky == "live", mode == .fly || mode == .loading, !hurried, rush <= 64 else { return } // any faster, and the weather would be passed before it arrived
        let here = SIMD2(local.lon, local.lat); guard globe.now - asked.when > 20, asked.when < 0 || scene.time - askedAt > 900 || Route.metres(here, asked.at) > 80_000 else { return }
        asked = (here, globe.now); askedAt = scene.time; let id = flight
        Task { [weak self] in
            let w = await Weather.fetch(lon: here.x, lat: here.y)
            await MainActor.run { [weak self] in guard let self, id == self.flight else { return }
                if let w { if self.live == nil { self.live = w; self.wearWeather(); self.layClouds() }; self.coming = w }
                else if self.live == nil { self.say("The live weather did not arrive. Trying again soon", 3); self.asked.when = self.globe.now; self.askedAt = -1e9 } }
        }
    }
    func wearWeather() { guard pick.sky == "live", let w = live else { return }; wind = Wind(from: w.from, speed: w.speed, gust: w.gust, high: w.high, real: true); scene.haze = w.haze; scene.fogFloor = w.height; scene.cloudAmount = w.amount; falls = w.falling > 0.01 || w.depth > 0.005 ? w : nil; scene.cloudTall = 1500 + 1100 * w.storm }
    /// What the air does to the view: small shakes on the runway, in rough air, at the edge of a stall and at the speed of sound.
    private func tremble() {
        guard opts.real, !testing || shaky, let p = plane, p.crashed == nil, view != 2, view != 4 else { return }
        let v = length(p.vel), agl = env.alt - (env.ground ?? 0), mach = v / sonic, t = scene.time
        var k = p.onGround ? min(v / 90, 1) * 0.10 : 0
        if !p.onGround { k += p.stall ? 0.24 : 0.17 * p.edge * p.edge; k += wind.speed * wind.gust * 0.02 * clamp(1.4 - agl / 1500, 0.2, 1); if inCloud { k += 0.09 }; k += 0.10 * max(0, 1 - abs(mach - 1) / 0.05) }
        guard k > 0.004 else { return }; k = min(k, 0.32) * rad
        let a = (sin(t * 41) + sin(t * 67 + 1) * 0.6) * k * 0.6, b = (sin(t * 53 + 2) + sin(t * 31) * 0.6) * k, c = scene.camera, side = cross(c.dir, c.up)
        scene.camera.dir = normalize(rotate(rotate(c.dir, c.up, a), side, b)); scene.camera.up = normalize(reject(c.up, scene.camera.dir))
    }
    private var sonic: Double { 340.3 * sqrt(max(0.75, 1 - 2.2558e-5 * env.alt)) }
    private var inCloud: Bool { scene.clouds && scene.cloudAmount > 0.3 && env.alt > scene.cloudBase + 100 && env.alt < scene.cloudBase + scene.cloudTall - 300 }
    /// A boom on passing the speed of sound, and a view that darkens after some seconds of heavy g.
    private func feel(_ dt: Double) {
        guard opts.real, let p = plane, !p.onGround else { strain = 0; supersonic = false; return }
        strain = clamp(strain + (p.g > 6 ? (p.g - 5.5) * 0.14 : -0.5) * dt, 0, 1)
        let mach = length(p.vel) / sonic
        if !supersonic, mach > 1.005 { supersonic = true
            if p.airTime > 3 { sound.thump(true); Pad.rumble(0.4, 0.25); }
        } else if supersonic, mach < 0.97 { supersonic = false }
    }

    private func setWeather(_ hdg: Double) {
        let strong = pick.wind == "strong", from = hdg + .random(in: 25...65) * (Bool.random() ? 1 : -1) // partly across the runway
        wind = pick.wind == "calm" ? Wind() : Wind(from: (from + 360).truncatingRemainder(dividingBy: 360), speed: strong ? .random(in: 9...12) : .random(in: 4...6), gust: strong ? 0.3 : 0.12, origin: SIMD2(local.lon, local.lat))
        scene.fogFloor = env.ground ?? local.alt; scene.haze = ["overcast": 3, "mist": 48][pick.sky] ?? 2.2; scene.cloudAmount = ["overcast": 1.6, "mist": 0.35][pick.sky] ?? 0.5
        falls = Weather.chosen(pick.sky, ground: env.ground ?? local.alt); scene.cloudTall = 1500; if let w = falls { scene.haze = w.haze; scene.cloudAmount = w.amount; scene.cloudTall = 1500 + 1100 * w.storm }
        boltDue = .random(in: 3...7); boltAge = 9; lastEye = nil; scene.flash = 0; scene.bolt = []
        if pick.sky == "live" { if live == nil { wind = Wind() }; wearWeather() }
    }
    /// The wind here and at this height, never quite steady.
    private func windNow(_ agl: Double, _ alt: Double) -> D3 {
        let here = SIMD2(local.lon, local.lat); steady = wind.at(here, agl: agl, alt: alt)
        if let d = dare, d.level != .easy, d.sheared == nil, agl < d.shear, plane?.onGround == false, let g = guide, g.place(here).out < 2500 { dare!.sheared = scene.time }
        let sink = (dare?.push(scene.time) ?? 0) * (dare?.level == .extreme ? 2.6 : 1.5); steady *= 1 - 0.22 * sink
        let storm = falls?.storm ?? 0, rough = !opts.real ? 0 : inCloud ? 1.3 + 1.7 * storm : storm * 0.8 * clamp((agl - 60) / 300, 0, 1) * (env.alt < scene.cloudBase ? 1 : 0) // clouds are bumpy inside, and the air below a storm is too
        if steady == .zero { return rough == 0 ? .zero : local.up * (rough * sin(scene.time * 2.3 + sin(scene.time * 0.9) * 2)) }
        let t = scene.time, wave = sin(t * 0.7) * 0.5 + sin(t * 1.9 + 1) * 0.3 + sin(t * 4.3 + 2) * 0.2, side = sin(t * 0.9 + 4) * 0.6 + sin(t * 2.7) * 0.4, base = wind.ground(here), k = base.speed * clamp(0.55 + agl / 600, 0.55, 1.2) // gusts stay as strong as they are low down
        let bumps = wind.gust * k * clamp(agl / 60, 0, 1) * clamp(1.6 - agl / 2500, 0.3, 1)
        return local.east * steady.x + local.north * steady.y + local.direction(base.from + 180) * (k * wind.gust * wave) + local.direction(base.from + 90) * (k * wind.gust * side * 0.6) + local.up * ((bumps * 0.5 + rough) * sin(t * 3.1 + sin(t * 1.3) * 2) - sink)
    }

    // MARK: flights

    /// The best runway for the landing challenge at a place, its approach clear of hills, and where to begin.
    private func landingStart(_ p: Place, _ spec: Spec) async -> (at: Approach, lon: Double, lat: Double, alt: Double, turned: Double)? {
        let level = await MainActor.run { self.pick.level }
        let c = p.runway.map { SIMD2($0.lon, $0.lat) } ?? SIMD2(p.lon, p.lat), least: Double = ["jet": 1500, "airliner": 1800, "hyper": 1800, "endless": 1800][spec.id] ?? 550
        for _ in 0..<60 { // wait for the map of airfields
            let ready = await MainActor.run { () -> Bool in self.airfields.update(lon: c.x, lat: c.y, heading: p.hdg); return self.airfields.settled }
            if ready { break }; try? await Task.sleep(nanoseconds: 150_000_000)
        }
        let every = await MainActor.run { self.airfields.strips }
        let own = p.runway == nil ? [] : every.filter { $0.length >= least * 0.55 && min(Strip.metres($0.a, c), Strip.metres($0.b, c)) < 4000 }, usable = own.isEmpty || level != .easy && own.allSatisfy { $0.length > least * 1.8 } ? every : own // a place's own airport comes first, however short
        let all = usable.filter { $0.length >= least * 0.55 }, long = all.filter { $0.length >= least }, near = Challenge.order(level, long.isEmpty || level == .extreme ? all : long, from: c, least: least).prefix(3)
        let far = spec.id == "prop" ? 5000.0 : 8000.0, steps = stride(from: 400.0, through: far, by: 400).map { $0 }
        var best: (cost: Double, a: Approach, start: SIMD2<Double>, alt: Double)?; let open = Challenge.opening(level, far: far)
        for (i, s) in near.enumerated() { for fromB in [false, true] {
            let a = Approach(strip: s, fromB: fromB), pts = [a.at] + steps.map { a.point(out: $0) }, h = await globe.sample(pts.map { ($0.x, $0.y) }, level: 12)
            let slope = zip(steps, h.dropFirst()).map { ($1 + min(60, 10 + $0 * 0.03) - h[0]) / ($0 + Approach.touch) }.max()!, from = p.runway.map { abs(Airport.off(a.heading, $0.hdg)) } ?? 0
            let cost = max(0, slope - 0.06) * 200 + Double(i) * 0.8 + (from > 90 ? 0.5 : 0)
            if cost < best?.cost ?? .infinity { best = (cost, a, a.point(out: far, right: slope > 0.07 ? 0 : open.aside), h[0] + (far + Approach.touch) * max(0.0524, min(slope, 0.13)) + open.above) }
        } }
        guard let b = best else { return nil }
        let under = await globe.sample([(b.start.x, b.start.y)], level: 12)[0]
        return (b.a, b.start.x, b.start.y, max(b.alt, under + 150), open.turned)
    }
    /// Where the best score is kept. Easy keeps the ones from before there were levels.
    func landKey(_ p: Place) -> String { "land/" + (pick.level == .easy ? "" : pick.level.name.lowercased() + "/") + raceKey(p) }
    /// Sets up the wind, the clouds and what is broken.
    private func arrange(_ a: Approach, _ spec: Spec, _ ground: Double) {
        let level = pick.level; var d = Challenge(level: level, length: a.strip.length, runway: a.number)
        if var w = Challenge.wind(level, runway: a.heading, light: spec.id == "prop") {
            w.origin = SIMD2(local.lon, local.lat); wind = w; d.cross = abs(w.speed * sin((w.from - a.heading) * rad))
            if level == .extreme { d.fault = Challenge.Fault.allCases.randomElement(); if ["clear", "clouds"].contains(pick.sky) { scene.haze = 14; scene.cloudAmount = 1.6; veiled = true } }
        }
        dare = d
    }
    /// Follows a landing from the first touch to standing still, then gives the score.
    private func judge() {
        guard let s = plane, race == nil else { return }
        if let sink = s.touchdown {
            if landing != nil && globe.now - landedAt < 25 { landing!.bounces += 1; landing!.sink = max(landing!.sink, sink) } else {
                var l = Landing(sink: sink); let here = SIMD2(local.lon, local.lat), hdg = s.attitude(local).heading
                if let (a, q) = Approach.landed(on: airfields.strips, here, heading: hdg) { l.along = -q.out; l.right = q.right; l.off = Airport.off(a.heading, hdg); l.runway = (a.strip.airport.isEmpty ? "Runway" : a.strip.airport) + " " + a.number; l.cross = dot(windNow(0, env.alt), local.direction(a.heading + 90)) }
                landing = l; landedAt = globe.now
            }
        }
        if s.tailStrike {
            let scored = landing != nil
            landing?.tailStrike = true
            sound.thump(false); sound.screech(2); Pad.rumble(0.8, 0.5)
            say("Tail strike! Raise the nose more gently" + (scored ? " (20 points off this landing)" : ""), 5)
        }
        guard let l = landing, s.onGround, length(s.vel) < 1.5 else { return }
        landing = nil; lastLanding = l
        if leg != nil { leg!.trip.landings += 1; if !l.runway.isEmpty { leg!.trip.score = max(leg!.trip.score ?? 0, l.total) }; leg!.trip.ports.append(nearestName()) }
        if mission != nil { let told = toldAt == landedAt; toldAt = landedAt; if arrived(l, again: told) { if mode == .fly, mission?.from != nil { landing = l }; return } } // still flying: the landing is kept, so that taxiing to the right place and stopping finishes it
        if taught(l) { return }
        if pick.landing || short != nil {
            var l = l; l.strict = pick.landing && pick.level != .easy; lastLanding = l
            let key = short != nil ? "final/" + (l.runway.isEmpty ? place.name : l.runway) : landKey(place), old = best[key], points = Double(l.total), record = old == nil || points > old!
            if record { best[key] = points; save(best, "best") }
            let feel = opts.units == "metric" ? String(format: "%.1f m/s", l.sink) : "\(Int(l.sink * 196.85)) fpm"
            let notes = [feel + (l.bounces > 0 ? ", \(l.bounces) bounce\(l.bounces > 1 ? "s" : "")" : ""), l.runway.isEmpty ? "off the runway" : String(format: "%.0f m off", abs(l.right)), l.runway.isEmpty ? "" : "\(Int(abs(l.along - Approach.touch))) m \(l.along > Approach.touch ? "long" : "short")", l.runway.isEmpty ? "" : String(format: "%.0f° off", abs(l.off))]
            landed = LandingCard(l, metric: opts.units == "metric", old: old.map { Int($0) })
            present(.finished, "\(l.total) of 100", (dare.map { "\($0.level.name): \($0.words(metric: opts.units == "metric")).\n" } ?? "") + (record ? old.map { "New best. The old one was \(Int($0))." } ?? "First score here." : "Your best is \(Int(old!)).") + "\n\n" + zip(l.parts, notes).map { "\($0.0): \($0.1) of \($0.2)\($1.isEmpty ? "" : ", \($1)")" }.joined(separator: "\n"))
            sound.chime(l.total >= 80 ? [660, 880, 1320] : [520, 660])
        } else if !l.runway.isEmpty { say("\(l.runway): \(l.total) of 100", 5) }
    }

    // MARK: fuel

    private var fuelTold = 1.0, filling = false
    /// Warns when the tank runs low, and fills it while parked at an airport.
    private func fuelUp(_ dt: Double) {
        guard let p = plane, p.spec.range > 0, !p.endless else { filling = false; return }
        if p.onGround, length(p.vel) < 1, p.fuel < 1, filling || p.fuel < 0.98, p.throttle < 0.1, airfields.close(SIMD2(local.lon, local.lat), 1500) {
            if !filling { filling = true; say("Refuelling", 3) }
            plane!.fuel = min(1, p.fuel + dt / 12); fuelTold = 1
            if plane!.fuel >= 1 { filling = false; say("Tank full", 3) }
            return
        }
        filling = false
        for (mark, words) in [(0.2, "Fuel is getting low"), (0.08, "Very little fuel left. Land soon"), (0.0, "Out of fuel. Glide to a runway or flat ground")] where p.fuel <= mark && fuelTold > mark {
            fuelTold = mark; say(words, 5); if auto, haste > 1 { haste = 1 }
        }
    }

    // MARK: FlightGear aircraft

    /// Our own aircraft, or the FlightGear one chosen to stand in for it.
    func dressed(_ s: Spec) -> Spec {
        guard let path = looks[s.key], let c = hangar.first(where: { $0.path == path }) else { return s }
        var s = s; s.shape = path; s.length = c.length; s.gearHeight = c.height; return s
    }
    func wear(_ c: FlightGear.Craft?) { looks[c?.base ?? pick.aircraft] = c?.path; if let c { pick.aircraft = c.base } }
    /// Changes whose flight model an added aircraft uses.
    func flyLike(_ c: FlightGear.Craft, _ base: String) { guard let i = hangar.firstIndex(of: c) else { return }; if looks[c.base] == c.path { looks[c.base] = nil }; hangar[i].fly(like: base); wear(hangar[i]) }
    /// Earlier versions took some fast aircraft for propeller planes or airliners. Put those right, once.
    private func recheck() {
        guard !testing, !UserDefaults.standard.bool(forKey: "hangarRechecked2") else { return }
        UserDefaults.standard.set(true, forKey: "hangarRechecked2")
        for i in hangar.indices { // they are not put on, so that the game's own Hypersonic shows until one is chosen
            let c = hangar[i]; guard let g = FlightGear.guess(c), g != c.base, g == "hyper" || g == "jet" else { continue }
            if looks[c.base] == c.path { looks[c.base] = nil }; hangar[i].fly(like: g)
        }
    }
    func forget(_ c: FlightGear.Craft) { if looks[c.base] == c.path { looks[c.base] = nil }; hangar.removeAll { $0.path == c.path } }
    func chooseCraft() {
        let p = NSOpenPanel(); p.canChooseDirectories = true; p.canChooseFiles = false; p.prompt = "Add"; p.message = "Choose a FlightGear aircraft's folder, the one with a file ending in -set.xml"
        if p.runModal() == .OK, let u = p.url { addCraft(u) }
    }
    func addCraft(_ folder: URL) {
        hangarNote = "Reading the aircraft"; let r = renderer
        Task.detached { [weak self] in
            let found = FlightGear.find(folder); var good: [(FlightGear.Craft, Model)] = [], why = found.isEmpty ? "There is no FlightGear aircraft in that folder" : found.count > 12 ? "That folder holds \(found.count) aircraft. Choose one aircraft's own folder" : ""
            if found.count <= 12 { for u in found { do { good.append(try r.guest(u)); if good.count > 1 { good[good.count - 2].1.parts = [] } } catch { why = error.localizedDescription } } }
            let result = good, note = why
            await MainActor.run { [weak self] in
                guard let self else { return }
                for (c, _) in result { if let i = self.hangar.firstIndex(where: { $0.path == c.path }) { self.hangar[i] = c } else { self.hangar.append(c) } }
                self.hangarNote = result.isEmpty ? note : ""
                if let c = result.last { r.keep(c.1, as: c.0.path); self.wear(c.0) }
            }
        }
    }

    func startFlight() {
        endLeg(); tape.clear(); showing = nil; showLogbook = false
        let back = resuming; resuming = nil
        flight += 1; quest = Progress(); stars = nil; showMissions = false; showChart = false
        if !testing { view = 1; spot = nil; cam = nil } // every flight starts in the cockpit
        if let l = lesson { lesson = Lesson(resume: mode != .crashed ? nil : l.step.rawValue > Lesson.Step.climb.rawValue ? l.step : l.resume) }
        let id = flight, quested = mission, p = quested.map { m in let s = m.kind == .tour ? m.stops[0] : m.from ?? m.stops[0]; return Place(id: m.id, name: m.name, region: "", lon: s.lon, lat: s.lat, hdg: 0, agl: 600) } ?? (lesson != nil ? Lesson.place : nil) ?? chasePlace() ?? place, beside = chase
        whence = beside?.word.at ?? p.name
        let spec = dressed(Spec.named(pick.aircraft)), racing = pick.race, judged = pick.landing && !racing, ownStrip = lesson != nil ? Lesson.place.runway : !racing && !judged && quested == nil ? startsOn : nil
        shield = 6; carried = false; hitWhom = nil; mode = .loading; landed = nil; veiled = false; dare = nil; sunAt = nil; closeUp = nil; holding = nil; live = nil; coming = nil; asked.when = -1e9; askedAt = -1e9; strain = 0; supersonic = false; showPanel = false; showPlanner = false; keys = []; plane = nil; guide = nil; picked = nil; guided = nil; ahead = []; aheadAt = 0; fire = []; fireTime = 9; flash = 0; toast.until = 0; auto = false; nearing = false; yours = false; autoLanding = false; autoHeading = nil; around = (false, 0); barred = nil; circling = 0; backing = false; spiral = nil; joining = false; landing = nil; traffic.clear(); voice.reset(); spot = nil; sightsNear = []; lastLanding = nil; shortest = .infinity
        progress = 0.03; loadingText = lesson != nil ? "Preparing the tutorial" : quested != nil ? "Preparing the mission" : racing ? "Laying out the course" : judged ? "Finding a runway" : "Loading terrain"
        sound.quiet(); photo.begin(); wasPhoto = photo.active
        let key = raceKey(p), port = racing || judged || quested != nil || lesson != nil || beside != nil ? nil : short; if port != nil { loadingText = "Checking the wind at \(p.name)" } else { short = nil }
        let old = race?.key == key ? race!.rings : nil
        Task { [weak self] in
            guard let self else { return }
            if let path = spec.shape, !self.renderer.has(path) {
                do { let game = self, (_, m) = try game.renderer.guest(URL(fileURLWithPath: path)); await MainActor.run { game.renderer.keep(m, as: path) } }
                catch { return await MainActor.run { if id == self.flight { self.present(.error, "Could not load this aircraft", "\(error.localizedDescription). Pick another look for it in the menu.") } } }
            }
            let brief = port != nil ? await self.finalStart(port!, spec) : nil
            if port != nil, brief == nil { return await MainActor.run { if id == self.flight { self.present(.error, "No runway here", "There is no runway long enough for this aircraft on the map at \(p.name). Pick another airport or aircraft.") } } }
            let final = judged ? await self.landingStart(p, spec) : brief.map { ($0.at, $0.lon, $0.lat, $0.alt, $0.turned) }
            if judged && final == nil { return await MainActor.run { if id == self.flight { self.present(.error, "No runway here", "There is no runway long enough for this aircraft near \(p.name). Pick another place or aircraft for the landing challenge.") } } }
            let plan = quested != nil ? await self.prepare(quested!, spec) : nil
            if quested != nil {
                if plan == nil { return await MainActor.run { if id == self.flight { self.present(.error, "Could not load this mission", "The map of airports did not arrive. Check your internet connection and try again. Without internet, only areas saved under Offline areas work.") } } }
            }
            let strip = plan?.runway ?? ownStrip
            var lon = plan?.lon ?? final?.lon ?? strip?.lon ?? p.lon, lat = plan?.lat ?? final?.lat ?? strip?.lat ?? p.lat, hdg = plan?.hdg ?? final.map { $0.at.heading + $0.turned } ?? strip?.hdg ?? p.hdg
            if let b = back { let at = D3(b.pos[0], b.pos[1], b.pos[2]), l = Local(at), ahead = D3(b.f[0], b.f[1], b.f[2]); lon = l.lon; lat = l.lat; hdg = atan2(dot(ahead, l.east), dot(ahead, l.north)) / rad }
            let ground = await self.globe.sample([(lon, lat)], level: strip != nil ? 14 : 12)[0]
            let rings = racing ? (old != nil ? old! : await self.makeCourse(p, spec)) : []
            await MainActor.run { [lon, lat, hdg] in
                guard id == self.flight else { return }
                guard self.globe.ground(lon: lon, lat: lat) != nil else { return self.present(.error, "Could not load this place", "Skybound streams its imagery and terrain, so it needs an internet connection, or a place saved under Offline areas.") }
                self.race = racing ? Race(key: key, rings: rings) : nil
                let alt = plan != nil && strip == nil ? max(plan!.alt, ground + 150) : final != nil ? final!.alt : racing ? max(Local(rings[0].pos).alt, ground + 200) : strip != nil ? ground + spec.gearHeight : ground + p.agl
                var pos = Earth.ecef(lon: lon, lat: lat, h: alt), l = Local(pos)
                if strip != nil { pos += l.direction(hdg) * 40; l = Local(pos) }
                let f = racing ? normalize(reject(rings[0].pos - pos, l.up)) : l.direction(hdg)
                var a = Aircraft(spec: spec, pos: pos, f: f, u: l.up, speed: strip != nil ? 0 : final != nil ? spec.vs * 1.7 : quested?.kind == .glide ? spec.vs * 1.8 : spec.cruise, throttle: quested?.kind == .glide ? 0 : strip != nil ? 0 : final != nil ? 0.4 : 0.6, onGround: strip != nil)
                self.local = l; self.env = Surroundings(up: l.up, alt: l.alt, ground: ground); self.setWeather(hdg); if let w = brief?.weather { self.live = w; self.coming = w; self.wearWeather() }
                if let final { a.gear = true; a.gearPos = 1; a.flaps = 0.5; a.flapPos = 0.5; self.picked = (final.at.strip.a + final.at.strip.b) / 2; self.guide = final.at; self.shortest = final.at.strip.length - 60; if judged { self.arrange(final.at, spec, ground) } } else { self.dare = nil }
                if quested?.goal != nil { if spec.id == "prop" { self.shortest = 450 }; self.guide = plan?.guide }
                if strip == nil { a.vel += self.windNow(alt - ground, alt) }
                if let b = back { // put back as it was left
                    func v(_ x: [Double]) -> D3 { D3(x[0], x[1], x[2]) }
                    var at = v(b.pos); let there = Local(at); if b.onGround || there.alt < ground + spec.gearHeight { at += there.up * (ground + spec.gearHeight - there.alt) }
                    a = Aircraft(spec: spec, pos: at, f: normalize(v(b.f)), u: normalize(v(b.u)), speed: length(v(b.vel)), throttle: b.throttle, onGround: b.onGround)
                    a.vel = v(b.vel); a.flaps = b.flaps; a.flapPos = b.flaps; a.fuel = b.fuel; a.airTime = b.airTime; a.gear = b.gear || spec.gearFixed; a.gearPos = a.gear ? 1 : 0
                    self.local = Local(at); l = self.local; self.env = Surroundings(up: l.up, alt: l.alt, ground: ground)
                    if let s = b.sun, s.count == 3 { self.sunAt = D3(s[0], s[1], s[2]) }
                    if let r = b.route { self.step { $0.next = r.next; $0.time = r.time; $0.helped = r.helped } }
                }
                self.plane = a; if let s = beside?.word.sun, s.count == 3 { self.sunAt = D3(s[0], s[1], s[2]) }
                self.env = Surroundings(up: l.up, alt: l.alt, ground: ground)
                self.cam = nil; self.stick = Stick(); self.look = (0, 0, 0); self.wreckAngle = nil
                self.scene.anchor = Earth.ecef(lon: lon, lat: lat, h: 0)
                self.scene.cloudBase = self.veiled ? self.guideGround + 210 : max(min(alt, 3000), ground + 600) + (self.low ? 450 : 900)
                self.aimCamera(0)
                self.loadingText = self.photoreal ? "Loading Google 3D cities" : "Loading satellite imagery"
                self.loadStart = self.globe.now; self.loadPeak = 1; self.loadCalm = 0
                self.loadDone = {
                    if self.opts.sound { self.sound.start() }
                    if beside != nil { self.catchUp() } else { self.stepAside() }
                    self.mode = .fly; self.times = []
                    if self.lesson == nil, let p = self.plane { let here = SIMD2(self.local.lon, self.local.lat); self.leg = Leg(p.spec.name, from: self.whence, at: here); if p.onGround { self.leg!.trip.ports = [self.nearestName()] } }
                    if back != nil { self.say("Carrying on where you left off", 4.5) } else if let m = quested { self.say(self.opening(m), 7) } else if self.lesson != nil { self.say("Welcome aboard", 3) } else { self.say(strip != nil ? "\(strip!.name). \(self.takeOffHint)" : racing ? "Fly through the orange ring to start the clock" : final != nil ? self.dare.flatMap { $0.level == .easy ? nil : "Runway \($0.runway): " + $0.words(metric: self.opts.units == "metric") } ?? "Land on \(final!.at.strip.airport.isEmpty ? "runway" : final!.at.strip.airport) \(final!.at.number). Aim for the painted blocks" : beside != nil ? "\(beside!.name) is just ahead" : p.name, 4.5) }
                    if !self.lateNote.isEmpty { self.say(self.lateNote, 7); self.lateNote = "" }
                }
            }
        }
    }

    private func updateLoading() {
        guard let done = loadDone else { return }
        if let p = plane { airfields.update(lon: local.lon, lat: local.lat, heading: p.attitude(local).heading) }
        let t = globe.now - loadStart, left = photoreal ? photo.pending : globe.pending + city.due * 8
        if photoreal {
            photo.settle(lon: local.lon, lat: local.lat, quick: true)
            if t > 25 && !photo.covered { photo.giveUp("nothing arrived for this place") }
        }
        if wasPhoto && !photoreal { fellBack(); loadStart = globe.now; loadPeak = 1; loadCalm = 0; loadingText = "Loading satellite imagery"; return }
        loadPeak = max(loadPeak, left)
        progress = max(progress, 0.1 + 0.9 * max(1 - Double(left) / Double(loadPeak), min(0.9, t / 9)))
        loadCalm = (left == 0 && t > 0.3) || (t > 0.8 && Double(left) < Double(loadPeak) * 0.08) ? loadCalm + 1 : 0
        if photoreal ? (photo.ready && (loadCalm > 5 || t > 12)) || (photo.covered && t > 16) : loadCalm > 5 || t > 9 {
            loadDone = nil
            if photoreal, plane!.onGround, let g = surface(lon: local.lon, lat: local.lat, below: local.alt + 5) { plane!.pos += local.up * (g + plane!.spec.gearHeight - local.alt); local = Local(plane!.pos); env.alt = local.alt; env.ground = g; aimCamera(0) }
            if globe.drawn.isEmpty && !photoreal { present(.error, "Could not load this place", "Skybound streams its imagery and terrain, so it needs an internet connection, or a place saved under Offline areas.") } else { done() }
        }
    }

    private var wasPhoto = false, lateNote = ""
    private func fellBack() { wasPhoto = false; if case .failed(let why) = photo.state { lateNote = "Google 3D is off: \(why)"; say(lateNote, 7) } }

    /// Rings follow low ground: each step samples several headings and takes the lowest, so courses run along valleys.
    private func makeCourse(_ p: Place, _ spec: Spec, count: Int = 12) async -> [Ring] {
        let jet = spec.vmax > 150, gap = jet ? spec.cruise * 15 : 1300, clear = jet ? 260.0 : 130, radius = jet ? 110.0 : 60, most = 34.0
        var lon = p.lon, lat = p.lat, hdg = p.hdg
        var pts: [(lon: Double, lat: Double, min: Double, h: Double)] = []
        for i in 0..<count {
            let turns = i > 0 ? [-most, -most / 2, 0, most / 2, most] : [0]
            let probes = turns.flatMap { t in [0.35, 0.7, 1, 1.5].map { Earth.move(lon, lat, heading: hdg + t, by: gap * $0 * (i > 0 ? 1 : 1.3)) } }
            let h = await globe.sample(probes, level: 12)
            var pickd = 0, cost = Double.infinity
            for (k, t) in turns.enumerated() {
                let a = h[k * 4], b = h[k * 4 + 1], c = h[k * 4 + 2], ahead = h[k * 4 + 3], winding = sin(Double(i) * 1.7 + p.lat * 3) * t * 0.6
                let v = max(a, b, c) + c * 0.6 + ahead * 0.5 + winding
                if v < cost { cost = v; pickd = k }
            }
            hdg += turns[pickd]
            (lon, lat) = probes[pickd * 4 + 2]
            pts.append((lon, lat, h[pickd * 4..<pickd * 4 + 3].max()! + clear, h[pickd * 4 + 2] + clear))
        }
        // Clear the ground on both sides of each ring, then limit climbs and dives between rings.
        let grade = jet ? 0.14 : 0.11
        for i in 0..<count { pts[i].h = max(pts[i].h, pts[i].min, i + 1 < count ? pts[i + 1].min : 0) }
        for i in stride(from: count - 2, through: 0, by: -1) { pts[i].h = max(pts[i].h, pts[i + 1].h - gap * grade) }
        for i in 1..<count { pts[i].h = max(pts[i].h, pts[i - 1].h - gap * grade) }
        // Check every leg closely for ridges between the rings, and lift both ends over any that come too near.
        let steps = 24
        let along = (0..<count - 1).flatMap { i in (0...steps).map { k -> (Double, Double) in let t = Double(k) / Double(steps); return (pts[i].lon + (pts[i + 1].lon - pts[i].lon) * t, pts[i].lat + (pts[i + 1].lat - pts[i].lat) * t) } }
        let under = await globe.sample(along, level: 13)
        // Clear the rooftops across the full width of the rings too.
        let wide = (0..<count - 1).flatMap { i in (0...steps).flatMap { k -> [(Double, Double)] in
            let p = along[i * (steps + 1) + k], hdg = atan2((pts[i + 1].lon - pts[i].lon) * cos(p.1 * rad), pts[i + 1].lat - pts[i].lat) / rad
            return [p] + [radius, radius * 2.5].flatMap { [Earth.move(p.0, p.1, heading: hdg + 90, by: $0), Earth.move(p.0, p.1, heading: hdg - 90, by: $0)] } } } // and beside them, for wide turns
        let roofs = opts.buildings ? await city.roofs(wide) : []
        for i in 0..<count - 1 {
            let climb = roofs.isEmpty ? 0 : (0...steps).map { k -> Double in let t = Double(k) / Double(steps), j = (i * (steps + 1) + k) * 5; return ((roofs[j..<j + 5].compactMap { $0 }.max() ?? -1e4) + radius + 40) - (pts[i].h + (pts[i + 1].h - pts[i].h) * t) }.max()!
            if climb > 0 { pts[i].h += climb; pts[i + 1].h += climb }
            let short = (0...steps).map { k -> Double in let t = Double(k) / Double(steps); return under[i * (steps + 1) + k] + clear * 0.75 - (pts[i].h + (pts[i + 1].h - pts[i].h) * t) }.max()!
            if short > 0 { pts[i].h += short; pts[i + 1].h += short }
        }
        let pos = pts.map { Earth.ecef(lon: $0.lon, lat: $0.lat, h: $0.h) }
        return (0..<count).map { i in
            let dir = normalize(pos[min(i + 1, count - 1)] - pos[max(i - 1, 0)]), side = normalize(cross(dir, Local(pos[i]).up))
            return Ring(pos: pos[i], dir: dir, up: cross(side, dir), radius: radius, lon: pts[i].lon, lat: pts[i].lat)
        }
    }

    private func simulate(_ dt: Double) {
        readInput(dt)
        if let f = autopilot { stick = f(self) } else if auto { if plane!.onGround { stopAuto(); say("Autopilot off, you have control", 2.5) } else { stick = Autopilot.fly(self) } }
        local = Local(plane!.pos)
        env.up = local.up; env.alt = local.alt
        let agl = env.alt - (env.ground ?? 0)
        env.wind = windNow(agl, env.alt); env.grip = falls?.grip(env.ground ?? env.alt) ?? 1
        if agl < 1500 { globe.keepGround(lon: local.lon, lat: local.lat, level: 14) }
        if photoreal { photo.settle(lon: local.lon, lat: local.lat, quick: false) } else if wasPhoto { fellBack(); lateNote = "" }
        if let g = surface(lon: local.lon, lat: local.lat, below: local.alt) {
            env.ground = g
            let flat = reject(plane!.vel, local.up), v = length(flat), dir = v > 2 && dot(flat, plane!.f) > 0 ? flat / v : normalize(reject(plane!.f, local.up)), reach = clamp(v * 0.12, 12, 40)
            let ahead = Earth.geodetic(plane!.pos + dir * reach)
            env.slope = surface(lon: ahead.lon, lat: ahead.lat, below: local.alt).map { ($0 - g) / reach } ?? 0
            // The elevation data has bumps of a few metres that real runways and plains do not.
            if agl < 40, abs(env.slope) > 0.01, v > 20 {
                let along = (-2...5).compactMap { i -> Double? in let q = Earth.geodetic(plane!.pos + dir * (Double(i) * 40)); return surface(lon: q.lon, lat: q.lat, below: local.alt + 30) }
                if along.count == 8, let k = plainSlope(along, step: 40) { env.slope = k }
            }
            if agl < 60, airfields.onRunway(SIMD2(local.lon, local.lat)) { env.slope = clamp(env.slope, -0.02, 0.02) }
            else if agl < 60, abs(env.slope) > 0.12, airfields.close(SIMD2(local.lon, local.lat), plane!.onGround ? 1500 : 250) { env.slope = clamp(env.slope, -0.12, 0.12) }
        }
        let before = plane!.pos
        plane!.touchdown = nil; plane!.tailStrike = false; plane!.endless = !opts.fuel || race != nil || lesson != nil || mission?.kind == .glide
        var t = dt
        plane!.tame = auto || autoLanding // the autopilot was taught to fly an aircraft that obeys the air
        while t > 1e-6 && plane!.crashed == nil { plane!.step(stick, min(Self.dt, t), &env, assist: opts.assist || lesson != nil); t -= Self.dt }
        if plane!.crashed == nil { // nose, tail and both wings, at every few metres flown
            let p = plane!, span = p.right * (p.spec.length * 0.45), nose = p.f * (p.spec.length * 0.45), path = p.pos - before, n = max(1, Int(length(path) / 6))
            let slow = p.onGround && length(p.vel) < Self.taxiing // wings reach over whatever is beside a taxiway, and the nose stops at a wall
            if slow {
                let back = dot(p.vel, p.f) < -0.1, tip = back ? -nose : nose // whichever end goes first
                if photoreal ? photo.wall(before + tip, p.pos + tip) : city.hits(p.pos) || city.hits(p.pos + tip) { nudge(before, back) }
            } else if photoreal { // the same points, checked against the walls in Google's shapes
                let old = before - p.pos
                if [D3.zero, nose, span, -span].contains(where: { photo.wall(p.pos + $0 + old, p.pos + $0) }) { plane!.crashed = "You hit something solid" }
            } else { for i in 1...n { let q = before + path * (Double(i) / Double(n)); if city.hits(q) || city.hits(q + nose) || city.hits(q + span) || city.hits(q - span) { plane!.crashed = "You hit a building"; plane!.pos = q; break } } }
        }
        if plane!.crashed == nil, !boats.craft.isEmpty { let p = plane!, nose = p.f * (p.spec.length * 0.45), span = p.right * (p.spec.length * 0.45); if [D3.zero, nose, -nose, span, -span].contains(where: { boats.hits(p.pos + $0) }) { plane!.crashed = "You hit a boat" } }
        // Wheels hold nothing up on a lake or the sea. Runways and piers built out over the water do.
        if plane!.crashed == nil, plane!.onGround, !airfields.onRunway(SIMD2(local.lon, local.lat)), Self.afloat(SIMD2(local.lon, local.lat), { globe.masks.water(lon: $0.x, lat: $0.y) }) { plane!.crashed = "You went into the water"; plane!.touchdown = nil }
        if let sink = plane!.touchdown {
            sound.thump(false); sound.screech(sink); Pad.rumble(0.25 + sink * 0.2, 0.25)
            let fpm = sink * 196.85
            say("\(fpm < 120 ? "Very smooth landing" : sink <= Landing.gentle ? "Smooth landing" : fpm < 600 ? "Firm landing" : "Hard landing"), \(opts.units == "metric" ? String(format: "%.1f m/s", sink) : "\(Int(fpm.rounded())) fpm")", 3.5)
        }
        if !toldTaxi, plane!.onGround, plane!.airTime > 5, length(plane!.vel) < 14, mission == nil, lesson == nil, !pick.landing { toldTaxi = true; say("To taxi, tap \(control("W", "RT")). \(control("A and D", "LB and RB")) steer, \(control("S", "LT")) slows down and backs up", 7) }
        fuelUp(dt)
        Perf.time("guide") { updateGuide() }
        if plane!.crashed == nil { tape.record(plane!, dt); if !plane!.onGround { let p = plane!; leg?.fly(SIMD2(local.lon, local.lat), dt, Style.Now(night: scene.light == .night, height: env.alt, agl: env.alt - (env.ground ?? 0), mach: length(p.vel) / Aircraft.sound(env.alt), hand: !auto, turbo: p.boost > 0.5, g: p.g), real: dt / Double(rush)) } }
        judge(); if mode != .fly { return }
        if race != nil { checkRing(before, plane!.pos, dt) } else if !pick.landing, !hurried, lesson == nil { findSights() }
        if mission != nil { follow(dt) }
        teach(dt)
        if mode != .fly { return }
        let p = plane!, over = env.alt - (env.ground ?? 0) - p.spec.gearHeight
        voice.heights(over, sinking: !p.onGround && dot(p.vel, local.up) < -0.3 && p.airTime > 2, metric: opts.units == "metric")
        if p.stall && !p.onGround && over > 30 { buffet += dt; if buffet > 0.5 { buffet = -1; Pad.rumble(0.3, 0.2) } } else { buffet = 0 } // a real stall, not the last moments of a landing
        if rush > 4 || hurried { traffic.clear() } else if opts.traffic, race == nil, lesson == nil {
            traffic.update(dt, here: local, pos: p.pos, eye: scene.camera, strips: airfields.strips, keep: Traffic.kept(airfields.strips, here: SIMD2(local.lon, local.lat), agl: p.onGround ? 0 : over, guide: guide?.strip, goal: mission?.goal?.at)) { surface(lon: $0.x, lat: $0.y) }
            if p.onGround, length(p.vel) < Self.taxiing { // taxiing: stop short of one in the way. One that comes too close by itself does no harm
                let back = dot(p.vel, p.f) < -0.1, tip = p.pos + p.f * (p.spec.length * (back ? -0.45 : 0.45)), way = p.f * (back ? -1 : 1)
                if length(p.vel) > 0.3, traffic.craft.contains(where: { let to = $0.pos - tip; return length(to) < (Spec.kind($0.type) == "prop" ? 6 : 20) && dot(to, way) > 0 }) { nudge(before, back) }
            } else if plane!.crashed == nil, traffic.craft.contains(where: { length($0.pos - p.pos) < (Spec.kind($0.type) == "prop" ? 5 : 14) + p.spec.length * 0.35 }) { plane!.crashed = "You hit another aircraft" }
        }
        if plane!.crashed == nil { meet(before, dt) }
        if plane!.crashed == nil, over < 40, !aprons.parked.isEmpty { bumpParked(before) }
        if plane!.crashed != nil { crash() }
    }

    /// Flying into another player brings both down. Not in the first seconds of a flight or after a pause, nor while skipping ahead or in the tutorial.
    private var solid: Bool { mode == .fly && shield <= 0 && rush == 1 && lesson == nil && plane?.crashed == nil }
    private func meet(_ before: D3, _ dt: Double) {
        guard !friends.all.isEmpty, let p = plane else { shield = max(0, shield - dt); return }
        let now = Friends.now, mine = Friends.Frame(at: p.pos, f: p.f, right: p.right, size: p.spec.length), was = shield; shield = max(0, shield - dt)
        for f in friends.all where f.word.seen && f.silent(now) < 1 {
            let theirs = Friends.Frame(at: f.pos(now), f: f.f, right: cross(f.f, f.u), size: Spec.named(f.word.craft).length)
            if was > 0 { if Friends.clash(mine, theirs, path: .zero, margin: 5) { shield = max(shield, 0.5) }; continue } // still too close to begin
            guard solid, f.word.solid == true, f.word.state == "fly", !(p.onGround && f.word.ground), Friends.clash(mine, theirs, path: p.pos - before - f.word.vel * dt) else { continue }
            hitWhom = String(f.id.prefix(8)); plane!.crashed = "You and \(f.name) flew into each other"; return
        }
    }
    /// The other player's Mac saw the collision first.
    private func struck(_ name: String, _ at: D3) {
        if hitWhom != nil, mode == .crashed { return } // seen here as well
        guard solid, let p = plane, length(p.pos - at) < 300 + length(p.vel) * 1.5 else { return say("\(name) crashed", 3) }
        plane!.crashed = "You and \(name) flew into each other"; crash()
    }

    private func checkRing(_ a: D3, _ b: D3, _ dt: Double) {
        if race!.running { race!.time += dt }
        guard race!.next < race!.rings.count else { return }
        let r = race!.rings[race!.next], da = dot(a - r.pos, r.dir), db = dot(b - r.pos, r.dir)
        guard da < 0, db >= 0 else { return }
        let miss = length(a + (b - a) * (da / (da - db)) - r.pos)
        if miss > r.radius * 14 { return } // somewhere else entirely
        if miss < r.radius { sound.chime(race!.next == race!.rings.count - 1 ? [660, 880, 1320] : [780, 1170]); if race!.next > 0 && miss < r.radius * 0.25 { say("Dead centre") } }
        else if race!.running { race!.time += 10; race!.penalty += 10; sound.chime([240, 180]); say("Missed, +10 seconds") }
        else { say("Missed the start ring. Press \(control("R", "Back")) to restart", 3); return }
        race!.running = true; race!.next += 1
        guard race!.next == race!.rings.count, let done = race else { return }
        race!.running = false
        let old = best[done.key], record = old == nil || done.time < old!
        if record { best[done.key] = done.time; save(best, "best") }
        present(.finished, formatTime(done.time), (record ? old.map { "New best. You beat \(formatTime($0))." } ?? "First time on the board." : "Your best is \(formatTime(old!)).") + (done.penalty > 0 ? "\nIncludes \(Int(done.penalty)) seconds of penalties." : ""))
    }

    // MARK: missions, the rest of which is in Quest.swift

    func begin(_ m: Mission) { usual = pick; mission = m; pick = Pick(place: pick.place, aircraft: m.aircraft, light: m.light, sky: m.sky, wind: m.wind) }
    func step(_ f: (inout Progress) -> Void) { f(&quest) }
    func note(_ key: String, _ v: Double) { best[key] = v; save(best, "best") }
    func keepRoutes() { save(planner.recent, "routes") }
    func stopAuto() { auto = false; holding = nil; nearing = false; yours = false; plane?.airbrake = false }
    func finish(_ m: Mission, _ n: Int, _ title: String, _ text: String) {
        if m.kind == .route && carried { discardSaved() } // another flight put away earlier stays
        stars = n; if Double(n) > best[m.starKey] ?? 0 { note(m.starKey, Double(n)) }
        sound.chime(n == 3 ? [660, 880, 1320] : n > 0 ? [520, 660] : [240, 180]); present(.finished, title, text)
    }
    func aimed(_ at: D3) -> HudData.Target { let p = onScreen(at); return HudData.Target(x: Double(p.x), y: Double(p.y), z: Double(p.z), dist: length(at - scene.camera.pos), size: 0) }

    /// Adds a famous place to the collection when you fly close to it.
    private func findSights() {
        guard globe.now > sightDue else { return }
        sightDue = globe.now + 0.4; let here = SIMD2(local.lon, local.lat)
        func far(_ s: Sight) -> Double { Strip.metres(SIMD2(s.lon, s.lat), here) }
        sightsNear = Sight.all.filter { abs($0.lat - here.y) < 0.4 && far($0) < 30_000 }.sorted { far($0) < far($1) }
        for s in sightsNear where best[s.key] == nil && far(s) < s.near && env.alt - (env.ground ?? 0) < 2500 {
            best[s.key] = 1; save(best, "best"); if mission == nil { sound.chime([660, 990, 1320]); say("Found \(s.name), \(found) of \(Sight.all.count)", 4) }; return
        }
    }
    var found: Int { Sight.all.filter { best[$0.key] != nil }.count }
    /// Starts a flight towards a sight.
    func fly(to s: Sight) {
        Task { let p = await s.start(globe); await MainActor.run { showSights = false; short = nil; custom = p; pick.place = "custom"; pick.race = false; pick.landing = false; pick.runway = false; placeChanged(); startFlight() } }
    }

    static let taxiing = 25.0 // metres a second
    /// Parked aircraft and their vehicles are solid: taxiing stops short of them, and anything faster ends badly.
    private func bumpParked(_ before: D3) {
        let p = plane!, nose = p.f * (p.spec.length * 0.45), span = p.right * (p.spec.length * 0.42), low = p.u * (0.4 - p.spec.gearHeight * 0.5)
        if p.onGround, length(p.vel) < Self.taxiing { let back = dot(p.vel, p.f) < -0.1; if length(p.vel) > 0.3, aprons.hits(p.pos + (back ? -nose : nose) + low) { nudge(before, back) }; return }
        if [low, nose + low, -nose, span, -span].contains(where: { aprons.hits(p.pos + $0) }) { plane!.crashed = "You hit something parked here" }
    }
    /// Loads, places and gathers what stands on the ground at the airports around this eye.
    private func ground(at eye: D3) {
        scene.parked = []; scene.towers = []; scene.pools = []
        guard grass else { aprons.clear(); return }
        if globe.now > portsDue { portsDue = globe.now + 0.5; portsNear = Airport.grouped(airfields.strips) }
        Perf.time("aprons") {
            aprons.update(portsNear, here: SIMD2(local.lon, local.lat), now: globe.now) { globe.ground(lon: $0.x, lat: $0.y) }
            aprons.gather(eye, night: dark, dull: scene.dull > 0.3)
        }
        if opts.traffic { scene.parked = aprons.parked }; scene.towers = aprons.towers; scene.pools = aprons.pools; scene.standing = opts.traffic ? aprons.version : -1
    }
    /// Open water here and ten metres to every side, so that the edge of the map's shoreline does not count against you.
    static func afloat(_ p: SIMD2<Double>, _ water: (SIMD2<Double>) -> UInt8?) -> Bool {
        [(0.0, 0.0), (0, 10), (90, 10), (180, 10), (270, 10)].allSatisfy { way, far in let q = Earth.move(p.x, p.y, heading: way, by: far); return (water(SIMD2(q.0, q.1)) ?? 0) > 64 }
    }
    /// Stops a slow aircraft at a wall, and rolls it back a little so that there is room to turn away.
    private func nudge(_ before: D3, _ backing: Bool) {
        let up = local.up, back = normalize(reject(plane!.f, up)) * (backing ? 1 : -1)
        plane!.pos = before + back * 0.05; plane!.vel = back * 2
        if scene.time - nudged > 2 { sound.thump(false); Pad.rumble(0.4, 0.2); say(backing ? "Something is behind you" : "Something is in the way. Turn, or let go and hold \(control("S", "LT")) to back up", 3) }
        nudged = scene.time
    }
    private var nudged = -10.0
    private func crash() {
        sound.thump(true); Pad.rumble(1, 0.7); flash = scene.light == .night ? 0.3 : 0.85; fireTime = 0; mode = .crashed; wreckAngle = nil
        let why = plane!.crashed!, id = flight
        endLeg(crashed: true)
        shownAt = globe.now + 1.3
        shown = { [weak self] in if let s = self, s.mode == .crashed, s.flight == id { s.present(.crashed, why, s.lesson != nil ? "It happens to everyone. Restart, and you carry on from the same step once you are up again." : s.pick.runway || s.mission != nil ? "" : "Watch the height above ground next to the altitude tape.") } }
    }

    /// The colour of a flame as it cools from yellow through orange to soot, or of smoke, which is as light as the day is and glows a little from the fire below. t: 0 when new, 1 when gone.
    static func flame(_ t: Float, hot: Bool, day: Float, lit: Float) -> F4 {
        let grey = (0.12 + 0.35 * t) * day, smoke = F3(grey, grey * 0.94, grey * 0.9) + F3(0.55, 0.19, 0.05) * (lit * (1 - t))
        guard hot else { return F4(smoke, 0.7 * (1 - t)) }
        let heat = (1 - t) * (1 - t), fire = F3(3.6 * heat, 1.9 * pow(heat, 1.35), 0.4 * pow(heat, 2.2)) * (0.55 + 0.45 * min(day, 1))
        return F4(fire + smoke * (1 - heat), 0.85 * pow(1 - t, 1.6))
    }
    private func burn(_ dt: Double) {
        guard fireTime < 9, let p = plane else { return }
        fireTime += dt
        func spawn(_ hot: Bool) {
            var d = D3(.random(in: -1...1), .random(in: -1...1), .random(in: -1...1)); d = normalize(d + local.up * 0.9)
            let speed = hot ? 24 * pow(Double.random(in: 0...1), 1.6) : .random(in: 4...14), life = Double.random(in: hot ? 0.5...1.4 : 2...5)
            let at: D3 = p.pos + local.up * 3 + d * 3
            fire.append((at, d * speed, 0, life, hot ? 7 : 6, hot))
        }
        if fireTime < 0.7 { for _ in 0..<max(1, Int(160 * dt)) { spawn(true) } }
        if fireTime < 4, Double.random(in: 0...1) < 45 * dt { spawn(false) }
        for i in fire.indices { fire[i].age += dt; fire[i].pos += (fire[i].vel + (fire[i].hot ? .zero : local.up * 5)) * dt; fire[i].vel *= exp(-dt * 0.8) }
        fire.removeAll { $0.age > $0.life }
    }

    /// White wisps behind the aircraft: off the wingtips in hard turns, from the engines in thin cold air, and tyre smoke.
    private func wisps(_ dt: Double, _ p: Aircraft) {
        for i in trail.indices { trail[i].age += dt; trail[i].pos += trail[i].vel * dt; trail[i].vel *= exp(-dt * 1.5) }
        trail.removeAll { $0.age > $0.life }
        let step = length(p.pos - trailLast), jet = p.spec.id != "prop"
        defer { trailLast = p.pos }
        guard step > 0, step < 200, let w = renderer.wings(p.spec.look) else { return }
        let v = length(p.vel), wet = falls.map { $0.grip(env.ground ?? 0) < 0.95 } ?? false // spray or snow thrown up by the wheels
        tyres(dt, p, w, dry: !wet)
        if p.onGround, v > 18, wet, trail.count < 700 { let k = clamp((v - 18) / 40, 0, 1); sprayOwed += dt * (30 + 50 * k); while sprayOwed > 1 { sprayOwed -= 1; let s: Double = Bool.random() ? 1 : -1
            trail.append(Wisp(pos: p.pos - p.u * (p.spec.gearHeight * 0.85) + p.right * (s * Double(w.x) * .random(in: 0.12...0.3)) - p.vel * (dt * .random(in: 0...1)), vel: p.vel * 0.45 + local.up * (.random(in: 1...3.5) * (0.5 + k)) + p.right * (s * .random(in: 1...5)), life: .random(in: 0.5...1.1), size: 0.35 + p.spec.length * 0.02, grow: 4.5, thick: 0.20 * k + 0.05)) } }
        let damp = Vapour.humid(alt: env.alt, clouds: scene.clouds, amount: scene.cloudAmount, base: scene.cloudBase, tall: scene.cloudTall, falling: scene.falling)
        func tip(_ s: Double) -> D3 { p.pos + p.right * (Double(w.x) * s) + p.u * Double(w.y) + p.f * (Double(w.z) - 0.6) }
        vapour.update(dt, left: tip(-1), right: tip(1), g: p.g, most: p.spec.gMax, quick: clamp(p.ias / p.spec.cruise * 1.6 - 0.8, 0, 1), mach: length(p.vel - env.wind) / Aircraft.sound(env.alt), able: Vapour.fast.contains(p.spec.key), flying: !p.onGround, humid: damp)
        let high = jet && env.alt > 7600 && p.power > 0.2, gap = 5.0
        guard high, !p.onGround else { trailOwed = 0; return }
        trailOwed += step
        while trailOwed > gap, trail.count < 850 {
            trailOwed -= gap; let back = p.pos - normalize(p.vel) * trailOwed
            for s in [-1.0, 1] {
                trail.append(Wisp(pos: back + p.right * (Double(w.x) * 0.32 * s) - p.f * (p.spec.length * 0.7), vel: .zero, life: 5, size: 1.5, grow: 4, thick: 0.36))
            }
        }
    }
    /// Smoke off the main wheels as they spin up at touchdown, and a little dust from the brakes. A wet runway gives neither.
    private func tyres(_ dt: Double, _ p: Aircraft, _ w: F3, dry: Bool) {
        let at = renderer.wheel(p.spec.look) ?? F3(w.x * 0.2, Float(-p.spec.gearHeight), 0), big = clamp(p.spec.length / 38, 0.35, 1.5), v = length(p.vel)
        let low: Double = p.spec.gearHeight - 0.25, up = local.up, side = p.right
        func some(_ a: Double, _ b: Double) -> Double { Double.random(in: a...b) }
        func spot(_ s: Double) -> D3 { let x: Double = Double(at.x) * s + some(-0.5, 0.5) * big, z = Double(at.z); return p.pos + side * x + p.f * z - p.u * low }
        if let sink = p.touchdown, dry, v > p.spec.vs * 0.5 { skid = 0.22 + min(sink, 4) * 0.05 } // the wheels take this long to catch up with the ground
        if skid > 0 { skid -= dt
            if p.onGround, trail.count < 700 { for s in [-1.0, 1.0] { for _ in 0..<max(1, Int((130 * dt).rounded())) {
                let from: D3 = spot(s) - p.vel * (dt * some(0, 1)); var drift: D3 = p.vel * some(0.05, 0.22); drift += up * some(0.4, 1.8); drift += side * some(-1, 1)
                trail.append(Wisp(pos: from, vel: drift, life: some(0.9, 2.1), size: 0.55 * big + 0.15, grow: 3.6, thick: 0.30, tint: F3(0.86, 0.89, 0.95)))
            } } }
        }
        guard p.onGround, dry, stick.brake, v > 14, trail.count < 650 else { dustOwed = 0; return }
        dustOwed += dt * 34 * clamp((v - 14) / 35, 0.2, 1)
        while dustOwed > 1 { dustOwed -= 1
            var drift: D3 = p.vel * 0.30; drift += up * some(0.2, 0.9)
            trail.append(Wisp(pos: spot(Bool.random() ? 1 : -1), vel: drift, life: some(0.5, 1.1), size: 0.28 * big + 0.1, grow: 4, thick: 0.10, tint: F3(0.62, 0.52, 0.42))) }
    }

    // MARK: cameras

    func resetCamera() { spot = nil; cam = nil; look = (0, 0, 0) }
    func clearEffects() { trail = []; vapour.clear(); fire = []; fireTime = 9; flash = 0 }
    var sunNow: D3? { sunAt }
    func aimCamera(_ dt: Double) {
        guard let s = plane else { return }
        let L = s.spec.length, l = local
        look.idle += dt
        if !dragging && look.idle > 1.5 { let k = exp(-dt * 3); look.yaw *= k; look.pitch *= k }
        if view == 1 || view == 2 {
            let r = s.right
            let seat = F3(s.spec.eye); nod += (clamp((1 - s.g) * 0.006, -0.03, 0.03) - nod) * (1 - exp(-dt * 9)) // the head sinks a little under g
            var d = s.f, u = s.u, eye = s.pos + s.f * Double(seat.z) + s.u * (Double(seat.y) + nod) - r * Double(seat.x)
            if view == 2 { eye = s.pos + r * (L * 0.95) + s.u * (L * 0.22) - s.f * (L * 0.1); d = normalize(s.pos - eye + s.f * (L * 0.45)) }
            d = rotate(d, u, look.yaw); u = normalize(reject(u, d))
            let side = cross(d, u), tip = -look.pitch - (view == 1 ? 0.075 : 0); d = rotate(d, side, tip); u = rotate(u, side, tip) // the eyes rest a little below the horizon, with the instruments in full view
            scene.camera = Camera(pos: eye, dir: d, up: u, fov: view == 1 ? min(opts.gfx.fov + 14, 100) : opts.gfx.fov)
            return
        }
        if view == 4 { // stand still and watch it go past, then move further along
            let v = max(length(s.vel), 12), dir = length(s.vel) > 5 ? normalize(s.vel) : s.f, past = spot.map { dot(s.pos - $0.eye, dir) } ?? .infinity
            if past > max(v * 2.6, L * 5) || past < -v * 7 {
                let side: Double = -(spot?.side ?? -1), ahead: Double = max(v * 2.2, L * 4), across: D3 = normalize(cross(dir, l.up)) * (side * max(L * 2, v * 0.2))
                var eye = above(s.pos + dir * ahead + across + l.up * (L * 0.15), 2.5)
                for _ in 0..<8 where city.hits(eye) { eye += l.up * 40 }
                spot = (eye, side)
            }
            let to = s.pos - spot!.eye, gap = max(length(to), 1), d = to / gap
            scene.camera = Camera(pos: spot!.eye, dir: d, up: normalize(reject(l.up, d)), fov: clamp(2 * atan(L * 1.5 / (gap * L * 6).squareRoot()) / rad, 16, 55)) // zooms only half as fast as it nears, so it grows coming and shrinks going
            return
        }
        // Follow the flight path rather than the nose, and keep the view mostly upright.
        let along = length(s.vel) > 8 ? normalize(s.f * 0.5 + normalize(s.vel) * 0.5) : s.f
        var c = cam ?? (along, normalize(l.up + s.u * 0.4))
        let k = dt > 0 ? 1 - exp(-dt * 4.5) : 1
        c.f = normalize(c.f + (along - c.f) * k)
        c.u = normalize(c.u + (normalize(l.up + s.u * (abs(dot(c.f, l.up)) > 0.85 ? 4 : 0.45)) - c.u) * k)
        cam = c
        var u = normalize(reject(c.u, c.f)), d = rotate(c.f, u, look.yaw)
        d = rotate(d, cross(d, u), -look.pitch); u = normalize(reject(u, d))
        let far = view == 3, stretch = 1 + 0.22 * clamp(length(s.vel) / s.spec.vmax, 0, 1) + 0.12 * s.boost // it pulls ahead on turbo
        let eye = s.pos - d * (L * (far ? 4.6 : 2) * stretch) + u * (L * (far ? 0.8 : 0.36))
        scene.camera = Camera(pos: above(eye, 2), dir: d, up: u, fov: opts.gfx.fov)
    }
    private func above(_ eye: D3, _ gap: Double) -> D3 {
        let e = Local(eye)
        guard let g = surface(lon: e.lon, lat: e.lat, below: e.alt + 2).map({ max($0, mode == .crashed ? city.roof(lon: e.lon, lat: e.lat) ?? $0 : $0) }), e.alt < g + gap else { return eye }
        return eye + e.up * (g + gap - e.alt)
    }
    private func crashCamera(_ dt: Double) {
        guard let s = plane else { return }
        let L = max(14, s.spec.length)
        if wreckAngle == nil { // start from the side with the most open view
            wreckAngle = stride(from: 0.0, to: 360, by: 30).min { a, b in
                func height(_ h: Double) -> Double { [2.0, 3.5, 5].map { let g = Local(s.pos - local.direction(h) * (L * $0)); return max(surface(lon: g.lon, lat: g.lat) ?? 0, city.roof(lon: g.lon, lat: g.lat) ?? 0) }.max()! }
                return height(a) < height(b)
            }
        }
        let a = wreckAngle! + dt * 4
        wreckAngle = a
        let eye = above(s.pos - local.direction(a) * (L * 5) + local.up * (L * 2.4), 8), d = normalize(s.pos - eye)
        scene.camera = Camera(pos: eye, dir: d, up: normalize(reject(local.up, d)))
    }
    private func menuCamera(_ dt: Double) {
        let p = place
        menuAngle += dt * 2.5
        let base = Local(Earth.ecef(lon: p.lon, lat: p.lat, h: menuGround + 2600)), back = base.direction(menuAngle + p.hdg), d = normalize(back - base.up * 0.3)
        scene.camera = Camera(pos: Earth.ecef(lon: p.lon, lat: p.lat, h: base.alt) - back * 7000, dir: d, up: normalize(reject(base.up, d)))
        scene.anchor = Earth.ecef(lon: p.lon, lat: p.lat, h: 0)
    }

    // MARK: every frame

    /// Keeps the clouds, sea and light with an aircraft that has come a long way, and asks for coarser pictures while time runs fast.
    /// The sun starts where the chosen light has it, then the earth turns, so a long flight goes through the whole day.
    private func turnSun(_ seconds: Double) { if let s = sunAt { sunAt = Renderer.turned(s, seconds * opts.sunRate) } }
    private func shine() {
        let chosen = Light(rawValue: pick.light) ?? .midday
        if mode == .menu { sunAt = nil } else if sunAt == nil, let p = plane { if pick.sky == "live" { sunAt = Renderer.sun(at: Date()) } else { let d = Renderer.sun(chosen, Local(p.pos)); sunAt = chosen == .night ? -d : d } } // at night the picture is lit by a full moon, right across from the sun
        guard let s = sunAt else { scene.sun = nil; scene.light = chosen; scene.moonlit = 1; scene.day = chosen == .midday ? 1 : 0; scene.dusk = 1; scene.lit = chosen == .night ? 1 : 0; scene.after = 0; return }
        let h = dot(s, local.up), night = h < -0.10
        scene.light = night ? .night : h > 0.55 ? .midday : .sunset; scene.sun = night ? -s : s
        scene.moonlit = clamp((-0.10 - h) / 0.09, 0.12, 1); scene.day = clamp((h - 0.42) / 0.25, 0, 1); scene.dusk = clamp((h + 0.10) / 0.16, 0.08, 1)
        scene.lit = Self.lit(h); scene.after = Self.after(h)
    }
    /// The lamps come on as the sun sets, not when the last light has gone. `h` is the sine of the sun's height.
    static func lit(_ h: Double) -> Double { clamp((0.03 - h) / 0.06, 0, 1) }
    /// Twilight: strongest just after sunset, gone when the sun is 14 degrees down.
    static func after(_ h: Double) -> Double { clamp((0.04 - h) / 0.07, 0, 1) * clamp((h + 0.24) / 0.18, 0, 1) }
    private var dark: Bool { scene.lit > 0.5 }
    var message: String { toast.text }
    /// For tests: puts the sun so many degrees above the western horizon.
    func putSun(_ degrees: Double) { sunAt = local.up * sin(degrees * rad) - local.east * cos(degrees * rad) }
    /// Too fast for anything on the ground to matter.
    private var hurried: Bool { plane.map { !$0.onGround && length($0.vel) > 2500 } ?? false }
    private func travel() {
        guard let p = plane else { return }
        if length(p.pos - scene.anchor) > 120_000 { scene.anchor = Earth.ecef(lon: local.lon, lat: local.lat, h: 0); layClouds() }
    }
    private func layClouds() { scene.cloudBase = max(min(env.alt, 3000), (env.ground ?? 0) + 600) + (low ? 450 : 900) }

    /// Jumps along a route to shortly before the next place on it.
    func skip() {
        guard let m = mission, m.kind == .route, let s = plane else { say("Skipping ahead works on planned routes", 2.5); return }
        guard !s.onGround, env.alt - (env.ground ?? 0) > 150 else { say("Take off first, then press \(control("J", "D-pad down")) to skip ahead", 2.5); return }
        let to = m.stops[quest.next], last = quest.next == m.stops.count - 1, keep = last ? 65_000.0 : 20_000, start = SIMD2(local.lon, local.lat); var p = start, gone = 0.0
        while true { let left = Route.metres(p, to.at) - keep; if left < 100 || gone > 4e7 { break }; let d = min(left, 20_000); p = Route.move(p, Route.steer(p, to.at), d); gone += d }
        guard gone > 20_000 else { say("Already close to \(to.name)", 2.5); return }
        let id = flight, was = (auto, haste), v = Route.cruise(m.aircraft, m.length).speed, hdg = Route.steer(p, to.at)
        mode = .loading; progress = 0.03; loadingText = "Skipping ahead"; keys = []; haste = 1; traffic.clear(); sound.quiet()
        Task { [weak self] in
            guard let self else { return }
            let p = p, gone = gone, ground = await self.globe.sample([(p.x, p.y)], level: 10)[0]
            await MainActor.run {
                guard id == self.flight else { return }
                guard self.globe.ground(lon: p.x, lat: p.y) != nil else { self.mode = .fly; if self.opts.sound { self.sound.start() }; self.say("Could not load the way ahead. Try again", 3); return }
                self.step { $0.time += gone / v }; self.turnSun(gone / v)
                self.local = Local(Earth.ecef(lon: p.x, lat: p.y, h: 0))
                let alt = max(self.profile(self.remaining), ground + 900), pos = Earth.ecef(lon: p.x, lat: p.y, h: alt), l = Local(pos), slow = max(s.spec.vs * 1.9, min(v, s.spec.cruise)) / max(exp(-alt / 17_600), 0.4)
                var a = Aircraft(spec: s.spec, pos: pos, f: l.direction(hdg), u: l.up, speed: min(slow, v), throttle: 0.6); a.airTime = 60
                a.fuel = s.spec.range > 0 && self.opts.fuel ? max(0.03, s.fuel - gone / (s.spec.range * 1000)) : 1
                self.plane = a; self.local = l; self.env = Surroundings(up: l.up, alt: alt, ground: ground); self.plane!.vel += self.windNow(alt - ground, alt)
                self.guide = nil; self.guided = nil; self.detour = nil; self.around = (false, 0); self.barred = nil; self.circling = 0; self.backing = false; self.spiral = nil; self.joining = false; self.auto = was.0; self.nearing = false; self.yours = false; self.autoLanding = true; self.autoHeading = hdg
                self.cam = nil; self.stick = Stick(); self.trail = []; self.scene.anchor = Earth.ecef(lon: p.x, lat: p.y, h: 0); self.layClouds(); self.aimCamera(0)
                self.loadStart = self.globe.now; self.loadPeak = 1; self.loadCalm = 0
                self.loadDone = { if self.opts.sound { self.sound.start() }; self.mode = .fly; self.times = []; self.say("\(self.distance(Route.metres(p, to.at))) from \(to.name)", 4) }
            }
        }
    }

    // MARK: rain, snow and lightning

    /// Below the clouds it rains or snows, by how cold it is at this height. Above them it is dry and bright.
    private func precipitate(_ dt: Double) {
        let c = scene.camera, eye = Local(c.pos), moving = mode == .fly || mode == .crashed || mode == .loading
        defer { lastEye = c.pos }
        guard mode != .menu, let w = falls, !hurried else { scene.falling = 0; scene.wet = 0; scene.white = 0; scene.dull = 0; scene.glass = 0; scene.flash = 0; scene.bolt = []; return }
        let below = clamp((scene.cloudBase + 500 - eye.alt) / 500, 0, 1)
        scene.falling = w.falling * below * (0.88 + 0.12 * sin(scene.time * 0.17) * sin(scene.time * 0.071 + 1)); scene.flakes = w.flakes(eye.alt); scene.wet = w.wet; scene.white = w.cover; scene.snowLine = w.line; scene.dull = w.gloom * below
        if moving, dt > 0 {
            let wind = env.wind; scene.rainSpeed = wind - eye.up * 8.5; scene.snowSpeed = wind - eye.up * 1.5
            scene.rainMoved += scene.rainSpeed * dt; scene.snowMoved += scene.snowSpeed * dt
            if let l = lastEye { let v = (c.pos - l) / dt; if length(v) < 3000 { scene.eyeSpeed += (v - scene.eyeSpeed) * min(1, dt * 12) } }
            let v = plane.map { length($0.vel) } ?? 0; scene.glassRun += dt * (v < 12 ? -0.12 : min(v / 45, 2.2)) // gravity pulls the drops down, the air pushes them up
            scene.glass += (scene.falling * (1 - 0.6 * scene.flakes) * clamp(1.15 - v / 500, 0.45, 1) - scene.glass) * min(1, dt * 0.8)
        }
        boltAge += moving ? dt : 0; if moving { boltDue -= dt }
        if w.storm > 0.3, opts.lightning, boltDue < 0, moving, mode != .loading, eye.alt < scene.cloudBase + 6000 { boltDue = .random(in: 4...13); strike() }
        let t = boltAge, first: Double = min(1, t / 0.02) * exp(-t * 13), second: Double = t > 0.17 ? 0.8 * exp((0.17 - t) * 8) : 0
        scene.flash = t > 0.9 ? 0 : first + second; if t > 0.9 { scene.bolt = [] } // struck twice, a sixth of a second apart
    }
    /// Lightning somewhere around, more often where the player is looking.
    func strike(_ far: Double? = nil, aside: Double? = nil) {
        let c = scene.camera, eye = Local(c.pos), ahead: Double = atan2(dot(c.dir, eye.east), dot(c.dir, eye.north)) / rad, far = far ?? Double.random(in: 2200...13_000)
        let anywhere = Double.random(in: 0...360), infront = Double.random(in: -28...28), hdg: Double = ahead + (aside ?? (Double.random(in: 0...1) < 0.65 ? infront : anywhere))
        let p = Earth.move(eye.lon, eye.lat, heading: hdg, by: far), foot = Earth.ecef(lon: p.0, lat: p.1, h: globe.ground(lon: p.0, lat: p.1) ?? env.ground ?? 0), l = Local(foot), high = scene.cloudBase + 250 - l.alt
        guard high > 250 else { return }
        let top = foot + l.up * high + l.direction(.random(in: 0...360)) * (high * 0.25)
        func jag(_ a: D3, _ b: D3, _ wide: Float, _ steps: Int) -> [D3] { // bent in the middle, then each half again
            var pts = [a, b]; var amount = length(b - a) * 0.13
            for _ in 0..<steps {
                var next: [D3] = []
                for (p, q) in zip(pts, pts.dropFirst()) { let x = Double.random(in: -1...1), y = Double.random(in: -1...1), z = Double.random(in: -0.4...0.4), off: D3 = l.east * x + l.north * y + l.up * z; next.append(p); next.append((p + q) * 0.5 + off * amount) }
                pts = next + [b]; amount *= 0.52
            }
            for (p, q) in zip(pts, pts.dropFirst()) { scene.bolt.append((p, q, wide)) }; return pts
        }
        scene.bolt = []; let trunk = jag(top, foot, 1.3, 6)
        for _ in 0..<5 { let i = Int.random(in: 6...40), from = trunk[i], drop = dot(from - foot, l.up) * .random(in: 0.25...0.7); _ = jag(from, from - l.up * drop + l.direction(.random(in: 0...360)) * (drop * .random(in: 0.5...1.0)), 0.45, 4) }
        scene.boltAt = foot + l.up * (high * 0.8); boltAge = 0; sound.thunder(length(foot - c.pos))
    }

    /// Moves the game on by dt and returns what to draw.
    func frame(_ dt: Double) -> Scene {
        readPad()
        scene.time += dt
        if let f = shown, globe.now > shownAt { shown = nil; f() }
        switch mode {
        case .menu: globe.detail = sharp; menuCamera(dt)
        case .loading: globe.detail = sharp; if plane != nil { askWeather() }; updateLoading()
        case .fly:
            globe.detail = sharp * (rush > 64 ? 8 : rush > 16 ? 5 : rush > 4 ? 3 : 1)
            if !auto { haste = 1 } else if nearing { haste = 1 }
            let fast = rush, all = dt * Double(fast), n = fast <= 4 ? fast : clamp(Int(all / 0.05) + 1, 1, 96), each = all / Double(n) // high up in cruise, longer steps do
            turnSun(all); askWeather(); if let w = coming, let l = live { live = l.towards(w, 1 - exp(-dt / 12)); wearWeather() } // a new wind comes in slowly
            for i in 0..<n where mode == .fly { if i > 0 || n > 4 { scene.time += each - (i == 0 ? dt : 0) }; simulate(each) }
            if mode == .fly { feel(all); aimCamera(min(all, 1)); tremble(); travel() }
        case .crashed: burn(dt); crashCamera(dt)
        case .replay: globe.detail = sharp; replayFrame(dt)
        case .photo: globe.detail = sharp; photoCamera()
        default: if dragging { aimCamera(dt) }
        }
        if let c = spy?(self) { scene.camera = c }
        flash = max(0, flash - dt * 1.2)
        let moving = mode == .fly || (mode == .replay && showing?.playing == true)
        if let p = plane { if moving { scene.spin = (scene.spin + dt * (12 + 60 * p.power)).truncatingRemainder(dividingBy: 2 * .pi) }; 
            if view == 4, let eye = spot?.eye { // engine note rises as it comes and falls as it goes
                let to = eye - p.pos, gap = max(length(to), 1), near = Float(clamp(p.spec.length * 6 / gap, 0.12, 1))
                sound.update(p, active: moving, pitch: Float(clamp(340 / max(60, 340 - dot(p.vel, to / gap)), 0.55, 1.8)), loud: near, rain: Float(scene.falling * (1 - scene.flakes)))
            } else { sound.update(p, active: moving, rain: Float(scene.falling * (1 - scene.flakes)), low: p.onGround ? 0 : Float(clamp(1 - (env.alt - (env.ground ?? -1e4) - p.spec.gearHeight) / 25, 0, 1))) } }
        scene.plane = mode == .photo ? (showing?.inside == true ? nil : plane) : mode == .menu || mode == .crashed || plane?.crashed != nil || view == 1 ? nil : plane
        scene.planeType = plane?.spec.look ?? "prop"; scene.engine = mission?.kind != .glide; scene.cockpit = mode == .photo ? showing?.inside == true : view == 1 && (mode == .fly || mode == .paused || mode == .finished || mode == .replay) && plane?.crashed == nil
        scene.rings = race?.rings ?? []; scene.nextRing = race?.next ?? 0
        if mode == .menu { scene.rings = [] }
        scene.clouds = opts.clouds && mode != .menu && skyNow != "clear"
        globe.finest = hurried || rush > 16 ? clamp(Int(log2(4e7 / (length(plane!.vel) * Double(rush)) / 0.25)), 6, 15) : 19 // a square should last long enough to be worth loading
        shine(); precipitate(dt)
        scene.photoreal = photoreal; scene.pilot = mode == .menu ? nil : plane
        if scene.cockpit { scene.readout = readout() }
        scene.lamps = mode == .menu || mode == .loading ? [] : lamps(); if scene.lamps.isEmpty { scene.runwayLamps = 0 }
        friends.tell(report()); friends.turn(dt); if globe.now > matesDue { listMates() }
        scene.others = mode == .menu || mode == .loading || mode == .replay ? [] : traffic.craft + flock() // traffic is not recorded
        if !scene.others.isEmpty { scene.lamps += Traffic.lamps(scene.others, night: dark, time: scene.time) { renderer.wings($0) } }
        if opts.traffic, !photoreal, mode != .menu, mode != .loading, env.alt - (env.ground ?? 0) < 7000 {
            Perf.time("boats") { boats.update(eye: scene.camera, lon: local.lon, lat: local.lat, time: scene.time) { globe.ground(lon: $0.x, lat: $0.y) } }
            if dark { scene.lamps += boats.lamps(scene.camera.pos) }
        } else { boats.clear() }
        scene.boats = boats.craft
        ground(at: scene.camera.pos)
        scene.ground = mode == .menu ? menuGround : env.ground ?? 0
        if moving, hurried { trail = []; vapour.clear() } else if moving, let p = plane { wisps(dt, p) } else if mode == .menu || mode == .loading { trail = []; vapour.clear() }
        scene.ribbons = plane.map { vapour.ribbons(scene.camera.pos, length: $0.spec.length, light: scene.pale) } ?? []; scene.cone = vapour.coneStrength
        let glow: Float = dark ? 0.07 : Float((1.6 + scene.day) * scene.dusk * (1 - 0.6 * scene.dull))
        var cars: [(pos: D3, size: Float, color: F4)] = []; scene.vehicles = []
        if opts.traffic, !photoreal, mode != .menu, mode != .loading, env.alt - (env.ground ?? 0) < 6000 {
            let c = scene.camera; func high(_ p: SIMD2<Double>) -> Double? { globe.ground(lon: p.x, lat: p.y) }
            if dark { scene.lamps += Perf.time("cars") { roads.lamps(eye: c.pos, look: c.dir, lon: local.lon, lat: local.lat, time: scene.time, height: high) } }
            else { cars = Perf.time("cars") { roads.dots(eye: c.pos, look: c.dir, lon: local.lon, lat: local.lat, time: scene.time, glow: glow, height: high) } }
            scene.vehicles = Perf.time("cars") { roads.bodies(eye: c.pos, look: c.dir, time: scene.time) }
        }
        scene.puffs = cars + (scene.others.isEmpty ? [] : traffic.trails(glow)) + trail.map { p in let t = p.age / p.life; return (p.pos, Float(p.size * (1 + p.grow * t)), F4(p.tint * glow, Float(p.thick * (1 - t) * min(1, p.age * 45)))) } + (fire.filter { !$0.hot } + fire.filter { $0.hot }).map { p in // flames over smoke, or a dark hole shows in their middle
            let t = Float(p.age / p.life), s = Float(p.size) * (1 + t * (p.hot ? 1.6 : 3))
            return (p.pos, s, Self.flame(t, hot: p.hot, day: Float(glow), lit: Float(exp(-fireTime * 1.6))))
        }
        let show = (mode == .fly || mode == .paused || mode == .finished) && !hudHidden && plane != nil
        let left = toast.until - globe.now
        scene.hud = hud.draw(show ? instruments() : nil, width: viewSize.x, height: viewSize.y, scale: scale, google: scene.photoreal, credit: mode == .menu ? "" : scene.photoreal ? photo.credit : (globe.usedSaved ? Offline.credit : globe.credit(local.lon, local.lat)) + "  ·  " + Globe.elevationCredit + "  ·  " + City.credit + (pick.sky == "live" ? "  ·  " + Weather.credit : ""),
                             toast: left > 0 && mode != .loading && mode != .menu ? (toast.text, min(1, left * 4)) : nil, flash: flash)
        return scene
    }

    /// What the instruments in the cockpit show.
    private func readout() -> Readout {
        var r = Readout(); guard let s = plane else { return r }
        let a = s.attitude(local), kt = 1.94384, v = length(s.vel), here = SIMD2(local.lon, local.lat)
        r.ias = s.ias * kt; r.tas = length(s.vel - env.wind) * kt; r.mach = length(s.vel - env.wind) / Aircraft.sound(env.alt); r.alt = env.alt * 3.28084; r.agl = max(0, env.alt - (env.ground ?? 0) - s.spec.gearHeight) * 3.28084; r.climb = s.onGround ? 0 : dot(s.vel, local.up) * 196.85
        r.pitch = a.pitch; r.bank = a.bank; r.heading = a.heading; r.power = s.power; r.fuel = s.fuel; r.g = s.onGround ? 1 : s.g; r.gear = s.gearPos; r.flaps = s.flapPos; r.boost = s.boost; r.stall = s.stall; r.auto = auto; r.fixedGear = s.spec.gearFixed; r.prop = s.spec.id == "prop"
        r.vs = s.spec.vs * kt; r.vmax = s.spec.vmax * kt; r.time = scene.time; r.left = s.spec.range > 0 && !s.endless ? s.fuel * s.spec.tank / Spec.flow(max(s.power, 0.05), s.boost, exp(-env.alt / 8800), s.spec.climb) * v / 1000 : 0; r.lon = here.x; r.lat = here.y
        let w = env.wind; r.wind = length(w); if r.wind > 0.3 { r.windFrom = (atan2(-dot(w, local.east), -dot(w, local.north)) / rad + 360).truncatingRemainder(dividingBy: 360) }
        r.fields = ahead.prefix(4).map { q in Readout.Spot(turn: Airport.off(Strip.bearing(here, q.at), a.heading), km: Strip.metres(here, q.at) / 1000, name: q.name.isEmpty ? "Airfield" : q.name, chosen: guided.map { Strip.metres($0, q.at) < 1500 } ?? false) }
        r.craft = scene.others.compactMap { c in let l = Local(c.pos), at = SIMD2(l.lon, l.lat), d = Strip.metres(here, at); return d > 74_000 || d < 30 ? nil : Readout.Spot(turn: Airport.off(Strip.bearing(here, at), a.heading), km: d / 1000, name: "", chosen: false, up: l.alt - env.alt) }
        return r
    }

    /// Runway lights near here, and those on the aircraft.
    private func lamps() -> [Lamp] {
        let night = dark, here = SIMD2(local.lon, local.lat)
        var out = runwayLights.lamps(airfields.strips, here: here, eye: scene.camera.pos, night: night, dull: scene.dull > 0.3, now: globe.now, guide: guide) { surface(lon: $0.x, lat: $0.y) }
        scene.runwayLamps = out.count
        if grass { out += aprons.lamps(scene.camera.pos, night: night, dull: scene.dull > 0.3 || scene.haze > 6, time: scene.time) }
        if let p = scene.plane, let w = renderer.wings(p.spec.look) {
            let t = scene.time, tip = { (s: Double) in p.pos + p.right * (Double(w.x) * s) + p.u * Double(w.y) + p.f * Double(w.z) }, k: Float = night ? 6 : 5
            out.append(Lamp(pos: tip(-1), size: 0.045, color: F4(RunwayLights.red * k, 1.5))); out.append(Lamp(pos: tip(1), size: 0.045, color: F4(RunwayLights.green * k, 1.5)))
            if p.spec.fast, p.spec.shape == nil, p.glow > 0.82 { let big = p.spec.long; for q in p.spec.pipes { out.append(Lamp(pos: p.pos + p.f * q.z + p.u * q.y - p.right * q.x, size: big ? 0.8 : 0.42, color: F4(F3(1.0, 0.55, 0.3) * (night ? 1.6 : 2.6) * Float((p.glow - 0.82) / 0.18), 0.6))) } } // afterburner glow
            if view != 2, t.truncatingRemainder(dividingBy: 1.3) < 0.07 { for s in [-1.0, 1] { out.append(Lamp(pos: tip(s) - p.f * 0.3, size: 0.08, color: F4(RunwayLights.cold * 20, 2.4))) } }
        }
        return out
    }

    private func instruments() -> HudData {
        let s = plane!, a = s.attitude(local), agl = env.alt - (env.ground ?? 0) - s.spec.gearHeight, climb = dot(s.vel, local.up)
        var d = HudData(metric: opts.units == "metric", ias: s.ias, alt: env.alt, agl: agl, climb: climb, heading: a.heading, pitch: a.pitch, bank: a.bank, g: s.onGround ? 1 : s.g, throttle: s.throttle, power: s.power)
        d.plainMap = photoreal; d.kind = s.spec.type.isEmpty ? s.spec.id : s.spec.type
        d.gearFixed = s.spec.gearFixed; d.gearDown = s.gearPos > 0.95; d.gearMoving = s.gearPos > 0.02 && s.gearPos < 0.95
        if s.taxis(stick) { d.taxi = dot(s.vel, s.f) }
        d.flaps = s.flaps; d.brake = stick.brake; d.onGround = s.onGround; d.cockpit = view == 1
        d.pixelsPerDegree = viewSize.x / 2 / tan(scene.camera.fov / 2 * rad) * rad
        d.alpha = s.alpha / rad; d.beta = s.beta / rad; d.lon = local.lon; d.lat = local.lat
        if let m = mission { quest(m, &d) }
        d.card = card(); let guided = lesson == nil || lesson!.step == .land // one thing at a time
        if s.stall { d.warning = "STALL" } else if !s.onGround && climb < -4 && agl / -climb < 5 && s.airTime > 2 { d.warning = "PULL UP" }
        else if !s.onGround && !s.gear && agl < 90 && climb < -1 && s.ias < s.spec.vs * 1.7 { d.warning = "GEAR UP" }
        if s.spec.endless, length(s.vel) > sonic { d.pace = String(format: "Mach %.1f", length(s.vel) / sonic) }
        d.holding = holding != nil; d.yours = auto && yours; d.dim = strain;
        if s.spec.range > 0, !s.endless { d.fuel = s.fuel; let most = s.fuel * s.spec.range * 1000; d.reach = s.burn > 0 && !s.onGround ? min(most * 1.1, s.fuel / s.burn * length(s.vel)) : most } // idling uses next to nothing, but does not get you there
        d.boost = s.boost; d.charge = s.charge; d.auto = auto; d.haste = rush; d.wind = length(steady) > 0.3 ? (atan2(-steady.x, -steady.y) / rad, length(steady)) : nil
        if let r = race {
            d.rings = r.rings; d.nextRing = r.next
            var info = HudData.Race(time: r.time, next: r.next, total: r.rings.count, best: best[r.key])
            if r.next < r.rings.count {
                let ring = r.rings[r.next], c = scene.camera, rel = ring.pos - c.pos, side = normalize(cross(c.dir, c.up)), z = dot(rel, c.dir), dist = length(rel)
                let half: Double = tan(c.fov / 2 * rad), tall: Double = half * viewSize.y / viewSize.x, depth: Double = max(abs(z), 1)
                let x: Double = dot(rel, side) / (depth * half), y: Double = dot(rel, cross(side, c.dir)) / (depth * tall), size: Double = ring.radius / (max(dist, 1) * tall)
                info.target = HudData.Target(x: x, y: y, z: z, dist: dist, size: size)
            }
            d.race = info
        }
        if opts.finder {
            d.strips = airfields.strips
            d.tas = length(s.vel - env.wind); d.mach = d.tas / Aircraft.sound(env.alt)
        d.ports = mission == nil && lesson == nil && dare.map({ $0.level == .easy }) ?? true ? listing(a.heading) : []; d.pad = pad != nil
        }
        if opts.finder || mission != nil || lesson != nil, guided {
            if let g = guide { d.chosen = g.strip; var f = field(g); if let l = dare?.level, l != .easy { f.gates = []; f.touch = nil; if l == .extreme { f.active = false; f.mark = [] } }; d.field = f }
        }
        if d.warning == "PULL UP", let f = d.field, f.safe, s.gearPos > 0.95, -climb < s.spec.maxSink { d.warning = "" } // coming down on the runway, as it should be
        voice.warn(d.warning, globe.now)
        d.big = bigMap; d.level = mapLevel; d.sun = sunAt ?? Renderer.sun(Light(rawValue: pick.light) ?? .midday, local)
        d.near = closeUp ?? true // your surroundings, unless you have zoomed out to the globe
        if bigMap {
            d.places = airports.map { ($0.name, $0.at) }
            d.finds = sightsNear.map { ($0.name, SIMD2($0.lon, $0.lat)) }
            if let m = mission, quest.next < m.stops.count { // the way still to go, bent as the Earth makes it
                if globe.now > wayDue { wayDue = globe.now + 1; way = Route.line([SIMD2(local.lon, local.lat)] + m.stops[quest.next...].map(\.at)) }
                d.way = way; d.stops = m.stops[quest.next...].map { ($0.name, $0.at) }
            }
        }
        d.mates = flock(all: true).map { c in let l = Local(c.pos), to = c.pos - scene.camera.pos; return (c.name, onScreen(c.pos), length(to), SIMD2(l.lon, l.lat)) }
        d.others = traffic.craft.filter { $0.kind != .high }.map { let l = Local($0.pos); return SIMD2(l.lon, l.lat) }
        if view == 4 { d.field = nil } else if opts.sights, race == nil, !pick.landing, mission == nil, lesson == nil {
            d.sights = sightsNear.filter { best[$0.key] == nil }.prefix(3).map { s in
                let at = SIMD2(s.lon, s.lat), h = (globe.ground(lon: at.x, lat: at.y) ?? env.ground ?? 0) + (s.natural ? 0 : 60)
                return (s.name, onScreen(Earth.ecef(lon: at.x, lat: at.y, h: h)), Strip.metres(SIMD2(local.lon, local.lat), at))
            }
        }
        if opts.stats { d.stats = stats(s) }
        return d
    }

    // MARK: other players

    /// What the others are told about this flight.
    private func report() -> Word {
        var w = Word(); w.name = opts.callsign; w.light = pick.light; w.sky = pick.sky; w.wind = pick.wind; w.at = Word.tidy(whence, 40)
        guard mode != .menu, mode != .loading, mode != .error, let a = plane else { return w }
        if mode == .crashed || a.crashed != nil { w.state = "down"; w.hit = hitWhom; return w }
        w.state = mode == .fly ? "fly" : "still"; w.craft = a.spec.key; let v = mode == .fly ? a.vel * Double(rush) : .zero
        w.p = [a.pos.x, a.pos.y, a.pos.z]; w.m = [v.x, v.y, v.z]; w.f = [a.f.x, a.f.y, a.f.z]; w.u = [a.u.x, a.u.y, a.u.z]
        w.gear = a.gearPos; w.power = a.power; w.ground = a.onGround; w.solid = solid; if let s = sunAt { w.sun = [s.x, s.y, s.z] }
        return w
    }
    /// The other players' aircraft near enough to draw, or all of them for the map and name tags.
    private func flock(all: Bool = false) -> [Traffic.Craft] {
        let now = Friends.now
        return friends.all.compactMap { f in
            guard f.shown(now), let me = plane else { return nil }
            var at = f.pos(now); guard all || length(at - me.pos) < 30_000 else { return nil }
            let s = Spec.named(f.word.craft)
            if f.word.ground { let l = Local(at); if let g = surface(lon: l.lon, lat: l.lat), abs(g + s.gearHeight - l.alt) < 40 { at = Earth.ecef(lon: l.lon, lat: l.lat, h: g + s.gearHeight) } } // their ground may be a little higher or lower than ours
            return Traffic.Craft(kind: .friend, type: s.id, pos: at, f: f.f, u: f.u, speed: length(f.word.vel), gear: f.word.gear, onGround: f.word.ground, name: f.name)
        }
    }
    private func listMates() {
        matesDue = globe.now + 1
        let now = Friends.now, list = friends.all.map { f -> Mate in
            let craft = Spec.named(f.word.craft).name, from = f.word.at.isEmpty ? "" : ", from \(f.word.at)"
            var note = f.word.state == "menu" ? "Choosing a flight" : f.word.state == "down" ? "Crashed" : craft + from + (f.word.state == "still" ? ", paused" : "")
            if f.word.seen, let p = plane, mode != .menu { let d = length(f.pos(now) - p.pos); note = craft + ", " + (opts.units == "metric" ? String(format: "%.1f km away", d / 1000) : String(format: "%.1f nm away", d / 1852)) + (f.word.state == "still" ? ", paused" : "") }
            let s = f.silent(now); if s > Friends.silence { note = "Not answering for " + (s < 90 ? "\(Int(s / 5) * 5) seconds" : "\(Int(s / 60)) min") + ". Still trying" } else if (f.word.stuck ?? 0) > 2 { note = "Their game is frozen for the moment" }
            return Mate(id: f.id, name: f.name, note: note, flying: f.shown(now))
        }
        if list != mates { mates = list }; if friends.trouble != matesNote { matesNote = friends.trouble }
        let c = friends.called, note = c.map { $0.ok ? "Connected" : $0.secs < 8 ? "Calling" : "No answer. Check the address, and that Skybound is open there with multiplayer on. Both Macs need this version." } ?? ""
        if note != handNote { handNote = note }
        if showFriends { let a = Friends.addresses().map { friends.ownPort == nil || friends.ownPort == Friends.home ? $0 : "\($0):\(friends.ownPort!)" }.prefix(3).joined(separator: "  or  "); if a != ownAddress { ownAddress = a } }
    }
    /// Starts a flight just behind another player, in the same weather and light.
    func join(_ id: String) {
        guard let f = friends.all.first(where: { $0.id == id }), f.word.seen else { return }
        if usual == nil { usual = pick }
        mission = nil; lesson = nil; stars = nil; chase = f; showFriends = false
        pick = Pick(place: pick.place, aircraft: pick.aircraft, light: f.word.light, sky: f.word.sky, wind: f.word.wind)
        startFlight()
    }
    /// Behind, a little to the right and above. Further back and higher if they are low or on the ground.
    static func beside(_ f: Friend, _ spec: Spec, now: Double, ground: Double) -> (pos: D3, f: D3, speed: Double) {
        let at = f.pos(now), l = Local(at), flat = reject(f.word.vel, l.up), nose = reject(f.f, l.up)
        let on = length(flat) > 5 ? normalize(flat) : length(nose) > 0.05 ? normalize(nose) : l.north, low = l.alt < ground + 150
        let q = Local(at - on * (low ? 1500 : 220) + cross(on, l.up) * 60), alt = max(l.alt + 15, ground + 300)
        let pos = Earth.ecef(lon: q.lon, lat: q.lat, h: min(alt, max(spec.ceiling * 0.9, ground + 300))), here = Local(pos)
        return (pos, normalize(reject(on, here.up)), clamp(length(f.word.vel), spec.cruise * 0.7, max(spec.cruise, spec.vmax * 0.9)))
    }
    private func chasePlace() -> Place? {
        guard let old = chase else { return nil }
        guard let f = friends.all.first(where: { $0.id == old.id }), f.word.seen else { chase = nil; lateNote = "\(old.name) is not flying any more"; return nil }
        chase = f; let l = Local(f.pos(Friends.now)), s = Game.beside(f, Spec.named(pick.aircraft), now: Friends.now, ground: l.alt - 1000), q = Local(s.pos), h = dot(s.f, q.east), v = dot(s.f, q.north)
        return Place(id: "beside", name: f.name, region: "", lon: q.lon, lat: q.lat, hdg: atan2(h, v) / rad, agl: max(300, l.alt))
    }
    /// Someone may already stand where this flight begins: line up further along the runway, or start to their right in the air.
    private func stepAside() {
        guard var a = plane, !friends.all.isEmpty else { return }
        let now = Friends.now, taken = friends.all.filter { $0.word.seen }.map { (at: $0.pos(now), size: Spec.named($0.word.craft).length) }, way = a.onGround ? normalize(reject(a.f, local.up)) : a.right
        guard let k = Game.gap(from: a.pos, way, size: a.spec.length, taken), k > 0 else { return }
        a.pos += way * k; local = Local(a.pos)
        if a.onGround, let g = surface(lon: local.lon, lat: local.lat) { a.pos = Earth.ecef(lon: local.lon, lat: local.lat, h: g + a.spec.gearHeight); env.ground = g }
        local = Local(a.pos); env.up = local.up; env.alt = local.alt; plane = a; cam = nil; aimCamera(0)
    }
    /// How far to move along `way` to stand clear of everyone, in steps of 20 m.
    static func gap(from p: D3, _ way: D3, size: Double, _ taken: [(at: D3, size: Double)]) -> Double? {
        stride(from: 0.0, through: 700, by: 20).first { k in taken.allSatisfy { length($0.at - p - way * k) > (size + $0.size) * 0.5 + 25 } }
    }
    /// They kept flying while this Mac loaded the ground, so start from where they are now.
    private func catchUp() {
        guard let old = chase, let f = friends.all.first(where: { $0.id == old.id }), f.word.seen, var a = plane else { return }
        let l = Local(f.pos(Friends.now)); guard let g = globe.ground(lon: l.lon, lat: l.lat) else { return }
        let s = Game.beside(f, a.spec, now: Friends.now, ground: g), q = Local(s.pos)
        guard length(s.pos - a.pos) < 60_000 else { return }
        let fresh = Aircraft(spec: a.spec, pos: s.pos, f: s.f, u: q.up, speed: s.speed, throttle: 0.6, onGround: false)
        a = fresh; local = q; env = Surroundings(up: q.up, alt: q.alt, ground: globe.ground(lon: q.lon, lat: q.lat) ?? g); a.vel += windNow(q.alt - (env.ground ?? 0), q.alt)
        plane = a; cam = nil; layClouds(); aimCamera(0)
    }

    // MARK: finding and lining up with a runway

    /// Guides to the chosen airport, or by itself to the closest one ahead, and keeps to it while you line up.
    private func updateGuide() {
        let hdg = plane.map { $0.attitude(local).heading } ?? 0, here = SIMD2(local.lon, local.lat)
        if hurried { guide = nil; ahead = []; return }
        if rush > 4 || (mission?.kind == .route && quest.next < mission!.stops.count - 1) { guide = nil; ahead = []; if rush > 4 { return } } // passing over too fast to matter
        airfields.update(lon: local.lon, lat: local.lat, heading: hdg)
        guard opts.finder || mission != nil || lesson != nil, race == nil, mission?.kind != .tour, let s = plane, !s.onGround else { guide = nil; ahead = []; return }
        let least = min(shortest, ["jet": 1500, "airliner": 1600, "hyper": 1800, "endless": 1800][s.spec.id] ?? 550)
        if globe.now > aheadAt {
            aheadAt = globe.now + 0.5
            airports = Airport.grouped(airfields.strips.filter { $0.length >= least })
            ahead = Airport.ahead(airports, from: here, heading: hdg, listed: ahead.map(\.at))
            if ahead.isEmpty { ahead = Airport.closest(airports, to: here) } // none in front: the list still says where to go
        }
        func find(_ p: SIMD2<Double>?) -> Airport? { p.flatMap { p in airports.min { Strip.metres($0.at, p) < Strip.metres($1.at, p) }.flatMap { Strip.metres($0.at, p) < 2500 ? $0 : nil } } }
        var port = find(picked)
        if let to = mission?.goal { // only the airport this mission is for, once the map shows it
            port = quest.next == mission!.stops.count - 1 || mission!.kind != .route ? find(to.at) : nil
            if var p = port, let way = mission?.landing { p.strips = p.strips.map { abs(Airport.off(Strip.bearing($0.a, $0.b), way)) > 90 ? Strip(a: $0.b, b: $0.a, ref: $0.ref, airport: $0.airport) : $0 }; port = p }
            if port == nil { guide = nil; return }
        }
        if port == nil, let now = find(guided) { // left to itself: stay with one airport while near it, as lining up means turning away for a while
            let far = Strip.metres(here, now.at)
            if far < 16_000 || (ahead.contains { Strip.metres($0.at, now.at) < 1500 } && !(ahead.first.map { Strip.metres(here, $0.at) < far * 0.6 } ?? false)) { port = now }
        }
        guard let port = port ?? ahead.first ?? airports.min(by: { Strip.metres($0.at, here) < Strip.metres($1.at, here) }), let best = mission?.landing != nil ? port.strips.first.map({ Approach(strip: $0, fromB: false) }) : port.best(from: here, heading: hdg, turn: turnRadius, not: barred) else { guide = nil; return }
        guided = port.at
        let same = guide.flatMap { g in port.strips.first { Strip.metres(g.fromB ? $0.b : $0.a, g.at) < 60 }.map { Approach(strip: $0, fromB: g.fromB) } }.flatMap { a in barred.map { Strip.metres($0, a.at) < 100 } ?? false ? nil : a }
        if let same {
            let q = same.place(here), landing = q.out < 6000 && q.out > -same.strip.length && abs(q.right) < 400 && dot(s.vel, local.direction(same.heading)) > 0
            if landing || !same.beaten(by: best, from: here, heading: hdg, turn: turnRadius) { guide!.strip = same.strip } else { guide = best; guideAt = 0 }
        } else { guide = best; guideAt = 0 }
        guard globe.now > guideAt, var g = guide else { return }
        guideAt = globe.now + 1.5
        // Steepen the path where hills or buildings stand in the usual 3 degrees; stop it where even that is not enough.
        let end = surface(lon: g.at.x, lat: g.at.y) ?? env.ground ?? 0
        g.slope = mission?.kind == .glide ? 0.1 : 0.0524; g.reach = 9000; guideEnd = end // steeper without an engine
        for k in 1...18 {
            let out = Double(k) * 500, p = g.point(out: out)
            guard let h = globe.ground(lon: p.x, lat: p.y) else { continue }
            let need = (max(h, city.roof(lon: p.x, lat: p.y) ?? h) + min(60, 10 + out * 0.03) - end) / (out + Approach.touch)
            if need > 0.114 { g.reach = max(1000, out - 500); break }
            g.slope = max(g.slope, need)
        }
        guide = g
    }
    /// Chooses one of the listed airports. Choosing it again goes back to the closest one ahead.
    func choose(_ i: Int) {
        guard opts.finder, mission == nil, lesson == nil, ahead.indices.contains(i) else { return }
        if let p = picked, Strip.metres(p, ahead[i].at) < 2500 { picked = nil; guided = nil; say("Guiding to the closest airport ahead") }
        else { picked = ahead[i].at; guide = nil; say("Guiding to \(ahead[i].name.isEmpty ? "airfield \(i + 1)" : ahead[i].name)") }
    }
    private func choose(next d: Int) {
        guard !ahead.isEmpty, mission == nil else { return }
        let i = guided.flatMap { g in ahead.firstIndex { Strip.metres($0.at, g) < 2500 } }, n = ahead.count, k = i.map { ($0 + d + n) % n } ?? 0
        if picked != nil && k == i { return }
        picked = nil; choose(k)
    }
    /// The list of airports ahead for the display: where each is, and how its best runway lies compared with your nose.
    private func listing(_ hdg: Double) -> [HudData.Port] {
        let here = SIMD2(local.lon, local.lat)
        return ahead.compactMap { a in
            let mine = guided.map { Strip.metres($0, a.at) < 1500 } ?? false
            guard let r = mine ? guide ?? a.best(from: here, heading: hdg, turn: turnRadius) : a.best(from: here, heading: hdg, turn: turnRadius) else { return nil }
            let q = r.place(here), turn = Airport.off(r.heading, hdg), p = onScreen(Earth.ecef(lon: a.at.x, lat: a.at.y, h: globe.ground(lon: a.at.x, lat: a.at.y) ?? env.ground ?? 0))
            return HudData.Port(name: a.name.isEmpty ? "Unnamed airfield" : a.name, number: r.number, dist: Strip.metres(here, r.at), off: Airport.off(Strip.bearing(here, a.at), hdg), turn: turn, length: r.strip.length,
                                lined: q.out > 0 && abs(q.right) < max(60, q.out * 0.05) && abs(turn) < 12, chosen: mine, at: a.at, screen: p)
        }
    }
    /// Where a point is on screen: x and y from -1 to 1, z metres ahead.
    private func onScreen(_ p: D3) -> F3 {
        let c = scene.camera, rel = p - c.pos, side = normalize(cross(c.dir, c.up)), z = dot(rel, c.dir), half: Double = tan(c.fov / 2 * rad), depth: Double = max(abs(z), 0.1)
        return F3(Float(dot(rel, side) / (depth * half)), Float(dot(rel, cross(side, c.dir)) / (depth * half * viewSize.y / viewSize.x)), Float(z))
    }
    private func field(_ g: Approach) -> HudData.Field {
        let here = SIMD2(local.lon, local.lat), q = g.place(here), over = env.alt - plane!.spec.gearHeight - guideEnd, aim = g.aim(here, turn: turnRadius, height: over), end = onScreen(Earth.ecef(lon: g.at.x, lat: g.at.y, h: guideEnd))
        var f = HudData.Field(name: (g.strip.airport.isEmpty ? "Runway" : g.strip.airport) + " " + g.number, dist: Strip.metres(here, g.at), bearing: Strip.bearing(here, aim), length: g.strip.length, x: Double(end.x), y: Double(end.y), z: Double(end.z))
        f.heading = g.heading; f.out = q.out; f.right = q.right; f.high = env.alt - plane!.spec.gearHeight - guideEnd - g.height(out: q.out); f.reach = g.reach
        let facing = dot(normalize(reject(plane!.vel, local.up) + local.north * 0.001), local.direction(g.heading)) > 0.5
        f.steep = g.tooHigh(here, height: over)
        f.lined = !f.steep && facing && q.out > -g.strip.length && q.out < 16000 && abs(q.right) < max(400, q.out * 0.6)
        f.line = [g.at, g.point(out: g.reach)]
        guard f.dist < 20_000 else { return f }
        coach(g, q, &f)
        func at(_ out: Double, _ right: Double, _ h: Double) -> F3 { let p = g.point(out: out, right: right); return onScreen(Earth.ecef(lon: p.x, lat: p.y, h: h)) }
        for out in stride(from: 600.0, through: g.reach, by: 700) where out < q.out - 60 || !facing || !f.lined {
            let h = guideEnd + g.height(out: out), wide = 32 + out * 0.012, tall = 18 + out * 0.006
            f.gates.append([at(out, -wide, h - tall), at(out, wide, h - tall), at(out, wide, h + tall), at(out, -wide, h + tall)])
        }
        let half = 23.0, n = 8 // the runway's outline, in short pieces that follow the ground
        for right in [-half, half] {
            let edge = (0...n).map { k -> F3 in let out = -g.strip.length * Double(k) / Double(n), p = g.point(out: out, right: right); return at(out, right, (surface(lon: p.x, lat: p.y) ?? guideEnd) + 0.5) }
            for (a, b) in zip(edge, edge.dropFirst()) { f.edges.append((a, b)) }
        }
        f.edges.append((at(0, -half, guideEnd + 0.5), at(0, half, guideEnd + 0.5)))
        return f
    }
    /// The landing panel: what to do next, and where you would touch down if you changed nothing.
    private func coach(_ g: Approach, _ q: (out: Double, right: Double), _ f: inout HudData.Field) {
        let p = plane!, hdg = p.attitude(local).heading, flat = reject(p.vel, local.up), track = length(flat) > 3 ? atan2(dot(flat, local.east), dot(flat, local.north)) / rad : hdg, sink = -dot(p.vel, local.up)
        f.active = f.lined || picked != nil || pick.landing || mission?.goal != nil && f.dist < 15_000
        guard f.active, !p.onGround else { f.active = false; return }
        var c = Coach(out: q.out, right: q.right, high: f.high, over: env.alt - p.spec.gearHeight - guideEnd, length: g.strip.length, slope: g.slope, reach: g.reach)
        c.track = Airport.off(track, g.heading); c.speed = length(flat); c.ias = p.ias; c.sink = sink; c.turn = Airport.off(f.bearing, hdg)
        c.vs = p.spec.vs; c.big = p.spec.id != "prop"; c.engine = mission?.kind != .glide; c.lined = f.lined; c.steep = f.steep
        c.gear = p.gear; c.flaps = p.flaps; c.metric = opts.units == "metric"; c.pad = pad != nil
        // Keep each piece of advice up long enough to read, unless something urgent comes along.
        let next = c.cue; if next == cue { cueAt = scene.time } else if scene.time - cueAt > 0.8 || next.urgent && !cue.urgent || scene.time < cueAt { cue = next; cueAt = scene.time }
        f.coach = c; f.cue = cue
        let low = wind.ground(g.at); if low.speed > 1 { f.across = sin((low.from - g.heading) * rad) * low.speed }; if let w = falls { let k = w.grip(guideEnd); f.slick = k < 0.5 ? "snowy" : k < 0.95 ? "wet" : "" }
        guard f.lined else { return }
        func at(_ out: Double, _ right: Double) -> F3 { let p = g.point(out: out, right: right); return onScreen(Earth.ecef(lon: p.x, lat: p.y, h: (surface(lon: p.x, lat: p.y) ?? guideEnd) + 0.5)) }
        for right in [-12.0, 12] { let w = 4.0, a = -Approach.touch + 25, b = -Approach.touch - 25; let k = [at(a, right - w), at(a, right + w), at(b, right + w), at(b, right - w)]; for i in 0..<4 { f.mark.append((k[i], k[(i + 1) % 4])) } }
        if sink > 0.4, c.over > 4, c.over / sink < 120 {
            let l = Local(p.pos + p.vel * (c.over / sink)), r = g.place(SIMD2(l.lon, l.lat))
            f.touch = onScreen(Earth.ecef(lon: l.lon, lat: l.lat, h: guideEnd + 0.5)); f.safe = r.out < -20 && r.out > -max(700, g.strip.length * 0.4) && abs(r.right) < 22
        }
    }
    /// How wide this aircraft turns at its present speed, in metres.
    var turnRadius: Double { guard let s = plane else { return 600 }; let v = length(s.vel); return clamp(v * v / (9.81 * tan(min(40, s.spec.roll) * rad)), 400, 2800) }

    private func stats(_ s: Aircraft) -> [(String, String)] {
        if globe.now < statsDue { return statRows }
        statsDue = globe.now + 0.25
        let f = times.sorted(), avg = f.isEmpty ? 16.7 : f.reduce(0, +) / Double(f.count), slow = f.isEmpty ? 16.7 : f[min(f.count - 1, Int(Double(f.count) * 0.99))]
        let V = length(s.vel), sonic = 340.3 * sqrt(max(0.75, 1 - 2.2558e-5 * env.alt)), r = renderer.renderSize
        let pressed = pad.map { p in (0..<16).filter(p.down).map { Pad.names[$0] }.joined(separator: " ") }
        var rows: [(String, String)] = []
        func add(_ k: String, _ v: String) { rows.append((k, v)) }
        add("FPS", "\(Int((1000 / avg).rounded()))  (1% low \(Int((1000 / slow).rounded())))")
        add("Frame", String(format: "CPU %.1f  GPU %.1f ms", cpuMs, renderer.gpuMs))
        add("Render", "\(r.0) x \(r.1)")
        add("Tiles", photoreal ? "\(photo.drawn.count) shown, \(photo.pending) due" : "\(globe.drawn.count) shown, \(globe.pending) due")
        if opts.buildings && !photoreal { add("Buildings", "\(city.showing)") }
        add("Imagery", photoreal ? "Google 3D" : globe.usedSaved ? "Saved area" : String(globe.source.name.split(separator: ",")[0].prefix(22)))
        add("True spd", opts.units == "metric" ? "\(Int((V * 3.6).rounded())) km/h" : "\(Int((V * 1.94384).rounded())) kt")
        add("Mach", String(format: "%.2f", V / sonic))
        add("Attack", String(format: "%.1f°", s.alpha / rad))
        add("Position", String(format: "%.4f, %.4f", local.lat, local.lon))
        if let p = pad { add("Pad", pressed!.isEmpty ? String(format: "%.2f, %.2f", p.axes[0], p.axes[1]) : pressed!) } else { add("Pad", "none") }
        statRows = rows
        return statRows
    }

    /// Picture size for this window, before upscaling to the screen.
    func renderSize(_ w: Int, _ h: Int) -> (Int, Int) {
        let k: Double = opts.gfx.shrink(h) * renderScale
        let a = Int(Double(w) * k), b = Int(Double(h) * k)
        return (max(2, a - a % 2), max(2, b - b % 2))
    }
    /// With plenty of time to spare the picture is drawn a quarter wider and taller than the setting asks for.
    private var finest: Double { opts.gfx.lines > 0 && opts.gfx.lines <= 900 && opts.quality != "low" ? 1.25 : 1 }
    /// Records timing, and lowers the picture size only when the graphics chip cannot keep up.
    func measured(interval: Double, cpu: Double, budget: Double) {
        Inbox.limit = mode == .fly ? 3 : 48
        cpuMs += (cpu - cpuMs) * 0.1
        guard mode == .fly else { return }
        times.append(interval * 1000); if times.count > 300 { times.removeFirst() }
        guard opts.gfx.adapt else { renderScale = 1; return }
        if renderer.gpuMs > budget * 0.86 { slowFor += interval; fineFor = 0 } else { fineFor += renderer.gpuMs < budget * (renderScale < 1 ? 0.72 : 0.5) ? interval : 0; slowFor = 0 } // drop before frames are missed: the busiest run a few ms over the usual
        if slowFor > 0.35 && renderScale > 0.6 { renderScale = renderScale > 1 ? 1 : max(0.6, renderScale * 0.9); slowFor = 0; if raised { patience = min(60, patience * 2) }; raised = false }
        if fineFor > patience && renderScale < finest { renderScale = renderScale < 1 ? min(1, renderScale * 1.06) : finest; fineFor = 0; raised = true }
    }

    // MARK: the logbook

    /// The airport here, or the place the flight is near.
    func nearestName() -> String {
        let here = SIMD2(local.lon, local.lat)
        let port = Airport.grouped(airfields.strips).min { Strip.metres($0.at, here) < Strip.metres($1.at, here) }
        if let p = port, !p.name.isEmpty, Strip.metres(p.at, here) < 4000 { return p.name }
        return String(format: "%.2f, %.2f", local.lat, local.lon)
    }
    /// Writes the flight down, if it got anywhere.
    func endLeg(crashed: Bool = false) {
        guard var t = leg?.trip else { return }
        leg = nil
        guard t.seconds >= 30 else { return }
        let down = !crashed && plane?.onGround == true
        t.ending = crashed ? "crashed" : down ? "landed" : "air"; t.to = down ? nearestName() : ""
        if down { t.ports.append(t.to) }
        t.ports = Array(Set(t.ports.filter { $0.first?.isLetter == true })).sorted()
        trips.insert(t, at: 0); if !testing { Logbook.write(trips) }
    }

    // MARK: panels

    func present(_ m: Mode, _ title: String, _ text: String) { mode = m; panel = (title, text); showPanel = true; loadDone = nil; keys = [] }
    private(set) var shield = 0.0 // seconds left in which other players are flown through
    private var hitWhom: String? // the other player in a collision
    func togglePause() { if mode == .fly { present(.paused, "Paused", "") } else if mode == .paused { resume() } }
    func resume() { showPanel = false; times = []; mode = .fly; shield = max(shield, 3) }
    /// Back to the menu, or to the list after a mission.
    func leave() { let kind = mission?.kind; openMenu(); showPlanner = kind == .route; showMissions = kind != nil && kind != .route }
    func openMenu() { endLeg(); showing = nil; tape.clear(); photoNote = ""; if let u = usual { usual = nil; pick = u }; mission = nil; lesson = nil; chase = nil; short = nil; landed = nil; stars = nil; flight += 1; loadDone = nil; showPanel = false; plane = nil; race = nil; fire = []; fireTime = 9; mode = .menu; sound.quiet(); toast.until = 0 }

    /// Where a new offline area would go: around the aircraft while flying, or else around the chosen place.
    var offlineSpot: (name: String, lon: Double, lat: Double) {
        guard mode == .paused, plane != nil else { return (place.name, place.lon, place.lat) }
        let here = SIMD2(local.lon, local.lat), near = Airport.grouped(airfields.strips).min { Strip.metres($0.at, here) < Strip.metres($1.at, here) }
        return (near.flatMap { $0.name.isEmpty || Strip.metres($0.at, here) > 40_000 ? nil : "Around \($0.name)" } ?? String(format: "%.2f, %.2f", local.lat, local.lon), local.lon, local.lat)
    }
    func fly(over a: Offline.Area) {
        showOffline = false; if mode != .menu { openMenu() }
        custom = Place(id: "custom", name: a.name, region: "Saved for offline", lon: a.lon, lat: a.lat, hdg: 0, agl: 700); pick.place = "custom"; pick.mode = "free"; pick.runway = false; placeChanged(); startFlight()
    }
    func search(_ q: String) async -> String? {
        let q = q.trimmingCharacters(in: .whitespaces)
        if q.isEmpty { return nil }
        let s: Finder.Spot
        switch await Finder.locate(q) { case .failure(let t): return t.text; case .success(let x): s = x }
        let p = Place(id: "custom", name: s.name, region: s.region, lon: s.lon, lat: s.lat - 0.03, hdg: 0, agl: 700) // just south, facing it
        let n = await MainActor.run { () -> Int in custom = p; pick.place = "custom"; placeChanged(); endsAsked += 1; finding = true; return endsAsked } // looked up right here instead
        var found = await runways(near: SIMD2(s.lon, s.lat), within: s.airport ? 6000 : 40_000)
        if s.airport, found.count > 1 { // take off away from the hills
            let ahead = found[0...1].map { r in Route.move(SIMD2(r.lon, r.lat), r.hdg, r.length + 3000) }, h = await globe.sample(ahead.map { ($0.x, $0.y) }, level: 11)
            if h.count == 2, h[0] > h[1] + 60 { found.swapAt(0, 1) }
        }
        let list = found
        return await MainActor.run {
            guard n == endsAsked else { return nil }
            ends = list; finding = false
            guard s.airport else { return nil }
            guard let first = list.first else { return "No runway on the map at \(s.name), so you start in the air" }
            custom!.runway = first; if pick.mode == "free" { start(on: first) }
            return nil
        }
    }
}
