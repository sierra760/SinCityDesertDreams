# Included cities

The twelve included cities have 1,033 street identities covering every one of
28,444 nameable road connections. Existing names in Adaven, Bonanza Gap and
Juniper Basin are kept where distinctive; suffix-only repeats are renamed. Other street names draw on each city's setting:

| City | Setting and naming character | Examples | Streets |
| --- | --- | --- | ---: |
| Adaven | Rural Nevada mining and ranching | School Canyon Road, Federal Camp Road, Adaven Road | 16 |
| Aliso Niguel | Southern Orange County coast, canyons and coastal scrub | Pacific Coast Boulevard, Aliso Creek Road, Monarch Beach Drive | 85 |
| Bonanza Gap | Rural Nevada casino and railroad town | Bonanza Boulevard, Washoe Avenue, Federal Station Road | 29 |
| Foothills Ranch | Colorado Front Range and San Gabriel Valley | Front Range Parkway, San Gabriel Canyon Road, Citrus Valley Road | 75 |
| Grant Pass - Soledad | Arizona east of the dam border, Sonora west | Santa Cruz Road, Arizona Avenue; Avenida Sonora, Calzada de la Frontera | 163 |
| Harbor Palms | Long Beach and the South Bay, working harbor and aerospace | Ocean Boulevard, Shoreline Drive, Aviation Boulevard | 79 |
| Juniper Basin | Nevada basin city beside pine-and-juniper uplands | Humboldt Road, Great Basin Avenue, White Pine Boulevard | 103 |
| La Presa | California coast beneath a major reservoir and dam | La Presa Boulevard, Reservoir Parkway, Aqueduct Boulevard | 102 |
| Oro Canyon | Colorado River mining city and scenic desert metropolis | Colorado River Boulevard, Prospector Boulevard, Canyon Rim Drive | 109 |
| Salton Shores | Salton Sea, Imperial Valley and Coachella desert basin | Salton Sea Boulevard, Imperial Valley Road, Dos Palmas Road | 36 |
| Silver Ridge | Hillside mining settlements, ridge roads and mine railways | Silver Ridge Road, Mine Grade Road, Magnolia Canyon Road | 43 |
| Valle del Mar | Coastal California with a L’Enfant-style civic plan | California Avenue, county avenues, numbered and lettered streets | 193 |

Old Bottle becomes **Juniper Basin**, Lawndale becomes **Harbor Palms**, and
Magnolia Township becomes **Silver Ridge**. Valle del Mar and Oro Canyon retain
their geographically fitting names. The classic source filenames remain intact
for provenance and import fixtures; personal saves are unaffected.

Street names follow connected road geometry through bends, bridges and complete
tunnels. Straight arms continue through intersections. Authored street boundaries
in the three native cities are preserved, and unnamed continuations inherit their
nearest existing name. Each city uses a base name only once across street types:
for example, an Aliso Drive rules out a separate Aliso Avenue. English suffixes,
Spanish prefixes, abbreviations and accent variants share this check. The main
road keeps a repeated name; other identities receive unused locally themed names. Arizona/Sonora crossings deliberately change name at the
international border. In Valle del Mar, numbered streets progress west to east,
lettered streets north to south, and county avenues name diagonal or winding axes.
The naming schema covers ordinary road connections; highway signs use named exit
destinations through the existing street-sign system.

All 58 classic labels have been removed from the bundled native saves. Players
can still add their own signs. Nineteen existing 4×4 resort lots receive different
4×4 designs, keeping their original geometry, orientation and service flags. All
ten available designs appear before a repeat is retained; surplus repeats are
spread between designs. The [repeat inventory](../art/bundled-city-casino-repeats.md)
lists every repeated gaming-resort design, including pre-existing neighborhood
resorts, with lot anchors and nearby streets.

The curation preserves raw simulation history, RNG states, treasury, dates,
terrain, service layers and lot boundaries. Resort facility keys and capacities
and their legacy reward records change together. Station names are reconciled
from the new streets before the final native-load check.

`tools/build_bundled_cities.py` imports classic sources and then runs
`tools/curate_bundled_cities.py`. The curation tool can also run alone to apply
`tools/bundled_city_themes.json` to existing native bundles. It works in a private
project copy, validates all candidates before publication, updates provenance,
and writes `docs/art/bundled-city-curation.json` and the repeat inventory. Add
new words to the theme bank if it runs out; there is no generic numbered-name
fallback. It never accesses personal saves or cloud data.

## Water supply

Aliso Niguel, Foothills Ranch, Grant Pass - Soledad, Harbor Palms, Oro Canyon,
Salton Shores and Valle del Mar were built without a water system. La Presa
and Silver Ridge were built with a few pumps on small networks of mains that
left most of each city dry, and with no treatment plant. Adaven, Bonanza Gap
and Juniper Basin were built with pumps enough and mains that reached nearly
all of each city, and with no treatment plant. The water step of
`tools/build_bundled_cities.py` gives each city what is listed for it in
`tools/bundled_city_water.json`: where its pumps, treatment plants and power
lines stand, where its mains run, and which pocket parks give way. The game's
own construction tools place them, with the treasury left as saved and without
a day passing, under existing streets and on ground the city can give up:

