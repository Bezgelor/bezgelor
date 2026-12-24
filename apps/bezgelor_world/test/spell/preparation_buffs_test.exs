defmodule BezgelorWorld.Spell.PreparationBuffsTest do
  @moduledoc """
  Stalker Preparation (Spell4Base 32921): "At the end of the channel, gain an Empower and a Defense"
  (text 463323 and one per tier). Both are effects of one buff, also named Preparation:
  the two ForcedAction rows of "Preparation - Proxy Buff"
  (Spell4Base 32954), which no client row casts. Durations and chances below are the tooltips' (the
  chance rises by 1% and the duration by 0.5 s a tier, from 8% and 4 s).
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{Caster, DamageCalculator, DesignedLinks, ForcedAction, PlayerProperties}

  # The vital Impale spends.
  @suit_power 8

  # In-game tier => {Preparation, its buff, chance, duration in ms}.
  @tiers for tier <- 0..8,
             do:
               {tier, if(tier == 0, do: 50_184, else: 60_139 + tier),
                if(tier == 0, do: 50_237, else: 60_147 + tier), 0.08 + tier * 0.01,
                4_000 + tier * 500}

  defp stalker do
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
      properties: PlayerProperties.base(5, 50),
      alive?: true,
      class: 5,
      vitals: %{},
      abilities: [],
      action_set: [],
      auras: []
    }
  end

  defp world do
    counter = :counters.new(1, [])

    %{
      units_near: fn _position, _radius -> [] end,
      unit: fn _guid -> nil end,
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

  defp run(spell4_id, until) do
    unit = stalker()
    {caster, actions} = Caster.cast(Caster.new(), %{spell4_id: spell4_id, tier: 1}, unit, 0)
    drain(caster, unit, Enum.map(actions, &{0, &1}), [], until)
  end

  defp drain(caster, _unit, [], done, _until), do: {caster, Enum.reverse(done)}

  defp drain(caster, unit, [{t, {:schedule, delay, id} = action} | rest], done, until)
       when t + delay <= until do
    {caster, more} = Caster.execute(caster, id, unit, t + delay, world())
    queue = Enum.sort_by(rest ++ Enum.map(more, &{t + delay, &1}), &elem(&1, 0))
    drain(caster, unit, queue, [{t, action} | done], until)
  end

  defp drain(caster, unit, [{t, action} | rest], done, until),
    do: drain(caster, unit, rest, [{t, action} | done], until)

  # What the buff's auras do, in the order they were applied.
  defp buffs(timed, spell4_id) do
    for {t, {:apply_aura, _guid, %{spell4_id: ^spell4_id} = aura}} <- timed,
        do: {t, aura.forced_action, aura}
  end

  for {tier, spell, buff, chance, duration} <- @tiers do
    test "T#{tier}: the whole channel gives the buff, with its crit and deflect rolls" do
      {_caster, timed} = run(unquote(spell), 10_000)

      assert [{t, {:extra_roll, :crit, crit}, a}, {t, {:extra_roll, :deflect, deflect}, _b}] =
               timed |> buffs(unquote(buff)) |> Enum.sort_by(fn {_t, {_, kind, _}, _} -> kind end)

      assert t >= 3_000
      assert_in_delta crit, unquote(chance), 0.0001
      assert_in_delta deflect, unquote(chance), 0.0001
      assert a.duration == unquote(duration)
    end
  end

  test "nothing before the channel ends" do
    {caster, timed} = run(60_142, 1_200)
    assert buffs(timed, 60_150) == []
    assert Caster.casting?(caster)
  end

  # The channel stopped at `at` ms by `stop`: what follows, run to 10 s.
  defp ended_at(spell, at, stop) do
    {caster, timed} = run(spell, at)
    [channel] = Map.keys(caster.pending)
    unit = Map.put(stalker(), :vitals, %{@suit_power => 100.0})
    {caster, actions} = stop.(caster, channel, unit)
    left = for {t, {:schedule, delay, _id}} = due <- timed, t + delay > at, do: due
    {_caster, after_it} = drain(caster, unit, left ++ Enum.map(actions, &{at, &1}), [], 10_000)
    {Map.has_key?(caster.pending, channel), after_it}
  end

  defp press(request),
    do: fn caster, _channel, unit ->
      Caster.cast(caster, Map.put_new(request, :tier, 1), unit, 1_200, world())
    end

  for {tier, spell, buff, _chance, duration} <- @tiers do
    test "T#{tier}: the player stopping the channel early gives the buff at once" do
      {running?, timed} =
        ended_at(unquote(spell), 1_200, &Caster.stop(&1, &2, &3, 1_200))

      refute running?
      # Once, not again when the channel would have run out.
      assert [{t, _, a}, {t, _, _}] = buffs(timed, unquote(buff))
      assert t < 1_500
      assert a.duration == unquote(duration)
    end
  end

  test "stopping it right after it starts gives the buff too" do
    {running?, timed} = ended_at(60_142, 50, &Caster.stop(&1, &2, &3, 50))
    refute running?
    assert [{t, _, _}, {t, _, _}] = buffs(timed, 60_150)
    assert t < 500
  end

  # A macro's two presses, or two that arrive together: the second is handled before the first pulse.
  for {name, stop} <- [
        {"another press", quote(do: press(%{spell4_id: 38_779}))},
        {"the player stopping it", quote(do: &Caster.stop(&1, &2, &3, 0))}
      ] do
    test "#{name} before the first pulse gives the buff once, and starts the cooldown" do
      unit = Map.put(stalker(), :vitals, %{@suit_power => 100.0})
      {caster, _} = Caster.cast(Caster.new(), %{spell4_id: 60_142, tier: 1}, unit, 0, world())
      [channel] = Map.keys(caster.pending)
      assert Caster.remaining_cooldowns(caster, 0) == %{}

      {caster, actions} = unquote(stop).(caster, channel, unit)
      refute Map.has_key?(caster.pending, channel)
      assert %{60_142 => left} = Caster.remaining_cooldowns(caster, 0)
      assert left > 4_000
      {_caster, timed} = drain(caster, unit, Enum.map(actions, &{0, &1}), [], 10_000)
      assert length(buffs(timed, 60_150)) == 2
    end
  end

  # Impale and Punish may be cast while another cast runs (propertyFlags 0x1), Clone and
  # Maelstrom may not; the default attack has a global cooldown of its own.
  for {name, spell} <- [
        {"Impale", 38_779},
        {"Punish", 48_584},
        {"Clone", 38_973},
        {"Maelstrom", 88_168},
        {"the default attack", 55_198}
      ] do
    test "#{name} pressed during the channel ends it, and gives the buff" do
      {running?, timed} = ended_at(60_142, 1_200, press(%{spell4_id: unquote(spell)}))
      refute running?
      assert [{t, _, _}, {t, _, _}] = buffs(timed, 60_150)
      assert t < 1_500
    end
  end

  test "a held key's repeat of another ability ends it too" do
    {running?, timed} =
      ended_at(60_142, 1_200, press(%{spell4_id: 38_779, held_resend: true}))

    refute running?
    assert length(buffs(timed, 60_150)) == 2
  end

  test "a press that is refused, a second press of Preparation and a proc leave it running" do
    refused = fn caster, _channel, unit ->
      # Impale costs Suit Power.
      unit = put_in(unit.vitals[@suit_power], 0.0)
      Caster.cast(caster, %{spell4_id: 38_779, tier: 1}, unit, 1_200, world())
    end

    again = press(%{spell4_id: 60_142})
    proc = press(%{spell4_id: 38_779, user_initiated: false})

    for stop <- [refused, again, proc] do
      {running?, timed} = ended_at(60_142, 1_200, stop)
      assert running?
      assert [{t, _, _}, {t, _, _}] = buffs(timed, 60_150)
      assert t >= 3_000
    end
  end

  # CastResults CCInterrupt and CasterDead, as the zone sends them.
  for {name, result} <- [{"crowd control", 0x101}, {"death", 0x39}] do
    test "#{name} ends the channel without the buff" do
      {running?, timed} =
        ended_at(60_142, 1_200, fn caster, _channel, unit ->
          Caster.interrupt(caster, unquote(result), unit, 1_200)
        end)

      refute running?
      assert buffs(timed, 60_150) == []
    end
  end

  test "another channel stopped early gives nothing" do
    # The Medic's Discharge.
    {caster, _} = Caster.cast(Caster.new(), %{spell4_base_id: 38_201}, stalker(), 0)
    [channel] = Map.keys(caster.pending)
    {caster, actions} = Caster.stop(caster, channel, stalker(), 100)
    assert caster.pending == %{}
    refute List.keymember?(actions, :schedule, 0)

    # A meal has a buff for its whole channel only.
    {:ok, meal} = Store.get(:spells, 82_352)
    assert DesignedLinks.on_finish(meal) != []
    assert DesignedLinks.on_early_end(meal) == []
  end

  describe "the rule" do
    test "is only for Preparation's own rows" do
      rows = Store.get_spell4_effects(50_237)
      assert length(rows) == 2

      for row <- rows do
        assert {:extra_roll, _kind, _chance} = ForcedAction.rule(row)
        # The same row on a spell nobody checked, a limited number of hits, a spell group.
        assert ForcedAction.rule(%{row | spellId: 999_999}) == nil
        assert ForcedAction.rule(Map.put(row, :dataBits01, 1)) == nil
        assert ForcedAction.rule(Map.put(row, :dataBits05, 333)) == nil
      end
    end

    test "ends with the buff" do
      auras = %{
        1 => %{forced_action: {:extra_roll, :crit, 0.08}, expires_at: 60},
        2 => %{forced_action: {:extra_roll, :deflect, 0.09}, expires_at: 60},
        3 => %{expires_at: nil}
      }

      assert ForcedAction.extra_rolls(auras, 59) == %{crit: 0.08, deflect: 0.09}
      assert ForcedAction.extra_rolls(auras, 60) == %{}
    end
  end

  describe "the rolls" do
    @hit_row %{
      id: 140_383,
      spellId: 58_591,
      targetFlags: 4,
      effectType: 8,
      damageType: 1,
      dataBits00: 1_065_353_216,
      parameterType02: 10,
      parameterValue02: 100.0
    }
    @unit %{level: 50, health: 100_000, max_health: 100_000, shield: 0, max_shield: 0}

    # Each chance roll in turn takes the next of `rolls` (the last one repeats).
    defp rolls(rolls) do
      {:ok, agent} = Agent.start_link(fn -> rolls end)

      fn
        95, 103 ->
          100

        1, 10_000 ->
          Agent.get_and_update(agent, fn
            [r] -> {r, [r]}
            [r | rest] -> {r, rest}
          end)
      end
    end

    defp unit(extra \\ %{}), do: Map.merge(@unit, %{properties: %{}, extra_rolls: extra})

    defp result(attacker, victim, roll) do
      case DamageCalculator.calculate(attacker, victim, @hit_row, random: rolls(roll)) do
        :deflect -> :deflect
        {:hit, d} -> d.combat_result
      end
    end

    test "the crit effect is one more roll for a critical hit" do
      # 8%: a roll of 800 in 10,000 is the last that succeeds.
      assert result(unit(%{crit: 0.08}), unit(), [9_999, 800]) == 1
      assert result(unit(%{crit: 0.08}), unit(), [9_999, 801]) == 2
      assert result(unit(), unit(), [9_999, 1]) == 2
    end

    test "the deflect effect is one more roll to deflect" do
      assert result(unit(), unit(%{deflect: 0.08}), [9_999, 800]) == :deflect
      assert result(unit(), unit(%{deflect: 0.08}), [9_999, 801, 9_999]) == 2
      assert result(unit(), unit(), [9_999, 1, 9_999]) != :deflect
    end

    test "the crit effect does not deflect and the deflect effect does not crit" do
      assert result(unit(), unit(%{crit: 1.0}), [9_999]) == 2
      assert result(unit(%{deflect: 1.0}), unit(), [9_999]) == 2
    end
  end
end
