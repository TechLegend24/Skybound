// Menus and panels.
import SwiftUI

extension Color {
    init(_ h: Int, _ a: Double = 1) { self.init(.sRGB, red: Double(h >> 16 & 255) / 255, green: Double(h >> 8 & 255) / 255, blue: Double(h & 255) / 255, opacity: a) }
    static let ink = Color(0x0d1b2a), paper = Color(0xeef1ee), dim = Color(0xa9b7c2), brand = Color(0xff6426)
}
struct Push: ButtonStyle {
    var primary = false, big = false
    @State private var over = false
    func makeBody(configuration c: Configuration) -> some View {
        c.label.font(.system(size: big ? 17 : 15, weight: primary ? .bold : .regular)).foregroundStyle(primary ? Color(0x1a0b03) : .paper)
            .padding(.vertical, 9).padding(.horizontal, big ? 40 : 16)
            .background(primary ? (over ? Color(0xff7c47) : .brand) : Color.paper.opacity(over ? 0.2 : 0.1), in: RoundedRectangle(cornerRadius: 8))
            .opacity(c.isPressed ? 0.75 : 1).onHover { over = $0 }
    }
}
struct Segments<T: Hashable>: View {
    let title: String, items: [(T, String)], disabled: Set<T>
    @Binding var value: T
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !title.isEmpty { Text(title).font(.system(size: 13)).foregroundStyle(Color.dim) }
            HStack(spacing: 0) {
                ForEach(items, id: \.0) { v, label in
                    Button { value = v } label: {
                        Text(label).font(.system(size: 14, weight: v == value ? .semibold : .regular)).foregroundStyle(v == value ? Color.ink : .paper).padding(.vertical, 6).padding(.horizontal, 12)
                            .background(v == value ? Color.paper : .clear, in: RoundedRectangle(cornerRadius: 6)).contentShape(Rectangle())
                    }.buttonStyle(.plain).disabled(disabled.contains(v)).opacity(disabled.contains(v) ? 0.35 : 1).accessibilityAddTraits(v == value ? .isSelected : [])
                }
            }.padding(3).background(Color.paper.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
        }.fixedSize()
    }
}

/// Real aircraft, with their own speeds, weights and ranges.
struct RealMenu: View {
    @ObservedObject var game: Game
    var body: some View {
        let now = Spec.real.first { $0.key == game.pick.aircraft }
        VStack(alignment: .leading, spacing: 6) {
            Text("Real aircraft").font(.system(size: 13)).foregroundStyle(Color.dim)
            Menu { ForEach(Spec.real, id: \.key) { s in Button("\(s.name), \(game.distance(s.range * 1000)) range") { game.pick.aircraft = s.key } } }
                label: { Text(now?.name ?? "Choose").font(.system(size: 14, weight: .semibold)).lineLimit(1).foregroundStyle(now == nil ? Color.paper : .ink) }
                .menuStyle(.borderlessButton).tint(now == nil ? .paper : .ink).frame(maxWidth: 170).padding(.vertical, 8.5).padding(.horizontal, 12).background(now == nil ? Color.paper.opacity(0.1) : .paper, in: RoundedRectangle(cornerRadius: 8))
        }.fixedSize()
    }
}

