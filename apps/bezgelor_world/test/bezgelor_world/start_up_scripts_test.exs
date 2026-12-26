defmodule BezgelorWorld.StartUpScriptsTest do
  # The test helper has loaded the scripts already. Observe the order of the calls
  # instead of unloading modules other processes might be using.
  use ExUnit.Case, async: false

  alias BezgelorWorld.Quest.ObjectiveRules
  alias BezgelorWorld.StartUp

  test "the pass-through step loads the world scripts together before matching objectives" do
    :ok = StartUp.await_tables(:infinity)
    build = Keyword.fetch!(StartUp.tables(false), :pass_through_units)
    scripts = Enum.filter(Application.spec(:bezgelor_world, :modules), &script?/1)
    assert scripts != []

    patterns = [{Code, :ensure_all_loaded, 1}, {ObjectiveRules, :pass_through_units, 0}]

    try do
      for {mod, _, _} = pattern <- patterns do
        Code.ensure_loaded!(mod)
        1 = :erlang.trace_pattern(pattern, true, [:local])
      end

      {pid, ref} = spawn_monitor(fn -> receive do: (:go -> build.()) end)
      1 = :erlang.trace(pid, true, [:call])
      send(pid, :go)

      assert_receive {:trace, ^pid, :call, first}, 5_000
      assert {Code, :ensure_all_loaded, [loaded]} = first
      assert Enum.sort(loaded) == Enum.sort(scripts)
      assert_receive {:trace, ^pid, :call, {ObjectiveRules, :pass_through_units, []}}, 5_000
      assert_receive {:DOWN, ^ref, :process, ^pid, :normal}, 5_000
    after
      for pattern <- patterns, do: :erlang.trace_pattern(pattern, false, [:local])
    end
  end

  defp script?(module),
    do: String.starts_with?(Atom.to_string(module), "Elixir.BezgelorWorld.Scripts.")
end
