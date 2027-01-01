defmodule BezgelorWorld.Scripts.MegadroidIcecave do
  @moduledoc """
  The way into and out of the Locus of the Megadroid (WorldZone 2446, under the Blasted Fields of Whitevale, world 51;
  GitHub #379).

  The cave lies 220 m under the snow and no tunnel leads there. Two captured units named "Conspicuous Hole" (Creature2
  46654, "PE398 - Entrance", with the client's spell for a plain use) stand at its two ends: one on the surface, one at
  the cave's near end. No table joins them, so a use of one puts the player at the client's marker beside the other:

    * in: WorldLocation2 38295, in the cave, 14 m from the hole there;
    * out: WorldLocation2 37966, on the surface, 6 m from the hole there.

  That the holes are joined is derived from their places and name; which marker each leads to is a guess
  (docs/design/designed-values.md, "Icecave of the Megadroid").
  """
  use BezgelorWorld.Script, creature: [46_654]

  @inside 38_295
  @outside 37_966
  # Between the two holes: the one outside stands at -959, the one in the cave at -1180.
  @between -1_070.0

  @doc "Where a use of the hole at `position` leads (WorldLocation2)."
  def leads_to({_x, y, _z}), do: if(y > @between, do: @inside, else: @outside)

  @impl true
  def on_activate(%{guid: guid}, %{position: position}, kind, _ctx)
      when kind in [:plain, :activate],
      do: [{:teleport, guid, {:world_location, leads_to(position)}}]

  def on_activate(_player, _unit, _kind, _ctx), do: :ok
end