/// Chooses between our own aircraft and ones made for FlightGear.
struct LookMenu: View {
    @ObservedObject var game: Game
    var body: some View {
        let mine = game.hangar.filter { $0.base == game.pick.aircraft }, now = mine.first { $0.path == game.looks[game.pick.aircraft] }
        VStack(alignment: .leading, spacing: 6) {
            Text(game.hangarNote.isEmpty ? "Model" : game.hangarNote).font(.system(size: 13)).foregroundStyle(Color.dim).lineLimit(2).frame(maxWidth: 260, alignment: .leading)
            Menu {
                Button("Skybound") { game.wear(nil) }
                ForEach(mine) { c in Button(c.name) { game.wear(c) } }
                let others = game.hangar.filter { $0.base != game.pick.aircraft }
                if !others.isEmpty { Divider(); ForEach(others) { c in Button("\(c.name) (\(Spec.named(c.base).name.lowercased()))") { game.wear(c) } } }
                Divider()
                Button("Add from FlightGear…") { game.chooseCraft() }
                if let now {
                    Menu("Fly it like the") { ForEach(Spec.all, id: \.id) { s in Button(s.name) { game.flyLike(now, s.id) } } }
                    Button("Remove \(now.name)") { game.forget(now) }
                }
            } label: { Text(now?.name ?? "Skybound").font(.system(size: 14, weight: .semibold)).lineLimit(1) }
                .menuStyle(.borderlessButton).tint(.paper).frame(maxWidth: 170).padding(.vertical, 8.5).padding(.horizontal, 12).background(Color.paper.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
        }.fixedSize()
    }
}

/// In the air, or on any runway of the airport there.
struct StartMenu: View {
    @ObservedObject var game: Game
    private func size(_ r: Runway) -> String {
        if r.length < 1 { return "" }
        let m = r.length, long = game.opts.units == "metric" ? "\(Int((m / 10).rounded()) * 10) m" : "\((Int((m * 3.28084 / 100).rounded()) * 100).formatted(.number.locale(Locale(identifier: "en_US")))) ft"
        return ", " + long + (m < Planner.need(game.pick.aircraft) ? ", short for this aircraft" : "")
    }
    var body: some View {
        let now = game.startsOn, free = game.pick.mode == "free", parts = now?.name.components(separatedBy: "unway ") ?? []
        HStack(alignment: .bottom, spacing: 8) {
        VStack(alignment: .leading, spacing: 6) {
            Text(parts.count == 2 && parts[0].count > 2 ? "Start at " + parts[0].dropLast(2) : "Start").font(.system(size: 13)).foregroundStyle(Color.dim).lineLimit(1).frame(maxWidth: 194, alignment: .leading)
            Menu {
                Button("In the air") { game.start(on: nil) }
                Divider()
                ForEach(Array(game.starts.enumerated()), id: \.offset) { _, r in Button(r.name + size(r)) { game.start(on: r) } }
                if game.starts.isEmpty { Text(game.finding ? "Looking for runways" : "No runway near here") } else if game.finding { Text("Looking for more runways") }
            } label: { Text(parts.count == 2 ? "Runway " + parts[1] : "In the air").font(.system(size: 14, weight: .semibold)).lineLimit(1) }
                .menuStyle(.borderlessButton).tint(.paper).frame(maxWidth: 170).padding(.vertical, 8.5).padding(.horizontal, 12).background(Color.paper.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
        }
        Button("Layout") { game.openChart() }.buttonStyle(Push())
        }.fixedSize().disabled(!free).opacity(free ? 1 : 0.4)
    }
}

struct RootView: View {
    @ObservedObject var game: Game
    var body: some View {
        ZStack {
            if game.mode == .menu { MenuView(game: game) }
            if game.mode == .loading { LoadingView(game: game) }
            if game.showPanel && !game.showOptions && !game.showFriends && !game.showOffline { PanelView(game: game) }
            if game.showSights { SightsView(game: game) }
            if game.showChart { ChartView(game: game) }
            if game.showMissions { MissionsView(game: game) }
            if game.showPlanner { PlannerView(game: game, plan: game.planner) }
            if game.showFriends { FriendsView(game: game) }
            if game.showOffline { OfflineView(game: game, store: .shared) }
            if game.showOptions { OptionsView(game: game) }
            if game.mode == .replay || game.mode == .photo { ShowingView(game: game) }
            if game.showLogbook { LogbookView(game: game) }
        }.foregroundStyle(Color.paper).environment(\.colorScheme, .dark).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct MenuView: View {
    @ObservedObject var game: Game
    @State private var query = ""
    @State private var message = ""
    @State private var busy = false
    var body: some View {
        VStack(spacing: 0) {
            ViewThatFits(in: .horizontal) { header(false); header(true) }.padding(.horizontal, 40).padding(.top, 34).padding(.bottom, 20)
            if let s = game.saved {
                HStack(spacing: 12) {
                    Text("Saved flight: \(Spec.named(s.pick.aircraft).name), \(s.near), \(s.date.formatted(date: .abbreviated, time: .shortened))").font(.system(size: 14, weight: .semibold)).lineLimit(1)
                    Spacer()
                    Button("Discard") { game.discardSaved() }.buttonStyle(Push())
                    Button("Carry on") { game.resumeSaved() }.buttonStyle(Push(primary: true))
                }.padding(10).background(Color.ink.opacity(0.75), in: RoundedRectangle(cornerRadius: 10)).padding(.horizontal, 40).padding(.bottom, 14)
            }
            ScrollViewReader { scroll in
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 210), spacing: 14)], spacing: 14) { ForEach(game.allPlaces) { card($0).id($0.id) } }.padding(.horizontal, 40).padding(.vertical, 5)
                        .background(GeometryReader { g in Color.clear.onAppear { game.menuColumns = Int((g.size.width - 80 + 14) / 224) }.onChange(of: g.size.width) { _, w in game.menuColumns = Int((w - 80 + 14) / 224) } })
                }.onChange(of: game.pick.place) { _, id in withAnimation { scroll.scrollTo(id) } }
            }
            Rectangle().fill(Color.paper.opacity(0.16)).frame(height: 1).padding(.top, 14)
            ViewThatFits(in: .horizontal) {
                VStack(alignment: .leading, spacing: 14) { HStack(spacing: 18) { craft; modes }; about; HStack(alignment: .bottom, spacing: 18) { weather; Spacer(minLength: 10); go } }
                VStack(alignment: .leading, spacing: 12) { HStack(spacing: 14) { craft; modes }; about; HStack(spacing: 14) { light; wind }; HStack(alignment: .bottom, spacing: 14) { sky; Spacer(minLength: 10); go } }
                VStack(alignment: .leading, spacing: 12) { HStack(spacing: 14) { craft }; HStack(spacing: 14) { modes }; about; HStack(alignment: .bottom, spacing: 14) { weather; Spacer(minLength: 10); go } }
                VStack(alignment: .leading, spacing: 12) { HStack(spacing: 14) { craft }; HStack(spacing: 14) { modes }; about; HStack(spacing: 14) { light; wind }; HStack(alignment: .bottom, spacing: 14) { sky; Spacer(minLength: 10); go } }
                VStack(alignment: .leading, spacing: 12) { HStack(spacing: 14) { craft }; HStack(spacing: 14) { modes }; about; HStack(spacing: 14) { light; wind }; sky; HStack { Spacer(); go } }
            }.padding(.horizontal, 40).padding(.top, 18).padding(.bottom, 26)
        }.background(LinearGradient(stops: [.init(color: .ink.opacity(0.88), location: 0), .init(color: .ink.opacity(0.55), location: 0.4), .init(color: .ink.opacity(0.9), location: 1)], startPoint: .top, endPoint: .bottom))
    }
    /// The top row. small: for narrow windows.
    private func header(_ small: Bool) -> some View {
        HStack(alignment: .top) {
            Text("Skybound").font(.system(size: small ? 32 : 44, weight: .heavy)).tracking(-1.5).lineLimit(1).fixedSize()
            Spacer()
            Button("Tutorial") { game.startTutorial() }.buttonStyle(Push()).padding(.trailing, 6)
            Button("Plan a route") { game.showPlanner = true }.buttonStyle(Push()).padding(.trailing, 6)
            Button(small ? "Missions" : "Missions, \(game.earned) of \(Mission.all.count * 3) stars") { game.showMissions = true }.buttonStyle(Push()).padding(.trailing, 6)
            Button(small ? "Jump to" : "Jump to a sight or airport") { game.showSights = true }.buttonStyle(Push()).padding(.trailing, 6)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    TextField("", text: $query, prompt: Text("A place, airport code, or 48.858, 2.294").foregroundColor(.dim)).textFieldStyle(.plain).font(.system(size: 15)).padding(.vertical, 9).padding(.horizontal, 12)
                        .background(Color.ink.opacity(0.75), in: RoundedRectangle(cornerRadius: 8)).overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.paper.opacity(0.16))).onSubmit(find)
                    Button("Find", action: find).buttonStyle(Push()).disabled(busy)
                }
                if !message.isEmpty { Text(message).font(.system(size: 13)) }
            }.frame(minWidth: small ? 230 : 330, maxWidth: 440)
        }
    }
    /// What the chosen landing level brings.
    @ViewBuilder private var about: some View { if game.pick.landing { Text(game.pick.level.about).font(.system(size: 13)).foregroundStyle(Color(0xdbe3e6)).lineLimit(1).minimumScaleFactor(0.7) } }
    @ViewBuilder private var craft: some View {
        Segments(title: "Aircraft", items: Spec.all.map { ($0.id, $0.name) }, disabled: [], value: $game.pick.aircraft)
        RealMenu(game: game)
        LookMenu(game: game)
    }
    @ViewBuilder private var modes: some View {
        Segments(title: "Mode", items: [("free", "Free flight"), ("race", "Ring race"), ("land", "Landing challenge")], disabled: [], value: $game.pick.mode)
        if game.pick.landing {
            Segments(title: "Difficulty", items: Challenge.Level.allCases.map { ("\($0.rawValue)", $0.name) }, disabled: [], value: Binding(get: { "\(game.pick.level.rawValue)" }, set: { game.pick.level = Challenge.Level(rawValue: Int($0) ?? 1) ?? .hard }))
        }
        StartMenu(game: game)
    }
    @ViewBuilder private var weather: some View { light; sky; wind }
    private var light: some View {
        Segments(title: "Light", items: [("morning", "Morning"), ("midday", "Midday"), ("sunset", "Sunset"), ("night", "Night")], disabled: game.pick.sky == "live" ? ["morning", "midday", "sunset", "night"] : [], value: $game.pick.light)
    }
    private var sky: some View {
        Segments(title: "Sky", items: [("clear", "Clear"), ("clouds", "Clouds"), ("overcast", "Overcast"), ("mist", "Mist"), ("rain", "Rain"), ("snow", "Snow"), ("storm", "Storm"), ("live", "Live")], disabled: [], value: $game.pick.sky)
    }
    private var wind: some View {
        Segments(title: "Wind", items: [("calm", "Calm"), ("breeze", "Breeze"), ("strong", "Strong")], disabled: game.pick.sky == "live" || game.pick.level != .easy ? ["calm", "breeze", "strong"] : [], value: $game.pick.wind)
    }
    private var go: some View { HStack(spacing: 12) { Button(game.mates.isEmpty ? "Multiplayer" : "Multiplayer, \(game.mates.count) here") { game.showFriends = true }.buttonStyle(Push()); Button("Offline areas") { game.showOffline = true }.buttonStyle(Push()); Button("Logbook") { game.showLogbook = true }.buttonStyle(Push()); Button("Options") { game.showOptions = true }.buttonStyle(Push()); Button("Fly") { game.startFlight() }.buttonStyle(Push(primary: true, big: true)).keyboardShortcut(.defaultAction).disabled(game.showPlanner || game.showMissions || game.showSights || game.showOptions || game.showFriends || game.showOffline || game.showChart || game.showLogbook) }.fixedSize() }

    private func find() {
        busy = true; message = ""
        Task { let m = await game.search(query); await MainActor.run { message = m ?? ""; busy = false } }
    }
    private func thumb(_ p: Place) -> URL {
        let d = 0.055, k = d / cos(p.lat * rad)
        let x = { (lon: Double) in lon / 180 * 20_037_508.34 }, y = { (lat: Double) in log(tan((90 + lat) * .pi / 360)) * 6_378_137 }
        return Source.still(x(p.lon - k * 1.5), y(p.lat - d), x(p.lon + k * 1.5), y(p.lat + d), 480, 320)
    }
    private func card(_ p: Place) -> some View {
        let on = p.id == game.place.id, time = game.pick.race ? game.best[game.raceKey(p)].map(formatTime) : game.pick.landing ? game.best[game.landKey(p)].map { "\(Int($0)) of 100" } : nil
        return Button { game.pick.place = p.id } label: {
            ZStack(alignment: .bottomLeading) {
                Color(0x22384d).overlay { AsyncImage(url: thumb(p)) { $0.resizable().aspectRatio(contentMode: .fill) } placeholder: { Color.clear } }.clipped().allowsHitTesting(false) // the picture spills past the card, and would take clicks meant for its neighbours
                LinearGradient(colors: [.clear, Color(0x08101a, 0.85)], startPoint: UnitPoint(x: 0.5, y: 0.35), endPoint: .bottom)
                VStack(alignment: .leading, spacing: 1) { Text(p.name).font(.system(size: 17, weight: .bold)); Text(time.map { "\(p.region), best \($0)" } ?? p.region).font(.system(size: 13)).foregroundStyle(Color(0xdbe3e6)) }
                    .lineLimit(1).shadow(color: .black.opacity(0.9), radius: 3, y: 1).padding(12)
            }.frame(height: 142).clipShape(RoundedRectangle(cornerRadius: 10)).overlay(RoundedRectangle(cornerRadius: 10).stroke(on ? Color.brand : .clear, lineWidth: 3)).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : []).simultaneousGesture(TapGesture(count: 2).onEnded { game.pick.place = p.id; game.startFlight() })
    }
}

