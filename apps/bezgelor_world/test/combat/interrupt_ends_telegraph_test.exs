defmodule BezgelorWorld.Combat.InterruptEndsTelegraphTest do
  use ExUnit.Case, async: true

  alias BezgelorWorld.Zone.CombatHooks

  defp stopped(pending) do
    me = self()
    CombatHooks.casts_stopped(pending, fn op, data -> send(me, {op, data}) end)
    {:messages, messages} = Process.info(self(), :messages)
    for {op, <<id::little-32, _::binary>>} <- messages, do: {op, id}
  end

  test "an interrupted cast with a warning area is ended, not only finished" do
    pending = %{7 => %{spell4: %{id: 1, cast_time: 2000}, telegraphs: [:area]}}

    assert stopped(pending) == [server_spell_interrupted1: 7, server_spell_finish: 7]
  end

  test "an interrupted cast with no area only finishes" do
    assert stopped(%{8 => %{spell4: %{id: 1, cast_time: 2000}, telegraphs: nil}}) == [server_spell_finish: 8]
  end

  # Wrathbone's Ground and Pound (Spell4 76742): a channel with no cast time and a 30 s bar. Its bar ran on and no
  # Moment of Opportunity came, as only a cast time counted.
  test "an interrupted channel with no cast time is a real cast: it finishes and earns a Moment of Opportunity" do
    {:ok, gp} = BezgelorData.Store.get(:spells, 76_742)
    assert (gp.cast_time || 0) == 0
    pending = %{9 => %{spell4: gp, telegraphs: nil}}

    assert stopped(pending) == [server_spell_finish: 9]
    assert %{spell4_id: 30_334} = CombatHooks.creature_interrupted(1, pending, fn _, _ -> :ok end)
  end

  # Between two ticks of Kondovich's whirlwind no cast is under way; his own Moment of Opportunity (88376)
  # force-removes the whirlwind (87230) and the slide (87232), so an interrupt then still earns it.
  test "an interrupt with no cast under way earns a Moment of Opportunity that takes off an aura it holds" do
    assert %{spell4_id: 88_376, target_id: 7} = CombatHooks.aura_interrupted(7, 88_376, [87_230])
    assert %{spell4_id: 88_376} = CombatHooks.aura_interrupted(7, 88_376, [87_232])
    assert CombatHooks.aura_interrupted(7, 88_376, [87_229]) == nil
    assert CombatHooks.aura_interrupted(7, nil, [87_230]) == nil
  end
end
