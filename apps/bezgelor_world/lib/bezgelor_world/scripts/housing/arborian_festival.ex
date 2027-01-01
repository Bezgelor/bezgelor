defmodule BezgelorWorld.Scripts.Housing.ArborianFestival do
  @moduledoc """
  The Arborian Festival (HousingPlugItem 549, a 1x2 plot plug; GitHub #1020), a festival of the Aurin with food
  and a place to dance (text 741335). A finished plug stands the Arborian Vittles Cart and the two sides of the
  Arborian Gate (`BezgelorWorld.Housing.Plugs.prop_units/2`, `BezgelorWorld.Zone.HousingRooms`); this script brings the
  festival's Aurin and gives the food. Research: `docs/research/2026-12-25-housing-festival-refugees-duel.md`.

  **From the client tables** (reference):

    * The units: Matria Sagebloom (Creature2 72950), Arborian Revelers (72948, 72949), drunk ones (72959, 72960) and three
      veggie sprouts (72954 to 72956). Their lines are gossip sets, which the client shows by itself.
    * The Evacuation Notice (72952) asks whether to send the Aurin away (Spell4 83851, text 741401) and the Assembly
      Notice (72953) whether to call some for a festival (83852, text 741403), yes or no. The client shows both to the residence's owner alone.
    * The cart is used in 2 s, "Collecting".

  **From the client's own pictures of the plug** (reference, to a metre or two): that Aurin dance on the round floor before
  the stage, and about where.

  **Designed** (docs/design/designed-values.md, "Arborian Festival"): what the cart gives and how often, who dances, drinks
  and sleeps, where Matria Sagebloom, the drunk ones, the sprouts and the notices are, that a festival begins with its Aurin
  there, and that the residence keeps the answer for its plot. Logs `[Script] ArborianFestival`.
  """
  use BezgelorWorld.Script, map: 1229

  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.Housing.PlugUnits

  @plug 549
  # The plug's unit the others are placed from.
  @gate 72_940
  @cart 72_946

  @evacuation 72_952
  @assembly 72_953
  @evacuate 83_851
  @assemble 83_852

  # Aurin Sweetbread (its tooltip is text 218134).
  @sweetbread 14_621
  @loaf_ms 60_000

  @look_ms 2_000
  # The notices are this near to their festival's gate (m).
  @gate_reach 20.0

  # StandState and Emotes row of a pose that is held.
  @dance {7, 34}
  @tribal_dance {7, 297}
  @drink {7, 5}
  @sleep {2, 32}

  # Who is at a festival: Creature2 id, the place in the cell, the yaw and the pose.
  @aurin %{
    matria: {72_950, {-6.3, 3.0, -22.7}, 2.4, @tribal_dance},
    dancer_1: {72_949, {-12.8, 3.0, -17.3}, -0.9, @dance},
    dancer_2: {72_949, {-9.9, 3.0, -16.8}, -0.4, @dance},
    dancer_3: {72_948, {-5.7, 3.0, -17.9}, 0.8, @dance},
    dancer_4: {72_949, {-4.5, 2.9, -19.2}, 1.2, @dance},
    drinker: {72_948, {-10.7, 2.9, -13.6}, -0.3, @drink},
    guest: {72_948, {-0.9, 2.9, -21.5}, 1.7, nil},
    drunk_1: {72_959, {-10.0, 3.0, -26.5}, 0.5, @sleep},
    drunk_2: {72_960, {-6.0, 3.0, -26.3}, -0.6, @sleep},
    celery: {72_954, {-7.5, 3.0, -16.2}, 0.2, nil},
    radish: {72_955, {-12.9, 3.0, -22.0}, -1.9, nil},
    carrot: {72_956, {-4.0, 2.9, -23.2}, 2.1, nil}
  }

  # The notices lie on the shelf of the platform by the way in, one at a time.
  @notice_place {-1.3, 5.3, 17.5}
  @notices %{
    evacuation: {@evacuation, @notice_place, 0.0, nil},
    assembly: {@assembly, @notice_place, 0.0, nil}
  }

  @units Map.merge(@aurin, @notices)

  @doc "The festival's units: who => `{Creature2 id, the place in the cell, yaw, {stand state, emote} | nil}`."
  def units, do: @units

  @doc "Who is on the plot, with its Aurin sent away (`true`) or not."
  @spec members(boolean()) :: [atom()]
  def members(true), do: [:assembly]
  def members(false), do: [:evacuation | Map.keys(@aurin)]

  @doc "The Spell4 ids of the two notices' questions."
  def spells, do: %{evacuate: @evacuate, assemble: @assemble}

  @doc "The Item2 id of the cart's food, and how long until it gives the same player another (ms)."
  def food, do: {@sweetbread, @loaf_ms}

  # `served`: player => when the cart last gave them a loaf (monotonic ms).
  @impl true
  def on_load(_ctx), do: {[{:timer, :look, 0}], %{gates: [], served: %{}}}

  # -- the Aurin ------------------------------------------------------------------------------------------

  @impl true
  def on_timer(:look, _data, ctx) do
    state = Context.state(ctx)
    gates = Context.creatures(ctx, @gate)
    guids = Enum.map(gates, & &1.guid)

    gone =
      for gate <- state.gates -- guids,
          who <- Map.keys(@units),
          action <- PlugUnits.despawn(ctx, {gate, who}),
          do: action

    {gone ++ Enum.flat_map(gates, &populate(ctx, &1)) ++ [{:timer, :look, @look_ms}],
     %{state | gates: guids}}
  end

  def on_timer(_name, _data, _ctx), do: :ok

  defp populate(ctx, %{guid: guid} = gate) do
    members = members(evacuated?(ctx, gate))

    Enum.flat_map(@units, fn {who, unit} ->
      here? = Enum.any?(Context.spawned(ctx, {guid, who}), &Context.creature(ctx, &1))

      cond do
        who in members and not here? -> bring(gate, who, unit)
        who not in members and here? -> PlugUnits.despawn(ctx, {guid, who})
        true -> []
      end
    end)
  end

  defp bring(%{guid: guid} = gate, who, {creature_id, offset, yaw, pose}) do
    unit = {:spawned, {guid, who}}

    [
      {:spawn, creature_id, PlugUnits.place(gate, @plug, :room_door, offset),
       tag: {guid, who}, yaw: yaw, keep_height: true, socket_id: gate.socket_id},
      {:set_flags, unit, %{passive: true, stationary: true, invulnerable: true}}
    ] ++ pose(unit, pose)
  end

  defp pose(_unit, nil), do: []
  defp pose(unit, {stand, emote}), do: [{:stand_state, unit, stand, emote, :held}]

  # -- the notices ----------------------------------------------------------------------------------------

  @impl true
  def on_interaction_answer(player, spell4_id, :succeeded, ctx)
      when spell4_id in [@evacuate, @assemble] do
    with true <- Context.residence_owner?(ctx, player),
         %{position: at} <- Context.player(ctx, player),
         %{} = gate <- PlugUnits.nearest(ctx, @gate, at, @gate_reach) do
      away = if spell4_id == @evacuate, do: 1, else: 0

      [
        {:log, :info, "the Aurin of plot #{gate.plot} are sent away: #{away == 1}"},
        {:residence_keeps, key(gate), away},
        {:timer, :look, 0}
      ]
    else
      _ -> :ok
    end
  end

  def on_interaction_answer(_player, _spell4_id, _answer, _ctx), do: :ok

  defp evacuated?(ctx, gate), do: Context.kept(ctx, key(gate)) == 1
  defp key(%{plot: plot}), do: "#{plot}:festival"

  # -- the cart -------------------------------------------------------------------------------------------

  @impl true
  def on_activate(%{guid: player}, %{creature_id: @cart}, kind, ctx)
      when kind in [:activate, :plain] do
    %{served: served} = state = Context.state(ctx)
    now = Context.now(ctx)

    if now - Map.get(served, player, now - @loaf_ms) >= @loaf_ms,
      do:
        {[{:give_item, player, @sweetbread, 1}], %{state | served: Map.put(served, player, now)}},
      else: :ok
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok
end