/// How the landing went, in numbers.
struct LandingView: View {
    let card: LandingCard
    private var metal: Color { switch card.medal { case .gold: return Color(0xffc857); case .silver: return Color(0xc9d3da); case .bronze: return Color(0xd08a55); case nil: return .dim } }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !card.runway.isEmpty { Text(card.runway).font(.system(size: 13)).foregroundStyle(Color.dim) }
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible())], spacing: 10) {
                ForEach(card.rows) { r in
                    VStack(alignment: .leading, spacing: 2) { Text(r.id).font(.system(size: 13)).foregroundStyle(Color.dim); Text(r.value).font(.system(size: 21, weight: .semibold)).monospacedDigit(); Text(r.note.isEmpty ? " " : r.note).font(.system(size: 12)).foregroundStyle(Color(0xd3dce0)) }
                        .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading).padding(12).background(Color.paper.opacity(0.08), in: RoundedRectangle(cornerRadius: 8)).accessibilityElement(children: .combine)
                }
            }
            HStack(spacing: 10) {
                Image(systemName: card.medal == nil ? "medal" : "medal.fill").font(.system(size: 22)).foregroundStyle(metal)
                Text(card.record ? "New personal best landing" : "Personal best landing").font(.system(size: 14, weight: .semibold)); Spacer()
                Text("\(card.medal.map { $0.rawValue + ", " } ?? "")\(card.best) of 100").font(.system(size: 14)).monospacedDigit()
            }.padding(12).background(metal.opacity(0.14), in: RoundedRectangle(cornerRadius: 8)).accessibilityElement(children: .combine)
        }
    }
}

