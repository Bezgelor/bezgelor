defmodule BezgelorWorld.Scripts.UltimateProtogames.Prototentiary do
  @moduledoc """
  The stealth of the Prototentiary: the console, the alarm and who is in the first two halls. The room itself (the Gatekeeper, the
  Warden, the clocks) is the run's (`BezgelorWorld.Scripts.UltimateProtogames`), which hears this script's `mechanic` signals as it
  hears a boss's. Research: `docs/dungeons/ultimate-protogames.md`, "The Prototentiary".

    * **The Gate Console** (Creature2 62987, "Hack the Gate", a cast of 3 s) opens the first gate (objective 2847). Nobody is shut in:
      the gate also opens by itself `gate_ms` after the Gatekeeper fell.
    * **Detector Drones** (`DetectorDrone`) go to and fro in the first hall. Who walks into what one sees loses Shadowstepping (2852).
    * **The alarm** rings when a drone ends its Trigger Alarm: Ghosts is lost (2858), and guards come, two at a time, until somebody uses
      the Alarm Panel (68916) on the wall (4648), at most `waves` times.
    * **Girrok Traps** (`GirrokTrap`) lie in the second hall: stepping into one loses Keen Senses (2856).

  The places and times are `routes.rooms.prototentiary.stealth` in `ultimate-protogames.json`.
  """
  use BezgelorWorld.Script, map: 2980

  require Logger

  alias BezgelorData.Instances

  @world 2980
  @event 594
  @console 62_987
  @gates 62_328
  @panel 68_916
  @drone 68_273
  @trap 62_325

  # "The Alarm has been triggered!" and "The Alarm has ended."
  @rings 589_253
  @ended 589_254

  @doc "The places and times."
  def stealth, do: get_in(Instances.for_world(@world) || %{}, ["routes", "rooms", "prototentiary", "stealth"]) || %{}

  @impl true
  def on_load(_ctx), do: {[], %{open?: false, manned?: false, ringing?: false, waves: 0}}

  @impl true
  def on_signal(name, data, ctx), do: signal(to_string(name), data, state(ctx))

  # The halls are manned when the fight for the gate begins: nothing of them stands about in a run without this room.
  defp signal("boss_engaged", %{"boss" => "gatekeeper"}, s), do: man(s)

  defp signal("boss_down", %{"boss" => "gatekeeper"}, s) do
    {actions, s} = man(s)
    {actions ++ [{:timer, :gate, stealth()["gate_ms"]}], s}
  end

  defp signal("boss_down", %{"boss" => "warden"}, s) do
    gone = for tag <- [:drone, :trap, :guard, :panel], do: {:despawn, {:spawned, tag}}
    {[{:cancel_timer, :guards} | gone], %{s | ringing?: false}}
  end

  defp signal("trigger_alarm", _data, %{ringing?: false} = s), do: ring(s)
  defp signal(_name, _data, _s), do: :ok

  @impl true
  def on_activate(player, %{creature_id: @console}, kind, ctx) when kind in [:activate, :plain, :interact] do
    Logger.info("[Dungeon] Ultimate Protogames: #{player.name} hacked the Gate Console", zone_id: @world)
    {manned, s} = man(state(ctx))
    {actions, s} = open(s)
    {[{:public_event, :advance, @event, stealth()["hack_objective"], 1} | manned] ++ actions, s}
  end

  def on_activate(player, %{creature_id: @panel}, kind, ctx) when kind in [:activate, :plain, :interact] do
    case state(ctx) do
      %{ringing?: true} = s ->
        Logger.info("[Dungeon] Ultimate Protogames: #{player.name} turned the alarm off", zone_id: @world)

        {[{:cancel_timer, :guards}, {:yell, {:spawned, :panel}, {:line, @ended}}, {:despawn, {:spawned, :panel}}, mechanic("alarm_off")],
         %{s | ringing?: false}}

      _ ->
        :ok
    end
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  @impl true
  def on_timer(:gate, _data, ctx), do: open(state(ctx))

  def on_timer(:guards, _data, ctx) do
    case state(ctx) do
      %{ringing?: true} = s -> guards(s)
      _ -> :ok
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok

  # (the other seven gates stand open from the start)
  defp open(%{open?: true} = s), do: {[], s}
  defp open(s), do: {[{:cancel_timer, :gate}, {:door, {:creature_id, @gates}, :open}], %{s | open?: true}}

  defp man(%{manned?: true} = s), do: {[], s}

  defp man(s) do
    cfg = stealth()
    drones = for %{"from" => at} <- cfg["drones"], do: {:spawn, @drone, place(at), %{tag: :drone, keep_height: true, aggro: false}}
    traps = for at <- cfg["traps"], do: {:spawn, @trap, place(at), %{tag: :trap, keep_height: true, aggro: false}}
    {drones ++ traps, %{s | manned?: true}}
  end

  defp ring(s) do
    %{"at" => at, "yaw" => yaw} = stealth()["panel"]
    Logger.info("[Dungeon] Ultimate Protogames: the alarm rings", zone_id: @world)
    {actions, s} = guards(%{s | ringing?: true, waves: 0})

    {[
       {:spawn, @panel, place(at), %{tag: :panel, yaw: yaw / 1, keep_height: true, aggro: false}},
       {:yell, {:spawned, :panel}, {:line, @rings}},
       mechanic("alarm")
     ] ++ actions, s}
  end

  # Two guards, and the next two later while it rings.
  defp guards(s) do
    %{"at" => at, "creatures" => creatures, "waves" => most, "every_ms" => every} = stealth()["guards"]

    if s.waves < most do
      come = for {id, spot} <- Enum.zip(creatures, at), do: {:spawn, id, place(spot), %{tag: :guard, level: 50, aggro: true, loot: false, experience: false}}
      {come ++ [{:timer, :guards, every}], %{s | waves: s.waves + 1}}
    else
      {[], s}
    end
  end

  defp mechanic(event), do: {:signal, :map, "mechanic", %{"event" => event}}
  defp place([x, y, z]), do: {x / 1, y / 1, z / 1}
