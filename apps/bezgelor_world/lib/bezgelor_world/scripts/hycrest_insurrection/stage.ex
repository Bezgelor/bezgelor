defmodule BezgelorWorld.Scripts.HycrestInsurrection.Stage do
  @moduledoc """
  The stages of the Hycrest Insurrection as data: `routes.stages` of `hycrest-insurrection.json` (written by
  `tools/research/hycrest_insurrection.py`), one entry per sub-event (418 intro, 420-434, 445 regroup). The director
  (`Scripts.HycrestInsurrection`) hears what happens in the event and asks this module which triggers fire and what
  they do. Pure: nothing here touches the zone.

  A stage is

      {"name": "...", "triggers": [trigger], "hazards": {id => hazard}}

  A **trigger** is `{"id": "t1", "on": "<condition>", "do": [verb], ...}`. It fires once (`"repeat": true` lets it fire
  every time). Conditions (`on`):

    * `"start"` - the sub-event began
    * `"active:1731"`, `"done:1731"`, `"failed:1731"`, `"count:1768:3"` - an objective became active, succeeded,
      failed, or reached that count; `"retry:1758"` - its time ran out with something counted, and it starts again (the event
      definition's `retry`)
    * `"cleared:guards"` - every creature spawned into the group `guards` is down; `"fell:guards"` - one of them died
    * `"killed:23503"` - a creature of that Creature2 id died (with `"times": 3`: the third)
    * `"scanned:48434"` - a Securitybot's scan found a creature of that id (`SecurityClearance`)
    * `"activated:48056"` - a player activated a creature of that id (`"needs": "carrying"` only while that player
      carries something, `"sets": "carrying"` / `"clears": "carrying"` change it, `"despawn": true` removes the unit,
      `"returns_ms": 30000` puts a unit like it back at its place after that time, `"window": {"need": 4, "ms": 11000}`
      fires only when `need` different units were activated within `ms`; `"after_stage": true` lets it fire once the
      stage is done as well, for a unit that `stays`; `"after": "guards"` only once that group is down; `"reach": 5.0`, for a unit the client offers no press for: a player
      who has come within that many metres has activated it)
    * `"timer:name"` - a timer the stage set
    * `"walked:id"` - a walker reached the end of its path
    * `"signal:name"` - the director or a boss reported something

  **Verbs** (`do`), each a map with one verb key:

    * `{"spawn": id | [ids], "wl": 13106, "dx": 0, "dz": 0, "ring": 6, "n": 2, "at": [x, y, z], "group": "guards",
       "aggro": true, "faction": 1452, "yaw": 90, "hp": 12000, "scale": 0.08, "passive": true, "stationary": true,
       "invulnerable": true}` - creatures at a WorldLocation2 anchor (plus offsets, on a ring of `n`) or a position;
      `"pitch": 22.2` tips it (degrees, as `yaw`);
      `"stays": true` leaves the group standing when the stage is done (a door out of a basement);
      `"keep_height": true` keeps it at its height (on a wall, in the air), where a unit is else set down on the terrain;
      `"type": 11` sends it as a Platform, whose model players can stand on;
      `"prop": 1234` has it stand for that prop of the client's own map, which the client then draws as the unit (the desk itself is
      the control): a map prop's id, or for a prop inside a building `(its id in the layout << 32) | the building's id on the map`;
      `"rail": 4508` (with `"type": 11`) has it run that spline of the client's, once, and `"aboard": "lead"` puts the creatures on
      the one unit of such a group, their positions (`spots`) and `yaw` relative to it (forward is -z);
      `"patrol": [[x, y, z], ...]` has the group walk that way back and forth;
      `"spots": [[x, y, z], ...]` puts one creature at each position instead (the ids take equal shares, in order)
      `"ride": 17722` has it stand on that parked platform at the given place of its deck, carried along when it flies (the Caretaker and
      Dawson on the drop ship)
    * `{"leave": "family", "ms": 4000}` - the group is gone after that time, also when the stage ends before
    * `{"despawn": "guards"}`, `{"kill": "guards"}`, `{"flags": "guards", "set": {...}}`, `{"faction": "guards", "to": 1452}`
    * `{"engage": "boss"}` - a group that stood by (`passive`, `stationary`, `invulnerable`) attacks the nearest player
    * `{"advance": 1768, "n": 1, "event": 419}`, `{"activate": 1768}`, `{"fail": 1768}`, `{"finish": "success"}`
    * `{"timer": "name", "ms": 5000}`, `{"cancel": "name"}`
    * `{"say": "text", "by": 17778}`, `{"yell": "text", "by": 17778}`; a number for the text is a line of the client's
      texts (`{:line, id}`: shown in the client's language, with its voice-over)
    * `{"talking_head": 534606, "by": 56685, "ms": 8000}` - a communicator line of the client's texts to every player,
      with that creature's portrait
    * `{"line": 458086, "by": 17778, "ms": 500, "head": true}` - a line of the client's texts (`...Council`);
      with `"after_stage": true` it is said although the stage has ended meanwhile
    * `{"walk": "family", "path": [{"wl": 24803, "dx": 4} | [x, y, z]], "speed": 4.0, "wait": 30, "id": "escort"}`
      (a list of positions in the path is one stretch, walked without a stop; with `"wait"` the group stops at the end of
      each until a player is that near)
    * `{"cast": "guards", "spell": 1234, "target": "players" | "self" | "random"}`
    * `{"hazard": "rocks", "on": true}` - a ground telegraph that falls on random players while it is on (its definition's
      `caster` is the unit that casts it, `turned` has it look in any direction)
    * `{"halt": "lead"}` - a unit spawned with `rail` stops where it is
    * `{"visual": "blast", "effect": 912}` - the group's units play that VisualEffect
    * `{"hurt": "players", "amount": 100}`, `{"push": "players", "wl": 38945}`, `{"push": "actor", "wl": 49634}`
      (the player that triggered it), `{"signal": "name"}` (to this stage's triggers;
      a list of names: one of them at random)
    * `{"signal": "farmhouse", "in_turn": "attack"}` - the signal `farmhouse_1` if it is the stage's first `attack`, `farmhouse_2`
      for the second and so on: what comes goes by the order, not by the place
    * `{"aura": "players" | "actor", "spell": 1234}`, `{"unaura": "players", "spell": 1234}`
    * `{"dismount": 48438}` - whoever rides that vehicle gets off
    * `{"stand_state": 17722, "state": 4}` - a StandState for the units of that creature (the drop ship's door)
    * `{"launch": 17722}` - a parked platform of that creature sets off along its spline (the drop ship)
    * `{"log": "text"}`

  Group names are global to the stage; their tag is the name as an atom.
  """

  alias BezgelorData.Instances

  @world 1149

  @doc "The routes of the instance data."
  def routes, do: (Instances.for_world(@world) || %{})["routes"] || %{}

  @doc "A stage's data (the event id as an integer), or nil."
  def stage(event), do: get_in(routes(), ["stages", to_string(event)])

  @doc "A WorldLocation2 anchor of the instance data as a position."
  def anchor(wl) do
    case anchors()[wl] do
      nil -> nil
      [x, y, z] -> {x / 1, y / 1, z / 1}
    end
  end

  defp anchors do
    case Instances.for_world(@world) do
      %{"anchors" => list} -> Map.new(list, &{&1["world_location_id"], &1["position"]})
      _ -> %{}
    end
  end

  @doc "The tag of a group name."
  def tag(group), do: String.to_atom("hy_" <> to_string(group))

  @doc "A position written as coordinates (`[x, y, z]`), an anchor with offsets (`%{\"wl\" => id, \"dx\" => 1, \"dz\" => 2}`) or an anchor (its id)."
  def position([x, y, z]) when is_number(x) and is_number(y) and is_number(z), do: {x / 1, y / 1, z / 1}

  def position(%{"wl" => wl} = p) do
    {ax, ay, az} = anchor(wl) || raise ArgumentError, "no anchor #{wl}"
    {ax + Map.get(p, "dx", 0), ay + Map.get(p, "dy", 0), az + Map.get(p, "dz", 0)}
  end

  def position(wl) when is_integer(wl), do: anchor(wl) || raise(ArgumentError, "no anchor #{wl}")

  @doc "One stretch of a walker's path as positions: a list of positions, or the one position it is."
  def stretch([[_ | _] | _] = points), do: Enum.map(points, &position/1)
  def stretch(point), do: [position(point)]

  @doc "Where a spawn verb puts its creatures: a list of positions (one per creature)."
  def positions(%{"spots" => spots}), do: Enum.map(spots, &position/1)

  def positions(%{} = v) do
    ids = v |> ids() |> length()
    n = Map.get(v, "n", 1) * ids
    {cx, cy, cz} = center(v)
    ring = Map.get(v, "ring")

    for i <- 0..(n - 1) do
      if ring && n > 1 do
        a = 2 * :math.pi() * i / n + :math.pi() * Map.get(v, "yaw", 0) / 180
        {Float.round(cx + ring * :math.cos(a), 2), cy, Float.round(cz + ring * :math.sin(a), 2)}
      else
        {cx, cy, cz}
      end
    end
  end

  defp center(%{"at" => [x, y, z]}), do: {x / 1, y / 1, z / 1}

  defp center(%{"wl" => wl} = v) do
    {x, y, z} = anchor(wl) || raise ArgumentError, "no anchor #{wl}"
    {x + Map.get(v, "dx", 0), y + Map.get(v, "dy", 0), z + Map.get(v, "dz", 0)}
  end

  @doc "The Creature2 ids of a spawn verb."
  def ids(%{"spawn" => ids}) when is_list(ids), do: ids
  def ids(%{"spawn" => id}), do: [id]

  @doc "The spawn verb of a stage that puts a creature of `creature_id` out, for one more of it at `position`; or nil."
  def respawn(event, creature_id, {x, y, z}) do
    verbs = for t <- (stage(event) || %{})["triggers"] || [], v <- t["do"] || [], v["spawn"] != nil, do: v

    with %{} = v <- Enum.find(verbs, &(creature_id in ids(&1))) do
      v
      |> Map.drop(["spots", "wl", "dx", "dy", "dz", "ring", "n"])
      |> Map.merge(%{"spawn" => creature_id, "at" => [x, y, z]})
    end
  end

  @doc "The triggers of a stage that a condition fires (`cond` is the condition as a string)."
  def matching(event, cond) do
    case stage(event) do
      %{"triggers" => triggers} -> Enum.filter(triggers, &(&1["on"] == cond))
      _ -> []
    end
  end

  @doc "Every group name a stage spawns into."
  def groups(event) do
    case stage(event) do
      %{"triggers" => triggers} ->
        for t <- triggers, v <- t["do"] || [], g = v["group"], v["spawn"] != nil, uniq: true, do: g

      _ ->
        []
    end
  end

  @doc "The groups that stay when their stage is done (`stays` of the spawn verb)."
  def staying_groups(event) do
    for t <- (stage(event) || %{})["triggers"] || [], v <- t["do"] || [], v["stays"] == true, uniq: true, do: v["group"]
  end

  @doc "The `kill` condition ids of a stage (Creature2 ids whose death can fire a trigger)."
  def kill_ids(event) do
    case stage(event) do
      %{"triggers" => triggers} ->
        for t <- triggers, "killed:" <> id <- [t["on"]], uniq: true, do: String.to_integer(id)

      _ ->
        []
    end
  end

  @doc "The hazard definitions of a stage."
  def hazards(event), do: (stage(event) || %{})["hazards"] || %{}

  @doc "The Creature2 ids of every `activated:` trigger of a stage."
  def activation_ids(event) do
    case stage(event) do
      %{"triggers" => triggers} -> for t <- triggers, "activated:" <> id <- [t["on"]], uniq: true, do: String.to_integer(id)
      _ -> []
    end
  end

  @doc "The `activated:` triggers of a stage that coming near is enough for (`reach`), each with its Creature2 id."
  def reach_triggers(event) do
    for %{"reach" => _, "on" => "activated:" <> id} = t <- (stage(event) || %{})["triggers"] || [], do: {String.to_integer(id), t}
  end

  @doc "The length of a way from its first position to its last."
  def way_length(way), do: way |> Enum.zip(tl(way)) |> Enum.map(fn {a, b} -> gap(a, b) end) |> Enum.sum()

  @doc "The positions after the first of `way`, ending `short` metres before its end (at its start if it is not that long)."
  def short_of([_ | points], short) when short <= 0, do: points

  def short_of(way, short) do
    case Enum.reverse(way) do
      [b, a | before] ->
        length = gap(a, b)

        cond do
          length > short -> tl(Enum.reverse([between(b, a, short / length), a | before]))
          before == [] -> [a]
          true -> short_of(Enum.reverse([a | before]), short - length)
        end

      [only] ->
        [only]
    end
  end

  defp gap({x1, y1, z1}, {x2, y2, z2}), do: :math.sqrt((x1 - x2) ** 2 + (y1 - y2) ** 2 + (z1 - z2) ** 2)
  defp between({x1, y1, z1}, {x2, y2, z2}, share), do: {x1 + (x2 - x1) * share, y1 + (y2 - y1) * share, z1 + (z2 - z1) * share}

  @doc "The seconds a walker needs for `distance` at `speed` (a little more, so that it has arrived)."
  def walk_ms(distance, speed), do: trunc(distance / max(speed, 0.5) * 1000) + 400
end
