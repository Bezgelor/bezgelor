defmodule BezgelorWorld.Quest.OsunHurdlesTest do
  @moduledoc """
  "Osun Hurdles" (6726, objective 10413, GitHub #1375): the spears stand on the barricade a player has lashed them to
  (`BezgelorWorld.Scripts.OsunHurdles`).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Scripts.OsunHurdles

  @moduletag timeout: 300_000

  @world 22
  @quest 6726
  @barricade 30_861
  # Two captured barricades stand here, 6 m from each other.
  @at {-1085.2, -878.9, -972.0}

  setup do
    id = 672_600 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    zone =
      start_zone(
        world_id: @world,
        instance_id: 867_000 + System.unique_integer([:positive]),
        load_timeout: 240_000,
        scripts: [{:map, @world, OsunHurdles, nil}]
      )

    {:ok, id: id, zone: zone}
  end

  defp on_quest(id),
    do: MemoryStore.save_quest(id, %{id: @quest, state: 1, flags: 2, objectives: [0], reset: nil})

  defp soldier(zone, id),
    do:
      enter(zone, connection(),
        id: id,
        position: @at,
        character: [level: 20, faction_id: 166],
        health: 5_000_000
      )

  defp barricades(zone), do: creatures_of(zone, @barricade, @at, 8.0)
  defp spears(zone), do: creatures_of(zone, OsunHurdles.spears(), @at, 60.0)
  defp progress(id), do: MemoryStore.dump(id).quests[@quest].objectives

  test "the script runs on the continent" do
    assert {OsunHurdles, nil} in BezgelorWorld.Script.Registry.lookup(:map, @world)
  end

  test "lashed spears stand on their barricade, for their player, until the quest is dropped", %{
    id: id,
    zone: zone
  } do
    on_quest(id)
    guid = soldier(zone, id)
    assert [one, _other] = barricades(zone)
    assert spears(zone) == []

    Instance.activate_unit(zone, guid, one.entity.guid, :cast, 1)
    assert eventually(fn -> spears(zone) != [] end, 8_000)
    assert progress(id) == [1]

    assert [wall] = spears(zone)
    assert wall.spawn_def.only_for == guid
    {x, y, z} = one.entity.position
    {a, b, c} = wall.entity.position
    assert_in_delta x, a, 0.01
    assert_in_delta y, b, 0.01
    assert_in_delta z, c, 0.01

    # The barricade under them stays in the player's view and takes no second bundle.
    assert BezgelorWorld.Zone.PlayerQuests.kept_when_used?(@barricade)
    Instance.activate_unit(zone, guid, one.entity.guid, :cast, 2)
    Process.sleep(4_000)
    assert progress(id) == [1]
    assert length(spears(zone)) == 1

    Instance.quest_abandon(zone, guid, @quest)
    assert eventually(fn -> spears(zone) == [] end, 3_000)
  end

  test "a player without the quest lashes nothing", %{id: id, zone: zone} do
    guid = soldier(zone, id)
    [one | _] = barricades(zone)
    Instance.activate_unit(zone, guid, one.entity.guid, :cast, 1)
    Process.sleep(4_000)
    assert spears(zone) == []
  end
end
