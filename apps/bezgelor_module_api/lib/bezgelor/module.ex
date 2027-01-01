defmodule Bezgelor.Module do
  @moduledoc """
  A server module: a Mix app that changes how the game behaves without patching core.

      defmodule BezgelorMod.XpRates do
        use Bezgelor.Module,
          id: :xp_rates,
          name: "XP rates",
          version: "1.0.0",
          hook_api: "~> 1.0",
          summary: "XP multiplier for the realm",
          url: "https://dred.bezgelor.com/modules/xp_rates"

        @impl true
        def hooks, do: [filter: [xp_award: 50]]

        @impl true
        def filter(:xp_award, award, ctx), do: ...
      end

  Everything but `hooks/0` is optional. The module is listed in `config/modules.exs` and enabled per realm
  from the admin portal; a module that is not enabled is never called.

  | Callback | When | Notes |
  |---|---|---|
  | `hooks/0` | enable | `[filter: [hook: priority]]`; lower priority runs first |
  | `settings/0` | boot | schema: `type` (`:float`, `:integer`, `:boolean`, `:string`), `default`, `min`, `max`, `doc` |
  | `filter/3` | per call | `filter(hook, payload, ctx) :: payload`; pure and fast (see `Bezgelor.Hooks`) |
  | `check/3` | per call | `check(hook, payload, ctx) :: :ok \| {:deny, text}`; the first refusal wins; `hooks/0` lists `check: [hook: priority]` |
  | `handle_event/3` | async | `handle_event(hook, payload, state) :: {:ok, state}`, in the module's own process; `hooks/0` lists `event: [hook]` |
  | `commands/0` | enable | the module's chat commands, `[{word, help}]`; a command of the server with the same word wins |
  | `command/3` | per call | `command(word, args, caller) :: [line]`, typed as `/c word args`; `caller` is a `Bezgelor.Module.Caller` |
  | `migrations_path/0` | enable | the directory of the module's Ecto migrations (default `priv/migrations` of its app), run in the Postgres schema `mod_<id>` |
  | `child_spec/1` | enable | the module's own processes, if any |
  | `on_enable/1`, `on_disable/1`, `on_settings_changed/2` | runtime | no restart for any of these |
  """

  @type id :: atom()
  @type hook :: atom()
  @type setting_spec :: keyword()

  @callback hooks() :: [
              filter: [{hook(), integer()}],
              check: [{hook(), integer()}],
              event: [hook()]
            ]
  @callback settings() :: [{atom(), setting_spec()}]
  @callback filter(hook(), struct(), map()) :: struct()
  @callback check(hook(), struct(), map()) :: :ok | {:deny, String.t()}
  @callback handle_event(hook(), struct(), state :: map()) :: {:ok, map()}
  @callback commands() :: [{word :: String.t(), help :: String.t()}]
  @callback command(word :: String.t(), args :: [String.t()], Bezgelor.Module.Caller.t()) ::
              [String.t()]
  @callback migrations_path() :: Path.t()
  @callback on_enable(realm_id :: integer()) :: :ok
  @callback on_disable(realm_id :: integer()) :: :ok
  @callback on_settings_changed(realm_id :: integer(), settings :: map()) :: :ok

  @optional_callbacks settings: 0,
                      filter: 3,
                      check: 3,
                      handle_event: 3,
                      commands: 0,
                      command: 3,
                      migrations_path: 0,
                      on_enable: 1,
                      on_disable: 1,
                      on_settings_changed: 2

  @required_info [:id, :name, :version, :hook_api, :summary]

  defmacro __using__(opts) do
    for key <- @required_info, not Keyword.has_key?(opts, key) do
      raise ArgumentError, "use Bezgelor.Module needs #{inspect(key)}"
    end

    info =
      opts
      |> Keyword.take([:id, :name, :version, :hook_api, :bezgelor, :summary, :url])
      |> Macro.escape()

    quote do
      @behaviour Bezgelor.Module

      @doc false
      def __module_info__, do: Map.new(unquote(info))

      @impl Bezgelor.Module
      def settings, do: []

      defoverridable settings: 0
    end
  end

  @doc "Is `module` a compiled Bezgelor module?"
  @spec module?(module()) :: boolean()
  def module?(module) do
    Code.ensure_loaded?(module) and function_exported?(module, :__module_info__, 0) and
      function_exported?(module, :hooks, 0)
  end

  @doc "A module's identity: `%{id: ..., name: ..., version: ..., hook_api: ..., summary: ..., url: ...}`."
  @spec info(module()) :: map()
  def info(module), do: module.__module_info__()
end
