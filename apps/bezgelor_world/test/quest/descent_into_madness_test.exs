defmodule BezgelorWorld.Quest.DescentIntoMadnessTest do
  @moduledoc """
  "Descent Into Madness" (9017) and "Mad Heart" (9476) in the Genesis Chamber of the Nursery: the scene on arriving, the
  fight with Elyona the Mad against the recordings' times, her heart and the portal she leaves
  (`BezgelorWorld.Scripts.ElyonaTheMad`, `BezgelorWorld.Scripts.GenesisChamber`).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Store
  alias BezgelorWorld.Cinematic
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Scripts.{ElyonaTheMad, GenesisChamber}

  @elyona 52_295
  @portal 59_947
  @centre {2539.015, -1194.991, -8822.056}
  @near {2539.015, -1194.991, -8812.056}
  # (inside the middle circle of Afflicted Soil, 4 m round her)
  @feet {2539.015, -1194.991, -8820.056}
  # WorldLocation2 41266, where the pad from the Transfusion Chamber arrives.
  @arrival {2539.044, -1177.847, -8573.819}
  @chamber 2867
  @sturdy 100_000_000

  defmodule Spawner do
    @moduledoc false
    use BezgelorWorld.Script

    @impl true
    def on_signal(:elyona, at, _ctx),
      do: [{:spawn, 52_295, at, tag: :elyona, level: 50, faction: 978}]

    def on_signal(_name, _data, _ctx), do: :ok
  end

  defp spec, do: ElyonaTheMad.encounter()

  defp placed,
    do: Enum.find(BezgelorWorld.DesignedSpawns.for_world(1061), &(&1.creature_id == @elyona))

  defp chamber(opts \\ []) do
    zone =
      start_zone(
        scripts: [
          {:map, :all, Spawner, nil},
          {:map, :all, GenesisChamber, nil},
          {:creature, [@elyona], ElyonaTheMad, Keyword.get(opts, :spec, spec())}
        ]
      )

    player = join(zone, Keyword.get(opts, :player, []))
    Instance.scripts(zone, {:signal_maps, :elyona, @centre})

    boss =
      eventually(
        fn -> with [c | _] <- creatures_of(zone, @elyona, @centre, 5.0), do: c.entity.guid end,
        5_000
      )

    # (she comes back, as the placed one does; a script's spawn would not)
    :ok = Instance.update_creature(zone, boss, &put_in(&1.spawn_def.respawn_time_ms, 120_000))
    {zone, player, boss}
  end

  defp zone_pid({world, instance}), do: GenServer.whereis(Instance.via_tuple(world, instance))
  defp unit(zone, guid), do: :sys.get_state(zone_pid(zone)).zone_creatures.creatures[guid]
  defp difficulty(zone, guid), do: unit(zone, guid).script_flags.difficulty
  defp back(zone, guid), do: send(zone_pid(zone), {:respawn_creature, guid})

  defp join(zone, opts) do
    guid =
      enter(zone, connection(), Keyword.merge([position: @near, character: [level: 50]], opts))

    :ok = Instance.update_entity(zone, guid, &%{&1 | health: @sturdy, max_health: @sturdy})
    guid
  end

  describe "the encounter" do
    test "is bound to her, with the spells Gurka's has and her own times" do
      assert [{ElyonaTheMad, spec}] = Registry.lookup(:creature, @elyona)
      assert Enum.map(spec.abilities, & &1.spell4_id) == [44_315, 44_303, 44_305, 44_304]
      assert spec.auto_attack == [63_505] and spec.interrupt_armor == -1
      assert Enum.map(spec.phases, & &1.health_below) == [100.0, 66.0, 30.0]
      assert %{creature: 56_572, level: 50, linger_ms: 1_700} = List.last(spec.abilities).hazard
      assert Enum.at(spec.abilities, 1).field
    end

    test "is left out, and the other scripts are not, when the data it reads is missing" do
      # (the start-up loads the instances in the background)
      BezgelorWorld.StartUp.await_tables(:infinity)
      assert BezgelorData.Instances.get("ruins-of-kel-voreth")
      key = {BezgelorData.Instances, :data}
      data = :persistent_term.get(key)

      on_exit(fn ->
        :persistent_term.put(key, data)
        Registry.rebuild()
      end)

      :persistent_term.put(key, %{data | by_slug: Map.delete(data.by_slug, "ruins-of-kel-voreth")})

      Registry.rebuild()
      assert Registry.lookup(:creature, @elyona) == []
      assert Enum.any?(Registry.all(), &(&1.module == GenesisChamber))
    end

    test "the cast bars and the circles are the client's own times" do
      for {id, ms} <- [{44_315, 4_000}, {44_303, 1_500}, {44_305, 2_000}, {44_304, 1_500}] do
        assert {:ok, %{cast_time: ^ms}} = Store.get(:spells, id)
      end

      # the recording: five circles, a second apart
      assert List.last(spec().abilities).burst == %{count: 5, every_ms: 1_000}
    end

    test "a round of each phase lasts what the recording shows" do
      assert ElyonaTheMad.rotation(1).every_ms in 17_500..20_000
      assert ElyonaTheMad.rotation(2).every_ms in 21_000..22_000
      assert ElyonaTheMad.rotation(3).every_ms in 28_700..30_900
    end
  end

  describe "the fight" do
    test "below 30 % she casts Blinding Dark, Afflicted Soil and Deadly Defilement, one after the other, with their lines" do
      {zone, player, boss} = chamber()
      {:ok, :damaged, _} = damage(zone, boss, player, 1)
      assert_action(zone, {:set_interrupt_armor, :self, -1})
      {:ok, :damaged, _} = damage(zone, boss, player, trunc(max_health(zone, boss) * 0.72))

      assert eventually(fn -> length(hazard_casts(zone)) >= 5 end, 20_000),
             "her casts: #{inspect(casts_in_order(zone))}, the circles': #{inspect(hazard_casts(zone))}"

      assert Enum.uniq(hazard_casts(zone)) == [44_304]
      assert Enum.take(casts_in_order(zone), 3) == [44_315, 44_303, 44_305]
      assert_action(zone, {:say, :self, {:text_id, 441_389}})
      assert_action(zone, {:say, :self, {:text_id, 441_393}})
      assert health(zone, player) < @sturdy
      assert script_errors(zone) == []

      # the normal rows for Blinding Dark only
      flags = for {_, {:set_flags, :self, %{difficulty: d}}} <- actions(zone), do: d
      assert Enum.take(flags, -2) == [0, 1]
      assert difficulty(zone, boss) == 1

      # past phase 2 in one hit: it does not come afterwards
      {:ok, :damaged, _} = damage(zone, boss, player, 1)
      assert phase(zone) == 3
    end

    test "a new phase in the middle of Deadly Defilement keeps that cast's circles" do
      {zone, player, boss} = chamber()
      {:ok, :damaged, _} = damage(zone, boss, player, 1)
      assert eventually(fn -> casts_in_order(zone) == [44_305] end, 15_000)
      {:ok, :damaged, _} = damage(zone, boss, player, trunc(max_health(zone, boss) * 0.4))
      assert phase(zone) == 2
      assert eventually(fn -> hazard_casts(zone) != [] end, 3_500)
      assert Enum.count(casts_in_order(zone), &(&1 == 44_305)) == 1
    end

    test "above 66 % only Deadly Defilement comes" do
      {zone, player, boss} = chamber()
      {:ok, :damaged, _} = damage(zone, boss, player, 1)
      assert eventually(fn -> casts_in_order(zone) == [44_305] end, 15_000)
    end
  end

  describe "what hurts" do
    # The combat log: bolts of 4.9k to 8.5k after armour. The normal row gives 1.2 x 2,972 before it, the veteran row 3.0 x.
    test "her bolts are the veteran row's, also at a player on the platform's rim" do
      {zone, player, boss} =
        chamber(
          spec: %{spec() | abilities: []},
          player: [position: {2539.0, -1194.9, -8787.0}, luck: false]
        )

      {:ok, :damaged, _} = damage(zone, boss, player, 1)
      assert eventually(fn -> health(zone, player) < @sturdy end, 6_000)
      assert @sturdy - health(zone, player) > 5_000
      {x, _, z} = creature(zone, boss).entity.position
      assert abs(x - 2539.0) < 1.0 and abs(z + 8822.0) < 1.0
    end

    test "a circle hits with the normal row, 4 x her power" do
      {zone, player, boss} = chamber(spec: %{spec() | auto_attack: false}, player: [luck: false])
      {:ok, :damaged, _} = damage(zone, boss, player, 1)
      assert eventually(fn -> health(zone, player) < @sturdy end, 16_000)
      assert (@sturdy - health(zone, player)) in 7_000..14_000
    end
  end

  describe "what heals her" do
    test "Afflicted Soil gives her the health its ticks take from a player" do
      {zone, player, boss} =
        chamber(spec: %{spec() | auto_attack: false}, player: [position: @feet, luck: false])

      {:ok, :damaged, _} = damage(zone, boss, player, trunc(max_health(zone, boss) * 0.4))
      hurt = creature(zone, boss).entity.health

      assert eventually(fn -> creature(zone, boss).entity.health > hurt end, 10_000),
             "her casts: #{inspect(casts_in_order(zone))}"

      assert hd(casts_in_order(zone)) == 44_303
      # (her health is read first: a tick between the two readings takes more from the player)
      healed = creature(zone, boss).entity.health - hurt
      assert healed in 1..(@sturdy - health(zone, player))
      assert script_errors(zone) == []
    end

    test "her own circles spare her and hit the player at her feet" do
      {zone, player, boss} =
        chamber(spec: %{spec() | auto_attack: false}, player: [position: @feet, luck: false])

      {:ok, :damaged, _} = damage(zone, boss, player, 1)
      assert eventually(fn -> length(hazard_casts(zone)) >= 5 end, 20_000)
      assert eventually(fn -> health(zone, player) < @sturdy end, 5_000)
      assert creature(zone, boss).entity.health == max_health(zone, boss) - 1
    end
  end

  describe "a wipe" do
    test "resets her: full health, no spell due, and the next pull starts at phase 1" do
      {zone, player, boss} = chamber()
      {:ok, :damaged, _} = damage(zone, boss, player, trunc(max_health(zone, boss) * 0.75))
      assert eventually(fn -> phase(zone) == 3 end, 2_000)
      Instance.remove_entity(zone, player)
      assert eventually(fn -> phase(zone) == nil end, 10_000)
      assert script(zone, "Elyona the Mad").timers == []

      assert eventually(
               fn -> creature(zone, boss).entity.health == max_health(zone, boss) end,
               10_000
             )

      other = join(zone, id: 7_702)
      {:ok, :damaged, _} = damage(zone, boss, other, 1)
      assert eventually(fn -> phase(zone) == 1 end, 2_000)
      assert script_errors(zone) == []
    end
  end

  describe "the way she faces" do
    test "is the way in, as in her scene" do
      assert %{rotation: [yaw, _, _]} = placed()
      # (half a turn either way is the same)
      way_in = BezgelorCore.Telegraph.angle_to(@centre, @arrival)
      assert_in_delta :math.cos(yaw - way_in), 1.0, 0.001
    end
  end

  describe "her death" do
    test "counts for everybody who fought her" do
      ids = [77_901, 77_902]

      for id <- ids do
        MemoryStore.reset(id)
        MemoryStore.save_quest(id, %{id: 9017, state: 1, flags: 0, objectives: [0], reset: nil})
      end

      on_exit(fn -> Enum.each(ids, &MemoryStore.reset/1) end)
      {zone, first, boss} = chamber(player: [id: hd(ids)])
      second = join(zone, id: List.last(ids))
      {:ok, :damaged, _} = damage(zone, boss, second, 10)
      damage(zone, boss, first, max_health(zone, boss) + 1)

      for id <- ids do
        assert eventually(
                 fn ->
                   match?(
                     %{state: 2, objectives: [1]},
                     get_in(MemoryStore.dump(id), [:quests, 9017])
                   )
                 end,
                 3_000
               )
      end
    end

    test "gives the heart that starts Mad Heart" do
      assert {9476, 42_284} in Store.quest_starter_drops(@elyona)
      assert Store.quest_starter_drops(42_806) == []
    end

    test "opens the portal where she stood; it takes anyone to the Nursery's door" do
      {zone, player, boss} = chamber()
      damage(zone, boss, player, max_health(zone, boss) + 1)
      assert creatures_of(zone, @portal, @centre, 5.0) == []
      assert eventually(fn -> creatures_of(zone, @portal, @centre, 2.0) != [] end, 5_000)
      assert %{to: to} = BezgelorWorld.ObjectiveTeleports.exit_unit(@portal, nil)
      assert to != nil

      # back again: the portal goes
      back(zone, boss)
      assert eventually(fn -> creatures_of(zone, @portal, @centre, 5.0) == [] end, 3_000)
    end

    test "in the bar of Blinding Dark leaves nothing behind for her next life, whose fight may start at once" do
      {zone, player, boss} = chamber()
      {:ok, :damaged, _} = damage(zone, boss, player, trunc(max_health(zone, boss) * 0.75))
      assert eventually(fn -> 44_315 in casts_in_order(zone) end, 6_000)
      assert difficulty(zone, boss) == 0
      damage(zone, boss, player, max_health(zone, boss) + 1)
      assert eventually(fn -> difficulty(zone, boss) == 1 end, 1_000)

      back(zone, boss)
      {:ok, :damaged, _} = damage(zone, boss, player, 1)
      assert eventually(fn -> phase(zone) == 1 end, 2_000)
    end

    test "she is back after two minutes" do
      assert %{respawn_time_ms: 120_000} = placed()
    end
  end

  describe "arriving" do
    setup do
      {zone, player, boss} = chamber(player: [position: @arrival])
      %{zone: zone, player: player, boss: boss}
    end

    test "plays the scene, once, without the real Elyona in it", %{
      zone: zone,
      player: player,
      boss: boss
    } do
      for zone_id <- [@chamber, 2860, @chamber], do: Instance.zone_entered(zone, player, zone_id)
      assert await_packet(:server_cinematic_complete, 5_000)
      assert scenes(zone) == 1
      assert_action(zone, {:fade, ^player})
      assert eventually(fn -> MapSet.member?(hidden(zone, player), boss) end, 1_000)

      # she dies while the scene plays: the player still sees her when she is back
      damage(zone, boss, player, max_health(zone, boss) + 1)

      Instance.scripts(
        zone,
        {:trigger, chamber_id(zone), :on_cinematic_end, [player, Cinematic.ElyonaTheMadIntro]}
      )

      assert eventually(fn -> not MapSet.member?(hidden(zone, player), boss) end, 2_000)
    end

    test "who leaves the map in the black before the scene gets the end of it, and the scene the next time",
         %{zone: zone, player: player} do
      Instance.zone_entered(zone, player, @chamber)
      assert_action(zone, {:fade, ^player})
      Instance.remove_entity(zone, player)
      assert_action(zone, {:fade_end, ^player})
      assert %{coming: coming, seen: seen} = script_state(zone, "GenesisChamber")
      assert coming == %{} and not MapSet.member?(seen, player)
      Process.sleep(1_500)
      assert scenes(zone) == 0
    end

    test "who leaves before the black, or once the scene plays, gets no end of a black",
         %{zone: zone, player: player} do
      Instance.zone_entered(zone, player, @chamber)
      Instance.remove_entity(zone, player)

      other = join(zone, id: 77_904, position: @arrival)
      Instance.zone_entered(zone, other, @chamber)
      assert eventually(fn -> scenes(zone) == 1 end, 5_000)
      Instance.remove_entity(zone, other)
      Process.sleep(300)
      assert for({_, {:fade, who}} <- actions(zone), do: who) == [other]
      refute Enum.any?(actions(zone), &match?({_, {:fade_end, _}}, &1))
    end

    test "who dies in the black gets the end of it and no scene", %{zone: zone, player: player} do
      Instance.zone_entered(zone, player, @chamber)
      assert_action(zone, {:fade, ^player})
      :ok = Instance.update_entity(zone, player, &%{&1 | health: 0})
      assert_action(zone, {:fade_end, ^player})
      assert scenes(zone) == 0
    end

    test "plays no scene for who logs in beside her, where a fight may be on", %{zone: zone} do
      near = join(zone, id: 77_905)
      Instance.zone_entered(zone, near, @chamber)
      assert %{^near => :arrived} = script_state(zone, "GenesisChamber").coming

      assert eventually(fn -> script_state(zone, "GenesisChamber").coming == %{} end, 4_000)
      refute Enum.any?(actions(zone), &match?({_, {:fade, _}}, &1))
      assert scenes(zone) == 0
    end

    test "who goes back through the pad before the black gets no scene there",
         %{zone: zone, player: player} do
      for zone_id <- [@chamber, 2860], do: Instance.zone_entered(zone, player, zone_id)
      assert %{^player => :arrived} = script_state(zone, "GenesisChamber").coming

      assert eventually(fn -> script_state(zone, "GenesisChamber").coming == %{} end, 4_000)
      refute Enum.any?(actions(zone), &match?({_, {:fade, _}}, &1))
      refute MapSet.member?(script_state(zone, "GenesisChamber").seen, player)
    end

    test "a scene whose end the client never reports gives back her and the picture",
         %{zone: zone, player: player, boss: boss} do
      Instance.zone_entered(zone, player, @chamber)
      assert eventually(fn -> MapSet.member?(hidden(zone, player), boss) end, 5_000)

      Instance.scripts(
        zone,
        {:trigger, chamber_id(zone), :on_timer, [{:scene, player}, player]}
      )

      assert eventually(fn -> not MapSet.member?(hidden(zone, player), boss) end, 2_000)
      assert_action(zone, {:fade_end, ^player})
    end

    test "plays no scene for who has completed the quest", %{zone: zone} do
      MemoryStore.reset(77_903)
      on_exit(fn -> MemoryStore.reset(77_903) end)
      MemoryStore.save_quest(77_903, %{id: 9017, state: 3, flags: 0, objectives: [1], reset: nil})
      Instance.zone_entered(zone, join(zone, id: 77_903, position: @arrival), @chamber)
      _ = Instance.info(zone)
      assert script_state(zone, "GenesisChamber").coming == %{}
    end

    test "the scene has five shots over 13.3 s with her, the light and the fog", %{player: player} do
      viewer = %{guid: player, position: @near}
      packets = viewer |> Cinematic.ElyonaTheMadIntro.build() |> Cinematic.packets(viewer)
      created = for %{creature2_id: id} <- packets, id != 0, do: id
      assert Enum.sort(created) == [65_421, 65_422, 65_553, 65_554]
      assert Cinematic.ElyonaTheMadIntro.duration_ms() == 13_333
    end

    # The client plays the sound event of a text the scene shows (WildStar64.exe 0x1405cecb0): 558142 is her line, with
    # the voice 61454, 4.73 s long. Nothing else carries that voice, so it is there once.
    test "she speaks her line in the third shot, over before the scream, with the scene's music",
         %{player: player} do
      viewer = %{guid: player, position: @near}
      packets = viewer |> Cinematic.ElyonaTheMadIntro.build() |> Cinematic.packets(viewer)

      assert [{6_333, 558_142}, {11_063, 0}] ==
               for(%{localized_text_id: id, delay: at} <- packets, do: {at, id})

      sounds = for %{visual_effect_id: id, delay: at} <- packets, do: {id, at}

      for sound <- [21_853, 42_649, 42_650],
          do: assert(Enum.count(sounds, &(&1 == {sound, 0})) == 1)
    end
  end

  defp hidden(zone, player),
    do: Map.get(:sys.get_state(zone_pid(zone)).player_info[player], :script_hidden, MapSet.new())

  defp phase(zone), do: script_state(zone, "Elyona the Mad").phase
  defp chamber_id(zone), do: Enum.find(script_list(zone), &(&1.name == "GenesisChamber")).id
  defp scenes(zone), do: Enum.count(actions(zone), &match?({_, {:cinematic, _, _}}, &1))

  defp casts_in_order(zone),
    do: for({_, a} <- actions(zone), elem(a, 0) == :cast, elem(a, 1) == :self, do: elem(a, 2))

  defp hazard_casts(zone),
    do: for({_, {:cast, {:spawned, _}, spell, _}} <- actions(zone), do: spell)

  defp creature(zone, guid),
    do:
      zone
      |> Instance.creatures_in_range(@centre, 500.0, true)
      |> Enum.find(&(&1.entity.guid == guid))

  defp max_health(zone, guid), do: creature(zone, guid).entity.max_health
  defp health(zone, guid), do: (fn {:ok, e} -> e.health end).(Instance.get_entity(zone, guid))
end
