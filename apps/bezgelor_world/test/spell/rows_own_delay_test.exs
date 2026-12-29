defmodule BezgelorWorld.Spell.RowsOwnDelayTest do
  @moduledoc """
  A creature's row with a later delayTime than its spell's first lands at its own time (`Spell.Caster` `late/2`); a
  player's are in `PlayersLateRowsTest`.

  The spells of the client's tables that this is told by:

    * Elemental Strike 28547 (an Elemental Horror): its hit after 900 ms.
    * Adds (Detonate) 76781 (Flameling): 25% of the health of all others at once, and 200% of its caster's own after
      500 ms. (The server deals no creature its own damage: only the client is told of that row.)
    * Squirg Toss 72194: ten rows of one tick each, 2 s to 11 s in, each harder than the one before.

  The client shows an instant hit's number after the EffectInfo DelayTime plus its own part, the missile or the swing
  (`Spell.HitTiming`), so the row's delay goes there once, and the server lands the hit at the sum.
  """
  use ExUnit.Case, async: true

  alias BezgelorCore.Telegraph
  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{Auras, Caster, HitTiming, PlayerProperties}
  alias BezgelorWorld.Test.SpellPacketDecode, as: Decode

  @pos {100.0, 0.0, 100.0}
  @yaw 1.5
  @caster 0x2000_0001
  @other 0x2000_0002
  @creature 0x4000_0001

  @elemental_strike 28_547
  @detonate 76_781
  @squirg_toss 72_194
  @razor_disk 47_820
  @conjure_twister 75_924
  @knock_up_and_away 46_801
  @knock_up_and_away_2 46_802
  @ceiling_plant 86_857
  @thunder_call 39_633
  @static_wave 39_681
  @face_in_the_crowd 29_317
  @face_in_the_crowd_area 44_447
  @fireball 29_286
  @fireball_hit 29_287
  @absorb_healing_debuff 75_608
  @end_bomb 75_610
  @strain_incubation 49_303
  @chest_burst 48_608
  @rod_strikes 39_891
  @rod_strike 39_641
  @clone_slash 38_984
  @clone_slash_damage 38_985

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

  defp ally, do: unit(@other, :player, 1, ahead(4.0))
  defp mob(position), do: unit(@creature, :creature, nil, position)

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

  # One cast run to its execution: {when it runs, its actions}.
  defp go(request, caster, units) do
    {state, actions} = Caster.cast(Caster.new(), request, caster, 0)
    [{ms, id} | _] = for {:schedule, ms, id} <- actions, do: {ms, id}
    {_state, actions} = Caster.execute(state, id, caster, ms, world([caster | units]))
    {ms, actions}
  end

  defp proxied(spell4_id, target), do: %{spell4_id: spell4_id, target_id: target.guid, user_initiated: false}

  defp impacts(actions, guid), do: for({:impact, ms, ^guid, landed, _} <- actions, do: {ms, landed})

  # The EffectInfo of the row for the unit `guid` in the ServerSpellGo.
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

  # What the client adds to a row's DelayTime by itself.
  defp clients_part(spell4_id, row, caster, target) do
    {:ok, spell4} = Store.get(:spells, spell4_id)
    effect = spell4_id |> Store.get_spell4_effects() |> Enum.find(&(&1.id == row))

    case HitTiming.timing(effect, spell4, caster) do
      nil -> 0
      timing -> HitTiming.impact_ms(timing, caster.position, target.position)
    end
  end

  # The row lands `late` ms after the Go plus the client's own part, and the Go tells the client `late`, once.
  defp assert_late(actions, spell4_id, row, late, caster, target) do
    assert info(actions, row, target.guid).delay_time == late
    at = late + clients_part(spell4_id, row, caster, target)
    assert [landed] = for({^at, landed} <- impacts(actions, target.guid), do: landed)
    assert landed != []
  end

  test "a creature's hit lands at its own row's delay (Elemental Strike, 900 ms)" do
    boss = mob(@pos)
    {0, actions} = go(proxied(@elemental_strike, ally()), boss, [ally()])

    assert_late(actions, @elemental_strike, 49_178, 900, boss, ally())
  end

  test "a Flameling's blast hits the others at once; its row on itself has a delay of 500 ms and hurts nobody" do
    flameling = mob(@pos)
    request = Map.put(proxied(@detonate, flameling), :all_players, true)
    {0, actions} = go(request, flameling, [ally()])

    assert %{delay_time: 0, damage: %{}} = info(actions, 199_270, @other)
    assert Enum.all?(impacts(actions, @other), fn {ms, _} -> ms < 500 end)
    assert info(actions, 199_271, @creature).delay_time == 500
    assert impacts(actions, @creature) == []
    assert for({:damage, @creature, _, _} = hit <- actions, do: hit) == []
  end

  # The hit is due when those the spell threw up come down; the server throws no player up, so they could be anywhere.
  for {name, spell, row, distance} <- [
        {"Conjure Twister", @conjure_twister, 196_293, 4.0},
        {"Knock Up And Away", @knock_up_and_away, 109_674, 3.0},
        {"Knock Up And Away's other rings", @knock_up_and_away_2, 109_670, 6.5},
        {"the Ceiling Plant's Knock Up", @ceiling_plant, 226_789, 1.5}
      ] do
    test "#{name} still strikes when it goes off, not when its row says" do
      boss = mob(@pos)
      target = unit(@other, :player, 1, ahead(unquote(distance)))
      actions = every_step(proxied(unquote(spell), boss), boss, [target])

      assert %{delay_time: 0, damage: %{}} = info(actions, unquote(row), @other)
      assert Enum.all?(impacts(actions, @other), fn {ms, _} -> ms < 1_000 end)
    end
  end

  # All executions of a cast (a multiphase one has several), each at its time.
  defp every_step(request, caster, units) do
    {state, actions} = Caster.cast(Caster.new(), request, caster, 0)
    {_state, all} = run_steps(state, actions, 0, caster, world([caster | units]))
    all
  end

  defp run_steps(state, actions, now, caster, world) do
    for {:schedule, ms, id} <- actions, reduce: {state, []} do
      {state, all} ->
        {state, actions} = Caster.execute(state, id, caster, now + ms, world)
        {state, later} = run_steps(state, actions, now + ms, caster, world)
        {state, all ++ actions ++ later}
    end
  end

  describe "a creature's follow-up spell" do
    test "Stormtalon's Static Wave starts 1.5 s after Thunder Call goes off" do
      boss = mob(@pos)
      {_, actions} = go(proxied(@thunder_call, boss), boss, [ally()])

      assert [1_500] = follow_ups(actions, @static_wave)
      refute @static_wave in started(actions)
    end

    test "a row 1 ms after the first goes off with it: the delay only orders the rows" do
      boss = mob(@pos)
      {_, actions} = go(proxied(@face_in_the_crowd, boss), boss, [ally()])

      assert follow_ups(actions, @face_in_the_crowd_area) == []
      assert @face_in_the_crowd_area in started(actions)
    end

    for {name, spell, follow_up} <- [
          {"Living Fireball's hit", @fireball, @fireball_hit},
          {"Laveka's End Bomb", @absorb_healing_debuff, @end_bomb},
          {"the Operants' Chest Burst", @strain_incubation, @chest_burst}
        ] do
      test "#{name} does not wait for its row, by name" do
        boss = mob(@pos)
        {_, actions} = go(proxied(unquote(spell), ally()), boss, [ally()])

        assert follow_ups(actions, unquote(follow_up)) == []
        assert unquote(follow_up) in started(actions)
      end
    end

    test "Lightning Rod's eight strikes come a second apart, 6 s to 13 s in, where the rod stood at the first" do
      rod = ally()
      {6_000, actions} = go(proxied(@rod_strikes, rod), mob(@pos), [rod])

      assert Enum.count(started(actions), &(&1 == @rod_strike)) == 1
      assert follow_ups(actions, @rod_strike) == Enum.map(1..7, &(&1 * 1_000))

      for {:delayed_cast, _, %{spell4_id: @rod_strike} = strike} <- actions,
          do: assert(strike.target_position == rod.position)
    end

    test "a pet's waits as a creature's does: the Stalker's clone strikes three times, 0.3 s apart" do
      clone = Map.merge(mob(@pos), %{faction: 166, owner_guid: @caster})
      target = %{mob(ahead(3.0)) | guid: @creature + 1}
      {133, actions} = go(proxied(@clone_slash, target), clone, [target])

      assert Enum.count(started(actions), &(&1 == @clone_slash_damage)) == 1
      assert follow_ups(actions, @clone_slash_damage) == [300, 600]
    end
  end

  # How long the follow-up `spell` waits, and the spells that start with the actions.
  defp follow_ups(actions, spell), do: for({:delayed_cast, ms, %{spell4_id: ^spell}} <- actions, do: ms)

  defp started(actions), do: for({_, :server_spell_start, bin} <- actions, do: Decode.start(bin).spell4_id)

  describe "a creature's ticking rows" do
    test "Squirg Toss ticks once a second, each row at its own time" do
      squirg = mob(ahead(4.0))
      {0, actions} = go(proxied(@squirg_toss, ally()), squirg, [ally()])

      assert ticks(actions, @other) ==
               [{500, 185_833} | Enum.map(1..10, &{1_000 * (&1 + 1), 202_296 + &1})]

      # Its buff lasts till then.
      assert info(actions, 202_306, @other).time_remaining == 11_001
      assert info(actions, 202_306, @other).delay_time == 0
    end

    test "Razor Disk's hit lands at once, its burn from 1 s later on" do
      skeledroid = mob(ahead(4.0))
      {0, actions} = go(proxied(@razor_disk, ally()), skeledroid, [ally()])

      assert ticks(actions, @other) == Enum.map(2..11, &{1_000 * &1, 112_431})
      assert info(actions, 112_435, @other).delay_time == 0
    end
  end

  # When the timed damage put on `guid` ticks: `{ms, row}`. The zone runs the ticks before it drops the expired auras.
  defp ticks(actions, guid) do
    auras =
      for {:apply_aura, ^guid, %{periodic: %{tick_ms: _}} = aura} <- actions, reduce: Auras.new() do
        auras -> auras |> Auras.add(aura, 0) |> elem(0)
      end

    1..150
    |> Enum.flat_map_reduce(auras, fn step, auras ->
      now = step * 100
      {auras, due} = Auras.advance_ticks(auras, now)
      {auras, _} = Auras.expire(auras, now)
      {Enum.map(due, &{now, &1.effect_id}), auras}
    end)
    |> elem(0)
  end
end
