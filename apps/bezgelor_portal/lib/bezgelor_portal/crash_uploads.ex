defmodule BezgelorPortal.CrashUploads do
  @moduledoc """
  The places for crash uploads (`BezgelorPortalWeb.Plugs.CrashReport`). Anyone can send one, without signing in, and
  each may hold 64 MB in memory, so at most two are read at once on this server.

  A place is given back with `leave/1`, or when the process that holds it ends, however it ends.
  """
  use GenServer

  @places 2

  def start_link(opts \\ []),
    do: GenServer.start_link(__MODULE__, opts, name: Keyword.get(opts, :name, __MODULE__))

  @doc "Take a place for the calling process. `:busy` when there is none, and when this process does not answer."
  @spec enter(GenServer.server()) :: {:ok, reference()} | :busy
  def enter(server \\ __MODULE__) do
    GenServer.call(server, :enter, 1_000)
  catch
    :exit, _ -> :busy
  end

  @doc "Give a place back."
  @spec leave(GenServer.server(), reference()) :: :ok
  def leave(server \\ __MODULE__, place), do: GenServer.cast(server, {:leave, place})

  @impl true
  def init(_opts), do: {:ok, MapSet.new()}

  @impl true
  def handle_call(:enter, {pid, _}, held) do
    if MapSet.size(held) < @places do
      place = Process.monitor(pid)
      {:reply, {:ok, place}, MapSet.put(held, place)}
    else
      {:reply, :busy, held}
    end
  end

  @impl true
  def handle_cast({:leave, place}, held) do
    Process.demonitor(place, [:flush])
    {:noreply, MapSet.delete(held, place)}
  end

  @impl true
  def handle_info({:DOWN, place, :process, _pid, _reason}, held), do: {:noreply, MapSet.delete(held, place)}
  def handle_info(_message, held), do: {:noreply, held}
end
