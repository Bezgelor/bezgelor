defmodule BezgelorWorld.Spell.BladeDanceChannelEndTest do
  @moduledoc """
  Tier 8 Blade Dance's extra tick (issue 2911, F09).

  Text 507899: "On channel end, deal an additional tick of damage." The client has that tick as
  Spell4 54385, "Esper - Blade Dance - T8 Damage": the five damage rows of the Tier 8 channel
  (54369), one per Psi Point spent, after a cast time of 500 ms, which is the channel's own pulse
  time. No client row casts it.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase, except: [cast: 3, creature: 2, player: 2]

  alias BezgelorData.Store
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.CombatCase
  alias BezgelorWorld.Spell.{Caster, EffectCoverage, PlayerProperties}
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 120_000
  @moduletag :capture_log

  @pos {1_000.0, 10.0, 1_000.0}
  @base_tier_8 54_360
  @tier_8 54_369
  @tick 54_385
  # The channels of tier 0, tier 4 and tier 7.
  @lower_tiers [33_009, 54_365, 54_368]
  # The holders of 1 to 5 Psi Points spent, which the damage rows' caster prerequisites test.
  @spent [83_139, 83_140, 83_141, 83_142, 83_143]
  @mind_burst 32_809
  @psi_points 6
  @magic_mitigation 146

  describe "a channel that runs out" do
    test "deals five pulses and one more tick of the same damage, for each number of Psi Points" do
      amounts =
        for spent <- @spent do
          foe = foe(1, 4.0)
          timed = run(@tier_8, [foe], spent)

          assert [{_, amount} | _] = pulses = damage(timed, foe.guid, @tier_8)
          assert Enum.map(pulses, &elem(&1, 1)) == List.duplicate(amount, 5)
          {last, _} = List.last(pulses)

          assert damage(timed, foe.guid, @tick) == [{last + 500, amount}]
          amount
        end

      assert amounts == amounts |> Enum.uniq() |> Enum.sort()
    end

    test "the closing tick shares the melee bonus from three Illusions" do
      foe = foe(1, 4.0)
      unit = esper(List.last(@spent))

      # IllusionaryBladesTest checks that three stacks give property 138 a multiplier of 1.03.
      [plain, boosted] =
        for multiplier <- [1.0, 1.03] do
          caster = put_in(unit.properties[138], multiplier)
          timed = run_as(caster, @tier_8, [foe], nil)
          assert [{_, pulse} | _] = damage(timed, foe.guid, @tier_8)
          assert [{_, ^pulse}] = damage(timed, foe.guid, @tick)
          pulse
        end

      assert boosted > plain
      assert_in_delta boosted, plain * 1.03, 1.0
    end

    test "the tick pierces the armor its pulses pierce" do
      foe = foe(1, 4.0, %{properties: %{@magic_mitigation => 0.4}})
      timed = run(@tier_8, [foe])

      assert [{_, pulse} | _] = damage(timed, foe.guid, @tier_8)
      assert [{_, ^pulse}] = damage(timed, foe.guid, @tick)

      bare = foe(1, 4.0)
      assert [{_, unarmored} | _] = damage(run(@tier_8, [bare]), bare.guid, @tier_8)
      # 25% of the 40% is pierced.
      assert_in_delta pulse / unarmored, 0.7, 0.01
    end

    test "the tick takes the pulses' foes: the 5 nearest within 10 m" do
      near = for n <- 1..7, do: foe(n, n * 1.0)
      timed = run(@tier_8, near)

      for spell <- [@tier_8, @tick], n <- 1..7 do
        hits = length(damage(timed, Enum.at(near, n - 1).guid, spell))
        expected = if n > 5, do: 0, else: if(spell == @tick, do: 1, else: 5)
        assert hits == expected, "foe #{n} took #{hits} hits of #{spell}, not #{expected}"
      end

      far = foe(1, 12.0)
      assert damage(run(@tier_8, [far]), far.guid, @tick) == []
    end

    test "the lower tiers have their five pulses only" do
      for channel <- @lower_tiers do
        foe = foe(1, 4.0)
        timed = run(channel, [foe])

        assert length(damage(timed, foe.guid, channel)) == 5
        assert damage(timed, foe.guid, @tick) == []
      end
    end
  end

  describe "a channel that is cut short" do
    # CastResults CCInterrupt and CasterDead, as the zone sends them.
    for {name, stop} <- [
          {"stopped by the player", quote(do: &Caster.stop(&1, &2, &3, &4))},
          {"interrupted by crowd control",
           quote(do: &__MODULE__.interrupt(&1, &2, &3, &4, 0x101))},
          {"ended by death", quote(do: &__MODULE__.interrupt(&1, &2, &3, &4, 0x39))},
          {"ended by another ability", quote(do: &__MODULE__.press(&1, &2, &3, &4))}
        ],
        at <- [700, 1_900] do
      test "#{name} at #{at} ms has no extra tick" do
        foe = foe(1, 4.0)
        timed = run(@tier_8, [foe], hd(@spent), {unquote(at), unquote(stop)})

        assert length(damage(timed, foe.guid, @tier_8)) == div(unquote(at), 500) + 1
        assert damage(timed, foe.guid, @tick) == []
      end
    end

    test "another ability after the last pulse leaves the extra tick" do
      foe = foe(1, 4.0)
      timed = run(@tier_8, [foe], hd(@spent), {2_200, &press/4})

      assert length(damage(timed, foe.guid, @tier_8)) == 5
      assert [_] = damage(timed, foe.guid, @tick)
    end

    test "crowd control or death after the last pulse stops the extra tick" do
      for result <- [0x101, 0x39] do
        foe = foe(1, 4.0)
        stop = {2_200, &interrupt(&1, &2, &3, &4, result)}
        timed = run(@tier_8, [foe], hd(@spent), stop)

        assert length(damage(timed, foe.guid, @tier_8)) == 5
        assert damage(timed, foe.guid, @tick) == []
      end
    end
  end

  test "no client row casts the tick; only the Tier 8 channel reaches it" do
    refute Enum.any?(
             Store.list(:spell4_effects),
             &(Map.get(&1, :effectType) == 0x1A and Map.get(&1, :dataBits00) == @tick)
           )

    assert @tick in EffectCoverage.closure([@base_tier_8])
    for channel <- @lower_tiers, do: refute(@tick in EffectCoverage.closure([channel]))
  end

  describe "in a zone, from the Esper's press" do
    test "the whole channel hits six times" do
      {zone, player, foe} = zone_fight()
      CombatCase.cast(zone, player, {:spell4, @base_tier_8}, foe)

      assert length(hits(zone, foe, 3_800)) == 6
      assert Enum.count(starts(), &(&1 == @tick)) == 1
    end

    test "a stopped channel never casts the tick" do
      {zone, player, foe} = zone_fight()
      CombatCase.cast(zone, player, {:spell4, @base_tier_8}, foe)

      channel =
        eventually(fn ->
          Enum.find_value(zone_state(zone).player_info[player].caster.pending, fn {id, cast} ->
            if cast.spell4.id == @tier_8 and Map.get(cast, :went), do: id
          end)
        end)

      Instance.stop_cast(zone, player, channel)

      assert length(hits(zone, foe, 3_800)) in 1..2
      starts = starts()
      assert @tier_8 in starts
      refute @tick in starts
    end
  end

  def interrupt(caster, _channel, unit, now, result),
    do: Caster.interrupt(caster, result, unit, now)

  # Mind Burst, a press of the player's own.
  def press(caster, _channel, unit, now),
    do: Caster.cast(caster, %{spell4_id: @mind_burst}, unit, now, world([]))

  defp zone_fight do
    {zone, world_id} = start_zone()
    id = 5_000_000 + System.unique_integer([:positive])
    player = enter_player(zone, id, class: 3, level: 50, position: @pos, health: 1_000_000)
    foe = spawn_creature(world_id, ahead(@pos, 0.0, 4.0), level: 50, health: 50_000_000)
    Instance.change_vital(zone, player, @psi_points, 3)
    {zone, player, foe}
  end

  # The drops of the foe's health within `ms`.
  defp hits(zone, foe, ms) do
    deadline = System.monotonic_time(:millisecond) + ms
    hits(zone, foe, deadline, 50_000_000, [])
  end

  defp hits(zone, foe, deadline, health, drops) do
    now = CombatCase.creature(zone, foe).entity.health
    drops = if now < health, do: [health - now | drops], else: drops

    if System.monotonic_time(:millisecond) >= deadline do
      Enum.reverse(drops)
    else
      Process.sleep(20)
      hits(zone, foe, deadline, now, drops)
    end
  end

  # The Spell4 of every ServerSpellStart received so far.
  defp starts do
    for {:server_spell_start, data} <- collect(0) do
      {:ok, _cast_id, reader} = PacketReader.read_uint32(PacketReader.new(data))
      {:ok, spell4_id, _} = PacketReader.read_bits(reader, 18)
      spell4_id
    end
  end

  defp damage(timed, guid, spell4_id),
    do: for({t, {:damage, ^guid, amount, %{spell4_id: ^spell4_id}}} <- timed, do: {t, amount})

  defp foe(n, distance, extra \\ %{}) do
    Map.merge(
      %{
        guid: 0x4000_0000 + n,
        type: :creature,
        entity_type: 0,
        position: ahead(@pos, 0.0, distance),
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
        vitals: %{}
      },
      extra
    )
  end

  defp esper(spent) do
    %{
      guid: 0x2000_0001,
      type: :player,
      entity_type: 20,
      position: @pos,
      rotation: {0.0, 0.0, 0.0},
      hit_radius: 1.0,
      faction: 166,
      level: 50,
      health: 100_000,
      max_health: 100_000,
      shield: 0,
      max_shield: 0,
      properties: PlayerProperties.base(3, 50),
      alive?: true,
      class: 3,
      vitals: %{@psi_points => 5.0, 15 => 1_000.0},
      abilities: [],
      action_set: [],
      auras: [spent]
    }
  end

  defp world(units) do
    counter = :counters.new(1, [])

    %{
      units_near: fn _position, _radius -> units end,
      unit: fn guid -> Enum.find(units, &(&1.guid == guid)) end,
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

  # The channel, cast by the server as its base's Proxy row does, and everything it schedules, in
  # time order: [{time, action}]. `stop` is `{at, fun}`: what happens to the caster at `at` ms.
  defp run(channel, units, spent \\ hd(@spent), stop \\ nil) do
    run_as(esper(spent), channel, units, stop)
  end

  defp run_as(unit, channel, units, stop) do
    {caster, actions} =
      Caster.cast(Caster.new(), %{spell4_id: channel, user_initiated: false}, unit, 0)

    [cast_id] = Map.keys(caster.pending)
    queue = Enum.map(actions, &{0, &1})
    queue = if stop, do: queue ++ [{0, {:stop, stop, cast_id}}], else: queue
    drain(caster, unit, sort(queue), [], world(units))
  end

  defp drain(_caster, _unit, [], done, _world), do: Enum.reverse(done)

  defp drain(caster, unit, [{t, action} | rest], done, world) do
    {caster, at, more} =
      case action do
        {:schedule, delay, id} ->
          {caster, more} = Caster.execute(caster, id, unit, t + delay, world)
          {caster, t + delay, more}

        {:delayed_cast, delay, request} ->
          {caster, more} = Caster.cast(caster, request, unit, t + delay)
          {caster, t + delay, more}

        {:impact, delay, _target, landed, _blocked} ->
          {caster, t + delay, landed}

        {:stop, {at, fun}, cast_id} ->
          {caster, more} = fun.(caster, cast_id, unit, at)
          {caster, at, more}

        _ ->
          {caster, t, []}
      end

    queue = sort(rest ++ Enum.map(more, &{at, &1}))
    drain(caster, unit, queue, [{t, action} | done], world)
  end

  # By when each action takes place, not when it was scheduled.
  defp sort(queue), do: Enum.sort_by(queue, &due/1)

  defp due({t, {:schedule, delay, _id}}), do: t + delay
  defp due({t, {:delayed_cast, delay, _request}}), do: t + delay
  defp due({t, {:impact, delay, _target, _landed, _blocked}}), do: t + delay
  defp due({_t, {:stop, {at, _fun}, _cast_id}}), do: at
  defp due({t, _action}), do: t
end
