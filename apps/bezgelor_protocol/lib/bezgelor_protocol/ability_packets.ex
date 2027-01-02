defmodule BezgelorProtocol.AbilityPackets do
  @moduledoc """
  A character's abilities and Limited Action Set, and the packets that give them
  to the client on world entry.

  Mirrors NexusForever `SpellManager`:

    * Abilities (`GrantSpells`): every SpellLevel entry for the class at or below
      the character's level without a prerequisite, plus the Class table's innate
      active/passive, primary attack and unarmed attack spells, plus the active
      path's level reward spells up to its path level (`PathManager.GrantPathReward`,
      `BezgelorProtocol.PathPackets`). Each is identified by its Spell4Base id
      (Spell4.base_spell_id), at tier 1; a path ability at the tier its path level has
      granted (`BezgelorData.Paths.ability_tiers/2`), which costs no tier points.
    * Default action set (`ClientCharacterCreateHandler`): the class's level-1
      SpellLevel abilities in LAS slots 0, 1, 2, ...
    * `SendInitialPackets`: one ServerItemAdd per ability (Ability inventory
      location, Spell4Base id as the item id), ServerAbilityBook,
      ServerAbilityPoints, a ServerActionSet and ServerAmpList per spec, and
      ServerCooldownList. Sent right after ServerPlayerCreate.

  Mounts are spells too (NexusForever UnlockMount: `SpellManager.AddSpell` of
  the mount spell's Spell4Base): the character's unlocked mount spells
  (`BezgelorDb.Collections`, by Spell4 id) get ability items and book entries
  like its abilities, so the client's mount list (CollectiblesLib.GetMountList,
  whose bIsKnown is the book entry's) shows them and the mount button casts
  them by their Ability slot. Their items sit at Ability slots 256+ (the bag
  holds 512, NexusForever InventoryLocation.Ability) so that abilities granted
  on level up keep the slots after the class's.

  Every character also knows the **recall spells** (`system_abilities/0`): the client's
  GameCommand buttons for Recall to the bind point (GameFormula 777, Spell4 8568), Recall
  to the house (778, 38408) and the housing bar's Escape (801, 41323) look up the spell's
  Spell4Base among the Ability items and draw nothing, and cast nothing, when it is not
  there (content type 3, `0x1405c8ec0` / `0x1405c9900`, via `0x1403c1780`). Their items
  sit at Ability slots 500+ (designed: above the mount and pet ranges, below the
  bag's 512). Whether the button shows is still the client's rule: Recall needs a bind
  point (`0x14077f830`), House a residence (`0x14077f8d0`).

  Action sets are saved when the player edits them (`BezgelorDb.ActionSets`,
  `BezgelorWorld.Zone.SpecHooks`): the abilities in LAS slots 0 to 11, the
  tier each placed ability is held at, the AMPs taken and the item / macro /
  game command shortcuts of slots 12 to 47. Unsaved sets are empty, except
  set 0, which gets the default. `spec_state/1` is that state; the packets
  below are built from it (`BezgelorData.Abilities` has the arithmetic).

  LAS slot 8 is the **gadget's**. The client puts nothing in it when a gadget is equipped (the
  slot is only ever filled from ServerActionSet, `0x1403b97a0`), so every set says GameCommand 0
  (GadgetAbility) there, one of the client's own 36 command buttons. The client brings them up to
  date in loops over all 36 (`0x14053abec`, `0x1405b3a51`): this one then reads the item worn in
  equipped slot 11 (`0x14077e150`, `0x1403ca1d0`) and shows that item's icon and the cooldown of
  its spell. Without a gadget the slot stays empty (`0x1403c1ea0` leaves out a button of slots 8
  to 11 that has no spell).
  """

  require Logger

  alias BezgelorData.{Abilities, Amps, Store}
  alias BezgelorDb.ActionSets
  alias BezgelorProtocol.{PacketWriter, PathPackets}

  alias BezgelorProtocol.Packets.World.{
    ServerAbilityBook,
    ServerAbilityPoints,
    ServerAbilityRemove,
    ServerActionSet,
    ServerAmpList,
    ServerAmpPowerUpdate,
    ServerCooldownList,
    ServerItemAdd,
    ServerSpellUpdate,
    ServerStanceChanged,
    ServerUnlockedAmps
  }

  @max_action_sets 4
  # ServerSpellUpdate's set index for every set at once (the client's 0x1403baea0).
  @all_specs 4
  # A Provisionary licence's spells ("[Rental Mount]", Spell4Group 576), each with the mount spell it goes with. The UnlockMount
  # row of the three that unlock it (77357, 77503, 80223) lasts as long as the licence.
  @rented_mounts %{77_357 => 77_358, 77_501 => 77_358, 77_503 => 77_504, 77_505 => 77_504, 80_223 => 80_222}
  # Prerequisite type 227 (EldanAugmentation): the AMP gate of the level 16 class abilities.
  @amp_gate_type 227
  # Spell.Prerequisite is in the world app, which depends on this one: called at run time.
  @compile {:no_warn_undefined, BezgelorWorld.Spell.Prerequisite}
  @prerequisite BezgelorWorld.Spell.Prerequisite
  # Spell4SpellTypes id for class abilities (one ability-book entry per spec).
  @spell_type_class_ability 5
  # The gadget's slot, and what fills it: ShortcutType GameCommand, GameCommandType GadgetAbility.
  @gadget_slot 8
  @gadget_shortcut {3, 0}
  # Ability items are client-side spellbook entries, not database items; keep their
  # guids far above database item ids.
  @ability_item_guid_base 0x7000_0000_0000
  # First Ability slot of the mount spells' items, and of the vanity pet spells'.
  @mount_slot_base 256
  @pet_slot_base 384
  # First Ability slot of the recall spells' items (system_abilities/0). Designed.
  @system_slot_base 500
  # GameFormula rows naming the GameCommand spells, with the client data's values as the
  # fallback: 777 GoToBind -> 8568 "Recall - Transmat", 778 GoToHouse -> 38408 "Teleport
  # to house", 801 EscapeHouse -> 41323 "Housing Escape".
  @system_formulas [{777, 8568}, {778, 38_408}, {801, 41_323}]
  # The Transmat Coordinates items (ItemSpecial 8143 / 8144) cast Spell4 70866 / 70867, whose
  # AddSpell rows teach the teleports 70864 (Thayd) and 70865 (Illium). Their Spell4Base ids
  # (47768, 47769) are the abilities RecallFrame lists (GameLib.GetTeleportThaydSpell / Illium).
  @transmat_spells [70864, 70865]
  # Ability slot of each taught teleport's item, fixed per Spell4Base (not by learn order), after the
  # recall spells and before the bag's 512. Designed.
  @transmat_slots %{47768 => 503, 47769 => 504}
  # The client keeps one ability-book entry per action set for every spell whose Spell4 lacks the
  # tag DoesNotUseSpecIndex (6): 4 entries (0x1403ba550), and reads the current set's (bIsActive
  # of AbilityBook.GetAbilitiesList, 0x1403bc9a0). The transmat teleports (Spell4 70864 / 70865,
  # tags Misc and NotAutoActivated) lack it, so their book entry is sent for every set, as a
  # class ability's is; with set 0's alone, a player on set B, C or D has no active teleport and
  # RecallFrame lists neither Thayd nor Illium. A learned mount or vanity pet is sent for every set
  # too: with set 0's alone, the account inventory offered a learned pet again on another set (seen in
  # game: its Prerequisite 39391 -> 37662, type 214 NotEqual the pet's Spell4Base, was met). Only that
  # was wrong: the pet could be summoned there without the entry.

  @type learned_slot :: non_neg_integer() | {:vacant, non_neg_integer()} | nil

  @class_spell_fields [
    :spell4IdInnateAbilityActive00,
    :spell4IdInnateAbilityActive01,
    :spell4IdInnateAbilityActive02,
    :spell4IdInnateAbilityPassive00,
    :spell4IdInnateAbilityPassive01,
    :spell4IdInnateAbilityPassive02,
    :spell4IdAttackPrimary00,
    :spell4IdAttackPrimary01,
    :spell4IdAttackUnarmed00,
    :spell4IdAttackUnarmed01
  ]

  @doc """
  Spell4Base ids the character knows, in grant order.

  A SpellLevel row with a prerequisite is granted only when that prerequisite is an AMP
  gate (Prerequisite type 227, `BezgelorWorld.Spell.Prerequisite`) and `amp_ids`, the ids
  of the AMPs active in the character's action set, meet it. Rows gated by anything else
  (types 11 and 292, the levels 31-50 rows) are not granted. `amp_ids` defaults to the
  saved active set's AMPs, read only when a gated row is within the character's level.
  """
  @spec abilities(map(), [non_neg_integer()] | nil) :: [non_neg_integer()]
  def abilities(%{class: _} = character, amp_ids \\ nil) do
    from_class = class_abilities(character, amp_ids)

    from_path =
      for spell4_id <- PathPackets.ability_spells(character),
          base = spell4_base_id(spell4_id),
          do: base

    Enum.uniq(from_class ++ from_path)
  end

  @doc "The character's class and AMP-granted Spell4Base ids, without Path abilities."
  @spec class_abilities(map(), [non_neg_integer()] | nil) :: [non_neg_integer()]
  def class_abilities(%{class: class_id} = character, amp_ids) do
    level = Map.get(character, :level) || 1
    amps = if amp_ids == nil, do: fn -> saved_amp_ids(character) end, else: fn -> amp_ids end

    from_levels =
      for entry <- Store.get_class_spell_levels(class_id),
          entry.characterLevel <= level,
          gate_met?(entry.prerequisiteId, amps),
          base = spell4_base_id(entry.spell4Id),
          do: base

    from_class =
      case Store.get_class(class_id) do
        {:ok, class} ->
          for field <- @class_spell_fields,
              spell4_id = Map.get(class, field, 0),
              spell4_id > 0,
              base = spell4_base_id(spell4_id),
              do: base

        :error ->
          []
      end

    Enum.uniq(from_levels ++ from_class)
  end

  # No prerequisite grants; an AMP gate (every condition of type 227) grants when it is met
  # by the character's active AMPs; anything else does not. `amps` is a thunk so a character
  # with no gated row in reach never reads the saved action sets.
  defp gate_met?(prerequisite_id, _amps) when prerequisite_id in [0, nil], do: true

  defp gate_met?(prerequisite_id, amps) do
    with {:ok, entry} <- Store.get_prerequisite(prerequisite_id),
         true <- amp_gate?(entry),
         true <- Code.ensure_loaded?(@prerequisite) do
      @prerequisite.met?(prerequisite_id, %{amp_ids: amps.()})
    else
      _ -> false
    end
  end

  defp amp_gate?(entry) do
    types = for i <- 0..2, type = Map.get(entry, :"prerequisiteTypeId#{i}", 0), type != 0, do: type
    types != [] and Enum.all?(types, &(&1 == @amp_gate_type))
  end

  @doc """
  Spell4Base ids of the AMP abilities within the character's level that are not among
  `granted` (the abilities/2 of its active AMPs): SpellLevel rows behind an AMP gate
  (Prerequisite type #{@amp_gate_type}) whose AMP the active set does not hold.

  They go in the ability book at tier 0 (ability_book/5), which the client keeps as an entry
  that is not active: the Action Set Builder lists it locked, with the prerequisite's own
  text, instead of not at all. The client's list (`AbilityBook.GetAbilitiesList`, 0x1403bbb90)
  holds every book entry, `bIsActive` being the current set's tier (0x1403b92a0 stores it,
  0 meaning not active), and gives a tier with a SpellLevel prerequisite `bPrereqLocked` and
  `strPrereqFailure`, which the builder draws on a locked entry (`DrawALockedSpell`). The
  ability becomes usable when Use Set commits its AMP: the zone then grants it (item,
  ServerSpellUpdate, book).
  """
  @spec locked_abilities(map(), [non_neg_integer()]) :: [non_neg_integer()]
  def locked_abilities(%{class: class_id} = character, granted) do
    level = Map.get(character, :level) || 1

    for(
      entry <- Store.get_class_spell_levels(class_id),
      entry.characterLevel <= level,
      entry.prerequisiteId not in [0, nil],
      amp_gated?(entry.prerequisiteId),
      base = spell4_base_id(entry.spell4Id),
      base not in granted,
      do: base
    )
    |> Enum.uniq()
  end

  def locked_abilities(_character, _granted), do: []

  defp amp_gated?(prerequisite_id) do
    case Store.get_prerequisite(prerequisite_id) do
      {:ok, entry} -> amp_gate?(entry)
      _ -> false
    end
  end

  defp saved_amp_ids(character), do: active_amp_ids(load_state(character))

  @doc """
  Spell4Base ids of the AMP-gated SpellLevel rows within the character's level that the AMPs
  `amp_ids` grant: the part of `abilities/2` an action set's own AMPs decide.
  """
  @spec amp_granted(map(), [non_neg_integer()]) :: [non_neg_integer()]
  def amp_granted(%{class: class_id} = character, amp_ids) when is_list(amp_ids) and amp_ids != [] do
    level = Map.get(character, :level) || 1

    for entry <- Store.get_class_spell_levels(class_id),
        entry.characterLevel <= level,
        entry.prerequisiteId not in [0, nil],
        gate_met?(entry.prerequisiteId, fn -> amp_ids end),
        base = spell4_base_id(entry.spell4Id),
        uniq: true,
        do: base
  end

  def amp_granted(_character, _amp_ids), do: []

  @doc "The ids of the AMPs in the active set of an action set state."
  @spec active_amp_ids(ActionSets.state()) :: [non_neg_integer()]
  def active_amp_ids(state), do: get_in(state, [:sets, state.active, :amps]) || []

  @doc """
  Spell4Base ids of the character's unlocked mount spells, in unlock order
  (their Ability slots are #{@mount_slot_base}, #{@mount_slot_base + 1}, ...).
  """
  @spec mount_abilities(map()) :: [non_neg_integer()]
  def mount_abilities(character) do
    character
    |> unlocked_mount_spells()
    |> Enum.map(&spell4_base_id/1)
    |> Enum.reject(&is_nil/1)
    |> Enum.uniq()
  end

  defp unlocked_mount_spells(%{id: id}) when is_integer(id) do
    BezgelorDb.Collections.get_character_mounts(id)
  rescue
    _ -> []
  catch
    :exit, _ -> []
  end

  defp unlocked_mount_spells(_character), do: []

  @doc "Which of these Spell4Base ids are the mounts of a Provisionary licence (`rented_mount/1`)."
  @spec rented_mounts([non_neg_integer()]) :: [non_neg_integer()]
  def rented_mounts(bases) do
    rented = @rented_mounts |> Map.values() |> Enum.uniq() |> Enum.map(&spell4_base_id/1)
    Enum.filter(bases, &(&1 in rented))
  end

  @doc "The Spell4Base id of the mount a Provisionary licence's spell rents out, or nil for any other spell."
  @spec rented_mount(non_neg_integer() | nil) :: non_neg_integer() | nil
  def rented_mount(spell4_id) do
    with mount when is_integer(mount) <- @rented_mounts[spell4_id], do: spell4_base_id(mount)
  end

  @doc "The Spell4Base id of a mount spell that a Provisionary licence rents out, or nil for any other spell."
  @spec rented_mount_base(non_neg_integer() | nil) :: non_neg_integer() | nil
  def rented_mount_base(spell4_id) do
    if spell4_id in Map.values(@rented_mounts), do: spell4_base_id(spell4_id)
  end

  @doc """
  The update that puts a rented mount in the client's book (`known?`) or takes it out, in every action set. Its ability item
  stays in its slot either way: only a spell that is in the book as not known can be made known again without a new item
  (handler 0x1403b9410).
  """
  @spec rented_mount_packet(non_neg_integer(), boolean()) :: {atom(), binary()}
  def rented_mount_packet(base, known?) do
    encode(%ServerSpellUpdate{
      spell4_base_id: base,
      tier_index: if(known?, do: 1, else: 0),
      spec_index: @all_specs,
      activated: known?
    })
  end

  @doc "The Ability slot of a mount spell's item (`index` in mount_abilities/1)."
  @spec mount_slot(non_neg_integer()) :: non_neg_integer()
  def mount_slot(index), do: @mount_slot_base + index

  @doc """
  Spell4Base ids of the character's unlocked vanity pet spells, in unlock order.
  Like mounts, a vanity pet is a spell (NexusForever UnlockVanityPet:
  `SpellManager.AddSpell`): it gets an ability item and a book entry so the
  client's pet list (CollectiblesLib.GetVanityPetList) shows it as known. Their
  items sit at Ability slots #{@pet_slot_base}+.
  """
  @spec pet_abilities(map()) :: [non_neg_integer()]
  def pet_abilities(character) do
    character
    |> unlocked_pet_spells()
    |> Enum.map(&spell4_base_id/1)
    |> Enum.reject(&is_nil/1)
    |> Enum.uniq()
  end

  defp unlocked_pet_spells(%{id: id}) when is_integer(id) do
    BezgelorDb.Collections.get_character_pets(id)
  rescue
    _ -> []
  catch
    :exit, _ -> []
  end

  defp unlocked_pet_spells(_character), do: []

  @doc "The Ability slot of a vanity pet spell's item (`index` in pet_abilities/1)."
  @spec pet_slot(non_neg_integer()) :: non_neg_integer()
  def pet_slot(index), do: @pet_slot_base + index

  @doc """
  Packets for a vanity pet spell the character just unlocked (NexusForever
  HandleEffectUnlockVanityPet: AddSpell - its ability item, ServerSpellUpdate -
  then the unlock message; NexusForever sends ServerUnlockMount there, the
  client's ServerUnlockVanityPet is the right one), with its ability-book entry for
  every action set, as at login (the update names set 0 only). `index` is its place
  among the character's pet abilities.
  """
  @spec pet_unlock_packets(map(), non_neg_integer(), non_neg_integer()) :: [{atom(), binary()}]
  def pet_unlock_packets(character, spell4_id, index) do
    case spell4_base_id(spell4_id) do
      nil ->
        []

      base ->
        [
          encode(pet_item(character, base, index)),
          encode(%BezgelorProtocol.Packets.World.ServerSpellUpdate{
            spell4_base_id: base,
            tier_index: 1,
            activated: true
          }),
          encode(ability_book([], %{}, [], [base])),
          encode(%BezgelorProtocol.Packets.World.ServerUnlockVanityPet{spell4_id: spell4_id})
        ]
    end
  end

  defp pet_item(character, base, index) do
    %ServerItemAdd{
      guid: @ability_item_guid_base + character.id * 1_000 + pet_slot(index),
      item_id: base,
      location: :ability,
      bag_index: pet_slot(index),
      stack_count: 1,
      durability: 0.0
    }
  end

  @doc "The mount abilities' first Ability slot."
  def mount_slot_base, do: @mount_slot_base

  @doc """
  Spell4Base ids of the recall spells every character knows, in slot order (Ability
  slots #{@system_slot_base}, #{@system_slot_base + 1}, ...): Recall - Transmat, Recall
  to the house, Housing Escape (the spells GameFormula 777, 778 and 801 name).
  """
  @spec system_abilities() :: [non_neg_integer()]
  def system_abilities do
    for {formula, default} <- @system_formulas,
        base = spell4_base_id(formula_spell(formula, default)),
        do: base
  end

  @doc """
  Spell4Base ids of the taught transmat teleports (the Transmat Coordinates items), Thayd first,
  for the Spell4 ids a character has learned (`learned`). Other learned spells are ignored.
  """
  @spec transmat_abilities_for([non_neg_integer()]) :: [non_neg_integer()]
  def transmat_abilities_for(learned) do
    @transmat_spells
    |> Enum.filter(&(&1 in learned))
    |> Enum.map(&spell4_base_id/1)
    |> Enum.reject(&is_nil/1)
  end

  @doc "The Spell4Base ids of the transmat teleports a character has learned (its spell collection)."
  @spec transmat_abilities(map()) :: [non_neg_integer()]
  def transmat_abilities(character) do
    character
    |> learned_spells()
    |> transmat_abilities_for()
  end

  @doc "The Ability slot of a transmat teleport's item, by its Spell4Base (503 Thayd, 504 Illium)."
  @spec transmat_slot(non_neg_integer()) :: non_neg_integer()
  def transmat_slot(base), do: Map.fetch!(@transmat_slots, base)

  @doc "The Spell4Base of the transmat teleport whose item sits at Ability slot `slot` (503 Thayd, 504 Illium), else nil."
  @spec transmat_base_at(non_neg_integer()) :: non_neg_integer() | nil
  def transmat_base_at(slot),
    do: Enum.find_value(@transmat_slots, fn {base, at} -> if at == slot, do: base end)

  @doc """
  Packets for a transmat teleport a Transmat Coordinates item just taught: its ability item, a
  ServerSpellUpdate (as a mount unlock sends them) and its ability-book entry for every action set
  (the update names set 0 only). `[]` for a spell that is not a transmat teleport.
  """
  @spec transmat_unlock_packets(map(), non_neg_integer()) :: [{atom(), binary()}]
  def transmat_unlock_packets(character, spell4_id) do
    with true <- spell4_id in @transmat_spells,
         base when is_integer(base) <- spell4_base_id(spell4_id) do
      [
        encode(transmat_item(character, base)),
        encode(%ServerSpellUpdate{spell4_base_id: base, tier_index: 1, activated: true}),
        encode(ability_book([base], %{}))
      ]
    else
      _ -> []
    end
  end

  defp transmat_item(character, base) do
    slot = transmat_slot(base)

    %ServerItemAdd{
      guid: @ability_item_guid_base + character.id * 1_000 + slot,
      item_id: base,
      location: :ability,
      bag_index: slot,
      stack_count: 1,
      durability: 0.0
    }
  end

  defp learned_spells(%{id: id}) when is_integer(id) do
    BezgelorDb.Collections.get_character_spells(id)
  rescue
    e ->
      Logger.warning("[Abilities] learned spells of character #{id} not read: #{Exception.message(e)}")
      []
  catch
    :exit, reason ->
      Logger.warning("[Abilities] learned spells of character #{id} not read: #{inspect(reason)}")
      []
  end

  defp learned_spells(_character), do: []

  @doc "The recall spells' first Ability slot."
  def system_slot_base, do: @system_slot_base

  @doc "The Ability slot of a recall spell (`index` in system_abilities/0)."
  @spec system_slot(non_neg_integer()) :: non_neg_integer()
  def system_slot(index), do: @system_slot_base + index

  @doc "The Spell4Base id of the Recall - Transmat spell (GameFormula 777)."
  @spec recall_bind_base() :: non_neg_integer() | nil
  def recall_bind_base, do: spell4_base_id(formula_spell(777, 8568))

  defp formula_spell(formula, default) do
    case Store.get_game_formula(formula) do
      {:ok, %{dataint0: spell}} when is_integer(spell) and spell > 0 -> spell
      _ -> default
    end
  end

  defp system_item(character, base, index) do
    %ServerItemAdd{
      guid: @ability_item_guid_base + character.id * 1_000 + system_slot(index),
      item_id: base,
      location: :ability,
      bag_index: system_slot(index),
      stack_count: 1,
      durability: 0.0
    }
  end

  @doc """
  Packets for a mount spell the character just unlocked (NexusForever
  HandleEffectUnlockMount: AddSpell - its ability item, ServerSpellUpdate -
  then ServerUnlockMount), with its ability-book entry for every action set, as at
  login (the update names set 0 only). `index` is its place among the character's
  mount abilities.
  """
  @spec mount_unlock_packets(map(), non_neg_integer(), non_neg_integer()) :: [{atom(), binary()}]
  def mount_unlock_packets(character, spell4_id, index) do
    case spell4_base_id(spell4_id) do
      nil ->
        []

      base ->
        [
          encode(mount_item(character, base, index)),
          encode(%BezgelorProtocol.Packets.World.ServerSpellUpdate{
            spell4_base_id: base,
            tier_index: 1,
            activated: true
          }),
          encode(ability_book([], %{}, [], [base])),
          encode(%BezgelorProtocol.Packets.World.ServerUnlockMount{spell4_id: spell4_id})
        ]
    end
  end

  defp mount_item(character, base, index) do
    %ServerItemAdd{
      guid: @ability_item_guid_base + character.id * 1_000 + mount_slot(index),
      item_id: base,
      location: :ability,
      bag_index: mount_slot(index),
      stack_count: 1,
      durability: 0.0
    }
  end

  @doc "Default LAS for spec 0: the class's level-1 abilities in slots 0, 1, 2, ..."
  @spec default_action_set(map()) :: %{non_neg_integer() => non_neg_integer()}
  def default_action_set(%{class: class_id}) do
    class_id
    |> Store.get_class_spell_levels()
    |> Enum.filter(&(&1.characterLevel == 1))
    |> Enum.map(&spell4_base_id(&1.spell4Id))
    |> Enum.reject(&is_nil/1)
    |> Enum.uniq()
    |> Enum.with_index()
    |> Map.new(fn {base, slot} -> {slot, base} end)
  end

  @doc """
  The character's saved Limited Action Set state (`BezgelorDb.ActionSets`) with
  the defaults filled in: set 0 gets the class's level-1 abilities when it was
  never saved, and abilities the character doesn't know are dropped from every
  set (with their tiers). An AMP-gated ability is known to the sets whose own
  AMPs grant it: it stays on such a set's bar while another set is active, and
  leaves any other set's. The effective build also respects the character's
  level after an admin decrease. When dormant ranks return but no longer all
  fit, the last accepted allocation takes priority. Reading does not rewrite
  saved choices.
  An unreachable database gives the default state.
  """
  @spec spec_state(map()) :: ActionSets.state()
  def spec_state(character), do: character |> load_state() |> with_defaults(character)

  @doc "`spec_state/1` for a state already loaded (the zone's)."
  @spec with_defaults(ActionSets.state(), map()) :: ActionSets.state()
  def with_defaults(state, character) do
    level = Map.get(character, :level) || 1
    state = level_choices(state, character.class, level)
    active = active_amp_ids(state)
    known = abilities(character, active)
    ungated = known -- amp_granted(character, active)

    gadget =
      if Enum.any?(state.sets, fn {_spec, set} -> Map.has_key?(set.slots, 8) end),
        do: equipped_gadget_base(character)

    sets =
      Map.new(0..(@max_action_sets - 1), fn spec ->
        set =
          case Map.get(state.sets, spec) do
            nil when spec == 0 -> %{ActionSets.empty_set() | slots: default_action_set(character)}
            nil -> ActionSets.empty_set()
            saved -> saved
          end

        # A set keeps the gated abilities its own AMPs grant, whichever set is active.
        allowed =
          if set.amps == active, do: known, else: ungated ++ amp_granted(character, set.amps)

        slots = usable_slots(set.slots, allowed, level, gadget)

        tiers = tiers_at_level(set.tiers, slots, level)
        preferred = Map.get(set, :preferred_tiers, %{})
        tiers = tiers_within_budget(tiers, preferred, level, state.bonus_tier_points)
        {spec, set |> Map.delete(:preferred_tiers) |> Map.merge(%{slots: slots, tiers: tiers})}
      end)

    %{state | sets: sets}
  end

  @doc "Ranks that would become usable from a saved set on entry, before applying the tier-point budget."
  @spec eligible_saved_tiers(
          ActionSets.set(),
          map(),
          non_neg_integer(),
          {:ok, non_neg_integer() | nil} | {:error, :storage_unavailable} | nil
        ) :: %{non_neg_integer() => pos_integer()}
  def eligible_saved_tiers(set, character, bonus_power, gadget) do
    level = Map.get(character, :level) || 1
    amps = usable_amps(set.amps, Abilities.amp_power(level, bonus_power))
    slots = usable_slots(set.slots, abilities(character, amps), level, gadget)
    tiers_at_level(set.tiers, slots, level)
  end

  defp usable_slots(slots, allowed, level, gadget) do
    Map.filter(slots, fn
      # An unavailable inventory cannot establish that a saved Gadget is stale.
      {8, base} -> gadget == {:ok, base} or gadget == {:error, :storage_unavailable}
      {slot, base} -> base in allowed and Abilities.slot_unlocked?(slot, level)
    end)
  end

  defp level_choices(state, class, level) do
    active =
      if Abilities.spec_unlocked?(state.active, level, state.unlocked_specs),
        do: state.active,
        else: 0

    innate =
      if state.innate != 0 and Code.ensure_loaded?(@prerequisite) and
           state.innate not in @prerequisite.stances(class, level),
         do: 0,
         else: state.innate

    power = Abilities.amp_power(level, state.bonus_power)

    sets =
      Map.new(state.sets, fn {index, set} ->
        {index, %{set | amps: usable_amps(set.amps, power)}}
      end)

    %{state | active: active, innate: innate, sets: sets}
  end

  # Do not pick an arbitrary subset out of a prerequisite-dependent allocation.
  defp usable_amps(amps, power), do: if(Amps.power_used(amps) > power, do: [], else: amps)

  defp tiers_at_level(tiers, slots, level) do
    placed = Map.values(slots)

    for {base, tier} <- tiers,
        base in placed,
        usable = Abilities.tier_at_level(tier, level),
        usable > 1,
        into: %{},
        do: {base, usable}
  end

  defp tiers_within_budget(tiers, preferred, level, bonus) do
    if Abilities.available_tier_points(level, bonus, tiers) >= 0 do
      tiers
    else
      accepted =
        for {base, rank} <- preferred,
            {:ok, eligible} <- [Map.fetch(tiers, base)],
            usable = min(eligible, Abilities.tier_at_level(rank, level)),
            usable > 1,
            into: %{},
            do: {base, usable}

      if Abilities.available_tier_points(level, bonus, accepted) >= 0, do: accepted, else: %{}
    end
  end

  @doc "Read the equipped Gadget's activation Spell4Base, distinguishing an empty slot from a failed read."
  @spec equipped_gadget_base(map()) :: {:ok, non_neg_integer() | nil} | {:error, :storage_unavailable}
  def equipped_gadget_base(%{id: id}) when is_integer(id) do
    with {:ok, %{item_id: item_id}} <- read_equipped_gadget(id),
         %{spell4IdOnActivate: spell} when is_integer(spell) and spell > 0 <-
           Store.get_item_special(item_id) do
      {:ok, spell4_base_id(spell)}
    else
      {:error, :storage_unavailable} = error -> error
      _ -> {:ok, nil}
    end
  end

  def equipped_gadget_base(_character), do: {:ok, nil}

  defp read_equipped_gadget(id) do
    # ActionSlotPrereq 8243 names ItemSlot 46 (ArmorGadget), whose equipped bit is 11.
    {:ok, BezgelorDb.Inventory.get_item_at(id, :equipped, 0, 11)}
  rescue
    _ -> {:error, :storage_unavailable}
  catch
    :exit, _ -> {:error, :storage_unavailable}
  end

  defp load_state(%{id: id}) when is_integer(id) do
    ActionSets.load(id)
  rescue
    _ -> ActionSets.new_state()
  catch
    :exit, _ -> ActionSets.new_state()
  end

  defp load_state(_character), do: ActionSets.new_state()

  @doc """
  The character's action set for a spec: the abilities in its slots
  (`%{slot => spell4_base_id}`). `state` is `spec_state/1`'s.
  """
  @spec action_set(map(), non_neg_integer(), ActionSets.state() | nil) ::
          %{non_neg_integer() => non_neg_integer()}
  def action_set(character, spec, state \\ nil) do
    state = state || spec_state(character)
    get_in(state, [:sets, spec, :slots]) || %{}
  end

  @doc """
  The ServerActionSet packet struct for one set of a state. The gadget's slot always holds the
  client's own gadget button (see the moduledoc), whatever ability the set was saved with there.
  """
  @spec action_set_packet(ActionSets.state(), non_neg_integer(), pos_integer(), non_neg_integer()) ::
          %ServerActionSet{}
  def action_set_packet(state, spec, level, result \\ 1) do
    set = Map.get(state.sets, spec) || ActionSets.empty_set()

    %ServerActionSet{
      spec_index: spec,
      unlocked: if(Abilities.spec_unlocked?(spec, level, state.unlocked_specs), do: 1, else: 0),
      result: result,
      spells: Map.delete(set.slots, @gadget_slot),
      shortcuts: Map.put(set.shortcuts, @gadget_slot, @gadget_shortcut)
    }
  end

  @doc "The ServerAmpList packet struct for one set of a state."
  @spec amp_list_packet(ActionSets.state(), non_neg_integer()) :: %ServerAmpList{}
  def amp_list_packet(state, spec) do
    %ServerAmpList{spec_index: spec, amps: get_in(state, [:sets, spec, :amps]) || []}
  end

  @doc "ServerAbilityPoints for the active set: points left and the total."
  @spec ability_points_packet(ActionSets.state(), pos_integer()) :: %ServerAbilityPoints{}
  def ability_points_packet(state, level) do
    tiers = get_in(state, [:sets, state.active, :tiers]) || %{}

    %ServerAbilityPoints{
      ability_points: max(Abilities.available_tier_points(level, state.bonus_tier_points, tiers), 0),
      total_ability_points: Abilities.tier_points(level) + state.bonus_tier_points
    }
  end

  @doc """
  Encoded `{opcode, payload}` packets to send after ServerPlayerCreate.
  `cooldowns` (`%{spell4_id => remaining_ms}`) go in ServerCooldownList
  (NexusForever SpellManager.SendInitialPackets; after a teleport, the
  cooldowns carried over). Shared cooldowns keep the group and source Spell4
  together (`%{group_id => {spell4_id, remaining_ms}}`).
  """
  @spec initial_packets(map(), map(), ActionSets.state() | nil, map()) :: [{atom(), binary()}]
  def initial_packets(character, cooldowns \\ %{}, state \\ nil, shared_cooldowns \\ %{}) do
    state = state || spec_state(character)
    abilities = abilities(character, active_amp_ids(state))
    level = Map.get(character, :level) || 1

    item_packets =
      abilities
      |> Enum.with_index()
      |> Enum.map(fn {base, index} ->
        encode(%ServerItemAdd{
          guid: @ability_item_guid_base + character.id * 1_000 + index,
          item_id: base,
          location: :ability,
          bag_index: index,
          stack_count: 1,
          durability: 0.0
        })
      end)

    mounts = mount_abilities(character)

    mount_items =
      mounts
      |> Enum.with_index()
      |> Enum.map(fn {base, index} -> encode(mount_item(character, base, index)) end)

    pets = pet_abilities(character)

    pet_items =
      pets
      |> Enum.with_index()
      |> Enum.map(fn {base, index} -> encode(pet_item(character, base, index)) end)

    system = system_abilities()

    system_items =
      system
      |> Enum.with_index()
      |> Enum.map(fn {base, index} -> encode(system_item(character, base, index)) end)

    transmats = transmat_abilities(character)

    transmat_items = Enum.map(transmats, &encode(transmat_item(character, &1)))

    book =
      encode(
        ability_book(
          abilities ++ system ++ transmats,
          state,
          locked_abilities(character, abilities),
          mounts ++ pets,
          PathPackets.ability_tiers(character)
        )
      )
    points = encode(ability_points_packet(state, level))

    action_sets = for spec <- 0..(@max_action_sets - 1), do: encode(action_set_packet(state, spec, level))

    amps = for spec <- 0..(@max_action_sets - 1), do: encode(amp_list_packet(state, spec))

    # AMP power beyond the level's, and the inlaid AMPs unlocked: the AMP window needs both
    amp_state =
      [encode(%ServerAmpPowerUpdate{bonus_power: state.bonus_power})] ++
        if state.unlocked_amps == [],
          do: [],
          else: [encode(%ServerUnlockedAmps{amps: Enum.take(state.unlocked_amps, 54)})]

    running =
      for {spell4_id, ms} <- Enum.sort(cooldowns),
          ms > 0,
          do: %{spell_id: spell4_id, time_remaining_ms: ms}

    shared =
      for {group, {spell4_id, ms}} <- Enum.sort(shared_cooldowns),
          ms > 0,
          do: %{spell_id: spell4_id, shared_cooldown_id: group, time_remaining_ms: ms}

    cooldown_list = %ServerCooldownList{cooldowns: running ++ shared}

    item_packets ++
      mount_items ++
      pet_items ++
      system_items ++
      transmat_items ++
      [book, points] ++
      action_sets ++
      amps ++
      amp_state ++
      [encode(cooldown_list), encode(%ServerStanceChanged{innate_index: state.innate})]
  end

  @doc """
  The ServerAbilityBook of a state: every ability once, class abilities once
  per action set at the tier that set holds them at. The `locked` abilities
  (locked_abilities/2) are listed at tier 0 in every set: in the book, not active. The
  `collected` mounts and vanity pets are listed at tier 1 in every set: known on all of them.

  With an Engineer's bot goes the ability its button becomes (pet_switch_base/1), at the bot's
  tier. The client swaps the button only for a spell of the book: it looks its Spell4Base up
  there (0x140565020, 0x1403bad30) and keeps the summon when it is missing. The ability builder
  does not list it, as it asks by spell tag and these have none.

  `path_tiers` are the path abilities' tiers (Spell4Base id => tier).
  """
  @spec ability_book(
          [non_neg_integer()],
          ActionSets.state(),
          [non_neg_integer()],
          [non_neg_integer()],
          map()
        ) :: %ServerAbilityBook{}
  def ability_book(bases, state, locked \\ [], collected \\ [], path_tiers \\ %{}) do
    %ServerAbilityBook{
      spells:
        Enum.flat_map(bases, &with_pet_switch(&1, book_entries(&1, state, path_tiers[&1]))) ++
          Enum.flat_map(locked, &book_entries(&1, state, 0)) ++
          for(
            base <- collected,
            spec <- 0..(@max_action_sets - 1),
            do: %{spell4_base_id: base, tier: 1, spec_index: spec}
          )
    }
  end

  defp with_pet_switch(base, entries) do
    case pet_switch_base(base) do
      nil -> entries
      switch -> entries ++ Enum.map(entries, &%{&1 | spell4_base_id: switch})
    end
  end

  @doc """
  The Spell4Base id of the ability a summon's button becomes while its pet is out
  (Spell4.spell4IdPetSwitch: Artillerybot 27002, Barrage 34051), or nil.
  """
  @spec pet_switch_base(non_neg_integer()) :: non_neg_integer() | nil
  def pet_switch_base(base) do
    with {:ok, %{id: summon}} <- Store.get_spell4_for_tier(base, 1),
         switch when is_integer(switch) and switch > 0 <-
           Map.get(Store.get_spell4_aura(summon), :spell4IdPetSwitch) do
      spell4_base_id(switch)
    else
      _ -> nil
    end
  end

  @doc """
  The ServerSpellUpdates that set ability `base` to `tier` in one action set of the client's
  book, with the ability its button becomes (pet_switch_base/1). Both must be in the book.
  """
  @spec tier_updates(non_neg_integer(), pos_integer(), non_neg_integer()) :: [
          %ServerSpellUpdate{}
        ]
  def tier_updates(base, tier, spec \\ 0) do
    for id <- book_bases(base) do
      %ServerSpellUpdate{spell4_base_id: id, tier_index: tier, spec_index: spec, activated: true}
    end
  end

  # An ability's own Spell4Base and, for a summon, that of what its button becomes.
  defp book_bases(base), do: Enum.reject([base, pet_switch_base(base)], &is_nil/1)

  @doc """
  Packets for the abilities a character gains on reaching its current level
  from `old_level` (NexusForever `SpellManager.GrantSpells` on level up, which
  `AddSpell`s each new one: its ability item via `Inventory.SpellCreate`, then
  ServerSpellUpdate). Returns the new Spell4Base ids and the encoded packets.
  """
  @spec level_up_packets(map(), pos_integer(), [non_neg_integer()] | nil) ::
          {[non_neg_integer()], [{atom(), binary()}]}
  def level_up_packets(character, old_level, amp_ids \\ nil) do
    {_slots, added, packets} = grant_level_up_abilities(character, old_level, amp_ids, nil)
    {added, packets}
  end

  @doc "Grant a new level's abilities against the player's current Ability slots."
  def grant_level_up_abilities(character, old_level, amp_ids, slots) do
    before = abilities(%{character | level: old_level}, amp_ids)
    new = abilities(character, amp_ids) -- before
    grant_abilities(character, slots || before, new)
  end

  @doc """
  The character's ability list as the client holds it in play, with a slot per Ability item:
  a removed ability keeps its slot reserved until the inventory is rebuilt.
  Casts carry only the index, so another spell must not take that slot.
  """
  @spec drop_abilities([learned_slot()], [non_neg_integer()]) :: [learned_slot()]
  def drop_abilities(list, bases) do
    Enum.map(list, fn slot -> if slot in bases, do: {:vacant, slot}, else: slot end)
  end

  @doc "The Spell4Base ids in occupied ability slots."
  @spec present([learned_slot()]) :: [non_neg_integer()]
  def present(list), do: Enum.filter(list, &is_integer/1)

  @doc "The active learned spell at an index, if any."
  @spec learned_at([learned_slot()], non_neg_integer()) :: non_neg_integer() | nil
  def learned_at(slots, index) do
    case Enum.at(slots, index) do
      base when is_integer(base) -> base
      _ -> nil
    end
  end

  @doc """
  Packets that take abilities out of a character's spell book in play, per `{index, base}`:

    * the ability item at Ability slot `index` leaves (ServerAbilityRemove). The client keeps
      ability items apart from its other items, and a ServerItemDelete of one changes nothing:
      the client would go on casting the ability from that slot;
    * the ability's book entries are unlearned in every set (ServerSpellUpdate not activated,
      set index #{@all_specs}: handler 0x1403b9410 sets their tier to 0). ServerAbilityBook
      only adds and updates entries, so without this the ability builder would go on offering
      the ability, and a set saved with it would be refused. What a summon's button becomes
      (pet_switch_base/1) goes with it.
  """
  @spec removal_packets(map(), [{non_neg_integer(), non_neg_integer()}]) :: [{atom(), binary()}]
  def removal_packets(_character, positions) do
    for {index, base} <- positions,
        packet <- [
          %ServerAbilityRemove{bag_index: index}
          | Enum.map(book_bases(base), fn id ->
              %ServerSpellUpdate{spell4_base_id: id, tier_index: 0, spec_index: @all_specs, activated: false}
            end)
        ],
        do: encode(packet)
  end

  @doc """
  The ServerAbilityBook for a character whose class abilities are `abilities` (Spell4Base ids,
  without removed slots) in an action set state: the same entries `initial_packets/3` sends,
  mounts, vanity pets, recall spells and the locked AMP abilities (locked_abilities/2) included.
  Rented mounts are left out, so that their entry stays as it is (`rented_mount_packet/2`).
  `path_tiers` are the path abilities' tiers, by default those of the character's stored path level.
  """
  @spec book_packet(map(), [non_neg_integer()], ActionSets.state(), map() | nil) ::
          %ServerAbilityBook{}
  def book_packet(character, abilities, state, path_tiers \\ nil) do
    mounts = mount_abilities(character)

    ability_book(
      abilities ++ system_abilities() ++ transmat_abilities(character),
      state,
      locked_abilities(character, abilities),
      (mounts -- rented_mounts(mounts)) ++ pet_abilities(character),
      path_tiers || PathPackets.ability_tiers(character)
    )
  end

  @doc """
  Grant learned abilities in play without moving occupied slots. A vacated
  slot can only be filled by its former spell. New spells use never-assigned
  slots below the mount range. Return the new slot list, the bases actually
  placed, and their ServerItemAdd and ServerSpellUpdate packets, with a
  ServerAbilityBook for a summon whose button changes (pet_switch_base/1).
  """
  @spec grant_abilities(map(), [learned_slot()], [non_neg_integer()]) ::
          {[learned_slot()], [non_neg_integer()], [{atom(), binary()}]}
  def grant_abilities(character, slots, bases) do
    {returning, pending} =
      Enum.split_with(Enum.uniq(bases) -- slots, &({:vacant, &1} in slots))

    {slots, {remaining, reused}} =
      slots
      |> Enum.with_index()
      |> Enum.map_reduce({pending, []}, fn
        {{:vacant, base} = slot, index}, {rest, added} when index < @mount_slot_base ->
          if base in returning, do: {base, {rest, [{base, index} | added]}}, else: {slot, {rest, added}}

        {nil, index}, {[base | rest], added} when index < @mount_slot_base ->
          {base, {rest, [{base, index} | added]}}

        {base, _index}, acc ->
          {base, acc}
      end)

    first_index = length(slots)
    appended = Enum.take(remaining, max(0, @mount_slot_base - first_index))
    placed = Enum.reverse(reused, Enum.with_index(appended, first_index))
    {slots ++ appended, Enum.map(placed, &elem(&1, 0)), added_packets(character, placed)}
  end

  defp added_packets(character, placed) do
    placed
    |> Enum.flat_map(fn {base, index} ->
      [
        encode(%ServerItemAdd{
          guid: @ability_item_guid_base + character.id * 1_000 + index,
          item_id: base,
          location: :ability,
          bag_index: index,
          stack_count: 1,
          durability: 0.0
        }),
        encode(%ServerSpellUpdate{spell4_base_id: base, tier_index: 1, activated: true})
        | switch_book(base)
      ]
    end)
  end

  # The client ignores a ServerSpellUpdate for a spell its book lacks (0x1403b9410): the summon's
  # ability item adds the summon, but what its button becomes has no item, so a book must add it.
  defp switch_book(base) do
    if pet_switch_base(base), do: [encode(ability_book([base], %{}))], else: []
  end

  @doc "The Spell4Base id of a Spell4 id (nil when unknown)."
  @spec spell4_base(non_neg_integer()) :: non_neg_integer() | nil
  def spell4_base(spell4_id), do: spell4_base_id(spell4_id)

  # Class abilities and the transmat teleports appear once per spec, everything else once (mounts and
  # vanity pets don't come here: ability_book/5 lists them itself); `tier`
  # (0 for a locked ability, a path ability's own) stands for the tier the set holds.
  defp book_entries(base, state, tier) do
    specs =
      case Store.get_spell4_base(base) do
        {:ok, %{spell4SpellTypesIdSpellType: @spell_type_class_ability}} ->
          0..(@max_action_sets - 1)

        _ ->
          if Map.has_key?(@transmat_slots, base), do: 0..(@max_action_sets - 1), else: 0..0
      end

    for spec <- specs do
      tier = tier || get_in(state, [:sets, spec, :tiers, base]) || 1
      %{spell4_base_id: base, tier: tier, spec_index: spec}
    end
  end

  defp spell4_base_id(spell4_id) do
    case Store.get(:spells, spell4_id) do
      {:ok, %{base_spell_id: base}} when is_integer(base) and base > 0 -> base
      _ -> nil
    end
  end

  @doc "Encode a packet struct: `{opcode, payload}`."
  @spec encode(struct()) :: {atom(), binary()}
  def encode(%module{} = packet) do
    {:ok, writer} = module.write(packet, PacketWriter.new())
    {module.opcode(), PacketWriter.to_binary(writer)}
  end
end
