defmodule BezgelorWorld.Quest.IncongruousImplicationsTest do
  @moduledoc """
  "Incongruous Implications" (9276), the imbuement of the Shiny Loppstuff (40288): four objects of the West Glen. Three
  have an activate spell (1817). The "Incongruous Plushie" (53556) has none: the client writes "Activate" beside it but
  sends nothing for the key, so it is taken as the pages of The Burned Journal are, by running into it.
  """
  use BezgelorDb.DataCase
  import BezgelorWorld.ScriptCase

  alias BezgelorDb.{Repo, WornCache}
  alias BezgelorDb.Schema.InventoryItem
  alias BezgelorWorld.Quest.{MemoryStore, QuestLog}
  alias BezgelorWorld.Zone.Instance

  @quest 9276
  @item 40_288
  @plushie 53_556

  setup do
    zone = start_zone(world_id: 22, instance_id: 830_000 + System.unique_integer([:positive]))
    # (after the zone: its start gives the test a database connection of its own)
    character = create_character!(create_account("glen").id, %{level: 41, world_id: 22, world_zone_id: 1494})
    id = character.id
    Repo.insert!(%InventoryItem{character_id: id, item_id: @item, container_type: :equipped, slot: 10})
    WornCache.invalidate(id)
    MemoryStore.save_quest(id, %{id: @quest, state: QuestLog.state(:accepted), flags: 2, objectives: [0], reset: nil})
    on_exit(fn -> MemoryStore.reset(id) end)

    [plushie | _] = creatures_of(zone, @plushie, {1257.0, -788.81, -2804.0}, 1.0)
    {x, y, z} = plushie.entity.position
    beside = {x, y, z + 10.0}
    guid = enter(zone, connection(), id: id, position: beside, character: [level: 41], health: 9_000)
    collect_packets(200)
    {:ok, id: id, zone: zone, guid: guid, at: plushie.entity.position, beside: beside}
  end

  test "running into a plushie collects it, once", %{id: id, zone: zone, guid: guid, at: at, beside: beside} do
    for {position, collected} <- [{beside, 0}, {at, 1}, {beside, 1}, {at, 1}] do
      Instance.player_moved(zone, guid, position, nil)
      _ = Instance.info(zone)
      assert hd(MemoryStore.dump(id).quests[@quest].objectives) == collected
    end
  end
end
