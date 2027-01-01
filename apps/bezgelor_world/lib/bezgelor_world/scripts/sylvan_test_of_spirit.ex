defmodule BezgelorWorld.Scripts.SylvanTestOfSpirit do
  @moduledoc """
  "Sylvan Test of Spirit" (Quest2 7023, Celestion; GitHub #3918) as a recording of the live servers shows it
  (https://www.youtube.com/watch?v=L5Cy1bhWilY, 1:04 to 2:46).

  Taking the quest from Consort Yaenna does its optional step "Ask Yaenna to restore your vind form" (12825) at once: the
  screen goes dark, and the player is the Spirit Vind, which they ride (`BezgelorWorld.Quest.StepForms`), with its own
  bar in the class bar's place. Someone who has lost the form does the step again by talking to her.

  "Use the Vind's Tracking Sense" (12879) and "Follow the Scent Trail and dig for the Spirit Totem" (12896) stay on the
  tracker together until the last of the three hidden digs (12826 to 12828), which does them both. The script
  owns both, so the general rules (a cast, a map marker) leave them alone.

  The bar's spells are `BezgelorWorld.Scripts.SylvanTestOfSpirit.Bar`. docs/design/designed-values.md, "Sylvan Test of
  Spirit".
  """
  use BezgelorWorld.Script, quest: 7023, objectives: [12_879, 12_896]

  alias BezgelorProtocol.Packets.World.ServerStoryPanelCustomShow
  alias BezgelorWorld.Quest.QuestLog
  alias BezgelorWorld.Script.Context

  @quest 7023
  @ask_step 12_825
  @ask_index 0
  @yaenna 33_221
  # A player who was given the quest by a friend elsewhere has not asked her yet (designed: a talking distance).
  @beside_m 10.0

  # Spell4 "Q7023 - Spirit Vind Disguise": taken for the yellow mask and the flash (inferred). Its one row holds the player
  # for a second.
  @transformation 37_443
  # "Use your action bar to access the vind's tracking sense."
  @use_the_bar 309_368
  # Yaenna, to someone who asks for the form again (341558). No recording has it: designed.
  @again 341_558
  @panel_ms 5_000

  @doc "The quest's window: a line of text in the story panel a little below the middle of the screen, as recorded."
  def panel(player, text_id),
    do:
      {:packet, player, ServerStoryPanelCustomShow.new(:center, text_id, duration_ms: @panel_ms)}

  @impl true
  def on_load(_ctx), do: {[], %{taking: MapSet.new()}}

  @impl true
  def on_quest_state_change(%{guid: player}, @quest, new, old, ctx) do
    if new == QuestLog.state(:accepted) and old != new and beside_yaenna?(ctx, player),
      do:
        {[{:advance_objective, player, @ask_step, 1}],
         %{taking: MapSet.put(Context.state(ctx).taking, player)}},
      else: :ok
  end

  def on_quest_state_change(_player, _quest, _new, _old, _ctx), do: :ok

  @impl true
  def on_objective_update(%{guid: player}, @quest, @ask_index, 1, ctx) do
    taking = Context.state(ctx).taking

    # (her line for taking the quest is the quest's own, 309137)
    says =
      if player in taking, do: [], else: [{:say, {:creature_id, @yaenna}, {:text_id, @again}}]

    {says ++
       [
         {:visual, player, @transformation},
         {:start_script, {:sylvan_dark, player}, __MODULE__.Dark, %{player: player}},
         panel(player, @use_the_bar)
       ], %{taking: MapSet.delete(taking, player)}}
  end

  def on_objective_update(_player, _quest, _index, _progress, _ctx), do: :ok

  defp beside_yaenna?(ctx, player) do
    case Context.player(ctx, player) do
      %{position: at} ->
        Enum.any?(
          Context.creatures(ctx, @yaenna),
          &(Context.distance(&1.position, at) <= @beside_m)
        )

      _ ->
        false
    end
  end
end

defmodule BezgelorWorld.Scripts.SylvanTestOfSpirit.Dark do
  @moduledoc """
  The black screen of one player's transformation (`BezgelorWorld.Scripts.SylvanTestOfSpirit`), loaded for them alone. It
  ends with its time, or as the player leaves the zone: the client keeps a black nobody ends into the next world.
  """
  use BezgelorWorld.Script

  alias BezgelorWorld.Script.Context

  # Recording: dark from the accept on, and the picture back 2.25 s after it.
  @dark_ms 2_250

  @impl true
  def on_load(ctx), do: [{:fade, Context.args(ctx).player}, {:timer, :light, @dark_ms}]

  @impl true
  def on_timer(:light, _data, ctx), do: over(Context.args(ctx).player)

  @impl true
  def on_remove_from_map(%{guid: guid}, ctx),
    do: if(guid == Context.args(ctx).player, do: over(guid), else: :ok)

  defp over(player), do: [{:fade_end, player}, {:finish}]
end

