# Budget

## Purpose

The budget system keeps the city's books. Income and expenses accrue during
the year and are settled against the treasury once, at the January budget
review. It also runs the bond market (borrowing and repayment), moves the
prime rate, and decides when the city is in fiscal crisis or bankrupt.

## Inputs

- `city.building` and `city.zone`: the developed zone buildings that are
  assessed for property tax, the civic buildings whose upkeep is charged, and
  the network tiles whose maintenance is charged when no wear system answers.
- `city.funds`: the treasury.
- `stats.tax_residential`, `stats.tax_commercial`, `stats.tax_industrial`:
  tax rates in percent, set by the player.
- `stats.funding`: per-service funding percentages (police, fire, health,
  schools, colleges, roads, highways, bridges, rail, subway, tunnels).
- `stats.bonds`: outstanding bonds, oldest first.
- `stats.prime_rate`, `stats.economy_phase`: the national lending climate.
- `stats.auto_budget`: whether the player has delegated the review.
- The ordinance system (`ctx.system(&"ordinances")`), when present, answers
  `yearly_totals()` with the fees and costs of the enabled ordinances.
- The transport system (`ctx.system(&"transport")`), when present, answers
  `monthly_ridership()` with the number of fares collected this month.
- The wear system (`ctx.system(&"wear")`), when present, answers
  `maintenance_cost(category)` with the yearly upkeep in dollars, at full
  funding, of one transport category.

## Outputs

- `stats.ledger`: year-to-date dollars per account (see Rules 1 and 2).
- `stats.last_year_ledger`: the ledger of the year most recently settled.
- `stats.city_value`: the assessed value of everything the city has built,
  used for credit.
- `stats.bonds`: updated on issue, repayment and every settlement.
- `stats.prime_rate`: drifts once a year.
- `stats.auto_budget`: cleared by a fiscal crisis.
- `stats.bankrupt`: set when the treasury collapses.
- `city.funds`: changed only at settlement and by bond transactions.
- Events: news `&"treasury_deficit"` (first settlement that leaves the
  treasury negative), notice `&"fiscal_crisis"` `{funds, year, net, interest}`
  (same moment, and again with `count` years every `DEFICIT_REMINDER_YEARS`
  while the books keep closing below zero),
  notice and news `&"bankruptcy"` (once, when the city goes bankrupt), news
  `&"bond_issued"` `{amount, rate}` for every bond issued, and news
  `&"tax_change"` `{count, family, previous}` on the first booking day after
  the player changes a tax rate (the first changed family, residential first).
  The industrial rate is the share-weighted mean of the sector rates
  (economy rule 4.6) and so also moves when sector shares shift; the economy
  hands those points over (`take_industrial_share_drift`) and they are folded
  into the rate last reported, never reported as a change.
  The rates last reported are saved, so a reload repeats nothing.

## Timing

- Daily: note the day's tax rates, service funding and enabled ordinances
  (rule 2a).
- Scheduled day 18 of every month: accrue one month of every account.
- Yearly (last day of December, before the review): settle, copy the books,
  age the bonds, move the prime rate, check for crisis and bankruptcy.
- `networks_changed`: nothing; assessments are re-counted at the next accrual.

## Rules

1. **Accounts.** The ledger has income accounts `taxes_residential`,
   `taxes_commercial`, `taxes_industrial`, `taxes_agricultural`, `transit_fares`,
   `ordinance_income` and `neighbor_trade` (the last is written by the
   neighbor system and may be negative), and expense accounts
   `ordinance_cost`, `police`, `fire`, `health`, `education`, `transport`,
   `bond_interest` and `other`. Every account is stored in whole dollars,
   truncated toward zero. Income accounts add to the settlement; expense
   accounts subtract.
2. **Monthly accrual.** On day 18 each account earns one twelfth of its
   yearly amount at the settings in force over the month just kept (rule 2a).
   Fractions carry over inside the system, so twelve months at a steady rate
   always add up to the yearly amount.

   2a. **The month's settings.** The system keeps the settings of the last
   `DAYS_PER_MONTH` days: the residential, commercial, industrial and
   agricultural rates, the eleven sector rates, the funding of police, fire,
   health, schools and colleges, and which ordinances are enabled. A tax is
   booked at the mean of its daily rates, service upkeep at the mean of its
   daily funding, and each ordinance for the share of days it was enabled.
   Income rounds down and costs round up, so a setting held for one day earns
   or saves one day's worth and a month of unchanged settings books exactly
   the amount of the settings themselves. The same days answer the readers
   that feel the settings: `month_tax_pressure(family)` (zone demand: the mean
   of each day's pressure at that day's felt rate), `month_agricultural_pressure()`,
   `month_vote_tax_weight()` (the March vote), `month_sector_rate(sector)`
   (sector weights) and `month_funding(service)` (service strength and
   places). A rate held for a few days therefore moves demand, approval and
   service by those few days' share and never by more than holding the same
   average all month. What an ordinance does beyond its money is switched,
   not shared out: `month_ordinance(key)` answers that an ordinance is in
   force for the month when it was enabled on more than half of the kept
   days, and the systems that feel it ask that on their own scheduled days
   (ordinances rule 5). An ordinance enabled only for the day its effect is
   worked out is billed for the day and does nothing; one disabled only for
   that day is spared a day's bill and goes on working. When the industrial
   rate moves with sector shares (economy rule 4.6) every kept day moves with
   it. Year-end estimates and the advisors use the current settings.
   Transport funding is read on day 18 by both the bill and the wear it buys
   and is not kept by day; visitor taxes are booked at the rates that shaped
   the month's visits (see below).
