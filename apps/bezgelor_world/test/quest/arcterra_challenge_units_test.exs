defmodule BezgelorWorld.Quest.ArcterraChallengeUnitsTest do
  @moduledoc """
  Three combat challenges of Arcterra (world 3335) can be played: Poaching Pumera (1127), Coastal Killers (1128) and
  Moving Mountains (1130). The world has no captured units, so nothing these challenges count stood there and
  nobody could finish one. Their units now stand where retail recordings show them on the minimap
  (`designed_scenery.json`; docs/design/designed-values.md, "The challenges of Arcterra"). The same units are what
  four pairs of dailies ask for.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.{Challenge, DesignedSpawns, Faction}
  alias BezgelorWorld.Quest.{Info, MemoryStore, ObjectiveRules, QuestLog, Relations}
  alias BezgelorWorld.Zone.PlayerChallenges

  @moduletag timeout: 180_000

  @arcterra 3335
  # WorldZone "Arcterra", the area of all three challenges.
  @area 4763
  @exile 167
  @dominion 166
  @gold 3

  @pumera 1127
  @coast 1128
  @mountains 1130

  # Challenge => its limit and the units that stand for it.
  @challenges %{
    @pumera => {360_000, %{70_508 => 8, 70_509 => 5, 70_510 => 4}},
    @coast =>
      {330_000, %{70_478 => 5, 70_479 => 7, 70_480 => 8, 70_481 => 3, 70_522 => 1, 71_237 => 1}},
    @mountains => {360_000, %{70_455 => 1, 70_482 => 2, 70_483 => 4, 70_484 => 2}}
  }

  # {Exile quest, Dominion quest, the units that do its step}
  @dailies [
    {10_092, 10_093, [70_508, 70_509, 70_510]},
    {10_052, 10_053, [70_478, 70_479, 70_480, 70_481]},
    {10_048, 10_049, [70_482, 70_483, 70_484]},
    {10_055, 10_056, [70_455, 70_522, 71_237]}
  ]

  setup do
    id = 86_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    {:ok, id: id}
  end

  describe "the units" do
    test "each challenge has the units it counts, and no other" do
      for {challenge, {_, wanted}} <- @challenges do
        target = Challenge.info(challenge).target
        spawns = units(challenge)
        assert Enum.frequencies_by(spawns, & &1.creature_id) == wanted, "#{challenge}"

        for s <- spawns,
            do: assert(target in Relations.target_groups(s.creature_id), "#{s.creature_id}")
      end
    end

    test "one round of them is enough for gold" do
      for {challenge, _} <- @challenges do
        weight =
          challenge
          |> units()
          |> Enum.map(&PlayerChallenges.kill_weight(&1.creature_id, 50))
          |> Enum.sum()

        assert weight / Challenge.weight_per_count(challenge) >
                 List.last(Challenge.info(challenge).tiers)
      end
    end

    test "they are level 50, come back after 50 s and fight players of both sides" do
      for {challenge, _} <- @challenges, s <- units(challenge) do
        assert s.world_id == @arcterra and s.entity_type == 0
        assert %{value: 50.0} = Enum.find(s.stat_overrides, &(&1.stat_id == 10))
        assert s.respawn_time_ms == 50_000
        refute s.stand_in

        for player <- [@exile, @dominion],
            do: assert(Faction.disposition(s.faction1, player) == :hostile)
      end
    end

    test "each says which recording shows its place, and how sure it is" do
      rows =
        Enum.filter(
          rows("designed_scenery.json", "spawns"),
          &(&1["basis"] =~ ~r/^Challenge 11\d\d "/)
        )

      assert length(rows) == 51

      for row <- rows do
        assert row["basis"] =~ ~r|https://www\.youtube\.com/watch\?v=[\w-]{11}&t=\d+|

        # A place is a `reference` only when its entry says where the name is read and where the dot is.
        assert row["provenance"] ==
                 if(row["basis"] =~ name_and_dot(), do: "reference", else: "derived")
      end

      assert Enum.frequencies_by(rows, & &1["provenance"]) ==
               %{"reference" => 23, "derived" => 28}
    end

    test "those on the ice floes keep their height: the terrain there is under the water" do
      floes = for s <- units(@coast), Map.get(s, :keep_height), do: s
      assert floes != []

      for {challenge, _} <- @challenges,
          challenge != @coast,
          s <- units(challenge),
          do: refute(Map.get(s, :keep_height))
    end
  end

  test "the challenges run as long as in the recordings" do
    for {challenge, {limit, _}} <- @challenges,
        do: assert(Challenge.duration_ms(challenge) == limit)
  end

  test "their gold is a gold medal in Arcterra, which A Chilling Challenge (10450, 10451) asks for" do
    for {challenge, _} <- @challenges do
      assert Challenge.info(challenge).zone_id == 4762

      assert Enum.sort(
               Challenge.QuestCredit.objectives(challenge, @gold) --
                 Challenge.QuestCredit.objectives(challenge, 2)
             ) == [21_139, 21_140]
    end
  end

  describe "the dailies" do
    test "a kill of these units does the step, on both sides" do
      for {exile, dominion, creatures} <- @dailies,
          quest <- [exile, dominion],
          creature <- creatures do
        assert {:ok, %{objectives: [step]}} = Info.get(quest)

        assert ObjectiveRules.matches?(
                 step,
                 {:kill, creature},
                 Relations.target_groups(creature)
               ),
               "quest #{quest}, creature #{creature}"
      end
    end

    test "are handed out again, and handed in by communicator" do
      for {exile, dominion, _} <- @dailies,
          {quest, race, faction} <- [{exile, 1, @exile}, {dominion, 5, @dominion}] do
        assert {:ok, info} = Info.get(quest)
        assert Info.communicator_received?(info), "#{quest}"

        ctx = %{
          visible_creatures: MapSet.new(),
          level: 50,
          race: race,
          class: 1,
          faction: faction,
          meets_prerequisite: fn _ -> true end,
          item: nil,
          now: ~U[2026-12-23 12:00:00Z]
        }

        assert {:ok, log, _} = QuestLog.accept(QuestLog.new(), quest, ctx)
        assert QuestLog.quest_state(log, quest) == QuestLog.state(:accepted)
      end
    end

    test "Pride of the North (10092): the pumera in the field do it", %{id: id} do
      MemoryStore.save_quest(id, %{id: 10_092, state: 1, flags: 2, objectives: [0], reset: nil})
      zone = zone()
      units = standing(zone, @pumera)
      guid = join(zone, id, @pumera)
      # Eight Grunts at 7% and four of the Challengers at 13% (`Quest.KillCredit`).
      for unit <- Enum.take(units, 12), do: damage(zone, unit.entity.guid, guid, 10_000_000)

      assert eventually(
               fn -> get_in(MemoryStore.dump(id), [:quests, 10_092, :state]) == 2 end,
               5_000
             ),
             inspect(MemoryStore.dump(id))

      assert script_errors(zone) == []
    end

    # Three units count for it and it asks for five, so two have to come back (after 50 s, here 1.7 s).
    test "Dead Snow (10055): the named units come back, and it is handed in by communicator", %{
      id: id
    } do
      BezgelorCore.TimeScale.put_factor!(30)
      on_exit(fn -> BezgelorCore.TimeScale.put_factor!(1) end)

      MemoryStore.save_quest(id, %{id: 10_055, state: 1, flags: 2, objectives: [0], reset: nil})
      zone = zone()
      named = for u <- standing(zone, @coast), u.entity.creature_id in [70_522, 71_237], do: u
      assert [pudge, iceberg] = Enum.sort_by(named, & &1.entity.creature_id, :desc)
      guid = join(zone, id, @coast)

      for {unit, n} <- Enum.with_index([pudge, iceberg, pudge, iceberg], 1) do
        assert killed?(zone, unit, guid), "kill #{n}"
      end

      # Four of five: nothing to hand in yet.
      assert eventually(fn -> match?(%{objectives: [4]}, stored(id, 10_055)) end, 5_000)
      Instance.quest_complete(zone, guid, 10_055, 0, true)
      # (The zone has answered this, so it has handled the hand-in before it.)
      _ = challenges(zone, guid)
      assert %{state: 1} = stored(id, 10_055)

      assert killed?(zone, pudge, guid), "kill 5"
      assert eventually(fn -> match?(%{state: 2}, stored(id, 10_055)) end, 5_000)

      # Handed in, until the next day's reset.
      Instance.quest_complete(zone, guid, 10_055, 0, true)

      assert eventually(
               fn -> match?(%{state: 3, reset: %DateTime{}}, stored(id, 10_055)) end,
               5_000
             ),
             inspect(stored(id, 10_055))

      assert script_errors(zone) == []
    end
  end

  describe "a player alone in the zone" do
    for {challenge, _} <- @challenges do
      test "#{challenge}: the first kill starts it, and the units that stand there give gold", %{
        id: id
      } do
        challenge = unquote(challenge)
        {_, wanted} = @challenges[challenge]
        zone = zone()
        units = standing(zone, challenge)
        assert Enum.frequencies_by(units, & &1.entity.creature_id) == wanted

        guid = join(zone, id, challenge)

        assert eventually(
                 fn -> challenge in Challenge.summary(challenges(zone, guid), 0).unlocked end,
                 5_000
               )

        refute is_map_key(challenges(zone, guid).active, challenge)

        [first | others] = units
        damage(zone, first.entity.guid, guid, 10_000_000)
        assert eventually(fn -> is_map_key(challenges(zone, guid).active, challenge) end, 5_000)

        for unit <- others, do: damage(zone, unit.entity.guid, guid, 10_000_000)

        assert eventually(
                 fn -> challenges(zone, guid).records[challenge].completion_count == 1 end,
                 5_000
               ),
               inspect(challenges(zone, guid))

        assert challenges(zone, guid).records[challenge].best_tier == @gold
        assert script_errors(zone) == []
      end
    end
  end

  # -- helpers ----------------------------------------------------------------------

  defp units(challenge),
    do:
      Enum.filter(
        DesignedSpawns.for_world(@arcterra),
        &String.starts_with?(&1.label || "", "Challenge #{challenge} ")
      )

  defp zone,
    do: start_zone(world_id: @arcterra, instance_id: 940_000 + System.unique_integer([:positive]))

  # Beside the challenge's first unit, in its area.
  defp join(zone, id, challenge) do
    [x, y, z] = hd(units(challenge)).position

    guid =
      enter(zone, connection(),
        id: id,
        position: {x + 2.0, y, z},
        character: [level: 50, faction_id: @exile],
        health: 100_000_000
      )

    Instance.zone_entered(zone, guid, @area)
    guid
  end

  # The challenge's units in the zone, asked for before anybody is there to run after.
  defp standing(zone, challenge) do
    {_, wanted} = @challenges[challenge]
    [x, y, z] = hd(units(challenge)).position

    for {creature, _} <- wanted,
        unit <- creatures_of(zone, creature, {x, y, z}, 1_000.0),
        do: unit
  end

  # The basis of a place whose unit a recording names: a link with a second for the name, one for the dot.
  defp name_and_dot do
    link = ~S"https://www\.youtube\.com/watch\?v=[\w-]{11}&t=\d+"
    Regex.compile!("its name is read at #{link}, and its dot on the minimap, .* is at #{link}")
  end

  # The unit dies by this hit, once it stands (again).
  defp killed?(zone, unit, guid),
    do:
      eventually(
        fn -> match?({:ok, :killed, _}, damage(zone, unit.entity.guid, guid, 10_000_000)) end,
        10_000
      )

  defp stored(id, quest), do: get_in(MemoryStore.dump(id), [:quests, quest])

  defp challenges(zone, guid), do: activity(zone, {:player_challenges, guid}).challenges

  defp rows(file, key),
    do:
      :code.priv_dir(:bezgelor_data)
      |> Path.join("data/#{file}")
      |> File.read!()
      |> Jason.decode!()
      |> Map.fetch!(key)
end
