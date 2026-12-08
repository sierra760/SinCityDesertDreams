# Explore in VR

Status: first version built and running on a Meta Quest 3, November 2026.
See "State, November 15" at the end for what was measured on the headset.

## Goal

The long-term goal is the whole game running smoothly in VR. The first step
is narrower: a player builds the city on one device (Mac, PC, iPad, iPhone,
Android) while someone explores that city at street level on a VR headset.

- Meta Quest 3 (standalone) is required.
- Other standalone headsets that run OpenXR should work with the same code:
  Quest 3S, Quest Pro and Quest 2; Pico and Android XR through their own
  OpenXR loaders.
- PC VR (Windows or Linux through SteamVR, Meta Link/Air Link, Windows Mixed
  Reality or Monado) is not offered: the headset renders Explore itself, so a
  PC adds nothing the Build device needs (decided November 18).
- Out of scope for now: Apple Vision Pro (Godot has no immersive visionOS
  path) and VR on a Mac (macOS has no OpenXR runtime). A Mac can still be the
  Build device. WebXR in the Quest browser is possible later but slower.

## Which builds offer it

Explore in VR is in a build only when the game runs from the editor or the
build was exported with the `vr_host` feature
(`CompanionLinkHost.supported()`). Without it the View menu has no
**Explore in VR…** item, the window cannot be opened and the game never
listens on or announces itself to the local network.

- The Android preset carries `vr_host`, so the phone build hosts a headset.
- The Meta Quest preset carries `vr`. It is the headset companion and never
  hosts.
- The store presets (macOS, Windows x64, Linux, iOS and macOS App Store) and
  the Web preset do not carry it. Their builds do not ask for local-network
  access, and the macOS App Store build has no incoming-connections
  entitlement.

To put Explore in VR back in a preset, add `vr_host` to its
**Features → Custom** field in the Export window (`custom_features="vr_host"`
in `game/export_presets.cfg`). An Apple preset also needs its local-network
sentence again: add
`<key>NSLocalNetworkUsageDescription</key><string>Sin City: Desert Dreams uses your local network to send your city to a VR headset you pair with a code.</string>`
to **Additional Plist Content**. The macOS App Store preset needs
**App Sandbox → Network Server** on as well. `game/tests/test_vr_store_builds.gd`
and `game/tests/test_quest_export_preset.gd` state which presets carry what;
update them with the preset.

## Decisions taken

| Question | Decision |
|---|---|
| City clock while the headset explores | The Build player chooses: keep the city running live, or pause it as Explore does today. |
| How the devices connect | Same local network. The Build device hosts. No servers. |
| How a headset joins | Quest 3 and 3S scan a QR code shown on the Build device. Headsets without camera access pick the Build device from a list and the Build player taps Allow. The six-digit code stays as a fallback. |
| Order of work | Build the link and the VR client together, and tune performance as we go. |
| Test hardware | Meta Quest 3. |

## How it fits the existing code

Explore is already a separate layer over the shared `CityView3D`:
`CityExplorationController` owns the actors, input, camera and HUD, and the
city and simulation stay with Main. That split is what makes a companion
practical.

- The 3D view rebuilds itself from the city's state: `CityView3D.refresh()`
  compares the city with what it last drew and rebuilds only the changed
  chunks, lots and networks. A headset that receives city changes gets
  incremental 3D updates without any new view code.
- Explore's only writes to the city simulation go through a small surface:
  `casino_begin_visit`, `casino_end_visit`, `casino_commit`, `casino_settle`
  and `casino_refund`, plus mission progress (`ExploreModProgress`) that is
  saved with the city.
- Explore input is already one value type, `ExploreInputFrame`, built from
  keyboard and touch. VR controllers become a third source.
- World units are tiles: 1 unit = 16 m (`CityTrafficCatalog.METRES_PER_TILE`).
  The VR origin uses `world_scale = 1/16` so one tracked metre is one real
  metre in the city.

## Roles

**Host (Build device).** The ordinary game. It owns the city, the treasury,
the save file and the clock. It can be any platform that can accept network
connections: macOS, Windows, Linux, iOS/iPadOS and Android. A Web build cannot
host (browsers cannot accept connections).

**Companion (headset).** The same game build, started in VR companion mode.
It shows a VR lobby, joins a host, receives the city and runs Explore locally.
It never runs the city simulation, never writes a city save, and asks the
host for anything that changes the city or its money. Ambient traffic,
pedestrians, livestock, patrons and missions run on Explore's own clock, as
they do today.

## The link