/// Famous landmarks to fly to, and final approaches at real airports.
struct SightsView: View {
    @ObservedObject var game: Game
    @State private var query = ""
    @State private var message = ""
    @State private var busy = false
    private func has(_ t: String...) -> Bool { let q = query.trimmingCharacters(in: .whitespaces); return q.isEmpty || t.contains { $0.localizedCaseInsensitiveContains(q) } }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                Text("Jump to").font(.system(size: 26, weight: .bold)); Segments(title: "", items: [(false, "Landmarks"), (true, "Final approaches")], disabled: [], value: $game.jumpPorts); Spacer()
                Button("Done") { game.showSights = false }.buttonStyle(Push()).keyboardShortcut(.cancelAction)
            }
            Text(game.jumpPorts ? "Start 3 miles from the runway, lined up into the wind, in the weather there right now." : "Click one to fly towards it. Fly close to find it: \(game.found) of \(Sight.all.count) so far.").font(.system(size: 14)).foregroundStyle(Color(0xd3dce0)).padding(.top, 6)
            HStack(spacing: 10) {
                TextField(game.jumpPorts ? "Any airport in the world, by name or code" : "Any place in the world", text: $query).textFieldStyle(.plain).font(.system(size: 15)).padding(10).background(Color.paper.opacity(0.08), in: RoundedRectangle(cornerRadius: 8)).onSubmit(go)
                Button(busy ? "Looking" : "Fly there") { go() }.buttonStyle(Push()).disabled(busy || query.trimmingCharacters(in: .whitespaces).isEmpty)
            }.padding(.top, 12).padding(.bottom, message.isEmpty ? 14 : 6)
            if !message.isEmpty { Text(message).font(.system(size: 13)).foregroundStyle(Color(0xffc857)).padding(.bottom, 10) }
            ScrollView { LazyVGrid(columns: [GridItem(.adaptive(minimum: 230), spacing: 10)], spacing: 10) {
                if game.jumpPorts { ForEach(Port.all.filter { has($0.name, $0.code, $0.region) }) { port($0) } } else { ForEach(Sight.all.filter { has($0.name, $0.region) }) { row($0) } }
            } }
        }.padding(28).frame(maxWidth: 1040, maxHeight: 720).background(Color.ink.opacity(0.95), in: RoundedRectangle(cornerRadius: 14)).padding(30)
            .frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.ink.opacity(0.6))
    }
    private func go() {
        let q = query.trimmingCharacters(in: .whitespaces); if q.isEmpty || busy { return }
        if game.jumpPorts, let p = Port.all.first(where: { $0.code.caseInsensitiveCompare(q) == .orderedSame }) { return game.final(at: p) }
        busy = true; message = ""; Task { let m = await game.jump(q); await MainActor.run { message = m ?? ""; busy = false } }
    }
    private func port(_ p: Port) -> some View {
        Button { game.final(at: p) } label: {
            HStack(spacing: 10) {
                Text(p.code).font(.system(size: 13, weight: .bold, design: .monospaced)).foregroundStyle(Color(0xffc857)).frame(width: 34, alignment: .leading)
                VStack(alignment: .leading, spacing: 1) { Text(p.name).font(.system(size: 14, weight: .semibold)); Text(p.note).font(.system(size: 12)).foregroundStyle(Color.dim) }
                Spacer(minLength: 0)
            }.lineLimit(1).padding(10).background(Color.paper.opacity(0.07), in: RoundedRectangle(cornerRadius: 8)).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
    private func row(_ s: Sight) -> some View {
        let got = game.best[s.key] != nil
        return Button { game.fly(to: s) } label: {
            HStack(spacing: 10) {
                Image(systemName: got ? "checkmark.circle.fill" : "circle").foregroundStyle(got ? Color(0xffc857) : .dim)
                VStack(alignment: .leading, spacing: 1) { Text(s.name).font(.system(size: 14, weight: .semibold)); Text(s.region).font(.system(size: 12)).foregroundStyle(Color.dim) }
                Spacer(minLength: 0)
            }.lineLimit(1).padding(10).background(Color.paper.opacity(got ? 0.14 : 0.07), in: RoundedRectangle(cornerRadius: 8)).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

struct Stars: View {
    let count: Int, size: CGFloat
    var body: some View { HStack(spacing: size * 0.18) { ForEach(0..<3, id: \.self) { Image(systemName: $0 < count ? "star.fill" : "star").foregroundStyle($0 < count ? Color(0xffc857) : .dim) } }.font(.system(size: size)).accessibilityElement().accessibilityLabel("\(count) of 3 stars") }
}

struct MissionsView: View {
    @ObservedObject var game: Game
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text("Missions").font(.system(size: 26, weight: .bold)); Text("\(game.earned) of \(Mission.all.count * 3) stars").font(.system(size: 15)).foregroundStyle(Color.dim); Spacer()
                Button("Done") { game.showMissions = false }.buttonStyle(Push()).keyboardShortcut(.cancelAction)
            }.padding(.bottom, 14)
            ScrollViewReader { scroll in
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach([Mission.Kind.tour, .delivery, .glide], id: \.self) { kind in
                            Text(kind.rawValue).font(.system(size: 16, weight: .semibold)).padding(.top, kind == .tour ? 0 : 12)
                            Text(rules(kind)).font(.system(size: 13)).foregroundStyle(Color(0xd3dce0)).fixedSize(horizontal: false, vertical: true).padding(.top, -7)
                            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) { ForEach(Mission.all.filter { $0.kind == kind }) { row($0).id($0.id) } }
                        }
                    }
                }.onChange(of: game.chosen) { _, i in withAnimation { scroll.scrollTo(Mission.all[i].id) } }
            }
        }.padding(28).frame(maxWidth: 1040, maxHeight: 760).background(Color.ink.opacity(0.95), in: RoundedRectangle(cornerRadius: 14)).padding(30)
            .frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.ink.opacity(0.6))
    }
    private func rules(_ k: Mission.Kind) -> String {
        switch k {
        case .tour: return "Fly past each sight in order. Faster earns more stars."
        case .delivery: return "Take off, fly there and land. The landing counts most, then the state of the load, then time."
        case .glide, .route: return "No engine and one chance. Glide to the runway and land."
        }
    }
    private func row(_ m: Mission) -> some View {
        let on = game.padConnected && Mission.all[game.chosen] == m, best = game.best[m.key]
        return Button { game.start(m) } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack { Text(m.name).font(.system(size: 14, weight: .semibold)); Spacer(minLength: 6); Stars(count: Int(game.best[m.starKey] ?? 0), size: 11) }
                Text(m.brief).font(.system(size: 12)).foregroundStyle(Color(0xd3dce0)).lineLimit(2).frame(maxWidth: .infinity, minHeight: 30, alignment: .topLeading)
                Text(Spec.named(m.aircraft).name + (best.map { m.kind == .tour ? ", best \(formatTime($0))" : ", best \(Int($0)) of 100" } ?? "")).font(.system(size: 12)).foregroundStyle(Color.dim)
            }.lineLimit(1).padding(12).background(Color.paper.opacity(on ? 0.2 : 0.07), in: RoundedRectangle(cornerRadius: 8)).overlay(RoundedRectangle(cornerRadius: 8).stroke(on ? Color.brand : .clear, lineWidth: 2)).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

struct LoadingView: View {
    @ObservedObject var game: Game
    var body: some View {
        VStack(spacing: 12) {
            Text(game.loadingText).font(.system(size: 18, weight: .semibold))
            Capsule().fill(Color.paper.opacity(0.2)).frame(width: 260, height: 5).overlay(alignment: .leading) { Capsule().fill(Color.brand).frame(width: 260 * min(1, game.progress), height: 5) }
        }.frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.ink.opacity(0.45))
    }
}

struct Card<Content: View>: View {
    var width: CGFloat = 560
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }.padding(28).frame(width: width, alignment: .leading)
            .background(Color.ink.opacity(0.95), in: RoundedRectangle(cornerRadius: 14)).background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
            .frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.ink.opacity(0.45))
    }
}

