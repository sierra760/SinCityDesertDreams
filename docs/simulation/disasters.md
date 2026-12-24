# Disasters

## Purpose

The disaster system is the source of every catastrophe in the city: fires,
floods, riots, earthquakes, tornadoes, monsters, plant accidents, volcanoes,
hurricanes and plane crashes. It decides when nature strikes, plays each event
out day by day, turns what it touches into rubble, fire, flood water or
contaminated ground, and lets the player fight back with emergency crews. It
also owns the monthly advisor line that tells the mayor what the city needs
most.

## Inputs

Layers read: `building`, `zone`, `terrain`, `altitude`, `flags`, `pollution`,
`police`, `fire_cover`, plus `city.flood_overlay` and `city.facilities`.

Stats read: `disasters_enabled`, `population`, `average_crime`, `approval`,
`power_capacity`, `power_demand`, `water_capacity`, `water_demand`,
`unpowered_buildings`, `unwatered_buildings`, `city.difficulty`, `city.day`.

Other systems: when a `services` system is registered and exposes
`fire_strength_at(x, y)` / `police_strength_at(x, y)`, those are used for
suppression; otherwise the `fire_cover` and `police` layers are read directly.

Randomness comes only from `ctx.rng`.

## Outputs

Layers written: `building` (rubble, contaminated ground, cleared footprints),
`zone` (corner flags cleared with the footprint), `flags` (service bits cleared
on wrecked tiles), `altitude` and `terrain` (volcano cone),
`city.flood_overlay` (temporary flood water), `city.facilities` (records of
wrecked facilities removed).

Stats written: `active_fires`, `active_disaster`.

Events:

| Call | When |
|---|---|
| `report(&"disaster_started", {kind, x, y})` | a disaster begins |
| `notify(&"disaster", {kind, x, y})` | same moment, for the status-line alert |
| `report(&"disaster_ended", {kind, x, y, wrecked, burned})` | the major hazard ends or the last flame of a standalone fire goes out. Floods and hurricanes also report flooded tiles. |
| `report(&"fire_reported", {x, y})` | fires break out in a city that had none |
| `notify(&"national_guard", {})` | the city has no crews of its own and the guard sends one |
| `report(&"advisor_need", {need})` | the monthly advisor's top need changes, or has stood for `ADVICE_NEWS_REPEAT_MONTHS` months |

`mark_dirty` is called for every map change.

Public methods:

```
request(ctx, kind: StringName, at: Vector2i = (-1,-1)) -> bool
dispatch(kind: StringName, at: Vector2i) -> bool     # &"fire", &"police", &"military"
crews() -> Array[Dictionary]                          # {kind, x, y, pos}
crews_available(kind: StringName) -> int
entities() -> Array[Dictionary]                       # {kind, x, y, pos, heading, frame}; kinds tornado, monster, hurricane, plane, beam
fires() -> Array[Vector2i]
flooded() -> Array[Vector2i]
advice() -> Array[StringName]
is_emergency() -> bool
emergency_target() -> Vector2i                         # current hazard or (-1,-1); read-only
riots() -> Array[Vector2i]
active() -> Dictionary                                # copy of the running major disaster, or {}
damage_report() -> Dictionary                         # {kind, sites, left, told, buildings, roads, rail, lines, farms, trees, unpowered, unwatered, broken}, or {}
still_cut_off() -> Dictionary                         # {power, water}: buildings a disaster cut off and that are still without
break_at(at: Vector2i) -> StringName                  # &"power" or &"water" where a network is still broken, or empty
damage_sites_left() -> int
next_damage_site() -> Vector2i                        # next damaged place (its network break, else its middle), stepping past it; (-1,-1) at the end
mark_damage_report_told()
dismiss_damage_report()
```

## Timing

- **Daily**: every active hazard advances one step (see Rules 4–14), crews
  act, the running disaster is checked for its end.
- **Day 20 (monthly)**: the advisor need is computed, then the natural
  disaster roll is made.
- **Yearly**: contaminated ground slowly clears.
- **On networks_changed**: fires and riots on tiles that no longer hold
  anything burnable or walkable are dropped.

## Rules

### 1. Kinds