Transport: Godot's ENet (`ENetMultiplayerPeer`) over UDP on the local network,
with one reliable ordered channel for state and one unreliable channel for the
explorer's position.

Discovery and pairing:

1. On the Build device: View → Explore in VR… opens a panel with the pairing
   code (six digits), the device's local address, the clock choice and the
   connection status.
2. The host announces itself with a UDP broadcast beacon (game version,
   city name, port) on platforms that allow it: macOS, Windows, Linux and
   Android. The headset lists what it hears.
3. The headset can always connect by typing the address shown on the Build
   device. iOS and iPadOS need Apple's multicast entitlement to send
   broadcasts, so iPhone and iPad hosts start with typed addresses; the
   entitlement can be requested later.
4. The join handshake proves knowledge of the code (HMAC challenge). A device
   on the same network that does not know the code is refused. One headset at
   a time to begin with.

Messages:

- **Join → full city.** The host sends the city as the native save payload
  (`SaveFormat` city + simulation snapshot + mission progress), compressed.
  The headset decodes it into its own `City`, builds `CityView3D`, then enters
  Explore at the start the Build player picked (current view or Mayor's House).
- **Live clock: city changes.** After each simulated day (and after each Build
  edit) the host diffs every city layer against what it last sent and sends
  the changed byte runs, plus date, treasury, signs, street names and night
  mode. The headset applies them and calls `refresh()`. A test proves that
  applying the deltas gives a city byte-identical to a fresh full send.
- **Paused clock.** The host takes the existing `explore` simulation hold
  while the headset is in Explore, so nothing changes until it leaves. Build
  edits are still allowed and still sent.
- **Headset → host.** Casino visit, stake commits (the host checks limits and
  treasury and answers yes/no), settlements and refunds; mission progress;
  "left Explore"; and the explorer's position and heading a few times a second
  so the Build device's map can show where they are.
- **Host gone.** If the city is closed, replaced or the connection drops, the
  headset returns to the lobby. Stakes in flight are refunded by the host, as
  the casino already does on city replacement.

Live mode depends on one known gap: in Explore, a physical city change
(a new road, a demolished building) currently rebuilds the city-wide collision
world in 2.1–2.8 s. Live mode needs that made incremental by region, the way
the visible geometry already is. Until then live mode rebuilds collision only
near the explorer and defers the rest.

## VR presentation

- **Startup.** The companion starts the OpenXR interface and makes the main
  viewport `use_xr`. Without a headset it falls back to the normal game.
- **Camera.** First person. `XROrigin3D` and `XRCamera3D` follow the walker's
  head instead of the third-person orbit camera. In cars, boats, trains and
  the helicopter the origin sits in the seat the existing cabin camera already
  uses (`set_cabin`). Room-scale head movement is allowed inside a small
  radius and pushed back by the existing camera collision checks.
- **Moving.** The layout follows common Quest games (chosen November 18).
  On foot: left stick walks where the player looks, a left stick click
  sprints until the player stops, right stick turns (snap 45°, 30° or smooth
  in the lobby's comfort settings), A jumps, the right grip interacts (get in
  or out, doors, plaques), the right trigger swings the weapon and B picks the
  next one. Driving cars, buses, trucks and boats: the right trigger
  accelerates with its pressure, the left trigger brakes and then reverses,
  the left stick steers. Flying: left stick flies forward, back and sideways,
  right stick turns, the right trigger climbs and the left descends. The menu
  button opens the Explore menu. A comfort vignette narrows the view while
  moving or turning (on by default, adjustable). Vehicles keep their current
  physics.
- **Menus and HUD.** Explore's HUD, notices, mission dialogue and the casino
  tables are ordinary Godot `Control` scenes. In VR they render into a
  `SubViewport` on a panel in the world (in front of the player, or on the
  left wrist for the HUD and map), and a controller ray points and clicks.
  Either hand points: the hand whose trigger was pressed last holds the ray,
  its trigger clicks and its stick scrolls lists.
  The casino tables come after walking, driving and flying.
- **Lobby.** A small desert scene with the host list, a number pad for the
  code, comfort options and a Quit button.

## Performance on a headset

Quest 3 needs a frame in about 14 ms (72 Hz) for both eyes on a phone-class
GPU. Explore today draws about 12 million triangles a frame in Valle del Mar
and takes about 26 ms on an M4 Max, so the current settings do not fit. The
city's models are low-poly; the cost is drawing the whole city every frame.
A dedicated VR quality tier addresses that:

- Distance before detail: a fog-limited view distance in the desert haze
  (start around 1.5 km), `visibility_range` on lots and batches, and coarser
  model LODs beyond a few hundred metres.
- Spatial batches: the static batcher currently groups by model across large
  areas; VR batches by city chunk so the camera's frustum and distance culling
  can skip them.
- Mobile renderer with multiview stereo, fixed foveated rendering, 2× or 4×
  MSAA, no glow or screen-space effects, one short shadow cascade.
- Fewer ambient vehicles and pedestrians, and simpler crowd figures.
- Night mode lights and casino neon checked separately.
- Dynamic resolution and 72/90 Hz selection once the base fits.

Measurement is part of every step: on the Quest itself (frame time, GPU time,
memory) with `adb`.

## Platform work

- **Quest export.** A new "Meta Quest" Android preset: Gradle build, XR mode
  OpenXR, arm64, Quest device metadata in the manifest, internet and Wi-Fi
  multicast permissions, its own package name so it can sit beside an Android
  phone build. Godot 4.6 and later bundle the Khronos OpenXR loader, so the
  Quest runs without extra loaders. The Godot OpenXR Vendors plugin (needs
  Godot 4.6+) is optional and only added if Meta-specific features or store
  settings need it; it has not been checked against Godot 4.8 beta 3.
- **Native extensions.** `scdd_geometry` (network physics) and
  `scdd_explore_lua` (missions) have macOS, iOS and Windows builds only.
  The Quest needs Android arm64 builds of both (the Android NDK is installed);
  without them, Explore preparation falls back to the much slower GDScript
  physics and missions are unavailable.
- **Apple hosts.** An iOS, iPadOS or Mac build that hosts needs the local
  network usage text, and a sandboxed Mac build needs the network server
  entitlement. The store presets leave both out with the feature; see "Which
  builds offer it".
- **Privacy text.** `legal/PRIVACY.txt` gains a section: the city is sent
  only to a headset on the same network that knows the pairing code; nothing
  goes to the publisher.
- **Stores.** Meta Horizon Store submission (its technical requirements and
  the simulated-gambling rating) is a later step.

## Work plan

Five streams. A, B and D can start together; C joins them; E comes last.
Streams own separate files so they do not collide.

| Stream | Owns | Done when |
|---|---|---|
| A. Link | `scripts/link/`: host, client, beacon, pairing, message codec, city delta encoder and applier, host-side authority for casino and mission progress. | Two game instances on one machine pair, the client receives a city, deltas over a simulated year rebuild a byte-identical city, casino requests are checked by the host. |
| B. VR runtime | `scripts/xr/`: OpenXR start-up, player rig, VR input source for `ExploreInputFrame`, first-person camera handoff in the Explore controller, comfort options, world-space UI panel with controller pointer. | Walking, driving and flying in Explore work on Quest 3 from a saved city. |
| C. Companion shell | VR lobby scene, companion stage in the game host (no Build UI, no saves), joining and leaving. | The headset joins a host, explores, and returns to the lobby when the host leaves. |
| D. Headset performance and export | VR quality tier, spatial batches, Quest export preset, Android arm64 builds of both native extensions, on-device measurement. | Valle del Mar and La Presa hold 72 Hz on Quest 3 in Explore. |
| E. Build-side controls | Explore in VR panel, clock choice, connection status, explorer marker on the map, privacy text, Apple entitlements. | A Build player can host, see the headset explorer on the map and switch the clock. |

Then, in order: casino tables in VR, live-mode incremental collision,
Horizon Store submission, and finally the larger goal of the Build game
itself in VR (a tabletop city with the existing tools).

## State, November 15

Built: the link (with QR join links and approve-on-host, protocol 2), the
Build device's Explore in VR window (opening it starts hosting and shows the
QR code), the headset companion (lobby, scanning, first-person Explore,
world-space panels, comfort options), the headset render tier, the "Meta
Quest" export preset, and Android arm64 builds of the geometry, mission and
QR native libraries. QR scanning uses quirc 1.2 (ISC).

