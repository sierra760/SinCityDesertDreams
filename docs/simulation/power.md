# Power

## Purpose

The power system decides which tiles receive electricity each month. Power
plants generate a budget measured in tiles; the budget flows through the
electrical network (lines, crossings and developed lots) to every building it
can reach. Networks that cannot cover their load brown out. Plants wear out
after a fixed lifetime and must be replaced.

The system owns the `CONDUCTS_POWER` and `POWERED` bits of the `flags` layer
and the facility records of power plants.

## Inputs

- `building` layer: plant footprints, consumers and conduits.
- `zone` layer: footprint corners, used to find anchors.
- `altitude` layer: ground height at wind turbines.
- `terrain` layer: hydro dams only generate on a waterfall tile.
- `flags` layer: `CONDUCTS_POWER` (rebuilt from the building layer, see rule 1).
- `city.facilities`: plant records (`age_years`).
- `city.funds`, `stats.disasters_enabled`: automatic replacement of a retired
  plant.
- `stats.ordinances[&"energy_conservation"]`, as in force for the month at
  the scheduled pass (ordinances rule 5): stretches every network budget.
- Weather: precipitation and wind speed. Read from a system that exposes
  `precipitation()` and `wind_speed()` (looked up under the keys `environment`,
  `weather`, `disasters`). The environment system rolls both each month
  around the desert seasons (see environment.md); the defaults in the
  parameter table apply only when no such system is loaded.

## Outputs

- `flags` layer: `CONDUCTS_POWER` and `POWERED` bits.
- `stats.power_capacity`: total generation of every plant on the map, in tiles.
- `stats.power_demand`: total load of every consumer on the map, in tiles,
  whether or not it is connected to a plant.
- `stats.unpowered_buildings`: number of consumer buildings (anchors) with no
  powered tile in their footprint.
- `city.facilities[anchor]` for every plant: `key`, `built_day`, `age_years`,
  `capacity` (last computed generation), `warned` (true once the aging notice
  has been given).
- News: `power_shortage` `{unpowered, demand, capacity}` when a network first
  fails to cover its load; `power_restored` `{}` when no network is short any
  more; `plant_aging` `{key, name, anchor, age_years}` once when a plant passes
  `PLANT_WARNING_YEARS`; `plant_retired` `{key, name, anchor}` when a plant is
  torn down; `plant_replaced` `{key, name, anchor, cost}` when the treasury
  pays for a new one in place.
- Notice: `plant_retired` `{key, name, anchor}` (the player must act).
- `ctx.events.mark_dirty` over every retired footprint.

## Timing

- `setup`: rebuild conduction flags for the whole map, register plant records,
  then run a distribution so a loaded city starts with correct service bits.
- Monthly, day 1: rebuild conduction flags for the whole map, register plant
  records, distribute.
- `networks_changed(rect)` (construction, and destruction by disaster, wear or
  retirement): rebuild conduction flags inside `rect`, register plant records,
  and redistribute over the whole map from the generation the month's
  scheduled pass established. No weather is read and nothing is drawn from
  `ctx.rng`: a wind turbine or solar farm keeps the output the scheduled pass
  drew for it, and one built since generates at the month's typical output
  (the middle of its random range) until the next scheduled pass draws its
  own. Fixed-output and hydro plants are recomputed as usual, so a plant built
  or removed changes capacity at once. A shortage that the change itself
  starts or ends is reported.
- Yearly (last day of December): every plant ages one year; warnings,
  retirements and replacements happen here and only here. Loading a city or
  redistributing never ages a plant.

## Rules

Zoned land conducts power even while empty: a line touching any tile of a zoned block powers the whole block, which is what lets a fresh zone develop without lines on every lot.

Standalone power-line tiles can be zoned, rezoned and dezoned without removing
their lines. Buildings replace standalone lines within their footprint at the
normal placement price; neighboring lines reconnect using the existing network
rules. Road, rail and highway crossings and elevated power spans remain occupied
transport tiles. Ordinary terrain, shoreline and protected-land restrictions
still apply. Zoned line tiles can develop into buildings through normal growth.


1. **Conduction.** A tile conducts power when its building is a power line, a
   rail or road or highway piece that carries a line, a bridge, or a
   developed lot (any zone building, construction site, abandoned building,
   plant, civic, utility, transit, port, military, reward or arcology
   building). Roads, rail, highways without a line, trees, parks, rubble and
   empty ground do not conduct. The flag is derived from the building layer
   whenever the system runs. Imported cities also keep the explicit conductive
   links stored in the `.sc2` file's per-tile flag layer, including links across
   open ground or road approaches that cannot be inferred from their visible
   tile IDs. These links survive native saves and expire when their
   building/zone changes or the tile is explicitly cleared. Newly placed
   ordinary roads remain nonconductive. In that flag layer, bit `0x80` marks a
   conductor and `0x40` marks a powered tile.
2. **Consumers.** Every tile of a developed lot that is not a power plant
   draws `LOAD_PER_TILE` units, except agricultural lots, which use their
   archetype load (see Agricultural power below). A 3×3 office draws nine units
   and a 1×1 house draws one. Lines and crossings draw nothing.
