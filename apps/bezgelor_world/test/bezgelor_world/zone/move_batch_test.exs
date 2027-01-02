defmodule BezgelorWorld.Zone.MoveBatchTest do
  @moduledoc """
  Players' movement is collected for `MOVEMENT_BATCH_MS` and sent to each player as one message: every move, in order, and never
  after something newer about the same player (its destroy, its next spell or forced move).
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorWorld.VisibilityBroadcaster
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor, MoveBatch}

  # Long enough that nothing but the zone's own flush sends a move within a test that says so.
  @never 60_000

  describe "the moves that wait (pure)" do
    test "the first is told apart, and all are taken once, in order" do
      assert MoveBatch.add(1, "a") == :first
      assert MoveBatch.add(2, "b") == :waiting
      assert MoveBatch.add(1, "c") == :waiting
      assert MoveBatch.take() == [{1, "a"}, {2, "b"}, {1, "c"}]
      assert MoveBatch.take() == []
      assert MoveBatch.add(1, "d") == :first
      MoveBatch.take()
    end

    test "one player's are taken and the others stay, in order" do
      for {guid, data} <- [{1, "a"}, {2, "b"}, {1, "c"}, {3, "d"}], do: MoveBatch.add(guid, data)
      assert MoveBatch.take(1) == [{1, "a"}, {1, "c"}]
      assert MoveBatch.take(1) == []
      assert MoveBatch.take() == [{2, "b"}, {3, "d"}]
    end

    test "each connection gets the moves of the players it sees, in order" do
      [a, b] = for _ <- 1..2, do: spawn(fn -> :ok end)

      viewers = fn
        1 -> [b]
        2 -> [a]
        3 -> [a, b]
        4 -> []
      end

      moves = [{1, "1"}, {3, "3"}, {2, "2"}, {4, "4"}, {1, "1 again"}]

      assert MoveBatch.by_connection(moves, viewers) == %{
               a => ["3", "2"],
               b => ["1", "3", "1 again"]
             }
    end
  end

  describe "in a zone" do
    setup do
      view = Application.get_env(:bezgelor_world, :player_view)
      batch = Application.get_env(:bezgelor_world, :movement_batch_ms)

      on_exit(fn ->
        restore(:player_view, view)
        restore(:movement_batch_ms, batch)
      end)

      Application.put_env(:bezgelor_world, :player_view, range: 200.0, forget: 220.0)
      window(@never)

      world_id = 940_000 + System.unique_integer([:positive])
      {:ok, _} = InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "Test"})
      on_exit(fn -> InstanceSupervisor.stop_instance(world_id, 1) end)
      {:ok, zone: {world_id, 1}}
    end

    test "a window's moves reach each player as one message, in order, without its own", %{
      zone: zone
    } do
      window(150)
      for id <- 1..3, do: enter(zone, id, {id * 10.0, 0.0, 0.0})
      drain()

      for {id, n} <- [{1, 1}, {2, 2}, {1, 3}], do: relay(zone, id, n)
      assert drain() == []

      assert_receive {:sent, 3, :moves, moves}, 1_000
      assert moves == [step(1, 1), step(2, 2), step(1, 3)]
      assert_receive {:sent, 2, :moves, [first, second]}
      assert [first, second] == [step(1, 1), step(1, 3)]
      assert_receive {:sent, 1, :server_entity_command, only}
      assert only == step(2, 2)
      assert drain() == []
    end

    test "a second window follows the first", %{zone: zone} do
      window(20)
      for id <- 1..2, do: enter(zone, id, {id * 10.0, 0.0, 0.0})
      drain()

      for n <- 1..3 do
        relay(zone, 1, n)
        assert_receive {:sent, 2, :server_entity_command, data}, 1_000
        assert data == step(1, n)
      end
    end

    test "0 relays each move at once", %{zone: zone} do
      window(0)
      for id <- 1..2, do: enter(zone, id, {id * 10.0, 0.0, 0.0})
      drain()
      for n <- 1..2, do: relay(zone, 1, n)
      expected = for n <- 1..2, do: {:sent, 2, :server_entity_command, step(1, n)}
      assert drain() == expected
    end

    test "a player who leaves is moved before it is destroyed, and never after", %{zone: zone} do
      for id <- 1..2, do: enter(zone, id, {id * 10.0, 0.0, 0.0})
      drain()
      relay(zone, 1, 1)
      {:ok, _} = leave(zone, 1)

      assert about(drain(), 2, 1) == [:server_entity_command, :server_entity_destroy]
      assert flush(zone) == []
    end

    test "a player who goes out of view is moved before it is destroyed, and never after", %{
      zone: zone
    } do
      for id <- 1..2, do: enter(zone, id, {id * 10.0, 0.0, 0.0})
      drain()
      relay(zone, 1, 1)
      Instance.player_moved(zone, guid(1), {900.0, 0.0, 0.0}, nil)
      :ok = Instance.sync_player_views(zone)
      assert about(drain(), 2, 1) == [:server_entity_command, :server_entity_destroy]

      relay(zone, 1, 2)
      assert flush(zone) == []
    end

    for {name, range} <- [{"with a view range", 200.0}, {"with the whole zone in view", 0.0}] do
      test "one who enters is sent no move from before it was sent the mover, #{name}", %{
        zone: zone
      } do
        Application.put_env(:bezgelor_world, :player_view, range: unquote(range))
        for id <- 1..2, do: enter(zone, id, {id * 10.0, 0.0, 0.0})
        drain()
        relay(zone, 1, 1)
        enter(zone, 3, {30.0, 0.0, 0.0})

        sent = drain() ++ flush(zone)
        assert :server_entity_create in about(sent, 3, 1)
        refute :server_entity_command in about(sent, 3, 1)
        assert :server_entity_command in about(sent, 2, 1)
      end
    end

    test "what else is sent about a player goes after its moves, and lets the others' wait", %{
      zone: zone
    } do
      for id <- 1..3, do: enter(zone, id, {id * 10.0, 0.0, 0.0})
      drain()
      relay(zone, 1, 1)
      relay(zone, 2, 2)
      # (any packet about player 1 to those who see it)
      {world, instance} = zone

      Instance.relay_from_player(
        {world, instance},
        guid(1),
        :server_emote,
        <<guid(1)::little-32>>
      )

      sent = drain()
      assert about(sent, 3, 1) == [:server_entity_command, :server_emote]
      assert about(sent, 3, 2) == []
      assert about(flush(zone), 3, 2) == [:server_entity_command]
    end

    test "a packet for the whole zone goes after every move", %{zone: zone} do
      for id <- 1..2, do: enter(zone, id, {id * 10.0, 0.0, 0.0})
      drain()
      relay(zone, 1, 1)
      Instance.broadcast(zone, {:server_chat, <<guid(1)::little-32>>})
      assert about(drain(), 2, 1) == [:server_entity_command, :server_chat]
    end
  end

  describe "MOVEMENT_BATCH_MS" do
    @runtime Path.expand("../../../../../config/runtime.exs", __DIR__)
    @name "MOVEMENT_BATCH_MS"

    setup do
      saved = System.get_env(@name)

      on_exit(fn ->
        if saved, do: System.put_env(@name, saved), else: System.delete_env(@name)
      end)

      System.delete_env(@name)
    end

    test "unset, the default of 20 ms stays" do
      assert runtime_value() == nil
      previous = Application.get_env(:bezgelor_world, :movement_batch_ms)
      on_exit(fn -> restore(:movement_batch_ms, previous) end)
      Application.delete_env(:bezgelor_world, :movement_batch_ms)
      assert MoveBatch.window_ms() == 20
    end

    test "a number of milliseconds, or off" do
      for {value, ms} <- [{"50", 50}, {" 0 ", 0}, {"Off", 0}] do
        System.put_env(@name, value)
        assert runtime_value() == ms
      end
    end

    test "anything else stops the start" do
      for value <- ["soon", "-1", "20.5", "1001"] do
        System.put_env(@name, value)
        assert_raise RuntimeError, ~r/MOVEMENT_BATCH_MS is not a whole number/, &runtime_value/0
      end
    end

    defp runtime_value do
      @runtime
      |> Config.Reader.read!(env: :dev, target: :host)
      |> get_in([:bezgelor_world, :movement_batch_ms])
    end
  end

  defp restore(key, nil), do: Application.delete_env(:bezgelor_world, key)
  defp restore(key, value), do: Application.put_env(:bezgelor_world, key, value)
  defp window(ms), do: Application.put_env(:bezgelor_world, :movement_batch_ms, ms)
  defp guid(id), do: EntityId.player(id)
  defp step(id, n), do: <<guid(id)::little-32, n, 2, 3>>

  defp relay({world, instance}, id, n),
    do: VisibilityBroadcaster.broadcast_player_movement(guid(id), step(id, n), world, instance)

  # The timer's message, now, and what it sent.
  defp flush({world, instance}) do
    [{pid, _}] = Registry.lookup(BezgelorWorld.ZoneRegistry, {world, instance})
    send(pid, :flush_moves)
    drain()
  end

  defp leave(zone, id), do: Instance.leave(zone, guid(id))

  # The opcodes `viewer` was sent about player `id`, in order.
  defp about(sent, viewer, id) do
    guid = guid(id)

    Enum.flat_map(sent, fn
      {:sent, ^viewer, :moves, moves} ->
        for <<^guid::little-32, _::binary>> <- moves, do: :server_entity_command

      {:sent, ^viewer, opcode, <<^guid::little-32, _::binary>>} ->
        [opcode]

      _ ->
        []
    end)
    |> Enum.filter(
      &(&1 in ~w(server_entity_command server_entity_create server_entity_destroy server_emote server_chat)a)
    )
  end

  defp enter(zone, id, position) do
    entity = %Entity{
      guid: guid(id),
      type: :player,
      name: "P#{id}",
      level: 1,
      position: position,
      rotation: {0.5, 0.0, 0.0}
    }

    character = %{
      id: id,
      name: "P#{id}",
      race: 1,
      class: 1,
      sex: 0,
      level: 1,
      faction_id: 167,
      title: 0,
      appearance: nil
    }

    :ok = Instance.enter(zone, entity, character, fake_connection(id))
  end

  defp fake_connection(id) do
    test = self()

    spawn_link(fn ->
      loop = fn loop ->
        receive do
          {:"$gen_cast", {:send_packet, opcode, data}} -> send(test, {:sent, id, opcode, data})
          {:"$gen_cast", {:send_moves, moves}} -> send(test, {:sent, id, :moves, moves})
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
end
