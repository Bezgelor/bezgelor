defmodule BezgelorWorld.Spell.TierProxiesTest do
  @moduledoc """
  GitHub #2588 (the cross-class tier audit): two tier bonuses are Proxy rows held by a rank gate
  (Prerequisite 233 with the ability on the bar, 221), which the server did not read:

    * Target Acquisition's tier 9 (54788, Engineer): "Deals an additional ... technology damage and hits up
      to N foes". The marker (38053) proxies "Target Acquisition - Damage - T8 ST" (69513, row 201945)
      under 36072 (Target Acquisition on the bar, rank against 54788).
    * Atomic Spear's tier 5 (50162, Warrior): "Each Glance increases damage dealt by the next Atomic
      Spear. Stacks 5 times." The "Atomic Spear is usable" fluff (50150) proxies its counter (58556, row
      228532) under 37033 (Atomic Spear on the bar, rank against 50162, under 50150 or Overdrive); Atomic
      Spear's tier 5 damage rows read the counter's stacks.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{Caster, PlayerProperties, Prerequisite}

  defp player(class, base, rank, auras) do
    %{
      guid: 0x2000_0001,
      type: :player,
      entity_type: 20,
      position: {100.0, 0.0, 100.0},
      rotation: {0.0, 0.0, 0.0},
      hit_radius: 1.0,
      faction: 166,
      level: 50,
      health: 10_000,
      max_health: 10_000,
      shield: 0,
      max_shield: 0,
      properties: PlayerProperties.base(class, 50),
      alive?: true,
      class: class,
      in_combat?: true,
      vitals: %{},
      abilities: [],
      action_set: [base],
      ability_tiers: %{base => rank},
      auras: auras
    }
  end

  @foe %{
    guid: 0x0100_0002,
    type: :creature,
    entity_type: 0,
    position: {104.0, 0.0, 100.0},
    rotation: {0.0, 0.0, 0.0},
    hit_radius: 1.0,
    faction: 171,
    level: 50,
    health: 100_000,
    max_health: 100_000,
    shield: 0,
    max_shield: 0,
    properties: %{},
    alive?: true,
    auras: []
  }

  # The Spell4 ids the cast's proxies cast.
  defp proxied(spell4_id, unit, target) do
    units = [unit, target]

    world = %{
      units_near: fn _position, _radius -> units end,
      unit: fn guid -> Enum.find(units, &(&1.guid == guid)) end,
      random: fn _low, high -> high end,
      effect_id: fn -> System.unique_integer([:positive]) end
    }

    {c, actions} =
      Caster.cast(
        Caster.new(),
        %{spell4_id: spell4_id, user_initiated: false, target_id: target.guid},
        unit,
        0
      )

    {c, actions} =
      Enum.reduce(for({:schedule, d, id} <- actions, do: {d, id}), {c, actions}, fn {d, id},
                                                                                    {c, acc} ->
        {c, more} = Caster.execute(c, id, unit, d, world)
        {c, acc ++ more}
      end)

    # Proxies a player casts start as pending casts of the caster (or delayed casts).
    pending = for {_id, %{spell4: %{id: id}}} <- c.pending, do: id

    pending ++
      for(action <- actions, request <- requests(action), do: Map.get(request, :spell4_id))
  end

  defp requests({:delayed_cast, _delay, request}), do: [request]
  defp requests({:cast, request}) when is_map(request), do: [request]
  defp requests({:proxy, request}) when is_map(request), do: [request]
  defp requests(_), do: []

  describe "Target Acquisition's tier 9" do
    test "the rank gate reads Target Acquisition's tier" do
      assert Prerequisite.met?(36_072, player(2, 22_652, 9, []))
      refute Prerequisite.met?(36_072, player(2, 22_652, 8, []))
    end

    test "at tier 9 the marker proxies the extra hit" do
      assert 69_513 in proxied(38_053, player(2, 22_652, 9, []), @foe)
      refute 69_513 in proxied(38_053, player(2, 22_652, 8, []), @foe)
    end
  end

  describe "Atomic Spear's tier 5" do
    test "the rank gate reads Atomic Spear's tier, under its usable buff" do
      assert Prerequisite.met?(37_033, player(1, 18_360, 5, [50_150]))
      refute Prerequisite.met?(37_033, player(1, 18_360, 4, [50_150]))
      refute Prerequisite.met?(37_033, player(1, 18_360, 5, []))
    end

    test "at tier 5 a Glance's buff proxies the counter" do
      unit = player(1, 18_360, 5, [50_150])
      assert 58_556 in proxied(50_150, unit, unit)
      refute 58_556 in proxied(50_150, player(1, 18_360, 4, [50_150]), unit)
    end

    # GitHub #2911: 37033 asks for the buff the same cast puts on. Read before it, the first Glance gave no stack.
    test "the Glance that puts the buff on counts too" do
      unit = player(1, 18_360, 5, [])
      assert 58_556 in proxied(50_150, unit, unit)
    end

    test "the first Glance still needs Atomic Spear on the bar, at the tier" do
      below = player(1, 18_360, 4, [])
      refute 58_556 in proxied(50_150, below, below)

      off_the_bar = %{player(1, 18_360, 5, []) | action_set: []}
      refute 58_556 in proxied(50_150, off_the_bar, off_the_bar)
    end

    test "the client data: only Atomic Spear's row asks its caster to be under its own spell" do
      rows =
        for %{effectType: 26} = row <- Store.list(:spell4_effects),
            Prerequisite.asks_under_spell?(
              Map.get(row, :dataBits06, 0),
              Map.get(row, :spellId, 0)
            ),
            do: row.id

      assert rows == [228_532]
    end
  end
end
