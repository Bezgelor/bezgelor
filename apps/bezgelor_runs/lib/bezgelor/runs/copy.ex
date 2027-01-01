defmodule Bezgelor.Runs.Copy do
  @moduledoc """
  A run with made-up players (docs/design/run-feed.md), for anybody to watch. No process, no database:
  the run's events go in batch by batch, and come out with

    * other names (the army's old alphabet) and other lasting ids, which are used once and never again,
    * another number for each player, so their order tells nothing,
    * no level, and nobody marked as the leader,
    * the day it began, without the time.

  What happened in the fights stays as it was.
  """

  @names ~w(Able Baker Charlie Dog Easy Fox George How Item Jig King Love Mike Nan Oboe Peter Queen
            Roger Sugar Tare Uncle Victor William X-ray Yoke Zebra)

  defstruct refs: %{}, players: %{}, guilds: %{}, names: [], companies: [], count: 0

  @type t :: %__MODULE__{}

  @spec new() :: t()
  def new, do: %__MODULE__{names: Enum.shuffle(@names), companies: Enum.shuffle(@names)}

  @doc "The next events of the run (decoded JSON), as the copy tells them."
  @spec events(t(), [map()]) :: {[map()], t()}
  def events(copy, events) do
    copy = mix(copy, events)
    {events, copy} = Enum.map_reduce(events, copy, &event/2)
    {events |> Enum.reject(&is_nil/1) |> in_order(), copy}
  end

  # Whoever is there at the start gets the number of somebody else who is. Later ones keep theirs.
  defp mix(%{refs: refs} = copy, [%{"e" => "run"} | _] = events) when refs == %{} do
    here = for %{"e" => "player", "t" => 0, "id" => ref} <- events, uniq: true, do: ref
    %{copy | refs: here |> Enum.zip(Enum.shuffle(here)) |> Map.new()}
  end

  defp mix(copy, _events), do: copy

  # The players at the start stand together; now they stand by their new numbers.
  defp in_order([%{"e" => "run"} = run | rest]) do
    {players, others} = Enum.split_with(rest, &(&1["e"] == "player" and &1["t"] == 0))
    {guilds, others} = Enum.split_with(others, &(&1["e"] == "guild" and &1["t"] == 0))
    number = fn ref -> {String.length(ref), ref} end
    [run | guilds] ++ Enum.sort_by(players, &number.(&1["id"])) ++ others
  end

  defp in_order(events), do: events

  defp event(%{"e" => "run"} = event, copy),
    do:
      {event
       |> Map.put("replay", true)
       |> Map.update!("started", &(String.slice(&1, 0, 10) <> "T00:00:00Z")), copy}

  defp event(%{"e" => "player", "id" => ref} = event, copy) do
    {%{who: who, name: name}, copy} = player(copy, ref)

    event =
      event
      |> Map.take(~w(t e id class role guild))
      |> Map.merge(%{"id" => ref(copy, ref), "who" => who, "name" => name})

    {event, copy}
  end

  defp event(%{"e" => "guild", "id" => ref} = event, copy) do
    {%{who: who, name: name}, copy} = guild(copy, ref)
    {event |> Map.take(~w(t e id)) |> Map.merge(%{"who" => who, "name" => name}), copy}
  end

  # (whether the run was public is not the copy's)
  defp event(%{"e" => "public"}, copy), do: {nil, copy}

  defp event(%{"e" => "health", "of" => of} = event, copy),
    do: {%{event | "of" => Map.new(of, fn {ref, n} -> {ref(copy, ref), n} end)}, copy}

  defp event(event, copy) do
    event =
      Enum.reduce(~w(id from to by), event, fn key, event ->
        case event do
          %{^key => ref} when is_binary(ref) -> %{event | key => ref(copy, ref)}
          _ -> event
        end
      end)

    {event, copy}
  end

  defp ref(copy, ref), do: Map.get(copy.refs, ref, ref)

  defp player(%{players: players} = copy, ref) do
    case players do
      %{^ref => player} ->
        {player, copy}

      _ ->
        n = copy.count
        first = Enum.at(copy.names, rem(n, length(copy.names)))
        # (a world boss has more players than the alphabet has letters)
        round = div(n, length(copy.names))
        name = if round == 0, do: first, else: "#{first} #{round + 1}"
        player = %{who: Ecto.UUID.generate(), name: name}
        {player, %{copy | players: Map.put(players, ref, player), count: n + 1}}
    end
  end

  defp guild(%{guilds: guilds} = copy, ref) do
    case guilds do
      %{^ref => guild} ->
        {guild, copy}

      _ ->
        n = map_size(guilds)
        first = Enum.at(copy.companies, rem(n, length(copy.companies)))
        round = div(n, length(copy.companies))

        name =
          if round == 0, do: "#{first} Company", else: "#{first} Company #{round + 1}"

        guild = %{who: Ecto.UUID.generate(), name: name}
        {guild, %{copy | guilds: Map.put(guilds, ref, guild)}}
    end
  end
end
