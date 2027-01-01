defmodule BezgelorWorld.Zone.EventHooks do
  @moduledoc """
  The zone's events on the stream (F12): one-line hooks from `Zone.Instance`
  that turn a zone guid into the character it belongs to and emit.

  Outcomes are tier-1 rows (a kill with every credited character as a
  participant, a death with its killer, a resurrection, a mount); hits and
  heals are tier-2 rollups (`combat.damage_dealt`, `combat.damage_taken`,
  `combat.healing`), summed per character, zone and minute and written as
  rows only for a character with debug recording on.

  Nothing here waits: each is a lookup in the zone state and an emit.
  """

  alias Bezgelor.Events

  @doc "A creature died: the killer (first guid, a player or not) and the credited players."
  @spec killed(map(), integer() | nil, [integer()], map()) :: :ok
  def killed(state, killer_guid, credited_guids, creature) do
    Events.emit(:combat_kill, %{
      character_id: character_id(state, killer_guid),
      participant_character_ids: Enum.map(credited_guids, &character_id(state, &1)),
      creature_id: creature.creature_id,
      level: Map.get(creature, :level),
      faction: Map.get(creature, :faction),
      world_id: state.zone_id,
      world_zone_id: kill_zone(state, killer_guid, credited_guids, creature),
      instance_id: state.instance_id
    })
  end

  # The WorldZone a creature died in: the one it was spawned in, as captured, so a creature led
  # across a border still counts for its own zone; for a spawn without one, the zone the killer
  # stands in (or a credited player, when no player struck the last blow). nil when unknown.
  defp kill_zone(state, killer_guid, credited_guids, creature) do
    spawned =
      get_in(state, [
        :zone_creatures,
        Access.key(:creatures),
        Map.get(creature, :guid),
        Access.key(:spawn_def),
        :area_id
      ])

    players =
      for guid <- [killer_guid | credited_guids],
          do: get_in(state, [:entities, guid, Access.key(:zone_id)])

    Enum.find([spawned | players], &(is_integer(&1) and &1 > 0))
  end

  @doc "A player's hit on a creature: `dealt` excludes overkill."
  @spec creature_damaged(map(), integer() | nil, integer(), non_neg_integer()) :: :ok
  def creature_damaged(state, attacker_guid, target_guid, dealt) when dealt > 0 do
    case character_id(state, attacker_guid) do
      nil ->
        :ok

      cid ->
        Events.emit(:combat_damage_dealt, %{
          character_id: cid,
          amount: dealt,
          world_id: state.zone_id,
          instance_id: state.instance_id,
          target_type: :creature,
          target_id: get_in(state, [:zone_creatures, Access.key(:creatures), target_guid, :entity, Access.key(:creature_id)])
        })
    end
  end

  def creature_damaged(_state, _attacker, _target, _dealt), do: :ok

  @doc """
  Damage a player took (and, from another player, the damage that player dealt); `spell4_id` is the
  spell that did it, nil for a fall, a drain or a script's own damage.
  """
  @spec player_damaged(
          map(),
          integer(),
          integer() | nil,
          non_neg_integer(),
          non_neg_integer() | nil
        ) :: :ok
  def player_damaged(state, guid, attacker_guid, dealt, spell4_id \\ nil)

  def player_damaged(state, guid, attacker_guid, dealt, spell4_id) when dealt > 0 do
    {source_type, source_id} = source(state, attacker_guid)

    if cid = character_id(state, guid) do
      Events.emit(:combat_damage_taken, %{
        character_id: cid,
        amount: dealt,
        world_id: state.zone_id,
        instance_id: state.instance_id,
        source_type: source_type,
        source_id: source_id,
        spell4_id: spell4_id
      })
    end

    if source_type == :player do
      Events.emit(:combat_damage_dealt, %{
        character_id: source_id,
        amount: dealt,
        world_id: state.zone_id,
        instance_id: state.instance_id,
        target_type: :player,
        target_character_id: character_id(state, guid)
      })
    end

    :ok
  end

  def player_damaged(_state, _guid, _attacker, _dealt, _spell4_id), do: :ok

  @doc "Healing a player received (`healed` is the health actually restored)."
  @spec player_healed(map(), integer(), non_neg_integer()) :: :ok
  def player_healed(state, guid, healed) when healed > 0 do
    if cid = character_id(state, guid),
      do: Events.emit(:combat_healing, %{character_id: cid, amount: healed, world_id: state.zone_id, instance_id: state.instance_id})

    :ok
  end

  def player_healed(_state, _guid, _healed), do: :ok

  @doc """
  A heal or absorb generated `threat` on creatures that list `target`
  (`combat.heal_threat` rollup); `new_lists` are the creature ids whose threat
  list the healer joined through healing (`combat.heal_aggro`).
  """
  @spec heal_threat(map(), integer(), integer(), non_neg_integer(), [integer() | nil]) :: :ok
  def heal_threat(state, healer_guid, target_guid, threat, new_lists) do
    case character_id(state, healer_guid) do
      nil ->
        :ok

      cid ->
        Events.emit(:combat_heal_threat, %{
          character_id: cid,
          amount: threat,
          target_character_id: character_id(state, target_guid),
          world_id: state.zone_id,
          instance_id: state.instance_id
        })

        for creature_id <- new_lists do
          Events.emit(:combat_heal_aggro, %{
            character_id: cid,
            creature_id: creature_id,
            target_character_id: character_id(state, target_guid),
            world_id: state.zone_id,
            instance_id: state.instance_id
          })
        end

        :ok
    end
  end

  @doc "A player died; `attacker` is the guid of the last hit, if any."
  @spec died(map(), integer(), integer() | nil) :: :ok
  def died(state, guid, attacker_guid) do
    {killer_type, killer_id} = source(state, attacker_guid)

    attrs = %{
      character_id: character_id(state, guid),
      killer_type: killer_type,
      world_id: state.zone_id,
      instance_id: state.instance_id
    }

    attrs =
      case killer_type do
        :player -> Map.merge(attrs, %{killer_character_id: killer_id, participant_character_ids: [killer_id]})
        _ -> Map.put(attrs, :killer_id, killer_id)
      end

    Events.emit(:combat_death, attrs)
  end

  @doc "A dead player came back."
  @spec resurrected(map(), integer(), term()) :: :ok
  def resurrected(state, guid, method) do
    Events.emit(:combat_resurrected, %{
      character_id: character_id(state, guid),
      method: method,
      world_id: state.zone_id,
      instance_id: state.instance_id
    })
  end

  @doc "A mount was summoned or unlocked (`:mount_summoned` / `:mount_unlocked`)."
  @spec mount(map(), atom(), integer(), integer()) :: :ok
  def mount(state, name, guid, spell4_id) when name in [:mount_summoned, :mount_unlocked] do
    Events.emit(name, %{
      character_id: character_id(state, guid),
      spell4_id: spell4_id,
      world_id: state.zone_id,
      instance_id: state.instance_id
    })
  end

  @doc "The zone instance process started."
  @spec zone_started(map()) :: :ok
  def zone_started(state) do
    Events.emit(:zone_started, %{
      character_id: nil,
      world_id: state.zone_id,
      instance_id: state.instance_id,
      name: get_in(state, [:zone_data, :name])
    })
  end

  defp character_id(state, guid) do
    case state.player_info do
      %{^guid => %{character: %{id: id}}} when is_integer(id) -> id
      _ -> nil
    end
  end

  # Who dealt a blow: a player (character id), a creature (creature id), a fall
  # (Zone.FallDamage), or nothing known.
  defp source(_state, nil), do: {:environment, nil}
  defp source(_state, :falling), do: {:falling, nil}

  defp source(state, guid) do
    case character_id(state, guid) do
      nil ->
        case get_in(state, [:zone_creatures, Access.key(:creatures), guid, :entity]) do
          %{creature_id: creature_id} -> {:creature, creature_id}
          _ -> {:unknown, nil}
        end

      cid ->
        {:player, cid}
    end
  end
end
