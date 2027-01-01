defmodule BezgelorWorld.Progress.WatchedHuntsTest do
  @moduledoc """
  "The Protectors of Celestion" (8860, GitHub #1189): "Hunting animals in the presence of Aurin Hunters" earns reputation with
  the Protectors of Celestion, more the closer the hunter is (`BezgelorWorld.Zone.WatchedHunts`). Such a kill gave nothing.
  """
  use BezgelorDb.DataCase, async: false

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorData.Store
  alias BezgelorWorld.{CreatureManager, Progress}
  alias BezgelorWorld.Progress.MemoryStore
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor, WatchedHunts}

  @protectors 533
  # Hunter Stari.
  @hunter 47_224
  # Greenbough Grazer, a dawngrazer (faction 307), and the Greenbough Jabbit's kin, a critter (174).
  @grazer 30_447
  @grazer_faction 307
  @jabbit 49_281
  @jabbit_faction 174
  @exile 167
  @dominion 166
  @at {1000.0, -946.0, -2683.0}

  setup do
    world_id = 951_000 + System.unique_integer([:positive])
    {:ok, _} = InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "Test"})
    id = 1_189_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)

    on_exit(fn ->
      Progress.stop(id)
      InstanceSupervisor.stop_instance(world_id, 1)
      MemoryStore.reset(id)
    end)

    {:ok, world: world_id, id: id}
  end

  defp spawn_creature(world_id, creature_id, {x, y, z}, away, faction) do
    {:ok, guid} = CreatureManager.spawn_creature(1, {x + away, y, z}, world_id)

    :ok =
      Instance.update_creature({world_id, 1}, guid, fn c ->
        entity =
          %{c.entity | creature_id: creature_id, health: 30, level: 6, faction: faction}
          |> Map.put(:properties, %{33 => 0.0, 101 => 0.0, 58 => 0.0, 164 => 0.0})

        c
        |> Map.put(:entity, entity)
        |> Map.put(:spawn_def, %{faction1: faction, faction2: faction, entity_type: 0})
      end)

    guid
  end

  defp join(world_id, id, faction) do
    test = self()

    connection =
      spawn_link(fn ->
        loop = fn loop ->
          receive do
            message -> send(test, {:connection, message})
          end

          loop.(loop)
        end

        loop.(loop)
      end)

    player = %Entity{
      guid: EntityId.player(id),
      type: :player,
      name: "Hunter#{id}",
      level: 6,
      position: @at,
      rotation: {0.0, 0.0, 0.0},
      health: 600,
      max_health: 600
    }

    character = %{
      id: id,
      name: "Hunter#{id}",
      class: 1,
      race: 1,
      level: 6,
      total_xp: 0,
      faction_id: faction,
      active_path: 0,
      world_id: world_id,
      world_zone_id: 0,
      title: 0
    }

    :ok = Instance.enter({world_id, 1}, player, character, connection)
    {:ok, _} = Progress.start_tracker(connection, character)
    Progress.attach_zone(id, {world_id, 1}, player.guid)
    player.guid
  end

  # The reputation with the Protectors after a kill `away` metres from where the hunter stands.
  defp hunt(world_id, guid, id, away, {creature_id, faction} \\ {@grazer, @grazer_faction}) do
    prey = spawn_creature(world_id, creature_id, @at, away, faction)
    {:ok, :killed, _} = CreatureManager.damage_creature(world_id, prey, guid, 30)
    # (the zone has told the tracker when it answers, and the tracker takes its messages in order)
    _ = Instance.info({world_id, 1})
    {:ok, state} = Progress.state(id)
    Map.get(state.reputation, @protectors, 0.0)
  end

  test "a beast killed near a hunter raises the reputation, more the closer the hunter is", %{
    world: w,
    id: id
  } do
    spawn_creature(w, @hunter, @at, 0.0, 171)
    guid = join(w, id, @exile)

    assert hunt(w, guid, id, 25.0) == 5.0
    assert hunt(w, guid, id, 15.0) == 5.0 + 10.0
    assert hunt(w, guid, id, 5.0) == 5.0 + 10.0 + 15.0

    # Out of sight, a critter, and no animal at all (faction 170, a Dominion soldier's).
    assert hunt(w, guid, id, 35.0) == 30.0
    assert hunt(w, guid, id, 5.0, {@jabbit, @jabbit_faction}) == 30.0
    assert hunt(w, guid, id, 5.0, {@grazer, 170}) == 30.0
  end

  test "without a hunter near, and for the Dominion, a beast gives nothing", %{world: w, id: id} do
    guid = join(w, id, @dominion)
    assert hunt(w, guid, id, 5.0) == 0.0
    spawn_creature(w, @hunter, @at, 0.0, 171)
    assert hunt(w, guid, id, 5.0) == 0.0
  end

  test "every hunter who watches is an Aurin of the Exiles" do
    for id <- WatchedHunts.watchers() do
      assert {:ok, creature} = Store.get_creature_full(id)
      assert creature.factionId == 171, "creature #{id}"
      # Aurin, male and female.
      assert creature.unitRaceId in [74, 75], "creature #{id}"
    end
  end
end
