defmodule BezgelorWorld.Scripts.Housing.BotWorkshop do
  @moduledoc """
  The Bot Workshop (HousingPlugItem 266, a 1x2 plot plug; GitHub #1020). A finished plug stands the Scrapyard Workbench
  (Creature2 39333) and the Construct AI Station (45512) (`BezgelorWorld.Housing.Plugs.prop_units/2`).
  Research: `docs/research/2026-12-24-housing-scenery-plugs.md`.

  **From the client tables** (reference; there the plug is the "1x2 Robot Scrapyard"):

    * The workbench casts "Spiderbot Disguise" itself (Spell4 41433, 5 minutes). Who wears it cannot use the station.
    * The Construct AI Station opens the "Drone AI CSI" (44518), an interaction with an end that succeeds or fails.
    * The scrapyard has two constructs, "Construct Friendly" (Creature2 45538) and "Construct Hostile" (45531), of
      level 6.

  **Designed** (docs/design/designed-values.md, "Bot Workshop"): that a reprogrammed construct is the friendly one, which
  goes along with its player for three minutes, and a botched one the hostile one, which attacks them and is taken away
  after a minute; that a station has one construct out at a time. The disguise ends when its player leaves the residence;
  it has no buff icon, so a bar with one button takes it off (`BezgelorWorld.Spell.AuraEffects`).
  Logs `[Script] BotWorkshop`.
  """
  use BezgelorWorld.Script, map: 1229

  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.Housing.PlugUnits

  @plug 266
  @workbench 39_333
  @station 45_512
  @disguise 41_433
  @reprogram 44_518
  @friendly 45_538
  @hostile 45_531

  @friendly_ms 180_000
  @hostile_ms 60_000
  @reach 12.0
  # On the floor of the cell, before the station.
  @appears {-5.5, 0.6, 0.1}

  @doc "The workbench's, the station's and the two constructs' Creature2 ids."
  def units,
    do: %{workbench: @workbench, station: @station, friendly: @friendly, hostile: @hostile}

  @doc "The Spell4 ids of the disguise and of the station's interaction."
  def spells, do: %{disguise: @disguise, reprogram: @reprogram}

  @doc "How long a construct stays (ms)."
  def stay_ms, do: %{friendly: @friendly_ms, hostile: @hostile_ms}

  # `out`: station => `{player, :friendly | :hostile}`, the construct it has out.
  @impl true
  def on_load(_ctx), do: {[], %{out: %{}}}

  @impl true
  def on_interaction_answer(player, @reprogram, answer, ctx)
      when answer in [:succeeded, :failed] do
    state = Context.state(ctx)

    with %{position: at} <- Context.player(ctx, player),
         %{guid: station} = unit <- PlugUnits.nearest(ctx, @station, at, @reach),
         false <- out?(ctx, station, state.out[station]),
         # (a player has one construct, whichever of two workshops it is from)
         false <- answer == :succeeded and Context.companion?(ctx, player, @friendly) do
      place = PlugUnits.place(unit, @plug, :construct_ai_station, @appears)
      kind = if answer == :succeeded, do: :friendly, else: :hostile

      {[{:log, :info, "#{player} reprogrammed the construct of #{station}: #{kind}"}] ++
         comes(kind, player, station, place) ++ [PlugUnits.watch(station)],
       put_in(state.out[station], {player, kind})}
    else
      _ -> :ok
    end
  end

  def on_interaction_answer(_player, _spell4_id, _answer, _ctx), do: :ok

  defp comes(:friendly, player, station, place),
    do: [{:companion, player, @friendly, place}, {:timer, {:over, station}, @friendly_ms}]

  defp comes(:hostile, player, station, place),
    do: [
      {:spawn, @hostile, place, tag: station, keep_height: true, experience: false},
      # (A map script's spawn is nobody's add: only the flag keeps its loot away, `Zone.Loot`.)
      {:set_flags, {:spawned, station}, %{no_loot: true, no_experience: true}},
      {:engage, {:spawned, station}, player},
      {:timer, {:over, station}, @hostile_ms}
    ]

  # Is the construct the station sent out still there?
  defp out?(_ctx, _station, nil), do: false
  defp out?(ctx, _station, {player, :friendly}), do: Context.companion?(ctx, player, @friendly)

  defp out?(ctx, station, {_player, :hostile}),
    do:
      Enum.any?(
        Context.spawned(ctx, station),
        &match?(%{alive?: true}, Context.creature(ctx, &1))
      )

  defp goes(_ctx, _station, nil), do: []
  defp goes(_ctx, _station, {player, :friendly}), do: [{:dismiss_companion, player, @friendly}]
  defp goes(_ctx, station, {_player, :hostile}), do: [{:despawn, {:alive, {:spawned, station}}}]

  @impl true
  def on_timer({:over, station}, _data, ctx), do: over(ctx, station)

  # The construct goes with its plug.
  def on_timer({:watch, station}, _data, ctx) do
    cond do
      Context.state(ctx).out[station] == nil -> :ok
      Context.creature(ctx, station) -> [PlugUnits.watch(station)]
      true -> over(ctx, station)
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok

  defp over(ctx, station) do
    state = Context.state(ctx)

    {goes(ctx, station, state.out[station]) ++ [{:cancel_timer, {:over, station}}],
     %{state | out: Map.delete(state.out, station)}}
  end

  @impl true
  def on_remove_from_map(%{type: :player, same_instance?: true}, _ctx), do: :ok

  def on_remove_from_map(%{type: :player, guid: player}, ctx) do
    state = Context.state(ctx)
    {theirs, others} = Map.split_with(state.out, fn {_station, {who, _kind}} -> who == player end)

    {Enum.flat_map(theirs, fn {station, out} -> goes(ctx, station, out) end) ++
       PlugUnits.put_away(ctx, player, [@disguise]), %{state | out: others}}
  end

  def on_remove_from_map(_entity, _ctx), do: :ok
end
