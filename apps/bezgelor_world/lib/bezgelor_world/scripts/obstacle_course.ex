defmodule BezgelorWorld.Scripts.ObstacleCourse do
  @moduledoc """
  Back to Basic (challenge 956), the obstacle course of Legion's Way in Illium: Drill Sergeant Corvia
  (Creature2 56446) runs it. GitHub #3210: there were no targets and nothing pointed the way, so the
  challenge had a timer and no end.

  What retail did (the recording https://www.youtube.com/watch?v=oldfrbYrAeI&t=45, 2015, and the client's
  tables):

    * when the challenge starts she sends the player off to collect the targets (text 533211);
    * one target stands at a time, a small blue light (Creature2 56443 to 56463, "CH956 - Target 1" to
      15): the player runs through it, it goes, and the next one is there. The fifteenth, behind the
      balance beams, ends the challenge. Nothing is counted on the screen;
    * a second after each a green arrow flies from the last place to the next target (Spell4 63105,
      "CH956 - Target Direction Arrow", cast time 1 s).

  Where the targets stand: the client has fifteen consecutive points in the course's zone 4429,
  WorldLocation2 43616 to 43630. Their order is theirs but for the first two, which the recording takes
  the other way round: the ground before the walls (43617), then the window (43616).

  Designed (docs/design/designed-values.md, "The obstacle course of Legion's Way"): how close a player
  comes to take a target (`target_range/0`), how often the sergeant looks at who runs the challenge
  (`watch_ms/0`), and the first arrow, which she sends. Not built: the shock of the electric fence (63091)
  and the spike pit (63092); how hard the pit hits is not in the tables.

  Logs `[ObstacleCourse]`.
  """
  use BezgelorWorld.Script, creature: [56_446], name: "ObstacleCourse"

  require Logger

  alias BezgelorWorld.Script.Context

  @challenge 956
  @go 533_211
  @arrow 63_105

  # {Creature2, place}: WorldLocation2 43617, 43616, then 43618 to 43630.
  @targets [
    {56_443, {-2995.655, -905.215, -566.465}},
    {56_449, {-2989.372, -902.766, -570.328}},
    {56_450, {-2978.196, -901.048, -585.919}},
    {56_452, {-2960.806, -898.828, -581.704}},
    {56_453, {-2962.735, -889.203, -578.783}},
    {56_454, {-2973.483, -898.234, -568.401}},
    {56_455, {-2982.354, -897.467, -557.042}},
    {56_456, {-2983.241, -902.896, -542.839}},
    {56_457, {-2994.249, -902.896, -538.440}},
    {56_458, {-2983.899, -905.215, -522.297}},
    {56_459, {-2976.136, -904.925, -531.430}},
    {56_460, {-2968.431, -898.894, -542.905}},
    {56_461, {-2958.430, -905.090, -556.140}},
    {56_462, {-2952.936, -905.090, -563.980}},
    {56_463, {-2942.446, -905.090, -581.335}}
  ]

  @finish length(@targets)

  # The targets are Simple units (Creature2 creation type 10). Faction 170 (Dominion NPC) is the first
  # target's own (56443); the other fourteen rows have none, and get the same here.
  @simple 10
  @dominion_npc 170

  @doc "Challenge 956."
  def challenge, do: @challenge

  @doc "The targets in the order they are run: `{Creature2, place}`."
  def targets, do: @targets

  @doc "Spell4 63105, the arrow to the next target."
  def arrow, do: @arrow

  @doc "How close a player comes to take a target (m, three dimensions)."
  def target_range, do: 3.0

  @doc "How often the sergeant looks at who runs the challenge (ms)."
  def watch_ms, do: 250

  # A taken target is still there for the arrow it sends (1 s of cast time), and gone after this (ms).
  @gone_ms 1_500
  # The first arrow turns her to its target: she looks the way she stood again after this (ms), at a point
  # 10 m in front of her captured spawn.
  @turn_back_ms 2_500
  @she_faces {-3018.09, -905.215, -526.69}
  # The farthest target is 84 m from the sergeant.
  @course_range 150.0

  @impl true
  def on_load(_ctx), do: {[{:timer, :watch, watch_ms()}], %{runs: %{}}}

  @impl true
  def on_unload(ctx),
    do: for({player, _} <- Context.state(ctx).runs, action <- clear(player), do: action)

  @impl true
  def on_timer(:watch, _data, ctx) do
    s = Context.state(ctx)

    # (A run that ends at another time is another run: abandoned and started again.)
    {over, runs} =
      Enum.split_with(s.runs, fn {player, run} -> ends_at(ctx, player) != run.ends_at end)

    runs = Map.new(runs)

    fresh =
      for %{guid: player} <- near(ctx),
          not Map.has_key?(runs, player),
          ends_at = ends_at(ctx, player),
          do: {player, ends_at}

    for {player, _} <- fresh, do: Logger.debug("[ObstacleCourse] #{player} runs the course")

    actions =
      Enum.flat_map(over, fn {player, _} -> clear(player) end) ++
        if(fresh != [],
          do: [{:say, :self, {:text_id, @go}}, {:timer, :turn_back, @turn_back_ms}],
          else: []
        ) ++
        Enum.flat_map(fresh, fn {player, _} -> show(ctx, player, 1) end)

    started = Map.new(fresh, fn {player, ends_at} -> {player, %{ends_at: ends_at, target: 1}} end)
    {actions ++ [{:timer, :watch, watch_ms()}], %{s | runs: Map.merge(runs, started)}}
  end

  def on_timer(:turn_back, _data, _ctx), do: [{:face, :self, @she_faces}]
  def on_timer({:gone, player, n}, _data, _ctx), do: [{:despawn, target(player, n)}]
  def on_timer(_name, _data, _ctx), do: :ok

  # The player ran through target `n` (`BezgelorWorld.Scripts.ObstacleCourseTarget`).
  @impl true
  def on_signal(:taken, %{player: player, n: n}, ctx) do
    s = Context.state(ctx)

    case s.runs[player] do
      %{target: ^n} = run ->
        if ends_at(ctx, player) == run.ends_at,
          do: taken(ctx, s, player, run),
          else: :ok

      _ ->
        :ok
    end
  end

  def on_signal(_name, _data, _ctx), do: :ok

  defp taken(_ctx, s, player, %{target: @finish}) do
    Logger.debug("[ObstacleCourse] #{player} made it to the finish")
    {[{:challenge, player, {:advance, 1}, @challenge} | clear(player)], drop(s, player)}
  end

  defp taken(ctx, s, player, %{target: n} = run) do
    next = show(ctx, player, n + 1) ++ [{:timer, {:gone, player, n}, @gone_ms}]
    {next, %{s | runs: Map.put(s.runs, player, %{run | target: n + 1})}}
  end

  # Target `n`, for the runner alone, and the arrow to it from the target before (the first from the
  # sergeant).
  defp show(ctx, player, n) do
    {creature, place} = Enum.at(@targets, n - 1)
    from = if n == 1, do: :self, else: target(player, n - 1)

    [
      {:spawn, creature, place,
       entity_type: @simple,
       faction: @dominion_npc,
       keep_height: true,
       only_for: player,
       tag: {:target, player, n},
       script_data: %{runner: player, sergeant: ctx.owner, n: n}},
      {:cast, from, @arrow, target(player, n),
       visual_only: true, visual_target: true, hold_facing: true}
    ]
  end

  # (The timers too: one of an abandoned run would take a target of the next.)
  defp clear(player) do
    Enum.flat_map(1..@finish, fn n ->
      [{:cancel_timer, {:gone, player, n}}, {:despawn, target(player, n)}]
    end)
  end

  defp target(player, n), do: {:spawned, {:target, player, n}}

  defp drop(s, player), do: %{s | runs: Map.delete(s.runs, player)}

  defp ends_at(ctx, player) do
    case Context.challenge(ctx, player, @challenge) do
      %{ends_at: ends_at} -> ends_at
      _ -> nil
    end
  end

  defp near(ctx) do
    case Context.owner(ctx) do
      %{position: position} -> Context.players_in_range(ctx, position, @course_range)
      _ -> []
    end
  end
