defmodule BezgelorWorld.Scripts.Expeditions do
  @moduledoc """
  What the housing expeditions' map scripts have in common (`BezgelorWorld.Housing.Expeditions` is the plot's side of them:
  the way in and out, the level, the group's size and the reward).

  Each expedition is

    * its **event definition** (`public_event_expeditions.json`): the order of the objectives;
    * its **instance document** (`instances/housing-<name>.json`, written by `tools/research/housing_<name>.py`): the units that
      stand from the start, the scripted creatures' kits (`encounters`, `units`: `BezgelorWorld.Script.EncounterSpec`), the ways in
      and out, and an `expedition` block (`config/1`) with the places of everything its script brings in;
    * a **map script** (`BezgelorWorld.Scripts.Expeditions.<Name>`): what happens when.

  The script begins with `start/2` and ends with `finish/4`. Everything it spawns has the level of the run and the strength for the
  players in it by itself (`BezgelorWorld.Zone.PartyScale`).
  """

  alias BezgelorData.Instances
  alias BezgelorWorld.Housing.Expeditions
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.Shiphand
  alias BezgelorWorld.Zone.PublicEvents

  # CurrencyType
  @renown 2

  @doc "The `expedition` block of a world's instance document."
  @spec config(non_neg_integer()) :: map()
  def config(world), do: (Instances.for_world(world) || %{})["expedition"] || %{}

  @doc "On load: the expedition's public event starts. The state holds what `finish/4` reports."
  @spec start(Context.t(), non_neg_integer()) :: {[tuple()], map()}
  def start(ctx, event),
    do: {[{:public_event, :start, event}], %{started_at: Context.now(ctx), deaths: 0}}

  @doc "A player died: counted for the report of the run."
  def player_died(ctx) do
    s = Context.state(ctx)
    {[], Map.update(s, :deaths, 1, &(&1 + 1))}
  end

  @doc """
  The expedition's event ended: the run is reported as a shiphand's is (`Shiphand.finish/5`), and after a success each player
  in it gets the expedition's renown (`Expeditions.renown/2`) and its reward bag. The event itself has paid its experience and
  credits. The run is over: who comes in once everybody has left begins a new one (`BezgelorWorld.Instances.finished/1`).
  """
  def finish(ctx, world, event, result) do
    %{name: name, bag: bag} = expedition = Expeditions.for_world(world)
    {actions, s} = Shiphand.finish(ctx, world, event, name, result)
    BezgelorWorld.Instances.finished({ctx.z.zone_id, ctx.z.instance_id})

    pay =
      if result == :success do
        renown = Expeditions.renown(expedition, medal(ctx, event))

        for p <- Context.players(ctx),
            action <- [
              renown > 0 && {:give_currency, p.guid, @renown, renown},
              bag && {:give_item, p.guid, bag, 1}
            ],
            action,
            do: action
      else
        []
      end

    {actions ++ pay, s}
  end

  @doc "The medal of a run that ended well: 1 bronze, 2 silver, 3 gold."
  @spec medal(Context.t(), non_neg_integer()) :: 0..3
  def medal(ctx, event) do
    case PublicEvents.get(ctx.z).events[event] do
      nil -> 0
      event -> BezgelorWorld.PublicEvent.medal_tier(event, 0)
    end
  end

  @doc "A line of the expedition's communicator (CommunicatorMessages id) to `who`."
  def line(message, who \\ :players), do: {:talking_head, who, {:message, message}}

  @doc "A place of the instance document as a position."
  def at([x, y, z]), do: {x / 1, y / 1, z / 1}

  @doc """
  `count` places drawn at random from `places`, no two nearer than `apart` metres. When the draw leaves no room for so many, the
  rest are taken wherever they are: a run always has as many as it needs.
  """
  @spec draw([[number()]], pos_integer(), number()) :: [{float(), float(), float()}]
  def draw(places, count, apart) do
    places = places |> Enum.map(&at/1) |> Enum.shuffle()

    drawn =
      Enum.reduce_while(places, [], fn p, drawn ->
        cond do
          length(drawn) == count -> {:halt, drawn}
          Enum.all?(drawn, &(Context.distance(&1, p) >= apart)) -> {:cont, [p | drawn]}
          true -> {:cont, drawn}
        end
      end)

    drawn ++ Enum.take(places -- drawn, count - length(drawn))
  end

  @doc "`count` places on a circle of `radius` metres round `at`, at its height."
  @spec ring({number(), number(), number()}, number(), pos_integer()) :: [
          {float(), float(), float()}
        ]
  def ring({x, y, z}, radius, count) do
    for i <- 0..(count - 1),
        a = 2 * :math.pi() * i / count,
        do: {x + radius * :math.cos(a), y / 1, z + radius * :math.sin(a)}
  end

  @doc "The living players of the run."
  def alive(ctx), do: Enum.filter(Context.players(ctx), & &1.alive?)

  @doc "Is one of `players` within `range` metres of `position`?"
  def near?(players, position, range),
    do: Enum.any?(players, &(Context.distance(&1.position, position) <= range))

  @doc "The first unit spawned under `tag`, or nil."
  def unit(ctx, tag),
    do: ctx |> Context.spawned(tag) |> Enum.find_value(&Context.creature(ctx, &1))

  @doc "The living units spawned under `tag`."
  def living(ctx, tag) do
    for guid <- Context.spawned(ctx, tag),
        %{alive?: true} = c <- [Context.creature(ctx, guid)],
        do: c
  end

  # -- creatures with an errand -------------------------------------------------------------

  @doc "Those of `units` that fight nobody, are not on their way home and are not held."
  def free(ctx, units),
    do:
      Enum.filter(
        units,
        &(&1.ai_state in [:idle, :wandering] and Context.held(ctx, &1.guid) == nil)
      )

  @doc """
  Those of `units` that have to be sent on: they have stood where they are since the last call (one a second), or are new.
  `{units, state}`; the script's state keeps in `stood` where each was.
  """
  def standing(s, units),
    do:
      {Enum.filter(units, &(s.stood[&1.guid] in [nil, &1.position])),
       %{s | stood: Map.new(units, &{&1.guid, &1.position})}}

  # -- a guide ------------------------------------------------------------------------

  # Near enough to the end of a way to have got there (m).
  @arrived 1.0
  # The guide waits when nobody is this near (m).
  @lost 12.0

  @doc """
  A step (once a second) of a guide who walks `queue` ahead of the group, `[{:walk, position} | {:until, term}]`: `{actions, queue}`.
  It goes along the points up to the next `{:until, term}` in one walk while a living player is with it, waits where it stands while
  there is none, and goes on from there; at an `{:until, term}` it stays until the caller takes that off the queue. (`{:walking, position}`
  at the head of the queue: it has been sent on its way and was there a step ago. One that is still there has been stopped, by a root or a
  knockback, and is sent on again.)
  """
  @spec guide(Context.t(), term(), list(), number()) :: {[tuple()], list()}
  def guide(ctx, tag, queue, speed) do
    {was_at, queue} =
      case queue do
        [{:walking, at} | queue] -> {at, queue}
        queue -> {nil, queue}
      end

    {way, rest} = Enum.split_while(queue, &match?({:walk, _}, &1))
    guide = unit(ctx, tag)

    cond do
      guide == nil or way == [] ->
        {[], way ++ rest}

      Context.distance(guide.position, way |> List.last() |> elem(1)) <= @arrived ->
        {[], rest}

      not near?(alive(ctx), guide.position, @lost) ->
        {if(was_at, do: [{:stop, guide.guid}], else: []), ahead(guide.position, way) ++ rest}

      was_at not in [nil, guide.position] ->
        {[], [{:walking, guide.position} | ahead(guide.position, way)] ++ rest}

      true ->
        way = ahead(guide.position, way)

        {[{:move_path, guide.guid, Enum.map(way, &elem(&1, 1)), speed}],
         [{:walking, guide.position} | way] ++ rest}
    end
  end

  # The points still ahead of a guide at `position`: one is behind it once the guide is nearer to the next than that point is.
  defp ahead(position, [{:walk, point}, {:walk, next} = after_it | rest] = way) do
    if Context.distance(position, next) < Context.distance(point, next),
      do: ahead(position, [after_it | rest]),
      else: way
  end

  defp ahead(_position, way), do: way
end
