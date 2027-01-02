defmodule BezgelorWorld.Combat.FieldRootUnbrokenTest do
  @moduledoc """
  Restraint in a real zone: a field of five pulses in 4 s whose root is put on only where there is none (Prerequisite
  29553). The foe is rooted once, without a gap, and cannot move meanwhile; the client is shown one debuff, with the
  time the root has. On WildStar Logs the root of Tier 1 (3 s) is renewed by the pulse at 3 s in the same moment and
  ends with the field.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Spell.{AuraEffects, Auras, CastMethod, Unit}
  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 120_000

  @id 7_812
  @pos {1000.0, 10.0, 1000.0}
  @root 2
  # What Tether Mine's field puts on.
  @tether_mine 21
  # The client cannot show a state that is off for less than this, and a zone tick is 250 ms.
  @blink 40

  setup do
    packet_log()
    {zone, world_id} = start_zone()
    player = enter_player(zone, @id, class: 3, level: 50, position: @pos, health: 1_000_000)
    foe = spawn_creature(world_id, ahead(@pos, 0.0, 15.0), level: 50, health: 50_000_000)
    view(foe, zone_state(zone).player_info[player].connection)
    {:ok, zone: zone, player: player, foe: foe}
  end

  # The press of each tier, the field it casts, and how long the root holds: with Tier 1 to the field's end, renewed at
  # 3 s; with the others for the time of the row.
  for {tier, press, field, ms} <- [
        {1, 32_815, 38_836, 4_000},
        {2, 54_530, 54_539, 3_100},
        {4, 54_532, 54_541, 3_300},
        {9, 54_537, 54_547, 3_800}
      ] do
    test "Tier #{tier}: one root of #{ms} ms, one debuff, and the foe stands still for it", ctx do
      {field, ms} = {unquote(field), unquote(ms)}
      Instance.creature_enter_combat(ctx.zone, ctx.foe, ctx.player)
      flush_sent()
      cast(ctx.zone, ctx.player, {:spell4, unquote(press)}, ctx.foe)
      told = watch(ctx, field, 8_500)

      spans = rooted(told)
      assert length(spans) == 1, "rooted #{length(spans)} times, not once: #{inspect(from_first(spans))}"
      [{from, to}] = spans
      # (a pulse that a busy machine brings late can renew a root about to end: it holds to the field's end then)
      assert to - from in (ms - 50)..4_400, "rooted for #{to - from} ms"

      places = for {at, {:at, place}} <- told, at > from + 20, at < to - 20, uniq: true, do: place
      assert length(places) == 1, "it moved while it was rooted: #{inspect(places)}"
      assert Enum.any?(told, &match?({at, {:at, place}} when at > to and place != hd(places), &1)), "it never moved again"

      # The debuff: every time it is told lasts to the root's end, not beyond, and it is taken off once.
      ends = for {at, {:shown, left}} <- told, do: at + left
      assert ends != []
      assert Enum.max(ends) >= to - 300, "the debuff ran out at #{Enum.max(ends) - from}, the root at #{to - from}"
      assert [off] = for({at, :buff_removed} <- told, do: at), "the debuff came off more than once: #{inspect(told)}"
      assert_in_delta off, to, @blink
    end
  end

  # Tether Mine's field (Tier 4): a crowd control of 1 s from a pulse every second, with nothing that refuses a new one.
  test "Tether Mine: its crowd control goes on from pulse to pulse", ctx do
    # (this field lies round its caster)
    foe = spawn_creature(elem(ctx.zone, 0), ahead(@pos, 0.0, 3.0), level: 50, health: 50_000_000)
    :ok = Instance.update_creature(ctx.zone, foe, &Map.put(&1, :auto_attack, false))
    view(foe, zone_state(ctx.zone).player_info[ctx.player].connection)
    ctx = %{ctx | foe: foe}
    flush_sent()
    cast(ctx.zone, ctx.player, {:spell4, 70_814}, ctx.foe)
    spans = ctx |> watch(70_814, 6_500) |> rooted()
    assert length(spans) == 1, "held #{length(spans)} times, not once: #{inspect(from_first(spans))}"
    [{from, to}] = spans
    assert to - from >= 4_900
  end

  describe "the rules" do
    setup do
      {:ok, field} = BezgelorData.Store.get(:spells, 38_836)
      {:ok, field: field}
    end

    test "a state that ends as a later pulse comes holds until that pulse", %{field: field} do
      assert CastMethod.lasts_to_pulse(3_000, field, 0) == 3_040
      assert CastMethod.lasts_to_pulse(1_000, field, 3) == 1_040
      # No pulse comes then: after the last one, or between two.
      assert CastMethod.lasts_to_pulse(3_000, field, 2) == 3_000
      assert CastMethod.lasts_to_pulse(1_000, field, 4) == 1_000
      assert CastMethod.lasts_to_pulse(3_300, field, 0) == 3_300
    end

    test "only a state that is about to end makes room for a new one" do
      auras = %{1 => %{cc_state: @root, expires_at: 3_040}, 2 => %{cc_state: 0, expires_at: 9_000}}
      assert Auras.cc_ending(auras, 2_000) == []
      # (the root of Tier 2 has 100 ms left at the pulse at 3 s)
      assert Auras.cc_ending(auras, 2_940) == []
      assert Auras.cc_ending(auras, 3_001) == [@root]
      # A longer one of the same state holds the unit on.
      assert Auras.cc_ending(Map.put(auras, 3, %{cc_state: @root, expires_at: 5_000}), 3_001) == []
    end

    test "a root about to end lets another take its place, and still serves a row that asks for one", ctx do
      caster = Instance.spell_world(zone_state(ctx.zone)).unit.(ctx.player)
      foe = Unit.from_creature(creature(ctx.zone, ctx.foe))
      held = %{foe | cc_states: [@root], cc_ending: []}
      ending = %{held | cc_ending: [@root]}

      # Restraint's root wants no root (29553).
      refute lands?(38_836, foe: held, caster: caster)
      assert lands?(38_836, foe: ending, caster: caster)
      # The Ice Witch's Glaciate wants one (4016), also in its last moments.
      refute lands?(74_397, foe: foe, caster: caster)
      assert lands?(74_397, foe: held, caster: caster)
      assert lands?(74_397, foe: ending, caster: caster)
    end

    test "a creature's root that has run out no longer counts, before the zone takes it off", ctx do
      now = System.monotonic_time(:millisecond)
      c = creature(ctx.zone, ctx.foe)
      aura = &%{spell4_id: 38_836, caster_guid: 1, cast_key: {1, 1}, effect_unique_id: 1, stacks: 1, cc_state: @root, expires_at: &1}
      assert Unit.from_creature(Map.put(c, :auras, %{1 => aura.(now + 5_000)})).cc_states == [@root]
      assert Unit.from_creature(Map.put(c, :auras, %{1 => aura.(now - 1)})).cc_states == []
    end

    test "Restraint's roots, and no other player's field's, end with the field" do
      ends? = fn spell ->
        Enum.any?(BezgelorData.Store.get_spell4_effects(spell), &CastMethod.ends_with_channel?/1)
      end

      assert Enum.all?([38_836, 54_539, 54_540, 54_541, 54_542, 54_543, 54_544, 54_546, 54_547], ends?)
      refute ends?.(70_814)
    end
  end

  # Everything told of the root of `field` on the foe and where the foe is, for `ms`: `[{at, what}]`.
  defp watch(ctx, field, ms) do
    collect(ctx, field, nil, now() + ms, []) |> Enum.reverse()
  end

  defp collect(ctx, field, id, until, acc) do
    foe = ctx.foe

    if now() > until do
      acc
    else
      receive do
        {:sent, @id, :server_spell_start, bin} ->
          start = SpellPacketDecode.start(bin)
          collect(ctx, field, if(start.spell4_id == field, do: start.server_unique_id, else: id), until, acc)

        {:sent, @id, :server_spell_go, <<cast::little-32, _::binary>> = bin} when cast == id ->
          shown =
            for %{unit_id: ^foe, effects: effects} <- SpellPacketDecode.go(bin).targets,
                %{time_remaining: left} <- Enum.filter(effects, &root_row?/1),
                do: {now(), {:shown, left}}

          collect(ctx, field, id, until, shown ++ acc)

        {:sent, @id, :server_entity_cc_state_set, bin} ->
          collect(ctx, field, id, until, state(bin, foe, :on) ++ acc)

        {:sent, @id, :server_entity_cc_state_remove, bin} ->
          collect(ctx, field, id, until, state(bin, foe, :off) ++ acc)

        {:sent, @id, :server_spell_buff_remove_single, <<cast::little-32, ^foe::little-32>>} when cast == id ->
          collect(ctx, field, id, until, [{now(), :buff_removed} | acc])

        {:sent, @id, :server_spell_buff_remove, <<cast::little-32, 1::little-32, ^foe::little-32>>} when cast == id ->
          collect(ctx, field, id, until, [{now(), :buff_removed} | acc])

        {:sent, _, _, _} ->
          collect(ctx, field, id, until, acc)
      after
        20 ->
          collect(ctx, field, id, until, [{now(), {:at, creature(ctx.zone, foe).entity.position}} | acc])
      end
    end
  end

  # Does a crowd control row of `spell` with a condition on its target land on the foe?
  defp lands?(spell, foe: foe, caster: caster) do
    {:ok, spell4} = BezgelorData.Store.get(:spells, spell)
    row = Enum.find(BezgelorData.Store.get_spell4_effects(spell), &(&1.effectType == 4 and (&1[:prerequisiteIdTargetApply] || 0) > 0))
    target = %{unit: foe, flags: 4, effects: []}
    AuraEffects.apply(row, 1, target, 0, spell4, caster, {[target], [], []}) != {[target], [], []}
  end

  defp root_row?(%{spell4_effect_id: id}) do
    {:ok, row} = BezgelorData.Store.get(:spell4_effects, id)
    row.effectType == 4
  end

  defp state(bin, foe, what) do
    r = PacketReader.new(bin)
    {:ok, unit, r} = PacketReader.read_uint32(r)
    {:ok, cc, _r} = PacketReader.read_bits(r, 5)
    if unit == foe and cc in [@root, @tether_mine], do: [{now(), what}], else: []
  end

  # The spans the foe was held for; a state set again within a blink of its removal goes on.
  defp rooted(told) do
    told
    |> Enum.filter(&(elem(&1, 1) in [:on, :off]))
    |> Enum.reduce([], fn
      {at, :on}, [{from, to} | rest] when is_integer(to) and at - to <= @blink -> [{from, nil} | rest]
      {at, :on}, spans -> [{at, nil} | spans]
      {at, :off}, [{from, nil} | rest] -> [{from, at} | rest]
      {_at, :off}, spans -> spans
    end)
    |> Enum.reverse()
  end

  # (from the moment it was first rooted)
  defp from_first([{first, _} | _] = spans), do: for({from, to} <- spans, do: {from - first, to && to - first})
  defp from_first([]), do: []

  defp now, do: System.monotonic_time(:millisecond)
end
