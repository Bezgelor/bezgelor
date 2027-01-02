defmodule BezgelorWorld.Zone.ClientSideInteractions do
  @moduledoc """
  Units whose activate spell is a ClientSideInteraction (Spell4Base castMethod
  5: a yes/no prompt, a keypad, a memory or rapid-tap minigame; 1,011
  Creature2 rows, the New Player Experience's Departures Terminals among
  them).

  The client's flow (decompiled; docs/research/2026-10-11-npe.md):

    1. right-click: ClientActivateUnitCast {cast id, unit id};
    2. the server starts the activate spell as the player's cast: only
       ServerSpellStart opens the CSI window (0x1405a51a0 -> 0x14053dd00, castMethod 5,
       caster = the player);
    3. the client answers, ClientSpellClientSideInteraction {server cast id,
       response u3, base spell + 1}: first 3 when the interaction starts (the
       player's first press; at once for a yes/no or an inverse rapid-tap
       window), then the result;
    4. the server finishes the cast; on success the activation counts (quest
       objectives such as SucceedCSI, scripts' `on_activate`), otherwise the
       cast fails (ClientSideInteractionFail).

  Before this, the window never opened. The activation counts when the spell
  succeeds on the unit (its Activate effect, `BezgelorWorld.Spell.Caster`), never at step 1.

  The response (`answer/1`) is the code the client's interaction passes to its
  completion callback (WildStar64.exe 0x1405465a0, the only sender of 0x0805;
  docs/research/2026-10-11-npe.md, section 11):

    * 3 started: the interaction's Start (0x140779a70), once;
    * 1 succeeded: every type's success (yes 0x14077b780, the hold or tap bar
      full 0x140779e40 / 0x14077a120, the right code or sequence 0x14077bc40 /
      0x14077b860, the precision and metronome hits 0x14077a5c0 / 0x14077adb0);
    * 0 failed: no, a wrong code, the time limit (the row's `duration` after the
      start, 0x1407799e0), walking away, or the interaction destroyed before it
      ended (the spell interrupted, 0x140779580);
    * 2 cancelled before it started (out of the spell's range, or the window
      cancelled: 0x140779bc0).

  Before 2026-10-20 the server read 2 as success (NexusForever's "2 or 0") and
  every 3 as a failure, so a client's window closed at once.
  """

  alias BezgelorData.Store
  alias BezgelorWorld.Quest.TagAuras
  alias BezgelorWorld.Spell.{CastMethod, Prerequisite}
  alias BezgelorWorld.Zone.Creatures

  @client_side_interaction 5
  # SpellEffectType Activate.
  @effect_activate 0x07

  # CSIResponse (see the moduledoc).
  @failed 0
  @succeeded 1
  @cancelled 2
  @started 3

  # ClientSideInteraction.interactionType Memory: the client's time limit skips it
  # (0x1407799e0 and 0x140779980 test the type before the row's duration).
  @memory 5

  # Prerequisite type UnderSpell and comparison NotEqual.
  @under_spell 15
  @not_equal 2

  # Designed: how long past the row's time limit the server waits for the client's own
  # failure answer before it ends the cast itself (latency, a stalled frame).
  @time_limit_grace_ms 2_000

  @type answer :: :started | :succeeded | :failed | :cancelled

  @doc """
  What a CSIResponse says: `:started` (3, the result follows), `:succeeded` (1),
  `:failed` (0) or `:cancelled` (2, before it started). The 3-bit field's other
  values are never sent by the client and count as a failure.
  """
  @spec answer(non_neg_integer()) :: answer()
  def answer(@started), do: :started
  def answer(@succeeded), do: :succeeded
  def answer(@cancelled), do: :cancelled
  def answer(@failed), do: :failed
  def answer(_), do: :failed

  @doc "The CSIResponse code of an answer (the inverse of `answer/1`)."
  @spec code(answer()) :: non_neg_integer()
  def code(:started), do: @started
  def code(:succeeded), do: @succeeded
  def code(:cancelled), do: @cancelled
  def code(:failed), do: @failed

  @doc """
  The ClientSideInteraction row of a castMethod 5 spell (its Spell4Base
  `clientSideInteractionId`), or nil.
  """
  @spec row(map()) :: map() | nil
  def row(%{base_spell_id: base}) when is_integer(base) do
    with {:ok, %{clientSideInteractionId: id}} when is_integer(id) and id > 0 <- Store.get_spell4_base(base),
         {:ok, row} <- Store.get_client_side_interaction(id) do
      row
    else
      _ -> nil
    end
  end

  def row(_spell4), do: nil

  @doc """
  How long after the start (answer 3) the server waits for the result, in ms, or
  nil when the client keeps no time limit. The client fails a running interaction
  itself once the row's `duration` has passed since its start (0x1407799e0;
  ClientSideInteraction 345, the Moodie Fear Fetish: 20 s), except a Memory one
  or a row without a duration; the server allows that plus a designed grace.
  """
  @spec time_limit(map()) :: non_neg_integer() | nil
  def time_limit(spell4) do
    case row(spell4) do
      %{interactionType: type, duration: ms} when type != @memory and is_integer(ms) and ms > 0 ->
        ms + @time_limit_grace_ms

      _ ->
        nil
    end
  end

  @doc """
  The unit's CSI activate spell (Spell4 id), or nil (not a creature, no CSI spell).
  `unit` is the player as a spell unit; see `activate_spells/2`.
  """
  @spec spell(Creatures.t(), non_neg_integer(), map() | nil) :: non_neg_integer() | nil
  def spell(zone_creatures, unit_id, unit \\ nil) do
    with %{entity: %{creature_id: creature_id}} when is_integer(creature_id) <-
           zone_creatures.creatures[unit_id],
         {:ok, creature} <- Store.get_creature_full(creature_id) do
      creature_spell(creature, unit)
    else
      _ -> nil
    end
  end

  @doc "`spell/3` of a Creature2 row."
  @spec creature_spell(map(), map() | nil) :: non_neg_integer() | nil
  def creature_spell(creature, unit \\ nil) do
    id = first_csi(creature, unit)
    if is_integer(id) and csi_spell?(id), do: id
  end

  @doc """
  The activate spells (Spell4 ids, in slot order) the client may cast when the player uses
  `creature` (a Creature2 row).

  A Creature2 has four activate spells, each behind its own prerequisite
  (`prerequisiteIdActivateSpell00..03`, 0 for none). The client walks the slots in order and
  casts the spell of the first slot whose prerequisite the player meets
  (WildStar64.exe 0x14046c580, called by the use of a unit, 0x14039d0f0, which casts it with
  0x14039c430; the ClientActivateUnitCast packet carries no spell). The Wiggleroot Radish
  (33717, Challenge 521) is the pattern: slot 00 is the third pull, taken while the player
  holds two or more stacks of the Gardner's Grip aura (prerequisite type 59, `>=`), slot 01 the
  second pull at exactly one stack, slot 02 the first pull, with no prerequisite. Each pull
  adds a stack; only the first pull is Spell4 37176, the one the challenge counts.

  This returns every slot's spell whose prerequisite holds, so the first is the client's
  choice. Without `unit` no prerequisite is read. A
  slot fails only when its prerequisite is decided false; one with a condition the evaluator
  cannot decide passes (`slot_passes?/2`). When no slot passes (the client offers the unit
  nothing; a press that reaches the server anyway) every slot's spell is returned, as before, so
  the unit still counts.
  """
  @spec activate_spells(map(), map() | nil) :: [non_neg_integer()]
  def activate_spells(creature, unit), do: creature |> slot_choice(unit) |> elem(0)

  # `{spells, decided?}`: decided? is false when the prerequisites were not read (no unit) or no slot
  # passed, so every slot is returned and the old choice applies.
  defp slot_choice(creature, unit) do
    slots = slots(creature)

    allowed =
      if unit == nil,
        do: [],
        else: Enum.filter(slots, fn {_id, prerequisite} -> slot_passes?(prerequisite, unit) end)

    if allowed == [],
      do: {Enum.map(slots, &elem(&1, 0)), false},
      else: {Enum.map(allowed, &elem(&1, 0)), true}
  end

  # `{spell, prerequisite}` of each activate slot in use, in slot order.
  defp slots(creature) do
    for i <- 0..3,
        id = Map.get(creature, String.to_atom("spell4IdActivate0#{i}")) || 0,
        id > 0,
        do: {id, Map.get(creature, String.to_atom("prerequisiteIdActivateSpell0#{i}")) || 0}
  end

  @doc """
  Is the activate spell `spell4_id` how `creature` (a Creature2 row) refuses a player who lacks what its use takes? Such
  a cast counts for nothing (`request/4`).

  It has no Activate effect, while another slot's spell has one, behind a spell that a unit of the quest hands over
  (`BezgelorWorld.Quest.TagAuras`): the "... Fail" spells 44914 and 44916 of the patients of "The Medical Station" 4760,
  whose treatments 28131 and 28132 ask for the dispenser's spray and the paddles. Those four patients are the only units
  this finds. A unit whose counting slot asks for a spell nothing on the server gives is left as it was: if its other slot
  did not count either, its quest could not be finished (the Teleport Pad Power Controls 22858 of 5349, auras 69404
  and 69405).
  """
  @spec refusal?(map(), non_neg_integer()) :: boolean()
  def refusal?(creature, spell4_id) do
    List.keymember?(slots(creature), spell4_id, 0) and not activates?(spell4_id) and tools(creature) != []
  end

  @doc """
  The units (Creature2 ids) one of which a player has to use first for the use of `creature` to count: the Medspray
  Dispenser 17478 for a wounded patient 17589. Empty for all but the four patients of 4760.
  """
  @spec tools(map()) :: [non_neg_integer()]
  def tools(creature) do
    for {id, prerequisite} <- slots(creature), activates?(id), giver <- TagAuras.givers_for(prerequisite), uniq: true, do: giver
  end

  defp activates?(spell4_id),
    do: spell4_id |> Store.get_spell4_effects() |> Enum.any?(&(Map.get(&1, :effectType) == @effect_activate))

  # The client takes the first passing slot whatever its cast method. A creature with no gated
  # slot keeps the old choice: the first CSI spell of any slot (the Exile
  # Arkship's Bombs 32394 are 54703 plain, 47042 CSI, ungated: the window stays).
  # The old choice also applies when the prerequisites could not decide (no unit, no slot passes).
  defp first_csi(creature, unit) do
    {spells, decided?} = slot_choice(creature, unit)

    if decided? and gated_creature?(creature),
      do: List.first(spells),
      else: Enum.find(spells, &csi_spell?/1)
  end

  defp gated_creature?(creature),
    do: Enum.any?(0..3, &((Map.get(creature, String.to_atom("prerequisiteIdActivateSpell0#{&1}")) || 0) > 0))

  @doc "Does the unit's creature have an activate slot behind a prerequisite?"
  @spec gated?(Creatures.t(), non_neg_integer()) :: boolean()
  def gated?(zone_creatures, unit_id) do
    with %{entity: %{creature_id: creature_id}} when is_integer(creature_id) <- zone_creatures.creatures[unit_id],
         {:ok, creature} <- Store.get_creature_full(creature_id) do
      gated_creature?(creature)
    else
      _ -> false
    end
  end

  @doc """
  Does no activate slot of the unit's creature pass for the player (`unit`, as a spell unit)? The client then offers
  the unit nothing. `false` without a player to read, and for a creature with no slot behind a prerequisite.
  """
  @spec refused?(Creatures.t(), non_neg_integer(), map() | nil) :: boolean()
  def refused?(_zone_creatures, _unit_id, nil), do: false

  def refused?(zone_creatures, unit_id, unit) do
    with %{entity: %{creature_id: creature_id}} when is_integer(creature_id) <-
           zone_creatures.creatures[unit_id],
         {:ok, creature} <- Store.get_creature_full(creature_id) do
      gated_creature?(creature) and not elem(slot_choice(creature, unit), 1)
    else
      _ -> false
    end
  end

  # A prerequisite that is decided false fails its slot. One left open by a condition the
  # evaluator cannot decide (`Prerequisite.decide/2` gives `:unknown`, also through nested
  # prerequisites; `met?/2` would read it as false) keeps the slot: the client may well pass it and
  # we cannot tell.
  @doc false
  def slot_passes?(prerequisite, unit), do: Prerequisite.decide(prerequisite, unit) != false

  defp csi_spell?(spell4_id) do
    case Store.get(:spells, spell4_id) do
      {:ok, spell4} -> CastMethod.of(spell4) == @client_side_interaction
      _ -> false
    end
  end

  @doc """
  The unit's activate spell (`activate_spells/2`, Spell4 id) when it is a normal cast worth
  casting on activation, or nil. A unit whose activate spell is a normal cast
  (the Hoverboard Projector's 86744, castMethod 0) is cast by the player on
  activation, so its effects run (the hoverboard's SummonMount proxy grants
  and summons the board).

  The cast credits the activation itself when it succeeds (the spell's Activate
  effect, `BezgelorWorld.Spell.Caster`), and a quest-advancing spell (a mine's
  Disarm, QuestAdvanceObjective) counts the unit once with it.
  """
  @spec any_spell(Creatures.t(), non_neg_integer(), map() | nil) :: non_neg_integer() | nil
  def any_spell(zone_creatures, unit_id, unit \\ nil) do
    with %{entity: %{creature_id: creature_id}} when is_integer(creature_id) <-
           zone_creatures.creatures[unit_id],
         {:ok, creature} <- Store.get_creature_full(creature_id),
         id when id != nil <- List.first(activate_spells(creature, unit)) do
      id
    else
      _ -> nil
    end
  end

  @doc """
  The cast request for a unit's activate spell. `client_cast_id` is the id of the
  client's own spell object (ClientActivateUnitCast's ClientSpellCastUniqueId), so a
  refusal reaches it (ServerSpellCastResult). The activation counts when the cast
  succeeds (`activate_unit`), unless the spell is the unit's refusal
  (`activate_refused`, `refusal?/2`). Using a unit is not a player-pressed ability
  (`user_initiated` false: the global cooldown does not queue it, so freeing
  three survivors in a row works); a re-press of the same unit replaces the cast
  in flight (`Caster.cast/4`).
  """
  def request(spell4_id, unit_id, client_cast_id \\ 0, zone_creatures \\ nil) do
    request = %{
      spell4_id: spell4_id,
      target_id: unit_id,
      user_initiated: false,
      activate_unit: unit_id,
      activate_range: zone_creatures && activate_range(zone_creatures, unit_id, spell4_id),
      client_cast_id: client_cast_id
    }

    request =
      if zone_creatures && unit_refuses?(zone_creatures, unit_id, spell4_id),
        do: Map.put(request, :activate_refused, true),
        else: request

    case zone_creatures && activate_cast_time(zone_creatures, unit_id, spell4_id) do
      ms when is_integer(ms) and ms > 0 -> Map.put(request, :activate_cast_time, ms)
      _ -> request
    end
  end

  defp unit_refuses?(zone_creatures, unit_id, spell4_id) do
    with %{entity: %{creature_id: creature_id}} when is_integer(creature_id) <- zone_creatures.creatures[unit_id],
         {:ok, creature} <- Store.get_creature_full(creature_id) do
      refusal?(creature, spell4_id)
    else
      _ -> false
    end
  end

  @doc """
  The cast time of the unit's activate spell `spell4_id` as the unit's Creature2 row sets it
  (`activateSpellCastTime`, ms), or nil when the row leaves the spell's own.

  The client casts a unit's activate spell with the unit's overrides (WildStar64.exe:
  0x14039c430, the right-click, builds the spell with "use creature overrides" and the unit as
  its primary target; ServerSpellStart carries the same bit). With them 0x14053d1f0 takes the
  cast time from 0x14054e340 - the unit's `activateSpellCastTime` when it is not 0 and the spell
  is one of its four activate spells (the per-creature record of 0x1407a1680, built at
  0x140561040 from Creature2), else the spell's - and the visual group from the same record
  (`spell4VisualGroupIdActivateSpell`, the animation the player plays while using the unit:
  the Explosive Sim-Mines' 25146, a kneeling "use" emote). 5,352 of the 8,463 units with an
  activate spell set a cast time other than their spell's (the instant 1817 with 2000 ms on
  most quest objects); the server's cast takes the same time as the player's cast bar.
  """
  @spec activate_cast_time(Creatures.t(), non_neg_integer(), non_neg_integer()) :: non_neg_integer() | nil
  def activate_cast_time(zone_creatures, unit_id, spell4_id) do
    case override(zone_creatures, unit_id, spell4_id, :activateSpellCastTime) do
      ms when is_integer(ms) and ms > 0 -> ms
      _ -> nil
    end
  end

  @doc """
  The range of the unit's activate spell `spell4_id` as the unit's Creature2 row sets it
  (`activateSpellMaxRange`, metres), or nil when the row leaves the spell's own. The client keeps it in
  the same record as the cast time (`activate_cast_time/3`) and offers the use within it: a Hellfire Tank
  (24255, "Heavy Armor" 5583) from 15 m, where its spell 35719 has 5 m.
  """
  @spec activate_range(Creatures.t(), non_neg_integer(), non_neg_integer()) :: float() | nil
  def activate_range(zone_creatures, unit_id, spell4_id) do
    case override(zone_creatures, unit_id, spell4_id, :activateSpellMaxRange) do
      range when is_number(range) and range > 0 -> range / 1
      _ -> nil
    end
  end

  # What the unit's Creature2 row says in `field` of its activate spell `spell4_id`; nil when that is not its spell.
  defp override(zone_creatures, unit_id, spell4_id, field) do
    with %{entity: %{creature_id: creature_id}} when is_integer(creature_id) <- zone_creatures.creatures[unit_id],
         {:ok, creature} <- Store.get_creature_full(creature_id),
         true <- Enum.any?(0..3, &(Map.get(creature, String.to_atom("spell4IdActivate0#{&1}")) == spell4_id)) do
      Map.get(creature, field)
    else
      _ -> nil
    end
  end

  @doc """
  The unit's OTHER activate spell - not the ClientSideInteraction window one
  - when it is a normal cast worth showing: a yes to the window decides the
  action, the second spell's cast plays what the unit does (the Bramble Trap's
  break: window 33673, break 56669, a 4 s cast whose property-modifier effect
  is the animation the client plays; bez-nek). Its own Activate effect credits
  nothing new - the unit is already used, once per player. The other way to use a unit after a
  failed interaction (`failure_aura/2`) is none: nobody calibrates a turret by hand after a yes.
  """
  @spec follow_up_spell(Creatures.t(), non_neg_integer()) :: non_neg_integer() | nil
  def follow_up_spell(zone_creatures, unit_id) do
    with %{entity: %{creature_id: creature_id}} when is_integer(creature_id) <-
           zone_creatures.creatures[unit_id],
         {:ok, creature} <- Store.get_creature_full(creature_id) do
      ids =
        for i <- 0..3,
            id = Map.get(creature, String.to_atom("spell4IdActivate0#{i}")) || 0,
            id > 0,
            do: id

      if Enum.any?(ids, &failure_aura(creature, &1)),
        do: nil,
        else: ids |> Enum.reject(&csi_spell?/1) |> Enum.find(&normal_cast?/1)
    else
      _ -> nil
    end
  end

  @doc """
  The spell a player comes under when the interaction `spell4_id` of `creature` (a Creature2 row)
  fails, or nil.

  24 Creature2 rows offer another way after a failure: the slot of their interaction asks that the
  player is not under a spell (a prerequisite of type 15, NotEqual), and the next slot is a plain
  cast or an easier interaction. The GL-04 Auto Turrets of "Running Dry" (30752, 35583): 34481, the
  minigame, unless under 35836 "manual calibration" (10 s, "You can manually calibrate the
  turret."), else 35838 "calibrating", a 10 s cast. No row of the client's tables casts one of these
  spells. That a failure does is read from their names ("Terminal 1 Security Bypass Failed" 41894,
  "Interact Fail Fluff" 43569, "Activate Fail Attack" 48755, "zapped" 36357) and from the names of
  the slots they open ("Failure_Secondary Activate Spell" 58838).
  """
  @spec failure_aura(map(), non_neg_integer()) :: non_neg_integer() | nil
  def failure_aura(creature, spell4_id) do
    slot =
      Enum.find(0..2, &(Map.get(creature, String.to_atom("spell4IdActivate0#{&1}")) == spell4_id))

    with true <- slot != nil and csi_spell?(spell4_id),
         true <- (Map.get(creature, String.to_atom("spell4IdActivate0#{slot + 1}")) || 0) > 0,
         id when is_integer(id) and id > 0 <-
           Map.get(creature, String.to_atom("prerequisiteIdActivateSpell0#{slot}")),
         {:ok, prerequisite} <- Store.get(:prerequisites, id) do
      Enum.find_value(0..2, fn i ->
        type = Map.get(prerequisite, String.to_atom("prerequisiteTypeId#{i}"))
        comparison = Map.get(prerequisite, String.to_atom("prerequisiteComparisonId#{i}"))
        aura = Map.get(prerequisite, String.to_atom("value#{i}")) || 0
        if type == @under_spell and comparison == @not_equal and aura > 0, do: aura
      end)
    else
      _ -> nil
    end
  end

  @doc "`failure_aura/2` for a unit of the zone."
  @spec unit_failure_aura(Creatures.t(), non_neg_integer(), non_neg_integer()) ::
          non_neg_integer() | nil
  def unit_failure_aura(zone_creatures, unit_id, spell4_id) do
    with %{entity: %{creature_id: creature_id}} when is_integer(creature_id) <-
           zone_creatures.creatures[unit_id],
         {:ok, creature} <- Store.get_creature_full(creature_id) do
      failure_aura(creature, spell4_id)
    else
      _ -> nil
    end
  end

  defp normal_cast?(spell4_id) do
    case Store.get(:spells, spell4_id) do
      {:ok, spell4} -> CastMethod.of(spell4) == CastMethod.normal()
      :error -> false
    end
  end
end
