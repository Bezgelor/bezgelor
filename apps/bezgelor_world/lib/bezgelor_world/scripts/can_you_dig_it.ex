defmodule BezgelorWorld.Scripts.CanYouDigIt do
  @moduledoc """
  "Can You Dig It?" (challenge 508, Southtech Ledges in Ellevar; #4343): "Find the location of the buried treasure". The
  client's labels name the three units: the Rock Mound that is the goal (33474, the challenge counts its use,
  `BezgelorWorld.Challenge`), the Rock Mounds that are clues (33475) and the Rock Mound Arrow (33476). A clue that is dug
  up shows an arrow that points to the goal.

  The captured world has the clues and no goal. Designed (docs/design/designed-values.md, Challenges): its places, one at
  a time, on open ground between the clues. Once found it is buried at the next of them, so the way there is not learned.
  """
  use BezgelorWorld.Script, map: 22

  alias BezgelorWorld.Script.Context

  @challenge 508
  @goal 33_474
  @clue 33_475
  @arrow 33_476

  @places [
    {-2971.08, -734.62, -2580.93},
    {-2853.28, -713.86, -2489.25},
    {-3014.2, -719.76, -2534.32},
    {-2994.09, -712.55, -2468.36},
    {-2839.06, -716.31, -2516.98}
  ]

  # How long the found mound stays open and an arrow stands, and how high over the clue.
  @found_ms 3_000
  @arrow_ms 8_000
  @arrow_height 1.2

  @impl true
  def on_load(_ctx), do: {[bury(0)], %{at: 0}}

  @impl true
  def on_activate(
        %{guid: player},
        %{creature_id: @clue, guid: clue, position: {x, y, z}},
        :activate,
        ctx
      ) do
    if Context.challenge(ctx, player, @challenge) do
      {gx, _gy, gz} = Enum.at(@places, Context.state(ctx).at)
      who = {:arrow, clue}

      [
        {:despawn, {:spawned, who}},
        {:spawn, @arrow, {x, y + @arrow_height, z},
         tag: who, yaw: :math.atan2(x - gx, z - gz), keep_height: true},
        {:timer, {:arrow_gone, clue}, @arrow_ms}
      ]
    else
      :ok
    end
  end

  def on_activate(_player, %{creature_id: @goal}, :activate, _ctx),
    do: [{:timer, :moves, @found_ms}]

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  @impl true
  def on_timer({:arrow_gone, clue}, _data, _ctx), do: [{:despawn, {:spawned, {:arrow, clue}}}]

  def on_timer(:moves, _data, ctx) do
    s = Context.state(ctx)
    next = rem(s.at + 1, length(@places))
    {[{:despawn, {:spawned, {:treasure, s.at}}}, bury(next)], %{s | at: next}}
  end

  def on_timer(_name, _data, _ctx), do: :ok

  defp bury(n), do: {:spawn, @goal, Enum.at(@places, n), tag: {:treasure, n}, yaw: 0.0}
end
