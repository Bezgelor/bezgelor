defmodule BezgelorWorld.Spell.ScriptFinishTest do
  @moduledoc """
  `finish_ms` (a script's cast option): the cast's ServerSpellFinish comes that long after its last execution, whatever
  its rows still wait for. Rage Logic's pressure valve: the burst 36182 puts an aura without an end on the valve (Fluff
  74709), which only the shut-off spell 36181 takes away, cast at the moment the burst ends. When the Finish was due a
  moment before the shut-off it waited 30 s for that aura, and the flames burned on.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Spell.Caster

  @burst 36_182
  @shut_off 36_181

  defp valve do
    %{
      guid: 0x4000_0001,
      type: :creature,
      entity_type: 0,
      position: {0.0, 0.0, 0.0},
      rotation: {0.0, 0.0, 0.0},
      hit_radius: 1.0,
      faction: 233,
      level: 28,
      health: 5_000,
      max_health: 5_000,
      shield: 0,
      max_shield: 0,
      properties: %{35 => 100.0},
      alive?: true,
      vitals: %{}
    }
  end

  defp world do
    %{
      units_near: fn _position, _radius -> [] end,
      unit: fn _guid -> nil end,
      random: fn _a, b -> b end,
      effect_id: fn -> System.unique_integer([:positive]) end
    }
  end

  # Cast the burst, run it, and let its Finish timer fire while the valve still holds its aura.
  defp finish(opts) do
    request = Map.merge(%{spell4_id: @burst, target_id: valve().guid, skip_proxies: [@shut_off]}, opts)
    {caster, actions} = Caster.cast(Caster.new(), request, valve(), 0)
    [{delay, id}] = for {:schedule, delay, id} <- actions, do: {delay, id}
    {caster, actions} = Caster.execute(caster, id, valve(), delay, world())
    assert Enum.any?(actions, &match?({:apply_aura, 0x4000_0001, _}, &1)), "the burst puts no aura on its valve"
    [hold] = for {:schedule_finish, hold, ^id} <- actions, do: hold
    {_, actions} = Caster.finish_due(caster, id, fn _ -> :indefinite end, delay + hold)
    {hold, actions}
  end

  test "a cast with finish_ms ends then, though its aura without an end is still there" do
    assert {7_000, [{:to_all, :server_spell_finish, _}]} = finish(%{finish_ms: 7_000})
  end

  test "without the option the cast waits for its aura" do
    assert {_, [{:schedule_finish, _, _}]} = finish(%{})
  end
end
