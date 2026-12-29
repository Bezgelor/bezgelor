defmodule BezgelorWorld.Zone.TouchCollectablesTest do
  @moduledoc """
  The Burned Journal (7192), "Collect Singed Pages" (QuestObjective 13192: VirtualCollect, virtual
  item 315, count 8, TargetGroup 8632 = Creature2 34983), player reports 730, 1542 and 1601: the
  pages stand in southern Malgrave and could not be gathered. 34983 is a CollectableUnit (creation type
  8) with no activate spell, no activation prompt and no datacube, so the server counted no press. Its row has a prompt of
  its own ("Collect"), and a recording of the live game shows it pressed; running into one collects nothing (issue #3753,
  https://www.youtube.com/watch?v=zj7Ykms7Klo&t=1531).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.Handler.PackedWorldHandler
  alias BezgelorProtocol.PacketWriter
  alias BezgelorWorld.Quest.{MemoryStore, ObjectiveRules}
  alias BezgelorWorld.Zone.Instance

  @page 34_983
  # Where the three reports were filed, among the captured pages (world 1061).
  @reported {2864.0, -889.7, 4157.8}

  setup do
    id = with_quest()
    zone = start_zone(world_id: 1061, instance_id: 800_000 + System.unique_integer([:positive]))
    [page | _] = creatures_of(zone, @page, @reported, 60.0)

    {:ok, id: id, zone: zone, page: page}
  end

  defp with_quest do
    id = 70_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    MemoryStore.save_quest(id, %{id: 7192, state: 1, flags: 2, objectives: [0], reset: nil})
    id
  end

  # F "Collect" in the real client: ClientLootItem (owner 32, loot 32, request 1) naming the page, inside
  # ClientPackedWorld, through the connection's handler.
  defp collect({world_id, instance_id} = zone, guid, page) do
    unit = page.entity.guid

    body =
      PacketWriter.new()
      |> PacketWriter.write_bits(unit, 32)
      |> PacketWriter.write_bits(unit, 32)
      |> PacketWriter.write_bits(0, 1)
      |> PacketWriter.to_binary()

    inner = <<0x014F::little-16, body::binary>>
    session = %{world_id: world_id, instance_id: instance_id, entity_guid: guid}
    packed = <<0, byte_size(inner) + 4::little-32, inner::binary>>
    assert {:ok, _} = PackedWorldHandler.handle(packed, %{connection_type: :world, session_data: session})
    _ = Instance.info(zone)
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

  test "riding up to a page and standing on it collects nothing", %{id: id, zone: zone, page: page} do
    far = beside(page)
    guid = join(zone, id, far)

    Instance.player_moved(zone, guid, far, nil)
    _ = Instance.info(zone)
    assert progress(id) == 0

    Instance.player_moved(zone, guid, page.entity.position, nil)
    _ = Instance.info(zone)
    assert progress(id) == 0, "the page was collected without a press"

    # (it is still there to be pressed)
    refute page.entity.guid in Instance.hidden_units(zone, guid)
    collect(zone, guid, page)
    assert progress(id) == 1
  end

  test "Collect, the message the client sends, takes a page once and from that player's view alone", %{
    id: id,
    zone: zone,
    page: page
  } do
    unit = page.entity.guid
    guid = join(zone, id, page.entity.position)
    other_id = with_quest()
    other = join(zone, other_id, page.entity.position)

    collect(zone, guid, page)
    assert progress(id) == 1, "pressing the singed page did not collect it"
    assert unit in Instance.hidden_units(zone, guid)
    refute unit in Instance.hidden_units(zone, other)
    assert progress(other_id) == 0

    # (straight to the zone: the connection may drop a repeat)
    Instance.loot(zone, guid, {:loot_item, unit})
    _ = Instance.info(zone)
    assert progress(id) == 1

    collect(zone, other, page)
    assert progress(other_id) == 1
    assert progress(id) == 1
  end

  test "the day-one bot presses a page and does not fight it" do
    assert BezgelorWorld.DayOne.Knowledge.usable?(@page)
  end

  test "a reward pane's collectable with a prompt of its own is pressed, one without is touched too, others stay as they were" do
    # The one creature with such a prompt among the panes of every VirtualCollect objective in the client tables.
    # And the Incongruous Plushie (53556) of "Incongruous Implications" (9276), whose objective names no unit (`@virtual_named`).
    assert MapSet.to_list(ObjectiveRules.press_collectables()) == [@page, 53_556]
    # The one without among the Item and Collect challenge panes: Record Time's Data Beacon (33085, issue #982).
    assert MapSet.to_list(ObjectiveRules.touch_collectables()) == [33_085]

    # Exile Supply Crate (a collectable with an activate spell), the Grimvoid Shipping Manifest
    # (a challenge collectable) and a race checkpoint of 10115 (a collectable, but no VirtualCollect).
    for creature_id <- [12_919, 54_220, 71_712],
        do: refute(ObjectiveRules.touch_collectable?(creature_id), "#{creature_id}")
  end
end
