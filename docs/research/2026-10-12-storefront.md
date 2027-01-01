# Storefront, reward tracks, daily login and the 2-Step Verification reward (2026-10-12)

Master plan Wave D: "storefront and reward track (F6)", decision 3 ("Economy": a toggle,
`config :bezgelor_world, :storefront_mode`, default **paid**, currency by GM command, service tokens
the same). GitHub #119 (the 2-Step Verification reward). This builds on the account layer
(`docs/research/2026-10-11-appearance.md`): account currencies, entitlements, account items.

Every source below is labelled **reference** (a client table, the decompiled client, the client's Lua
or a retail record), **derived** (worked out from those) or **guess** (our choice; each is also in
`docs/design/designed-values.md`, "Storefront, reward tracks and daily login").

## What the client has, and what it lacks

| Question | Answer | Source |
|---|---|---|
| Does the client data have offers or prices? | **No.** `StoreDisplayInfo` (1,023 preview models), `StoreKeyword` (search words), `StoreLink` (20 deep-link ids) and `AccountItem` (2,219 things a purchase grants) are all there is. NexusForever keeps offers in its world database, which is empty. | tables; NF `Storefront/*` | reference |
| What can an offer grant? | An `AccountItem` row: an Item2 (2,121 rows: 556 decor, 287 mounts + 347 mount flair, 287 costume pieces, 158 costume kits, 97 pets, 74 titles, 68 dyes ...), an entitlement (51), an account currency (about 40) or a generic unlock set. | `AccountItem.tbl`, `Item2.tbl` | reference |
| Which category ids does the client know? | Pets 78, Mounts 31, Dyes 39, Friends of Rotostar 134, Signature Bundles 206; the other deep links name an AccountItem directly (bank slots 93, costume slots 78, service tokens 250 ...). | `StoreLink.tbl` | reference |
| What does the store UI do on a purchase? | `StorefrontLib.PurchaseOffer(offerId, price, categoryId, quantity, friendId, giftCharacterName)`; waits for `StorePurchaseOfferResult(success, reason)` **and** `AccountCurrencyChanged`; then "Open inventory" (`AccountInventory`). The items are in the account inventory. | Lua `Storefront.lua` 1973-2030 | reference |
| Which message is which? | Pack functions for 0x0828 (account purchase), 0x082A (character purchase), 0x082D (catalog request) are decoded; 0x082E (no payload) is the history request, 0x098A (5 bits) the store error, 0x098C (1 + 5 bits) the purchase result, 0x098E (a list) the history. The last four are **inferred** from the unpack shapes and the Lua events (`StoreError`, `StorePurchaseOfferResult`, `StorePurchaseHistoryReady`, `StorefrontLib.RequestHistory`). | decompiled `0x1400acf80`, `0x1400a15b0`, `Msg_098e`, `0x14007e8f0`, Lua | reference (layouts), guess (names) |
| NexusForever's models? | Its `ServerStoreCategories/Offers` agree with the client. Its `ClientStorefrontPurchaseCharacter` reads 20-bit ids; the client's pack function writes **32-bit** ones (offer id u32, currency u5, price f32, category u14, quantity u32, Identity, u32), so the reader here follows the client. `ClientStorefrontPurchaseAccount` (absent in NF) is that body plus a u32, an Identity and the gift recipient's name. | decompiled pack functions | reference |
| Reward tracks? | 32 tracks: types ContractPvP 0, ContractPvE 1, **Loyalty 2** (eight Cosmic Rewards tiers, chained by `rewardTrackIdParent`), **Challenge 3** (one per zone, 18), a currency track 4. 446 reward rows; a row has a cost index (a single bit in `rewardPointFlags`), up to three choices (Item2 or AccountItem + count), credits and a prerequisite. Several rows at one cost are class variants (prerequisites 3, 4, 5, 6, 7, 9 = "class is ..."; Contract tracks) or alternatives (Challenge tracks). Challenges name their track (`Challenge.rewardTrackId`). | `RewardTrack.tbl`, `RewardTrackRewards.tbl`, `Challenge.tbl`, `Prerequisite.tbl` | reference |
| How are Cosmic points earned? | Retail: **2 Cosmic Reward Points per NCoin spent in the Item Shop**, plus points for subscriptions, game time cards and CREDD (a third-party record of the F2P launch). Account currency 8 is "Cosmic Reward Point". | web search (dtgre.com, 2015); `AccountCurrencyType.tbl` | reference (rate) |
| Daily login? | `DailyLoginReward.tbl`: 365 rows, login day 1 to 365 -> an AccountItem (330 Normal, 35 Milestone days: Nexus Survival Kit, Hefty Sack of Service Tokens, flasks, Satchel of OmniBits, decor bags ...). The Welcome Window marks days up to `nLoginDaysTotal` as taken, offers a Claim button when `nRewardsAvailable > 0` and sends `ClientDailyLoginRewardsRequest`; the answer is `DailyLoginUpdate`. | table; Lua `DailyRewards.lua` | reference |
| 2FA reward? | Entitlement 9 "2-Step Verification Dividends" (character scope, max 1): buff spell 70391 ("2-Factor Auth Reward - XP, Prestige, Renown Bonus", effects: RewardPropertyModifier for property 1 XP = +5%, two more for currencies 2 and 5, a UnitPropertyModifier for PvP XP) and title 294. | `Entitlement.tbl`, `Spell4Effects.tbl` | reference |
| Omnibits? | "Earned from normal world loot drops, spent in the In-Game Store." The Omnibit drop chance is a reward property (8). | client text 719429; `RewardProperty` | reference |

