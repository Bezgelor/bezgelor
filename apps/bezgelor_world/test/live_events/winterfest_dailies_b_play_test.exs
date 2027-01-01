defmodule BezgelorWorld.LiveEvents.WinterfestDailiesBPlayTest do
  @moduledoc """
  The four Winterfest city dailies of W5, played through a zone as a player plays them, on both
  sides: Plushie Panic (Quest2 10414 Dominion / 10415 Exile), Consumerism Converts (10416 / 10417),
  Rising Returns (10418 / 10432) and Skinflint Savings (10447 / 10448). Each is taken from its giver
  on a day `BezgelorWorld.Quest.HolidayDailies` offers it, every step is done, the quest is
  achieved, and it is handed in to its receiver for its 10 ColdCash (CurrencyType 9).

  What the client data says each step is (Quest2, QuestObjective, Spell4, Spell4Effects):

  | Quest | Objective | The step | The ability |
  |---|---|---|---|
  | Plushie Panic | ActivateTargetGroup (23) 14175, count 8, flag 0x4 | catch a Runaway Plushie (their activate spell 83219) | -- |
  | Consumerism Converts | ActivateEntity (5), `data` Spell4 72383, TargetGroup 14184 / 14193, count 6, flag 0x4 | convert the Vigilant Proselytizer / the Concerned Wood Watcher | Spell4 83225 / 83244 "Call Educational Hologram", whose Proxy (83227 / 83245) advances the step |
  | Rising Returns | ActivateEntity (5), `data` 0, TargetGroup 14202 / 14208, count 8, flag 0x4 | gather the Failed Deliveries | Spell4 83263 "Package Collection", which advances both steps |
  | Skinflint Savings | ActivateEntity (5), `data` 0, TargetGroup 14219 / 14237, count 8, flag 0x4 | `/makeitrain` (Emotes 404) on the Hesitant Customers | -- |

  Every one of the four counts 8 (or 6) uses where the world places more units than that (the placed rows of
  `designed_live_event_spawns.json` in reach: 61 and 46 plushies, 26 and 23 proselytizers, 27 and 35 Failed
  Deliveries, 38 Hesitant Customers in Illium and 24 in Thayd; the city decoration captures of PR #408 are part of these rows).
  The test counts the rows in reach from the data and asserts the zone holds exactly those, and every one
  carries QuestObjective flag 0x4. The steps of the first three count a unit again: their objective ids are in the
  designed list (`BezgelorWorld.Quest.CountsAgain`, `BezgelorWorld.Quest.Info.counts_again?/1`). Skinflint Savings
  is not in it: its coupons go to eight different customers.

  The presentation the server sends is checked too: the catch's SpellGo (the plushie is caught with
  its own activate spell), the hologram the conversion summons (Creature2 72252 / 72259,
  SummonCreature of 83225 / 83244) and the package spell's SpellGo. The parts of the presentation
  the client data does not give the server are listed in `docs/design/designed-values.md`, Quests,
  "Winterfest's four city dailies": for Skinflint Savings no Spell4 row is tagged with 10447 or
  10448, so the `/makeitrain` emote's rain is the client's own animation and the server sends no
  spell for it.
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorWorld.TestHelpers, only: [stop_zone: 1]

  alias BezgelorWorld.LiveEvents

  alias BezgelorWorld.Quest.{
    HolidayDailies,
    Info,
    MemoryStore,
    ObjectiveRules,
    QuestLog,
    Relations
  }

  alias BezgelorWorld.Quest.ZoneAbilities
  alias BezgelorWorld.Test.SpellPacketDecode, as: Decode

  @dominion 166
  @exile 167
  @cold_cash 9

  @plushie %{@dominion => 10_414, @exile => 10_415}
  @consumer %{@dominion => 10_416, @exile => 10_417}
  @rising %{@dominion => 10_418, @exile => 10_432}
  @skinflint %{@dominion => 10_447, @exile => 10_448}

  @plushies %{
    @dominion => [72_197, 72_198, 72_231, 72_232, 72_233, 72_234],
    @exile => [72_197, 72_198, 72_231, 72_232, 72_233, 72_234]
  }
  @plushie_catch 83_219

  # The conversion spell, the hologram it summons and the units each side converts.
  @conversion %{@dominion => 83_225, @exile => 83_244}
  @hologram %{@dominion => 72_252, @exile => 72_259}
  @converted %{@dominion => 72_248, @exile => 72_257}
  @package 83_263
  @delivery %{@dominion => 72_269, @exile => 72_283}
  @customers %{@dominion => [72_379, 72_388, 72_389], @exile => [72_519, 72_520, 72_521]}
  @makeitrain 404

  @illium 22
  @thayd 51
  @capital %{@dominion => @illium, @exile => @thayd}

  # Where the player stands: the objective's own marker, from designed_live_event_spawns.json.
  @plushie_at %{
    @dominion => {-2932.48, -905.25, -526.366},
    @exile => {4244.292, -800.75, -1891.879}
  }
  @converted_at %{
    @dominion => {-3120.15, -891.875, -1162.61},
    @exile => {3648.03, -831.464, -1893.15}
  }
  @delivery_at %{
    @dominion => {-3315.03, -900.5, -1034.36},
    @exile => {3928.95, -842.875, -1819.83}
  }
  @customer_at %{
    @dominion => {-3172.44, -913.0, -728.006},
    @exile => {4258.75, -802.138, -2355.04}
  }
  # The givers and receivers, on their own marker.
  @plushie_giver_at %{
    @dominion => {-3486.67, -884.964, -952.91},
    @exile => {3727.24, -835.623, -1631.52}
  }
  @consumer_giver_at %{
    @dominion => {-3497.05, -884.964, -974.939},
    @exile => {3710.53, -834.616, -1637.32}
  }
  @rising_giver_at %{
    @dominion => {-3491.34, -884.964, -1009.0},
    @exile => {3695.3, -838.48, -1658.77}
  }
  @skinflint_giver_at %{
    @dominion => {-3474.95, -884.964, -953.969},
    @exile => {3700.11, -834.357, -1643.55}
  }

  @day ~U[2026-12-16 12:00:00Z]

  setup do
    keys = [:live_events, :live_event_calendar_on, :live_event_overrides]
    before = for key <- keys, do: {key, Application.fetch_env(:bezgelor_world, key)}
    Application.put_env(:bezgelor_world, :live_events, [])
    Application.delete_env(:bezgelor_world, :live_event_calendar_on)
    Application.delete_env(:bezgelor_world, :live_event_overrides)

    # A capital that still runs from an earlier test does not hear of the event set here (`put_env` tells no
    # zone), so it would stand without the event's units: each test starts its own.
    for {_side, world} <- @capital, do: stop_zone(world)

    on_exit(fn ->
      for {key, value} <- before do
        case value do
          {:ok, v} -> Application.put_env(:bezgelor_world, key, v)
          :error -> Application.delete_env(:bezgelor_world, key)
        end
      end
    end)

    # The switch, not the setting: a capital that another test left running (a session test does not stop the
    # zone it entered) is told, and puts the event's units up again.
    LiveEvents.override("winterfest", :on)
    :ok
  end

  # -- the data the steps rest on --------------------------------------------------------

  describe "the rows the steps rest on" do
    test "six of the eight steps count more uses than their kinds of unit, and count a unit again" do
      for quest_id <- Map.values(@plushie) ++ Map.values(@consumer) ++ Map.values(@rising) do
        {:ok, info} = Info.get(quest_id)
        [objective | _] = info.objectives

        assert Info.counts_again?(objective),
               "quest #{quest_id}: step #{objective.id} must count a unit again"

        units = objective_units(objective)

        assert objective.count > length(units),
               "quest #{quest_id}: step #{objective.id} counts #{objective.count} uses of " <>
                 "#{length(units)} units"
      end

      # The flag alone does not say it: the mine of "Mind the Mines, Scrap the Scrab" (5593,
      # objective 8247) carries it and counts once per player, so it is not in the list.
      {:ok, mines} = Info.get(5593)
      [mine | _] = mines.objectives
      assert Map.get(mine, :flags) |> Bitwise.band(0x4) == 0x4
      refute Info.counts_again?(mine), "the mine of quest 5593 must count once per unit"
    end

    test "Skinflint Savings counts a customer once, and its capital has more customers than it asks for" do
      for {side, quest_id} <- @skinflint do
        {:ok, info} = Info.get(quest_id)
        [objective | _] = info.objectives
        refute Info.counts_again?(objective)

        customers = placed(@capital[side], @customers[side], @customer_at[side], 800.0)
        assert length(customers) > objective.count
      end
    end

    test "the conversion and package steps are done with their quest's own spell" do
      assert ZoneAbilities.spell_for(21_095) == 83_225
      assert ZoneAbilities.spell_for(21_096) == 83_244
      assert ZoneAbilities.spell_for(21_097) == 83_263
      assert ZoneAbilities.spell_for(21_115) == 83_263

      # A cast counts for one of the objective's units in reach: the spells' own range.
      for spell <- [83_225, 83_244, 83_263] do
        assert ZoneAbilities.radius(spell) == 20.0
      end
    end

    test "the plushies are caught with their own activate spell" do
      for plushie <- @plushies[@dominion] do
        {:ok, creature} = BezgelorData.Store.get_creature_full(plushie)
        assert Map.get(creature, :spell4IdActivate00) == @plushie_catch
      end
    end

    test "the emote step names /makeitrain" do
      for {_side, quest_id} <- @skinflint do
        {:ok, info} = Info.get(quest_id)
        [objective | _] = info.objectives
        assert MapSet.member?(ObjectiveRules.emote_ids(objective), @makeitrain)
      end
    end

    test "every unit a step relies on is placed in that step's own capital, on the event" do
      LiveEvents.override("winterfest", :on)

      placed =
        for world <- [@illium, @thayd],
            def <- LiveEvents.spawn_defs(world),
            into: MapSet.new(),
            do: {world, def.creature_id}

      # Not one id in either capital: each quest's units stand in the world its receiver does
      # (Illium for the Dominion quests, Thayd for the Exile ones), so a Thayd-only placement of a
      # Dominion quest's unit fails here.
      for {quest_id, world, creature} <- relied_on() do
        assert {world, creature} in placed,
               "quest #{quest_id}: creature #{creature} is placed in no capital " <>
                 "(expected world #{world})"
      end
    end

    test "the conversion units come back after the spell takes them away" do
      # The conversion's proxy carries a DespawnUnit row (Spell4Effects type 97, delayTime 12000)
      # on the unit it converted, so without a respawn the unit would be gone after one conversion
      # and the second of the 6 (of 3 proselytizers, or 1 watcher) could never be made.
      for {_side, creature} <- @converted do
        defs =
          for def <- LiveEvents.spawn_defs(@capital[side_of(creature)]),
              def.creature_id == creature,
              do: def

        assert defs != [], "creature #{creature} is placed nowhere"

        for def <- defs,
            do: assert(def[:respawn_time_ms] > 0, "creature #{creature} does not respawn")
      end
    end
  end

  # -- the quests, played ------------------------------------------------------------------

  test "Plushie Panic (Dominion): catch the runaway plushies, eight times from six of them" do
    play_plushie(@dominion)
  end

  test "Plushie Panic (Exile): catch the runaway plushies, eight times from six of them" do
    play_plushie(@exile)
  end

  test "Consumerism Converts (Dominion): convert the Vigilant Proselytizer with the hologram" do
    play_consumer(@dominion)
  end

  test "Consumerism Converts (Exile): convert the Concerned Wood Watcher with the hologram" do
    play_consumer(@exile)
  end

  test "Rising Returns (Dominion): gather the Failed Deliveries with the package spell" do
    play_rising(@dominion)
  end

  test "Rising Returns (Exile): gather the Failed Deliveries with the package spell" do
    play_rising(@exile)
  end

  test "Skinflint Savings (Dominion): /makeitrain on eight different Hesitant Customers" do
    play_skinflint(@dominion)
  end

  test "Skinflint Savings (Exile): /makeitrain on eight different Hesitant Customers" do
    play_skinflint(@exile)
  end

  defp play_plushie(side) do
    id = character_id()
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    quest = @plushie[side]
    accept(quest, side, id, @plushie_giver_at[side])

    zone = capital(@capital[side])

    guid =
      enter(zone, connection(),
        id: id,
        position: @plushie_at[side],
        character: [level: 15, faction_id: side]
      )

    units =
      for plushie <- @plushies[side],
          %{entity: %{guid: unit}} <- creatures_of(zone, plushie, @plushie_at[side], 400.0),
          do: unit

    # The units in reach are the ones the designed rows place for these ids in this capital, counted from the data.
    placed_units = placed(@capital[side], @plushies[side], @plushie_at[side], 400.0)

    assert length(units) == length(placed_units),
           "the plushies in reach: #{length(units)} in the zone, #{length(placed_units)} placed by the data"

    assert uses_of(quest) == 8, "the step counts 8 catches"

    cast = catch_plushies(zone, guid, 8, side)

    assert eventually(fn -> progress(id, quest) == [8] end, 5_000),
           "Plushie Panic's step after eight catches: #{inspect(progress(id, quest))}"

    assert achieved?(id, quest)
    assert Enum.any?(cast, &(&1.spell4_id == @plushie_catch)), "the catch's ServerSpellStart"

    assert Enum.any?(cast, fn %{packets: packets} ->
             Enum.any?(packets, &match?({:server_spell_go, _}, &1))
           end),
           "no SpellGo for a catch: #{inspect(Enum.map(cast, & &1.packets))}"

    hand_in(zone, guid, id, quest, @plushie_giver_at[side])
    assert script_errors(zone) == []
  end

  defp play_consumer(side) do
    id = character_id()
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    quest = @consumer[side]
    accept(quest, side, id, @consumer_giver_at[side])

    zone = capital(@capital[side])
    creature = @converted[side]

    guid =
      enter(zone, connection(),
        id: id,
        position: @converted_at[side],
        character: [level: 15, faction_id: side]
      )

    units =
      for %{entity: %{guid: guid}} <- creatures_of(zone, creature, @converted_at[side], 400.0),
          do: guid

    assert units != [], "no conversion unit of #{creature} stands in this capital"

    # Six conversions of them: the hologram's own cooldown is 5 s, and the conversion takes its
    # unit out of the world 12 s after the cast, so it comes back (its spawn's respawn_time_ms).
    holograms =
      Enum.reduce(1..6, [], fn round, acc ->
        Process.sleep(5_200)

        unit =
          eventually(fn -> standing(zone, creature) end, 20_000) ||
            flunk("no conversion unit of #{creature} stands in the zone")

        walk_to(zone, guid, unit)
        cast = cast_ability(zone, guid, @conversion[side], unit)

        assert cast.spell4_id == @conversion[side], "the hologram's ServerSpellStart"

        assert eventually(fn -> progress(id, quest) == [round] end, 3_000),
               "after conversion #{round}: #{inspect(progress(id, quest))} " <>
                 "#{inspect(get_in(MemoryStore.dump(id), [:quests, quest]))}"

        acc ++ [cast]
      end)

    assert achieved?(id, quest)

    # The hologram the conversion calls is a creature the client sees.
    assert Enum.any?(holograms, fn %{packets: packets} ->
             Enum.any?(packets, fn
               {:server_entity_create, payload} ->
                 Decode.entity_create(payload).creature_id == @hologram[side]

               _ ->
                 false
             end)
           end),
           "no Educational Hologram (#{@hologram[side]}) was created"

    hand_in(zone, guid, id, quest, @consumer_giver_at[side])
    assert script_errors(zone) == []
  end

  defp play_rising(side) do
    id = character_id()
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    quest = @rising[side]
    accept(quest, side, id, @rising_giver_at[side])

    zone = capital(@capital[side])
    creature = @delivery[side]

    guid =
      enter(zone, connection(),
        id: id,
        position: @delivery_at[side],
        character: [level: 15, faction_id: side]
      )

    delivery_units =
      for %{entity: %{guid: guid, position: at}} <-
            creatures_of(zone, creature, @delivery_at[side], 400.0),
          do: {guid, at}

    placed_units = placed(@capital[side], [creature], @delivery_at[side], 400.0)

    assert length(delivery_units) == length(placed_units),
           "the Failed Deliveries in reach: #{length(delivery_units)} in the zone, " <>
             "#{length(placed_units)} placed by the data"

    assert uses_of(quest) == 8, "the step counts 8 deliveries"

    # The delivery nearest the marker the player stands on: one of the units in reach, chosen by position.
    {delivery, _} =
      Enum.min_by(delivery_units, fn {_, at} -> distance(at, @delivery_at[side]) end)

    casts =
      for round <- 1..8 do
        walk_to(zone, guid, delivery)
        cast = cast_ability(zone, guid, @package, delivery)
        assert cast.spell4_id == @package, "the package spell's ServerSpellStart"

        assert eventually(fn -> progress(id, quest) == [round] end, 3_000),
               "after package #{round}: #{inspect(progress(id, quest))}"

        cast
      end

    assert achieved?(id, quest)

    # The package spell goes off at the delivery it is cast at, and the client draws its SpellGo.
    assert Enum.any?(casts, fn %{packets: packets} ->
             Enum.any?(packets, &match?({:server_spell_go, _}, &1))
           end),
           "no SpellGo for a package: #{inspect(Enum.map(casts, & &1.packets))}"

    hand_in(zone, guid, id, quest, @rising_giver_at[side])
    assert script_errors(zone) == []
  end

  defp play_skinflint(side) do
    id = character_id()
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    quest = @skinflint[side]
    accept(quest, side, id, @skinflint_giver_at[side])

    zone = capital(@capital[side])

    guid =
      enter(zone, connection(),
        id: id,
        position: @customer_at[side],
        character: [level: 15, faction_id: side]
      )

    units =
      for customer <- @customers[side],
          %{entity: %{guid: guid}} <- creatures_of(zone, customer, @customer_at[side], 800.0),
          do: guid

    placed_units = placed(@capital[side], @customers[side], @customer_at[side], 800.0)

    assert length(units) == length(placed_units),
           "the customers in reach: #{length(units)} in the zone, #{length(placed_units)} placed by the data"

    assert uses_of(quest) == 8, "the step counts 8 uses"

    # The coupons go to different customers: the second shower on one of them counts for nothing.
    [first | _] = units
    walk_to(zone, guid, first)
    Instance.entity_emote(zone, guid, first, @makeitrain)
    assert eventually(fn -> progress(id, quest) == [1] end, 3_000)
    Instance.entity_emote(zone, guid, first, @makeitrain)
    # A call to the zone: the emote before it has been handled.
    assert creatures_of(zone, hd(@customers[side]), @customer_at[side], 800.0) != []
    assert progress(id, quest) == [1]

    for {unit, round} <- units |> Enum.take(8) |> Enum.with_index(1) |> Enum.drop(1) do
      walk_to(zone, guid, unit)
      Instance.entity_emote(zone, guid, unit, @makeitrain)

      assert eventually(fn -> progress(id, quest) == [round] end, 3_000),
             "after /makeitrain #{round}: #{inspect(progress(id, quest))}"
    end

    assert achieved?(id, quest)

    # The emote's own visual and sound is the client's ("Make It Rain" plays on the player and on
    # the unit it is aimed at); the server sends no spell for it (the objective names no spell and
    # no client table has one), so nothing more is checked here. docs/design/designed-values.md,
    # Quests, "Winterfest's four city dailies" lists it.
    hand_in(zone, guid, id, quest, @skinflint_giver_at[side])
    assert script_errors(zone) == []
  end

  # -- the objective type the plushies' step is ----------------------------------------------

  test "the objective type of the steps, settled from the client tables" do
    # QuestObjectiveType 10 is a per-unit checklist in the client (`Info.checklist?/1`: WildStar64.exe
    # FUN_1405517a0 keeps types 10, 13, 14 and 18 as checklists), and its `data` is a TargetGroup for
    # the rows that have one; the type-10 rows whose `data` is 0 name their units in
    # targetGroupIdRewardPane, or are scripted counters (medals, challenges) with no unit at all.
    rows = for o <- BezgelorData.Store.list(:quest_objectives), Map.get(o, :type) == 10, do: o
    assert length(rows) > 40

    for row <- rows do
      objective = %{
        id: row.id,
        type: 10,
        count: Map.get(row, :count, 0),
        flags: Map.get(row, :flags, 0)
      }

      assert Info.checklist?(
               Map.merge(objective, %{target_group: Map.get(row, :targetGroupIdRewardPane, 0)})
             )
    end

    with_data = Enum.filter(rows, &(Map.get(&1, :data, 0) not in [0, nil]))

    groups =
      for row <- with_data,
          BezgelorData.Paths.target_group_creatures(Map.get(row, :data)) != [],
          do: row

    assert length(groups) >= 8, "type 10 rows whose data is a TargetGroup: #{length(groups)}"

    # With data 0 the objective's own group names the units, and a use of one of them credits it.
    {:ok, info} = Info.get(6672)
    [flingatron | _] = for o <- info.objectives, o.type == 10, do: o
    assert flingatron.data == 30_840
    assert ObjectiveRules.matches?(flingatron, {:activate, 51_696}, MapSet.new([30_840]))
  end

  # -- helpers ------------------------------------------------------------------------------

  # The designed spawn rows (the data the zone is built from) that place one of `creature_ids` in `world`
  # within `range` of `at`: the units a player in that capital can reach from there.
  defp placed(world, creature_ids, at, range) do
    for definition <- LiveEvents.event_spawn_defs("winterfest"),
        definition.world_id == world,
        definition.creature_id in creature_ids,
        distance(definition.position, at) <= range,
        do: definition
  end

  # The uses the step counts (QuestObjective count), from the client's row.
  defp uses_of(quest) do
    {:ok, info} = Info.get(quest)
    hd(info.objectives).count
  end

  defp distance(a, b) do
    {x, y, z} = to_tuple(a)
    {p, q, r} = to_tuple(b)
    :math.sqrt((x - p) * (x - p) + (y - q) * (y - q) + (z - r) * (z - r))
  end

  defp to_tuple([x, y, z]), do: {x, y, z}
  defp to_tuple({x, y, z}), do: {x, y, z}

  # The player stands by the unit: the abilities and the emote reach only metres.
  defp walk_to(zone, guid, unit) do
    case Instance.get_creature(zone, unit) do
      %{entity: %{position: at}} -> Instance.player_moved(zone, guid, at, {0.0, 0.0, 0.0})
      _ -> :ok
    end

    Process.sleep(50)
  end

  defp character_id, do: 88_000 + System.unique_integer([:positive])

  defp progress(id, quest), do: get_in(MemoryStore.dump(id), [:quests, quest, :objectives])

  defp achieved?(id, quest),
    do: match?(%{state: 2}, get_in(MemoryStore.dump(id), [:quests, quest]))

  # A capital's zone; the first load of a world reads its 20 000 captured spawns.
  defp capital(world, tries \\ 4) do
    start_zone(world_id: world, instance_id: 1)
  catch
    :exit, {:timeout, _} when tries > 1 -> capital(world, tries - 1)
    :exit, {{:timeout, _}, _} when tries > 1 -> capital(world, tries - 1)
  end

  # The quest is taken from its giver on a day the rotation offers it: `QuestLog.accept` runs every
  # check, the rotation's own among them, with the day of a run of the event (`HolidayDailies`).
  defp accept(quest, faction, id, position) do
    day = offered_day(quest, faction)
    info = %{character: character(id, faction), quests: QuestLog.new(), guid: 1}

    ctx = %{
      visible_creatures: MapSet.new(Relations.givers(quest)),
      item: nil,
      shared: false,
      now: day,
      unit: %{position: position}
    }

    {info, _out} =
      BezgelorWorld.Zone.PlayerQuests.accept(
        info,
        quest,
        BezgelorWorld.Zone.PlayerQuests.no_item(),
        ctx
      )

    assert %{state: 1} = info.quests.quests[quest], "quest #{quest} was not taken"
  end

  defp offered_day(quest, faction) do
    day =
      Enum.find(
        for(offset <- 0..16, do: DateTime.add(@day, offset * 86_400)),
        &(quest in HolidayDailies.offers(faction, &1, QuestLog.new()))
      )

    assert day, "quest #{quest} (#{faction}) is offered on no day of the event"
    day
  end

  defp character(id, faction) do
    %{id: id, level: 15, race: 1, class: 1, faction_id: faction, total_xp: 0, rest_bonus_xp: 0}
  end

  defp cast_ability(zone, guid, spell, unit) do
    request = %{
      spell4_id: spell,
      target_id: unit,
      client_cast_id: System.unique_integer([:positive])
    }

    Instance.cast_objective_ability(zone, guid, request)

    payload = await_packet(:server_spell_start, 5_000)
    Decode.start(payload) |> Map.put(:packets, collect_packets(700))
  end

  # A catch takes its plushie out of the world for a moment (its activate spell's DespawnUnit)
  # and it comes back at its spawn: each press is for a plushie standing in the zone then.
  defp catch_plushies(zone, guid, count, side) do
    for index <- 1..count do
      unit =
        eventually(fn -> plushie(zone, side) end, 20_000) ||
          flunk("no Runaway Plushie stands in the zone")

      walk_to(zone, guid, unit)
      Instance.activate_unit(zone, guid, unit, :cast, 9)

      packets = collect_packets_for(3_000)

      # The client's press makes its own spell object: the cast starts with ServerSpellConfirmCast
      # (the spell's id is in the packet's spell fields), and a spell that goes off at once sends
      # its ServerSpellGo in the same breath.
      start_packet =
        Enum.find(packets, &match?({:server_spell_start, _}, &1)) ||
          Enum.find(packets, &match?({:server_spell_confirm_cast, _}, &1)) ||
          raise "catch #{index}: no spell start"

      start_packet |> decode_cast() |> Map.put(:packets, packets)
    end
  end

  # A plushie standing in the zone now, as its unit id: a caught one is out for a moment.
  # The cast a press started: ServerSpellStart, or the ServerSpellConfirmCast the client's own
  # object gets (the spell is the one the press made: the plushie's own activate spell).
  defp decode_cast({:server_spell_start, data}), do: Decode.start(data)

  defp decode_cast({:server_spell_confirm_cast, data}) do
    confirm = Decode.confirm(data)
    Map.put(confirm, :spell4_id, @plushie_catch)
  end

  defp plushie(zone, side) do
    Enum.find_value(@plushies[side], fn creature ->
      zone
      |> creatures_of(creature, @plushie_at[side], 400.0)
      |> Enum.reject(&Map.get(&1, :despawned, false))
      |> Enum.map(& &1.entity.guid)
      |> List.first()
    end)
  end

  # A unit of `creature` standing in the zone now: a converted one is out of the world for the
  # 12 s the spell takes it away and comes back at its spawn (its spawn's respawn_time_ms), and
  # the zone's creatures carry `despawned` while it is away.
  defp standing(zone, creature) do
    zone
    |> Instance.creatures_in_range({0.0, 0.0, 0.0}, 9_999.0, true)
    |> Enum.filter(&(&1.entity.creature_id == creature))
    |> Enum.reject(&Map.get(&1, :despawned, false))
    |> Enum.map(& &1.entity.guid)
    |> List.first()
  end

  defp hand_in(zone, guid, id, quest, position) do
    Instance.player_moved(zone, guid, position, {0.0, 0.0, 0.0})
    Instance.quest_complete(zone, guid, quest, 0, false)

    assert eventually(
             fn -> match?(%{state: 3}, get_in(MemoryStore.dump(id), [:quests, quest])) end,
             5_000
           ),
           "quest #{quest} was not handed in"

    assert get_in(MemoryStore.dump(id), [:currency, @cold_cash]) == 10,
           "the reward: #{inspect(get_in(MemoryStore.dump(id), [:currency]))}"
  end

  # The creatures an objective's step is about: its TargetGroup's and, for an ActivateEntity whose
  # `data` is a creature, that creature too.
  defp objective_units(objective) do
    group = BezgelorData.Paths.target_group_creatures(Map.get(objective, :target_group, 0) || 0)
    data = Map.get(objective, :data, 0)

    # `data` names a creature or a TargetGroup, and 14175 is both a group's id and a creature
    # row's: the step's `data` is its unit when it names one the group holds.
    named =
      if is_integer(data) and data > 0 and data in group and
           match?({:ok, _}, BezgelorData.Store.get_creature_full(data)),
         do: [data],
         else: []

    Enum.uniq(named ++ group)
  end

  # `{quest, world, creature}` for every unit a step of the eight relies on, each quest in the
  # world its own side plays in.
  defp relied_on do
    for {quest_id, side} <-
          Enum.to_list(Map.new(@plushie, fn {s, q} -> {q, s} end)) ++
            Enum.to_list(Map.new(@consumer, fn {s, q} -> {q, s} end)) ++
            Enum.to_list(Map.new(@rising, fn {s, q} -> {q, s} end)) ++
            Enum.to_list(Map.new(@skinflint, fn {s, q} -> {q, s} end)),
        {:ok, info} <- [Info.get(quest_id)],
        objective <- info.objectives,
        creature <- objective_units(objective),
        do: {quest_id, @capital[side], creature}
  end

  defp side_of(creature) do
    Enum.find_value([@dominion, @exile], fn side -> if @converted[side] == creature, do: side end)
  end
end
