# Sin City: Desert Dreams

Build a city in the Mojave. Shape the land, zone neighborhoods and industry,
connect power and water, balance the budget, and guide a desert town through
booms, busts and disasters. Then step out of the mayor's office and walk, drive,
fly, sail or ride the train through the city you built.

Sin City: Desert Dreams is an open-source city builder that plays like SimCity 2000.
Every model, icon, illustration, line of writing and line of code is its own.
It is written in GDScript for Godot 4.8.

## Build and Explore, Day and Night

Juniper Basin is shown below by day and under a full desert moon.
**View → Night Mode** (`N`) fades the city to night: lit windows, neon signs,
casino searchlights, street lamps and headlights. Drive-in theaters fill with
parked cars and show The Great Train Robbery (1903); in Explore you can steal
any of those cars.

**Build** gives you an aerial view with the city tools.

![Aerial Build view of Juniper Basin wiping between day and night. Casino towers light up with neon and rooftop searchlights after dark.](images/day-night-build.webp)

**Explore** lets you fly a helicopter over the same downtown.

![Helicopter view along Juniper Basin's casino strip with a diagonal day-to-night wipe. Neon lights up the rocket-shaped casino tower and searchlights sweep the sky.](images/day-night-explore.webp)

## Download

Builds for **macOS** and **Windows** are on the
[Releases page](https://github.com/sierra760/SinCityDesertDreams/releases).
The project version is 1.0.0. Godot also has native export presets for Linux,
iOS/iPadOS, Android, the Mac App Store and Meta Quest.

| Platform | Package | Notes |
| --- | --- | --- |
| macOS 13 or later on Apple silicon, macOS 12 or later on Intel | `.dmg`, universal (Apple silicon and Intel) | Drag the app to Applications and open it. The app is signed and notarized by Apple. macOS checks it online the first time it opens, so be connected to the internet for that first launch. |
| Windows 10/11, 64-bit (x64) | `.zip` holding the `.exe` and three `.dll` files | Unzip everything into one folder and run the `.exe`. The game data is built into the `.exe`. Keep `SCDDGeometry.windows.x86_64.dll`, `SCDDExploreLua.windows.x86_64.dll` and `SCDDQr.windows.x86_64.dll` beside it: without them the game still starts, but it uses slower fallback code, Explore missions do not run and QR codes cannot be read. If SmartScreen appears, choose **More info → Run anyway**. A GPU with Vulkan support is recommended. |

The game works offline. It has no game accounts, telemetry, ads or in-app
purchases. The macOS App Store and iOS builds can sync cities through your
private iCloud library. You can turn **iCloud saves** off in Options and keep
saving on your device. See [cloud saves](docs/design/cloud-saves.md).

The optional real-world terrain chooser contacts its configured street-map
and place-search providers while open, and checks a small settings file on
this project's server that names those providers. Downloading terrain contacts
two public elevation and water datasets. These terrain services need no player
account. Public Nominatim search is disabled on iOS, where a configured
place-search service is required. See [real-world terrain](docs/design/real-world-terrain.md)
for data sources and saved terrain provenance.

The score, interface sounds and effects are made for this game; see `docs/design/audio.md`.

## What's in it

**City building**

- A 128×128 tile map with free terrain shaping before you found the city:
  raise and lower land, carve water, plant trees and set the sea level.
- Or start from real geography: **New City → Real-world terrain** downloads
  the elevation and mapped water for any square of land from 0.5 to 128 km
  across, Las Vegas by default. A street map and place search help you find
  the spot. See [real-world terrain](docs/design/real-world-terrain.md).
- Residential, commercial and industrial zones that grow, decline and respond
  to taxes, land value, pollution, crime, traffic and failed commutes.
- Power plants, power lines, pumps, pipes, water towers, treatment and
  desalination plants, with an underground view for pipes and subways.
- Roads, highways, on-ramps, road tunnels, bridges, rail, bus stations,
  subways, airports, seaports and marinas.
- Police, fire, hospitals, schools, colleges, prisons, parks and the other
  funded services, plus annual budgets, bonds, ordinances, eleven industrial
  sectors, neighboring cities and a city newspaper.
- Rewards, Gaming Resorts (this game's arcologies) and disasters: fires,
  floods, earthquakes, tornadoes, hurricanes, riots, chemical spills,
  meltdowns, volcanoes, plane crashes, microwave strikes and Tsawhawbitts, the
  basket-carrying giant from Nevada legend. **Go to Emergency** jumps to the
  incident.
- Eleven data map layers, graphs, population and industry reports.

**Look and feel**

- A 3D city with 170 original Blender building models, Las Vegas
  mid-century and atomic-age signage, palms, desert terrain and animated water.
- Desert Transit rail halls and subway stations with furnished platforms,
  lobbies and elevators.
- A full-moon night mode with lit windows, neon, searchlights, street lamps
  and vehicle lights, and a public domain Western at every drive-in.
- A warm ivory, teal and brass interface with BioRhyme headings and compact
  Barlow Semi Condensed controls. Browse Build and Explore views of bundled
  cities from the main menu.
- **View → Street Names…** names road segments. The names appear on street
  blades and highway exit signs in Explore, and nearby train and subway
  stations are named after them.

**Explore your city**

Choose **View → Explore at Street Level** to leave the aerial view:

- Walk as one of 18 pedestrian characters (Settings → General).
- Drive any of 17 vehicle types, from sedans and buses to fire engines, or fly
  the helicopter.
- Board a sailboat or harbor ship at a marina.
- Walk through the zoo, the Mirage Menagerie, and read the pen plaques to
  make its four fictional animals show off.
- Take an elevator down to a subway platform, walk aboard a train through its
  open doors, and ride along connected track.
- Drive through road tunnels and over bridges, and find your city's streets
  signposted.
- Walk into a Gaming Resort's casino floor and play blackjack, roulette,
  slots, a money wheel, video poker and each resort's signature game with the
  city treasury. See [Gaming resorts](docs/design/gaming-resorts.md).

Exploring never changes city data, funds or the simulation's random numbers.
Playing at a casino table does reach the city, through the treasury and the
newspaper.
The city waits while you explore, so no time passes. Vehicle and walker
positions last only for the session.

**Cities and saves**

- Twelve ready-to-play cities appear in **Load City** as **Included city**:
  Adaven, Aliso Niguel, Bonanza Gap, Foothills Ranch, Grant Pass - Soledad,
  Harbor Palms, Juniper Basin, La Presa, Oro Canyon, Salton Shores, Silver Ridge
  and Valle del Mar.
- **Import Classic City** opens your own SimCity 2000 `.sc2` cities. Use
  **Load City → Browse** for a `.sc2d` file. On macOS, Windows, iPhone and
  iPad, both commands open the system file picker. Progress saves in the
  game's `.sc2d` format.
- **Share City** makes a playable copy to send to a friend. On macOS this opens
  the system Share menu; on Windows it shows the copy in File Explorer.
- Autosaves every few minutes (**Settings → General → Autosave**) and each
  January, three copies per city. If the game closes before you save, the
  title screen offers **Continue**. A Save, Don't Save or Cancel prompt comes
  before you lose changes.
- Set your mayor's name in Settings; it greets you and travels with your cities.

## Controls

### Build

| Action | Default |
| --- | --- |
| Pan | Middle drag, two-finger trackpad swipe, WASD or arrow keys |
| Zoom | Mouse wheel, trackpad pinch, or `1`–`5` for the five zoom levels |
| Rotate | `R` |
| Build with the selected tool | Left drag |
| Inspect a site | Right-click, or `Q` for the Inspect tool |
| Temporary bulldozer | Hold `B` |
| Underground view | `U` |
| Night mode | `N` |
| Pause / speed | `P` pauses and resumes at the previous speed; `+` and `-` or the Speed menu change speed |
| New, Load, Save, Save As, Settings | `Cmd`/`Ctrl` + `N`, `O`, `S`, `Shift`+`S`, `,` |
| Fullscreen | `F11` |
| Cancel a drag, clear the tool or close a window | `Escape` |

### Explore

| Mode | Controls |
| --- | --- |
| Walk | WASD or the arrow keys move; Shift sprints; Space jumps; the mouse orbits the camera. |
| Drive | W or Up accelerates; S or Down brakes, then reverses; A/D or Left/Right steer; Space is the handbrake. |
| Fly | WASD moves; Q climbs; E descends. Release the keys to hover. |
| Boat | Drive controls. Stop beside a berth or clear shoreline to leave. |
| Camera | `V` cycles standard follow, close follow, wide follow and first person. You can also choose a view from the Explore menu, including on touch. |
| Enter or leave | `F` near a vehicle, marina, elevator, call button, resort door or casino table. Stop or land first. `F` at a zoo plaque reads it. |
| Menu | `Escape` opens and closes the Explore menu: Resume, Recover, Return to Build. |

### Gamepads

Use a gamepad recognized by your operating system. In Build, the left stick
pans, the bumpers zoom, and the right stick moves a pointer for menus, tools
and construction. In Explore, the left stick moves or steers, the right stick
looks, the bottom face button interacts, and Start opens the Explore menu.
The D-pad moves focus in menus, the bottom face button confirms, and the
right face button goes back. See the [full gamepad layout and compatibility
notes](docs/release/controls.md#gamepads).

Keyboard bindings are adjustable in **Settings → Controls**. Explore shows a
short controls hint when you enter and when you change modes.
**Help → Playing the Game…** has a fuller guide. Bored of being fiscally
responsible? Try **Help → Secret Codes…**.

### Display and performance

Settings offers an automatic interface size or 100% to 200%, High, Balanced
and Performance graphics quality, and 100%, 75% or 50% 3D resolution with sharp
interface text. On desktop the city pauses while the game is in the background;
turn that off in **Settings → General**. Large cities ask more of your
hardware, and the first trip into Explore can take a few seconds while the
city's 3D world is prepared.
See the [performance notes](docs/design/performance.md).

## Playing from source

Install the standard build of [Godot 4.8](https://godotengine.org/download/archive/),
RC 2 or newer (no .NET needed), then open `game/project.godot` and press Play, or run:

```sh
godot --path game
```

Prebuilt native libraries are included under `game/addons/*/bin`. The geometry
kernel and the Lua runtime for Explore missions cover macOS, iOS and Windows
x64. The QR code reader the VR headset uses to join a Build device (quirc,
`native/qr-scan`) covers macOS, Windows x64 and Android arm64. City sharing
and cloud saves are Apple-only. On other platforms the
geometry falls back to equivalent GDScript, and Explore missions do not run.

## Development

```sh
python3 tools/check_provenance.py
python3 tools/check_3d_assets.py
python3 tools/check_resort_assets.py
python3 tools/run_tests.py
```

The test runner uses an isolated project and test data. A run fails on any
assertion failure and on engine or resource diagnostics, including shutdown
leaks. Contributions are welcome; read [Contributing](CONTRIBUTING.md) first.

Further reading:

- [Simulation rules](docs/simulation/) and [architecture](docs/design/architecture.md)
- [3D art and models](docs/art/3d-models.md) and [content provenance](docs/design/provenance-policy.md)
- [Traffic and passenger transit](docs/design/traffic-and-passenger-transit.md),
  [street names](docs/design/street-names.md), [marina boats](docs/release/marina-boats.md)
  and the [walk-through zoo](docs/design/zoo.md)
- [File formats](docs/design/file-formats.md) and the [roadmap](docs/design/roadmap.md)
- An iPhone and iPad build exists. CI exports and compiles it unsigned, and
  the touch interface is tested on the desktop with simulated screen sizes and
  scripted input. It has not yet had acceptance testing as a signed build on a
  physical iPhone or iPad. See [iPad](docs/release/ipad.md) and
  [iPhone](docs/release/iphone.md)

## FAQ

**Will this project continue to be maintained?**

Let's be real: many codebases these days grow very quickly and soon verge on
becoming unmaintainable because of how they were built (that is, vibe coding).
I have been working on this project internally for about two years; I am a
retired professor who taught software development, among other things. I have
the time, intent and knowledge to keep developing this project, and I plan to do so.

**Was agentic coding used in development?**

Absolutely! Agentic coding helps skilled software developers augment their capabilities.
I find it very useful because it lets me tackle larger projects than I could without a
development team working for me, while still maintaining full command over everything I
am building. It is not a replacement for judgment that only a skilled developer can provide,
and it was not used as a substitute for human decision-making on this project.

## Credits and license

Developed by **Sierra Burkhart (sierra760)**.
Copyright © 2026 **Bristlecone Artists LLC**.

Project-authored code is licensed under the **GNU GPL, version 3 or later**,
and comes with no warranty. An additional permission under section 7 of the
GPL allows its distribution through Apple's App Store; it follows the GPL text
in [LICENSE](LICENSE). See also the [licensing scope](LICENSING.md). The
project's own art, models and included
cities are licensed under **Creative Commons Attribution-NonCommercial-ShareAlike
4.0** (CC BY-NC-SA 4.0): share and adapt them non-commercially, with credit, under
the same license. See [LICENSE-ASSETS](LICENSE-ASSETS).
Bristlecone Artists LLC, the copyright holder, distributes the store builds
under its own rights; the non-commercial terms are the license others receive.
The source for each release is available under its version tag in this repository.
The bundled BioRhyme, BioRhyme Expanded, Barlow Semi Condensed, Atomic Age and
Overpass fonts are under the SIL Open Font License. Fontdiner Swanky is under
the Apache License 2.0. The main menu's **License** button shows the
additional permission and the full GPL offline.

Real-world terrain uses elevation from the Mapzen/Joerd terrain tiles (USGS,
NOAA and other providers) and water from ESA WorldCover 2021 (CC BY 4.0). The
terrain chooser's street map and place search use map data © OpenStreetMap
contributors (ODbL 1.0). Full credits and terms ship with the game in
[`game/data/real_world_terrain_notices.txt`](game/data/real_world_terrain_notices.txt);
open them from **Help → Playing the Game… → Terrain Data Sources** or the
chooser's **Data sources** button.

Sin City: Desert Dreams is an independent project. It is not affiliated with or
endorsed by Maxis or Electronic Arts, and it contains none of their game assets
or supplied maps. SimCity and SimCity 2000 are trademarks of their respective
owners, named here only to describe the game's inspiration and `.sc2` import
compatibility.