- open ground;
- an empty zoned lot, which the facility then takes out of its zone;
- flat, unzoned ground under natural trees, which the tools clear;
- a flat pocket park that the recipe names under `remove_parks`, which is
  bulldozed first. A named park that the recipe then builds nothing on is an
  error, so a mistyped coordinate cannot remove a park.

A recipe that would replace anything else (a building, street, rail, power
line, any other park, a tree on a slope or on a zoned lot), build on water, or
change the terrain, is refused. Streets, subway tunnels and mains that were
already there keep the pieces they were saved with; an old main only gains the
arm that joins it to a new one. Mains are not laid across subway tunnels: the
watered lots above a tunnel carry the water over it. Power lines for the
waterworks do not cross streets. Only what the recipe changes is written into
the shipped file, so the date, treasury, history and saved layout stay as they
were.

Waterworks a city was built with stay where they are, and a recipe lists only
what is added to them. A city file holds the yield of each pump as it was
saved, and the game keeps that figure until the first month passes. La Presa
and Silver Ridge were saved when a pump gave an eighth of what it gives now,
which is why they opened with a water shortage. When the step adds to such a
city it works out the yields of the old pumps again, as it does for the new
ones. A recipe for a city that was built with a water system says so under
`had`, and provenance repeats it.

Adaven, Bonanza Gap and Juniper Basin were saved under the same earlier rule.
Their own pumps are enough and they never showed a water warning, but the
capacity they opened with was about an eighth of what their pumps give.
`tools/build_bundled_cities.py --yields-only` works out the yield of every
pump in the cities listed under `yields` in the recipe file and stores it with
the water capacity that follows. Nothing is built, the step stops if anything
else in a file would change, and provenance records it under `pump_yields`.
The step was run on the three (15, 40 and 93 pumps) before they had recipes,
and their records stand. They have since been given the mains below, and a
city with a recipe has its old pumps' yields worked out by the water step, so
the `yields` list is now empty. The step stays for a city that needs its
yields refreshed and nothing built.

A recipe may list mains alone. The three cities that were built with a working
water system each had a few buildings their mains did not reach: 104 in a
southern district of Adaven, 2 in Bonanza Gap and 23 in Juniper Basin. Their
recipes add no pump, tower or treatment plant, only the mains to those
buildings, and provenance says that their water is still untreated:

| City | Own pumps | Mains added | Buildings reached |
| --- | --- | --- | --- |
| Adaven | 15 | 60 tiles | 104 |
| Bonanza Gap | 40 | 10 tiles | 2 |
| Juniper Basin | 93 | 8 tiles | 23 |

- Adaven's southern district, with a school, a police station, a park and a
  subway station, lay beyond the town's mains. One main runs to it from the
  south end of the town's network over open ground (85,93 to 85,109), and
  short mains under the district's streets reach its blocks and its station.
- Bonanza Gap's Mayor's Residence (90,107) is reached by a main under the
  street beside it, and one pipe tile (63,70) joins the western subway
  station to the main next to it.
- Juniper Basin's row of buildings on the east city limit is reached by three
  pipe tiles under the street at 124,73, the industrial lots north-west of it
  by four at 119,61, and a subway station in the north by one at 93,16.

Sites are chosen in that order of preference, and sparingly:

| City | Pumps | Plants | Tree tiles cleared | Pocket park tiles removed | Empty lots |
| --- | --- | --- | --- | --- | --- |
| Aliso Niguel | 25 | 2 | 6 of 500 flat ones | none | 1, under a power line |
| Foothills Ranch | 31 | 3 | 29 of 655 | 4 of 28 | 1, under a power line |
| Grant Pass - Soledad | 16 | 3 | none | none | none |
| Harbor Palms | 62 | 5 | none | 67 of 134 | 1, under a power line |
| La Presa | 4 added to its own 12 | 3 | none of 70 | 12 of 79 | none |
| Oro Canyon | 23 | 3 | none | none | none |
| Salton Shores | 8 | 1 | none | none | none |
| Silver Ridge | none added to its own 8 | 1 | none of 96 | none of 11 | none |
| Valle del Mar | 41 | 5 | 46 of 93 | none | none |

- Aliso Niguel's two treatment plants stand at the edge of the woods in the
  north-east. One lot in the map corner lies on the city limit between two
  sloped power line tiles, where no pipe can run, and stays dry.
- Foothills Ranch has little open ground, so most of its pumps stand at the
  edges of its woods. Four pocket parks gave way to pumps: the two beside the
  pond in the south-east corner (125,119 and 125,121), one at the west edge
  (5,79) and one at the north edge (23,1).
