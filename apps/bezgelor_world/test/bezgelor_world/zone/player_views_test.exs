defmodule BezgelorWorld.Zone.PlayerViewsTest do
  @moduledoc """
  Players in a zone see each other within a range (`PLAYER_VIEW_RANGE`, 200 m by default; 0 is the whole zone, as 1.2.0 did):
  a player is created for another that comes within the view range and destroyed for it beyond the forget range
  (a little further, so a pair at the edge does not flicker), and what is about one player (its movement, its
  spells) goes to the players who have it, not to everyone in the zone.
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorWorld.VisibilityBroadcaster
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor, PlayerViews}

  @view 200.0
  @forget 220.0

  setup do
    previous = Application.get_env(:bezgelor_world, :player_view)
    on_exit(fn -> restore(previous) end)

    world_id = 930_000 + System.unique_integer([:positive])
    {:ok, _} = InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "Test"})
    on_exit(fn -> InstanceSupervisor.stop_instance(world_id, 1) end)

    {:ok, zone: {world_id, 1}, world_id: world_id}
  end

  defp restore(nil), do: Application.delete_env(:bezgelor_world, :player_view)
  defp restore(value), do: Application.put_env(:bezgelor_world, :player_view, value)

  defp views_on, do: Application.put_env(:bezgelor_world, :player_view, range: @view, forget: @forget)

  defp guid(id), do: EntityId.player(id)

  defp enter(zone, id, position, path \\ 0) do
    entity = %Entity{
      guid: guid(id),
      type: :player,
      name: "P#{id}",
      level: 1,
      position: position,
      rotation: {0.5, 0.0, 0.0}
    }

    character = %{id: id, name: "P#{id}", race: 1, class: 1, sex: 0, level: 1, faction_id: 167, title: 0, appearance: nil}
    conn = fake_connection(id)
    :ok = Instance.enter(zone, entity, Map.put(character, :active_path, path), conn)
    conn
  end

  # A connection process that tells the test what the zone sent it: {:sent, id, opcode, data}.
  defp fake_connection(id) do
    test = self()

    spawn_link(fn ->
      loop = fn loop ->
        receive do
          {:"$gen_cast", {:send_packet, opcode, data}} -> send(test, {:sent, id, opcode, data})
          :stop -> exit(:normal)
        end

        loop.(loop)
      end

      loop.(loop)
    end)
  end

  defp drain(acc \\ []) do
    receive do
      {:sent, _, _, _} = message -> drain([message | acc])
    after
      60 -> Enum.reverse(acc)
    end
  end

  # What the player `id`'s connection was sent with this opcode, as the guids the packets are about
  # (ServerEntityCreate and ServerEntityDestroy start with the guid).
  defp guids(messages, id, opcode),
    do: for({:sent, ^id, ^opcode, <<g::little-32, _::binary>>} <- messages, do: g)

  # The units the player `id` was told the path of, each after its create.
  defp paths(messages, id) do
    for {{:sent, ^id, :server_set_unit_path_type, <<unit::little-32, path, _::binary>>}, at} <-
          Enum.with_index(messages) do
      before = Enum.take(messages, at)
      assert unit in guids(before, id, :server_entity_create), "the path of #{unit} came before it"
      {unit, path}
    end
  end

  defp count(messages, id, opcode), do: length(for {:sent, ^id, ^opcode, _} <- messages, do: 1)

  # A movement packet for a unit: a ServerEntityCommand starts with the unit's guid.
  defp command(unit), do: <<unit::little-32, 1, 2, 3>>

  defp move(zone, id, position) do
    Instance.player_moved(zone, guid(id), position, nil)
    :ok = Instance.sync_player_views(zone)
  end

  defp cast_kick(zone) do
    Instance.cast_spell(zone, guid(1), %{spell4_base_id: 38017, tier: 1, client_cast_id: 1})

    # Starting an instant cast schedules its execution in a separate zone message.
    # Collect both sets of packets before testing what a later view sync sends.
    assert Instance.player_count(zone) == 3
    {world, instance} = zone
    via = Instance.via_tuple(world, instance)

    BezgelorWorld.TestHelpers.wait_until(fn ->
      :sys.get_state(via).player_info[guid(1)].caster.pending == %{}
    end)
  end

  describe "planning (pure)" do
    @positions %{1 => {0.0, 0.0, 0.0}, 2 => {100.0, 0.0, 0.0}, 3 => {210.0, 0.0, 0.0}, 4 => {230.0, 0.0, 0.0}}

    test "an unseen player within the view range enters, one beyond it does not" do
      assert {[2], []} = PlayerViews.plan(@positions, 1, MapSet.new(), @view, @forget)
    end

    test "a seen player stays until beyond the forget range" do
      seen = MapSet.new([2, 3, 4])
      assert {[], [4]} = PlayerViews.plan(@positions, 1, seen, @view, @forget)
    end

    test "the edge: 200 m enters, 210 m does not, 210 m stays, 220 m stays, 220.1 m leaves" do
      pos = fn x -> %{1 => {0.0, 0.0, 0.0}, 2 => {x, 0.0, 0.0}} end
      assert {[2], []} = PlayerViews.plan(pos.(200.0), 1, MapSet.new(), @view, @forget)
      assert {[], []} = PlayerViews.plan(pos.(210.0), 1, MapSet.new(), @view, @forget)
      assert {[], []} = PlayerViews.plan(pos.(210.0), 1, MapSet.new([2]), @view, @forget)
      assert {[], []} = PlayerViews.plan(pos.(220.0), 1, MapSet.new([2]), @view, @forget)
      assert {[], [2]} = PlayerViews.plan(pos.(220.1), 1, MapSet.new([2]), @view, @forget)
    end

    test "a seen player who has left the zone is dropped" do
      assert {[], [9]} = PlayerViews.plan(%{1 => {0.0, 0.0, 0.0}}, 1, MapSet.new([9]), @view, @forget)
    end

    test "settings: off unless a range is set; the forget range is the view range plus 20 m unless set" do
      restore(nil)
      assert PlayerViews.settings() == nil
      Application.put_env(:bezgelor_world, :player_view, range: 0.0)
      assert PlayerViews.settings() == nil
      Application.put_env(:bezgelor_world, :player_view, range: 150.0)
      assert PlayerViews.settings() == %{view: 150.0, forget: 170.0}
      Application.put_env(:bezgelor_world, :player_view, range: 150.0, forget: 300.0)
      assert PlayerViews.settings() == %{view: 150.0, forget: 300.0}
      # A forget range under the view range would flicker: it is raised to it.
      Application.put_env(:bezgelor_world, :player_view, range: 150.0, forget: 100.0)
      assert PlayerViews.settings() == %{view: 150.0, forget: 150.0}
    end
  end

  describe "with the view range on" do
    setup do
      views_on()
      :ok
    end

    test "a newcomer is created for the players within the view range, and they for it", %{zone: zone} do
      enter(zone, 1, {0.0, 0.0, 0.0})
      enter(zone, 2, {100.0, 0.0, 0.0})
      enter(zone, 3, {1_000.0, 0.0, 0.0})
      sent = drain()

      assert guids(sent, 1, :server_entity_create) == [guid(2)]
      assert guids(sent, 2, :server_entity_create) == [guid(1)]
      assert guids(sent, 3, :server_entity_create) == []
    end

    test "a player is created with its path, for a newcomer and on coming into view", %{zone: zone} do
      enter(zone, 1, {0.0, 0.0, 0.0}, 3)
      enter(zone, 2, {100.0, 0.0, 0.0}, 2)
      enter(zone, 3, {1_000.0, 0.0, 0.0}, 1)
      sent = drain()

      assert paths(sent, 1) == [{guid(2), 2}]
      assert paths(sent, 2) == [{guid(1), 3}]
      assert paths(sent, 3) == []

      move(zone, 3, {190.0, 0.0, 0.0})
      sent = drain()
      assert Enum.sort(paths(sent, 3)) == Enum.sort([{guid(1), 3}, {guid(2), 2}])
      assert paths(sent, 1) == [{guid(3), 1}]
    end

    test "a path changed in view is told to who sees the player, and to who comes later", %{zone: zone} do
      {_account, %{id: changer}} = account_with_character()
      enter(zone, 1, {0.0, 0.0, 0.0})
      enter(zone, changer, {100.0, 0.0, 0.0}, 2)

      # (a new path unlocked is not yet the one worn)
      assert {:ok, %{active: 2}} = Instance.path_admin(zone, changer, {:force_unlock, 3})
      assert {:ok, %{active: 3}} = Instance.path_admin(zone, changer, {:force_change, 3})
      assert paths(drain(), 1) == [{guid(changer), 2}, {guid(changer), 3}]

      enter(zone, 3, {50.0, 0.0, 0.0})
      assert {guid(changer), 3} in paths(drain(), 3)
    end

    test "movement is relayed to the players who see the mover, not to the mover or to far players", %{zone: zone, world_id: world} do
      enter(zone, 1, {0.0, 0.0, 0.0})
      enter(zone, 2, {100.0, 0.0, 0.0})
      enter(zone, 3, {1_000.0, 0.0, 0.0})
      drain()

      VisibilityBroadcaster.broadcast_player_movement(guid(1), command(guid(1)), world, 1)
      sent = drain()

      assert count(sent, 2, :server_entity_command) == 1
      assert count(sent, 1, :server_entity_command) == 0
      assert count(sent, 3, :server_entity_command) == 0
    end

    test "a position update is relayed the same way", %{zone: zone, world_id: world} do
      enter(zone, 1, {0.0, 0.0, 0.0})
      enter(zone, 2, {100.0, 0.0, 0.0})
      enter(zone, 3, {1_000.0, 0.0, 0.0})
      drain()

      VisibilityBroadcaster.broadcast_player_position(guid(1), {5.0, 0.0, 5.0}, world, 1)
      sent = drain()

      assert count(sent, 2, :server_entity_command) == 1
      assert count(sent, 3, :server_entity_command) == 0
    end

    test "walking into the view range creates the pair both ways; leaving it destroys both ways", %{zone: zone} do
      enter(zone, 1, {0.0, 0.0, 0.0})
      enter(zone, 3, {1_000.0, 0.0, 0.0})
      drain()

      # 210 m: not yet.
      move(zone, 3, {210.0, 0.0, 0.0})
      assert guids(drain(), 3, :server_entity_create) == []

      # 190 m: in view.
      move(zone, 3, {190.0, 0.0, 0.0})
      sent = drain()
      assert guids(sent, 3, :server_entity_create) == [guid(1)]
      assert guids(sent, 1, :server_entity_create) == [guid(3)]

      # Syncing again changes nothing; 215 m is between the view and the forget range: they stay.
      :ok = Instance.sync_player_views(zone)
      move(zone, 3, {215.0, 0.0, 0.0})
      sent = drain()
      assert guids(sent, 3, :server_entity_destroy) == []
      assert guids(sent, 1, :server_entity_destroy) == []

      # 230 m: out of view, destroyed both ways, and no longer sent the other's movement.
      move(zone, 3, {230.0, 0.0, 0.0})
      sent = drain()
      assert guids(sent, 3, :server_entity_destroy) == [guid(1)]
      assert guids(sent, 1, :server_entity_destroy) == [guid(3)]

      VisibilityBroadcaster.broadcast_player_movement(guid(1), command(guid(1)), elem(zone, 0), 1)
      assert count(drain(), 3, :server_entity_command) == 0
    end

    test "a full refresh tracks both sides of a walk and a teleport across cells", %{zone: zone} do
      # Keep the zone above the direct scan size, with the other players out of range.
      for id <- 4..33, do: enter(zone, id, {id * 500.0, 0.0, 2_000.0})
      enter(zone, 1, {-1.0, 0.0, -1.0})
      enter(zone, 2, {100.0, 0.0, 1.0})
      enter(zone, 3, {5_000.0, 0.0, 1.0})
      assert Instance.player_count(zone) == 33
      assert guids(drain(), 2, :server_entity_create) == [guid(1)]

      move(zone, 2, {230.0, 0.0, 1.0})
      sent = drain()
      assert guids(sent, 1, :server_entity_destroy) == [guid(2)]
      assert guids(sent, 2, :server_entity_destroy) == [guid(1)]

      # Players 1 and 2 are in diagonally adjacent cells.
      move(zone, 2, {100.0, 0.0, 1.0})
      sent = drain()
      assert guids(sent, 1, :server_entity_create) == [guid(2)]
      assert guids(sent, 2, :server_entity_create) == [guid(1)]

      :ok = Instance.player_relocated(zone, guid(2), {5_050.0, 0.0, 1.0}, nil)
      :ok = Instance.sync_player_views(zone)
      sent = drain()
      assert guids(sent, 1, :server_entity_destroy) == [guid(2)]
      assert guids(sent, 2, :server_entity_destroy) == [guid(1)]
      assert guids(sent, 2, :server_entity_create) == [guid(3)]
      assert guids(sent, 3, :server_entity_create) == [guid(2)]

      assert {:ok, _} = Instance.leave(zone, guid(2))
      sent = drain()
      assert guids(sent, 3, :server_entity_destroy) == [guid(2)]
      assert guids(sent, 1, :server_entity_destroy) == []
    end

    test "a teleport across the zone is a destroy for the old neighbours and a create for the new ones", %{zone: zone} do
      enter(zone, 1, {0.0, 0.0, 0.0})
      enter(zone, 2, {50.0, 0.0, 0.0})
      enter(zone, 3, {5_000.0, 0.0, 0.0})
      drain()

      move(zone, 2, {5_050.0, 0.0, 0.0})
      sent = drain()

      assert guids(sent, 1, :server_entity_destroy) == [guid(2)]
      assert guids(sent, 2, :server_entity_destroy) == [guid(1)]
      assert guids(sent, 2, :server_entity_create) == [guid(3)]
      assert guids(sent, 3, :server_entity_create) == [guid(2)]
    end

    test "leaving destroys the player for the players who see it, not for the others", %{zone: zone} do
      enter(zone, 1, {0.0, 0.0, 0.0})
      enter(zone, 2, {100.0, 0.0, 0.0})
      enter(zone, 3, {1_000.0, 0.0, 0.0})
      drain()

      {:ok, _} = Instance.leave(zone, guid(1))
      sent = drain()

      assert guids(sent, 2, :server_entity_destroy) == [guid(1)]
      assert guids(sent, 3, :server_entity_destroy) == []
    end

    test "entering again (the same connection) is not a second destroy, and the viewers get the create", %{zone: zone} do
      enter(zone, 1, {0.0, 0.0, 0.0})
      enter(zone, 2, {100.0, 0.0, 0.0})
      drain()

      enter(zone, 1, {0.0, 0.0, 0.0})
      sent = drain()

      assert guids(sent, 2, :server_entity_destroy) == []
      assert guids(sent, 2, :server_entity_create) == [guid(1)]
      assert guids(sent, 1, :server_entity_create) == [guid(2)]
    end

    test "a spell's start and go reach the caster and the players who see it, not far players", %{zone: zone} do
      enter(zone, 1, {0.0, 0.0, 0.0})
      enter(zone, 2, {100.0, 0.0, 0.0})
      enter(zone, 3, {1_000.0, 0.0, 0.0})
      drain()

      # Kick (Spell4Base 38017): instant, 20 s cooldown.
      cast_kick(zone)
      sent = drain()

      for id <- [1, 2] do
        assert count(sent, id, :server_spell_start) == 1, "start for #{id}"
        assert count(sent, id, :server_spell_go) == 1, "go for #{id}"
      end

      assert count(sent, 3, :server_spell_start) == 0
      assert count(sent, 3, :server_spell_go) == 0
    end

    test "a message that is not about one player (a broadcast) still goes to everyone", %{zone: zone} do
      enter(zone, 1, {0.0, 0.0, 0.0})
      enter(zone, 2, {100.0, 0.0, 0.0})
      enter(zone, 3, {1_000.0, 0.0, 0.0})
      drain()

      Instance.broadcast(zone, {:server_entity_command, <<0>>, guid(1)})
      sent = drain()

      assert count(sent, 2, :server_entity_command) == 1
      assert count(sent, 3, :server_entity_command) == 1
    end
  end

  describe "with the view range off (range 0)" do
    setup do
      Application.put_env(:bezgelor_world, :player_view, range: 0.0)
      :ok
    end

    test "everyone in the zone is created for everyone, and sent every relay", %{zone: zone, world_id: world} do
      enter(zone, 1, {0.0, 0.0, 0.0}, 1)
      enter(zone, 2, {100.0, 0.0, 0.0}, 2)
      enter(zone, 3, {1_000.0, 0.0, 0.0})
      sent = drain()

      assert Enum.sort(guids(sent, 3, :server_entity_create)) == Enum.sort([guid(1), guid(2)])
      assert Enum.sort(guids(sent, 1, :server_entity_create)) == Enum.sort([guid(2), guid(3)])
      assert Enum.sort(paths(sent, 3)) == Enum.sort([{guid(1), 1}, {guid(2), 2}])
      assert Enum.sort(paths(sent, 1)) == Enum.sort([{guid(2), 2}, {guid(3), 0}])

      VisibilityBroadcaster.broadcast_player_movement(guid(1), command(guid(1)), world, 1)
      sent = drain()
      assert count(sent, 2, :server_entity_command) == 1
      assert count(sent, 3, :server_entity_command) == 1

      cast_kick(zone)
      sent = drain()
      assert count(sent, 3, :server_spell_start) == 1
      assert count(sent, 3, :server_spell_go) == 1

      :ok = Instance.sync_player_views(zone)
      assert drain() == []
    end
  end
end
