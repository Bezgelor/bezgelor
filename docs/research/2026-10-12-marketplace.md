# Marketplace: the commodity exchange and the auction house (2026-10-12)

Master plan Wave D, "the commodity exchange, auction house". NexusForever (NF)
has the 24 message models and no handlers, so the rules are designed from the
client: its message table and decompiled pack and unpack functions, the Lua UI
(`MarketplaceCommodity`, `MarketplaceAuction`, `MarketplaceListings`,
`LuaDocData/data.xml`) and its tables. Every rule below says where it comes from:

* **reference**: read from the client (a table row, a decompiled constant, a Lua check);
* **derived**: worked out from the client's behaviour, with the reasoning given;
* **guess**: our choice, no client evidence (period knowledge or convention).

All designed values are also in `docs/design/designed-values.md`, area
"Marketplace". CREDD (the account-bound currency exchange, interaction 0x52,
messages 0x265-0x26B, 0x3E7, 0x770, 0x978, 0x97B) is a separate market and is
**not built**; see "Not built".

## What exists now

| Piece | Where |
|---|---|
| Server messages (15), oracle-tested whole, cut short, and by value | `packets/world/marketplace_packets.ex` (`MarketplaceWire` is the shared CommodityOrder and AuctionInfo), `test/client_oracle/marketplace_packets_test.exs` |
| Client message readers (9, in the client's own layout) | `packets/world/client_marketplace.ex`, `client_marketplace_test.exs` |
| Order book, auctions, escrow, payouts: **one database transaction per operation** | `BezgelorDb.Marketplace` (+ `Matching`, `Mailer`, `Settings`), schemas `MarketOrder`, `MarketTrade`, `MarketAuction`, migration `20261018090000_create_marketplace.exs` |
| Pure matching rule and price statistics | `BezgelorDb.Marketplace.Matching` |
| Numbers from the game tables, limits, listing fee, search filters | `BezgelorWorld.Marketplace.Rules` |
| The player's requests | `BezgelorWorld.Marketplace` (`place_order`, `cancel_order`, `commodity_info`, `owned_orders`, `post_auction`, `bid`, `cancel_auction`, `search`, `owned_auctions`), `Handler.MarketplaceHandler` (9 handlers) |
| Window access (broker and auctioneer in reach) | `Marketplace.Access`, `Handler.NpcHandler` (interaction 0x4B, 0x4C) |
| Expiry, restart-safe, one process | `Marketplace.Sweeper`, `Marketplace.sweep/1` |
| Telling the other player | `Marketplace.Notifier` |
| Events (`market.*`, `source/sink: market`) | `Bezgelor.Events.Taxonomy`, `EconomyEvents`, `Mail` (collects market mail as `market`) |
| Admin | `/admin/marketplace` (`Admin.MarketplaceLive`, `Marketplace.Admin`), permissions `market.view`, `market.manage` |
| Player portal | a read-only Marketplace tab on `/characters/:id` |
| Event stream queries for the charts | `Bezgelor.Events.Query.market_trades/4`, `market_top_items/3`, `market_activity/2` |

Changes outside the marketplace modules, all small: a `NpcHandler` clause for
the two interaction types; `ServerItemDelete` reason `auction` (0x0D);
EconomyParticipation (15) granted by default in the character list; a login
hook that tells a client when staff switched an exchange off; the mail module
reports credits and items collected from market mail as `source: market`;
`zone/instance.ex` is **not touched**.

## The client's own numbers (reference)

The Lua `MarketplaceLib.k*` constants are registered by one function of the
client (RVA `0x761170`), which reads them from GameFormula rows. We read the
same rows (`apps/bezgelor_data/priv/data/GameFormula.json`):

| Lua constant | GameFormula | Value |
|---|---|---|
| `kItemAuctionListTimeDays` | 1074 `datafloat0` | 7 days |
| `kCommodityOrderListTimeDays` | 1074 `datafloat01` | 7 days |
| `kItemAuctionRake`, `kCommodityAuctionRake` | 1075 `dataint0`, `dataint01` | 12 (percent) |
| `kMaxCommodityOrder` | 1081 `dataint02` | 200 units per order |
| `knCommodityBuyOrderTaxMinimum` | 1130 `dataint0` | 500 copper |
| `kfCommodityBuyOrderTaxMultiplier` | 1130 `datafloat0` | 0.02 |
| `kAuctionSearchMaxResults` | 1095 `dataint0` | 50 (used by the client's local item-name search, not by the server) |
| `kAuctionSearchMaxIds`, `kAuctionSearchMaxFilters`, `kAuctionSearchPageSize` | literals | 10, 6, 30 |
| `GetItemAuctionCost` | 1049 (binding `0x760820`, fee function `0x3e01c0`) | 25% of the item's vendor sell price, at least 100 copper, per item; times the count |
| `GetTimeRemainingEnum` | 1056 `dataint0-03` | 300, 1800, 7200, 43200 seconds (Expiring, LessThanHour, Short, Long, then Very_Long) |
| `GetMaxCommodityOrders`, `GetMaxBids`, `GetMaxAuctions` | reward properties 15, 16, 17 | 3 each on a free account (RewardPropertyPremiumModifier rows 41, 46, 50; the extra-slot entitlements 25/42 and 23/43 add; Signature has 30) |

Access: the windows need the reward properties `CommodityAccess` (19) and
`AuctionAccess` (18), value 1 in the table for every tier, and the account
entitlement `EconomyParticipation` (15), which the character list now sends by
default (the Lua refuses "guest" accounts without it).

## Retail rules, and where each comes from

| Rule | Source |
|---|---|
| CX order lasts 7 days; AH listing lasts 7 days | reference (1074) |
| The seller pays 12% of every sale, on both exchanges | reference (1075; the UI shows the rake) |
| A buy order pays a tax of `max(2% of its total, 500 copper)` on top of the price when it is posted | reference (the UI cost line, `MarketplaceCommodity.lua` 550); not refunded on cancel: guess |
| Quantity per order 1 to 200 | reference (1081, checked by the UI) |
| Orders open per side: reward property CommodityOrders (3, more with entitlements) | reference (table); per side: derived (`RefreshStoreLink` compares each side against the maximum) |
| Listings open at once: AuctionListings; auctions led at once: AuctionBids | reference (table, `GetMaxAuctions`, `GetMaxBids`) |
| A listing costs a fee shown as "cost to post": 25% of the item's vendor sell price, at least 100 copper, per item, times the stack | derived (`GetItemAuctionCost` runs GameFormula 1049 over the sell price; corrected 2026-12-10, it was first read as the item value); that it is a fee that is **not refunded** (also when the item sells): guess |
| The CX has Buy Now and Sell Now (`ForceImmediate`) and ordinary buy and sell orders | reference (Lua: four tabs, `SetForceImmediate`) |
| The CX shows, per side, the best price for 1, 10 and 50 units, and the number available | reference (`tStats`, `arBuyOrderPrices` with `nCount`); "average of the best N units": derived (the tooltip says "Top N", the Buy Now window "Average buy price") |
| Orders match by price, then time, at the resting order's price | guess (the usual rule) |
| A bid is at least the minimum bid, above the leading bid, not above the buyout; not on your own listing; not while you lead | reference (the checks in `OnBidPriceAmountChanged`); no minimum increment, no anti-sniping: guess |
| The amount equal to the buyout is a buyout | reference (NF's note on `AmountOffered`) |
| A listing with a bid cannot be cancelled | reference (`AlreadyHasBid` has a Listings message) |
| The outbid leader gets the bid back **by mail**; sales proceeds and bought goods come **by mail**; expired and cancelled listings come back **by mail** | derived (the mail system has sender types 4 `CommodityAuction` and 5 `ItemAuction`, so retail mailed them); the texts are ours |
| What an expired listing does: no bid, the item returns to the seller; a bid, the leader wins | guess (convention) |
| Search: families, categories, types or item ids; filters: property range, level, quality, rune slot, buyout max, equippable by; sort by minimum bid, buyout, time left or a property; 30 per page, 0-based pages | reference (decompiled `ClientAuctionsByFilterRequest` pack, Lua) |

## Protocol notes

* All 15 server messages are accepted whole and rejected when cut short by the
  client's own parser, first try, and the decoded values (counts, three prices
  per side, FILETIMEs, every AuctionInfo field) are checked in the client's
  decoded structure.
* **Layouts**: NF's models match the client except that `ClientAuctionCancel`
  packs the item (18 bits) **before** the auction id (NF reads them the other
  way round), and an auction's `ExpirationTime` is the **seconds left**
  (the client compares it with 300/1800/7200/43200), where a commodity order's
  `ListTime` and `ExpirationTime` are FILETIMEs (100 ns since 1601).
* `ClientCommoditySellOrderSubmit` is the one message for buy and sell orders
  (a `CommodityOrder` with `IsBuyOrder`); there is no buy-order message.
  Its `Price` field is ignored; the server prices `quantity x price per unit`.
* Result codes are `GenericError` values (`MarketplaceWire.code/1`): Ok 0,
  DbFailure 5, ItemBadId 6, NotEnoughToFillQuantity 0x13, NotEnoughCash 0x14,
  NotReady 0x59, CannotFillOrder 0x5A, TooManyOrders 0x5E, OrderTooBig 0x5F,
  NotFound 0x60, BidTooLow 0x61, OwnItem 0x62, BidTooHigh 0x63,
  AlreadyHasBid 0x64, ItemAuctionDisabled 0x7B, CommodityDisabled 0x7C,
  TooManyBids 0x92.
* An AuctionInfo carries its item's circuit, power core (the 18 bits after the
  quantity), stat multipliers (the counted words) and rune slot types: the
  auction window (`0x1406a1530`) works the item's stats out of them. It has no
  place for the runes in the slots, so a listing shows them empty. The
  threshold data is sent as zero. So is the last word: the auction window never
  reads it, and it draws an item whose level belongs to the copy at the level of
  its Item2 row (`0x140445210`, where the item messages use `0x140445320`).
* **The rune slot filter** holds the element as `Item.CodeEnumRuneType` numbers
  it (Air 7, Water 8, Earth 9, Fire 10, Logic 11, Life 12, Fusion 13, registered
  at `0x1404158f3`) and a minimum from 1 to 8 (`0x14075f770`). The window sends 1.
* The windows open by themselves on interaction (0x4B commodity, 0x4C
  auction); the server answers requests (`docs/community/lua-api/server-feature-guide.md`,
  Marketplace). The Listings window opens from the menu anywhere, so the
  player's own lists and cancels work away from a broker; ordering, listing,
  bidding and buying need the window open with the broker in reach
  (`Marketplace.Access`, GameFormula 237, 20 m, like the mailbox and bank).

## How it works

### Escrow

Nothing is held in a process. A sell order's items are the order row's
`remaining` count, a buy order's credits are `remaining x unit_price`, an
auction's item is the snapshot on its row and the leading bid is its
`current_bid`. The credits and bag items leave the player in the same
transaction that inserts the row (`Marketplace.place_order`, `post_auction`,
`bid`; the bag change is a function run inside the transaction). What comes
back (proceeds less the cut, bought items, refunds, returned items) is mailed in
the transaction that closes the row (`Marketplace.Mailer`, through the mail
system's `insert_mail`, with a `mail_log` entry), so a crash can never leave a
row closed without its payout or the reverse. A restart loses nothing but the
time until the sweeper runs.

### The commodity exchange

* **Matching**: an order first fills against the opposite side (cheapest sell
  or highest buy first, oldest first), at the resting order's price, in the
  transaction that holds a `pg_advisory_xact_lock` on the commodity and
  `FOR UPDATE` on the resting orders. What is left rests until it expires,
  unless it is a Buy Now or Sell Now, which fill whole or are refused.
* **Fees**: a buy order pays the tax once (on `limit x quantity`, on the amount
  spent for a Buy Now); every fill costs the seller 12% of its total, rounded
  down. Both are destroyed (`market.fee`).
* **Partial fills**: the resting order keeps its place with the units left; its
  owner is told with `ServerCommodityAuctionFilledPartial`, and when it
  empties with `ServerCommodityAuctionRemoved` (Fill). Each side is mailed per
  fill.
* **Cancel and expiry**: the unfilled part goes back by mail (credits for a buy
  order, the tax stays paid; items for a sell order); the owner is told with
  `ServerCommodityAuctionRemoved` (Cancel or Expire).
* **The price history the window shows** is the three prices per side in
  `ServerCommodityInfoResults` (best 1, 10, 50 units) and the unit counts; the
  trade history itself is kept (`market_trades`, and `market.trade` events) for
  the charts.

### The auction house

* **List**: the fee is taken and the stack leaves the bags; the row holds the
  item as it was (durability, charges, enchant, gems) and the search fields
  (family, category, type, quality, required level).
* **Bid**: the whole bid is taken and held by the auction; the previous leader is
  mailed the bid at once and told (`ServerAuctionOutbid`); the seller is told
  (`ServerAuctionBidPosted`). **Buyout**: the auction ends, the seller is mailed
  the price less 12%, the buyer the item, both told (`ServerAuctionWon`).
* **Cancel**: only with no bid; the item is mailed back, the fee stays paid.
* **End**: with a bid the leader wins at that bid; without, the item goes back to
  the seller (`ServerAuctionExpired`).
* **Search**: one SQL query for what the database can decide, the item
  selector, quality, level and buyout; the property range, equippable by
  and rune filters, and the property sort, are applied in Elixir to at most
  2,000 candidates, then paged.

### Reliability

* Two buyers of one listing queue on its row; the second finds it sold
  (`NotFound`). Two orders on one commodity queue on its advisory lock. A cancel
  locks only its row. Tests with real concurrent connections prove all three.
* The sweeper (`Marketplace.Sweeper`, every 30 s, one process) ends due orders and
  auctions, each in its own transaction with `SKIP LOCKED`; a sweep killed
  in the middle, or failing inside one transaction, leaves the books
  balanced and the next sweep finds the rest.
* The client sends 64-bit numbers, a column holds 63 bits: an id or an amount
  beyond the database's range (or above 10^15 copper) is refused
  (`NotFound`, `OrderTooBig`, `BidTooHigh`) before a query sees it, and the
  reply still encodes.
* Logout, teleport and death mid-action need nothing: no state lives on the
  connection except which window is open, which every request re-checks.
* A deleted character's open orders and listings go with them (foreign key);
  a deleted *leading bidder* forfeits at the end (the item returns to the seller).

### Events

`market.order_placed`, `market.trade`, `market.order_cancelled`,
`market.order_expired`, `market.auction_listed`, `market.auction_bid`,
`market.auction_sold`, `market.auction_expired`, `market.auction_cancelled`,
`market.fee` (kind buy_tax, commodity_cut, auction_cut, listing: a sink) and
`market.status_changed` (admin). Credits a player pays in are
`currency.changed` with `sink: market` (and the purse balance); what comes back
by mail is collected as `source: market` (the mail module names market senders);
items sold or listed are `item.removed` with `sink: market`, bought and returned
ones `item.acquired` with `source: market`. Telemetry:
`[:bezgelor, :marketplace, :order_placed | :order_cancelled | :auction_listed | :bid | :auction_cancelled | :search | :sweep | :opened | :refused]`.
Logs are tagged `[Marketplace]` (info for what a player sees change, warning
for refusals with the reason, debug for packets).

### Admin (`/admin/marketplace`)

Needs `market.view`; actions need `market.manage` (both given to the Admin role
by the seeds; view to the Moderator role).

* **Overview**: open orders and auctions, credits held (buy orders, bids),
  units held, the switches that turn the CX and AH off (clients are told, new
  orders refused), busiest commodities and fees destroyed from the event stream.
* **Orders** and **Auctions**: every open one with owner, item, prices, time
  left, filtered by item; **Cancel** cancels with the refund by mail (the
  owner is told if online), audit-logged (`market.cancel_order`,
  `market.cancel_auction`, `market.switch`).
* **Charts**: trades per hour or day from the event stream (average price per
  unit, units, volume, trades), for all commodities or one.
* The player's page has a read-only **Marketplace** tab.

## Tests

| Test | Covers |
|---|---|
| `client_oracle/marketplace_packets_test.exs` (15) | every server message through the client's parser, truncation, decoded values |
| `client_marketplace_test.exs` (11) | the nine client messages, every filter kind, hostile counts |
| `bezgelor_db` `marketplace_matching_test.exs`, `marketplace_test.exs` (60) | price-time priority, partial fills, fees, Buy/Sell Now, cancel, expiry, interrupted sweeps, bids, outbids, buyouts, search and paging, conservation |
| `bezgelor_world` `marketplace/marketplace_test.exs` (26) | the player's operations: bags, purse, results, notices to the other player, events, limits, access, the switches, the sweeper |
| `marketplace_properties_test.exs` | **conservation** over random sequences (orders, matches, partial fills, cancels, listings, bids, buyouts, time jumps, sweeps killed after N ends) and over a failure inside a transaction; price-time and no-overfill properties |
| `marketplace_concurrency_test.exs` | **real concurrency** on separate connections: two buyers of one listing (15 rounds), eight bidders at once, eight buyers on one book, a cancel racing a fill |
| `e2e/marketplace_session_test.exs` | two headless clients (oracle on) in Thayd: list, search, bid, buy out, mail pushes; sell order, partial fill, fill, cancel |
| portal `marketplace_live_test.exs` (9) | the page, permissions, GM cancels with audit, charts, switches, the player tab |

The conservation checks sum purses, open rows, uncollected mail and the fees
the books show (trade cuts, taxes, listing fees, auction cuts) against what
the test began with. Breaking a payout by one copper, or removing a row lock,
makes them fail.

## Open questions (for the client)

1. **Does the mail from sender types 4 and 5 show its sender?** The client's code
   says so: it takes the name from the sender's identity, else from the creature,
   and looks at the type for neither (`0x1406b3506` to `0x1406b3606`); subject and
   body are the sent text or text ids for every type. So the mail keeps the system
   senders "Commodities Exchange" and "Auction House", whose names resolve with the
   player-info answer. To confirm in the client. `Mail.lua` gives only type 2 the
   GM mark and a place above all other mail.
2. **`OwnerCharacterId` and `TopBidderCharacterId`** are the character's database
   id; if the client compares them with a different identity form, "own
   auction" and "top bidder" labels will be wrong (the checklist checks both).
3. **Which items the client lists as commodities** comes from a predicate in its
   tables we did not decode (`GetCommodityFamilies`); the server accepts any
   stackable, non-bag, non-retired item. An item the client lists but the
   server refuses shows as "invalid item".
4. **The listing fee shown by the window** (`CreateSellOrderCostBox`) is the
   client's own calculation. Answered 2026-12-10: the server charged
   `max(100, 25% x value x quantity)`; the client takes 25% of the vendor sell
   price with the minimum per item, and the server now does the same
   (`Rules.listing_fee/3`).
5. Does `Price` in the order list mean the total or the unit price? We send the
   total of what is left.
6. Is the refund of the listing fee on a sale expected? We keep it as a sink.

## Not built

* **CREDD exchange** (`ServerCreddExchangeInfo`, `ClientCreddExchange*`,
  `ClientCreddRedeem`, `ServerCreddOperationHistory`, `ServerCreddRedeemResult`):
  a market in account-bound CREDD tokens settled in account currency. It needs
  the account-currency layer and the storefront; its Lua is in
  `MarketplaceCREDD`. Filed as a follow-up.
* A GM command to fill the books with test orders (use two accounts).
* Auction-house filters and sorting by a property do not count the runes and
  imbuements of a listed item, which the client does not show either.

## Client test checklist

As Exile Warrior "Tester" (level 3, Northern Wilds). GM commands are available.
Thayd's market square has Commodities Broker Dusa and Auctioneer Jazper next
to each other (the spawns are in the NF world database for worlds 22 and 51
only).

1. `!teleport coordinates 4030 -842.4 -1831 51`, then
   `!currency character add credits 200000`, `!item add 15891 40` (a crafting
   material, stacks to 99) and `!item add 13176 3` (a level 5 weapon).
2. Click **Auctioneer Jazper** (or Kroma). The Auction House window opens (if it says it is disabled for
   guests, report: the EconomyParticipation entitlement 15 is sent in the
   character list).
3. **List**: pick the weapon, minimum bid 2 silver, buyout 5 silver. The
   cost shown for posting should equal the credits taken (note both). The
   weapon leaves the bag; "My listings" shows it with its time left (about 7
   days).
4. **Search**: the Buy tab, search the weapon's name / its category: your own
   listing shows (marked as yours). Sort by price, time and buyout; page.
5. **Bid with a second account** (log it in as a second client): bid
   below the minimum (refused: bid too low), a valid bid (the money leaves,
   the seller's window shows the bid), a higher bid from the first account
   (outbid notice, the first bid arrives by mail), the buyout (sold; the
   item arrives by mail for the buyer, the credits less 12% for the seller).
6. Cancel a listing without a bid (item comes back by mail, the fee does not),
   and try to cancel one with a bid (refused).
7. **Mail**: open a mailbox. The mails come from "Commodities Exchange" and
   "Auction House" with the item or the credits, "Won", "Sold", "Outbid",
   "Cancelled". Report any mail whose sender is blank.
8. Click **Commodities Broker Dusa**. The Commodities Exchange window opens;
   find the crafting material in its category tree.
9. **Sell**: a sell order for 20 at 1 silver. The 20 leave the bag; "My
   orders" shows it; the window's Top prices show it (1 silver; the available
   count 20).
10. **Buy** from the second account: a Buy Now of 5 (fills; the items arrive
    by mail; the tax shown is at least 5 silver); a buy order of 30 at
    1 silver 50 (fills 15, rests 15: the first account is told of a partial
    fill; the sell order is gone; the second's order rests with its credits
    held). Buy Now with nothing for sale: "no orders found".
11. **Cancel** the resting buy order: the held credits come back by mail (the
    tax does not).
12. The three limits: post a fourth order on one side (refused: too many
    orders; the window shows 3 per side) and a fourth listing.
13. Wait for expiry or ask staff: portal `/admin/marketplace` (needs `market.view`):
    Orders, Auctions, Charts (after some trades), the switches (off: the open
    window closes and refuses; on again), **Cancel** an order and an auction
    (the owner is mailed, the audit log shows it).
14. Log out and in with orders open: the lists come back (Listings window and
    the exchange windows), restart the server: nothing is lost, the orders
    still match.
15. Report: fee shown vs fee taken, sender names on mail, "own listing"
    and "top bidder" labels, the order price shown in the list, any packet the
    client logs as unknown.
