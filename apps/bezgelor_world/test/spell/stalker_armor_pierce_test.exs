defmodule BezgelorWorld.Spell.StalkerArmorPierceTest do
  @moduledoc """
  Impale and Shred pierce armor from Tier 4 on (build 16042, Spell4Effects dataBits04), through the
  damage spell each cast proxies:

    * Impale, "Pierces 30% Armor" (text 510597, no position named): the hit from the front (base 23758)
      as well as the one from behind or stealth (base 23759).
    * Shred, "If used from Behind or in Stealth, Shred pierces 38% Armor" (text 510470): the first press
      (base 23150) and the second press of the pair (base 23799). From the front neither pierces.

  Spell4 tier 1 is the ability's Tier 0, so Tier 4 is Spell4 tier 5.
  """
  use ExUnit.Case, async: true

  alias BezgelorCore.Telegraph
  alias BezgelorWorld.Spell.{Caster, DamageCalculator, PlayerProperties}

  @pos {100.0, 0.0, 100.0}
  @yaw 1.5
  @physical 1
  @armor 42

  defp stalker do
    %{
      guid: 0x2000_0001,
      type: :player,
      entity_type: 20,
      position: @pos,
      rotation: {@yaw, 0.0, 0.0},
      hit_radius: 1.0,
      faction: 166,
      level: 50,
      health: 10_000,
      max_health: 10_000,
      shield: 0,
      max_shield: 0,
      properties: PlayerProperties.base(5, 50) |> Map.merge(%{34 => 0.0, 35 => 10_000.0}),
      alive?: true,
      class: 5,
      vitals: %{8 => 100},
      abilities: [],
      action_set: [],
      auras: []
    }
  end

  # 2 m ahead of the Stalker: facing the same way it shows its back, turned round it shows its front.
  defp foe(side, armor) do
    yaw = if side == :behind, do: @yaw, else: @yaw + :math.pi()

    %{
      guid: 0x4000_0001,
      type: :creature,
      entity_type: 0,
      position: Telegraph.point_for_telegraph(@pos, @yaw + :math.pi() / 2, 2.0),
      rotation: {yaw, 0.0, 0.0},
      hit_radius: 1.0,
      faction: 171,
      level: 50,
      health: 5_000_000,
      max_health: 5_000_000,
      shield: 0,
      max_shield: 0,
      properties: %{
        33 => 0.0,
        101 => 0.0,
        58 => 0.0,
        164 => 0.0,
        34 => 0.0,
        102 => 0.0,
        @armor => armor
      },
      alive?: true,
      vitals: %{}
    }
  end

  # Variance 100%, and every chance roll fails.
  defp world(foe) do
    counter = :counters.new(1, [])

    %{
      units_near: fn _position, _radius -> [foe] end,
      unit: fn guid -> if guid == foe.guid, do: foe end,
      random: fn
        95, 103 -> 100
        1, 10_000 -> 9_999
        0, _total -> 0
      end,
      effect_id: fn ->
        :counters.add(counter, 1, 1)
        :counters.get(counter, 1)
      end
    }
  end

  defp run(_caster, [], _unit, _world, acc), do: acc

  defp run(caster, [{:schedule, delay, id} | rest], unit, world, acc) do
    {caster, more} = Caster.execute(caster, id, unit, delay, world)
    run(caster, rest ++ more, unit, world, acc ++ more)
  end

  defp run(caster, [_ | rest], unit, world, acc), do: run(caster, rest, unit, world, acc)

  # The hits of one press on the foe, as [{damage spell, amount}].
  defp hits(spell4_id, foe) do
    me = stalker()

    {caster, actions} =
      Caster.cast(Caster.new(), %{spell4_id: spell4_id, target_id: foe.guid}, me, 0)

    target = foe.guid

    caster
    |> run(actions, me, world(foe), actions)
    |> Enum.flat_map(fn
      {:impact, _ms, _unit, landed, _blocked} -> landed
      action -> [action]
    end)
    |> Enum.flat_map(fn
      {:damage, ^target, amount, %{spell4_id: child, root_spell4_id: ^spell4_id}} ->
        [{child, amount}]

      _ ->
        []
    end)
  end

  # Press `spell4_id` on the same foe without and with armor: `count` hits of `child`, each losing the
  # armor's mitigation less the share `pierce`.
  defp assert_pierce(spell4_id, side, child, count, pierce) do
    armored = foe(side, 10_000.0)
    mitigation = DamageCalculator.mitigation(armored, @physical)
    assert mitigation > 0.3 and mitigation < 0.75

    bare = hits(spell4_id, foe(side, 0.0))
    label = "Spell4 #{spell4_id} from #{side}"

    assert Enum.map(bare, &elem(&1, 0)) == List.duplicate(child, count),
           "#{label} landed #{inspect(bare)}"

    assert Enum.all?(bare, fn {_, amount} -> amount > 100 end)

    expected =
      for {^child, amount} <- bare, do: {child, round(amount * (1 - mitigation * (1 - pierce)))}

    landed = hits(spell4_id, armored)

    assert landed == expected,
           "#{label} should pierce #{pierce} of #{Float.round(mitigation, 3)} mitigation: " <>
             "#{inspect(landed)}, expected #{inspect(expected)}, without armor #{inspect(bare)}"
  end

  describe "Impale" do
    test "from the front pierces 30% armor at Tier 4 and Tier 8" do
      assert_pierce(59_358, :front, 59_367, 1, 0.3)
      assert_pierce(59_362, :front, 59_371, 1, 0.3)
    end

    test "from behind pierces the same 30%" do
      assert_pierce(59_358, :behind, 59_375, 1, 0.3)
      assert_pierce(59_362, :behind, 59_380, 1, 0.3)
    end

    test "below Tier 4 pierces nothing from either side" do
      assert_pierce(38_779, :front, 39_426, 1, 0.0)
      assert_pierce(38_779, :behind, 39_427, 1, 0.0)
      assert_pierce(59_356, :front, 59_366, 1, 0.0)
      assert_pierce(59_356, :behind, 59_374, 1, 0.0)
    end
  end

  describe "Shred" do
    test "the first press from behind pierces 38% armor at Tier 4 and Tier 8" do
      assert_pierce(59_232, :behind, 59_248, 3, 0.38)
      assert_pierce(59_236, :behind, 59_252, 3, 0.38)
    end

    test "the second press from behind pierces the same 38%" do
      assert_pierce(59_240, :behind, 59_256, 3, 0.38)
      assert_pierce(59_244, :behind, 59_260, 3, 0.38)
    end

    test "from the front neither press pierces" do
      assert_pierce(59_232, :front, 59_248, 3, 0.0)
      assert_pierce(59_240, :front, 59_256, 3, 0.0)
    end

    test "below Tier 4 neither press pierces from behind" do
      assert_pierce(38_765, :behind, 38_767, 3, 0.0)
      assert_pierce(38_766, :behind, 39_467, 3, 0.0)
      assert_pierce(59_231, :behind, 59_247, 3, 0.0)
      assert_pierce(59_239, :behind, 59_255, 3, 0.0)
    end
  end
end
