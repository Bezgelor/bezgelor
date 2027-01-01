defmodule BezgelorWorld.Social.ZoneHooks do
  @moduledoc """
  What the zone instance (`BezgelorWorld.Zone.Instance`) does for the social
  systems. Everything here runs in the zone process and only casts to the
  services or reads ETS, so the zone never waits on them.

  ## Chat in the zone

  Say, Yell and Emote reach the players within 155 units (NexusForever
  `GlobalChatManager`). Zone chat reaches the players in the speaker's zone,
  of both factions: the top zone, so a line said in Gallow is heard in all of
  Algoroc and not in Thayd or Galeras, which are on the same world map. An
  instance is one zone to its players, and a player whose zone is not known
  hears every line and is heard by everyone (designed,
  `docs/design/designed-values.md`). The line is encoded once. Players who
  ignore the speaker are skipped (the client drops lines from ignored
  characters too, but only when the line carries the speaker's identity; this
  saves the packet).
  """

  alias BezgelorCore.Entity
  alias BezgelorProtocol.{Connection, WorldZone}
  alias BezgelorWorld.Instances.Rules
  alias BezgelorWorld.Social
  alias BezgelorWorld.Social.{Friends, Presence}

  @local_chat_distance 155.0
  @zone_chat 9
  # Zones of the client without a parent that are only a spot inside another zone: The Transimulation Core, Uncharted
  # Waters, Caretaker's Access Portal, Alizar, Olyssia, Hazardous Area. Zone chat reaches past them, both ways.
  @spots [1997, 2141, 2484, 3027, 3030, 4189]

  @doc "A player entered the zone instance (login or world change)."
  def entered({world_id, instance_id}, %Entity{} = entity, character, connection) do
    with %{id: cid} when is_integer(cid) <- character do
      {guild_name, _type} = BezgelorWorld.Guild.Manager.nameplate_info(cid)

      Presence.online(%{
        guild_name: guild_name,
        character_id: cid,
        account_id: Map.get(character, :account_id),
        name: Map.get(character, :name) || entity.name || "",
        faction: Map.get(character, :faction_id) || 0,
        race: Map.get(character, :race) || 0,
        class: Map.get(character, :class) || 0,
        sex: Map.get(character, :sex) || 0,
        path: Map.get(character, :active_path) || 0,
        level: entity.level || Map.get(character, :level) || 1,
        world_id: world_id,
        instance_id: instance_id,
        world_zone_id: world_zone_id(entity, character),
        guid: entity.guid,
        connection: connection
      })
    end

    :ok
  end

  @doc "A player's level changed (experience, `/c character level`)."
  def level_changed(%{id: cid, level: level}) when is_integer(cid) and is_integer(level) do
    Presence.level_changed(cid, level)
    BezgelorWorld.Guild.Manager.level_changed(cid, level)
  end

  def level_changed(_character), do: :ok

  @doc """
  Deliver a chat line `line` (a ServerChat) from the player `guid` to the
  players in range, or in the speaker's zone for the Zone channel.
  """
  def chat(state, guid, channel, line) do
    with %Entity{position: position} <- state.entities[guid] do
      payload = Social.encode(line)
      zone = if channel == @zone_chat, do: chat_zone(state, guid)

      for {other, %{connection: connection} = info} <- state.player_info,
          other != guid,
          %Entity{position: other_position} <- [state.entities[other]],
          if(channel == @zone_chat,
            do: zone == nil or chat_zone(state, other) in [nil, zone],
            else: distance(position, other_position) <= @local_chat_distance
          ),
          not ignores?(info, line.from_id) do
        Connection.send_packet(connection, :server_chat, payload)
      end
    end

    :ok
  end

  # The zone whose Zone chat the player is in: the outermost one its WorldZone lies in. Nil where there is
  # nothing to tell apart: in an instance, for a player whose zone is not known, and in one of the @spots.
  defp chat_zone(state, guid) do
    character = Map.get(state.player_info[guid] || %{}, :character) || %{}
    zone_id = world_zone_id(state.entities[guid], character)

    if zone_id > 0 and not Rules.instanced?(state.zone_id) do
      top = List.last(WorldZone.ancestors(zone_id)) || zone_id
      if top not in @spots, do: top
    end
  end

  defp ignores?(%{character: %{id: cid}}, sender) when is_integer(cid) and sender not in [nil, 0],
    do: Friends.ignores?(cid, sender)

  defp ignores?(_info, _sender), do: false

  defp world_zone_id(%Entity{zone_id: zone_id}, _character) when is_integer(zone_id) and zone_id > 0,
    do: zone_id

  defp world_zone_id(_entity, character), do: Map.get(character, :world_zone_id) || 0

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) * (x1 - x2) + (y1 - y2) * (y1 - y2) + (z1 - z2) * (z1 - z2))
end
