defmodule Bezgelor.Runs.Application do
  @moduledoc """
  Starts nothing unless the feed is set up (`Bezgelor.Runs.configured?/0`), and then only the keeper
  (`Bezgelor.Runs.Keeper`), which looks after everything else.
  """

  use Application

  alias Bezgelor.Runs

  @impl true
  def start(_type, _args) do
    Runs.init_switches()
    Runs.check_viewer()

    Supervisor.start_link(if(Runs.configured?(), do: [Runs.Keeper], else: []),
      strategy: :one_for_one
    )
  end
end
