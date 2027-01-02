defmodule BezgelorWorld.Quest.QuestHoldoutDefendersTest do
  @moduledoc """
  Who the players of a quest's holdout protect (`BezgelorData.QuestHoldouts`, a record's `defenders`; run by
  `BezgelorWorld.Scripts.PathHoldout`): in an event of the Defend kind they stand at places of their own round the
  holdout, are the window's health rings, can work on the unit it started with, lose it by their death, and go when it
  ends, at once or after they ran off. The record here is the test's own: a step of the client's tables whose event is
  of the Defend kind, played in an empty zone.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.{QuestHoldouts, Store}
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.{CreatureProperties, Faction}
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Scripts.PathHoldout
  alias BezgelorWorld.Spell.CastMethod
  alias BezgelorWorld.Zone.Creatures

  defmodule Starter do
    @moduledoc false
    use BezgelorWorld.Script, name: "DefendersTestStarter"

    @impl true
    def on_signal({:spawn, creature_id, position}, _data, _ctx),
      do: [{:spawn, creature_id, position, %{tag: :test}}]

    def on_signal({:despawn, creature_id}, _data, _ctx),
      do: [{:despawn, {:creature_id, creature_id}}]

    def on_signal({:fall, unit}, _data, _ctx),
      do: [{:set_flags, unit, %{invulnerable: false}}, {:set_health, unit, 0}]

    def on_signal({:stop_casting, unit}, _data, _ctx), do: [{:stop_casting, unit}]

    def on_signal({:run, plan, players}, _data, _ctx),
      do: [
        {:start_script, {:quest_holdout, plan.objective_id}, PathHoldout,
         %{plan: plan, participants: players, position: plan.position, beacon: nil}}
      ]

    def on_signal(_name, _data, _ctx), do: :ok
  end

  # A step of the client's tables of a Defend event (PathSoldierEvent 489, type 1, two waves): "We Built This Sentry"
  # (8574), its fourth step. The test's own record puts it at its own place, with its own people.
  @quest 8574
  @step 15_308
  @event 489
  @place {100.0, 0.0, 100.0}
  # (the unit that starts it, 1.5 m south of the place: turned to it, a defender does not face the place)
  @unit_at {100.0, 0.0, 101.5}
  # (any object to start it with, any creature to defend, any spell with a cast time, any attacker)
  @unit 42_939
  @defender 42_936
  @other_defender 51_528
  @spell 52_758
  @attacker 51_527
  # "Kneel Pose"
  @pose 38_185
  # "Gnashing Teeth", a dagun's: executions at 0, 0.333, 0.933, 2.666 and 3.3 s
  @bite 34_564
  # "Dagun Dash", cast from up to 14 m: executions from 2 s on
  @dash 34_565

  @success 9
  @fail_defence 2
  @script_cancel 8
  @patience 30_000
  # The Emotes row of "Emote_UseKneeling_Loop"
  @work 42
  # "Mechari Male Rifle", an attacker of "Brawn and Brains" with a rifle in his hand
  @rifleman 63_754
  # "[Holdout Buff] Vigor"
  @vigor 33_794
  # CCState
  @stun 0
  @root 2

  describe "a record's defenders" do
    test "one creature at every place, or one for each place; a cast and a run-off as given" do
      plan = QuestHoldouts.from_record(record())
      assert %{type: 1, defend: [@defender, @defender, @defender], defend_leave: nil} = plan
      assert plan.defend_at == [{103.0, 0.0, 100.0}, {97.0, 0.0, 102.0}, {97.0, 0.0, 98.0}]
      assert plan.defend_cast == %{spell: @spell, after_ms: 500}

      plan =
        QuestHoldouts.from_record(
          record(%{
            "creatures" => [@defender, @other_defender, @defender],
            "cast" => nil,
            "leave" => %{"after_ms" => 1_000, "speed" => 8, "distance" => 20}
          })
        )

      assert %{defend: [@defender, @other_defender, @defender], defend_cast: nil} = plan

      assert plan.defend_leave == %{
               after_ms: [1_000, 1_000, 1_000],
               speed: 8.0,
               to: nil,
               distance: 20.0
             }

      plan = QuestHoldouts.from_record(record(%{"leave" => %{"speed" => 8, "to" => [0, 0, 0]}}))

      assert plan.defend_leave == %{
               after_ms: [0, 0, 0],
               speed: 8.0,
               to: {0.0, 0.0, 0.0},
               distance: nil
             }

      one_by_one = %{"after_ms" => [0, 500, 900], "speed" => 8, "distance" => 20}

      assert QuestHoldouts.from_record(record(%{"leave" => one_by_one})).defend_leave.after_ms ==
               [0, 500, 900]

      works =
        QuestHoldouts.from_record(record(%{"works" => %{"emote" => @work, "back_ms" => 900}})).defend_works

      assert works == %{emote: @work, after_ms: 0, back_ms: 900}

      assert_raise ArgumentError, fn ->
        QuestHoldouts.from_record(record(%{"creatures" => [@defender]}))
      end

      # (a run-off without its way or its pace would fail at the end of the run)
      for leave <- [
            %{"speed" => 8},
            %{"speed" => 0, "distance" => 20},
            %{"distance" => 20},
            %{"speed" => 8, "distance" => 20, "after_ms" => [0, 500]}
          ] do
        assert_raise ArgumentError, fn ->
          QuestHoldouts.from_record(record(%{"leave" => leave}))
        end
      end

      # (the run is not over while they run off: a pose or a walk due then would be skipped)
      assert_raise ArgumentError, fn ->
        record(%{"leave" => %{"speed" => 8, "distance" => 20}})
        |> Map.put("poses", [[@other_defender, 38_184, 1_000]])
        |> QuestHoldouts.from_record()
      end
    end

    test "a player can't hurt any record's defenders, nor they a player, whatever other steps name them" do
      for creature <- QuestHoldouts.defenders(), faction <- [166, 167] do
        unit = %{
          type: :creature,
          creature_id: creature,
          faction: CreatureProperties.faction(creature)
        }

        player = %{type: :player, faction: faction, reputation: %{}}
        assert Faction.protected_defender?(unit), "#{creature}"
        refute Faction.units_hostile?(player, unit), "#{creature} by #{faction}"
        refute Faction.units_hostile?(unit, player), "#{creature} on #{faction}"
      end
    end

    test "a record of the Defend kind says whom, and what an attack costs them, by creatures and waves it has" do
      for h <- QuestHoldouts.all() do
        if h.type in [1, 3],
          do: assert(h.defend != [], "#{h.name}, #{h.objective_id}: nobody to defend")

        # Rounded-up followers are protected, but their attackers fight the players.
        if h.followers do
          assert %{of: [32_882], as: 33_385} = h.followers
          assert h.defend == [33_385, 33_385, 33_385]
          refute h.defend_starter
          assert is_nil(h.defend_attacked)
        end

        # The attackers of "Staying Hydrated" and "Surveyor Support" go for the players, as the recordings show, and not for
        # the crates: no attack of theirs costs a crate anything.
        players_only? = h.objective_id in [14_223, 14_267]
        if players_only?, do: assert(is_nil(h.defend_attacked), h.name)

        # The recording of "Primal Extraction" shows its attackers go for the player, and none for the drill.
        if h.quest_id == 6995, do: assert(is_nil(h.defend_attacked))

        if (h.defend != [] or h.defend_starter) and is_nil(h.followers) and not players_only? and
             h.quest_id != 6995 do
          assert %{shares: shares, spells: spells} = h.defend_attacked,
                 "#{h.name}, #{h.objective_id}: no cost"

          waves =
            for {%{spawns: spawns}, i} <- Enum.with_index(h.waves, 1),
                {creature, _} <- spawns,
                do: {creature, i}

          come = for {creature, _} <- waves, do: creature

          for {creature, _} <- shares,
              do: assert(creature in come, "#{h.name}: #{creature} does not come")

          for %{creature_id: creature, spell: spell, shares: shares} = opener <- spells do
            assert creature in come, "#{h.name}: #{creature} does not come"

            for i <- opener.waves || [],
                do: assert({creature, i} in waves, "#{h.name}: #{creature} is not in wave #{i}")

            {:ok, spell4} = BezgelorData.get_spell(spell)
            assert length(shares) <= length(CastMethod.schedule(spell4, spell4.cast_time).steps)
          end
        end
      end
    end

    test "no record lists among its attackers one it defends, and no step has two records" do
      ids = for h <- QuestHoldouts.all(), do: h.objective_id
      assert ids == Enum.uniq(ids)

      for h <- QuestHoldouts.all(),
          %{spawns: spawns} <- h.waves,
          {creature, _} <- spawns,
          do: refute(creature in h.defend, "#{h.name}: #{creature}")
    end

    test "an arrival and attacks on them as given; one without its points, pace or share is refused" do
      plan =
        QuestHoldouts.from_record(record(%{"arrive" => arrival(), "attacked" => attacked(0.1)}))

      assert %{speed: 10.0, pose: @pose, from: [_, _, _], look: [_, _, _]} = plan.defend_arrive
      assert %{share: 0.1, every_ms: 500, text_ids: [_, _, _]} = plan.defend_attacked

      for bad <- [
            %{"arrive" => %{arrival() | "from" => []}},
            %{"arrive" => %{arrival() | "speed" => 0}},
            %{"arrive" => %{arrival() | "look" => []}},
            %{"attacked" => %{attacked(0.1) | "share" => 0}},
            %{"attacked" => %{attacked(0.1) | "every_ms" => 0}},
            %{"attacked" => %{attacked(0.1) | "text_ids" => []}},
            %{"attacked" => Map.put(attacked(0.1), "target", 0)},
            %{"attacked" => Map.put(attacked(0.1), "target", 4)}
          ] do
        assert_raise ArgumentError, fn -> QuestHoldouts.from_record(record(bad)) end
      end
    end

    test "shares and a spell of an attacker's own, the health they come with and get again; a wrong one is refused" do
      attacked =
        Map.merge(attacked(0.1), %{
          "shares" => %{"#{@attacker}" => 0.3},
          "spells" => [
            %{"creature_id" => @attacker, "spell" => @bite, "shares" => [0, 0.2], "waves" => [2]}
          ]
        })

      plan =
        QuestHoldouts.from_record(
          record(%{"attacked" => attacked, "health" => [0.5, 0.7, 1], "mends_ms" => 900})
        )

      assert plan.defend_attacked.shares == %{@attacker => 0.3}

      assert plan.defend_attacked.spells == [
               %{
                 creature_id: @attacker,
                 spell: @bite,
                 shares: [0.0, 0.2],
                 waves: [2],
                 of_wave: nil
               }
             ]

      assert %{defend_health: [0.5, 0.7, 1.0], defend_mends_ms: 900, defend_starter: false} = plan

      assert QuestHoldouts.from_record(record(%{"health" => 0.5})).defend_health == [
               0.5,
               0.5,
               0.5
             ]

      # (the simple form: one share for all)
      simple = QuestHoldouts.from_record(record(%{"attacked" => attacked(0.1)}))
      assert %{shares: none, spells: []} = simple.defend_attacked
      assert none == %{}
      assert %{defend_health: nil, defend_mends_ms: nil} = simple

      for bad <- [
            %{"health" => [0.5]},
            %{"health" => 0},
            %{"health" => 1.5},
            %{"mends_ms" => 0},
            %{"attacked" => Map.put(attacked(0.1), "shares", %{"#{@attacker}" => 2})},
            %{
              "attacked" =>
                Map.put(attacked(0.1), "spells", [%{"creature_id" => @attacker, "spell" => @bite}])
            },
            %{"attacked" => Map.put(attacked(0.1), "spells", [Map.put(bite(), "of_wave", 0)])},
            %{"works" => %{"emote" => @work}}
          ] do
        assert_raise ArgumentError, fn -> QuestHoldouts.from_record(record(bad)) end
      end
    end

    test "the unit it starts with as the one attacked: no defender, and no place of its own" do
      plan = QuestHoldouts.from_record(starter_record(0.1))

      assert %{defend: [], defend_at: [], defend_starter: true, defend_attacked: %{share: 0.1}} =
               plan

      assert_raise ArgumentError, fn ->
        QuestHoldouts.from_record(put_in(starter_record(0.1), ["defenders", "at"], [[0, 0, 0]]))
      end
    end

    test "a look of the unit it starts with lasts as long as given, else until the end" do
      assert %{idle: 4, running: 3, ms: nil} =
               QuestHoldouts.from_record(Map.put(record(), "look", [4, 3])).look

      assert %{ms: 8_000} =
               QuestHoldouts.from_record(Map.put(record(), "look", [0, 10, 8_000])).look
    end

    test "a record without them has none" do
      plan = QuestHoldouts.from_record(Map.delete(record(), "defenders"))
      assert %{defend: [], defend_at: [], defend_cast: nil, defend_leave: nil} = plan
    end
  end

  describe "a run" do
    setup do
      id = 98_000 + 10 * System.unique_integer([:positive])
      MemoryStore.reset(id)
      on_exit(fn -> MemoryStore.reset(id) end)
      world_id = 970_000 + System.unique_integer([:positive])
      zone = start_zone(world_id: world_id, scripts: [{:map, [world_id], Starter, nil}])
      {:ok, id: id, zone: zone}
    end

    test "they stand at their places turned to the unit it started with, are in the window, and work on the unit it started with",
         %{
           id: id,
           zone: zone
         } do
      {guid, unit} = ready(zone, id)
      run(zone, record(), guid)
      units = await_defenders(zone, 3)
      plan = QuestHoldouts.from_record(record())

      for at <- plan.defend_at do
        d = Enum.min_by(units, &distance(&1.entity.position, at))
        assert distance(d.entity.position, at) < 0.5
      end

      # (as they were spawned: their cast turns them to the unit too, so their facing later says nothing)
      spawned =
        for {"PathHoldout", {:spawn, @defender, at, %{yaw: yaw}}} <- actions(zone), do: {at, yaw}

      assert Enum.sort(for {at, _} <- spawned, do: at) == Enum.sort(plan.defend_at)

      for {at, yaw} <- spawned do
        assert_in_delta angle(yaw - facing(at, @unit_at)), 0.0, 0.05
        assert abs(angle(facing(at, @unit_at) - facing(at, @place))) > 0.2
      end

      # (the status that lists them comes before the first wave, 7 s later: the one sent as it starts lists nobody; its
      # clock, the time the run has run, says when the server sent it: 1 ms after the start)
      assert %{units: in_window, mode: 2, wave: 0xFFFFFFFF, clock: clock} = window()
      assert clock < 1_000, "sent #{clock} ms after the start"
      assert Enum.sort(in_window) == Enum.sort(for d <- units, do: d.entity.guid)

      # (each of them at the unit, 0.5 s after the start, then again as the cast ends)
      casts = for _ <- 1..3, do: spell_start(await_spell_start(@spell, 3_000))

      assert Enum.sort(for {caster, _} <- casts, do: caster) ==
               Enum.sort(for d <- units, do: d.entity.guid)

      assert Enum.all?(casts, fn {_, target} -> target == unit end)
      assert spell_start(await_spell_start(@spell, 4_000)) in casts
    end

    test "won, they go at once and the step is done", %{id: id, zone: zone} do
      {guid, _unit} = ready(zone, id)
      run(zone, record(), guid)
      await_defenders(zone, 3)
      win(zone, guid)
      assert ending() == {@event, @success}
      assert eventually(fn -> defenders(zone) == [] end, @patience)
      assert eventually(fn -> objectives(id) == [0, 0, 0, 1, 0] end, @patience)
      assert eventually(fn -> script(zone, "PathHoldout") == nil end, @patience)
    end

    test "a holdout whose record does not name it gives no Vigor", %{id: id, zone: zone} do
      {guid, _unit} = ready(zone, id)
      run(zone, record(), guid)
      await_defenders(zone, 3)
      trigger(zone, "PathHoldout", :on_timer, [:area, nil])
      refute Enum.any?(actions(zone), &match?({"PathHoldout", {:apply_aura, ^guid, @vigor}}, &1))
    end

    test "with Vigor in its record, who takes part has it from its start, who joins from then on, and both until its end",
         %{
           id: id,
           zone: zone
         } do
      {guid, _unit} = ready(zone, id)

      vigor? = fn guid ->
        Enum.any?(info(zone, guid)[:auras] || %{}, fn {_, aura} -> aura.spell4_id == @vigor end)
      end

      refute vigor?.(guid)
      run(zone, Map.put(record(), "vigor", true), guid)
      # (nor by the check of who is there, every 2 s: from the start)
      hold_timers(zone, script(zone, "PathHoldout").id, 0)
      assert eventually(fn -> vigor?.(guid) end, @patience)

      other = on_step(zone, id + 1)
      refute vigor?.(other)
      trigger(zone, "PathHoldout", :on_timer, [:area, nil])
      assert eventually(fn -> vigor?.(other) end, @patience)

      # (one who joins by a hit on an attacker has it with the hit, not with the next check)
      hitter = on_step(zone, id + 2)
      refute vigor?.(hitter)
      hit = {:quest_holdout_hit, record()["objective_id"]}
      trigger(zone, "PathHoldout", :on_signal, [hit, hitter])
      assert eventually(fn -> vigor?.(hitter) end, @patience)

      trigger(zone, "PathHoldout", :on_signal, [:cancel, nil])
      assert eventually(fn -> not Enum.any?([guid, other, hitter], vigor?) end, @patience)
      assert script_errors(zone) == []

      # ("[Holdout Buff] Vigor - Heal over time": 50 health every 2 s, no end of its own)
      assert [%{effectType: 10, tickTime: 2_000, dataBits01: 50} = heal] =
               Store.get_spell4_effects(@vigor)

      assert Map.get(heal, :durationTime, 0) == 0
    end

    test "Vigor follows a player joining by a hit and leaving the map between area checks", %{
      id: id,
      zone: zone
    } do
      {guid, _unit} = ready(zone, id)
      run(zone, Map.put(record(), "vigor", true), guid)
      hold_timers(zone, script(zone, "PathHoldout").id, 0)
      other = on_step(zone, id + 1)

      trigger(zone, "PathHoldout", :on_signal, [{:quest_holdout_hit, @step}, other])
      assert_action(zone, {:apply_aura, ^other, @vigor})
      trigger(zone, "PathHoldout", :on_remove_from_map, [%{type: :player, guid: other}])
      assert_action(zone, {:remove_aura, ^other, @vigor})
      assert script_state(zone, "PathHoldout").participants == MapSet.new([guid])
      assert script_errors(zone) == []
    end

    test "their death loses it, and they go", %{id: id, zone: zone} do
      {guid, _unit} = ready(zone, id)
      run(zone, record(), guid)
      for d <- await_defenders(zone, 3), do: damage(zone, d.entity.guid, guid, 100_000_000)
      assert ending() == {@event, @fail_defence}
      assert eventually(fn -> script(zone, "PathHoldout") == nil end, @patience)
      assert objectives(id) == [0, 0, 0, 0, 0]
    end

    test "with a run-off they run straight out from the place, then go, and the run is over then",
         %{
           id: id,
           zone: zone
         } do
      {guid, _unit} = ready(zone, id)

      run(
        zone,
        record(%{"leave" => %{"after_ms" => 3_000, "speed" => 5, "distance" => 20}}),
        guid
      )

      units = await_defenders(zone, 3)
      win(zone, guid)
      assert ending() == {@event, @success}

      # (still there after the end, and the run with them)
      assert length(defenders(zone, 40.0)) == 3
      assert script(zone, "PathHoldout") != nil

      offs =
        for {"PathHoldout", {:timer, {:defender_off, unit}, 3_000, to}} <- actions(zone),
            do: {unit, to}

      assert Enum.sort(for {unit, _} <- offs, do: unit) ==
               Enum.sort(for d <- units, do: d.entity.guid)

      for {unit, to} <- offs do
        d = Enum.find(units, &(&1.entity.guid == unit))
        assert_in_delta flat(to, @place), flat(d.entity.position, @place) + 20.0, 0.1
      end

      # (20 m at 5 m/s after 3 s)
      assert {"PathHoldout", {:timer, :defenders_gone, 7_000}} in actions(zone)

      assert eventually(
               fn ->
                 moved =
                   for {"PathHoldout", {:move_to, unit, _to, 5.0}} <- actions(zone), do: unit

                 Enum.sort(Enum.uniq(moved)) == Enum.sort(for {unit, _} <- offs, do: unit)
               end,
               @patience
             )

      assert eventually(fn -> defenders(zone, 40.0) == [] end, @patience)
      assert eventually(fn -> script(zone, "PathHoldout") == nil end, @patience)
    end

    test "a script reload takes them away at once, while it runs and during their run-off", %{
      id: id,
      zone: zone
    } do
      {guid, _unit} = ready(zone, id)
      leave = %{"after_ms" => 3_000, "speed" => 5, "distance" => 20}
      run(zone, record(%{"leave" => leave}), guid)
      await_defenders(zone, 3)
      reload(zone)
      assert ending() == {@event, @script_cancel}
      assert eventually(fn -> defenders(zone, 40.0) == [] end, @patience)

      # (a run-off that would keep them 30 s after the end: gone within 10 s, the reload took them)
      run(zone, record(%{"leave" => %{leave | "after_ms" => 30_000}}), guid)
      await_defenders(zone, 3)
      win(zone, guid)
      assert ending() == {@event, @success}
      assert length(defenders(zone, 40.0)) == 3
      reload(zone)
      assert eventually(fn -> defenders(zone, 40.0) == [] end, 10_000)
    end

    test "with an arrival they appear at their points, run to their places, turn to their look and take the pose",
         %{
           id: id,
           zone: zone
         } do
      {guid, _unit} = ready(zone, id)
      run(zone, record(%{"cast" => nil, "arrive" => arrival()}), guid)

      assert eventually(fn -> length(defenders(zone, 40.0)) == 3 end, @patience)
      units = for d <- defenders(zone, 40.0), do: d.entity.guid

      # (each to the place of its own point, not to the nearest one)
      plan = QuestHoldouts.from_record(record(%{"cast" => nil, "arrive" => arrival()}))
      starts = for {"PathHoldout", {:spawn, @defender, at, _}} <- actions(zone), do: at
      assert Enum.sort(starts) == Enum.sort(plan.defend_arrive.from)

      assert eventually(
               fn ->
                 length(for {"PathHoldout", {:move_to, _, _, 10.0}} <- actions(zone), do: 1) == 3
               end,
               @patience
             )

      runs =
        for {"PathHoldout", {:move_to, unit, to, 10.0}} <- actions(zone),
            into: %{},
            do: {unit, to}

      assert Enum.sort(Map.keys(runs)) == Enum.sort(units)
      assert Enum.sort(Map.values(runs)) == Enum.sort(plan.defend_at)

      posed = fn ->
        for d <- defenders(zone, 40.0),
            Enum.any?(Map.get(d, :auras, %{}), fn {_, a} -> a.spell4_id == @pose end),
            do: d.entity.guid
      end

      assert eventually(fn -> length(posed.()) == 3 end, @patience)

      looks = for {"PathHoldout", {:face, unit, at}} <- actions(zone), into: %{}, do: {unit, at}

      for {unit, to} <- runs do
        i = Enum.find_index(plan.defend_at, &(&1 == to))
        assert looks[unit] == Enum.at(plan.defend_arrive.look, i)
      end

      # (they stand up as it ends)
      win(zone, guid)
      assert ending() == {@event, @success}

      assert Enum.any?(
               actions(zone),
               &match?({"PathHoldout", {:remove_aura, _, @pose, :any}}, &1)
             )
    end

    test "attacked, one of the wave stays with one of them, swings at its pace, and leaves it for a player who hits it",
         %{
           id: id,
           zone: zone
         } do
      {guid, _unit} = ready(zone, id)

      run(
        zone,
        record(%{"cast" => nil, "attacked" => %{attacked(0.1) | "every_ms" => 1_500}}),
        guid
      )

      units = await_defenders(zone, 3)
      assert eventually(fn -> length(swings(zone)) >= 3 end, @patience)

      # (one target for all of its swings, 1.5 s apart: looked at every 0.5 s)
      [{_, target}, {_, target}, {_, target} | _] = swings = swings(zone)
      assert target in for(d <- units, do: d.entity.guid)

      for [{first, _}, {second, _}] <- Enum.chunk_every(swings, 2, 1, :discard),
          do: assert(second - first >= 1_450, inspect(swings))

      refute Enum.any?(actions(zone), &match?({"PathHoldout", {:engage, _, _}}, &1))

      # (it stands where it stood, in no fight, has lost a share for each swing and no more, and cried out once)
      hurt = Enum.find(defenders(zone), &(&1.entity.guid == target))
      %{max_health: max, health: health} = hurt.entity
      assert hurt.ai.state == :idle
      assert (max - health) in for(n <- 3..5, do: n * round(max * 0.1))
      assert said(zone) == [{target, 324_678 + post(hurt)}]

      [attacker] = living_attackers(zone)
      assert attacker.ai.state == :idle
      assert attacker.ai.threat_table == %{}

      # (a player who hits it has its attention, and it is called back to no defender)
      damage(zone, attacker.entity.guid, guid, 1)

      assert eventually(
               fn ->
                 match?([%{ai: %{state: :combat, target_guid: ^guid}}], living_attackers(zone))
               end,
               @patience
             )

      before = orders(zone)
      Process.sleep(2_500)
      assert orders(zone) == before
    end

    test "attacked, one stunned on its way is sent again, once the stun is over", %{
      id: id,
      zone: zone
    } do
      {guid, _unit} = ready(zone, id)
      run(zone, from_afar(%{"cast" => nil, "attacked" => attacked(0.1)}), guid)
      await_defenders(zone, 3)
      assert eventually(fn -> orders(zone) > 0 end, @patience)
      [%{entity: %{guid: attacker}}] = living_attackers(zone)
      crowd_control(zone, attacker, guid, @stun, 5_000)
      Process.sleep(1_500)
      assert orders(zone) == 1
      # (itself: the second wave's comes in meanwhile)
      assert eventually(fn -> casts_of(zone, attacker) > 0 end, @patience)
    end

    test "attacked, one with a share of its own takes that much a swing", %{id: id, zone: zone} do
      {guid, _unit} = ready(zone, id)

      attacked =
        Map.merge(attacked(0.01), %{"every_ms" => 60_000, "shares" => %{"#{@attacker}" => 0.3}})

      run(zone, record(%{"cast" => nil, "attacked" => attacked}), guid)
      await_defenders(zone, 3)
      assert eventually(fn -> lost(zone) == [0.0, 0.0, 0.3] end, @patience), inspect(lost(zone))
    end

    test "they come in with the health of the record, and have it again a while after a wave is dead",
         %{
           id: id,
           zone: zone
         } do
      {guid, _unit} = ready(zone, id)

      defenders = %{
        "cast" => nil,
        "attacked" => Map.put(attacked(0.1), "every_ms", 60_000),
        "health" => [0.5, 0.7, 0.9],
        "mends_ms" => 300
      }

      run(zone, Map.put(record(defenders), "clear_pause_ms", 20_000), guid)
      await_defenders(zone, 3)
      came = [0.1, 0.3, 0.5]
      assert eventually(fn -> lost(zone) == came end, @patience), inspect(lost(zone))
      assert eventually(fn -> lost(zone) != came end, @patience)
      # (one a player healed beyond its share keeps that)
      [healed | _] = for d <- defenders(zone), post(d) == 0, do: d.entity.guid

      change(
        zone,
        &put_in(&1.creatures[healed].entity.health, &1.creatures[healed].entity.max_health)
      )

      for c <- living_attackers(zone), do: damage(zone, c.entity.guid, guid, 100_000_000)
      assert eventually(fn -> lost(zone) == [0.0, 0.1, 0.3] end, @patience), inspect(lost(zone))
      assert script(zone, "PathHoldout") != nil
    end

    test "they are whole again after a wave, though the next one has come by then", %{
      id: id,
      zone: zone
    } do
      {guid, _unit} = ready(zone, id)
      attacked = Map.put(attacked(0.1), "every_ms", 60_000)

      # (both waves come in 40 m off: the second is on its way as the mending is due, 1 s after it came)
      record =
        %{"cast" => nil, "attacked" => attacked, "mends_ms" => 1_500}
        |> from_afar()
        |> Map.merge(%{
          "clear_pause_ms" => 500,
          "waves" => List.duplicate([[@attacker, 1, "far"]], 2)
        })

      run(zone, record, guid)
      await_defenders(zone, 3)
      assert eventually(fn -> lost(zone) == [0.0, 0.0, 0.1] end, @patience), inspect(lost(zone))
      for c <- living_attackers(zone), do: damage(zone, c.entity.guid, guid, 100_000_000)

      assert eventually(
               fn -> lost(zone) == [0.0, 0.0, 0.0] and living_attackers(zone) != [] end,
               @patience
             ),
             inspect(lost(zone))
    end

    test "attacked with a spell first: each execution costs its share at its own time, a player's hit or not",
         %{
           id: id,
           zone: zone
         } do
      {guid, _unit} = ready(zone, id)
      run(zone, bitten(), guid)
      await_defenders(zone, 3)
      assert eventually(fn -> length(bites(zone)) == 1 end, @patience)
      [%{entity: %{guid: attacker}}] = living_attackers(zone)
      damage(zone, attacker, guid, 1)
      assert eventually(fn -> lost(zone) == [0.0, 0.0, 0.4] end, @patience), inspect(lost(zone))

      # (the one bitten cries out at the last blow, not before)
      [{hurt, _}] = said(zone)
      assert [{^hurt, nil}, {^hurt, nil}, {^hurt, _said}] = blows_and_cries(zone)

      # (0.333, 0.933 and 2.666 s after it began, each looked at 20 ms before)
      assert for({_, ms, _} <- blows(zone, attacker), do: ms) == [313, 913, 2_646]
      assert length(bites(zone)) == 1
      assert script_errors(zone) == []
    end

    test "attacked with a spell that one of a wave casts: the other swings", %{id: id, zone: zone} do
      {guid, _unit} = ready(zone, id)

      attacked =
        Map.merge(attacked(0.01), %{
          "every_ms" => 60_000,
          "spells" => [Map.put(bite(), "of_wave", 1)]
        })

      waves = [[[@attacker, 2]], [[@attacker, 1]]]
      run(zone, Map.put(record(%{"cast" => nil, "attacked" => attacked}), "waves", waves), guid)
      await_defenders(zone, 3)
      assert eventually(fn -> bites(zone) != [] and swings(zone) != [] end, @patience)
      Process.sleep(1_000)
      [biter] = bites(zone)
      assert length(living_attackers(zone)) == 2

      assert Enum.any?(
               living_attackers(zone),
               &(&1.entity.guid != biter and casts_of(zone, &1.entity.guid) == 1)
             )
    end

    test "attacked by one who has them in reach as it appears: not in the same moment", %{
      id: id,
      zone: zone
    } do
      {guid, _unit} = ready(zone, id)
      record = record(%{"cast" => nil, "attacked" => Map.put(attacked(0.1), "every_ms", 60_000)})
      # (every defender is within a rifle's 25 m of the place)
      run(zone, Map.put(record, "waves", [[[@rifleman, 1]], [[@attacker, 1]]]), guid)
      await_defenders(zone, 3)
      assert eventually(fn -> swings(zone) != [] end, @patience)
      [{shot, _}] = swings(zone)

      [came] =
        for %{action: {:spawn, @rifleman, _, _}, at: at} <- Instance.scripts(zone, :log), do: at

      assert shot - came >= 700, "#{shot - came} ms after it came"
    end

    test "attacked by a wave that comes a while after it is announced", %{id: id, zone: zone} do
      {guid, _unit} = ready(zone, id)
      record = record(%{"cast" => nil, "attacked" => attacked(0.1)})
      late = %{"delay_ms" => 400, "spawns" => [[@attacker, 1]]}
      run(zone, Map.put(record, "waves", [late, late]), guid)
      await_defenders(zone, 3)
      assert eventually(fn -> swings(zone) != [] end, @patience)
    end

    test "attacked at the place the record names, all go for the one there, and for another once it is dead",
         %{id: id, zone: zone} do
      {guid, _unit} = ready(zone, id)
      attacked = Map.merge(attacked(0.5), %{"target" => 2, "every_ms" => 300})
      record = record(%{"cast" => nil, "attacked" => attacked})
      run(zone, Map.put(record, "waves", [[[@attacker, 3]], [[@attacker, 1]]]), guid)
      named = Enum.find(await_defenders(zone, 3), &(post(&1) == 1)).entity.guid

      assert eventually(fn -> length(swings(zone)) >= 6 end, @patience)
      targets = for {_, target} <- swings(zone), do: target
      {first, later} = Enum.split_while(targets, &(&1 == named))
      # (two hits of a half are its death)
      assert length(first) >= 2
      assert later != [] and named not in later
    end

    test "attacked by one with a rifle: it shoots from afar", %{id: id, zone: zone} do
      {guid, _unit} = ready(zone, id)

      record =
        from_afar(%{"cast" => nil, "attacked" => Map.put(attacked(0.1), "every_ms", 60_000)})

      run(zone, put_in(record, ["waves", Access.at(0)], [[@rifleman, 1, "far"]]), guid)
      await_defenders(zone, 3)
      assert eventually(fn -> swings(zone) != [] end, @patience)
      [%{entity: %{guid: shooter, position: from}}] = creatures_of(zone, @rifleman, @place, 60.0)
      [{_, target}] = swings(zone)
      %{entity: %{position: at}} = Enum.find(defenders(zone), &(&1.entity.guid == target))

      assert distance(from, at) > 10 and distance(from, at) <= 25.5,
             "#{shooter} shot from #{distance(from, at)} m"
    end

    test "their attackers are seen to enter a fight as they set out, and soon after all of them are",
         %{
           id: id,
           zone: zone
         } do
      {guid, _unit} = ready(zone, id)
      run(zone, from_afar(%{"cast" => nil, "attacked" => attacked(0.1)}), guid)
      await_defenders(zone, 3)
      assert eventually(fn -> shown(zone) != [] end, @patience)
      [%{entity: %{guid: attacker}} = c] = living_attackers(zone)
      assert eventually(fn -> swings(zone) != [] end, @patience)
      assert eventually(fn -> length(shown(zone)) == 4 end, @patience)
      assert [{^attacker, true} | defenders] = shown(zone)

      assert Enum.sort(defenders) ==
               Enum.sort(for d <- defenders(zone), do: {d.entity.guid, true})

      # (its AI is not told: the fight is the script's)
      assert c.ai.state == :idle
      assert <<^attacker::little-32, 1>> = await_packet(:server_unit_entered_combat)
    end

    test "at work: they work, one that is hit stands up with its weapon, and works again a while later",
         %{
           id: id,
           zone: zone
         } do
      {guid, _unit} = ready(zone, id)
      works = %{"emote" => @work, "after_ms" => 200, "back_ms" => 700}
      attacked = Map.put(attacked(0.1), "every_ms", 60_000)

      run(
        zone,
        record(%{
          "cast" => nil,
          "works" => works,
          "attacked" => attacked,
          "leave" => %{"speed" => 8, "distance" => 5}
        }),
        guid
      )

      units = for d <- await_defenders(zone, 3), do: d.entity.guid

      at_work = fn ->
        for {"PathHoldout", {:stand_state, unit, 7, @work, :held}} <- actions(zone), do: unit
      end

      assert eventually(
               fn -> Enum.sort(Enum.take(at_work.(), 3)) == Enum.sort(units) end,
               @patience
             )

      assert eventually(fn -> length(at_work.()) == 4 end, @patience)
      hit = List.last(at_work.())

      # (down to work, up into the fight, and down again when nobody has hit it for 0.7 s: the pose after the stance)
      steps =
        for {"PathHoldout", action} <- actions(zone),
            step <- [
              case action do
                {:show_fight, ^hit, fights?} -> fights?
                {:stand_state, ^hit, 7, @work, :held} -> :work
                {:timer, {:work, ^hit}, 700} -> :later
                _ -> nil
              end
            ],
            step != nil,
            do: step

      assert steps == [false, :work, true, :later, false, :work]

      # (who comes into view now sees it at work)
      [c] = Enum.filter(defenders(zone), &(&1.entity.guid == hit))
      assert c.held_stand == {7, @work}
      assert Creatures.view_state(c).held_stand == {7, @work}

      standing = BezgelorWorld.Zone.CreatureCombat.show_fight(c, true)
      refute Map.has_key?(Creatures.view_state(standing), :held_stand)
      assert script_errors(zone) == []
    end

    test "at work, they work on after the victory until each runs off", %{id: id, zone: zone} do
      {guid, _unit} = ready(zone, id)

      run(
        zone,
        record(%{
          "cast" => nil,
          "works" => %{"emote" => @work, "after_ms" => 60_000, "back_ms" => 60_000},
          "leave" => %{"after_ms" => [1, 400, 800], "speed" => 8, "distance" => 5}
        }),
        guid
      )

      units = for d <- await_defenders(zone, 3), do: d.entity.guid
      win(zone, guid)

      steps = fn unit ->
        for {"PathHoldout", action} <- actions(zone),
            step <- [
              case action do
                {:stand_state, ^unit, 7, @work, :held} -> :work
                {:stand_state, ^unit, _, 0, :held} -> :up
                {:move_to, ^unit, _, _} -> :off
                _ -> nil
              end
            ],
            step != nil,
            do: step
      end

      for unit <- units,
          do: assert(eventually(fn -> steps.(unit) == [:work, :up, :off] end, @patience))

      assert script_errors(zone) == []
    end

    test "with a run-off of its own time for each, they go one after another", %{
      id: id,
      zone: zone
    } do
      {guid, _unit} = ready(zone, id)

      run(
        zone,
        record(%{
          "cast" => nil,
          "leave" => %{"after_ms" => [1, 700, 1_400], "speed" => 8, "distance" => 10}
        }),
        guid
      )

      units = for d <- await_defenders(zone, 3), do: {d.entity.guid, post(d)}
      win(zone, guid)

      off = fn ->
        for(
          {"PathHoldout", {:timer, {:defender_off, unit}, ms, _}} <- actions(zone),
          into: %{},
          do: {unit, ms}
        )
      end

      assert eventually(fn -> map_size(off.()) == 3 end, @patience)

      assert off.() ==
               Map.new(units, fn {unit, place} -> {unit, Enum.at([1, 700, 1_400], place)} end)

      assert eventually(fn -> defenders(zone) == [] end, @patience)
    end

    test "attacked with a spell that is stopped, its later executions cost nothing", %{
      id: id,
      zone: zone
    } do
      {guid, _unit} = ready(zone, id)
      run(zone, bitten(), guid)
      await_defenders(zone, 3)
      # (the second and the third blow, and the wave, when the test says so)
      hold_timers(zone, script(zone, "PathHoldout").id, 900)
      trigger(zone, "PathHoldout", :on_timer, [:wave, nil])
      assert eventually(fn -> lost(zone) == [0.0, 0.0, 0.1] end, @patience), inspect(lost(zone))
      [%{entity: %{guid: attacker}}] = living_attackers(zone)
      [_, {2, _, second}, {3, _, third}] = blows(zone, attacker)
      trigger(zone, "PathHoldout", :on_timer, [{:blow, attacker, 2}, second])
      assert eventually(fn -> lost(zone) == [0.0, 0.0, 0.2] end, 2_000), inspect(lost(zone))

      signal(zone, {:stop_casting, attacker})
      # (it is kept from swinging, which is a cast too)
      crowd_control(zone, attacker, guid, @stun, 60_000)
      trigger(zone, "PathHoldout", :on_timer, [{:blow, attacker, 3}, third])
      Process.sleep(300)
      assert lost(zone) == [0.0, 0.0, 0.2]
    end

    test "attacked with a spell that reaches far, it is cast from there; the swings come after it",
         %{id: id, zone: zone} do
      {guid, _unit} = ready(zone, id)
      spell = %{"creature_id" => @attacker, "spell" => @dash, "shares" => [0, 0.285]}
      attacked = Map.merge(attacked(0.01), %{"every_ms" => 60_000, "spells" => [spell]})
      run(zone, from_afar(%{"cast" => nil, "attacked" => attacked}), guid)
      await_defenders(zone, 3)

      cast = fn ->
        for({"PathHoldout", {:cast, unit, @dash, target, _}} <- actions(zone), do: {unit, target})
        |> List.first()
      end

      # (it stands for 2 s before it dashes)
      assert {attacker, target} = eventually(cast, @patience)
      [%{entity: %{guid: ^attacker, position: from}}] = living_attackers(zone)
      %{entity: %{position: at}} = Enum.find(defenders(zone), &(&1.entity.guid == target))

      assert distance(from, at) > 5 and distance(from, at) <= 14.5,
             "cast from #{distance(from, at)} m"

      assert eventually(fn -> List.last(lost(zone)) >= 0.285 end, @patience), inspect(lost(zone))
      assert eventually(fn -> swings(zone) != [] end, @patience)
      assert script_errors(zone) == []
    end

    test "attacked with a spell in the second wave only, the first swings", %{id: id, zone: zone} do
      {guid, _unit} = ready(zone, id)

      record =
        update_in(
          bitten(),
          ["defenders", "attacked", "spells", Access.at(0)],
          &Map.put(&1, "waves", [2])
        )

      run(zone, record, guid)
      await_defenders(zone, 3)
      assert eventually(fn -> swings(zone) != [] end, @patience)
      assert bites(zone) == []
      # (they cry out as the spell lands, not at a swing)
      assert said(zone) == []
      for c <- living_attackers(zone), do: damage(zone, c.entity.guid, guid, 100_000_000)
      assert eventually(fn -> length(bites(zone)) == 1 end, @patience)
    end

    test "the unit it starts with attacked: it is hurt, never dies, is not in the window, and is whole again at the end",
         %{id: id, zone: zone} do
      {guid, unit} = ready(zone, id)

      health = fn ->
        for(c <- creatures_of(zone, @unit, @unit_at, 1.0), do: {c.entity.guid, c.entity.health})
      end

      [{^unit, whole}] = health.()

      as_before = fn ->
        [starter] = creatures_of(zone, @unit, @unit_at, 1.0)

        starter.entity.health == whole and
          match?(%{invulnerable: false, passive: false}, starter.script_flags)
      end

      # (lost)
      run(zone, starter_record(0.6), guid)
      assert %{units: []} = status_of_a_wave()
      assert eventually(fn -> health.() == [{unit, 1}] end, @patience), inspect(health.())
      trigger(zone, "PathHoldout", :on_signal, [:cancel, nil])
      assert eventually(as_before, @patience), inspect(health.())
      assert eventually(fn -> script(zone, "PathHoldout") == nil end, @patience)

      # (won)
      run(zone, starter_record(0.6), guid)
      assert eventually(fn -> health.() == [{unit, 1}] end, @patience), inspect(health.())
      Process.sleep(1_500)
      assert health.() == [{unit, 1}]
      win(zone, guid)
      assert eventually(fn -> objectives(id) == [0, 0, 0, 1, 0] end, @patience)
      assert eventually(as_before, @patience), inspect(health.())
      assert script_errors(zone) == []
    end

    test "attacked by three at once, each stands on a side of its own of the one attacked", %{
      id: id,
      zone: zone
    } do
      {guid, unit} = ready(zone, id)
      {x, y, z} = @place
      far = %{"far" => [x + 15, y, z]}

      run(
        zone,
        record()
        |> Map.put("defenders", %{
          "starter" => true,
          "attacked" => %{"share" => 0.01, "every_ms" => 60_000}
        })
        |> Map.merge(%{"points" => far, "waves" => [[[@attacker, 3, "far"]], [[@attacker, 1]]]}),
        guid
      )

      assert eventually(fn -> length(living_attackers(zone)) == 3 end, @patience)
      guids = for a <- living_attackers(zone), do: a.entity.guid

      sent = fn ->
        for {"PathHoldout", {:move_to, g, to}} <- actions(zone),
            g in guids,
            into: %{},
            do: {g, to}
      end

      assert eventually(fn -> map_size(sent.()) == 3 end, @patience)

      [%{entity: %{guid: ^unit, position: {ux, _, uz}}}] =
        creatures_of(zone, @unit, @unit_at, 1.0)

      places = Map.values(sent.())

      for {px, _, pz} <- places,
          do: assert_in_delta(:math.sqrt((px - ux) ** 2 + (pz - uz) ** 2), 2.0, 0.05)

      for {{ax, _, az}, i} <- Enum.with_index(places),
          {{bx, _, bz}, j} <- Enum.with_index(places),
          i < j do
        assert :math.sqrt((ax - bx) ** 2 + (az - bz) ** 2) > 1.4
      end
    end

    test "attacked by two who come from two points 50 degrees apart, in either order: not on one spot",
         %{id: id, zone: zone} do
      {_, y, _} = @place
      {ux, _, uz} = @unit_at

      at = fn degrees ->
        [
          ux + 15 * :math.sin(degrees * :math.pi() / 180),
          y,
          uz + 15 * :math.cos(degrees * :math.pi() / 180)
        ]
      end

      points = %{"a" => at.(90), "b" => at.(140)}

      {guid, _unit} = ready(zone, id)

      for wave <- [
            [[@attacker, 1, "a"], [@attacker, 1, "b"]],
            [[@attacker, 1, "b"], [@attacker, 1, "a"]]
          ] do
        run(
          zone,
          record()
          |> Map.put("defenders", %{
            "starter" => true,
            "attacked" => %{"share" => 0.01, "every_ms" => 60_000}
          })
          |> Map.merge(%{"points" => points, "waves" => [wave, [[@attacker, 1]]]}),
          guid
        )

        assert eventually(fn -> length(living_attackers(zone)) == 2 end, @patience)
        guids = for a <- living_attackers(zone), do: a.entity.guid

        sent = fn ->
          for {"PathHoldout", {:move_to, g, to}} <- actions(zone),
              g in guids,
              into: %{},
              do: {g, to}
        end

        assert eventually(fn -> map_size(sent.()) == 2 end, @patience)
        [{ax, _, az}, {bx, _, bz}] = Map.values(sent.())
        assert :math.sqrt((ax - bx) ** 2 + (az - bz) ** 2) > 1.4

        trigger(zone, "PathHoldout", :on_signal, [:cancel, nil])
        assert eventually(fn -> script(zone, "PathHoldout") == nil end, @patience)
      end
    end

    test "attacked, one stunned beside a defender takes no health meanwhile", %{
      id: id,
      zone: zone
    } do
      {guid, _unit} = ready(zone, id)
      run(zone, record(%{"cast" => nil, "attacked" => attacked(0.01)}), guid)
      await_defenders(zone, 3)
      assert eventually(fn -> swings(zone) != [] end, @patience)
      [%{entity: %{guid: attacker}}] = living_attackers(zone)
      crowd_control(zone, attacker, guid, @stun, 5_000)
      state = fn -> {orders(zone), Enum.sort(for d <- defenders(zone), do: d.entity.health)} end
      before = state.()
      Process.sleep(1_500)
      assert state.() == before
    end

    test "attacked, one rooted on its way is not sent, though its defender still runs", %{
      id: id,
      zone: zone
    } do
      {guid, _unit} = ready(zone, id)
      slow = %{arrival() | "speed" => 1.5}
      run(zone, from_afar(%{"cast" => nil, "arrive" => slow, "attacked" => attacked(0.1)}), guid)
      assert eventually(fn -> orders(zone) > 0 end, @patience)
      [%{entity: %{guid: attacker}}] = living_attackers(zone)
      crowd_control(zone, attacker, guid, @root, 5_000)
      before = orders(zone)
      Process.sleep(1_500)
      assert orders(zone) == before
    end

    test "attacked, the wave follows a defender who still runs to its place", %{
      id: id,
      zone: zone
    } do
      {guid, _unit} = ready(zone, id)
      # (they run until about 15 s after the start, and the wave comes at 7 s)
      slow = %{arrival() | "speed" => 1.5}
      run(zone, from_afar(%{"cast" => nil, "arrive" => slow, "attacked" => attacked(0.1)}), guid)

      sent = fn ->
        for %{name: "PathHoldout", action: {:move_to, _, _}, at: at} <-
              Enum.reverse(Instance.scripts(zone, :log)),
            do: at
      end

      assert eventually(fn -> length(sent.()) >= 2 end, @patience)
      [first, second | _] = sent.()
      assert second - first < 2_000
    end

    test "attacked, four of a wave go for four different ones", %{id: id, zone: zone} do
      {guid, _unit} = ready(zone, id)
      {x, y, z} = @place

      four =
        record(%{
          "cast" => nil,
          "at" => [[x + 3, y, z], [x - 3, y, z], [x, y, z + 3], [x, y, z - 3]],
          "attacked" => %{"share" => 0.001, "every_ms" => 5_000}
        })

      run(zone, %{four | "waves" => [[[@attacker, 4]]]}, guid)
      await_defenders(zone, 4)
      assert eventually(fn -> length(swings(zone)) >= 4 end, @patience)

      assert zone
             |> swings()
             |> Enum.take(4)
             |> Enum.uniq_by(fn {_, target} -> target end)
             |> length() == 4
    end

    test "attacked, one's body gone, the run goes on while one lives", %{id: id, zone: zone} do
      {guid, _unit} = ready(zone, id)
      # (a share too small to kill one: the test does)
      run(zone, record(%{"cast" => nil, "attacked" => attacked(0.0001)}), guid)
      [first, second, _third] = for d <- await_defenders(zone, 3), do: d.entity.guid
      fall(zone, first)

      # (its body gone, as 30 s after its death, and pruned from the run's units by a script's despawn)
      change(zone, fn cs -> %{cs | creatures: Map.delete(cs.creatures, first)} end)
      signal(zone, {:spawn, @unit, {120.0, 0.0, 100.0}})
      signal(zone, {:despawn, @unit})
      fall(zone, second)
      Process.sleep(1_000)
      assert script(zone, "PathHoldout") != nil
      refute_received {:sent, :server_path_soldier_holdout_end, _, _}
      assert length(defenders(zone)) == 1
    end

    test "attacked, they are passive and invulnerable, so they start no fight themselves", %{
      id: id,
      zone: zone
    } do
      {guid, _unit} = ready(zone, id)
      run(zone, record(%{"cast" => nil, "attacked" => attacked(0.1)}), guid)
      await_defenders(zone, 3)

      assert eventually(
               fn ->
                 Enum.count(
                   defenders(zone),
                   &match?(%{script_flags: %{passive: true, invulnerable: true}}, &1)
                 ) == 3
               end,
               @patience
             )
    end

    test "attacked and left alone, they die one after another and it is lost", %{
      id: id,
      zone: zone
    } do
      {guid, _unit} = ready(zone, id)
      run(zone, record(%{"cast" => nil, "attacked" => attacked(1)}), guid)
      await_defenders(zone, 3)
      assert ending() == {@event, @fail_defence}
      assert eventually(fn -> script(zone, "PathHoldout") == nil end, @patience)
      assert objectives(id) == [0, 0, 0, 0, 0]
      assert script_errors(zone) == []

      # (it can be started again, with people as whole as the first time, and won)
      run(zone, record(), guid)
      assert Enum.all?(await_defenders(zone, 3), &(&1.entity.health == &1.entity.max_health))
      win(zone, guid)
      assert ending() == {@event, @success}
      assert eventually(fn -> objectives(id) == [0, 0, 0, 1, 0] end, @patience)
    end
  end

  # An attacker that opens with the bite, then swings once a minute.
  defp bitten,
    do:
      record(%{
        "cast" => nil,
        "attacked" => Map.merge(attacked(0.01), %{"every_ms" => 60_000, "spells" => [bite()]})
      })

  defp bite, do: %{"creature_id" => @attacker, "spell" => @bite, "shares" => [0, 0.1, 0.1, 0.2]}

  # Whom those who see it see enter a fight, or leave one, oldest first.
  defp shown(zone),
    do: for({"PathHoldout", {:show_fight, unit, fights?}} <- actions(zone), do: {unit, fights?})

  # Each blow's loss of health, with what its target said right before it, oldest first.
  defp blows_and_cries(zone) do
    actions(zone)
    |> Enum.filter(&match?({"PathHoldout", {verb, _, _}} when verb in [:say, :set_health], &1))
    |> Enum.chunk_while(
      nil,
      fn
        {_, {:say, _, text}}, _ -> {:cont, text}
        {_, {:set_health, unit, _}}, said -> {:cont, {unit, said}, nil}
      end,
      fn _ -> {:cont, nil} end
    )
  end

  # The blows a cast of `attacker` set: {execution, ms after it began, what it does}, in their order.
  defp blows(zone, attacker) do
    Enum.sort(
      for {"PathHoldout", {:timer, {:blow, ^attacker, i}, ms, blow}} <- actions(zone),
          do: {i, ms, blow}
    )
  end

  defp starter_record(share) do
    attacked = %{"share" => share, "every_ms" => 500}
    Map.put(record(), "defenders", %{"starter" => true, "attacked" => attacked})
  end

  defp bites(zone),
    do: for({"PathHoldout", {:cast, unit, @bite, _, _}} <- actions(zone), do: unit)

  # The share of its health each defender lacks, least first.
  defp lost(zone) do
    Enum.sort(
      for d <- defenders(zone), do: Float.round(1 - d.entity.health / d.entity.max_health, 3)
    )
  end

  # Points 20 m off, crossed: each one's nearest place is another's.
  defp arrival do
    {x, y, z} = @place

    %{
      "from" => [[x - 20, y, z - 10], [x + 20, y, z], [x + 20, y, z + 10]],
      "speed" => 10,
      "look" => [[x + 9, y, z], [x - 9, y, z + 2], [x - 9, y, z - 2]],
      "pose" => @pose
    }
  end

  # (any three texts, one for each place)
  defp attacked(share),
    do: %{"share" => share, "every_ms" => 500, "text_ids" => [[324_678], [324_679], [324_680]]}

  defp post(unit) do
    places = QuestHoldouts.from_record(record()).defend_at
    Enum.find_index(places, &(distance(&1, unit.entity.position) < 0.5))
  end

  defp said(zone),
    do: for({"PathHoldout", {:say, who, {:text_id, text}}} <- actions(zone), do: {who, text})

  # {when, at whom} of each swing of an attacker, oldest first.
  defp swings(zone) do
    for %{name: "PathHoldout", action: {:cast, _, _, target}, at: at} <-
          Enum.reverse(Instance.scripts(zone, :log)),
        do: {at, target}
  end

  # How often the attackers were sent somewhere or swung.
  defp orders(zone) do
    Enum.count(actions(zone), fn
      {"PathHoldout", {:move_to, _, _}} -> true
      {"PathHoldout", {:cast, _, _, _}} -> true
      _ -> false
    end)
  end

  defp info({world, instance}, guid),
    do: :sys.get_state(Instance.via_tuple(world, instance)).player_info[guid]

  defp change({world, instance}, fun) do
    :sys.replace_state(Instance.via_tuple(world, instance), fn state ->
      %{state | zone_creatures: fun.(state.zone_creatures)}
    end)
  end

  # The swings of one attacker.
  defp casts_of(zone, unit),
    do: Enum.count(actions(zone), &match?({"PathHoldout", {:cast, ^unit, _, _}}, &1))

  # A record whose first wave, of one, comes in 40 m from the place, so that it has a way to run.
  defp from_afar(defenders) do
    {x, y, z} = @place

    defenders
    |> record()
    |> Map.merge(%{
      "points" => %{"far" => [x + 40, y, z]},
      "waves" => [[[@attacker, 1, "far"]], [[@attacker, 1]]]
    })
  end

  # A stun or a root that does no damage, as it lands from a spell.
  defp crowd_control(zone, unit, caster, cc_state, ms) do
    aura = %{
      effect_unique_id: System.unique_integer([:positive]),
      effect_id: 1,
      spell4_id: 30_436,
      type: 17,
      cc_state: cc_state,
      caster_guid: caster,
      cast_id: 1,
      duration: ms
    }

    now = System.monotonic_time(:millisecond)
    change(zone, &Creatures.apply_aura(&1, unit, aura, now, fn _ -> true end))
  end

  # One of the defenders dies of what the attackers did to it.
  defp fall(zone, unit) do
    signal(zone, {:fall, unit})

    assert eventually(
             fn -> unit not in for(d <- defenders(zone), do: d.entity.guid) end,
             @patience
           )
  end

  defp living_attackers(zone),
    do: for(c <- creatures_of(zone, @attacker, @place, 60.0), c.entity.health > 0, do: c)

  defp record(defenders \\ %{}) do
    {x, y, z} = @place

    %{
      "objective_id" => @step,
      "quest_id" => @quest,
      "name" => "test",
      "place" => [x, y, z],
      "start" => %{"on" => "use", "creature_id" => @unit},
      "clear_pause_ms" => 1_000,
      "waves" => [[[@attacker, 1]], [[@attacker, 1]]],
      "defenders" =>
        Map.merge(
          %{
            "creature_id" => @defender,
            "at" => [[x + 3, y, z], [x - 3, y, z + 2], [x - 3, y, z - 2]],
            "cast" => %{"spell" => @spell, "after_ms" => 500}
          },
          defenders
        )
    }
  end

  # The player at the place, on the step, and the unit that starts it.
  defp ready(zone, id) do
    guid = on_step(zone, id)
    signal(zone, {:spawn, @unit, @unit_at})

    [point] =
      eventually(
        fn ->
          match?([_], creatures_of(zone, @unit, @unit_at, 1.0)) and
            creatures_of(zone, @unit, @unit_at, 1.0)
        end,
        @patience
      )

    {guid, point.entity.guid}
  end

  defp on_step(zone, id) do
    MemoryStore.save_quest(id, %{
      id: @quest,
      state: 1,
      flags: 2,
      objectives: [0, 0, 0, 0, 0],
      checklist: %{},
      reset: nil
    })

    {x, y, z} = @place

    guid =
      enter(zone, connection(),
        id: id,
        position: {x + 6.0, y, z + 6.0},
        character: [level: 47],
        health: 5_000_000
      )

    :ok = BezgelorWorld.GodMode.set(guid, true)
    on_exit(fn -> BezgelorWorld.GodMode.set(guid, false) end)
    guid
  end

  defp run(zone, record, guid) do
    signal(zone, {:run, QuestHoldouts.from_record(record), [guid]})
    assert eventually(fn -> script(zone, "PathHoldout") end, @patience)
  end

  defp reload({world, instance}),
    do: send(GenServer.whereis(Instance.via_tuple(world, instance)), :scripts_reloaded)

  defp signal(zone, name) do
    [%{id: starter}] = for s <- script_list(zone), s.name == "DefendersTestStarter", do: s
    Instance.scripts(zone, {:trigger, starter, :on_signal, [name, nil]})
  end

  # Both waves come and die (the second 1 s after the first is dead, the record's pause).
  defp win(zone, guid) do
    for _wave <- [0, 1] do
      attackers =
        eventually(
          fn ->
            living =
              for c <- creatures_of(zone, @attacker, @place, 30.0), c.entity.health > 0, do: c

            living != [] and living
          end,
          @patience
        )

      assert attackers
      for c <- attackers, do: damage(zone, c.entity.guid, guid, 100_000_000)
    end
  end

  defp defenders(zone, range \\ 10.0),
    do: for(c <- creatures_of(zone, @defender, @place, range), c.entity.health > 0, do: c)

  defp await_defenders(zone, count) do
    assert eventually(fn -> length(defenders(zone)) == count end, @patience),
           inspect(defenders(zone))

    defenders(zone)
  end

  defp objectives(id),
    do: Enum.find_value(MemoryStore.load(id), &(&1.id == @quest && &1.objectives))

  defp ending do
    r = PacketReader.new(await_packet(:server_path_soldier_holdout_end, @patience))
    {:ok, event, r} = PacketReader.read_bits(r, 14)
    {:ok, reason, _} = PacketReader.read_bits(r, 32)
    {event, reason}
  end

  # The first status sent with a wave.
  defp status_of_a_wave do
    case status(await_packet(:server_path_soldier_holdout_status, @patience)) do
      %{wave: 0xFFFFFFFF} -> status_of_a_wave()
      status -> status
    end
  end

  # The first status that names some of them (the one sent as the run starts comes before they are there).
  defp window do
    case status(await_packet(:server_path_soldier_holdout_status, @patience)) do
      %{units: []} -> window()
      status -> status
    end
  end

  defp status(data) do
    r = PacketReader.new(data)
    {:ok, @event, r} = PacketReader.read_bits(r, 14)
    {:ok, count, r} = PacketReader.read_bits(r, 32)

    {units, r} =
      Enum.map_reduce(List.duplicate(nil, count), r, fn _, r ->
        {:ok, unit, r} = PacketReader.read_bits(r, 32)
        {:ok, _value, r} = PacketReader.read_bits(r, 32)
        {unit, r}
      end)

    {:ok, _beacon, r} = PacketReader.read_bits(r, 32)
    {:ok, _boss, r} = PacketReader.read_bits(r, 1)
    {:ok, mode, r} = PacketReader.read_bits(r, 32)
    {:ok, clock, r} = PacketReader.read_bits(r, 32)
    {:ok, wave, _} = PacketReader.read_bits(r, 32)
    %{units: units, mode: mode, wave: wave, clock: clock}
  end

  # {caster, primary target} of a ServerSpellStart
  defp spell_start(data) do
    r = PacketReader.new(data)
    {:ok, _cast, r} = PacketReader.read_uint32(r)
    {:ok, _spell, r} = PacketReader.read_bits(r, 18)
    {:ok, _root, r} = PacketReader.read_bits(r, 18)
    {:ok, _parent, r} = PacketReader.read_bits(r, 18)
    {:ok, caster, r} = PacketReader.read_uint32(r)
    {:ok, _, r} = PacketReader.read_uint16(r)
    {:ok, target, _} = PacketReader.read_uint32(r)
    {caster, target}
  end

  defp facing({x, _, z}, {lx, _, lz}), do: :math.atan2(-(lx - x), -(lz - z))
  defp angle(a), do: :math.atan2(:math.sin(a), :math.cos(a))
  defp flat({x1, _, z1}, {x2, _, z2}), do: :math.sqrt((x1 - x2) ** 2 + (z1 - z2) ** 2)

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) ** 2 + (y1 - y2) ** 2 + (z1 - z2) ** 2)
end