Sixteen kinds exist: `fire`, `flood`, `riot`, `hazard`, `earthquake`,
`tornado`, `monster`, `meltdown`, `microwave`, `volcano`, `firestorm`,
`mass_riots`, `major_flood`, `chemical_spill`, `hurricane`, `plane_crash`.

`fire` and `firestorm` only light fires; they never block anything and may
start while another disaster runs. Every other kind is a *major* disaster and
only one major disaster runs at a time. `stats.active_disaster` names the
running major disaster, `&"fire"` while only fires burn, and `&""` when the
city is quiet. The status bar names it in its Emergency alert.

### 2. Natural selection (day 20)

Nothing rolls while `stats.disasters_enabled` is false, while a major
disaster runs, or before the city is `NATURAL_ODDS_BY_DIFFICULTY[difficulty]`
months old. Otherwise the month has a `chance` in
`NATURAL_ODDS_BY_DIFFICULTY[difficulty]` chance of a disaster, where
`chance = 1 + population / POPULATION_PER_EXTRA_CHANCE`. On success, one kind is
drawn from `NATURAL_WEIGHTS` restricted to the kinds whose precondition holds:

| Kind | Precondition |
|---|---|
| fire, firestorm | any flammable tile |
| flood, major_flood | shoreline low enough for adjacent water to reach |
| hurricane | shoreline (dry land touching water) |
| riot | `average_crime >= RIOT_CRIME` or `approval <= RIOT_APPROVAL` |
| mass_riots | riot precondition and `population >= MASS_RIOT_POPULATION` |
| hazard | a pollution cell at or above `HAZARD_POLLUTION` |
| earthquake, tornado | always |
| monster | `population >= MONSTER_POPULATION` |
| meltdown | a nuclear plant exists |
| microwave | a microwave receiver exists |
| volcano | ground at or above `VOLCANO_MIN_PEAK` somewhere |
| chemical_spill | any industrial building |
| plane_crash | a runway exists or `population >= PLANE_CRASH_POPULATION` |

`request` ignores `disasters_enabled`, the age gate and the city-condition
gates (crime, approval, population, pollution, high ground); it needs only the
physical ingredients (fuel, shoreline, a road, a plant, an industrial building)
and returns false when a major disaster is already running and the requested
kind is major, when the ingredient is missing, or when no place can be found
(a `hazard` with no requested point needs a polluted cell).

### 3. Damage

*Wrecking* a tile clears the whole footprint of whatever stands there
(`city.clear_footprint`), removes its facility record, clears its service
bits, and leaves rubble (`RUBBLE_1..RUBBLE_4`, chosen by rng) on every dry
tile of the footprint. Trees wrecked by wind are cleared to open ground rather
than rubble. A lone piece of a larger building owns only itself
(`City.footprint_tiles`), so wrecking it does not reach the tiles a whole
footprint would cover. A wrecked tunnel portal takes its tunnel with it: the
bore is unmarked and the far portal is wrecked the same way. Rubble,
contaminated ground, water and open ground cannot be
wrecked again. Fires on wrecked tiles go out. When anything that carried or
received power or water was wrecked, power and water are redistributed once
at the end of that day's step (or of the request that started the disaster),
as after construction: no weather and no random draw, so a destroyed plant or
line cuts service the same day.

*Igniting* a tile starts a fire if the tile's spread odds are above zero and it
is not already burning.

### 4. Fires

A fire is a burning tile with an intensity (days of fuel left). Spread odds
by category come from `SPREAD_ODDS_BY_CATEGORY` (out of `SPREAD_DENOMINATOR`),
lowered by `SPREAD_FOOTPRINT_PENALTY` per tile of footprint width above one;
trees and small homes burn most readily, concrete civic buildings and
arcologies least, and roads, rails, power lines, rubble, contaminated ground
and water never burn. New fires have 14–17 days of fuel, depending on the
building's footprint. Tree fires have 14 days.

Each day, each dispatched fire crew handles one burning lot with an edge within
one tile of its post, including diagonal neighbors. It chooses the closest lot
and breaks distance ties in favor of the fire with the least fuel. Crews work
in dispatch order and protect their posts and treated lots from spread that day.

For each remaining fire:

1. The fire may be put out, including on its last day of fuel. The chance out of 256 is
   `FIRE_SELF_EXTINGUISH + fire_strength / FIRE_COVER_DIVISOR`, plus
   `CREW_MILITARY_ODDS` when a military crew stands within `CREW_RADIUS`.
   A fire put out this way leaves the building standing.
2. Fuel drops by one. At zero the fire wrecks the lot.
3. Every third fuel day, the remaining fire tries its four neighbors using their spread odds.

`stats.active_fires` is the number of burning tiles. When it rises from zero,
`fire_reported` is reported once. Standalone fires that overlap share a recap.

### 5. Riots

A riot is a tile on a road or rubble with a heading. Each day a riot with
police strength at or above `RIOT_POLICE_SUPPRESS` disperses with chance
`RIOT_DISPERSE_ODDS` (out of 256); a police crew within `CREW_RADIUS` disperses
it with `CREW_POLICE_ODDS`, a military crew with `CREW_MILITARY_ODDS`. A riot
that is not dispersed:

1. wrecks a random adjacent zone building with chance 1 in `RIOT_WRECK_ODDS`;
2. else lights a random adjacent building with chance 1 in `RIOT_IGNITE_ODDS`;
3. else moves one tile along a road or rubble (preferring its heading), with a
   1 in `RIOT_SPLIT_ODDS` chance of leaving a rioting tile behind;
4. dies on its own with chance 1 in `RIOT_FADE_ODDS`.

A `riot` seeds one riot on the nearest road to its point; `mass_riots` seeds
`MASS_RIOT_SEEDS` around it. The disaster ends when no riot remains or after
`RIOT_DAYS` / `MASS_RIOT_DAYS`, whichever is first.

### 6. Earthquake

An earthquake draws a mild, moderate, or severe intensity from the city's
seeded random stream. At Slow, the Build view shakes for 1.4, 2.1, or 3.15 seconds,
with the city calendar held during the shock. The shock speeds up with the
city and holds while paused. Every 0.35 seconds of shake time, a pulse
strikes a wider ring around the epicenter.

The shaking dies out `EARTHQUAKE_RADII` tiles from the epicenter (by
severity). A built tile at the epicenter is struck with a chance of
`EARTHQUAKE_PEAK_PERCENT` in 100; farther out the chance falls with the cube
of the distance still to go to the radius, so most of the damage lies in the
inner third and the far part of the radius is barely touched. A severe quake
centered in a city reaches across much of the map, lightly; mild and moderate
ones do not. A struck tile usually becomes rubble, with a one-in-four chance
of igniting instead.

An earthquake that is not placed by hand centers within
`EARTHQUAKE_EPICENTER_SCATTER` tiles of a random developed tile: near the
city, not always beneath it.

The view settles after the final pulse. Fires continue on the city's
calendar, and the earthquake remains an emergency for three simulated days.
Saving during the shock preserves its severity and progress.

### 7. Tornado

A tornado entity has a heading (eight directions). Each day it wrecks its tile,
then moves `TORNADO_STEP` tiles one at a time, wrecking each tile it crosses
(trees are simply cleared), changing heading by one step with chance 1 in 3
before moving. It ends when it leaves the map, after `TORNADO_DAYS`, or with
chance 1 in `TORNADO_VANISH_ODDS` each day.

### 8. Tsawhawbitts

Tsawhawbitts walks in from the map edge nearest its target, or from the point
on that line `MONSTER_APPROACH_DISTANCE` tiles out when the edge is farther. It
walks `MONSTER_STEP` tile a day along one of eight headings and turns at most
one eighth-turn a day: toward its target while approaching (drifting off course
with chance 1 in twice `MONSTER_TURN_ODDS`), then, once within
`MONSTER_HOVER_RADIUS`, wandering in long curves (turning with chance 1 in
`MONSTER_TURN_ODDS`) and steering back whenever its next step would take it
beyond `MONSTER_WANDER_RADIUS`. Each day every built tile within one tile of it
is wrecked with chance 1 in `MONSTER_WRECK_ODDS`, or ignited with chance 1 in
`MONSTER_IGNITE_ODDS`. After `MONSTER_DAYS`, or once wandering with chance 1 in
`MONSTER_LEAVE_ODDS` per day, it turns toward the nearest map edge and keeps
walking (and wrecking) until it steps off the map or `MONSTER_LEAVE_DAYS` have
passed. The disaster ends when it is gone.

