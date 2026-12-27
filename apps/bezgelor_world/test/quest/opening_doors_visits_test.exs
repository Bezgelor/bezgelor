defmodule BezgelorWorld.Quest.OpeningDoorsVisitsTest do
  @moduledoc """
  Coming and going in Exo-Lab Prime (world 2173, "Opening Doors", 8870) through the real handlers, the test process
  being the player's connection: the ways of the reports in which the portal of Illium threw a player out again (#3608).
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.TestHelpers

  alias BezgelorCore.EntityId
  alias BezgelorProtocol.Connection
  alias BezgelorProtocol.Handler.{CharacterSelectHandler, WorldEntryHandler}
  alias BezgelorWorld.{Instances, Matching}
  alias BezgelorWorld.Instances.Manager
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  # A small open world without spawns stands for Illium.
  @open 625
  @lab 2173
  @dungeon 3404
  @portal 50_402
  @quest 8870
  # What the entrance's marker, the pod the client's map draws, and the step ahead of it are.
  @pod 38_712
  @chamber_pad 38_984
  @core_control {0.0, -152.1, -240.0}

  setup do
    stop_all_instances()
    {account, character} = traveller()

    on_exit(fn ->
      for {world, id} <- [{@open, 1}] ++ Enum.map(Instances.list(), & &1.key) do
        Instances.force_reset({world, id})
        InstanceSupervisor.stop_instance(world, id)
      end
    end)

    state = %Connection{
      connection_type: :world,
      state: :authenticated,
      buffer: <<>>,
      session_data: %{account_id: account.id}
    }

    # The step of the reports: 15939, "Discover the secrets of Exo-Lab Prime", is open.
    MemoryStore.save_quest(character.id, %{
      id: @quest,
      state: 1,
      flags: 2,
      objectives: [1, 1, 0],
      reset: nil
    })

    on_exit(fn -> MemoryStore.reset(character.id) end)
    {:ok, character: character, state: log_in(state, character)}
  end

  # Right on main too: the queue was the reporter's guess, and this keeps it from becoming true.
  test "after a dungeon of the queue took the player out, the portal leads to a new run that keeps them",
       %{character: character, state: state} do
    state = through_portal(state)
    lab = state.session_data.zone_key
    pid = zone_pid(lab)
    visitor = state.session_data.entity_guid
    assert runs(lab)[visitor] != nil

    # The queue: its own fresh instance, entered by the group finder's hook, and out of it when the match is over.
    {:ok, dungeon} = Manager.call({:resolve, match_request(character)})
    {:ok, _, state} = Matching.Hooks.teleport_in(state, dungeon.key)
    state = enter_world(state)
    assert state.session_data.zone_key == dungeon.key
    # (every change of world gives the character their other unit id)
    refute Map.has_key?(runs(lab), visitor)
    {:ok, _, state} = Matching.Hooks.exit_instance(state, dungeon.key, :match_over)
    state = enter_world(state)
    assert state.session_data.zone_key == {@open, 1}

    state = through_portal(state)
    assert state.session_data.zone_key == lab
    assert zone_pid(lab) == pid
    assert %{status: :active} = run(lab, character)
    walk(state, [@core_control])
    refute_receive {:run, _, _, _}, 2_500
    assert Instance.player_count(lab) == 1
    Connection.leave_world(state)
  end

  test "looking round the entrance does not throw the player out: only the pod does", %{
    state: state
  } do
    state = through_portal(state)
    {px, _, pz} = place(@pod)
    floor = -149.63

    # Ten metres ahead, back to a step before the pod, and ahead again.
    walk(state, for(z <- 0..14, do: {px, floor, pz + z}))
    walk(state, for(z <- 14..7//-1, do: {px, floor, pz + z}))
    walk(state, for(z <- 7..20, do: {px, floor, pz + z}))
    refute_receive {:run, _, _, _}, 1_500

    walk(state, for(z <- 20..0//-1, do: {px, floor, pz + z}))
    assert_receive {:run, _, _, fun}, 2_000
    {:ok, _, state} = fun.(state)
    assert enter_world(state).session_data.zone_key == {@open, 1}
  end

  # Reports 3246 and 3249: off the chamber's platform or bridge there was only the water below, and the lab's entrance.
  test "a fall from the chamber's platform ends on the chamber's pad", %{state: state} do
    state = through_portal(state)
    landing = place(@chamber_pad)

    # The platform, the bridge and the hall round the pad are not the pit.
    walk(state, [
      {0.0, -766.9, 246.0},
      {20.0, -768.2, 246.0},
      {0.0, -765.4, 180.0},
      {0.0, -752.1, 20.0}
    ])

    refute_receive {:teleport_to, _}, 800

    # (a client reports its place a few times a second: ten metres and more between two)
    walk(state, for(drop <- [0, 9, 21, 36], do: {55.0, -767.0 - drop, 244.0}))
    assert_receive {:teleport_to, %{world_id: @lab, position: {_, y, _}}}, 2_000
    assert_in_delta y, elem(landing, 1), 0.01
  end

  defp traveller do
    account_with_character(%{
      level: 23,
      race: 1,
      faction_id: 166,
      world_id: @open,
      world_zone_id: 0,
      location_x: 10.0,
      location_y: 20.0,
      location_z: 30.0
    })
  end

  defp match_request(character) do
    %{
      character_id: character.id,
      group_id: nil,
      world_id: @dungeon,
      kind: Instances.Rules.kind(@dungeon),
      difficulty: 0,
      prime_level: 0,
      rally: false,
      max_players: 5,
      owner: nil,
      lockout: :none,
      bypass_limit: true,
      fresh: true,
      saved: nil
    }
  end

  defp log_in(state, character) do
    {:reply_multi_world_encrypted, _, state} =
      CharacterSelectHandler.handle(<<character.id::little-64>>, state)

    enter_world(state)
  end

  defp through_portal(state) do
    {_, state} = Instances.teleport_in(state, @lab, %{entry_portal: @portal})
    enter_world(state)
  end

  defp enter_world(state) do
    {:reply_multi_world_encrypted, packets, state} = WorldEntryHandler.handle(<<>>, state)
    assert {:server_player_entered_world, _} = List.last(packets)
    _ = Manager.call(:list)
    state
  end

  defp walk(state, points) do
    key = state.session_data.zone_key
    guid = state.session_data.entity_guid
    for p <- points, do: Instance.player_moved(key, guid, p, nil)
    _ = Instance.info(key)
  end

  defp run(zone, character), do: runs(zone)[EntityId.player(character.id)]

  defp runs(zone) do
    %{instances: instances} = :sys.get_state(zone_pid(zone)).scripts

    Enum.find_value(instances, fn
      {{:map, BezgelorWorld.Scripts.OpeningDoors, _}, %{state: runs}} -> runs
      _ -> nil
    end)
  end

  defp zone_pid(key), do: BezgelorWorld.ProcessLookup.whereis(BezgelorWorld.ZoneRegistry, key)

  defp place(id) do
    {:ok, l} = BezgelorData.Store.get_world_location(id)
    {l.position0 / 1, l.position1 / 1, l.position2 / 1}
  end
end