end

defmodule BezgelorWorld.Scripts.ObstacleCourseTarget do
  @moduledoc """
  A target of the obstacle course (Creature2 56443 to 56463), spawned by Drill Sergeant Corvia for the
  player who runs Back to Basic (`script_data.runner`): when that player runs through it, it tells her
  (`BezgelorWorld.Scripts.ObstacleCourse`).
  """
  # (range: ObstacleCourse.target_range/0; `sweep`: also when the player is through it between two looks)
  use BezgelorWorld.Script,
    creature: [
      56_443,
      56_449,
      56_450,
      56_452,
      56_453,
      56_454,
      56_455,
      56_456,
      56_457,
      56_458,
      56_459,
      56_460,
      56_461,
      56_462,
      56_463
    ],
    range: 3.0,
    sweep: true,
    name: "ObstacleCourseTarget"

  alias BezgelorWorld.Script.Context

  @impl true
  def on_load(_ctx) do
    [
      {:set_flags, :self,
       %{passive: true, stationary: true, untargetable: true, invulnerable: true}},
      {:auto_attack, :self, false}
    ]
  end

  @impl true
  def on_enter_range(%{guid: player} = p, ctx) do
    case Context.spawn_data(ctx) do
      %{runner: ^player, sergeant: sergeant, n: n} ->
        if Map.get(p, :alive?, true),
          do: [{:signal, {:creature, sergeant}, :taken, %{player: player, n: n}}],
          else: :ok

      _ ->
        :ok
    end
  end
end
