defmodule BezgelorWorld.StartUpChallengeTablesTest do
  @moduledoc """
  The first player into a zone after a start. Their first zone report unlocks the zone's challenges inside the
  zone's `enter` call, which gives up after 10 s. Built there, the challenge tables read every Creature2 row
  several times, and the quest step forms every Spell4Effect row: on a busy machine that took longer than the
  rest of the call's time, and the player's login was broken off. The tables are built before the zones now
  (`BezgelorWorld.StartUp`).
  """
  # Not async: it empties and fills the challenge tables every process shares.
  use ExUnit.Case, async: false

  alias BezgelorWorld.{Challenge, StartUp}
  alias BezgelorWorld.Quest.StepForms

  setup do
    :ok = StartUp.await_tables(:infinity)
    for {key, _} <- :persistent_term.get(), table_of?(key, [Challenge, StepForms]), do: :persistent_term.erase(key)

    on_exit(fn ->
      Challenge.warm()
      StepForms.rules()
    end)
  end

  test "after the start-up tables, a first zone report reads no creature table" do
    for {_name, build} <- StartUp.tables(false), do: build.()

    assert {tables, unlocked} = first_reports()
    assert unlocked > 0, "the zones of this test unlock no challenge, so it shows nothing"
    refute :creatures_full in tables, "the zone read every creature row: #{inspect(tables)}"
    refute :spell4_effects in tables, "the zone read every spell effect row: #{inspect(tables)}"
  end

  test "without them it does (the check above sees such a read)" do
    assert {tables, unlocked} = first_reports()
    assert unlocked > 0
    assert :creatures_full in tables
    assert :spell4_effects in tables
  end

  # The client tables read whole by a player's first report of every zone with challenges, and how many
  # packets the unlocks made.
  defp first_reports do
    test = self()
    zones = Map.keys(Challenge.area_index())

    {pid, ref} =
      spawn_monitor(fn ->
        receive do: (:go -> :ok)
        {_state, out} = Challenge.zones_entered(%Challenge{}, zones, 0)
        StepForms.rules()
        send(test, {:unlocked, length(out)})
      end)

    :erlang.trace_pattern({BezgelorData.Store, :list, 1}, true, [:local])
    :erlang.trace(pid, true, [:call, {:tracer, self()}])
    send(pid, :go)

    assert_receive {:DOWN, ^ref, :process, ^pid, :normal}, 60_000
    :erlang.trace_pattern({BezgelorData.Store, :list, 1}, false, [:local])
    assert_received {:unlocked, unlocked}
    {read_tables(pid), unlocked}
  end

  defp read_tables(pid) do
    ref = :erlang.trace_delivered(pid)
    assert_receive {:trace_delivered, ^pid, ^ref}, 5_000
    drain(pid, [])
  end

  defp drain(pid, acc) do
    receive do
      {:trace, ^pid, :call, {BezgelorData.Store, :list, [table]}} -> drain(pid, [table | acc])
    after
      0 -> Enum.reverse(acc)
    end
  end

  defp table_of?(key, modules), do: is_tuple(key) and tuple_size(key) > 1 and elem(key, 0) in modules
end
