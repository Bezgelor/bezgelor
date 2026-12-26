defmodule BezgelorWorld.Spell.DistributedDamageTest do
  @moduledoc """
  DistributedDamage: the units a row hits share its damage (Warrior Rive).
  """
  use ExUnit.Case, async: true

  alias BezgelorCore.Telegraph
  alias BezgelorWorld.Spell.{Caster, DamageCalculator, PlayerProperties}

  @pos {100.0, 0.0, 100.0}
  @yaw 1.5
  @warrior 1

  defp player(level, extra) do
    Map.merge(
      %{
        guid: 0x2000_0001,
        type: :player,
        entity_type: 20,
        class: @warrior,
        race: 1,
        sex: 0,
        position: @pos,
        rotation: {@yaw, 0.0, 0.0},
        hit_radius: 1.0,
        faction: 166,
        level: level,
        health: 1_000,
        max_health: 5_000,
        shield: 0,
        max_shield: 0,
        properties: PlayerProperties.base(@warrior, level) |> Map.put(35, 300.0),
        alive?: true,
        vitals: %{},
        auras: [],
        abilities: [],
        action_set: []
      },
      extra
    )
  end

  defp creature(n, position) do
    %{
      guid: 0x4000_0000 + n,
      type: :creature,
      entity_type: 0,
      position: position,
      rotation: {0.0, 0.0, 0.0},
      hit_radius: 1.0,
      faction: 171,
      level: 24,
      health: 1_000_000,
      max_health: 1_000_000,
      shield: 0,
      max_shield: 0,
      properties: %{},
      alive?: true
    }
  end

  defp ahead(distance, degrees_left \\ 0),
    do:
      Telegraph.point_for_telegraph(
        @pos,
        @yaw + :math.pi() / 2 + degrees_left * :math.pi() / 180,
        distance
      )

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

  describe "DistributedDamage (Warrior Rive, 88012)" do
    defp rive(mobs) do
      me = player(24, %{})
      {c, actions} = Caster.cast(Caster.new(), %{spell4_id: 88012}, me, 0)
      [{at, id}] = for {:schedule, at, id} <- actions, do: {at, id}
      {_c, actions} = Caster.execute(c, id, me, at, world([me | mobs]))
      for {:damage, guid, n, _source} <- flat(actions), do: {guid, n}
    end

    test "the units it hits share its damage" do
      [{_, alone}] = rive([creature(1, ahead(2.0))])
      assert alone > 0

      shared = rive([creature(1, ahead(2.0)), creature(2, ahead(2.0, 10))])
      assert length(shared) == 2
      for {_, n} <- shared, do: assert(abs(n - alone / 2) <= 1)
    end
  end

  # dataBits03 is the most of the total one unit takes: text 767235 for Rive's Tier 8 (row 230673, 0.7), text
  # 569619 for row 221158 (0.2).
  describe "the most one unit takes (dataBits03)" do
    @distributed_damage 0x21
    @rive 88_012
    @rive_tier_8 88_118

    # What each of `count` units takes from the spell's rows, in the rows' order, and the whole damage of its
    # DistributedDamage row (these units have no armor).
    defp hits(spell4_id, count, extra \\ %{}) do
      mobs = for n <- 1..count, do: creature(n, ahead(2.0, (n - 1) * 5))
      me = player(24, extra)
      {c, actions} = Caster.cast(Caster.new(), %{spell4_id: spell4_id}, me, 0)
      [{at, id}] = for {:schedule, at, id} <- actions, do: {at, id}
      {_c, actions} = Caster.execute(c, id, me, at, world([me | mobs]))
      landed = for {:damage, guid, n, _source} <- flat(actions), do: {guid, n}

      row =
        Enum.find(
          BezgelorData.Store.get_spell4_effects(spell4_id),
          &(&1.effectType == @distributed_damage)
        )

      {for(m <- mobs, do: for({guid, n} <- landed, guid == m.guid, do: n)),
       DamageCalculator.base_value(me, hd(mobs), row)}
    end

    # Each unit's hit from the DistributedDamage row (the first of its spell) is `share` of the whole.
    defp assert_share(spell4_id, count, share) do
      {taken, total} = hits(spell4_id, count)
      assert total > 100

      for [n | _] <- taken do
        assert_in_delta n,
                        total * share,
                        1,
                        "#{spell4_id} on #{count}: a unit took #{n} of #{total}, not #{share} of it"
      end

      assert length(taken) == count and [] not in taken
    end

    test "a lone target of Tier 8 Rive takes 70% of the total" do
      assert_share(@rive_tier_8, 1, 0.7)
    end

    test "two and more targets of Tier 8 Rive, each under 70%, still share the whole total" do
      assert_share(@rive_tier_8, 2, 1 / 2)
      assert_share(@rive_tier_8, 3, 1 / 3)
      assert_share(@rive_tier_8, 5, 1 / 5)
    end

    test "a cap under an even share holds for each of several targets" do
      # Row 221158: at most 20 % for each foe (text 569619).
      for count <- 1..5, do: assert_share(83_670, count, 0.2)
    end

    test "a row whose dataBits03 is 1.0 or more caps nothing" do
      # Rive before Tier 8 has 1.0, 75433 has 100.0.
      for spell4_id <- [@rive, 75_433],
          count <- [1, 2],
          do: assert_share(spell4_id, count, 1 / count)
    end

    test "Rive's shield damage is a row of its own: neither shared nor capped" do
      # Row 231188 (Damage): 10% of the Warrior's shield, to each target.
      for count <- [1, 2] do
        {taken, _total} = hits(@rive_tier_8, count, %{shield: 4_000, max_shield: 5_000})
        assert length(taken) == count
        for [_shared, shield] <- taken, do: assert_in_delta(shield, 400, 1)
        assert Enum.all?(taken, &(length(&1) == 2))
      end
    end
  end
end
