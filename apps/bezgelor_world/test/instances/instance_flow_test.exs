defmodule BezgelorWorld.Instances.FlowTest do
  @moduledoc """
  Instanced maps end to end through the real handlers (F4/F7): character
  select and world entry, entering an instance (GM command, portal), its own
  spawns, re-entry, leaving to the return location, relogging inside, resets,
  lockouts from an encounter kill, unloading with nothing left behind, and the
  memory an instance costs. The test process is the player's connection.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.TestHelpers

  alias BezgelorCore.EntityId
  alias BezgelorDb.{Accounts, Characters, Realms}
  alias BezgelorProtocol.{Connection, Teleport}
  alias BezgelorProtocol.Handler.{CharacterSelectHandler, WorldEntryHandler}
  alias BezgelorWorld.Instances
  alias BezgelorWorld.Instances.{Commands, Manager}
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor, WorldSupervisor}

  # A small open world without spawns to start from.
  @open 625
  @efte 3404
  @ga 1462

  setup do
    # These tests assert that no instance is left; one of an earlier test may still be running empty.
    BezgelorWorld.TestHelpers.stop_all_instances()
    {:ok, account} = Accounts.create_account("inst#{System.unique_integer([:positive])}@test.com", "password123")

    realm =
      List.first(Realms.list_realms()) ||
        elem(Realms.create_realm(%{name: "InstRealm", address: "127.0.0.1", port: 24000, type: :pve}), 1)

    {:ok, character} =
      Characters.create_character(account.id, %{
        realm_id: realm.id,
        name: "Insttester#{System.unique_integer([:positive])}",
        sex: 0,
        race: 1,
        class: 1,
        faction_id: 167,
        level: 25,
        world_id: @open,
        world_zone_id: 0,
        location_x: 10.0,
        location_y: 20.0,
        location_z: 30.0
      })

    on_exit(fn ->
      for {world, id} <- [{@open, 1}] ++ Enum.map(Instances.list(), & &1.key) do
        Instances.force_reset({world, id})
        InstanceSupervisor.stop_instance(world, id)
      end
    end)

    state = %Connection{connection_type: :world, state: :authenticated, buffer: <<>>, session_data: %{account_id: account.id}}
    {:ok, character: character, state: state}
  end

  defp log_in(state, character) do
    {:reply_multi_world_encrypted, [{:server_world_enter, _} | _] = packets, state} =
      CharacterSelectHandler.handle(<<character.id::little-64>>, state)

    {packets, enter_world(state)}
  end

  defp enter_world(state) do
    {:reply_multi_world_encrypted, packets, state} = WorldEntryHandler.handle(<<>>, state)
    assert {:server_player_entered_world, _} = List.last(packets)
    # The instance occupancy cast reaches the Manager before the next call.
    _ = Manager.call(:list)
    state
  end

  # ServerChangeWorld's world id (15 bits).
  defp world_of(packets) do
    {:server_world_enter, <<low, high, _::binary>>} = List.keyfind(packets, :server_world_enter, 0)
    Bitwise.band(low + high * 256, 0x7FFF)
  end

  defp tick(ms_from_now), do: Manager.call({:tick, System.monotonic_time(:millisecond) + ms_from_now})

  test "enter an expedition, its own spawns, leave to where you were; the empty instance unloads leaving nothing",
       %{character: character, state: state} do
    {_, state} = log_in(state, character)
    assert state.session_data.zone_key == {@open, 1}

    {packets, state} = Commands.run(["enter", "#{@efte}"], state)
    assert world_of(packets) == @efte
    assert {:server_instance_settings, _} = List.keyfind(packets, :server_instance_settings, 0)
    assert state.session_data.instance_id > 1
    # The return location is the spot we left.
    assert %{world_id: @open, position: {10.0, 20.0, 30.0}} = state.session_data.instance_return
    assert %{world_id: @open} = BezgelorDb.Instances.get_return(character.id)

    state = enter_world(state)
    key = state.session_data.zone_key
    assert {@efte, id} = key
    assert id == state.session_data.instance_id
    assert Instance.player_count(key) == 1
    # The capture's phase 0 stands from the start (the exit portal, Captain Weir and three
    # crew); the ship's other rooms appear as the public event begins their phases.
    assert Instance.info(key).creature_count == 5
    # At the instance's entrance (WorldLocation2 50210).
    {:ok, entity} = Instance.get_entity(key, EntityId.player(character.id))
    assert_in_delta elem(entity.position, 0), -438.36, 0.1

    assert [%{key: ^key, kind: :expedition, owner: {:solo, cid}, occupants: occupants}] = Instances.list()
    assert cid == character.id
    assert Map.keys(occupants) == [character.id]

    # A duplicate ClientEnteredWorld is a no-op and leaves one registration.
    assert {:reply_multi_world_encrypted, [], ^state} = WorldEntryHandler.handle(<<>>, state)
    assert Instance.player_count(key) == 1
    assert [%{key: ^key, occupants: ^occupants}] = Instances.list()

    # A teleport within the instance keeps it.
    {:ok, _packets, state} = Teleport.teleport_to(state, %{world_id: @efte, position: {-420.0, -845.0, 120.0}})
    state = enter_world(state)
    assert state.session_data.zone_key == key

    # Leave: back at the open-world spot, the return location forgotten.
    {packets, state} = Commands.run(["leave"], state)
    assert world_of(packets) == @open
    state = enter_world(state)
    assert state.session_data.zone_key == {@open, 1}
    {:ok, back} = Instance.get_entity({@open, 1}, EntityId.player(character.id))
    assert back.position == {10.0, 20.0, 30.0}
    assert BezgelorDb.Instances.get_return(character.id) == nil
    refute Map.has_key?(state.session_data, :instance_return)

    # Empty: still there until the unload timer runs out, then gone, with its
    # world supervisor.
    tick(1_000)
    assert Instances.list() != []
    tick(Instances.Rules.empty_unload_ms() + 1_000)
    assert Instances.list() == []
    wait_until(fn -> BezgelorWorld.ProcessLookup.whereis(BezgelorWorld.ZoneRegistry, key) == nil end)
    wait_until(fn -> WorldSupervisor.whereis(@efte) == nil end)
  end

  test "a player above a normal expedition's level is rallied down to it on entry, a veteran run's is not; leaving ends it",
       %{character: character, state: state} do
    guid = EntityId.player(character.id)

    effective = fn {world, id} ->
      BezgelorWorld.LevelScaling.effective_level(:sys.get_state(Instance.via_tuple(world, id)).player_info[guid])
    end

    {_, state} = log_in(state, character)

    # Fragment Zero is level 6, the character 25.
    {_packets, state} = Commands.run(["enter", "3180"], state)
    state = enter_world(state)
    assert [%{kind: :expedition, rally: true, difficulty: 0}] = Instances.list()
    # The client is told (WorldForcesLevelScaling).
    assert %{flags: flags} = state.session_data.instance_settings
    assert flags == Instances.Rules.settings(%{difficulty: 0, rally: true}).flags
    assert flags != 0
    assert effective.(state.session_data.zone_key) == 6

    {_packets, state} = Commands.run(["leave"], state)
    state = enter_world(state)
    assert effective.(state.session_data.zone_key) == nil

    {_packets, state} = Commands.run(["enter", "3180", "veteran"], state)
    state = enter_world(state)
    assert %{rally: false} = Enum.find(Instances.list(), &(&1.key == state.session_data.zone_key))
    assert effective.(state.session_data.zone_key) == nil
  end

  test "/c leave takes a player out of Fragment Zero at once; /c stuck at its start does too (reports 600, 606)",
       %{character: character, state: state} do
    {_, state} = log_in(state, character)

    {packets, state} = Commands.run(["enter", "3180"], state)
    assert world_of(packets) == 3180
    state = enter_world(state)
    assert {3180, _} = state.session_data.zone_key

    {packets, state} = BezgelorWorld.Instances.Leave.run([], state)
    assert world_of(packets) == @open
    state = enter_world(state)
    assert state.session_data.zone_key == {@open, 1}
    {:ok, back} = Instance.get_entity({@open, 1}, EntityId.player(character.id))
    assert back.position == {10.0, 20.0, 30.0}

    # In the open world it refuses and moves nobody.
    {packets, state} = BezgelorWorld.Instances.Leave.run([], state)
    assert [{:server_chat, _}] = packets

    # Back in, standing at the start: /c stuck leads out (the zone has the connection leave).
    previous = Application.get_env(:bezgelor_world, :stuck)
    Application.put_env(:bezgelor_world, :stuck, wait_ms: 50)
    on_exit(fn -> Application.put_env(:bezgelor_world, :stuck, previous || []) end)
    BezgelorWorld.Stuck.Cooldowns.clear(character.id)

    {_packets, state} = Commands.run(["enter", "3180"], state)
    state = enter_world(state)
    key = state.session_data.zone_key
    assert {:ok, _} = Instance.stuck_start(key, EntityId.player(character.id), %{bind: nil})
    assert_receive {:run, _zone, _ref, fun}, 2_000
    {:ok, packets, state} = fun.(state)
    assert world_of(packets) == @open
    state = enter_world(state)
    assert state.session_data.zone_key == {@open, 1}
  end

  test "log out inside, log back in inside; after a GM reset, log in at the return location",
       %{character: character, state: state} do
    {_, state} = log_in(state, character)
    {_packets, state} = Commands.run(["enter", "#{@efte}"], state)
    state = enter_world(state)
    key = state.session_data.zone_key

    # Log out (back to character select) and in again: same instance.
    state = Connection.leave_world(state)
    _ = Manager.call(:list)
    assert %{instance_world_id: @efte, logged_out_at: %DateTime{}} = BezgelorDb.Instances.get_return(character.id)

    {packets, state} = log_in(state, character)
    assert world_of(packets) == @efte
    assert state.session_data.zone_key == key
    assert Instance.player_count(key) == 1

    # The GM resets it: the player is sent out (in its connection: {:run, ...}).
    state = Connection.leave_world(state)
    :ok = Instances.force_reset(key)

    {packets, state} = log_in(state, character)
    assert world_of(packets) == @open
    assert state.session_data.zone_key == {@open, 1}
  end

  test "a player inside is sent out by a GM reset", %{character: character, state: state} do
    {_, state} = log_in(state, character)
    {_packets, state} = Commands.run(["enter", "#{@efte}"], state)
    state = enter_world(state)
    key = state.session_data.zone_key

    :ok = Instances.force_reset(key)
    assert_receive {:run, _from, _ref, fun}, 2_000
    {:ok, packets, state} = fun.(state)
    assert world_of(packets) == @open
    state = enter_world(state)
    assert state.session_data.zone_key == {@open, 1}
    wait_until(fn -> BezgelorWorld.ProcessLookup.whereis(BezgelorWorld.ZoneRegistry, key) == nil end, 5_000)
  end

  test "/c instance boss: a new Protogames Academy at a boss, short of its ready circle; again, and the one before is reset",
       %{character: character, state: state} do
    academy = 3173
    {_, state} = log_in(state, character)

    # Outside an instance the world is named; a boss the world does not have is refused.
    for args <- [["boss", "6"], ["boss", "0", "3173"], ["boss", "8", "3173"], ["boss", "1", "#{@open}"]] do
      assert {[{:server_chat, _}], ^state} = Commands.run(args, state)
    end

    {packets, state} = Commands.run(["boss", "6", "3173"], state)
    assert world_of(packets) == academy
    state = enter_world(state)
    assert {^academy, first} = key = state.session_data.zone_key
    assert first > 1
    {at, _yaw} = BezgelorWorld.Scripts.ProtogamesAcademy.boss_start(6)
    {:ok, entity} = Instance.get_entity(key, EntityId.player(character.id))
    assert entity.position == at
    # The run is at boss 6: its ready circle (the ring, Creature2 70003) is open in the Seminar.
    wait_until(fn -> Enum.any?(Instance.creatures_in_range(key, at, 30.0, true), &(&1.entity.creature_id == 70_003)) end, 3_000)
    # The return location is where the tester came from.
    assert %{world_id: @open} = state.session_data.instance_return

    # Again, from inside (veteran, another boss): another instance, and the one before stops without sending the
    # tester anywhere.
    {packets, state} = Commands.run(["boss", "2", "veteran"], state)
    assert world_of(packets) == academy
    state = enter_world(state)
    assert {^academy, second} = key2 = state.session_data.zone_key
    assert second != first
    refute_receive {:run, _from, _ref, _fun}, 300
    wait_until(fn -> BezgelorWorld.ProcessLookup.whereis(BezgelorWorld.ZoneRegistry, key) == nil end, 5_000)
    assert [%{key: ^key2, difficulty: 1, occupants: occupants}] = Instances.list()
    assert Map.keys(occupants) == [character.id]
    {at, _yaw} = BezgelorWorld.Scripts.ProtogamesAcademy.boss_start(2)
    {:ok, entity} = Instance.get_entity(key2, EntityId.player(character.id))
    assert entity.position == at
    assert %{world_id: @open} = state.session_data.instance_return

    {packets, state} = Commands.run(["leave"], state)
    assert world_of(packets) == @open
    _ = state
  end

  test "/c instance boss in any instance: the bosses before it are left out, the event counts them, the tester stands where it does",
       %{character: character, state: state} do
    lair = 382
    {_, state} = log_in(state, character)

    # Stormtalon's Lair, boss 3 (Stormtalon): Blade-Wind and Aethros are left out, and the event's steps before
    # "Defeat Stormtalon" (314) have succeeded.
    {packets, state} = Commands.run(["boss", "3", "#{lair}"], state)
    assert world_of(packets) == lair
    state = enter_world(state)
    assert {^lair, _} = key = state.session_data.zone_key
    assert [%{key: ^key, defeated: ["blade_wind", "aethros"]}] = Instances.list()

    {:ok, plan} = BezgelorWorld.Instances.BossStart.plan(lair, 3)
    assert %{encounter: "stormtalon", defeated: ["blade_wind", "aethros"], script: nil, at: {at, _yaw}} = plan
    {:ok, entity} = Instance.get_entity(key, EntityId.player(character.id))
    assert entity.position == at

    # (a metre above where the data spawns him; the Lair's script summons him when the arena is entered)
    [x, y, z] = Enum.find(BezgelorData.Instances.for_world(lair)["spawns"], &(&1["id"] == "stl-stormtalon"))["position"]
    assert at == {x, y + 1.0, z}
    here = fn id -> Enum.filter(Instance.creatures_in_range(key, at, 5_000.0, true), &(&1.entity.creature_id == id)) end
    assert here.(17_160) == [] and here.(17_166) == [], "the bosses before it stand"
    # The Lair's script heard both fall, so it summons Stormtalon once the tester is in his arena (where the start
    # puts them), and has no errors.
    %{id: script} = Enum.find(Instance.scripts(key, :list), &(&1.name =~ "StormtalonsLair" and &1.type == :map))
    assert {:ok, %{aethros_dead: true}} = Instance.scripts(key, {:state, script})
    assert Instance.scripts(key, :errors) == []

    event = Enum.find(Map.values(Instance.scripts(key, :public_events)), &Enum.any?(&1.objective_states, fn o -> o.id == 314 end))
    status = fn id -> Enum.find_value(event.objective_states, &if(&1.id == id, do: &1.status)) end
    assert status.(312) == :succeeded and status.(313) == :succeeded
    assert status.(314) == :active

    # Again from inside, without naming the world: its first boss, nothing left out.
    {_packets, state} = Commands.run(["boss", "1", "veteran"], state)
    state = enter_world(state)
    assert {^lair, _} = key2 = state.session_data.zone_key
    assert key2 != key
    assert [%{key: ^key2, difficulty: 1, defeated: []}] = Instances.list()
    _ = state
  end

  @tag timeout: 600_000
  test "/c instance boss: every instanced world with bosses starts at its last boss without a script error",
       %{character: character, state: state} do
    alias BezgelorWorld.Instances.{BossStart, Rules}
    {_, state} = log_in(state, character)

    worlds =
      for doc <- BezgelorData.Instances.all(), world = doc["world_id"], is_integer(world), Rules.instanced?(world), (doc["encounters"] || []) != [], uniq: true, do: world

    assert length(worlds) >= 20

    {problems, _state} =
      Enum.reduce(worlds, {[], state}, fn world, {problems, state} ->
        n = length(BossStart.encounters(world))
        {packets, state} = Commands.run(["boss", "#{n}", "#{world}"], state)

        if state.session_data[:pending_teleport] do
          assert world_of(packets) == world
          state = enter_world(state)
          key = state.session_data.zone_key
          errors = for e <- Instance.scripts(key, :errors), do: "#{e.name} #{inspect(e.hook)}: #{String.slice(e.message, 0, 160)}"
          [%{defeated: defeated}] = Enum.filter(Instances.list(), &(&1.key == key))
          problems = if length(defeated) == n - 1, do: problems, else: [{world, :defeated, defeated} | problems]
          {if(errors == [], do: problems, else: [{world, errors} | problems]), state}
        else
          {[{world, :refused} | problems], state}
        end
      end)

    assert problems == []
  end

  test "BossStart.skipped: the steps before the boss's, or up to the last earlier boss's; then the earlier bosses' own" do
    alias BezgelorWorld.Instances.BossStart
    sequence = [[1], [2, 3], [10], [4], [20], [5]]
    present = [1, 2, 3, 4, 5, 10, 20, 30]
    assert BossStart.skipped(sequence, present, [10], 20) == [1, 2, 3, 10, 4]
    assert BossStart.skipped(sequence, present, [], 10) == [1, 2, 3]
    # (the boss has no objective in the sequence: up to the last boss before it)
    assert BossStart.skipped(sequence, present, [10, 20], nil) == [1, 2, 3, 10, 4, 20]
    assert BossStart.skipped(sequence, present, [10, 20], 99) == [1, 2, 3, 10, 4, 20]
    # (an earlier boss outside the sequence is counted too; an objective the event does not have is not)
    assert BossStart.skipped(sequence, present, [30, 40], 10) == [1, 2, 3, 30]
    assert BossStart.skipped([], present, [10], 20) == [10]
    assert BossStart.skipped(sequence, present, [], nil) == []
  end

  test "resets: an occupied instance isn't reset; an empty one is, and the next entry is a new instance",
       %{character: character, state: state} do
    {_, state} = log_in(state, character)
    {_packets, state} = Commands.run(["enter", "#{@efte}"], state)
    state = enter_world(state)
    key = state.session_data.zone_key

    assert [{:server_instance_reset_result, <<_, flags>>}] = Instances.reset(state, :all)
    # Success bit (bit 15) off: the instance is in use.
    assert Bitwise.band(flags, 0x80) == 0

    {_packets, state} = Commands.run(["leave"], state)
    state = enter_world(state)
    assert [{:server_instance_reset_result, <<_, flags>>}] = Instances.reset(state, :all)
    assert Bitwise.band(flags, 0x80) == 0x80
    wait_until(fn -> BezgelorWorld.ProcessLookup.whereis(BezgelorWorld.ZoneRegistry, key) == nil end)

    {_packets, state} = Commands.run(["enter", "#{@efte}"], state)
    state = enter_world(state)
    assert state.session_data.zone_key != key
  end

  test "/resetinstances and the GM reset send no reset result (only the dialog's reset does)",
       %{character: character, state: state} do
    {_, state} = log_in(state, character)
    {_packets, state} = Commands.run(["enter", "#{@efte}"], state)
    state = enter_world(state)
    key = state.session_data.zone_key

    {_packets, state} = Commands.run(["leave"], state)
    state = enter_world(state)

    # ClientResetInstances: the instance is reset, nothing is sent.
    assert {:ok, ^state} = BezgelorWorld.Handler.InstanceHandler.ResetAll.handle(<<>>, state)
    wait_until(fn -> BezgelorWorld.ProcessLookup.whereis(BezgelorWorld.ZoneRegistry, key) == nil end)

    # The GM command answers in chat only.
    assert {[{:server_chat, _}], _state} = Commands.run(["reset", "all"], state)
    assert {[{:server_chat, _}], _state} = Commands.run(["reset", "#{@efte}"], state)
  end

  test "a raid boss kill saves the players inside until the weekly reset; the saved instance comes back without it",
       %{character: character, state: state} do
    {_, state} = log_in(state, character)
    {_packets, state} = Commands.run(["enter", "#{@ga}", "veteran"], state)
    state = enter_world(state)
    {@ga, id} = key = state.session_data.zone_key

    # The research's boss spawns at veteran (Experiment X-89, 49198).
    [boss] =
      Instance.creatures_in_range(key, {-1147.05, -111.38, -520.53}, 30.0)
      |> Enum.filter(&(&1.entity.creature_id == 49_198))

    player = EntityId.player(character.id)
    {:ok, :killed, _} = Instance.damage_creature(key, boss.entity.guid, player, boss.entity.max_health + 1)

    wait_until(fn -> BezgelorDb.Instances.lockout(character.id, @ga, 1) != nil end)
    lockout = BezgelorDb.Instances.lockout(character.id, @ga, 1)
    assert lockout.instance_id == id
    assert length(lockout.encounters) == 1
    assert DateTime.compare(lockout.expires_at, DateTime.utc_now()) == :gt
    assert Date.day_of_week(lockout.expires_at) == 3

    # /raidinfo lists it.
    assert [{:server_raid_info_response, <<1::little-32, _::binary>>}] = Instances.raid_info(character.id)

    # Leave and let it unload; entering again recreates the same instance
    # without the boss.
    {_packets, state} = Commands.run(["leave"], state)
    state = enter_world(state)
    tick(Instances.Rules.empty_unload_ms() + 1_000)
    wait_until(fn -> BezgelorWorld.ProcessLookup.whereis(BezgelorWorld.ZoneRegistry, key) == nil end)

    {_packets, state} = Commands.run(["enter", "#{@ga}", "veteran"], state)
    state = enter_world(state)
    assert state.session_data.zone_key == key

    assert Instance.creatures_in_range(key, {-1147.05, -111.38, -520.53}, 30.0)
           |> Enum.filter(&(&1.entity.creature_id == 49_198)) == []
  end

  test "an instance costs well under a few MB; many come and go without leaks", %{character: character, state: state} do
    {_, state} = log_in(state, character)
    {_packets, state} = Commands.run(["enter", "#{@efte}"], state)
    state = enter_world(state)
    key = state.session_data.zone_key
    pid = BezgelorWorld.ProcessLookup.whereis(BezgelorWorld.ZoneRegistry, key)
    :erlang.garbage_collect(pid)
    {:memory, bytes} = Process.info(pid, :memory)
    IO.puts("\n[instance memory] Evil from the Ether instance (#{Instance.info(key).creature_count} creatures): #{div(bytes, 1024)} KiB")
    assert bytes < 16 * 1024 * 1024

    processes = length(Process.list())
    {_packets, state} = Commands.run(["leave"], state)
    _state = enter_world(state)

    # Ten more instances (GM joins through the Manager), then all unload.
    for _ <- 1..10 do
      {:ok, _} = Manager.call({:resolve, %{character_id: System.unique_integer([:positive]), group_id: nil, world_id: @efte,
                                          kind: :expedition, difficulty: 0, max_players: 5, lockout: :none}})
    end

    assert length(Instances.list()) == 11
    # Their reservations lapse (nobody loaded in), then the empty instances unload.
    tick(Instances.Rules.reservation_ms() + 1_000)
    assert length(Instances.list()) == 11
    tick(Instances.Rules.reservation_ms() + Instances.Rules.empty_unload_ms() + 2_000)
    assert Instances.list() == []
    wait_until(fn -> WorldSupervisor.whereis(@efte) == nil end, 5_000)
    wait_until(fn -> length(Process.list()) <= processes + 2 end, 5_000)
  end
end
