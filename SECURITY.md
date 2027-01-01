# Security and privacy

Skybound is a free hobby game. It has no accounts, ads, analytics or automatic updates.

## Permissions

**No administrator password and no special permissions are needed to install or play.** The installer puts the game in the `Applications` folder inside your home folder.

macOS may ask for these:

| Prompt | When | If you say no |
| --- | --- | --- |
| Find devices on your local network | You turn on Wi-Fi multiplayer | Multiplayer may not find other players. The rest works |
| Accept incoming connections | Your firewall is on and you use multiplayer | Other players may not be able to reach you |

The game does not ask for the camera, microphone, location, contacts, screen recording or accessibility access. It reads a folder of your own only if you pick one to add a FlightGear aircraft.

## Not signed by Apple

The app is not signed with an Apple developer account or notarized, so Apple has not checked it. Installing it with `curl` skips the warning that macOS shows for browser downloads. Only install it if you trust whoever published it.

It is not sandboxed. Like most apps outside the App Store, it runs with the same access as your user account.

Read the installer before running it:

```bash
curl -fsSL https://github.com/TechLegend24/Skybound/releases/latest/download/install.sh
```

It downloads `Skybound.zip`, checks that the app is not damaged, replaces the old copy and opens the game. The damage check does not prove who made the app.

## What goes over the internet

The game needs the internet for maps. Every service it contacts sees your IP address.

| Service | What it is sent |
| --- | --- |
| Map, height and building servers (USGS, the national map services of Switzerland, Austria, the Netherlands, France, Spain, Japan, Luxembourg, Slovenia, Czechia, Estonia and seven German states, your own tile address if you give one, Esri, MapTiler, Mapbox or Azure Maps if you choose one and give your key, EOX, OpenFreeMap, Amazon-hosted elevation tiles and Australian state map services) | Which map squares you are flying over |
| LINZ and Google 3D tiles | The same, plus your own key, only if you add one |
| Open-Meteo | The place you are flying, when the sky is set to Live |
| OpenStreetMap search (Nominatim) | What you type when searching for a place |

The places are places in the game, not where you are.

## Multiplayer

Multiplayer is off until you turn it on.

- **Same Wi-Fi:** messages are **not encrypted**. Anyone on the network can see your pilot name, aircraft and flight, and could send false ones. Use it only on networks you trust.
- **Over the internet (experimental, not yet proven between two homes):** messages are encrypted with a key from your invite code. The code also holds your public IP address, so share it only with friends. Cloudflare, Google and Nextcloud are asked for that address. The game may ask your router to open a port, and asks it to close it when you stop.

Your pilot name starts as "Pilot" and a number. Do not put personal details in it.

## What is kept on your Mac

| Where | What |
| --- | --- |
| `~/Library/Preferences/local.skybound.metal.plist` | Settings, personal bests and any map keys you added, **stored as plain text** |
| `~/Library/Caches/local.skybound.metal` and `~/Library/Caches/Skybound` | Downloaded map data |
| `~/Library/Application Support/Skybound` | Areas you saved for offline flying, your logbook of flights (where and when you flew) and your saved flight |
| `~/Pictures/Skybound` | Photos you took in the game |
| `~/Library/Logs/Skybound.txt` | A short record of freezes and lost connections, never sent anywhere |

To remove the game, delete the app and these items.

## Reporting a problem

Please report security problems privately: open this repository's **Security** tab and choose **Report a vulnerability**. Do not put details in a public issue.

Only the latest release is fixed.
