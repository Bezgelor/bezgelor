defmodule Bezgelor.ModuleKitTest do
  use ExUnit.Case, async: false

  @moduletag :database
  @moduletag :capture_log

  alias Mix.Tasks.Bezgelor.Gen.Module, as: Gen
  alias Mix.Tasks.Bezgelor.Module.Check

  defmodule Slow do
    use Bezgelor.Module,
      id: :slow,
      name: "Slow",
      version: "1.0.0",
      hook_api: "~> 1.0",
      summary: "test"

    @impl true
    def hooks, do: [filter: [xp_award: 50]]

    @impl true
    def filter(:xp_award, award, _ctx) do
      Process.sleep(1)
      award
    end
  end

  defmodule WrongReturn do
    use Bezgelor.Module,
      id: :wrong_return,
      name: "Wrong",
      version: "1.0.0",
      hook_api: "~> 1.0",
      summary: "test"

    @impl true
    def hooks, do: [filter: [xp_award: 50]]

    @impl true
    def filter(:xp_award, award, _ctx), do: Map.from_struct(award)
  end

  defmodule BadHooks do
    use Bezgelor.Module,
      id: :bad_hooks,
      name: "Bad",
      version: "1.0.0",
      hook_api: "~> 1.0",
      summary: "test"

    @impl true
    def hooks, do: [filter: [no_such_hook: 50], event: [market_traded: 1]]
  end

  # Each of these breaks one rule of a module with a check.
  defmodule CheckAsFilter do
    use Bezgelor.Module,
      id: :check_as_filter,
      name: "Bad",
      version: "1.0.0",
      hook_api: "~> 1.1",
      summary: "test"

    @impl true
    def hooks, do: [filter: [may_equip: 50]]

    @impl true
    def filter(:may_equip, item, _ctx), do: item
  end

  defmodule NoCheck do
    use Bezgelor.Module,
      id: :no_check,
      name: "Bad",
      version: "1.0.0",
      hook_api: "~> 1.1",
      summary: "test"

    @impl true
    def hooks, do: [check: [may_equip: 50]]
  end

  defmodule WrongAnswer do
    use Bezgelor.Module,
      id: :wrong_answer,
      name: "Bad",
      version: "1.0.0",
      hook_api: "~> 1.1",
      summary: "test"

    @impl true
    def hooks, do: [check: [may_equip: 50]]

    @impl true
    def check(:may_equip, _item, _ctx), do: false
  end

  defmodule NoCommand do
    use Bezgelor.Module,
      id: :no_command,
      name: "Bad",
      version: "1.0.0",
      hook_api: "~> 1.2",
      summary: "test"

    @impl true
    def hooks, do: []

    @impl true
    def commands, do: [{"greet", "Says hello."}]
  end

  defmodule TwoWords do
    use Bezgelor.Module,
      id: :two_words,
      name: "Bad",
      version: "1.0.0",
      hook_api: "~> 1.2",
      summary: "test"

    @impl true
    def hooks, do: []

    @impl true
    def commands, do: [{"greet me", "Says hello."}]

    @impl true
    def command(_word, _args, _caller), do: []
  end

  defmodule BadSettings do
    use Bezgelor.Module,
      id: :bad_settings,
      name: "Bad",
      version: "1.0.0",
      hook_api: "~> 1.0",
      summary: "test"

    @impl true
    def hooks, do: []

    @impl true
    def settings, do: [rate: [type: :float, default: 20.0, min: 1.0, max: 10.0]]
  end

  defmodule Future do
    use Bezgelor.Module,
      id: :future,
      name: "Future",
      version: "1.0.0",
      hook_api: "~> 2.0",
      summary: "test"

    @impl true
    def hooks, do: []
  end

  setup do
    :ok = Ecto.Adapters.SQL.Sandbox.checkout(BezgelorDb.Repo)
    Ecto.Adapters.SQL.Sandbox.mode(BezgelorDb.Repo, {:shared, self()})
  end

  defp result(mod, label), do: mod |> Check.checks() |> List.keyfind(label, 0) |> elem(1)

  test "the official modules pass every check" do
    for mod <- Bezgelor.Modules.compiled() do
      assert Enum.all?(Check.checks(mod), &match?({_, :ok}, &1)),
             "#{inspect(mod)}: #{inspect(Check.checks(mod))}"
    end
  end

  test "a slow filter is over its budget" do
    assert {:error, "xp_award: p99" <> _} = result(Slow, "filter budgets")
  end

  test "a filter that does not return its hook's struct fails" do
    assert {:error, "xp_award: returned" <> _} = result(WrongReturn, "filter budgets")
  end

  test "a hook the server does not have is refused" do
    assert {:error, "unknown hook" <> _} = result(BadHooks, "hooks")
  end

  test "a hook declared as another kind than it is, or without its function, is refused" do
    assert {:error, ":may_equip is not a filter"} = result(CheckAsFilter, "hooks")
    assert {:error, "declares checks but defines no check/3"} = result(NoCheck, "hooks")
  end

  test "a chat command is one word, and the module has command/3 for it" do
    assert {:error, "declares commands but defines no command/3"} = result(NoCommand, "commands")
    assert {:error, "{\"greet me\"" <> _} = result(TwoWords, "commands")
  end

  test "a check that answers neither :ok nor a refusal fails" do
    assert {:error, "may_equip: returned false, not :ok or {:deny, text}"} =
             result(WrongAnswer, "filter budgets")
  end

  test "a default outside its own bounds is refused" do
    assert {:error, "rate: default" <> _} = result(BadSettings, "settings")
  end

  test "a module for a newer hook API is refused" do
    assert {:error, "needs hook API ~> 2.0" <> _} = result(Future, "hook API")
  end

  describe "mix bezgelor.gen.module" do
    @tag :tmp_dir
    test "makes a module that compiles and passes the checks", %{tmp_dir: dir} do
      cwd = File.cwd!()
      deep = Path.join(dir, "a/b")
      File.mkdir_p!(deep)
      File.cd!(deep)
      Mix.shell(Mix.Shell.Process)

      try do
        Gen.run(["gen_probe"])
        assert_received {:mix_shell, :info, [msg]}
        assert msg =~ "creating apps/bezgelor_mod_gen_probe/mix.exs"
      after
        File.cd!(cwd)
      end

      app = Path.join(dir, "apps/bezgelor_mod_gen_probe")
      assert File.exists?(Path.join(app, "README.md"))

      assert File.exists?(
               Path.join(app, "priv/migrations/20260101000000_create_gen_probe_seen.exs")
             )

      for file <- Path.wildcard(Path.join(app, "**/*.{ex,exs}")) do
        source = File.read!(file)
        formatted = IO.iodata_to_binary([Code.format_string!(source), "\n"])
        assert source == formatted, "#{Path.relative_to(file, app)} is not formatted"
      end

      try do
        assert :ok =
                 BezgelorDb.Modules.migrate(Path.join(app, "priv/migrations"), "mod_gen_probe")

        assert %{num_rows: 1} =
                 BezgelorDb.Repo.query!("SELECT count(*) FROM mod_gen_probe.gen_probe_seen")
      after
        BezgelorDb.Repo.query!(~s(DROP SCHEMA IF EXISTS "mod_gen_probe" CASCADE))
      end

      [{mod, _}] = Code.compile_file(Path.join(app, "lib/bezgelor_mod/gen_probe.ex"))
      assert mod == BezgelorMod.GenProbe
      assert Bezgelor.Module.module?(mod)
      assert %{id: :gen_probe} = Bezgelor.Module.info(mod)

      assert Enum.all?(
               Check.checks(mod) |> Enum.reject(&match?({"migrations", _}, &1)),
               &match?({_, :ok}, &1)
             )

      assert_raise Mix.Error, ~r/exists already/, fn ->
        File.cd!(deep)

        try do
          Gen.run(["gen_probe"])
        after
          File.cd!(cwd)
        end
      end
    end

    test "a bad name is refused" do
      assert_raise Mix.Error, ~r/lower case/, fn -> Gen.run(["Bad-Name"]) end
    end
  end
end
