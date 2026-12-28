# AMP points, ability tier points, unlock sources and the Primal Matrix (2026-10-28)

Research only. No code or data changed. It checks the owner-supplied sources against the client tables we
extract, the vendor reference data, and our server code, and it lists what the owner has to decide.

## 0. Summary

* **Levels 1 to 15 (1.0 scope).** Our AMP power and ability (tier) point grants follow the client's own tables.
  Ability points: 0 at levels 1 to 9, then 1 per level from level 10 (6 at level 15). AMP power: 0 below level 10,
  then 7 at level 10 and 1 more per level (12 at level 15). The only source that disagrees (the IGN leveling prose)
  does not match its own chart, so it does not overturn the table. No change is needed for 1.0. One stale fallback
  constant is noted in section 5. Settling levels 1 to 9 for good needs a retail capture (section 4).
* **Biggest differences.** Totals at level 50: the owner's posts quote 48 ability points and about 57 AMP power;
  the client table gives 41 and 47. Node count: the posts say 444; the client matrix table has 136 node rows and
  460 allocation slots. Prime level caps: three dungeons (Gauntlet, Evil from the Ether, Fragment Zero) are capped at
  15 in the client, not 9.
* **Client data for the matrix.** The client holds the full matrix graph (136 nodes, 74 reward rows), four essence
  currencies held account-wide, a Heroism property (+25 on each reward), prime-level tables (550 per prime level),
  and the matrix AMP and ability rewards (9 nodes each per class). Our server implements none of the matrix, no
  heroism, and no prime stat scaling.
* **Extra unlock sources.** The guide's numbers (400 and 320 Elder Gems, 300,000 and 200,000 renown, 5,000 and 10,000
  and 4,000 and 4,000 and 8,000 prestige, path items at 1 silver) match the archived vendor stock we hold. Those
  archives were last seen in Drop 5, so the prices match across the two eras we can compare, but the guide is Drop 4.
  The grant path exists (section 3.2), but we did not trace whether each vendor item reaches it.

## 1. Sources and eras

| Ref | Source | Date | Era | Use here |
|---|---|---|---|---|
| S1 | "Primal Matrix Update - The Truth", a community post on the WildStar subreddit (post 5xjohb) | March 2017 | Final live game | Matrix design, AMP and ability totals, prime levels, heroism |
| S2 | "Ability Tier Point Unlocks and AMP Power Upgrades", a guide supplied by the owner (site not given) | Undated; written 2014-2015 | Drop 4 (before Reloaded) | Extra unlock items, vendors, costs and requirements |
| S3 | IGN WildStar wiki, Leveling Guide (crawl copy taken for this review) | Undated | Not stated | Per-bracket unlock prose and chart |
| S4 | Vendor reference data in `apps/bezgelor_data/priv/data/vendor_inventories.json`, from archived Jabbithole vendor pages | Snapshots 2024 to 2025 | "Last seen in Drop 5" per the page | Vendor stock and prices |
| S5 | Client tables from the owner's client (`XpPerLevel`, `GameFormula`, `PrimalMatrixNode`, `PrimalMatrixReward`, `VeteranTier`, `World`, `CurrencyType`, `AccountCurrencyType`, `UnitProperty2`, `ResourceConversion`, and the English text table) | Local extract, build not recorded | The build we run | The reference the server reads |
| S6 | Existing note `docs/research/2026-10-11-amps.md` | 2026-10-11 | Our work | AMP and tier formulas, already cross-checked |

Client build: the client tables do not carry a version here. The note treats them as the final build, as the
project does.

## 2. AMP points and ability (tier) points

Legend: **M** matches, **D** differs (both values given), **N** in client data but not implemented,
**X** not in client data (or not located), **E** era mismatch.

