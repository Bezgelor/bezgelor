defmodule BezgelorWorld.Spell.CastShapeTest do
  @moduledoc """
  Spell4 rows whose castMethod is not a channel but which carry channel columns (#293). The
  client builds channel data only for Channeled and ChanneledField spells (WildStar64.exe
  0x14055eb0a), so such a spell's cast bar is its cast time (a Multiphase spell's: its phases),
  it expects one execution (or one per phase), and the channel columns are never read. The
  pipeline runs them the same way, and a creature stands for the cast bar, not for cast time
  plus channel.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{CastMethod, Caster}

  # Gruh'ar - Fatal Shot: Normal, 3 s cast; channel columns 1 / 6 / 1 s.
  @fatal_shot 63_677
  # Bosun Octog - Shred: Multiphase, 2.5 s (phases 0.5 / 1 / 1 s); channel columns 1 / 3 / 1 s.
  @shred 41_850
  # Kraggar - Earthquake Phase 1: Channeled with a 3 s cast time; channel 3 / 7 / 1 s.
  @quake 66_694

  @creature %{guid: 0x4000_0001, type: :creature, position: {1.0, 2.0, 3.0}, rotation: {0.0, 0.0, 0.0}, alive?: true}

  defp spell(id) do
    {:ok, spell} = Store.get(:spells, id)
    spell
  end

  # Start a creature's cast and execute it to its end: [{at_ms, actions}] for each execution.
  defp run(spell4_id) do
    {caster, actions} = Caster.cast(Caster.new(), %{spell4_id: spell4_id}, @creature, 0)
    {cast_id, delay} = scheduled(actions) || flunk("#{spell4_id} did not start: #{inspect(actions)}")
    run(caster, cast_id, delay, [])
  end

  defp run(caster, cast_id, at, acc) do
    {caster, actions} = Caster.execute(caster, cast_id, @creature, at)

    case scheduled(actions) do
      {^cast_id, delay} -> run(caster, cast_id, at + delay, [{at, actions} | acc])
      nil -> {caster, Enum.reverse([{at, actions} | acc])}
    end
  end

  defp scheduled(actions) do
    Enum.find_value(actions, fn
      {:schedule, delay, cast_id} -> {cast_id, delay}
      _ -> nil
    end)
  end

  defp completed_at(executions), do: Enum.find_value(executions, fn {at, a} -> if Enum.any?(a, &match?({:spell_completed, _, _}, &1)), do: at end)

  test "Fatal Shot: a Normal 3 s cast with channel columns runs once, at 3 s, and completes there" do
    fatal = spell(@fatal_shot)
    assert {fatal.channel_initial_delay, fatal.channel_max_time, fatal.channel_pulse_time} == {1_000, 6_000, 1_000}
    assert CastMethod.of(fatal) == CastMethod.normal()
    assert CastMethod.duration(fatal) == 3_000
    assert %{kind: :single, steps: [%{at: 3_000}]} = CastMethod.schedule(fatal, 3_000)

    {caster, executions} = run(@fatal_shot)
    assert [{3_000, _}] = executions
    assert completed_at(executions) == 3_000
    refute Caster.casting?(caster), "nothing is pending after the cast bar: no channel follows"
  end

  test "Shred: a Multiphase 2.5 s cast with channel columns runs its three phases and completes with the last" do
    shred = spell(@shred)
    assert {shred.channel_initial_delay, shred.channel_max_time, shred.channel_pulse_time} == {1_000, 3_000, 1_000}
    assert CastMethod.of(shred) == CastMethod.multiphase()
    assert CastMethod.duration(shred) == 2_500
    assert %{kind: :multiphase, steps: [%{at: 500}, %{at: 1_500}, %{at: 2_500}]} = CastMethod.schedule(shred, 2_500)

    {caster, executions} = run(@shred)
    assert Enum.map(executions, &elem(&1, 0)) == [500, 1_500, 2_500]
    assert completed_at(executions) == 2_500
    refute Caster.casting?(caster)
  end

  test "a real channel keeps its channel: Kraggar's quake pulses to its channelMaxTime, which is its cast bar" do
    quake = spell(@quake)
    assert CastMethod.of(quake) == CastMethod.channeled()
    assert CastMethod.duration(quake) == 7_000
    assert %{kind: :channel, steps: steps} = CastMethod.schedule(quake, quake.cast_time)
    assert Enum.map(steps, & &1.at) == [3_000, 4_000, 5_000, 6_000, 7_000]
  end

  test "a creature stands for the cast bar, but not for the phases of a Multiphase spell without a cast time" do
    # (nor for an NpcExecutionDelay: none of these three carries one longer than its bar)
    assert CastMethod.stand_ms(spell(@fatal_shot)) == 3_000
    assert CastMethod.stand_ms(spell(@shred)) == 2_500
    assert CastMethod.stand_ms(spell(@quake)) == 7_000
    # Sulak's Call of the Mutated: phases 0 and 2 s, no cast time; Renhakul's Activate Machines: 200 s
    # of phases. The creature does not stand for the phases, only for an NpcExecutionDelay the spell
    # carries (`CastMethod.npc_execution_delay/1`), shorter than them.
    for id <- [84_172, 80_327] do
      assert CastMethod.duration(spell(id)) > 0
      assert CastMethod.stand_ms(spell(id)) == CastMethod.npc_execution_delay(spell(id))
      assert CastMethod.stand_ms(spell(id)) < CastMethod.duration(spell(id))
    end
  end

  # Boss mechanics that come when a cast's bar runs out (#387). The scripts of the first list wait for
  # `on_cast_completed`, the last execution, so that must fall on the bar's end. The spells of the second list go on
  # after the bar, and strike at its end in an earlier phase: their scripts keep a timer of the bar's length.
  test "the boss casts whose end is the mechanic: the last execution falls on the bar's end, or the phase that strikes does" do
    ends = fn id -> CastMethod.schedule(spell(id), spell(id).cast_time).steps end

    for {id, bar} <- [
          {83_021, 8_100},
          {65_240, 8_000},
          {45_503, 8_000},
          {45_104, 3_000},
          {46_356, 8_000},
          {69_485, 10_000},
          {56_589, 3_000},
          {43_370, 4_500},
          {39_681, 10_000}
        ] do
      assert List.last(ends.(id)).at == bar, "#{id}"
      # (DNA Siphon's channelMaxTime is 3,001 ms.)
      assert_in_delta CastMethod.duration(spell(id)), bar, 1, "#{id}"
    end

    # Disconnect, Crater, Tempest (normal, veteran): {phase, bar, the last phase}
    for {id, phase, bar, last} <- [
          {43_377, 1, 5_200, 5_700},
          {60_442, 3, 7_500, 8_000},
          {39_682, 6, 30_000, 32_000},
          {63_114, 6, 15_000, 17_000}
        ] do
      assert CastMethod.duration(spell(id)) == bar, "#{id}"
      assert %{at: ^bar} = Enum.find(ends.(id), &(&1.phase == phase))
      assert List.last(ends.(id)).at == last, "#{id}"
    end

    # Obliterate channels: its first pulse is 5 s in.
    assert %{at: 5_000} = hd(ends.(46_870))
  end

  test "no Spell4 of another cast method channels, whatever its channel columns say" do
    shaped =
      for s <- Store.list(:spells),
          (s[:channel_max_time] || 0) > 0 or (s[:channel_pulse_time] || 0) > 0,
          CastMethod.of(s) not in [CastMethod.channeled(), 3],
          do: s

    # 3,562 rows in the client's Spell4 table (2,276 Normal, 957 Multiphase, 295 Aura, ...)
    assert length(shaped) > 3_000

    for s <- shaped do
      assert CastMethod.schedule(s, s.cast_time).kind != :channel, "#{s.id} channels"
      assert CastMethod.duration(s) <= max(s.cast_time, 0) or CastMethod.of(s) == CastMethod.multiphase(), "#{s.id}"
    end
  end
end
