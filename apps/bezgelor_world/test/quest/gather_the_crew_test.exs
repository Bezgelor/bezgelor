defmodule BezgelorWorld.Quest.GatherTheCrewTest do
  @moduledoc """
  "Gather the Crew" (6968, Celestion, GitHub #1881): objective 12683 "Set travel coordinates on
  the Cargo Lifter to 7319" (ActivateTargetGroupChecklist, count 3, `data` TargetGroup 4061 =
  Cargo Lifter 32907) is sequential behind 12884 (collect three AI Controllers). The lifter's
  activate spell 38191 (Spell4Base 22781, castMethod 5) opens ClientSideInteraction 424, a code
  entry (interactionType 6, threshold 7319); its Activate effect (Spell4Effects 81657) makes the
  use count. Three lifters stand at the Explorers Union, QuestChecklistIdx 0, 1 and 2.
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorWorld.CreatureManager
  alias BezgelorWorld.Quest.{Info, MemoryStore}
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @quest 6968
  @lifter 32_907
  @character_id 4_881
  # The captured lifters (creature_spawns.json, spawns 3021-3023).
  @lifters [
    {{2618.146, -930.7034, -2471.798}, 0},
    {{2608.409, -930.568, -2467.092}, 1},
    {{2622.795, -931.3156, -2475.371}, 2}
  ]

  setup do
    world_id = 951_000 + System.unique_integer([:positive])
    {:ok, _} = InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "Test"})
    MemoryStore.reset(@character_id)

    on_exit(fn ->
      InstanceSupervisor.stop_instance(world_id, 1)
      MemoryStore.reset(@character_id)
    end)

    {:ok, zone: {world_id, 1}, w: world_id}
  end

  defp spawn_lifter(w, position, idx) do
    {:ok, guid} = CreatureManager.spawn_creature(1, position, w)

    :ok =
      Instance.update_creature({w, 1}, guid, fn c ->
        entity =
          %{c.entity | creature_id: @lifter, health: 100}
          |> Map.put(:properties, %{33 => 0.0, 101 => 0.0, 58 => 0.0, 164 => 0.0})

        c
        |> Map.put(:entity, entity)
        |> Map.put(:spawn_def, %{
          faction1: 171,
          faction2: 171,
          entity_type: 0,
          quest_checklist_idx: idx
        })
        |> Map.put(:spawn_position, position)
      end)

    guid
  end

  defp connection do
    test = self()

    spawn_link(fn ->
      loop = fn loop ->
        receive do
          {:"$gen_cast", {:send_packet, opcode, data}} -> send(test, {:sent, opcode, data})
          other -> send(test, {:conn, other})
        end

        loop.(loop)
      end

      loop.(loop)
    end)
  end

  defp enter(zone, conn, position) do
    player = %Entity{
      guid: EntityId.player(@character_id),
      type: :player,
      name: "Tester",
      level: 10,
      position: position,
      rotation: {0.0, 0.0, 0.0},
      health: 600,
      max_health: 600
    }

    character = %{id: @character_id, class: 7, race: 1, level: 10, total_xp: 0, faction_id: 167}
    :ok = Instance.enter(zone, player, character, conn)
    EntityId.player(@character_id)
  end

  defp quest, do: MemoryStore.dump(@character_id).quests[@quest]

  defp eventually(fun, timeout \\ 3_000) do
    deadline = System.monotonic_time(:millisecond) + timeout
    wait(fun, deadline)
  end

  defp wait(fun, deadline) do
    cond do
      fun.() -> true
      System.monotonic_time(:millisecond) > deadline -> false
      true -> Process.sleep(25) && wait(fun, deadline)
    end
  end

  # ClientActivateUnitCast on the lifter, then the client's window: the code is entered
  # (ClientSpellClientSideInteraction 3, started, then 1, succeeded).
  defp enter_code(zone, guid, unit, client_cast_id) do
    Instance.activate_unit(zone, guid, unit, :cast, client_cast_id)

    cast_id =
      receive do
        {:sent, :server_spell_start, <<cast_id::little-32, _::binary>>} ->
          cast_id
      after
        3_000 ->
          flunk(
            "the lifter's activation (client cast #{client_cast_id}) opened no cast; sent: #{inspect(sent())}"
          )
      end

    Instance.client_side_interaction(zone, guid, cast_id, 3)
    Instance.client_side_interaction(zone, guid, cast_id, 1)
  end

  defp sent do
    receive do
      {:sent, opcode, _data} -> [opcode | sent()]
    after
      0 -> []
    end
  end

  test "the objectives are as the client data has them" do
    {:ok, info} = Info.get(@quest)
    assert Enum.map(info.objectives, & &1.id) == [12_884, 12_683, 12_685, 12_684]
    coordinates = Enum.at(info.objectives, 1)
    assert %{type: 14, data: 4061, count: 3} = coordinates
    assert Info.sequential?(coordinates)
  end

  test "entering the coordinates at each of the three lifters completes the step", %{
    zone: zone,
    w: w
  } do
    {:ok, info} = Info.get(@quest)
    [collect, _coordinates, recruit, _talk] = info.objectives

    MemoryStore.save_quest(@character_id, %{
      id: @quest,
      state: 1,
      flags: 2,
      objectives: [Info.max_progress(collect), 0, Info.max_progress(recruit), 0],
      reset: nil
    })

    [{first_pos, _} | _] = @lifters
    lifters = for {pos, idx} <- @lifters, do: spawn_lifter(w, pos, idx)
    guid = enter(zone, connection(), first_pos)
    progress = fn -> Enum.at(quest().objectives, 1) end

    lifters
    |> Enum.with_index(1)
    |> Enum.each(fn {lifter, n} ->
      {pos, _} = Enum.at(@lifters, n - 1)
      Instance.player_moved(zone, guid, pos, nil)
      enter_code(zone, guid, lifter, 100 + n)

      assert eventually(fn -> progress.() == n end),
             "lifter #{n}: objective 12683 at #{inspect(progress.())}"
    end)
  end
end