### 9. Floods

A flood begins at shoreline tiles near its point (`FLOOD_SEEDS`; `major_flood`
uses `MAJOR_FLOOD_SEEDS`). Floods and storm surge can only start where the
bank edge is low enough for the adjacent water to reach. Flooded tiles are
recorded in `city.flood_overlay` and count as water for everything else. While
the flood's remaining days exceed `FLOOD_RECEDE_DAYS`, each flooded tile
spreads each day with chance 1 in `FLOOD_SPREAD_ODDS` to a random cardinal land
neighbor if the connecting edges are at or below the source tile's base height.
A developed building on a flooded tile is wrecked with chance 1 in
`FLOOD_WRECK_ODDS` per day. During the last `FLOOD_RECEDE_DAYS` each flooded tile
drains with chance 1 in `FLOOD_DRAIN_ODDS` per day, and everything drains on the
final day. The disaster ends when the overlay is empty. Durations are
`FLOOD_DAYS` and `MAJOR_FLOOD_DAYS`.

### 10. Hurricane

The hurricane lasts `HURRICANE_DAYS` and has an eye that crosses the map in a
straight line. The track enters at the map edge nearest the landfall tile,
passes over the landfall and leaves over the far edge; it leans to one side
by a random amount, up to `HURRICANE_LEAN` tiles for every
`HURRICANE_LEAN_RUN` tiles traveled. A lean that would take the track off the
map early, as happens toward a nearby corner, is turned to the other side, so
every track is at least `HURRICANE_MIN_TRACK` tiles from end to end. The eye
paces itself to reach the end of the track on the storm's last day.

Each day the wind tries, once, every building, road, line and tree within
reach of the stretch of track the eye covers that day. The chance of being
wrecked is `HURRICANE_WRECK_PERCENT[distance]` in 100, where the distance is
measured in tiles from the track: highest on the track itself and nothing
beyond the last entry. A building of several tiles gets one try. The result
is a band of damage along the track, worst down the middle; roads and power
lines are cut where the band crosses them and nowhere else.

Storm surge floods up to `HURRICANE_FLOOD_SEEDS` low shoreline tiles a day,
chosen among those within `HURRICANE_SURGE_REACH` tiles of that day's stretch
of track. Floodwater spreads and drains as in Rule 9 on the
`HURRICANE_FLOOD_DAYS` schedule. The camera opens on the eye and follows it
until the player pans away; Go to Emergency leads to the eye and, once it has
left, to flooded tiles.

A hurricane loaded from an older save keeps whatever it was saved with. One
with an eye heading for the middle of the city carries on to that point and
ends there. One saved without an eye has no wind left and its surge may come
ashore anywhere on the map, as it did when it was saved.

### 11. Meltdown, chemical spill, hazard, contamination

*Contaminated ground* is the `CONTAMINATION` building id. Some contaminated
tiles are *hot* for a number of days: each day a hot tile, with chance 1 in 2,
contaminates its lowest cardinal land neighbor (wrecking whatever stood there);
the new tile is hot for one day less. Contaminated ground clears in the yearly
pass with chance 1 in `CONTAMINATION_CLEAR_ODDS` per tile, so a spill lingers
for years.

- `meltdown` needs a nuclear plant. The plant footprint is wrecked and every
  tile of it contaminated and hot for `CONTAMINATION_SPREAD_DAYS`. Every tile
  inside a square of half-width `MELTDOWN_RADIUS` is struck with chance 1 in
  `MELTDOWN_HIT_ODDS`: 1 in `MELTDOWN_FIRE_ODDS` ignite, the rest are wrecked
  and half of those contaminated. The disaster lasts `MELTDOWN_DAYS`.
- `chemical_spill` picks an industrial building, wrecks it, contaminates its
  footprint (hot) and `SPILL_SCATTER` random tiles within `SPILL_RADIUS`.
- `hazard` strikes the most polluted place (or the requested point): the
  building there is wrecked and contaminated, and its four neighbors ignite.

