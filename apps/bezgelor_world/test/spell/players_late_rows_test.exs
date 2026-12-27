defmodule BezgelorWorld.Spell.PlayersLateRowsTest do
  @moduledoc """
  A player's hit or heal with a later delayTime than its spell's first row lands at its own time (`Spell.Caster`
  `late/3`): Extricate, Purify, Antidote, Grapple, Psychic Frenzy below tier 4, the Bruiserbot's Blitz.

  The client shows an instant hit's number after the EffectInfo DelayTime plus its own part, the missile or the swing
  (`Spell.HitTiming`), so the row's delay goes there once, and the server lands the hit at the sum.
  """
  use ExUnit.Case, async: true

  alias BezgelorCore.Telegraph
  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{Caster, HitTiming, PlayerProperties}
  alias BezgelorWorld.Test.SpellPacketDecode, as: Decode

  @pos {100.0, 0.0, 100.0}
  @yaw 1.5
  @caster 0x2000_0001
  @other 0x2000_0002
  @creature 0x4000_0001
  @bot 0x4000_0002

  # Purify and Antidote at tier 8, Psychic Frenzy and Blitz at their base.
  @purify 49_755
  @antidote 52_489
  @psychic_frenzy 36_009
  @blitz 51_322
  @elemental_strike 28_547
  @calm 52_471
  @cave_thumper 52_952
  @arachnapocalypse 39_998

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
      # (enough of everything a cast costs)
      vitals: Map.new(1..20, &{&1, 1_000.0}),
      abilities: [],
      action_set: [],
      auras: []
    }
  end

  defp ahead(distance), do: Telegraph.point_for_telegraph(@pos, @yaw + :math.pi() / 2, distance)

  defp medic, do: unit(@caster, :player, 4, @pos)
  defp warrior, do: unit(@caster, :player, 1, @pos)
  defp slinger, do: unit(@caster, :player, 7, @pos)
  defp ally, do: unit(@other, :player, 1, ahead(4.0))
  defp mob(position), do: unit(@creature, :creature, nil, position)

  defp world(units) do
    %{
      units_near: fn _position, _radius -> units end,
      unit: fn guid -> Enum.find(units, &(&1.guid == guid)) end,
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

  defp proxied(spell4_id, target),
    do: %{spell4_id: spell4_id, target_id: target.guid, user_initiated: false}

  defp impacts(actions, guid),
    do: for({:impact, ms, ^guid, landed, _} <- actions, do: {ms, landed})

  # The EffectInfo of the row for the unit `guid` in the ServerSpellGo. (Arachnapocalypse's lands twice on its own
  # target, which also stands in its area: two alike.)
  defp info(actions, row, guid) do
    [found | others] =
      for {_, :server_spell_go, bin} <- actions,
          target <- Decode.go(bin).targets,
          target.unit_id == guid,
          effect <- target.effects,
          effect.spell4_effect_id == row,
          do: effect

    assert Enum.all?(others, &(&1.delay_time == found.delay_time))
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

  test "Extricate's heals land half a second after the cast, one Go with the whole delay" do
    ally = ally()
    {0, actions} = go(%{spell4_base_id: 26_433, target_id: ally.guid}, medic(), [ally])

    assert_late(actions, 42_241, 95_642, 500, medic(), ally)
    assert for({:heal, _, _} = heal <- actions, do: heal) == []
  end

  test "Purify's and Antidote's heals land 300 ms after what they take off" do
    for {caster, spell, row} <- [{slinger(), @purify, 118_116}, {medic(), @antidote, 124_077}] do
      ally = ally()
      {0, actions} = go(proxied(spell, ally), caster, [ally])

      assert_late(actions, spell, row, 300, caster, ally)
    end
  end

  test "Psychic Frenzy's strike lands 200 ms in" do
    target = mob(ahead(3.0))
    esper = unit(@caster, :player, 3, @pos)
    {_, actions} = go(proxied(@psychic_frenzy, target), esper, [target])

    assert_late(actions, @psychic_frenzy, 73_825, 200, esper, target)
  end

  test "a player's pet's hit waits as its owner's does (Bruiserbot's Blitz, 250 ms)" do
    target = mob(ahead(3.0))
    bot = %{unit(@bot, :creature, nil, @pos) | faction: 166} |> Map.put(:owner_guid, @caster)
    {0, actions} = go(proxied(@blitz, target), bot, [target])

    assert_late(actions, @blitz, 120_819, 250, bot, target)
  end

  test "a press whose Go goes out at once tells the client the row's whole delay (Grapple: hit 500 ms, pull 266 ms)" do
    target = mob(ahead(15.0))
    {0, actions} = go(%{spell4_base_id: 18_363, target_id: target.guid}, warrior(), [target])

    assert_late(actions, 32_132, 60_305, 500, warrior(), target)
  end

  test "rows a few milliseconds apart land together (Calm's shield heal, 10 ms)" do
    {_, actions} = go(proxied(@calm, medic()), medic(), [])
    assert info(actions, 124_038, @caster).delay_time == 0
  end

  test "a creature's hit lands with its spell's first row, as before (Elemental Strike, 900 ms)" do
    boss = mob(@pos)
    {0, actions} = go(proxied(@elemental_strike, ally()), boss, [ally()])

    assert info(actions, 49_178, @other).delay_time == 0
    assert Enum.all?(impacts(actions, @other), fn {ms, _} -> ms < 900 end)
  end

  test "two Soldier tools still strike when they go off: the creature could have walked out since" do
    target = mob(ahead(15.0))
    at_the_point = Map.put(proxied(@cave_thumper, target), :ground_position, target.position)

    for {request, row} <- [{at_the_point, 125_567}, {proxied(@arachnapocalypse, target), 88_500}] do
      actions = every_step(request, warrior(), [target])

      assert %{delay_time: 0, damage: %{}} = info(actions, row, @creature)
      assert Enum.all?(impacts(actions, @creature), fn {ms, _} -> ms < 1_000 end)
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
end
