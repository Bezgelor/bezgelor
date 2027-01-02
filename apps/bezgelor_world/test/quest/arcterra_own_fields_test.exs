defmodule BezgelorWorld.Quest.ArcterraOwnFieldsTest do
  @moduledoc """
  Two combat challenges of Arcterra (world 3335) whose units no recording shows: Skeletal Scourge (1129) and Brittlebrisk
  Bruiser (1126). Their units stand on fields of our own inside the challenge's circle (`designed_scenery.json`;
  docs/design/designed-values.md, "The challenges of Arcterra"), so the challenges can be played. The skeletons are what the
  daily Frozen Bones (10050, 10051) asks for, the yetis what Big Wings, Big Feet (10046, 10047) does.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.{Challenge, DesignedSpawns, Faction}
  alias BezgelorWorld.Quest.{Info, MemoryStore, QuestLog, Relations, UnservedDailies}
  alias BezgelorWorld.Zone.PlayerChallenges

  @moduletag timeout: 300_000

  @arcterra 3335
  @area 4763
  @exile 167
  @dominion 166
  @gold 3
  @limit 360_000

  @skeletons 1129
  @yetis 1126

  # Challenge => its circle's location, how many units, and how many of them only a guess places.
  @fields %{@skeletons => {50_014, 20, 18}, @yetis => {50_015, 24, 24}}

  setup do
    id = 87_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    {:ok, id: id}
  end

  test "the units stand in the challenge's circle, fight both sides, and count for it" do
    for {challenge, {location, total, guessed}} <- @fields do
      {:ok, circle} = BezgelorData.get_world_location(location)
      spawns = units(challenge)
      assert length(spawns) == total
      assert Enum.count(spawns, &(&1.label =~ "are guesses")) == guessed

      for s <- spawns do
        [x, _, z] = s.position

        assert :math.sqrt((x - circle.position0) ** 2 + (z - circle.position2) ** 2) <=
                 circle.radius

        assert Challenge.info(challenge).target in Relations.target_groups(s.creature_id)
        assert s.respawn_time_ms == 50_000
        refute s.stand_in

        for player <- [@exile, @dominion],
            do: assert(Faction.disposition(s.faction1, player) == :hostile)
      end

      assert Challenge.duration_ms(challenge) == @limit
    end
  end

  test "one round without the bosses for groups is enough for gold" do
    for {challenge, _} <- @fields do
      weight =
        for s <- units(challenge), s.creature_id not in [70_466, 70_468], reduce: 0.0 do
          sum -> sum + PlayerChallenges.kill_weight(s.creature_id, 50)
        end

      assert weight / Challenge.weight_per_count(challenge) >
               List.last(Challenge.info(challenge).tiers)
    end
  end

  for {challenge, _} <- @fields do
    test "#{challenge}: the first kill starts it, and the units that stand there give gold", %{
      id: id
    } do
      challenge = unquote(challenge)
      {_, total, _} = @fields[challenge]
      zone = zone()
      units = standing(zone, challenge)
      assert length(units) == total
      guid = join(zone, id, challenge)

      assert eventually(
               fn -> challenge in Challenge.summary(challenges(zone, guid), 0).unlocked end,
               5_000
             )

      [first | others] = units
      damage(zone, first.entity.guid, guid, 10_000_000)
      assert eventually(fn -> is_map_key(challenges(zone, guid).active, challenge) end, 5_000)
      for unit <- others, do: damage(zone, unit.entity.guid, guid, 10_000_000)

      assert eventually(
               fn -> match?(%{best_tier: @gold}, challenges(zone, guid).records[challenge]) end,
               5_000
             ),
             inspect(challenges(zone, guid))

      assert script_errors(zone) == []
    end
  end

  # The bosses for groups, which nobody needs to beat.
  @for_groups [70_466, 70_468]

  for {name, exile, dominion, challenge} <- [
        {"Frozen Bones", 10_050, 10_051, @skeletons},
        {"Big Wings, Big Feet", 10_046, 10_047, @yetis}
      ] do
    test "the daily #{name} is handed out, and one round of the field without the bosses for groups does it",
         %{id: id} do
      {exile, dominion, challenge} = {unquote(exile), unquote(dominion), unquote(challenge)}

      for {quest, race, faction} <- [{exile, 1, @exile}, {dominion, 5, @dominion}] do
        refute UnservedDailies.unserved?(quest)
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

        assert {:ok, _log, _} = QuestLog.accept(QuestLog.new(), quest, ctx)
      end

      MemoryStore.save_quest(id, %{id: exile, state: 1, flags: 2, objectives: [0], reset: nil})
      zone = zone()
      units = Enum.reject(standing(zone, challenge), &(&1.entity.creature_id in @for_groups))
      guid = join(zone, id, challenge)
      for unit <- units, do: damage(zone, unit.entity.guid, guid, 10_000_000)

      assert eventually(
               fn -> get_in(MemoryStore.dump(id), [:quests, exile, :state]) == 2 end,
               5_000
             ),
             inspect(MemoryStore.dump(id))

      assert script_errors(zone) == []
    end
  end

  # -- helpers ----------------------------------------------------------------------

  defp units(challenge),
    do:
      Enum.filter(
        DesignedSpawns.for_world(@arcterra),
        &String.starts_with?(&1.label || "", "Our own field for challenge #{challenge} ")
      )

  defp zone,
    do: start_zone(world_id: @arcterra, instance_id: 950_000 + System.unique_integer([:positive]))

  # Beside the challenge's first unit; the zone gives a player the health of the level, and this one has to outlast the field.
  defp join(zone, id, challenge) do
    [x, y, z] = hd(units(challenge)).position

    guid =
      enter(zone, connection(),
        id: id,
        position: {x + 2.0, y, z},
        character: [level: 50, faction_id: @exile]
      )

    Instance.update_entity(zone, guid, &%{&1 | health: 100_000_000, max_health: 100_000_000})
    Instance.zone_entered(zone, guid, @area)
    guid
  end

  # The challenge's units in the zone, asked for before anybody is there to run after.
  defp standing(zone, challenge) do
    [x, y, z] = hd(units(challenge)).position

    for creature <- Enum.uniq(Enum.map(units(challenge), & &1.creature_id)),
        unit <- creatures_of(zone, creature, {x, y, z}, 1_000.0),
        do: unit
  end

  defp challenges(zone, guid), do: activity(zone, {:player_challenges, guid}).challenges
end