### 12. Microwave beam miss

Needs a microwave receiver. A beam entity starts at the receiver with a random
heading and advances `BEAM_STEP` tiles a day for `BEAM_DAYS`, igniting every
tile it crosses and wrecking built tiles that cannot burn. It ends at the map
edge or when its days run out.

### 13. Volcano

At the requested point, or the highest ground on the map, the vent rises by
`VOLCANO_RISE` levels (capped at 31) and the ground around it is pulled up
into a cone one level per ring, with slope shapes recomputed, so the cone
reaches `VOLCANO_RISE` tiles out. Everything standing on the cone is cleared.
On a city with a ground lattice the vent's corners are raised on the lattice
itself, which pulls its neighbors into the cone and is re-projected, so the
3D ground and saved vertices carry the cone; imported per-tile terrain
changes its heights directly.
For `VOLCANO_DAYS` the vent throws `VOLCANO_FIRES_PER_DAY` embers each day at
random tiles within `VOLCANO_EMBER_RADIUS`, igniting them.

### 14. Plane crash, firestorm

`plane_crash`: a plane entity enters at a map edge and flies `PLANE_STEP`
tiles a day toward the crash point (the requested point or a random developed
tile). On arrival the 2×2 there is wrecked and the ring around it ignited.

`firestorm`: `FIRESTORM_FIRES` ignitions are made in a spiral around the point.

### 15. Emergency crews

`dispatch(kind, at)` places a crew while `is_emergency()` (fires, riots or a
major disaster). Available crews: `fire` = number of fire stations capped at
`MAX_CREWS`; `police` = police stations capped at `MAX_CREWS`; `military` =
`MILITARY_CREWS` when any military building exists. When the city has no crews
at all the national guard grants one `military` crew and `national_guard` is
notified. Placing a crew beyond the limit moves the oldest crew of that kind.
A target must be a dry tile on the map. Crews act as in Rules 4 and 5 and are
all released when the emergency ends.

### 16. Advisor need (day 20)

The first matching line is the need; `advice()` returns every matching line in
this order. The need is reported to the newspaper (`advisor_need`) when it
differs from the last one reported, and again every
`ADVICE_NEWS_REPEAT_MONTHS` months while it stays the same, so the same story
does not lead every issue:

1. `needs_power`: power demand exceeds `USAGE_WARNING_PERCENT` of capacity, or
   buildings are unpowered.
2. `needs_transit`: transit tiles (bus depots, rail and subway stations) are
   fewer than `population / TRANSIT_PER_RESIDENT`.
3. (population below `ADVICE_POPULATION_1`: stop)
4. `needs_police`: police stations plus prisons are no more than
   `population / POLICE_PER_RESIDENT`.
5. `needs_fire_protection`: fire stations are no more than
   `population / FIRE_PER_RESIDENT`.
6. `needs_water`: water demand exceeds `USAGE_WARNING_PERCENT` of capacity, or
   buildings are unwatered.