| # | Fact | Source | Our value and code | Client data | Class |
|---|---|---|---|---|---|
| 2.1 | Ability points at level 50, before the matrix: 48 | S1 | 41. `Abilities.tier_points/1` sums `abilityPointsPerLevel` (`XpPerLevel`): 1 per level from 10 to 50 | Same table | **D** (48 vs 41) |
| 2.2 | AMP power at level 50, before the matrix: about 57 | S1 | 47. `Abilities.amp_power/2` (`abilities.ex`): `GameFormula` 942, start 10, base 7, plus 1 per level | Same formula | **D** (57 vs 47) |
| 2.3 | One AMP power and one ability point per level | S3 prose | Ability points: 0 at levels 1 to 9, 1 per level from 10. AMP power: 0 below 10 | `XpPerLevel` gives 0 at 1 to 9; `GameFormula` 942 starts at 10 | **D** for levels 1 to 9 (prose says every level; table says from 10) |
| 2.4 | Matrix adds 9 AMP and 9 ability points | S1 | Not wired. The portal's bonus fields (`bonus_tier_points`, bonus power) exist, but no matrix feeds them | 9 nodes per class carry the +1 AMP reward and 9 the +1 ability reward (section 3) | **N** |
| 2.5 | Tier points by level: 6 at level 15 | S6 | 6 | Same | **M** |
| 2.6 | AMP power by level: 12 at 15, 47 at 50 | S6 | 12 and 47 | Same | **M** |
| 2.7 | Elder-Gem-era AMP and tier costs | S2 | See section 3 | Section 3 | see 3 |

Notes on 2.1 and 2.2. The owner's posts quote the baseline without giving its source. The client table
gives 41 and 47 at level 50 for the build we run. The table also keeps one tier point per level above 50 (51 and
later), so the table is not capped at 50 and its rows above 50 carry a different scale (5 per level from level 80).
The two numbers can only be reconciled by a capture or a patch note we do not hold.

## 3. Extra unlock items, vendors and the matrix

### 3.1 Unlock items (S2 against S4 and S5)

