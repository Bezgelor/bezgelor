defmodule BezgelorWorld.Script.WilderrunTrapTest do
  @moduledoc """
  GitHub #1912 (player report 2493): the Wilderrun Trap (Creature2 49808) of Giant's Wall did nothing to a player who
  walked into it. It now casts the client's spell of its name (47818) at a player who comes within 2.4 m
  (`Zone.Hazards`: its model's 1 m hit radius at modelScale 1.4, plus the player's own): held for 3.5 s (CCState 12,
  Disable) and taking about a third of the maximum health in all (ours, `spell_effect_overrides.json`: the client's row
  holds 10 s and takes 11 % a second). The trap is the captured one the report was made at. It is a plant drawn as an
  attached effect, so the unit has no pose of its own and never sends one.

  Every drop of the health is checked on its own: the row is a share of the target's maximum health, so a tick is a
  truncated roll of that share in the calculator's normal spread, with no deflect, glance, shield, absorb, crit,
  Multi-Hit or other modifier, and every gain between two drops is the zone's regeneration step. The low is then
  rebuilt from the ordered health the client was told, not from a share of the maximum.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Spell.DamageCalculator
  alias BezgelorWorld.Spell.Unit
  alias BezgelorWorld.Test.SpellPacketDecode

  @moduletag timeout: 120_000

  @trap 49_808
  @trap_at {1505.544, -784.5911, -2564.724}
  @spell 47_818
  @damage_effect 161_791
  @disabled 12
  @hold_ms 3_500
  @hold_effects [112_429, 112_430, 161_791, 161_989]

  # The client's share of the target's maximum health a tick takes (Spell4Effects row 161791).
  @share 0.11

  setup do
    zone = start_zone(world_id: 22, instance_id: 998_000 + System.unique_integer([:positive]))
    conn = connection()
    walker = enter_at(zone, conn, 6.0, 9_101)
    [%{entity: %{guid: trap}}] = creatures_of(zone, @trap, @trap_at, 2.0)
    BezgelorWorld.CreatureViewers.add(trap, conn)
    {:ok, zone: zone, conn: conn, walker: walker, trap: trap}
  end

  defp enter_at(zone, conn, distance, id) do
    enter(zone, conn,
      id: id,
      position: beside(distance),
      character: [faction_id: 166, level: 34],
      # (a placeholder: `Instance.enter` recomputes a player's full health from its properties)
      health: 1_000,
      luck: false
    )
  end

  # The second player's connection: its packets go to a sink of its own, so they never mix with the walker's
  # ordered packets. `ScriptCase.connection/1` still has the client's parser judge every packet; the sink drops the
  # ones the client accepts and keeps the ones it rejects for `other_errors/0`, which the test asserts is empty.
  defp other_connection do
    test = self()
    connection(spawn_link(fn -> other_sink(test) end))
  end

  defp other_sink(test) do
    receive do
      {:sent, _opcode, _data, :ok} ->
        other_sink(test)

      {:sent, opcode, _data, verdict} ->
        # (kept for the test's own assertion below: a packet the second player's client rejects fails the test)
        send(test, {:other_error, opcode, verdict})
        other_sink(test)

      _ ->
        other_sink(test)
    end
  end

  # The packets the second player's client rejected, drained from the test's mailbox.
  defp other_errors(acc \\ []) do
    receive do
      {:other_error, opcode, verdict} -> other_errors([{opcode, verdict} | acc])
    after
      0 -> Enum.reverse(acc)
    end
  end

  defp beside(distance) do
    {x, y, z} = @trap_at
    {x, y, z + distance}
  end

  defp walk_to(zone, guid, distance),
    do: Instance.player_moved(zone, guid, beside(distance), {0.0, 0.0, 0.0})

  defp entity(zone, guid) do
    {:ok, entity} = Instance.get_entity(zone, guid)
    entity
  end

  defp health(zone, guid), do: entity(zone, guid).health

  defp held?({world, instance}, guid) do
    auras = :sys.get_state(Instance.via_tuple(world, instance)).player_info[guid][:auras] || %{}
    Enum.any?(auras, fn {_, aura} -> Map.get(aura, :cc_state) == @disabled end)
  end

  # The auras holding `guid` (CCState 12, Disable).
  defp holds({world, instance}, guid) do
    auras = :sys.get_state(Instance.via_tuple(world, instance)).player_info[guid][:auras] || %{}

    for {_, aura} <- auras, Map.get(aura, :cc_state) == @disabled, do: aura
  end

  # The player as the spell pipeline sees it (its properties, vitals and auras).
  defp player_unit(zone, guid) do
    {:ok, %{unit: unit}} = Instance.command_snapshot(zone, guid)
    unit
  end

  # The trap as the spell pipeline sees it.
  defp creature_unit(zone, guid), do: zone |> Instance.get_creature(guid) |> Unit.from_creature()

  test "the trap holds a player who steps on it for its 3.5 s and takes about a third of the health, and nobody else's",
       %{zone: zone, conn: conn, walker: walker, trap: trap} do
    # (the second player's own connection: a packet to a unit goes to every connection in the zone, and this test
    # reads the walker's own ordered packets)
    other = enter_at(zone, other_connection(), 4.0, 9_102)

    # (the entry's 1000 is a placeholder: the zone works each player's health out from its properties)
    walker_full = entity(zone, walker)
    other_full = entity(zone, other)
    assert walker_full.health == walker_full.max_health and walker_full.max_health > 0
    assert other_full.health == other_full.max_health and other_full.max_health > 0

    # (the row the trap's spell ticks with, as the server reads it: the client's, with our designed 3.5 s hold)
    damage_row =
      Enum.find(BezgelorData.Store.get_spell4_effects(@spell), &(&1.id == @damage_effect))

    assert is_map(damage_row), "Spell4 #{@spell} has no effect #{@damage_effect}"

    assert damage_row.parameterType00 == 7,
           "effect #{@damage_effect} is not a share of the target's maximum"

    assert_in_delta damage_row.parameterValue00, @share, 0.001
    assert damage_row.tickTime == 1_000, "a tick is #{damage_row.tickTime} ms"
    assert damage_row.durationTime == @hold_ms, "the row holds for #{damage_row.durationTime} ms"
    assert DamageCalculator.health_share?(damage_row), "the share of health is not read as one"

    assert DamageCalculator.row_pierce(damage_row) == 1.0,
           "the row does not pierce the armor it shares"

    # (a tick a second, and the hold is over before the next one)
    ticks = div(damage_row.durationTime, damage_row.tickTime)

    # (nothing may deflect, glance, shield, absorb, make the target vulnerable or change the hit otherwise)
    target = player_unit(zone, walker)
    attacker = creature_unit(zone, trap)
    assert target.health == walker_full.max_health and target.max_health == walker_full.max_health
    assert DamageCalculator.rating_percent(target, 33) == 0.0, "the target deflects"
    assert DamageCalculator.rating_percent(target, 58) == 0.0, "the target glances"

    assert Map.get(target.properties, 164, 0) == 0,
           "the target's base glance chance is not the neutral 0"

    assert Map.get(target.properties, 159, 1.0) == 1.0,
           "the target takes more or less physical damage"

    assert DamageCalculator.mitigation(target, damage_row.damageType) == 0.0,
           "the target's armor mitigates a part of the tick"

    assert target.shield == 0 and target.absorb_pools == [],
           "the target has a shield or an absorb"

    assert target.cc_states == [], "the target is vulnerable"
    assert target.personal_mods == [] and target.personal_damage_modifiers == []
    assert attacker.deflected_chance == 0.0, "the trap's hits are deflected"

    # (a share of the target's health does not crit, and a tick does not Multi-Hit: no crit roll for this row)
    assert Map.get(attacker.properties, 141, 1.0) == 1.0,
           "the trap's physical damage dealt is not neutral"

    assert Map.get(attacker.properties, 57, 0) == 0 and Map.get(attacker.properties, 196, 0) == 0,
           "the trap's Vigor changes its hits"

    # (the base is the client's share of the real maximum, truncated as the calculator does: not the row alone)
    base = trunc(walker_full.max_health * @share)
    assert DamageCalculator.base_damage(attacker, target, damage_row) == base

    # (the calculator's own rolls for this effect at the trap's level, a low and a high answer; the second probe
    # must ask for the same endpoints as the first)
    {low_hit, [{1, 10_000}, {roll_low, roll_high}]} =
      probe(attacker, target, damage_row, fn low, _high -> low end)

    {high_hit, [{1, 10_000}, {^roll_low, ^roll_high}]} =
      probe(attacker, target, damage_row, fn _low, high -> high - 1 end)

    assert roll_high > roll_low
    assert low_hit.raw_damage == base and high_hit.raw_damage == base
    assert low_hit.adjusted_damage == rolled_hit(base, roll_low)
    assert high_hit.adjusted_damage == rolled_hit(base, roll_high - 1)

    for hit <- [low_hit, high_hit] do
      assert hit.combat_result == 2,
             "a tick is not an ordinary hit: #{inspect(hit.combat_result)}"

      assert hit.glance_amount == 0 and hit.absorbed_amount == 0 and hit.shield_absorb_amount == 0
      refute Map.has_key?(hit, :multi_hit), "a tick Multi-Hits"
    end

    rolls = for roll <- roll_low..(roll_high - 1), do: rolled_hit(base, roll)
    assert Enum.min(rolls) == low_hit.adjusted_damage
    assert Enum.max(rolls) == high_hit.adjusted_damage

    walk_to(zone, walker, 2.5)
    _ = collect_packets_for(1_000)
    refute held?(zone, walker), "it springs from more than 2.4 m"

    walk_to(zone, walker, 0.5)
    assert eventually(fn -> held?(zone, walker) end, 4_000), "not held"

    # (the hold and the lowest the health gets: it comes back by itself afterwards)
    start = System.monotonic_time(:millisecond)
    assert length(holds(zone, walker)) == 1, "the trap holds the player more than once"
    {samples, packets, released} = sample_hold(zone, conn, walker, start, 6_000)
    sampled_low = samples |> Enum.map(&elem(&1, 1)) |> Enum.min()
    duration = released && System.monotonic_time(:millisecond) - start
    step = regen_step(walker_full.max_health)

    # (the cast the trap opened on the walker: the first start it sent, decoded, so its ticks can be told apart
    # from any other cast in the zone)
    assert [cast | _] = starts(packets), "the client was not told of the trap's spell"
    assert cast.caster_id == trap, "the trap's spell was cast by #{inspect(cast.caster_id)}"

    # (the ordered health the walker's own client was told, each change against the health before it)
    updates =
      for {:server_player_health_update, data} <- packets,
          {^walker, h} <- [health_update(data)],
          do: h

    track = health_track(walker_full.health, updates)
    drops = for {_before, _after, change} <- track, change < 0, do: -change
    gains = for {_before, _after, change} <- track, change > 0, do: change

    recast =
      for {:server_spell_start, data} <- packets,
          {cast_id, @spell} <- [start_ids(data)],
          cast_id != cast.server_unique_id,
          start_packet = SpellPacketDecode.start(data),
          start_packet.caster_id == trap,
          do: start_packet

    # (the client was shown the trap's ticks: the announcements of the trap's own damage row, each matched to this
    # cast and to the walker below)
    announcements = damage_announcements(packets)
    decoded = Enum.map(announcements, &announced_hit(&1, cast, walker))
    hits = for {:ok, hit} <- decoded, do: hit
    rejected_hits = for {:error, _} = error <- decoded, do: error

    low_health = low_point(walker_full.health, walker_full.max_health, track)
    low = low_health.low

    observed =
      "start #{walker_full.health}, health #{inspect([walker_full.health | updates], charlists: :as_lists)}, " <>
        "drops #{inspect(drops, charlists: :as_lists)}, gains #{inspect(gains, charlists: :as_lists)}, " <>
        "damage ticks to the low #{low_health.damage_ticks}, recovery ticks to the low " <>
        "#{low_health.recovery_ticks}, recovery to the low #{low_health.recovery}, " <>
        "unexpected gains #{inspect(low_health.bad_gains, charlists: :as_lists)}, low #{low}, " <>
        "sampled low #{sampled_low}, step #{step}, rolls #{inspect(rolls, charlists: :as_lists)}, " <>
        "cast #{inspect(cast.server_unique_id)}, announcements #{length(announcements)}, " <>
        "hits #{inspect(hits, charlists: :as_lists)}, rejected hits #{inspect(rejected_hits)}, " <>
        "held #{inspect(released)} ms of #{inspect(duration)}"

    assert [{_, _, change} | _] = track
    assert change < 0, "the first change was not the trap's hit: #{observed}"
    assert released, "still held after 6 s: #{observed}"
    assert released <= 5_000, "held too long: #{observed}"
    assert [{_, _, true} | _] = samples, "not held"

    assert Enum.any?(samples, fn {ms, _, held?} -> ms >= 3_000 and held? end),
           "let go before 3 s: #{observed}"

    # (one trap, one cast, one hold, and its ticks: no drop after the last, no second catch while it held)
    assert recast == [], "the trap sprang again while it held: #{observed}"
    refute held?(zone, walker), "caught again as it let go: #{observed}"

    assert length(drops) == ticks,
           "expected #{ticks} drops of the trap, got #{length(drops)}: #{observed}"

    for drop <- drops,
        do: assert(drop in rolls, "a drop of #{drop} is not one of the rolls: #{observed}")

    assert low_health.damage_ticks == ticks,
           "the low came before the trap's last tick: #{observed}"

    # (where the client was shown each tick, it is the same hit in the same order: the trap's own cast, on the walker,
    # with the trap's damage row and a single damage result; no announcement is a fourth drop)
    assert length(hits) == ticks,
           "expected #{ticks} announcements of the trap, got #{length(hits)}: #{observed}"

    assert rejected_hits == [],
           "a damage announcement is not the trap's tick on the walker: #{observed}"

    assert hits == drops, "the shown hits are not the drops in order: #{observed}"

    # (each change up to the low is the zone's own regeneration step, and nothing else healed: the telemetry holds,
    # over a period of 250 ms, not one gain per tick of the trap)
    assert low_health.bad_gains == [], "an unexpected gain: #{observed}"

    # (the low rebuilt from the full start, the validated drops and the gains the zone's rule makes to it)
    assert low == walker_full.health - Enum.sum(drops) + low_health.recovery, observed

    assert low == Enum.min(updates),
           "the rebuilt low is not the lowest the client was told: #{observed}"

    # (the health the zone itself had, whenever it was asked: always one the client was told, and the lowest of them one
    # of those from the low on, so the zone took the last tick too)
    for {_, health, _} <- samples,
        do:
          assert(
            health in [walker_full.health | updates],
            "the zone had a health of #{health} the client was not told of: #{observed}"
          )

    assert sampled_low in Enum.drop_while(updates, &(&1 != low)),
           "the sampled low is not from after the trap's last tick: #{observed}"

    # (ours: the client's rows hold 10 s; the hold is Kel Voreth's 3.5 s, `spell_effect_overrides.json`)
    for id <- @hold_effects do
      row = Enum.find(BezgelorData.Store.get_spell4_effects(@spell), &(&1.id == id))
      assert row.durationTime == @hold_ms, "effect #{id} holds for #{row.durationTime} ms"
    end

    refute held?(zone, other)
    assert health(zone, other) == other_full.health
    assert script_errors(zone) == []

    rejected = other_errors()
    assert rejected == [], "the second player's client rejected packets: #{inspect(rejected)}"
  end

  test "who stays on the trap is not caught again, who comes back to it is", ctx do
    %{zone: zone, conn: conn, walker: walker} = ctx
    walk_to(zone, walker, 0.5)
    assert_caught(zone, conn, walker)

    # (it is ready again 25 s after it sprang, and it leaves alone whom it caught)
    assert springs(conn, 27_000) == 0
    refute held?(zone, walker)

    walk_to(zone, walker, 4.0)
    assert springs(conn, 1_000) == 0
    walk_to(zone, walker, 0.5)
    assert_caught(zone, conn, walker)
    assert script_errors(zone) == []
  end

  # The trap holds the walker, and their client was told of the one spell it cast.
  defp assert_caught(zone, conn, walker) do
    assert eventually(fn -> held?(zone, walker) end, 4_000), "not held"
    assert [_] = starts(packets_so_far(conn)), "the client was not told of one spell of the trap"
  end

  # How often the trap springs within `ms`.
  defp springs(conn, ms), do: length(starts(collect_packets_for(ms) ++ packets_so_far(conn)))

  # The starts of the trap's spell in `packets`, decoded, in order.
  defp starts(packets) do
    for {:server_spell_start, data} <- packets,
        {_cast_id, @spell} <- [start_ids(data)],
        do: SpellPacketDecode.start(data)
  end

  # Every packet the zone has sent the walker by now and this test has not read yet, in order. The connection has the
  # client's parser judge one packet at a time, so on a busy machine packets can wait there while the zone goes on:
  # the mark goes through the connection behind them and comes back after the last one.
  defp packets_so_far(conn) do
    mark = make_ref()
    send(conn, {:mark, mark})
    packets_to(mark)
  end

  defp packets_to(mark) do
    receive do
      {:connection_message, {:mark, ^mark}} ->
        []

      {:sent, op, data, verdict} ->
        assert verdict == :ok, "#{op} rejected by the client: #{inspect(verdict)}"
        [{op, data} | packets_to(mark)]
    after
      60_000 -> flunk("the walker's connection does not answer")
    end
  end

  # A truncated roll of `base` at `roll` percent, in the calculator's own order (`DamageCalculator.rolled/4`: the
  # share of the roll first, then the Vigor factor, which these rows carry as the neutral 1.0 asserted above).
  defp rolled_hit(base, roll), do: trunc(base * (roll / 100) * 1.0)

  # A tick of `effect` on a neutral `victim` as the calculator rolls it, with the rolls it asked for (the callback's
  # own `{low, high}`s, C# `Random.Next` semantics): `{description, rolls}`.
  defp probe(attacker, victim, effect, answer) do
    test = self()

    random = fn low, high ->
      send(test, {:roll, low, high})
      answer.(low, high)
    end

    {:hit, description} =
      DamageCalculator.calculate(attacker, victim, effect, periodic: true, random: random)

    {description, rolls()}
  end

  defp rolls do
    receive do
      {:roll, low, high} -> [{low, high} | rolls()]
    after
      0 -> []
    end
  end

  # ServerSpellStart's cast id and Spell4 id (32 bits, then 18): enough of any start to tell which cast it is,
  # without decoding the rest of an unrelated spell's packet.
  defp start_ids(data) do
    {:ok, cast_id, reader} = data |> PacketReader.new() |> PacketReader.read_uint32()
    {:ok, spell4_id, _reader} = PacketReader.read_bits(reader, 18)
    {cast_id, spell4_id}
  end

  # ServerPlayerHealthUpdate: `unit_id` uint32, `health` uint32, then the update mask.
  defp health_update(data) do
    {:ok, unit, reader} = data |> PacketReader.new() |> PacketReader.read_uint32()
    {:ok, health, _reader} = PacketReader.read_uint32(reader)
    {unit, health}
  end

  # The health a zone tick puts back (`Zone.Instance.regenerate_players/1`): `step` up to the maximum.
  defp regen_step(max_health), do: max(div(max_health, 200), 1)

  defp regen_gain(max_health, health), do: min(max_health - health, regen_step(max_health))

  # The effect-result announcements in `packets` of the trap's damage row, in order: the only announcements this
  # test reads as the trap's ticks.
  defp damage_announcements(packets) do
    for {:server_spell_effect_result_announce, data} <- packets,
        announce = SpellPacketDecode.effect_result_announce(data),
        announce.spell4_effect_id == @damage_effect,
        do: announce
  end

  # One of those announcements as the health it took: `{:ok, taken}` only for the walker's own cast of the trap on
  # the walker with exactly one damage result that is a number, `{:error, why}` for anything else, so a missing or
  # malformed tick of the trap fails the test rather than being dropped.
  defp announced_hit(announce, cast, walker) do
    cond do
      announce.server_unique_id != cast.server_unique_id ->
        {:error, {:cast, announce.server_unique_id, cast.server_unique_id}}

      announce.target_id != walker ->
        {:error, {:target, announce.target_id, walker}}

      true ->
        # (4 is the damage type of a heal's result)
        case for result <- announce.results, result.damage_type != 4, do: damage_taken(result) do
          [taken] when is_integer(taken) -> {:ok, taken}
          other -> {:error, {:results, other}}
        end
    end
  end

  defp damage_taken(result),
    do: result.adjusted_damage + result.absorbed_amount + result.shield_absorb_amount

  # The health `start` at, then each change after it: `{before, after, change}`.
  defp health_track(start, updates) do
    {track, _last} =
      Enum.map_reduce(updates, start, fn health, before ->
        {{before, health, health - before}, health}
      end)

    track
  end

  # The lowest health in `track`, and what it took to get there from `start`: `%{low, damage_ticks, recovery_ticks,
  # recovery, bad_gains}`. The damage ticks are the drops up to and including the one that reached the low, the
  # recovery ticks are the gains up to it; each gain of the whole track is checked on its own against the zone's rule
  # from the health before it, and the computed gains up to the low are summed (`recovery`). A gain that is not the
  # rule's is kept, with the health before it and what it should have been, in `bad_gains`.
  defp low_point(start, max_health, track) do
    {low, _seen, to_low} =
      Enum.reduce(track, {start, [], []}, fn {_before, after_health, _change} = step,
                                             {low, seen, to_low} ->
        seen = [step | seen]

        if after_health < low,
          do: {after_health, seen, Enum.reverse(seen)},
          else: {low, seen, to_low}
      end)

    recovery =
      for {before, _after, change} <- to_low, change > 0, do: regen_gain(max_health, before)

    bad_gains =
      for {before, _after, change} <- track,
          change > 0,
          expected = regen_gain(max_health, before),
          change != expected,
          do: {before, change, expected}

    %{
      low: low,
      damage_ticks: Enum.count(to_low, fn {_before, _after, change} -> change < 0 end),
      recovery_ticks: length(recovery),
      recovery: Enum.sum(recovery),
      bad_gains: bad_gains
    }
  end

  # The hold and the health of `guid`, sampled about every 100 ms from `start` until the trap lets go or `limit_ms`
  # have passed: `{samples, packets, released_ms}`, each sample `{elapsed_ms, health, held?}`, `packets` every packet
  # the client was sent during the hold in order, `released_ms` nil if the trap still holds the player at the limit.
  defp sample_hold(zone, conn, guid, start, limit_ms),
    do: sample_hold(zone, conn, guid, start, start + limit_ms, [], [])

  defp sample_hold(zone, conn, guid, start, deadline, samples, packets) do
    held? = held?(zone, guid)
    elapsed = System.monotonic_time(:millisecond) - start
    samples = [{elapsed, health(zone, guid), held?} | samples]

    cond do
      not held? ->
        # (`packets` is newest first, a chunk at a time from the reversed collect; put it back in order, then the
        # rest of what the zone sent until it let go)
        {Enum.reverse(samples), Enum.reverse(packets) ++ packets_so_far(conn), elapsed}

      System.monotonic_time(:millisecond) >= deadline ->
        {Enum.reverse(samples), Enum.reverse(packets), nil}

      true ->
        packets = Enum.reverse(collect_packets_for(100), packets)
        sample_hold(zone, conn, guid, start, deadline, samples, packets)
    end
  end
end
