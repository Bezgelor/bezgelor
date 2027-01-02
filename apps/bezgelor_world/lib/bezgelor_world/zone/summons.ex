defmodule BezgelorWorld.Zone.Summons do
  @moduledoc """
  The creatures a zone's units summoned (SummonCreature, `BezgelorWorld.Spell.Summons` has the
  evidence): Fear Fetish Mojo's Moodie Fear Fetish, a boss's adds.

    * **Put** (`summon/4`): `count` of the row's Creature2 at their spots
      (`Spell.Summons.positions/2`), facing as the summoner, on the summoner's faction and level, as the entity type its
      Creature2 `CreationTypeEnum` names; they never wander or come back. A player's creatures
      only fight back (they start no fight); a creature's join its fight, on its tank (`Creatures.tank/3`).
    * **An object players use keeps its own faction** (`shared_object?/1`): the Settler's Campfire,
      the Scientist's elixirs, the Soldier's rations, a toy. On the summoner's side the other side's
      players see it as hostile, and their client offers them no use of it. A portal is for the
      summoner's side: it leads to a place of theirs.
    * **Gone** when the row's duration runs out (`tick/3`), when their summoner leaves the
      zone (`left/2`), and, put into a creature's fight, when that fight ends (it evades and
      resets, dies or is gone). One killed stays dead.
    * **A player's own station** (`personal`: `Spell.Summons.station/2`) is shown to that player alone, and a new one takes
      the place of the one before. None goes up from a mount, a vehicle or a taxi, or in a battleground or an arena
      (`station_refused/3`), nor in a fight (the spell's own Spell4Conditions 7: `Spell.Caster`).
    * **A scripted creature's are its script's.** An encounter script places its own adds, on
      its own timings and spots, and clears them on a reset (`BezgelorWorld.Script.Encounter`); a
      creature with a creature script puts nothing through this module (`Zone.Instance`). The scripts that only
      listen, to a quest holdout's attacker (`BezgelorWorld.Scripts.PathHoldout.Attacker`) and to a "Check on" fight
      (`BezgelorWorld.Scripts.FightStep`), do not count: they place nothing.

  Kept in the zone's state under `:summons` (`%{guid => %{owner, creature_id, spell4_id,
  expires_at}}`). Designed where the data is silent (docs/design/designed-values.md, "Spells:
  auras and effects").
  """

  require Logger

  alias BezgelorData.{Store, Terrain}
  alias BezgelorProtocol.Packets.World.ServerEntityCreate
  alias BezgelorWorld.Faction
  alias BezgelorWorld.Instances.Rules
  alias BezgelorWorld.Spell.Summons, as: SpellSummons
  alias BezgelorWorld.Spell.Unit
  alias BezgelorWorld.Zone.{Creatures, PvpHooks}

  @doc "The zone's summoned creatures (`%{guid => summon}`)."
  @spec summons(map()) :: %{non_neg_integer() => map()}
  def summons(state), do: Map.get(state, :summons) || %{}

  # CastResult: what the client says for each.
  @cannot_be_piloting 0x43
  @cannot_be_embarked 0x45
  @cannot_be_taxi 0x47
  @prerequisites 0x11

  @doc """
  The CastResult that refuses `spell4_id` to the player `info` when it would put a station of their own up where none may
  stand, else nil. The spells' condition row (Spell4Conditions 7) names piloting, embarked and taxi beside dead and in
  combat, which `Spell.Caster` checks; battlegrounds and arenas are our addition. Any other spell: nil.
  """
  @spec station_refused(map(), map(), non_neg_integer() | nil) :: non_neg_integer() | nil
  def station_refused(state, info, spell4_id) do
    cond do
      not SpellSummons.station?(spell4_id) -> nil
      info[:mount] != nil -> @cannot_be_piloting
      info[:vehicle] != nil -> @cannot_be_embarked
      info[:taxi] != nil -> @cannot_be_taxi
      PvpHooks.pvp?(state) or Rules.kind(state.zone_id) in [:pvp, :warplot] -> @prerequisites
      true -> nil
    end
  end

  @doc """
  Put `summon` (`Spell.Summons.summon/4`) for `owner`. Options: `now` (required), `faction`,
  `level`, `target` (the unit a creature summoner fights: its creatures join that fight),
  `passive` (a player's: they start no fight) and `random` (picks the distances,
  `Spell.Summons.positions/2`). Returns the state and the new creatures' guids.
  """
  @spec summon(map(), non_neg_integer(), SpellSummons.t(), keyword()) ::
          {map(), [non_neg_integer()]}
  def summon(state, owner, summon, opts) do
    now = Keyword.fetch!(opts, :now)
    random = Keyword.get(opts, :random, &:rand.uniform/0)
    state = if Map.get(summon, :personal), do: put_away(state, owner, summon), else: state

    summon
    |> SpellSummons.positions(random)
    |> Enum.reduce({state, []}, fn position, {state, guids} ->
      case put(state, owner, summon, position, opts) do
        {state, nil} ->
          {state, guids}

        {state, guid} ->
          record = %{
            owner: owner,
            creature_id: summon.creature_id,
            spell4_id: summon.source_spell4_id,
            expires_at: now + summon.duration_ms,
            # Put into its summoner's fight: it goes when that fight ends.
            fight: Keyword.get(opts, :target) != nil
          }

          {Map.put(state, :summons, Map.put(summons(state), guid, record)), guids ++ [guid]}
      end
    end)
  end

  # The station the player still has of this kind.
  defp put_away(state, owner, %{creature_id: creature_id}) do
    for {guid, %{owner: ^owner, creature_id: ^creature_id}} <- summons(state),
        reduce: state,
        do: (state -> remove(state, guid))
  end

  @ground_margin 1.5

  @doc "Is a place off the terrain, more than a slope is over 2.5 m? (Also where the terrain's height is not known.)"
  @spec off_ground?(non_neg_integer() | nil, {number(), number(), number()}) :: boolean()
  def off_ground?(world_id, {x, y, z}) do
    case is_integer(world_id) && Terrain.height_at(world_id, x, z) do
      ground when is_number(ground) -> abs(y - ground) > @ground_margin
      _ -> true
    end
  end

  defp put(state, owner, summon, {x, y, z}, opts) do
    # (a player's own station is no fighter: it keeps the faction and the level of its Creature2; so does the faction of
    # an object others use)
    personal = Map.get(summon, :personal, false)

    faction =
      if personal or shared_object?(summon.creature_id),
        do: nil,
        else: Keyword.get(opts, :faction)

    target = Keyword.get(opts, :target)

    spawn_def =
      %{
        creature_id: summon.creature_id,
        position: [x, y, z],
        rotation: {summon.yaw, 0.0, 0.0},
        entity_type: entity_type(summon.creature_id),
        stat_overrides: [
          %{stat_id: 10, value: if(personal, do: 1, else: Keyword.get(opts, :level) || 1) / 1}
        ],
        respawn_time_ms: 0,
        summon: owner,
        # One that hangs in the air stays there (`Spell.Summons`), not set down on the terrain. Nor is a player's station
        # on a floor over the terrain, or under it: the client would put it through the floor.
        keep_height:
          Map.get(summon, :keep_height, false) or
            (personal and off_ground?(Map.get(state, :zone_id), {x, y, z}))
      }
      |> then(&if(faction, do: Map.merge(&1, %{faction1: faction, faction2: faction}), else: &1))
      |> then(&if(personal, do: Map.put(&1, :only_for, owner), else: &1))

    case Creatures.spawn_dynamic(state.zone_creatures, spawn_def) do
      {{:ok, guid}, zone_creatures} ->
        zone_creatures =
          cond do
            target ->
              Creatures.enter_combat(zone_creatures, guid, target, Keyword.fetch!(opts, :now))

            # A player's creature starts no fight of its own.
            Keyword.get(opts, :passive, false) ->
              Creatures.update(
                zone_creatures,
                guid,
                &Map.update(&1, :script_flags, %{passive: true}, fn f ->
                  Map.put(f, :passive, true)
                end)
              )

            true ->
              zone_creatures
          end

        Logger.debug(
          "[Summons] #{owner} summoned #{guid} (creature #{summon.creature_id}, spell #{summon.source_spell4_id}) " <>
            "at #{inspect({x, y, z})}"
        )

        {%{state | zone_creatures: zone_creatures}, guid}

      {{:error, reason}, _} ->
        Logger.warning(
          "[Summons] #{owner}: creature #{summon.creature_id} not summoned: #{inspect(reason)}"
        )

        {state, nil}
    end
  end

  @doc """
  The summoned creatures whose time is up go, and those put into a fight whose summoner is out of
  it (`fighting?.(owner)` false: it evaded and reset, died or is gone).
  """
  @spec tick(map(), integer(), (non_neg_integer() -> boolean())) :: map()
  def tick(state, now, fighting? \\ fn _owner -> true end) do
    summons(state)
    |> Enum.filter(fn {_guid, s} ->
      s.expires_at <= now or (Map.get(s, :fight, false) and not fighting?.(s.owner))
    end)
    |> Enum.reduce(state, fn {guid, _s}, state -> remove(state, guid) end)
  end

  @doc "Remove a summoned creature."
  @spec remove(map(), non_neg_integer()) :: map()
  def remove(state, guid) do
    state = %{state | zone_creatures: Creatures.remove(state.zone_creatures, guid)}
    Map.put(state, :summons, Map.delete(summons(state), guid))
  end

  @doc "Its summoner left the zone: its creatures go."
  @spec left(map(), non_neg_integer()) :: map()
  def left(state, owner) do
    summons(state)
    |> Enum.filter(fn {_guid, s} -> s.owner == owner end)
    |> Enum.reduce(state, fn {guid, _s}, state -> remove(state, guid) end)
  end

  # The players' factions: Dominion and Exile.
  @player_factions [166, 167]

  @doc """
  Is a summoned Creature2 an object for every player: it has an activate spell, it cannot be fought
  (`Spell.Unit.attackable?/1`), and neither side's players see its own faction (Creature2 `factionId`)
  as hostile? Most of them are "Friendly To All" (219) or "Player" (165) in the tables; 234 (19691) occurs
  too. The client takes a relationship row from either side (`Faction`'s doc), so both are asked: the
  passcode of quest 6931 (33064, faction 437) and 62450 (1322) are hostile towards players and stay on
  their summoner's side.

  Not one whose activate spell takes the user to another place (Teleport, RapidTransport, HousingTeleport:
  the portals of the Scientist, the Explorer and the Settler). Each of these leads to a place of one side.
  Most ask for the side in a prerequisite, but the portal to Deradune (53894) asks only for "not in combat"
  (390), so its summoner's side has to say it.
  """
  @spec shared_object?(non_neg_integer()) :: boolean()
  def shared_object?(creature_id) do
    with {:ok, row} <- Store.get_creature_full(creature_id),
         spell when is_integer(spell) and spell > 0 <- Map.get(row, :spell4IdActivate00),
         faction when is_integer(faction) and faction > 0 <- Map.get(row, :factionId) do
      not Unit.attackable?(%{entity_type: entity_type(creature_id)}) and not travels?(spell) and
        Enum.all?(
          @player_factions,
          &(Faction.client_disposition(&1, faction) != :hostile and
              Faction.client_disposition(faction, &1) != :hostile)
        )
    else
      _ -> false
    end
  end

  # Spell4 effects Teleport, RapidTransport and HousingTeleport.
  @travel_effects [0x41, 0x8B, 0x16]

  defp travels?(spell4_id),
    do:
      Enum.any?(
        Store.get_spell4_effects(spell4_id),
        &(Map.get(&1, :effectType) in @travel_effects)
      )

  # The Creature2 CreationTypeEnum, when the creature pipeline spawns that kind, else NonPlayer.
  defp entity_type(creature_id) do
    type =
      case BezgelorData.get_creature(creature_id) do
        {:ok, c} -> Map.get(c, :creation_type, 0) || 0
        _ -> 0
      end

    if type in ServerEntityCreate.unit_model_types(), do: type, else: 0
  end
end
