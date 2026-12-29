defmodule BezgelorData.SemanticsTest do
  @moduledoc """
  The semantic registry (docs/design/semantic-registry.md,
  `priv/semantics/*.json`): every entry is well formed, every special case in
  the quest-objective, prerequisite, spell-effect and public-event code (and the content scripts' references to event objectives) is registered with an issue, and
  `docs/community/semantic-registry.md` is current (that last one only on main, batch branches and tags: see
  `BezgelorData.PageChecks`). The checks live in
  `tools/semantics/report.py --check` (one implementation for the report and
  the test); this runs it.
  """
  use ExUnit.Case, async: true

  @root Path.expand("../../..", __DIR__)
  @report Path.join(@root, "tools/semantics/report.py")
  @semantics Path.expand("../priv/semantics", __DIR__)

  defp python, do: System.find_executable("python3")

  defp run(args), do: System.cmd(python(), ["-I", @report | args], stderr_to_stdout: true, cd: @root)

  test "the registry files cover every type the data uses" do
    for {file, data, key, columns} <- [
          {"quest_objectives.json", "quest_objectives.json", "questobjective", ["type"]},
          {"prerequisites.json", "prerequisites.json", "prerequisite",
           ["prerequisiteTypeId0", "prerequisiteTypeId1", "prerequisiteTypeId2"]},
          {"spell_effects.json", "Spell4Effects.json", "spell4effects", ["effectType"]},
          {"public_event_objectives.json", "public_event_objectives.json", "publiceventobjective", ["publicEventObjectiveTypeEnum"]}
        ] do
      registry = @semantics |> Path.join(file) |> File.read!() |> Jason.decode!()
      rows =
        data
        |> BezgelorData.DataDir.resolve()
        |> File.read!()
        |> Jason.decode!()
        |> Map.fetch!(key)

      used =
        for row <- rows, c <- columns, (t = row[c]) not in [0, nil], into: MapSet.new(), do: Integer.to_string(t)

      missing = MapSet.difference(used, MapSet.new(Map.keys(registry["values"])))
      assert MapSet.size(missing) == 0, "#{file}: no entry for #{inspect(Enum.sort(missing))}"
    end
  end

  @tag :tmp_dir
  test "the special-case lint finds per-id code paths", %{tmp_dir: dir} do
    if python() do
      sample = Path.join(dir, "sample.ex")

      File.write!(sample, """
      defmodule Sample do
        @moduledoc \"\"\"
        Quest 1234 in a doc is fine.
        \"\"\"
        @kill_creature 2
        @scripted [70_966, 70_967]
        # quest_id == 9999 in a comment is fine
        def credit(quest_id) when quest_id == 3480, do: :ok
        def special(4830, x), do: x
        def table, do: %{4834 => :b}
        def member?(id), do: id in [101, 102]
        def flag?(f), do: f == 0x0400
      end
      """)

      {out, 0} = run(["--lint", sample])
      kinds = out |> Jason.decode!() |> Enum.map(& &1["kind"])

      assert Enum.sort(kinds) ==
               Enum.sort([
                 "id list attribute",
                 "comparison with an id",
                 "function head with a literal id",
                 "map keyed by ids",
                 "membership in literal ids"
               ])
    end
  end

  @tag :tmp_dir
  test "the content-script lint finds event objective ids and ignores timers", %{tmp_dir: dir} do
    if python() do
      sample = Path.join(dir, "script.ex")

      File.write!(sample, """
      defmodule Script do
        use BezgelorWorld.Script, public_event: 148
        @event 148
        @obj_thunderfoot 322
        @tick_ms 500
        # @obj_comment 323 in a comment is fine
        def f, do: [{:public_event, :advance, @event, 329, 1}, {:timer, :tick, 500}]
        def on_objective_status(459, _n, _ctx), do: :ok
        def other(map: 426), do: 1
      end
      """)

      {out, 0} = run(["--lint-objectives", sample])
      ids = out |> Jason.decode!() |> Enum.flat_map(& &1["ids"]) |> Enum.sort()

      # 322 and 329 are objectives of event 148; 459 belongs to event 161, which this script does not declare.
      assert ids == ["322", "329"]
    end
  end

  test "report.py --check: entries well formed, special cases registered" do
    if python() do
      {out, status} = run(["--check", "--no-page"])
      assert status == 0, "tools/semantics/report.py --check --no-page failed:\n" <> out
    else
      IO.puts("python3 not found: skipping the semantic registry check")
    end
  end

  # The page is regenerated once for each batch of merged pull requests: see BezgelorData.PageChecks.
  @tag skip: BezgelorData.PageChecks.skip_reason()
  test "report.py --check: the page is current" do
    if python() do
      {out, status} = run(["--check"])
      assert status == 0, "tools/semantics/report.py --check failed:\n" <> out
    else
      IO.puts("python3 not found: skipping the semantic registry check")
    end
  end

  test "report.py --check without the client tables passes and says what it left out" do
    # A table in priv/data is found whatever the environment says, so such a checkout can't show this.
    unless File.exists?(Path.expand("../priv/data/public_event_objectives.json", __DIR__)) or
             is_nil(python()) do
      nowhere = Path.join(System.tmp_dir!(), "bezgelor-no-client-tables")

      {out, status} =
        System.cmd(python(), ["-I", @report, "--check", "--no-page"],
          stderr_to_stdout: true,
          cd: @root,
          env: [{"BEZGELOR_DATA_DIR", nowhere}, {"XDG_DATA_HOME", nowhere}]
        )

      assert status == 0, out
      assert out =~ "NOT CHECKED: new references to event objective ids"
    end
  end
end
