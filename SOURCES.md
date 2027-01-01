# Where Skybound gets its data

Everything the game fetches over the internet, and when. Terms and credits are in [LEGAL.md](LEGAL.md). As with any web request, each server sees your internet address and which area or thing you asked for.

## Ground pictures

The default choice uses the national source where there is one, and Sentinel-2 everywhere else.

| Area | Source | Server |
|---|---|---|
| Everywhere (base layer) | Sentinel-2 cloudless 2025, by EOX | `tiles.maps.eox.at` |
| USA | U.S. Geological Survey | `basemap.nationalmap.gov` |
| Switzerland | swisstopo | `wmts.geo.admin.ch` |
| Austria | basemap.at | `maps.wien.gv.at` |
| Netherlands | PDOK | `service.pdok.nl` |
| France | IGN | `data.geopf.fr` |
| Spain | PNOA | `www.ign.es` |
| Japan | GSI | `cyberjapandata.gsi.go.jp` |
| Luxembourg | ACT | `wmts1.geoportail.lu` |
| Slovenia | Geodetska uprava RS | `ipi.eprostor.gov.si` |
| Czechia | ČÚZK | `ags.cuzk.gov.cz` |
| Estonia | Land and Spatial Development Board | `tiles.maaamet.ee` |
| Bavaria | Bayerische Vermessungsverwaltung | `geoservices.bayern.de` |
| Lower Saxony | LGLN | `opendata.lgln.niedersachsen.de` |
| Brandenburg and Berlin | LGB | `isk.geobasis-bb.de` |
| Thuringia | GDI-Th | `geoproxy.geoportal-th.de` |
| Hesse | HVBG | `gds-srv.hessen.de` |
| Rhineland-Palatinate | LVermGeoRP | `geo4.service24.rlp.de` |
| Baden-Württemberg | LGL-BW | `owsproxy.lgl-bw.de` |

Only if you choose them in Options:

| Choice | Server | Needs |
|---|---|---|
| Tasmania | `services.thelist.tas.gov.au` | nothing |
| New Zealand (LINZ) | `basemaps.linz.govt.nz` | your key |
| Esri World Imagery | `ibasemaps-api.arcgis.com` | your key |
| MapTiler | `api.maptiler.com` | your key |
| Mapbox | `api.mapbox.com` | your key |
| Azure Maps | `atlas.microsoft.com` | your key |
| Google Photorealistic 3D | `tile.googleapis.com` | your key |
| Your own tile address | whatever you type | |

A key is sent only to the service it belongs to.

## The rest of the world

| What | Source | Server | When |
|---|---|---|---|
| Ground heights | [Terrain Tiles](https://registry.opendata.aws/terrain-tiles/) on AWS | `s3.amazonaws.com` | as you fly |
| Buildings, water, trees, roads, runways | OpenStreetMap, through [OpenFreeMap](https://openfreemap.org/) | `tiles.openfreemap.org` | as you fly |
| World map picture | Sentinel-2, by EOX | `tiles.maps.eox.at` | for the globe and maps in menus |
| Place search | [Nominatim](https://nominatim.org/) (OpenStreetMap) | `nominatim.openstreetmap.org` | when you search; sends what you typed |
| Weather | [Open-Meteo](https://open-meteo.com/) | `api.open-meteo.com` | when the sky is set to live weather; sends your position in the game, rounded to about 1 km |

Saving an area for offline flying downloads its ground pictures (USGS or Sentinel-2) and heights in advance.

## Playing with others

Nothing here happens unless you switch it on.

- **Same Wi-Fi:** the Macs find each other on your local network and talk directly.
- **Over the internet:** the game asks `stun.cloudflare.com`, `stun.l.google.com` and `stun.nextcloud.com` only for your internet address, may ask your own router to open a port, and then talks directly to the players whose codes you share. They can see your internet address.

## Installing

The install script downloads the game from this project's releases on `github.com`.

## Already inside the app

The aircraft models, skies and sounds need no download while you play.

The game has no accounts, adverts or usage tracking, and the project runs no server of its own.
