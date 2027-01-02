defmodule BezgelorWorld.Zone.CloneRotationTest do
  @moduledoc """
  What the Stalker's Clone does while it is out (`BezgelorWorld.Zone.Pets.pet_rotation/1`), apart from
  its summon. Its tooltip (texts.json, "Create a clone that lasts for ..."): damage row 84583 "3 times
  every 1.25s", row 84591 "every 5s", and "if an enemy unit is out of range, the clone pounces on the
  target applying a Snare" (row 85727, 3 s). It swung its model's one attack every 2.5 s instead.
  """
  # The clone wears its owner's look, which is read from the database (`Pets.mimic/2`).
  use BezgelorDb.DataCase, async: false

  import BezgelorWorld.ScriptCase

  alias BezgelorCore.Entity
  alias BezgelorData.Store
  alias BezgelorWorld.BossWire
  alias BezgelorWorld.Spell.{HitTiming, Unit}
  alias BezgelorWorld.Zone.{CreatureCombat, Creatures, Instance, Pets}

  @owner 0x2000_0001
  @clone_summon 38_973
  @clone 35_141
  # "Stalker - Clone Pet - Slash - Base": three Proxy rows (133, 433, 733 ms) of Slash - Damage.
  @slash 38_984
  @slash_damage 38_985
  @strike 38_989
  @pounce 39_273
  # Slash - Base's one Spell4Thresholds row: the player's "Stalker - Shred - 2nd hit".
  @shred_second 38_766
  @snare 21

  # The rows each tier's tooltip names, in order: slash damage, strike damage, Snare.
  @tooltip_rows %{
    38_973 => {84_583, 84_591, 85_727},
    60_604 => {146_328, 146_344, 146_362},
    60_605 => {146_329, 146_346, 146_364},
    60_606 => {146_330, 146_348, 146_366},
    60_607 => {146_331, 146_350, 146_368},
    60_608 => {146_332, 146_352, 146_370},
    60_609 => {146_333, 146_354, 146_372},
    60_610 => {146_334, 146_356, 146_374},
    60_611 => {146_335, 146_358, 146_376}
  }

  # Built at start-up on a server; left lazy, the zone's first attack waits 2 to 3 s for them.
  setup_all do
    BezgelorWorld.Warmup.run()
    :ok
  end

  describe "the clone's tick" do
    test "it slashes every 1.25 s and strikes every 5 s on a foe in reach, never both on one tick" do
      {state, pet, foe} = state(@clone_summon, @clone, 4.0)
      casts = casts(state, 10_000)

      assert Enum.all?(casts, fn {_ms, guid, request} ->
               guid == pet and request.target_id == foe
             end)

      assert at(casts, @strike) == [0, 5_000]
      # The strike goes first and takes a slash's place: the next slash is a beat after it.
      assert at(casts, @slash) == [1_250, 2_500, 3_750, 6_250, 7_500, 8_750]
      assert at(casts, @pounce) == []
      assert length(casts) == 8
    end

    test "it pounces on a foe out of reach, once in the spell's own cooldown" do
      {state, _pet, _foe} = state(@clone_summon, @clone, 18.0)

      # No zone runs the casts here, so nothing moves the clone: it runs the rest of the way.
      casts = casts(state, 10_000)
      assert at(casts, @pounce) == [0]
      assert at(casts, @slash) != []
    end

    test "a foe beyond Pounce's 25 m is run to first" do
      {state, _pet, _foe} = state(@clone_summon, @clone, 40.0)
      casts = casts(state, 10_000)
      assert [first] = at(casts, @pounce)
      assert first > 0
    end

    test "a rooted clone does not pounce" do
      {state, pet, _foe} = state(@clone_summon, @clone, 18.0)

      root = %{cc_state: 2, expires_at: nil, spell4_id: 1}
      state = put_in(state.zone_creatures.creatures[pet][:auras], %{1 => root})

      assert casts(state, 2_000) == []
    end

    test "without a target it casts nothing" do
      {state, _pet, _foe} = state(@clone_summon, @clone, 4.0)
      state = put_in(state.player_info[@owner][:target], nil)
      assert casts(state, 3_000) == []
    end

    # Control: a pet with an attack and no rotation still swings that attack alone.
    test "a Phantom (Spectral Swarm) keeps its own auto-attack" do
      {state, _pet, _foe} = state(55_674, 52_772, 4.0)
      attacks = state |> casts(5_000) |> Enum.map(fn {_, _, r} -> r.spell4_id end) |> Enum.uniq()
      assert attacks != []
      assert attacks -- [55_682, 55_683] == []
    end
  end

  describe "pet_rotation/1" do
    test "each tier of Clone uses the spells whose rows its tooltip names" do
      for {summon, {slash_row, strike_row, snare_row}} <- @tooltip_rows do
        rotation = Pets.pet_rotation(summon)

        assert %{slash: slash, strike: strike, pounce: pounce} = rotation,
               "no rotation for #{summon}"

        proxied = for %{effectType: 26, dataBits00: id} <- Store.get_spell4_effects(slash), do: id
        assert [damage, damage, damage] = proxied
        assert slash_row in row_ids(damage), "slash of #{summon}"
        assert strike_row in row_ids(strike), "strike of #{summon}"
        assert snare_row in row_ids(pounce), "pounce of #{summon}"
      end
    end

    test "no other summon has one" do
      # Spectral Swarm, Artillerybot, Geist's summoner and an unknown spell.
      for summon <- [55_674, 42_814, 0], do: assert(Pets.pet_rotation(summon) == nil)
    end
  end

  # Its hits are timed by the model the client shows, its owner's with the class's weapon, not by its own creature's.
  test "a clone's hits are timed by its owner's model" do
    for {race, sex} <- [{1, 0}, {1, 1}, {4, 0}, {13, 0}] do
      {state, pet, _foe} = state(@clone_summon, @clone, 4.0, %{race: race, sex: sex})
      clone = Unit.from_creature(state.zone_creatures.creatures[pet])
      owner = %{type: :player, race: race, sex: sex, class: 5}

      assert HitTiming.caster_model(clone) == HitTiming.caster_model(owner)
      ms = HitTiming.animation_ms(%{id: @strike}, clone)
      assert ms > 0, "no hit time for the strike of race #{race}, sex #{sex}"
      assert ms == HitTiming.animation_ms(%{id: @strike}, owner)
    end
  end

  describe "in a zone" do
    test "near its foe it lands the slash chain and the strikes, and no player Shred" do
      {_zone, pet, foe} = zone_with_clone(4.0)
      timed = collect_timed(9_000)
      packets = Enum.map(timed, &elem(&1, 1))

      hits =
        for {_c, ^foe, spell4, amount} <- BossWire.strikes(packets, pet), do: {spell4, amount}

      by_spell = Enum.frequencies_by(hits, &elem(&1, 0))
      starts = packets |> BossWire.casts(pet) |> Enum.frequencies_by(& &1.spell4_id)

      # (six in 9 s, a seventh when the zone's ticks come early)
      assert starts[@slash] in 5..7, inspect(starts)
      assert by_spell[@slash_damage] >= 15, inspect(by_spell)
      assert by_spell[@strike] == 2, inspect(by_spell)
      refute Map.has_key?(starts, @shred_second)
      refute Map.has_key?(starts, @pounce)
      # Only the two attacks of the tooltip hurt.
      assert Enum.sort(Map.keys(by_spell)) == [@slash_damage, @strike]

      # The three slashes of a chain start one after another (300 ms), not in one instant.
      slashes =
        for {ms, packet} <- timed, BossWire.cast_ids([packet], pet) == [@slash_damage], do: ms

      gaps = slashes |> Enum.chunk_every(2, 1, :discard) |> Enum.map(fn [a, b] -> b - a end)
      assert length(slashes) >= 15
      assert Enum.min(gaps) >= 150, inspect(gaps)
    end

    test "a foe 18 m away is pounced on and snared for 3 s, then slashed" do
      {zone, pet, foe} = zone_with_clone(18.0)

      # The Snare, and how far the clone is from the foe in the zone state that first has it.
      assert {snare, distance} =
               eventually(
                 fn ->
                   creatures = state_of(zone).zone_creatures.creatures
                   auras = Map.values(Map.get(creatures[foe], :auras, %{}))
                   snare = Enum.find(auras, &(&1[:cc_state] == @snare))
                   if snare, do: {snare, ground_distance(creatures[pet], creatures[foe])}
                 end,
                 3_000
               )

      # The leap put it there (1.5 m short of the foe): it has had no time to run 18 m.
      assert distance <= 2.0,
             "snared from #{Float.round(distance, 1)} m away: the clone did not leap to its foe"

      assert snare.spell4_id == @pounce
      assert snare.caster_guid == pet
      assert_in_delta snare.expires_at - System.monotonic_time(:millisecond), 3_000, 300

      packets = collect_packets_for(3_000)
      starts = packets |> BossWire.casts(pet) |> Enum.map(& &1.spell4_id)
      assert Enum.count(starts, &(&1 == @pounce)) == 1
      assert @slash in starts

      assert Enum.any?(BossWire.hits(packets, pet), fn {_, target, spell4, _} ->
               target == foe and spell4 == @slash_damage
             end)
    end
  end

  # -- helpers ---------------------------------------------------------------------

  defp row_ids(spell4_id), do: Enum.map(Store.get_spell4_effects(spell4_id), & &1.id)

  # A level 20 owner with a pet of `summon` out and, as its target, a foe `distance` m in front of the pet.
  defp state(summon, creature_id, distance, look \\ %{}) do
    entity = %Entity{
      guid: @owner,
      type: :player,
      position: {100.0, 0.0, 100.0},
      rotation: {0.0, 0.0, 0.0},
      level: 20
    }

    state = %{
      zone_creatures: Creatures.new(1),
      creature_casters: %{},
      entities: %{@owner => entity},
      # The clone wears its owner's look (`Pets.mimic/2`), so the owner has an id and a class.
      player_info: %{
        @owner => %{
          connection: self(),
          character: Map.merge(%{id: 1, class: 5, faction_id: 166}, look),
          pets: %{}
        }
      }
    }

    spec = %{effect: %{dataBits00: creature_id, durationTime: 60_000}, spell4_id: summon}
    state = Pets.summon(state, @owner, spec)
    [pet] = Map.keys(state.player_info[@owner].pets)
    # The pet stands 2 m behind its owner, at z 102.
    {zone_creatures, foe} = spawn_foe(state.zone_creatures, [100.0, 0.0, 102.0 - distance])
    state = %{state | zone_creatures: zone_creatures}
    {put_in(state.player_info[@owner][:target], foe), pet, foe}
  end

  defp spawn_foe(zone_creatures, position) do
    {{:ok, foe}, zone_creatures} =
      Creatures.spawn_dynamic(zone_creatures, %{
        creature_id: 2,
        position: position,
        faction1: 281,
        faction2: 281,
        stat_overrides: [%{stat_id: 10, value: 20.0}]
      })

    zone_creatures =
      Creatures.update(
        zone_creatures,
        foe,
        &%{&1 | entity: %{&1.entity | health: 5_000_000, max_health: 5_000_000}}
      )

    {zone_creatures, foe}
  end

  # The casts of `ms` of zone ticks (250 ms), as `{ms since the first tick, pet, request}`.
  defp casts(state, ms) do
    start = System.monotonic_time(:millisecond)

    {_state, casts} =
      Enum.reduce(0..(ms - 250)//250, {state, []}, fn at, {state, acc} ->
        {state, casts} = Pets.tick(state, start + at)
        {state, acc ++ for({pet, request} <- casts, do: {at, pet, request})}
      end)

    casts
  end

  defp at(casts, spell4_id), do: for({ms, _pet, %{spell4_id: ^spell4_id}} <- casts, do: ms)

  # `collect_packets_for/1` with the time each packet came (ms).
  defp collect_timed(ms), do: collect_until(System.monotonic_time(:millisecond) + ms)

  defp collect_until(deadline) do
    receive do
      {:sent, op, data, verdict} ->
        assert verdict == :ok, "#{op} rejected by the client: #{inspect(verdict)}"
        [{System.monotonic_time(:millisecond), {op, data}} | collect_until(deadline)]
    after
      max(deadline - System.monotonic_time(:millisecond), 0) -> []
    end
  end

  # Where the two are now, a creature on the run at its place on the way.
  defp ground_distance(a, b) do
    now = System.monotonic_time(:millisecond)
    {ax, _, az} = CreatureCombat.current_position(a, now)
    {bx, _, bz} = CreatureCombat.current_position(b, now)
    :math.sqrt((ax - bx) ** 2 + (az - bz) ** 2)
  end

  defp state_of({world_id, instance_id}),
    do: GenServer.call(Instance.via_tuple(world_id, instance_id), :get_state)

  # A Stalker whose Clone has just come, `distance` m from the foe the Stalker targets.
  defp zone_with_clone(distance) do
    {world_id, instance_id} = zone = start_zone()

    guid =
      enter(zone, connection(),
        position: {0.0, 0.0, 0.0},
        health: 1_000_000,
        character: [class: 5, level: 20]
      )

    :sys.replace_state(GenServer.whereis(Instance.via_tuple(world_id, instance_id)), fn state ->
      {zone_creatures, foe} = spawn_foe(state.zone_creatures, [0.0, 0.0, 2.0 - distance])
      state = %{state | zone_creatures: zone_creatures}
      put_in(state.player_info[guid][:target], foe)
    end)

    foe = state_of(zone).player_info[guid].target

    Instance.cast_spell(zone, guid, %{
      spell4_id: @clone_summon,
      target_id: guid,
      user_initiated: false
    })

    assert [pet] =
             eventually(
               fn ->
                 with [_ | _] = pets <- Map.keys(state_of(zone).player_info[guid][:pets] || %{}),
                      do: pets,
                      else: (_ -> nil)
               end,
               3_000
             )

    {zone, pet, foe}
  end
end
