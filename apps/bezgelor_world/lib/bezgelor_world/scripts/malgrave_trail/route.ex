defmodule BezgelorWorld.Scripts.MalgraveTrail.Route do
  @moduledoc """
  The destinations of the Malgrave Trail and the votes between them, as pure functions over the `adventure` block of
  `malgrave-trail.json`.

  The client's PublicEventVote rows (derived: 2 to 19, 22 and 55) give each "Choose Your Path" vote its options, in order, and each option
  its text. They do not say which vote follows which destination: that table (`nodes.<id>.vote`) is ours (guess), built so that every
  vote's options are the destinations the vote's own texts speak of (Winged Fury Crest's teleporter votes 12 and 13, Area 77's
  Protostar transport votes 9, 22 and 55 with their prices, Dusthaven's abandoned transport vote 17), and so that the documented easy
  route is a path of it (Greenleaf Ridge, Winged Fury Crest, Sandyhive, Seaview Plateau, Uboshwa).

  A node's `vote` is a vote id, or a map of conditions to ids (`default`, `teleporter_good` / `teleporter_rough`, `discount` /
  `full_price` / `cannot_pay`).
  """

  @doc "The nodes."
  def nodes(adv), do: adv["nodes"]

  @doc "A node's entry."
  def node(adv, id), do: adv["nodes"][id]

  @doc "The vote that follows `node_id`, given the facts (`:teleporter` `:good | :rough`, `:thief` `:found | :lost`, `:afford` boolean). `nil` when no vote follows (the finale)."
  def vote_after(adv, node_id, facts \\ %{}) do
    case adv["nodes"][node_id]["vote"] do
      nil -> nil
      id when is_integer(id) -> id
      %{} = by -> pick(by, facts)
    end
  end

  defp pick(by, facts) do
    cond do
      Map.has_key?(by, "teleporter_good") -> if(facts[:teleporter] == :rough, do: by["teleporter_rough"], else: by["teleporter_good"])
      Map.has_key?(by, "discount") -> transport_vote(by, facts)
      true -> by["default"]
    end
  end

  # Area 77: the Protostar transport costs 10 of each resource when the thief was found, 25 when not; a caravan that cannot pay gets no offer.
  defp transport_vote(by, facts) do
    cond do
      facts[:afford] == false -> by["cannot_pay"]
      facts[:thief] == :found -> by["discount"]
      true -> by["full_price"]
    end
  end

  @doc "The options of a vote: node ids in the client's order."
  def options(adv, vote_id), do: adv["votes"][to_string(vote_id)]["options"]

  @doc "The vote's entry (options, caps, cost)."
  def vote(adv, vote_id), do: adv["votes"][to_string(vote_id)]

  @doc "Destinations reachable from `node_id`: the options of its vote(s)."
  def successors(adv, node_id) do
    case adv["nodes"][node_id]["vote"] do
      nil -> List.wrap(adv["nodes"][node_id]["next"])
      id when is_integer(id) -> options(adv, id)
      %{} = by -> by |> Map.values() |> Enum.flat_map(&options(adv, &1)) |> Enum.uniq()
    end
  end

  @doc "Fewest destinations from `node_id` to the finale (0 at the finale); `nil` when it cannot be reached."
  def hops(adv, node_id), do: hops(adv, node_id, MapSet.new())

  defp hops(adv, node_id, seen) do
    cond do
      adv["nodes"][node_id]["last"] -> 0
      MapSet.member?(seen, node_id) -> nil
      true ->
        seen = MapSet.put(seen, node_id)

        adv
        |> successors(node_id)
        |> Enum.map(&hops(adv, &1, seen))
        |> Enum.reject(&is_nil/1)
        |> Enum.min(fn -> nil end)
        |> case do
          nil -> nil
          n -> n + 1
        end
    end
  end

  @doc """
  The option index a vote falls back on when nobody votes: the destination nearest the finale that has not been visited (ties: the
  first option).
  """
  def default_choice(adv, vote_id, visited) do
    options = options(adv, vote_id)

    options
    |> Enum.with_index()
    |> Enum.reject(fn {id, _} -> id in visited end)
    |> Enum.min_by(fn {id, i} -> {hops(adv, id) || 99, i} end, fn -> {nil, 0} end)
    |> elem(1)
  end

  @doc "The destination of option `winner` of a vote; an already visited one falls to the default unvisited option."
  def resolve(adv, vote_id, winner, visited) do
    options = options(adv, vote_id)
    chosen = Enum.at(options, winner) || hd(options)
    if chosen in visited, do: Enum.at(options, default_choice(adv, vote_id, visited)), else: chosen
  end

  @doc "Distance in game units between two nodes' anchors."
  def distance(adv, a, b) do
    [ax, _, az] = adv["nodes"][a]["anchor"]
    [bx, _, bz] = adv["nodes"][b]["anchor"]
    :math.sqrt(:math.pow(ax - bx, 2) + :math.pow(az - bz, 2))
  end

  @doc "Milliseconds the caravan takes from node `a` to node `b` at `speed` (a factor of the base speed); a ship or a teleporter leg is the fixed time of the data."
  def travel_ms(adv, a, b, speed) do
    case leg(adv, a, b) do
      %{"ms" => ms} -> ms
      _ -> trunc(distance(adv, a, b) / (adv["caravan"]["speed_units_per_s"] * speed) * 1000)
    end
  end

  @doc "The special leg from `a` to `b` (`ship`, `teleporter`), or nil for a walk."
  def leg(adv, a, b), do: get_in(adv, ["legs", a <> ">" <> b])

  @doc "A point on the road from `a` to `b`, `t` (0 to 1) of the way."
  def along(adv, a, b, t) do
    [ax, ay, az] = adv["nodes"][a]["anchor"]
    [bx, by, bz] = adv["nodes"][b]["anchor"]
    {ax + (bx - ax) * t, ay + (by - ay) * t, az + (bz - az) * t}
  end

  @doc "The point `units` back from there (not beyond `a`): where the caravan has just come through."
  def behind(adv, a, b, t, units), do: along(adv, a, b, max(t - units / max(distance(adv, a, b), 1.0), 0.0))

  @doc "Every node id."
  def ids(adv), do: Map.keys(adv["nodes"])

  @doc "The last-stage nodes (the final leg to Fort Westwatch follows them)."
  def last_nodes(adv), do: Enum.filter(ids(adv), &adv["nodes"][&1]["last"])
end
