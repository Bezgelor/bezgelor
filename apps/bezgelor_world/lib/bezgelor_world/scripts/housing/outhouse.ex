defmodule BezgelorWorld.Scripts.Housing.Outhouse do
  @moduledoc """
  The Outhouse (HousingPlugItem 184, a 1x1 plot plug; GitHub #1020). A finished plug stands the Musty Outhouse (Creature2
  50397) on its door and the unit that opens it (70052) before the door (`BezgelorWorld.Housing.Plugs.prop_units/2`); this
  script brings the seat (50185) on its toilet, bound to the cell's prp_toilet_001. Research: `docs/research/2026-12-24-housing-scenery-plugs.md`.

  **From the client tables** (reference):

    * The Musty Outhouse's model has a state for a shut and one for an open door. It has no activate spell, and no client
      offers a player anything to press on it (seen in the client, 2026-12-25).
    * The seat is a unit to sit on (`BezgelorWorld.Handler.ChairHandler`).
    * Spell4 72104 "Housing - 1x1 Outhouse - Action bar" shows ActionBarShortcutSet 453: Flush Toilet (48574) and Use Spray
      (48575), each near a Musty Outhouse (5 m, a 3 s cooldown) and only a sight and a sound, and Cancel (45358).

  **Designed** (docs/design/designed-values.md, "Outhouse"): the door is used by the client's own "Door" of housing (70052,
  the generic Activate spell). A use opens it and shows the bar; it shuts by itself after 15 s, or by another use, but not
  on a player inside. The seat is there for the players only while the door is open: behind a shut door the client offers
  it and then lets nobody reach it. The bar goes with Cancel or once its player is 8 m away. Logs `[Script] Outhouse`.
  """
  use BezgelorWorld.Script, map: 1229

  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.Housing.PlugUnits

  @outhouse 50_397
  @handle 70_052
  @seat 50_185
  @bar 72_104
  @cancel 45_358
  @open_ms 15_000
  # The seat's place in the cell, its yaw, its display and the prop it is.
  @seat_at {6.7, 2.6, -7.2}
  @seat_opts [
    yaw: -1.01,
    entity_type: 0,
    display_info: 38_537,
    active_prop_id: 5_751_305,
    keep_height: true
  ]
  @plug 184
  # With somebody inside when it is to shut: looked at again after this.
  @again_ms 2_000
  @look_ms 1_000
  @leave_m 8.0
  # The door's own unit is in the middle of the outhouse, 2 m from its walls and its door.
  @inside_m 2.6
  # StandState State0 and State1.
  @shut 3
  @open 4

  @doc "The Creature2 ids of the Musty Outhouse, of the unit that opens it and of its seat."
  def units, do: {@outhouse, @handle, @seat}

  @doc "The Spell4 id of the bar."
  def bar, do: @bar

  @doc "The bar's Cancel spell."
  def cancel, do: @cancel

  @doc "How far from the outhouse's middle a player is inside it (m)."
  def inside_m, do: @inside_m

  # `open`: the Musty Outhouses whose door is open.
  @impl true
  def on_load(_ctx), do: {[], %{open: MapSet.new()}}

  # (A placed decor can be the same "Door": it has no plot.)
  @impl true
  def on_activate(%{guid: player}, %{creature_id: @handle, plot: plot} = handle, kind, ctx)
      when is_integer(plot) and kind in [:activate, :plain, :interact] do
    state = Context.state(ctx)

    case Enum.find(Context.creatures(ctx, @outhouse), &(&1.plot == plot)) do
      %{guid: door} = outhouse ->
        cond do
          door not in state.open -> open(ctx, state, outhouse, player, handle.position)
          occupied?(ctx, outhouse) -> :ok
          true -> shut(ctx, state, door)
        end

      nil ->
        :ok
    end
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  @impl true
  def on_signal(:outhouse_cancel, %{player: player}, ctx),
    do: [{:cancel_timer, {:look, player}} | PlugUnits.put_away(ctx, player, [@bar])]

  def on_signal(_name, _data, _ctx), do: :ok

  @impl true
  def on_timer({:shut, door}, _data, ctx) do
    state = Context.state(ctx)

    case Context.creature(ctx, door) do
      nil ->
        {[], %{state | open: MapSet.delete(state.open, door)}}

      outhouse ->
        if occupied?(ctx, outhouse),
          do: [{:timer, {:shut, door}, @again_ms}],
          else: shut(ctx, state, door)
    end
  end

  # (The plug can go while its door is open.)
  def on_timer({:watch, door}, _data, ctx), do: PlugUnits.watched(ctx, door, [{:seat, door}])

  # The bar goes once its player walks away or the plug is gone.
  def on_timer({:look, player}, at, ctx) do
    with %{position: position} <- Context.player(ctx, player),
         true <- Context.distance(position, at) <= @leave_m,
         %{} <- PlugUnits.nearest(ctx, @outhouse, at, @leave_m) do
      [{:timer, {:look, player}, @look_ms, at}]
    else
      _ -> PlugUnits.put_away(ctx, player, [@bar])
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok

  @impl true
  def on_remove_from_map(%{type: :player, same_instance?: true}, _ctx), do: :ok

  def on_remove_from_map(%{type: :player, guid: player}, ctx),
    do: [{:cancel_timer, {:look, player}} | PlugUnits.put_away(ctx, player, [@bar])]

  def on_remove_from_map(_entity, _ctx), do: :ok

  defp open(ctx, state, %{guid: door} = outhouse, player, at) do
    bar =
      if Context.has_aura?(ctx, player, @bar),
        do: [],
        else: [{:apply_aura, player, @bar}, {:timer, {:look, player}, @look_ms, at}]

    seat = PlugUnits.place(outhouse, @plug, :outhouse_door, @seat_at)
    opts = [tag: {:seat, door}, socket_id: outhouse.socket_id] ++ @seat_opts

    {[
       {:keep_stand_state, door, @open},
       {:timer, {:shut, door}, @open_ms},
       {:spawn, @seat, seat, opts},
       {:set_flags, {:spawned, {:seat, door}},
        %{passive: true, stationary: true, invulnerable: true}},
       PlugUnits.watch(door) | bar
     ], %{state | open: MapSet.put(state.open, door)}}
  end

  defp shut(ctx, state, door) do
    {[
       {:keep_stand_state, door, @shut},
       {:cancel_timer, {:shut, door}},
       {:cancel_timer, {:watch, door}} | PlugUnits.despawn(ctx, {:seat, door})
     ], %{state | open: MapSet.delete(state.open, door)}}
  end

  defp occupied?(ctx, %{position: at}), do: Context.players_in_range(ctx, at, @inside_m) != []

  defmodule Buttons do
    @moduledoc """
    The Outhouse bar's Cancel (`BezgelorWorld.Scripts.Housing.Outhouse`), a spell it shares with the Tiki Lounge's bell.
    """
    use BezgelorWorld.Script, spell: [45_358]

    alias BezgelorWorld.Script.Context
    alias BezgelorWorld.Scripts.Housing.Outhouse

    @impl true
    def on_cast(player, _spell4_id, _targets, ctx) do
      if Context.has_aura?(ctx, player, Outhouse.bar()),
        do: [{:signal, :map, :outhouse_cancel, %{player: player}}],
        else: :ok
    end
  end
end