end

defmodule BezgelorWorld.Scripts.UltimateProtogames.DetectorDrone do
  @moduledoc """
  A Detector Drone (Creature2 68273) of the Prototentiary: it goes to and fro between two points with the Detector on (Spell4 72074:
  10.5 m ahead over 73.5 degrees, and 3.5 m round it). When it sees a player it stops and casts Trigger Alarm (72111, 5 s). Interrupted,
  there is no alarm. After either it is blind for a while, then it goes on. It cannot be destroyed (a guess: nothing says that it could).
  """
  use BezgelorWorld.Script, creature: [68_273]

  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.UltimateProtogames.Prototentiary

  @detector 72_074
  @alarm 72_111
  @alarm_ms 5_000
  # How often the Detector looks.
  @look_ms 250

  @impl true
  def on_load(ctx) do
    {[
       {:set_flags, :self, %{invulnerable: true, passive: true, never_fights: true}},
       {:auto_attack, :self, false},
       {:set_interrupt_armor, :self, 0},
       {:timer, :leg, 500}
     ] ++ detect(), %{way: way(owner(ctx).position), mode: :watches}}
  end

  @doc "The two ends of the way of a drone that appears at `at`, the one it goes to first in front."
  @spec way(tuple()) :: [tuple()]
  def way({x, _, z}) do
    %{"from" => from, "to" => to} = Enum.min_by(Prototentiary.stealth()["drones"], fn %{"from" => [fx, _, fz]} -> (fx - x) ** 2 + (fz - z) ** 2 end)
    for [px, py, pz] <- [to, from], do: {px / 1, py / 1, pz / 1}
  end

  @impl true
  def on_timer(:leg, _data, ctx) do
    with %{mode: :watches, way: [to, back]} = s <- state(ctx), %{position: at} <- owner(ctx) do
      cfg = Prototentiary.stealth()
      ms = round(Context.distance(at, to) / cfg["drone_speed"] * 1000)
      {[{:move_to, :self, to, cfg["drone_speed"]}, {:timer, :leg, ms + cfg["drone_pause_ms"]}], %{s | way: [back, to]}}
    else
      _ -> :ok
    end
  end

  def on_timer(:raise, _data, _ctx), do: [{:stop, :self}, {:stop_casting, :self}, {:cast, :self, @alarm, :self}]
  def on_timer(:resume, _data, ctx), do: {detect() ++ [{:timer, :leg, 0}], %{state(ctx) | mode: :watches}}
  def on_timer(_name, _data, _ctx), do: :ok

  @impl true
  def on_spell_hit(@detector, hit, ctx) do
    s = state(ctx)

    if s.mode == :watches and Enum.any?(hit, &match?(%{alive?: true}, Context.player(ctx, &1))) do
      blind = Prototentiary.stealth()["drone_blind_ms"]

      {[
         {:cancel_timer, :leg},
         {:timer, :raise, 0},
         {:timer, :resume, @alarm_ms + blind},
         {:signal, :map, "mechanic", %{"event" => "drone_spotted"}}
       ], %{s | mode: :seen}}
    else
      :ok
    end
  end

  def on_spell_hit(_spell4_id, _hit, _ctx), do: :ok

  @impl true
  def on_cast_completed(@alarm, _hit, _ctx), do: [{:signal, :map, "trigger_alarm", %{}}]
  def on_cast_completed(_spell4_id, _hit, _ctx), do: :ok

  defp detect, do: [{:cast, :self, @detector, :self, [repeat_ms: @look_ms, quiet_repeats: true, turning: true]}]
end

defmodule BezgelorWorld.Scripts.UltimateProtogames.GirrokTrap do
  @moduledoc """
  A Girrok Trap (Creature2 62325) of the Prototentiary: armed after the 2 s cast of Spell4 72091, it closes on the first player who steps
  into it (2.5 m). The client's own spell hurts them and stuns them for 5 s (72126). Then the trap is gone.
  """
  use BezgelorWorld.Script, creature: [62_325]

  alias BezgelorWorld.Script.Context

  @trap 72_091
  @look_ms 250
  @gone_ms 1_500

  @impl true
  def on_load(_ctx) do
    {[
       {:set_flags, :self, %{invulnerable: true, passive: true, never_fights: true, stationary: true, untargetable: true}},
       {:auto_attack, :self, false},
       {:cast, :self, @trap, :self, [repeat_ms: @look_ms, quiet_repeats: true]}
     ], %{closed?: false}}
  end

  @impl true
  def on_spell_hit(@trap, hit, ctx) do
    if not state(ctx).closed? and Enum.any?(hit, &(Context.player(ctx, &1) != nil)) do
      {[{:timer, :closed, 0}, {:timer, :gone, @gone_ms}, {:signal, :map, "mechanic", %{"event" => "trap_sprung"}}], %{closed?: true}}
    else
      :ok
    end
  end

  def on_spell_hit(_spell4_id, _hit, _ctx), do: :ok

  @impl true
  def on_timer(:closed, _data, _ctx), do: [{:stop_casting, :self}]
  def on_timer(:gone, _data, _ctx), do: [{:despawn, :self}]
  def on_timer(_name, _data, _ctx), do: :ok
end
