defmodule Bezgelor.HooksTest do
  use ExUnit.Case, async: false

  @moduletag :capture_log

  alias Bezgelor.Hooks
  alias Bezgelor.Hooks.XpAward

  defmodule Doubler do
    def filter(:xp_award, %XpAward{} = a, _ctx),
      do: %{a | amount: a.amount * 2, modifiers: [{:doubler, 2} | a.modifiers]}
  end

  defmodule PlusTen do
    def filter(:xp_award, %XpAward{} = a, _ctx), do: %{a | amount: a.amount + 10}
  end

  defmodule Raiser do
    def filter(:xp_award, _a, _ctx), do: raise("boom")
  end

  defmodule Thrower do
    def filter(:xp_award, _a, _ctx), do: throw(:nope)
  end

  defmodule WrongStruct do
    def filter(:xp_award, _a, _ctx), do: %{amount: 5}
  end

  defmodule Negative do
    def filter(:xp_award, %XpAward{} = a, _ctx), do: %{a | amount: -50}
  end

  defmodule Fractional do
    def filter(:xp_award, %XpAward{} = a, _ctx), do: %{a | amount: a.amount * 1.5}
  end

  defmodule SeesSettings do
    def filter(:xp_award, %XpAward{} = a, %{settings: %{bonus: bonus}}),
      do: %{a | amount: a.amount + bonus}
  end

  setup do
    on_exit(fn -> Hooks.put_table(%{}) end)
    award = XpAward.new(100, 2)
    {:ok, award: award}
  end

  defp table(entries), do: Hooks.put_table(%{xp_award: entries})

  test "no table: any? is false and filter returns the payload as it is", %{award: award} do
    Hooks.put_table(%{})
    refute Hooks.any?(:xp_award)
    assert Hooks.filter(:xp_award, award) == award
  end

  test "filters run in priority order, each seeing the previous result", %{award: award} do
    table([{Doubler, :doubler, 10}, {PlusTen, :plus_ten, 20}])
    assert Hooks.any?(:xp_award)

    assert %XpAward{amount: 210, base: 100, modifiers: [doubler: 2]} =
             Hooks.filter(:xp_award, award)

    table([{PlusTen, :plus_ten, 10}, {Doubler, :doubler, 20}])
    assert Hooks.filter(:xp_award, award).amount == 220
  end

  test "a raise, a throw and a wrong result leave the value from before that module", %{
    award: award
  } do
    table([
      {Doubler, :doubler, 10},
      {Raiser, :raiser, 20},
      {Thrower, :thrower, 30},
      {WrongStruct, :wrong, 40}
    ])

    assert Hooks.filter(:xp_award, award).amount == 200
  end

  test "core clamps the result to the payload's bounds", %{award: award} do
    table([{Negative, :negative, 10}])
    assert Hooks.filter(:xp_award, award).amount == 0

    table([{Fractional, :fractional, 10}])
    assert Hooks.filter(:xp_award, award).amount == 150
  end

  test "a filter gets its module's settings in ctx", %{award: award} do
    Hooks.put_settings(:sees, %{bonus: 7})
    table([{SeesSettings, :sees, 10}])
    assert Hooks.filter(:xp_award, award, %{realm_id: 1}).amount == 107
  end

  test "every call is timed", %{award: award} do
    table([{Doubler, :doubler, 10}, {Raiser, :raiser, 20}])
    ref = make_ref()
    me = self()

    :telemetry.attach(
      "hooks-test-#{inspect(ref)}",
      [:bezgelor, :module, :filter],
      fn _, m, meta, _ -> send(me, {ref, m.duration, meta}) end,
      nil
    )

    Hooks.filter(:xp_award, award)
    assert_receive {^ref, d, %{module: :doubler, hook: :xp_award, ok?: true}} when is_integer(d)
    assert_receive {^ref, _, %{module: :raiser, ok?: false}}
    :telemetry.detach("hooks-test-#{inspect(ref)}")
  end
end
