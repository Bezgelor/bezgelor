defmodule BezgelorWorld.OpenStation do
  @moduledoc """
  Test-only: plays a station that the run does not finish as though the run had finished it.

  `open/1` installs a copy of the SuperMall's definition (event 679) whose `run.finished` also
  names the given stations. Its units are then placed in the instance and its script is played,
  as they will be once the station is open. `close/1` is the reverse: a station the run finishes is played as
  a closed one, and `only/1` names the stations a run is drawn from. `restore/1` puts the definitions back.

  The installed copy is process-global (`BezgelorWorld.PublicEvent.Definitions` caches the
  definitions in `:persistent_term`), so only `async: false` tests use it, and each restores it in
  `on_exit`. The real definition is what the no-op tests read.
  """
  alias BezgelorWorld.PublicEvent.Definitions

  @event 679

  @doc "Installs the copy with `stations` added to `run.finished`; returns what to restore."
  def open(stations, event \\ @event), do: install(event, &Enum.uniq(&1 ++ stations))

  @doc "Installs the copy with `stations` taken out of `run.finished`; returns what to restore."
  def close(stations, event \\ @event), do: install(event, &(&1 -- stations))

  @doc "Installs the copy whose `run.finished` is just `stations`, so that a run draws them; returns what to restore."
  def only(stations, event \\ @event), do: install(event, fn _finished -> stations end)

  defp install(event, change) do
    all = Definitions.all()
    definition = Map.fetch!(all, event)
    local = %{definition | run: %{definition.run | finished: change.(definition.run.finished)}}
    :persistent_term.put({Definitions, :all}, Map.put(all, event, local))
    all
  end

  @doc "Puts back the definitions `open/2`, `close/2` or `only/2` returned."
  def restore(all), do: :persistent_term.put({Definitions, :all}, all)
end
