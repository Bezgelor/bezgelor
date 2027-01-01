defmodule BezgelorWorld.Scripts.RescuedTreasureSeekers do
  @moduledoc """
  "RESCUE OP: Buried Treasure Seekers" (Soldier path mission 2303, Crushstone Cavern in Wilderrun): what comes out of
  a Lopp Burrow (39625) a Soldier digs up.

  A recording of the live game shows the whole mission (https://www.youtube.com/watch?v=PQ_c7IiRzyk, 2015-03-20,
  1:05:24 to 1:13:16). Each time the dig ends:

    * a Rescued Treasure Seeker springs out of the burrow and lands behind the player, about half a second later;
    * it says one of four lines (`lines/0`), in the chat as an NPC's say and in a bubble;
    * the burrow fades from the player's view about a second after the dig;
    * the Lopp stands about two seconds, then runs off.

  Where it runs is not on the recording. The Jabbithole archive saw Rescued Treasure Seekers in 15 places: 14 lie
  within 10 m of the shortest ways from the burrows to the cavern's mouth, and the nearest is 18 m from the mouth. So it
  runs to the mouth (`route/1`: the way over the cavern's own floor, worked out from the client's map) and is gone
  there; that it is gone only there is a guess.

  The Creature2 rows 39630 (yellow) and 39631 (grey) are both "Rescued Lopp - M2303" with one name. All six Lopps of the
  recording are yellow, so 39630 comes out; where retail used the grey one is not known. The line is drawn at random.
  The mission's count itself is `BezgelorWorld.Zone.PlayerPaths`; a use that counts nothing (no Soldier, the
  beacon not used yet, the mission done) brings no Lopp out.
  """
  use BezgelorWorld.Script, creature: 39_625

  alias BezgelorWorld.Script.Context

  @mission 2303
  @burrow 39_625
  @lopp 39_630

  @lines [368_846, 368_848, 368_850, 368_854]

  # Timed on the recording at four frames a second, from the end of the dig.
  @fade_ms 1_000
  @stand_ms 2_500
  @spring_speed 10.0
  # On the recording the Lopp covers about 15 m in 2.75 s, 5.5 m/s; 6 is our choice.
  @run_speed 6.0
  @behind 2.0
  # The burrow is back for the player when it counts again: its respawn time.
  @back_ms 300_000

  # The ways to the cavern's mouth: `{the leg that follows, points}`.
  @legs %{
    cave_mouth:
      {nil,
       [
         {3195.0, -809.2, -4971.0},
         {3188.0, -804.5, -4979.0},
         {3188.0, -802.6, -4986.0},
         {3186.0, -801.1, -4991.0},
         {3186.0, -800.7, -4994.0}
       ]},
    west:
      {:cave_mouth,
       [
         {3277.0, -854.6, -4856.0},
         {3277.0, -854.0, -4859.0},
         {3266.0, -851.0, -4870.0},
         {3266.0, -848.8, -4881.0},
         {3261.0, -846.4, -4886.0},
         {3261.0, -842.5, -4900.0},
         {3250.0, -839.4, -4911.0},
         {3250.0, -838.3, -4914.0},
         {3247.0, -838.2, -4919.0},
         {3242.0, -839.7, -4924.0},
         {3223.0, -829.0, -4943.0},
         {3209.0, -816.8, -4957.0}
       ]},
    north:
      {:cave_mouth,
       [
         {3318.0, -856.5, -4922.0},
         {3303.0, -855.1, -4922.0},
         {3301.0, -854.1, -4923.0},
         {3275.0, -843.0, -4923.0},
         {3271.0, -841.7, -4919.0},
         {3263.0, -838.7, -4917.0},
         {3256.0, -839.0, -4918.0},
         {3254.0, -840.3, -4919.0},
         {3249.0, -838.7, -4920.0},
         {3242.0, -839.6, -4926.0},
         {3225.0, -829.6, -4943.0},
         {3217.0, -822.7, -4951.0},
         {3209.0, -816.8, -4957.0}
       ]},
    south:
      {:west,
       [
         {3380.0, -873.7, -4777.0},
         {3361.0, -867.3, -4777.0},
         {3357.0, -865.3, -4776.0},
         {3350.0, -860.6, -4769.0},
         {3341.0, -857.6, -4769.0},
         {3310.0, -857.6, -4769.0},
         {3288.0, -857.0, -4791.0},
         {3288.0, -857.0, -4796.0},
         {3285.0, -856.8, -4799.0},
         {3284.0, -857.0, -4838.0},
         {3278.0, -856.7, -4844.0}
       ]}
  }

  # Each burrow, the leg its own way joins, and the points up to there.
  @burrows [
    {{3229.288, -839.4992, -4902.105}, :cave_mouth,
     [
       {3228.0, -839.8, -4915.0},
       {3224.0, -837.6, -4920.0},
       {3224.0, -834.5, -4928.0},
       {3220.0, -830.5, -4936.0},
       {3220.0, -828.5, -4942.0},
       {3208.0, -817.3, -4955.0},
       {3196.0, -810.9, -4967.0}
     ]},
    {{3323.544, -857.0515, -4916.879}, :north, []},
    {{3355.274, -846.78, -4865.113}, :west,
     [
       {3348.0, -847.2, -4858.0},
       {3335.0, -851.9, -4845.0},
       {3320.0, -855.2, -4830.0},
       {3313.0, -856.4, -4821.0},
       {3310.0, -857.6, -4823.0},
       {3300.0, -857.8, -4833.0}
     ]},
    {{3373.846, -857.5138, -4986.888}, :north,
     [
       {3361.0, -857.6, -4974.0},
       {3361.0, -857.8, -4963.0},
       {3354.0, -857.1, -4952.0},
       {3352.0, -858.3, -4949.0},
       {3350.0, -857.5, -4948.0},
       {3324.0, -857.2, -4922.0}
     ]},
    {{3389.448, -857.1119, -4927.827}, :north,
     [
       {3384.0, -856.4, -4930.0},
       {3382.0, -857.7, -4931.0},
       {3372.0, -857.6, -4931.0},
       {3368.0, -855.8, -4934.0},
       {3363.0, -856.0, -4934.0},
       {3360.0, -857.6, -4931.0},
       {3349.0, -857.4, -4922.0},
       {3324.0, -857.2, -4922.0}
     ]},
    {{3407.5, -872.97, -4704.5}, :south,
     [
       {3404.0, -872.8, -4710.0},
       {3401.0, -870.7, -4713.0},
       {3400.0, -872.5, -4716.0},
       {3400.0, -873.4, -4750.0},
       {3397.0, -873.8, -4756.0},
       {3397.0, -873.8, -4760.0}
     ]},
    {{3438.5, -873.69, -4695.5}, :south,
     [
       {3440.0, -874.4, -4700.0},
       {3400.0, -872.9, -4740.0},
       {3400.0, -873.4, -4750.0},
       {3397.0, -873.8, -4756.0},
       {3397.0, -873.8, -4760.0}
     ]},
    {{3444.5, -874.85, -4718.5}, :south,
     [
       {3424.0, -873.0, -4739.0},
       {3420.0, -873.4, -4740.0},
       {3416.0, -873.1, -4743.0},
       {3384.0, -874.2, -4775.0}
     ]}
  ]

  @doc "The LocalizedText ids of the Lopps' lines."
  def lines, do: @lines

  @doc "The Creature2 id of the Rescued Treasure Seeker."
  def lopp, do: @lopp

  @doc "The places of the burrows the ways are for."
  def burrows, do: for({at, _leg, _points} <- @burrows, do: at)

  @doc "The way from the burrow nearest to `position` to the cavern's mouth."
  def route(position) do
    {_at, leg, points} =
      Enum.min_by(@burrows, fn {at, _, _} -> Context.distance(at, position) end)

    points ++ follow(leg)
  end

  defp follow(nil), do: []

  defp follow(leg) do
    {next, points} = Map.fetch!(@legs, leg)
    points ++ follow(next)
  end

  @doc "Is `creature_id` the burrow? This script takes a dug up one from the digger's view and brings it back."
  def burrow?(creature_id), do: creature_id == @burrow

  @impl true
  def on_activate(%{guid: player} = digger, %{guid: burrow, position: at}, :activate, ctx) do
    if Context.path_unit_counted?(ctx, player, @mission, burrow) and
         not Context.hidden_from?(ctx, player, burrow) do
      tag = {:lopp, player}
      lopp = {:spawned, tag}

      [
        {:spawn, @lopp, at, %{tag: tag, yaw: yaw(at, digger.position)}},
        {:set_flags, lopp, %{passive: true}},
        {:say, lopp, {:text_id, Enum.random(@lines)}},
        {:move_to, lopp, landing(at, digger.position), @spring_speed},
        {:timer, {:fade, player}, @fade_ms},
        {:timer, {:run, tag}, @stand_ms},
        {:timer, {:back, player}, @back_ms}
      ]
    else
      :ok
    end
  end

  def on_activate(_player, _burrow, _kind, _ctx), do: :ok

  @impl true
  def on_timer({:fade, player}, _data, _ctx), do: [{:hide_from, player, :self}]
  def on_timer({:back, player}, _data, _ctx), do: [{:show_to, player, :self}]

  def on_timer({:run, tag}, _data, ctx) do
    with [guid | _] <- Context.spawned(ctx, tag),
         %{position: from} <- Context.creature(ctx, guid) do
      route = route(from)

      # (A patrol takes its first point as the place the unit stands on and sets off for the second.)
      [
        {:patrol, guid, [from | route], %{speed: @run_speed, mode: :one_shot}},
        {:timer, {:gone, tag}, round(length_of([from | route]) / @run_speed * 1000)}
      ]
    else
      _ -> :ok
    end
  end

  def on_timer({:gone, tag}, _data, _ctx), do: [{:despawn, {:spawned, tag}}]

  # Over the player's head and @behind metres past them, on their floor.
  defp landing({bx, _by, bz}, {px, py, pz}) do
    {dx, dz} = {px - bx, pz - bz}
    d = :math.sqrt(dx * dx + dz * dz)

    if d < 0.1,
      do: {px + @behind, py, pz},
      else: {px + dx / d * @behind, py, pz + dz / d * @behind}
  end

  defp yaw({bx, _by, bz}, {px, _py, pz}), do: :math.atan2(bx - px, bz - pz)

  defp length_of(points),
    do:
      points
      |> Enum.zip(tl(points))
      |> Enum.map(fn {a, b} -> Context.distance(a, b) end)
      |> Enum.sum()
end
