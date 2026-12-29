defmodule BezgelorData.AddedCreationsTest do
  @moduledoc """
  The nine templates this server accepts beyond the client's CharacterCreation table (`BezgelorData.AddedCreations`):
  found by id, in no list, and the same whether the table comes from the JSON, from an old cache of it or from a
  client with the add-on, whose table has them.
  """
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog

  require Logger

  alias BezgelorData.Store

  # id => {the row it copies, race}: the list the add-on is made from (DRED, expanded-race-class-choices.json)
  @added %{
    700 => {480, 13},
    701 => {352, 13},
    702 => {553, 13},
    703 => {479, 5},
    704 => {482, 5},
    705 => {351, 5},
    706 => {354, 5},
    707 => {552, 5},
    708 => {555, 5}
  }

  setup do
    client_rows = Store.get_all_character_creations()
    dir = Path.join(System.tmp_dir!(), "bezgelor_added_creations_#{System.unique_integer([:positive])}")
    File.mkdir_p!(Path.join(dir, ".cache"))
    previous = Application.fetch_env(:bezgelor_data, :extracted_dir)
    compiled = System.get_env("BEZGELOR_COMPILED_DIR")

    on_exit(fn ->
      case previous do
        {:ok, value} -> Application.put_env(:bezgelor_data, :extracted_dir, value)
        :error -> Application.delete_env(:bezgelor_data, :extracted_dir)
      end

      if compiled, do: System.put_env("BEZGELOR_COMPILED_DIR", compiled), else: System.delete_env("BEZGELOR_COMPILED_DIR")
      Store.reload_character_creations()
      File.rm_rf!(dir)
    end)

    {:ok, client_rows: client_rows, json: Path.join(dir, "CharacterCreation.json"), etf: Path.join([dir, ".cache", "CharacterCreation.etf"]), dir: dir}
  end

  # Load the table from `dir` and give back what was logged from :info up. The app's own log formatter lives in
  # bezgelor_core, which this app's test run does not have. The line of its own shows that :info lines arrive, so
  # that a log without a line of the loader's means there was none.
  defp load_from(dir) do
    Application.put_env(:bezgelor_data, :extracted_dir, dir)
    System.put_env("BEZGELOR_COMPILED_DIR", Path.join(dir, ".cache"))
    level = Logger.level()
    Logger.configure(level: :info)

    log =
      capture_log([level: :info, format: "[$level] $message\n"], fn ->
        Logger.info("captured")
        assert :ok = Store.reload_character_creations()
      end)

    Logger.configure(level: level)
    assert log =~ "[info] captured"
    log
  end

  # The rows as the extracted file has them.
  defp raw(rows), do: %{charactercreation: Enum.map(rows, &(&1 |> Map.put(:ID, &1.id) |> Map.delete(:id)))}

  # What an extraction from a client with the add-on gives: the nine rows as well.
  defp with_added(rows) do
    by_id = Map.new(rows, &{&1.id, &1})
    rows ++ for {id, {template, race}} <- @added, do: %{by_id[template] | id: id, raceId: race}
  end

  defp assert_accepted_and_unlisted(client_rows) do
    assert length(client_rows) == 350
    assert Enum.sort(Store.get_all_character_creations()) == Enum.sort(client_rows)
    assert Enum.sort(Store.list(:character_creations)) == Enum.sort(client_rows)

    for {id, {template, race}} <- @added do
      {:ok, from} = Store.get_character_creation(template)
      assert Store.get_character_creation(id) == {:ok, %{from | id: id, raceId: race}}
    end

    assert Store.get_character_creation(699) == :error
    assert Store.get_character_creation(709) == :error
  end

  defp log_lines(log), do: length(String.split(log, "[AddedCreations]")) - 1

  test "the nine are found by id and in no list: Chua Stalker and Draken Engineer, Dominion, every start", ctx do
    assert_accepted_and_unlisted(ctx.client_rows)
    rows = for id <- 700..708, {:ok, r} = Store.get_character_creation(id), do: r
    assert Enum.all?(rows, &(&1.factionId == 166 and &1.enabled == true and &1.entitlementIdRequired == 0))

    # race, class, sex, start (4 Novice, 3 Veteran, 5 Level 50)
    assert Enum.map(rows, &{&1.raceId, &1.classId, &1.sex, &1.characterCreationStartEnum}) == [
             {13, 5, 0, 4},
             {13, 5, 0, 3},
             {13, 5, 0, 5},
             {5, 2, 0, 4},
             {5, 2, 1, 4},
             {5, 2, 0, 3},
             {5, 2, 1, 3},
             {5, 2, 0, 5},
             {5, 2, 1, 5}
           ]
  end

  test "an old cached table works too, and is not written to", ctx do
    # not readable as JSON and older than the cache: what is loaded can only come from the cache
    File.write!(ctx.json, "the cache is read instead")
    File.touch!(ctx.json, System.os_time(:second) - 3600)
    cached = :erlang.term_to_binary(raw(ctx.client_rows), [:deterministic, :compressed])
    File.write!(ctx.etf, cached)

    assert load_from(ctx.dir) |> log_lines() == 0
    assert_accepted_and_unlisted(ctx.client_rows)
    assert File.read!(ctx.etf) == cached
  end

  test "a table from a client with the add-on: one of each, not listed, no word, from the JSON and from its cache", ctx do
    File.write!(ctx.json, Jason.encode!(raw(with_added(ctx.client_rows))))

    for _ <- 1..2 do
      assert load_from(ctx.dir) |> log_lines() == 0
      assert_accepted_and_unlisted(ctx.client_rows)
      assert File.exists?(ctx.etf)
    end
  end

  test "rows 700 and 705 of another making in the table: ours are used, with one log line", ctx do
    rows =
      for row <- with_added(ctx.client_rows),
          do: if(row.id in [700, 705], do: %{row | xp: 26_360_090, classId: 1}, else: row)

    File.write!(ctx.json, Jason.encode!(raw(rows)))
    log = load_from(ctx.dir)
    assert log_lines(log) == 1 and log =~ "700, 705"
    assert_accepted_and_unlisted(ctx.client_rows)
  end

  test "a missing row to copy: that template is refused, with one warning, and the rest load", ctx do
    rows = Enum.reject(ctx.client_rows, &(&1.id in [480, 555]))
    File.write!(ctx.json, Jason.encode!(raw(rows)))
    log = load_from(ctx.dir)
    assert log_lines(log) == 1
    assert log =~ "[warning]" and log =~ "700 (copy of 480)" and log =~ "708 (copy of 555)"
    assert Store.get_character_creation(700) == :error
    assert Store.get_character_creation(708) == :error
    for id <- 701..707, do: assert({:ok, %{id: ^id}} = Store.get_character_creation(id))
    assert length(Store.get_all_character_creations()) == 348
  end
end
