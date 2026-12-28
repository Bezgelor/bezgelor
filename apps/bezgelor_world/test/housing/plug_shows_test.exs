defmodule BezgelorWorld.Housing.PlugShowsTest do
  @moduledoc """
  The Firework Launcher (HousingPlugItem 159), the Large Training Grounds (272), the Dominion and Exile Holograms
  (314, 392), the Tiki Lounge (377), the Hobo Train (304), the Rocket Platform (548), the Ferris Wheel (312), the
  Containment Unit (525) and the Corrupted Laboratory (516), pure (#1020): the units their plugs stand and the client data their scripts name. The same plugs in a residence are in `PlugFlowTest`.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Housing, as: Data
  alias BezgelorData.Store
  alias BezgelorProtocol.CreatureMovement
  alias BezgelorWorld.Housing.Plugs

  alias BezgelorWorld.Progress.ScriptedAwards

  alias BezgelorWorld.Scripts.Housing.{
    ContainmentUnit,
    CorruptedLaboratory,
    FerrisWheel,
    FireworkLauncher,
    HoboTrain,
    Hologram,
    PlugBars,
    TikiLounge,
    TrainingGrounds
  }

  alias BezgelorWorld.Zone.{Lifts, Platforms}

  # Spell4EffectType Proxy and UnitPropertyModifier.
  @proxy 26
  @property 11

  defp description(creature_id) do
    {:ok, creature} = Store.get_creature_full(creature_id)
    creature.description
  end

  defp proxies(spell4_id),
    do: for(%{effectType: @proxy, dataBits00: id} <- Store.get_spell4_effects(spell4_id), do: id)

  describe "the Firework Launcher" do
    test "stands its lever and its five launchers at every facing" do
      assert Data.name(Data.plug(159)) == "Firework Launcher"

      for facing <- 0..3 do
        units = Plugs.prop_unit_spawns(7, 2, 159, facing, {1456.0, -714.75, 1488.0})

        assert [
                 %{
                   creature_id: 56_345,
                   entity_type: 10,
                   display_info: 21_780,
                   position: [x, y, z]
                 } = lever
               ] =
                 Enum.filter(units, &(&1.housing.kind == :firework_lever))

        assert lever.creature_id == FireworkLauncher.lever()
        # Before the lever's prop (its top is 2.5 m up at z -5.3 to -4.6), on its walkway's side.
        assert_in_delta x, 1461.1, 0.001
        assert_in_delta y, -712.75, 0.001
        assert z - 1488.0 > -4.6

        launchers = Enum.filter(units, &(&1.housing.kind == :firework_launcher))
        assert Enum.map(launchers, & &1.creature_id) == FireworkLauncher.launchers()
        assert launchers |> Enum.map(& &1.position) |> Enum.uniq() |> length() == 5
      end

      assert description(FireworkLauncher.lever()) =~ "Housing - 1x1 Fireworks - The Launcher"

      for id <- FireworkLauncher.launchers(),
          do: assert(description(id) =~ "Housing - 1x1 Fireworks - Launcher")
    end

    test "a show is the lever's 25 s: every launcher fires twice, in all four colours, and is out by the end" do
      {:ok, creature} = Store.get_creature_full(FireworkLauncher.lever())
      assert creature.spell4IdActivate00 == 62_912
      assert {:ok, %{cooldown: cooldown}} = Store.get(:spells, 62_912)
      assert cooldown == FireworkLauncher.show_ms()

      show = FireworkLauncher.show()

      assert show |> Enum.frequencies_by(&elem(&1, 1)) |> Enum.sort() ==
               for(id <- Enum.sort(FireworkLauncher.launchers()), do: {id, 2})

      assert show |> Enum.map(&elem(&1, 2)) |> Enum.uniq() |> Enum.sort() ==
               FireworkLauncher.fireworks()

      # (a firework's VisualEffects, 45464 to 45467, last 6667 ms)
      {last, _launcher, _spell} = List.last(show)
      assert last + 6_667 <= FireworkLauncher.show_ms()
    end
  end

  describe "the Large Training Grounds" do
    test "stand the computer, the SDC-AI and the workbench in the cell of facing 2 alone" do
      assert Data.name(Data.plug(272)) == "Large Training Grounds"
      assert for(facing <- [0, 1, 3], do: Plugs.prop_units(272, facing)) == [[], [], []]

      units = Plugs.prop_unit_spawns(7, 5, 272, 2, {1424.0, -714.75, 1408.0})
      at = Map.new(units, &{&1.creature_id, &1.position})
      assert map_size(at) == 3

      # The whole metres an archived fan database recorded them at on this plot, and the metre in front of the
      # computer's prop, which hides what is inside it.
      assert [cx, _, cz] = at[TrainingGrounds.computer()]
      assert trunc(cx) == 1424 and cz - 1382.0 > 2.0 and cz - 1382.0 < 3.0
      assert [ax, _, az] = at[39_274]
      assert {trunc(ax), trunc(az)} == {1432, 1385}
      assert [wx, wy, wz] = at[TrainingGrounds.workbench()]
      assert {trunc(wx), trunc(wz)} == {1431, 1420}
      # Over the table, 1.2 m high.
      assert wy > -714.75 + 1.2
    end

    test "the bars' buttons are the ones the script answers, and the two it leaves to the client" do
      set = fn id ->
        for index <- 0..11,
            {6, spell} <- [Store.action_bar_shortcut(id, index)],
            spell > 0,
            do: spell
      end

      assert set.(373) == [41_361, 41_362, 41_363, 41_364, 42_869]
      assert set.(419) == [45_110, 45_111, 45_112, 45_114, 45_115, 87_328]
      assert set.(1658) == [83_730, 83_738, 45_359]

      answered = Map.keys(TrainingGrounds.buttons())
      # The raid buffs and Cancel are effects of their own spells.
      assert Enum.sort(set.(373) ++ set.(419) ++ set.(1658)) -- Enum.sort(answered) == [
               45_359,
               83_730
             ]

      assert Enum.sort(TrainingGrounds.Buttons.__script__().ids) == Enum.sort(answered)

      {:ok, computer} = Store.get_creature_full(TrainingGrounds.computer())
      {:ok, workbench} = Store.get_creature_full(TrainingGrounds.workbench())
      assert [computer.spell4IdActivate00, workbench.spell4IdActivate00] == TrainingGrounds.bars()
    end

    test "the bars that go with their unit are the Training Grounds' and the Tiki Lounge's, each its unit's Activate spell" do
      units = PlugBars.units()
      assert Enum.sort(Map.keys(units)) == Enum.sort(TrainingGrounds.bars() ++ TikiLounge.bars())
      assert Enum.sort(PlugBars.__script__().ids) == Enum.sort(Map.keys(units))

      for {bar, creature_id} <- units do
        assert {:ok, %{spell4IdActivate00: ^bar}} = Store.get_creature_full(creature_id)
      end
    end

    test "each difficulty has its three holograms, all enemies of the players" do
      for {difficulty, rank} <- [easy: "D2", normal: "D3", hard: "D4", elite: "D5"] do
        foes = TrainingGrounds.foes(difficulty)
        assert length(foes) == 3

        for id <- foes do
          assert description(id) =~ "Housing - 1x2 Training Area - #{rank} "
          faction = BezgelorWorld.CreatureProperties.faction(id)

          for player <- [166, 167],
              do: assert(BezgelorWorld.Faction.disposition(faction, player) == :hostile)
        end
      end
    end

    test "each dummy is the Holo-Target of its button's tier" do
      for {button, tier} <- [
            {45_110, "Tier 2"},
            {45_111, "Tier 4"},
            {45_112, "Tier 7"},
            {45_114, "Tier 11"},
            {45_115, "Tier 12"},
            {87_328, "Tier 15"}
          ] do
        {id, pit} = TrainingGrounds.dummy(button)
        assert description(id) =~ "Target Dummy - #{tier}"
        assert pit == if(tier in ["Tier 2", "Tier 4"], do: :west, else: :east)
      end
    end

    test "the debuffs and the raid buffs are the rows of the client's own spells" do
      assert TrainingGrounds.debuffs() == proxies(83_721)

      for id <- TrainingGrounds.debuffs(),
          do: assert([%{effectType: @property} | _] = Store.get_spell4_effects(id))

      assert proxies(83_730) -- TrainingGrounds.raid_buffs() == []
    end
  end

  # The buttons of an ActionBarShortcutSet (their Spell4 ids).
  defp buttons(set),
    do:
      for(
        index <- 0..11,
        {6, spell} <- [Store.action_bar_shortcut(set, index)],
        spell > 0,
        do: spell
      )

  # The whole metres of a place, as the archived fan database gives them.
  defp metres({x, _y, z}), do: {floor(x), floor(z)}

  describe "the Dominion and the Exile Hologram" do
    test "stand a projector before the stand and a hologram on it, at every facing" do
      for {plug, name, projector, place} <- [
            {314, "Dominion Hologram", 40_227, {-6, 0}},
            {392, "Exile Hologram", 50_333, {-3, 0}}
          ] do
        assert Data.name(Data.plug(plug)) == name
        hologram = Map.fetch!(Hologram.holograms(), projector)

        for facing <- 0..3 do
          assert [
                   %{creature_id: ^projector, position: [px, py, _]},
                   %{creature_id: ^hologram, position: [x, y, z]} = shown
                 ] =
                   Plugs.prop_unit_spawns(7, 2, plug, facing, {0.0, 0.0, 0.0})

          assert metres({x, y, z}) == place

          # In front of the stand, on the side of the ramp, and lower than a person's height over it.
          assert px - x > 1.2 and px - x < 2.0
          assert_in_delta py, y, 0.5
          # One of the display group's people, not a fixed one.
          assert shown.display_info == 0
        end

        assert description(projector) =~ "Housing - 1x1 Hologram - Hologram Projector"
        assert description(hologram) =~ "Housing - 1x1 Hologram - Hologram"
      end
    end
  end

  describe "the Tiki Lounge" do
    test "stands the bell before the counter, the board before the sign and two of each drink" do
      assert Data.name(Data.plug(377)) == "Tiki Lounge"
      {bell, board} = TikiLounge.fixtures()

      for facing <- 0..3 do
        units = Plugs.prop_unit_spawns(7, 2, 377, facing, {0.0, 0.0, 0.0})
        at = fn id -> for %{creature_id: ^id, position: [x, y, z]} <- units, do: {x, y, z} end

        # Both on the ground, at most 1.5 m from the metre they were recorded in, and clear of whoever is there.
        for {id, {cx, cz}} <- [{bell, {1.5, 0.5}}, {board, {6.5, -4.5}}] do
          assert [{x, y, z}] = at.(id)
          assert y < 0 and abs(x - cx) < 0.5 and z - cz > 1.0 and z - cz < 1.5

          for event <- [:trivia, :dating],
              {_, {{gx, _, gz}, _}} <- TikiLounge.guests(event),
              do: assert(:math.sqrt((gx - x) ** 2 + (gz - z) ** 2) > 1.4)
        end

        # As wide as their own display, so that the board, whose use has no range, is in reach.
        for %{creature_id: id, display_info: display} <- units,
            id in [bell, board],
            do: assert(display == 21_526)

        for drink <- Map.keys(TikiLounge.drinks()), do: assert(length(at.(drink)) == 2)
      end

      for id <- [bell, board | Map.keys(TikiLounge.drinks())],
          do: assert(description(id) =~ "1x1 Tiki Lounge")
    end

    test "its two bars' buttons are all answered" do
      assert buttons(417) ++ buttons(418) == [
               44_782,
               44_783,
               44_784,
               45_358,
               44_852,
               44_853,
               45_360,
               45_356
             ]

      assert Enum.sort(buttons(417) ++ buttons(418)) ==
               TikiLounge.buttons() |> Map.keys() |> Enum.sort()

      for {spell, set} <- Enum.zip(TikiLounge.bars(), [417, 418]),
          do: assert(Enum.any?(Store.get_spell4_effects(spell), &(&1.dataBits00 == set)))
    end

    test "the guests of an evening stand where they were recorded, and all of them speak their lines" do
      recorded = %{
        trivia: %{
          46_029 => {1, 2},
          46_030 => {0, 7},
          46_031 => {-3, 5},
          46_034 => {-6, 3},
          46_037 => {4, 5}
        },
        dating: %{
          45_962 => {4, 4},
          45_963 => {-3, 5},
          45_965 => {0, 6},
          45_966 => {-6, 1},
          45_968 => {0, 4},
          45_969 => {-4, 0},
          45_970 => {2, 3},
          45_974 => {-3, 3}
        }
      }

      for {event, places} <- recorded do
        guests = TikiLounge.guests(event)
        assert Map.new(guests, fn {id, {place, _looks_at}} -> {id, metres(place)} end) == places
        for id <- Map.keys(guests), do: assert(description(id) =~ "Tiki Lounge")

        for {who, text, ms} <- TikiLounge.scene(event) do
          assert is_map_key(guests, who)
          assert is_binary(BezgelorData.Names.text(text)) and BezgelorData.Names.text(text) != ""
          assert ms >= 5_000
        end
      end

      # Thunkit asks three questions and names who was right after each: the Grumpel, the Krogg and the Ekose.
      assert for({46_029, text, _} <- TikiLounge.scene(:trivia), do: text) ==
               [423_536, 423_585, 423_537, 423_582, 423_538, 423_584]

      # The answer before each of the three is that guest's.
      right =
        TikiLounge.scene(:trivia)
        |> Enum.chunk_every(2, 1, :discard)
        |> Enum.filter(&match?([_, {46_029, t, _}] when t in [423_585, 423_582, 423_584], &1))

      assert for([{who, _, _}, _] <- right, do: who) == [46_037, 46_030, 46_034]
    end

    test "every bartender has greetings of their own" do
      greetings = TikiLounge.greetings()

      assert greetings |> Map.keys() |> Enum.sort() ==
               for({:bartender, id} <- Map.values(TikiLounge.buttons()), do: id) |> Enum.sort()

      for {_id, texts} <- greetings,
          text <- texts,
          do: assert(is_binary(BezgelorData.Names.text(text)))

      assert Enum.all?(greetings[45_765], &(BezgelorData.Names.text(&1) =~ ~r/Mojo|drink/))
    end
  end

  describe "the Rocket Platform" do
    # The centre and the ground of the plug's cell in its own world (World 3440's chunk bounds and plugAverageHeight).
    @cell {-21_264.0, -1024.0, -21_248.0}

    test "stands its elevator at the foot of the client's path for it, which carries it up to the deck" do
      assert Data.name(Data.plug(548)) == "Rocket Platform"
      {ax, ay, az} = anchor = {1424.0, -714.0, 1408.0}

      assert [
               %{creature_id: 72_936, entity_type: 11, keep_height: true, position: [x, y, z]} =
                 unit
             ] = Plugs.prop_unit_spawns(7, 1, 548, 2, anchor)

      assert description(72_936) =~ "Rocket Platform Elevator"

      {:ok, %{world_id: 3440, nodes: nodes}} = Store.get_spline(unit.lift["spline"])
      {cx, cy, cz} = @cell
      in_cell = fn node -> {node.position0 - cx, node.position1 - cy, node.position2 - cz} end
      {fx, fy, fz} = in_cell.(Enum.at(nodes, 1))
      for {a, b} <- [{x - ax, fx}, {y - ay, fy}, {z - az, fz}], do: assert_in_delta(a, b, 0.02)

      {:ok, lift} = Lifts.build(0x4000_0001, unit.lift, {x, y, z})
      assert lift.bottom == {x, y, z}
      {tx, ty, tz} = lift.top
      assert {tx, tz} == {x, z}
      assert_in_delta ty - ay, 24.5, 0.05
      assert_in_delta lift.up.cycle_ms, 8177, 1

      # The client gets the places on the plot with their times, not the id of a path in another world.
      assert [%{type: :set_state}, %{type: :set_move}, %{type: :set_position_keys, keys: keys}] =
               CreatureMovement.key_commands(lift.up, 0, lift.up.cycle_ms, 250, 1_000)

      assert {1_000, {^x, ^y, ^z}} = hd(keys)
      assert {9_177, {_, last, _}} = List.last(keys)
      assert_in_delta last, ty, 0.01
      heights = for {_, {_, h, _}} <- keys, do: h
      assert heights == Enum.sort(heights)
    end
  end

  describe "the Ferris Wheel" do
    @cars 12
    test "stands the wheel that turns on the cell's and twelve cars at the foot of the client's path" do
      assert Data.name(Data.plug(312)) == "Ferris Wheel"
      units = Plugs.prop_unit_spawns(7, 1, 312, 2, {0.0, 0.0, 0.0})

      assert [%{creature_id: 62_394, entity_type: 10, active_prop_id: 2_368_695}] =
               Enum.filter(units, &(&1.housing.kind == :ferris_wheel))

      cars = Enum.filter(units, &(&1.housing.kind == :ferris_wheel_car))
      assert length(cars) == @cars

      assert for(%{platform_path: %{phase: phase}} <- cars, do: round(phase * @cars)) ==
               Enum.to_list(0..(@cars - 1))

      for %{creature_id: id} <- units, do: assert(description(id) =~ "1x2 Ferris Wheel")

      # The centre and the ground of the plug's cell in its own world (World 1918).
      {:ok, %{world_id: 1918, nodes: nodes}} = Store.get_spline(12_934)
      foot = Enum.at(nodes, 1)

      for %{entity_type: 11, position: [x, y, z]} <- cars do
        assert_in_delta x, foot.position0 + 22_800, 0.02
        assert_in_delta y, foot.position1 + 1024.125, 0.02
        assert_in_delta z, foot.position2 + 29_952, 0.02
      end
    end

    test "carries each car once round in 40 s, a twelfth apart, at the mounts of the still wheel when the script turns it" do
      now = -123_456_789

      [%{platform_path: path, position: [x, y, z]} | _] =
        for(
          %{platform_path: _} = car <- Plugs.prop_unit_spawns(7, 1, 312, 2, {0.0, 0.0, 0.0}),
          do: car
        )

      cars =
        for k <- 0..(@cars - 1) do
          creature = %{spawn_position: {x, y, z}, entity: %{rotation: {0.0, 0.0, 0.0}}}
          {:ok, platform} = Platforms.on_loop(%{path | phase: k / @cars}, creature, now)
          assert_in_delta platform.spline.cycle_ms, 40_000, 1
          platform
        end

      # The hub: 31.2 m up, the rim's mounts 23 m from it.
      hub = {y + 22.99, z}

      angle = fn {_, cy, cz} ->
        {hy, hz} = hub
        :math.atan2(cz - hz, hy - cy) * 180 / :math.pi()
      end

      meet = now + FerrisWheel.until_mounts_meet(now)
      assert (meet - now) in 1..3_334

      angles = for car <- cars, do: angle.(Platforms.position(car, meet))
      for a <- angles, do: assert_in_delta(a / 30, round(a / 30), 0.02)

      assert angles |> Enum.map(&Integer.mod(round(&1 / 30), 12)) |> Enum.sort() ==
               Enum.to_list(0..11)

      # The model's turn takes the foot of the wheel towards +z; so do the cars, 9 degrees a second.
      [first | _] = cars
      start = first.started
      assert_in_delta angle.(Platforms.position(first, start)), 0.0, 0.5
      assert_in_delta angle.(Platforms.position(first, start + 5_000)), 45.0, 0.5
      assert_in_delta angle.(Platforms.position(first, start + 45_000)), 45.0, 0.5
    end
  end

  describe "the Containment Unit" do
    test "stands its unit, the spirits' swirl and a captured spirit in each of its four containers, at every facing" do
      assert Data.name(Data.plug(525)) == "Containment Unit"
      captured = for %{captured: id} <- ContainmentUnit.spirits(), do: id

      # The middles of the four containers (prp_container_specimen_001), at the height of their inner floors.
      containers = %{
        66_145 => {-5.6, 3.3},
        66_146 => {6.4, -5.8},
        66_147 => {6.0, 6.8},
        66_148 => {-3.8, -4.0}
      }

      for facing <- 0..3 do
        units = Plugs.prop_unit_spawns(7, 2, 525, facing, {0.0, 0.0, 0.0})
        assert Enum.map(units, & &1.creature_id) == [66_057, 66_058 | captured]

        for unit <- units,
            do: assert(description(unit.creature_id) =~ "Housing - 1x1 Containment")

        for %{creature_id: id, position: [x, y, z], rotation: {yaw, _, _}} <- units,
            {cx, cz} <- [containers[id]] do
          assert {x, z} == {cx, cz}
          assert y > 1.4 and y < 2.3
          # It looks at the middle of the plot: a yaw of 0 looks along -z.
          assert_in_delta -:math.sin(yaw), -x / :math.sqrt(x * x + z * z), 0.001
          assert_in_delta -:math.cos(yaw), -z / :math.sqrt(x * x + z * z), 0.001
        end
      end
    end

    test "each spirit's units, spell and achievement are of one kind, and the four are Geist Muster" do
      names = ["Shadeling", "Will o' Whim", "Spooker", "Ghastly Skeleton"]

      for {spirit, name} <- Enum.zip(ContainmentUnit.spirits(), names) do
        for id <- [spirit.loose, spirit.captured],
            do: assert(String.downcase(description(id)) =~ String.downcase(name))

        # The captured one shows by its achievement (a prerequisite of type 7), which its touch completes.
        {:ok, creature} = Store.get_creature_full(spirit.captured)
        {:ok, shown} = Store.get(:prerequisites, creature.prerequisiteIdVisibility)
        assert {shown.prerequisiteTypeId0, shown.objectId0} == {7, spirit.achievement}
        assert ScriptedAwards.for_touch(spirit.captured) == [spirit.achievement]
      end
    end
  end

  describe "the Corrupted Laboratory" do
    setup do
      units = Plugs.prop_unit_spawns(7, 1, 516, 2, {0.0, 0.0, 0.0})

      %{
        units: units,
        at: fn id -> for(%{creature_id: ^id, position: [x, y, z]} <- units, do: {x, y, z}) end
      }
    end

    test "stands its quest's units before the props they were recorded in, at every facing", %{
      units: units,
      at: at
    } do
      assert Data.name(Data.plug(516)) == "Corrupted Laboratory"

      assert for(
               facing <- 0..3,
               do: length(Plugs.prop_unit_spawns(7, 1, 516, facing, {0.0, 0.0, 0.0}))
             ) == [30, 30, 30, 30]

      for unit <- units, do: assert(description(unit.creature_id) =~ "1x2 Corrupted Laboratory")

      # Recorded at (-4, 0), (-6, 10) (-6, 12) (-6, 15) and (-6, -14) (-6, -11) (-6, -9), to the metre: each stands
      # within 3 m of it, on the open side (east) of its prop.
      recorded = %{
        63_077 => [{-4, 0}],
        63_385 => [{-6, 10}, {-6, 12}, {-6, 15}],
        63_384 => [{-6, -14}, {-6, -11}, {-6, -9}]
      }

      for {id, places} <- recorded, {{x, y, z}, {rx, rz}} <- Enum.zip(at.(id), places) do
        assert x - rx > 1 and x - rx < 3 and abs(z - rz - 0.5) < 1.0 and y < 0
      end

      # The tubes are a checklist: a bit each.
      for id <- [63_384, 63_385],
          do:
            assert(for(%{creature_id: ^id} = u <- units, do: u.quest_checklist_idx) == [0, 1, 2])
    end

    test "the controls are upper right, lower left, lower right, upper left in the order they are pressed",
         %{at: at} do
      # (-9, -23), (-5, -3), (-3, -23) and (-8, 0) were recorded.
      places =
        for id <- CorruptedLaboratory.controls(),
            [{x, y, z}] = at.(id),
            do: {if(y > 20, do: :upper, else: :lower), if(z < -10, do: :right, else: :left), x}

      assert [{:upper, :right, _}, {:lower, :left, _}, {:lower, :right, _}, {:upper, :left, _}] =
               places

      for {id, n} <- Enum.with_index(CorruptedLaboratory.controls(), 1),
          do: assert(description(id) =~ "Reset Button #{n}")

      [first, second, third, fourth] = CorruptedLaboratory.controls()

      press =
        &Enum.reduce(&1, 0, fn control, done -> CorruptedLaboratory.press(done, control) end)

      assert press.([first, second, third, fourth]) == :complete
      assert press.([second]) == 0
      assert press.([first, second, fourth]) == 0
      assert press.([first, second, first]) == 1
      assert press.([first, second, first, second, third, fourth]) == :complete
    end

    test "a filled tube shows its own gel, by an achievement of its own", %{at: at} do
      for {id, achievement} <- CorruptedLaboratory.gels() do
        {:ok, creature} = Store.get_creature_full(id)
        {:ok, shown} = Store.get(:prerequisites, creature.prerequisiteIdVisibility)
        assert {shown.prerequisiteTypeId0, shown.objectId0} == {7, achievement}
        assert ScriptedAwards.for_touch(id) == [achievement]

        # Technoform in the Tech Tubes, Bioform in the Bio Tubes.
        [{_, _, z}] = at.(id)
        tube = if description(id) =~ ~r/- [123]$/, do: 63_385, else: 63_384
        assert Enum.any?(at.(tube), fn {_, _, tube_z} -> tube_z == z end)
      end
    end

    test "its platforms start on the ground or the heap and end beside the right tower's top", %{
      units: units
    } do
      platforms = Enum.filter(units, &(&1.housing.kind == :lift))
      assert length(platforms) == 4

      for %{lift: record, position: [x, y, z]} <- platforms do
        assert {:ok, lift} = Lifts.build(1, record, {x, y, z})
        assert lift.bottom == {x, y, z}
        {tx, ty, tz} = lift.top
        assert {tx, tz} == {x, z}
        # The tower's rim is 28.4 to 29.6 m up; the platform is 0.2 m thick above its place.
        assert_in_delta ty, 29.0, 0.05
      end
    end

    test "the Grav Lift sets down on the left tower, beside its control", %{at: at} do
      [{x, y, z}] = at.(63_783)
      assert at.(63_784) == [{x, y, z}]
      {{dx, dy, dz}, _flight} = CorruptedLaboratory.landing()
      [{cx, cy, cz}] = at.(63_443)
      # Its floor is 30.8 m up there.
      assert abs(x + dx - cx) < 3 and abs(z + dz - cz) < 5 and abs(y + dy - cy) < 0.5
    end
  end

  describe "the Hobo Train" do
    test "stands its hobos where they were recorded, in the cell of facing 2 alone" do
      assert Data.name(Data.plug(304)) == "Hobo Train"
      assert for(facing <- [0, 1, 3], do: Plugs.prop_units(304, facing)) == [[], [], []]
      units = Plugs.prop_unit_spawns(7, 1, 304, 2, {0.0, 0.0, 0.0})
      at = Map.new(units, fn %{creature_id: id, position: [x, y, z]} -> {id, {x, y, z}} end)

      # Hubcap Willie and the Dusty Belongings.
      recorded = %{48_764 => {-1, 8}, 48_854 => {0, 17}}

      assert Map.new(recorded, fn {id, _} -> {id, metres(at[id])} end) == recorded
      for id <- Map.keys(at), do: assert(description(id) =~ "1x2 Hobo Train")

      # Itchy and Musty were both recorded in the metre from (1, -9): each is within a quarter of a metre of it, and
      # far enough from the other to be seen as two.
      for id <- [48_767, 48_769], {x, _, z} = at[id] do
        assert x > 0.75 and x < 2.25 and z > -9.25 and z < -7.75
      end

      apart = fn a, b ->
        {{ax, _, az}, {bx, _, bz}} = {at[a], at[b]}
        :math.sqrt((ax - bx) ** 2 + (az - bz) ** 2)
      end

      assert apart.(48_767, 48_769) > 1.6

      # Traintrack Tezza and Rambler Rusty, two big ones recorded in neighbouring metres, (-1, 2) and (-1, 3): each
      # is within 1.3 m of its own.
      for {id, {cx, cz}} <- [{48_770, {-0.5, 2.5}}, {48_781, {-0.5, 3.5}}], {x, _, z} = at[id] do
        assert abs(x - cx) < 1.3 and abs(z - cz) < 1.3
      end

      assert apart.(48_770, 48_781) > 3.0

      # The walkers stay on their plot (32 m by 64 m) and out of the train, 10 m to each side.
      for {id, points} <- HoboTrain.walks(), {x, _, z} = at[id], {dx, _, dz} <- points do
        assert abs(x + dx) < 16 and abs(z + dz) < 32
        assert abs(x + dx) > 10 or z + dz < -20
      end
    end

    test "every line is one of the client's, said by a hobo of the train" do
      units =
        for %{creature_id: id} <- Plugs.prop_unit_spawns(7, 1, 304, 2, {0.0, 0.0, 0.0}), do: id

      for {id, texts} <- HoboTrain.lines() do
        assert id in units
        for text <- texts, do: assert(is_binary(BezgelorData.Names.text(text)))
      end
    end
  end
end
