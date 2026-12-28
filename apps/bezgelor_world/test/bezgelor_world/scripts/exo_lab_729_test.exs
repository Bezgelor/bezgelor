defmodule BezgelorWorld.Scripts.ExoLab729Test do
  @moduledoc """
  The Northern Wilds' Exo-Lab 729 for a Scientist: the three Tower Control Panels of the Ancient
  Tower could not be scanned and achievement 3362 "Tower Control Panels" never progressed; the lab's
  entrance (11276) and its Scientist door (18671) were not spawned, so the client kept them shut;
  the puzzle's three panels were not in the world and 1249 "Scientific Theory" was never awarded
  (`Scripts.AncientTowerConsoles`, `Scripts.ExoLab729Entrance`, `Scripts.ExoLab729Puzzle`).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Path.{LoreScans, MemoryStore}
  alias BezgelorWorld.Progress.{Achievements, Engine, PlayerCache}

  alias BezgelorWorld.Scripts.{
    AncientTowerConsoles,
    ExoLab729Entrance,
    ExoLab729Puzzle,
    PanelPuzzle
  }

  @wilds 426
  @tower_key 3362
  @solved 1249
  @now ~U[2026-12-04 12:00:00Z]

  @console_at {4140.678, -722.507, -5740.598}
  @beside_console {4137.0, -722.5, -5740.0}
  @entrance_at {4111.919, -687.304, -5899.046}
  @before_entrance {4112.0, -687.3, -5925.0}
  @at_entrance {4112.0, -687.3, -5905.0}
  @center_at {4094.32, -688.117, -5926.1}
  @right_at {4090.98, -687.999, -5930.89}
  @left_at {4093.14, -687.999, -5919.98}
  @inner_at {4093.658, -684.2278, -5960.689}
  @door_at {4099.609, -687.304, -5957.87}

  describe "the data" do
    test "the consoles are lore targets with their hints" do
      for id <- AncientTowerConsoles.consoles(),
          do: assert(%{creature_info: 506} = LoreScans.target(@wilds, id))

      for id <- AncientTowerConsoles.hints() do
        assert {:ok, text} = BezgelorData.get_text(id)
        assert text =~ "console"
      end

      assert {:ok, %{achievementTypeId: 12, worldZoneId: 35}} =
               BezgelorData.Store.get_achievement(@solved)
    end

    test "the three panels stand on the lab's crystal consoles, and the scripts are bound" do
      {:ok, defs, _designed} = BezgelorWorld.Zone.Creatures.world_spawn_defs(@wilds)

      props =
        for id <- ExoLab729Puzzle.panels(),
            d <- defs,
            d.creature_id == id,
            do: {id, d[:active_prop_id]}

      assert props == [{18_662, 929_294}, {18_669, 929_295}, {18_670, 929_296}]
      assert {ExoLab729Puzzle, nil} in BezgelorWorld.Script.Registry.lookup(:map, @wilds)
      assert {ExoLab729Entrance, nil} in BezgelorWorld.Script.Registry.lookup(:creature, 11_276)

      for id <- AncientTowerConsoles.consoles(),
          do:
            assert(
              {AncientTowerConsoles, nil} in BezgelorWorld.Script.Registry.lookup(:creature, id)
            )
    end

    test "from the first state, middle, right, left and middle light the three panels" do
      lit = Enum.reduce([1, 2, 0, 1], ExoLab729Puzzle.start(), &PanelPuzzle.switch(&2, &1))
      assert PanelPuzzle.solved?(lit)
    end

    test "each console ticks one row of Tower Control Panels; the third completes it" do
      engine =
        Engine.new(
          1,
          "Tester",
          %{level: 12, race: 1, class: 1, faction_id: 167, active_path: 2, world_id: @wilds},
          %{achievements: [], titles: [], active_title: 0, reputations: %{}}
        )

      {s, _} = Engine.handle(engine, {:scripted_bit, @tower_key, 0}, @now)
      {s, _} = Engine.handle(s, {:scripted_bit, @tower_key, 2}, @now)
      {s, _} = Engine.handle(s, {:scripted_bit, @tower_key, 0}, @now)
      refute Achievements.completed?(s.achievements, @tower_key)

      {s, effects} = Engine.handle(s, {:scripted_bit, @tower_key, 1}, @now)
      assert Achievements.completed?(s.achievements, @tower_key)
      assert Enum.any?(effects, &match?({:save_achievements, _}, &1))
    end
  end

  describe "in the Northern Wilds" do
    setup do
      zone =
        start_zone(
          world_id: @wilds,
          instance_id: 909_000 + System.unique_integer([:positive]),
          scripts: [
            {:map, :all, ExoLab729Puzzle, nil},
            {:creature, [11_276], ExoLab729Entrance, nil},
            {:creature, AncientTowerConsoles.consoles(), AncientTowerConsoles, nil}
          ]
        )

      {:ok, zone: zone}
    end

    defp player(zone, at, path, achievements \\ []) do
      id = 9_306_000 + System.unique_integer([:positive])
      MemoryStore.reset(id)
      on_exit(fn -> MemoryStore.reset(id) end)
      {:ok, _} = Registry.register(BezgelorWorld.Progress.Registry, id, nil)

      PlayerCache.put(id, %{
        achievements: MapSet.new(achievements),
        titles: MapSet.new(),
        tradeskills: %{}
      })

      on_exit(fn -> PlayerCache.delete(id) end)

      guid =
        enter(zone, connection(),
          id: id,
          position: at,
          health: 10_000,
          character: [level: 12, active_path: path, world_zone_id: 728]
        )

      _ = collect_packets(300)
      guid
    end

    defp unit(zone, creature_id, at) do
      assert [%{entity: %{guid: guid}} | _] = creatures_of(zone, creature_id, at, 1.0)
      guid
    end

    defp open?(zone, door), do: Instance.get_creature(zone, door)[:door_open] == true

    defp puzzle_actions(zone), do: for({"ExoLab729Puzzle", a} <- actions(zone), do: a)

    test "a Scientist scans a console: a row of Tower Control Panels and the scanbot's hint", %{
      zone: zone
    } do
      guid = player(zone, @beside_console, 2)
      console = unit(zone, 11_181, @console_at)

      Instance.path_mission(zone, guid, {:request_scanbot, 1})
      _ = await_packet(:server_path_scientist_scanbot_state, 30_000)
      Instance.set_target(zone, guid, console)
      hold_scan(zone, guid)

      assert_receive {:progress, {:scripted_bit, @tower_key, 0}}, 60_000
      {:ok, hint} = BezgelorData.get_text(460_149)

      assert %{channel: 20, from: "Scientist Scanbot", text: ^hint} =
               chat(await_packet(:server_chat, 5_000))
    end

    test "the entrance opens for a player who did the scans, and shuts again", %{zone: zone} do
      door = unit(zone, 11_276, @entrance_at)
      refute open?(zone, door)

      guid = player(zone, @before_entrance, 2, [@tower_key])
      refute open?(zone, door)

      Instance.player_moved(zone, guid, @at_entrance, nil)
      assert eventually(fn -> open?(zone, door) end, 3_000)

      trigger(zone, "ExoLab729Entrance", :on_timer, [:close, 1])
      assert eventually(fn -> not open?(zone, door) end, 3_000)
    end

    test "the entrance stays shut for a player who did not", %{zone: zone} do
      door = unit(zone, 11_276, @entrance_at)
      guid = player(zone, @before_entrance, 2)
      Instance.player_moved(zone, guid, @at_entrance, nil)
      Process.sleep(1_500)
      refute open?(zone, door)
    end

    test "a Scientist entering the lab sees the middle panel lit and solves the puzzle", %{
      zone: zone
    } do
      guid = player(zone, @center_at, 2)
      Instance.zone_entered(zone, guid, ExoLab729Puzzle.lab_zone())
      assert eventually(fn -> {:apply_aura, guid, 27_234} in puzzle_actions(zone) end, 3_000)

      for {id, at} <- [
            {18_669, @center_at},
            {18_670, @right_at},
            {18_662, @left_at},
            {18_669, @center_at}
          ] do
        Instance.player_moved(zone, guid, at, nil)
        n = length(puzzle_actions(zone))
        Instance.activate_unit(zone, guid, unit(zone, id, at))
        assert eventually(fn -> length(puzzle_actions(zone)) > n end, 5_000)
      end

      assert_receive {:progress, {:scripted_grant, @solved}}, 3_000
    end

    test "another path sees nothing lit, and the inner panel opens the door", %{zone: zone} do
      guid = player(zone, @inner_at, 0)
      Instance.zone_entered(zone, guid, ExoLab729Puzzle.lab_zone())
      door = unit(zone, 18_671, @door_at)
      refute open?(zone, door)

      Instance.activate_unit(zone, guid, unit(zone, 18_678, @inner_at))
      assert eventually(fn -> open?(zone, door) end, 5_000)
      refute Enum.any?(puzzle_actions(zone), &match?({:apply_aura, _, _}, &1))
    end
  end

  defp chat(payload) do
    {:ok, channel, r} = PacketReader.read_bits(PacketReader.new(payload), 14)
    {:ok, _chat_id, r} = PacketReader.read_bits(r, 64)
    {:ok, _flags, r} = PacketReader.read_bits(r, 3)
    {:ok, _from_realm_id, r} = PacketReader.read_bits(r, 14)
    {:ok, _from_id, r} = PacketReader.read_bits(r, 64)
    {:ok, from, r} = PacketReader.read_wide_string(r)
    {:ok, _from_realm, r} = PacketReader.read_wide_string(r)
    {:ok, _presence, r} = PacketReader.read_bits(r, 3)
    {:ok, text, _r} = PacketReader.read_wide_string(r)
    %{channel: channel, from: from, text: text}
  end
end
