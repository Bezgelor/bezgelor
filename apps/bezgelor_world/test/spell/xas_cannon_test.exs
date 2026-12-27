defmodule BezgelorWorld.Spell.XasCannonTest do
  @moduledoc """
  The XAS Retrofitted Cannon (Creature2 37346, Rockridge Hollow; GitHub #935): its activate spell
  40526 "q7618 BASE - entering cannon" is cast by the player on the cannon. Its CCState row 90878
  (targetFlags 1, state 12 Disable, 7.5 s) holds the player in the cannon for the countdown. The
  server dropped it: a CCState row landed only on a hostile target or on a creature's own self, so
  the player's ServerSpellGo listed the disguise, the action bar, the property modifier and the two
  launch moves, but not the Disable, and the client never held the player in the cannon.

  A CCState row aimed at its caster alone (475 rows of the client table) lands on a player caster
  as well.
  """
  use ExUnit.Case, async: false

  alias BezgelorWorld.Spell.{AuraEffects, Auras, Caster}
  alias BezgelorWorld.Test.SpellPacketDecode, as: Decode

  @spell 40_526
  @cc_row 90_878
  @cannon_pos {3706.188, -927.624, -3326.493}

  defp player do
    %{
      guid: 0x2000_0001,
      type: :player,
      entity_type: 20,
      position: {3706.0, -927.6, -3329.0},
      rotation: {-1.5708, 0.0, 0.0},
      hit_radius: 1.0,
      faction: 167,
      level: 16,
      health: 1_000,
      max_health: 1_000,
      shield: 0,
      max_shield: 0,
      properties: %{},
      alive?: true,
      class: 4,
      vitals: %{},
      abilities: [],
      action_set: [],
      auras: [],
      aura_casters: []
    }
  end

  defp cannon do
    %{
      guid: 0x4000_0001,
      type: :creature,
      creature_id: 37_346,
      entity_type: 10,
      position: @cannon_pos,
      rotation: {2.5656, 0.0, 0.0},
      hit_radius: 1.0,
      faction: 219,
      level: 1,
      health: 100,
      max_health: 100,
      alive?: true
    }
  end

  # The player presses the cannon's activate spell; returns the Spell4Effects ids its ServerSpellGo
  # lists for the player.
  defp listed_for_player do
    {player, cannon} = {player(), cannon()}

    world = %{
      units_near: fn _p, _r -> [player, cannon] end,
      unit: fn g -> Enum.find([player, cannon], &(&1.guid == g)) end,
      random: fn lo, hi -> div(lo + hi, 2) end
    }

    request = %{spell4_id: @spell, client_cast_id: 7, target_id: cannon.guid}
    {state, actions} = Caster.cast(Caster.new(), request, player, 1_000)
    cast_id = hd(for {:schedule, _, id} <- actions, do: id)
    {_state, executed} = Caster.execute(state, cast_id, player, 4_000, world)

    [go] = for {_to, :server_spell_go, bin} <- executed, do: Decode.go(bin)
    [own] = Enum.filter(go.targets, &(&1.unit_id == player.guid))
    Enum.map(own.effects, & &1.spell4_effect_id)
  end

  test "the cannon's Disable row is in the player's ServerSpellGo, with the launch moves" do
    listed = listed_for_player()
    assert @cc_row in listed
    # the disguise, the action bar set, the property modifier and both ForcedMove rows
    assert [90_879, 90_885, 90_886, 108_600, 108_601] -- listed == []
  end

  test "the row is Disable (state 12) for 7.5 s, aimed at the caster alone" do
    row = Enum.find(BezgelorData.Store.get_spell4_effects(@spell), &(&1.id == @cc_row))
    assert %{effectType: 4, targetFlags: 1, dataBits00: 12, durationTime: 7_500} = row
  end

  # Runs every caster-only CCState row of `spell4_id` on a player caster; returns {listed ids, auras}.
  defp self_rows(spell4_id) do
    player = player()
    t = %{flags: 1, unit: player, effects: []}

    rows =
      for %{effectType: 4, targetFlags: 1} = row <-
            BezgelorData.Store.get_spell4_effects(spell4_id),
          do: row

    assert rows != []

    Enum.reduce(rows, {[], []}, fn row, {ids, auras} ->
      {[t2], actions, _} =
        AuraEffects.apply(row, row.id, t, 0, %{id: spell4_id}, player, {[t], [], []})

      {ids ++ Enum.map(t2.effects, & &1.entry.id),
       auras ++ for({:apply_aura, _, a} <- actions, do: a)}
    end)
  end

  test "a class ability's own row is not listed: Savage Strike 57248 (Grounded 1.2 s)" do
    assert {[], []} = self_rows(57_248)
  end

  test "an action bar set's own row is not listed: Gourd 76228 (Disable 60 s)" do
    assert {[], []} = self_rows(76_228)
  end

  test "an until-removed row of a unit's activate spell is not listed: Indecision 32826 (Disorient, no duration)" do
    assert BezgelorWorld.Spell.AuraEffects.activate_spell?(32_826)
    assert {[], []} = self_rows(32_826)
  end

  test "the cannon's Disable on the player is an aura of 7.5 s" do
    assert {_, [aura]} = self_rows(@spell)
    assert aura.cc_state == 12
    assert aura.duration == 7_500

    {auras, _} = Auras.add(Auras.new(), aura, 0)
    {auras, []} = Auras.expire(auras, 7_499)
    assert map_size(auras) == 1
    {auras, [{:removed, _, :expired}]} = Auras.expire(auras, 7_500)
    assert auras == %{}
  end

  test "a unit's activate spells include the cannon's, not Savage Strike or the gourd" do
    assert AuraEffects.activate_spell?(@spell)
    refute AuraEffects.activate_spell?(57_248)
    refute AuraEffects.activate_spell?(76_228)
  end

  # The activate spell run to its Go; returns the actions the cast hands the zone.
  defp executed_actions do
    {player, cannon} = {player(), cannon()}

    world = %{
      units_near: fn _p, _r -> [player, cannon] end,
      unit: fn g -> Enum.find([player, cannon], &(&1.guid == g)) end,
      random: fn lo, hi -> div(lo + hi, 2) end
    }

    request = %{spell4_id: @spell, client_cast_id: 7, target_id: cannon.guid}
    {state, actions} = Caster.cast(Caster.new(), request, player, 1_000)
    cast_id = hd(for {:schedule, _, id} <- actions, do: id)
    {_state, executed} = Caster.execute(state, cast_id, player, 4_000, world)
    executed
  end

  # The player's own client flies the hop (108601, 6.5 s) and the launch (108600: kind 3 along its facing, 7 s, 200 to 250 m
  # in 4 s up a 70 m arc), held by the Disable or not: WildStar64 1.7.8 0x1405d6c10 looks at no crowd control. It makes a
  # move as the Go comes when the entry's DelayTime is 0, and keeps one with a delay until ServerSpellEffectExecute names
  # it (0x1405d6880, 0x1403ee277; both seen in the client, GitHub #3778).
  test "the hop and the launch are listed with their delay, and set off at it by ServerSpellEffectExecute" do
    executed = executed_actions()
    [go] = for {_to, :server_spell_go, bin} <- executed, do: Decode.go(bin)
    [own] = Enum.filter(go.targets, &(&1.unit_id == player().guid))

    listed =
      for %{spell4_effect_id: row} = e <- own.effects,
          row in [108_600, 108_601],
          into: %{},
          do: {e.effect_unique_id, {row, e.delay_time}}

    assert listed |> Map.values() |> Enum.sort() == [{108_600, 7_000}, {108_601, 6_500}]

    set_off =
      for {:impact, ms, _target, landed, _blocked} <- executed,
          {:to_caster, :server_spell_effect_execute,
           <<cast::little-32, unit::little-32, id::little-32>>} <- landed do
        assert {cast, unit} == {go.server_unique_id, player().guid}
        {listed[id], ms}
      end

    assert Enum.sort(set_off) == [{{108_600, 7_000}, 7_000}, {{108_601, 6_500}, 6_500}]
  end

  test "the server neither moves the player nor takes the control for the launch or the rockets" do
    landed =
      for {:impact, _ms, _target, landed, _blocked} <- executed_actions(),
          action <- landed,
          do: action

    for action <- executed_actions() ++ landed ++ on_self(40_471),
        do: refute(match?({:forced_move, 0x2000_0001, _}, action))

    # (the client makes the rockets' move from its row in the Go: at once)
    assert [%{delay_time: 0}] =
             for(e <- listed_on_self(40_471), e.spell4_effect_id == 89_826, do: e)
  end

  test "Powder Burns (40706) is damage over time on the player who was fired, another spell's burn on its caster is not" do
    assert [%{spell4_id: 40_706, duration: 10_000}] =
             for({:apply_aura, _, a} <- on_self(40_706), do: Map.take(a, [:spell4_id, :duration]))

    # 44293 "Q5396 - CSI Fail" has a row of the same kind; it is cast (a Go), and burns nobody.
    actions = on_self(44_293)
    assert Enum.any?(actions, &match?({_to, :server_spell_go, _}, &1))
    refute Enum.any?(actions, &match?({:apply_aura, _, %{type: 8}}, &1))
  end

  # What the Go of such a cast lists for the player.
  defp listed_on_self(spell4_id) do
    [go | _] = for {_to, :server_spell_go, bin} <- on_self(spell4_id), do: Decode.go(bin)
    Enum.flat_map(go.targets, & &1.effects)
  end

  # An instant spell the player casts on themselves: its actions.
  defp on_self(spell4_id) do
    player = player()

    world = %{
      units_near: fn _p, _r -> [player] end,
      unit: fn _ -> player end,
      random: fn lo, hi -> div(lo + hi, 2) end
    }

    request = %{spell4_id: spell4_id, client_cast_id: 8, target_id: player.guid}
    {state, actions} = Caster.cast(Caster.new(), request, player, 1_000)

    case for({:schedule, _, id} <- actions, do: id) do
      [id | _] -> actions ++ elem(Caster.execute(state, id, player, 1_000, world), 1)
      [] -> actions
    end
  end

  test "the rockets ask one thing of who fires them: not dead (Spell4Conditions 3), so they work in the air" do
    {:ok, rockets} = BezgelorData.Store.get(:spells, 40_471)
    assert %{caster_conditions_id: 3, cast_time: time} = rockets
    assert time in [0, nil]

    assert {:ok, %{conditionMask: 1, conditionValue: 0}} =
             BezgelorData.Store.get_spell4_conditions(3)
  end
end
