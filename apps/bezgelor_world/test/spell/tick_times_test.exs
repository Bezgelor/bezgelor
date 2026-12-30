defmodule BezgelorWorld.Spell.TickTimesTest do
  @moduledoc """
  When the periodic effects of players tick (`Spell.TickTimes`): at the row's own delayTime after the landing and every
  tickTime from then on. The counts and times are those of the retail combat logs (docs/design/designed-values.md,
  "Periodic effects of players tick by their row"); a creature's effects keep the older rule.

  Each spell is cast through `Spell.Caster`, and what it puts on its unit is ticked and expired every 50 ms, as the zone
  does it: the ticks before the expiry.
  """
  use ExUnit.Case, async: true

  alias BezgelorCore.Telegraph
  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{AuraEffects, Auras, Caster, PlayerProperties, TickTimes}
  alias BezgelorWorld.Test.SpellPacketDecode, as: Decode

  @pos {100.0, 0.0, 100.0}
  @yaw 1.5
  @caster 0x2000_0001
  @ally 0x2000_0002
  @creature 0x4000_0001
  @foe 0x4000_0002

  # {class, name, spell, its ticking row, who it is cast at, when it ticks after the cast}
  @measured [
    {1, "Laceration", 60_898, 147_765, :foe, Enum.to_list(0..8_000//2_000)},
    {1, "Keelhaul's Kinetic Energy", 87_358, 228_451, :self, Enum.to_list(0..8_000//500)},
    {2, "Shrapnel Rounds", 43_147, 98_599, :foe, Enum.to_list(0..6_000//2_000)},
    {2, "Personal Defense Unit's heal", 55_746, 133_879, :self,
     Enum.to_list(1_000..6_000//1_000)},
    {3, "Haunt's Tier 8 damage", 80_416, 212_941, :foe, Enum.to_list(1_000..5_000//1_000)},
    {3, "Bolster", 32_821, 80_077, :ally, Enum.to_list(0..8_000//1_000)},
    {4, "Chemical Burn", 60_765, 147_124, :foe, Enum.to_list(1_000..4_000//1_000)},
    {4, "Mending Probes", 41_334, 92_704, :ally, Enum.to_list(2_000..12_000//2_000)},
    {4, "Mending Probes, Tier 8", 60_177, 145_249, :ally, Enum.to_list(2_000..12_000//2_000)},
    {4, "Protection Probes", 60_416, 145_873, :ally, Enum.to_list(2_000..10_000//2_000)},
    {4, "Rejuvenator", 77_058, 200_111, :ally, Enum.to_list(0..3_000//500)},
    {4, "Attrition's Focus", 60_756, 147_080, :self, Enum.to_list(1_000..11_000//1_000)},
    {5, "Eviscerator", 82_523, 217_229, :foe, Enum.to_list(0..2_000//500)},
    {5, "Murder", 87_366, 228_151, :foe, Enum.to_list(0..8_000//1_000)},
    {5, "Fatal Wounds", 40_935, 91_495, :foe, Enum.to_list(0..8_000//1_000)},
    {5, "Nano Virus", 70_744, 206_605, :foe, Enum.to_list(1_000..5_000//1_000)},
    {5, "Last Stand's heal", 41_080, 91_947, :self, Enum.to_list(0..3_000//500)},
    {5, "Venom", 81_827, 215_297, :foe, Enum.to_list(1_000..6_000//1_000)},
    {7, "Charged Shot's Tier 8 damage", 77_175, 200_707, :foe, Enum.to_list(1_000..8_000//1_000)},
    {7, "Astral Infusion", 35_870, 85_062, :self, Enum.to_list(0..5_000//1_000)},
    {7, "Healing Aura", 57_340, 136_859, :self, Enum.to_list(1_000..6_000//1_000)},
    {7, "Vitality Burst's Tier 8 heal", 83_512, 220_747, :ally, [1_000, 2_500, 4_000]}
  ]

  defp unit(guid, type, class, position) do
    %{
      guid: guid,
      type: type,
      entity_type: if(type == :player, do: 20, else: 0),
      position: position,
      rotation: {@yaw, 0.0, 0.0},
      hit_radius: 1.0,
      faction: if(type == :player, do: 166, else: 171),
      level: 50,
      health: 50_000,
      max_health: 100_000,
      shield: 0,
      max_shield: 10_000,
      properties:
        PlayerProperties.base(class || 1, 50) |> Map.put(35, 1_000.0) |> Map.put(36, 1_000.0),
      alive?: true,
      class: class,
      race: 1,
      sex: 0,
      vitals: %{},
      abilities: [],
      action_set: [],
      auras: []
    }
  end

  defp ahead(distance), do: Telegraph.point_for_telegraph(@pos, @yaw + :math.pi() / 2, distance)

  defp player(class), do: unit(@caster, :player, class, @pos)

  defp target(:self, caster), do: caster
  defp target(:ally, _caster), do: unit(@ally, :player, 1, ahead(4.0))
  defp target(:foe, _caster), do: unit(@foe, :creature, nil, ahead(4.0))

  defp world(units) do
    %{
      units_near: fn _position, _radius -> units end,
      unit: fn guid -> Enum.find(units, &(&1.guid == guid)) end,
      players: fn -> Enum.filter(units, &(&1.type == :player)) end,
      # Never a deflect, never a critical.
      random: fn
        95, 103 -> 100
        1, 10_000 -> 9_999
        low, _high -> low
      end,
      effect_id: fn -> System.unique_integer([:positive]) end
    }
  end

  # One cast by the server run to its execution: {when it lands, its actions}.
  defp go(spell4_id, caster, target) do
    request = %{spell4_id: spell4_id, target_id: target.guid, user_initiated: false}
    {state, actions} = Caster.cast(Caster.new(), request, caster, 0)
    [{ms, id} | _] = for {:schedule, ms, id} <- actions, do: {ms, id}
    {_state, actions} = Caster.execute(state, id, caster, ms, world(Enum.uniq([caster, target])))
    {ms, actions}
  end

  # When `row` ticks on `target` after the cast began.
  defp ticks(spell4_id, row, caster, target) do
    {landed, actions} = go(spell4_id, caster, target)
    guid = target.guid

    auras =
      for {:apply_aura, ^guid, %{effect_id: ^row} = aura} <- actions, reduce: Auras.new() do
        auras -> auras |> Auras.add(aura, landed) |> elem(0)
      end

    run(auras, landed)
  end

  defp run(auras, from) do
    0..20_000//50
    |> Enum.flat_map_reduce(auras, fn step, auras ->
      now = from + step
      {auras, due} = Auras.advance_ticks(auras, now)
      {auras, _} = Auras.expire(auras, now)
      {Enum.map(due, & &1.next_tick_at), auras}
    end)
    |> elem(0)
  end

  defp info(actions, row, guid) do
    [found] =
      for {_, :server_spell_go, bin} <- actions,
          target <- Decode.go(bin).targets,
          target.unit_id == guid,
          effect <- target.effects,
          effect.spell4_effect_id == row,
          do: effect

    found
  end

  # An aura of the ticking row of `spell4_id`, as `caster` puts it on, bounded by its spell as a field's is.
  defp aura(spell4_id, cast, caster) do
    {:ok, spell4} = Store.get(:spells, spell4_id)

    row =
      spell4_id
      |> Store.get_spell4_effects()
      |> Enum.find(&((Map.get(&1, :tickTime) || 0) > 0))
      |> AuraEffects.bounded(spell4)

    %{
      effect_unique_id: cast,
      effect_id: row.id,
      spell4_id: spell4_id,
      type: row.effectType,
      cc_state: nil,
      cast_id: cast,
      caster_guid: caster.guid,
      duration: Map.get(row, :durationTime) || 0,
      periodic: %{tick_ms: row.tickTime, effect: row, spell4: spell4, caster: caster}
    }
  end

  defp add(auras, aura, now), do: auras |> Auras.add(aura, now) |> elem(0)

  describe "a player's" do
    for {class, name, spell, row, at, times} <- @measured do
      test "#{name} (class #{class}) ticks as in the retail logs" do
        caster = player(unquote(class))
        target = target(unquote(at), caster)
        assert ticks(unquote(spell), unquote(row), caster, target) == unquote(times)
      end
    end

    test "delayed burn is on its unit at once: the cast is not held for the wait of a row that ticks" do
      foe = target(:foe, nil)

      for {spell, row, lasts} <- [
            {81_827, 215_297, 6_000},
            {60_765, 147_124, 4_000},
            {82_523, 217_229, 2_000}
          ] do
        {landed, actions} = go(spell, player(5), foe)
        assert landed == 0, "#{spell} landed after #{landed} ms"
        # The buff's time: with a tick at its end it lasts its delay longer.
        assert info(actions, row, foe.guid).time_remaining == lasts, "#{spell}"
      end
    end

    test "delay already waited out with another row is not waited for again" do
      # Assassin's Suit Power (82511): a row at 15 ms and one that ticks from 1 s on.
      caster = player(5)
      assert {15, _} = go(82_511, caster, caster)
      assert ticks(82_511, 217_205, caster, caster) == [1_000, 2_000, 3_000]
    end
  end

  describe "whose effects tick by their row" do
    test "a creature's effects keep the older rule" do
      creature = unit(@creature, :creature, nil, @pos)
      player = unit(@ally, :player, 1, ahead(4.0))
      assert ticks(60_898, 147_765, creature, player) == [2_000, 4_000, 6_000, 8_000]
      # Held for its delay, and then a tick more.
      assert {1_000, _} = go(81_827, creature, player)
      assert ticks(81_827, 215_297, creature, player) == Enum.to_list(2_000..6_000//1_000)
    end

    test "what a player owns ticks as the player's own" do
      pet = Map.put(unit(@creature, :creature, nil, @pos), :owner_guid, @caster)
      foe = target(:foe, nil)
      # (its faction is the player's)
      assert ticks(60_898, 147_765, %{pet | faction: 166}, foe) == Enum.to_list(0..8_000//2_000)
    end

    test "by_row?/1" do
      assert TickTimes.by_row?(%{type: :player})
      assert TickTimes.by_row?(%{type: :creature, owner_guid: @caster})
      refute TickTimes.by_row?(%{type: :creature})
      refute TickTimes.by_row?(%{type: :creature, owner_guid: nil})
      refute TickTimes.by_row?(nil)
    end
  end

  describe "a renewal" do
    test "of a row without a delay ticks at once and starts anew (Murder)" do
      caster = player(5)
      {auras, [_]} = %{} |> add(aura(87_366, 1, caster), 0) |> Auras.advance_ticks(0)
      auras = add(auras, aura(87_366, 2, caster), 400)
      assert [%{next_tick_at: 400, expires_at: 8_400}] = Map.values(auras)
      assert run(auras, 400) == Enum.to_list(400..8_400//1_000)
    end

    test "of a delayed row waits anew (Mending Probes)" do
      caster = player(4)
      auras = %{} |> add(aura(41_334, 1, caster), 0) |> add(aura(41_334, 2, caster), 1_900)
      assert [%{next_tick_at: 3_900}] = Map.values(auras)
      {auras, [_]} = Auras.advance_ticks(auras, 3_900)
      auras = add(auras, aura(41_334, 3, caster), 3_902)
      assert [%{next_tick_at: 5_902}] = Map.values(auras)
    end

    # Put on by a proc of the Medic's heals: waiting anew each time, it would never tick.
    test "of a delayed row without an end keeps the waiting tick (Resource Probes, Energy Pulse)" do
      caster = player(4)

      for spell <- [82_564, 79_284] do
        auras = %{} |> add(aura(spell, 1, caster), 0) |> add(aura(spell, 2, caster), 1_500)
        assert [%{next_tick_at: 2_000}] = Map.values(auras), "#{spell}"
      end
    end
  end

  describe "a field without a class" do
    test "ticks at once, but not as it ends (Soothing Light, Guardian Angel)" do
      caster = player(4)

      for {spell, times} <- [{81_995, 0..4_000//1_000}, {82_184, 0..11_000//1_000}] do
        assert %{} |> add(aura(spell, 1, caster), 0) |> run(0) == Enum.to_list(times), "#{spell}"
      end
    end

    test "with a delay ticks after it and as it ends (Fire Starter)" do
      assert %{} |> add(aura(53_209, 1, player(7)), 0) |> run(0) ==
               Enum.to_list(1_000..6_000//1_000)
    end

    test "a class's keeps the tick at its end (Portable Black Hole)" do
      assert %{} |> add(aura(88_034, 1, player(2)), 0) |> run(0) == Enum.to_list(0..6_000//1_000)
    end
  end

  test "every spell listed with a tick at its end has a delayed ticking row, and lasts that delay longer" do
    listed = [
      81_827,
      57_340,
      83_512,
      83_513,
      83_514,
      60_902,
      60_756,
      64_974,
      54_084,
      55_746,
      55_095,
      61_036,
      87_524
    ]

    for spell <- listed do
      rows =
        spell |> Store.get_spell4_effects() |> Enum.filter(&((Map.get(&1, :tickTime) || 0) > 0))

      assert rows != [], "#{spell} has no row that ticks"

      for row <- rows do
        assert row.delayTime > 0 and row.durationTime > 0, "#{spell}"
        assert TickTimes.longer(spell, row) == row.delayTime, "#{spell}"
      end
    end

    # Chemical Burn: delayed too, and over with its duration.
    [row] = Store.get_spell4_effects(60_765)
    assert TickTimes.longer(60_765, row) == 0
  end
end
