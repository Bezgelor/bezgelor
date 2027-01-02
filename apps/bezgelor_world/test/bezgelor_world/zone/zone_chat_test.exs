defmodule BezgelorWorld.Zone.ZoneChatTest do
  @moduledoc """
  Who hears a line on the Zone channel: the players in the speaker's zone, not everyone on the world map. The zones
  are the client's WorldZone rows of world 51, where Algoroc, Thayd and Galeras lie side by side.
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorProtocol.{ClientMessages, WorldZone}
  alias BezgelorProtocol.Packets.World.Chat.ServerChat
  alias BezgelorWorld.Handler.ClientChatHandler
  alias BezgelorWorld.Instances.Rules
  alias BezgelorWorld.Social.{Moderation, Presence, ZoneHooks}
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @zone_channel 9
  @say 4
  @algoroc 13
  @central_algoroc 455
  @eastern_algoroc 463
  @thayd 122
  @central_galeras 126
  @exile 167
  @dominion 166

  # A connection that hands each packet to the test under the player's id
  defp connection(id) do
    test = self()

    spawn_link(fn ->
      loop = fn loop ->
        receive do
          {:"$gen_cast", {:send_packet, opcode, data}} -> send(test, {id, opcode, data})
          {:sync, from, ref} -> send(from, ref)
        end

        loop.(loop)
      end

      loop.(loop)
    end)
  end

  defp entity(id, position, zone_id) do
    %Entity{
      guid: EntityId.player(id),
      type: :player,
      name: "P#{id}",
      level: 20,
      position: position,
      rotation: {0.0, 0.0, 0.0},
      health: 100,
      max_health: 100,
      zone_id: zone_id
    }
  end

  defp lines(id) do
    receive do
      {^id, :server_chat, _data} -> 1 + lines(id)
      {^id, _other, _data} -> lines(id)
    after
      0 -> 0
    end
  end

  describe "on a world map" do
    setup do
      world_id = 960_000 + System.unique_integer([:positive])
      {:ok, _} = InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "Test"})
      on_exit(fn -> InstanceSupervisor.stop_instance(world_id, 1) end)
      {:ok, zone: {world_id, 1}}
    end

    # A new character enters the world at `position` and the zone `zone_id`: `{its id, its connection}`
    defp enter(zone, faction, position, zone_id) do
      {account, %{id: id} = created} = account_with_character(%{faction_id: faction})
      connection = connection(id)

      character = %{
        id: id,
        account_id: account.id,
        name: created.name,
        race: 1,
        sex: 0,
        class: 1,
        level: 20,
        faction_id: faction
      }

      :ok = Instance.enter(zone, entity(id, position, 0), character, connection)
      cross(zone, id, zone_id)
      {id, connection}
    end

    # What the connection does for a player who crosses into a zone (`WorldZone.entered/2`)
    defp cross(zone, id, zone_id), do: Instance.zone_entered(zone, EntityId.player(id), zone_id)

    # The player types a line. Returns who heard it, and how often.
    defp heard({world_id, instance_id} = zone, players, speaker, channel) do
      settle(zone, players)
      for {id, _} <- players, do: lines(id)

      state = %{
        session_data: %{
          character: %{id: speaker},
          world_id: world_id,
          instance_id: instance_id,
          entity_guid: EntityId.player(speaker)
        }
      }

      assert {:reply_multi_world_encrypted, [_accept], _} =
               ClientChatHandler.handle(ClientMessages.chat(channel, "anyone there?"), state)

      settle(zone, players)
      for {id, _} <- players, count = lines(id), count > 0, do: {id, count}
    end

    # Everything cast to the zone so far is done, and what it sent has arrived
    defp settle({world_id, instance_id}, players) do
      world_id |> Instance.via_tuple(instance_id) |> :sys.get_state(30_000)
      Presence.sync()

      for {_, connection} <- players do
        ref = make_ref()
        send(connection, {:sync, self(), ref})
        assert_receive ^ref, 5_000
      end
    end

    test "a line reaches the speaker's zone, of both factions, and follows who crosses its border",
         %{zone: zone} do
      players = [
        enter(zone, @exile, {0.0, 0.0, 0.0}, @central_algoroc),
        enter(zone, @dominion, {4_000.0, 0.0, 0.0}, @eastern_algoroc),
        enter(zone, @exile, {100.0, 0.0, 0.0}, @thayd),
        enter(zone, @exile, {9_000.0, 0.0, 0.0}, @central_galeras)
      ]

      [algoroc, other_faction, thayd, galeras] = Enum.map(players, &elem(&1, 0))

      assert heard(zone, players, algoroc, @zone_channel) == [{other_faction, 1}]
      assert heard(zone, players, other_faction, @zone_channel) == [{algoroc, 1}]
      assert heard(zone, players, thayd, @zone_channel) == []
      # Say goes by distance, over the border too
      assert heard(zone, players, algoroc, @say) == [{thayd, 1}]

      cross(zone, galeras, @algoroc)

      assert heard(zone, players, algoroc, @zone_channel) == [{other_faction, 1}, {galeras, 1}]
      assert heard(zone, players, galeras, @zone_channel) == [{algoroc, 1}, {other_faction, 1}]

      cross(zone, algoroc, @thayd)
      assert heard(zone, players, algoroc, @zone_channel) == [{thayd, 1}]

      # The lines go to the chat log while the test's database connection is there
      Moderation.flush()
    end
  end

  # Players `%{id => zone id}` in an instance of `world_id`, and who hears `speaker`
  defp hears(world_id, zones, speaker) do
    connections = Map.new(zones, fn {id, _} -> {id, connection(id)} end)

    state = %{
      zone_id: world_id,
      entities:
        Map.new(zones, fn {id, zone} ->
          {EntityId.player(id), entity(id, {id * 1_000.0, 0.0, 0.0}, zone)}
        end),
      player_info:
        Map.new(zones, fn {id, _} ->
          {EntityId.player(id), %{character: %{id: id}, connection: connections[id]}}
        end)
    }

    line = %ServerChat{channel_type: @zone_channel, text: "anyone there?"}
    assert :ok = ZoneHooks.chat(state, EntityId.player(speaker), @zone_channel, line)

    for {_, connection} <- connections do
      ref = make_ref()
      send(connection, {:sync, self(), ref})
      assert_receive ^ref, 5_000
    end

    for {id, _} <- Enum.sort(zones), lines(id) > 0, do: id
  end

  test "a player whose zone is not known hears every line and is heard by everyone" do
    zones = %{1 => @central_algoroc, 2 => @thayd, 3 => 0}
    assert hears(51, zones, 1) == [3]
    assert hears(51, zones, 2) == [3]
    assert hears(51, zones, 3) == [1, 2]
  end

  test "a spot the client gives no parent does not cut its players off from the zone around it" do
    # Hazardous Area, a WorldZone row of its own
    spot = 4189
    assert WorldZone.ancestors(spot) == []

    zones = %{1 => @central_algoroc, 2 => @thayd, 3 => spot}
    assert hears(51, zones, 1) == [3]
    assert hears(51, zones, 3) == [1, 2]
  end

  test "an instance is one zone to its players, whatever zones its places belong to" do
    # Two places of world 3041, a raid, with no zone in common
    {one, other} = {4464, 4330}
    assert Rules.instanced?(3041)

    assert List.last([one | WorldZone.ancestors(one)]) !=
             List.last([other | WorldZone.ancestors(other)])

    assert hears(3041, %{1 => one, 2 => other, 3 => 0}, 1) == [2, 3]
    # The same two on a world map
    assert hears(51, %{1 => one, 2 => other}, 1) == []
  end
end
