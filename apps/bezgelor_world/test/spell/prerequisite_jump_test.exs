defmodule BezgelorWorld.Spell.PrerequisiteJumpTest do
  @moduledoc """
  Prerequisite type 86 (Jump): the unit is in a jump (Equal) or not (NotEqual). The rows of the client's attacks that
  a jump avoids ask NotEqual on their target; one field's float asks Equal.
  """
  use ExUnit.Case, async: true

  alias BezgelorCore.Telegraph
  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{Caster, PlayerProperties, Prerequisite}

  # 12848: NotEqual. 13876: Equal.
  @not_jumping 12_848
  @jumping 13_876
  @seismic_tremor 36_437
  @ground_and_pound 44_499
  @earthquake 77_247

  @boss_guid 0x4000_0001
  @origin {0.0, 0.0, 0.0}

  defp in_a_jump, do: %{since: now(), landed_at: nil, y: 1.0, falling?: false}
  defp now, do: System.monotonic_time(:millisecond)

  defp target(jump \\ nil),
    do: %{guid: 1, type: :player, position: @origin, rotation: @origin, jump: jump}

  defp boss(difficulty),
    do: %{guid: @boss_guid, position: {0.0, 0.0, 5.0}, rotation: @origin, difficulty: difficulty}

  # What `Spell.Caster.target_apply?/3` asks.
  defp lands?(id, target, caster),
    do: not Prerequisite.handled?(id) or Prerequisite.met?(id, target, caster)

  defp row(spell, id),
    do:
      Enum.find(Store.get_spell4_effects(spell), &(&1.id == id)) ||
        flunk("no row #{id} of #{spell}")

  test "the type has a rule, and the unit's jump is a key it reads" do
    assert 86 in Prerequisite.handled_types()
    assert :jump in Prerequisite.read_keys().optional
    assert Prerequisite.handled?(@not_jumping)
    # Moving (87) beside it still has none.
    refute Prerequisite.handled?(30_737)
  end

  test "NotEqual holds on the ground and fails in a jump; Equal the other way round" do
    assert Prerequisite.met?(@not_jumping, target())
    refute Prerequisite.met?(@not_jumping, target(in_a_jump()))
    refute Prerequisite.met?(@jumping, target())
    assert Prerequisite.met?(@jumping, target(in_a_jump()))
    # 6144: jumping or moving (87, no rule), what Detect Disguise (27820) asks.
    refute Prerequisite.met?(6_144, target())
    assert Prerequisite.met?(6_144, target(in_a_jump()))
  end

  test "a unit with no jump of its own, a creature, is on the ground" do
    assert Prerequisite.met?(@not_jumping, %{guid: 5, type: :creature})
    refute Prerequisite.met?(@jumping, %{guid: 5, type: :creature})
  end

  test "the rows of the attacks a jump avoids: they land on a player on the ground and not on one in a jump" do
    for {spell, id, difficulty} <- [
          {36_437, 75_900, 0},
          {36_437, 158_941, 1},
          {82_499, 217_149, 0},
          {72_140, 185_690, 0},
          {72_142, 185_692, 0},
          {71_111, 182_145, 0},
          {85_528, 224_820, 0},
          {87_260, 227_904, 0},
          {44_303, 101_967, 0},
          {63_506, 159_652, 0},
          {63_506, 186_642, 1}
        ] do
      prerequisite = Map.fetch!(row(spell, id), :prerequisiteIdTargetApply)
      assert lands?(prerequisite, target(), boss(difficulty)), "row #{id} on the ground"
      refute lands?(prerequisite, target(in_a_jump()), boss(difficulty)), "row #{id} in a jump"
    end
  end

  test "the control rows ask the same: on the ground they land now, which they never did" do
    for {spell, id} <- [
          {44_303, 101_994},
          {63_506, 159_653},
          {39_422, 86_292},
          {46_082, 107_807},
          {72_556, 187_226}
        ] do
      prerequisite = Map.fetch!(row(spell, id), :prerequisiteIdTargetApply)
      assert Prerequisite.met?(prerequisite, target(), boss(0)), "row #{id} on the ground"
      refute Prerequisite.met?(prerequisite, target(in_a_jump()), boss(0)), "row #{id} in a jump"
    end
  end

  test "Seismic Tremor's two damage rows: the one of the encounter's difficulty lands, not both" do
    [normal, veteran] =
      for id <- [75_900, 158_941],
          do: Map.fetch!(row(@seismic_tremor, id), :prerequisiteIdTargetApply)

    assert lands?(normal, target(), boss(0))
    refute lands?(veteran, target(), boss(0))
    refute lands?(normal, target(), boss(1))
    assert lands?(veteran, target(), boss(1))
  end

  test "asks_jump?/1 finds the type through other prerequisites" do
    assert Prerequisite.asks_jump?(@not_jumping)
    # 26484: 12848 and the difficulty, both by an OtherPrerequisite.
    assert Prerequisite.asks_jump?(26_484)
    refute Prerequisite.asks_jump?(14_409)
    refute Prerequisite.asks_jump?(0)
    refute Prerequisite.asks_jump?(nil)
  end

  # Mechathorn's Inversion Field (59225): its row 218670 casts the float (66485) every 250 ms at who is in a jump.
  test "a row that wants the jump: the Inversion Field floats only who jumps in it" do
    row = row(59_225, 218_670)
    assert row.dataBits07 == @jumping

    aura = %{
      caster_guid: @boss_guid,
      effect_id: row.id,
      periodic: %{kind: :proxy, spell4_id: row.dataBits01, effect: row}
    }

    tick = fn jump ->
      Caster.periodic_tick(aura, Map.put(target(jump), :alive?, true), caster_unit: boss(0))
    end

    assert tick.(nil) == []
    assert [{:proxy_tick, @boss_guid, %{spell4_id: 66_485, target_id: 1}}] = tick.(in_a_jump())
  end

  describe "through the caster" do
    # A player casts it at creatures: the server moves creatures by such a row, not players yet.
    defp caster_unit do
      %{
        guid: 0x2000_0001,
        type: :player,
        entity_type: 20,
        class: 1,
        race: 1,
        sex: 0,
        position: {100.0, 0.0, 100.0},
        rotation: @origin,
        hit_radius: 1.0,
        faction: 166,
        level: 24,
        health: 5_000,
        max_health: 5_000,
        shield: 0,
        max_shield: 0,
        properties: PlayerProperties.base(1, 24) |> Map.put(35, 300.0),
        alive?: true,
        vitals: %{},
        auras: [],
        abilities: [],
        action_set: []
      }
    end

    defp creature(n, jump) do
      %{
        guid: 0x4000_0000 + n,
        type: :creature,
        entity_type: 0,
        position: Telegraph.point_for_telegraph({100.0, 0.0, 100.0}, :math.pi() / 2, 5.0 + n),
        rotation: @origin,
        hit_radius: 1.0,
        faction: 171,
        level: 24,
        health: 1_000_000,
        max_health: 1_000_000,
        shield: 0,
        max_shield: 0,
        properties: %{},
        alive?: true,
        jump: jump
      }
    end

    defp world(units) do
      counter = :counters.new(1, [])

      %{
        units_near: fn _position, _radius -> units end,
        unit: fn guid -> Enum.find(units, &(&1.guid == guid)) end,
        random: fn
          95, 103 -> 100
          1, 10_000 -> 9_999
          low, _high -> low
        end,
        effect_id: fn ->
          :counters.add(counter, 1, 1)
          :counters.get(counter, 1)
        end
      }
    end

    defp flat(actions),
      do:
        Enum.flat_map(actions, fn
          {:impact, _, _, landed, _} -> landed
          a -> [a]
        end)

    test "Ground and Pound (44499): the damage row has no condition and lands on both; the push asks for the ground and moves only who stands there" do
      damage = row(@ground_and_pound, 102_615)
      push = row(@ground_and_pound, 176_114)
      assert Map.get(damage, :prerequisiteIdTargetApply) in [0, nil]
      assert Prerequisite.asks_jump?(push.prerequisiteIdTargetApply)

      me = caster_unit()
      [standing, jumping] = mobs = [creature(1, nil), creature(2, in_a_jump())]
      {c, actions} = Caster.cast(Caster.new(), %{spell4_id: @ground_and_pound}, me, 0)
      [{at, id} | _] = for {:schedule, at, id} <- actions, do: {at, id}
      {_c, actions} = Caster.execute(c, id, me, at, world([me | mobs]))
      landed = flat(actions)

      hurt = for {:damage, guid, _n, _source} <- landed, do: guid
      assert Enum.sort(hurt) == [standing.guid, jumping.guid]
      assert [standing.guid] == for({:forced_move, guid, _to} <- landed, do: guid)
    end

    # Who `spell` hurts when a creature casts it at `player`, as the Earthquake's channel does at each pulse.
    defp hurt_by(spell, player) do
      mondo = Map.put(creature(1, nil), :properties, %{35 => 100.0})
      request = %{spell4_id: spell, target_id: player.guid, user_initiated: false}
      {c, actions} = Caster.cast(Caster.new(), request, mondo, 0)
      [{at, id} | _] = for {:schedule, at, id} <- actions, do: {at, id}
      {_c, actions} = Caster.execute(c, id, mondo, at, world([mondo, player]))
      for {:damage, guid, _n, _source} <- flat(actions), uniq: true, do: guid
    end

    test "Mondo's Monstrosity's Earthquake asks in the spell, not in its rows: a pulse misses who is in a jump" do
      assert Store.get_spell4_casting(@earthquake)[:prerequisiteIdTargetCast] == @not_jumping,
             "an old Spell4Casting export: extract the tables again"

      refute Enum.any?(
               Store.get_spell4_effects(@earthquake),
               &Prerequisite.asks_jump?(Map.get(&1, :prerequisiteIdTargetApply))
             )

      player = caster_unit()
      assert hurt_by(@earthquake, player) == [player.guid]
      assert hurt_by(@earthquake, Map.put(player, :jump, in_a_jump())) == []
    end
  end
end
