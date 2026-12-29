defmodule BezgelorWorld.Zone.Summons do
  @moduledoc """
  The creatures a zone's units summoned (SummonCreature, `BezgelorWorld.Spell.Summons` has the
  evidence): Fear Fetish Mojo's Moodie Fear Fetish, a boss's adds.

    * **Put** (`summon/4`): `count` of the row's Creature2 at their spots
      (`Spell.Summons.positions/2`), facing as the summoner, on the summoner's faction and level, as the entity type its
      Creature2 `CreationTypeEnum` names; they never wander or come back. A player's creatures
      only fight back (they start no fight); a creature's join its fight, on its tank (`Creatures.tank/3`).
    * **Gone** when the row's duration runs out (`tick/3`), when their summoner leaves the
      zone (`left/2`), and, put into a creature's fight, when that fight ends (it evades and
      resets, dies or is gone). One killed stays dead.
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

  alias BezgelorProtocol.Packets.World.ServerEntityCreate
  alias BezgelorWorld.Spell.Summons, as: SpellSummons
  alias BezgelorWorld.Zone.{CreatureCombat, Creatures}

  @doc "The zone's summoned creatures (`%{guid => summon}`)."
  @spec summons(map()) :: %{non_neg_integer() => map()}
  def summons(state), do: Map.get(state, :summons) || %{}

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

  defp put(state, owner, summon, {x, y, z}, opts) do
    faction = Keyword.get(opts, :faction)
    target = Keyword.get(opts, :target)

    spawn_def =
      %{
        creature_id: summon.creature_id,
        position: [x, y, z],
        rotation: {summon.yaw, 0.0, 0.0},
        entity_type: entity_type(summon.creature_id),
        stat_overrides: [%{stat_id: 10, value: (Keyword.get(opts, :level) || 1) / 1}],
        respawn_time_ms: 0,
        summon: owner,
        # One that hangs in the air stays there (`Spell.Summons`), not set down on the terrain.
        keep_height: Map.get(summon, :keep_height, false)
      }
      |> then(&if(faction, do: Map.merge(&1, %{faction1: faction, faction2: faction}), else: &1))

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
  Send summoned creatures `guids` of `summon` off to its goal (`Spell.Summons.goal_creature_id/1`):
  each runs in a straight line, at its run speed, to the nearest live unit of that creature in the
  zone. Call it once the creatures were introduced to their viewers, so they see the move. A summon
  with no goal, or a goal with no unit in the zone, stays where it was put. Designed
  (docs/design/designed-values.md, "Spells: auras and effects").
  """
  @spec send_off(map(), [non_neg_integer()], SpellSummons.t(), integer()) :: map()
  def send_off(state, guids, summon, now) do
    with goal when is_integer(goal) <- Map.get(summon, :goal_creature_id),
         {_, _, _} = to <- nearest(state.zone_creatures, goal, summon.position, now) do
      zone_creatures =
        Enum.reduce(guids, state.zone_creatures, fn guid, zc ->
          Creatures.update(zc, guid, &CreatureCombat.script_move(&1, to, nil, now))
        end)

      %{state | zone_creatures: zone_creatures}
    else
      _ -> state
    end
  end

  defp nearest(zone_creatures, creature_id, {x, _, z}, now) do
    zone_creatures
    |> Creatures.list()
    |> Enum.filter(fn c ->
      c.entity.creature_id == creature_id and Creatures.refusal(c) != :creature_dead
    end)
    |> Enum.map(&CreatureCombat.current_position(&1, now))
    |> Enum.min_by(fn {ux, _, uz} -> (ux - x) * (ux - x) + (uz - z) * (uz - z) end, fn -> nil end)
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
