defmodule BezgelorWorld.Scripts.AssaultOnKelVoreth do
  @moduledoc """
  The Assault on Kel Voreth (public event 203, Southern Auroria, the Ruins of Kel Voreth, world 22; GitHub #369): how it
  starts, and how its guide leaves. The event itself is `BezgelorWorld.Scripts.AssaultOnKelVoreth.Event`.

  Toric Antevian (Creature2 30755) stands in the staging ground and carries the client's own window "Begin Assault on
  Kel Voreth" (Spell4 42454, ClientSideInteraction 576). A yes starts the event. A yes while it runs (two players had the
  window open) starts nothing: he says that the siege has begun. Between two starts lie at least 30 minutes (designed),
  won or lost; a yes before that tells the player how long it is still. One that everybody left before the players had
  completed a step can begin again at once.

  A Warbot Part is an item in the bags for as long as it is carried (`Event`). Who comes into the map with one left over
  (the server went down with it) has it taken.
  """
  use BezgelorWorld.Script, map: 22

  alias __MODULE__.Event
  alias BezgelorProtocol.Packets.World.Chat.ServerChat
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Zone.PublicEvents

  @event 203
  @toric 30_755
  @begin_assault 42_454
  # Designed: the least time from one start to the next.
  @rest_ms 1_800_000
  # "This siege has only just begun."
  @under_way 264_779
  # How long he stays beside the fallen Warherald (designed), and the metres that tell him from the Toric of the camp.
  @leaves_ms 20_000
  @on_its_place 2.0

  @doc "The public event."
  def event, do: @event

  @doc "Toric Antevian, who starts the event and leads it."
  def toric, do: @toric

  @doc "The spell of his yes/no window."
  def begin_assault, do: @begin_assault

  @doc "The minutes until a player may begin it again (0: now), `begun_at` being the last start (nil: none)."
  def minutes_left(nil, _now), do: 0
  def minutes_left(begun_at, now), do: max(ceil((begun_at + @rest_ms - now) / 60_000), 0)

  @doc "Is the event running in this zone?"
  def running?(ctx), do: Map.has_key?(PublicEvents.get(ctx.z).events, @event)

  @impl true
  def on_load(_ctx), do: {[], %{begun_at: nil, stepped: false}}

  @impl true
  def on_interaction_answer(guid, @begin_assault, :succeeded, ctx) do
    s = state(ctx)
    minutes = minutes_left(s.begun_at, now(ctx))

    cond do
      running?(ctx) ->
        for toric <- camp_toric(ctx), do: {:say, toric, {:line, @under_way}}

      minutes > 0 ->
        [{:packet, guid, ServerChat.system(resting(minutes))}]

      true ->
        {[{:public_event, :start, @event, {:by, guid}}],
         %{s | begun_at: now(ctx), stepped: false}}
    end
  end

  def on_interaction_answer(_guid, _spell4_id, _answer, _ctx), do: :ok

  defp resting(1), do: "The assault on Kel Voreth can begin again in a minute."
  defp resting(n), do: "The assault on Kel Voreth can begin again in #{n} minutes."

  # (Asked once the client has named its zone, so that it knows its bags. The aura tells a carrier of the running event.)
  @impl true
  def on_enter_zone(%{guid: guid}, _world_zone_id, ctx) do
    carrier? = running?(ctx) and Context.has_aura?(ctx, guid, Event.carrying())

    # (bags that cannot be read may hold one: taking what is not there does nothing)
    if not carrier? and Context.item_count(ctx, guid, Event.part_item()) != 0,
      do: [{:take_item, guid, Event.part_item(), 1}],
      else: :ok
  end

  # Whether the players have completed a step. The steps that end when Toric reaches a rally point run without them.
  @impl true
  def on_public_event_objective(@event, objective, :succeeded, _count, ctx) do
    if is_map_key(Event.rally(), objective), do: :ok, else: {[], %{state(ctx) | stepped: true}}
  end

  def on_public_event_objective(_event, _objective, _status, _count, _ctx), do: :ok

  # The guide who walked is a copy (`Event`); the camp's own Toric never left. The copy of a won assault is left standing
  # by its script, and goes a little later. (A lost or an abandoned one takes him along at once.)
  @impl true
  def on_public_event_finish(@event, :success, ctx) do
    case walkers(ctx) do
      [] -> :ok
      guids -> [{:timer, {:toric_leaves, guids}, @leaves_ms}]
    end
  end

  # (Everybody left. If the players had not completed a step, nobody is kept waiting for it.)
  def on_public_event_finish(@event, :reset, ctx) do
    s = state(ctx)
    if s.stepped, do: :ok, else: {[], %{s | begun_at: nil}}
  end

  def on_public_event_finish(_event, _result, _ctx), do: :ok

  @impl true
  def on_timer({:toric_leaves, guids}, _data, _ctx), do: [{:despawn, guids}]
  def on_timer(_name, _data, _ctx), do: :ok

  defp walkers(ctx) do
    {cx, _, cz} = Event.camp()

    for %{position: {x, _, z}} = t <- Context.creatures(ctx, @toric),
        abs(x - cx) > @on_its_place or abs(z - cz) > @on_its_place,
        do: t.guid
  end

  # Who opened the window: the camp's own Toric, there before the copy that sets out from the same spot.
  defp camp_toric(ctx) do
    {cx, _, cz} = Event.camp()

    for(
      %{position: {x, _, z}, guid: guid} <- Context.creatures(ctx, @toric),
      abs(x - cx) <= @on_its_place and abs(z - cz) <= @on_its_place,
      do: guid
    )
    |> Enum.sort()
    |> Enum.take(1)
  end
