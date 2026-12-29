defmodule BezgelorWorld.Quest.RegulatorFreezeTest do
  @moduledoc """
  bez-9w4 (report 12): disabling a Power Regulator (creature 24999, a Simple
  prop with activate spell 1817) with "Powering Down" (5573) active froze
  the world for ~13 s - the zone GenServer's loop was blocked synchronously
  by the ClientActivateUnitCast (dev.log.1: a 13 s hole in all zone output
  right after the cast at 21:15:31.410).

  This measures the longest the zone goes without answering while it handles
  the activation (LoreHooks, PlayerQuests for the type-14 checklist 8229 / the
  type-5 data-0 companion 12870, ScriptHooks.unit_used, hide_spent_unit). The
  activation is handled when the regulator's activate cast executes, its
  Creature2 activateSpellCastTime (2 s) after the press, so the zone is probed
  with a blocking `:sys.get_state` every 20 ms from the press until the
  objective update arrives: the slowest probe is the longest stall, the
  handling of the activation included. Anything near a second is the stall;
  the generous 1 s bound keeps the test stable on a loaded box while still
  catching the reported freeze.

  A server builds its lookup tables when it starts (`BezgelorWorld.Warmup`), not on a player's press; a test
  run has no such start, so this one builds them first, or the first press would time that work.

  Objective 0 of 5573 (8524) is seeded complete: the checklist 8229 is
  sequential (flags 0x403) and waits for it, as the reporting player's
  log did (8229 at 1/3).
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.DayOne.Knowledge
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @character_id 5959
  # Celestion (world 870), the Megatech Shield Generator area: the three
  # Power Regulator spawns (creature_spawns.json, area 1217).
  @regulator_pos {-7836.315, -942.0623, -372.4393}

  @quest 5573
  @regulator 24_999

  setup_all do
    BezgelorWorld.Warmup.run()
    :ok
  end

  setup do
    world_id = 870
    instance_id = 700 + rem(System.unique_integer([:positive]), 90_000)
    {:ok, _} = InstanceSupervisor.start_instance(world_id, instance_id, %{id: world_id, name: "Test"})
    MemoryStore.reset(@character_id)

    on_exit(fn ->
      InstanceSupervisor.stop_instance(world_id, instance_id)
      MemoryStore.reset(@character_id)
    end)

    {:ok, zone: {world_id, instance_id}}
  end

  defp spawn_creature(zone, creature_id, position, overrides \\ %{}) do
    # (Units are told apart by creature and spawn position: each at its own spot.)
    {x, y, z} = position
    position = {x + rem(System.unique_integer([:positive, :monotonic]), 200) * 0.1, y, z}
    {:ok, guid} = Instance.spawn_creature(zone, 1, position)

    :ok =
      Instance.update_creature(zone, guid, fn c ->
        entity =
          %{c.entity | creature_id: creature_id, health: 100, position: position}
          |> Map.put(:properties, %{33 => 0.0, 101 => 0.0, 58 => 0.0, 164 => 0.0})

        c
        |> Map.put(:entity, entity)
        |> Map.put(:spawn_def, Map.merge(%{faction1: 219, faction2: 219, entity_type: 10}, overrides))
      end)

    guid
  end

  defp fake_connection do
    test = self()

    spawn_link(fn ->
      loop = fn loop ->
        receive do
          {:"$gen_cast", {:send_packet, opcode, data}} -> send(test, {:sent, opcode, data})
        end

        loop.(loop)
      end

      loop.(loop)
    end)
  end

  defp enter(zone, position) do
    player = %Entity{
      guid: EntityId.player(@character_id),
      type: :player,
      name: "Tester",
      level: 3,
      position: position,
      rotation: {0.0, 0.0, 0.0},
      health: 600,
      max_health: 600
    }

    character = %{id: @character_id, class: 1, race: 1, level: 3, total_xp: 0, faction_id: 167}
    :ok = Instance.enter(zone, player, character, fake_connection())
    EntityId.player(@character_id)
  end

  defp seed(quest_id, state, objectives),
    do:
      MemoryStore.save_quest(@character_id, %{
        id: quest_id,
        state: state,
        flags: 2,
        objectives: objectives,
        reset: nil
      })

  defp zone_pid({world_id, instance_id}) do
    GenServer.whereis(BezgelorWorld.Zone.Instance.via_tuple(world_id, instance_id))
  end

  # The next objective update, decoded: {quest_id, index, completed}.
  defp objective_update do
    assert_receive {:sent, :server_quest_objective_update, data}, 1_000
    {:ok, quest_id, r} = PacketReader.read_bits(PacketReader.new(data), 15)
    {:ok, index, r} = PacketReader.read_uint32(r)
    {:ok, completed, _} = PacketReader.read_uint32(r)
    {quest_id, index, completed}
  end

  # Use `unit` and probe the zone every 20 ms until the activation's objective update is
  # in the mailbox (left there for `objective_update/0`): the slowest probe, in us.
  defp activation_stall(zone, guid, unit) do
    :ok = Instance.activate_unit(zone, guid, unit, :cast)
    deadline = System.monotonic_time(:millisecond) + Knowledge.activate_cast_time(@regulator) + 3_000
    probe(zone_pid(zone), deadline, 0)
  end

  defp probe(pid, deadline, worst) do
    {us, _} = :timer.tc(fn -> :sys.get_state(pid) end)
    worst = max(worst, us)
    {:messages, messages} = Process.info(self(), :messages)

    cond do
      Enum.any?(messages, &match?({:sent, :server_quest_objective_update, _}, &1)) ->
        worst

      System.monotonic_time(:millisecond) > deadline ->
        flunk("no objective update for the regulator's activation")

      true ->
        Process.sleep(20)
        probe(pid, deadline, worst)
    end
  end

  # Enter and let the zone's intro-cinematic packets (Crimson Isle's
  # on_add_to_map plays for a player without quest 5593) drain, so the
  # measured activations below time only the activation handling.
  defp entered_and_settled(zone) do
    guid = enter(zone, @regulator_pos)
    _ = :sys.get_state(zone_pid(zone))
    drain()
    guid
  end

  defp drain(acc \\ []) do
    receive do
      {:sent, _opcode, _data} -> drain([true | acc])
    after
      200 -> Enum.reverse(acc)
    end
  end

  test "disabling a Power Regulator with Powering Down active doesn't block the zone loop", %{
    zone: zone
  } do
    # Accepted 5573: objective 0 (8524) done, the checklist 8229 (1/3 in the
    # report) and the hidden companion 12870 at 0.
    seed(@quest, 1, [1, 0, 0])

    guid = entered_and_settled(zone)
    # (The three regulators carry the checklist indices the zone gives them,
    # Quest.ChecklistIndex: 0, 1, 2. The checklist's progress on the wire is a
    # bitmask of the done units' indices; the client counts its bits.)
    regulator = spawn_creature(zone, @regulator, @regulator_pos, %{quest_checklist_idx: 0})

    # First disable: the type-14 checklist objective 8229 (TargetGroup 2541
    # holds 24999) goes to 1/3. Timed: the longest the zone was unanswering
    # from the press until the activation was handled.
    total = activation_stall(zone, guid, regulator)

    assert total < 1_000_000,
           "activating a Power Regulator blocked the zone for #{total} us (bez-9w4)"

    assert {@quest, 1, 0b1} = objective_update()
    drain()

    # Second disable on a fresh regulator (the player could disable more
    # than one; the freeze came after one of them): still quick.
    other = spawn_creature(zone, @regulator, @regulator_pos, %{quest_checklist_idx: 1})

    total2 = activation_stall(zone, guid, other)

    assert total2 < 1_000_000,
           "the second regulator blocked the zone for #{total2} us (bez-9w4)"

    assert {@quest, 1, 0b11} = objective_update()
    drain()

    assert %{quests: %{@quest => %{objectives: [1, 2, 0]}}} = MemoryStore.dump(@character_id)

    # Third disable: the checklist completes, the hidden companion 12870
    # completes with it (required objectives done) and the quest is Achieved.
    third = spawn_creature(zone, @regulator, @regulator_pos, %{quest_checklist_idx: 2})
    total3 = activation_stall(zone, guid, third)

    assert total3 < 1_000_000,
           "the third regulator blocked the zone for #{total3} us (bez-9w4)"

    assert {@quest, 1, 0b111} = objective_update()
    assert {@quest, 2, 1} = objective_update()
    assert_receive {:sent, :server_quest_state_change, _}, 1_000
    drain()

    assert %{quests: %{@quest => %{state: 2, objectives: [1, 3, 1]}}} =
             MemoryStore.dump(@character_id)

    # Report the timings in the test output for the record.
    IO.puts("bez-9w4 regulator activations (us): #{total}, #{total2}, #{total3}")
  end
end
