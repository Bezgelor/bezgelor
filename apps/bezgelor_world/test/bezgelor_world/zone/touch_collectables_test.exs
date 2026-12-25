defmodule BezgelorWorld.Zone.TouchCollectablesTest do
  @moduledoc """
  The Burned Journal (7192), "Collect Singed Pages" (QuestObjective 13192: VirtualCollect, virtual
  item 315, count 8, TargetGroup 8632 = Creature2 34983), player reports 730, 1542 and 1601: the
  pages stand in southern Malgrave and cannot be gathered. 34983 is a CollectableUnit (creation type
  8) with no activate spell, no activation prompt and no datacube, so the server counted neither a
  press nor a run into one.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.{MemoryStore, ObjectiveRules}
  alias BezgelorWorld.Zone.Instance

  @page 34_983
  # Where the three reports were filed, among the captured pages (world 1061).
  @reported {2864.0, -889.7, 4157.8}

  setup do
    id = 70_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    MemoryStore.save_quest(id, %{id: 7192, state: 1, flags: 2, objectives: [0], reset: nil})
    zone = start_zone(world_id: 1061, instance_id: 800_000 + System.unique_integer([:positive]))
    [page | _] = creatures_of(zone, @page, @reported, 60.0)

    {:ok, id: id, zone: zone, page: page}
  end

  defp progress(id),
    do: hd((id |> MemoryStore.dump() |> get_in([:quests, 7192]) || %{})[:objectives])

  defp join(zone, id, position) do
    guid =
      enter(zone, connection(), id: id, position: position, character: [level: 41], health: 9_000)

    collect_packets(200)
    guid
  end

  # 15 m from the page: out of its reach, and a step short enough to count as movement.
  defp beside(page) do
    {x, y, z} = page.entity.position
    {x, y, z - 15.0}
  end

  test "running into a page collects it, once", %{id: id, zone: zone, page: page} do
    far = beside(page)
    guid = join(zone, id, far)

    Instance.player_moved(zone, guid, far, nil)
    _ = Instance.info(zone)
    assert progress(id) == 0

    Instance.player_moved(zone, guid, page.entity.position, nil)
    _ = Instance.info(zone)
    assert progress(id) == 1, "running into the singed page did not collect it"

    Instance.player_moved(zone, guid, far, nil)
    Instance.player_moved(zone, guid, page.entity.position, nil)
    _ = Instance.info(zone)
    assert progress(id) == 1
  end

  test "pressing a page collects it, once", %{id: id, zone: zone, page: page} do
    guid = join(zone, id, beside(page))

    Instance.activate_unit(zone, guid, page.entity.guid, :plain)
    _ = Instance.info(zone)
    assert progress(id) == 1, "pressing the singed page did not collect it"

    Instance.activate_unit(zone, guid, page.entity.guid, :plain)
    _ = Instance.info(zone)
    assert progress(id) == 1
  end

  test "only the pages: collectables with something to press, and other kinds, stay as they were" do
    # The one creature of the rule among every quest objective in the client tables, and the one
    # among the Item and Collect challenge panes: Record Time's Data Beacon (33085, issue #982). And the Incongruous
    # Plushie (53556) of "Incongruous Implications" (9276), whose objective names no unit (`@virtual_named`).
    assert MapSet.to_list(ObjectiveRules.touch_collectables()) == [33_085, @page, 53_556]

    # Exile Supply Crate (a collectable with an activate spell), the Grimvoid Shipping Manifest
    # (a challenge collectable) and a race checkpoint of 10115 (a collectable, but no VirtualCollect).
    for creature_id <- [12_919, 54_220, 71_712],
        do: refute(ObjectiveRules.touch_collectable?(creature_id), "#{creature_id}")
  end
end