3. **Property tax.** Every developed zone building is assessed at
   `zone_value(category, footprint) × stage_multiplier(stage)`, where the
   footprint is 1, 2 or 3 tiles on a side and the stage is the building's
   position within its footprint group (1 for the plainest, up to
   `STAGES_PER_FOOTPRINT`). Resorts have no residential or commercial property assessment.
   Despicable's retains its ordinary commercial assessment. Yearly tax for a category is the summed assessment
   times that category's rate, divided by 100. Construction sites, abandoned
   buildings and rubble are not assessed.
4. **Service upkeep.** Each police station, fire station, hospital, school and
   college costs its `SERVICE_UPKEEP` per year, scaled by that service's
   funding percentage. Schools and colleges share the `education` account.
5. **Transport upkeep.** Roads, highways, bridges, rail, subway and tunnels
   are charged per tile per year at `TRANSPORT_UPKEEP_CENTS`, scaled by the
   category's funding percentage. When a wear system is present its
   `maintenance_cost(category)` replaces the per-tile count so that both
   systems see the same bill. Level crossings count as roads; rail under a
   power line counts as rail; ramps and interchanges count as highways;
   subway portals count as rail and subway stations as subway. Underground
   subway tunnels are billed only when the wear system reports them.
6. **Transit fares.** When the transport system reports a monthly ridership,
   every rider pays `FARE_CENTS`.
7. **Ordinances.** The ordinance system's `yearly_totals()` supplies the
   yearly fee income and program cost of the enabled ordinances. One twelfth
   of each is booked every month.
8. **Bond interest.** Every outstanding bond accrues
   `principal × rate / 100 / 12` each month into `bond_interest`.
9. **Settlement.** On the last day of December the treasury changes by the
   sum of the income accounts minus the sum of the expense accounts. The
   ledger is copied to `last_year_ledger` and cleared. Every bond gains one
   year of age. The simulation then pauses for the review; when
   `stats.auto_budget` is set the review needs no attention and the settings
   simply carry over.
10. **Prime rate.** After settlement the prime rate moves by one point toward
    the direction the national economy pulls: a recession (phase 0) lowers
    it, a boom (phase 3) raises it, and the middle phases move it down, up
    or not at all, chosen at random. It stays inside `PRIME_MIN..PRIME_MAX`.
11. **Borrowing.** A bond may be issued for any amount from `BOND_MIN` to
    `BOND_MAX` while fewer than `MAX_BONDS` are outstanding, the credit index
    counted with the new bond stays below `CREDIT_LIMIT`, and the yearly
    interest on every bond, the new one included, stays within
    `INTEREST_SHARE` percent of the city's yearly income. That income is the
    estimate of rule 15, except that taxes and ordinances count at the lower
    of today's setting and the month's mean, so a rate raised for a minute
    does not buy a larger loan. Whatever a city earns or is worth it may owe
    `STARTER_DEBT` in all, so a new city can take a first loan. A refusal
    names the reason and the largest bond the bank would write. The loan a
    secret code gives is not the bank's and skips these checks. The credit
    index is
    `total_debt × DEBT_WEIGHT / (city_value + 1)`, where city value is the
    summed construction cost of every network tile, plant, civic building,
    utility, transit building, port piece, reward and arcology. The bond's
    rate is `prime_rate + credit_index + 1` percent, with the index of the
    debt already there, and never changes once issued. The principal is added to the treasury immediately.
12. **Repayment.** Only the oldest bond can be repaid, and only when the
    treasury holds at least its principal. The principal leaves the treasury
    at once; interest already booked this year stays booked.
13. **Fiscal crisis.** When a settlement leaves the treasury below zero the
    city is in fiscal crisis: auto-budget is switched off, the player is
    notified, and the newspaper reports the deficit. While each following
    settlement also ends below zero the notice returns every
    `DEFICIT_REMINDER_YEARS` years, and the footer shows "Treasury below
    zero" throughout. Nothing that costs money can be built or cleared below
    zero; taxes, funding and ordinances stay open to change. The Budget
    window and the Finance advisor say so, and say when interest alone is
    more than the city earns.
