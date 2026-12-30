defmodule BezgelorWorld.Housing.PlotReturn do
  @moduledoc """
  The way out of a housing expedition: back to the plot, and the place in it, the player entered from.

  An instanced map sends a player who leaves it to the place in the open world it came from
  (`BezgelorWorld.Instances.track_return/3`), and a residence is an instanced map too: that place is where the
  player was before it went to the house. So a player who enters an expedition of a plot from a residence has a
  second place kept, in the session (`:plot_return`) and in the database (`BezgelorDb.HousingExpeditions`), and
  the expedition's ways out look there first: the exit portal, `/c leave`, the end of a pending removal, and a
  log in after the run has gone. The first place stays: leaving the house afterwards still leads to it.

  The plot no longer lets the player in (its owner has made it private, it is full or gone): the open-world
  place is used, as from any other instance.

  Runs in the player's connection process.
  """

  alias BezgelorDb.Housing, as: Db
  alias BezgelorDb.HousingExpeditions, as: Store
  alias BezgelorWorld.{Housing, Instances}
  alias BezgelorWorld.Housing.Expeditions
  alias BezgelorWorld.Instances.Rules

  require Logger

  @doc """
  The session after a teleport from `from` (`%{world_id, position, rotation}`, nil when not known) to
  `destination`: a residence left for an expedition is remembered, and forgotten when the player goes anywhere
  that is no expedition. (The session names the instance the player left still, but no longer its world: that
  is in `from`.)
  """
  @spec track(map(), map() | nil, map()) :: map()
  def track(session, from, destination) do
    cond do
      Expeditions.for_world(destination[:world_id]) == nil -> forget(session)
      Rules.kind(from[:world_id]) != :residence -> session
      true -> remember(session, from)
    end
  end

  defp remember(session, %{position: {_, _, _} = position} = from) do
    case residence_id({from.world_id, session[:instance_id]}) do
      nil ->
        forget(session)

      residence_id ->
        plot = %{
          residence_id: residence_id,
          position: position,
          rotation: from[:rotation] || {0.0, 0.0, 0.0}
        }

        safe(fn -> Store.put_return(session[:character_id], plot) end)
        Map.put(session, :plot_return, plot)
    end
  end

  defp remember(session, _from), do: forget(session)

  defp forget(%{plot_return: _} = session) do
    safe(fn -> Store.clear_return(session[:character_id]) end)
    Map.delete(session, :plot_return)
  end

  defp forget(session), do: session

  defp residence_id(key) do
    case Enum.find(Instances.list(), &(&1.key == key)) do
      %{owner: {:residence, id}} -> id
      _ -> nil
    end
  end

  @doc "The plot kept for a character (`%{residence_id, position, rotation}`), or nil."
  @spec stored(integer() | nil) :: map() | nil
  def stored(character_id) when is_integer(character_id) do
    case safe(fn -> Store.get_return(character_id) end) do
      %{residence_id: id, position: [x, y, z], rotation: [rx, ry, rz]} ->
        %{residence_id: id, position: {x, y, z}, rotation: {rx, ry, rz}}

      _ ->
        nil
    end
  end

  def stored(_), do: nil

  @doc """
  Where the connection's player goes from the expedition it is in: a teleport location in the residence it
  came from, or nil when it is in no expedition, came from no residence, or may not enter that one any more.
  """
  @spec location(map()) :: map() | nil
  def location(session) do
    with %{} <- Expeditions.for_world(session[:world_id]),
         %{} = plot <- session[:plot_return] || stored(session[:character_id]),
         %{} = residence <- open_residence(plot, %{id: session[:character_id], account_id: session[:account_id]}) do
      residence
      |> Housing.entrance()
      |> Map.merge(%{position: plot.position, rotation: plot.rotation})
    else
      _ -> nil
    end
  end

  @doc """
  Where a character that logged out in an expedition appears when it cannot go back into the run: the plot it
  came from (`{spawn, session changes}`, `Housing.log_into/4`), or nil.
  """
  @spec login(map(), map()) :: {map(), map()} | nil
  def login(character, spawn) do
    with %{} <- Expeditions.for_world(spawn.world_id),
         %{} = plot <- stored(character.id),
         %{} = residence <- open_residence(plot, character),
         base = residence |> Housing.entrance() |> Map.delete(:instance),
         at = Map.merge(base, %{position: plot.position, rotation: plot.rotation}),
         {:ok, landed} <- Housing.log_into(character, residence, Map.merge(spawn, at)) do
      safe(fn -> Store.clear_return(character.id) end)
      landed
    else
      _ -> nil
    end
  end

  defp open_residence(%{residence_id: id}, character) do
    with %{} = residence <- safe(fn -> Db.get(id) end),
         true <- Housing.may_visit?(residence, character) or Housing.gm?(character.id) do
      residence
    else
      _ -> nil
    end
  end

  defp safe(fun) do
    fun.()
  rescue
    error ->
      Logger.warning("[Expedition] #{Exception.message(error)}")
      nil
  catch
    :exit, reason ->
      Logger.warning("[Expedition] #{inspect(reason, limit: 5)}")
      nil
  end
end
