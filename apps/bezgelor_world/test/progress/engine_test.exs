defmodule BezgelorWorld.Progress.EngineTest do
  @moduledoc """
  Achievement criteria, titles and reputation as `Progress.Engine` applies
  them to real Achievement.tbl / CharacterTitle.tbl / Faction2.tbl rows.
  """
  use ExUnit.Case, async: true

  alias BezgelorProtocol.Packets.World.{
    ServerAchievementUpdate,
    ServerReputationUpdate,
    ServerTitles,
    ServerTitleUpdate
  }

  alias BezgelorWorld.Progress.{Achievements, Engine, Titles}

  @now ~U[2026-10-11 12:00:00Z]
  @exile 167
  @dominion 166

  defp state(opts \\ []) do
    Engine.new(
      1,
      "Tester",
      %{
        level: Keyword.get(opts, :level, 3),
        race: 1,
        class: 1,
        faction_id: Keyword.get(opts, :faction, @exile),
        active_path: Keyword.get(opts, :path, 0),
        world_id: 426
      },
      %{achievements: [], titles: [], active_title: 0, reputations: Keyword.get(opts, :reputations, %{})}
    )
  end

  defp handle(state, event), do: Engine.handle(state, event, @now)

  defp sent(effects, module), do: for({:send, %^module{} = p} <- effects, do: p)

  defp saved_ids(effects),
    do: for({:save_achievements, rows} <- effects, row <- rows, do: row.achievement_id)

  describe "the Northern Wilds trophies" do
    test "Slay Frosty (3488, type 5): the Skeech Frostlord (11917) is placed, and his kill counts" do
      assert [%{position: [5001.0, -720.0, -5723.0], faction1: 463}] =
               Enum.filter(
                 BezgelorWorld.DesignedSpawns.for_world(426),
                 &(&1.creature_id == 11_917)
               )

      {state, _} = handle(state(), {:kill, 11_917, 463})
      assert Achievements.completed?(state.achievements, 3488)
    end

    test "Xeno Evil (3475, type 9): obtaining Xenobreeder's Head (item 6954), not killing her" do
      {state, _} = handle(state(), {:kill, 36_884, 463})
      refute Achievements.completed?(state.achievements, 3475)

      {state, effects} = handle(state, {:item_acquired, 6954})
      assert Achievements.completed?(state.achievements, 3475)
      assert 3475 in saved_ids(effects)
    end

    test "an item from any source reaches the engine; loot also as loot" do
      alias BezgelorWorld.Progress.Feed

      quest = %{character_id: 7, item_id: 6954, amount: 1, source: :quest}
      assert Feed.translate(:item_acquired, quest) == [{7, {:item_acquired, 6954}}]

      loot = %{character_id: 7, item_id: 6954, amount: 1, quality: 2, source: :loot}

      assert Feed.translate(:item_acquired, loot) ==
               [{7, {:loot, 6954, 1, 2}}, {7, {:item_acquired, 6954}}]
    end

    test "another item does not tick an item checklist" do
      {state, _} = handle(state(), {:item_acquired, 6953})
      refute Achievements.completed?(state.achievements, 3475)
    end
  end

  describe "kills (types 1, 2 and 5)" do
    test "a creature kill completes its achievement for the right faction" do
      # 1724 Firestorm Defeated!: Creature2 27575, Exile only (prerequisite 19), 10 points
      {state, effects} = handle(state(), {:kill, 27_575, 0})

      assert Achievements.completed?(state.achievements, 1724)
      assert 1724 in saved_ids(effects)
      assert [%ServerAchievementUpdate{achievements: updated}] = sent(effects, ServerAchievementUpdate)
      assert Enum.any?(updated, &(&1.achievement_id == 1724 and &1.date_completed == @now))
      assert Achievements.points(state.achievements) >= 10

      {state, effects} = handle(state(faction: @dominion), {:kill, 27_575, 0})
      refute Achievements.completed?(state.achievements, 1724)

      assert Enum.all?(
               for(%{achievements: a} <- sent(effects, ServerAchievementUpdate), e <- a, do: e.achievement_id),
               &(&1 != 1724)
             )
    end

    test "a boss kill checklist grants its title (4127 Gut Gouger: creature 38086, title 159)" do
      {state, effects} = handle(state(), {:kill, 38_086, 0})

      assert Achievements.completed?(state.achievements, 4127)
      assert Titles.owned?(state.titles, 159)
      assert [%ServerTitleUpdate{title_id: 159, already_owned: false, revoked: false}] = sent(effects, ServerTitleUpdate)
      assert Enum.any?(effects, &match?({:save_titles, [%{title_id: 159}]}, &1))
    end

    test "every rare of Deradune ticks its row, and the fourteenth completes the achievement (#3253)" do
      # 3437 I Like it Rare: Deradune. The rows of Arianna's Sentry (50894) and Arianna's Assassin
      # (50895) name the creature in objectIdAlt too.
      ids = for r <- BezgelorData.Store.get_achievement_checklists(3437), do: r.objectId
      assert length(ids) == 14
      assert 50_894 in ids and 50_895 in ids

      for id <- ids do
        {state, _} = handle(state(faction: @dominion), {:kill, id, 0})

        assert %{data0: bits, completed_at: nil} = state.achievements.rows[3437],
               "killing #{id} ticked nothing"

        assert bits != 0
      end

      state =
        Enum.reduce(ids, state(faction: @dominion), fn id, s ->
          elem(handle(s, {:kill, id, 0}), 0)
        end)

      assert Achievements.completed?(state.achievements, 3437)
    end

    test "each of Algoroc's eleven rares ticks its row; the achievement comes with the last one (#3253)" do
      ids = for r <- BezgelorData.Store.get_achievement_checklists(3534), do: r.objectId
      assert length(ids) == 11
      {ten, [last]} = Enum.split(ids, 10)

      state = Enum.reduce(ten, state(), fn id, s -> elem(handle(s, {:kill, id, 0}), 0) end)
      refute Achievements.completed?(state.achievements, 3534)

      assert {10, 11} =
               Achievements.progress_of(
                 state.achievements.rows[3534],
                 BezgelorData.AchievementIndex.definition(3534)
               )

      {state, _} = handle(state, {:kill, last, 0})
      assert Achievements.completed?(state.achievements, 3534)
    end

    test "a kill counter advances by one per kill and completes at its value" do
      # 2034 Genetic Superiority: TargetGroup 3564, 5 kills
      creature = target_group_member(3564)
      {state, _} = handle(state(), {:kill, creature, 0})
      assert %{data0: 1, completed_at: nil} = state.achievements.rows[2034]

      state =
        Enum.reduce(1..4, state, fn _, s -> elem(handle(s, {:kill, creature, 0}), 0) end)

      assert %{data0: 5, completed_at: @now} = state.achievements.rows[2034]
      # more kills change nothing
      {_, effects} = handle(state, {:kill, creature, 0})
      refute 2034 in saved_ids(effects)
    end
  end

  describe "quests (types 6 and 45)" do
    test "completing a quest sets the checklist bit and the achievement title follows" do
      # 1720 Becoming the Puzzle Master: quest 6167, Exile, title 71
      {state, effects} = handle(state(), {:quest_complete, 6167})
      assert Achievements.completed?(state.achievements, 1720)
      assert Titles.owned?(state.titles, 71)
      assert Enum.any?(effects, &match?({:send, %ServerTitleUpdate{title_id: 71}}, &1))
    end

    test "'15 of 27 quests' completes at 15 rows and is not completed by 14" do
      # 3529 Quest Finder: Algoroc (Exile): quest rows 0..26, value 15
      rows = BezgelorData.Store.get_achievement_checklists(3529) |> Enum.sort_by(& &1.bit)
      assert length(rows) == 27
      {first14, [fifteenth | _]} = Enum.split(rows, 14)

      state =
        Enum.reduce(first14, state(), fn r, s -> elem(handle(s, {:quest_complete, r.objectId}), 0) end)

      refute Achievements.completed?(state.achievements, 3529)
      assert {14, 15} = Achievements.progress_of(state.achievements.rows[3529], BezgelorData.AchievementIndex.definition(3529))

      {state, effects} = handle(state, {:quest_complete, fifteenth.objectId})
      assert Achievements.completed?(state.achievements, 3529)
      assert 3529 in saved_ids(effects)
    end

    test "the same quest twice changes nothing the second time" do
      {state, _} = handle(state(), {:quest_complete, 7057})
      {_, effects} = handle(state, {:quest_complete, 7057})
      assert saved_ids(effects) == []
    end
  end

  describe "levels, zones, paths, currency, taxis, groups" do
    test "reaching a level completes the level achievements up to it, with their titles" do
      # 4238 (Exile) level 10 -> title 165; 4239 level 20 is not reached
      {state, _} = handle(state(level: 9), {:level, 10})
      assert Achievements.completed?(state.achievements, 4238)
      refute Achievements.completed?(state.achievements, 4239)
      assert Titles.owned?(state.titles, 165)
      # the Dominion version is not for Exiles
      refute Achievements.completed?(state.achievements, 3382)
    end

    test "the character's level is kept for prerequisites" do
      {state, _} = handle(state(), {:level, 12})
      assert state.character.level == 12
    end

    test "the Hijunga Village training dummies are used, not fought (2465 Lopp Guru, Exile)" do
      # Creature2 37765/37770/37771 "Training Dummy": an "Achievement Object" with an activate
      # spell (1817, "Demonstrating Attack", 1 s, range 5); AchievementChecklist rows of 2465 hold
      # the three ids (type 16, interact). Report 493 expected to attack them.
      {state, _} = handle(state(), {:activate, 37_765, 0, :activate})
      {state, _} = handle(state, {:activate, 37_770, 0, :activate})
      refute Achievements.completed?(state.achievements, 2465)
      {state, effects} = handle(state, {:activate, 37_771, 0, :activate})
      assert Achievements.completed?(state.achievements, 2465)
      assert 2465 in saved_ids(effects)

      {dominion, _} =
        Enum.reduce([37_765, 37_770, 37_771], {state(faction: @dominion), []}, fn id, {s, _} ->
          handle(s, {:activate, id, 0, :activate})
        end)

      refute Achievements.completed?(dominion.achievements, 2465)
    end

    test "a zone entry ticks a zone checklist" do
      # 1386 The Lost Caverns: zone 1321, Dominion
      {state, _} = handle(state(faction: @dominion), {:zone_entered, [1321, 1], 426})
      assert Achievements.completed?(state.achievements, 1386)
      assert state.character.world_zone_id == 1321
    end

    test "a path level is checked against its path" do
      # 7038 Special Forces: path level 30 as a Soldier (path 0)
      {state, _} = handle(state(), {:path_level, 3, 30})
      refute Achievements.completed?(state.achievements, 7038)
      {state, _} = handle(state, {:path_level, 0, 30})
      assert Achievements.completed?(state.achievements, 7038)
    end

    test "path missions count for the active path only (prerequisite 52)" do
      # 4618 Earning Your Stripes: 25 Soldier missions
      state = Enum.reduce(1..25, state(path: 0), fn _, s -> elem(handle(s, {:path_mission_completed, 0}), 0) end)
      assert Achievements.completed?(state.achievements, 4618)

      state = Enum.reduce(1..25, state(path: 2), fn _, s -> elem(handle(s, {:path_mission_completed, 2}), 0) end)
      refute Achievements.completed?(state.achievements, 4618)
      assert Achievements.completed?(state.achievements, 4624)
    end

    test "missions by type (type 63: objectId = PathMissionType, 0 = Holdout)" do
      # 4385 Hold the Line: 10 holdout missions; 4388 Silent Assassin: 10 assassinations
      state = Enum.reduce(1..10, state(path: 0), fn _, s -> elem(handle(s, {:path_mission_completed, 0, 0}), 0) end)
      assert Achievements.completed?(state.achievements, 4385)
      refute Achievements.completed?(state.achievements, 4388)
      # the type-less event still counts the path total
      assert state.achievements.rows[4618].data0 == 10
    end

    test "credits earned add up (4260: 10 platinum = 10,000,000 copper)" do
      {state, _} = handle(state(), {:currency, 1, 6_000_000})
      assert state.achievements.rows[4260].data0 == 6_000_000
      {state, _} = handle(state, {:currency, 1, 6_000_000})
      assert Achievements.completed?(state.achievements, 4260)
      assert state.achievements.rows[4260].data0 == 10_000_000
      # other currencies do not count
      {state2, _} = handle(state(), {:currency, 2, 1_000_000_000})
      refute Map.has_key?(state2.achievements.rows, 4260)
    end

    test "joining a group (4885)" do
      {state, _} = handle(state(), {:group_joined})
      assert Achievements.completed?(state.achievements, 4885)
    end

    test "taxi nodes tick the kiosk checklist (4714, Exile, needs every node)" do
      rows = BezgelorData.Store.get_achievement_checklists(4714)
      assert length(rows) == 16
      {all_but_one, [last]} = Enum.split(rows, 15)
      state = Enum.reduce(all_but_one, state(), fn r, s -> elem(handle(s, {:taxi_node, r.objectId}), 0) end)
      refute Achievements.completed?(state.achievements, 4714)
      {state, _} = handle(state, {:taxi_node, last.objectId})
      assert Achievements.completed?(state.achievements, 4714)
    end

    test "an emote at a creature (4782, creature 47890, emote 31)" do
      {state, _} = handle(state(), {:emote, 47_890, 5})
      refute Achievements.completed?(state.achievements, 4782)
      {state, _} = handle(state, {:emote, 47_890, 31})
      assert Achievements.completed?(state.achievements, 4782)
    end
  end

  describe "titles" do
    test "granting twice tells the client it is already owned" do
      {state, _} = handle(state(), {:title_grant, 71})
      {state, effects} = handle(state, {:title_grant, 71})
      assert [%ServerTitleUpdate{title_id: 71, already_owned: true}] = sent(effects, ServerTitleUpdate)
      assert Titles.owned_count(state.titles) == 1
    end

    test "titles due are given once, as one list, and not one that was taken away" do
      {state, _} = handle(state(), {:title_grant, 18})
      {state, _} = handle(state, {:title_grant, 19})
      {state, :ok, _} = Engine.command(state, {:revoke_title, 19}, @now)

      {state, effects} = handle(state, {:titles_due, [18, 19, 20, 16_000]})
      assert Titles.owned_ids(state.titles) == [18, 20]
      assert [%{titles: listed}] = sent(effects, ServerTitles)
      assert Enum.sort(for t <- listed, not t.revoked, do: t.title_id) == [18, 20]
      assert sent(effects, ServerTitleUpdate) == []
      assert [[%{title_id: 20}]] = for({:save_titles, rows} <- effects, do: rows)

      assert {^state, []} = handle(state, {:titles_due, [18, 19, 20]})
    end

    test "an unknown title is refused with a warning" do
      {state, effects} = handle(state(), {:title_grant, 16_000})
      assert Titles.owned_count(state.titles) == 0
      assert Enum.any?(effects, &match?({:log, :warning, _}, &1))
    end

    test "titles owned feed 'Titles Galore' (4250: 25 titles, title 176)" do
      ids = BezgelorData.Store.list_character_titles() |> Enum.map(& &1.id) |> Enum.take(25)
      state = Enum.reduce(ids, state(), fn id, s -> elem(handle(s, {:title_grant, id}), 0) end)
      assert Achievements.completed?(state.achievements, 4250)
      assert Titles.owned?(state.titles, 176)
    end

    test "choose, clear and refuse an active title" do
      {state, _} = handle(state(), {:title_grant, 71})

      assert {state, {:error, :not_owned}, _} = Engine.command(state, {:set_active_title, 72}, @now)
      assert {state, :ok, effects} = Engine.command(state, {:set_active_title, 71}, @now)
      assert state.titles.active == 71
      assert {:save_active_title, 71} in effects
      assert {:zone_title, 71} in effects

      assert {^state, :ok, []} = Engine.command(state, {:set_active_title, 71}, @now)

      assert {state, :ok, effects} = Engine.command(state, {:set_active_title, 0}, @now)
      assert state.titles.active == 0
      assert {:zone_title, 0} in effects
    end

    test "revoking the active title clears it" do
      {state, _} = handle(state(), {:title_grant, 71})
      {state, :ok, _} = Engine.command(state, {:set_active_title, 71}, @now)
      {state, :ok, effects} = Engine.command(state, {:revoke_title, 71}, @now)
      assert state.titles.active == 0
      assert [%ServerTitleUpdate{title_id: 71, revoked: true}] = sent(effects, ServerTitleUpdate)
      assert {:zone_title, 0} in effects
      assert {:save_active_title, 0} in effects
      refute Titles.owned?(state.titles, 71)

      # it can be granted again
      {state, _} = handle(state, {:title_grant, 71})
      assert Titles.owned?(state.titles, 71)
    end

    test "timed titles count down and expire (CharacterTitle 6: 10 seconds)" do
      {state, effects} = handle(state(), {:title_grant, 6})
      assert [%{time_remaining: 10}] = for({:save_titles, [t]} <- effects, do: t)
      assert Titles.timed?(state.titles)

      {state, effects} = Engine.tick(state, 4, @now)
      assert state.titles.titles[6].time_remaining == 6
      assert sent(effects, ServerTitleUpdate) == []

      {state, effects} = Engine.tick(state, 7, @now)
      refute Titles.owned?(state.titles, 6)
      assert [%ServerTitleUpdate{title_id: 6, revoked: true}] = sent(effects, ServerTitleUpdate)
    end
  end

  describe "reputation" do
    test "a quest reward raises reputation and the client is sent the delta" do
      # 260 The Algoroc Accord
      {state, effects} = handle(state(), {:reputation_gain, 260, 150.0, :quest})
      assert state.reputation[260] == 150.0
      assert [%ServerReputationUpdate{faction_id: 260, value: 150.0}] = sent(effects, ServerReputationUpdate)
      assert {:save_reputation, 260, 150.0} in effects

      {state, effects} = handle(state, {:reputation_gain, 260, 50.0, :quest})
      assert state.reputation[260] == 200.0
      assert [%ServerReputationUpdate{value: 50.0}] = sent(effects, ServerReputationUpdate)
    end

    test "crossing into Beloved completes 'Popularity Contest' (3536)" do
      {state, _} = handle(state(reputations: %{260 => 31_900.0}), {:reputation_gain, 260, 50.0, :quest})
      refute Achievements.completed?(state.achievements, 3536)
      {state, _} = handle(state, {:reputation_gain, 260, 100.0, :quest})
      # (32,000 is where a gain stops, and enough for Beloved)
      assert state.reputation[260] == 32_000.0
      assert Achievements.completed?(state.achievements, 3536)
    end

    test "the main faction is a reputation like any other: Beloved completes 'Beloved of the Exiles' (5324)" do
      near = state(reputations: %{903 => 31_980.0})
      {state, effects} = handle(near, {:reputation_gain, 903, 31, :quest})
      assert state.reputation[903] == 32_000.0
      assert [%ServerReputationUpdate{faction_id: 903, value: 20.0}] = sent(effects, ServerReputationUpdate)
      assert Achievements.completed?(state.achievements, 5324)
    end

    test "every source stops at 32,000" do
      near = state(reputations: %{260 => 31_990.0})

      # a quest, a spell effect, any source a tracker event names
      for source <- [:quest, :spell, :item, :contract, :path] do
        {state, effects} = handle(near, {:reputation_gain, 260, 500.0, source})
        assert state.reputation[260] == 32_000.0
        # the client adds what it is sent to its own total
        assert [%ServerReputationUpdate{value: 10.0}] = sent(effects, ServerReputationUpdate)
        assert {:save_reputation, 260, 32_000.0} in effects

        {state, effects} = handle(state, {:reputation_gain, 260, 500.0, source})
        assert state.reputation[260] == 32_000.0
        assert sent(effects, ServerReputationUpdate) == []
      end

      # the add command
      assert {state, :ok, _} = Engine.command(near, {:add_reputation, 260, 500}, @now)
      assert state.reputation[260] == 32_000.0

      assert {^state, {:error, :reputation_cap}, []} =
               Engine.command(state, {:add_reputation, 260, 500}, @now)
    end

    test "a character above 32,000 keeps it: no gain, no save; a loss counts from the real amount" do
      state = state(reputations: %{260 => 35_529.0})
      # loaded as stored
      assert state.reputation == %{260 => 35_529.0}

      for event <- [{:reputation_gain, 260, 150.0, :quest}, {:kill, 1, 797, {51, 13}}] do
        {after_event, effects} = handle(state, event)
        assert after_event.reputation == %{260 => 35_529.0}
        refute Enum.any?(effects, &match?({:save_reputation, _, _}, &1))
        assert sent(effects, ServerReputationUpdate) == []
      end

      {state, effects} = handle(state, {:reputation_gain, 260, -100.0, :spell})
      assert state.reputation[260] == 35_429.0
      assert {:save_reputation, 260, 35_429.0} in effects
      assert [%ServerReputationUpdate{value: -100.0}] = sent(effects, ServerReputationUpdate)

      {state, _} = handle(state, {:reputation_gain, 260, 100.0, :quest})
      assert state.reputation[260] == 35_429.0
    end

    test "factions the client does not track, and the player's own, are ignored" do
      # 1135 has Faction2 flag bit 0 set; 167 is the Exile base faction
      {state, effects} = handle(state(), {:reputation_gain, 1135, 100.0, :quest})
      assert state.reputation == %{}
      assert sent(effects, ServerReputationUpdate) == []
      {state, _} = handle(state, {:reputation_gain, @exile, 100.0, :quest})
      assert state.reputation == %{}
    end

    test "kills of an enemy of a settlement raise its reputation in its zone, up to the cap" do
      # Deadstar Marauders (797) are hostile to The Algoroc Accord (260); WorldZone 13 is Algoroc
      algoroc = {51, 13}
      {state, effects} = handle(state(), {:kill, 1, 797, algoroc})
      assert state.reputation[260] == 5.0
      assert [%ServerReputationUpdate{faction_id: 260, value: 5.0}] = sent(effects, ServerReputationUpdate)

      {state, _} = handle(state(reputations: %{260 => 3_998.0}), {:kill, 1, 797, algoroc})
      assert state.reputation[260] == 4_000.0
      {state, effects} = handle(state, {:kill, 1, 797, algoroc})
      assert state.reputation[260] == 4_000.0
      assert sent(effects, ServerReputationUpdate) == []

      # the same enemy in Galeras (29)
      {state, _} = handle(state(), {:kill, 1, 797, {51, 29}})
      assert state.reputation == %{}
    end

    test "one kill pays one settlement, that of the zone (Dominion soldiers, 170)" do
      for {place, expected} <- [
            {{51, 29}, %{261 => 5.0}},
            {{51, 137}, %{905 => 5.0}},
            # Thayd, Illium, and a kill with no known zone
            {{51, 122}, %{}},
            {{22, 2191}, %{}},
            {{51, nil}, %{}}
          ] do
        {state, _} = handle(state(), {:kill, 1, 170, place})
        assert state.reputation == expected, "#{inspect(place)}: #{inspect(state.reputation)}"
      end
    end

    test "a kill with its place still counts for achievements" do
      {state, _} = handle(state(), {:kill, 11_917, 463, {426, 35}})
      assert Achievements.completed?(state.achievements, 3488)
    end

    test "commands: add, set and reset" do
      assert {state, :ok, _} = Engine.command(state(), {:add_reputation, 260, 500}, @now)
      assert state.reputation[260] == 500.0
      assert {state, :ok, effects} = Engine.command(state, {:set_reputation, 260, 100}, @now)
      assert state.reputation[260] == 100.0
      assert [%ServerReputationUpdate{value: -400.0}] = sent(effects, ServerReputationUpdate)
      assert {state, :ok, effects} = Engine.command(state, {:reset_reputation, 260}, @now)
      assert state.reputation == %{}
      assert {:delete_reputation, 260} in effects
      assert [%ServerReputationUpdate{value: -100.0}] = sent(effects, ServerReputationUpdate)
      assert {_, {:error, :not_found}, []} = Engine.command(state, {:reset_reputation, 260}, @now)
    end

    test "set is an explicit admin setting: it goes above 32,000, and back down" do
      assert {state, :ok, _} = Engine.command(state(), {:set_reputation, 260, 35_529}, @now)
      assert state.reputation[260] == 35_529.0
      assert {state, :ok, effects} = Engine.command(state, {:set_reputation, 260, 32_000}, @now)
      assert state.reputation[260] == 32_000.0
      assert [%ServerReputationUpdate{value: -3_529.0}] = sent(effects, ServerReputationUpdate)
    end
  end

  describe "commands on achievements" do
    test "grant completes (with its title), revoke removes" do
      assert {state, :ok, effects} = Engine.command(state(), {:grant_achievement, 4127}, @now)
      assert Achievements.completed?(state.achievements, 4127)
      assert Titles.owned?(state.titles, 159)
      assert 4127 in saved_ids(effects)

      assert {_, {:error, :already_complete}, []} = Engine.command(state, {:grant_achievement, 4127}, @now)
      assert {_, {:error, :unknown}, []} = Engine.command(state(), {:grant_achievement, 1}, @now)

      assert {state, :ok, effects} = Engine.command(state, {:revoke_achievement, 4127}, @now)
      refute Map.has_key?(state.achievements.rows, 4127)
      assert {:delete_achievement, 4127} in effects
      assert [%ServerAchievementUpdate{deleted: true}] = sent(effects, ServerAchievementUpdate)
      assert {_, {:error, :not_found}, []} = Engine.command(state, {:revoke_achievement, 4127}, @now)
    end

    test "grant fills every checklist bit; progress edits complete at the target" do
      {state, :ok, _} = Engine.command(state(), {:grant_achievement, 4746}, @now)
      assert %{data0: 0b1111} = state.achievements.rows[4746]

      {state, :ok, _} = Engine.command(state(), {:set_achievement_progress, 2034, 3}, @now)
      refute Achievements.completed?(state.achievements, 2034)
      {state, :ok, _} = Engine.command(state, {:set_achievement_progress, 2034, 5}, @now)
      assert Achievements.completed?(state.achievements, 2034)
    end

    test "points follow NexusForever's table (10 / 25 / 50)" do
      # 4241 level 40 = 25 points, 4242 level 50 = 50 points
      {state, _} = handle(state(), {:level, 50})
      points = Enum.sum(for id <- [4238, 4239, 4240, 4241, 4242], do: Achievements.points_of(id))
      assert points == 10 + 10 + 10 + 25 + 50
      assert Achievements.points(state.achievements) >= points
    end
  end

  describe "checklists past 32 bits" do
    test "rows 32 and up live in data1" do
      # build a throwaway definition around an existing checklist achievement's shape
      row = %{data0: 0, data1: 0, completed_at: nil}
      assert Achievements.bits_set(row, %{checklist: [%{bit: 0}, %{bit: 33}]}) == 0
      row = %{row | data1: 0b10}
      assert Achievements.bits_set(row, %{checklist: [%{bit: 0}, %{bit: 33}]}) == 1
    end
  end

  # A creature that belongs to a TargetGroup (type 1 = creature ids).
  defp target_group_member(group_id) do
    {:ok, group} = BezgelorData.Store.get_target_group(group_id)
    Enum.find(for(i <- 0..6, do: Map.get(group, :"data#{i}")), &(&1 not in [0, nil]))
  end
end
