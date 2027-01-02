defmodule BezgelorWorld.Scripts.PowerByProxy.Chasm do
  @moduledoc """
  The Bottomless Chasm of "Power by Proxy": the event's objectives

    * 2224 "Meet Drusera near the Bottomless Chasm" and, after a talk with her (2284, type 17),
    * 2227 "Climb to the Top of the Cliff" and 2228 "Cross over to the other side of the Bottomless Chasm".

  2224, 2227 and 2228 are ParticipantsInTriggerVolume (type 6): the event itself completes them when a member stands
  in their place, with the `radii` of its definition (the places' own radius is 1 m).

  Drusera's gift is Move Exanite Pillar (57704, "Drusera has given you the power to move massive exanite pillars"): a
  cone of 20 m, 45 degrees to each side. The pillars (Creature2 53062, a Platform unit) stand where the client's
  WorldLocation2 rows put them; one cast raises one, a player who stands on it rides up with it (`Zone.Platforms`,
  `carries`). The rows give the heights the last two climbing pillars and the seven crossing ones rise to.

  Ours (docs/design/designed-values.md, "Power by Proxy"): the heights of the first six, the depth the crossing
  pillars wait at, a second stop for the last two climbing ones, and that a raised pillar nobody stands on sinks
  back, so that no pillar raised too early or left by a companion is ever in the way. The retail server caught who
  fell: its message 6684, "Be more careful! I haven't given you the power to fly.", is the client's. How deep one
  falls before it, and that one is put back at the current step's place, are ours.
  """

  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.PowerByProxy
  alias BezgelorWorld.Scripts.PowerByProxy.Village

  import BezgelorWorld.Scripts.PowerByProxy, only: [done?: 2, drusera_at: 2, line: 2, message: 2]

  @meet 2224
  @learn 2284
  @climb 2227
  @cross 2228

  @pillar 53_062

  # Cross Chasm Spell Bar - DruseraGivesPower, and its button, "Move Exanite Pillar".
  @gift 57_756
  @power 57_704

  # -- what is ours, in one place ------------------------------------------------------------------

  # Each pillar's base (where the instance document places it) and the heights it stops at, in order. The climb runs
  # 42120 to 42124, 42238, 42589 and 42588; the crossing 42243, 42246 to 42249, 42251, 42250. From the rows:
  # -891.91 (42239), -886.05 (42119) and the crossing's heights.
  @pillars [
    {{-8.64, -915.28, 171.43}, [-912.1]},
    {{-5.76, -915.44, 160.27}, [-908.7]},
    {{-2.52, -915.52, 149.24}, [-905.4]},
    {{5.34, -915.42, 157.46}, [-902.0]},
    {{1.97, -915.35, 168.3}, [-898.6]},
    {{-1.22, -915.45, 178.88}, [-895.3]},
    {{-4.25, -915.45, 191.11}, [-891.91, -886.05]},
    {{-7.3, -915.23, 201.93}, [-886.05, -880.95]},
    {{-25.8, -892.31, 196.09}, [-880.31]},
    {{-36.67, -892.31, 198.54}, [-880.31]},
    {{-44.26, -892.31, 190.43}, [-880.31]},
    {{-51.83, -892.31, 182.29}, [-880.31]},
    {{-59.42, -891.3, 174.25}, [-879.3]},
    {{-71.1, -890.4, 173.12}, [-878.4]},
    {{-81.08, -889.49, 167.14}, [-877.49]}
  ]

  @rise_ms 1_000
  @sink_ms 2_000
  # A raised pillar stays this long after the last player was on it.
  @stays_ms 40_000

  # The power's reach (telegraph 8462: 20 m, 45 degrees), measured to the pillar's middle.
  @reach_m 20.0
  @half_angle :math.pi() / 4
  # The pillar's top is a hexagon of 13.6 by 12 m, 0.57 m over its origin.
  @on_m 7.0
  @inside_m 6.0

  # Where the power is held: the foot of the cliff, the climb and the crossing.
  @area_x {-90.0, 45.0}
  @area_z {130.0, 230.0}

  # The gulf between the cliff and the far side, and how deep a player falls in it before Drusera catches them. The
  # crossing pillars wait at -892, the village's land lies at -870 to -882 with an abyss round it. The glade, at -927 to
  # -937, is east of here.
  @gulf_x -20.0
  @caught_y -925.0

  # Drusera's place (WorldLocation2 42103); where a fallen player is put back: before the first pillar, on the cliff
  # (42118), on the far side (45342), each with the way they then face.
  @drusera_place {12.67, -915.59, 170.71}
  @drusera_yaw -1.314
  @foot {{17.0, -915.6, 172.0}, 1.571}
  @cliff {{-18.4, -880.33, 204.42}, 1.571}
  @far_side {{-91.85, -873.3, 169.36}, 2.427}

  @second_line_ms 5_000
  @leaves_ms 6_000

  # -- lines (LocalizedText) and communicator messages ----------------------------------------------

  # "You did a beautiful job with these trees and plants ...", "Let's meet by the chasm next ..."
  @beautiful 6685
  @meet_by_the_chasm 6686
  @meet_by_the_chasm_ms 10_000
  # "With the powers of the Genesis Prime ... Take this chasm, for example.", "There's no way across it ..."
  @shape 519_112
  @no_way 519_113
  # "Give it a try. ... I'll meet you on the other side."
  @try 508_923
  # "Be more careful! I haven't given you the power to fly."
  @careful 6684

  def gift, do: @gift
  def power, do: @power
  def pillar, do: @pillar
  @doc "Each pillar's base and the heights it stops at."
  def pillars, do: @pillars
  def stays_ms, do: @stays_ms

  @doc "Has Drusera given the power to raise the pillars? (To those who come after the first, too.)"
  def raising?(state), do: done?(state, @learn)

  @doc "Is `position` where the pillars are?"
  def inside?({x, _y, z}), do: within?(x, @area_x) and within?(z, @area_z)

  @doc "A step of the event opened or closed."
  def step(@meet, :active) do
    drusera_at(@drusera_place, @drusera_yaw) ++
      [message(@beautiful, 1_500), message(@meet_by_the_chasm, @meet_by_the_chasm_ms)]
  end

  def step(@learn, :active), do: [line(@shape, 0), line(@no_way, @second_line_ms)]

  def step(@learn, :succeeded),
    do: [
      {:cancel_timer, {:line, @no_way}},
      line(@try, 1_500),
      {:timer, {:chasm, :drusera_leaves}, @leaves_ms}
    ]

  def step(_id, _status), do: []

  @doc false
  def timer(:drusera_leaves, _data, _ctx), do: [{:despawn, {:spawned, :drusera}}]
  def timer(_name, _data, _ctx), do: :ok

  # -- raising ---------------------------------------------------------------------------------------

  @doc """
  Move Exanite Pillar executes twice, as the channel begins and a second later as it ends (channelPulseTime 1000 of
  1001): the second raises the nearest pillar of the cone that can still rise, the one underfoot before any other. A
  channel broken off raises nothing.
  """
  def cast(%{player: guid}, state, ctx) do
    now = Context.now(ctx)

    if ends_channel?(state.casts[guid], now) do
      state = %{state | casts: Map.delete(state.casts, guid)}

      with true <- raising?(state),
           %{} = player <- Context.player(ctx, guid),
           {unit, stops, stop} <- target(player, state, ctx) do
        {x, _, z} = unit.position
        to = {x, Enum.at(stops, stop), z}

        {move(unit, to, @rise_ms),
         put_in(state.pillars[unit.guid], %{stop: stop + 1, since: now})}
      else
        _ -> {[], state}
      end
    else
      {[], put_in(state.casts[guid], now)}
    end
  end

  defp ends_channel?(nil, _now), do: false
  defp ends_channel?(began, now), do: (now - began) in 500..2_000

  defp target(player, state, ctx) do
    ctx
    |> units()
    |> Enum.map(fn {unit, stops} -> {unit, stops, stop(state, unit.guid)} end)
    |> Enum.filter(fn {unit, stops, stop} ->
      stop < length(stops) and in_cone?(player, unit.position)
    end)
    |> Enum.min_by(fn {unit, _, _} -> flat(player.position, unit.position) end, fn -> nil end)
  end

  defp stop(state, guid), do: get_in(state.pillars, [guid, :stop]) || 0

  @doc "Does the power of `player` reach a pillar at `position`: underfoot, or in front within its cone?"
  def in_cone?(%{position: {x, _, z} = from, rotation: rotation}, {px, _, pz} = position) do
    distance = flat(from, position)

    cond do
      distance <= @on_m ->
        true

      distance > @reach_m ->
        false

      true ->
        # (forward is (-sin yaw, -cos yaw))
        off = :math.atan2(-(px - x), -(pz - z)) - elem(rotation || {0.0, 0.0, 0.0}, 0)
        abs(:math.atan2(:math.sin(off), :math.cos(off))) <= @half_angle
    end
  end

  # The document's pillars, each with its stops.
  defp units(ctx) do
    for unit <- Context.creatures(ctx, @pillar),
        {_, stops} <- [Enum.min_by(@pillars, &flat(elem(&1, 0), unit.position))],
        do: {unit, stops}
  end

  defp move(%{guid: guid, position: from, rotation: rotation}, to, ms) do
    yaw = elem(rotation || {0.0, 0.0, 0.0}, 0)
    [{:pose, guid, [{0, from, ahead(from, yaw)}, {ms, to, ahead(to, yaw)}], :still}]
  end

  defp ahead({x, y, z}, yaw), do: {x - 10 * :math.sin(yaw), y, z - 10 * :math.cos(yaw)}

  # -- twice a second ----------------------------------------------------------------------------------

  @doc "Raised pillars nobody stands on sink back; who fell into the gulf is put back: `{actions, state}`."
  def check(players, state, ctx) do
    now = Context.now(ctx)
    caught = for p <- players, falling?(p.position), do: p.guid

    {sinking, raised} =
      if state.pillars == %{}, do: {[], %{}}, else: settle(players, state.pillars, now, ctx)

    {put_back(caught, state) ++ sinking, %{state | pillars: raised}}
  end

  defp settle(players, pillars, now, ctx) do
    Enum.reduce(units(ctx), {[], %{}}, fn {unit, _stops}, {actions, raised} ->
      case pillars[unit.guid] do
        nil ->
          {actions, raised}

        pillar ->
          cond do
            Enum.any?(players, &on?(&1.position, unit)) ->
              {actions, Map.put(raised, unit.guid, %{pillar | since: now})}

            now - pillar.since < @stays_ms ->
              {actions, Map.put(raised, unit.guid, pillar)}

            true ->
              {x, _, z} = unit.position
              {_, base, _} = base(unit.position)
              {actions ++ move(unit, {x, base, z}, @sink_ms), raised}
          end
      end
    end)
  end

  defp base(position), do: @pillars |> Enum.min_by(&flat(elem(&1, 0), position)) |> elem(0)

  # On it, or over it in a jump. A rider the pillar has just lifted may have sent no position since: they count where
  # they stood, within its column (6 m, where nobody beside it can be).
  defp on?({_, y, _} = position, %{position: {_, top, _} = at}) do
    {_, base, _} = base(at)
    distance = flat(position, at)

    (y >= top - 1.0 and y <= top + 8.0 and distance <= @on_m) or
      (y >= base - 1.0 and y < top - 1.0 and distance <= @inside_m)
  end

  @doc "Is a player at `position` falling into the gulf, or off the land round the village?"
  def falling?({x, y, _z}),
    do: y < @caught_y and x < @gulf_x

  defp put_back([], _state), do: []

  defp put_back(guids, state) do
    {position, yaw} = back(state)
    [{:push, guids, position, yaw: yaw}, {:talking_head, guids, @careful}]
  end

  @doc "Where a player who fell is put back: the place the open step starts from, with the way they face."
  @spec back(PowerByProxy.state()) :: {tuple(), float()}
  def back(state) do
    cond do
      Village.reached?(state) -> Village.back()
      done?(state, @cross) -> @far_side
      done?(state, @climb) -> @cliff
      true -> @foot
    end
  end

  defp within?(n, {from, to}), do: n >= from and n <= to
  defp flat({ax, _, az}, {bx, _, bz}), do: :math.sqrt((ax - bx) ** 2 + (az - bz) ** 2)
end
