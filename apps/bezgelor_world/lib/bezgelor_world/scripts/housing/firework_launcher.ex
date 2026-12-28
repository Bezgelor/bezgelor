defmodule BezgelorWorld.Scripts.Housing.FireworkLauncher do
  @moduledoc """
  The Firework Launcher (HousingPlugItem 159, a 1x1 plot plug; GitHub #1020). A finished plug stands The Launcher
  (Creature2 56345) at the lever and its five Launchers (56337 to 56340, 56343) on the cell's flares
  (`BezgelorWorld.Housing.Plugs.prop_units/2`). Research: `docs/research/2026-12-23-housing-useful-plugs.md`.

  **From the client tables** (reference):

    * The lever is used with Spell4 62912 "Housing - Activate Fireworks Launcher" (5 m), whose cooldown and whose
      lasting effect are both 25 s: one show. What the show was is a signal to retail's server script.
    * The fireworks are the client's four "[Flavor] Fireworks" spells (77572 to 77575: orange, blue, green, red;
      6.7 s each, with their sound), and VisualEffect 31388, a show of the housing sky
      (`Sky_Housing_Fireworks_ORE_000`), which lasts 25 s. No table names either for the launchers.

  **Designed** (docs/design/designed-values.md, "Firework Launcher"): a use of the lever starts the sky show over
  the boards in the middle of the plot, and the five launchers fire in turn, twice round, a firework every two
  seconds, each in the next of the four colours; the last one is out as the 25 s end. A lever whose show is
  running does nothing. Logs `[Script] FireworkLauncher`.
  """
  use BezgelorWorld.Script, map: 1229

  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.Housing.PlugUnits

  @lever 56_345
  @launchers [56_337, 56_338, 56_339, 56_340, 56_343]
  # The launcher on the boards, over which the sky show plays.
  @middle 56_343

  # Orange, blue, green, red.
  @fireworks [77_572, 77_573, 77_574, 77_575]
  @sky_show 31_388

  @show_ms 25_000
  @step_ms 2_000
  @shots 10
  # Every launcher of a plot is within this of its lever (the farthest is 17 m away), and the next plot's lever
  # is nearer to its own launchers (m).
  @plot_reach 20.0

  @doc "The lever's Creature2 id."
  def lever, do: @lever

  @doc "The five launchers' Creature2 ids, in the order they fire."
  def launchers, do: @launchers

  @doc "The fireworks' Spell4 ids: orange, blue, green, red."
  def fireworks, do: @fireworks

  @doc "The VisualEffect of the sky show."
  def sky_show, do: @sky_show

  @doc "How long a show lasts (ms): the lever's cooldown."
  def show_ms, do: @show_ms

  @doc "The fireworks of a show: `[{ms from its start, launcher's Creature2 id, Spell4 id}]`."
  @spec show() :: [{non_neg_integer(), pos_integer(), pos_integer()}]
  def show do
    for n <- 0..(@shots - 1) do
      {n * @step_ms, Enum.at(@launchers, rem(n, length(@launchers))),
       Enum.at(@fireworks, rem(n, length(@fireworks)))}
    end
  end

  @impl true
  def on_load(_ctx), do: {[], %{running: %{}}}

  @impl true
  def on_activate(%{guid: player}, %{creature_id: @lever, guid: lever, position: at}, kind, ctx)
      when kind in [:activate, :plain] do
    %{running: running} = state = Context.state(ctx)

    if Map.has_key?(running, lever) do
      :ok
    else
      launchers = launchers_near(ctx, at)

      shots =
        for {ms, creature_id, spell} <- show(), unit = launchers[creature_id], unit != nil do
          {:timer, {:fire, unit, ms}, ms, spell}
        end

      sky = if unit = launchers[@middle], do: [{:visual_effect, unit, @sky_show}], else: []

      {[{:log, :info, "#{player} set off the fireworks of lever #{lever}"} | sky] ++
         shots ++ [{:timer, {:over, lever}, @show_ms}],
       %{state | running: Map.put(running, lever, player)}}
    end
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  @impl true
  def on_timer({:fire, unit, _ms}, spell, ctx) do
    if Context.creature(ctx, unit),
      do: [{:cast, unit, spell, unit, visual_only: true, visual_target: true}],
      else: :ok
  end

  def on_timer({:over, lever}, _data, ctx) do
    state = Context.state(ctx)
    {[], %{state | running: Map.delete(state.running, lever)}}
  end

  def on_timer(_name, _data, _ctx), do: :ok

  # The launchers of the lever's plot, Creature2 id => unit: of each, the nearest to the lever.
  defp launchers_near(ctx, at) do
    for creature_id <- @launchers,
        %{guid: guid} <- [PlugUnits.nearest(ctx, creature_id, at, @plot_reach)],
        into: %{},
        do: {creature_id, guid}
  end
end