struct PanelView: View {
    @ObservedObject var game: Game
    @State private var onPad: Bool? // nil follows whichever is plugged in
    private let keys = [("↓ ↑", "Nose up, nose down"), ("← →", "Roll"), ("A D", "Rudder, steer on ground"), ("W S", "Throttle. S backs up when stopped"), ("E", "Turbo, hold"), ("Space", "Brakes, airbrake"), ("G", "Landing gear"), ("F V", "Flaps down, up"), ("1 2 3", "Choose an airport ahead"), ("X", "Fast forward on autopilot"), ("J", "Skip ahead on a route"), ("P", "Autopilot: hold, to airport, off"), ("C", "Change camera"), ("Drag", "Look around"), ("R", "Restart"), ("N", "Big map, + and − zoom"), ("H M T", "Hide display, mute, stats"), ("Esc", "Pause")]
    var body: some View {
        Card(width: 610) {
            if let n = game.stars, game.mode == .finished { Stars(count: n, size: 30).padding(.bottom, 12) }
            Text(game.panel.title).font(.system(size: 26, weight: .bold))
            if !game.panel.text.isEmpty { Text(game.panel.text).font(.system(size: 15)).foregroundStyle(Color(0xd3dce0)).padding(.top, 6) }
            if game.mode == .finished, let c = game.landed { LandingView(card: c).padding(.top, 16) }
            HStack(spacing: 10) {
                if game.mode == .paused { Button("Resume") { game.resume() }.buttonStyle(Push(primary: true)).keyboardShortcut(.defaultAction); Button("Restart") { game.startFlight() }.buttonStyle(Push()) }
                else { Button(game.mode == .finished ? (game.lesson != nil ? "Do it again" : game.mission != nil ? "Fly it again" : game.pick.landing || game.short != nil ? "Land again" : "Race again") : game.mode == .error ? "Try again" : "Restart") { game.startFlight() }.buttonStyle(Push(primary: true)).keyboardShortcut(.defaultAction) }
                Button(game.lesson != nil ? (game.mode == .finished ? "Menu" : "End tutorial") : game.mission?.kind == .route ? "Plan a route" : game.mission != nil ? "Missions" : "Change flight") { game.leave() }.buttonStyle(Push())
                if game.mode == .paused { Button("Options") { game.showOptions = true }.buttonStyle(Push()) }
            }.padding(.top, 18)
            if game.mode == .paused || game.canReplay || game.canPhoto {
                HStack(spacing: 10) {
                    if game.mode != .error && game.canReplay { Button("Replay") { game.startReplay() }.buttonStyle(Push()) }
                    if game.mode != .error && game.canPhoto { Button("Photo") { game.startPhoto() }.buttonStyle(Push()) }
                    if game.mode == .paused && game.canSave { Button(game.saved != nil && !game.carried ? "Replace saved flight and quit" : "Save and quit") { game.saveAndQuit() }.buttonStyle(Push()) }
                    if game.mode == .paused { Button("Multiplayer") { game.showFriends = true }.buttonStyle(Push()); Button("Offline areas") { game.showOffline = true }.buttonStyle(Push()) }
                }.padding(.top, 10)
            }
            if game.mode == .paused {
                Divider().padding(.vertical, 18)
                let pad = onPad ?? game.padConnected
                HStack { Segments(title: "Controls", items: [(false, "Keyboard"), (true, "Controller")], disabled: [], value: Binding(get: { pad }, set: { onPad = $0 })); Spacer(); Text(!pad ? "" : game.padConnected ? "Controller connected" : "No controller connected").font(.system(size: 13)).foregroundStyle(Color.dim) }.padding(.bottom, 14)
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 16, alignment: .topLeading), GridItem(.flexible(), alignment: .topLeading)], alignment: .leading, spacing: 8) {
                    ForEach(pad ? Pad.guide : keys, id: \.0) { k, v in HStack(alignment: .firstTextBaseline, spacing: 12) { Text(k).fontWeight(.bold).frame(width: pad ? 108 : 52, alignment: .leading); Text(v).foregroundStyle(Color(0xd3dce0)).fixedSize(horizontal: false, vertical: true) }.font(.system(size: pad ? 13 : 14)) }
                }
            }
        }
    }
}

struct FriendsView: View {
    @ObservedObject var game: Game
    @State private var address = ""
    @State private var wrong = false
    private func connect() { if address.trimmingCharacters(in: .whitespaces).isEmpty { return }; wrong = Friends.address(address) == nil; if !wrong { game.opts.friendAt = address.trimmingCharacters(in: .whitespaces); game.friends.call(address) } }
    var body: some View {
        Card {
            Text("Multiplayer").font(.system(size: 26, weight: .bold))
            HStack { VStack(alignment: .leading, spacing: 1) { Text("Fly with others on this Wi-Fi").font(.system(size: 15)); Text("They see your name, aircraft and where you are").font(.system(size: 13)).foregroundStyle(Color.dim) }; Spacer(minLength: 20)
                Toggle("Fly with others on this Wi-Fi", isOn: $game.opts.multi).labelsHidden().toggleStyle(.switch).tint(.brand) }.padding(.top, 16)
            if game.opts.multi {
                HStack { Text("Your name").font(.system(size: 15)); Spacer(minLength: 20)
                    TextField("Pilot", text: Binding(get: { game.opts.callsign }, set: { game.opts.callsign = String($0.prefix(16)) })).textFieldStyle(.plain).font(.system(size: 15)).padding(.vertical, 7).padding(.horizontal, 10).frame(width: 200)
                        .background(Color.ink.opacity(0.75), in: RoundedRectangle(cornerRadius: 8)).overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.paper.opacity(0.16))) }.padding(.top, 12)
                HStack { VStack(alignment: .leading, spacing: 1) { Text("Join by address").font(.system(size: 15)); Text("If the other Mac does not show up").font(.system(size: 13)).foregroundStyle(Color.dim) }; Spacer(minLength: 20)
                    TextField("", text: $address, prompt: Text("192.168.1.20").foregroundColor(.dim)).textFieldStyle(.plain).font(.system(size: 15)).padding(.vertical, 7).padding(.horizontal, 10).frame(width: 150)
                        .background(Color.ink.opacity(0.75), in: RoundedRectangle(cornerRadius: 8)).overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.paper.opacity(0.16))).onSubmit(connect).onAppear { address = game.opts.friendAt }
                    if game.opts.friendAt.isEmpty || game.opts.friendAt != address { Button("Connect", action: connect).buttonStyle(Push()) } else { Button("Stop") { game.opts.friendAt = ""; game.friends.call(""); address = "" }.buttonStyle(Push()) } }.padding(.top, 12)
                if wrong { Text("That is not an address. It looks like 192.168.1.20").font(.system(size: 13)).foregroundStyle(Color(0xffc857)).padding(.top, 6) }
                else if !game.handNote.isEmpty { Text(game.handNote).font(.system(size: 13)).foregroundStyle(game.handNote == "Connected" ? Color.dim : Color(0xffc857)).fixedSize(horizontal: false, vertical: true).padding(.top, 6) }
                if !game.ownAddress.isEmpty { Text("This Mac's address: \(game.ownAddress)").font(.system(size: 13)).foregroundStyle(Color.dim).textSelection(.enabled).padding(.top, 6) }
                InternetView(game: game)
                Rectangle().fill(Color.paper.opacity(0.16)).frame(height: 1).padding(.vertical, 16)
                if !game.matesNote.isEmpty { Text(game.matesNote).font(.system(size: 14)).foregroundStyle(Color(0xffc857)).fixedSize(horizontal: false, vertical: true) }
                else if game.mates.isEmpty { Text("Looking for other players. They need Skybound open on the same Wi-Fi, with multiplayer on.").font(.system(size: 14)).foregroundStyle(Color(0xd3dce0)).fixedSize(horizontal: false, vertical: true) }
                ForEach(Array(game.mates.enumerated()), id: \.element.id) { i, m in
                    HStack { VStack(alignment: .leading, spacing: 1) { Text(m.name).font(.system(size: 15, weight: .semibold)); Text(m.note).font(.system(size: 13)).foregroundStyle(Color.dim) }.lineLimit(1); Spacer(minLength: 12)
                        Button("Fly beside") { game.join(m.id) }.buttonStyle(Push()).disabled(!m.flying).opacity(m.flying ? 1 : 0.4) }
                        .padding(8).background(Color.paper.opacity(game.padConnected && i == game.matePick ? 0.14 : 0), in: RoundedRectangle(cornerRadius: 8))
                }
                if !game.mates.isEmpty { Text("You take over their weather and light. If you fly into each other, you both crash.").font(.system(size: 13)).foregroundStyle(Color.dim).padding(.top, 10) }
            }
            Button("Done") { game.showFriends = false }.buttonStyle(Push(primary: true)).keyboardShortcut(.defaultAction).padding(.top, 20)
        }
    }
}

