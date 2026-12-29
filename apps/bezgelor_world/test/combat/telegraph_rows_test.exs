defmodule BezgelorWorld.Combat.TelegraphRowsTest do
  @moduledoc """
  Which Spell4Telegraph rows of a cast hit (`BezgelorWorld.Spell.TelegraphRows`): when an execution
  has rows with TelegraphDamageFlags 0x40 (rows the client never draws) those are its hit areas and
  the rest are decals; otherwise every row hits, rows of identical geometry as one target.

  The day-one levelling runs (docs/research/2026-10-12-day-one.md) found the Esper killing 2.7 times
  faster than the Warrior and Spellslinger: Telekinetic Strike (three rows of one shape) hit a lone
  creature three times per cast. docs/research/2026-10-13-telegraph-rows.md has the client evidence
  for the flag rule.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorCore.Telegraph
  alias BezgelorData.Store
  alias BezgelorProtocol.PacketReader
  alias BezgelorProtocol.Packets.World.ClientRequestActionSetChanges
  alias BezgelorWorld.Ability.Persistence
  alias BezgelorWorld.Spell.{Caster, CastMethod, Procs, TelegraphRows, Unit, Vital}
  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 60_000

  @pos {1000.0, 10.0, 1000.0}
  @telekinetic_strike 19102
  @relentless_strikes 18309
  @tremor 36227
  @resources [{6, 1_000}, {8, 100}, {9, 100}, {15, 1_000}]

  setup do
    packet_log(false)
    {zone, world_id} = start_zone()
    {:ok, zone: zone, world_id: world_id}
  end

  # {caster, target, spell4, damage} of the hits in `packets`: the ServerSpellGo results (a direct hit)
  # and the CombatLogDamage entries (a tick).
  defp damage_entries(packets) do
    SpellPacketDecode.go_hits(packets) ++
      for {:server_combat_log, data} <- packets,
          entry = damage_entry(data),
          entry != nil,
          do: entry
  end

  defp damage_entry(data, entry_type \\ 3) do
    r = PacketReader.new(data)

    with {:ok, ^entry_type, r} <- PacketReader.read_bits(r, 6),
         {:ok, mitigated, r} <- PacketReader.read_uint32(r),
         {:ok, _raw, r} <- PacketReader.read_uint32(r),
         {:ok, shield, r} <- PacketReader.read_uint32(r),
         {:ok, absorbed, r} <- PacketReader.read_uint32(r),
         {:ok, _overkill, r} <- PacketReader.read_uint32(r),
         {:ok, _glance, r} <- PacketReader.read_uint32(r),
         {:ok, _, r} <- PacketReader.read_bits(r, 3),
         {:ok, _, r} <- PacketReader.read_bits(r, 3),
         {:ok, _, r} <- PacketReader.read_bits(r, 8),
         {:ok, caster, r} <- PacketReader.read_uint32(r),
         {:ok, target, r} <- PacketReader.read_uint32(r),
         {:ok, spell4, _} <- PacketReader.read_bits(r, 18) do
      {caster, target, spell4, mitigated + shield + absorbed}
    else
      _ -> nil
    end
  end

  defp spell4!(id) do
    {:ok, spell4} = Store.get(:spells, id)
    spell4
  end

  defp connection_of(zone, guid), do: zone_state(zone).player_info[guid].connection

  # The damage entries one cast of `spell` (a Spell4Base id or `{:spell4, id}`) by a level 7
  # character of `class` puts on a lone creature 3 units ahead.
  defp hits_of_one_cast(ctx, id, class, spell) do
    {player, creature} = place(ctx, id, class)
    hits(ctx, id, player, creature, spell)
  end

  defp place(ctx, id, class) do
    player =
      enter_player(ctx.zone, id, class: class, level: 7, position: @pos, yaw: 0.0, health: 2_000)

    creature = spawn_creature(ctx.world_id, ahead(@pos, 0.0, 3.0), health: 1_000_000, level: 7)
    view(creature, connection_of(ctx.zone, player))

    # Full class resources (Volatility, Actuators, Suit Power, Spell Power, Focus): as class_kits_test.
    for {vital, amount} <- @resources, do: Instance.change_vital(ctx.zone, player, vital, amount)
    {player, creature}
  end

  defp hits(ctx, id, player, creature, spell) do
    flush_sent()
    cast(ctx.zone, player, spell, creature, 1)

    id
    |> then(&collect(3_000, &1))
    |> damage_entries()
    |> Enum.filter(fn {caster, target, _, _} -> caster == player and target == creature end)
  end

  # Per execution of `spell4_id` cast from @pos facing yaw 0: the rows (placed as the caster
  # places them) that contain the creature, all rows and the hit areas.
  defp rows_containing(ctx, spell4_id, creature) do
    {:ok, spell4} = Store.get(:spells, spell4_id)
    target = Unit.from_creature(creature(ctx.zone, creature))
    placed = Caster.telegraphs(spell4, %{position: @pos, rotation: {0.0, 0.0, 0.0}})

    for step <- spell4 |> CastMethod.schedule(0) |> Map.fetch!(:steps) do
      active = Enum.filter(placed, &CastMethod.in_phase?(&1.telegraph_damage, step.phase))

      inside = fn rows ->
        Enum.filter(rows, &Telegraph.inside?(&1, target.position, target.hit_radius))
      end

      %{all: inside.(active), hit_areas: inside.(TelegraphRows.hit_areas(active, step.phase))}
    end
  end

  test "Telekinetic Strike (three telegraph rows of one shape) hits a lone creature once", ctx do
    assert [{_, _, 32893, damage}] = hits_of_one_cast(ctx, 3, 3, @telekinetic_strike)
    assert damage > 0
  end

  test "Relentless Strikes (one telegraph row) hits a lone creature once", ctx do
    assert [{_, _, _spell4, _damage}] = hits_of_one_cast(ctx, 1, 1, @relentless_strikes)
  end

  test "a cast does the effect's damage, not the effect's damage once per decal row", ctx do
    [{_, _, _, damage}] = hits_of_one_cast(ctx, 3, 3, @telekinetic_strike)
    # Telekinetic Strike at level 7: a base value of 137 (the client's formula, DamageCalculator),
    # 95-103% variance, a level 7 creature's armor, a crit up to 1.5x: well under twice that.
    assert damage < 137 * 2
  end

  test "Hyper Wave (a hidden row and two preview decals, displayFlags 1 and 2) hits once", ctx do
    assert [{_, _, 41275, _}] = hits_of_one_cast(ctx, 2, 2, 25472)
  end

  test "Zap (a hidden row and a decal drawn 1 unit ahead of it) hits once", ctx do
    # The geometry stop-gap counted the decal as a second area: two hits.
    assert [{_, _, 41438, _}] = hits_of_one_cast(ctx, 2, 2, 25635)
  end

  test "Precision Strike (two identical rows, no hidden row: the stop-gap) hits once", ctx do
    spell4_id = 38_989
    [%{id: effect_id}] = Enum.filter(Store.get_spell4_effects(spell4_id), &(&1.effectType == 8))
    {player, target} = place(ctx, 5, 5)
    before = creature(ctx.zone, target).entity.health

    flush_sent()
    cast(ctx.zone, player, {:spell4, spell4_id}, target, 1)
    packets = collect(3_000, 5)

    starts =
      for {:server_spell_start, data} <- packets,
          %{spell4_id: ^spell4_id, caster_id: ^player} = start <- [SpellPacketDecode.start(data)],
          do: start

    assert [%{server_unique_id: cast_id}] = starts

    # Delayed primary damage is reported at impact, not in a standalone combat log.
    impacts =
      for {:server_spell_effect_result_announce, data} <- packets,
          %{server_unique_id: ^cast_id, target_id: ^target} = impact <-
            [SpellPacketDecode.effect_result_announce(data)],
          do: impact

    assert [%{spell4_effect_id: ^effect_id, results: [%{adjusted_damage: damage}]}] = impacts
    assert damage > 0

    # A delayed hit reports its Multi-Hit separately as combat-log type 6.
    multi_hits =
      for {:server_combat_log, data} <- packets,
          {^player, ^target, ^spell4_id, amount} <- [damage_entry(data, 6)],
          do: amount

    assert length(multi_hits) <= 1
    assert creature(ctx.zone, target).entity.health == before - damage - Enum.sum(multi_hits)
    refute Enum.any?(damage_entries(packets), &match?({^player, ^target, ^spell4_id, _}, &1))
  end

  # Gamma Rays (Spell4 29874) draws three lanes and does its own damage in the centre one; the side
  # lanes belong to Left Line (34775) and Right Line (35886), Proxy spells with a hidden hit row each.
  @gamma_rays 29874
  @gamma_lines [34775, 35886]

  test "Gamma Rays hits once per beam: the centre lane itself, each side lane by its Line spell (bez-4bpk)",
       ctx do
    # Production report 14: 5 hits with all three beams on the creature, 2 with only a side beam.
    {player, creature} = place(ctx, 4, 4)
    [%{all: lanes}] = rows_containing(ctx, @gamma_rays, creature)
    assert length(lanes) >= 2

    hits = hits(ctx, 4, player, creature, {:spell4, @gamma_rays})
    base = Enum.filter(hits, &(elem(&1, 2) == @gamma_rays))
    lines = Enum.filter(hits, &(elem(&1, 2) in @gamma_lines))

    assert length(base) == 1
    assert length(lines) == length(lanes) - 1
    assert length(hits) == length(lanes)
  end

  @gamma_base 16_322
  @gamma_refund_row 212_574
  @gamma_refund 52_449
  @actuators 6

  test "Tier 8 Gamma Rays refunds one Actuator across its three landed beams", ctx do
    {medic, target, auras} = ranked_gamma_rays(ctx, 504, 9)

    # Neither route can start the window for a hit from outside the Gamma Rays group.
    for event <- [:dealt_damage, :dealt_defense_damage] do
      assert {^auras, [], []} =
               Procs.fire(auras, event, medic, target, 0, source: %{spell4_id: 32_893})
    end

    landed = hits(ctx, 504, medic, target, @gamma_base)

    assert Enum.sort(for {_, _, spell, damage} <- landed, damage > 0, do: spell) ==
             [52_427, 52_437, 52_446]

    assert Vital.value(zone_state(ctx.zone).player_info[medic], @actuators) == 3.0

    # A delayed beam cannot refund the same cast again, even after the window expires.
    auras = zone_state(ctx.zone).player_info[medic].auras
    assert %{proc: %{window_at: fired_at, fired: 1, refunded_cast: root}} = gamma_proc(auras)
    source = %{spell4_id: 52_446, root_spell4_id: 52_427, cast_root: root}

    for event <- [:dealt_damage, :dealt_defense_damage] do
      assert {^auras, [], []} =
               Procs.fire(auras, event, medic, target, fired_at + 650, source: source)
    end

    # A different cast still observes the shared 500 ms window.
    next = %{source | cast_root: root + 1}

    assert {^auras, [], []} =
             Procs.fire(auras, :dealt_damage, medic, target, fired_at + 499, source: next)

    assert {_, [], [{^medic, %{spell4_id: @gamma_refund, user_initiated: false} = request}]} =
             Procs.fire(auras, :dealt_damage, medic, target, fired_at + 500, source: next)

    # A proc names the unit it is cast at, the holder included (PR 2285): the refund is aimed at the Medic itself.
    assert request.target_id == medic
  end

  test "Tier 7 Gamma Rays still spends two Actuators when it lands", ctx do
    {medic, target, _auras} = ranked_gamma_rays(ctx, 505, 8)

    landed = hits(ctx, 505, medic, target, @gamma_base)
    assert Enum.any?(landed, &match?({_, _, 52_426, damage} when damage > 0, &1))
    assert Vital.value(zone_state(ctx.zone).player_info[medic], @actuators) == 2.0
  end

  defp ranked_gamma_rays(ctx, id, rank) do
    previous = Application.fetch_env(:bezgelor_world, :innate_passives)
    Application.put_env(:bezgelor_world, :innate_passives, true)

    on_exit(fn ->
      case previous do
        {:ok, value} -> Application.put_env(:bezgelor_world, :innate_passives, value)
        :error -> Application.delete_env(:bezgelor_world, :innate_passives)
      end
    end)

    Persistence.reset(id)
    on_exit(fn -> Persistence.reset(id) end)
    medic = enter_player(ctx.zone, id, class: 4, level: 50, position: @pos, health: 1_000_000)

    Instance.spec_request(
      ctx.zone,
      medic,
      {:changes,
       %ClientRequestActionSetChanges{
         actions: [@gamma_base],
         action_set_index: 0,
         action_tiers: [{@gamma_base, rank}]
       }}
    )

    target = spawn_creature(ctx.world_id, ahead(@pos, 0.0, 3.0), health: 50_000_000, level: 50)
    view(target, connection_of(ctx.zone, medic))
    Instance.creature_enter_combat(ctx.zone, target, medic)
    eventually(fn -> MapSet.member?(zone_state(ctx.zone).players_in_combat, medic) end)
    assert Vital.value(zone_state(ctx.zone).player_info[medic], @actuators) == 4.0

    auras =
      eventually(fn ->
        auras = zone_state(ctx.zone).player_info[medic][:auras] || %{}
        if gamma_proc(auras), do: auras
      end)

    {medic, target, auras}
  end

  defp gamma_proc(auras),
    do:
      Enum.find_value(auras, fn {_, aura} -> if aura.effect_id == @gamma_refund_row, do: aura end)

  test "Gamma Rays' own hit area is its centre lane; a spell whose Proxy repeats its one area keeps it" do
    placed = Caster.telegraphs(spell4!(@gamma_rays), %{position: @pos, rotation: {0.0, 0.0, 0.0}})
    assert length(placed) == 3

    assert [%{telegraph_damage: %{id: 310}}] =
             TelegraphRows.without_proxy_lanes(placed, @gamma_rays, -1)

    # Relentless Strikes (32078): its one row is also its Proxy's lane; it keeps it.
    relentless = Caster.telegraphs(spell4!(32078), %{position: @pos, rotation: {0.0, 0.0, 0.0}})
    assert relentless != []
    assert TelegraphRows.without_proxy_lanes(relentless, 32078, -1) == relentless

    assert TelegraphRows.proxy_lanes?(@gamma_rays)
    refute TelegraphRows.proxy_lanes?(32078)
  end

  test "Tremor (its line is its Proxy's lane) hits a creature on the line only with the eruption",
       ctx do
    # Tremor (36227) only proxies: the line (36637, hidden row 1015) proxies the eruption (38998)
    # onto every unit it holds. Of the eruption's two Damage rows one hits: their caster prerequisites
    # are the same condition, not equal (36676) and equal (36677). The line lane drops out of Tremor's
    # own hit areas (bez-4bpk) without changing that.
    {player, creature} = place(ctx, 1, 1)
    hits = hits(ctx, 1, player, creature, {:spell4, @tremor})

    conditions =
      for %{effectType: 8, prerequisiteIdCasterApply: id} <- Store.get_spell4_effects(38_998) do
        {:ok, p} = Store.get_prerequisite(id)
        {p.prerequisiteTypeId0, p.objectId0, p.value0, p.prerequisiteComparisonId0}
      end

    assert [{type, object, value, 2}, {type, object, value, 1}] = conditions
    assert [{_, _, 38_998, _}] = hits
  end

  test "Bolt Caster (three drawn lanes, one hidden lane per phase) hits once per phase whose hidden lane holds the creature",
       ctx do
    {player, creature} = place(ctx, 2, 2)
    phases = rows_containing(ctx, 34836, creature)
    expected = phases |> Enum.map(&length(&1.hit_areas)) |> Enum.sum()
    every_lane = phases |> Enum.map(&length(&1.all)) |> Enum.sum()
    # The drawn lanes would add hits: the rule matters here.
    assert expected >= 1 and expected < every_lane

    hits =
      ctx |> hits(2, player, creature, {:spell4, 34836}) |> Enum.filter(&(elem(&1, 2) == 34836))

    assert length(hits) == expected
  end
end
