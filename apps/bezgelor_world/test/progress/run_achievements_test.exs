defmodule BezgelorWorld.Progress.RunAchievementsTest do
  @moduledoc """
  Achievements that ask for the run the player is in. The dungeon ones for normal difficulty want a level
  of the dungeon or a rallied run (Prerequisite type 193): a player above those levels, scaled down on
  entry, gets them, and one that enters at its own level does not. The medals want the difficulty of the
  run as well (143), and the Genetic Archives ones a Prime level (290).
  """
  use BezgelorDb.DataCase, async: false

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorWorld.Progress
  alias BezgelorWorld.Progress.{Achievements, MemoryStore}
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @character_id 4_393
  # The Ruins of Kel Voreth, a level 25 dungeon; prerequisite 36602 asks for level 22 to 28.
  @kel_voreth 1336
  # "You defeated Grond the Corpsemaker on Normal difficulty", and Slavemaster Drokk.
  @grond 32_534
  @grond_defeated 2242
  @drokk 32_536
  @drokk_defeated 2244
  # "You completed a Bronze medal run in the Ruins of Kel Voreth" on Normal and on Prime difficulty: its public event.
  @kel_voreth_event 161
  @bronze_normal 2458
  @bronze_prime 2459
  # Experiment X-89 in the Genetic Archives: defeated at any Prime level (4738), and at Prime 1 (7181).
  @genetic_archives 1462
  @x89 49_198
  @x89_defeated 4738
  @x89_defeated_prime 7181

  setup do
    MemoryStore.reset(@character_id)

    on_exit(fn ->
      Progress.stop(@character_id)
      MemoryStore.reset(@character_id)
    end)
  end

  test "a player above the dungeon's levels gets its normal achievements in a rallied run" do
    enter(true, 50)
    assert defeats(@grond, @grond_defeated)
  end

  test "without the rally only a player of the dungeon's levels does" do
    enter(false, 50)
    refute defeats(@grond, @grond_defeated)
  end

  test "a player of the dungeon's levels needs no rally" do
    enter(false, 25)
    assert defeats(@grond, @grond_defeated)
  end

  test "the next run is asked anew" do
    enter(true, 50)
    assert defeats(@grond, @grond_defeated)
    enter(false, 50)
    refute defeats(@drokk, @drokk_defeated)
  end

  test "a medal counts for the difficulty of the run" do
    enter(false, 25)
    Progress.publish(@character_id, {:public_event, @kel_voreth_event, 1})
    assert Achievements.completed?(progress().achievements, @bronze_normal)
    refute Achievements.completed?(progress().achievements, @bronze_prime)

    enter(@kel_voreth, %{kind: :dungeon, difficulty: 1}, 50)
    Progress.publish(@character_id, {:level, 50})
    Progress.publish(@character_id, {:public_event, @kel_voreth_event, 1})
    assert Achievements.completed?(progress().achievements, @bronze_prime)
  end

  test "a raid boss counts at every Prime level, its Prime achievement at that level only" do
    enter(@genetic_archives, %{kind: :raid, difficulty: 1}, 50)
    assert defeats(@x89, @x89_defeated)
    refute Achievements.completed?(progress().achievements, @x89_defeated_prime)

    enter(@genetic_archives, %{kind: :raid, difficulty: 1, prime_level: 1}, 50)
    assert defeats(@x89, @x89_defeated_prime)
  end

  # The kill as the zone tells it, and whether the character has the achievement after it.
  defp defeats(creature_id, achievement_id) do
    Progress.publish(@character_id, {:kill, creature_id, 0})
    Achievements.completed?(progress().achievements, achievement_id)
  end

  defp progress do
    {:ok, state} = Progress.state(@character_id)
    state
  end

  defp enter(rally?, level),
    do: enter(@kel_voreth, %{kind: :dungeon, difficulty: 0, rally: rally?}, level)

  # World entry: the tracker first, then the zone.
  defp enter(world_id, run, level) do
    instance_id = System.unique_integer([:positive])
    instance = Map.merge(%{owner: nil, rally: false, prime_level: 0, defeated: []}, run)
    zone_data = %{id: world_id, name: "Run", instance: instance}
    {:ok, _} = InstanceSupervisor.start_instance(world_id, instance_id, zone_data)
    on_exit(fn -> InstanceSupervisor.stop_instance(world_id, instance_id) end)

    character = %{
      id: @character_id,
      name: "Runner",
      race: 1,
      class: 1,
      sex: 0,
      level: level,
      total_xp: 0,
      faction_id: 167,
      active_path: 0,
      world_id: world_id,
      world_zone_id: 0,
      title: 0
    }

    entity = %Entity{
      guid: EntityId.player(@character_id),
      type: :player,
      name: "Runner",
      level: level,
      position: {3_000.0, 0.0, 3_000.0},
      rotation: {0.0, 0.0, 0.0},
      health: 600,
      max_health: 600
    }

    connection = connection()
    {:ok, _} = Progress.start_tracker(connection, character)
    :ok = Instance.enter({world_id, instance_id}, entity, character, connection)
    # The zone has told the tracker before it answered.
    _ = progress()
  end

  defp connection do
    spawn_link(fn -> ignore() end)
  end

  defp ignore do
    receive do
      _ -> ignore()
    end
  end
end