/// Playing over the internet: this group's code to send to friends, and a place for theirs.
struct InternetView: View {
    @ObservedObject var game: Game
    @State private var code = ""
    @State private var wrong = false
    @State private var copied = false
    private func connect() { if code.trimmingCharacters(in: .whitespaces).isEmpty { return }; wrong = !game.joinGroup(code) }
    private var note: (text: String, bad: Bool) {
        let w = game.wide
        if !w.trouble.isEmpty { return (w.trouble, true) }
        let here = w.straight + w.passed
        if w.calling > 60 { return ("No answer yet. Your friend has to put your code in too, the one shown here now, and keep the game open.", true) }
        if w.calling > 0 { return ("Calling. Your friend has to put your code in too.", false) }
        if here > 0 { return ("Connected to \(here) " + (here == 1 ? "player" : "players") + (w.passed > 0 ? ", \(w.passed) through another player" : ""), false) }
        if w.code == nil { return ("Finding this Mac's internet address", false) }
        if w.strict { return ("Your network is a strict kind, so some friends may not be able to connect.", true) }
        return ("Send your code to a friend and put theirs in here. You both do this, and nobody has to change a router.", false)
    }
    var body: some View {
        HStack { VStack(alignment: .leading, spacing: 1) { Text("Play over the internet").font(.system(size: 15)); Text("Straight between your Macs. Cloudflare, Google and Nextcloud are asked only for this Mac's internet address, which players can see too").font(.system(size: 13)).foregroundStyle(Color.dim).fixedSize(horizontal: false, vertical: true) }; Spacer(minLength: 20)
            Toggle("Play over the internet", isOn: $game.wideOn).labelsHidden().toggleStyle(.switch).tint(.brand) }.padding(.top, 16)
        if game.wideOn {
            if let c = game.wide.code {
                Text("Your code").font(.system(size: 15)).padding(.top, 10)
                HStack { Text(c).font(.system(size: 15, weight: .semibold, design: .monospaced)).textSelection(.enabled).lineLimit(1).minimumScaleFactor(0.8); Spacer(minLength: 12)
                    Button(copied ? "Copied" : "Copy") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(c, forType: .string); copied = true; DispatchQueue.main.asyncAfter(deadline: .now() + 2) { copied = false } }.buttonStyle(Push()) }.padding(.top, 2)
            }
            HStack { Text("Friend's code").font(.system(size: 15)); Spacer(minLength: 12)
                TextField("", text: $code, prompt: Text("Paste it here").foregroundColor(.dim)).textFieldStyle(.plain).font(.system(size: 14)).padding(.vertical, 7).padding(.horizontal, 10).frame(width: 220)
                    .background(Color.ink.opacity(0.75), in: RoundedRectangle(cornerRadius: 8)).overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.paper.opacity(0.16))).onSubmit(connect)
                Button("Join", action: connect).buttonStyle(Push()) }.padding(.top, 10)
            let n = wrong ? (text: "That code is not complete. It has six groups of four.", bad: true) : note
            Text(n.text).font(.system(size: 13)).foregroundStyle(n.bad ? Color(0xffc857) : Color.dim).fixedSize(horizontal: false, vertical: true).padding(.top, 6)
        }
    }
}

