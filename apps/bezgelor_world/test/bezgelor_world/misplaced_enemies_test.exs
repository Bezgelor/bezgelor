defmodule BezgelorWorld.MisplacedEnemiesTest do
  @moduledoc """
  Enemies of a quest map stood in the settlements of the open world (upstream issue 1002).

    * Camp Dustdevil, Galeras (report 2052): "Boss Xagg's Due" (4516) is played inside the Dust Stalker
      (`instances/dust-stalker.json`, world 1138), which spawns Boss Xagg (16707), the Bridge Controls
      (16733) and the exit panel (23758). Their objectives have no marker in Algoroc/Galeras (world 51),
      so the generator's guess round the quest giver put a second, level 19 Boss Xagg in the settlement.
    * Tremor Ridge, Algoroc (report 1200): "Finish Him!" (3770) is played aboard the Skull's Eye (world
      930), which the server does not run. Captain Thokov (13147) stands in for it in world 51; he stood in
      the town's road, 40 m from the quest giver. He now stands where the quest's own Skull's Eye link
      (WorldLocation2 9377, objective 7792) puts the ship, beside the Skull's Eye Access Panel Jabbithole
      saw (3348, -1044, -4297), in the Crystal Shards among the Deadstar packs.
    * Farshade Vale, Malgrave (issue 3416): the Pilot Taboro who gives "Expedition: The Gauntlet" (10132) stands in
      the expedition's shuttle. A copy of him stood 7 m from the Pilot Taboro of the open world.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.{Instances, Store}
  alias BezgelorWorld.DesignedSpawns

  @alizar 51

  @xagg 16_707
  @dust_stalker_units [16_707, 16_733, 23_758]
  # Where report 2052 stood in Camp Dustdevil.
  @camp_dustdevil [5425.1, -996.8, -2805.5]

  @thokov 13_147
  @escape_pod_terminal 13_306
  # Where report 1200 stood in Tremor Ridge, and the quest giver Deadeye Brightland (16622).
  @tremor_ridge [3833.9, -1016.7, -4615.4]
  # WorldLocation2 9377: the Skull's Eye in Algoroc, linked by objective 7792.
  @skulls_eye [3343.728, -1045.069, -4294.48]

  @isigrol 1061
  @gauntlet 2183
  @taboro_of_malgrave 49_812
  @taboro_of_the_shuttle 48_580

  defp dist([ax, ay, az], [bx, by, bz]),
    do: :math.sqrt((ax - bx) ** 2 + (ay - by) ** 2 + (az - bz) ** 2)

  defp designed(world, creature_id),
    do: for(s <- DesignedSpawns.for_world(world), s.creature_id == creature_id, do: s)

  # Creature2 id => the worlds of the instances whose `spawns` list it (any role).
  defp instance_units do
    for instance <- Instances.all(),
        spawn <- Map.get(instance, "spawns") || [],
        is_map(spawn),
        id <- ids(spawn["creature_id"]),
        reduce: %{} do
      acc -> Map.update(acc, id, [instance["world_id"]], &[instance["world_id"] | &1])
    end
  end

  defp ids(id) when is_integer(id), do: [id]
  defp ids(%{} = by_difficulty), do: Enum.filter(Map.values(by_difficulty), &is_integer/1)
  defp ids(_), do: []

  test "Boss Xagg and the Dust Stalker's panels have no designed spawn in the open world" do
    for id <- @dust_stalker_units do
      assert designed(@alizar, id) == [],
             "creature #{id} still has a designed spawn in world #{@alizar}"
    end
  end

  test "no designed hostile of Boss Xagg's Due stands in Camp Dustdevil" do
    near =
      for s <- DesignedSpawns.for_world(@alizar),
          s.creature_id == @xagg or (dist(s.position, @camp_dustdevil) < 40.0 and s.stand_in),
          do: {s.creature_id, s.label}

    assert near == []
  end

  test "no guessed open-world spawn stands in for a unit an instance spawns" do
    units = instance_units()

    strays =
      for {world_id, spawns} <- DesignedSpawns.all(),
          s <- spawns,
          homes = Map.get(units, s.creature_id),
          homes != nil and world_id not in homes,
          # The rule covers the guess for an objective with no marker; a friendly quest receiver of the
          # open world who also appears in an instance (Captain Milo 41201, Freight Supervisor Lola 71762)
          # is another rule's business.
          String.contains?(s.label || "", "has no marker"),
          String.ends_with?(s.label || "", ": guess"),
          do: {world_id, s.creature_id, s.label}

    assert strays == []
  end

  test "one Pilot Taboro stands in Farshade Vale: the one of the Gauntlet's shuttle stands in the shuttle alone" do
    assert designed(@isigrol, @taboro_of_the_shuttle) == []
    assert Enum.uniq(instance_units()[@taboro_of_the_shuttle]) == [@gauntlet]

    # Both offer a quest: the one in Malgrave the quest to come aboard, the other the expedition's.
    assert {:ok, %{questIdGiven00: 8924}} = Store.get_creature_full(@taboro_of_malgrave)
    assert {:ok, %{questIdGiven00: 10_132}} = Store.get_creature_full(@taboro_of_the_shuttle)

    assert {:ok, %{creature_spawns: captured}} = Store.get_creature_spawns(@isigrol)
    assert Enum.count(captured, &(&1.creature_id == @taboro_of_malgrave)) == 1
  end

  test "no quest giver an instance spawns is guessed at his quest's first marker outside it" do
    units = instance_units()

    strays =
      for {world_id, spawns} <- DesignedSpawns.all(),
          s <- spawns,
          homes = Map.get(units, s.creature_id),
          homes != nil and world_id not in homes,
          String.contains?(s.label || "", "giver at the first objective marker"),
          do: {world_id, s.creature_id, s.label}

    assert strays == []
  end

  test "Captain Thokov stands where the Skull's Eye is boarded, out of Tremor Ridge" do
    assert [thokov] = designed(@alizar, @thokov)
    assert dist(thokov.position, @skulls_eye) < 10.0
    assert dist(thokov.position, @tremor_ridge) > 400.0
    # Still a stand-in for the kill of 3770: he holds his fire until hit.
    assert thokov.stand_in
  end

  test "the Skull's Eye Escape Pod Terminal stands with him, not beside the quest giver" do
    assert [terminal] = designed(@alizar, @escape_pod_terminal)
    assert dist(terminal.position, @skulls_eye) < 10.0
    assert dist(terminal.position, @tremor_ridge) > 400.0
  end
end
