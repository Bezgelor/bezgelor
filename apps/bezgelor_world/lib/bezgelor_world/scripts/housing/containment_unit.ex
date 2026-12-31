defmodule BezgelorWorld.Scripts.Housing.ContainmentUnit do
  @moduledoc """
  The Containment Unit (HousingPlugItem 525, a 1x1 plot plug; GitHub #1020), "Store the shades found in haunted
  decor": the spirits of the Shade's Eve decor, the Shade Trap that catches them and the unit they are kept in.
  Research: `docs/research/2026-12-23-housing-useful-plugs.md`.

  **From the client tables** (reference):

    * Three decor (Jack Shade Effigy 1750 and the two Shade's Eve Masks, 1805 and 1806) carry the unit Haunted Decor
      (Creature2 66004), "Cleansing" for 1 s; Haunted (Spell4 75495) is what is seen on it. The haunted trees carry
      another unit (65890) and have no spirit.
    * A Shade Trap (decor 1807, unit 66014) pulls the haunting out of up to 10 haunted decor or loose spirits
      within 10 m (75511) and is then full (75520). Whoever collects it (75521, 2 s) carries the spirit: Ghastly
      Distraction (75581) disorients them for 18 s, "Use the Containment Unit landscape enhancement to capture the
      spirits before they escape."
    * The Containment Unit (66057, 1 s) takes it (75718 ends the distraction) and gives Spirit Form (75582, "lighter,
      faster, and can soar to greater heights", 5 min).
    * There are four spirits: Shadeling, Will o' Whim, Spooker and Ghastly Skeleton, each with a loose unit, a carried
      spell of 19 s, a captured unit and an achievement without a name (5579, 5582 to 5584) that shows it; all four
      are "Geist Muster" (5585).

  **Designed** (docs/design/designed-values.md, "The Containment Unit"): which spirit comes (the four in turn, so four
  captures complete the set), how long a decor stays quiet, how the trap is seen to draw a spirit in, and where the
  units stand. Logs `[Script] ContainmentUnit`.
  """
  use BezgelorWorld.Script, map: 1229

  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.Housing.PlugUnits

  @haunted_decor 66_004
  @trap 66_014
  @unit 66_057
  @trapped_spirits 66_058

  # On the decor, on the trap, on who carries, on the unit, on who has brought one in.
  @haunted 75_495
  @full 75_520
  @distraction 75_581
  @stored 75_601
  @spirit_form 75_582

  # The four, in the order they come.
  @spirits [
    %{loose: 66_093, carry: 75_678, captured: 66_145, achievement: 5_579},
    %{loose: 66_094, carry: 75_679, captured: 66_146, achievement: 5_582},
    %{loose: 66_097, carry: 75_680, captured: 66_147, achievement: 5_583},
    %{loose: 66_098, carry: 75_681, captured: 66_148, achievement: 5_584}
  ]

  # The trap's reach (Spell4AoeTargetConstraints 116) and how long the distraction lasts.
  @trap_reach 10.0
  @carry_ms 18_000

  @look_ms 2_000
  # A decor that lost its spirit is haunted again after this; a spirit let out by hand stays this long.
  @quiet_ms 30_000
  @loose_ms 20_000
  # A spirit on its way into a trap.
  @drawn_ms 1_500
  @drawn_speed 6.0
  # The unit's plot (m).
  @plot_reach 25.0

  @doc "The four spirits, in the order they come."
  def spirits, do: @spirits

  @doc "The spells: on a haunted decor, on a full trap, on who carries a spirit, on who has brought one in."
  def spells,
    do: %{haunted: @haunted, full: @full, distraction: @distraction, spirit_form: @spirit_form}

  @doc "How long a decor stays quiet once its spirit is gone (ms)."
  def quiet_ms, do: @quiet_ms

  @impl true
  def on_load(_ctx),
    do:
      {[{:timer, :look, @look_ms}],
       %{
         haunted: %{},
         quiet: %{},
         loose: %{},
         full: %{},
         carrying: %{},
         traps: [],
         units: [],
         next: 0
       }}

  # -- using them -------------------------------------------------------------------------------------------

  # Cleansing a haunted decor lets its spirit out, for a trap near by to catch.
  @impl true
  def on_activate(player, %{creature_id: @haunted_decor, guid: decor} = unit, kind, ctx)
      when kind in [:activate, :plain] do
    state = Context.state(ctx)

    case state.haunted do
      %{^decor => spirit} ->
        {[{:log, :info, "#{player.name} let a spirit (#{spirit.loose}) out of decor #{decor}"}] ++
           leave_decor(decor) ++
           let_out(decor, unit.position, spirit) ++ [{:timer, {:gone, decor}, @loose_ms}],
         state
         |> quieten(decor, ctx)
         |> put_in([:loose, decor], %{spirit: spirit, at: unit.position})}

      _ ->
        :ok
    end
  end

  # Collecting a full trap: the spirit is on who collects it for 18 s (75521 puts the distraction on them).
  def on_activate(%{guid: player} = view, %{creature_id: @trap, guid: trap}, kind, ctx)
      when kind in [:activate, :plain] do
    state = Context.state(ctx)

    case state do
      %{full: %{^trap => spirit}, carrying: carrying} when not is_map_key(carrying, player) ->
        {[
           {:log, :info, "#{view.name} collected a spirit (#{spirit.loose}) from trap #{trap}"},
           {:remove_aura, trap, @full, :any},
           # From the trap: it is the caster, not the player. (The distraction only disorients, which stops no cast.)
           {:apply_aura, player, spirit.carry, trap},
           {:timer, {:escaped, player}, @carry_ms}
         ],
         %{
           state
           | full: Map.delete(state.full, trap),
             carrying: Map.put(carrying, player, spirit)
         }}

      _ ->
        :ok
    end
  end

  # The unit takes the spirit in (75718 ends the distraction and gives the Spirit Form).
  def on_activate(%{guid: player} = view, %{creature_id: @unit} = unit, kind, ctx)
      when kind in [:activate, :plain] do
    state = Context.state(ctx)

    case Map.pop(state.carrying, player) do
      {nil, _} ->
        :ok

      {spirit, carrying} ->
        captured = PlugUnits.nearest(ctx, spirit.captured, unit.position, @plot_reach)
        swirl = PlugUnits.nearest(ctx, @trapped_spirits, unit.position, @plot_reach)

        {[
           {:log, :info, "#{view.name} stored a spirit (#{spirit.captured})"},
           {:cancel_timer, {:escaped, player}}
         ] ++
           PlugUnits.put_away(ctx, player, [spirit.carry]) ++
           if(swirl, do: [{:apply_aura, swirl.guid, @stored}], else: []) ++
           if(captured,
             do: [{:touch, player, captured.guid}, {:show_to, player, captured.guid}],
             else: []
           ), %{state | carrying: carrying}}
    end
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  @doc """
  Whether a press of `unit` by `player` is refused before its cast: collecting a trap with no spirit in it, or with one
  on the player already, and using the unit with none. Their spells would disorient the player, or give the Spirit
  Form, for nothing.
  """
  def refuses_unit?(player, unit, %{full: full, traps: traps, units: units, carrying: carrying}) do
    (unit in traps and (not is_map_key(full, unit) or is_map_key(carrying, player))) or
      (unit in units and not is_map_key(carrying, player))
  end

  # -- the haunting ----------------------------------------------------------------------------------------

  @impl true
  def on_timer(:look, _data, ctx) do
    {hauntings, state} = haunt(Context.state(ctx), ctx)
    {catches, state} = catch_spirits(state, ctx)
    # A captured spirit is seen by who has captured one of its kind.
    uncaught = PlugUnits.hide_unearned(ctx, Map.new(@spirits, &{&1.captured, &1.achievement}))
    {hauntings ++ catches ++ uncaught ++ [{:timer, :look, @look_ms}], state}
  end

  # The 18 s are over: the spirit is free, and gone.
  def on_timer({:escaped, player}, _data, ctx) do
    state = Context.state(ctx)

    case Map.pop(state.carrying, player) do
      {nil, _} ->
        :ok

      {spirit, carrying} ->
        {PlugUnits.put_away(ctx, player, [spirit.carry]), %{state | carrying: carrying}}
    end
  end

  # A spirit nothing caught.
  def on_timer({:gone, decor}, _data, ctx) do
    state = Context.state(ctx)
    {PlugUnits.despawn(ctx, {:spirit, decor}), %{state | loose: Map.delete(state.loose, decor)}}
  end

  # A spirit that has come to its trap.
  def on_timer({:drawn, decor}, _data, ctx), do: PlugUnits.despawn(ctx, {:spirit, decor})

  def on_timer(_name, _data, _ctx), do: :ok

  @impl true
  def on_remove_from_map(%{type: :player, same_instance?: true}, _ctx), do: :ok

  def on_remove_from_map(%{type: :player, guid: player}, ctx) do
    state = Context.state(ctx)

    case Map.pop(state.carrying, player) do
      {nil, _} ->
        :ok

      {spirit, carrying} ->
        {[
           {:cancel_timer, {:escaped, player}}
           | PlugUnits.put_away(ctx, player, [@distraction, spirit.carry])
         ], %{state | carrying: carrying}}
    end
  end

  def on_remove_from_map(_entity, _ctx), do: :ok

  # Every haunted decor that is not quiet has a spirit, the four in turn.
  defp haunt(state, ctx) do
    now = Context.now(ctx)
    decor = for %{guid: guid} <- Context.creatures(ctx, @haunted_decor), do: guid
    traps = for %{guid: guid} <- Context.creatures(ctx, @trap), do: guid

    # What was put away is forgotten.
    state = %{
      state
      | traps: traps,
        units: for(%{guid: guid} <- Context.creatures(ctx, @unit), do: guid),
        haunted: Map.take(state.haunted, decor),
        quiet: state.quiet |> Map.take(decor) |> Map.filter(fn {_, until} -> until > now end),
        full: Map.take(state.full, traps)
    }

    decor
    |> Enum.reject(&(is_map_key(state.haunted, &1) or is_map_key(state.quiet, &1)))
    |> Enum.reduce({[], state}, fn guid, {actions, state} ->
      spirit = Enum.at(@spirits, rem(state.next, length(@spirits)))

      {actions ++ [{:apply_aura, guid, @haunted}],
       %{state | haunted: Map.put(state.haunted, guid, spirit), next: state.next + 1}}
    end)
  end

  # An empty trap takes the nearest spirit within its reach: a loose one, or one out of a haunted decor.
  defp catch_spirits(state, ctx) do
    ctx
    |> Context.creatures(@trap)
    |> Enum.reject(&is_map_key(state.full, &1.guid))
    |> Enum.reduce({[], state}, fn %{guid: trap, position: at}, {actions, state} ->
      case nearest_spirit(state, ctx, at) do
        nil ->
          {actions, state}

        {decor, spirit, from} ->
          loose? = is_map_key(state.loose, decor)

          out =
            if loose?,
              do: [{:cancel_timer, {:gone, decor}}],
              else: leave_decor(decor) ++ let_out(decor, from, spirit)

          caught =
            out ++
              [
                {:log, :info, "trap #{trap} caught a spirit (#{spirit.loose}) of decor #{decor}"},
                {:move_to, {:spawned, {:spirit, decor}}, at, @drawn_speed},
                {:timer, {:drawn, decor}, @drawn_ms},
                {:apply_aura, trap, @full}
              ]

          state =
            if loose?,
              do: %{state | loose: Map.delete(state.loose, decor)},
              else: quieten(state, decor, ctx)

          {actions ++ caught, %{state | full: Map.put(state.full, trap, spirit)}}
      end
    end)
  end

  defp nearest_spirit(state, ctx, at) do
    loose = for {decor, %{spirit: spirit, at: from}} <- state.loose, do: {decor, spirit, from}

    haunted =
      for %{guid: decor, position: from} <- Context.creatures(ctx, @haunted_decor),
          %{^decor => spirit} <- [state.haunted],
          do: {decor, spirit, from}

    (loose ++ haunted)
    |> Enum.filter(fn {_, _, from} -> Context.distance(from, at) <= @trap_reach end)
    |> Enum.min_by(fn {_, _, from} -> Context.distance(from, at) end, fn -> nil end)
  end

  defp leave_decor(decor), do: [{:remove_aura, decor, @haunted, :any}]

  defp let_out(decor, {x, y, z}, spirit),
    do: [{:spawn, spirit.loose, {x, y + 0.5, z}, tag: {:spirit, decor}, keep_height: true}]

  defp quieten(state, decor, ctx),
    do: %{
      state
      | haunted: Map.delete(state.haunted, decor),
        quiet: Map.put(state.quiet, decor, Context.now(ctx) + @quiet_ms)
    }
end
