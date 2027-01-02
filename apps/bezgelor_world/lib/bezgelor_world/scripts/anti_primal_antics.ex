defmodule BezgelorWorld.Scripts.AntiPrimalAntics do
  @moduledoc """
  "Anti-Primal Antics" (quest 10014, a daily of both factions; Blighthaven, the Seraphic Wood): in a custodial suit with a
  jetpack the player collects anti-primal waste off the wasteoids that hover over the wood, and brings it to an intake
  (GitHub #3872). `BezgelorWorld.Scripts.CustodialSuit` is the suit's work; this is the quest's part of it.

  What the client tables say:

    * the Controls (Creature2 70435) ask whether to activate the system (Spell4 80002); from then on the player sees the
      Containment Field (70441, prerequisite 37495) and the Custodial Suit (70436, 37526);
    * the suit and its Charger (70437) each put the suit on (80000), whose bar has the Jet Boost (79999: 50 m on and 25 m up
      in a second, and again a second later) and a button to take it off (80001). The rows of 80000 last until it is taken
      off, unlike those of the housing challenge's suit, which last a minute;
    * a Creepoid (70440) gives one stack of Anti-Primal Waste (80003), a Sleazoid (70439) up to three, within 3 m; five is the
      most one can carry, and it is lost a minute after the last. Without the suit the touch takes 66% of the health;
    * the wasteoids are shown while the quest is accepted (37500), to every player who has it: they share them;
    * the Intake (70438) takes the waste, each stack one of the 25 (that its reach is the area of WorldLocation2 49953, which
      lies over it, is our reading: no table names it);
    * outside the field the Jet Boost only says so (text 682195);
    * Spell4 79761, "Q9968/Q10014 - Courtesy Teleport to Nursery Trading Post", asks whether to go back to the giver.

  The wasteoids' places are where the Jabbithole archive saw them (Datacube 31567 and 31568), 13 of them with either kind. It has no
  heights. Four of the places are inside the wood's rocks at any lower height, so those hover over the rocks' tops.

  Designed (docs/design/designed-values.md, "Anti-Primal Antics"): the heights, that every place is taken, the kind that
  comes and when (`return_ms/0`), and when the suit comes off by itself: with the 25th, with the quest, at a death, outside
  Blighthaven.
  No recording of the quest was found.

  The wasteoids are there only while somebody who has the quest accepted is near the wood: their circles would keep the empty world
  from resting (`BezgelorWorld.Zone.EmptyZone`).
  """
  use BezgelorWorld.Script, map: 1061, objectives: [19_097]

  alias BezgelorData.Store
  alias BezgelorProtocol.Packets.World.ServerStoryPanelCustomShow
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.CustodialSuit

  @quest 10_014
  @accepted 1
  @achieved 2

  @activate_controls 80_002
  @waste_index 2
  @suit_objective 19_096
  @waste_objective 19_097
  @goal 25

  @suit_unit 70_436
  @charger 70_437
  @sleazoid 70_439
  @creepoid 70_440

  @suit 80_000
  # The look of the suit that waits for its player.
  @hologram 80_005
  @courtesy 79_761

  @custodial %{
    suit: @suit,
    waste: 80_003,
    suit_ms: nil,
    wasteoids: %{
      @creepoid => %{stacks: 1, circle: 80_004},
      @sleazoid => %{stacks: 3, circle: 80_006}
    },
    burst: 80_008,
    most: 5,
    reach: 3.0,
    harm: 0.66
  }

  @field_active 682_212
  @equipped 682_194
  @recharged 682_193

  # WorldLocation2 49957 (the field's middle) and 49953 (the intake).
  @field_at {3956.583, -923.698, -5641.73}
  @intake_at {3970.92, -957.192, -5633.49}
  @intake_reach 5.764

  # Blighthaven: the suit's spell names it.
  @blighthaven 2227

  @spots [
           # over the rocks
           {3922.5, -887.2, -5648.5},
           {3970.5, -882.1, -5651.5},
           {3886.5, -885.2, -5648.5},
           {3985.5, -857.5, -5649.5},
           # 14 to 24 m over the ground
           {3951.5, -934.1, -5650.5},
           {3962.5, -945.5, -5570.5},
           {3883.5, -938.0, -5622.5},
           {3982.5, -947.8, -5578.5},
           {4013.5, -928.8, -5610.5},
           {3938.5, -927.4, -5689.5},
           {3891.5, -921.8, -5665.5},
           {3917.5, -942.0, -5614.5},
           {3940.5, -928.2, -5584.5},
           {3925.5, -933.3, -5688.5},
           {3948.5, -927.7, -5707.5},
           {3955.5, -919.7, -5676.5},
           {3941.5, -931.2, -5665.5},
           {3914.5, -933.1, -5694.5},
           {3961.5, -942.5, -5592.5},
           {3900.5, -917.8, -5683.5},
           {3988.5, -950.9, -5578.5},
           {3964.5, -940.8, -5619.5},
           {3911.5, -943.3, -5603.5},
           {3995.5, -939.4, -5601.5},
           {4010.5, -927.5, -5622.5},
           {3938.5, -933.8, -5573.5},
           {3942.5, -942.2, -5621.5}
         ]
         |> Enum.with_index()
         |> Map.new(fn {at, i} -> {i, at} end)

  # Designed: how often the script looks, with somebody at work and without; how near the field's middle (m) a player of the
  # quest has to be for the wasteoids to be there: the field's 98.7 m and the 200 m a player sees.
  @watch_ms 250
  @idle_ms 1_000
  @near 300.0
  # A longer way between two looks is no flight (m): the boost makes 12.5.
  @leap 40.0

  @doc "Where the wasteoids hover, place => position."
  def spots, do: @spots

  @doc "The suit's numbers (`t:BezgelorWorld.Scripts.CustodialSuit.t/0`)."
  def custodial, do: @custodial

  @doc "The middle of the intake's area and its reach (m)."
  def intake, do: {@intake_at, @intake_reach}

  @doc "How long after a wasteoid was taken the next comes to its place (ms; designed)."
  def return_ms, do: 30_000

  # -- hooks ----------------------------------------------------------------------------

  # The state: `out`, the wasteoids that are there (place => Creature2 id); `due`, when the next comes to a place; `at`, where
  # each player was at the last look; `charged`, when each suit was put on. `run?`: is somebody at work? `accepted`: who had
  # the quest accepted at the last look; `chargers`: the Charger's unit.
  @impl true
  def on_load(_ctx), do: {[{:timer, :watch, @idle_ms}], idle()}

  @impl true
  def on_timer(:watch, _data, ctx) do
    s = Context.state(ctx)
    accepted = accepted(ctx)
    chargers = if s.chargers == [], do: chargers(ctx), else: s.chargers

    {actions, s} =
      case near(ctx, accepted) do
        [] -> rest(s)
        players -> work(ctx, s, players)
      end

    s = %{s | accepted: MapSet.new(accepted), chargers: chargers}
    {actions ++ [{:timer, :watch, if(s.run?, do: @watch_ms, else: @idle_ms)}], s}
  end

  def on_timer(_name, _data, _ctx), do: :ok

  @doc """
  Is a press refused before its cast? The Charger is there for who has the quest accepted: its row says "every step", but not of
  which quest, so the client offers it to everybody (`BezgelorData.UnitFlags`).
  """
  def refuses_unit?(player, unit, %{accepted: accepted, chargers: chargers}),
    do: unit in chargers and not MapSet.member?(accepted, player)

  @impl true
  def on_activate(%{guid: player}, %{creature_id: id}, kind, ctx)
      when id in [@suit_unit, @charger] and kind in [:plain, :activate] do
    s = Context.state(ctx)
    line = if id == @charger, do: @recharged, else: @equipped

    {[{:packet, player, ServerStoryPanelCustomShow.new(:default, line)}],
     put_in(s.charged[player], Context.now(ctx))}
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  @impl true
  def on_interaction_answer(player, @activate_controls, :succeeded, _ctx),
    do: [{:packet, player, ServerStoryPanelCustomShow.new(:urgent, @field_active)}]

  def on_interaction_answer(_player, _spell4_id, _answer, _ctx), do: :ok

  # Dropped, or handed in.
  @impl true
  def on_quest_state_change(%{guid: player}, @quest, new, _old, ctx)
      when new not in [@accepted, @achieved],
      do: strip(ctx, player)

  def on_quest_state_change(_player, _quest, _new, _old, _ctx), do: :ok

  # (an aura with no time of its own outlasts its holder's death)
  @impl true
  def on_unit_death(%{type: :player, guid: player}, _killer, ctx), do: strip(ctx, player)
  def on_unit_death(_unit, _killer, _ctx), do: :ok

  # The client reports a place in Blighthaven or out of it.
  @impl true
  def on_enter_zone(%{guid: player}, world_zone_id, ctx)
      when is_integer(world_zone_id) and world_zone_id > 0,
      do: if(in_blighthaven?(world_zone_id, 16), do: :ok, else: strip(ctx, player))

  def on_enter_zone(_player, _world_zone_id, _ctx), do: :ok

  # -- the work --------------------------------------------------------------------------

  defp idle,
    do: %{
      run?: false,
      out: %{},
      due: %{},
      at: %{},
      charged: %{},
      accepted: MapSet.new(),
      chargers: []
    }

  defp accepted(ctx) do
    for guid <- Context.players_on_quests(ctx, [@quest]),
        Context.quest_state(ctx, guid, @quest) == @accepted,
        do: guid
  end

  defp chargers(ctx), do: for(%{guid: guid} <- Context.creatures(ctx, @charger), do: guid)

  # Who of them is near the wood.
  defp near(ctx, accepted) do
    for guid <- accepted,
        %{position: at} = p <- [Context.player(ctx, guid)],
        Context.distance(at, @field_at) <= @near,
        do: p
  end

  defp rest(%{run?: false} = s), do: {[], %{s | charged: %{}}}

  defp rest(_s) do
    {[{:remove_aura, {:creature_id, @suit_unit}, @hologram, :any}] ++
       for({spot, _at} <- @spots, do: {:despawn, {:spawned, {:waste, spot}}}), idle()}
  end

  defp work(ctx, %{run?: false} = s, _players) do
    {come, s} =
      come(ctx, %{
        s
        | run?: true,
          due: Map.new(@spots, fn {spot, _} -> {spot, Context.now(ctx)} end)
      })

    {[{:apply_aura, {:creature_id, @suit_unit}, @hologram}] ++ come, s}
  end

  defp work(ctx, s, players) do
    {come, s} = come(ctx, s)

    alive = Enum.filter(players, & &1.alive?)
    {done, s} = Enum.flat_map_reduce(alive, s, &player(ctx, &1, &2))
    done = Enum.flat_map(alive, &equipped(ctx, &1.guid)) ++ done
    {come ++ done, %{s | at: Map.new(players, &{&1.guid, &1.position})}}
  end

  # "Equip the Custodial Suit" (19096) names the suit; its target group has the charger beside it, which gives one as well,
  # also before the Controls were used: the step is done once it is open and its player is in the suit.
  defp equipped(ctx, player) do
    with [controls, 0 | _] when controls >= 1 <- Context.quest_objectives(ctx, player, @quest),
         true <- Context.has_aura?(ctx, player, @suit) do
      [{:advance_objective, player, @suit_objective, 1}]
    else
      _ -> []
    end
  end

  defp come(ctx, s) do
    now = Context.now(ctx)
    {here, later} = Map.split_with(s.due, fn {_spot, at} -> at <= now end)

    Enum.flat_map_reduce(here, %{s | due: later}, fn {spot, _at}, s ->
      id = Enum.random([@creepoid, @sleazoid])

      {[
         {:spawn, id, @spots[spot],
          keep_height: true, gated: true, tag: {:waste, spot}, experience: false}
       ] ++ CustodialSuit.hover(@custodial, unit(spot), id), put_in(s.out[spot], id)}
    end)
  end

  defp unit(spot), do: {:alive, {:spawned, {:waste, spot}}}

  defp player(ctx, p, s) do
    suited? = Context.has_aura?(ctx, p.guid, @suit)
    carried = Context.stacks(ctx, p.guid, @custodial.waste)
    now = Context.now(ctx)
    # (one who came in with the suit on: from now)
    s = if suited?, do: %{s | charged: Map.put_new(s.charged, p.guid, now)}, else: s

    cond do
      not suited? and carried > 0 ->
        {[{:remove_aura, p.guid, @custodial.waste}], s}

      suited? and CustodialSuit.run_down?(@custodial, s.charged[p.guid], now) ->
        {strip(ctx, p.guid), %{s | charged: Map.delete(s.charged, p.guid)}}

      suited? and carried > 0 and Context.distance(p.position, @intake_at) <= @intake_reach and
          activated?(ctx, p.guid) ->
        {deliver(ctx, p, carried), s}

      true ->
        touch(p, suited?, carried, s, now)
    end
  end

  # (before the Controls are used the log would not take the waste: it stays with the player)
  defp activated?(ctx, player),
    do: match?([controls | _] when controls >= 1, Context.quest_objectives(ctx, player, @quest))

  # With the last of the waste the suit has done its work, and the way back is offered.
  defp deliver(ctx, p, carried) do
    brought = Enum.at(Context.quest_objectives(ctx, p.guid, @quest) || [], @waste_index, 0)

    [
      {:remove_aura, p.guid, @custodial.waste},
      {:advance_objective, p.guid, @waste_objective, carried}
    ] ++
      if brought + carried >= @goal,
        do: [{:remove_aura, p.guid, @suit}, {:player_cast, p.guid, @courtesy, p.guid}],
        else: []
  end

  defp touch(p, suited?, carried, s, now) do
    from = Map.get(s.at, p.guid, p.position)

    touched =
      for {spot, id} <- s.out, passed?(from, p.position, @spots[spot]), do: {unit(spot), id}

    {actions, taken} = CustodialSuit.touch(@custodial, p, suited?, carried, touched)

    {actions,
     Enum.reduce(taken, s, fn {:alive, {:spawned, {:waste, spot}}}, s ->
       %{s | out: Map.delete(s.out, spot), due: Map.put(s.due, spot, now + return_ms())}
     end)}
  end

  @doc "Did a player who went from `from` to `to` between two looks come within a wasteoid's reach of `at`?"
  def passed?(from, to, at) do
    from = if Context.distance(from, to) > @leap, do: to, else: from
    {fx, fy, fz} = from
    {dx, dy, dz} = {elem(to, 0) - fx, elem(to, 1) - fy, elem(to, 2) - fz}
    {ax, ay, az} = at
    length = dx * dx + dy * dy + dz * dz

    t =
      if length == 0.0,
        do: 0.0,
        else: ((ax - fx) * dx + (ay - fy) * dy + (az - fz) * dz) / length

    t = t |> max(0.0) |> min(1.0)
    Context.distance({fx + t * dx, fy + t * dy, fz + t * dz}, at) <= @custodial.reach
  end

  defp strip(ctx, guid), do: CustodialSuit.strip(@custodial, ctx, guid)

  # Is a WorldZone Blighthaven, or in it?
  defp in_blighthaven?(@blighthaven, _depth), do: true

  defp in_blighthaven?(zone_id, depth) when is_integer(zone_id) and zone_id > 0 and depth > 0 do
    case Store.get(:zones, zone_id) do
      {:ok, zone} -> in_blighthaven?(Map.get(zone, :parent_zone_id), depth - 1)
      _ -> false
    end
  end

  defp in_blighthaven?(_zone_id, _depth), do: false
end

defmodule BezgelorWorld.Scripts.AntiPrimalAntics.JetBoost do
  @moduledoc """
  The Jet Boost (Spell4 79999) of the Anti-Primal Custodial Suit outside the Containment Field: its rows lift nobody there
  (prerequisite 37498), and the one that is left (37497, a signal to the server's script) says why, text 682195.
  """
  use BezgelorWorld.Script, spell: 79_999

  alias BezgelorProtocol.Packets.World.ServerStoryPanelCustomShow
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Spell.Prerequisite

  @outside 37_497
  @out_of_range 682_195

  @impl true
  def on_cast(player, _spell, _hit, ctx) do
    with %{position: at} <- Context.player(ctx, player),
         true <- Prerequisite.met?(@outside, %{world_id: ctx.world_id, position: at}) do
      [{:packet, player, ServerStoryPanelCustomShow.new(:urgent, @out_of_range)}]
    else
      _ -> :ok
    end
  end
end
