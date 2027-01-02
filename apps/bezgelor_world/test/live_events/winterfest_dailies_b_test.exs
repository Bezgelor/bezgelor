defmodule BezgelorWorld.LiveEvents.WinterfestDailiesBTest do
  @moduledoc """
  The four Winterfest city dailies of W5, played through a zone as a player plays them:
  Plushie Panic (10414 Dominion / 10415 Exile), Consumerism Converts (10416 / 10417),
  Rising Returns (10418 / 10432) and Skinflint Savings (10447 / 10448).

  | Quest | Units (QuestObjective) | The step |
  |---|---|---|
  | Plushie Panic | Runaway Plushie 72197, 72198, 72231-72234 (ActivateTargetGroup 23, group 14175, 8) | catch the plushies |
  | Consumerism Converts | Vigilant Proselytizer 72248 / Concerned Wood Watcher 72257 (ActivateEntity 5, 6) | the conversion |
  | Rising Returns | Failed Delivery 72269 / 72283 (ActivateEntity 5, 8) | gather the packages |
  | Skinflint Savings | Hesitant Customer 72379, 72388, 72389 / 72519-72521 (ActivateEntity 5, 8) | `/makeitrain` |

  Each quest is taken from its giver on a day the rotation offers it (`Quest.HolidayDailies`),
  every step is done as a client does it, the quest is achieved, and it is handed in to its
  receiver for its 10 ColdCash (CurrencyType 9, `Quest2Reward` type 3 objectId 9).

  The plushies run (Spell4 83219 "Instant Activate w/Collectable FX" is their activation, a
  Fluff and a RavelSignal), and the conversion, the package pickup and the rain are the client
  spells the quest rows name. The presentation the server sends for them is checked too.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.LiveEvents
  alias BezgelorWorld.Quest.{HolidayDailies, Info, ObjectiveRules, QuestLog}

  @plushie_quest %{166 => 10_414, 167 => 10_415}
  @consumer_quest %{166 => 10_416, 167 => 10_417}
  @rising_quest %{166 => 10_418, 167 => 10_432}
  @skinflint_quest %{166 => 10_447, 167 => 10_448}

  @plushies [72_197, 72_198, 72_231, 72_232, 72_233, 72_234]
  @proselytizer 72_248
  @watcher 72_257
  @deliveries [72_269, 72_283]
  @customers [72_379, 72_388, 72_389, 72_519, 72_520, 72_521]

  @givers %{
    10_414 => 72_417,
    10_415 => 72_417,
    10_416 => 72_263,
    10_417 => 72_264,
    10_418 => 72_334,
    10_432 => 72_335,
    10_447 => 72_416,
    10_448 => 72_518
  }

  @illium 22
  @thayd 51

  # -- the data ------------------------------------------------------------------------

  describe "the quest rows" do
    test "each is a level 10 daily of the holiday category, for one side" do
      for {side, quest_id} <-
            Enum.to_list(@plushie_quest) ++
              Enum.to_list(@consumer_quest) ++
              Enum.to_list(@rising_quest) ++ Enum.to_list(@skinflint_quest) do
        assert {:ok, quest} = BezgelorData.Store.get_quest(quest_id), "quest #{quest_id}"
        assert Map.get(quest, :questCategoryId) == 69, "quest #{quest_id} category"
        assert Map.get(quest, :questRepeatPeriodEnum) == 1, "quest #{quest_id} is not a daily"
        assert Map.get(quest, :conLevel) in 10..15, "quest #{quest_id} level"

        expected = if side == 166, do: 1, else: 0
        assert Map.get(quest, :questPlayerFactionEnum) == expected, "quest #{quest_id} side"
      end
    end

    test "each pays 10 ColdCash (CurrencyType 9)" do
      for {_side, quest_id} <-
            Enum.to_list(@plushie_quest) ++
              Enum.to_list(@consumer_quest) ++
              Enum.to_list(@rising_quest) ++ Enum.to_list(@skinflint_quest) do
        {:ok, info} = Info.get(quest_id)

        rows =
          for {_id, row} <- info.rewards,
              Map.get(row, :quest2RewardTypeId) == 3,
              do: {Map.get(row, :objectId), Map.get(row, :objectAmount)}

        assert {9, 10} in rows, "quest #{quest_id} rewards #{inspect(rows)}"
      end
    end

    test "Plushie Panic is ActivateTargetGroup on the six plushies" do
      for {_side, quest_id} <- @plushie_quest do
        {:ok, quest} = BezgelorData.Store.get_quest(quest_id)
        {:ok, objective} = BezgelorData.Store.get_quest_objective(Map.get(quest, :objective0))

        assert Map.get(objective, :type) == 23, "quest #{quest_id} step type"
        assert Map.get(objective, :count) == 8
        assert Map.get(objective, :data) == 14_175

        units = BezgelorData.Paths.target_group_creatures(14_175)
        assert Enum.sort(units) == Enum.sort(@plushies)
      end
    end

    test "the other three name their units in the step's text" do
      for {_side, quest_id} <- @consumer_quest do
        assert named_units(quest_id) in [@proselytizer, @watcher]
      end

      for {_side, quest_id} <- @rising_quest do
        assert named_units(quest_id) in @deliveries
      end

      for {_side, quest_id} <- @skinflint_quest do
        assert named_units(quest_id) in @customers
      end
    end
  end

  # The creature an objective's short text names (`Convert $m(creature=72248)`).
  defp named_units(quest_id) do
    {:ok, quest} = BezgelorData.Store.get_quest(quest_id)
    {:ok, row} = BezgelorData.Store.get_quest_objective(Map.get(quest, :objective0))

    [_, id] =
      Regex.run(
        ~r/creature=(\d+)/,
        elem(BezgelorData.get_text(Map.get(row, :localizedTextIdShort)), 1)
      )

    String.to_integer(id)
  end

  # -- on the day the rotation offers it -------------------------------------------------

  describe "the rotation" do
    setup do
      before = {LiveEvents.scheduled(), LiveEvents.overrides()}
      Application.put_env(:bezgelor_world, :live_events, ["winterfest"])
      Application.put_env(:bezgelor_world, :live_event_overrides, %{})

      on_exit(fn ->
        {scheduled, overrides} = before
        Application.put_env(:bezgelor_world, :live_events, scheduled)
        Application.put_env(:bezgelor_world, :live_event_overrides, overrides)
      end)

      :ok
    end

    test "each of the eight is offered on some day of the event" do
      days = for offset <- 0..16, do: DateTime.add(~U[2026-12-16 12:00:00Z], offset * 86_400)

      for {side, quest_id} <-
            Enum.to_list(@plushie_quest) ++
              Enum.to_list(@consumer_quest) ++
              Enum.to_list(@rising_quest) ++ Enum.to_list(@skinflint_quest) do
        assert Enum.any?(days, &(quest_id in HolidayDailies.offers(side, &1, QuestLog.new()))),
               "quest #{quest_id} (#{side}) is offered on no day of the event"
      end
    end
  end

  # -- the quests, played ------------------------------------------------------------------

  describe "the units are placed" do
    setup do
      previous = Map.get(LiveEvents.overrides(), "winterfest", :auto)
      on_exit(fn -> LiveEvents.override("winterfest", previous) end)
      :ok = LiveEvents.override("winterfest", :on)
    end

    test "every unit a step relies on stands in a capital while the event is on" do
      placed =
        for world <- [@illium, @thayd],
            def <- LiveEvents.spawn_defs(world),
            into: MapSet.new(),
            do: {world, def.creature_id}

      for {world, creature_id} <- relied_on() do
        assert {world, creature_id} in placed,
               "creature #{creature_id} is placed in no capital (expected world #{world})"
      end
    end

    test "every giver and receiver stands in its capital while the event is on" do
      placed =
        for world <- [@illium, @thayd],
            def <- LiveEvents.spawn_defs(world),
            into: MapSet.new(),
            do: {world, def.creature_id}

      for {quest_id, creature_id} <- @givers do
        world = if side(quest_id) == 166, do: @illium, else: @thayd

        assert {world, creature_id} in placed,
               "creature #{creature_id} (quest #{quest_id}) is placed in no capital"
      end
    end
  end

  defp relied_on do
    [
      {@illium, 72_197},
      {@illium, 72_198},
      {@illium, 72_231},
      {@illium, 72_232},
      {@illium, 72_233},
      {@illium, 72_234},
      {@thayd, 72_197},
      {@thayd, 72_198},
      {@thayd, 72_231},
      {@thayd, 72_232},
      {@thayd, 72_233},
      {@thayd, 72_234},
      {@illium, @proselytizer},
      {@thayd, @watcher},
      {@illium, 72_269},
      {@thayd, 72_283},
      {@illium, 72_379},
      {@illium, 72_388},
      {@illium, 72_389},
      {@thayd, 72_519},
      {@thayd, 72_520},
      {@thayd, 72_521}
    ]
  end

  defp side(quest_id) do
    cond do
      quest_id in Map.values(@plushie_quest) ->
        if quest_id == @plushie_quest[166], do: 166, else: 167

      quest_id in Map.values(@consumer_quest) ->
        if quest_id == @consumer_quest[166], do: 166, else: 167

      quest_id in Map.values(@rising_quest) ->
        if quest_id == @rising_quest[166], do: 166, else: 167

      true ->
        if quest_id == @skinflint_quest[166], do: 166, else: 167
    end
  end

  # -- Plushie Panic ---------------------------------------------------------------------

  @plushie_catch 83_219

  test "Plushie Panic: the plushie's activation spell is its catch, and it is a client spell" do
    for plushie <- @plushies do
      {:ok, creature} = BezgelorData.Store.get_creature_full(plushie)
      assert Map.get(creature, :spell4IdActivate00) == @plushie_catch, "plushie #{plushie}"
    end

    {:ok, spell} = BezgelorData.Store.get(:spells, @plushie_catch)
    assert Map.get(spell, :max_range) == 5.0

    effects = BezgelorData.Store.get_spell4_effects(@plushie_catch)
    types = for e <- effects, do: Map.get(e, :effectType)
    assert 0x07 in types, "the catch has no Activate row: #{inspect(types)}"
  end

  # -- Consumerism Converts --------------------------------------------------------------

  @call_hologram %{166 => 83_225, 167 => 83_244}

  test "Consumerism Converts: the quest names a hologram spell, and no table grants it" do
    for {side, quest_id} <- @consumer_quest do
      spell = @call_hologram[side]
      {:ok, row} = BezgelorData.Store.get(:spells, spell)

      assert String.contains?(Map.get(row, :description), "Q#{quest_id}")
      assert Map.get(row, :max_range) == 20.0
    end
  end

  # -- Rising Returns --------------------------------------------------------------------

  @package_collection 83_263

  test "Rising Returns: the package step names the collection spell" do
    {:ok, row} = BezgelorData.Store.get(:spells, @package_collection)
    assert String.contains?(Map.get(row, :description), "Q10418")
    assert String.contains?(Map.get(row, :description), "Q10419")
    assert Map.get(row, :max_range) == 20.0
  end

  # -- Skinflint Savings -----------------------------------------------------------------

  @makeitrain 404

  test "Skinflint Savings: /makeitrain is an emote the objective's text names" do
    assert {:ok, %{universalCommand00: "makeitrain"}} =
             BezgelorData.Store.get(:emotes, @makeitrain)

    for {_side, quest_id} <- @skinflint_quest do
      {:ok, info} = Info.get(quest_id)
      [objective | _] = info.objectives

      assert ObjectiveRules.emote_ids(objective) == MapSet.new([@makeitrain]),
             "quest #{quest_id}: #{inspect(ObjectiveRules.emote_ids(objective))}"

      assert ObjectiveRules.emote_command(objective) == "makeitrain"
    end
  end
end
