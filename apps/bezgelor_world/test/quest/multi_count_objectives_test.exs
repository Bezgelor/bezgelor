defmodule BezgelorWorld.Quest.MultiCountObjectivesTest do
  @moduledoc """
  Objectives that count units and stopped one short in the day-one runs (bez-3pc), with the
  real data of the quests they stopped in:

    * an activate spell's own cooldown: "Hack $m(creature=33126)" (Invasive Intelligence 6987)
      stopped at 3/4 with six consoles, because every second press came inside the 2 s
      cooldown of their activate spell 53454 and was refused (CastResult 0x0F), and the
      harness took that console for used. The server is right to refuse; the harness now
      waits the cooldown out and reads its own activation's outcome
      (`DayOne.Bot.activation_of/4`);
    * a used unit's next life: the designed Skeech Burrows of "Collapse
      $m(creature=26640)" (Skeech Incursion 5960) were exactly the objective's count (now one more), so a
      press that failed left it short for good. The server counts a unit again once its
      respawn period has run since the use; the harness now does too
      (`DayOne.Knowledge.unit_reuse_window/2`).

  The third cause, the Bonerazer Ambushers of Flush the Ambush (6625) standing in one pack, is gone: they come out of
  their bushes (`BezgelorWorld.Scripts.SuspiciousBushes`).
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.{ServerSpellInterrupted1, ServerSpellStart}
  alias BezgelorWorld.CreatureManager
  alias BezgelorWorld.DayOne.{Bot, Knowledge}
  alias BezgelorWorld.DesignedSpawns
  alias BezgelorWorld.Quest.{Info, MemoryStore}
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @character_id 4345
  @cooldown_refused 0x0F

  setup do
    world_id = 952_000 + System.unique_integer([:positive])
    {:ok, _} = InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "Test"})
    MemoryStore.reset(@character_id)

    on_exit(fn ->
      InstanceSupervisor.stop_instance(world_id, 1)
      MemoryStore.reset(@character_id)
    end)

    {:ok, zone: {world_id, 1}, w: world_id}
  end

  describe "an activate spell's cooldown (Invasive Intelligence 6987)" do
    test "the consoles' activate spell has a 2 s cooldown of its own" do
      assert Knowledge.activate_spell(33_126) == 53_454
      assert Knowledge.activate_cooldown(33_126) == 2_000
      # Six consoles in the world data, for an objective of four.
      assert length(consoles()) == 6
      assert objective(6987, 13_469).count == 4
    end

    test "a press inside the cooldown is refused and counts nothing; waited out, four consoles complete the objective",
         %{zone: zone, w: w} do
      save(6987, [0, 0, 0, 0])

      consoles =
        for {position, idx} <- Enum.with_index(consoles()),
            do:
              {spawn_unit(w, 33_126, position, %{entity_type: 10, quest_checklist_idx: idx}),
               position}

      [{_, first_pos} | _] = consoles
      guid = enter(zone, first_pos)
      progress = fn -> hd(quest(6987).objectives) end
      [c1, c2, c3, c4 | _] = consoles

      # The harness's old pace: the next console 1.2 s after the last.
      assert press(zone, guid, c1, 41) == :done
      assert eventually(fn -> progress.() == 1 end)
      assert press(zone, guid, c2, 42) == {:refused, @cooldown_refused}
      assert progress.() == 1

      # Waiting the activate spell's cooldown before each press, as a client does.
      for {console, cast_id} <- [{c2, 43}, {c3, 44}, {c4, 45}] do
        Process.sleep(Knowledge.activate_cooldown(33_126) + 100)
        assert press(zone, guid, console, cast_id) == :done
      end

      assert eventually(fn -> progress.() == 4 end)
    end

    test "only the player's own cast decides the outcome" do
      guid = EntityId.player(@character_id)
      other = 9_999

      packets = [
        # A creature's spell starting nearby is not the activation.
        {:server_spell_start, start(70, 53_454, other)},
        {:server_spell_start, start(71, 53_454, guid)},
        {:server_spell_interrupted1, interrupted(70, other)}
      ]

      assert Bot.activation_of(packets, guid, 5, 53_454) == nil

      assert Bot.activation_of(
               packets ++ [{:server_spell_interrupted1, interrupted(71, guid)}],
               guid,
               5,
               53_454
             ) ==
               :interrupted
    end
  end

  describe "a used unit's next life (Skeech Incursion 5960)" do
    test "the designed burrows cover the count, and the harness's reuse window is the server's period" do
      burrows = for s <- DesignedSpawns.for_world(1387), s.creature_id == 26_640, do: s
      assert length(burrows) >= objective(5960, 9032).count

      # The server keeps a used unit's record for its spawn's respawn period; the harness
      # waits the same before it uses the unit again.
      for b <- burrows, do: assert(b.respawn_time_ms == Knowledge.unit_reuse_window(1387, 26_640))
      assert Knowledge.unit_reuse_window(1387, 26_640) == 60_000
    end

    test "a burrow counts once per life, and again once its respawn period has run", %{
      zone: zone,
      w: w
    } do
      save(5960, [0, 0])
      [b | _] = for s <- DesignedSpawns.for_world(1387), s.creature_id == 26_640, do: s
      pos = List.to_tuple(b.position)

      burrow =
        {spawn_unit(w, 26_640, pos, %{respawn_time_ms: 5_000, quest_checklist_idx: 0}), pos}

      guid = enter(zone, pos)
      progress = fn -> Enum.at(quest(5960).objectives, 1) end

      assert press(zone, guid, burrow, 51) == :done
      assert eventually(fn -> progress.() == 1 end)
      first_use = System.monotonic_time(:millisecond)

      # Inside the period (a 5 s one here; the burrows' own is 60 s) the burrow counts nothing.
      assert press(zone, guid, burrow, 52) == :done
      assert progress.() == 1

      Process.sleep(max(5_200 - (System.monotonic_time(:millisecond) - first_use), 0))
      assert press(zone, guid, burrow, 53) == :done
      assert eventually(fn -> progress.() == 2 end)
    end
  end

  # -- helpers ------------------------------------------------------------------------------

  # The ICI Aegis Interfaces' places in the world data.
  defp consoles do
    51
    |> Knowledge.spawns_of([33_126])
    |> Enum.map(fn {_cid, sp} -> sp.position end)
    |> Enum.uniq()
  end

  defp objective(quest_id, objective_id) do
    {:ok, info} = Info.get(quest_id)
    Enum.find(info.objectives, &(&1.id == objective_id))
  end

  defp save(quest_id, objectives),
    do:
      MemoryStore.save_quest(@character_id, %{
        id: quest_id,
        state: 1,
        flags: 2,
        objectives: objectives,
        reset: nil
      })

  defp quest(quest_id), do: MemoryStore.dump(@character_id).quests[quest_id]

  defp spawn_unit(w, creature_id, position, overrides) do
    {:ok, guid} = CreatureManager.spawn_creature(1, position, w)

    :ok =
      Instance.update_creature({w, 1}, guid, fn c ->
        entity =
          %{c.entity | creature_id: creature_id, health: 100}
          |> Map.put(:properties, %{33 => 0.0, 101 => 0.0, 58 => 0.0, 164 => 0.0})

        spawn_def =
          Map.merge(
            %{faction1: 219, faction2: 219, entity_type: 0, respawn_time_ms: 60_000},
            overrides
          )

        c
        |> Map.put(:entity, entity)
        |> Map.put(:spawn_def, spawn_def)
        |> Map.put(:spawn_position, position)
      end)

    guid
  end

  # A "connection": the packets the zone sends reach the test.
  defp enter(zone, position) do
    test = self()

    conn =
      spawn_link(fn ->
        loop = fn loop ->
          receive do
            {:"$gen_cast", {:send_packet, opcode, data}} -> send(test, {:sent, opcode, data})
            _ -> :ok
          end

          loop.(loop)
        end

        loop.(loop)
      end)

    player = %Entity{
      guid: EntityId.player(@character_id),
      type: :player,
      name: "Tester",
      level: 12,
      position: position,
      rotation: {0.0, 0.0, 0.0},
      health: 3000,
      max_health: 3000
    }

    character = %{id: @character_id, class: 1, race: 1, level: 12, total_xp: 0, faction_id: 167}
    :ok = Instance.enter(zone, player, character, conn)
    EntityId.player(@character_id)
  end

  # Step beside the unit and press it (ClientActivateUnitCast with `cast_id`), then read the
  # outcome from the packets the zone sent, as the harness does.
  defp press(zone, guid, {unit, {x, y, z}}, cast_id) do
    Instance.player_moved(zone, guid, {x + 1.0, y, z}, nil)
    _ = Instance.info(zone)
    _ = drain()
    creature_id = Instance.get_creature(zone, unit).entity.creature_id
    Instance.activate_unit(zone, guid, unit, :cast, cast_id)

    deadline =
      System.monotonic_time(:millisecond) + Knowledge.activate_cast_time(creature_id) + 1_200

    outcome(guid, cast_id, Knowledge.activate_spell(creature_id), deadline, [])
  end

  defp outcome(guid, cast_id, spell4_id, deadline, packets) do
    packets = packets ++ drain()

    case Bot.activation_of(packets, guid, cast_id, spell4_id) do
      nil ->
        if System.monotonic_time(:millisecond) > deadline do
          :none
        else
          Process.sleep(50)
          outcome(guid, cast_id, spell4_id, deadline, packets)
        end

      result ->
        result
    end
  end

  defp drain(acc \\ []) do
    receive do
      {:sent, op, data} -> drain([{op, data} | acc])
    after
      0 -> Enum.reverse(acc)
    end
  end

  defp start(server_id, spell4_id, caster) do
    {:ok, w} =
      ServerSpellStart.write(
        %ServerSpellStart{
          server_unique_id: server_id,
          spell4_id: spell4_id,
          root_spell4_id: spell4_id,
          caster_id: caster
        },
        PacketWriter.new()
      )

    PacketWriter.to_binary(w)
  end

  defp interrupted(server_id, caster) do
    {:ok, w} =
      ServerSpellInterrupted1.write(
        %ServerSpellInterrupted1{
          server_unique_id: server_id,
          cast_result: 1,
          caster_unit_id: caster
        },
        PacketWriter.new()
      )

    PacketWriter.to_binary(w)
  end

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
end
