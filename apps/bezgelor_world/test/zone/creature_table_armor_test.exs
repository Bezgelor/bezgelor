defmodule BezgelorWorld.Zone.CreatureTableArmorTest do
  use ExUnit.Case, async: true

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.{CreatureProperties, CreatureViewers}
  alias BezgelorWorld.Spell.InterruptArmor
  alias BezgelorWorld.Zone.Creatures

  # Creature2 44940 Lumbering Hulker (difficulty 6): its spawns were captured with
  # interrupt armor 2 (stat 21).
  @hulker 44940
  # Creature2 4064: difficulty 0, a world object; the bare table default would give 1.
  @no_difficulty 4064

  defp armor(spawn_def),
    do: Enum.find_value(spawn_def[:stat_overrides] || [], &(&1.stat_id == 21 && &1.value))

  test "a spawn without a capture gets the table armor" do
    spawn_def =
      Creatures.with_table_armor(%{stat_overrides: [%{stat_id: 10, value: 38.0}]}, @hulker, 38)

    assert armor(spawn_def) == 2.0
  end

  test "a captured value is kept" do
    spawn_def = %{stat_overrides: [%{stat_id: 21, value: 0.0}]}
    assert Creatures.with_table_armor(spawn_def, @hulker, 38) == spawn_def
  end

  test "no armor for a creature without a difficulty" do
    assert Creatures.with_table_armor(%{}, @no_difficulty, 10) == %{}
  end

  # An instance encounter whose data states an interrupt armor decides it (its script sets it, and
  # a difficulty it names none for has none); the table only fills creatures whose data states
  # nothing.

  # Grond the Corpsemaker (Ruins of Kel Voreth): `"interrupt_armor": {"veteran": 4}`, so the
  # normal Grond (32534) has none.
  @grond_normal 32_534
  # Sim-Turret (Exile lane), New Player Experience: `"interrupt_armor": 0`.
  @sim_turret 73_494
  # Thundercall Storm-Weaver (Stormtalon's Lair trash, veteran): its data states no armor and it has
  # none of its own.
  @plain_trash 37_141

  test "an encounter that states armor only for veteran leaves the normal creature without table armor" do
    assert MapSet.member?(Creatures.encounter_armor_ids(), @grond_normal)
    spawn_def = %{stat_overrides: [%{stat_id: 10, value: 25.0}]}
    assert armor(Creatures.with_table_armor(spawn_def, @grond_normal, 25)) == nil
  end

  test "an encounter that states 0 gets no table armor (its script sets 0)" do
    assert MapSet.member?(Creatures.encounter_armor_ids(), @sim_turret)
    spawn_def = %{stat_overrides: [%{stat_id: 10, value: 1.0}]}
    assert armor(Creatures.with_table_armor(spawn_def, @sim_turret, 1)) == nil
  end

  test "a creature whose data states nothing still gets the table value" do
    refute MapSet.member?(Creatures.encounter_armor_ids(), @plain_trash)
    spawn_def = %{stat_overrides: [%{stat_id: 10, value: 50.0}]}
    assert armor(Creatures.with_table_armor(spawn_def, @plain_trash, 50)) == 2.0
  end

  # A creature's own InterruptArmor_Threshold (Creature2OverrideProperties 44) instead of the row's.
  # The Jabbithole column is what the archived page of that creature shows
  # (docs/research/2026-12-22-interrupt-armor-overrides.md).
  for {id, name, level, armor, row} <- [
        {31_667, "Optimized Memory Probe P2-Z", 50, -1.0, 12.0},
        {43_024, "Defragmentation Unit", 50, 3.0, 9.0},
        {48_176, "Performance Enhanced Malverine", 50, 7.0, 6.0},
        {55_042, "Phageborn Plaguebearer", 50, 5.0, 3.0},
        {49_503, "Genetic Mutation", 50, 3.0, nil},
        {48_283, "Intestinal Wall", 50, nil, 9.0},
        {68_732, "Varmintron (no difficulty)", 50, 5.0, nil}
      ] do
    test "#{name} gets its own armor #{inspect(armor)}, not the row's #{inspect(row)}" do
      assert armor(Creatures.with_table_armor(%{}, unquote(id), unquote(level))) == unquote(armor)
    end
  end

  # Buzzbing Hive (29689): its own armor is -1, its four spawns were captured with 0 points, and its
  # archived page shows -1.
  test "a creature that can't be interrupted is so where its spawn was captured with 0 points" do
    spawn_def = %{stat_overrides: [%{stat_id: 10, value: 19.0}, %{stat_id: 21, value: 0.0}]}
    spawn_def = Creatures.with_table_armor(spawn_def, 29_689, 19)
    assert [%{stat_id: 10, value: 19.0}, %{stat_id: 21, value: -1.0}] = spawn_def.stat_overrides
    # A definition prepared once stays as it is, and so does an armor a script gave its spawn.
    assert Creatures.with_table_armor(spawn_def, 29_689, 19) == spawn_def
    given = %{stat_overrides: [%{stat_id: 21, value: 2.0}]}
    assert Creatures.with_table_armor(given, 29_689, 19) == given
  end

  test "a captured value of 0 stays for a creature with a positive armor of its own" do
    spawn_def = %{stat_overrides: [%{stat_id: 21, value: 0.0}]}
    assert Creatures.with_table_armor(spawn_def, 43_024, 50) == spawn_def
  end

  # Kythria (59545): 3 points, all 3 back 10 s after the last was taken.
  test "the armor comes back at the creature's own time and count" do
    hit_at = 1_000_000
    c = armed(59_545, 3)

    left = Map.merge(c, %{interrupt_armor: 0, armor_hit_at: hit_at})
    assert Creatures.recharge_armor(left, hit_at + 9_999) == left
    assert %{interrupt_armor: 3, armor_hit_at: nil} = Creatures.recharge_armor(left, hit_at + 10_000)
  end

  # Lumbering Hulker (44940) has no recharge values of its own: the rows give 3 s and 2 points.
  test "without values of its own a creature's armor comes back at the row's time and count" do
    hit_at = 1_000_000
    left = Map.merge(armed(@hulker, 2), %{interrupt_armor: 0, armor_hit_at: hit_at})

    assert Creatures.recharge_armor(left, hit_at + 2_999) == left
    assert %{interrupt_armor: 2, armor_hit_at: nil} = Creatures.recharge_armor(left, hit_at + 3_000)
  end

  # Gorganus Rex (65163) gets 2 of his 12 back every 3 s.
  test "a creature whose own count is below its armor gets it back in steps" do
    hit_at = 1_000_000
    left = Map.merge(armed(65_163, 12), %{interrupt_armor: 0, armor_hit_at: hit_at})
    now = hit_at + 3_000
    assert %{interrupt_armor: 2, armor_hit_at: ^now} = Creatures.recharge_armor(left, now)
  end

  test "an interrupt armor aura leaves infinite armor infinite" do
    auras = %{1 => %{effect_unique_id: 1, interrupt_armor: 1}}
    assert InterruptArmor.with_auras(-1, auras) == -1
    assert InterruptArmor.with_auras(2, auras) == 3
    assert InterruptArmor.blocks?(%{interrupt_armor: InterruptArmor.with_auras(-1, auras)})
  end

  # Stat 21 as an int32: 0 would take the armor off the unit frame while every CC is still blocked.
  test "a CC on infinite armor shows its viewers infinite armor, also with an interrupt armor aura" do
    auras = %{1 => %{effect_unique_id: 1, interrupt_armor: 1}}

    assert told(31_667, -1, %{}) == [-1]
    assert told(31_667, -1, auras) == [-1]
    # The aura's point goes first: 3 of its own are left.
    assert told(43_024, 3, auras) == [3]
  end

  # The interrupt armor a creature's viewer is sent when a CC of one point hits it.
  defp told(creature_id, armor, auras) do
    guid = 0x7FFF_0000 + System.unique_integer([:positive, :monotonic])
    c = put_in(armed(creature_id, armor), [:entity, :guid], guid)
    cs = Creatures.new(51)
    cs = %{cs | creatures: %{guid => %{c | auras: auras}}}

    CreatureViewers.add(guid, self())
    assert {:blocked, _cs} = Creatures.interrupt_armor_hit(cs, guid)
    CreatureViewers.remove(guid, self())
    sent(guid)
  end

  defp sent(guid) do
    receive do
      {:"$gen_cast", {:send_packet, :server_entity_stat_update_integer, data}} ->
        {:ok, ^guid, reader} = data |> PacketReader.new() |> PacketReader.read_uint32()
        {:ok, 21, reader} = PacketReader.read_bits(reader, 5)
        {:ok, value, _reader} = PacketReader.read_uint32(reader)
        <<value::signed-32>> = <<value::32>>
        [value | sent(guid)]
    after
      0 -> []
    end
  end

  defp armed(creature_id, armor) do
    %{
      entity: %{guid: 0x7FFF_0001, creature_id: creature_id, level: 50},
      auras: %{},
      spawn_def: %{stat_overrides: [%{stat_id: 21, value: armor / 1}]}
    }
  end

  # The formula against the retail captures (NexusForever world database, final live
  # era): 48,189 of 48,270 captured spawns match.
  @tag timeout: 120_000
  test "the table armor matches the retail captures" do
    path = Application.app_dir(:bezgelor_data, "priv/data/creature_spawns.json")

    rows =
      for z <- Jason.decode!(File.read!(path))["zone_spawns"],
          s <- z["creature_spawns"],
          st = s["stat_overrides"],
          is_list(st),
          %{"value" => captured} <- [Enum.find(st, &(&1["stat_id"] == 21))] do
        level = Enum.find_value(st, 1, &(&1["stat_id"] == 10 && trunc(&1["value"])))
        trunc(captured) == trunc(CreatureProperties.property(s["creature_id"], level, 44))
      end

    assert length(rows) > 40_000
    assert Enum.count(rows, & &1) / length(rows) > 0.995
  end
end