end

defmodule BezgelorWorld.Scripts.AssaultOnKelVoreth.Event do
  @moduledoc """
  The course of the Assault on Kel Voreth (public event 203; GitHub #369). **Our own design**: no capture and no
  recording of this event is known to us. docs/design/designed-values.md ("The Assault on Kel Voreth") lists every value.

  **What the client's tables give**: the 21 objectives with their texts, counts and places; the 45 minutes; the units each
  one names; Toric's lines; the routes he and the four Destroyers walk (Spline2 9055, 9128, 9135, 9232, 9279 to 9281; 9208,
  9209, 9210 and 9212); the aura of a player who carries a Warbot Part (Spell4 39465) and that the depositories look for
  it; the Destroyers' beam (35034); the health of the two last bosses (Creature2OverrideProperties). The troops, the Chain
  Bases, Gorgesh and Rash 'Lola, the cages and the parts stand where a capture of the zone had them.

  **What is ours**: the order of the steps, who says what when, the pace, and that

    * a **copy** of Toric walks, so the one in the staging ground stays for his quests. He walks by the clock and waits
      for nobody: no enemy fights him, no player can hold him up. Should he be gone, the watch (every 5 s) sets him
      down at the last point he reached;
    * Gorgesh, Rash 'Lola and the Chain Bases, who are friends to all for the rest of the day, are enemies while their
      step runs, and are what they were as soon as it is done or the event ends. They attack only who attacks them, so a
      passer-by is left alone;
    * a press of a Warbot Part gives the player the item "Warbot Part" (17390, one at a time) and the aura of who carries
      it (39465, which holds only with the item), and the part is back for that player a minute later. The client offers a
      depository only under that aura, and a second part to nobody who has the item; `refuses_use?/3` says the same.
      The depository, a fall, leaving the ruins and the end take the item back;
    * everybody in the ruins sees the event, but only who does something for it takes part (the definition's `takes_part`):
      a passer-by neither keeps it going nor is paid;
    * a depository's Destroyer stands beside it once it has its parts. With all four they walk to the monument and fire
      at it (for the look: nobody is hurt), and it burns;
    * Argratha and Mal'Aroth come when their steps open, and again if they are gone while the step still waits.

  Every step moves on by the event's own objectives, read afresh whenever one changes and by the watch: nothing here has to
  happen for the next step to come except Toric's arrival at a rally point and the monument's fall, and both run on timers
  that the watch sets going again.
  """
  use BezgelorWorld.Script, public_event: 203

  alias BezgelorData.Store
  alias BezgelorProtocol.Packets.World.ServerItemError
  alias BezgelorWorld.PublicEvent.Definitions
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Zone.PublicEvents

  @event 203
  @toric 30_755
  # Where he stands in the staging ground (captured).
  @camp {-970.4176, -853.6075, -776.5148}

  @voreth 1112
  @friend_to_all 219
  @boss_level 22

  # Designed: a jog a player keeps up with, the watch, the time between two lines, and how long a part stays gone.
  @pace 5.0
  @watch_ms 5_000
  @line_gap_ms 6_000
  @part_back_ms 60_000
  # A walker this late at its next point has lost its timer.
  @late_ms 5_000

  # -- the steps (PublicEventObjective ids; their order is the definition's sequence) --
  @chain_bases 683
  @kennel_troops 686
  @monument 723
  @cages 733

  # What the script does for a step:
  #   * `rally`: the "Toric is moving to ..." step that his arrival ends, with the place of the objective after it;
  #   * `legs`: where the opening step sends him along the client's routes (`{spline, :all}`, or from-to by node);
  #   * `opens`, `done`: what he says when it opens and when it is done;
  #   * `turns`: the units who are friends to all and are fought in this step;
  #   * `depot`: its depository, its Destroyer and the way that takes to the monument;
  #   * `boss`: one of the two last bosses, at the objective's marker, and what it turns to.
  @plan %{
    1434 => %{rally: {-577.24, -842.51, -747.51}, legs: [{9055, 1, 70}], opens: [264_962]},
    703 => %{done: [263_730, 263_732]},
    @chain_bases => %{turns: [30_803]},
    689 => %{
      turns: [30_394, 30_433],
      legs: [{9055, 71, 88}],
      opens: [264_228],
      done: [264_777, 264_779, 264_780]
    },
    1435 => %{rally: {-949.87, -841.96, -564.41}, legs: [{9128, :all}, {9135, :all}]},
    731 => %{done: [267_642]},
    704 => %{
      depot: %{creature: 31_150, at: {-799.98, -841.96, -703.26}, destroyer: 31_305, route: 9208}
    },
    705 => %{
      depot: %{creature: 31_158, at: {-729.58, -842.09, -606.35}, destroyer: 31_306, route: 9209}
    },
    706 => %{
      depot: %{creature: 31_159, at: {-966.92, -841.56, -588.93}, destroyer: 31_307, route: 9212}
    },
    707 => %{
      depot: %{creature: 31_160, at: {-943.0, -841.84, -500.66}, destroyer: 31_308, route: 9210}
    },
    @monument => %{done: [273_624]},
    1436 => %{rally: {-1181.76, -875.96, -351.86}, legs: [{9232, :all}]},
    735 => %{done: [274_344, 274_348, 277_982]},
    734 => %{
      boss: %{
        creature: 30_434,
        at: {-1225.95, -881.09, -317.02},
        facing: {-1187.49, -875.85, -347.4}
      },
      legs: [{9279, :all}],
      opens: [278_042],
      done: [278_443, 278_444, 278_449]
    },
    1437 => %{rally: {-1042.92, -822.46, -254.55}, legs: [{9280, :all}]},
    737 => %{done: [279_169]},
    738 => %{
      boss: %{
        creature: 30_436,
        at: {-1038.5, -822.34, -159.65},
        facing: {-1043.87, -822.45, -250.12}
      },
      legs: [{9281, :all}],
      opens: [279_170]
    }
  }
  @rally for {id, %{rally: at}} <- @plan, into: %{}, do: {id, at}
  @legs for {id, %{legs: legs}} <- @plan, into: %{}, do: {id, legs}
  @opens for {id, %{opens: lines}} <- @plan, into: %{}, do: {id, lines}
  @done for {id, %{done: lines}} <- @plan, into: %{}, do: {id, lines}
  @turned for {id, %{turns: creatures}} <- @plan, into: %{}, do: {id, creatures}
  @depots for {id, %{depot: depot}} <- @plan, into: %{}, do: {id, depot}
  @bosses for {id, %{boss: boss}} <- @plan, into: %{}, do: {id, boss}

  # What he says on the way: the routes' own event nodes (`{spline, ordinal}`).
  @on_the_way %{{9055, 32} => 263_729, {9055, 87} => 265_005, {9128, 47} => 267_638}
  # "We must ensure those caged beasts have been set free.": the troops are dead and the beasts still chained.
  @beasts_left 264_226

  # -- the parts, the Destroyers and the cages --
  @part 31_142
  # Item2 "Warbot Part": the client's four depots (PublicEventDepot 8 to 11) take it.
  @part_item 17_390
  @carrying 39_465
  @depot_ids @depots |> Map.keys() |> Enum.sort()
  @depot_of for {id, %{creature: creature}} <- @depots, into: %{}, do: {creature, id}
  @cage 31_496

  @beam 35_034
  @volleys 4
  @volley_ms 2_500
  # The monument falls at the latest this long after its step opened.
  @monument_ms 120_000
  # The beams' target, the captured "STATUE_ONE" (32252), and the fires that burn once the step is done (Creature2
  # visibility): the big one at the captured ground target (31375), one on the statue.
  @statue 32_252
  @flames [
    {31_406, {-859.2867, -831.8349, -595.7862}},
    {32_256, {-855.7685, -820.6237, -604.5756}}
  ]

  # -- for the tests and the docs --

  @doc "Where Toric stands in the staging ground."
  def camp, do: @camp

  @doc "The event's objectives in the order of its steps (the definition's sequence)."
  def steps, do: List.flatten(Definitions.get(@event).sequence)

  @doc "The step that ends when Toric reaches a rally point => that point."
  def rally, do: @rally

  @doc "The depositories by objective."
  def depots, do: @depots

  @doc "The two last bosses by objective."
  def bosses, do: @bosses

  @doc "The aura of a player with a Warbot Part in hand."
  def carrying, do: @carrying

  @doc "The Warbot Part."
  def part, do: @part

  @doc "The item of a player with a Warbot Part in hand."
  def part_item, do: @part_item

  @doc "The units who turn against the players for a step."
  def turned, do: @turned

  @doc "The pace of Toric and the Destroyers in metres per second (a test walks them faster)."
  def pace, do: Application.get_env(:bezgelor_world, :kel_voreth_assault_pace, @pace) / 1

  @doc """
  The points of the leg that step `objective` sends Toric along, `[{position, mark}]`: a mark is a line he says there, or
  the step he ends. A route ends up to 14 m short of its rally point, and he walks on to it, where the players are sent.
  """
  def leg(objective) do
    points = Enum.flat_map(Map.get(@legs, objective, []), &nodes/1)

    case Map.fetch(@rally, objective) do
      {:ok, at} -> points ++ [{at, {:arrived, objective}}]
      :error -> points
    end
  end

  @doc "The points a Destroyer walks from its depository to the monument, `[{position, nil}]`."
  def destroyer_way(objective) do
    case nodes({@depots[objective].route, :all}) do
      [] -> [{@depots[objective].at, nil}]
      points -> points
    end
  end

  # The nodes of a client route. The first and the last are its control points and repeat their neighbours.
  defp nodes({spline, :all}), do: nodes({spline, 1, :last})

  defp nodes({spline, from, to}) do
    case Store.get_spline(spline) do
      {:ok, %{nodes: [_, _, _ | _] = nodes}} ->
        to = if to == :last, do: length(nodes) - 2, else: to

        nodes
        |> Enum.slice(from..to//1)
        |> Enum.with_index(from)
        |> Enum.map(fn {n, i} ->
          line = Map.get(@on_the_way, {spline, i})
          {{n.position0 / 1, n.position1 / 1, n.position2 / 1}, line && {:line, line}}
        end)

      _ ->
        []
    end
  end

  # -- the script --

  @impl true
  def on_load(_ctx) do
    {[{:timer, :watch, @watch_ms}],
     %{
       # objective => the status the script has acted on, and when the monument's step opened
       seen: %{},
       monument_at: nil,
       # who walks: `:toric` and `{:destroyer, objective}` => %{at, path, due}
       walkers: %{},
       # step => the units turned for it
       turned: %{},
       # who was given a part and has it still, and everybody who was ever given one; the parts and the cages kept from
       # or for a player ({player, unit})
       carriers: MapSet.new(),
       given: MapSet.new(),
       parts: MapSet.new(),
       cages: MapSet.new(),
       won: false
     }}
  end

  @impl true
  def on_public_event_status(:success, ctx), do: {[], %{state(ctx) | won: true}}
  def on_public_event_status(_status, _ctx), do: :ok

  @impl true
  def on_objective_status(_objective, _count, ctx), do: follow(state(ctx), ctx)

  # What changed since the last look, in the order of the steps.
  defp follow(s, ctx) do
    now = statuses(ctx)
    changed = for id <- steps(), status = now[id], status != s.seen[id], do: {id, status}

    Enum.reduce(changed, {[], %{s | seen: Map.merge(s.seen, now)}}, fn {id, status},
                                                                       {actions, s} ->
      {more, s} = moment(id, status, s, ctx)
      {actions ++ more ++ lines(id, status, s), s}
    end)
  end

  defp statuses(ctx) do
    case PublicEvents.get(ctx.z).events[@event] do
      %{objectives: objectives} -> Map.new(objectives, fn {id, o} -> {id, o.status} end)
      _ -> %{}
    end
  end

  # -- the steps --

  defp moment(id, :active, s, ctx) when is_map_key(@turned, id) do
    {turn, s} = turn(id, s, ctx)
    {walk, s} = send_toric(id, s, ctx)
    {turn ++ walk, s}
  end

  defp moment(id, :active, s, _ctx) when is_map_key(@depots, id) do
    %{creature: creature, at: at} = @depots[id]
    {[{:spawn, creature, at, %{tag: :depots, faction: @friend_to_all, keep_height: true}}], s}
  end

  defp moment(@monument, :active, s, ctx) do
    {drop, s} = drop(s, ctx, s.given)

    {walk, s} =
      Enum.reduce(@depot_ids, {[], %{s | monument_at: now(ctx)}}, fn id, {actions, s} ->
        {more, s} = send_along({:destroyer, id}, destroyer_way(id), s, ctx)
        {actions ++ more, s}
      end)

    {drop ++
       [{:despawn, {:spawned, :depots}}] ++
       walk ++ [{:timer, :volley, longest_way_ms() + 1_000, 1}], s}
  end

  defp moment(id, :active, s, ctx) when is_map_key(@bosses, id) do
    {walk, s} = send_toric(id, s, ctx)
    {boss(id) ++ walk, s}
  end

  defp moment(id, :active, s, ctx) when is_map_key(@legs, id), do: send_toric(id, s, ctx)

  defp moment(id, :succeeded, s, _ctx) when is_map_key(@turned, id), do: turn_back(id, s)

  defp moment(id, :succeeded, s, _ctx) when is_map_key(@depots, id) do
    [{at, _} | _] = way = destroyer_way(id)

    {[
       {:spawn, @depots[id].destroyer, at,
        %{tag: {:destroyer, id}, faction: @friend_to_all, keep_height: true, yaw: yaw(way)}},
       {:set_flags, {:spawned, {:destroyer, id}}, %{passive: true, invulnerable: true}}
     ], s}
  end

  defp moment(@monument, :succeeded, s, _ctx) do
    {for(
       {creature, at} <- @flames,
       do: {:spawn, creature, at, %{tag: :flames, keep_height: true}}
     ), s}
  end

  defp moment(_id, _status, s, _ctx), do: {[], s}

  defp lines(@kennel_troops, :succeeded, s) do
    if s.seen[@chain_bases] == :active, do: say([@beasts_left]), else: []
  end

  defp lines(id, :active, _s), do: say(Map.get(@opens, id, []))
  defp lines(id, :succeeded, _s), do: say(Map.get(@done, id, []))
  defp lines(_id, _status, _s), do: []

  # One after another, so that each can be read.
  defp say([]), do: []

  defp say([first | rest]) do
    [{:say, {:spawned, :toric}, {:line, first}}] ++
      for {line, i} <- Enum.with_index(rest, 1), do: {:timer, {:line, line}, i * @line_gap_ms}
  end

  # -- walking --

  # A leg joins what he still has to walk: a group that is faster than he is never makes him cut a corner.
  defp send_toric(id, s, ctx) do
    path = leg(id)

    if Map.has_key?(s.walkers, :toric) do
      send_along(:toric, path, s, ctx)
    else
      start = start(path)

      {walk, s} =
        send_along(:toric, path, put_walker(s, :toric, %{at: start, path: [], due: nil}), ctx)

      {toric(start, path) ++ walk, s}
    end
  end

  defp start([{at, _}, _ | _]), do: at
  defp start(_path), do: @camp

  defp toric(at, path) do
    [
      {:spawn, @toric, at,
       %{tag: :toric, faction: @friend_to_all, keep_height: true, yaw: yaw([{at, nil} | path])}},
      {:set_flags, {:spawned, :toric}, %{passive: true, invulnerable: true}}
    ]
  end

  defp send_along(key, points, s, ctx) do
    w = Map.get(s.walkers, key) || %{at: elem(hd(points), 0), path: [], due: nil}
    resting? = w.path == []
    s = put_walker(s, key, %{w | path: w.path ++ points})
    if resting?, do: step(key, s, ctx), else: {[], s}
  end

  defp step(key, s, ctx) do
    case s.walkers[key] do
      %{path: [{to, _mark} | _], at: at} = w ->
        ms = way_ms(at, to)

        {[{:move_to, {:spawned, key}, to, pace()}, {:timer, {:reached, key}, ms}],
         put_walker(s, key, %{w | due: now(ctx) + ms})}

      %{} = w ->
        {[], put_walker(s, key, %{w | due: nil})}

      nil ->
        {[], s}
    end
  end

  defp put_walker(s, key, w), do: %{s | walkers: Map.put(s.walkers, key, w)}

  defp way_ms(from, to), do: max(round(Context.distance(from, to) / pace() * 1000), 50)

  defp longest_way_ms do
    for id <- @depot_ids do
      points = Enum.map(destroyer_way(id), &elem(&1, 0))

      points
      |> Enum.zip(Enum.drop(points, 1))
      |> Enum.map(fn {a, b} -> way_ms(a, b) end)
      |> Enum.sum()
    end
    |> Enum.max()
  end

  # A unit's forward is -Z at yaw 0. It looks along the first piece of its way that has a length.
  defp yaw([{at, _} | rest]) do
    case Enum.find(rest, fn {p, _} -> Context.distance(at, p) > 0.5 end) do
      {to, _} -> yaw(at, to)
      nil -> 0.0
    end
  end

  defp yaw({x, _, z}, {tx, _, tz}), do: :math.atan2(x - tx, z - tz)

  # -- friends who turn --

  # Dead ones as well: they come back as what their step needs. They only fight back (`passive`): these stand where players
  # pass who have nothing to do with the event.
  defp turn(id, s, ctx) do
    guids =
      for {guid, %{entity: %{creature_id: creature}}} <- ctx.z.zone_creatures.creatures,
          creature in @turned[id],
          do: guid

    {[{:set_flags, guids, %{passive: true}}, {:set_faction, guids, @voreth}],
     %{s | turned: Map.put(s.turned, id, guids)}}
  end

  defp turn_back(id, s) do
    case Map.pop(s.turned, id) do
      {nil, _} ->
        {[], s}

      {guids, turned} ->
        {[
           {:evade, {:alive, guids}},
           {:set_faction, guids, @friend_to_all},
           {:set_flags, guids, %{passive: false}}
         ], %{s | turned: turned}}
    end
  end

  # -- the bosses --

  defp boss(id) do
    %{creature: creature, at: at, facing: facing} = @bosses[id]

    [
      {:spawn, creature, at,
       %{
         tag: {:boss, id},
         level: @boss_level,
         faction: @voreth,
         keep_height: true,
         yaw: yaw(at, facing)
       }}
    ]
  end

  # -- the parts, the depositories and the cages --

  @doc """
  Is a press refused before its cast (`Zone.ScriptHooks.use_refused?/3`)? A part while the player has one or no depository
  is open, and a depository for a player without a part. The client offers none of these either.
  """
  def refuses_use?(guid, @part, s), do: carrying?(s, guid) or not depot_open?(s)

  def refuses_use?(guid, creature_id, s) when is_map_key(@depot_of, creature_id),
    do: not carrying?(s, guid) or s.seen[@depot_of[creature_id]] != :active

  def refuses_use?(_guid, _creature_id, _s), do: false

  defp carrying?(s, guid), do: MapSet.member?(s.carriers, guid)
  defp depot_open?(s), do: Enum.any?(@depot_ids, &(s.seen[&1] == :active))

  @doc """
  Does this use of a depository hand a part in (`Zone.ScriptHooks.hands_in?/5`)? A part counts when it is handed in: the
  cast at the depository succeeded, and the player was given a part and is not known to have thrown it away.
  """
  def hands_in?(guid, creature_id, :activate, ctx) when is_map_key(@depot_of, creature_id),
    do: carrying?(state(ctx), guid) and Context.item_count(ctx, guid, @part_item) != 0

  def hands_in?(_guid, _creature_id, _kind, _ctx), do: false

  # Parts, depositories and cages are used by a cast (`:activate`); no other kind of use does anything here.
  @impl true
  def on_activate(%{guid: guid}, %{creature_id: @part, guid: part}, :activate, ctx) do
    s = state(ctx)

    cond do
      refuses_use?(guid, @part, s) ->
        :ok

      not Context.bag_space?(ctx, guid) ->
        [{:packet, guid, %ServerItemError{error_code: :item_inventory_full}}]

      true ->
        # (The item first: the aura holds only with it. Who fetches a part takes part, handed in or not.)
        {[
           {:public_event, :took_part, @event, guid},
           {:give_item, guid, @part_item, 1},
           {:apply_aura, guid, @carrying},
           {:hide_from, guid, part},
           {:timer, {:part_back, guid, part}, @part_back_ms}
         ],
         %{
           s
           | carriers: MapSet.put(s.carriers, guid),
             given: MapSet.put(s.given, guid),
             parts: MapSet.put(s.parts, {guid, part})
         }}
    end
  end

  # (The event has counted the part, `Zone.PublicEvents.creature_used/7`: here it only leaves the player's hands.)
  def on_activate(%{guid: guid}, %{creature_id: creature_id}, :activate, ctx)
      when is_map_key(@depot_of, creature_id),
      do: drop(state(ctx), ctx, [guid])

  # An opened cage stays before the player who opened it: the client draws it open by its own bit of the step's count.
  def on_activate(%{guid: guid}, %{creature_id: @cage, guid: cage}, :activate, ctx) do
    s = state(ctx)

    if s.seen[@cages] in [:active, :succeeded],
      do: {[{:keep_used, guid, cage}], %{s | cages: MapSet.put(s.cages, {guid, cage})}},
      else: :ok
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  @impl true
  def on_death(%{guid: guid}, _killer, ctx), do: drop(state(ctx), ctx, [guid])

  @impl true
  def on_remove_from_map(%{guid: guid}, ctx) do
    {actions, s} = drop(state(ctx), ctx, [guid])
    theirs = fn {player, _unit} -> player == guid end
    {actions, %{s | parts: MapSet.reject(s.parts, theirs), cages: MapSet.reject(s.cages, theirs)}}
  end

  # The part leaves the hands of those of `guids` who have one, or may have one: whoever was given a part keeps neither
  # item nor aura, whatever the script made of it in between. (Who is not in the zone gave theirs up on leaving.)
  defp drop(s, ctx, guids) do
    holders =
      for guid <- guids,
          MapSet.member?(s.given, guid),
          Context.player(ctx, guid) != nil,
          holds?(s, ctx, guid),
          do: guid

    {for(
       guid <- holders,
       action <- [{:remove_aura, guid, @carrying}, {:take_item, guid, @part_item, 1}],
       do: action
     ), %{s | carriers: MapSet.difference(s.carriers, MapSet.new(holders))}}
  end

  # (bags that cannot be read may hold one)
  defp holds?(s, ctx, guid) do
    carrying?(s, guid) or Context.has_aura?(ctx, guid, @carrying) or
      Context.item_count(ctx, guid, @part_item) != 0
  end

  # -- timers --

  @impl true
  def on_timer({:reached, key}, _data, ctx), do: reached(key, state(ctx), ctx)

  def on_timer({:line, line}, _data, _ctx), do: [{:say, {:spawned, :toric}, {:line, line}}]

  def on_timer({:part_back, guid, part}, _data, ctx) do
    s = state(ctx)
    {[{:show_to, guid, part}], %{s | parts: MapSet.delete(s.parts, {guid, part})}}
  end

  def on_timer(:volley, n, _ctx) do
    beams =
      for id <- @depot_ids,
          do: {:cast, {:spawned, {:destroyer, id}}, @beam, {:creature_id, @statue}}

    beams ++
      [
        if(n < @volleys,
          do: {:timer, :volley, @volley_ms, n + 1},
          else: {:timer, :monument_falls, @volley_ms}
        )
      ]
  end

  def on_timer(:monument_falls, _data, ctx), do: finish_step(@monument, state(ctx))

  def on_timer(:watch, _data, ctx) do
    s = state(ctx)
    {followed, s} = follow(s, ctx)
    {walkers, s} = watch_walkers(s, ctx)
    {parts, s} = watch_parts(s, ctx)
    {steps, s} = watch_steps(s, ctx)

    {followed ++
       walkers ++ parts ++ watch_bosses(s, ctx) ++ [{:timer, :watch, @watch_ms}] ++ steps, s}
  end

  def on_timer(_name, _data, _ctx), do: :ok

  defp reached(key, s, ctx) do
    case s.walkers[key] do
      %{path: [{at, mark} | rest]} = w ->
        {walk, s} = step(key, put_walker(s, key, %{w | at: at, path: rest}), ctx)
        {mark, s} = marked(mark, s)
        {walk ++ mark, s}

      _ ->
        {[], s}
    end
  end

  defp marked({:line, line}, s), do: {[{:say, {:spawned, :toric}, {:line, line}}], s}
  defp marked({:arrived, id}, s), do: finish_step(id, s)
  defp marked(nil, s), do: {[], s}

  # A step the script itself ends, only while it is open: what a script advances opens.
  defp finish_step(id, s) do
    if s.seen[id] == :active,
      do: {[{:public_event, :advance, @event, {id, 1}}], s},
      else: {[], s}
  end

  # -- the watch --

  # Toric is there, and whoever still has a way to go is going.
  defp watch_walkers(s, ctx) do
    lost =
      case s.walkers[:toric] do
        %{at: at, path: path} -> if standing?(ctx, :toric), do: [], else: toric(at, path)
        nil -> []
      end

    late =
      for {key, %{due: due}} <- s.walkers,
          is_integer(due),
          now(ctx) > due + @late_ms or (key == :toric and lost != []),
          do: key

    Enum.reduce(late, {lost, s}, fn key, {actions, s} ->
      {more, s} = step(key, s, ctx)
      {actions ++ more, s}
    end)
  end

  # A part is the item and its aura together. Who has walked out of the ruins loses it; who has thrown the item away has
  # none (the aura goes by itself) and may fetch another; who has lost only the aura gets it back, or no depository would
  # take the part. Bags that cannot be read say nothing: the carrier stays one.
  defp watch_parts(s, ctx) do
    {gone, there} = Enum.split_with(s.carriers, &(not member?(ctx, &1)))
    {drop, s} = drop(s, ctx, gone)

    {thrown, kept} =
      Enum.split_with(there, &(Context.item_count(ctx, &1, @part_item) == 0))

    bare = for guid <- kept, not Context.has_aura?(ctx, guid, @carrying), do: guid

    {drop ++ for(guid <- bare, do: {:apply_aura, guid, @carrying}),
     %{s | carriers: MapSet.difference(s.carriers, MapSet.new(thrown))}}
  end

  defp member?(ctx, guid) do
    match?(%{members: %{^guid => _}}, PublicEvents.get(ctx.z).events[@event])
  end

  # The steps that wait for this script alone: the rally points and the monument.
  defp watch_steps(s, ctx) do
    arrived = fn id -> Map.has_key?(@rally, id) and match?(%{path: []}, s.walkers[:toric]) end
    fallen = is_integer(s.monument_at) and now(ctx) > s.monument_at + @monument_ms

    case Enum.find(
           steps(),
           &(s.seen[&1] == :active and (arrived.(&1) or (&1 == @monument and fallen)))
         ) do
      nil -> {[], s}
      id -> finish_step(id, s)
    end
  end

  defp watch_bosses(s, ctx) do
    for {id, _} <- @bosses,
        s.seen[id] == :active,
        not standing?(ctx, {:boss, id}),
        action <- boss(id),
        do: action
  end

  defp standing?(ctx, tag),
    do: Enum.any?(Context.spawned(ctx, tag), &match?(%{alive?: true}, Context.creature(ctx, &1)))

  # -- the end --

  # However it ends (won, lost, or nobody left), the ruins are what they were. A fallen boss is left to decay with its
  # loot. The Toric of a won assault goes a little later (`Scripts.AssaultOnKelVoreth`).
  @impl true
  def on_unload(ctx) do
    s = state(ctx)
    tags = [:depots, :flames | for(id <- @depot_ids, do: {:destroyer, id})]
    tags = if s.won, do: tags, else: [:toric | tags]

    turned = for id <- Map.keys(s.turned), action <- elem(turn_back(id, s), 0), do: action
    {drop, _s} = drop(s, ctx, s.given)

    [{:cancel_timers}] ++
      for(tag <- tags, do: {:despawn, {:spawned, tag}}) ++
      for(id <- Map.keys(@bosses), do: {:despawn, {:alive, {:spawned, {:boss, id}}}}) ++
      turned ++
      drop ++
      for({guid, unit} <- MapSet.union(s.parts, s.cages), do: {:show_to, guid, unit})
  end
end