/// Saves areas to fly over without internet, and lists the saved ones.
struct OfflineView: View {
    @ObservedObject var game: Game
    @ObservedObject var store: Offline
    @State private var km = 22.0
    @State private var doomed: String? // pressed Delete once
    private func size(_ b: Double) -> String { b < 1e6 ? "under 1 MB" : b < 1e9 ? "\(Int((b / 1e6).rounded())) MB" : String(format: "%.1f GB", b / 1e9) }
    private func far(_ km: Double) -> String { game.opts.units == "metric" ? "\(Int(km)) km" : "\(Int((km / 1.852).rounded())) nm" }
    private func note(_ a: Offline.Area) -> String { "\(far(a.km)) around, \(size(Double(a.bytes)))" + (a.left > 0 ? ", not finished" : a.fewer ? ", fewer buildings near the edge" : "") }
    var body: some View {
        let spot = game.offlineSpot, plan = Offline.plan(lon: spot.lon, lat: spot.lat, km: km), usa = Offline.usgs(spot.lon, spot.lat)
        Card {
            Text("Offline areas").font(.system(size: 26, weight: .bold))
            Text("Save an area while you have internet, and you can fly there without it.").font(.system(size: 15)).foregroundStyle(Color(0xd3dce0)).padding(.top, 6)
            if let j = store.job {
                VStack(alignment: .leading, spacing: 8) {
                    HStack { Text("Saving \(j.name)").font(.system(size: 15, weight: .semibold)).lineLimit(1); Spacer(); Text(size(Double(j.bytes))).font(.system(size: 13)).monospacedDigit().foregroundStyle(Color.dim) }
                    ProgressView(value: min(1, Double(j.done) / Double(max(1, j.total)))).tint(.brand)
                    HStack { Text("You can keep playing while it saves.").font(.system(size: 13)).foregroundStyle(Color.dim); Spacer(); Button("Stop") { store.stop() }.buttonStyle(Push()) }
                }.padding(.top, 18)
            } else {
                HStack(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(spot.name).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                        Segments(title: "", items: Offline.sizes.map { ($0.km, $0.name) }, disabled: [], value: $km)
                    }
                    Spacer(minLength: 16)
                    Button("Save this area") { doomed = nil; store.save(name: spot.name, lon: spot.lon, lat: spot.lat, km: km, game.globe.vectors) }.buttonStyle(Push(primary: true))
                }.padding(.top, 18)
                Text("\(far(km)) around, roughly \(size(Offline.megabytes(plan) * 0.8e6)) to \(size(Offline.megabytes(plan) * 2.2e6)). " + (usa ? "Pictures come from the U.S. Geological Survey." : "Pictures come from Sentinel-2, as online. Hills, buildings and runways are the same.")).font(.system(size: 13)).foregroundStyle(Color.dim).fixedSize(horizontal: false, vertical: true).padding(.top, 10)
            }
            if !store.note.isEmpty { Text(store.note).font(.system(size: 14)).foregroundStyle(Color(0xffc857)).fixedSize(horizontal: false, vertical: true).padding(.top, 12) }
            if !listed.isEmpty {
                Rectangle().fill(Color.paper.opacity(0.16)).frame(height: 1).padding(.vertical, 16)
                if listed.count > 5 { ScrollView { list.padding(.trailing, 14) }.frame(height: 270) } else { list }
            }
            Button("Done") { game.showOffline = false }.buttonStyle(Push()).keyboardShortcut(.cancelAction).padding(.top, 20)
        }
    }
    private var listed: [Offline.Area] { store.areas.filter { $0.id != store.job?.id } }
    private var list: some View {
        VStack(spacing: 12) { ForEach(listed) { a in
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) { Text(a.name).font(.system(size: 15, weight: .semibold)); Text(note(a)).font(.system(size: 13)).foregroundStyle(Color.dim) }.lineLimit(1)
                Spacer(minLength: 8)
                if doomed == a.id { Button("Keep") { doomed = nil }.buttonStyle(Push()); Button("Delete it") { doomed = nil; store.delete(a) }.buttonStyle(Push()) } else {
                    if a.left > 0 { Button("Continue") { store.save(name: a.name, lon: a.lon, lat: a.lat, km: a.km, game.globe.vectors) }.buttonStyle(Push()).disabled(store.job != nil) }
                    Button("Fly") { game.fly(over: a) }.buttonStyle(Push()); Button("Delete") { doomed = a.id }.buttonStyle(Push())
                }
            }
        } }
    }
}

