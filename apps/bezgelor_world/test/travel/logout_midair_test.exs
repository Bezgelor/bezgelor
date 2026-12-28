defmodule BezgelorWorld.Travel.LogoutMidairTest do
  @moduledoc """
  A player who closes the game window (a disconnect, or a logout) while falling is put back where
  the fall began, not in mid-air: the periodic save stores nothing then, and the logout and the disconnect write the
  last place the player stood on a floor, as the zone knows it, if no periodic save came after it. That holds for a rider
  too, whose place no periodic save writes. Whoever is not in mid-air is stored where it is.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.TestHelpers, only: [wait_until: 2]

  alias BezgelorDb.{Accounts, Characters, Realms, WriteBehind}
  alias BezgelorProtocol.{Connection, PositionSave, Teleport}
  alias BezgelorProtocol.Handler.{CharacterSelectHandler, EntityCommandHandler}
  alias BezgelorProtocol.Handler.{MovementControlAckHandler, WorldEntryHandler}
  alias BezgelorWorld.DayOne.Wire
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}
  alias BezgelorWorld.ZoneMapFixture, as: Fixture

  # QuestTestIsland, as in logout_position_test: a small real world with no creature spawns.
  @world 625
  @west 29

  setup do
    tmp = Path.join(System.tmp_dir!(), "bezgelor_midair_#{System.unique_integer([:positive])}")
    Fixture.write(tmp, "QuestTestIsland", %{{64, 64} => %{0 => @west, 1 => 647}})
    previous_dir = Application.get_env(:bezgelor_data, :terrain_dir)
    previous_trust = Application.get_env(:bezgelor_protocol, :trust_checks)
    Application.put_env(:bezgelor_data, :terrain_dir, tmp)
    Application.put_env(:bezgelor_protocol, :trust_checks, movement: [mode: :off])

    {:ok, account} =
      Accounts.create_account("midair#{System.unique_integer([:positive])}@test.com", "password123")

    realm =
      List.first(Realms.list_realms()) ||
        elem(
          Realms.create_realm(%{name: "MidairRealm", address: "127.0.0.1", port: 24000, type: :pve}),
          1
        )

    {:ok, character} =
      Characters.create_character(account.id, %{
        realm_id: realm.id,
        name: "Midairtester#{System.unique_integer([:positive])}",
        sex: 0,
        race: 1,
        class: 1,
        faction_id: 167,
        world_id: @world,
        world_zone_id: @west,
        location_x: 10.0,
        location_y: 20.0,
        location_z: 30.0
      })

    on_exit(fn ->
      InstanceSupervisor.stop_instance(@world, 1)
      restore(:bezgelor_data, :terrain_dir, previous_dir)
      restore(:bezgelor_protocol, :trust_checks, previous_trust)
      File.rm_rf!(tmp)
    end)

    state = %Connection{
      connection_type: :world,
      state: :authenticated,
      buffer: <<>>,
      session_data: %{account_id: account.id}
    }

    {:reply_multi_world_encrypted, _, state} =
      CharacterSelectHandler.handle(<<character.id::little-64>>, state)

    {:reply_multi_world_encrypted, _, state} = WorldEntryHandler.handle(<<>>, state)

    {:ok, state: state, id: character.id}
  end

  defp restore(app, key, nil), do: Application.delete_env(app, key)
  defp restore(app, key, value), do: Application.put_env(app, key, value)

  # One move, with the periodic save due at once (in play it is due every 5 s).
  defp step(state, position) do
    state = put_in(state.session_data[:last_position_save], nil)
    {:ok, state} = EntityCommandHandler.handle(Wire.move(1, position), state)
    state
  end

  # The same with no save due.
  defp walk(state, position) do
    {:ok, state} = EntityCommandHandler.handle(Wire.move(1, position), state)
    state
  end

  defp place(id) do
    %{location_x: x, location_y: y, location_z: z} = Characters.get_character(id)
    {x, y, z}
  end

  test "closing the window mid-fall puts the player back at the ledge, not in mid-air", %{
    state: state,
    id: id
  } do
    # Stands on the ledge: a grounded place, saved by the periodic save.
    state = step(state, {12.0, 20.0, 30.0})
    WriteBehind.flush(id)
    assert place(id) == {12.0, 20.0, 30.0}

    # Steps off: 6 m down in one packet. Mid-air; the periodic save must not store it.
    state = step(state, {12.0, 14.0, 30.0})
    WriteBehind.flush(id)
    assert place(id) == {12.0, 20.0, 30.0}

    # The window is closed before landing: the disconnect path writes the place.
    _ = Connection.leave_world(state)

    assert place(id) == {12.0, 20.0, 30.0}
  end

  test "a fall before the next periodic save: the place is the ledge, not the last save's", %{
    state: state,
    id: id
  } do
    # On to the ledge with no save due, then off it with one due: in mid-air it stores nothing.
    state =
      state |> step({12.0, 20.0, 30.0}) |> walk({14.0, 20.0, 30.0}) |> step({16.0, 14.0, 30.0})

    WriteBehind.flush(id)
    assert place(id) == {12.0, 20.0, 30.0}

    _ = Connection.leave_world(state)
    assert place(id) == {14.0, 20.0, 30.0}
  end

  # A ride that lets its rider off in the air (`PositionSave.let_off/4`): the place is the ground below them, and never
  # the one they last stood at, which is where they got on.
  for {what, ms} <- [{"during the fall", 0}, {"later, still in the air", 10_000}] do
    test "let off in the air by a ride and gone #{what}: the place is the ground below", %{state: state, id: id} do
      # The place they last stood at is newer than the last save (the question makes sure that the zone has it).
      state = state |> step({12.0, 20.0, 30.0}) |> walk({14.0, 20.0, 30.0})
      refute Instance.airborne?({@world, 1}, state.session_data.entity_guid)

      # (a millisecond later at least, as the times are compared)
      stood = System.monotonic_time(:millisecond)
      wait_until(fn -> System.monotonic_time(:millisecond) > stood end, 1_000)
      now = System.monotonic_time(:millisecond)

      state = %{state | session_data: PositionSave.let_off(state.session_data, {16.0, 14.0, 30.0}, {16.0, 2.0, 30.0}, now)}
      state = walk(state, {16.0, 13.0, 30.0})
      state = update_in(state.session_data.let_off.until, &(&1 - unquote(ms)))
      _ = Connection.leave_world(state)
      WriteBehind.flush(id)

      assert place(id) == {16.0, 2.0, 30.0}
    end
  end

  test "a save made after the last level step is kept: hops over uneven ground", %{
    state: state,
    id: id
  } do
    state = state |> step({12.0, 20.0, 30.0}) |> walk({14.0, 20.0, 30.0})

    # On over ground where no step is level (a millisecond later at least, as the times are compared).
    stood = System.monotonic_time(:millisecond)
    wait_until(fn -> System.monotonic_time(:millisecond) > stood end, 1_000)
    state = Enum.reduce(1..20, state, &step(&2, {14.0 + &1, 20.0 + rem(&1, 3) * 0.1, 30.0}))
    state = step(state, {35.0, 21.5, 30.0})
    _ = Connection.leave_world(state)
    WriteBehind.flush(id)

    # The last save's place, a step back, and not the last level one, 20 m back.
    {x, y, z} = place(id)
    assert {x, z} == {34.0, 30.0}
    assert_in_delta y, 20.2, 0.001
  end

  test "a logout on a ramp is the place itself", %{state: state, id: id} do
    state = state |> step({12.0, 20.0, 30.0}) |> walk({14.0, 20.0, 30.0})
    state = Enum.reduce(1..20, state, &walk(&2, {14.0 + &1, 20.0 + &1 * 0.5, 30.0}))
    _ = Connection.leave_world(state)
    assert place(id) == {34.0, 30.0, 30.0}
  end

  test "a connection lost on a mount, just after a step over a metre, keeps the ride", %{
    state: state,
    id: id
  } do
    state = step(state, {12.0, 20.0, 30.0})
    WriteBehind.flush(id)

    zone = {@world, 1}
    guid = state.session_data.entity_guid
    # The summon spell of the Equivar.
    Instance.cast_spell(zone, guid, %{spell4_id: 2823, user_initiated: false})
    wait_until(fn -> mount_guid(zone, guid) end, 10_000)
    mount = mount_guid(zone, guid)

    # A rider's client names its mount as its platform: no periodic save while it rides.
    state = put_in(state.session_data[:platform], {mount, :other})
    Instance.player_platform(zone, guid, mount)

    state =
      Enum.reduce([{20.0, 20.5}, {28.0, 21.75}, {36.0, 21.75}], state, fn {x, y}, state ->
        step(state, {x, y, 30.0})
      end)

    WriteBehind.flush(id)
    assert place(id) == {12.0, 20.0, 30.0}

    # Down a bank, 1.75 m in one step, and the connection is gone.
    state = step(state, {40.0, 20.0, 30.0})
    _ = Connection.leave_world(state)
    assert place(id) == {36.0, 21.75, 30.0}
  end

  test "off a ledge, a leave in the fall is stored on the ledge", %{state: state, id: id} do
    state = state |> step({12.0, 20.0, 30.0}) |> walk({14.0, 20.0, 30.0})
    # (gravity 32, a place every 100 ms; from the fourth step on each is over a metre)
    state = Enum.reduce(1..8, state, &walk(&2, {14.0 + &1 * 0.7, 20.0 - 0.16 * &1 * &1, 30.0}))
    _ = Connection.leave_world(state)
    assert place(id) == {14.0, 20.0, 30.0}
  end

  test "a rider whose connection is lost in the fall off a ledge is stored on the ledge",
       %{
         state: state,
         id: id
       } do
    zone = {@world, 1}
    guid = state.session_data.entity_guid
    Instance.cast_spell(zone, guid, %{spell4_id: 2823, user_initiated: false})
    wait_until(fn -> mount_guid(zone, guid) end, 10_000)
    mount = mount_guid(zone, guid)
    state = put_in(state.session_data[:platform], {mount, :other})
    Instance.player_platform(zone, guid, mount)

    state = state |> step({20.0, 20.0, 30.0}) |> step({28.0, 20.0, 30.0})
    state = Enum.reduce(1..5, state, &step(&2, {28.0 + &1 * 1.4, 20.0 - 0.16 * &1 * &1, 30.0}))
    _ = Connection.leave_world(state)
    assert place(id) == {28.0, 20.0, 30.0}
  end

  # (Guards the forgetting of the place: without it, the ledge would be stored.)
  test "a connection lost right after a teleport does not bring back the place before it", %{
    state: state,
    id: id
  } do
    state = state |> step({12.0, 20.0, 30.0}) |> walk({14.0, 20.0, 30.0})

    {:ok, _, state} =
      Teleport.teleport_to(state, %{
        world_id: @world,
        zone_id: @west,
        position: {24.0, 60.0, 30.0}
      })

    {:ok, state} = MovementControlAckHandler.handle(<<1::little-32>>, state)
    _ = Connection.leave_world(state)
    assert place(id) == {24.0, 60.0, 30.0}
  end

  defp mount_guid({world_id, instance_id}, guid) do
    zone = GenServer.whereis(Instance.via_tuple(world_id, instance_id))
    (:sys.get_state(zone).player_info[guid][:mount] || %{})[:guid]
  end

  test "a zone too busy to answer at once does not cost a grounded player the logout place", %{
    state: state,
    id: id
  } do
    state = step(state, {12.0, 20.0, 30.0})
    WriteBehind.flush(id)

    # A walk of 2 m with the periodic save not due: only the logout can write this place.
    {:ok, state} = EntityCommandHandler.handle(Wire.move(1, {14.0, 20.0, 30.0}), state)
    WriteBehind.flush(id)
    assert place(id) == {12.0, 20.0, 30.0}

    # The zone is held for longer than the one-off mid-air question waits (100 ms); the
    # logout still asks it, and the place the player stands on must be written.
    zone = GenServer.whereis(Instance.via_tuple(@world, 1))
    :ok = :sys.suspend(zone)
    Task.start(fn -> Process.sleep(300) && :sys.resume(zone) end)

    _ = Connection.leave_world(state)

    assert place(id) == {14.0, 20.0, 30.0}
  end
end
