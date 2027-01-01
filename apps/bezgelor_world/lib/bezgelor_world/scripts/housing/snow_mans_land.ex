defmodule BezgelorWorld.Scripts.Housing.SnowMansLand do
  @moduledoc """
  Snow Man's Land (HousingPlugItem 547, a 1x2 plot plug; GitHub #1020), two snow forts and something to throw at the
  Lopps in them (text 741316). A finished plug stands the Shovel (Creature2 73127,
  `BezgelorWorld.Housing.Plugs.prop_units/2`); this script brings the Lopp Vandals, the Lopp Plushie that calls them back
  (`BezgelorWorld.Scripts.Housing.PlugCrew`), and gives who is among the forts the bar with the snowballs.
  Research: `docs/research/2026-12-25-housing-lopp-snow.md`.

  **From the client tables** (reference):

    * The Lopp Vandals (73132), whose GossipSet has them taunt by themselves.
    * The Shovel asks "Evict" (Spell4 84033) and the Plushie (73128) "Summon" (84034), yes or no, both of the residence's
      owner alone.
    * "Snow Fort" (84037) shows a bar in the place of the action bar, with one button: "Snow Ball Barrage" (84032), which
      knocks down up to five in a lane 15 m long for 3 s, Lopp Vandals and players
      (`BezgelorWorld.Spell.AoeTargets`), and is ready again after 5 s. No unit gives the bar.
    * The Triple-Scoop Special (6902) is for three Lopps with one barrage
      (`BezgelorWorld.Scripts.Housing.SnowBallBarrage`).

  **From the client's own pictures of the plug** (reference, to a metre or two): that figures stand at the foot of the
  Dominion's tower, and about where.

  **Designed** (docs/design/designed-values.md, "Snow Man's Land"): how many Vandals there are, that the three of a fort
  stand in a line, where the Exiles' three are, where the Shovel and the Plushie are, that being among the forts gives the
  bar and leaving them takes it, that a snowball knocks down only players who have the bar themselves
  (`BezgelorWorld.Spell.AoeTargets`) and leaves each alone for 10 s after a hit (`BezgelorWorld.Spell.DiminishingReturns`),
  and that the residence keeps the answer for its plot. Logs `[Script] SnowMansLand`.
  """
  use BezgelorWorld.Script, map: 1229

  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.Housing.{PlugCrew, PlugUnits}

  require Logger

  @shovel 73_127
  @plushie 73_128
  @vandal 73_132

  @evict 84_033
  @summon 84_034
  @snow_fort 84_037

  # How often it looks who is there: with the plug, and without one.
  @look_ms 1_000
  @idle_ms 2_000

  # The forts' ground from the middle of the plot (m): who comes in within the first gets the bar, who is outside the
  # second has left.
  @inside {13.0, 29.0}
  @outside {16.0, 32.0}
  # Up on the towers is among the forts; a room under a plot is not.
  @height 25.0

  @places %{
    # At the foot of the Dominion's tower, before its door and in line with it.
    dominion_1: {@vandal, {5.2, -0.05, -22.0}, 2.91, nil},
    dominion_2: {@vandal, {8.3, 0.02, -20.2}, 2.75, nil},
    dominion_3: {@vandal, {2.1, -0.1, -23.8}, 3.05, nil},
    # In the Exiles' yard.
    exile_1: {@vandal, {-2.8, -0.1, 24.5}, -0.11, nil},
    exile_2: {@vandal, {0.6, -0.1, 22.6}, 0.03, nil},
    exile_3: {@vandal, {4.0, -0.1, 20.7}, 0.19, nil},
    # Beside the Shovel, between the forts.
    plushie: {@plushie, {1.8, -0.1, 0.6}, 0.0, nil}
  }

  @crew %{
    plug: 547,
    anchor: @shovel,
    kind: :snow_shovel,
    key: "vandals",
    places: @places
  }

  @doc "The Vandals and the Plushie (`PlugCrew.t/0`)."
  def crew, do: @crew

  @doc "Who is there, the Vandals sent `away?` or not."
  @spec members(boolean()) :: [atom()]
  def members(true), do: [:plushie]
  def members(false), do: Map.keys(@places) -- [:plushie]

  @doc "The Spell4 ids of the Shovel's and the Plushie's questions and of the bar."
  def spells, do: %{evict: @evict, summon: @summon, bar: @snow_fort}

  @doc "Is `at` among the forts whose middle is `middle`, for a player who has their bar (`true`) or not?"
  @spec among?(tuple(), tuple(), boolean()) :: boolean()
  def among?({x, y, z}, {mx, my, mz}, has_bar?) do
    {across, along} = if has_bar?, do: @outside, else: @inside
    abs(x - mx) <= across and abs(z - mz) <= along and abs(y - my) <= @height
  end

  # `forts`: the plugs' anchors; `given`: player => the anchor of the forts they are among, who got the bar there.
  @impl true
  def on_load(_ctx), do: {[{:timer, :look, 0}], %{forts: [], given: %{}}}

  @impl true
  def on_timer(:look, _data, ctx) do
    %{forts: before, given: given} = Context.state(ctx)
    anchors = PlugCrew.anchors(ctx, @crew)
    among = among(ctx, anchors, given)

    # Who takes the bar off (a buff can be) goes without until they come again.
    bars =
      for(
        {player, _} <- among,
        not is_map_key(given, player),
        do: {:apply_aura, player, @snow_fort}
      ) ++
        for {player, _} <- given,
            not is_map_key(among, player),
            action <- PlugUnits.put_away(ctx, player, [@snow_fort]),
            do: action

    for {player, fort} <- among,
        not is_map_key(given, player),
        do:
          Logger.info(
            "[Script] SnowMansLand: #{player} is among the forts of #{fort} and gets the bar (#{@snow_fort})"
          )

    {PlugCrew.look(ctx, @crew, before, &members(PlugCrew.away?(ctx, @crew, &1))) ++
       bars ++ [{:timer, :look, if(anchors == [], do: @idle_ms, else: @look_ms)}],
     %{forts: Enum.map(anchors, & &1.guid), given: among}}
  end

  def on_timer(_name, _data, _ctx), do: :ok

  # Each living player among forts, and the anchor of those.
  defp among(_ctx, [], _given), do: %{}

  defp among(ctx, anchors, given) do
    middles =
      for a <- anchors, do: {a.guid, PlugUnits.place(a, @crew.plug, @crew.kind, {0, 0, 0})}

    for %{alive?: true, guid: player, position: at} <- Context.players(ctx),
        {fort, _} <-
          Enum.find(middles, fn {fort, middle} -> among?(at, middle, given[player] == fort) end)
          |> List.wrap(),
        into: %{},
        do: {player, fort}
  end

  @impl true
  def on_interaction_answer(player, spell4_id, :succeeded, ctx)
      when spell4_id in [@evict, @summon],
      do:
        PlugCrew.answered(ctx, @crew, player, spell4_id == @evict, [:owner]) ++
          [{:timer, :look, 0}]

  def on_interaction_answer(_player, _spell4_id, _answer, _ctx), do: :ok

  # Who leaves the zone loses the bar there (`Zone.Instance`), so they get it again when they come back.
  @impl true
  def on_remove_from_map(%{type: :player, guid: player}, ctx) do
    state = Context.state(ctx)
    {[], %{state | given: Map.delete(state.given, player)}}
  end

  def on_remove_from_map(_entity, _ctx), do: :ok
end
