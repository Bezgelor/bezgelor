defmodule BezgelorData.PageChecksTest do
  use ExUnit.Case, async: true

  alias BezgelorData.PageChecks

  test "the page comparison runs on main, batch branches and tags" do
    assert PageChecks.run?(%{"CHECKS_BRANCH" => "main"})
    assert PageChecks.run?(%{"CHECKS_BRANCH" => "batch/2026-12-21"})
    assert PageChecks.run?(%{"CHECKS_TAG" => "v1.2.8"})
    assert PageChecks.run?(%{"CHECKS_BRANCH" => "fix/anything", "CHECKS_TAG" => "v1.2.8"})
    assert PageChecks.skip_reason(%{"CHECKS_BRANCH" => "main"}) == false
  end

  test "it is skipped on a pull request branch and on a person's own machine, with a reason" do
    branches = ["fix/quest", "pull/2957", "mainline"]

    for env <- [%{} | Enum.map(branches, &%{"CHECKS_BRANCH" => &1})] do
      refute PageChecks.run?(env)
      assert PageChecks.skip_reason(env) =~ "BEZGELOR_CHECK_PAGES=1"
    end
  end

  test "BEZGELOR_CHECK_PAGES decides first" do
    assert PageChecks.run?(%{"BEZGELOR_CHECK_PAGES" => "1"})
    assert PageChecks.run?(%{"BEZGELOR_CHECK_PAGES" => "1", "CHECKS_BRANCH" => "fix/quest"})
    refute PageChecks.run?(%{"BEZGELOR_CHECK_PAGES" => "0", "CHECKS_BRANCH" => "main"})
  end
end
