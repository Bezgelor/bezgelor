defmodule BezgelorWorld.Scripts.RageLogicAsteroid do
  @moduledoc """
  The optional objectives of Rage Logic (world 1627, public event 214) that are more than a count:

    * the **Overseerbots** (1499 "Destroy the Overseers Simultaneously"): the three have to fall within a minute of the first.
      When the time is up with one still standing, the fallen ones are back at their places and the count is 0 again, as often as
      it takes. The client's own lines go with it (LocalizedText 411808 when they are deployed, 411812 when a try failed);
    * the **Ragebot Drillers** (1496 "Hack Ragebot Drillers to turn them against the Ragebots"): the tracker's ability "Ragebot
      Driller Hack" (Spell4 43616: 2 s, 5 m, once every 20 s; the definition's `abilities`, `Scripts.RageLogicHack` reports the
      cast) turns a Driller to the player's side. It follows the player, drills the Ragebots near it and takes their blows, until
      it is destroyed or its minute is over. One Driller helps the group at a time, and each counts once;
    * the six **Scanners** (1493) fly to and fro over the surface, 10 to 50 m up, each along a route of its own through places
      where the Jabbithole archive's players saw them on normal (`scanner_routes/0`). Which places one Scanner joined, and its
      speed, are guesses;
    * on **veteran**, 100 Ragebots rammed with a speeder's shield (4688), open from the start: every Ragebot of the surface that a
      pulse of the Ramming Shield reaches counts once (`Scripts.RageLogicRam`). A retail recording of a higher difficulty has it on the
      tracker (https://www.youtube.com/watch?v=FuS35KQq2RQ&t=190s), one of the normal mission does not
      (https://www.youtube.com/watch?v=FTnnJb4gIVo&t=80s), and the archived wiki page names it for veteran's gold alone.

  Reference: a player's account of the retail mission (a first and last kill 47 s apart, timed in a video, counted; the hacked
  Drillers help) and the archived wiki page ("you have to be very quick", "multiple tries"; "you can only have one hacked and
  helping you at a time, wait for him to be killed, then hack another one"). The minute, what a failed try does, how hard a
  Driller hits and is hit, and how long it lasts are guesses.
  """
  use BezgelorWorld.Script, map: 1627

  alias BezgelorProtocol.Packets.World.ServerStoryPanelCustomShow
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.Shiphand

  @event 214

  @overseers_objective 1499
  @overseers [44_232, 69_107]
  @overseers_ms 60_000
  @deployed_text 411_808
  @backup_relay_text 411_812
  @ragebot_faction 233

  @ragebots_objective 783
  @ram_objective 4688
  # The Ragebots of the surface, normal and veteran (those 783 counts).
  @surface_ragebots [32_302, 69_096, 32_324, 69_097, 43_827, 69_106, 32_322, 69_095, 32_323, 69_094, 44_232, 69_107]

  @hack_objective 1496
  @drillers [32_325, 69_100]
  @factory_ragebots [43_273, 69_103, 43_276, 69_104, 43_284, 69_105]
  @driller_attack 24_990
  # What a Ragebot of the factory strikes back with: the auto-attack of its kind (Enforcer, Scrapper, Picker).
  @ragebot_attacks %{43_273 => 4_537, 69_103 => 4_537, 43_276 => 4_699, 69_104 => 4_699, 43_284 => 4_617, 69_105 => 4_617}
  @helper_ms 60_000
  @helper_tick_ms 1_500
  @helper_sight 25.0
  # (a Ragebot on another floor of the factory is not in sight)
  @helper_height 5.0
  @helper_reach 4.0
  @helper_follow 6.0
  @helper_speed 6.0
  # The share of its foe's health a Driller's blow takes, and of the Driller's that the foe's takes (percent).
  @helper_deals 12
  @helper_takes 5

  @scanners [43_827, 69_106]
  @scanner_speed 4.0
  @scanner_routes [
    [{-112, -694, 10}, {-100, -694, 15}, {-91, -692, 22}, {-102, -694, 22}, {-115, -695, 20}],
    [{-109, -687, 7}, {-98, -687, 8}, {-88, -684, 11}, {-77, -679, 23}, {-70, -676, 36}, {-59, -673, 31}, {-52, -672, 33}],
    [{-36, -682, 46}, {-27, -682, 34}, {-25, -680, 21}, {-1, -679, 17}, {17, -679, -7}, {9, -680, -28}, {1, -681, -44}, {-5, -680, -83}],
    [{19, -685, 77}, {24, -681, 62}, {27, -679, 50}, {29, -677, 37}, {28, -677, 28}],
    [{92, -695, -14}, {107, -698, -36}, {118, -686, -51}, {127, -693, -62}, {143, -686, -84}],
    [{-55, -673, 16}, {-32, -671, 5}, {-18, -673, 0}, {-8, -672, -22}, {-12, -667, -63}, {0, -668, -97}]
  ]

  @doc "The Scanners' routes over the asteroid; each Scanner is spawned at the start of one."
  def scanner_routes, do: for(route <- @scanner_routes, do: for({x, y, z} <- route, do: {x / 1, y / 1, z / 1}))

  @doc "How long after the first Overseerbot the other two may fall (ms)."
  def overseers_ms, do: @overseers_ms

  @impl true
  def on_load(_ctx), do: {[], %{fallen: [], overseers_done: false, hacked: MapSet.new(), helper: nil, rammed: MapSet.new()}}

  @impl true
  def on_add_to_map(%{creature_id: id, guid: guid, position: at}, _ctx) when id in @scanners do
    route = Enum.min_by(scanner_routes(), &Context.distance(hd(&1), at))
    [{:patrol, guid, route, %{speed: @scanner_speed, mode: :back_and_forth}}]
  end

  def on_add_to_map(_entity, _ctx), do: :ok

  @impl true
  def on_public_event_objective(@event, @overseers_objective, :active, _count, _ctx), do: [panel(@deployed_text)]

  def on_public_event_objective(@event, @ragebots_objective, :active, 0, ctx) do
    if Shiphand.difficulty(ctx) == :veteran, do: [{:public_event, :activate, @event, @ram_objective}], else: :ok
  end

  def on_public_event_objective(@event, @overseers_objective, :succeeded, _count, ctx),
    do: {[{:cancel_timer, :overseers}], %{Context.state(ctx) | fallen: [], overseers_done: true}}

  def on_public_event_objective(_event, _objective, _status, _count, _ctx), do: :ok

  # -- the Overseerbots ---------------------------------------------------------------------------------------------------------

  @impl true
  def on_unit_death(%{type: :creature, creature_id: id} = unit, _killer, ctx) when id in @overseers do
    s = Context.state(ctx)

    cond do
      # (the objective hears of the last kill before this hook does)
      s.overseers_done -> :ok
      s.fallen == [] -> {[{:timer, :overseers, @overseers_ms}], %{s | fallen: [unit]}}
      true -> {[], %{s | fallen: [unit | s.fallen]}}
    end
  end

  def on_unit_death(%{guid: guid}, _killer, ctx) do
    case Context.state(ctx) do
      %{helper: %{guid: ^guid}} = s -> {[{:cancel_timer, :helper}], %{s | helper: nil}}
      _ -> :ok
    end
  end

  def on_unit_death(_unit, _killer, _ctx), do: :ok

  @impl true
  def on_timer(:overseers, _data, ctx) do
    s = Context.state(ctx)

    if s.overseers_done do
      :ok
    else
      back =
        for unit <- s.fallen,
            do:
              {:spawn, unit.creature_id, unit.spawn_position || unit.position,
               %{tag: :overseer, level: unit.level, faction: @ragebot_faction, yaw: elem(unit.rotation, 2)}}

      # (one that comes back has given its loot and its experience already)
      {[{:public_event, :set, @event, {@overseers_objective, 0}}, panel(@backup_relay_text)] ++
         back ++ [{:set_flags, {:spawned, :overseer}, %{no_loot: true, no_experience: true}}], %{s | fallen: []}}
    end
  end

  def on_timer(:helper, _data, ctx) do
    case Context.state(ctx) do
      %{helper: %{guid: guid} = helper} ->
        case Context.creature(ctx, guid) do
          %{alive?: true} = driller -> help(driller, helper, ctx)
          _ -> {[], %{Context.state(ctx) | helper: nil}}
        end

      _ ->
        :ok
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok

  # -- the Drillers -------------------------------------------------------------------------------------------------------------

  # Ragebot Driller Hack reached a unit (`Scripts.RageLogicHack`).
  @impl true
  def on_signal(:hack, %{player: player, unit: guid}, ctx) do
    s = Context.state(ctx)

    with nil <- s.helper,
         false <- MapSet.member?(s.hacked, guid),
         %{alive?: true, creature_id: id} when id in @drillers <- Context.creature(ctx, guid),
         %{faction: faction} <- Context.player(ctx, player) do
      {[
         {:set_faction, guid, faction},
         {:set_flags, guid, %{passive: true, no_loot: true, fights_creatures: true}},
         {:evade, guid},
         {:public_event, :advance, @event, @hack_objective, 1},
         {:timer, :helper, @helper_tick_ms}
       ], %{s | hacked: MapSet.put(s.hacked, guid), helper: %{guid: guid, player: player, until: Context.now(ctx) + @helper_ms}}}
    else
      _ -> :ok
    end
  end

  # A pulse of a speeder's shield reached these units (`Scripts.RageLogicRam`). They may be dead of it already.
  def on_signal(:rammed, units, ctx) do
    s = Context.state(ctx)

    rammed =
      for guid <- units,
          not MapSet.member?(s.rammed, guid),
          %{creature_id: id} when id in @surface_ragebots <- [Context.creature(ctx, guid)],
          do: guid

    if rammed == [] or Shiphand.difficulty(ctx) != :veteran,
      do: :ok,
      else: {[{:public_event, :advance, @event, @ram_objective, length(rammed)}], %{s | rammed: MapSet.union(s.rammed, MapSet.new(rammed))}}
  end

  def on_signal(_name, _data, _ctx), do: :ok

  defp help(driller, helper, ctx) do
    again = {:timer, :helper, @helper_tick_ms}

    cond do
      Context.now(ctx) >= helper.until ->
        [{:kill, driller.guid}]

      foe = foe(driller, ctx) ->
        if Context.distance(foe.position, driller.position) > @helper_reach,
          do: [{:move_to, driller.guid, foe.position, @helper_speed}, again],
          else: [{:stop, driller.guid}, {:face, driller.guid, foe.position}] ++ drill(driller, foe, helper) ++ [again]

      true ->
        follow(driller, Context.player(ctx, helper.player)) ++ [again]
    end
  end

  # A round: the Driller's blow and the Ragebot's. The last blow is the player's (the kill counts for 789, as a pet's
  # does). A Ragebot busy with a player strikes back at them, not at the Driller.
  defp drill(driller, foe, helper) do
    blow = share(foe, @helper_deals)

    if foe.health <= blow do
      [{:cast, driller.guid, @driller_attack, foe.guid}, {:hurt, foe.guid, foe.health, helper.player}]
    else
      back =
        if foe.in_combat?,
          do: [],
          else: [{:face, foe.guid, driller.position}, {:cast, foe.guid, Map.fetch!(@ragebot_attacks, foe.creature_id), driller.guid}]

      [{:cast, driller.guid, @driller_attack, foe.guid}, {:hurt, foe.guid, blow, driller.guid}] ++
        back ++ [{:hurt, driller.guid, share(driller, @helper_takes), foe.guid}]
    end
  end

  # The nearest Ragebot of the factory in the Driller's sight.
  defp foe(%{position: {_, y, _} = at}, ctx) do
    ctx
    |> Context.creatures_in_range(at, @helper_sight)
    |> Enum.filter(&(&1.alive? and &1.creature_id in @factory_ragebots and abs(elem(&1.position, 1) - y) <= @helper_height))
    |> Enum.min_by(&Context.distance(&1.position, at), fn -> nil end)
  end

  defp follow(driller, %{position: at}) do
    if Context.distance(at, driller.position) > @helper_follow,
      do: [{:move_to, driller.guid, at, @helper_speed}],
      else: []
  end

  defp follow(_driller, _player), do: []

  defp share(%{max_health: max}, percent) when is_integer(max), do: max(div(max * percent, 100), 1)
  defp share(_unit, _percent), do: 1

  defp panel(text), do: {:packet, :players, ServerStoryPanelCustomShow.new(:urgent, text)}
end
