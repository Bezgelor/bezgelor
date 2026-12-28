defmodule BezgelorWorld.Scripts.Winterfest.Batteries do
  @moduledoc """
  BATTERIES NOT INCLUDED, the toy store's station of the SuperMall's public event 679 (Winterfest,
  world 3094): 22 Disenergized Toybots (Creature2 68226) stand in the store, and a recharge of each
  of them wins the station (objective 4581, count 22).

  The definition holds the station's lines: the ability (`abilities`, Spell4 80344 the client's
  Recharging Beam, cast at a toybot, one credit for every beam that reached one), the 250 s countdown
  (4509) beside it (`alongside`), which succeeds with the station (`succeed_with`) and may fail
  without failing the run (`may_fail`), and the invisible step 4482, which is not built. This module
  plays the rest:

    * **the boost.** The beam's own caster prerequisite (Spell4Prerequisites 37894: UnderSpell) asks
      for Spell4 80343, the client's "Battery Boost", which no unit of the store grants by its
      activation (the Battery Boost units, Creature2 70760, cast a Medic spell). The station gives
      every member the boost while 4581 is open, and takes it off when 4581 ends or the run does. A
      member who joins the running station gets it on arrival (`on_add_to_map`); a member who is dead
      when it opens, or who dies and is revived while it runs, gets it on the station's sweep, which
      runs every `boost_sweep_ms` while 4581 is open and gives the boost to every living member who
      lacks it. The countdown failing changes nothing here: 4581 is a required step and stays open,
      so the beam must stay castable. Designed.
    * **a recharged toybot.** 4581 counts a beam, not which toybot it reached, so the station marks
      the toybot nearest the beam that no beam has reached yet and plays the client's own
      "Recharged - Toybot Change Display Name" (Spell4 77311) on it. Designed.
    * **the station's end.** With the 22nd toybot the client's "Toybots Start Knockdown" (Spell4
      77731) plays on the store's toybots, once, when 4581 succeeds; the boost goes with it.

  The toybots' 22 places are the run's instance document's (`instances/protostar-supermall.json`, PR
  #408); the station's own data (`BezgelorWorld.WinterfestStations`) holds its centre and spells. What
  is ours is in `docs/design/designed-values.md`, "The Winterfest mall stations".
  """

  use BezgelorWorld.Script, map: 3094

  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.WinterfestStations

  @event WinterfestStations.event()
  @station 4581
  @timer 4509
  @sweep :boost_sweep
  @sweep_ms 2_000

  @initial %{open?: false, timed_out?: false, recharged: MapSet.new()}

  @impl true
  def on_load(_ctx), do: {[], @initial}

  # The station opened: every living member gets the boost, the sweep starts. A second open (the
  # station re-announced while open) arms no second sweep, so the sweep runs once per period.
  @impl true
  def on_public_event_objective(@event, @station, :active, 0, ctx) do
    data = station_data()
    state = current(ctx)

    grants =
      for p <- Context.players(ctx),
          p.alive?,
          not Context.has_aura?(ctx, p.guid, data[:boost_spell]),
          do: {:apply_aura, p.guid, data[:boost_spell]}

    timers = if state.open?, do: [], else: [{:timer, @sweep, @sweep_ms}]
    {grants ++ timers, %{state | open?: true}}
  end

  # A beam reached a toybot: the nearest one no beam has reached yet takes the client's recharged spell.
  # (The station's last toybot's knockdown plays once, with the station's success.)
  def on_public_event_objective(@event, @station, :active, _count, ctx) do
    data = station_data()
    state = current(ctx)

    case unmarked_toybot(ctx, state.recharged) do
      nil ->
        :ok

      guid ->
        {[{:apply_aura, guid, data[:recharged_spell]}],
         %{state | recharged: MapSet.put(state.recharged, guid)}}
    end
  end

  # The station is done: the client's knockdown plays once on a success, and the boost goes.
  def on_public_event_objective(@event, @station, status, _count, ctx)
      when status in [:succeeded, :failed] do
    state = current(ctx)
    actions = knockdown(ctx, station_data(), status == :succeeded and not state.timed_out?)

    {actions ++ [{:cancel_timer, @sweep}] ++ unboost(ctx), %{state | open?: false}}
  end

  # The countdown ran out while the station is open: the step ends, so the run moves on, and the
  # station is not won (the run's time goal failed). The knockdown does not play for it.
  def on_public_event_objective(@event, @timer, :failed, _count, ctx) do
    state = current(ctx)

    if state.open?,
      do: {[{:public_event, :succeed, @event, @station}], %{state | timed_out?: true}},
      else: :ok
  end

  def on_public_event_objective(_event, _objective, _status, _count, _ctx), do: :ok

  # A member who joins the running station gets the boost on arrival.
  @impl true
  def on_add_to_map(%{type: :player, guid: guid}, ctx) do
    state = current(ctx)

    if state.open?,
      do: [{:apply_aura, guid, station_data()[:boost_spell]}],
      else: :ok
  end

  def on_add_to_map(_entity, _ctx), do: :ok

  # The boost sweep: every living member who lacks it gets it, while 4581 is open.
  @impl true
  def on_timer(@sweep, _data, ctx) do
    state = current(ctx)
    boost = station_data()[:boost_spell]

    if state.open? do
      grants =
        for p <- Context.players(ctx),
            p.alive?,
            not Context.has_aura?(ctx, p.guid, boost),
            do: {:apply_aura, p.guid, boost}

      {grants ++ [{:timer, @sweep, @sweep_ms}], state}
    else
      :ok
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok

  # The run ended: nobody keeps the station's boost, and the next station starts clean.
  @impl true
  def on_public_event_finish(@event, _result, ctx) do
    # Only a run in which the station was open has a boost to take off (a closed station sends nothing).
    if current(ctx).open?,
      do: {[{:cancel_timer, @sweep}] ++ unboost(ctx), @initial},
      else: {[], @initial}
  end

  def on_public_event_finish(_event, _result, _ctx), do: :ok

  defp current(ctx), do: Context.state(ctx) || @initial

  defp station_data, do: WinterfestStations.station(:batteries) || %{}

  defp unmarked_toybot(ctx, marked) do
    positions = for p <- Context.players(ctx), p.alive?, do: p.position

    ctx
    |> Context.creatures(toybot())
    |> Enum.reject(&MapSet.member?(marked, &1.guid))
    |> Enum.flat_map(fn toybot ->
      for position <- positions, do: {distance(toybot.position, position), toybot.guid}
    end)
    |> case do
      [] -> nil
      pairs -> pairs |> Enum.min_by(&elem(&1, 0)) |> elem(1)
    end
  end

  # The client's "Toybots Start Knockdown" on every toybot of the store, once the station succeeds.
  defp knockdown(ctx, data, true) do
    for toybot <- Context.creatures(ctx, toybot()),
        do: {:apply_aura, toybot.guid, data[:knockdown_spell]}
  end

  defp knockdown(_ctx, _data, false), do: []

  defp unboost(ctx) do
    boost = station_data()[:boost_spell]

    for p <- Context.players(ctx), do: {:remove_aura, p.guid, boost}
  end

  defp toybot, do: Map.get(station_data(), :toybot) || 68_226

  defp distance({x1, y1, z1}, {x2, y2, z2}) do
    :math.sqrt((x1 - x2) * (x1 - x2) + (y1 - y2) * (y1 - y2) + (z1 - z2) * (z1 - z2))
  end
end
