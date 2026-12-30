defmodule BezgelorWorld.Zone.Traps do
  @moduledoc """
  The traps a zone's players placed (SummonTrap, `BezgelorWorld.Spell.Traps` has the evidence):
  Tether Mine's mine.

    * **Placed** (`summon/4`): the trap's Creature2 where the effect landed, facing as its owner,
      on the owner's faction and level, as the entity type its Creature2 `CreationTypeEnum` names;
      it never wanders, aggroes or comes back.
    * **Armed** after the row's delay, it watches its reach every creature tick (`tick/5`): the
      first unit the owner may hurt within it (`Spell.Caster.damageable?/2`, the nearest) sets it
      off, when it meets the trap's prerequisite (`dataBits05`: not a class pet, for Tether Mine). A
      trap whose spell is for allies (`for: :allies`: Mirage, Rejuvenator) watches for the nearest
      unit the owner may heal instead (`Spell.SupportEffects.healable?/2`), the owner included.
      The owner casts the trap's spell at that unit, or at a positional unit at the trap, for a field
      (`Spell.Traps.lays_field?/1`), placed at the trap (`ground_position`), from the trap (`origin_unit`: a
      Tether it lands is anchored on it, `Spell.Tether`), parented to the spell that placed it. A pickup
      (`Spell.Traps.pickup?/1`: the Stalker's Suit Power Spark) is set off by its owner alone, never by a foe.
    * **Spent** once it went off: it goes off no more, and stays while what its spell put on the
      unit lasts (the longest `durationTime` of the spell's effects: Tether Mine's 7.5 s Tether),
      so the tether has its anchor.
    * **Its placing cast ends** with it (`waiting_casts/1`): once none of a cast's traps waits any more, its
      ServerSpellFinish goes out, which takes the circle round the trap off the ground.
    * **Gone** when its duration runs out, when it is spent and its spell's effects ran out, and
      when its owner leaves the zone.

  Kept in the zone's state under `:traps` (`%{guid => trap}`). Designed where the data is silent
  (docs/design/designed-values.md, "Spells: auras and effects").
  """

  require Logger

  alias BezgelorProtocol.Packets.World.ServerEntityCreate
  alias BezgelorWorld.Zone.Creatures

  @typedoc "Who sets a trap off, from its owner, position, radius and prerequisite (`tick/5`)."
  @type finder :: (non_neg_integer(), tuple(), float(), non_neg_integer() ->
                     non_neg_integer() | nil)

  @doc "The zone's traps (`%{guid => trap}`)."
  @spec traps(map()) :: %{non_neg_integer() => map()}
  def traps(state), do: Map.get(state, :traps) || %{}

  @doc """
  Place `trap` (`Spell.Traps.trap/4`) for `owner` (a player of the zone, with `faction` and
  `level`). Returns the state and the trap unit's guid (nil when its creature can't be spawned).
  """
  @spec summon(map(), non_neg_integer(), map(), keyword()) :: {map(), non_neg_integer() | nil}
  def summon(state, owner, trap, opts) do
    now = Keyword.fetch!(opts, :now)
    faction = Keyword.get(opts, :faction)
    {x, y, z} = trap.position

    spawn_def =
      %{
        creature_id: trap.creature_id,
        position: [x, y, z],
        rotation: {trap.yaw, 0.0, 0.0},
        entity_type: entity_type(trap.creature_id),
        stat_overrides: [%{stat_id: 10, value: (Keyword.get(opts, :level) || 1) / 1}],
        respawn_time_ms: 0,
        trap: owner
      }
      |> then(&if(faction, do: Map.merge(&1, %{faction1: faction, faction2: faction}), else: &1))

    case Creatures.spawn_dynamic(state.zone_creatures, spawn_def) do
      {{:ok, guid}, zone_creatures} ->
        record =
          Map.merge(trap, %{
            guid: guid,
            owner: owner,
            armed_at: now + (trap.arm_ms || 0),
            expires_at: if((trap.duration_ms || 0) > 0, do: now + trap.duration_ms)
          })

        Logger.debug(
          "[Traps] #{owner} placed trap #{guid} (creature #{trap.creature_id}, spell #{trap.spell4_id}) " <>
            "at #{inspect(trap.position)}"
        )

        state = %{state | zone_creatures: zone_creatures}
        {Map.put(state, :traps, Map.put(traps(state), guid, record)), guid}

      {{:error, reason}, _} ->
        Logger.warning(
          "[Traps] #{owner}: trap creature #{trap.creature_id} not placed: #{inspect(reason)}"
        )

        {state, nil}
    end
  end

  @doc """
  Every trap's tick: an expired trap goes; an armed one whose reach holds a foe of its owner goes
  off. `foe.(owner, position, radius, prerequisite)` is the guid of the nearest unit the owner may
  hurt within `radius` of `position` that meets the trap's `prerequisite`, or nil. A pickup asks
  `collector` instead, with the same arguments: the owner's own guid when it is there to collect
  it, or nil. A trap for allies asks `ally` unless it is a pickup. Returns the state and the casts (`{owner_guid, request}`) for the zone to run with
  the owners' casters.
  """
  @spec tick(map(), integer(), finder(), finder(), finder()) :: {map(), [{non_neg_integer(), map()}]}
  def tick(state, now, foe, collector \\ &no_target/4, ally \\ &no_target/4) do
    Enum.reduce(traps(state), {state, []}, fn {guid, trap}, {state, casts} ->
      finder =
        cond do
          Map.get(trap, :pickup, false) -> collector
          Map.get(trap, :for) == :allies -> ally
          true -> foe
        end

      cond do
        is_integer(trap.expires_at) and trap.expires_at <= now ->
          {remove(state, guid), casts}

        trap.armed_at > now or Map.get(trap, :spent, false) ->
          {state, casts}

        target = set_off_by(trap, finder) ->
          Logger.debug("[Traps] trap #{guid} of #{trap.owner} went off on #{target}")
          {spent(state, guid, now), casts ++ [{trap.owner, request(trap, target)}]}

        true ->
          {state, casts}
      end
    end)
  end

  defp no_target(_owner, _position, _radius, _prerequisite), do: nil

  defp set_off_by(trap, finder),
    do: finder.(trap.owner, trap.position, trap.radius, Map.get(trap, :prerequisite, 0))

  # It went off: it stays, spent, while its spell's effects last (none: it goes now).
  defp spent(state, guid, now) do
    trap = Map.fetch!(traps(state), guid)

    case lingers_ms(trap.spell4_id) do
      0 ->
        remove(state, guid)

      ms ->
        until = if is_integer(trap.expires_at), do: min(trap.expires_at, now + ms), else: now + ms
        trap = trap |> Map.put(:expires_at, until) |> Map.put(:spent, true)
        Map.put(state, :traps, Map.put(traps(state), guid, trap))
    end
  end

  # The longest duration of the effects of the spell a trap casts.
  defp lingers_ms(spell4_id) do
    spell4_id
    |> BezgelorData.Store.get_spell4_effects()
    |> Enum.map(&(Map.get(&1, :durationTime) || 0))
    |> Enum.max(fn -> 0 end)
  end

  @doc """
  The casts (`{owner, cast_id, spell4_id}`) one of whose traps still waits to go off. The cast that placed a trap lasts on the client
  until its ServerSpellFinish, and draws the circle round the trap for as long (TelegraphDamage 2826 round Rejuvenator's
  activator, 1372 round a Mirage), so the zone ends it with the last of these.
  """
  @spec waiting_casts(map()) :: [{non_neg_integer(), pos_integer(), non_neg_integer()}]
  def waiting_casts(state) do
    for {_guid, %{cast_id: id} = trap} when is_integer(id) <- traps(state),
        not Map.get(trap, :spent, false),
        uniq: true,
        do: {trap.owner, id, trap.source_spell4_id}
  end

  @doc """
  The cast a trap that went off on `target` makes its owner cast: at that unit, or, when its spell is a field on the ground
  (`Spell.Traps.lays_field?/1`), at a positional unit placed where the trap is and facing as the trap does: as its owner
  faced when they placed it. The client turns the field's telegraph with that unit, and the server's hit area is turned
  with it (`proxy_point`).
  """
  @spec request(map(), non_neg_integer()) :: map()
  def request(trap, target) do
    %{
      spell4_id: trap.spell4_id,
      target_id: target,
      ground_position: trap.position,
      origin_unit: %{guid: trap.guid, position: trap.position},
      user_initiated: false,
      parent_spell4_id: trap.source_spell4_id,
      root_spell4_id: trap.source_spell4_id
    }
    |> at_field_unit(trap)
  end

  defp at_field_unit(request, %{lays_field: true} = trap),
    do: Map.merge(request, %{place_field_unit: true, proxy_point: %{position: trap.position, yaw: trap.yaw}})

  defp at_field_unit(request, _trap), do: request

  @doc "Remove a trap and its unit."
  @spec remove(map(), non_neg_integer()) :: map()
  def remove(state, guid) do
    state = %{state | zone_creatures: Creatures.remove(state.zone_creatures, guid)}
    Map.put(state, :traps, Map.delete(traps(state), guid))
  end

  @doc "Its owner left the zone: its traps go."
  @spec left(map(), non_neg_integer()) :: map()
  def left(state, owner) do
    traps(state)
    |> Enum.filter(fn {_guid, trap} -> trap.owner == owner end)
    |> Enum.reduce(state, fn {guid, _trap}, state -> remove(state, guid) end)
  end

  @doc """
  The entity type a Creature2 is placed as: its CreationTypeEnum, when the creature pipeline spawns
  that kind (Tether Mine's 26850: 0, a NonPlayer unit), else NonPlayer. Also a tether's anchor
  unit's (`Zone.TetherAnchors`).
  """
  @spec entity_type(non_neg_integer()) :: non_neg_integer()
  def entity_type(creature_id) do
    type =
      case BezgelorData.get_creature(creature_id) do
        {:ok, c} -> Map.get(c, :creation_type, 0) || 0
        _ -> 0
      end

    if type in ServerEntityCreate.unit_model_types(), do: type, else: 0
  end
end