struct OptionsView: View {
    @ObservedObject var game: Game
    private func row<V: View>(_ title: String, _ note: String = "", @ViewBuilder _ control: () -> V) -> some View {
        VStack(spacing: 0) {
            HStack { VStack(alignment: .leading, spacing: 1) { Text(title).font(.system(size: 15)); if !note.isEmpty { Text(note).font(.system(size: 13)).foregroundStyle(Color.dim) } }; Spacer(minLength: 20); control().labelsHidden() }.padding(.vertical, 9)
            Rectangle().fill(Color.paper.opacity(0.16)).frame(height: 1)
        }
    }
    private func pick(_ v: Binding<String>, _ items: [(String, String)]) -> some View { Picker("", selection: v) { ForEach(items, id: \.0) { Text($0.1).tag($0.0) } }.frame(width: 270, alignment: .trailing) }
    var body: some View {
        Card {
            HStack(alignment: .center) { Text("Options").font(.system(size: 26, weight: .bold)); Spacer(); Segments(title: "", items: [(false, "Game"), (true, "Graphics")], disabled: [], value: $game.graphicsPage) }.padding(.bottom, 6)
            ViewThatFits(in: .vertical) { page; ScrollView { page.padding(.trailing, 14) } } // scrolls in a small window
            Button("Done") { game.showOptions = false }.buttonStyle(Push(primary: true)).keyboardShortcut(.defaultAction).padding(.top, 18)
        }
    }
    @ViewBuilder private var page: some View { if game.graphicsPage { graphics } else { rows } }
    private func choose<T: Hashable>(_ v: Binding<T>, _ items: [(T, String)]) -> some View { Picker("", selection: v) { ForEach(items, id: \.0) { Text($0.1).tag($0.0) } }.frame(width: 220, alignment: .trailing) }
    private func on(_ v: Binding<Bool>) -> some View { Toggle("", isOn: v).toggleStyle(.switch).tint(.brand) }
    private func slide(_ v: Binding<Double>, _ r: ClosedRange<Double>, _ step: Double, _ text: String) -> some View { HStack { Slider(value: v, in: r, step: step).frame(width: 160).tint(.brand); Text(text).font(.system(size: 13)).monospacedDigit().frame(width: 52, alignment: .trailing) } }
    /// Width over height of the screen the game is on.
    private var shape: Double { (NSApp?.keyWindow?.screen ?? NSScreen.main).map { Double($0.frame.width / max($0.frame.height, 1)) } ?? 16.0 / 10 }
    private var graphics: some View {
        let g = game.opts.gfx
        return VStack(alignment: .leading, spacing: 0) {
            Group {
                VStack(alignment: .leading, spacing: 4) {
                    HStack { Text("Frames or graphics").font(.system(size: 15, weight: .semibold)); Spacer(); Text(game.opts.sliderName).font(.system(size: 15)).foregroundStyle(Color.dim) }
                    HStack(spacing: 12) { Text("Most frames"); Slider(value: $game.opts.slider, in: 0...1, step: 0.05).tint(.brand); Text("Best picture") }.font(.system(size: 13))
                    Text("Sets everything below in one go").font(.system(size: 13)).foregroundStyle(Color.dim)
                }.padding(.vertical, 9)
                Rectangle().fill(Color.paper.opacity(0.16)).frame(height: 1)
                row("Resolution", "Drawn at this size, then enlarged to fit") { choose($game.opts.gfx.lines, Graphics.sizes(shape, using: g.lines)) }
                row("Adjust resolution by itself", "Lowers it only when the Mac cannot keep up") { on($game.opts.gfx.adapt) }
                row("Frame rate", "Display follows your screen, up to its fastest") { choose($game.opts.gfx.fps, [(0, "Display"), (30, "30, saves battery"), (60, "60"), (120, "120")]) }
                row("Edge smoothing", g.smooth == Renderer.samples ? "" : "Quit and reopen the game to apply") { choose($game.opts.gfx.smooth, [(2, "2x, faster"), (4, "4x, smoother")]) }
            }
            Group {
                row("Ground sharpness", "Sharper loads more satellite pictures") { choose($game.opts.gfx.ground, [(1.7, "Low"), (1.35, "Medium"), (1.1, "High"), (1.0, "Very high"), (0.8, "Maximum")]) }
                row("Detailed cliffs", "Rock layers and cracks on steep ground") { on($game.opts.gfx.cliffs) }
                row("3D buildings", "City shapes from OpenStreetMap") { on($game.opts.buildings) }
                if game.opts.buildings {
                    row("Building distance") { slide($game.opts.gfx.cityRange, 3...20, 1, "\(Int(g.cityRange)) km") }
                    row("Small buildings") { choose($game.opts.gfx.cityDetail, [(3.0, "Near only"), (2.0, "Normal"), (1.2, "Far away too")]) }
                }
                row("3D trees") { on($game.opts.trees) }
                if game.opts.trees { row("Tree distance") { slide($game.opts.gfx.treeRange, 0.5...6, 0.5, String(format: "%.1f km", g.treeRange)) } }
            }
            Group {
                row("Clouds") { on($game.opts.clouds) }
                if game.opts.clouds { row("Cloud detail") { choose($game.opts.gfx.clouds, [(0, "Low"), (1, "Medium"), (2, "High")]) } }
                row("Lighting", "Glow, sun rays, soft corners and mountain shadows") { choose($game.opts.gfx.light, [(0, "Plain"), (1, "Glow and rays"), (2, "Full"), (3, "Full, finer")]) }
                row("Photographed skies", "Real skies, matched to the sun and the weather") { on($game.opts.gfx.skies) }
                row("Light in the air", "Sunbeams through clouds and past mountains") { choose($game.opts.gfx.shafts, [(0, "Off"), (1, "Normal"), (2, "Fine")]) }
                row("Reflections") { choose($game.opts.gfx.mirrors, [(0, "Off"), (1, "Water and wet ground"), (2, "Also glass and aircraft")]) }
                row("Motion blur", "Your own aircraft stays sharp") { choose($game.opts.gfx.motion, [(0, "Off"), (1, "Normal"), (2, "Strong")]) }
                row("Shadows", "From buildings and trees") { choose($game.opts.gfx.shadows, [(0, "Off"), (1, "Soft"), (2, "Normal"), (3, "Fine")]) }
                row("Field of view") { slide($game.opts.gfx.fov, 50...85, 1, "\(Int(g.fov))°") }
                row("Brightness") { slide($game.opts.gfx.bright, -1...1, 0.1, String(format: "%+.1f", g.bright)) }
                row("Colour") { slide($game.opts.gfx.colour, 0.5...1.5, 0.05, "\(Int((g.colour * 100).rounded()))%") }
                Button("Reset picture settings") { var x = game.opts.gfx; let d = Graphics(); x.fov = d.fov; x.bright = d.bright; x.colour = d.colour; x.fps = d.fps; x.smooth = d.smooth; x.adapt = d.adapt; game.opts.gfx = x; game.opts.quality = "mid" }.buttonStyle(Push()).padding(.top, 12)
            }
        }
    }
    private var rows: some View {
        VStack(alignment: .leading, spacing: 0) {
            row("Flight assist", "Levels the wings and prevents stalls") { Toggle("", isOn: $game.opts.assist).toggleStyle(.switch).tint(.brand) }
            row("Up arrow raises the nose", "Off matches a real control stick") { Toggle("", isOn: $game.opts.invert).toggleStyle(.switch).tint(.brand) }
            row("Controller vibration", "Turn off if your controller will not stop shaking") { Toggle("", isOn: $game.opts.rumble).toggleStyle(.switch).tint(.brand) }
            row("Runway finder", "Leads you to a runway and lines you up with it") { Toggle("", isOn: $game.opts.finder).toggleStyle(.switch).tint(.brand) }
            row("Extra realism", "Bumpy air, sonic booms, and a darker view under heavy g") { Toggle("", isOn: $game.opts.real).toggleStyle(.switch).tint(.brand) }
            row("Lightning", "Bright flashes when the sky is stormy") { Toggle("", isOn: $game.opts.lightning).toggleStyle(.switch).tint(.brand) }
            row("Time of day", "Your light setting is where a flight starts") { Segments(title: "", items: [(0.0, "Stands still"), (1.0, "Real time"), (60.0, "60x faster")], disabled: [], value: $game.opts.sunRate) }
            row("Fuel", "It burns with the throttle and can run out. Park at an airport to refuel") { Toggle("", isOn: $game.opts.fuel).toggleStyle(.switch).tint(.brand) }
            row("Aircraft, cars and boats") { Toggle("", isOn: $game.opts.traffic).toggleStyle(.switch).tint(.brand) }
            row("Show nearby sights", "Names famous places you have not found yet") { Toggle("", isOn: $game.opts.sights).toggleStyle(.switch).tint(.brand) }
            row("Sound") { Toggle("", isOn: $game.opts.sound).toggleStyle(.switch).tint(.brand) }
            row("Cockpit voice", "Calls out heights and warnings") { Toggle("", isOn: $game.opts.voice).toggleStyle(.switch).tint(.brand) }
            row("Stats overlay", "Frame rate and flight data, or press T") { Toggle("", isOn: $game.opts.stats).toggleStyle(.switch).tint(.brand) }
            row("Units") { pick($game.opts.units, [("aviation", "Knots, feet"), ("metric", "km/h, metres")]) }
            row("Imagery") { pick($game.opts.imagery, Source.all.map { ($0.id, $0.name) }) }
            if game.opts.imagery == "custom" { row("Tile address", "https with {z}, {x} and {y}. You are responsible for its terms") { TextField("https://…/{z}/{x}/{y}.jpg", text: $game.opts.custom).textFieldStyle(.roundedBorder) } }
            if let s = Source.service(game.opts.imagery) { row("Your key", "From \(s.from). Its terms and any charges are yours") { SecureField("Empty uses Sentinel-2", text: Binding(get: { game.opts.keys[s.id] ?? "" }, set: { game.opts.keys[s.id] = $0 })).textFieldStyle(.roundedBorder).frame(width: 200) } }
            row("Refine the ground", "Sharpens the photos and adds fine texture up close. Off for maps that forbid it") { on($game.opts.refine) }
            if game.opts.imagery == "anz" { row("LINZ Basemaps key", "Free from basemaps.linz.govt.nz, for New Zealand") { SecureField("Empty uses Sentinel-2", text: $game.opts.linz).textFieldStyle(.roundedBorder).frame(width: 200) } }
            row("Google 3D cities", "Needs your key. Google may bill") {
                HStack { SecureField("Paste key here", text: $game.opts.google).textFieldStyle(.roundedBorder).frame(width: 170); Toggle("", isOn: $game.opts.googleOn).toggleStyle(.switch).tint(.brand).disabled(game.opts.google.isEmpty) }
            }
        }
    }
}
