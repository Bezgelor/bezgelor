defmodule BezgelorWorld.Test.ModuleStub do
  @moduledoc """
  A server module made of functions, for the tests of the places where the game asks the modules:

      ModuleStub.install(check: [may_equip: fn item -> {:deny, "no"} end])
      ModuleStub.install(filter: [xp_award: fn award -> %{award | amount: 1} end], event: [:player_death])

      ModuleStub.install(command: [greet: fn args, caller -> ["Hello, \#{caller.name}."] end])

  It is the only module until the test ends. An event reaches the test as `{:bezgelor_event, hook, payload}`. The
  dispatch table is global, so a test that uses this must not be `async`.
  """

  alias Bezgelor.Hooks

  @id :module_stub

  @doc """
  Use `hooks` until the test ends: `check:` and `filter:` with functions of the payload, `event:` with names, and
  `command:` with functions of the words and the caller.
  """
  @spec install(keyword()) :: :ok
  def install(hooks) do
    checks = Keyword.get(hooks, :check, [])
    filters = Keyword.get(hooks, :filter, [])
    events = Keyword.get(hooks, :event, [])
    commands = Keyword.get(hooks, :command, [])
    if events != [], do: listen()

    ExUnit.Callbacks.on_exit(@id, fn ->
      Hooks.put_table(%{})
      Hooks.put_settings(@id, %{})
    end)

    Hooks.put_settings(@id, %{
      check: Map.new(checks),
      filter: Map.new(filters),
      command: Map.new(commands, fn {word, fun} -> {Atom.to_string(word), fun} end)
    })

    [
      for({hook, _fun} <- checks, do: {{:check, hook}, [{__MODULE__, @id, 50}]}),
      for({hook, _fun} <- filters, do: {hook, [{__MODULE__, @id, 50}]}),
      for(hook <- events, do: {{:event, hook}, [{@id, Hooks.event_server(@id)}]}),
      for({word, _fun} <- commands, do: {{:command, "#{word}"}, [{__MODULE__, @id, "A test."}]})
    ]
    |> Enum.concat()
    |> Map.new()
    |> Hooks.put_table()
  end

  defp listen do
    name = Hooks.event_server(@id)
    if Process.whereis(name) != self(), do: Process.register(self(), name)
  end

  @doc false
  def check(hook, payload, %{settings: %{check: funs}}), do: funs[hook].(payload)

  @doc false
  def filter(hook, payload, %{settings: %{filter: funs}}), do: funs[hook].(payload)

  @doc false
  def command(word, args, caller), do: Hooks.settings(@id).command[word].(args, caller)
end
