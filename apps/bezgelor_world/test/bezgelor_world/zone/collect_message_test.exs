defmodule BezgelorWorld.Zone.CollectMessageTest do
  @moduledoc """
  "Collect" in the real client: for a CollectableUnit (Creature2 CreationTypeEnum 8) without an activate spell it sends
  ClientLootItem naming the unit, and no activation packet. "Malevolent Marbles" (9544, the imbuement of a shield) asks for
  five each of three such units; their uses counted for an activation packet only, so the quest could not be done.
  """
  use BezgelorDb.DataCase
  import BezgelorWorld.ScriptCase

  alias BezgelorDb.{Repo, WornCache}
  alias BezgelorDb.Schema.InventoryItem
  alias BezgelorProtocol.Handler.PackedWorldHandler
  alias BezgelorProtocol.PacketWriter
  alias BezgelorWorld.Quest.{MemoryStore, ObjectiveRules, QuestLog}
  alias BezgelorWorld.Zone.Instance

  @quest 9544
  # The shield the quest imbues: its steps count for who wears it.
  @shield 48_446

  # Anti-Primal Nodule, Orb and Spheroid, each beside one of its captured places (world 1061).
  @marbles [
    {62_391, {4716.1, -918.9, -5304.2}},
    {62_392, {5689.8, -843.1, -5079.7}},
    {62_393, {5429.0, -877.0, -4248.1}}
  ]

  test "the client's Collect counts each kind of marble once a unit" do
    zone = start_zone(world_id: 1061, instance_id: 810_000 + System.unique_integer([:positive]))
    # (after the zone: its start gives the test a database connection of its own)
    id = create_character!(create_account("marbles").id, %{level: 50, world_id: 1061}).id
    Repo.insert!(%InventoryItem{character_id: id, item_id: @shield, container_type: :equipped, slot: 15})
    WornCache.invalidate(id)
    MemoryStore.save_quest(id, %{id: @quest, state: QuestLog.state(:accepted), flags: 2, objectives: [0, 0, 0], reset: nil})
    on_exit(fn -> MemoryStore.reset(id) end)

    for {{creature_id, at}, index} <- Enum.with_index(@marbles) do
      [marble | _] = creatures_of(zone, creature_id, at, 5.0)
      guid = enter(zone, connection(), id: id, position: at, character: [level: 50], health: 9_000)
      collect_packets(200)

      collect(zone, guid, marble.entity.guid)
      assert Enum.at(progress(id), index) == 1, "#{creature_id} was not collected: #{inspect(progress(id))}"
      # (straight to the zone: the connection may drop a repeat)
      Instance.loot(zone, guid, {:loot_item, marble.entity.guid})
      _ = Instance.info(zone)
      assert Enum.at(progress(id), index) == 1
      Instance.leave(zone, guid)
    end

    assert progress(id) == [1, 1, 1]
  end

  test "which units the client collects with it" do
    # The marbles, a Singed Page, the Celestial Lily, the Data Beacon and the Incongruous Plushie.
    for id <- [62_391, 62_392, 62_393, 34_983, 34_558, 33_085, 53_556],
        do: assert(ObjectiveRules.collected_unit?(id), "#{id}")

    # The Exile Supply Crate has an activate spell; a Roughback Grazer is no collectable.
    for id <- [12_919, 34_773], do: refute(ObjectiveRules.collected_unit?(id), "#{id}")
  end

  defp progress(id), do: (id |> MemoryStore.dump() |> get_in([:quests, @quest]) || %{})[:objectives]

  defp collect({world_id, instance_id} = zone, guid, unit) do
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
end
