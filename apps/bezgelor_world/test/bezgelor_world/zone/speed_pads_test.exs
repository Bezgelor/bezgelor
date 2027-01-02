defmodule BezgelorWorld.Zone.SpeedPadsTest do
  @moduledoc """
  The trigger geometry of the hoverboard speed pads (`Zone.SpeedPads`): a pad
  fires when a mounted player's movement segment passes within its radius, not
  only when the movement ends on it. Pad -> spell data:
  `apps/bezgelor_data/priv/data/speed_pads.json`; the boosts' spell rows:
  `docs/design/designed-values.md`, "Speed pads".
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.Caster
  alias BezgelorWorld.Zone.SpeedPads

  @pad %{
    guid: 900,
    creature_id: 73_461,
    spell4_id: 85_424,
    position: {10.0, 0.0, 0.0},
    radius: 2.0,
    cooldown_ms: 1_000,
    kind: "speed_boost"
  }

  describe "crossed/3" do
    test "a segment through the pad's radius hits it" do
      assert [%{guid: 900}] = SpeedPads.crossed([@pad], p(0.0, 0.0, 0.0), p(20.0, 0.0, 0.0))
    end

    test "a segment that misses by more than the radius does not" do
      assert [] = SpeedPads.crossed([@pad], p(0.0, 3.0, 0.0), p(20.0, 3.0, 0.0))
    end

    test "a graze just inside the radius hits; just outside, not" do
      assert [_] = SpeedPads.crossed([@pad], p(0.0, 1.9, 0.0), p(20.0, 1.9, 0.0))
      assert [] = SpeedPads.crossed([@pad], p(0.0, 2.1, 0.0), p(20.0, 2.1, 0.0))
    end

    test "a fast crossing whose endpoints are both off the pad still hits it" do
      # A boosted board: 30 units apart, the pad midway. The endpoints are 15
      # and 13 units from it, the segment passes through it.
      assert [_] = SpeedPads.crossed([@pad], p(-5.0, 0.0, 0.0), p(25.0, 0.0, 0.0))
    end

    test "the segment is 3D: a move above the pad does not hit it" do
      assert [] = SpeedPads.crossed([@pad], p(0.0, 0.0, 5.0), p(20.0, 0.0, 5.0))
    end

    test "a pad beyond the end of the segment is not hit" do
      assert [] = SpeedPads.crossed([@pad], p(-20.0, 0.0, 0.0), p(-10.0, 0.0, 0.0))
    end

    test "a move that starts and ends on the pad hits it" do
      assert [_] = SpeedPads.crossed([@pad], p(10.0, 0.0, 0.0), p(10.0, 0.0, 0.0))
    end

    test "a segment 2 m from a ring's centre crosses the ring's radius, not the old 1 m one" do
      ring = %{@pad | creature_id: 73_416, spell4_id: 85_483, radius: 8.8, kind: "holoring"}
      assert [_] = SpeedPads.crossed([ring], p(10.0, 2.0, -20.0), p(10.0, 2.0, 20.0))

      assert [] =
               SpeedPads.crossed([%{ring | radius: 1.0}], p(10.0, 2.0, -20.0), p(10.0, 2.0, 20.0))
    end

    test "several pads on one path all fire" do
      other = %{@pad | guid: 901, position: {18.0, 0.0, 0.0}}

      assert [900, 901] =
               [@pad, other]
               |> SpeedPads.crossed(p(1.0, 0.0, 0.0), p(20.0, 0.0, 0.0))
               |> Enum.map(& &1.guid)
    end
  end

  describe "near_misses/3" do
    test "a segment within three radii of a pad, not crossing it, is a near miss with its closest distance" do
      assert [{%{guid: 900}, d}] =
               SpeedPads.near_misses([@pad], p(0.0, 5.0, 0.0), p(20.0, 5.0, 0.0))

      assert_in_delta d, 5.0, 1.0e-9
    end

    test "a crossing is not a near miss, nor is a segment beyond three radii" do
      assert [] = SpeedPads.near_misses([@pad], p(0.0, 1.0, 0.0), p(20.0, 1.0, 0.0))
      assert [] = SpeedPads.near_misses([@pad], p(0.0, 6.1, 0.0), p(20.0, 6.1, 0.0))
    end
  end

  describe "the designed pad data" do
    test "the speed pads and holorings are loaded, each with an existing boost spell" do
      assert %{
               73_461 => %{spell4_id: 85_424},
               71_695 => %{spell4_id: 82_500},
               72_038 => %{spell4_id: 82_500},
               72_039 => %{spell4_id: 82_500},
               75_868 => %{spell4_id: 88_618},
               73_416 => %{spell4_id: 85_483},
               13_120 => %{
                 spell4_id: 29_931,
                 kind: "jump_boost",
                 on_foot: true,
                 provenance: "guess"
               },
               35_884 => %{spell4_id: 39_926, on_foot: true, activates: true, despawn: true, call_id: 3633},
               36_772 => %{spell4_id: 39_926, on_foot: true, activates: true, despawn: true},
               11_205 => %{spell4_id: 29_931, on_foot: true, provenance: "guess"},
               37_703 => %{spell4_id: 40_649, kind: "jump_boost", on_foot: true}
             } = Map.new(Store.list_speed_pads(), &{&1.creature_id, &1})

      for pad <- Store.list_speed_pads() do
        assert {:ok, _} = Store.get(:spells, pad.spell4_id)
        assert pad.basis =~ "derived" == false

        # Pairs by a shared tag in the names are derived; the Loftite Crystals', by place or model, a guess,
        # and so are the waterspouts' (a jump chosen by us, docs/design/designed-values.md).
        assert pad.provenance ==
                 if(pad.creature_id in [13_120, 36_772, 11_205] or pad.kind == "waterspout",
                   do: "guess",
                   else: "derived"
                 )
      end
    end

    test "the Celestion Jumpshroom: GravityMultiplier x0.5 and MoveSpeedMultiplier x2.0 for 7 s, on foot" do
      by_property = Map.new(modifiers(40_649), &{&1.property, &1.percentage})
      assert_in_delta by_property[130], 0.5, 0.001
      assert_in_delta by_property[100], 2.0, 0.001
      assert SpeedPads.cooldown(40_649) == 7_000
      # It throws the player: whoever falls back on the cap is thrown again, buff or no buff.
      assert SpeedPads.again_ms(40_649) == 2_500
      # A boost that throws nobody has the one interval.
      assert SpeedPads.again_ms(85_424) == SpeedPads.cooldown(85_424)

      # The trigger sits on the cap's top, 2.9 m from the spawn point along the unit's own axis (the mesh's bounds); the rim is outside.
      assert SpeedPads.radius(37_703) == 2.3
      assert SpeedPads.center_height(37_703) == 2.9
    end

    test "the Loftite Crystal's jump buff is JumpHeight x8.0, for 10 s (designed)" do
      assert [%{property: 129, percentage: p}] = modifiers(29_931)
      assert_in_delta p, 8.0, 0.001
      assert SpeedPads.cooldown(29_931) == 10_000
      assert SpeedPads.radius(13_120) == 2.0
    end

    test "each boost carries a MountSpeedMultiplier modifier, directly or by its tier proxy" do
      assert [%{property: 191, percentage: p}] = modifiers(85_424)
      assert_in_delta p, 1.5, 0.001

      assert [%{property: 191, percentage: p}] = modifiers(82_500)
      assert_in_delta p, 2.0, 0.001

      assert [%{property: 191, percentage: p}] = modifiers(88_618)
      assert_in_delta p, 6.0, 0.001

      # The holoring's tier proxy casts the Power Boost tiers in order.
      assert proxies(85_483) == [84_387, 85_479, 85_480, 85_482]

      assert Enum.map(proxies(85_483), &modifiers/1)
             |> Enum.map(fn [m] -> Float.round(m.percentage, 1) end) ==
               [1.3, 1.5, 1.7, 2.0]
    end

    test "a pad that throws the player waits longer for one who has not left it, whatever its spell's effects" do
      spells =
        Store.list_speed_pads()
        |> Enum.flat_map(&[&1.spell4_id | Enum.map(Map.get(&1, :spells_at, []), fn at -> at.spell4_id end)])
        |> Enum.uniq()

      thrown = Enum.filter(spells, &(SpeedPads.again_ms(&1) != SpeedPads.cooldown(&1)))
      for spell <- [32_685, 63_395, 82_854, 82_607, 38_226, 47_694], do: assert(spell in thrown)

      for spell <- thrown do
        assert SpeedPads.again_ms(spell) == 2_500
        assert SpeedPads.cooldown(spell) >= 4_000
      end
    end

    test "the pad radius is the creature's model hit radius times its model scale" do
      # 73461 names no model (model_info_id 0), scale 2.0: the unit default of 1.0, scaled.
      assert SpeedPads.radius(73_461) == 2.0
      assert SpeedPads.center_height(73_461) == 0.0
      refute Map.has_key?(SpeedPads.record(73_461), :trigger)
    end

    test "the holoring's trigger is the ring it shows, not its generic 1 m model" do
      # Model 3344 (hitRadius 1.0) at scale 1.0 would be 1 m; the record's
      # trigger is the ring of display 31528: outer edge 1.764 x scale 5.0,
      # centred on the spawn point.
      assert %{trigger: %{radius: 8.8, center_height: +0.0, provenance: "derived"}} =
               SpeedPads.record(73_416)

      assert SpeedPads.radius(73_416) == 8.8
      assert SpeedPads.center_height(73_416) == 0.0
    end

    test "a boost's cooldown is its longest effect duration, at least 1 s" do
      # 85_424's modifier lasts 3 s (a designed change to the client's 1 s,
      # spell_effect_overrides.json).
      assert SpeedPads.cooldown(85_424) == 3_000
      assert SpeedPads.cooldown(82_500) == 3_000
      assert SpeedPads.cooldown(88_618) == 5_000
      # The holoring proxy has no effects of its own: the 1 s floor applies.
      assert SpeedPads.cooldown(85_483) == 1_000
    end

    test "Skyblazing refreshes jump and gravity on a second marker" do
      {:ok, spell} = BezgelorData.get_spell(47_899)

      for active <- [[], [spell.id]] do
        player = %{guid: 1, auras: active, position: p(0, 0, 0), rotation: p(0, 0, 0)}
        targets = [%{flags: 1, unit: player, effects: []}]

        properties =
          for row <- Store.get_spell4_effects(spell.id),
              row.effectType == 11,
              {_, actions, _} = Caster.run_effect(row, spell, player, {targets, [], []}),
              {:apply_aura, 1, %{duration: 10_000, modifier: mod}} <- actions,
              do: mod.property

        assert Enum.sort(properties) == [100, 129, 130, 191]
      end
    end

    test "the touch pickups: the Speed Boost critter and the Explorer trail markers" do
      # The burning figures: Speed Boost 72259, MoveSpeedMultiplier x2.0 for 5 s, on anyone who
      # touches one; the critter walks its patrol and leaves after a boost.
      assert %{spell4_id: 72_259, on_foot: true, moving: true, despawn: true} =
               SpeedPads.record(62_476)

      assert [%{property: 100, percentage: p}] = modifiers(72_259)
      assert_in_delta p, 2.0, 0.001
      assert SpeedPads.cooldown(72_259) == 5_000
      # Display hitRadius 1.0 x modelScale 2.0.
      assert SpeedPads.radius(62_476) == 2.0

      for {creature, spell} <- [
            {47_945, 46_279},
            {49_872, 47_899},
            {60_274, 70_728},
            {54_101, 59_855}
          ] do
        assert %{spell4_id: ^spell, on_foot: true, path: "explorer"} = SpeedPads.record(creature)
        refute Map.get(SpeedPads.record(creature), :despawn, false)
        assert Enum.any?(modifiers(spell), &(&1.property == 100))
      end

      # The Trailblazing flags' script gives their buff (`Scripts.ExplorerTrailblazing`), so a crossing
      # casts nothing and tells the script; it reaches as far as the script looks.
      assert SpeedPads.record(47_945).given_by_script

      assert SpeedPads.radius(47_945) ==
               BezgelorWorld.Scripts.ExplorerTrailblazing.trigger_range()

      refute Enum.any?([49_872, 60_274, 54_101], &Map.get(SpeedPads.record(&1), :given_by_script))
    end
  end

  defp modifiers(spell4_id) do
    for effect <- Store.get_spell4_effects(spell4_id),
        effect.effectType == 0x0B,
        do: BezgelorWorld.Spell.PropertyModifiers.from_effect(effect)
  end

  defp proxies(spell4_id) do
    for effect <- Store.get_spell4_effects(spell4_id),
        effect.effectType == 0x1A,
        do: Map.get(effect, :dataBits00)
  end

  defp p(x, y, z), do: {x * 1.0, y * 1.0, z * 1.0}
end