14. **Bankruptcy.** When the treasury is below `BANKRUPTCY_FUNDS` at a
    settlement or at a monthly accrual, `stats.bankrupt` becomes true and the
    player is notified once. The books keep running so the review can still
    show the damage. When a later check finds the treasury back at or above
    `BANKRUPTCY_FUNDS`, the flag clears and a further collapse notifies again.
15. **Estimates.** `estimated_income()` and `estimated_expenses()` are twelve
    months at the current settings and counts, computed on demand, so the
    budget window updates as the player drags a slider. The map survey behind
    them (assessed value, service buildings, transport tiles) is reused while
    the building and zone layers are unchanged, so several estimates per
    slider tick cost one survey.

## Parameters

| Name | Tunes |
|---|---|
| `ZONE_VALUE` | assessed base value of a zone building by category and footprint |
| `STAGE_MULTIPLIER` | how much each development stage adds to the base value |
| `STAGES_PER_FOOTPRINT` | number of stages a footprint group is divided into |
| `SERVICE_UPKEEP` | yearly dollars per police/fire/hospital/school/college at full funding |
| `TRANSPORT_UPKEEP_CENTS` | yearly cents per tile for each transport category at full funding |
| `FARE_CENTS` | cents earned per transit rider |
| `BOND_MIN`, `BOND_MAX`, `BOND_DEFAULT` | allowed bond sizes |
| `MAX_BONDS` | how many bonds may be outstanding at once |
| `DEBT_WEIGHT` | how strongly existing debt raises the credit index |
| `CREDIT_LIMIT` | credit index at which the bank refuses to lend |
| `INTEREST_SHARE` | percent of yearly income the interest on all bonds may take |
| `STARTER_DEBT` | total debt allowed whatever the city earns or is worth |
| `DEFICIT_REMINDER_YEARS` | years between notices while the treasury stays below zero |
| `PRIME_MIN`, `PRIME_MAX` | range of the prime rate |
| `BANKRUPTCY_FUNDS` | treasury level below which the city is bankrupt |

## Save state

`save()` stores the exact per-account year-to-date amount (in twelfths of a
yearly cent, so a city loaded mid-year books exactly what it would have
booked), the year of the last settlement, and the crisis flags
(`deficit_reported`, `bankruptcy_reported`), with `deficit_years`, the years in
a row closed below zero (1 for an older save that is in a crisis). While any kept day differs from
the current settings it also stores `month_days`, the kept days in order. A
save without it (every older save, and any month with no change) is a month
at its saved settings: `load()` fills the kept days from the restored
settings at once, so a setting changed after the load counts from its own
day like any other change. Only a new city that has not run a day keeps no
days; its first day's settings stand for the days before it.
`stats.ledger`, `stats.last_year_ledger`, `stats.bonds`, `stats.prime_rate`,
`stats.city_value`, `stats.auto_budget` and `stats.bankrupt` are saved with
`CityStats`.

## Independent agricultural tax

`CityStats.tax_agricultural` starts at 7%, clamps to 0–20%, and has its own
Agriculture row in Budget. Changing it leaves the three RCI rates and all
industry-sector rates alone. Active agricultural jobs assess $100 each;
prepared and dormant farms assess zero. The annual agricultural tax is
`active_jobs * 100 * tax_agricultural / 100`, accrued through the existing
monthly twelfths and year-end settlement rules under `taxes_agricultural`.
Budget lists this income account independently, and Graphs offers its history.
The agricultural rate also feeds the existing tax-pressure curve for its own
demand; it does not replace any RCI tax or demand component.
See [Agriculture](agriculture.md).

## Visitor taxes

`taxes_occupancy` and `taxes_gaming` are separate income accounts. The controls
are **Occupancy tax %** and **Gaming revenue tax %**, each 0–20 in one-point
steps, default 7. Day 17 computes completed visitor business; day 18 books its
bases exactly once at the rates recorded with that business on day 17, the rates
that shaped its demand; older saved pending business uses the rates in force. The base is $1 lodging per average guest
month and $0.50 gaming per visitor month after payouts, weighted by immutable
venue-tier and visitor-segment factors. These business bases
are not treasury credits. Annual settlement credits the taxes with the other
accounts. Exact cent numerators use denominator10,000; tax conversion retains both
twelfth-cent carry and a saved0–999,999subunit residue per tax through settlement.
Historical booking rates and opening/closing residue are proved from retained
per-segment activity. Legacy profiles retain their original quantum checks. Same-period
reload/review cannot credit again. Demolition does not erase completed income.

Estimated books project the exact integer turnover mix for twelve months at
fixed current settings and rates. Derived bounded caches avoid repeating that
projection on ordinary reads. Future service, access and demand changes can
change realized income;
year-to-date and previous-year books contain actual accruals. Estimates do not
admit guests, change period guards or mutate books. Mayor gambling transactions
remain in their own casino ledger. See [Tourism](tourism.md).