- Harbor Palms has almost no open ground and no level trees within reach of
  power, so its supply stands on pocket parks. Each park gives up tiles from
  one end and keeps at least a quarter of them, a park of two tiles gives up
  one, and single-tile parks are left alone; 19 of the 38 parks are untouched.
  The five treatment plants stand on the ends of the five largest parks.
- La Presa's four new pumps stand on open ground: two on the west shore of
  the reservoir (66,21 and 70,25), one on the west bank of the river below it
  (94,77) and one beside the old pumps at the pond in the south-west (17,97).
  The city has no open level block large enough for a treatment plant, so the
  three plants stand on pocket parks: one on the park strip in the west
  (15,49), which keeps nine of its thirteen tiles, and two on the large park
  in the south (74,89 and 78,93), which keeps eleven of its nineteen. The
  park tiles beside the subway station there were left alone.
- Silver Ridge needed no new pump. Its own eight give more than the city
  uses in a month without rain once mains join the two old networks and reach
  every district. Its treatment plant stands on open ground east of the town
  center (61,65).
- Valle del Mar's only level blocks large enough for a treatment plant are the
  two groves beside the lake in the central park, which hold all five plants
  and nineteen of the pumps. The trees around the monument, every tree on a
  slope and every pocket park were left standing.
- An empty zoned lot carries power between its neighbors, and one pump in
  each of Aliso Niguel (55,96), Foothills Ranch (97,2) and Harbor Palms
  (105,37) drew its power across such a lot. Each recipe stands one power
  line tile on that lot (56,96; 99,2; 106,37), so the pump keeps its power
  when the lot loses its zoning in the step below.

Before publication each candidate must open exactly as the city the tools
built, show no water warning on opening, and stay supplied through a year that
is run on a private copy and never saved. `--water-only` runs the step alone; a
city that already holds its recipe is left untouched, and one that holds part
of it gets the rest. Provenance records what each city received and how many
tree tiles, pocket park tiles and empty lots it gave up.

## Unbuilt zoned land

The included cities hold no zoned land that is not built on. A player who
wants a city to grow zones the land for it. `tools/build_bundled_cities.py
--dezone-only` opens each city as the game does and uses the player's De-zone
tool on every unbuilt zoned tile, with the treasury put back and without a day
passing. A zoned tile is unbuilt when it holds only what the growth rules let
a lot develop over (`ZoneParams.is_open_ground`): bare ground, rubble, natural
trees or a standalone power line. The rule is the same for every zone,
airport, seaport and farm land included.

- A tile that belongs to a farm parcel is built, whether its field or pasture
  is worked or lies dormant, and keeps its zoning: 289 tiles in Bonanza Gap
  and 544 in Juniper Basin. Farm land outside any parcel was dezoned.
- A tile under a building, facility, street, park or contaminated ground is
  built. A pump or plant that stands on a former lot is as it was.
- Military land is not the De-zone tool's to clear. Adaven and Bonanza Gap
  each have a base of 64 tiles, all of it built on.
- Whatever stands on a dezoned tile stays. The tool itself sweeps rubble away
  with the zoning and redraws the power lines and mains on and beside the
  tile; the step puts the rubble back and keeps every saved piece, so the
  surface and the underground layer are identical before and after.

| City | Tiles | Residential | Commercial | Industrial | Airport | Seaport | Farm |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Adaven | 3 | 1 | | 2 | | | |
| Aliso Niguel | 104 | 92 | 2 | 10 | | | |
| Bonanza Gap | 21 | | | | | | 21 |
| Foothills Ranch | 17 | 15 | 1 | 1 | | | |
| Grant Pass - Soledad | 31 | 11 | 19 | | 1 | | |
| Harbor Palms | 105 | 41 | 22 | 9 | 33 | | |
| Juniper Basin | 18 | 1 | 2 | 1 | 1 | | 13 |
| La Presa | 31 | 21 | 9 | | 1 | | |
| Oro Canyon | 41 | 4 | 6 | | 31 | | |
| Salton Shores | 1 | 1 | | | | | |
| Silver Ridge | 29 | 21 | 2 | 6 | | | |
| Valle del Mar | 26 | 5 | 3 | 4 | 13 | 1 | |

Of the 427 tiles, 224 were bare, 8 held rubble, 121 natural trees and 74 a
power line. Provenance lists each city's tiles by zone and by what stands on
them under `dezoned`.

Only the zoning of those tiles is written into a shipped file, with their
power status: a dezoned tile without a power line no longer carries power
between its neighbors. The step stops if anything else would change, so it
refuses a city in which a building would lose its power or water. That is
why the three pumps named above were given a power line tile first, and why
the step runs after the water step. A second run finds nothing and leaves
every file alone.

## Station names

Rail and subway stations in the included cities carry the automatic names the
game gives them: the street, or the crossing of two streets, that the station
opens onto. `tools/build_bundled_cities.py --stations-only` opens each shipped
city as the game does and stores those names in the file, changing nothing
else. It is the last step, after anything that changes what stands beside a
station. A station a player named keeps its name. A station with no street
within reach of its plaza keeps a name made from its position; La Presa has
one, between a building and the sea.
