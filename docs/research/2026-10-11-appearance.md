# Account layer, costumes, dyes and vanity pets (2026-10-11)

Master plan foundation F6 and the features built on it: costumes (GitHub #31),
dyes (#32) and vanity pets. Ported from NexusForever (NF) `Account/*`,
`CostumeManager`, `PetCustomisationManager`, `PetEntity` and the spell effect
handlers; the parts NF lacks (the account inventory, charging, dismissing a pet,
admin) are designed from the client. Every server packet is oracle-tested
(`test/client_oracle/account_packets_test.exs`, `appearance_packets_test.exs`);
reader tests are in `test/bezgelor_protocol/packets/world/client_appearance_test.exs`.
Designed values are in `docs/design/designed-values.md`, "Account layer, costumes,
dyes and pets".

## Evidence

| Question | Answer | Source |
|---|---|---|
| Are mounts and pets per account or per character? | **Per character.** The client has no account-level mount or pet list; its mount and pet lists read the character's spell book (`CollectiblesLib.GetMountList`, `GetVanityPetList`, `AbilityBookChange`). An account item that teaches a mount says "you haven't already learned how to use this mount", and a multi-claim item "can be bound to all of your characters". Account-wide are only costume items, dyes (generic unlocks) and account entitlements/currencies. | Lua `VanityPets`, `MountCustomization`; client text table; the protocol has `ServerGenericUnlockAccountList` (dyes only) |
| What are generic unlocks? | All 251 `GenericUnlockEntry` rows are dyes (type 1; `unlockObject` is the `DyeColorRamp`), all account scope. `GetKnownDyes` lists the unlocked entries whose ramp has flag bit 1 and a met prerequisite. | decompiled `GetKnownDyes` (0x1406f8f90) |
| What does `ServerAccountCurrencyGrant` carry? | type (5 bits), **the new balance** (the client stores it and shows the difference as "currency gained"), Signature bonus, Essence bonus (64 bits each). NF's model has an extra u64. | decompiled handler 0x140005730 |
| Where do dyes get applied? | In the costume editor: three dye channels per costume slot (ItemDisplay `dyeChannelFlags`). The "Dye" NPC interaction (0x45) only opens the character customisation window. | Lua `Costumes`, `CharacterCustomization` |
| What does saving a costume cost? | Per **changed** dye channel `ceil(base[channel] x slotFactor x ramp.costMultiplier x 5^((level-10)/10))` credits (min 1) with base 384/256/128 (GameFormula 602), slot factor 1.0 chest/legs, 0.7 head/shoulders, 0.8 feet/hands (GameFormula 1326), weapons free; or a flat 10 service tokens (GameFormula 1176) when anything is charged. Removing or keeping a dye is free. | decompiled `Costume:GetCostOfChanges` (0x140741000, 0x14073faf0, 0x14070c8c0) |
| What may go in a costume? | ItemSlot 1-6 (chest, legs, head, shoulder, feet, hands) and 20 (primary weapon). Unlocking costs 75 copper per item level (GameFormula 1204); an account can unlock 350 items (1203) plus the AdditionalCostumeUnlocks entitlement. | decompiled `Item:GetCostumeUnlockInfo` (0x14041c210) |
| How many costume slots? | RewardProperty CostumeSlots = 4 (base row) + the character's CostumeSlots entitlement (3, max 8), from `RewardPropertyPremiumModifier`. | table rows 21/22 |
| How does the client summon and dismiss a vanity pet? | `GameLib.SummonVanityPet(spellBaseId)` -> `ClientSummonVanityPet`. The window's Dismiss button runs the same summon function, so the same message dismisses. | Lua `VanityPets` |

## What was built

**Account layer** (`BezgelorWorld.Account.*`, `BezgelorDb.Account*`):

- *Currencies.* All 17 AccountCurrencyType currencies, atomic grant/spend with a
  `account_currency_transactions` row (who, why). Packets: `ServerAccountCurrencies`
  (character list), `ServerAccountCurrencyGrant` (every change; per currency at world
  entry).
- *Entitlements.* Account and character scope by `Entitlement.flags`, `maxCount`
  and disabled checks as NF; `ServerAccountEntitlement` / `ServerEntitlement`; the
  character's go into `ServerPlayerCreate`. A change also re-sends the reward
  properties that use the entitlement.
- *Reward properties.* `ServerPremiumRewards` at world entry from the Hybrid
  premium rows (tier = Signature with `account.signature`).
- *Generic unlocks (dyes).* `!dye unlock`, the LearnDyeColor spell effect, and dye
  items from the bags (`ClientItemGenericUnlock`, the item is used up).
- *Account items* (designed; NF has only the messages). Inventory rows and pending
  rows; `ClientAccountItemTake` grants the item to the bags, the entitlement, the
  currency and the unlock set the AccountItem row names, deleting the row first so a
  double click grants once; `ClientPendingAccountItemClaim` moves a pending item to the
  inventory; gifts are refused.

**Costumes** (`Appearance.Costumes`, `CostumeRules`, `BezgelorProtocol.Appearance`):
`ClientCostumeSave` (all of NF's checks plus the ones it leaves as TODO: the item
fits the slot, and the charge), `ClientCostumeSet` (cooldown, caps), unlock from the
bags (charged) and forget. The worn costume is laid over the equipped gear in
`ServerEntityCreate` (players entering view), `ServerEntityVisualUpdate` (changes)
and the character list. Hidden slots (visibility mask) hide gear; costume pieces show
even where nothing is equipped; dyes on an empty slot colour the equipped gear.

**Dyes:** the dye data in the visual packets is the costume's packed ramp indexes
(three 10-bit values and a flag in the top bit; zero when undyed).

**Vanity pets** (`Zone.VanityPets`, `Zone.AppearanceHooks`, `Appearance.Pets`): the
SummonVanityPet / UnlockVanityPet / UnlockPetFlair / LearnDyeColor effects in the
caster; a pet is an entity of type 24 that follows its owner (straight-line walk
commands once a second when 5 m or more behind), is shown to latecomers, removed
when the owner leaves the zone, and summoned again after a teleport. The summon
button toggles. Pet flair and names (`ClientPetCustomisation`,
`ClientPathScientistSetScannerName`) are stored per pet and answered with
`ServerPetCustomisation` or the client's own failure reasons.

**Deleted invented code:** the account-wide mount/pet collection
(`account_collections`, `Collections` account functions); the migration is reversible.

## Persistence

Migration `20261012104500_nexusforever_account_layer_and_appearance`: account
currencies (+ transactions), entitlements, generic unlocks, costume unlocks, account
items and pending items; character costumes, costume items, entitlements, pet flair
and pet customisations. The worn costume is `characters.active_costume_index`
(existing). Vanity pets are `character_collections` rows (type "pet", Spell4 id), as
mounts.

## Admin portal

- **Account page** (`/admin/users/:id`, `AccountLayerComponent`): account currencies
  with grant / revoke / set (`economy.grant_currency`), the recent currency trail,
  entitlements (account, or one of the account's characters; same permission),
  account items: give to the inventory or pending list, remove
  (`economy.grant_items`). Online players' clients are told at once.
- **Character page** (`/admin/characters/:id`, tabs *Costumes* and *Pets*,
  `CharacterAppearanceComponent`): costume slots, saved costumes with pieces and dye
  ramps, clear all (`collections.grant_costumes`); the account's dyes with unlock one /
  unlock all / revoke; vanity pets (teach / forget), pet flair (unlock) and named pets
  (`collections.grant_mounts`).
- **Player portal** (`/characters/:id`): read-only *Costumes*, *Pets* and *Account*
  tabs (currencies, entitlements, account items).
- Every change is in the audit log (`account.currency_*`, `account.entitlement_*`,
  `account.item_*`, `account.dye_*`, `character.costume_clear`, `character.pet_*`).
  Tests: `character_appearance_test.exs`, `account_layer_test.exs`.

## Observability

Log tags `[AccountCurrency]`, `[Entitlement]`, `[Unlock]`, `[AccountItem]`,
`[Costume]`, `[Pet]`, `[Dye]` (info for changes, warning for refusals with the
reason). Telemetry: `[:bezgelor, :account, :currency | :entitlement | :unlock |
:item_granted | :item_taken]`, `[:bezgelor, :costume, :saved | :save_refused | :worn |
:wear_refused | :item_unlocked | :unlock_refused | :item_forgotten]`, `[:bezgelor, :pet,
:summoned | :unlocked | :flair_unlocked | :customisation_refused]`.

## Open questions (need the client)

1. **Currency toasts at world entry.** We send `ServerAccountCurrencyGrant` per
   non-zero balance after `ServerPlayerCreate`, as NF does. If the client's balance is
   already set from the character list, nothing shows; if it had been cleared, each
   balance shows as "gained". Check the login for spurious notices.
2. **Dye data flag.** NF always sets the top bit; we send 0 for an undyed piece. If an
   undyed costume piece looks wrong (tinted), the flag or index 0 is the cause.
3. **Is a pet's follow smooth?** It is a straight-line path every second; there is no
   terrain following. Watch for a pet clipping through hills and for it jumping when
   you teleport inside a zone.
4. **Does the Collectables pet list show a learnt pet as known** (we send an ability
   item at Ability slot 384+ and a book entry per action set, as for mounts) and does the Summon
   button then summon it (a 2 s cast), and Dismiss remove it?
5. **Does the wardrobe show 4 costume slots**, and 6 after `!account entitlement add 3 2`
   with a character? (The slot count comes from `ServerPremiumRewards` property 11.)
6. **Unlock cost level field.** We charge `75 x powerLevel`; the client's preview of the
   cost is what you see in the Unlock window. If the two differ, the field is another
   one (open question 1 in the designed values).
7. **Reward properties from `ServerPremiumRewards`** now apply to bank slots, bags,
   trading, auction and guild access. If some window changes unexpectedly, this is why.

## Client test checklist

As Tester (Exile Warrior, level 3, Northern Wilds); GM commands in Say. The dev server
has `gm_commands_for_all` on.

**Costumes**

1. `!currency character add credits 100000`.
2. `!item add 1126` (Exile's Chestplate), `!item add 1128` (Greaves), `!item add 7244`
   (Soldier's Patrol Cap). Right-click Exile's Chestplate in the bag, "Unlock
   appearance" (costume). Expect the item in the wardrobe and 75 copper charged.
   Or without cost: `!costume unlock 1126`, `!costume unlock 1128`, `!costume unlock 7244`.
3. Open the costume window (holo-wardrobe). Expect 4 costume slots. Put the chest,
   legs and cap in costume 1; hide the helm; save. Expect "Saved" and your model
   unchanged until you equip the costume.
4. Press Equip on costume 1. Expect your look to change at once (the three pieces).
   Press Equip again within 15 s on another costume: the client waits.
5. Relog. Expect the costume still worn, on the character select screen too.
6. Ask a second client to stand next to you: they see the costume. Take it off
   (Equip costume "none"): they see your gear again.
7. `!costume list` shows the costumes; `!costume wear none` / `!costume wear 0` switch
   from chat (relog to see the client's own state follow); `!costume clear` deletes all.

**Dyes**

8. `!dye unlock 1` (Faded Pink Dye), `!dye unlock 3` (Primal Water Dye). Expect a dye
   list in the costume editor with those two (plus "Remove dye").
9. Dye the chestplate's first channel Faded Pink and save with credits. Expect the cost
   shown in the editor to be taken (at level 3: ceil(384 x 0.35 x 5^-0.7) = 44 copper
   for the first channel; the weapon is free). Expect the chest tinted for you and others.
10. Save again unchanged: free. Change one channel only: only that channel charged.
11. `!account currency add servicetoken 25`, then save with "pay with service tokens":
    expect 10 tokens taken and no credits. With fewer than 10: "not enough tokens".
12. A dye item: `!item add 29004` (Spirovine Dye), use it from the bag. Expect the dye
    added to the list and the item used up. (Item use for other items is not built; this
    path is ClientItemGenericUnlock.)
13. Optionally `!dye unlock all` and browse the 251 dyes.

**Vanity pets**

14. `!pet vanity 78178` then open the Collectables window, Pets tab. Expect the pet listed
    as known.
15. Summon it from the window. Expect a 2 s cast, then the pet beside you, following when
    you run. Dismiss: it disappears. `!pet summon 69027` summons the same creature
    directly; `!pet dismiss` removes it.
16. Teleport (`!teleport coordinates ...`): the pet should come with you.
17. A second client sees the pet; log out: the pet is gone for them.
18. `!pet flair 5`, open Mount Customisation or the scanbot customiser: the flair is
    available. Name a pet: the name sticks after a relog.

**Account layer**

19. `!account currency list`; `!account currency add omnibits 40`: expect a "+40 Omnibits"
    notice and the Omnibit total in the store/currency UI.
20. `!account item add 85` (1 Omnibit), open the account inventory (interface menu).
    Expect the item; Take it: expect the item to leave and Omnibits to rise by 1.
    `!account item add 27 pending` then claim it from the pending list.
21. `!account entitlement add 3 2` (character scope): the wardrobe gets 6 slots.
22. Portal: `http://localhost:4000/admin/users/<id>`: grant 10 service tokens, see the
    trail and audit entry; `/admin/characters/<id>` tabs Costumes and Pets.

Report: missing or stuck windows, "Unhandled network message" lines in the client log,
server log lines starting `[Costume]`, `[Pet]`, `[AccountItem]`, `[Unlock]`, and anything
that looks tinted wrongly.