| # | Fact (S2 unless stated) | Our reference data | Class |
|---|---|---|---|
| 3.1.1 | Tier point for 400 Elder Gems; AMP upgrade for 320 Elder Gems | Merchant Viktosak (creature 55031) and Merchant Gigax (55030) sell "Ability Tier Point Unlock" at 400 (currency 3) and "AMP Power Upgrade" at 320. Supplier Bohdana (70007) lists the same two, at the same prices | **M** (numbers); **E** (the prices are on Drop 5 snapshots, the guide is Drop 4) |
| 3.1.2 | Renowned tier point 300,000 renown; Renowned AMP 200,000 renown | Agent Tetch (40534) and Sergeant Syrrus (51882): "Renowned Ability Tier Point Unlock" 300,000 (currency 2), "Renowned AMP Power Upgrade" 200,000 | **M** |
| 3.1.3 | Adventurer's tier point and Shiphand's AMP obtained from adventures or shiphands (gold plus renown rewards) | Tetch and Syrrus sell "Adventurer's Ability Tier Point Unlock" for 1,000,000 credits and "Shiphand's AMP Power Upgrade" for 750,000 credits; Dealer Abaro (69997) also sells the Shiphand's item | **D** (the guide describes a reward; the data gives a credit price. Both may be true at different eras) |
| 3.1.4 | Prestige: tier point 5,000 once and 10,000 unlimited; AMP 4,000, 4,000 and 8,000 | Shale the Shatterer (53416), Gazz the Tricky (54714), Orelius (54715), Icy Kess (54716) sell "Prestigious Ability Tier Point Unlock 1" (5,000) and "2" (10,000), and "Prestigious AMP Power Upgrade 1" and "2" (4,000 each) and "3" (8,000) | **M** |
| 3.1.5 | Named prestige vendors: Clayre (Thayd), Phenoxia (Illium), Icy Kess, Shale, Orelius, Gazz | All present in reference stock (creatures 54621, 54623, 54716, 53416, 54715, 54714) | **M** |
| 3.1.6 | Prestige vendors also sell single AMPs | Clayre and Phenoxia sell about 60 single AMPs, each at 100 to 175 prestige (not in S2) | New fact, **X** in S2 |
| 3.1.7 | Path advancement: tier point at path level 30, AMP upgrade at path level 15; 1 silver each; "Path Hoard-O-Tron 4000" vendors | Two "Path Hoard-O-Tron 4000" stock lists (creatures 65986, 66022) sell path tier and AMP items at 100 credits (1 silver). Level gates not checked | **M** (price); level gates **X** |
| 3.1.8 | Daily reputation at Beloved (50 gold each) for tier and AMP items at named vendors | Not checked. The reputation vendors were not traced | **X** |
| 3.1.9 | Veteran dungeon gold (tier item for Skullcano and Sanctuary; AMP item for Stormtalon and Kel Voreth) | Not checked | **X** |
| 3.1.10 | Elder Gems are the currency that buys these items, and they were replaced in Reloaded (owner's note) | Elder Gems exist as currency 3 ("Elder Gem"). English text 303618 reads "Elder Gems are acquired using Elder Points earned at level cap". Nothing in our data shows a replacement | **E**, open: the client still has the currency; the replacement claim is not settled here |

Action-set unlocks are also sold at 450 and 525 Elder Gems (Viktosak and Gigax). S2 does not mention them.

### 3.2 Item grants, currencies and what the server does

* Currency ids: renown 2, Elder Gems 3, prestige 5 are named in `apps/bezgelor_world/lib/bezgelor_world/economy_events.ex`
  (lines 37 to 40). Prestige and renown entitlement rows are explicitly not applied
  (`account/entitlement_effects.ex`, lines 15 to 16).
* Grant effects exist: `GiveAbilityPointsToPlayer` (0x4E) gives tier points and `UnlockInlaidAugment` (0x7F)
  unlocks an AMP (`spell/caster.ex`, lines 2536 to 2537; `zone/spec_hooks.ex`, lines 411 to 430). We did not trace
  whether each vendor item carries one of these effects, so vendor purchases of tier and AMP items are **not verified**.
* Vendor stock is served from `vendor_inventories.json` when present (`bezgelor_data/data_dir.ex`) and from the rule-built
  `vendor_stock.json` otherwise.

### 3.3 Primal Matrix (S1 against S5 and our code)

| # | Fact (S1) | Client data | Our code | Class |
|---|---|---|---|---|
| 3.3.1 | Unlock at level 50 on any character | Not located. The level 50 rows of `LevelUpUnlock` list "Prime Dungeons", "Prime Expeditions", "Arenas", "Warplots" and others, but no matrix row | None | **X** (not located) |
| 3.3.2 | Essence is account-wide | `AccountCurrencyType` 15 to 18 are "Crimson", "Cobalt", "Viridian" and "Violet" Essence. `CurrencyType` 11 to 14 are the same four with no cap | None | **M** in data (red, blue, green and purple are our mapping of the names); **N** |
| 3.3.3 | Node count 444 | `PrimalMatrixNode`: 136 rows (96 of type 0, 16 of type 1, 24 of type 2). Allocation slots (sum of `maxAllocations`): 460 | None | **D** (444 vs 136 nodes, 460 slots) |
| 3.3.4 | Common nodes are stat nodes; rare nodes move between clusters, give AMP or ability points, and two grant skills | The 18 nodes that hold the reward rows of kind 3 and kind 2 (9 each per class; we read them as AMP and ability points, the enum names are not in the table) are all of node type 2. 36 reward rows are of kind 4 and carry a Spell4 id (skills). Stat rewards are the other rows. This is our reading of the table, not a labelled field | None | **M** (derived reading, not a labelled field) |
| 3.3.5 | 25 heroism per node; total 444 times 25 = 11,100 | Every reward row carries Heroism (property 153, "Heroism") at +25. Per node that gives 3,400; per allocation slot 11,500 | None. No heroism stat is read anywhere in our code | **D** on the total; value 25 **M** |
| 3.3.6 | Prime levels: Coldblood Citadel 0 to 15; Stormtalon's Lair 0 to 15; Ruins of Kel Voreth 0 to 15 | World 3522 (Coldblood Citadel), 382 (Stormtalon's Lair), 1336 (Kel Voreth): `primeLevelMax` 15 | `Rules.max_prime_level/1` reads `primeLevelMax` and caps the setting | **M** |
| 3.3.7 | Prime levels: The Gauntlet, Evil from the Ether and Fragment Zero 0 to 9 | Worlds 2183, 3404 and 3180: `primeLevelMax` 15 | Same cap, so 15 | **D** (9 vs 15) |
| 3.3.8 | Recommended heroism 550 per prime level | `VeteranTier`: 550 per prime level (prime 1 = 550, prime 2 = 1,100, prime 15 = 8,250). The field is `unitPropertyOverrideMenace`, which points at property 173 ("Menace"), not Heroism | Not read; `VeteranTier` is not used by server code | **M** in number; **D** in name (Menace versus Heroism, unresolved); **N** |
| 3.3.9 | Enemy health and damage about 20 percent per prime level, multiplicative | Not located in `VeteranTier` (which holds only the override) or in the formulas searched by name | None | **X** |
| 3.3.10 | Common essence rewards +10 percent (additive) at prime | Not located | None | **X** |
| 3.3.11 | Heroism below the recommended value: about +20 percent damage taken and -5.5 percent damage dealt at -550; over 30 percent and -12 percent at -1,100 | Not located | None | **X** |
| 3.3.12 | Drusera's Gift multiplies common essence (5x) | Not located; the name appears only in boss text | None | **X** |
| 3.3.13 | Service tokens convert common to rare essence (375 tokens for one day) | `ServiceToken` is currency 9. `ResourceConversion` has 90 rows (types 0 to 4). The essence pairs are not traced | Not implemented | **N** (partly; the pairs need tracing) |
| 3.3.14 | Omnibits capped at 120 a week (360 with a subscription) | `OmniBits` is account currency 6. No weekly cap found | None | **X** |
| 3.3.15 | 270 days to finish with a subscription (405 without) | Derived from 3.3.13 and 3.3.14, not in client data | None | **X** |
| 3.3.16 | Matrix stats are not reduced by level scaling | Not in client data (a design statement in S1) | None | **X** |
| 3.3.17 | Client matrix window and its server messages (save, conversion, 0x6DF update) | The client's `PrimalMatrix` addon (`docs/community/lua-api/addons/PrimalMatrix.md`) expects an unnamed message 0x6DF | No such opcode in `bezgelor_protocol/opcode/table.ex`; no matrix handler | **N** |

