defmodule BezgelorWorld.Zone.ChallengeComingUpRosesTest do
  @moduledoc """
  "Coming Up Roses" (1053, the Growling Forest in Galeras) counts the defeat of the Roseguard (54653), which stood
  nowhere. It stands beside the Gleamrose at the challenge's own marker now (`designed_scenery.json`) and attacks who
  comes near: a player who walks there starts the challenge, is attacked, defeats it and has finished. The quest of the
  same name (9310: pluck the rose, defeat the Roseguard) can be done while it attacks. It is an item's imbuement: it is in
  the quest log only while an item that asks for it is worn.
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorWorld.ShiphandHelpers, only: [enter_sturdy: 3]

  alias BezgelorWorld.{Challenge, ClientUse, Faction}
  alias BezgelorWorld.Quest.MemoryStore

  @roses 1053
  @quest 9310
  @roseguard 54_653
  @gleamrose 54_650
  # An item for the Exiles that asks for the quest (Item2Imbuement 40229: ItemImbuement 57), worn in the implant slot.
  @item 40_229
  @slot 10
  # WorldZone 1005, the marker's own.
  @growling_forest 1005

  setup do
    {:ok, marker} = BezgelorData.get_world_location(Challenge.info(@roses).indicator)
    zone = start_zone(world_id: 51, instance_id: 853_000 + System.unique_integer([:positive]))

    {:ok,
     zone: zone, marker: marker, rose: {marker.position0, marker.position1, marker.position2}}
  end

  test "walking up to the Gleamrose and defeating the Roseguard finishes the challenge",
       %{zone: zone, marker: marker, rose: {x, y, z} = rose} do
    assert [%{entity: guard}] = creatures_of(zone, @roseguard, rose, marker.radius)
    assert [_] = creatures_of(zone, @gleamrose, rose, 1.0)

    # (`damage/4` below asks no faction: a player of either may fight it)
    for faction <- [166, 167] do
      unit = %{type: :creature, faction: guard.faction, creature_id: @roseguard}
      assert Faction.units_hostile?(%{type: :player, faction: faction}, unit), "#{faction}"
    end

    player =
      enter_sturdy(zone, connection(),
        id: 81_000 + System.unique_integer([:positive]),
        position: {x + 60.0, y, z},
        character: [level: 15, faction_id: 166]
      )

    Instance.zone_entered(zone, player, @growling_forest)
    assert eventually(fn -> match?(%{unlocked: true}, record(zone, player)) end, 3_000)
    # The first check only records where the player stands.
    Process.sleep(1_500)
    refute running?(zone, player)
    refute fights?(zone, guard, player)

    Instance.player_moved(zone, player, rose, nil)
    assert eventually(fn -> running?(zone, player) end, 4_000), "the walk in did not start it"
    assert record(zone, player).completion_count == 0
    # Nobody has hit it: it guards the rose by itself.
    assert eventually(fn -> fights?(zone, guard, player) end, 5_000),
           "it leaves a player at the rose alone"

    damage(zone, guard.guid, player, guard.max_health * 10)
    assert eventually(fn -> record(zone, player).completion_count == 1 end, 4_000)
    refute running?(zone, player)
    assert script_errors(zone) == []
  end

  test "at level 15, attacked, a player plucks the rose and defeats the Roseguard for the quest",
       %{zone: zone, rose: rose} do
    [%{entity: guard}] = creatures_of(zone, @roseguard, rose, 15.0)
    [%{entity: gleamrose}] = creatures_of(zone, @gleamrose, rose, 1.0)
    id = wearer()
    MemoryStore.save_quest(id, %{id: @quest, state: 1, flags: 0, objectives: [0, 0], reset: nil})

    # The health a level 15 character has, about; no more than that is needed.
    player =
      enter(zone, connection(),
        id: id,
        position: rose,
        health: 5_000,
        character: [level: 15, faction_id: 167]
      )

    assert eventually(fn -> fights?(zone, guard, player) end, 5_000),
           "it leaves a player at the rose alone"

    ClientUse.use!(zone, player, gleamrose.guid)

    assert eventually(fn -> match?([1, _], objectives(id)) end, 6_000),
           "the rose: #{inspect(objectives(id))}"

    damage(zone, guard.guid, player, guard.max_health * 10)

    assert eventually(fn -> objectives(id) == [1, 1] end, 4_000),
           "the Roseguard: #{inspect(objectives(id))}"

    assert {:ok, %{health: health}} = Instance.get_entity(zone, player)
    assert health > 0
    assert script_errors(zone) == []
  end

  # A character of the zone's own database connection (made after the zone starts) who wears the item.
  defp wearer do
    {_account, %{id: id}} =
      BezgelorDb.DataCase.account_with_character(%{race: 1, faction_id: 167, level: 15})

    BezgelorDb.Repo.insert!(%BezgelorDb.Schema.InventoryItem{
      character_id: id,
      item_id: @item,
      container_type: :equipped,
      slot: @slot
    })

    BezgelorDb.WornCache.invalidate(id)
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    id
  end

  defp objectives(id), do: get_in(MemoryStore.dump(id), [:quests, @quest, :objectives])

  defp fights?(zone, guard, player) do
    %{ai: ai} = Instance.get_creature(zone, guard.guid)
    ai.state == :combat and Map.has_key?(ai.threat_table, player)
  end

  defp challenges(zone, player), do: activity(zone, {:player_challenges, player}).challenges
  defp record(zone, player), do: challenges(zone, player).records[@roses]
  defp running?(zone, player), do: Map.has_key?(challenges(zone, player).active, @roses)
end
