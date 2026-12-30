defmodule BezgelorWorld.Spell.SpellFinishLeaveTest do
  @moduledoc """
  Which casts of a creature that is due to leave are finished at once (`BezgelorWorld.Zone.SpellFinish.leave/3`): the
  ones of which only other creatures still hold an aura (a Land Mine and the Rockshell Skitter it stunned, GitHub #3709).
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Spell.Caster
  alias BezgelorWorld.Zone.{Creatures, SpellFinish}

  @unit 10
  @creature 20
  @player 30
  @cast 7

  # The unit's cast 7 put a 5 s aura on `target`; its own effects are over once its timer has run.
  defp zone(target) do
    aura = %{cast_key: {@unit, @cast}, expires_at: System.monotonic_time(:millisecond) + 5_000}
    held = fn guid -> if guid == target, do: %{1 => aura}, else: %{} end

    %{
      player_info: %{@player => %{auras: held.(@player)}},
      zone_creatures: %Creatures{
        creatures: Map.new([@unit, @creature], &{&1, %{auras: held.(&1)}})
      }
    }
  end

  defp caster(target, entry \\ %{}) do
    entry =
      Map.merge(
        %{due: false, held: false, children: 0, parent: nil, aura_targets: [target]},
        entry
      )

    %{Caster.new() | finishing: %{@cast => entry}}
  end

  defp waiting(target, entry \\ %{}) do
    {caster, [{:schedule_finish, _, @cast}]} =
      SpellFinish.due(zone(target), caster(target, entry), @unit, @cast)

    caster
  end

  test "a cast that only another creature's aura keeps open is finished" do
    assert {left, [{:to_all, :server_spell_finish, _}]} =
             SpellFinish.leave(zone(@creature), waiting(@creature), @unit)

    assert Caster.finishing(left) == %{}
  end

  test "an aura on a player, or on the unit itself, still keeps it open" do
    for target <- [@player, @unit] do
      caster = waiting(target)
      assert SpellFinish.leave(zone(target), caster, @unit) == {caster, []}
    end
  end

  # A multiphase cast that is over for the server (`{:cast_over, id}`) waits with only its packet, which ends nothing else.
  test "a multiphase cast that is over follows the same rule" do
    over = %{outlived: true, over: true, impact_results: 0}

    assert {left, [{:late_finish, <<@cast::little-32>>}]} =
             SpellFinish.leave(zone(@creature), waiting(@creature, over), @unit)

    assert Caster.finishing(left) == %{}

    caster = waiting(@player, over)
    refute Caster.open_casts?(caster)
    assert SpellFinish.leave(zone(@player), caster, @unit) == {caster, []}
  end

  test "so do the cast's own effects, a cast it proxied and an impact still to be sent" do
    running = caster(@creature)
    assert SpellFinish.leave(zone(@creature), running, @unit) == {running, []}

    for open <- [%{children: 1}, %{impact_results: 1}, %{held: true}] do
      {left, []} = SpellFinish.leave(zone(@creature), waiting(@creature, open), @unit)
      assert is_map_key(Caster.finishing(left), @cast)
    end
  end
end
