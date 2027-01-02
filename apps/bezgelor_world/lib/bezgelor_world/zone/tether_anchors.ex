defmodule BezgelorWorld.Zone.TetherAnchors do
  @moduledoc """
  The anchor unit of an unscripted creature's Tether: the object the player is held to and can
  destroy (Loftite Lob's Loftite Tether), and that of a player's (Tether Bolt's Tether Anchor).

  ## Evidence (the client tables)

    * **The anchor is a unit of its own.** A Tether's CCStateAdditionalData row names a Creature2 in
      `dataInt00` (`Spell.Tether.anchor_creature/1`): Loftite Lob (Spell4 53275) row 146 names the
      Loftite Tether (Creature2 51942, "Loftitle Lob - Loftite Tether"), 8 m. Its tooltip: "Tethered.
      Destroy the tether object to free yourself." 18 creatures with an ability list cast such a
      tether (9 spells, 10 anchor units).
    * **The client measures the leash from that unit's whole position** (WildStar64.exe 0x1403a5611:
      the anchor's `+0x11e0` x, y, z), the unit ServerEntityCCTetherUnit names. Anchored on the
      caster, a Shoveljaw Boulderback that dug in took the player under the ground with it.
    * **Where it stands: where the lob lands** (inferred). Loftite Lob is thrown: Spell4Missile 53275
      sends a client missile (Spell4ClientMissile 7327) at 30 m/s, and the server lands the Tether on
      the player when it arrives (`Spell.Missile`). The tables give no offset, so the anchor stands at
      the player's position at that moment. Invulnotron's Tether Anchor (PR 864) stands where the
      player lands in the same way.

  ## What the server does

  Through the mechanism of PR 864 (Invulnotron's tether): the anchor is a unit spawned in the zone,
  and the Tether is anchored on it as a cast's `origin_unit` anchors it (`Spell.Tether.anchored/2`),
  so the player is sent ServerEntityCCTetherUnit naming it, and the anchor targets the player
  (`Zone.SubdueHooks.target_link/3`); a crowd control taken off early stops the cast that runs it.

    * **Placed** (`place/5`) when an unscripted creature's ability (`Zone.CreatureAbilityRotation`,
      the cast's `place_tether_anchor`) lands a Tether whose row names a unit: the unit, at the
      player's position, at the caster's level, with its table faction; passive, stationary, no
      swing, not invulnerable: the player can destroy it. One per player: a new one takes the old
      one's place.
    * **Gone** (with the Tether ended on the player) when it is destroyed, when the Tether ends
      (its time is up, a dispel, a new Tether), when its caster dies or leaves the fight, and when
      the player dies or leaves the zone (`tick/3`, `aura_events/4`, `left/2`).

  Scripted encounters (Invulnotron) place their own anchors and are left alone: their casts name
  the unit they come from. One that has none asks for it (the cast's `place_tether_anchor:`, an ability's `"anchor": true`:
  the Datascape's Ice).

  ## A player's Tether (the Warrior's Tether Bolt, Spell4Base 32720)

  Evidence: text 235170 (the foe is "leashed to the anchor" until that is destroyed). Tiers 1 to 4 (49557, 49784 to 49786) name CCStateAdditionalData 79, 5 m and no unit:
  the client's default, GameFormula 646's Creature2 33916 "Tether Anchor". Tiers 5 to 9 (49787 to
  49791, the ability's Tier 4 bonus and up) name row 127: Creature2 50698 "Warrior - Tether Anchor -
  Tier 4", the same unit at difficulty 5 instead of 3, so with 1.485 times the health ("Tether health
  increased", text 518465). The health is the unit's own at its level; nothing here multiplies it.
  The text names 10 m, the two rows 5 m: the row is used.

  The same mechanism, with these differences:

    * **What is held** may be a creature: its moves end at the circle (`Spell.Tether.clamp/2`).
    * **Its level** is the player's.
    * **Whose it is** (`tether_owner` of its spawn, `Spell.Unit` `owner_guid`): between players it
      counts as its caster's, as a pet does. The caster and players at peace with them can't break
      it; a duel or match opponent and creatures not friendly to its faction can. As with a pet, nobody
      is credited with its destruction: no experience, loot, quest or achievement credit, no damage
      counted, and nothing that goes off on killing a foe.
    * **It lasts** as long as the Tether, whether or not its caster fights; it goes when they leave
      the zone, and when a held creature dies or no longer holds the Tether.
    * One per held unit, so Tier 8's two foes have an anchor each.

  Designed (docs/design/designed-values.md, "Tether anchors").
  """

  require Logger

  alias BezgelorWorld.Zone.{Creatures, Traps}

  # `player` is the unit held: a player, or the creature a player's Tether holds.
  @type anchor :: %{
          player: non_neg_integer(),
          caster: non_neg_integer(),
          creature_id: non_neg_integer(),
          spell4_id: non_neg_integer()
        }

  # "CC - Tether - Beam - Default Tether CC Visual": one Fluff row (until removed), client missile 6738,
  # a beam (Tether_Beam_01_BLU.m3) from the caster to its primary target. No table names it; its name
  # and its beam make it the line a tether's anchor draws to the held unit (inferred).
  @tether_beam 47_447

  @doc """
  The spell a tether's anchor unit casts at the player it holds, so the client draws the line between
  them, or 0 for none. Nothing else draws it: CCStates row 20 (Tether) has no visual effects, the
  client's CC handler (WildStar64.exe 0x14045de60, case 0x14) only sets the length, and the tether
  spells' own visuals and missiles are their throws (Loftite Lob's lob). `config :bezgelor_world,
  :tether_beam_spell` (default 47447); `/c creature tether beam <spell4 | off>` on a running server.
  """
  @spec beam_spell() :: non_neg_integer()
  def beam_spell do
    case Application.get_env(:bezgelor_world, :tether_beam_spell, @tether_beam) do
      id when is_integer(id) and id > 0 -> id
      _ -> 0
    end
  end

  @doc "Can the server place Creature2 `creature_id` as an anchor (it has a Creature2 row)?"
  @spec placeable?(non_neg_integer()) :: boolean()
  def placeable?(creature_id), do: match?({:ok, _}, BezgelorData.get_creature(creature_id))

  @doc "The zone's placed anchors, `%{anchor_guid => anchor}`."
  @spec anchors(map()) :: %{non_neg_integer() => anchor()}
  def anchors(state), do: Map.get(state, :tether_anchors) || %{}

  @doc "The player whose Tether the anchor `guid` holds, else nil (a creature's anchor, any other unit)."
  @spec owner(map(), non_neg_integer()) :: non_neg_integer() | nil
  def owner(state, guid),
    do: get_in(state.zone_creatures.creatures, [guid, :spawn_def, :tether_owner])

  @doc """
  A Tether `aura` from `caster` is landing on `player` (the unit held), standing at `at`. When it is marked for its
  anchor (`tether.place`, `Spell.Tether.to_place/2`), the anchor unit is placed at `at` (the
  player's earlier anchor goes) and the aura comes back anchored on it. Returns `{state, aura}`;
  aura nil when the unit could not be placed (the Tether does not land: never on the caster).
  Any other aura comes back as it is.
  """
  @spec place(map(), non_neg_integer(), non_neg_integer(), map(), tuple() | nil) ::
          {map(), map() | nil}
  def place(
        state,
        caster,
        player,
        %{tether: %{place: creature_id} = tether} = aura,
        {x, y, z} = at
      ) do
    state = remove_player_anchors(state, player)

    spawn_def = %{
      creature_id: creature_id,
      position: [x, y, z],
      rotation: {0.0, 0.0, 0.0},
      entity_type: Traps.entity_type(creature_id),
      stat_overrides: level_override(state, caster),
      respawn_time_ms: 0,
      tether_anchor: player
    }

    spawn_def =
      if player?(state, caster),
        do: Map.put(spawn_def, :tether_owner, caster),
        else: spawn_def

    case Creatures.spawn_dynamic(state.zone_creatures, spawn_def) do
      {{:ok, guid}, zone_creatures} ->
        zone_creatures =
          Creatures.update(zone_creatures, guid, fn c ->
            c
            |> Map.update(
              :script_flags,
              %{passive: true, stationary: true},
              &Map.merge(&1, %{passive: true, stationary: true})
            )
            |> Map.put(:auto_attack, false)
          end)

        record = %{
          player: player,
          caster: caster,
          creature_id: creature_id,
          spell4_id: aura.spell4_id
        }

        state =
          %{state | zone_creatures: zone_creatures}
          |> Map.put(:tether_anchors, Map.put(anchors(state), guid, record))

        Logger.debug(
          "[TetherAnchors] #{caster}'s #{aura.spell4_id} holds #{player} to #{guid} (creature #{creature_id}) at #{inspect(at)}"
        )

        aura =
          %{aura | tether: Map.delete(tether, :place)}
          |> BezgelorWorld.Spell.Tether.anchored(%{guid: guid, position: at})

        {state, aura}

      {{:error, reason}, _} ->
        Logger.warning(
          "[TetherAnchors] anchor #{creature_id} for #{player} not placed (#{inspect(reason)}): the Tether does not land"
        )

        {state, nil}
    end
  end

  def place(state, _caster, _player, %{tether: %{place: _}}, nil), do: {state, nil}
  def place(state, _caster, _player, aura, _at), do: {state, aura}

  @doc """
  The player's aura `events` (`Zone.PlayerAuras`): a Tether anchored on a placed anchor that went
  (its time is up, dispelled, replaced, ended) takes the anchor away.
  """
  @spec aura_events(map(), non_neg_integer(), list()) :: map()
  def aura_events(state, player, events) do
    case anchors(state) do
      none when map_size(none) == 0 ->
        state

      placed ->
        Enum.reduce(events, state, fn
          {:removed, %{tether: %{anchor_id: anchor}}, _reason}, state ->
            case placed do
              %{^anchor => %{player: ^player}} -> despawn(state, anchor)
              _ -> state
            end

          _event, state ->
            state
        end)
    end
  end

  @doc """
  Every anchor, each creature tick: one whose unit is dead or gone, whose caster is dead or out of
  the fight (`fighting?.(state, caster)`; a player's lasts while they are in the zone), or whose held
  unit is dead or gone (`alive?.(state, held)`) ends: `free.(state, held, anchor)` takes the Tether
  off the unit, and the anchor goes. So does one a creature no longer holds the Tether of
  (`held?/3`: its time is up, a dispel, an evade), which no `aura_events/3` tells.
  """
  @type ops :: %{fighting?: function(), alive?: function(), free: function()}
  @spec tick(map(), ops()) :: map()
  def tick(state, ops) do
    case anchors(state) do
      none when map_size(none) == 0 ->
        state

      placed ->
        Enum.reduce(placed, state, fn {guid, anchor}, state ->
          if over?(state, guid, anchor, ops) do
            Logger.debug("[TetherAnchors] #{anchor.player}'s anchor #{guid} ends")
            state |> ops.free.(anchor.player, guid) |> despawn(guid)
          else
            state
          end
        end)
    end
  end

  defp over?(state, guid, anchor, ops) do
    not unit_alive?(state, guid) or not ops.fighting?.(state, anchor.caster) or
      not ops.alive?.(state, anchor.player) or not held?(state, anchor.player, guid)
  end

  # A creature held to `anchor` has its Tether (a player's says so itself, `aura_events/3`).
  defp held?(state, held, anchor) do
    player?(state, held) or
      state.zone_creatures
      |> Creatures.auras(held)
      |> Enum.any?(fn {_id, aura} -> match?(%{tether: %{anchor_id: ^anchor}}, aura) end)
  end

  @doc """
  `held` is freed of the anchors that hold it, with their Tethers (`ops.free`, as in `tick/2`): a
  player's new Tether takes the place of any earlier one, whoever cast it.
  """
  @spec release(map(), non_neg_integer(), ops()) :: map()
  def release(state, held, ops) do
    for({guid, %{player: ^held}} <- anchors(state), do: guid)
    |> Enum.reduce(state, fn guid, state -> state |> ops.free.(held, guid) |> despawn(guid) end)
  end

  @doc """
  A player's Tether `aura` has been put on the creature `held`: true when it took and its anchor
  stands. One that did not take (immune, evading, dead) leaves no anchor.
  """
  @spec settle(map(), non_neg_integer(), map()) :: {map(), boolean()}
  def settle(state, held, %{tether: %{anchor_id: anchor}}) do
    if held?(state, held, anchor), do: {state, true}, else: {despawn(state, anchor), false}
  end

  defp player?(state, guid), do: is_map_key(Map.get(state, :player_info) || %{}, guid)

  defp unit_alive?(state, guid) do
    case Map.get(state.zone_creatures.creatures, guid) do
      %{ai: %{state: :dead}} -> false
      %{entity: %{health: h}} when is_integer(h) and h > 0 -> true
      _ -> false
    end
  end

  @doc "The player left the zone: their anchors go."
  @spec left(map(), non_neg_integer()) :: map()
  def left(state, player), do: remove_player_anchors(state, player)

  defp remove_player_anchors(state, player) do
    anchors(state)
    |> Enum.filter(fn {_guid, anchor} -> anchor.player == player end)
    |> Enum.reduce(state, fn {guid, _}, state -> despawn(state, guid) end)
  end

  defp despawn(state, guid) do
    state = %{state | zone_creatures: Creatures.remove(state.zone_creatures, guid)}

    state =
      if is_map_key(state, :creature_casters),
        do: %{state | creature_casters: Map.delete(state.creature_casters, guid)},
        else: state

    Map.put(state, :tether_anchors, Map.delete(anchors(state), guid))
  end

  # The caster's level, so the anchor's health is of the fight's level (Zone.Traps does so for a trap).
  defp level_override(state, caster) do
    entity =
      if player?(state, caster),
        do: Map.get(state.entities, caster),
        else: get_in(state.zone_creatures.creatures, [caster, :entity])

    case entity do
      %{level: level} when is_integer(level) and level > 0 ->
        [%{stat_id: 10, value: level / 1}]

      _ ->
        []
    end
  end

  @doc "Run `/c creature tether [beam [<spell4> | off]]`; returns lines of text for the staff member."
  @spec run([String.t()], map()) :: [String.t()]
  def run(args, session) do
    case args do
      [] -> [status()]
      ["beam"] -> ["Tether line: #{beam_name()}"]
      ["beam", "off"] -> set_beam(0, session)
      ["beam", id] -> beam_arg(id, session)
      _ -> ["Usage: /c creature tether [beam [<spell4> | off]]"]
    end
  end

  defp beam_arg(id, session) do
    case Integer.parse(id) do
      {n, ""} when n > 0 -> set_beam(n, session)
      _ -> ["Usage: /c creature tether beam [<spell4> | off]"]
    end
  end

  defp set_beam(spell, session) do
    previous = beam_name()
    Application.put_env(:bezgelor_world, :tether_beam_spell, spell)

    Logger.info(
      "[TetherAnchors] GM #{session[:character_name]} switched the tether line from #{previous} to #{beam_name()}"
    )

    [
      "Tether line is now #{beam_name()} on this server (until it restarts), from the next tether."
    ]
  end

  defp beam_name do
    case beam_spell() do
      0 -> "off"
      id -> "spell #{id} (the anchor casts it at the held player)"
    end
  end

  defp status do
    "Creature tethers: a creature's tether places its anchor object; the player is held to it and can destroy it."
  end
end
