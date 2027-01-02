defmodule BezgelorWorld.Group.ZoneHooks do
  @moduledoc """
  What a zone instance (`BezgelorWorld.Zone.Instance`) does for groups. Each
  function runs in the zone process, reads membership from ETS
  (`Group.Manager.members/1`) and only casts to the manager, so the zone never
  waits on it.

  ## Group kill credit (designed; NexusForever has no group rewards)

  When a creature dies, everyone on its threat list (and the killer) is
  credited, as before. Each of them also brings the members of their group who
  are in the same zone instance, alive, and within 100 units of the
  creature. Every credited player gets quest kill credit and the full kill
  experience - there is no split, as every attacker is credited in full
  ungrouped too. The one exception is a member beside whom somebody ten or more
  levels above them fought (`BezgelorWorld.Zone.GroupExperience`): no experience.
  Loot is shared by the group's own rules (`BezgelorWorld.Zone.Loot`, which
  reads each group's loot rules and leader from `Group.Manager.loot_settings/1`).
  """

  alias BezgelorCore.{AI, Entity, EntityId}
  alias BezgelorWorld.Group.Manager
  alias BezgelorWorld.Zone.{CreatureCombat, Creatures, PlayerResources}

  @credit_range 100.0

  @doc "Credit range for group kill credit."
  def credit_range, do: @credit_range

  @doc "A player entered the zone (login or world change). `info`: its zone info (`state.player_info`)."
  def entered(zone, %Entity{} = entity, %{character: character} = info, connection) do
    with %{id: cid} when is_integer(cid) <- character do
      player = Map.merge(player_info(zone, entity, character, connection), vitals(entity, info))
      Manager.player_online(cid, player)
      # The group finder follows players into and out of its instances.
      BezgelorWorld.Matching.Manager.zone_entered(cid, zone, connection)
    end

    :ok
  end

  @doc "Are the players `guid` and `other` (guids, `other` may be nil) in the same group?"
  @spec mates?(map(), non_neg_integer(), non_neg_integer() | nil) :: boolean()
  def mates?(state, guid, other) when is_integer(other) do
    case state.player_info[guid] do
      %{character: %{id: cid}} when is_integer(cid) ->
        Enum.any?(Manager.members(cid), &(EntityId.player(&1) == other))

      _ ->
        false
    end
  end

  def mates?(_state, _guid, _other), do: false

  @doc "A player left the world (logout or disconnect; not a teleport)."
  def left(character) do
    with %{id: cid} when is_integer(cid) <- character do
      Manager.player_offline(cid)
      BezgelorWorld.Matching.Manager.player_left(cid)
    end

    :ok
  end

  @doc """
  Report every grouped player's level, path, health, shield and position (each second), and its
  race and sex, which a stylist can change (`BezgelorWorld.Appearance.Stylist`): the group's record
  takes them within a second instead of at the next zone change.
  """
  def report(state) do
    for {guid, info} <- state.player_info,
        %{id: cid} when is_integer(cid) <- [info.character],
        Manager.group_id(cid) != nil,
        %Entity{} = entity <- [state.entities[guid]] do
      snapshot = %{
        level: entity.level || 1,
        race: Map.get(info.character, :race) || 0,
        sex: Map.get(info.character, :sex) || 0,
        path: Map.get(info.character, :active_path) || 0,
        position: entity.position,
        world_id: state.zone_id,
        world_zone_id: world_zone_id(entity, info.character),
        in_combat: MapSet.member?(state.players_in_combat, guid)
      }

      Manager.report(cid, Map.merge(snapshot, vitals(entity, info)))
    end

    :ok
  end

  @doc """
  The players credited for a kill: `guids` (threat list and killer) plus their
  group members in this instance, alive and within range of the creature.
  """
  def credited(state, guids, %Entity{position: position}) do
    extra =
      for guid <- guids,
          %{character: %{id: cid}} when is_integer(cid) <- [state.player_info[guid]],
          member <- Manager.members(cid),
          member_guid <- [EntityId.player(member)],
          member_guid not in guids,
          eligible?(state, member_guid, position),
          do: member_guid

    Enum.uniq(guids ++ extra)
  end

  def credited(_state, guids, _creature), do: guids

  @doc """
  The players a kill counts for in their quests and path missions: those of
  `credited/3`, and in an instance every group member of theirs that is in it,
  dead or alive, near or far. A party in an instance is on one run: a dungeon's
  arena can be wider than the open world's range (the Protogames Academy's
  Review Zone is 137 m from where a group lands to where it fights), and a
  member that died at the pull is still on it (GitHub #1584, report 2637:
  "Academy Award" at 0/1 after Wrathbone fell). The kill's experience and loot
  keep `credited/3`. Designed: docs/design/designed-values.md, Groups.
  """
  def quest_credited(state, guids, creature) do
    credited = credited(state, guids, creature)

    if instance?(state) do
      party =
        for guid <- guids,
            %{character: %{id: cid}} when is_integer(cid) <- [state.player_info[guid]],
            member <- Manager.members(cid),
            member_guid <- [EntityId.player(member)],
            Map.has_key?(state.player_info, member_guid),
            do: member_guid

      Enum.uniq(credited ++ party)
    else
      credited
    end
  end

  @doc """
  The players in the fight with creature `guid` at `now`: whoever would have something of its kill, and those grouped
  with them near it. They are the ones
  who took part since the fight began (hit it, healed or shielded one who fights it, fought what it called; the owner
  for a pet or a summoned creature), those it went for, and the group members `credited/3` adds to them, alive and
  within `credit_range/0` of it. Empty for a creature that is not there.

  It holds everyone a world boss's reward goes to (`CreatureCombat.took_part_with_adds?/2`) and everyone the kill's
  experience and quest credit go to, which are not the same players. A world boss's group-wide hits ask it
  (`BezgelorWorld.Scripts.BossKit.group/2`).
  """
  @spec in_fight(map(), non_neg_integer(), integer()) :: [non_neg_integer()]
  def in_fight(state, guid, now) do
    case Creatures.get(state.zone_creatures, guid, now) do
      %{ai: ai, entity: entity} = creature ->
        state
        |> credited(
          Enum.uniq(took_part(state.zone_creatures, ai) ++ fought(state, creature)),
          entity
        )
        |> Enum.filter(&Map.has_key?(state.player_info, &1))

      nil ->
        []
    end
  end

  # Its combat participants (who hit it, or whom it went for) and its threat list (a healer is only there), and the
  # owners of the pets and summoned creatures among them.
  defp took_part(%Creatures{creatures: creatures}, ai) do
    guids = AI.get_combat_participants(ai) ++ Map.keys(ai.threat_table)

    owners =
      for guid <- guids,
          spawn_def = get_in(creatures, [guid, :spawn_def]) || %{},
          owner = get_in(spawn_def, [:pet, :owner]) || Map.get(spawn_def, :summon),
          do: owner

    Enum.uniq(guids ++ owners)
  end

  # The players it remembers from this fight, who can be on neither list any more: a healer who died and came back, the
  # owner of a pet that is gone, who fights only what it called.
  defp fought(state, %{ai: ai} = creature) do
    if AI.in_combat?(ai),
      do:
        for(
          {guid, _info} <- state.player_info,
          CreatureCombat.took_part_with_adds?(creature, guid),
          do: guid
        ),
      else: []
  end

  # An instance (a dungeon, adventure, expedition or other run): `zone_data.instance` is set.
  defp instance?(state), do: get_in(state, [:zone_data, :instance]) != nil

  @doc "The group id to show on a player's ServerEntityCreate (0 = none)."
  def group_id(%{id: cid}) when is_integer(cid), do: Manager.group_id(cid) || 0
  def group_id(_character), do: 0

  defp eligible?(state, guid, position) do
    with %{ghost: nil} <- state.player_info[guid],
         %Entity{health: health, position: member_position} when is_integer(health) and health > 0 <-
           state.entities[guid] do
      distance(member_position, position) <= @credit_range
    else
      _ -> false
    end
  end

  defp player_info({world_id, instance_id}, entity, character, connection) do
    %{
      name: Map.get(character, :name) || "",
      faction: Map.get(character, :faction_id) || 0,
      race: Map.get(character, :race) || 0,
      class: Map.get(character, :class) || 0,
      sex: Map.get(character, :sex) || 0,
      level: entity.level || Map.get(character, :level) || 1,
      path: Map.get(character, :active_path) || 0,
      guid: entity.guid,
      connection: connection,
      world_id: world_id,
      instance_id: instance_id,
      world_zone_id: world_zone_id(entity, character),
      position: entity.position
    }
  end

  # The bars of a member in the group window. The client draws them from these while the member's
  # unit is out of its sight, and from the unit when it has one (WildStar64.exe 0x1406059b4).
  defp vitals(entity, info) do
    {shield, shield_max} = PlayerResources.shield_values(info)

    %{
      health: entity.health || 0,
      health_max: entity.max_health || 0,
      shield: shield,
      shield_max: shield_max
    }
  end

  defp world_zone_id(%Entity{zone_id: zone_id}, _character)
       when is_integer(zone_id) and zone_id > 0, do: zone_id

  defp world_zone_id(_entity, character), do: Map.get(character, :world_zone_id) || 0

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) * (x1 - x2) + (y1 - y2) * (y1 - y2) + (z1 - z2) * (z1 - z2))
end
