defmodule BezgelorWorld.Spell.AoeTargetGroupsTest do
  @moduledoc """
  Whom an area spell takes when its Spell4Base names an AoE TargetGroup (`targetGroupIdAoeGroup`, which the
  extracted Spell4Base lacks, so the ones read are written out in `Spell.AoeTargets`). A group is of Creature2 ids
  (type 1), of Faction2 ids (type 3) or of groups (type 11).

  The SuperMall's thrown catcher 77191 (the Ferris Wheel) is for the Festive, Mall and Nest Slanks, who are
  neutral to a player: neither a foe nor an ally, so the mechanic's flags took none of them.
  """
  use ExUnit.Case, async: false

  alias BezgelorWorld.Spell.AoeTargets

  @players [166, 167, 391]

  # {Spell4, factions, creatures}: groups.py of the client's Spell4Base, followed through type 11.
  @spells [
    {77_191, [], [68_121, 68_123, 72_562]},
    {77_323, [], [68_238]},
    {80_254, [], [68_238]},
    {77_692, [], [68_266, 68_286, 72_461, 72_464, 72_468]},
    {77_822, @players, []},
    {77_992, @players, []},
    {78_059, @players, []},
    {80_273, @players, []},
    {83_443, @players, [68_922]},
    {83_380, @players, []},
    # Snow Ball Barrage (Snow Man's Land).
    {84_032, @players, [73_132]},
    # The Medical Grenade (the Malgrave Trail): the people of both sides, through a group of groups.
    {35_834, [170, 171], [19_195, 33_173]},
    # The second cast of a Strain Mauler's Gorge, for his own spawn.
    {57_687, [], [53_457]},
    # Plushie Cannon (Creative Marketing): the Ascendancy's factions, as before.
    {31_757, [819, 820, 821, 881], []}
  ]

  test "each of the mall's listed spells is for the members of its group" do
    for {id, factions, creatures} <- @spells do
      assert {:group, f, c} = AoeTargets.disposition(%{id: id})
      assert Enum.sort(f) == factions, "Spell4 #{id}: factions #{inspect(f)}"
      assert Enum.sort(c) == creatures, "Spell4 #{id}: creatures #{inspect(c)}"
    end
  end

  test "the catcher takes the neutral slanks and neither a player nor another creature" do
    point = {0.0, 0.0, 0.0}

    unit = fn guid, type, faction, creature_id, x ->
      %{
        guid: guid,
        type: type,
        position: {x, 0.0, 0.0},
        rotation: {0.0, 0.0, 0.0},
        hit_radius: 1.0,
        faction: faction,
        creature_id: creature_id,
        level: 5,
        health: 100,
        max_health: 100,
        alive?: true
      }
    end

    slank = unit.(0x4000_0001, :creature, 988, 68_121, 1.0)
    nest_slank = unit.(0x4000_0002, :creature, 988, 72_562, 2.0)
    member = unit.(0x2000_0001, :player, 166, nil, 0.5)
    other = unit.(0x4000_0003, :creature, 988, 12_345, 0.8)
    units = [slank, nest_slank, member, other]

    cast = %{
      ground_position: point,
      spell4: %{id: 77_191, base_spell_id: 0}
    }

    caster = unit.(0x2000_0009, :player, 166, nil, -9.0)
    world = %{units_near: fn _at, _r -> units end}

    taken = AoeTargets.select(cast, caster, world, fn _unit, _caster -> false end)

    assert Enum.sort(Enum.map(taken, & &1.guid)) == [slank.guid, nest_slank.guid]
  end
end
