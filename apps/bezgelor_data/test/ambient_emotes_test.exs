defmodule BezgelorData.AmbientEmotesTest do
  @moduledoc "The recorded emotes of the creatures, and the gestures we chose for people without a recording."
  use ExUnit.Case, async: false
  @moduletag :no_client_data

  import ExUnit.CaptureLog

  alias BezgelorData.AmbientEmotes

  # Emotes: talk, laugh, no, shrug, yes, point, wave. All made standing.
  # 381: raises a cup, for who has recorded fellows of its own series.
  @gestures [75, 113, 116, 117, 118, 122, 124, 381]

  defp ours, do: Enum.filter(AmbientEmotes.all(), &match?({_, %{within: _}}, &1))

  defp file(name),
    do:
      :bezgelor_data
      |> :code.priv_dir()
      |> Path.join("data/" <> name)
      |> File.read!()
      |> Jason.decode!()

  test "a recorded entry is as it was recorded and carries no range" do
    assert %{gap_ms: 60_503, emotes: [{35, 1630}]} = entry = AmbientEmotes.get(9570)
    refute Map.has_key?(entry, :within)
    assert AmbientEmotes.get(1) == nil
    assert AmbientEmotes.get(nil) == nil
  end

  test "nobody with a recording is given a gesture of ours" do
    recorded = file("creature_ambient_emotes.json")["creature_ambient_emotes"]
    chosen = for {_pool, ids} <- file("creature_gestures.json")["creatures"], id <- ids, do: id

    assert Enum.filter(chosen, &Map.has_key?(recorded, Integer.to_string(&1))) == []
    assert chosen == Enum.uniq(chosen)
    assert length(ours()) == length(chosen), "a row was left out"
    assert length(chosen) > 500
  end

  test "ours are standing gestures with a gap of 8 to 30 s, armed people's 45 s, for players within 80 m" do
    for {id, %{gap_ms: gap, emotes: emotes, within: within}} <- ours() do
      assert within == 80
      assert gap in 8_000..30_000 or gap == 45_000, "creature #{id}: #{gap}"
      assert Enum.reject(emotes, fn {emote, _} -> emote in @gestures end) == [], "creature #{id}"
    end
  end

  # The app's own log formatter lives in bezgelor_core, which this app's test run does not have.
  defp log_of(fun), do: capture_log([format: "[$level] $message\n"], fun)

  test "a row that isn't right is left out with a line in the log, and the others stay" do
    good = %{"gap_ms" => 9_000, "emotes" => [[75, 3]]}

    recorded = %{
      "1" => good,
      "2" => %{good | "emotes" => nil},
      "3" => %{good | "gap_ms" => "9"},
      "4" => nil
    }

    pools = %{"a" => good, "b" => %{good | "emotes" => nil}, "c" => good, "d" => good}
    creatures = %{"a" => [1, 5, "6"], "b" => [7], "c" => nil, "d" => %{"8" => 8}, "e" => [9]}
    ours = %{"range_m" => 80, "pools" => pools, "creatures" => creatures}

    log =
      log_of(fn ->
        assert AmbientEmotes.from({:ok, %{"creature_ambient_emotes" => recorded}}, {:ok, ours}) ==
                 %{
                   1 => %{gap_ms: 9_000, emotes: [{75, 3}]},
                   5 => %{gap_ms: 9_000, emotes: [{75, 3}], within: 80}
                 }
      end)

    for named <- [~s("2"), ~s("3"), ~s("4"), ~s("6"), ~s("b"), ~s("d"), ~s("e")],
        do: assert(log =~ named)
  end

  test "a file that isn't right leaves the other one's entries" do
    good = %{"gap_ms" => 9_000, "emotes" => [[75, 3]]}
    recorded = {:ok, %{"creature_ambient_emotes" => %{"1" => good}}}
    ours = %{"range_m" => 80, "pools" => %{"a" => good}, "creatures" => %{"a" => [5]}}

    log =
      log_of(fn ->
        for bad <- [
              {:error, :enoent},
              {:ok, []},
              {:ok, %{ours | "pools" => []}},
              {:ok, %{ours | "creatures" => 7}},
              {:ok, %{ours | "range_m" => nil}}
            ],
            do: assert(Map.keys(AmbientEmotes.from(recorded, bad)) == [1])
      end)

    assert log =~ "creature_gestures.json can't be read"

    for bad <- [{:error, :enoent}, {:ok, %{"creature_ambient_emotes" => []}}],
        do: assert(Map.keys(AmbientEmotes.from(bad, {:ok, ours})) == [5])
  end
end
