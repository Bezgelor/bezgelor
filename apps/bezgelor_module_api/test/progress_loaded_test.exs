defmodule Bezgelor.Hooks.ProgressLoadedTest do
  use ExUnit.Case, async: true

  alias Bezgelor.Hooks.ProgressLoaded

  defp payload(grants, completed \\ [1]),
    do: %ProgressLoaded{character_id: 1, account_id: 2, completed_ids: completed, grants: grants}

  test "sanitize keeps well-formed grants of achievements the character does not have" do
    grants = [%{achievement_id: 5, completed_at: ~U[2026-01-01 00:00:00Z], title?: true}]
    assert ProgressLoaded.sanitize(payload(grants)).grants == grants
  end

  test "sanitize drops grants of completed achievements, malformed grants and repeats" do
    at = ~U[2026-01-01 00:00:00Z]

    grants = [
      %{achievement_id: 1, completed_at: at, title?: false},
      %{achievement_id: 5, completed_at: at, title?: false},
      %{achievement_id: 5, completed_at: at, title?: true},
      %{achievement_id: "6", completed_at: at, title?: false},
      %{achievement_id: 7, completed_at: nil, title?: false},
      :junk
    ]

    assert [%{achievement_id: 5, title?: false}] = ProgressLoaded.sanitize(payload(grants)).grants
  end
end
