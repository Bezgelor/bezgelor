defmodule BezgelorWorld.Quest.ThreatDailiesPlacementTest do
  @moduledoc """
  "[DAILY] If It's Not One Threat, It's Another [GROUP 2+]" (10057 Exile, 10058 Dominion) in the world it names:
  Arcterra places the one Rimetusk (70455) its step counts, a KillTargetGroups of group 13026 that counts three.
  This is the placement alone, from the world data: it needs no database, so it runs whatever the
  `:database` tests are excluded by.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.{DesignedSpawns, Faction}

  @arcterra 3335
  @rimetusk 70_455

  test "the one Rimetusk stands in Arcterra, level 50, hostile to both sides" do
    [spawn] = Enum.filter(DesignedSpawns.for_world(@arcterra), &(&1.creature_id == @rimetusk))
    assert spawn.respawn_time_ms == 50_000
    refute spawn.stand_in
    assert %{value: 50.0} = Enum.find(spawn.stat_overrides, &(&1.stat_id == 10))

    for player <- [167, 166],
        do: assert(Faction.disposition(spawn.faction1, player) == :hostile)
  end
end

defmodule BezgelorWorld.Quest.ThreatDailiesZoneTest do
  @moduledoc """
  "[DAILY] If It's Not One Threat, It's Another [GROUP 2+]" (10057 Exile, 10058 Dominion) in the world it names:
  step 19159/19160 is a KillTargetGroups of group 13026 that counts three, and both quests are handed in by
  communicator. A character of each side takes its own quest with no giver in view, enters Arcterra with it, and
  kills that one Rimetusk (70455) through two respawns: the three kills are the three its step counts, and the
  communicator hands the quest in (`Zone.Instance.quest_complete/5` with its communicator bit).
  """
  use BezgelorDb.DataCase, async: false

  import BezgelorWorld.ScriptCase,
    only: [
      connection: 0,
      creatures_of: 4,
      damage: 4,
      enter: 3,
      eventually: 2,
      script_errors: 1
    ]

  alias BezgelorCore.EntityId
  alias BezgelorDb.WriteBehind
  alias BezgelorWorld.DesignedSpawns
  alias BezgelorWorld.Quest.{DbStore, QuestLog, Relations}
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor, PlayerQuests}

  # The sandbox owner lives for the whole test, its zone included, and the connection is not taken back at
  # DBConnection's default 120 s under a test that may run to the module's timeout.
  @moduletag timeout: 180_000, ownership_timeout: 180_000

  @arcterra 3335
  # WorldZone "Arcterra", the area the unit stands in.
  @area 4763
  @rimetusk 70_455
  # A kill target of the same area that group 13026 does not hold: a kill of it counts for nothing.
  @unrelated 70_483

  @accepted 1
  @achieved 2
  @completed 3

  # {quest, race, faction}: the Exile and the Dominion Threat daily, with the race and faction whose character
  # takes it. A character's quests are rows of the database (`Quest.DbStore`), so the log it enters with is the
  # one its accept persisted, read back through the server's own conversion.
  @threats [{10_057, 1, 167}, {10_058, 5, 166}]

  setup do
    # The store a server writes with: no progress is put in by hand, and every read goes through `DbStore.load/1`.
    # The sandbox owner `BezgelorDb.DataCase` gives the test is shared with every process it starts (the zone
    # instance included) and is stopped with the test, after the zone it covers has been stopped.
    previous_store = Application.fetch_env!(:bezgelor_world, :quest_store)
    Application.put_env(:bezgelor_world, :quest_store, DbStore)
    on_exit(fn -> Application.put_env(:bezgelor_world, :quest_store, previous_store) end)

    :ok
  end

  # One character of the quest's own side and race, its own log and its own zone instance: the accept is that
  # quest's alone, with no giver in view, and the character enters with exactly it.
  for {quest, race, faction} <- @threats do
    test "#{quest} (race #{race}, faction #{faction}): its character's three kills of Rimetusk finish it, and the communicator hands it in" do
      quest = unquote(quest)
      race = unquote(race)
      faction = unquote(faction)

      # Only the respawn delay is scaled (`BezgelorCore.TimeScale`, as the Dead Snow test); the factor in force
      # is put back.
      previous_factor = BezgelorCore.TimeScale.factor()
      BezgelorCore.TimeScale.put_factor!(30)
      on_exit(fn -> BezgelorCore.TimeScale.put_factor!(previous_factor) end)

      {_account, character} =
        account_with_character(%{level: 50, race: race, faction_id: faction})

      assert {character.level, character.race, character.faction_id} == {50, race, faction}

      # Taken the way its side takes it, with nobody in view: the accept leaves the quest's own log entry.
      accept!(character, quest)

      assert persisted(character.id) == [held(quest, @accepted, [0])]

      zone = start_zone()

      [spawn] = Enum.filter(DesignedSpawns.for_world(@arcterra), &(&1.creature_id == @rimetusk))
      [x, y, z] = spawn.position

      guid =
        enter(zone, connection(),
          id: character.id,
          position: {x + 2.0, y, z},
          character: [level: 50, race: race, faction_id: faction],
          health: 100_000_000
        )

      Instance.zone_entered(zone, guid, @area)

      # The character entered with exactly its own quest, at nothing.
      assert zone_quests(zone, guid) == [%{id: quest, state: @accepted, progress: [{0, 3}]}]

      # It was taken with nobody in view, though creatures somewhere give and receive it.
      assert Relations.givers(quest) != []
      assert Relations.receivers(quest) != []

      # An unrelated kill of the area leaves it at nothing.
      assert [unrelated | _] = creatures_of(zone, @unrelated, {x, y, z}, 2_000.0)
      assert defeated!(zone, unrelated.entity.guid, guid)
      assert zone_quests(zone, guid) == [%{id: quest, state: @accepted, progress: [{0, 3}]}]
      assert persisted(character.id) == [held(quest, @accepted, [0])]

      # The one Rimetusk of Arcterra, its first life.
      [unit] = creatures_of(zone, @rimetusk, {x, y, z}, 1_000.0)
      assert unit.entity.creature_id == @rimetusk
      unit_guid = unit.entity.guid
      first_life = life(zone, unit_guid)

      # Kill 1: one.
      assert defeated!(zone, unit_guid, guid), "kill 1"
      assert zone_quests(zone, guid) == [%{id: quest, state: @accepted, progress: [{1, 3}]}]
      assert persisted(character.id) == [held(quest, @accepted, [1])]

      # It comes back, as the same single unit, and is waited for without a hit.
      second_life = wait_for_live!(zone, unit_guid, {x, y, z}, [first_life])

      # Kill 2: two, and still not Achieved.
      assert defeated!(zone, unit_guid, guid), "kill 2"
      assert zone_quests(zone, guid) == [%{id: quest, state: @accepted, progress: [{2, 3}]}]
      assert persisted(character.id) == [held(quest, @accepted, [2])]

      # It comes back a second time, the same unit again.
      third_life = wait_for_live!(zone, unit_guid, {x, y, z}, [first_life, second_life])
      assert third_life not in [first_life, second_life]

      # Kill 3: three, and only now Achieved.
      assert defeated!(zone, unit_guid, guid), "kill 3"
      assert zone_quests(zone, guid) == [%{id: quest, state: @achieved, progress: [{3, 3}]}]
      assert persisted(character.id) == [held(quest, @achieved, [3])]

      # Handed in from the communicator call, with no receiver of the quest standing in the world.
      for receiver <- Relations.receivers(quest),
          do:
            assert(
              creatures_of(zone, receiver, {x, y, z}, 100_000.0) == [],
              "receiver #{receiver} of quest #{quest} stands in Arcterra"
            )

      Instance.quest_complete(zone, guid, quest, 0, true)

      assert eventually(
               fn -> match?([%{state: @completed}], persisted(character.id)) end,
               5_000
             ),
             inspect(persisted(character.id))

      assert [%{state: @completed, objectives: [], reset: %DateTime{} = reset}] =
               persisted(character.id)

      assert DateTime.compare(reset, DateTime.utc_now()) == :gt
      assert zone_quests(zone, guid) == []

      # A daily: the moment before the reset it names is refused, the moment after it is taken again. The
      # times are read from the reset the hand-in persisted, so the check does not depend on the run's date.
      assert {:error, :not_reset} =
               QuestLog.accept(
                 QuestLog.new(DbStore.load(character.id)),
                 quest,
                 accept_ctx(character, DateTime.add(reset, -1, :second))
               )

      assert {:ok, again, _events} =
               QuestLog.accept(
                 QuestLog.new(DbStore.load(character.id)),
                 quest,
                 accept_ctx(character, DateTime.add(reset, 1, :second))
               )

      assert QuestLog.quest_state(again, quest) == @accepted
      assert script_errors(zone) == []
    end
  end

  # The zone is started here rather than through `ScriptCase.start_zone/1`: that checks a database connection out
  # of its own, which in a shared sandbox hands the test and the zone a transaction apart from the one the
  # character's accept was written in, and `Quest.DbStore.load/1` then reads nothing. Started directly, the zone
  # runs in the sandbox owner `BezgelorDb.DataCase` shares with every process of the test, and is stopped with it.
  defp start_zone do
    instance_id = 940_000 + System.unique_integer([:positive])

    {:ok, _pid} =
      InstanceSupervisor.start_instance(@arcterra, instance_id, %{id: @arcterra, name: "Arcterra"})

    on_exit(fn -> InstanceSupervisor.stop_instance(@arcterra, instance_id) end)
    loaded({@arcterra, instance_id}, 3)
  end

  # A capital's spawns take longer to load than one call waits; Arcterra is asked again if the machine is slow.
  defp loaded(zone, 1), do: zone |> Instance.info() |> then(fn _ -> zone end)

  defp loaded(zone, attempts) do
    Instance.info(zone)
    zone
  catch
    :exit, _reason -> loaded(zone, attempts - 1)
  end

  # A character's accept of its quest, with nobody in view, as the server runs it.
  defp accept!(character, quest) do
    {_info, _out} =
      PlayerQuests.accept(info(character), quest, PlayerQuests.no_item(), %{
        visible_creatures: []
      })

    WriteBehind.flush(character.id, [:quests])
    :ok
  end

  defp info(character) do
    %{
      character: %{
        id: character.id,
        level: character.level,
        total_xp: character.total_xp || 0,
        rest_bonus_xp: 0,
        race: character.race,
        class: character.class,
        faction_id: character.faction_id
      },
      quests: QuestLog.new(DbStore.load(character.id)),
      guid: EntityId.player(character.id)
    }
  end

  # The context an accept is checked in, with nobody in view, at the time `now` given (the checks around the reset
  # read the reset the hand-in persisted, not the run's own date).
  defp accept_ctx(character, now) do
    %{
      visible_creatures: MapSet.new(),
      level: character.level,
      race: character.race,
      class: character.class,
      faction: character.faction_id,
      meets_prerequisite: fn _ -> true end,
      item: nil,
      now: now
    }
  end

  # The quest rows the store holds for the character, read through the server's own conversion. A Completed
  # quest keeps no objectives: its history row is the record, with the reset it names.
  defp persisted(id) do
    WriteBehind.flush(id, [:quests])

    for quest <- DbStore.load(id),
        do: %{
          id: quest.id,
          state: quest.state,
          objectives: quest.objectives,
          reset: quest.reset
        }
  end

  defp held(quest, state, objectives),
    do: %{id: quest, state: state, objectives: objectives, reset: nil}

  # The player's active quests in the zone, as the client is told them.
  defp zone_quests(zone, guid) do
    assert {:ok, {:list, quests}} = Instance.quest_command(zone, guid, :list)
    quests
  end

  # One killing blow on the unit: a refused or surviving hit is not `:killed`.
  defp defeated!(zone, unit_guid, guid) do
    assert %{entity: %{health: health}} = Instance.get_creature(zone, unit_guid)
    assert health > 0
    assert {:ok, :killed, _info} = damage(zone, unit_guid, guid, health)
    true
  end

  # The unit stands again as the one placed unit: the same guid, alive, with no other live one beside it. It is
  # polled only, never hit.
  defp wait_for_live!(zone, unit_guid, position, earlier_lives) do
    assert eventually(fn -> live?(zone, unit_guid) end, 10_000),
           "the Rimetusk did not come back as #{unit_guid}"

    assert [%{entity: %{guid: ^unit_guid}}] = creatures_of(zone, @rimetusk, position, 1_000.0)
    life = life(zone, unit_guid)
    assert life not in earlier_lives
    life
  end

  defp live?(zone, unit_guid) do
    case Instance.get_creature(zone, unit_guid) do
      %{ai: %{state: state}, despawned: despawned, entity: %{health: health}} ->
        state != :dead and despawned != true and is_integer(health) and health > 0

      _ ->
        false
    end
  end

  # The life of the unit now: a new one at every spawn and respawn.
  defp life(zone, unit_guid) do
    assert %{incarnation: incarnation} = Instance.get_creature(zone, unit_guid)
    incarnation
  end
end
