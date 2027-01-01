defmodule Bezgelor.Modules.EventServer do
  @moduledoc """
  The process that receives one module's events (`Bezgelor.Hooks.emit/2`) and hands them to the module's
  `handle_event/3`, one at a time, outside any zone or connection. It keeps the state `handle_event/3` returns
  (a map; it starts as `%{id: id}`). A raise is caught and counted like a filter's: ten in a minute switch the
  module off for that hook.
  """

  use GenServer

  alias Bezgelor.Hooks

  def start_link(opts) do
    id = Keyword.fetch!(opts, :id)
    GenServer.start_link(__MODULE__, opts, name: Hooks.event_server(id))
  end

  @impl true
  def init(opts),
    do: {:ok, %{module: Keyword.fetch!(opts, :module), id: opts[:id], user: %{id: opts[:id]}}}

  @impl true
  def handle_info({:bezgelor_event, hook, payload}, state) do
    user =
      try do
        case state.module.handle_event(hook, payload, state.user) do
          {:ok, %{} = next} -> next
          other -> raise ArgumentError, "handle_event returned #{inspect(other)}, not {:ok, map}"
        end
      catch
        kind, reason ->
          Hooks.handler_failed(state.id, hook, kind, reason, __STACKTRACE__)
          state.user
      end

    {:noreply, %{state | user: user}}
  end

  def handle_info(_other, state), do: {:noreply, state}
end
