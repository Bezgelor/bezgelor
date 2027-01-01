defmodule BezgelorBots do
  @moduledoc """
  Player bots, the server's half: what the rest of the server may ask of it (the admin page, chat commands). Each works,
  and says so, also on a server without bots.
  """

  alias BezgelorBots.{Body, Manager}

  @spec running?() :: boolean()
  def running?, do: Process.whereis(Manager) != nil

  @doc "The switch, the limits and the bots in the world; nil on a server without bots."
  @spec status() :: map() | nil
  def status, do: if(running?(), do: Manager.status())

  @doc """
  The connected programs: whose each is, what it calls itself, its token and since when, and how it talks: the
  messages a second it sent lately, the faulty ones since it signed in, and the ms it took to answer the last ping.
  Those three are nil until the first ping was sent (`BezgelorBots.Session`, 15 s).
  """
  @spec programs() :: [
          %{
            owner: integer(),
            token: integer(),
            client: String.t() | nil,
            since: DateTime.t(),
            per_s: float() | nil,
            errors: non_neg_integer() | nil,
            latency_ms: non_neg_integer() | nil
          }
        ]
  def programs do
    if running?() do
      talk = Map.new(sessions(:talk))
      unknown = %{per_s: nil, errors: nil, latency_ms: nil}

      for {pid, program} <- sessions({:token, :_}),
          do: program |> Map.merge(unknown) |> Map.merge(Map.get(talk, pid, %{}))
    else
      []
    end
  end

  defp sessions(key),
    do: Registry.select(BezgelorBots.Sessions, [{{key, :"$1", :"$2"}, [], [{{:"$1", :"$2"}}]}])

  @doc "How it has run (`BezgelorBots.Meter.read/0`); nil on a server without bots."
  @spec runtime() :: map() | nil
  def runtime, do: if(running?(), do: BezgelorBots.Meter.read())

  @doc "One bot in the world in detail, by character id."
  @spec bot(integer()) :: map() | nil
  def bot(character_id),
    do: if(pid = running?() && Body.whereis(character_id), do: Body.info(pid))

  @doc "Send every bot home, or let them in again."
  @spec switch(boolean()) :: :ok | {:error, :not_running}
  def switch(on?), do: if(running?(), do: Manager.switch(on?), else: {:error, :not_running})

  @doc "Log one bot out, or several."
  @spec kick(integer() | [integer()]) :: :ok | {:error, :not_running}
  def kick(character_ids) do
    if running?(),
      do: Manager.detach(List.wrap(character_ids), :kicked),
      else: {:error, :not_running}
  end
end
