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

    test "a heal's reach is the client's: Crisis Wave takes four allies, Triage one" do
      assert %{single?: false, self?: true, limit: 4, rows: [_ | _]} = Kit.heal_reach(41_382)
      assert %{single?: false, limit: 1} = Kit.heal_reach(29_888)
      assert %{single?: true} = Kit.heal_reach(32_820)

      # Emission: 15 m ahead of the Medic, nobody behind.
      assert [row | _] = Kit.heal_reach(58_841).rows
      yaw = Telegraph.angle_to({0.0, 0.0, 0.0}, {10.0, 0.0, 0.0})
      t = Telegraph.new(row, {0.0, 0.0, 0.0}, yaw)
      assert Telegraph.inside?(t, {10.0, 0.0, 0.0}, 1.0)
      refute Telegraph.inside?(t, {-10.0, 0.0, 0.0}, 1.0)

      for class <- [3, 4, 7], {base, reach} <- Kit.abilities(class, 50).heal_reach do
        assert reach.rows != [], "class #{class}, heal #{base}: no telegraph from its caster"
      end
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

    defp circle(radius), do: %{id: 1, damageShapeEnum: 0, param00: radius}
    defp cone(length), do: %{id: 2, damageShapeEnum: 8, param00: 1.0, param01: length, param02: 50.0}

    defp reach(rows, opts \\ []) do
      Map.merge(%{rows: rows, single?: false, self?: false, limit: nil}, Map.new(opts))
    end

    # A healer at {0, 0, 0} beside the boss, and its allies at a place on the x axis with a share of their health.
    defp healer_snap(allies) do
      view = fn guid, role, x, health ->
        %{
          guid: guid,
          position: {x, 0.0, 0.0},
          health: health,
          max_health: 1000,
          alive?: true,
          cooldowns: %{},
          role: role,
          index: guid
        }
      end

      hurt = for {guid, x, health} <- allies, do: {guid, view.(guid, :dps, x, health)}
      snap(%{players: Map.new([{9, view.(9, :healer, 0.0, 1000)} | hurt])})
    end

    defp healer(reaches) do
      heals = Enum.map(reaches, &elem(&1, 0))
      kit = %{@kit | heal: heals, all: [10 | heals]} |> Map.put(:heal_reach, Map.new(reaches))
      %{bot(:healer, 9, kit) | index: 0}
    end

    test "the healer uses the heal that reaches the hurt ally, whatever its turn" do
      healer = healer([{20, reach([circle(5.0)])}, {21, reach([circle(20.0)])}])

      for tick <- 0..3 do
        s = %{healer_snap([{2, 10.0, 400}]) | tick: tick}
        assert [{:cast, 21, 2}] = Bot.decide(healer, s, Default, %{})
      end
    end

    test "the healer faces the side where a cone heals more than the one most hurt ally" do
      healer = healer([{20, reach([cone(15.0)])}])
      s = healer_snap([{2, -10.0, 500}, {3, 10.0, 600}, {4, 12.0, 600}])
      assert [{:cast, 20, faced}] = Bot.decide(healer, s, Default, %{})
      assert faced in [3, 4]

      # A heal that takes one ally at a time is for the most hurt.
      one = healer([{20, reach([cone(15.0)], limit: 1)}])
      assert [{:cast, 20, 2}] = Bot.decide(one, s, Default, %{})
    end

    test "a healer with nobody hurt in reach walks towards the most hurt, unless its spot is the mechanic" do
      healer = healer([{20, reach([circle(15.0)])}])
      s = healer_snap([{2, 30.0, 300}])
      assert [{:move, {x, _, _}}] = Bot.decide(healer, s, Default, %{})
      assert x > 0.0

      at_spot = put_in(s.players[9].position, {-3.0, 0.0, 12.0})
      assert [{:cast, 10, 100}] = Bot.decide(healer, at_spot, StayPut, %{})

      # Near enough, it heals.
      assert [{:cast, 20, 2}] = Bot.decide(healer, healer_snap([{2, 12.0, 300}]), Default, %{})
    end

    test "a healer that heals itself too counts its own wounds; a heal on one ally is only for that one" do
      s = healer_snap([{2, 10.0, 900}])
      s = put_in(s.players[9].health, 200)
      all = reach([circle(15.0)], self?: true)
      both = healer([{20, all}, {21, reach([circle(35.0)], single?: true)}])
      assert [{:cast, 20, _}] = Bot.decide(both, s, Default, %{})
    end

    test "a healer out of its range stands with the group instead of attacking from where it is" do
      s = healer_snap([])
      s = put_in(s.players[9].position, {40.0, 0.0, 0.0})
      healer = healer([{20, reach([circle(15.0)])}])
      assert [{:move, {x, _, _}}] = Bot.decide(healer, s, Default, %{})
      assert x < 40.0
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

    # Every hit is counted under the spell that did it, or under none.
    by_spell = Enum.sum(Enum.map(attempt.mechanics, & &1.damage))
    taken = Enum.sum(Enum.map(attempt.group, & &1.damage_taken))
    assert by_spell + attempt.damage_without_spell == taken

    doc = Report.document([report], %{instance: "Stormtalon's Lair", command: "mix test", commit: "test"})
    assert [%{kills: 1}] = doc.summary
    assert %{"schema" => "bezgelor.encounter_sim.v1"} = Jason.decode!(Report.to_json(doc))
    assert Report.markdown(doc) =~ "Arcanist Breeze-Binder"
  end

  describe "damage per spell" do
    test "hits are summed by spell, the most damage first, with the spells no cast was seen of" do
      hit = fn by_spell, character_id, spell4_id, amount ->
        meta = %{character_id: character_id, source_id: 7, spell4_id: spell4_id}
        EncounterSim.spell_damage(by_spell, meta, amount)
      end

      by_spell = %{} |> hit.(1, 500, 30) |> hit.(2, 500, 40) |> hit.(1, 600, 90) |> hit.(1, nil, 5)

      stats = %{
        mechanics: %{
          500 => %{caster: 7, hits: 3, players: MapSet.new([11, 12, 13])},
          700 => %{caster: 7, hits: 9, players: MapSet.new([11])}
        },
        casts: %{{7, 500} => 2, {7, 700} => 9},
        by_spell: by_spell
      }

      assert [
               %{spell4_id: 600, damage: 90, hits: 1, players_hit: 1, casts: 0},
               %{spell4_id: 500, damage: 70, hits: 3, players_hit: 3, casts: 2},
               %{spell4_id: 700, damage: 0, hits: 9, players_hit: 1, casts: 9}
             ] = EncounterSim.mechanics_rows(stats)

      assert by_spell[nil].amount == 5
    end

    test "the report shows it, and a report written before it was counted still prints" do
      mechanic = %{spell4_id: 500, name: "Crush", casts: 2, hits: 3, players_hit: 3}

      run = fn extra ->
        attempt = %{
          attempt: 1,
          result: :wiped,
          duration_s: 10.0,
          boss_health_pct_at_end: 50.0,
          deaths: 5,
          moments_of_opportunity: 0,
          mechanic_events: [],
          group: [],
          mechanics: [Map.merge(mechanic, extra)],
          damage_without_spell: 12
        }

        %{
          encounter: "x",
          name: "X",
          difficulty: :normal,
          boss_max_health: 1,
          result: :wiped,
          kill: false,
          time_to_kill_s: nil,
          wipes: 1,
          attempts: [attempt],
          group: []
        }
      end

      markdown = &Report.markdown(Report.document([run.(&1)], %{instance: "X", command: "x", commit: "x"}))
      assert markdown.(%{damage: 4321}) =~ "| 500 | Crush | 2 | 3 | 3 | 4321 |"
      assert markdown.(%{damage: 4321}) =~ "a script's own): 12."
      assert markdown.(%{}) =~ "| 500 | Crush | 2 | 3 | 3 | - |"
    end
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
