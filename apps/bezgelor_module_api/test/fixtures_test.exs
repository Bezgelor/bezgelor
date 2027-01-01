defmodule Bezgelor.Hooks.FixturesTest do
  use ExUnit.Case, async: true

  alias Bezgelor.Hooks.Fixtures

  test "every hook has fixtures, each the struct of its hook" do
    for hook <- Fixtures.hooks() do
      assert [_ | _] = payloads = Fixtures.payloads(hook)
      assert length(Enum.uniq_by(payloads, & &1.__struct__)) == 1
    end
  end

  test "a hook without fixtures has none" do
    assert Fixtures.payloads(:no_such_hook) == []
  end

  test "an xp fixture survives core's own sanitising untouched" do
    for award <- Fixtures.payloads(:xp_award),
        do: assert(Bezgelor.Hooks.XpAward.sanitize(award) == award)
  end
end
