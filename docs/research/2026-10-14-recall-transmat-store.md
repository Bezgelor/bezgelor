# Recall button, Transmat Terminal feedback, store error, `!bug yes` (player reports 3, 4, 5)

Date: 2026-10-14. Status: **fixed**; client test pending (checklist at the end; GitHub #365).
From the client test of 2026-10-13 (Exile Warrior "Tester", level 14): beads bez-xo4 (report 3,
the store), bez-q6s (report 4, Transmat Terminals), bez-c23 (report 5, "yes"), and the empty Recall
button the player described in chat. Designed values are in `docs/design/designed-values.md`
under "Bank, durability, repair, bind points and recall", "Player bug reports" and "Storefront".

## 1. The Recall button was empty and did nothing

**What the player saw.** After binding at Skywatch's Transmat Terminal the Recall slot on the HUD
showed the default empty icon; clicking it, or "Recall: House" from its menu, did nothing. The
server log has the bind (`[Recall] Tester bound to Skywatch (bind point 18, world 51)`) and then no
ClientStuck, ClientCastSpell or ClientGameCommand: the client never sent anything.

**How the client draws the button.** `RecallFrame.lua` puts an `ActionBarButton` with
`ContentType="GCBar"` and `ContentId` = the recall command (GameCommand ids: GoToBind 0x12 = 18,
GoToHouse 0x13, Warplot 0x15, Illium 0x1C, Thayd 0x1D; `SetDefaultRecallCommand` accepts exactly
the mask `0x302C0000`, `0x1406fbed0`). The button shows when the default command is usable
(`HasBindPoint()` for BindPoint, otherwise always) and refreshes on `AbilityBookChange`,
`PersonaUpdateCharacterStats`, `CharacterCreated`, guild results and the HUD option.

In the client, a GCBar content is a type-3 content object. Each GameCommand has a content class
whose update function names a spell through a GameFormula:

| Command | Update function | Condition | Spell (GameFormula) |
|---|---|---|---|
| GoToBind | `0x14077f830` | a BindPoint row exists for the player's bind point (`+0x1694`) | GF 777 -> Spell4 8568 "Recall - Transmat" (base 7575) |
| GoToHouse | `0x14077f8d0` | the player has a residence (`+0x7508`, from ServerHousingBasics) | GF 778 -> 38408 "Teleport to house" (base 22919) |
| EscapeHouse | `0x14077faa0` | | GF 801 -> 41323 "Housing Escape" (base 25520) |

`FUN_1405c7620` stores the spell's Spell4 id and Spell4Base id in the content; the draw function
`0x1405c8ec0`, case 3, then looks the **Spell4Base id up among the Ability items**
(`0x1403c1780`: the array at `+0xa90`, count `+0xa98`, matching the item id at `+0x40`; that array
is what ServerItemAdd for the Ability location fills, handler `0x1403b8380`). Not found: the
content's strings are cleared (`0x1405cacc0`) and nothing is drawn, the empty icon. The activate
function `0x1405c9900` does the same lookup and returns without casting when the item is missing;
with it, it casts the item like any ability (ClientCastSpell with the item's Ability slot).

NexusForever grants no recall spells, and neither did we: the client had no item for 7575 or
22919, so both the bind recall and the house recall were blank and silent. (ClientStuck, the
`/stuck` window, worked all along; it doesn't go through these buttons.)

**Fix.** Every character knows the three spells as Ability items at slots 500, 501 and 502
(`BezgelorProtocol.AbilityPackets.system_abilities/0`, from GameFormula 777/778/801), with
ability-book entries, sent at world entry like mounts and pets. ClientCastSpell from those slots
casts them (`CastSpellHandler`): 8568 is a 10 s cast whose Teleport effect has no WorldLocation,
which our caster already resolves to the bind point (`{:recall, guid}`, `Zone.ServiceHooks`), with
the 20 minute cooldown that survives a relog (shared with 49881, the `/stuck` recall); 38408's
HousingTeleport and 41323's HousingEscape were already handled. The client still decides when the
buttons show: Recall only with a bind point, House only with a residence; before binding, a level
14 character's default is House (`ResetDefaultCommand`) and that button now works.

## 2. Transmat Terminals gave no feedback (report 4)

The log shows the player bound at 23:22:20 (ClientEntitySelect, ClientCastBindPointSpell, then
`[Recall] Tester bound to Skywatch`) and filed the report five minutes later: the bind worked, the
player saw nothing. We answered ServerBindPoint and a System chat line. The client's own handler
for ServerBindPoint (0x016D, `0x1403cbb10`) stores the id and fires a tutorial trigger (0x4A),
nothing visible; the Recall button doesn't refresh on it either (none of `RecallFrame`'s events).

**Fix** (`BindHandler.success_packets/1`): ServerBindPoint, then ServerSpellUpdate of Recall -
Transmat (its handler `0x1403b9410` fires `AbilityBookChange`, so the Recall button redraws at
once), then a Medium ServerRealmBroadcast "Recall point set: Skywatch." The client shows a Medium
broadcast as large text over the player (`FloatText:OnRealmBroadcastTierMedium`) and adds a Realm
chat line (handler `0x1403ec722`). The wording is ours. An admin's bind (portal, `!bindpoint set`)
sends the bind point and the spell update, without the floater.

**Since 2026-12-23** the server casts Spell4 8566 on ClientCastBindPointSpell, without its two effect
rows. The client sends that message at the right-click, before it asks anything, and opens its Yes/No
window on the cast's ServerSpellStart; without the cast there was no question, and a press bound at
once (`BezgelorWorld.Zone.BindPrompt`). The paragraph below is the state of 2026-10-14.

Open: retail probably also cast Spell4 8566 "Bind to Transmatter Terminal" on the server (a 2.6 s
MoveSpeedMultiplier modifier on the player and an Activate effect on the terminal; the message is
called *Cast*BindPointSpell and carries a cast id). We don't cast it: the speed modifier could
rubber-band the player and the visual is unconfirmed. If the client test shows the bind as too
quiet still, that is the next step.

## 3. The store showed an error when it opened (report 3)

No store traffic in the world log: the client opens the store from the catalog it got at the
character list. `Storefront:OnOpenStore` -> `BuildNavigation` -> `StorefrontLib.GetCategoryTree()`;
an empty tree means `OnStoreError(CatalogUnavailable)`, the error the player saw. The tree function
(`0x1404eae60`) takes the categories **whose parent is 26** (51 when `StorefrontLib.GetIsPTR()`,
`0x1404ead80`) as the top level. Our catalog sent its top-level categories with parent 0, so the
tree was always empty, whatever the offers.

Related constants from the same code: the featured page is category 76 (77 on a PTR; GameFormula
1320, `GetFeaturedCategoryId` `0x1404f1a30`), `kSignatureGoodsCategoryId` 214,
`kProtobucksCategoryId` 216 (`0x1404f2860`).

**Fix.** `Storefront.catalog_packets/0` sends parent 26 for the top-level categories
(`Catalog.root_category_id/0`, config `storefront_root_category`, 51 for a PTR client). No offers
were needed for the error. The featured page (76) stays empty: no banners, no featured offers (#134).
The player's idea, WildStar inside-joke items at absurd prices, is #364.

## 4. Report 5 said only "yes"

Chat sizes in the log reconstruct the conversation: a 487-byte `!bug <words>` (the player's real
description), `!bug 2` (Combat), `!bug yes` (30 bytes), `!bug <n>`, `!bug yes` -> filed. At the
ability list, "yes" was text where a number was expected, which `Conversation` kept as the new
description, replacing the player's words; the next answers sent a report saying "yes". `!bug yes`
with no conversation already did nothing harmful ("There is nothing to send yet").

**Fix.** A bare yes, y, ok, send, no or n before the confirm step changes nothing: "Nothing is sent
yet: first answer with a number from the list." and the question again; at the description step it
is not taken as the description. The player's words of report 5 are lost; the reply asks them to
send it again.

## Tests

* `bezgelor_protocol`: `ability_packets_test` (the three spells, their slots, items and book
  entries); oracle `ability_packets_test` (each recall item accepted whole and rejected cut short,
  the refresh ServerSpellUpdate, and the whole entry sequence for a Warrior with the new items).
* `bezgelor_world`: `storefront_test` (top-level categories under 26, none under 0, every parent
  sent); storefront `oracle_test` (categories accepted whole, rejected cut short);
  `conversation_test` (report 5's sequence keeps the words; yes at the area, quest and description
  steps); e2e `services_session_test` "the Recall button": the items arrive at entry, a bind answers
  ServerBindPoint, ServerSpellUpdate and the broadcast (each checked by the client's parser), and
  ClientCastSpell from slot 500 casts 8568 and lands the player at the terminal.

## Client test checklist

As Tester (level 14, Exile; has a residence). Relog first so the new spells arrive.

1. **Recall button before a bind**: `!bindpoint clear`, relog. *The Recall button shows Recall:
   House with its icon (not empty).* Click it. *10 s cast, then your house.* From the house,
   `!teleport location` back to Algoroc.
2. **Bind feedback**: `!teleport location` to Skywatch (or any Exile terminal); right-click the
   Transmat Terminal, Yes. *"Recall point set: Skywatch." in large text over you and in chat; the
   Recall button changes to Recall - Transmat at once.*
3. **Recall**: walk or teleport away, click the Recall button. *10 s cast (moving cancels it),
   loading screen, you stand in front of the terminal; the button shows a ~20 min cooldown.*
   `!recall reset` and relog to clear it.
4. **Recall menu**: open the small arrow next to Recall. *Two entries, Transmat and House, each with
   an icon.* Pick House, click the button. *You go home.*
5. **Housing Escape**: at the house, the housing bar's Escape (the door icon). *Back where you came
   from.*
6. **Store**: open the in-game store. *No error; the left side lists Mounts, Pets, Style, Housing,
   Account, Fun and Utility; clicking one lists offers.* The Featured page is empty (no banners yet).
7. **`!bug yes`**: `!bug the test words`, `!bug 2`, `!bug yes`. *"Nothing is sent yet: first answer
   with a number from the list." and the ability list again.* `!bug 0`, `!bug yes`. *The report is
   filed with "the test words".* (Or `!bug cancel`.)

Report: an empty or missing Recall icon, no floater, the `[Recall]`, `[Cast]` and `[Store]` server
lines, and any store error text.
