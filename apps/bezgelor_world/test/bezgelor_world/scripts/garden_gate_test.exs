defmodule BezgelorWorld.Scripts.GardenGateTest do
  @moduledoc """
  Player report 3967: the Garden Gate of Thayd's Arborian Gardens (Creature2 47494, entity type 4, on the map prop
  2966615) does not open. It is spawned from the captured data, shut. The client offers no player its activation (the
  row's `prerequisiteIdAnimState` 4106 is a level less than 1), so it opens for who comes within 10 m, from either side,
  and shuts once nobody has been there for a while (`BezgelorWorld.Scripts.GardenGate`).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Store
  alias BezgelorProtocol.Packets.World.ServerEntityCreate
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Scripts.GardenGate

  @gate 47_494
  @at {3689.381, -845.6207, -1956.435}
  # 9 m west of the gate, where it could be neither selected nor used
  @west {3680.4, -844.7, -1956.4}
  @east {3698.3, -845.6, -1956.4}
  @far_west {3660.0, -844.7, -1956.4}
  @far_east {3719.0, -845.6, -1956.4}
  # the looks in a row that find nobody before the gate shuts
  @looks 10

  setup do
    zone =
      start_zone(
        world_id: 51,
        instance_id: 802_000 + System.unique_integer([:positive]),
        scripts: [{:creature, [@gate], GardenGate, nil}]
      )

    {:ok, zone: zone, gate: elem(gate(zone), 0)}
  end

  defp gate(zone) do
    assert [%{entity: %{guid: guid}} = unit] = creatures_of(zone, @gate, @at, 1.0)
    {guid, unit}
  end

  defp open?(zone, gate), do: Instance.get_creature(zone, gate)[:door_open] == true
  defp opens?(zone, gate), do: eventually(fn -> open?(zone, gate) end, 5_000)

  defp player(zone, position) do
    id = 72_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    enter(zone, connection(), id: id, position: position, health: 10_000)
  end

  # The gate's own once-a-second look is done by hand.
  defp by_hand(zone), do: hold_timers(zone, script(zone, "GardenGate").id, 0)

  defp look(zone, times),
    do: for(_ <- 1..times, do: trigger(zone, "GardenGate", :on_timer, [:look, nil]))

  # The zone's creature tick has seen where the player is now.
  defp settled(zone, player, position) do
    Instance.player_moved(zone, player, position, nil)
    Process.sleep(600)
  end

  test "the gate stands shut, as a door on its prop, and stays so with nobody near", %{zone: zone} do
    {guid, unit} = gate(zone)
    create = ServerEntityCreate.from_creature(unit)
    assert create.entity_type == ServerEntityCreate.door_type()
    assert create.active_prop_id == 2_966_615

    player(zone, @far_west)
    Process.sleep(600)
    refute open?(zone, guid)
  end

  test "the client offers no player the gate's activation: its prerequisite is a level less than 1" do
    assert {:ok, creature} = Store.get_creature_full(@gate)
    assert creature.prerequisiteIdAnimState == 4106
  end

  for {side, far, near} <- [{"west", @far_west, @west}, {"east", @far_east, @east}] do
    test "who walks up from the #{side} finds it open, and it shuts after they have gone", ctx do
      %{zone: zone, gate: gate} = ctx
      far = unquote(Macro.escape(far))
      by_hand(zone)
      player = player(zone, far)
      Process.sleep(600)
      refute open?(zone, gate)

      Instance.player_moved(zone, player, unquote(Macro.escape(near)), nil)
      assert opens?(zone, gate)

      # As long as they stand there it stays open.
      look(zone, @looks + 2)
      assert open?(zone, gate)

      settled(zone, player, far)
      look(zone, @looks - 1)
      assert open?(zone, gate)
      look(zone, 1)
      refute open?(zone, gate)

      # And again.
      Instance.player_moved(zone, player, unquote(Macro.escape(near)), nil)
      assert opens?(zone, gate)
      assert script_errors(zone) == []
    end
  end

  test "who arrives right beside it (a teleport, a login) finds it open", ctx do
    player(ctx.zone, @west)
    assert opens?(ctx.zone, ctx.gate)
  end

  test "it stays open for the second player when the first leaves", ctx do
    %{zone: zone, gate: gate} = ctx
    by_hand(zone)
    first = player(zone, @west)
    second = player(zone, @east)
    assert opens?(zone, gate)
    Process.sleep(600)

    settled(zone, first, @far_west)
    look(zone, @looks + 2)
    assert open?(zone, gate)

    settled(zone, second, @far_east)
    look(zone, @looks)
    refute open?(zone, gate)
  end

  test "who comes back while it waits starts the wait over", ctx do
    %{zone: zone, gate: gate} = ctx
    by_hand(zone)
    player = player(zone, @west)
    assert opens?(zone, gate)

    settled(zone, player, @far_west)
    look(zone, @looks - 1)
    settled(zone, player, @west)
    settled(zone, player, @far_west)
    look(zone, @looks - 1)
    assert open?(zone, gate)
    look(zone, 1)
    refute open?(zone, gate)
  end

  test "it shuts by itself after a player who logs out beside it", ctx do
    %{zone: zone, gate: gate} = ctx
    player = player(zone, @west)
    assert opens?(zone, gate)

    assert {:ok, _} = Instance.leave(zone, player)
    Process.sleep(500)
    assert open?(zone, gate)
    assert eventually(fn -> not open?(zone, gate) end, GardenGate.shut_after_ms() + 10_000)
  end

  test "it does not shut on a player who lies dead in it", ctx do
    %{zone: zone, gate: gate} = ctx
    by_hand(zone)
    player = player(zone, @west)
    assert opens?(zone, gate)

    {world, instance} = zone

    :sys.replace_state(GenServer.whereis(Instance.via_tuple(world, instance)), fn state ->
      put_in(state.entities[player].health, 0)
    end)

    Process.sleep(600)
    look(zone, @looks + 2)
    assert open?(zone, gate)
  end

  test "a use that does arrive opens it", ctx do
    %{zone: zone, gate: gate} = ctx
    trigger(zone, "GardenGate", :on_activate, [%{name: "Probe"}, %{guid: gate}, :activate])
    assert open?(zone, gate)
  end

  test "the script is bound to the gate, with its range" do
    assert {GardenGate, nil} in BezgelorWorld.Script.Registry.lookup(:creature, @gate)
    assert GardenGate.__script__().range == 10.0
  end
end