defmodule BezgelorWorld.Scripts.MegadroidIcecave.Event do
  @moduledoc """
  The course of Icecave of the Megadroid (public event 398, Whitevale; GitHub #379). No capture or recording of the event
  is known. docs/design/designed-values.md ("Icecave of the Megadroid") lists what is derived and what is ours.

  **What the client's tables give**: the objectives with their texts, counts and units; the three votes ("Question The
  First" to "Question The Third", 60 s each) and the Megadroid's lines; that the Weak Spots are seen only while their
  objective is active; the two Creature2 rows of the Grand Poohbot: 46663, whom a capture of the cave has at the marker of
  "Speak with the Grand Poohbot" (WorldLocation2 38252) and whom the client lets nobody attack (flags bit 0), and 47119,
  who hates players. The cultists, the generator and the Megadroid's voice stand where the capture had them.

  **What is ours**: the order of the steps (the definition's `sequence`), the pace, and that

    * every answer counts. No table says which one is right, and the lines the Megadroid has for an answer all find fault;
    * the Weak Spots stand on the client's own markers in the cave. There are eight for fifteen Weak Spots, so a destroyed
      one is replaced after a few seconds while more are wanted;
    * the Poohbot to dismantle takes the place of the one who preaches, who is back after the fight.
  """
  use BezgelorWorld.Script, public_event: 398

  alias BezgelorWorld.PublicEvent
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Zone.PublicEvents

  @event 398
  @queries 1638
  @weak_spots 1644
  @dismantle 1647

  # The Megadroid's voice (an unseen unit), the Grand Poohbot who preaches, the one who fights, and a Weak Spot.
  @megadroid 47_074
  @preacher 46_663
  @poohbot 47_119
  @weak_spot 46_741

  # "I AM THE MEGADROID. PAY HEED, AND ANSWER MY QUERIES.", "ALL MUST ANSWER, FOR ALL ARE AS ONE ..."
  @opening 428_138
  @all_must_answer 428_139
  # "FREEBOTS! THE MEGADROID COMMANDS YOU TO DESTROY!", "FILE NOT FOUND. MEGADROID... SHUTTING... DOWN..."
  @destroy 431_488
  @shutting_down 431_651
  # "No one can defeat the Grand Poohbot!"
  @nobody_can 432_151

  # The votes in the order of their titles, the line that asks each, and what the Megadroid says to an answer.
  @questions [
    %{vote: 39, line: 428_216, reply: 428_182},
    %{vote: 40, line: 428_217, reply: 431_184},
    %{vote: 41, line: 428_218, reply: 431_185}
  ]

  # The markers (WorldLocation2) on the cave's floor that no row names, inside the area of the Weak Spots' objective.
  @places [38_052, 38_084, 38_085, 38_094, 38_095, 38_097, 38_098, 38_102]
  # Where the preacher stands, and his level (his rows' least; the fighter's row goes up to 99).
  @pulpit 38_252
  @poohbot_level 25

  # Designed: the time between two lines, and how often the units of a step are looked after.
  @pause_ms 5_000
  @watch_ms 5_000
  # Until the players' clients have the Poohbot who speaks.
  @arrival_ms 1_000

  @doc "The votes, in their order."
  def votes, do: Enum.map(@questions, & &1.vote)

  @doc "The markers (WorldLocation2) where Weak Spots stand."
  def places, do: @places

  @impl true
  def on_load(_ctx), do: {[], %{seen: %{}}}

  # (A won event leaves the Poohbot's body where it fell.)
  @impl true
  def on_public_event_status(status, _ctx) when status in [:active, :success], do: :ok

  def on_public_event_status(_result, _ctx),
    do: [{:despawn, {:spawned, :weak_spots}}, {:despawn, {:spawned, :poohbot}}]

  @impl true
  def on_objective_status(_objective, _count, ctx) do
    s = state(ctx)
    now = Map.new(objectives(ctx), fn {id, o} -> {id, o.status} end)
    changed = for {id, status} <- now, status != s.seen[id], do: {id, status}

    {Enum.flat_map(changed, fn {id, status} -> moment(id, status, ctx) end), %{s | seen: now}}
  end

  defp moment(@queries, :active, _ctx) do
    [first | _] = @questions

    [
      yell(@megadroid, @opening),
      {:timer, {:line, @megadroid, @all_must_answer}, @pause_ms},
      {:timer, :question, 2 * @pause_ms, first}
    ]
  end

  # (the order to destroy comes after what the Megadroid says to the last answer)
  defp moment(@weak_spots, :active, ctx) do
    weak_spots(ctx) ++
      [
        {:timer, {:line, @megadroid, @destroy}, @pause_ms},
        {:timer, :watch, @watch_ms}
      ]
  end

  defp moment(@weak_spots, :succeeded, _ctx) do
    [
      {:despawn, {:alive, {:spawned, :weak_spots}}},
      yell(@megadroid, @shutting_down)
    ]
  end

  defp moment(@dismantle, :active, ctx),
    do:
      poohbot(ctx) ++
        [{:timer, {:line, @poohbot, @nobody_can}, @arrival_ms}, {:timer, :watch, @watch_ms}]

  defp moment(_objective, _status, _ctx), do: []

  # -- the questions --

  @impl true
  def on_vote_finished(vote, _winner, _ctx) do
    case Enum.drop_while(@questions, &(&1.vote != vote)) do
      [%{reply: reply} | rest] ->
        [yell(@megadroid, reply)] ++
          for(next <- Enum.take(rest, 1), do: {:timer, :question, @pause_ms, next}) ++
          [{:public_event, :advance, @event, @queries, 1}]

      [] ->
        :ok
    end
  end

  # -- timers --

  @impl true
  def on_timer({:line, creature_id, line}, _data, _ctx), do: [yell(creature_id, line)]

  def on_timer(:question, %{vote: vote, line: line}, _ctx),
    do: [yell(@megadroid, line), {:public_event, :vote, @event, {vote, 0}}]

  def on_timer(:watch, _data, ctx) do
    again = [{:timer, :watch, @watch_ms}]

    cond do
      active?(ctx, @weak_spots) -> weak_spots(ctx) ++ again
      active?(ctx, @dismantle) -> poohbot(ctx) ++ again
      true -> :ok
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok

  # -- the Weak Spots --

  # One on each free marker, no more than are still wanted. They fight nobody: no table gives them a spell.
  defp weak_spots(ctx) do
    standing = for c <- Context.creatures(ctx, @weak_spot), do: c.position
    objective = objectives(ctx)[@weak_spots]
    wanted = PublicEvent.required(objective) - objective.count

    free =
      for id <- @places,
          at = place(id),
          not Enum.any?(standing, &(Context.distance(&1, at) < 2.0)),
          do: at

    case Enum.take(free, max(wanted - length(standing), 0)) do
      [] ->
        []

      places ->
        opts = %{tag: :weak_spots, keep_height: true, loot: false}

        for(at <- places, do: {:spawn, @weak_spot, at, opts}) ++
          [{:set_flags, {:spawned, :weak_spots}, %{passive: true, stationary: true}}]
    end
  end

  # -- the Grand Poohbot --

  # The one to fight stands where the preacher stood, and the preacher is gone as long as the fight lasts.
  defp poohbot(ctx) do
    comes =
      if Context.creatures(ctx, @poohbot) == [] do
        opts = %{tag: :poohbot, level: @poohbot_level, keep_height: true}
        [{:spawn, @poohbot, place(@pulpit), opts}]
      else
        []
      end

    case Context.creatures(ctx, @preacher) do
      [] -> comes
      _ -> [{:leave, {:creature_id, @preacher}} | comes]
    end
  end

  # -- what both need --

  defp place(id) do
    {:ok, w} = BezgelorData.get_world_location(id)
    {w.position0 / 1, w.position1 / 1, w.position2 / 1}
  end

  defp active?(ctx, objective), do: match?(%{status: :active}, objectives(ctx)[objective])

  defp objectives(ctx) do
    case PublicEvents.get(ctx.z).events[@event] do
      %{objectives: objectives} -> objectives
      _ -> %{}
    end
  end

  defp yell(creature_id, line), do: {:yell, {:creature_id, creature_id}, {:line, line}}
end
