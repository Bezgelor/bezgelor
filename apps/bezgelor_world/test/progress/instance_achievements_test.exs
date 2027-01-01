defmodule BezgelorWorld.Progress.InstanceAchievementsTest.Helper do
  @moduledoc false
  use BezgelorWorld.Script

  @impl true
  def on_signal(:spawn, {creature_id, position}, _ctx),
    do: [{:spawn, creature_id, position, tag: :boss, level: 10, faction: 219}]

  def on_signal(:event, action, _ctx), do: [action]
  def on_signal(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.Progress.InstanceAchievementsTest do
  @moduledoc """
  The scripted achievements of instances (Achievement type 12) were awarded by nothing: 5660 "Immortal: Protogames
  Academy" and 5690 "Defuse the Situation" stayed open after a run that earned them (GitHub #2371).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.{Instances, Names, Store}
  alias BezgelorData.PublicEvents, as: Data
  alias BezgelorWorld.Progress.InstanceAchievements, as: Rules
  alias BezgelorWorld.Progress.InstanceAchievementsTest.Helper
  alias BezgelorWorld.Progress.ScriptedAwards
  alias BezgelorWorld.PublicEvent
  alias BezgelorWorld.PublicEvent.Definitions
  alias BezgelorWorld.Scripts.ProtogamesAcademy

  @immortal 5660
  @immortal_prime 6222
  @cant_hold_us_back 5661
  @defuse_the_situation 5690

  @academy_world 3173
  @seek_n_slaughter 67_668
  @seek_home {-19_777.14, -946.84, -29_457.42}

  defp achievement(id) do
    {:ok, row} = Store.get_achievement(id)
    row
  end

  defp text(id), do: Names.text(achievement(id).localizedTextIdDesc) || ""

  defp all_rules,
    do:
      for(
        {event, rules} <- Rules.rules(),
        {id, difficulty, condition} <- rules,
        do: {event, id, difficulty, condition}
      )

  defp categories(id), do: category_names(achievement(id).achievementCategoryId)

  defp category_names(category) do
    case Store.get_achievement_category(category) do
      {:ok, row} ->
        [Names.text(row.localizedTextId) | category_names(row.achievementCategoryIdParent)]

      _ ->
        []
    end
  end

  describe "the rules against the client's tables" do
    test "each achievement is a scripted one, not a guild's, and has one rule (the Siege has an event for each faction)" do
      for id <- Rules.achievement_ids() do
        assert achievement(id).achievementTypeId == 12, "#{id}"
        assert Bitwise.band(achievement(id).flags, 4) == 0, "#{id} is a guild achievement"
        refute id in ScriptedAwards.achievement_ids(), "#{id} is awarded elsewhere too"
      end

      ids = for {event, id, _, _} <- all_rules(), event != 174, do: id
      assert ids == Enum.uniq(ids)
    end

    test "each objective belongs to its rule's event" do
      for {event, id, _, condition} <- all_rules(), objective = objective_of(condition) do
        assert Enum.any?(Data.template(event).objectives, &(&1.id == objective)),
               "#{id}: #{objective} is not of event #{event}"
      end
    end

    test "the difficulty is the text's or the category's" do
      for {_event, id, difficulty, _} <- all_rules() do
        said =
          cond do
            text(id) =~ "Normal difficulty" ->
              :normal

            text(id) =~ ~r/(Veteran|Prime) [Dd]ifficulty/ ->
              :veteran

            "Normal Mode" in categories(id) ->
              :normal

            "Prime Mode" in categories(id) ->
              :veteran

            true ->
              :any
          end

        assert difficulty == said, "#{id}: #{text(id)}"
      end
    end

    test "a medal's text names the medal, a run's text its time and its deaths" do
      for {_event, id, _, {:medal, tier}} <- all_rules() do
        assert text(id) =~ ~r/#{Enum.at(["Bronze", "Silver", "Gold"], tier - 1)} medal/i,
               "#{id}: #{text(id)}"
      end

      for {_event, id, _, {:run, minutes, deathless?}} <- all_rules() do
        assert text(id) =~ "no team deaths" == deathless?, "#{id}: #{text(id)}"

        said =
          with [_, m] <- Regex.run(~r/in under (\d+) minutes/, text(id)), do: String.to_integer(m)

        assert said == minutes, "#{id}: #{text(id)}"
      end
    end

    test "a rule's encounter is the boss its text names" do
      bosses =
        for i <- Instances.all(),
            e <- i["encounters"] || [],
            id <- List.wrap(e["creature_id"]) |> Enum.flat_map(&ids/1),
            into: %{},
            do: {id, {e["id"], e["name"]}}

      by_encounter =
        Enum.group_by(bosses, fn {_, {e, _}} -> e end, fn {id, {_, name}} -> {id, name} end)

      for {_event, id, _, {:objective, _, encounter}} <- all_rules() do
        assert Enum.any?(by_encounter[encounter], fn {creature, name} ->
                 text(id) =~ "creature=#{creature}" or
                   text(id) =~ String.replace(name, ~r/ \(.*\)/, "")
               end),
               "#{id} (#{encounter}): #{text(id)}"
      end
    end
  end

  defp ids(%{} = by_difficulty), do: Map.values(by_difficulty)
  defp ids(id), do: [id]

  defp objective_of({:objective, id}), do: id
  defp objective_of({:objective, id, _}), do: id
  defp objective_of(_), do: nil

  describe "a challenge with a time of its own" do
    # The client's failure time runs from the moment the objective opens, and the event fails it then: 4936 "Flameling
    # Finisher" (10 s), 2515 (135 s), 2518 (two minutes) and 2526 (25 minutes) opened with the event and were lost long
    # before their fight.
    test "no achievement's challenge is lost by the time that passed before its fight" do
      hours = 3 * 3_600_000

      lost =
        for {event_id, rules} <- Rules.rules() do
          {event, _} = PublicEvent.new(Data.template(event_id), Definitions.get(event_id), 0)
          {event, _} = PublicEvent.tick(event, hours)

          for {id, _difficulty, condition} <- rules,
              objective = objective_of(condition),
              event.objectives[objective].status == :failed,
              do: {event_id, id, objective}
        end

      assert List.flatten(lost) == []
    end

    test "Flameling Finisher is earned an hour into the run, its fifteen at once" do
      {event, _} = PublicEvent.new(Data.template(667), Definitions.get(667), 0)
      {event, _} = PublicEvent.tick(event, 3_600_000)
      {event, _} = PublicEvent.advance(event, 4936, 15, 3_600_500)
      assert event.objectives[4936].status == :succeeded
    end
  end

  describe "a run's end" do
    test "a medal awards its own achievement and those of the medals below it, on its own difficulty" do
      gold = %{
        medal: 3,
        elapsed_ms: 90 * 60_000,
        deaths: 2,
        succeeded: [],
        defeated?: fn _ -> true end
      }

      assert Rules.for_success(53, :normal, gold) == [2755, 2756, 2757]
      assert Rules.for_success(53, :veteran, gold) == [2758, 2759, 2760]
      assert Rules.for_success(53, :normal, %{gold | medal: 1}) == [2755]
      assert Rules.for_success(53, :normal, %{gold | medal: 0}) == []
    end

    test "the time and the deaths: each alone and both" do
      run = %{
        medal: 0,
        elapsed_ms: 24 * 60_000,
        deaths: 0,
        succeeded: [],
        defeated?: fn _ -> true end
      }

      assert Rules.for_success(158, :normal, run) == [4687, 4688, 4689]
      assert Rules.for_success(158, :normal, %{run | deaths: 1}) == [4687]
      assert Rules.for_success(158, :normal, %{run | elapsed_ms: 25 * 60_000}) == [4688]
      assert Rules.for_success(158, :veteran, run) == [4699, 4700, 4701]
    end

    test "a boss's challenge counts at the end, with the boss defeated; a goal as it succeeds" do
      run = %{medal: 0, elapsed_ms: 0, deaths: 0, succeeded: [2384], defeated?: &(&1 == "rayna")}
      assert Rules.for_success(166, :veteran, run) == [2727]
      assert Rules.for_success(166, :veteran, %{run | defeated?: fn _ -> false end}) == []
      assert Rules.for_success(166, :veteran, %{run | succeeded: []}) == []
      assert Rules.for_objective(166, 2384, :veteran) == []
      assert Rules.for_objective(166, 1506, :veteran) == [2733]
      assert Rules.for_objective(594, 2923, :veteran) == [5886]
    end
  end

  # -- in a zone ------------------------------------------------------------------------------------

  defp run(event, difficulty, opts) do
    zone =
      start_zone(
        world_id: Keyword.get(opts, :world_id, 965_000 + System.unique_integer([:positive])),
        instance_id: 911_000 + System.unique_integer([:positive]),
        scripts: [{:map, :all, Helper, nil} | Keyword.get(opts, :scripts, [])],
        instance: %{kind: :dungeon, owner: nil, difficulty: difficulty, defeated: []}
      )

    if opts[:start], do: signal(zone, :event, {:public_event, :start, event})
    assert eventually(fn -> public_events(zone)[event] end, 3_000), "event #{event} did not start"

    id = 9_371_000 + System.unique_integer([:positive])
    {:ok, _} = Registry.register(BezgelorWorld.Progress.Registry, id, nil)

    guid =
      enter(zone, connection(),
        id: id,
        health: 100_000,
        position: Keyword.get(opts, :position, {0.0, 0.0, 0.0})
      )

    assert eventually(fn -> public_events(zone)[event].members == 1 end, 5_000),
           "not a member of #{event}"

    {zone, guid}
  end

  defp signal(zone, name, data), do: Instance.scripts(zone, {:signal_maps, name, data})

  defp academy(difficulty, opts \\ []),
    do: run(667, difficulty, [scripts: [{:map, :all, ProtogamesAcademy, nil}]] ++ opts)

  defp finish_academy(zone) do
    signal(zone, "boss_down", %{"boss" => "wrathbone"})

    assert eventually(fn -> public_events(zone)[667].status == :success end, 5_000),
           "the event did not complete"
  end

  defp awarded(ms \\ 1_000) do
    receive do
      {:progress, {:scripted_grant, id}} -> [id | awarded(ms)]
    after
      ms -> []
    end
  end

  test "the Academy won with every challenge kept awards Immortal, Defuse the Situation and the other bosses' own" do
    {zone, _guid} = academy(0)
    refute_received {:progress, {:scripted_grant, _}}
    finish_academy(zone)
    assert Enum.sort(awarded()) == [5660, 5661, 5662, 5663, 5685, 5690, 5691, 5692]
    assert script_errors(zone) == []
  end

  test "a challenge lost does not award its achievement" do
    {zone, guid} = academy(0)
    # Bomb-O-Tron's explosion on a player, and a Shield and Destroy that completes
    trigger(zone, "ProtogamesAcademy", :on_creature_spell, [%{guid: 1}, 76_342, [guid]])
    signal(zone, "shield_failed", %{"boss" => "invulnotron"})
    finish_academy(zone)
    won = awarded()
    assert @immortal in won
    refute @defuse_the_situation in won
    refute @cant_hold_us_back in won
  end

  test "on veteran difficulty the Prime Immortal, not the normal one" do
    {zone, _guid} = academy(1)
    finish_academy(zone)
    won = awarded()
    assert @immortal_prime in won
    refute @immortal in won
    refute @defuse_the_situation in won
  end

  test "a boss still standing at the end was not defeated: its achievement stays open" do
    {zone, _guid} = academy(0, world_id: @academy_world, position: {-24_460.0, -974.0, -28_930.0})
    signal(zone, :spawn, {@seek_n_slaughter, @seek_home})

    assert eventually(
             fn -> creatures_of(zone, @seek_n_slaughter, @seek_home, 60.0) != [] end,
             3_000
           )

    finish_academy(zone)
    won = awarded()
    assert @immortal in won
    refute @defuse_the_situation in won
  end

  test "an adventure's end awards the medal, the time and the deathless run" do
    {zone, _guid} = run(53, 1, start: true)
    signal(zone, :event, {:public_event, :complete, 53, :success})
    assert Enum.sort(awarded()) == [2758, 2759, 2760, 4708, 4709, 4710]
  end

  test "an adventure lost awards nothing" do
    {zone, _guid} = run(53, 1, start: true)
    signal(zone, :event, {:public_event, :complete, 53, :failure})
    assert awarded() == []
  end

  test "an expedition's end awards its own achievement on any difficulty" do
    {zone, _guid} = run(446, 0, start: true)
    signal(zone, :event, {:public_event, :complete, 446, :success})
    assert awarded() == [3718]
  end
end
