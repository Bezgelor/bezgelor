defmodule BezgelorWorld.EncounterSimTest do
  @moduledoc """
  The encounter simulator's own tests: the bots' kits and gear, their pure
  decisions (dodge, interrupt, heal, wait for the tank), the report format,
  and a short real fight (Arcanist Breeze-Binder of Stormtalon's Lair with a
  small health pool) that must end in a kill with numbers in the report.
  """
  use BezgelorDb.DataCase, async: false

  alias BezgelorCore.Telegraph
  alias BezgelorWorld.EncounterSim
  alias BezgelorWorld.EncounterSim.{Bot, Kit, Report}
  alias BezgelorWorld.EncounterSim.Strategies.Default

  @moduletag timeout: 300_000

  describe "kits and gear" do
    test "a level-20 Warrior can deal damage and interrupt (Kick); a Medic can heal" do
      warrior = Kit.abilities(1, 20)
      assert warrior.damage != []
      assert 38_017 in warrior.interrupt
      assert Kit.abilities(4, 20).heal != []
      assert map_size(warrior.spell4) == length(warrior.all)
    end

    test "gear: six armor pieces of the class's armor type and a weapon in the primary slot, level 18-20" do
      gear = Kit.gear(1, 20)
      assert length(gear) == 7
      assert Enum.any?(gear, &(&1.slot == 16))
      props = BezgelorWorld.ItemProperties.sum(Enum.map(gear, & &1.item_id))
      assert props[7] > 4_000, "the armor adds health"
      assert props[35] > 500, "the weapon adds assault rating"
    end

    test "a level 50 dungeon Spellslinger holds the Augmented Pistols, not the table's test item of the same power" do
      assert [92_257] = for(%{slot: 16, item_id: id} <- Kit.gear(7, 50, :dungeon), do: id)
    end
  end

  describe "bot decisions" do
    defp snap(overrides) do
      boss = %{guid: 100, creature_id: 1, position: {0.0, 0.0, 0.0}, alive?: true, in_combat?: true, health_pct: 80.0, invulnerable?: false,
               casting: nil, interruptible?: false, target: 1, script_state: nil, max_health: 1000}

      players = %{
        1 => %{guid: 1, position: {3.0, 0.0, 0.0}, health: 1000, max_health: 1000, alive?: true, cooldowns: %{}, role: :tank, index: 0},
        2 => %{guid: 2, position: {-3.0, 0.0, 0.0}, health: 1000, max_health: 1000, alive?: true, cooldowns: %{}, role: :dps, index: 2}
      }

      Map.merge(
        %{now: 10_000, tick: 0, engaged_at: 1_000, encounter: "x", anchor: {0.0, 0.0, 0.0}, starts: %{}, boss: boss, players: players,
          enemies: [], telegraphs: []},
        overrides
      )
    end

    defp bot(role, guid, kit), do: %{guid: guid, role: role, class: 1, index: if(role == :tank, do: 0, else: 2), kit: kit, range: 3.5}

    @kit %{damage: [10], heal: [20], interrupt: [30], all: [10, 20, 30], spell4: %{10 => 110, 20 => 120, 30 => 130}}

    test "a damage dealer standing in a circle that will land steps out" do
      td = %{id: 1, damageShapeEnum: 0, param00: 5.0, param01: 0.0, param02: 0.0, xPositionOffset: 0.0, yPositionOffset: 0.0, zPositionOffset: 0.0,
             rotationDegrees: 0.0}

      t = Telegraph.new(td, {-3.0, 0.0, 0.0}, 0.0)
      s = snap(%{telegraphs: [%{cast_id: {100, 1}, spell4_id: 5, caster: 100, telegraph: t}]})
      # (A 2 s tick: the whole way out in one step.)
      assert [{:move, p}] = Bot.decide(bot(:dps, 2, @kit), s, Default, %{dodge: 1.0, tick_ms: 2_000})
      refute Telegraph.inside?(t, p, 0.5)
      # With no chance to dodge it stays and attacks.
      assert [{:cast, 10, 100}] = Bot.decide(bot(:dps, 2, @kit), s, Default, %{dodge: 0.0})
    end

    defmodule ChannelWatchers do
      use BezgelorWorld.EncounterSim.Strategy
      def dodge_channels?(_snap), do: true
    end

    defmodule StayPut do
      use BezgelorWorld.EncounterSim.Strategy
      def position(_bot, _snap), do: {-3.0, 0.0, 12.0}
      def must_position?(_bot, _snap), do: true
    end

    defmodule Runner do
      use BezgelorWorld.EncounterSim.Strategy
      def position(_bot, _snap), do: {-3.0, 0.0, 12.0}
      def must_position?(_bot, _snap), do: true
      def through_telegraphs?(_bot, _snap), do: true
    end

    test "a channelled beam (no cast time, a long channel) is stepped out of only by a strategy that watches for channels" do
      td = %{id: 1, damageShapeEnum: 0, param00: 5.0, param01: 0.0, param02: 0.0, xPositionOffset: 0.0, yPositionOffset: 0.0, zPositionOffset: 0.0,
             rotationDegrees: 0.0}

      t = Telegraph.new(td, {-3.0, 0.0, 0.0}, 0.0)
      s = snap(%{telegraphs: [%{cast_id: {100, 1}, spell4_id: 5, cast_time: 0, channel_ms: 10_000, caster: 100, telegraph: t}]})
      opts = %{dodge: 1.0, tick_ms: 2_000}

      assert [{:cast, 10, 100}] = Bot.decide(bot(:dps, 2, @kit), s, Default, opts)
      assert [{:move, p}] = Bot.decide(bot(:dps, 2, @kit), s, ChannelWatchers, opts)
      refute Telegraph.inside?(t, p, 0.5)
    end

    test "a bot walks to its spot through a telegraph only when its strategy says so" do
      td = %{id: 1, damageShapeEnum: 0, param00: 4.0, param01: 0.0, param02: 0.0, xPositionOffset: 0.0, yPositionOffset: 0.0, zPositionOffset: 0.0,
             rotationDegrees: 0.0}

      # a circle on its spot (12 m ahead) that the bot is not in yet
      t = Telegraph.new(td, {-3.0, 0.0, 12.0}, 0.0)
      s = snap(%{telegraphs: [%{cast_id: {100, 1}, spell4_id: 5, cast_time: 2_000, caster: 100, telegraph: t}]})
      opts = %{dodge: 0.0, tick_ms: 2_000}

      assert [{:cast, 10, 100}] = Bot.decide(bot(:dps, 2, @kit), s, StayPut, opts)
      assert [{:move, _}] = Bot.decide(bot(:dps, 2, @kit), s, Runner, opts)
    end

    test "the tank interrupts an interruptible cast; an interrupt on cooldown isn't used" do
      s = snap(%{boss: %{snap(%{}).boss | casting: 999, interruptible?: true}})
      assert [{:cast, 30, 100}] = Bot.decide(bot(:tank, 1, @kit), s, Default, %{})

      s = put_in(s.players[1].cooldowns, %{130 => 20_000})
      assert [{:cast, 10, 100}] = Bot.decide(bot(:tank, 1, @kit), s, Default, %{})
    end

    test "the healer heals the most hurt ally, else attacks" do
      s = snap(%{})
      s = put_in(s.players[2].health, 300)
      healer = %{bot(:healer, 3, @kit) | index: 1}
      s = put_in(s.players[3], %{guid: 3, position: {-3.0, 0.0, 2.0}, health: 1000, max_health: 1000, alive?: true, cooldowns: %{}, role: :healer, index: 1})
      assert [{:cast, 20, 2}] = Bot.decide(healer, s, Default, %{})

      s = put_in(s.players[2].health, 1000)
      assert [{:cast, 10, 100}] = Bot.decide(healer, s, Default, %{})
    end

    test "damage dealers wait for the tank to engage" do
      s = snap(%{engaged_at: nil, starts: %{2 => {30.0, 0.0, 0.0}}})
      assert [{:move, _}] = Bot.decide(bot(:dps, 2, @kit), s, Default, %{})
      assert Bot.decide(bot(:tank, 1, @kit), s, Default, %{}) != []
    end

    test "a dead bot does nothing" do
      s = snap(%{})
      s = put_in(s.players[2].alive?, false)
      assert Bot.decide(bot(:dps, 2, @kit), s, Default, %{}) == []
    end
  end

  test "a short real fight: five bots kill Arcanist Breeze-Binder (8,000 health) in a Stormtalon's Lair instance" do
    report =
      EncounterSim.run(
        world_id: 382,
        encounter: "breeze_binder",
        map_args: %{miniboss: :breeze_binder},
        boss_health: 8_000,
        attempts: 1,
        time_limit_ms: 40_000
      )

    assert report.kill, "no kill: #{inspect(report.attempts |> hd() |> Map.drop([:group]), pretty: true, limit: :infinity)}"
    assert report.time_to_kill_s > 0
    [attempt] = report.attempts
    assert Enum.sum(Enum.map(attempt.group, & &1.damage_dealt)) >= 8_000 * 0.9
    assert Enum.any?(attempt.group, &(&1.dps > 0))

    doc = Report.document([report], %{instance: "Stormtalon's Lair", command: "mix test", commit: "test"})
    assert [%{kills: 1}] = doc.summary
    assert %{"schema" => "bezgelor.encounter_sim.v1"} = Jason.decode!(Report.to_json(doc))
    assert Report.markdown(doc) =~ "Arcanist Breeze-Binder"
  end

  describe "raids and the open world" do
    alias BezgelorWorld.EncounterSim.Raid

    test "a group of n: 1 tank (2 from 15), one healer per 8, the rest damage; 5 is the dungeon group" do
      assert Raid.composition(5) == EncounterSim.default_group()
      assert %{tank: 1, healer: 1, dps: 8} = Raid.roles(Raid.composition(10))
      assert %{tank: 2, healer: 3, dps: 15} = Raid.roles(Raid.composition(20))
      assert %{tank: 2, healer: 4, dps: 24} = Raid.roles(Raid.composition(30))
      assert %{tank: 2, healer: 5, dps: 33} = Raid.roles(Raid.composition(40))
      assert length(Raid.composition(20)) == 20
      # Every class is brought to a 20-player group.
      assert Raid.composition(20) |> Enum.map(& &1.class) |> Enum.uniq() |> Enum.sort() == [1, 2, 3, 4, 5, 7]
    end

    test "late joiners: bots with their join time, a healer in five" do
      joiners = Raid.joiners([%{at_s: 90, count: 5}, %{at_s: 200, count: 2}])
      assert length(joiners) == 7
      assert Enum.map(joiners, & &1.join_at_s) == [90, 90, 90, 90, 90, 200, 200]
      assert Enum.count(joiners, &(&1.role == :healer)) == 1
    end

    test "gear tiers: a level-50 dungeon set is far above quest gear" do
      for class <- [1, 2, 3, 4, 5, 7] do
        quest = BezgelorWorld.ItemProperties.sum(Enum.map(Kit.gear(class, 50, :quest), & &1.item_id))
        dungeon = Kit.gear(class, 50, :dungeon)
        assert length(dungeon) == 7, "class #{class}: #{length(dungeon)} pieces"
        props = BezgelorWorld.ItemProperties.sum(Enum.map(dungeon, & &1.item_id))
        assert props[7] > quest[7], "class #{class}: health #{props[7]} vs quest #{quest[7]}"
      end
    end

    test "a raid spreads over the boss's back half: twenty bots on twenty different spots" do
      players =
        for i <- 0..19, into: %{} do
          {i + 1, %{guid: i + 1, position: {0.0, 0.0, 0.0}, health: 1, max_health: 1, alive?: true, cooldowns: %{}, role: if(i < 2, do: :tank, else: :dps), index: i}}
        end

      boss = %{guid: 100, position: {0.0, 0.0, 0.0}, alive?: true}
      snap = %{boss: boss, players: players, group_size: 20, anchor: {0.0, 0.0, 0.0}}

      spots =
        for i <- 2..19 do
          bot = %{guid: i + 1, role: :dps, class: if(rem(i, 2) == 0, do: 1, else: 7), index: i, range: if(rem(i, 2) == 0, do: 3.5, else: 20.0)}
          Default.position(bot, snap)
        end

      assert length(Enum.uniq(spots)) == length(spots)
    end

    test "a short open-world fight: eight bots summon Kraggar, two join mid-fight, he dies and the event ends" do
      report =
        EncounterSim.run(
          world_boss: "kraggar",
          group_size: 8,
          joins: [%{at_s: 3, count: 2}],
          boss_health: 60_000,
          boss_damage_scale: 0.001,
          arrival_ms: 300,
          attempts: 1,
          time_limit_ms: 90_000
        )

      assert report.kill, "no kill: #{inspect(report.attempts |> hd() |> Map.drop([:group]), limit: 50)}"
      assert report.open_world
      assert report.group_size == 8 and report.joiners == 2
      [attempt] = report.attempts
      assert attempt.group_size == 10
      assert attempt.late_joiners == 2
      assert Enum.count(attempt.group, & &1.join_at_s) == 2
      assert %{status: :success} = attempt.event
      assert Enum.all?(report.group, &(&1.max_health > 30_000)), "level-50 dungeon gear"

      doc = Report.document([report], %{instance: "Kraggar", command: "mix test", commit: "test"})
      assert Report.markdown(doc) =~ "Kraggar the Earth-Render"
    end
  end
end
