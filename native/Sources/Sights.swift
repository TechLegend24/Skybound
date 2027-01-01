// Famous places to find. Fly close to one to add it to your collection.
import Foundation
import simd

struct Sight: Identifiable {
    let id, name, region: String, lon, lat: Double, natural: Bool
    var near: Double { natural ? 2600 : 1000 } // how close counts, in metres over the ground
    init(_ id: String, _ name: String, _ region: String, _ lon: Double, _ lat: Double, natural: Bool = false) { self.id = id; self.name = name; self.region = region; self.lon = lon; self.lat = lat; self.natural = natural }

    static let all: [Sight] = [
        Sight("golden", "Golden Gate Bridge", "San Francisco", -122.4785, 37.8197), Sight("baybridge", "Bay Bridge", "San Francisco", -122.3778, 37.7983),
        Sight("liberty", "Statue of Liberty", "New York", -74.0445, 40.6892), Sight("brooklyn", "Brooklyn Bridge", "New York", -73.9968, 40.7061), Sight("empire", "Empire State Building", "New York", -73.98566, 40.74844), Sight("verrazzano", "Verrazzano Bridge", "New York", -74.0447, 40.6063),
        Sight("eiffel", "Eiffel Tower", "Paris", 2.2945, 48.85826), Sight("towerbridge", "Tower Bridge", "London", -0.0754, 51.5055), Sight("bigben", "Big Ben", "London", -0.1246, 51.5007), Sight("stonehenge", "Stonehenge", "England", -1.8262, 51.1789),
        Sight("opera", "Sydney Opera House", "Sydney", 151.21515, -33.8571), Sight("harbour", "Sydney Harbour Bridge", "Sydney", 151.2107, -33.8523), Sight("uluru", "Uluru", "Australia", 131.0369, -25.3444, natural: true),
        Sight("christ", "Christ the Redeemer", "Rio de Janeiro", -43.21179, -22.95162), Sight("sugarloaf", "Sugarloaf Mountain", "Rio de Janeiro", -43.1566, -22.949),
        Sight("burj", "Burj Khalifa", "Dubai", 55.2744, 25.1972), Sight("palm", "Palm Jumeirah", "Dubai", 55.139, 25.1124, natural: true),
        Sight("arch", "Gateway Arch", "St. Louis", -90.1848, 38.6247), Sight("cntower", "CN Tower", "Toronto", -79.3871, 43.6426), Sight("needle", "Space Needle", "Seattle", -122.3493, 47.6205), Sight("rushmore", "Mount Rushmore", "South Dakota", -103.4591, 43.8791),
        Sight("tokyotower", "Tokyo Tower", "Tokyo", 139.7454, 35.6586), Sight("skytree", "Tokyo Skytree", "Tokyo", 139.8107, 35.7101), Sight("fuji", "Mount Fuji", "Japan", 138.7274, 35.3606, natural: true), Sight("akashi", "Akashi Kaikyo Bridge", "Kobe", 135.0217, 34.617),
        Sight("giza", "Pyramids of Giza", "Egypt", 31.1313, 29.9765), Sight("taj", "Taj Mahal", "Agra", 78.0421, 27.1751), Sight("pisa", "Leaning Tower", "Pisa", 10.3966, 43.723), Sight("colosseum", "Colosseum", "Rome", 12.4922, 41.8902),
        Sight("bosphorus", "Bosphorus Bridge", "Istanbul", 29.0345, 41.0451), Sight("abril", "25 de Abril Bridge", "Lisbon", -9.1775, 38.6897),
        Sight("everest", "Mount Everest", "Nepal", 86.925, 27.9881, natural: true), Sight("matterhorn", "Matterhorn", "Swiss Alps", 7.6586, 45.9764, natural: true), Sight("blanc", "Mont Blanc", "French Alps", 6.8652, 45.8326, natural: true), Sight("kili", "Kilimanjaro", "Tanzania", 37.3556, -3.0674, natural: true), Sight("cook", "Aoraki / Mount Cook", "New Zealand", 170.1418, -43.595, natural: true), Sight("mitre", "Mitre Peak", "Milford Sound", 167.856, -44.6323, natural: true),
        Sight("halfdome", "Half Dome", "Yosemite", -119.5332, 37.746, natural: true), Sight("elcap", "El Capitan", "Yosemite", -119.6378, 37.7339, natural: true), Sight("horseshoe", "Horseshoe Bend", "Arizona", -111.5104, 36.8791), Sight("kilauea", "Kilauea Crater", "Hawaii", -155.287, 19.4069, natural: true),
        Sight("table", "Table Mountain", "Cape Town", 18.4097, -33.9575, natural: true), Sight("niagara", "Niagara Falls", "Canada and USA", -79.074, 43.0772), Sight("victoria", "Victoria Falls", "Zambia and Zimbabwe", 25.8572, -17.9243), Sight("machu", "Machu Picchu", "Peru", -72.545, -13.1631), Sight("caldera", "Santorini Caldera", "Greece", 25.396, 36.404, natural: true), Sight("tiger", "Tiger's Nest", "Bhutan", 89.3634, 27.4919),
    ]
    var key: String { "sight/" + id }

    /// Where to start a flight towards this sight: the side with the lowest ground in the way.
    func start(_ globe: Globe) async -> Place {
        let far = natural ? 9000.0 : 5000, steps = (0...18).map { Double($0) * 0.05 }, sides = stride(from: 0.0, to: 360, by: 45).map { $0 }
        func at(_ hdg: Double, _ k: Double) -> (Double, Double) { let m = far * (1 - k) / 111_195; return (lon - sin(hdg * rad) * m / cos(lat * rad), lat - cos(hdg * rad) * m) } // k: 0 at the start, 1 at the sight
        let h = await globe.sample(sides.flatMap { s in steps.map { at(s, $0) } }, level: 11)
        let best = sides.indices.min { a, b in func top(_ i: Int) -> Double { h[i * steps.count..<(i + 1) * steps.count].max()! }; return top(a) < top(b) }!
        let row = h[best * steps.count..<(best + 1) * steps.count], p = at(sides[best], 0), alt = max(row.first! + 450, row.max()! + 250)
        return Place(id: "custom", name: name, region: region, lon: p.0, lat: p.1, hdg: sides[best], agl: alt - row.first!)
    }
}