**Update, 2026-12-28 (#3273).** The board itself is built (`BezgelorData.PrimalMatrix`, `Zone.SpecHooks`): rows
3.3.1, 3.3.2, 3.3.4, 3.3.5 (the property, not what it is compared with) and 3.3.16, and the save and update messages
of 3.3.17. Read against the client's own code, two rows above change:

* 3.3.3 is no difference. The 16 nodes of type 1 are the middles of the clusters, which the client only draws; the
  other 120 can be bought 444 times in all, the post's number (460 less those 16).
* 3.3.5 follows: 444 times 25 is 11,100 Heroism, the post's total.

Kind 2 is an ability point and kind 3 an AMP point (the client's CodeEnumPrimalMatrixRewardType, 0x140c33d50). The
essence exchange, the prime levels and what Heroism does are still not built.

Note on 3.3.8: the post calls the 550 figure "recommended heroism" and the table calls the same number a Menace
override. Which stat the matrix and the prime level compare against is not settled by what we hold.

## 4. What settles the open points

* Levels 1 to 9. A capture of the ability point and AMP power packets (ServerAbilityPoints 0x169 and the AMP
  packets) across levels 1 to 10 on the final build would settle section 2.3. The IGN prose is not enough.
* Totals at 50 (41 and 47 against 48 and about 57). A capture at level 50, or a patch note listing the sources.
* The matrix graph. The client tables give the nodes and rewards. The rules that are not in the tables (the heroism
  penalties, the prime percentages, the essence drop rules, the token conversion pairs) need a patch note or a
  recording.
* Prime percentages and Menace. A recording of a prime run, read against the client's stat values, would show
  which stat the 550 applies to.

## 5. 1.0 verdict and fixes

* **Ability points, levels 1 to 15: right by the client tables.** Our grant is `Abilities.tier_points/1` over
  `XpPerLevel`. Nothing to change for 1.0.
* **AMP power, levels 1 to 15: right by the client tables.** Our formula is `Abilities.amp_power/2` over
  `GameFormula` 942. Nothing to change for 1.0.
* **Fix (small):** `apps/bezgelor_data/lib/bezgelor_data/abilities.ex`, line 42, `@amp_base_power 4`. The client row
  (`GameFormula` 942, `dataint01`) is 7, and the research note of 2026-10-11 uses 7. The constant is only the fallback
  when the row is missing, so it has no effect today. Set it to 7 so the fallback agrees with the table.
* Everything else (the matrix, heroism, prime scaling, the extra unlock vendors, the matrix totals) is post-1.0.

## 6. Decisions for the owner

Each item below is a choice, not a decision. The "faithful" option copies the final build; the "adjusted" option
changes it, and the note says what that would mean.

1. **Matrix unlock at level 50 on any character.** Faithful: unlock at 50 on every character. Adjusted: unlock per
   account after one character reaches 50, or at another level.
2. **Essence held account-wide.** Faithful: as in the client (`AccountCurrencyType` 15 to 18). Adjusted: per character,
   which removes the account-wide grind but needs a new store.
3. **Time-gated rare essence (rotating dailies only).** Faithful: rare essence only from dailies. Adjusted: allow rare
   essence from other content, or drop the daily gate.
4. **Real-money conversion via service tokens.** Faithful: the client's service-token conversion. Adjusted: no purchase
   path, or conversions for in-game currency only. This is a product and licensing choice as well as a design one.
5. **Matrix power ignores level scaling.** Faithful: matrix stats apply at any level (low-level characters near the
   cap). Adjusted: scale matrix stats with level, or cap them below the cap.
6. **Heroism gates and penalties.** Faithful: heroism is a gate with the penalty curve from S1 (not yet verified in the
   client). Adjusted: keep the gate and drop the penalties, or drop heroism altogether.
7. **Prime scaling (20 percent per prime level, 10 percent essence bonus).** Faithful: as S1. Adjusted: use the client's
   `VeteranTier` value (550 per level) as the only scale, or a smaller per-level rule.
8. **Omnibit weekly caps (120, 360 with a subscription).** Faithful: as S1. Adjusted: no cap, or a cap decided by us.
9. **Drusera's Gift catch-up.** Faithful: the 5x multiplier (unverified). Adjusted: a smaller or flat catch-up.
10. **Extra unlock items (Elder Gems, renown, prestige, path items).** Faithful to Drop 4: offer them as the guide
    describes. Faithful to the final client: offer the Elder Gem and prestige items as the vendor data shows, which
    matches the guide's numbers. Adjusted: grant the same tier and AMP unlocks through a different route, or leave them out.
11. **AMP and tier totals at 50.** Faithful: keep the client table (41 and 47). Adjusted: adopt the quoted totals
    (48 and about 57), which needs a source we do not hold.
12. **Vendor reference data.** `vendor_inventories.json` stores whole item lists and prices copied from archived
    third-party pages. Our rule (`docs/community/ground-truth.md`: "store no copies") points the other way. Options:
    keep it as reference data with an owner decision on the rule; reduce it to citations and the facts that matter; or
    serve only `vendor_stock.json`, which the public repository already ships. This is a data-rights decision, and it is
    the most urgent one in this note.

## 7. Proposed rows for the source table in `docs/community/ground-truth.md`

Not applied here. The owner or the docs change should add these to the table. Columns match the existing table.

| Source | Era | What it can settle | How far to trust it |
|---|---|---|---|
| Community post "Primal Matrix Update - The Truth" (March 2017) | Final live game | The matrix design: essence types, node structure, prime levels, heroism rules, token conversion | A player's summary of a patch. Matrix node counts and totals do not match the client table; penalties and percentages are not in the client table |
| Owner-supplied guide on extra AMP and tier unlocks (2014-2015, no site given) | Drop 4 (before Reloaded) | Named extra unlock vendors, prices and currencies | Prices match Drop 5 vendor data; the era differs. Read as Drop 4 |
| IGN WildStar wiki, Leveling Guide (undated crawl) | Not stated | Qualitative unlock brackets | Its prose and its chart disagree, so it does not settle unit counts |
| Archived Jabbithole vendor pages (snapshots 2024 to 2025, last seen in Drop 5) | Drop 5 | Vendor stock and prices for the unlock items | Facts only. The stock lists are copies (decision 12) |
