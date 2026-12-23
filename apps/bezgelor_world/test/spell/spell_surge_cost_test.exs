defmodule BezgelorWorld.Spell.SpellSurgeCostTest do
  @moduledoc """
  What a cast under Spell Surge costs, one test per surged ability of the Spellslinger, on all its tiers, and how
  long the surge holds (GitHub #3179). The client's rows: 25 Spell Power (vital 19) for each, as the surged
  spell's innate cost or, for the held ones, on the first row of its Spell4Thresholds; and the surge's buff
  (47439) stays while 25 Spell Power are left (prerequisite 36425).
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.ServerSpellCastResult
  alias BezgelorWorld.Spell.{Caster, PlayerProperties, Prerequisite, Vital}

  @spell_surge 47_439
  @hold 36_425
  @vital_spell_power 19
  # The Spellslinger's Spell Power is Resource4, 9 on the unit.
  @resource4 9
  @focus 15
  @not_enough_spell_power 0x36
  @ally 0x2000_0002

  @effect_vital_modifier 1
  @effect_proxy 26

  @runic_healing 23_012
  # Ability => its Spell4Base.
  @surged [
    {"Arcane Missiles", 27_736},
    {"Astral Infusion", 21_490},
    {"Charged Shot", 20_684},
    {"Chill", 27_774},
    {"Dual Fire", 23_418},
    {"Healing Salve", 23_468},
    {"Healing Torrent", 23_463},
    {"Ignite", 20_718},
    {"Magnum", 63_078},
    {"Quick Draw", 27_638},
    {"Rapid Fire", 21_056},
    {"Regenerative Pulse", 23_959},
    {"Runes of Protection", 23_441},
    {"Sigil of Recovery", 63_058},
    {"Sustain", 27_504},
    {"True Shot", 21_650},
    {"Vitality Burst", 23_479},
    {"Voidspring", 23_481},
    {"Wild Barrage", 20_734}
  ]

  for {name, base} <- @surged do
    test "#{name} costs 25 Spell Power under the surge and none without it" do
      for tier <- 1..9 do
        plain = spell(unquote(base), tier)
        surged = alternate(plain)
        assert surged > 0, "tier #{tier}"

        assert refused?(unquote(base), tier, surged, [@spell_surge], 24.5), "tier #{tier}"
        refute refused?(unquote(base), tier, surged, [@spell_surge], 25.0), "tier #{tier}"
        refute refused?(unquote(base), tier, plain, [], 0.0), "tier #{tier}"
        # (a cast that fails for another reason would pass the line above)
        assert spell_power_costs(plain) == [], "tier #{tier}"
      end
    end
  end

  test "Runic Healing takes its 25 through the spell it sets off" do
    for tier <- 1..9 do
      surged = @runic_healing |> spell(tier) |> alternate()

      taken =
        for %{effectType: @effect_proxy, dataBits00: proxied} <- Store.get_spell4_effects(surged),
            %{effectType: @effect_vital_modifier, dataBits00: @vital_spell_power} = row <-
              Store.get_spell4_effects(proxied),
            do: signed(row.dataBits01)

      assert taken == [-25], "tier #{tier}"
    end
  end

  test "no other ability of the Spellslinger has a surged version" do
    known = MapSet.new([@runic_healing | Enum.map(@surged, &elem(&1, 1))])

    found =
      for level <- Store.get_class_spell_levels(7),
          {:ok, %{id: id, base_spell_id: base}} <- [Store.get(:spells, level.spell4Id)],
          alternate(id) > 0,
          into: MapSet.new(),
          do: base

    assert found == known
  end

  # That the zone takes the buff off when it no longer holds: "persistence: Spell Surge's buff goes below 25
  # Spell Power" in player_auras_test.exs.
  test "the surge's condition holds while 25 Spell Power are left" do
    assert Prerequisite.met?(@hold, slinger([@spell_surge], 100.0))
    assert Prerequisite.met?(@hold, slinger([@spell_surge], 25.0))
    refute Prerequisite.met?(@hold, slinger([@spell_surge], 24.5))
    refute Prerequisite.met?(@hold, slinger([@spell_surge], 0.0))
  end

  defp spell(base, tier) do
    {:ok, %{id: id}} = Store.get_spell4_for_tier(base, tier)
    id
  end

  # What the spell itself takes of Spell Power: its innate cost and that of each stage of a hold.
  defp spell_power_costs(spell4_id) do
    stages = Enum.flat_map(Store.get_spell4_thresholds(spell4_id), &Vital.threshold_costs/1)

    for %{vital: vital, amount: amount} <- Vital.costs(spell4_id) ++ stages,
        vital in [@vital_spell_power, @resource4],
        do: amount
  end

  defp alternate(spell4_id),
    do: Map.get(Store.get_spell4_aura(spell4_id), :spell4IdMechanicAlternateSpell) || 0

  defp signed(value) when value >= 0x8000_0000, do: value - 0x1_0000_0000
  defp signed(value), do: value

  # Is a press of the ability refused for want of Spell Power, as `spell4_id`?
  defp refused?(base, tier, spell4_id, auras, spell_power) do
    unit = slinger(auras, spell_power)
    ally = %{unit | guid: @ally, position: {0.0, 0.0, -5.0}}
    request = %{spell4_base_id: base, tier: tier, client_cast_id: 1, target_id: @ally}
    world = %{unit: fn guid -> if guid == @ally, do: ally end, units_near: fn _, _ -> [ally] end}
    {_caster, actions} = Caster.cast(Caster.new(), request, unit, 0, world)

    {:ok, writer} =
      ServerSpellCastResult.write(
        %ServerSpellCastResult{
          client_spell_cast_unique_id: 1,
          spell4_id: spell4_id,
          cast_result: @not_enough_spell_power
        },
        PacketWriter.new()
      )

    {:to_caster, :server_spell_cast_result, PacketWriter.to_binary(writer)} in actions
  end

  defp slinger(auras, spell_power) do
    %{
      guid: 0x2000_0001,
      type: :player,
      entity_type: 20,
      position: {0.0, 0.0, 0.0},
      rotation: {0.0, 0.0, 0.0},
      hit_radius: 1.0,
      faction: 167,
      level: 50,
      class: 7,
      health: 1_000,
      max_health: 1_000,
      shield: 0,
      max_shield: 0,
      properties: PlayerProperties.base(7, 50),
      alive?: true,
      vitals: %{@focus => 1_000.0, @resource4 => spell_power},
      abilities: [],
      action_set: [],
      auras: auras
    }
  end
end
