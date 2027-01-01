// Longitude, latitude and heading of the airborne start, with height above ground in metres.
// Runway starts use threshold coordinates from OurAirports (public domain).
struct Runway: Equatable { let name: String, lon, lat, hdg: Double; var length = 0.0 }
struct Place: Equatable, Identifiable { let id, name, region: String, lon, lat, hdg, agl: Double; var runway: Runway? }

let places = [
    Place(id: "canyon", name: "Grand Canyon", region: "Arizona, USA", lon: -112.22, lat: 36.06, hdg: 290, agl: 450, runway: Runway(name: "Grand Canyon runway 03", lon: -112.157, lat: 35.943, hdg: 40.6)),
    Place(id: "everest", name: "Mount Everest", region: "Nepal", lon: 86.80, lat: 27.90, hdg: 45, agl: 900, runway: Runway(name: "Lukla runway 24, downhill", lon: 86.731718, lat: 27.688025, hdg: 240)),
    Place(id: "sf", name: "San Francisco", region: "California, USA", lon: -122.52, lat: 37.79, hdg: 75, agl: 500, runway: Runway(name: "SFO runway 28R", lon: -122.35716, lat: 37.613538, hdg: 298)),
    Place(id: "matterhorn", name: "Matterhorn", region: "Swiss Alps", lon: 7.74, lat: 46.04, hdg: 215, agl: 1200, runway: Runway(name: "Samedan runway 21", lon: 9.889842, lat: 46.541489, hdg: 209)),
    Place(id: "nyc", name: "New York City", region: "New York, USA", lon: -74.045, lat: 40.66, hdg: 30, agl: 450, runway: Runway(name: "JFK runway 31L", lon: -73.771599, lat: 40.627899, hdg: 301)),
    Place(id: "rio", name: "Rio de Janeiro", region: "Brazil", lon: -43.13, lat: -22.985, hdg: 330, agl: 450, runway: Runway(name: "Santos Dumont runway 20L", lon: -43.163333, lat: -22.904722, hdg: 177)),
    Place(id: "yosemite", name: "Yosemite Valley", region: "California, USA", lon: -119.70, lat: 37.715, hdg: 75, agl: 600),
    Place(id: "fuji", name: "Mount Fuji", region: "Japan", lon: 138.80, lat: 35.29, hdg: 300, agl: 1300, runway: Runway(name: "Haneda runway 34L", lon: 139.785669, lat: 35.5366, hdg: 330)),
    Place(id: "queenstown", name: "Queenstown", region: "New Zealand", lon: 168.60, lat: -45.07, hdg: 60, agl: 700, runway: Runway(name: "Queenstown runway 05", lon: 168.734924, lat: -45.020123, hdg: 76)),
    Place(id: "dubai", name: "Dubai", region: "United Arab Emirates", lon: 55.10, lat: 25.16, hdg: 160, agl: 600, runway: Runway(name: "Dubai runway 12R", lon: 55.364376, lat: 25.252836, hdg: 121)),
    Place(id: "santorini", name: "Santorini", region: "Greece", lon: 25.36, lat: 36.36, hdg: 50, agl: 500, runway: Runway(name: "Santorini runway 33", lon: 25.4834, lat: 36.390202, hdg: 339)),
    Place(id: "innsbruck", name: "Innsbruck", region: "Austria", lon: 11.27, lat: 47.245, hdg: 78, agl: 700, runway: Runway(name: "Innsbruck runway 26", lon: 11.357028, lat: 47.261632, hdg: 261)),
    Place(id: "sydney", name: "Sydney", region: "Australia", lon: 151.29, lat: -33.84, hdg: 262, agl: 400, runway: Runway(name: "Sydney runway 34L", lon: 151.180646, lat: -33.964267, hdg: 348)),
    Place(id: "capetown", name: "Cape Town", region: "South Africa", lon: 18.36, lat: -33.90, hdg: 150, agl: 700, runway: Runway(name: "Cape Town runway 01", lon: 18.6089, lat: -33.9877, hdg: 3)),
    Place(id: "bonneville", name: "Bonneville Salt Flats", region: "Utah, USA", lon: -113.86, lat: 40.75, hdg: 35, agl: 250),
    Place(id: "uyuni", name: "Salar de Uyuni", region: "Bolivia", lon: -67.62, lat: -20.22, hdg: 45, agl: 250),
    Place(id: "paro", name: "Paro Valley", region: "Bhutan", lon: 89.44, lat: 27.36, hdg: 325, agl: 900, runway: Runway(name: "Paro runway 33", lon: 89.430371, lat: 27.394393, hdg: 331)),
]
