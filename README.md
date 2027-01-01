# Skybound

Fly over real satellite imagery and 3D terrain. Skybound is a free flight game for the Mac, written in Swift and Metal. Take off from a real airport, cross a city or a mountain range, and try to put it down gently somewhere else.

- **The whole Earth:** 3D terrain everywhere, with buildings, trees, water and runways from OpenStreetMap. Aerial photography in the USA, Switzerland, Austria, the Netherlands, France, Spain and Japan, and satellite imagery elsewhere.
- **Aircraft:** 17 real ones, from the Cessna 172 and Spitfire to the A380 and SR-71, and five made-up ones, including one that ignores physics.
- **Things to do:** a tutorial, 19 missions, landing challenges and a route planner between any two places.
- **A living sky:** day and night, live weather, rain, snow and storms.
- **Your flying:** cockpit view, autopilot, replays, photo mode, a logbook and saved flights.
- **Together:** multiplayer with others on the same Wi-Fi, and controller support.

It needs macOS 14 or later (tested on Apple silicon) and an internet connection for its maps.

[Install on Mac](#install-on-mac) · [Security and privacy](#security-and-privacy) · [Who made it](#who-made-it)

**Coded by AI, flown by a human.** The code was written by Claude, Anthropic's AI model, with TechLegend24 directing and play-testing.

![Sydney at sunset from an airliner](docs/screenshots/sydney.jpg)

| | |
| --- | --- |
| ![The Matterhorn](docs/screenshots/matterhorn.jpg) | ![New York](docs/screenshots/new-york.jpg) |
| ![Yosemite Valley](docs/screenshots/yosemite.jpg) | ![Rio de Janeiro](docs/screenshots/rio.jpg) |
| ![Fighter jet cockpit over the Grand Canyon](docs/screenshots/cockpit.jpg) | |

Screenshots from the Mac version on Best picture. Imagery: U.S. Geological Survey; © swisstopo; Data source: [basemap.at](https://basemap.at/en/); PDOK / Beeldmateriaal Nederland; IGN-F; PNOA CC BY 4.0 scne.es; GSI Japan (processed); [EOxCloudless](https://cloudless.eox.at) by EOX IT Services GmbH (contains modified Copernicus Sentinel data 2025), CC BY-NC-SA 4.0. Buildings, water and trees: OpenStreetMap contributors and OpenFreeMap.

## Install on Mac

No administrator password is needed. Open Terminal and paste:

```bash
curl -fsSL https://github.com/TechLegend24/Skybound/releases/latest/download/install.sh | bash
```

This installs the game in the `Applications` folder inside your home folder and opens it. Run the same line again to update. Your settings stay.

If you download `Skybound.zip` in a browser instead, macOS blocks the first launch and **Open Anyway** in System Settings asks for an administrator password.

## Who made it

Skybound is a collaboration between a person and an AI.

- **Claude** (Anthropic's AI model, working in Claude Code) wrote the code.
- **TechLegend24** had the idea, chose what to build, flew every version and reported what felt wrong.

The maps, imagery and elevation data belong to their providers, credited in the game and under the screenshots.

## Security and privacy

No accounts, ads or analytics. No administrator or root password. The full details are in [SECURITY.md](SECURITY.md).

- The app is not signed or checked by Apple, and runs with the same access as your user account. Only install it if you trust whoever published it.
- macOS may ask to use your local network, only when you turn on Wi-Fi multiplayer. With the firewall on, it may also ask about incoming connections.
- Wi-Fi multiplayer is **not encrypted**. Use it only on networks you trust.
- Map services see your IP address and which part of the world you are flying over.

## Flying

| Key | Action |
| --- | --- |
| ↓ ↑ | Nose up, nose down (can be swapped in Options) |
| ← → | Roll |
| A D | Rudder, or steering on the ground |
| W S | Throttle |
| E | Turbo |
| Space | Wheel brakes, or airbrake in the air |
| G, F, V | Gear, flaps down, flaps up |
| C | Camera: cockpit, wing, far, fly-by, chase. Flights start in the cockpit |
| Drag | Look around |
| R, Esc | Restart, pause |
| H, M, T | Hide display, mute, stats overlay |

**Controller** (wired Xbox 360 and anything else macOS recognises): left stick flies, right stick looks, pressing the right stick recenters the view and pressing the left one opens the big map (right stick up and down zooms it), triggers are throttle (both together are turbo in the Metal version), bumpers are rudder. A camera, B brakes, Y gear, X hide display, D-pad up/down flaps, Back restart, Start pause. In the menu, D-pad left/right picks a place, X changes aircraft, A flies.

- **To take off:** hold W, then hold ↓ once you pass about 60 kt (prop) or 140 kt (jet, airliner and Hypersonic).
- **To land:** slow down, put gear and flaps down, and touch down gently with the wings level.
- **For loops and rolls:** turn off flight assist in Options.

## Mac features

The Mac version in `native/` is written in Swift and Metal, with no web view. It builds to `dist/Skybound Metal.app` and needs macOS 14. One app holds both an Apple silicon and an Intel version. The Intel half has been run on an Apple silicon Mac through Rosetta, but not on a real Intel Mac.

**Highlights**

- **Missions:** 19 of them, from "Missions" at the top of the menu (Y on a controller). Sightseeing tours are timed: fly past each sight in order. Deliveries go from one real airport to another, and are marked on the landing, the state of the load and the time, so fly gently. Engine failures start high up with no power. Each earns up to three stars. Using the autopilot on a tour earns one star. On deliveries it can fly the middle part.
- **Route planner:** "Plan a route" flies between any two places on Earth, with stops to pass on the way. Type a place or an airport code such as MDW or SIN, press Find and pick the airport. It says so when a runway is too short for your aircraft, and keeps the airport you picked when you change aircraft. You take off and land. In between, press P for the autopilot, X (D-pad up on a controller) to speed up time (up to 256 times when high) and J (D-pad down on a controller) to skip ahead to the approach. The map stops at 78 degrees north and south, so routes over the poles go round.
- **FlightGear aircraft:** "Model" in the menu can swap an aircraft for one made for FlightGear. Choose "Add from FlightGear" and pick the aircraft's own folder, the one with a file ending in `-set.xml`. See below for what works.
- **Replay:** "Replay" in the pause panel, or after a landing or a crash, shows the last three minutes again from the chase, cockpit, wing, far, fly-by or tower camera, at a quarter to four times speed. Other traffic is not recorded.
- **Photo mode:** "Photo" stops the flight and frees the camera. Drag to move round, zoom, and save the picture to the Skybound folder in Pictures.
- **Logbook:** every flight of half a minute or more, with hours, distance, airports, landing scores and the routes drawn on a globe. "Logbook" is in the menu, and it stays on your Mac.
- **Style badges:** the logbook shows how you fly, with badges such as Night owl, High flyer, Treetop, Hands on, Long hauler, Aerobat and Butter.
- **Fast forward:** with the autopilot on, X (D-pad up) steps through 4, 16 and 256 times. Above 4 times you need to be 1,200 m above the ground, and above 16 times 9,000 m. In free flight it must be holding a course, unless there is no airport to fly to.
- **Flying on:** leaving the app does not pause the flight. A controller still flies it, and Esc still pauses.
- **Save and resume:** "Save and quit" in the pause panel keeps a free flight or a planned route, and "Carry on" in the menu takes it up again. Quitting the app part way through saves it too. There is room for one: "Replace saved flight and quit" writes over it, and quitting the app never writes over a flight you saved with the button. A logbook or saved flight the game cannot read is renamed and kept.
- **Fuel range:** a dashed green circle on the map shows how far the fuel in the tank will take you. Zoom out to see all of it.
- **Small map:** a close-up of your surroundings, with the numbers on its rim pointing to the closest airports. Scroll over it or press - to see the whole globe, with day and night and other players on it; + comes back.
- **Fuel gauge:** a dial from E to F with how far the rest will take you. It turns orange below 20% and red below 8%.
- **Big map:** press N or click the globe. Scroll or press + and - to zoom, from a runway out to the whole Earth. It shows airports, sights, other aircraft and your route. Click an airport to be guided to it.
- **Hypersonic:** a made-up aircraft inspired by the SR-71 and X-15. It gets faster as it climbs: about Mach 2 near the ground, Mach 5.9 at 20 km and Mach 7 (7,600 km/h) at 25 km, which takes two to three minutes of full power. It needs a long runway and wide turns, so slow down well before landing.
- **Infinity:** a made-up jet that takes no notice of physics. Flown by hand with the gear up, it goes exactly where you point it, turns on the spot and has no ceiling: about Mach 10 at full throttle and about Mach 40 on turbo, which never runs out. With the throttle shut it stops and hangs in the air, and hitting the ground bounces it. Buildings, other aircraft and water can still end the flight. With the gear down it flies like the others at flying speed, and can also come straight down from a hover. On autopilot it follows the usual rules.
- **Turbo:** hold E, or both triggers on a controller, for up to 80% more thrust in any aircraft, on the runway too. A full charge lasts 8 seconds and takes 24 to refill, shown by the orange bar beside the power. It does nothing on autopilot or in the engine failure missions. Infinity has its own, above.
- **Aircraft:** five made-up aircraft with painted liveries, moving ailerons, elevators, rudders and flaps, folding wheels, a pilot under clear glass and a blurred propeller.
- **Real aircraft:** Extra 300, Cirrus SR22, F/A-18 Hornet, F-22 Raptor, Airbus A320, Boeing 737-800, Boeing 787-9, SR-71 Blackbird, Cessna 172, Spitfire Mk IX, F-16 Falcon, Boeing 747-400, Concorde, Airbus A380, Boeing 777-300ER, F-15 Eagle and P-51 Mustang, under "Real aircraft" in the menu. Size, top speed, range, ceiling and handling are close to the real ones. Each has a shape of its own, modelled from its published length, span and height, with its own cockpit position, wheels and jet pipes. The A380, 777, F-15 and P-51 borrow the cockpits of the A320, 787, Hornet and Spitfire. The paint is made up, and the airliners fly for invented airlines: Sardine Air, Ryan-Bare, Brittle Airways, Quant-Us, Mirage Air, Divided and Scare France. For more detail still, add a FlightGear model.
- **Fuel:** burns with the throttle, much faster on turbo, and the gauge shows how far it will take you. You are warned at 20% and 8%. With an empty tank the engines stop and you glide. Park near a runway to refuel. Infinity never runs out, and "Fuel" in Options turns it off for all aircraft.
- **Flight physics:** aircraft get lighter as fuel burns, so they climb better and can fly slower. Those with a speed limit meet a wall of drag near it, and big ones answer the controls more slowly.

- **Tutorial:** optional, at the top of the menu. Eleven short steps at the Gold Coast in calm weather: take off, climb, turn, look around, use the autopilot, lower flaps and land. Return (D-pad right) skips a step, and after a crash you carry on from the same one.
- **Start on any runway:** type an airport code such as MDW, or an airport's name, in the search box at the top of the menu. You start on its longest runway, and the Start menu lists every other one with its length. It also lists the runways of the closest airport for any other place. On a controller, LB and RB in the menu step through them.
- **Airport layout:** "Layout" beside the Start menu draws the airport from above, with its runways, taxiways and satellite picture. Click a runway number to start there. On a controller, press the right stick to open it.
- **Landing challenge:** three levels, chosen in the menu. Each scores the landing out of 100: softness 40, centreline 25, touchdown spot 25, straightness 10. Your best is kept for each level, place and aircraft. Landings on a runway in free flight get a score too.
  - **Easy:** lined up a few kilometres out, with the full landing guide. A touchdown at 300 feet a minute or less gets full marks for softness, as airline pilots do.
  - **Hard:** a gusty crosswind, a patch of sinking air near the ground, a shorter runway if there is one nearby, and a start well off to one side. The blue frames and the touchdown mark are gone, and the marks are stricter.
  - **Extreme:** a stronger crosswind and sink, cloud down to about 200 m, the shortest runway that will do, and either jammed flaps, an engine at half power or weak brakes. No landing guide at all.
- **Autopilot:** it flies between airports, and taking off and landing are yours. Once you are above 90 m, press P (both bumpers on a controller) and it holds your course, height and speed, passing over or round mountains. Press P again and it flies to the chosen airport, as it does straight away on a route or a delivery. There it lines up with the runway about 10 km out and asks you to take over. If you do not, it stays high, goes round and lines up again. A third press, or moving the stick or throttle, takes back control at any time. X (D-pad up on a controller) speeds up time on a long trip, and goes back to normal speed near the airport. It is off in races, the landing challenge and engine failures.
- **Night:** land you can still make out from high up, towns that stand out far off, lit windows and streets, lamps that sparkle out to the edge of a city, a warm glow in the sky above towns, cool moonlight on snow and rock, the Milky Way, runway and approach lights, stars and a moon.
- **Runway side lights (PAPI), day and night:** two white and two red means you are on the path. More white is too high, more red is too low.
- **Sights:** 47 famous places to find. Unfound ones nearby show as gold diamonds. "Sights" at the top of the menu lists them all, and clicking one starts a flight towards it.
- **Landing card:** after each landing, a card shows the sink rate, how close you were to the centre line and the aim point, a score and your best at that runway. 60, 75 and 90 points earn bronze, silver and gold.
- **Jump to a place:** "Jump to a sight or airport" in the menu starts you at a landmark, or three nautical miles out on final approach to one of 32 airports, on a runway that faces the wind. Any other place or airport can be searched.
- **Flight feel:** the wind gets louder with flaps and wheels out, the aircraft shakes harder the closer it is to a stall, and near the ground the wing floats on a cushion of air.
- **Cockpit view:** 18 of the 22 aircraft have a cockpit of their own, laid out like the real one: the Cirrus has two large screens and a side yoke, the A320 side sticks and tray tables, the 737 wheels and trim wheels, the SR-71 a wall of dials under a V-shaped windscreen. The dials and screens show the real flight, nearby airports and other aircraft. Stick, wheel, throttle, flap and gear levers move with yours, sunlight and shadows move through the cabin, and the panels light up at night. In aircraft with two pilots you sit on the left. The layouts are simplified and the switches cannot be pressed.
- **Aircraft, cars and boats:** up to five airliners overhead, up to four landing or taking off at nearby airports, a few small planes near you, now and then a pair of fighters, and traffic on main roads. Motorboats, yachts and ferries sail near coasts and on lakes, and cargo ships at sea. Hitting an aircraft or a boat ends the flight.
- **Cockpit voice, sounds and rumble:** heights called out on the way down and spoken warnings, tyre, gear and flap sounds, and controller rumble. Vibration is off until you turn it on in Options, because one USB pad kept shaking.
- Traffic, sight markers and the voice can each be switched off in Options.
- **Live weather:** choose "Live" under Sky for the real wind, cloud, visibility, rain, snow, thunder and time of day at the place you are flying. It updates along the way, and includes the measured winds at four heights up to 20 km. Very strong wind near the ground is held to what can still be landed in.
- **Rain, snow and storms:** pick Rain, Snow or Storm under Sky, or Live to get whatever is falling there now. Rain wets the ground, makes puddles on the runway and runs over the cockpit glass. Snow whitens the ground, roofs and trees, and rain turns to snow where it is cold enough higher up. Above the clouds it is dry and bright. Live also shows snow that is already lying.
- **Slippery runways:** brakes hold about a third less on a wet runway and less than half as well on snow. The landing guide says "wet, brake early" or "snowy, brake early".
- **Lightning:** storms flash every few seconds, with thunder that arrives later the further away it is, and rougher air. It cannot hit you. "Lightning" in Options turns the flashes off.
- **Day turns to night:** the sun moves as you fly, and flying east or west changes the time of day. "Time of day" in Options can stop it or make it 60 times faster.
- **Multiplayer on the same Wi-Fi:** press "Multiplayer" in the menu or the pause panel (Back on a controller), turn it on and choose a name. Everyone on the same network running the same version sees each other's aircraft, with names, on the map too. "Fly beside" puts you next to someone. Flying into each other brings both aircraft down, except in the first six seconds of a flight, for three seconds after a pause, and while either is paused, on the ground together, skipping ahead or in the tutorial. If the Macs do not find each other, type the other one's address under "Join by address"; each Mac shows its own there. It is off by default, sends nothing over the internet, and macOS asks once for permission to find devices on your local network. If the Mac's firewall asks as well, allow it. It tries both kinds of network address (IPv4 and IPv6), because some Wi-Fi loses one of them. If it finds another Mac that never answers, it says so. A player whose game freezes or whose Wi-Fi drops stays on the list and carries on when it comes back. `~/Library/Logs/Skybound.txt` notes when that happened, without names or places.
- **Multiplayer over the internet:** in the same panel, turn on "Play over the internet", send a friend your code and put theirs in; you both do this, and nobody has to change a router. A public lookup server (Cloudflare, Google or Nextcloud) tells each Mac which address it is seen at, and nothing else goes to it. Then both call each other at once, which most home routers let through, and the Macs talk straight to each other, encrypted, with no account and no server in between. Someone new only needs to swap codes with one player of a group. The group goes on whoever leaves, and where two players cannot reach each other, a third passes their messages on. Two players on strict networks (many phone hotspots and workplaces) cannot connect by themselves. If the router opens ports by itself (UPnP or NAT-PMP), one code is enough. Players in a group can see each other's internet address. It is off at every launch.
- **Taxiing:** on the ground, the lowest third of the throttle sets a steady speed, up to about 30 knots, and the display shows it. Tap W (RT) to roll, A and D (LB and RB) to steer, S (LT) to slow down. Aircraft can turn on the spot, and once stopped, letting go and holding S backs up. A wall or another aircraft in the way stops you without a crash. More throttle than that takes off as before.
- **Offline areas:** press "Offline areas" in the menu or the pause panel to save the chosen place, or the area around your aircraft, and fly there without internet. Three sizes, from 10 to 40 km around. Saved pictures come from the U.S. Geological Survey in the USA and from Sentinel-2 elsewhere. Heights, buildings, trees and runways are the same as online. Live weather, place search and Google 3D still need internet. When the internet returns, the sharper pictures come back by themselves. Files are in `~/Library/Application Support/Skybound/Offline areas`.
- **Rolling off the runway:** taxiways, aprons and grass are level at airports whose outline is on the map. Below about 90 km/h a wingtip over a building or a small bump does no harm, and a wall in front of the nose stops you instead of ending the flight.
- **Salt flats:** dry lakes and plains are solid, and salt flats are dead level, so you can land anywhere on them. "Bonneville Salt Flats" and "Salar de Uyuni" are in the list of places. There is no runway guide there, so lower the wheels yourself.
- **Extra realism:** small shakes on the runway and in rough air, bumpy clouds, a boom and a puff of cloud at the speed of sound, and a view that darkens under heavy g. One switch in Options turns these off. Near the ground, air cushions the wings a little, which softens landings.
- **Sky and wind:** clear, clouds, overcast, mist, rain, snow, storm or live; calm, breeze or strong. The wind is lightest near the ground, turns and gets about three times stronger on the way up to 10 km, dies away above that, and changes from region to region. It drifts you, so point slightly into it. The arrow by the speed shows which way it pushes.
- **Graphics page:** Options has a Graphics tab. One slider runs from most frames to best picture (Fastest, Balanced, Sharp and Best picture are stops on it), or set each part yourself: picture size, frame rate, edge smoothing, ground and cliff detail, how far buildings and trees reach, clouds, shadows, field of view, brightness and colour. "Reset picture settings" goes back to the start.
- **Controls in the pause menu:** tabs for keyboard and controller. It opens on the controller tab when one is connected.
- **Ground up close:** steep slopes get layered or cracked rock instead of stretched photo, and tall buildings have window frames, balconies, blinds, reflections and rooftop boxes. These are made up by the game, not taken from the real place.
- **Mended ground photos:** where the photo is blurred, or has cloud in it, the game borrows from a cloudless Sentinel-2 map. Clouds are only removed within 38 degrees of the equator, because further away white is often real snow. Some places, such as East Greenland, still look poor because no better free photo exists.
- **Level towns and roads:** the elevation data has false humps where buildings and flyovers stand. In flat built-up areas and along main roads these are smoothed out. Real hills stay.
- **Light and reflections:** water and wet runways mirror the hills, buildings, bridges and aircraft that are on screen, and the clouds. Things outside the picture cannot be mirrored, so reflections fade towards its edges. Off at the "Fastest" graphics setting.
- **Skies:** real photographed skies, turned so their sun meets the game's and matched to its brightness and colour. High up, and with a high sun in a clear sky, the worked-out sky shows. There is also light in the air, motion blur and mirroring glass, each with its own graphics setting.
- **Lighting:** mountains cast real shadows, corners and gaps get softer light, the sun sends beams past clouds and hills, bright things glow, and bright light rolls off to white the way film does. The sea is a mix of 64 waves, each moving at its true speed. The Lighting setting turns the costlier parts off.
- Airports have parked aircraft and service vehicles, green taxiway lights, floodlit aprons and a turning green and white beacon, all placed from the free map. Hard turns in damp air leave ribbons off the wingtips, fast jets flash a vapour cone at Mach 1, and airliners open their thrust reversers after landing. Other aircraft keep off the runway you are using or heading for.
- **Picture size:** Balanced draws up to 1920x1200 without enlarging, and shrinks the picture by itself only if the graphics chip cannot keep up with your screen.

## Building from source

### Mac

Needs Apple's command line tools (`xcode-select --install`). In `native/`:

```bash
ONE=1 ./build.sh
```

### Build it yourself in Xcode

You can compile the game yourself instead of downloading it. Install Xcode from the App Store, then:

Get the code in either of two ways.

- **Download it (no Terminal):** on the [GitHub page](https://github.com/TechLegend24/Skybound), click the green **Code** button, then **Download ZIP**. In your Downloads folder, double-click the ZIP to unpack it (Safari may have done this already).
- **Or clone it with Git:** in Terminal, run `git clone https://github.com/TechLegend24/Skybound.git`. Later, `git pull` inside that folder fetches updates.

Then:

1. Open the folder, then `native`, and double-click **Skybound.xcodeproj**. Xcode opens. If it asks whether to trust the project, choose to trust it only if you trust this code.
2. The first time, let Xcode finish installing its extra components.
3. Click the **▶ Run** button at the top left. The first build takes a few minutes, then the game opens.

No Apple developer account is needed.

Leave out `ONE=1` for a build that runs on both Apple silicon and Intel. The app appears in `dist/Skybound Metal.app`. `./test.sh` runs the flight and game tests.

## How the code is laid out

### Mac (`native/`)


- `Missions.swift` lists the missions (add your own to `all`), `Quest.swift` runs them, and `Planner.swift` has the route maths, airport search and planner screen.
- `Tools/planes.swift` makes all the aircraft and their paint, the real ones included. After changing it, run `swift Tools/planes.swift Resources` in `native/` (add names such as `f22 a320` to finish sooner), then build. If a shape's size changes, change its wheel height, eye position and jet pipes in `Physics.swift` to match. `Model.swift` reads them and moves their parts.
- `FlightGear.swift` reads FlightGear's files: `-set.xml` and model XML, AC3D shapes, and SGI or PNG textures. Wheels, control surfaces, flaps, propellers and hidden parts follow its animations. It keeps Skybound's own flight model, cockpit and sounds, and picks the closest of the four aircraft to fly like from its size and engine files (rockets and big supersonic aircraft fly like the Hypersonic, small ones with afterburners like the jet), which you can change in the same menu. Liveries chosen in FlightGear's menus, lights, custom shaders and `.dds` pictures are not read, and parts that come from FlightGear's shared data folder show only if that folder sits beside the aircraft. Most FlightGear aircraft are under the GPL, so check that before sharing a copy that includes one.
- `Tests/sample` is a small made-up aircraft in FlightGear's formats, used by the tests.
- `Sights.swift` lists the famous places (add your own there), `Rooms.swift` lays out each cockpit from the pieces in `Builder.swift` and `Shell.swift`, `Screens.swift` draws its live screens and `Cockpit.swift` moves it, `Hud.swift` draws the flight display and `Orb.swift` works out its globe, `Traffic.swift` flies the other aircraft, `Roads.swift` drives the cars, `Boats.swift` places and draws the boats where the map says there is enough water, `Voice.swift` speaks. `Fetch.swift` asks once more for map downloads that stall.
- A paused game keeps its last picture instead of drawing it again, and a hidden window draws nothing.
- Trees: `treeCS` in `Shaders.metal` lists where trees grow once per map tile, so only real trees are drawn each frame.
- `Lights.swift` places the runway lights, `Autopilot.swift` flies, and the landing score is in `Physics.swift`.
- `Compress.swift` packs pictures to a quarter of their size in memory.
- `Town.swift` levels towns and main roads, `Tutorial.swift` holds the lesson and `Challenge.swift` the landing levels.
- `RunwayCurve` in `Geo.swift` smooths each runway, because the elevation data has humps of a few metres along them. `AirfieldGroup` and `AirportGround` level the rest of the airport to match, and `Friends.swift` is the multiplayer.
- `native/build.sh` builds the app for both kinds of Mac. `ONE=1 ./build.sh` builds only for the Mac you are on, which is quicker. `native/test.sh` checks the flight physics, map maths, building shapes, missions, routes and the FlightGear reader.
- `Globe.swift` streams tiles, `Renderer.swift` and `Resources/Shaders.metal` draw, `Game.swift` runs flights and races, `Hud.swift` draws the instruments, `UI.swift` has the menus.
- Elevation comes from Terrain Tiles on AWS (Mapzen, SRTM, USGS 3DEP and others).
- Live weather comes from Open-Meteo, which is free for non-commercial use and needs no key. Only the place is sent. `Weather.swift` reads it. Credit must stay visible.
- 3D buildings come from OpenStreetMap (ODbL) through OpenFreeMap, which is free and needs no key. `Shapes.swift` reads the outlines, `City.swift` streams them and handles collisions. Credit must stay visible.
- Water, trees, runways and ordinary bridges come from the same map. `Ground.swift` paints a mask of water, woods and hard surfaces for each area; the terrain shader uses it for water, and trees grow where the mask and the photo both allow it. `flattenWater` in `Geo.swift` levels the elevation under water.
- `Landmarks.swift` holds hand-built models: Golden Gate, Brooklyn, Manhattan, Williamsburg, Verrazzano, Bay Bridge (west spans), Sydney Harbour Bridge and Opera House, Eiffel Tower, Statue of Liberty, Christ the Redeemer. `Monuments.swift` adds Tower Bridge, London Eye, Big Ben, Burj Khalifa, Gateway Arch, CN Tower, Space Needle, Tokyo Tower, Tokyo Skytree, the Giza pyramids, Taj Mahal, the Tower of Pisa, and the Akashi Kaikyo, Bosphorus and 25 de Abril bridges. They are solid.
- **Finding and lining up with a runway:** `Airfields.swift` reads runways within about 45 km from the same map. The list at the top left shows the three closest airports within 60 degrees of your heading that are long enough for your aircraft. Each small dial shows how the best runway lies compared with your nose. Where runways cross, you are guided to the one you are already lined up with, or the one that needs the least flying and turning. Press 1, 2 or 3 (D-pad left or right on a controller) to be guided to one; press it again to go back to the closest. Follow the arrow at the top left, then fly through the blue boxes. Once you are lined up, or have chosen an airport, a landing panel says what to do next and shows your height, speed and descent beside the ideal ones. In its dial you are the cross and the box is the path, so fly towards the box. The ring on the ground is where you will come down if you change nothing: blue on the runway, orange off it. `Coach.swift` holds the advice. The path is 3 degrees, or steeper where hills need it. It hides during races and can be switched off in Options.
- **Google 3D cities:** `Photoreal.swift` streams Google's Photorealistic 3D Tiles. Paste your own key in Options (Map Tiles API enabled, billing on). One billed request is made per launch, on the first flight, plus one after about three hours. The key is saved unencrypted in the app's settings and sent only to Google, so restrict it to the Map Tiles API and set a daily quota. While it is on, the round map shows runways without a photo. Tiles are never saved to disk. If Google refuses, the normal world loads instead.
- The Google code has only been tested against a stand-in server on this Mac, not Google's real service.
- `Resources/draco_decoder.*` is Google's Draco decoder (Apache 2.0), run by macOS's JavaScript engine.
- `SKYBOUND_SCREEN=<part of a screen's name>` opens the test window on that screen.
- When running several test copies at once, give each its own `SKYBOUND_CACHE` folder.
- `Bench.swift` has the picture, race and frame rate checks, with usage at the top of the file. They never touch saved settings.

## Data and credits

See [SOURCES.md](SOURCES.md) for where everything comes from, and [LEGAL.md](LEGAL.md) for the terms.

- Photographed skies are from Poly Haven (polyhaven.com), CC0, free for any use. `native/Tools/skies.swift` packs them.
- Ground pictures: national aerial photography from the U.S. Geological Survey (public domain), swisstopo, basemap.at, PDOK (Netherlands), IGN (France), PNOA (Spain), GSI (Japan) and the national surveys of Luxembourg, Slovenia, Czechia, Estonia and seven German states, each shown with its credit, and Sentinel-2 cloudless by EOX everywhere else (CC BY-NC-SA, non-commercial only; detail down to about 10 m). Their terms apply, so check them before distributing or selling anything made with them.
- The game sharpens the pictures and adds fine ground texture as it draws them. Options can turn that off, switch to Sentinel-2 everywhere, use your own tile address, or use Esri, MapTiler, Mapbox or Azure Maps with your own key (you are responsible for their terms and charges; keys stay on your Mac). Tasmania's state pictures (CC BY-NC-ND, not altered) can be chosen too, and New Zealand LINZ (CC BY) with a free key.
- Offline areas follow the rules of the map services: OpenFreeMap allows up to 3,000 squares and 50 MB for each area, four at a time. Do not raise these limits in `native/Sources/Offline.swift`. Sentinel-2 cloudless is for non-commercial use only.
- Place search uses OpenStreetMap's Nominatim. The globe is CesiumJS (Apache 2.0). Runway positions are from OurAirports.
- With your own Google Maps API key (Map Tiles API enabled), Options can switch to Google's photorealistic 3D cities. Google may charge for use.
