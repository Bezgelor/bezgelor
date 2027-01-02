defmodule BezgelorWorld.Spell.SpellCounterTest do
  @moduledoc """
  SpellCounter (Spell4Effects 2, 200 rows: "[Neutralizer] ... - Counterspell", "[Nuker] ...") did
  nothing, so a creature's counterspell let the player's cast go on. It now stops the target's cast,
  as an interrupting crowd control does (`{:interrupt_cast, guid}`, `Spell.AuraEffects`).
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{Caster, EffectCoverage}

  # [Neutralizer] Ravenok - Counterspell
  @counterspell 4836

  # A player of the Exiles (166) and a creature of a faction hostile to them (171).
  defp unit(guid, type, opts \\ []) do
    %{
      guid: guid,
      type: type,
      entity_type: if(type == :player, do: 20, else: 0),
      faction: Keyword.get(opts, :faction, if(type == :player, do: 166, else: 171)),
      level: 12,
      health: 1000,
      max_health: 1000,
      alive?: Keyword.get(opts, :alive?, true),
      position: {0.0, 0.0, 0.0},
      vitals: %{},
      auras: [],
      spells: %{}
    }
  end

  defp run(target, spell4_id \\ @counterspell, caster \\ unit(1, :creature)) do
    effect = spell4_id |> Store.get_spell4_effects() |> Enum.find(&(&1.effectType == 2))
    assert EffectCoverage.outcome(effect) == :handled
    t = %{flags: Map.get(effect, :targetFlags, 0), unit: target, effects: []}

    {_targets, actions, _proxies} =
      Caster.run_effect(
        effect,
        %{id: spell4_id, duration: 0},
        caster,
        {[t], [], []},
        %{effect_id: fn -> 1 end, random: fn low, _high -> low end},
        %{}
      )

    actions
  end

  test "a counterspell stops the cast of the unit it hits" do
    assert {:interrupt_cast, 2} in run(unit(2, :player))
  end

  test "a dead unit is not countered" do
    refute Enum.any?(run(unit(2, :player, alive?: false)), &match?({:interrupt_cast, _}, &1))
  end

  test "a unit of the caster's own side is not countered" do
    refute Enum.any?(run(unit(2, :creature)), &match?({:interrupt_cast, _}, &1))
  end

  # Dash Forward (25295) carries a SpellCounter aimed at the dasher (targetFlags 1), its only effect,
  # as Sprint (1316), the other dashes and 75132 "Cancel Cast" do: a dash stops the dasher's own cast
  # (owner's retest of 2026-12-08, case I6: a cast went on through a dash, which retail did not allow).
  test "a dash stops the dasher's own cast" do
    player = unit(2, :player)
    assert {:interrupt_cast, 2, :own_cast} in run(player, 25_295, player)
  end

  test "a dead dasher's cast is not countered" do
    player = unit(2, :player, alive?: false)
    refute Enum.any?(run(player, 25_295, player), &(elem(&1, 0) == :interrupt_cast))
  end

  # The dasher's own counter (`Caster.counter_own/4`) stops the player's presses and every cast
  # under way, and spares an instant cast the server set off: the buff a dash proc started when the
  # dash began (Speed Burst's Swiftness 60984), which the dash's counter, run at its execution,
  # stopped before it landed.
  test "a dash's own counter spares the instant cast its dash proc started" do
    {:ok, swiftness} = Store.get(:spells, 60_984)

    pending = %{
      1 => %{spell4: swiftness, user_initiated: false},
      2 => %{spell4: swiftness, user_initiated: true},
      3 => %{spell4: %{id: 1, cast_time: 2_000}, user_initiated: false}
    }

    {caster, actions} = Caster.counter_own(%Caster{pending: pending}, 0x101, %{guid: 2}, 0)

    assert Map.keys(caster.pending) == [1]

    stopped = for {:to_caster, :server_spell_interrupted1, <<id::little-32, _::binary>>} <- actions, do: id
    assert Enum.sort(stopped) == [2, 3]
  end

  # The Orbital Strike on its way (44881) and the Field Zapper's device (39141), which a Soldier's tools set off.
  test "neither a dash nor a stun stops what a Soldier's tool has set off, which is no cast of theirs" do
    pending =
      for id <- [44_881, 39_141], into: %{} do
        {:ok, spell4} = Store.get(:spells, id)
        {id, %{spell4: spell4, user_initiated: false}}
      end

    caster = %Caster{pending: pending}
    refute Caster.under_way?(caster)
    assert {%{pending: ^pending}, _} = Caster.counter_own(caster, 0x101, unit(2, :player), 0)
    assert {%{pending: ^pending}, _} = Caster.interrupt_controlled(caster, 0x101, unit(2, :player), 0)
  end
end