## What was built

**Catalog** (`BezgelorWorld.Storefront.Catalog`, `Pricing`; designed from the tables). 2,073 offers
from the 2,219 AccountItems: decor 544, mount flair 347, mounts 287, costume pieces 287, kits 158, pets
97, titles 74, dyes 68, costume weapons 49, remodels 30, currency bundles 25, houses 22, entitlements
16, disguises 15, toys 15, FABkits 11, and a few others. Not sold: the 100 items only a reward track or
the daily login hands out, the premium currencies, CREDD, tester and internal entitlements. Premium
prices run 1 to 80 (median 5), Omnibits 100 times that. 997 offers have a preview model
(`StoreDisplayInfo` with the same name). The whole offer list is 560 KB on the wire, in packets of at most 20 groups
(`ServerStoreOffers.split/1`; see "Why the store showed no offers"), sent at the character list and when the store opens.

**Modes** (`Storefront.Mode`). `:paid` (default): the premium currencies (Protobucks 11 and NCoin 7, offered
at the same price because the client's C++ decides which is "premium") exist only by GM grant; service tokens
also come from the store's offers. `:free`: every price is 0 and purchases are granted; costume dyes paid in
service tokens are free too. The free store hands out items; account currencies are not part of it. Both record the purchase (with the list price) and pay Cosmic points on the list price.

**Purchases** (`Storefront.purchase/2`, `BezgelorDb.Storefront.purchase/2`). One Postgres transaction: the
balance row is locked and charged (never below 0), the account items are added (or the recipient's
pending items for a gift), the Cosmic points are added, the purchase row is written; any failure rolls all
of it back. An AccountItem row that names an account currency is credited instead of added: the client
skips such a row in the account inventory (`AccountItemLib.GetAccountItems`), so a pack of service tokens
or a Character Rename Token has to become its currency itself, in the same transaction and with its own
ledger reason (`store_purchase_item`). Checks: the offer exists and is on sale; the currency is one it is
priced in; the price the client sends is the current one (a stale catalog is refused); quantity 1 to 10, and the
price says how many: the total for the quantity buys the quantity, the price of one buys one; a gift names a character of another account and is an item. The answer is the account item(s), one grant per
changed currency (the committed balances), and the success result (the UI waits for both), or just a failed
result. Works at the character list too (no character, nothing bound).

**Messages**: catalog request (-> categories, offers, finalise), account and character purchase, history
request (-> history). The protocol layer's old empty catalog is replaced.

**Reward tracks** (`Rewards.TrackRules`, `Rewards.Tracks`, `BezgelorDb.RewardTracks`). Six messages:
`ServerRewardTracksReload` at world entry (the eight Cosmic tiers, the 18 challenge tracks and any track with
progress), `ServerRewardTrackUpdate` on changes, `ClientRewardTrackClaimRewardPoint`,
`ClientRewardTrackChooseTrack`; `ServerRewardTrackAdd/Remove` are written and oracle-tested for tools.
- *Cosmic Rewards* are **derived** from the account's Cosmic Reward Points: the tiers fill in order (4,000,
  5,000, 15,000, 56,000, 70,000, 150,000, 300,000, 600,000 points), the first unfilled tier is active, the
  last takes the overflow. Purchases earn the points (2 per premium coin of the list price); `!account
  currency add loyalty N` or the account page grants them. A grant tells a connected client.
