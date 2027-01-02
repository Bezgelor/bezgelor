defmodule BezgelorWorld.Scripts.LandingSiteDropPods do
  @moduledoc """
  The Granok mercenaries' drop pods at the Landing Site (Northern Wilds): every 68 s a pod
  lands on each of four spots, opens, and a Granok Mercenary (Creature2 11467) climbs out and
  runs off to join the camp, as retail plays it.

  One landing, from the pod's arrival:

    * 0 s: the NPC drop pod (13747) and its decal (14126) appear; the pod's StandState goes to
      3 (State0, AP_State0_Idle);
    * 3.85 s: the pod's StandState goes to 0 (Stand, the model's Default_Stand: open);
    * 4 s: the mercenary appears in the pod;
    * 7 s: the mercenary steps down out of the pod and runs (10 m/s) along its spot's spline
      (3360-3363, Spline2 rows of world 426), then the camp's (2818), once (the run is longer
      than 21 s at that speed, so it never comes back);
    * 25.7 s: the pod goes; 28 s the mercenary goes, 135-165 m down the road from the camp;
      30 s the decal.

  The four spots start 0, 9.4, 10.9 and 12.2 s into the cycle, so a landing is over before the
  next cycle. The timings, StandStates, spots and step-down paths are the contributor's account
  of retail and not published (docs/design/designed-values.md, "Landing Site drop pods").
  Not here: the falling pod's visual effect (the creature visual effects are not on this branch).

  The pod doors (13867) are what a player bumps into: a door unit on each spot, bound to a map prop
  that shows nothing (by the reports), 18 m long and 4 m high (PRP_DropPod_GenericBlueOrangeCollider_000). The client
  tests a door's prop for collision only while the door is shut (StandState State0), and always when
  there is no door unit, so players stood in mid-air on pods that were not there. `Zone.Creatures`
  spawns the doors open (`@pod_doors`); a spot's door is shut while its pod stands (0 s to 25.7 s),
  but not for a landing that finds a player there: the pod would close over them.

  The world's own pod by the camp (13747 at 4125.5, -687.1, -5246.3) stays. The capture's
  copies of the landing's units at the Landing Site (four mercenaries: three on the camp's
  splines 2818, 2832 and 2836, one in the second spot's pod; the pods and decals of the first two
  spots) are static spawns, loaded once with the zone and never respawned once removed, so one
  sweep at load removes them (`fixed_copies/1`, only within `landing_site_radius/0` of the camp).
  """
  use BezgelorWorld.Script, map: [426]

  alias BezgelorWorld.Script.Context

  @pod 13_747
  @decal 14_126
  @mercenary 11_467
  @door 13_867
  # The doors hang about 4 m above their pods; the spots are more than 15 m apart.
  @door_reach 6.0
  # A pod's body reaches 9 m from its middle; the rest is for a player on the run.
  @pod_body 14.0
  @cycle_ms 68_300
  @camp_spline 2818
  @run_speed 10.0
  @run_ms 21_000

  # The camp's own pod: the capture's copies of the landing are within 65 m of it.
  @camp {4125.5, -687.1, -5246.3}
  @landing_site_radius 100.0

  # Each spot: pod {position, yaw (degrees)}, decal position, the mercenary's position in the pod,
  # its step down out of the pod, its spline, and the cycle offset.
  @spots [
    %{
      pod: {{4086.6, -683.0, -5217.7}, -56.9},
      decal: {4086.6, -681.0, -5217.7},
      mercenary: {4086.67, -676.46, -5217.73},
      step: [
        {4086.67, -678.95, -5217.73},
        {4086.75, -678.81, -5217.86},
        {4086.92, -678.75, -5218.0},
        {4087.4, -679.5, -5218.18}
      ],
      spline: 3360,
      offset_ms: 0
    },
    %{
      pod: {{4078.0, -682.1, -5203.7}, -71.7},
      decal: {4078.0, -680.1, -5203.7},
      mercenary: {4077.95, -675.41, -5203.67},
      step: [
        {4077.95, -677.98, -5203.67},
        {4078.6, -677.75, -5204.09},
        {4079.27, -678.51, -5204.23}
      ],
      spline: 3361,
      offset_ms: 9_400
    },
    %{
      pod: {{4115.8, -684.0, -5215.0}, 3.9},
      decal: {4115.8, -682.0, -5215.0},
      mercenary: {4115.8, -677.8, -5215.38},
      step: [
        {4115.8, -679.97, -5215.38},
        {4115.76, -679.95, -5215.45},
        {4115.6, -680.45, -5215.66},
        {4115.55, -680.55, -5216.01}
      ],
      spline: 3362,
      offset_ms: 10_900
    },
    %{
      pod: {{4119.7, -681.1, -5193.9}, 27.7},
      decal: {4119.7, -679.1, -5193.9},
      mercenary: {4119.6, -674.6, -5194.2},
      step: [],
      spline: 3363,
      offset_ms: 12_200
    }
  ]

  @doc "The four landing spots."
  def spots, do: @spots

  @doc "The mercenary's whole run: the step down, its spot's spline, then the camp's."
  def run(spot), do: spot.step ++ spline_points(spot.spline) ++ spline_points(@camp_spline)

  defp spline_points(id),
    do:
      for(
        n <- BezgelorData.Store.get_spline_nodes(id),
        do: {n.position0 / 1, n.position1 / 1, n.position2 / 1}
      )

  @doc "How far from the camp's pod the load sweep removes the capture's copies (m)."
  def landing_site_radius, do: @landing_site_radius

  @doc "How long a mercenary runs before it goes (ms): 7 s to 28 s into its landing."
  def run_ms, do: @run_ms

  @doc "The run's speed (m/s)."
  def run_speed, do: @run_speed

  @doc "The cycle (ms)."
  def cycle_ms, do: @cycle_ms

  @impl true
  def on_load(_ctx), do: {[{:timer, :cycle, 2_000}, {:timer, :clear, 1}], %{}}

  @impl true
  def on_timer(:clear, _data, ctx), do: for(guid <- fixed_copies(ctx), do: {:despawn, guid})

  def on_timer(:cycle, _data, _ctx) do
    [
      {:timer, :cycle, @cycle_ms}
      | for(
          {spot, i} <- Enum.with_index(@spots),
          do: {:timer, {:land, i}, max(spot.offset_ms, 1)}
        )
    ]
  end

  def on_timer({:land, i}, _data, ctx) do
    spot = Enum.at(@spots, i)
    {pos, yaw} = spot.pod

    [
      {:spawn, @pod, pos, %{yaw: rad(yaw), tag: tag(:pod, i)}},
      {:spawn, @decal, spot.decal, %{yaw: rad(yaw), tag: tag(:decal, i)}},
      {:stand_state, {:spawned, tag(:pod, i)}, 3},
      {:timer, {:open, i}, 3_850},
      {:timer, {:out, i}, 4_000},
      {:timer, {:run, i}, 7_000},
      {:timer, {:pod_gone, i}, 25_700},
      {:timer, {:mercenary_gone, i}, 7_000 + @run_ms},
      {:timer, {:decal_gone, i}, 30_000}
      | door(ctx, i, :close)
    ]
  end

  def on_timer({:open, i}, _data, _ctx), do: [{:stand_state, {:spawned, tag(:pod, i)}, 0}]

  # The mercenary and the decal take their Creature2 factions (171, 219), as the captured copies.
  def on_timer({:out, i}, _data, _ctx) do
    spot = Enum.at(@spots, i)
    {_pos, yaw} = spot.pod
    [{:spawn, @mercenary, spot.mercenary, %{yaw: rad(yaw), tag: tag(:mercenary, i)}}]
  end

  def on_timer({:run, i}, _data, _ctx) do
    spot = Enum.at(@spots, i)
    [{:patrol, {:spawned, tag(:mercenary, i)}, run(spot), %{speed: @run_speed, mode: :one_shot}}]
  end

  def on_timer({:pod_gone, i}, _data, ctx),
    do: [{:despawn, {:spawned, tag(:pod, i)}} | door(ctx, i, :open)]

  def on_timer({:mercenary_gone, i}, _data, _ctx),
    do: [{:despawn, {:spawned, tag(:mercenary, i)}}]

  def on_timer({:decal_gone, i}, _data, _ctx), do: [{:despawn, {:spawned, tag(:decal, i)}}]
  def on_timer(_name, _data, _ctx), do: :ok

  @doc false
  # The capture's mercenaries and decals at the Landing Site, and its pods standing on a landing
  # spot, that this script did not spawn.
  def fixed_copies(ctx) do
    mine = ctx.spawned |> Map.values() |> List.flatten() |> MapSet.new()
    spots = for %{pod: {pos, _}} <- @spots, do: pos

    for id <- [@mercenary, @decal, @pod],
        c <- Context.creatures(ctx, id),
        not MapSet.member?(mine, c.guid),
        Context.distance(@camp, c.position) <= @landing_site_radius,
        id != @pod or Enum.any?(spots, &(Context.distance(&1, c.position) <= 3.0)),
        do: c.guid
  end

  # The pod door of a landing spot, opened, or shut if no player (dead or alive) is where the pod comes down.
  defp door(ctx, i, open_or_close) do
    {pod_at, _yaw} = Enum.at(@spots, i).pod

    under? =
      Enum.any?(Context.players(ctx), &(Context.distance(pod_at, &1.position) <= @pod_body))

    for c <- Context.creatures(ctx, @door),
        open_or_close == :open or not under?,
        Context.distance(pod_at, c.position) <= @door_reach,
        do: {:door, c.guid, open_or_close}
  end

  defp tag(kind, i), do: :"landing_#{kind}_#{i}"
  defp rad(degrees), do: degrees * :math.pi() / 180
end
