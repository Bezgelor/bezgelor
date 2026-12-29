defmodule BezgelorData.PageChecks do
  @moduledoc """
  Whether the tests that compare a generated page with what its generator writes now run in this environment.

  The generated pages (`docs/community/wildstar-delta.md`, `docs/community/semantic-registry.md`) are regenerated once
  for each batch of merged pull requests, so a pull request does not carry them and a stale page is no fault of its
  own. The comparison runs on `main`, on a `batch/*` branch and on a tag (`.github/workflows/checks.yml` sets
  `CHECKS_BRANCH` and `CHECKS_TAG`), and anywhere `BEZGELOR_CHECK_PAGES=1` is set (the daily batch run on a build
  machine, or a person who wants to see it). On other branches and on a person's own machine the test is skipped, and says so in the
  test summary. `BEZGELOR_CHECK_PAGES=0` skips it everywhere. The checks of entries and special cases never use this.
  """

  @doc "`false` when the page comparison runs, else the reason it is skipped (an ExUnit `skip` tag)."
  def skip_reason(env \\ System.get_env()) do
    if run?(env) do
      false
    else
      "generated pages are compared on main, batch/* and tags (set BEZGELOR_CHECK_PAGES=1 to run it here); " <>
        "the page is regenerated once for each batch of merged pull requests"
    end
  end

  def run?(env) do
    cond do
      env["BEZGELOR_CHECK_PAGES"] == "1" -> true
      env["BEZGELOR_CHECK_PAGES"] == "0" -> false
      present?(env["CHECKS_TAG"]) -> true
      true -> branch(env["CHECKS_BRANCH"] || "")
    end
  end

  defp branch("main"), do: true
  defp branch("batch/" <> _), do: true
  defp branch(_), do: false

  defp present?(value), do: is_binary(value) and value != ""
end