- *Challenge tracks*: a completed challenge adds 100 points per medal tier to its track.
- A **claim** checks the row is one the character is offered, the cost is reached and the choice exists,
  sets the claimed bit atomically, then grants the choice (an item into the bags, an account item into the
  account inventory, plus the row's credits); a failed grant clears the bit.
- Contract tracks have no point source (the Contracts feature is not built); GMs can add points.
- *Reward rotations*: `ClientRewardRotationsRequestUpdate` is answered with empty rotation and locked lists
  (the five rotation messages are oracle-tested; the schedule is a follow-up).

**Daily login** (`Rewards.DailyLogin`). The first world entry of a UTC day counts one login day for the
account (atomic, once per day, whichever character enters first) and sends `ServerDailyLoginUpdate`; the
Claim button (`ClientDailyLoginRewardsRequest`) hands every waiting day's AccountItem to the account
inventory, once, and answers with the update, the new items and `AccountOperationResult(RequestDailyLoginRewards,
Ok)`. No rewards past day 365; the lockbox key is reported Disabled.

**2-Step Verification reward** (`Account.TwoStepReward`, `Zone.EntitlementHooks`, #119). At every world entry the
character's entitlement 9 and title 294 follow the account's 2FA state (`BezgelorDb.TwoFactor.enabled?`), both
ways and idempotently. When the character enters a zone, every entitlement it holds that names a persistent
buff has that spell cast on it (70391 here); the XP bonus of the buff's RewardPropertyModifier row (+5%) is
read once and multiplies kill, quest and event XP (not GM grants).

**GM commands** (`Storefront.Commands`): `!currency account add|remove|set <currency> <amount> [<character>]`
(audited in the admin audit log as `gm.currency_*`, and in the currency trail), `!store mode|list|info|on|off|price|reset|buy`,
`!rewardtrack list|points|reset`, `!dailylogin [set|claim|reset]`.

**Fix on the way**: `NetworkItem` had no ItemUpdateReason for `:account_item`, so taking an account item
that holds an Item2 into the bags crashed the connection; it is mapped now (and `:reward`).

## Why the store showed no offers (2026-10-24)

A live client showed every category and no offer in any of them. The server had built and sent the catalog
(categories, one 560 KB `ServerStoreOffers`, finalise).

**First cause (reference: the decompiled client; the live client showed it was not the only one, see "second cause").** The client skips a message that is longer than its per-message
limit and goes on with the next one; the player sees nothing.

| Fact | Where | Label |
|---|---|---|
| The receive path reads the message size and id, then compares the size with `maxSize(id)`; over it, it logs and skips the message (returns 8, moves the reader past it). | `0x140331990` | reference |
| `maxSize(id)` is the first int of a 16-byte entry in a static table (`0x140c1f210`, 3,375 entries); an entry of 0 means `0x1FFFE` = 131,070 bytes. 208 entries have a value (500,000; 512,000; 1,048,576; 2,097,152; 3,000,000). Neither `ServerStoreOffers` (0x98B) nor `ServerRealmEncrypted` (0x3DC), the envelope every world message travels in, has one. | `0x140335ec0`, table bytes | reference |
| The arena the message is decoded into is limited to twice that size. Our whole list decodes to about 930 KB. | `0x140331990`, `0x1403374e0` | reference |
| Categories (1.7 KB) and finalise are small, so they arrive: the store knows every category and has no groups. | `0x14044b630` (message switch), `0x14044c170`, `0x14044b750` | reference |
| Live splits the offers into packets of 20 groups; the client's handler appends the groups of every `ServerStoreOffers` it gets after the categories (the categories message clears the tables and arms the offers handler; finalise ends it). | NexusForever `GlobalStorefrontManager.SendStoreOffers`; handler `0x14044b750` | reference |
| The client's own reader (the oracle) accepts the complete 560 KB payload: 2,073 groups, every bit consumed. So the layout was never the problem. The oracle does not check the size limit. | oracle run over the whole list | reference |

**Fix.** `ServerStoreOffers.split/1` cuts the groups into packets of at most 20 groups and 48,000 bytes (a third
of the limit; the decoded size is about 1.7 times the wire size, the client allows 2 times the limit);
`Storefront.catalog_packets/0` sends categories, the offer packets in order, finalise. Every packet is checked by the
client's reader in `Storefront.OracleTest`. The connection logs a warning for any message over 75 % of the default
limit, because the client says nothing.

**Not verified without a client:** that the store now shows the offers (the decompile and the emulated reader say it
should); how the client treats about 105 packets in a row; whether the outer envelope or the inner message is the one
checked (both are under the limit now either way).

## Why the store still showed no offers (second cause, 2026-10-24)

A live client, after the packets were split (about 105 packets, each far under the limit), still showed every
category and no offer in any of them. The split was needed but was not the only cause.

**Cause (reference: the decompiled client, and its own code run under the emulator).** Two u64 fields of
`ServerStoreOffers` that NexusForever calls `Unknown6` (after the offer's display flags) and, in each currency entry,
`DiscountTimeRemaining` and `TimeSinceExpiry` are Windows FILETIMEs. We wrote 0 for all of them. The finalise handler
(`0x14044b630`, case 0x987) arms a timer (`0x14044da90`); its callback `0x14044e0d0` sweeps the catalog.

| Fact | Where | Label |
|---|---|---|
| The offers handler stores each offer's u64 at offer+0x38 and puts it into a set; each currency entry keeps its first u64 at +0x10 and its last at +0x18. | `0x14044b750`; wire reader `0x1400a0dc0`, `0x1400a0d20` | reference |
| After the finalise `0x14044da90` starts a timer with delay `(smallest u64 in the set - now) / 10,000` ms (0 when that time has passed) and the callback `0x14044e0d0`. | `0x14044da90`, `0x140195960` | reference |
| The callback walks every group's offers and **erases an offer unless offer+0x38 > now and at least one currency entry has +0x18 > now** (`cmp [rax+0x38], r12 ; jbe erase`, `cmp [rax], r12 ; ja keep`, with `r12` = the clock). A group left with no offers is removed from the store and from every category's group list. Afterwards it fires `StoreCatalogReady` again. | `0x14044e0d0` (disassembled `0x44e130`-`0x44e17e`, `0x44e186`-`0x44e2d2`) | reference |
| A currency entry's discount is on while `+0x10 <= now <= +0x18` and the discount type is not 0. So the two u64s of a currency entry are a start and an end; the offer's is an end. | `0x14044fa30` | reference |
| With 0 in all three, the first tick after the finalise deletes every offer. The category list (`GetCategoryTree`) comes from the categories message and is untouched, which is exactly "every category, none with an offer". | the three rows above | derived |
| `store_sweep_probe.py` runs `0x14044e0d0` (the client's instructions; vector erase, free and the clock are stubbed) on a store of two groups: with expiry 0 and end 0, or with only one of them in the future, or with no currency entry, 0 of 2 groups survive; with both 14 days ahead, or one tick ahead, or 2^64-1, both survive; one tick in the past, none. | `tools/community/oracle/store_sweep_probe.py`; `oracle_test.exs` runs it on our catalog's values | reference (the code), derived (the hand-built store) |
| NexusForever sends `-1995405795` (a huge unsigned number) as the end, which is why Live never lost its offers. | NexusForever `OfferItemPrice.Build` | reference |

**Fix.** `Storefront.catalog_packets/0` sets each offer's `expires_at` and each currency entry's `ends_at` to now plus
14 days (one value for the whole catalog); the writer's default is the same. Not a far-future value: the timer's delay is
`(time - now) / 10,000` cut to 32 bits, so more than 24.8 days wraps to a negative number and the sweep runs on every
tick (a negative delay runs at once; `0x140195960` treats it as 0). Config `storefront_offer_lifetime_days` (env
`STOREFRONT_OFFER_LIFETIME_DAYS`; capped at 24; **0 sends 0, the old behaviour**, to reproduce the empty store). The
timer fires after the lifetime and the offers are gone until the next catalog request; a client that stays up 14 days
reopens an empty store (a restart or the character list brings the catalog back).

**Everything else that decides whether an offer shows (checked, none of it removes ours).**

| Condition | Where | Ours |
|---|---|---|
| The offers handler returns without storing anything unless the categories message armed it (`store+8 = 1`; the finalise clears it). Every categories message empties categories, groups and offers first (`0x14044dcc0`), so a second catalog request replaces the first catalog whole. | `0x14044b750`, `0x14044c170`, `0x14044dcc0` | categories, offers, finalise, in that order |
| A group is added to a category only if the category id is in the categories message (binary search by id). | `0x14044b750` | no mismatches |
| `GetCategoryTree` lists categories whose parent is 26 (51 on a PTR client); a category is displayable when its `visible` bit is set. Children are built from the parent ids at the finalise (`0x14044cff0`), two levels deep. | `0x1404eae60`, `0x14044cff0` | parents 26; visible set when the category or a child has an offer |
| `GetOfferGroupsForCategory(id, sorting, flags)` finds the category, copies its groups, filters by the display-flag mask when it is not 0 (the addon passes 0 for a category page), and, only when the premium system (`game+0x1708`) is 1, drops a group none of whose offers has tier byte (offer+0x40) <= the account's tier (`+0x208`). Then sorts. It returns group ids. | `0x1404ebe50`, `Storefront.lua` 1118 | tier byte 0 |
| `GetOfferGroupInfo(id)` finds the group by id (`0x14044f8c0`); nil gives a Lua error in the item grid. `GetOfferInfo(id, n)` takes offer n-1 of the group; with premium system 1 it returns nil when the account tier is below the offer's. Prices appear only when the float price is not 0 (so in free mode there is no price section), with currency 11 premium and 6 alternative (premium system 0), or 11 and 8 (system 1). Items: type 0 is looked up as an AccountItem (`0x1401e8c20`); a missing row skips the item. | `0x1404ecf40`, `0x1404ed920`, `0x1404ed2d0` | group id = offer id; account item rows exist |
| The premium currency the client prices in is 11 (Protobucks) and the alternative 6 (Omnibits) when the premium system is 0; 11 and 8 when it is 1. NCoin (7) counts as premium only for the sweep's price check. The client never filters a group by the player's currency. | `0x14044e0d0`, `0x1404ed920` | we send 11, 7 and 6 |

**Not verified without a client:** that this is the whole cause (the sweep is verified on the client's code and a
hand-built store, not on the live client's catalog); the client's value of the premium system (`game+0x1708`) and the
tier it reports; that 14 days is a good choice for a long-running client.

## The joke store (testing only, 2026-10-24)

A "Play to Win" category of joke offers for the testing server (`Storefront.Jokes`; designed values,
"Joke store (testing only)"). Two questions decided how it could be built.

**Can an offer or a category carry a name the client has no text for?** Yes: names are literal strings.

| Evidence | Source | Label |
|---|---|---|
| `ServerStoreCategories` writes each category's name and description as wide strings (length-prefixed UTF-16), then the ids; there is no text id field. | `ServerStoreCategories.write_category/2`; NexusForever's `ServerStoreCategories` | reference (layout) |
| `ServerStoreOffers` writes the offer group's name and description, and each offer's name and description, as wide strings; the only id-like field near them is the 14-bit display info override (a preview model). | `ServerStoreOffers` (decompiled `0x1400a1400`, `0x1400a0fa0`) | reference |
| The store window shows them as received: the navigation button is `tCategory.strName` with `strDescription` as tooltip (`BuildNavigation`, lines 961-988; subcategories in `OnNavPrimaryCheck`, 2138-2140); an offer tile is `tOffer.strName` from `GetOfferGroupInfo` (1147-1151); the item tooltip is the group's `strName` and `strDescription` (2276-2278); the purchase window is the offer's `strVariantName` and `strVariantDescription` (1468, 1490-1494). | Lua `Storefront.lua` | reference |
| The real catalog already sends names it looked up in the client's text table (`Catalog.text/1`), as strings, and they display. | `Storefront.Catalog` | reference |
| `strVariantName` / `strVariantDescription` are the offer's own name and description (not the group's). | the field order of the offer and the Lua's use of variants | derived |
| The bundle list in the purchase window names what the offer grants from the client's own data (`item:GetName()`, `monCurrency:GetTypeString()`, `entitlement.name`, 1789-1794), so the real item shows next to the joke name whatever we write. | Lua `Storefront.lua` | reference |

So new names need no client text. Ids: a purchase sends the offer id in 32 bits and the category in 14
(`ClientStorefrontPurchase*`), so joke offers take 900,001 to 900,999 (above every AccountItem id, which the wire
carries in 15 bits) and the category 900.

**How does a purchase become a grant?** `Storefront.purchase/2` checks the offer, quantity, price and recipient, then
`BezgelorDb.Storefront.purchase/2` runs one transaction: the premium (or Omnibit) balance is charged, one
`account_items` row is added per AccountItem id of the offer's item list (`offer.items`, repeated per quantity; a gift
goes to the recipient's pending items), Cosmic Reward Points are added and the purchase row is written. A row whose
AccountItem names an account currency is credited to the buyer's balance instead (its own ledger reason), because the
client's account inventory skips such a row. The client gets
`ServerAccountItemAdd`, the currency grants and the success result. The player then takes the item from the account
inventory (`Account.Items.take/2`), which grants whatever the AccountItem row holds: an Item2 into the bags, an
entitlement, an account currency, a generic unlock set. Nothing ties an offer's id to the AccountItem it grants (the
item list carries it; `ServerStoreOffers` sends it as the offer item's 15-bit `account_item_id`), so a joke offer is a
normal offer with its own id that grants an existing, harmless AccountItem: Common Dye Bag (212), Title: The Living
Legend (178), Snowball Launcher (2785), Character Rename Token (31), Title: The Magnificent (903), 3 Fortune Coins
(433), Character Boost Token (2186), Title: Smart Shopper (875), Love Launcher (2818), Personal Banking Terminal (207),
30 Service Tokens (249), a Fortune Coin (432). No new grant path and no new game effect.

## Claiming a pending item

Read from the client's code, not yet seen in play: the client draws the account's pending items at character select
and claims one there, before it has a character, so a claim has to work with the account alone and not only inside
the world; its answer is a `ServerPendingAccountItemRemove`, the credit and a `ServerAccountOperationResult`, in that
order. A pending row whose AccountItem is pure currency becomes that currency on the claim, because
`AccountItemLib.GetAccountItems` never shows such a row. The AccountItem table's row alone decides which rows those
are, for the claim as for the account inventory rows credited at the character list (`Account.Conversion`).

## Admin portal

- **`/admin/store`** (`store.view`; changes need `store.manage`, both seeded for the admin roles):
  *Catalog* (search by name or id, category, kind and sale state; per offer the sold count, premium and
  Omnibit price and an on-sale switch, Save and Reset; every change in the audit log as `store.offer_update` /
  `store.offer_reset`), *Purchases* (the log with buyer, price, list price, mode, gift; totals by currency
  and mode; filters by account and mode), *Rewards* (an account's Cosmic points, the tiers and the daily
  login counters). The mode is shown at the top; it is configuration.
- **The account page** (`/admin/users/:id`) already grants premium currency (`economy.grant_currency`,
  audited); it now lists the account's store purchases.
- **The player portal** (`/characters/:id`, tab Account): the player's own purchase history.

## Observability

Log tags `[Store]`, `[RewardTrack]`, `[DailyLogin]`, `[TwoStep]`, `[Entitlement]` (info for changes, warning for
refusals with the reason). Telemetry `[:bezgelor, :store, :purchased | :purchase_refused | :catalog_requested]`,
`[:bezgelor, :reward, :track_points | :track_claimed | :track_chosen | :claim_refused | :daily_login | :daily_claimed]`,
`[:bezgelor, :account, :two_step_reward]`. Events (taxonomy): `store.purchased`, `store.purchase_refused`,
`store.catalog_opened` (rollup), `reward.track_points`, `reward.track_claimed`, `reward.track_chosen`,
`reward.daily_login`, `reward.daily_claimed`, `reward.two_step`; currency changes of a purchase are
`currency.changed` with `sink: store` (and `source: store` for the Cosmic points), a claim's credits `source: reward`.

## Tests

`catalog_test` (shape of the 2,073-offer catalog), `storefront_test` (paid and free purchases, checks, gifts,
staff prices, concurrency, rollback), `rewards_test` (tiers, claims, daily login, 2FA, XP bonus), `oracle_test` (the real
catalog in slices, paid and free), `e2e/store_session_test` (headless client: catalog at the character list, world
entry packets, a refused purchase, a GM grant, a purchase, taking the item, history, free mode, daily claim, a track
claim, 2FA at world entry with the buff), protocol oracle tests for all 17 packets, `store_live_test` (portal).
The whole offer list does not fit the oracle's 10-million-instruction budget, so the end-to-end test skips the
oracle for that one packet and `oracle_test` checks 15-group slices of the real catalog.

## Open questions (need the client)

1. Does the store open at all, and does the offer list (about 105 packets) load without a visible pause at the
   character list? (The single 560 KB packet this question was about is gone: the client dropped it.)
2. Which currency is "premium" in the UI (Protobucks or NCoin)? Both are priced; the wallet shows the one the
   client picks, and the GM must grant that one.
3. Is **0x098C** really the purchase result, **0x098A** the error, **0x082E** the history request and **0x098E**
   the history? A purchase that never completes (spinner) points at 0x098C.
4. `ServerDailyLoginUpdate`: which of the two middle values is `nRewardsAvailable`? Answered: neither. The
   client counts it itself, as the reward days from the third value plus one to the first, so the third value
   is the number of days already claimed (functions 0x140005540, 0x1403e0840, 0x1400070f0). Sending the waiting
   count there left the client nothing to claim, and its Claim button sent no request.
5. Do the Cosmic Rewards tiers show the right progress bar with `Unlocked` = the mask of costs reached, and does
   a Challenge track list the right rewards with `RewardTrackRewardsIds` = one row per cost?
6. Does the character list show the new "Store" content with the Featured category absent
   (`StorefrontLib.GetFeaturedCategoryId` is a client constant we don't know)?
7. Does the 2FA buff show in the buff bar (only its UnitPropertyModifier part is a real aura here) and does the XP
   bonus show in the combat log numbers? The title 294 should appear in the title list.

## Client test checklist

As Tester (Exile Warrior, level 3, Northern Wilds); GM commands in Say (the dev server has `gm_commands_for_all` on).
Start with `storefront_mode` :paid (the default).

**Store, paid mode**

1. Log in and wait at the **character list**: expect the list to appear (the client waits for the store
   finalise). Note any pause. Open the in-game store (default key or the Store button) after entering the world.
2. Browse: Mounts, Pets, Style > Dyes, Housing > Decor. Expect categories with offers, names, preview models for
   many, prices (small numbers; Omnibits in the hundreds). Search for "hover".
3. Pick a cheap dye and click Buy: expect it to fail (not enough funds), nothing taken.
4. `!currency account add protobucks 100`. Expect the wallet to show 100 (if the premium currency shown is NCoin
   instead, also `!currency account add ncoins 100` and report which one the wallet shows).
5. Buy the dye with the premium currency. Expect the spinner, then the confirmation with "Open inventory"; the
   wallet drops by the price; a Cosmic Reward Points notice (+2 per coin). Open the account inventory (Interface menu):
   the dye is there; Take it: it goes to your bags/dye list.
6. Open the store's **purchase history**: the purchase is listed with name, date and price.
7. Buy with Omnibits: `!account currency add omnibits 5000`, choose the Omnibit price on a pet. Expect the same flow.
8. **Gift**: `!store buy` is for you; to test a gift create a second character on another account and gift to its name
   from the purchase dialog's Gift button. Expect "purchase confirmed"; the other account sees a pending item to
   claim. Gifting to your own character should say the recipient is ineligible.
9. `!store off 18` (or the portal): reopen the store: that offer is gone. `!store price 18 3`: the price changed.
   `!store reset 18`.
10. Report: any "Unhandled network message", a purchase that spins forever, missing categories/offers, wrong prices.

**Store, free mode**

11. Restart the dev server with `STOREFRONT_MODE=free` (or `!store mode free`; no restart needed). Reopen the store:
    every price is 0. Buy a mount: expect it granted with no charge and no funds needed; the wallet unchanged.
    `!store mode paid` to switch back. In the costume editor, a dye saved "with service tokens" costs nothing in free mode.

**Reward tracks and Cosmic Rewards**

12. Open the Cosmic Rewards (Store > the Cosmic/Loyalty page, or the Welcome window). Expect tier 1 with your points
    (the purchases above gave a few).
13. `!account currency add loyalty 800`: the first milestone unlocks; claim it: expect a notice and the item in the
    account inventory. `!account currency add loyalty 4000` and the second tier becomes active.
14. Challenge log: pick a zone's reward track (Choose), complete a challenge: expect points on the track
    (`!rewardtrack list` shows them), and a reward claimable at 300 points (`!rewardtrack points 17 300` to hurry).

**Daily login**

15. Open the Welcome window > Daily Rewards (Interface menu): expect "Day 1" with a reward waiting. Claim: the item
    arrives in the account inventory; the button greys out. `!dailylogin set 10` then reopen: 10 days waiting,
    claim all; milestone days are marked.
16. Log out and in the same day: no new day. `!dailylogin reset` for a clean slate.

**2-Step Verification reward (#119)**

17. In the portal (http://localhost:4000) turn on 2-Step Verification for the account, then log in to the game
    (with the keypad code if asked). Expect the title list to include title 294 (the 2FA title) and, with the
    title active, your name tag to show it; the buff bar shows a buff on entry. Kill a creature: XP is 5% higher
    than before (compare with 2FA off).
18. Turn 2FA off and log in again: the title is gone, the buff is not applied.

**Portal**: `/admin/store` (Catalog, Purchases, Rewards tabs), `/admin/users/<id>` (Store purchases), `/characters/<id>` tab
Account (your purchases).

Report: missing or stuck windows, "Unhandled network message" lines in the client log, server log lines starting
`[Store]`, `[RewardTrack]`, `[DailyLogin]`, `[TwoStep]`.

## Featured Items: what the client does with category 76 (2026-10-24)

The live client showed every category with offers, and the store's "Featured Items" page empty. The home page
is not a category tree entry: the client's own Featured button (`wndNavPrimaryHome`) calls `ShowFeatured`, and the
page's groups come from one call. Sources: the client's Lua (`Storefront.lua`, from the owner's `wildstar-re`
extract of the add-on) and the decompiled client (`re/ghidra/decomp`, names as Ghidra gives them).

| Question | Answer | Where | Label |
|---|---|---|---|
| Which call fills the page | `SetupFeatured` (Lua 1328-1414) calls `StorefrontLib.GetOfferGroupsForCategory(StorefrontLib.GetFeaturedCategoryId(), {}, 0)` and passes the list to `SetupItemGrid` (Lua 1137). The banners come from `GetBanners` and are separate. | `Storefront.lua` 1410-1411 | reference |
| Where the id 76 comes from | `GetFeaturedCategoryId` is a C++ wrapper over a GameFormula value (`0x1404f1a30`, formula 1320, 77 on a PTR). Taken from the 2026-10-12 notes; this session did not re-run that lookup. | `0x1404f1a30` | reference (earlier note), not re-derived |
| Is the category needed in the categories message | Yes. `GetOfferGroupsForCategory` binary-searches the categories by id (`0x1404ebe50`, the `DAT_140c65908` category array); an id that is not there gives an empty list. The offers handler attaches a group to a category only when the id is in the categories message, and skips the id silently otherwise. | `0x1404ebe50`, `0x14044b750` (second loop) | reference |
| Parent id and the duplicate tab | The navigation (`GetCategoryTree`, `0x1404eae60`) lists categories whose parent is 26 (51 on PTR, `0x33`), and their children. Children are built only for those top-level categories (`0x14044cff0`), two levels deep. A category under parent 0 is in no list, so it never becomes a second tab. Our wire parent for 76 is 0 (not the root), set in `Catalog.wire_parent_id/1`. The `visible` bit only matters to the navigation (`bDisplayable`, Lua 959). | `0x1404eae60`, `0x14044cff0`, `Storefront.lua` 949-988, 2456 | reference |
| Size limit or ordering | No size limit on the page (it lists whatever the category holds). Order: the page sorts with a comparator chosen by the Lua sort table. With an empty table (`{}`) the comparator is `0x140450ad0`, which compares the group's index in the sort category; with that key 0 it returns "equal", so the page keeps the order the groups arrived in (ours: ascending group id). Derived from the comparator, not run. | `0x1404ebe50` (sort at the end), `0x1404f4660`, `0x140450ad0` | derived |
| Display-flag filter | The mask comes from the add-on's saved filter (`FUN_1400f26a0(addon+0x180, 3, 0xf)`), default 0xf, which is no filter (`0x140450000` runs only when the mask is not 0xf). So the Lua flag argument (0) is not what filters, and the page is not filtered by Recommended / Popular / New by default. A player who set a flag filter on a category page may see it on Featured too (not checked). | `0x1404ebe50` (around 0x1404ec4cd), `0x140450000` | derived; the saved-filter interaction not checked |
| Tier filter | Applies only when the premium system (`game+0x1708`) is 1: a group whose offers are all above the account tier is dropped. We send tier 0. | `0x1404ebe50` | reference |

**What we attach (Storefront.Featured, designed).** One cheapest active offer of each of ten kinds (mount, pet, dye bag, costume kit, toy, title, mount flair, boost, costume piece, dye), plus the two lowest-id jokes while the joke switch is on. Each page offer names `{76, position}` after its own `{category, index}`; the category 76 is sent in the categories message with parent 0. The client's sort then keeps this order (derived above).

**What the code proves here.** The tests check the selection (one per kind, stable, bounded, jokes only when on), the wire (the category is sent, parent 0 and not a top-level entry, the page's groups name 76 at positions 1..n), and that the client's own reader (`ClientOracle`, unicorn) accepts the categories and every offer packet, with two categories in a group. The client's attach loop and the group lookup were not emulated: that needs a harness like `store_sweep_probe.py` for the offers handler (malloc, vector insert, std::map insert, the binary search), which this change did not build.

**Not verified without a live client.** That the Featured page now shows the offers in the owner's client. Whether the saved display-flag filter applies to the page. The client's premium system value and tier. The client's order for the page (derived, not run).

**One-line experiment for the owner (if the page is still empty).** Open the store, go to Featured Items, and send `/c store info <offer id>` for any page offer (or check the categories the catalog sent: the categories message should list 76 "Featured Items" with parent 0). If 76 is listed and the page is still empty, the next suspect is the saved display-flag filter: clear any Recommended / Popular / New filter on another category page and reopen the store.