3. **Generation.** Each plant anchor contributes the generation for its kind:
   - Fixed plants: `PLANT_OUTPUT[key]` (coal, gas, oil, nuclear, microwave,
     fusion) and `HYDRO_OUTPUT` for a dam standing on a waterfall tile. A dam
     on any other terrain generates nothing.
   - Wind turbine: `floor((ground_height + r) / 2)` where `r` is a random
     integer in `[0, floor(wind / WIND_DIVISOR)]`. Higher, windier sites
     produce more.
   - Solar farm: for each of its `SOLAR_TILES` tiles, `SOLAR_BASE + r` where
     `r` is a random integer in `[0, floor((100 - rain) / SOLAR_RAIN_DIVISOR) - 1]`
     (zero when that range is empty). Rain reduces output.
   The random draws come from `ctx.rng`, once per turbine and once per solar
   tile, in scan order.
4. **Networks.** The map is scanned column by column (x outer, y inner). Each
   plant tile that is not yet part of a network seeds a flood fill through
   conducting tiles using the four cardinal neighbors. The fill order is
   breadth-first from the seed and is the order used in rule 6.
5. **Budget.** A network's capacity is the sum of the generation of the plants
   in it. Its budget is the capacity, plus `floor(capacity / CONSERVATION_BONUS_DIVISOR)`
   when the energy conservation ordinance is on. Its demand is the sum of its
   consumers' loads.
6. **Distribution.** Walk the network in fill order. Plant tiles are always
   powered and cost nothing. A consumer tile is powered only when the remaining
   budget covers its complete `UtilityParams.power_load(id)`; serving it spends
   that full load. Zero-load conduit tiles spend nothing and remain powered
   while the network has positive remaining budget.
   A network whose demand exceeds its budget is short; consumers on it beyond
   the budget brown out in fill order, farthest from the seed last.
7. **Reporting.** Capacity and demand are summed over the whole map (rules 3
   and 2, all plants and all consumers, connected or not). A building counts as
   unpowered when no tile of its footprint is powered. `usage_percent()` is
   `min(100, consumed * 100 / capacity)`, or 100 with no capacity, where
   consumed is the load actually served.
8. **Aging.** At year end every plant record's `age_years` rises by one, except
   `AGELESS_PLANTS` (hydro dams and wind turbines never wear out). When the age
   exceeds `PLANT_WARNING_YEARS` and the record has not warned yet, report
   `plant_aging` and mark it warned. When the age exceeds `PLANT_LIFETIME_YEARS`
   the plant retires:
   - If disasters are disabled and `city.funds` covers the plant's build cost,
     the cost is debited, the age returns to zero, `warned` clears and
     `plant_replaced` is reported. The budget settles the year first, so the
     treasury tested here already holds the year's income.
   - Otherwise the footprint is cleared: rubble on flat tiles, bare ground on
     slopes, power and water service bits cleared, underground pipes kept, the
     record removed, `plant_retired` reported and noticed, and the rect marked
     dirty. Power and then water are redistributed at once as for
     `networks_changed`, so what the plant fed goes dark that day.
9. **Records.** A plant record is created the first time the system sees a
   plant anchor without one (`age_years` 0, `built_day` = current day). Records
   whose anchor no longer holds that plant are removed. Other systems' records
   are never touched.

## Parameters

| Name | Value | Tunes |
|---|---|---|
| `LOAD_PER_TILE` | 1 | Units drawn by one developed tile. |
| `PLANT_OUTPUT` | coal 704, gas 176, oil 768, nuclear 1776, microwave 5680, fusion 8880 | Tiles a whole plant can supply. |
| `HYDRO_OUTPUT` | 40 | Tiles one dam on a waterfall supplies. |
| `WIND_DIVISOR` | 8 | How strongly wind speed raises turbine output. |
| `SOLAR_TILES` | 16 | Collector tiles per solar farm. |
| `SOLAR_BASE` | 5 | Guaranteed output per collector tile. |
| `SOLAR_RAIN_DIVISOR` | 10 | How strongly rain limits the solar bonus. |
| `CONSERVATION_BONUS_DIVISOR` | 12 | Extra budget share from the energy conservation ordinance (one twelfth). |
| `PLANT_WARNING_YEARS` | 48 | Age after which the aging warning is given. |
| `PLANT_LIFETIME_YEARS` | 50 | Age after which a plant retires. |
| `AGELESS_PLANTS` | hydro, wind | Plants that never wear out. |
| `DEFAULT_WIND` | 10 | Wind speed used when no weather system is present (also the seasonal yearly mean). |
| `DEFAULT_RAIN` | 15 | Precipitation used when no weather system is present (also the seasonal yearly mean). |

## Save state

`save()` returns `{"shortage": bool, "consumed": int, "conservation": bool}`.
`conservation` is the energy conservation setting the last scheduled pass
used, so construction after a load redistributes with the same budget as
before it. A save without the field takes it from the restored ordinances.
Plant ages live in `city.facilities` and the service bits in the `flags`
layer, both saved with the city.

## Agricultural power

Agriculture uses `UtilityParams.power_load(id)` per active footprint tile.
Every low-density archetype draws zero power. High-density greenhouse draws
2 units/tile; nursery, dairy, feedlot and market garden draw 1. Prepared and
dormant plots draw zero. Agricultural ground remains olive beneath the lot
and standalone power lines. Distribution requires a full tile load; farm
activation and recovery require full service across the footprint. The
read-only current-capacity preview uses established plant output and cannot
change generation, fuel, facility records, city funds or RNG. Inspect shows
requested total units across actual members and complete supply. Low-density
parcel cells and prepared/dormant cells have zero power load and no outage
marker. See [Agriculture](agriculture.md).


Visitor power demand uses the same accepted overlay in network summaries, preflight
and established allocation. Budget's current-supported forecast does not promise
newly added supply before the next monthly admission. Completed taxable business
survives a service closure; reports neither readmit visitors nor reallocate power.
