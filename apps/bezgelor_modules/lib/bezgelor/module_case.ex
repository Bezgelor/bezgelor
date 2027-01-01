if Code.ensure_loaded?(ExUnit.CaseTemplate) do
  defmodule Bezgelor.ModuleCase do
    @moduledoc """
    Tests for a server module, against the real registry and a sandboxed database.

        defmodule BezgelorMod.XpRatesTest do
          use Bezgelor.ModuleCase, module: BezgelorMod.XpRates

          test "a rate of 3 triples a kill", _ do
            enable_module(realm_rate: 3.0)
            award = Bezgelor.Hooks.Fixtures.payloads(:xp_award) |> hd()
            assert filter(:xp_award, award).amount == award.amount * 3
          end

          test "a disabled module leaves the value alone" do
            award = Bezgelor.Hooks.Fixtures.payloads(:xp_award) |> hd()
            assert_unchanged(:xp_award, award)
          end
        end

    Every test starts with the module compiled in and **disabled**, in its own database transaction. The module
    is the only one the registry knows, and what the test did to the registry and the dispatch table is undone
    afterwards. The case is not `async`: the registry and the dispatch table are global.

    Imported into the test: `enable_module/1`, `disable_module/0`, `module_settings/0`, `filter/3`, `check/3`,
    `emit/2` (which waits until the module's event process has handled the event) and `assert_unchanged/3`.
    Zone-level checks ("a solo player's boss has the scaled health") use `BezgelorWorld.TestHelpers`, as the
    world suite's module tests do.
    """

    use ExUnit.CaseTemplate

    alias Bezgelor.{Hooks, Modules}

    using opts do
      module = Keyword.fetch!(opts, :module)

      quote do
        @moduletag :database
        @moduletag :capture_log
        @moduletag module_under_test: unquote(module)

        import Bezgelor.ModuleCase.Helpers
      end
    end

    setup context do
      module = context.module_under_test

      :ok = Ecto.Adapters.SQL.Sandbox.checkout(BezgelorDb.Repo)
      Ecto.Adapters.SQL.Sandbox.mode(BezgelorDb.Repo, {:shared, self()})

      previous = Application.get_env(:bezgelor_modules, :modules)
      Application.put_env(:bezgelor_modules, :modules, [module])
      Modules.reload()
      Process.put(:module_under_test, module)

      on_exit(fn -> restore(previous) end)

      {:ok, module: module, module_id: Bezgelor.Module.info(module).id}
    end

    @doc """
    What every test's `on_exit` runs: the compiled module list goes back to `previous` and the dispatch table is
    emptied, so no hook of the module under test outlives the test.
    """
    @spec restore([module()] | nil) :: :ok
    def restore(previous) do
      Application.put_env(:bezgelor_modules, :modules, previous)
      Hooks.put_table(%{})
    end
  end

  defmodule Bezgelor.ModuleCase.Helpers do
    @moduledoc false
    alias Bezgelor.{Hooks, Modules}

    defp id, do: Bezgelor.Module.info(Process.get(:module_under_test)).id

    @doc "Enable the module under test, with `settings` (a keyword list or map) over its defaults."
    def enable_module(settings \\ []) do
      :ok = Modules.enable(id())
      for {key, value} <- settings, do: :ok = Modules.put_setting(id(), key, value)
      :ok
    end

    @doc "Disable the module under test."
    def disable_module, do: Modules.disable(id())

    @doc "The settings the module's filters and events see now."
    def module_settings, do: Hooks.settings(id())

    @doc "Run the enabled modules' filters for `hook` over `payload`, as core does."
    def filter(hook, payload, ctx \\ %{}), do: Hooks.filter(hook, payload, ctx)

    @doc "Ask the enabled modules' checks for `hook` about `payload`, as core does: `:ok` or `{:deny, text}`."
    def check(hook, payload, ctx \\ %{}), do: Hooks.check(hook, payload, ctx)

    @doc "Deliver an event and wait until the module's process has handled it. Returns its state."
    def emit(hook, payload) do
      :ok = Hooks.emit(hook, payload)
      :sys.get_state(Hooks.event_server(id()))
    end

    @doc "Assert that the filters for `hook` leave `payload` as it was (the module is disabled, or declines)."
    defmacro assert_unchanged(hook, payload, ctx \\ quote(do: %{})) do
      quote do
        payload = unquote(payload)

        ExUnit.Assertions.assert(
          Bezgelor.Hooks.filter(unquote(hook), payload, unquote(ctx)) == payload
        )
      end
    end
  end
end
