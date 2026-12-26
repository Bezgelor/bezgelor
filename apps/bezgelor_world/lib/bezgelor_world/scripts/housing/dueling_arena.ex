defmodule BezgelorWorld.Scripts.Housing.DuelingArena do
  @moduledoc """
  The Dueling Arena (HousingPlugItem 356, a 1x2 plot plug; GitHub #1020), a pit to duel a friend in (text 407137).
  A finished plug stands the arena's two gates (Creature2 42282 and 42359), bound to the gates its cell draws,
  and the four unseen units before and behind them (`BezgelorWorld.Housing.Plugs.prop_units/2`). Research:
  `docs/research/2026-12-25-housing-festival-refugees-duel.md`.

  **From the client tables and three recordings of 2014** (reference):

    * The duel is the ordinary one (`BezgelorWorld.Zone.Duels`).
    * The gates stand open, are shut while the two in the pit fight and are open again when the duel is over. A use of a
      gate is called "Entering the Ring"; the client offers it to a player who is in no duel (Prerequisite 16610).
    * Whoever is in the pit has the "Dueling Pit" on the tracker, PublicEvent 379: to enter it (text 389121), waiting
      for one more; to start (391627, 60 s) with the second; to fight (389321, 300 s) with the duel; and after the duel
      PublicEvent 375, to get ready for another (389319, 60 s). Outside the pit the tracker has nothing of it.
    * The end of a duel gives Achievement 4993 "Pit Fighter" (text 544037) with its title.
    * Players walk in and out through the open gates; a shut one is solid.
    * The unseen units are named "Duel Pit - A - Inner" and "- Outside", and the same for B.

  **Designed** (docs/design/designed-values.md, "Dueling Arena"): a gate's use takes the player to the unseen unit on its
  other side, in or out; in the doorway itself the side they came from counts; nobody leaves a duel that way. Both who
  fought have the achievement, however the duel ended. A time that runs out starts again. The event is one of the whole
  residence, so of two arenas the one that somebody is in first has it. Logs `[Script] DuelingArena`.
  """
  use BezgelorWorld.Script, map: 1229

  alias BezgelorWorld.Script.Context

  # Each gate with its unseen units: the one in the pit and the one outside.
  @gates %{42_282 => {42_313, 42_361}, 42_359 => {42_362, 42_363}}
  @gate_a 42_282
  @gate_b 42_359

  @pit 379
  @enter 1456
  @start 1464
  @next 375
  @rest_ms 60_000
  @pit_fighter 4993

  @look_ms 1_000
  # With no arena in the residence.
  @idle_ms 5_000

  # The pit, measured from the middle between the gates: half its length from gate to gate, half its width, and how much
  # of both its round corners leave.
  @half_length 18.4
  @half_width 14.0
  @corner 20.5
  @height 8.0
  # The doorway in a gate's frame, measured the same way: from where to where, and half its width. Who stands in it is
  # neither in the pit nor before it.
  @doorway {17.0, 20.5}
  @doorway_half_width 8.0

  @doc "The gates: Creature2 id => the ids of the unseen units `{in the pit, outside}`."
  def gates, do: @gates

  @doc "The PublicEvents of the tracker: the pit's and the one between two duels."
  def events, do: {@pit, @next}

  @doc "The Achievement of a duel in the pit."
  def achievement, do: @pit_fighter

  # `plot`, `scene`: whose pit the tracker shows and how far it is; `rest_until`: when the pause after its last duel is
  # over; `fights`: the duels fought in a pit, id => {plot, players}; `shut`: the gates that are; `sides`: the side of the
  # gates each player was last on, {plot, player} => :pit | :outside.
  @impl true
  def on_load(_ctx),
    do:
      {[{:timer, :look, 0}],
       %{plot: nil, scene: nil, rest_until: nil, fights: %{}, shut: MapSet.new(), sides: %{}}}

  @impl true
  def on_timer(:look, _data, ctx) do
    pits = pits(ctx)
    {awards, state} = fights(ctx, pits, Context.state(ctx))
    {doors, state} = doors(pits, state)
    {tracker, state} = tracker(ctx, pits, state)
    again = {:timer, :look, if(pits == [], do: @idle_ms, else: @look_ms)}
    {awards ++ doors ++ tracker ++ [again], %{state | sides: sides(ctx, pits, state)}}
  end

  def on_timer(_name, _data, _ctx), do: :ok

  # Every arena of the residence, with the players in its pit.
  defp pits(ctx) do
    for %{plot: plot} = a when is_integer(plot) <- Context.creatures(ctx, @gate_a),
        b = Enum.find(Context.creatures(ctx, @gate_b), &(&1.plot == plot)) do
      %{
        plot: plot,
        gates: [a.guid, b.guid],
        ends: {a.position, b.position},
        inside:
          for(
            p <- Context.players(ctx),
            inside?(a.position, b.position, p.position),
            do: p.guid
          )
      }
    end
  end

  @doc "Is `at` in the pit between the gates at `a` and `b`?"
  @spec inside?(tuple(), tuple(), tuple()) :: boolean()
  def inside?({_, ay, _} = a, b, {_, y, _} = at) do
    {along, across} = from_middle(a, b, at)

    along <= @half_length and across <= @half_width and along + across <= @corner and
      abs(y - ay) <= @height
  end

  @doc "Where `at` is, for the gates at `a` and `b`: in the `:pit`, `:outside`, or in the `:doorway` of one of them."
  @spec side(tuple(), tuple(), tuple()) :: :pit | :outside | :doorway
  def side(a, b, at) do
    {along, across} = from_middle(a, b, at)
    {from, to} = @doorway

    cond do
      along > from and along < to and across <= @doorway_half_width -> :doorway
      inside?(a, b, at) -> :pit
      true -> :outside
    end
  end

  defp sides(ctx, pits, state) do
    for %{plot: plot, ends: {a, b}} <- pits,
        %{guid: guid, position: at} <- Context.players(ctx),
        side = came_from(state, {plot, guid}, side(a, b, at)),
        into: %{},
        do: {{plot, guid}, side}
  end

  # In the doorway the side the player was on before counts, if it is known.
  defp came_from(state, key, :doorway), do: state.sides[key]
  defp came_from(_state, _key, side), do: side

  # How far `at` is from the middle between the gates, along the line from gate to gate and across it.
  defp from_middle({ax, _, az}, {bx, _, bz}, {x, _, z}) do
    length = :math.sqrt((bx - ax) * (bx - ax) + (bz - az) * (bz - az))
    {ux, uz} = {(bx - ax) / length, (bz - az) / length}
    {dx, dz} = {x - (ax + bx) / 2, z - (az + bz) / 2}
    {abs(dx * ux + dz * uz), abs(dx * uz - dz * ux)}
  end

  # -- the duels ------------------------------------------------------------------------------------------

  # A duel is the pit's when both are in it; it is over once the zone has it no more.
  defp fights(ctx, pits, state) do
    duels = Context.duels(ctx)

    seen =
      for %{id: id, players: players} <- duels,
          pit = Enum.find(pits, &(players -- &1.inside == [])),
          into: state.fights,
          do: {id, {pit.plot, players}}

    {on, over} = Map.split(seen, Enum.map(duels, & &1.id))

    awards =
      for {_id, {plot, players}} <- over,
          player <- players,
          Context.player(ctx, player),
          action <- [
            {:log, :info, "player #{player} fought a duel in the pit of plot #{plot}"},
            {:award, player, @pit_fighter}
          ],
          do: action

    rest? = Enum.any?(over, fn {_id, {plot, _}} -> plot == state.plot end)
    rest_until = if rest?, do: Context.now(ctx) + @rest_ms, else: state.rest_until
    {awards, %{state | fights: on, rest_until: rest_until}}
  end

  defp fought_in?(state, plot), do: Enum.any?(state.fights, fn {_id, {p, _}} -> p == plot end)

  defp doors(pits, state) do
    shut =
      for pit <- pits,
          fought_in?(state, pit.plot),
          gate <- pit.gates,
          into: MapSet.new(),
          do: gate

    standing = for pit <- pits, gate <- pit.gates, into: MapSet.new(), do: gate
    opened = state.shut |> MapSet.difference(shut) |> MapSet.intersection(standing)
    closed = MapSet.difference(shut, state.shut)

    {for(gate <- closed, do: {:door, gate, :close}) ++
       for(gate <- opened, do: {:door, gate, :open}), %{state | shut: shut}}
  end

  # -- the tracker ----------------------------------------------------------------------------------------

  defp tracker(ctx, pits, state) do
    used = Enum.filter(pits, &(&1.inside != []))
    pit = Enum.find(used, &(&1.plot == state.plot)) || List.first(used)

    cond do
      pit == nil ->
        {scene(state.scene, nil), %{state | plot: nil, scene: nil, rest_until: nil}}

      pit.plot != state.plot ->
        moved = %{state | plot: pit.plot, scene: nil, rest_until: nil}
        show(ctx, pit, scene(state.scene, nil), moved)

      true ->
        show(ctx, pit, [], state)
    end
  end

  defp show(ctx, %{plot: plot, inside: inside}, before, state) do
    scene =
      cond do
        fought_in?(state, plot) -> :duel
        state.rest_until && Context.now(ctx) < state.rest_until -> :next
        length(inside) > 1 -> :start
        true -> :enter
      end

    event = if scene == :next, do: @next, else: @pit
    members = {:public_event, :members, event, inside}
    {before ++ scene(state.scene, scene) ++ [members], %{state | scene: scene}}
  end

  # From one scene to the next. (The second player in the pit takes the event itself from objective 1456 to 1464:
  # it counts its members.)
  defp scene(same, same), do: []
  defp scene(_from, nil), do: stop()
  defp scene(:enter, :start), do: []
  defp scene(from, :duel) when from in [:enter, :start], do: duel()
  defp scene(_from, :duel), do: stop() ++ [{:public_event, :start, @pit}] ++ duel()
  defp scene(_from, :next), do: stop() ++ [{:public_event, :start, @next}]
  defp scene(_from, _to), do: stop() ++ [{:public_event, :start, @pit}]

  defp stop, do: for(event <- [@pit, @next], do: {:public_event, :stop, event, :reset})
  defp duel, do: for(step <- [@enter, @start], do: {:public_event, :succeed, @pit, step})

  # -- the gates ------------------------------------------------------------------------------------------

  @impl true
  def on_activate(%{guid: player}, %{creature_id: gate, plot: plot} = unit, kind, ctx)
      when is_map_key(@gates, gate) and is_integer(plot) and kind in [:activate, :plain] do
    {inner, outside} = @gates[gate]
    find = fn id -> Enum.find(Context.creatures(ctx, id), &(&1.plot == plot)) end

    with false <- Enum.any?(Context.duels(ctx), &(player in &1.players)),
         %{position: from} <- Context.player(ctx, player),
         [%{position: a}, %{position: b}] <- Enum.map([@gate_a, @gate_b], find),
         side = came_from(Context.state(ctx), {plot, player}, side(a, b, from)),
         %{position: to} <- find.(if(side == :pit, do: outside, else: inner)) do
      # (a push, not a teleport: that one takes the player through the loading screen, out of the event and in again)
      [{:push, player, to, yaw: away_from(unit.position, to)}]
    else
      _ -> :ok
    end
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  # The yaw of one at `to` with its back to `from`.
  defp away_from({fx, _, fz}, {tx, _, tz}), do: :math.atan2(fx - tx, fz - tz)
end