defmodule BezgelorWorld.Scripts.SylvanTestOfSpirit.Bar do
  @moduledoc """
  The vind's bar (ActionBarShortcutSet 333). **Sense** (36715) sends the Scent Trail of the dig that is next along its way;
  after the first and the second dig the next trail sets out by itself, as recorded. **Dig** (38040) digs at one of the
  three Dig Spots within 5 m, and finds nothing anywhere else.

  The ways are splines of the client's that no other table names: 9890 from Yaenna to the first Dig Spot, 9891 from there
  to the second, 9892 to the third. For who is not beside the way the trail runs straight to the Dig Spot. The SummonCreature rows of Sense, one for each trail, are this script's to do
  (`BezgelorWorld.Spell.Summons`). docs/design/designed-values.md, "Sylvan Test of Spirit".
  """
  use BezgelorWorld.Script, spell: [36_715, 38_040]

  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.SylvanTestOfSpirit

  @sense 36_715
  @dig 38_040
  @quest 7023

  # In the order of the quest's steps: the hidden step, its index, the place (WorldLocation2 25525 to 25527, which Dig's
  # own rows name with the 5 m), its Scent Trail and the trail's way.
  @digs [
    %{step: 12_826, index: 3, location: 25_525, trail: 33_496, way: 9890},
    %{step: 12_827, index: 4, location: 25_526, trail: 33_498, way: 9891},
    %{step: 12_828, index: 5, location: 25_527, trail: 33_499, way: 9892}
  ]
  @reach_m 5.0
  @world 51

  # "Follow the Scent Trail ..." is said to be done before "Use the Vind's Tracking Sense" (recording).
  @last_steps [12_896, 12_879]

  # "You've found nothing here. Follow the scent trail to another location." and, for no Dig Spot at all, "You dig up
  # nothing here. Follow the scent trail to the right spot." (the second is in no recording).
  @nothing_here 303_817
  @wrong_place 303_785

  # A recording (6ehzLJ84t5w): the second trail sets out at 16:52.75 and is at its Dig Spot, 167 m on, at 17:10.5, where it is
  # gone at once. At 10 m/s the first way, the longest with its 203 m, takes the 20 s of the rows (Spell4Effects 77273,
  # 77289, 77290: durationTime).
  @speed 10.0
  # From farther off the way (a dig out of the recorded order leaves the player 90 m or more from it) the trail runs
  # straight to the Dig Spot. Designed.
  @beside_way_m 40.0

  @doc "The digs, in the order of the quest's steps."
  def digs, do: @digs

  @impl true
  def on_cast(player, @sense, _hit, ctx) do
    case open(ctx, player) do
      [next | _] -> trail(ctx, player, next)
      [] -> last_steps(player)
    end
  end

  def on_cast(player, @dig, _hit, ctx) do
    open = open(ctx, player)

    case Enum.split_with(open, &here?(ctx, player, &1)) do
      {[], []} ->
        last_steps(player)

      {[], _} ->
        [SylvanTestOfSpirit.panel(player, @wrong_place)]

      {[dug | _], []} ->
        [gone(player) | last_steps(player)] ++ [{:advance_objective, player, dug.step, 1}]

      {[dug | _], [next | _]} ->
        [
          {:advance_objective, player, dug.step, 1},
          SylvanTestOfSpirit.panel(player, @nothing_here)
        ] ++
          trail(ctx, player, next)
    end
  end

  @impl true
  def on_timer({:trail, player}, _data, _ctx), do: [gone(player)]

  # Done with the last dig. With no dig open they are what is left of a log from before the steps were the script's.
  defp last_steps(player), do: for(step <- @last_steps, do: {:advance_objective, player, step, 1})

  # The digs the player still has to do.
  defp open(ctx, player) do
    case Context.quest_objectives(ctx, player, @quest) do
      progress when is_list(progress) -> Enum.filter(@digs, &(Enum.at(progress, &1.index, 0) < 1))
      _ -> []
    end
  end

  defp here?(ctx, player, dig) do
    case Context.player(ctx, player) do
      %{position: at} -> Context.distance(at, place(dig)) <= @reach_m
      _ -> false
    end
  end

  defp place(dig) do
    {:ok, row} = BezgelorData.Store.get_world_location(dig.location)
    {row.position0, row.position1, row.position2}
  end

  defp trail(ctx, player, dig) do
    case Context.player(ctx, player) do
      %{position: at} ->
        tag = {:trail, player}

        {run, metres} =
          case left(dig.way, at) do
            {away, metres} when away <= @beside_way_m and metres > @reach_m ->
              {{:follow_spline, {:spawned, tag}, dig.way, @speed}, metres}

            _ ->
              path = over_land(at, place(dig))
              {{:move_path, {:spawned, tag}, path, @speed}, metres([at | path])}
          end

        [
          gone(player),
          {:spawn, dig.trail, at, %{tag: tag, only_for: player, keep_height: true}},
          run,
          {:timer, tag, round(metres / @speed * 1000)}
        ]

      _ ->
        []
    end
  end

  # Straight to `spot`, on the ground (one line through the air of both ends would run under the hill between the holes).
  @step_m 4.0
  defp over_land({x, y, z} = at, {sx, sy, sz} = spot) do
    steps = max(ceil(Context.distance(at, spot) / @step_m), 1)

    for n <- 1..steps do
      f = n / steps
      {px, pz} = {x + (sx - x) * f, z + (sz - z) * f}
      ground = if n < steps, do: BezgelorData.Terrain.height_at(@world, px, pz)
      {px, ground || y + (sy - y) * f, pz}
    end
  end

  defp metres(points),
    do:
      points
      |> Enum.chunk_every(2, 1, :discard)
      |> Enum.reduce(0.0, fn [a, b], sum -> sum + Context.distance(a, b) end)

  # How far `at` is from the way's nearest node, where the trail sets out, and the metres of the way from there.
  defp left(way, at) do
    {:ok, %{nodes: nodes}} = BezgelorData.Store.get_spline(way)
    points = for n <- nodes, do: {n.position0, n.position1, n.position2}
    nearest = Enum.min_by(points, &Context.distance(&1, at))

    {Context.distance(nearest, at), points |> Enum.drop_while(&(&1 != nearest)) |> metres()}
  end

  defp gone(player), do: {:despawn, {:spawned, {:trail, player}}}
end
