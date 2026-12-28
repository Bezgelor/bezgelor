defmodule BezgelorData.QuestCompanions do
  @moduledoc """
  Units that go with a player through a quest: "Escort Professor Stephanus to his first stop" (9182). Unlike the units
  of `BezgelorWorld.Escorts`, who walk a route of their own, a companion follows its player and does something at each
  stop. `priv/data/designed_quest_companions.json` has a record per quest, with its provenance;
  `BezgelorWorld.Scripts.QuestCompanions` plays them.

  In a record:

    * `creature_id` is the companion, `giver` the unit it takes the place of when the quest is accepted there;
    * `cloak` is the Spell4 it is under while it follows, or nothing;
    * `marker` is the unit that marks the place of the step to do now, for that player, or nothing;
    * `joined` lists what it does when it joins its player at the giver, each `at_ms` after that and one of the acts
      below;
    * a `stop` per step of the quest that has something to do: `objective_id`, `approach_m` (how near its place, the
      step's first marker, the player has to come), `does`, and `reach_m` where coming that near does the step (one the
      server's general rules do not do; the step is then one of `BezgelorWorld.Scripts.QuestCompanions`' objectives).

  An entry of `does` comes `at_ms` after what its `on` names:

    * `approach`: the player comes within `approach_m` (a line can be left out for one who is in the step's
      holdout by then);
    * `idle`: the same, but nothing is done when the player has begun the step by then;
    * `away`: the player leaves again while the companion works there, by `away_m/0` more than `approach_m`;
    * `begun`: the step's holdout starts (`BezgelorData.QuestHoldouts`), or the player comes into it while it runs (what
      is still to come can be left out once it is over or the player is out of it);
    * `done`: the step is done.

  It is one of `say` (a LocalizedText; with `scientist`, the line a Scientist hears in its place), `go` (it shows itself,
  goes to that point and stays, turned to `look`), `uncloak`, or `follow` (it cloaks and goes with the player again).
  """

  alias BezgelorData.Store

  @file_name "designed_quest_companions.json"
  @away_m 15.0

  @type place :: {float(), float(), float()}
  @type act ::
          {:say, pos_integer(), pos_integer() | nil}
          | {:go, place(), place()}
          | :uncloak
          | :follow
  @type step :: %{
          on: :approach | :idle | :away | :begun | :done,
          at_ms: non_neg_integer(),
          act: act()
        }
  @type stop :: %{
          objective_id: pos_integer(),
          world: pos_integer(),
          position: place(),
          approach_m: float(),
          reach_m: float() | nil,
          does: [step()]
        }
  @type t :: %{
          quest_id: pos_integer(),
          name: String.t(),
          creature_id: pos_integer(),
          giver: pos_integer(),
          cloak: pos_integer() | nil,
          marker: pos_integer() | nil,
          world: pos_integer(),
          joined: [%{at_ms: non_neg_integer(), act: act()}],
          stops: [stop()],
          provenance: String.t(),
          basis: String.t()
        }

  @doc "Every companion."
  @spec all() :: [t()]
  def all do
    case :persistent_term.get({__MODULE__, :all}, nil) do
      nil ->
        all = load()
        # (nothing is kept while the client's tables are not loaded)
        if all != [], do: :persistent_term.put({__MODULE__, :all}, all)
        all

      all ->
        all
    end
  end

  @doc "The companions of a world's quests."
  @spec in_world(non_neg_integer()) :: [t()]
  def in_world(world_id), do: for(c <- all(), c.world == world_id, do: c)

  @doc "Is the step done by its player's coming to the companion's stop (`reach_m`)?"
  @spec reached?(pos_integer()) :: boolean()
  def reached?(objective_id),
    do:
      Enum.any?(all(), fn c ->
        Enum.any?(c.stops, &(&1.objective_id == objective_id and &1.reach_m != nil))
      end)

  @doc "How much farther than a stop's `approach_m` its player is away from it."
  def away_m, do: @away_m

  defp load do
    path = Path.join(:code.priv_dir(:bezgelor_data), "data/" <> @file_name)

    with {:ok, body} <- File.read(path),
         {:ok, %{"companions" => records}} <- Jason.decode(body) do
      records |> Enum.map(&companion/1) |> Enum.reject(&is_nil/1)
    else
      _ -> []
    end
  end

  # nil when the client's tables lack a step or its marker.
  defp companion(r) do
    stops = Enum.map(r["stops"], &stop/1)

    if Enum.all?(stops) do
      %{
        quest_id: r["quest_id"],
        name: r["name"],
        creature_id: r["creature_id"],
        giver: r["giver"],
        cloak: r["cloak"],
        marker: r["marker"],
        world: hd(stops).world,
        joined: for(s <- r["joined"] || [], do: %{at_ms: s["at_ms"], act: act(s)}),
        stops: stops,
        provenance: r["provenance"],
        basis: r["basis"]
      }
    end
  end

  defp stop(%{"objective_id" => id} = r) do
    with {:ok, objective} <- Store.get(:quest_objectives, id),
         {:ok, marker} <- Store.get_world_location(objective.worldLocationsIdIndicator00) do
      %{
        objective_id: id,
        world: marker.worldId,
        position: place([marker.position0, marker.position1, marker.position2]),
        approach_m: (r["approach_m"] || 0) / 1,
        reach_m: r["reach_m"] && r["reach_m"] / 1,
        does:
          for(s <- r["does"] || [], do: %{on: on(s["on"]), at_ms: s["at_ms"] || 0, act: act(s)})
      }
    else
      _ -> nil
    end
  end

  defp on("approach"), do: :approach
  defp on("idle"), do: :idle
  defp on("away"), do: :away
  defp on("begun"), do: :begun
  defp on("done"), do: :done

  defp act(%{"say" => text} = s), do: {:say, text, s["scientist"]}
  defp act(%{"go" => to, "look" => look}), do: {:go, place(to), place(look)}
  defp act(%{"uncloak" => true}), do: :uncloak
  defp act(%{"follow" => true}), do: :follow

  defp place([x, y, z]), do: {x / 1, y / 1, z / 1}
end
