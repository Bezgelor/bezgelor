defmodule BezgelorProtocol.Packets.World.ServerEntityCreateUnitNameTest do
  @moduledoc """
  The entity-create packet that `from_creature/1` builds carries the creature's unit name id
  (`BezgelorData.UnitNameGroups.name_id/1`), if it has one, in its third unknown structure (type 1,
  the 18-bit value), because the client matches a TargetGroup of type 9 against that value
  (unit+0x140) and not against the creature id: without it the client never offers the talk of a
  TalkToTargetGroup objective such as "Rescue Trapped Aurin" (quest 6671, group 3665 = Frazzle
  30923), nor marks a creature for a step of such a group.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.UnitNameGroups
  alias BezgelorProtocol.Packets.World.ServerEntityCreate
  alias BezgelorProtocol.PacketWriter

  @frazzle 30_923
  @frizz 30_924
  # A creature no TargetGroup of type 9 lists (the test unit of Creature2 id 1).
  @unlisted 1

  defp state(creature_id) do
    %{
      entity: %BezgelorCore.Entity{
        guid: 0x4000_0001,
        type: :creature,
        level: 7,
        position: {1177.8, -933.2, -3078.6},
        rotation: {0.0, 0.0, 0.0},
        health: 100,
        max_health: 100,
        creature_id: creature_id,
        faction: 363
      },
      template: %{display_info: 28_125, max_health: 100, level: 7},
      spawn_def: %{entity_type: 0, faction1: 363, faction2: 363}
    }
  end

  defp bits(packet) do
    {:ok, writer} = ServerEntityCreate.write(packet, PacketWriter.new())
    byte_size(writer |> PacketWriter.flush_bits() |> PacketWriter.to_binary()) * 8
  end

  test "the type 9 groups list the Aurin of A Fiery Escape and not an unrelated creature" do
    assert UnitNameGroups.member?(@frazzle)
    assert UnitNameGroups.member?(@frizz)
    refute UnitNameGroups.member?(@unlisted)
  end

  test "a creature a type 9 group lists sends its id, one that none lists does not" do
    assert %{unit_name_id: @frazzle} = ServerEntityCreate.from_creature(state(@frazzle))
    assert %{unit_name_id: 0} = ServerEntityCreate.from_creature(state(@unlisted))
  end

  test "the members of a group whose units are stated instead send none (GitHub 1021)" do
    # Blackfrost Security and Blackfrost Analyst, listed by the groups of Toxin Feeders (5347) and
    # Neurotoxin Samples (5348): with their id in the packet the client marks them for those quests. So too the
    # troopers of quest 8945 for Xenophobia (7896, GitHub 3493) and a Gallow Miner for Purging the Truth(bound).
    for id <- [22_680, 22_681, 50_303, 50_304, 50_305, 22_890] do
      refute UnitNameGroups.member?(id)
      assert %{unit_name_id: 0} = ServerEntityCreate.from_creature(state(id))
    end
  end

  # quest => {type 9 group of its step, the creatures that stand for it, the ids they send}
  @stood_for [
    {"Toxin Feeders", 2351, [23_301, 23_302], [22_680, 22_681]},
    {"Neurotoxin Samples", 6209, [23_301, 23_302], [22_680, 22_681]},
    {"Yeti Extermination", 1584, [16_630, 16_631, 16_632], [16_040, 16_041, 16_042]},
    {"Cavern Clearing (challenge 44)", 1609, [16_630, 16_631, 16_632], [16_040, 16_041, 16_042]},
    {"Xenophobia", 7090, [56_489, 38_079, 38_083, 56_490, 38_082],
     [50_243, 50_302, 50_303, 50_304, 50_305]},
    {"Purging the Truth(bound)", 2362,
     [22_456, 23_656, 23_657, 22_458, 23_658, 22_460, 23_660, 23_519],
     [23_050, 23_051, 23_052, 23_053, 22_890, 22_807, 22_809, 23_050]},
    {"Transistor Tampering (path mission 2240)", 6780,
     [41_700, 48_338, 48_339, 48_340, 48_341, 48_342, 48_343, 48_344], List.duplicate(48_760, 8)},
    {"Transistor Tamperin' (path mission 2450)", 6815,
     [48_546, 48_547, 48_548, 48_549, 48_550, 48_551, 48_552, 48_553], List.duplicate(48_878, 8)},
    {"Searching For Scrap (path missions 2204, 2382)", 7050, [46_406, 46_571, 62_123],
     [47_435, 47_436, 47_435]}
  ]

  for {quest, group_id, creatures, ids} <- @stood_for do
    test "#{quest}: the creatures that stand for group #{group_id} send ids the group lists" do
      {:ok, %{type: 9} = group} = BezgelorData.Store.get(:target_groups, unquote(group_id))
      listed = for i <- 0..6, id = Map.get(group, :"data#{i}"), id not in [0, nil], do: id

      sent =
        for id <- unquote(creatures),
            do: ServerEntityCreate.from_creature(state(id)).unit_name_id

      assert sent == unquote(ids)
      assert Enum.all?(sent, &(&1 in listed))
    end
  end

  # Group 1609 (challenge 44) lists the "Cave Entrance" units, whose ids the Icemaw yetis send.
  @sends_none [{1609, 16_040}, {1609, 16_041}, {1609, 16_042}]

  test "every creature that a type 9 group stands for sends an id of that group" do
    wrong =
      for %{type: 9} = group <- BezgelorData.Store.list(:target_groups),
          listed = for(i <- 0..6, id = Map.get(group, :"data#{i}"), id not in [0, nil], do: id),
          unit <- UnitNameGroups.units(group),
          sent = UnitNameGroups.name_id(unit),
          sent not in listed,
          do: {group.id, unit, sent}

    assert Enum.sort(wrong) == for({group_id, unit} <- @sends_none, do: {group_id, unit, 0})
  end

  test "a creature whose id the stated units send does not send it, though another group lists it" do
    # The "Cave Entrance" units: group 1584 (Yeti Extermination) and group 1609 (challenge 44).
    for id <- [16_040, 16_041, 16_042], do: assert(UnitNameGroups.name_id(id) == 0)
  end

  test "the structure is type 1: 2 + 32 + 18 bits instead of type 0's 2 + 1" do
    plain = ServerEntityCreate.from_creature(state(@unlisted))
    named = ServerEntityCreate.from_creature(state(@frazzle))

    assert named.unit_name_id == @frazzle
    # 49 more bits, whatever the padding of the last byte.
    assert bits(named) - bits(plain) in [48, 56]
  end
end