Measured on a Quest 3 (Explore, 45 s per city, view turned every 5 s):

| City | Before | After |
|---|---|---|
| La Presa | 5 fps, 169 ms main thread, 45.8 ms GPU | 72 fps by day and by night, 10.1–10.5 ms GPU (November 18) |
| Valle del Mar | closed by Android's memory limit (7.06 GB, limit 6.58 GB) | 72 fps, 10.6 ms GPU, 4.7 GB (November 18; street signs only near the explorer, see below) |

What made the difference: ambient traffic in the headset tier (a tenth of the
actors, within 24 tiles, 20 steps a second), small buildings ending at about
190 m, coarser distant LOD, no sun shadows, 2x MSAA, no aerial pick bodies,
and street signs built only within 32 tiles of the explorer (a city's signs
are millions of lettering triangles; building all of them first left Valle
del Mar within a few MB of Android's 6.58 GB limit, and it was closed there).
New signs are built over a few frames after each 8 tiles walked.

Headset trials in Valle del Mar (November 18) show where the frame goes.
Frame synthesis itself costs about 5–6 ms of GPU a frame (it needs motion
vectors) and asks for half rate: with it the GPU takes 18–20 ms; without it
13.5 ms, and the city runs at 57–62 fps rather than 36. A 75% render
resolution brings that to 11.3 ms and about 64 fps, where the CPU becomes the
limit. With the whole city hidden the GPU still takes 6 ms and shades about
36 million pixels a frame, as many as with the city: that is fixed full-screen
work (sky, resolve, final copy), not overdraw. The city's own cost is mostly
vertices; hiding any one layer (lots, roads, terrain, sky) saves 1–2 ms.
Godot's process time on the headset is the worst frame of each second, not a
CPU measure.

Since then Explore holds 72 frames a second without frame synthesis in both
cities (30 s windows, view turned every 5 s; La Presa also at night and back
to day). Nothing is switched off; the same city is drawn more cheaply:

- Occlusion culling. Each building model has up to four boxes that lie inside
  its closed, opaque walls (`tools/model_occluders.py` writes
  `occluders.json`: 239 boxes for 131 of the 170 models; a changed model has
  none until the tool runs again). The headset skips whatever is wholly
  behind them: in Valle del Mar 377 thousand triangles a frame instead of 661
  thousand. A box never reaches outside its building, so nothing in view
  disappears. Building interiors are pockets below the street and are drawn
  without culling while the explorer is inside one or in a station.
- Batches of 4 by 4 tiles instead of 8 by 8, so more of them are hidden.
- The app's own window, which nobody sees on a headset, is no longer drawn
  (about 1 ms of GPU).
- The traffic shown as detailed models nearby is chosen ten times a second;
  the chosen models still move every frame.
- A separate render thread, in the Quest build only
  (`rendering/driver/threads/thread_model.vr`). With the GPU at 11 ms the
  frame was still held at 64–65 fps by the main thread, which ran game logic,
  physics and render preparation one after another. Godot 4.8 still calls
  this thread model experimental; it ran without errors in every trial.

Frame synthesis remains the fallback for a city that falls behind, and now
tries full rate again every 30 s instead of staying on until Explore ends.

Occlusion culling had one fault, found by rendering 256 street views in
Valle del Mar and La Presa with culling on and off: Godot counts anything
beyond the camera's far distance as hidden, measured straight out from the
eye, while the view's far edge is a flat plane. Terrain chunks and unbatched
road meshes have no distance limit and reach past that distance toward the
edges of a wide view, so distant hillsides and roads blinked out as the head
turned. They now skip culling (`CityView3D.ground_ignores_occlusion`); the
boxes themselves hid nothing that Explore draws, and all 256 views now match.

A running Build clock sends the date, the treasury and the simulation's own
maps (traffic, pollution, land value) several times a second. The headset
used to treat each as a change to the whole map: it rebuilt the minimap and
reconciled every street name, and with the clock on Fast it fell to half rate
(34-37 fps) in Valle del Mar. Changes now carry the map area whose buildings
or ground changed; only that area is redrawn, and clock-only changes redraw
nothing (69-73 fps with the clock on Fast).

Loading Valle del Mar on the headset takes about 34 s from launch to Explore:
receiving and decoding the city 3.7 s, building the 3D view 22 s (roads and
other networks 9.8 s, 3,910 lots 7.8 s, batching 2.7 s, terrain 1.3 s), the
walking world 3 s. The headset now builds the city once, in its own batch
layout with its occluders (`VrRenderProfile.prepare_view`), rather than as on
a screen and again when Explore starts, and the link no longer reinstalls
layers that arrived unchanged.

Frame synthesis is the core `XR_EXT_frame_synthesis` extension, switched on
only when the frame rate stays low in Explore.

Visible trade-offs to review in the headset: no sun shadows, small buildings
fading at about 190 m, and coarser distant models.

Not yet done or checked: camera scanning on the headset (the passthrough
camera permission and frames), a hitch of about a second when frame synthesis
switches on, short drops while batches are rebuilt,
Valle del Mar's memory over a long session, casino tables in VR, live-clock
incremental collision, and Meta Horizon Store submission.
