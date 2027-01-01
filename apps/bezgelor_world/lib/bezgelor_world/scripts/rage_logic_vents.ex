defmodule BezgelorWorld.Scripts.RageLogicVents do
  @moduledoc """
  The fire that comes out of the pipes of Rage Logic's factory (world 1627; GitHub #356).

  Seven of the factory's pipes end in a hinged vent, three in a wall and four in the floor. A vent swings open, flames shoot out of
  the pipe the way it points, and it shuts again. Each keeps its own time: no two go off together. The numbers are the client's:

    * In a wall, of Creature2 44172 "Wall Pressure Valve" and its spells: On (43808) draws the red wedge after 1.5 s, sets off Burn
      (43920, half the maximum health, in a cone of 18 m) every 500 ms from 2 s on and ends after 7.5 s with Off (43820), which
      casts On again 5 s later. Burn hits the players in the cone, whichever faction they are of.
    * In the floor, of Creature2 32391 "Pressure Valve" and its spells: a warning (36183) draws the red circle of 5 m after 1.5 s,
      its burst (36182) comes after 2 s and shuts off (36181) 7 s later, and the next warning is 25 s after that. What the burst
      does to a player is a signal to a script of the server's, which the client does not have: here it is the burn of the factory's
      Fire Hazards (35914, a fifth of the maximum health) once a second, a guess.

  While the place is held at the old damage scale both kinds burn for that share of it, on both difficulties (ours:
  `Script.HeldHazards.place_hazard/2`), and so do the electrified puddles on the way to Axiom and in his control room
  (`Zone.Hazards`), wherever in the mission one appears.

  A vent is two units: its lid, a door bound to the vent of the client's map (the client tells the prop by a signal of its own,
  which the server does not send), and the valve, which casts. The flames of both spells are drawn at the valve model's attachment
  21, and along it, and the wedge along the way the unit faces. Neither model of the two creatures' own (the client's invisible man,
  a tap) has its attachment look forwards, so a wall's valve is shown as one whose has: a short pipe of 1.2 m
  (PRP_Pipes_Dreadmoore_014), which stands in the vent's own, wider pipe with its end behind the mouth, where the dark hides it. In the
  floor the flames go straight up, so the valve there is the client's invisible unit for effects, whose attachment is its own place
  and looks up. The wedge and the cone of a pipe in a wall lie on the floor before it. A run from the retail game shows both kinds
  at work, each at its own moment:
  https://www.youtube.com/watch?v=FTnnJb4gIVo&t=577s and &t=617s. When each goes off for the first time is a guess.
  """
  use BezgelorWorld.Script, map: 1627

  alias BezgelorWorld.Script.{Context, HeldHazards}
  alias BezgelorWorld.Scripts.Shiphand

  # For the floor's vents too: their own creature is one a player can use, and nothing is there to be used.
  @valve 44_172
  # Creature2DisplayInfo of the short pipe, and of InvisibleMan_Cinematics. (InvisibleMan's attachment 21 is 6 m over its feet, and
  # that of the tap, 22734, looks to the unit's back.)
  @nozzle 24_085
  @invisible 27_557
  # Where the short pipe's attachment 21 is, in metres to the left of the unit, up and before it (the client draws a model turned
  # by half a turn against its unit).
  @spout {-0.08, -0.44, 2.12}
  # How far behind the pipe's mouth the spout is, and how high over the vent's middle the flames of the floor begin: designed.
  @behind 1.0
  @above 0.5
  @lid 22_494
  @lid_display 24_987
  @door 4

  @on 43_808
  @off 43_820
  @burn 43_920
  @wall_cycle_ms 12_500
  @wall_shut_ms 7_500
  # Nothing knocks a valve over (On's Knockdown takes its caster too).
  @unmoved -1
  # On's Proxy row for Burn: delayTime 2000, tickTime 500, durationTime 5500.
  @wall_burns_ms Enum.map(0..10, &(2_000 + &1 * 500))

  @warning 36_183
  @burst 36_182
  @shut_off 36_181
  @flame_spout 35_914
  @burst_ms 2_000
  @floor_shut_ms 9_000
  @floor_cycle_ms 34_000
  @floor_burns_ms Enum.map(0..6, &(2_000 + &1 * 1_000))
  @circle 5.0

  @open_ms 1_500

  # "Electrified Puddle": a shock of a fifth of the maximum health every 2 s (`Zone.Hazards`).
  @puddle 32_377

  # The factory's layout (STR_JaggedRockMine_009), which the map places as this prop.
  @layout 1_346_535

  # {prop of the layout, its place, its rotation (yaw, pitch, roll in degrees), the floor's height before it, the way out of the pipe, the
  # time of its first fire}. The first times are a third of the cycle apart.
  @wall [
    {600, {96.24, -810.93, 178.0}, {104.1, -0.6, -90.9}, -816.4, 14.5, 5_000},
    {602, {22.16, -811.99, -68.67}, {-123.0, 1.7, -95.4}, -815.9, 147.0, 9_200},
    {605, {17.41, -811.99, 16.15}, {140.4, 1.7, -95.4}, -815.9, 50.0, 13_400}
  ]

  # The same without a floor and a way out: they point up. The first times are a quarter of the cycle apart.
  @floor [
    {599, {52.77, -823.63, 102.21}, {-159.1, -4.9, 5.4}, 7_000},
    {604, {-27.37, -817.27, -46.52}, {135.4, -2.7, 6.1}, 15_500},
    {607, {94.32, -780.49, -40.5}, {119.7, 5.2, -2.2}, 24_000},
    {608, {-43.24, -816.6, -114.42}, {119.9, -2.9, -1.4}, 32_500}
  ]

  @impl true
  def on_load(ctx) do
    held = HeldHazards.place_hazard(1627, to_string(Shiphand.difficulty(ctx)))

    wall =
      for {prop, at, rotation, _floor, out, first} <- @wall,
          action <- [
            lid(prop, at, rotation),
            valve(prop, nozzle_place(at, radians(out)), radians(out), @nozzle),
            {:set_interrupt_armor, {:spawned, {:valve, prop}}, @unmoved},
            {:set_damage_scale, {:spawned, {:valve, prop}}, held},
            {:timer, {:wall, prop}, first}
          ],
          do: action

    floor =
      for {prop, {x, y, z} = at, rotation, first} <- @floor,
          action <- [
            lid(prop, at, rotation),
            valve(prop, {x, y + @above, z}, 0.0, @invisible),
            {:set_damage_scale, {:spawned, {:valve, prop}}, held},
            {:timer, {:floor, prop}, first}
          ],
          do: action

    {wall ++ floor, %{}}
  end

  # The puddles are the mission's own units, and come with its last phase.
  @impl true
  def on_add_to_map(%{creature_id: @puddle, guid: guid}, ctx),
    do: [{:set_damage_scale, guid, HeldHazards.place_hazard(1627, to_string(Shiphand.difficulty(ctx)))}]

  def on_add_to_map(_entity, _ctx), do: :ok

  # Off, Burn and the floor valves' proxies are this script's timers: a repeating proxy of the server's begins before its row's
  # delay is over, and would burn before the vent is open.
  @impl true
  def on_timer({:wall, prop}, _data, ctx) do
    [
      {:timer, {:wall, prop}, @wall_cycle_ms},
      {:timer, {:open, prop}, @open_ms},
      {:timer, {:shut, prop, @off, @on}, @wall_shut_ms},
      cast(prop, @on,
        skip_proxies: [@off, @burn],
        finish_ms: @wall_shut_ms,
        telegraphs_from: before(prop),
        # On's Knockdown row waits 2 s, the server's comes at once and would hold a player in the wedge until it burns. The
        # runner of the retail video is burnt and runs on.
        spared: Enum.map(Context.players(ctx), & &1.guid)
      )
    ] ++ for(ms <- @wall_burns_ms, do: {:timer, {:burn, prop, ms}, ms})
  end

  def on_timer({:floor, prop}, _data, _ctx) do
    [
      {:timer, {:floor, prop}, @floor_cycle_ms},
      {:timer, {:open, prop}, @open_ms},
      {:timer, {:burst, prop}, @burst_ms},
      {:timer, {:shut, prop, @shut_off, @warning}, @floor_shut_ms},
      cast(prop, @warning, skip_proxies: [@burst, @shut_off], finish_ms: @floor_shut_ms)
    ] ++ for(ms <- @floor_burns_ms, do: {:timer, {:scorch, prop, ms}, ms})
  end

  def on_timer({:burn, prop, _ms}, _data, _ctx),
    do: [cast(prop, @burn, telegraphs_from: before(prop))]

  def on_timer({:burst, prop}, _data, _ctx),
    do: [cast(prop, @burst, skip_proxies: [@shut_off], finish_ms: @floor_shut_ms - @burst_ms)]

  def on_timer({:scorch, prop, _ms}, _data, _ctx), do: [cast(prop, @flame_spout, around: @circle)]
  def on_timer({:open, prop}, _data, _ctx), do: [{:door, {:spawned, {:lid, prop}}, :open}]

  # The spell that ends the flames, and would begin the next round.
  def on_timer({:shut, prop, spell, next}, _data, _ctx),
    do: [{:door, {:spawned, {:lid, prop}}, :close}, cast(prop, spell, skip_proxies: [next])]

  def on_timer(_name, _data, _ctx), do: :ok

  defp lid(prop, at, rotation) do
    opts = %{
      entity_type: @door,
      tag: {:lid, prop},
      display_info: @lid_display,
      active_prop_id: Bitwise.bsl(prop, 32) + @layout
    }

    {:spawn, @lid, at, turned(opts, rotation)}
  end

  defp valve(prop, at, yaw, display),
    do: {:spawn, @valve, at, %{tag: {:valve, prop}, display_info: display, keep_height: true, yaw: yaw}}

  # Where a short pipe stands for its spout to be behind the mouth of a pipe whose way out is `out` (a yaw of 0 is along -z).
  defp nozzle_place({x, y, z}, out) do
    {left, up, ahead} = @spout
    {sin, cos} = {:math.sin(out), :math.cos(out)}
    inwards = ahead + @behind
    {x + left * cos + inwards * sin, y - up, z - left * sin + inwards * cos}
  end

  defp turned(opts, {yaw, pitch, roll}),
    do: Map.merge(opts, %{yaw: radians(yaw), pitch: radians(pitch), roll: radians(roll)})

  defp cast(prop, spell, opts),
    do:
      {:cast, {:spawned, {:valve, prop}}, spell, {:spawned, {:valve, prop}},
       [hold_facing: true] ++ opts}

  # The client draws the wedge from the valve on: here too, at the height of the floor.
  defp before(prop) do
    {_, at, _, floor, out, _} = List.keyfind!(@wall, prop, 0)
    {x, _, z} = nozzle_place(at, radians(out))
    {{x, floor, z}, radians(out)}
  end

  defp radians(degrees), do: degrees * :math.pi() / 180
end