7. (population below `ADVICE_POPULATION_2`: stop)
8. `needs_hospital`: hospitals no more than `population / HOSPITAL_PER_RESIDENT`.
9. `needs_school`: schools no more than `population / SCHOOL_PER_RESIDENT`.
10. (population below `ADVICE_POPULATION_3`: stop)
11. `needs_seaport`: industrial tiles at least `SEAPORT_INDUSTRY_TILES` and no
    crane. On a map with no water the need is `needs_industry_connections`
    instead, and only while no road or rail reaches a neighbor (the neighbor
    system's `link_count()` is zero).
12. `needs_airport`: commercial tiles at least `AIRPORT_COMMERCE_TILES` and no
    runway.
13. `needs_recreation`: city parks + stadiums + zoos + marinas (the venues in
    `ZoneParams.RECREATION_KEYS` that raise the residential cap) fewer than
    `population / RECREATION_PER_RESIDENT`. Pocket parks do not count.

## Parameters

All values live in `DisasterParams` (`game/scripts/sim/data/disaster_params.gd`).

| Name | Tunes |
|---|---|
| `NATURAL_ODDS_BY_DIFFICULTY` | grace months and monthly odds per difficulty |
| `POPULATION_PER_EXTRA_CHANCE` | how much population adds one extra chance |
| `NATURAL_WEIGHTS` | relative frequency of each kind |
| `RIOT_CRIME`, `RIOT_APPROVAL`, `MASS_RIOT_POPULATION` | riot preconditions |
| `HAZARD_POLLUTION`, `MONSTER_POPULATION`, `PLANE_CRASH_POPULATION`, `VOLCANO_MIN_PEAK` | other preconditions |
| `SPREAD_ODDS_BY_CATEGORY`, `SPREAD_DENOMINATOR`, `SPREAD_FOOTPRINT_PENALTY` | fire spread |
| `FUEL_DAYS_BY_FOOTPRINT`, `FUEL_DAYS_TREES` | how long a tile burns |
| `FIRE_SELF_EXTINGUISH`, `FIRE_COVER_DIVISOR` | fire suppression by coverage |
| `FIRE_CREW_REACH`, `CREW_RADIUS`, `CREW_POLICE_ODDS`, `CREW_MILITARY_ODDS` | crew reach and effect |
| `MAX_CREWS`, `MILITARY_CREWS` | crew limits |
| `RIOT_*`, `MASS_RIOT_*` | riot behavior |
| `EARTHQUAKE_RADII`, `EARTHQUAKE_PEAK_PERCENT`, `EARTHQUAKE_EPICENTER_SCATTER` | how far a quake reaches, how hard it hits its epicenter, how far from the city it may center |
| `EARTHQUAKE_PULSES`, `EARTHQUAKE_PULSE_SECONDS`, `EARTHQUAKE_FIRE_ODDS`, `EARTHQUAKE_AFTERMATH_DAYS` | damage pulses, fires and aftermath |
| `TORNADO_*`, `MONSTER_*`, `PLANE_STEP`, `BEAM_*` | moving disasters |
| `HURRICANE_DAYS`, `HURRICANE_LEAN`, `HURRICANE_LEAN_RUN`, `HURRICANE_MIN_TRACK` | how long the storm lasts, how far its track may lean and the shortest track allowed |
| `HURRICANE_WRECK_PERCENT`, `HURRICANE_SURGE_REACH` | width and strength of the wind band; how far from the eye the sea comes ashore |
| `FLOOD_*`, `MAJOR_FLOOD_*`, `HURRICANE_FLOOD_*` | flood extent and timing |
| `MELTDOWN_*`, `SPILL_*`, `CONTAMINATION_*` | contamination |
| `VOLCANO_*` | cone size and ember rain |
| `FIRESTORM_FIRES` | firestorm size |
| `USAGE_WARNING_PERCENT`, `*_PER_RESIDENT`, `ADVICE_POPULATION_*`, `SEAPORT_INDUSTRY_TILES`, `AIRPORT_COMMERCE_TILES` | advisor thresholds |
| `ADVICE_NEWS_REPEAT_MONTHS` | months before an unchanged advisor need is news again |

## Save state

`save()` returns: `fires` (tile key → fuel), `riots` (tile key → heading),
`hot` (tile key → days), `flood` (tile key → depth), `flood_remaining`,
`flood_total`, `active` (kind, x, y, remaining, wrecked, burned and any
per-kind fields), `fire_recap` (kind, x, y and wrecked for a standalone fire
still burning), `entities` (list of kind/x/y/frame/heading/target),
`crews` (list of kind/x/y/day), `advice` (list of strings), `reported_need`
and `need_months` (the advisor need last given to the newspaper and the months
since), `outbreak_reported` and, only while there is one, `losses` (the damage
report below). `load()` restores all of it and rebuilds `city.flood_overlay`
from `flood`; a save without `losses` loads with no report, and a report
saved without its `earlier` list loads with none.

Native JSON preserves dictionary insertion order. Daily hazard workers use that
order to assign draws from the shared random stream; sorting tile keys would
change fire, flood and contamination progression after reload.

## Damage report

Everything a disaster destroys passes through one place, which also keeps the
damage report: one count each for buildings (a building of several tiles is
one), road tiles, rail tiles, power line tiles, farm tiles and tree tiles, and
a list of damaged sites. A destroyed tile joins the first site that began
within `DAMAGE_SITE_REACH` tiles of it, or starts a new one, so a
neighborhood or a stretch of road is one site. Buried pipes and subway tubes
are not destroyed by disasters and are not counted.

A report opens when a disaster starts or with the first loss of a fire that
had no report, gathers losses while the emergency runs, and closes when no
major disaster, fire or riot is left. Only a closed report is given out by
`damage_report()`.

A new report takes the place of the last one but keeps the last one's sites
that were never shown, as earlier damage: its counts and its own sites are the
new emergency's, and the earlier sites follow them in the list. Earlier sites
that began within `DAMAGE_SITE_REACH` tiles of one another become one, so the
list stays short however many emergencies pass unseen. If the last report was
never announced and none of it shown, the new emergency is added to it instead
and both are announced as one. A report that closes with no losses is dropped; when it
holds earlier sites it is kept for them and not announced.
`next_damage_site()` returns the middle of each site: the report's own in the
order they were first damaged, then the earlier ones.

The report also counts the buildings that still stand but lost power or water
(`DisasterOutage`): those dark after the emergency that were not dark just
before its first loss. Destroyed tiles that lie between a part of the network
with service and a part that lost it are a break. Sites with a break come
first, the one with most buildings behind it leading, and
`next_damage_site()` returns the break itself for them. When no such place
exists the supply itself failed, and the notice points at plants and pumps.
`still_cut_off()` keeps counting the buildings until they have service again,
which is what the footer's **Power cut** and **Water cut** alerts show. All of
this is optional in the save (`outage`, and `breaks`, `unpowered` and
`unwatered` in `losses`) and uses no randomness.

In the game the closed report is announced once in a **Damage Report** notice
that lists the losses in words and says how many earlier places are still on
the list. **Next Damaged Site**, on that notice and in **Disasters**, centers
Build on each site in turn and says how far through the list the player is.
The menu entry is disabled once every site has been shown, while a new
emergency runs and outside play; used from a notice when there is nothing to
show, the action says so in the status line. **Clear List** on the notice
drops the report and the earlier sites with it; while a new emergency runs it
drops the earlier sites only.

## Emergency pacing

During an emergency, the city runs a day every 0.80 seconds on Slow, 0.56 on
Medium, 0.42 on Fast, and 0.32 on Fastest. The clock advances at most one
emergency day per frame so there is time to respond between updates. Dispatched
crews can be positioned while paused and act once the clock runs again.

## Finding and displaying an emergency

The footer's **Go to emergency** button and the same action in **Disasters**
center Build on a live incident. Moving entities take precedence, followed by
riot, fire, flooded and hot tiles, then a stationary disaster's epicenter.
Invalid off-map records are skipped. With no destination, the footer button is
hidden and the menu action disabled; terrain editing and blocking dialogs cannot
navigate. Explore returns to Build,
and underground/data overlays clear so the incident is visible. The action
preserves simulation speed, the selected construction tool, city data and RNG.

The 3D feedback layer uses editable Blender models made for this game for
tornadoes, monsters, hurricanes, microwave beams, riot crowds, crash aircraft
and fires. The hurricane's cloud is drawn at `HURRICANE_SCALE` so that it
covers the heavy part of the wind band around the eye. The stylized geometry shares imported mesh/material resources. Authored
eight-second Blender clips animate skeletons, morphs and local transforms with
independent playback; the monster is an original interpretation of Tsawhawbitts.
Ground fire uses the shared Blender-baked vertex timeline. Burning buildings
draw one batch of animated flame and smoke pockets per lot. The pockets follow
the building's walls and roofs, and tall buildings catch fire on several levels.
The simulation retains the root position and heading. Disaster motion and
animation follow city speed and hold their current pose on pause. Fire playback
is retained across unrelated marker changes, with deterministic location-based
phase offsets that consume no RNG. After demolition, any remaining fire records
draw on the ground.
Incident geometry follows live records, reuses nodes and disappears on cleanup.
It adds no collision and consumes no simulation randomness. Crash aircraft are
kept separate from ordinary traffic, and hiding traffic does not hide disasters.
See [disaster model authoring](../art/disaster-models.md) for masters, export
conventions and source verification.
