defmodule BezgelorWorld.Scripts.Shiphand.Doors do
  @moduledoc """
  The doors of a shiphand mission that open while it runs: `use BezgelorWorld.Scripts.Shiphand.Doors, world: 2149`.

  The client keeps a door prop of its own map shut until a door unit bound to it (`active_prop_id`) says it is open. The
  instance document's spawns put a unit on every door of the way (`tools/research/expedition_door_props.py`): one with
  `open` stands open from the start and needs nothing else. The others are named in the document's `shiphand` block, in
  `doors`, by the prop they stand on, each with one of

    * `range` - the door opens by itself for a player, alive or dead, who comes within so many metres, and shuts when
      nobody is there any more. It is looked at four times a second (`update/2`), so it needs no word of a player who logs out;
    * `open_on` - `%{event, objective, status}`: the door opens when that objective gets that status, and stays open.

  Logs `[ShiphandDoors]`.
  """
  require Logger

  alias BezgelorData.Instances
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.Shiphand

  @doc false
  defmacro __using__(opts) do
    world = Keyword.fetch!(opts, :world)

    quote do
      use BezgelorWorld.Script, map: unquote(world)

      alias BezgelorWorld.Scripts.Shiphand.Doors

      @impl true
      def on_load(_ctx), do: {[], Doors.load(unquote(world))}

      @impl true
      def update(_elapsed_ms, ctx), do: Doors.look(ctx)

      @impl true
      def on_public_event_objective(event, objective, status, _count, ctx),
        do: Doors.objective(ctx, event, objective, status)
    end
  end

  @doc "The state of the doors of a world: each `doors` entry with the unit on its prop, and the props that stand open."
  @spec load(non_neg_integer()) :: %{doors: [map()], open: MapSet.t()}
  def load(world) do
    units =
      for s <- Instances.spawns(Instances.for_world(world), :normal),
          s[:active_prop_id],
          into: %{},
          do: {s.active_prop_id, s}

    doors =
      for d <- Shiphand.config(world)["doors"] || [] do
        unit = Map.fetch!(units, d["prop"])

        %{
          prop: d["prop"],
          creature_id: unit.creature_id,
          at: unit.position,
          range: d["range"],
          open_on: d["open_on"]
        }
      end

    %{doors: doors, open: MapSet.new()}
  end

  @doc "Opens and shuts the doors with a `range` by who stands near them."
  def look(ctx) do
    # (`Context.players_in_range/3` leaves out the dead, and a door must not shut on a body.)
    places = for p <- Context.players(ctx), do: p.position

    turn(ctx, fn
      %{range: range, at: at}, _open? when is_number(range) ->
        Enum.any?(places, &(Context.distance(&1, at) <= range))

      _door, open? ->
        open?
    end)
  end

  @doc "Opens the doors that wait for this objective's status."
  def objective(ctx, event, objective, status) do
    now = %{"event" => event, "objective" => objective, "status" => to_string(status)}
    turn(ctx, fn door, open? -> open? or door.open_on == now end)
  end

  # Every door as `open?` wants it: a door that changes is told so.
  defp turn(ctx, open?) do
    %{doors: doors, open: before} = state = Context.state(ctx)

    now =
      for d <- doors, open?.(d, MapSet.member?(before, d.prop)), into: MapSet.new(), do: d.prop

    if MapSet.equal?(now, before) do
      :ok
    else
      changed = MapSet.symmetric_difference(before, now)
      told = for d <- doors, d.prop in changed, action <- tell(ctx, d, d.prop in now), do: action
      {told, %{state | open: now}}
    end
  end

  defp tell(ctx, door, open?) do
    Logger.info(
      "[ShiphandDoors] the door on prop #{door.prop} #{if open?, do: "opens", else: "shuts"}"
    )

    for guid <- unit(ctx, door), do: {:door, guid, if(open?, do: :open, else: :close)}
  end

  # (the unit on that prop: it never moves)
  defp unit(ctx, %{creature_id: id, at: {x, _y, z}}), do: Context.placed_at(ctx, id, {x, z}, 0.1)
end
