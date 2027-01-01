defmodule Bezgelor.Modules.Application do
  @moduledoc false
  use Application

  @impl true
  def start(_type, _args) do
    children = [
      {DynamicSupervisor,
       name: Bezgelor.Modules.Supervisor, strategy: :one_for_one, max_restarts: 5, max_seconds: 60},
      Bezgelor.Modules
    ]

    Supervisor.start_link(children, strategy: :one_for_one, name: Bezgelor.Modules.RootSupervisor)
  end
end
