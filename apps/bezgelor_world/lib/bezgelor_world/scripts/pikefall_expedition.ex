defmodule BezgelorWorld.Scripts.PikefallExpedition do
  @moduledoc """
  "Mining Opportunity" (5284) and the public event it starts, Pikefall Expedition (49; Algoroc, Demonclaw Pass).

  The quest has no step: "Loftite" Pike (21146) waits by the road with two Miners (21302), and the one click on "I'll help
  build your camp." completes it and starts the event. What follows is taken from four whole runs on film (TheRealLink,
  Algoroc parts 7 and 8, 2018-11-13; Menelamdir, part 8, 2018-11-23), from the client's tables and from where Jabbithole
  saw the units (docs/design/designed-values.md, "Pikefall Expedition"):

    1. Pike and the Miners run down the road to the camp (Spline2 5843 and 5849). 20 s after the click the camp stands, in
       a cloud of smoke: it is a plug of the client's own (World 1262 on WorldSocket 1167). The 10-minute bonus (214) and
       "Return Supplies to Expedition Depots" (59) open then: Expedition Supplies (22139) lie about, and a depot (21131)
       takes what the player holds (the event's virtual item 876).
    2. With 15 supplies in, the camp grows (World 1259 on the same socket) and Pike calls. "Deploy Mining Drills or kill
       Rockgnasher Canimid" (60) opens: a Mining Drill (21808) stands on the platforms, by the depot and on two carts
       (Platform 21153) that ride round the field (Spline2 6085 and 6105). Picking one up is its spell 29067: a slower
       walk and a bar with "Deploy Mining Drill" (29066), which is only a signal to this script. Beside a Crystal Deposit
       (21818, a glint on the ground) the vein is rich and counts 3, anywhere else it is weak and counts 1; Rockgnasher
       Canimids (21809) may come up with it, and a kill counts 2.
    3. At 50 Pike calls again and the Stalagmight (18628), who stands there all the time, is to be killed (61).
    4. Pike thanks the players, the camp is gone, and he and the Miners come back up the road behind four carts of
       loftite (23130). He offers the work again.

  A run nobody has been in for three minutes is reset: Pike and the Miners are back by the road at once.
  """
  use BezgelorWorld.Script, map: 51

  alias BezgelorProtocol.Packets.World.{ServerStoryPanelCustomShow, ServerUnitInUse}
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.BossKit

  @quest 5_284
  @completed 3
  @event 49
  @bonus 214
  @supplies_step 59
  @drills_step 60

  @pike 21_146
  @miner 21_302
  @engineer 22_132
  @depot 21_131
  @supplies 22_139
  @drill 21_808
  @deployed 21_843
  @deposit 21_818
  @canimid 21_809
  @platform 21_153
  @cart 23_130

  # EntityTypes, as the Creature2 rows' CreationTypeEnum has them.
  @collectible 8
  @simple 10
  @platform_type 11

  @pick_up 29_067
  @deploy 29_066

  # LocalizedText rows.
  @drills_call 188_423
  @beast_call 188_749
  @thanks_call 195_109
  @rich_vein 186_968
  @weak_vein 186_970

  # The camp's two looks: WorldSocket 1167 is three by two cells of 32 m.
  @socket 1_167
  @area {2784.0, -3776.0, 2880.0, -3712.0}
  # Where the props of both looks of the camp can be stood on; the rocks at its north edge are the world's own.
  @floors {2804.0, -3774.0, 2864.0, -3726.0}
  @flags 62
  @camp 1_262
  @built_camp 1_259
  # The cloud each of them comes in: VisualEffect 13312 (Smoke_ConstructionCloud_9mR, 5 s; no spell names it) on the
  # Expedition Worker Nodes, thirteen captured units nobody sees that stand all over the camp.
  @worker_node 21_132
  @cloud 13_312

  # By the road (WorldLocation2 15717, 16731, 16732) and in the camp (16308, 16313, 16314): Pike, then the Miners.
  @road [{2963.3, -970.2, -3833.8}, {2967.4, -970.3, -3835.3}, {2964.1, -969.6, -3828.4}]
  @in_camp [{2850.2, -967.3, -3743.2}, {2861.4, -967.1, -3732.4}, {2826.4, -965.9, -3755.4}]
  # The road they look at while they wait.
  @road_side {2955.9, -970.9, -3830.8}
  @ways [5_843, 5_843, 5_849]
  # The Miners' rounds while drills are deployed: camp to the diggings and back.
  @rounds [6_216, 6_215]

  @run_speed 5.5
  @walk_speed 3.7
  @round_speed 2.5

  # The four carts: how far ahead of Pike each sets out and how far left (-) or right of the middle of the road it goes
  # (metres), as they stand to each other on film. Their look is the wheelbarrow full of crystals, which the Loftite Carts
  # of Tremor Ridge (37586) are captured with; the row's own is the empty one.
  @carts [{14.0, -0.6}, {11.5, 0.6}, {8.5, -1.2}, {7.5, 1.2}]
  @loaded 25_036

  @camp_ms 20_000
  @again_ms 60_000
  @drill_back_ms 20_000
  @deployed_ms 15_000
  # How often it is looked whether somebody is back by the road, and how near his place that is (metres).
  @home_check_ms 700
  @there 0.5

  # Depots: the marker of the step (WorldLocation2 16836, where Jabbithole saw one), and round the camp as on film.
  @depots [{2840.2, -967.9, -3764.5}, {2862.5, -967.5, -3750.5}, {2822.0, -965.0, -3744.0}]

  # Where Jabbithole saw Expedition Supplies.
  @supply_spots [
    {2805.5, -3789.5},
    {2856.5, -3802.5},
    {2835.5, -3816.5},
    {2895.5, -3724.5},
    {2772.5, -3826.5},
    {2895.5, -3832.5},
    {2828.5, -3870.5},
    {2835.5, -3700.5},
    {2806.5, -3840.5},
    {2879.5, -3826.5},
    {2766.5, -3902.5},
    {2840.5, -3953.5},
    {2747.5, -3886.5},
    {2933.5, -3929.5},
    {2784.5, -3730.5},
    {2870.5, -3861.5},
    {2817.5, -3722.5},
    {2787.5, -3875.5},
    {2733.5, -3859.5},
    {2930.5, -3739.5}
  ]

  # Mining Drills on the east and west platform, by the depot and on the carts that stand in the camp: Jabbithole's
  # places, on the floors of the plug's own props.
  @drill_spots [
    {2852.5, -965.14, -3767.5},
    {2854.5, -965.14, -3768.5},
    {2858.5, -965.14, -3767.5},
    {2858.5, -965.14, -3762.5},
    {2854.5, -965.14, -3758.5},
    {2849.5, -965.14, -3763.5},
    {2813.5, -960.27, -3762.5},
    {2842.5, nil, -3759.5},
    {2843.5, nil, -3757.5},
    {2825.5, -966.1, -3768.5},
    {2830.3, -966.1, -3766.9},
    {2832.5, -966.1, -3767.5}
  ]

  @engineer_spots [{2855.5, -965.14, -3769.5}, {2808.5, -960.27, -3769.5}]

  # The drill carts' closed splines, and three drills on the deck of each (where the plug's own cart has its three).
  @cart_loops [6_085, 6_105]
  @on_cart [{0.9, 0.8, 0.0}, {-1.6, 0.8, -0.4}, {-0.8, 0.8, 0.8}]

  # Crystal Deposits: where Jabbithole's sightings of the Canimids that come up beside them lie thickest.
  @deposit_spots [
    {2801.5, -3852.5},
    {2841.5, -3841.5},
    {2886.5, -3859.5},
    {2923.5, -3850.5},
    {2905.5, -3877.5},
    {2928.5, -3899.5},
    {2772.5, -3848.5},
    {2905.5, -3831.5},
    {2873.5, -3882.5},
    {2810.5, -3895.5},
    {2787.5, -3816.5},
    {2864.5, -3879.5},
    {2845.5, -3894.5},
    {2827.5, -3918.5},
    {2842.5, -3828.5}
  ]

  # A drill this near a deposit strikes the rich vein: on film 3 to 6 m do, a glint 8 to 10 m ahead does not.
  @reach 6.0
  @rich 3
  @weak 1
  # How many Canimids come up, of the drills on film: 0, 1 and 2 at 2, 2 and 4 of 8 rich veins; one at one of 13 weak ones.
  @rich_canimids [0, 0, 1, 1, 2, 2, 2, 2]
  @weak_canimids [1 | List.duplicate(0, 12)]

  defmodule Event do
    @moduledoc "Pikefall Expedition itself: tells the map's script that a run has begun, whoever started it."
    use BezgelorWorld.Script, public_event: 49

    @impl true
    def on_public_event_status(:active, _ctx), do: [{:signal, :map, :pikefall_began, nil}]
    def on_public_event_status(_status, _ctx), do: :ok
  end

  defmodule Deploy do
    @moduledoc "\"Deploy Mining Drill\" (29066): its one effect is a signal to the server."
    use BezgelorWorld.Script, spell: 29_066

    @impl true
    def on_cast(player, _spell4_id, _targets, _ctx),
      do: [{:signal, :map, :pikefall_deploy, player}]
  end

  @doc "The spell a carried drill is deployed with."
  def deploy_spell, do: @deploy
  @doc "The spell that picks a drill up, and the aura of carrying it."
  def carry_spell, do: @pick_up
  @doc "The time from the click to the camp."
  def camp_ms, do: @camp_ms
  @doc "How near a Crystal Deposit a drill finds the rich vein."
  def reach, do: @reach

  @impl true
  def on_load(_ctx), do: {[], idle()}

  defp idle, do: %{phase: :idle}

  # -- the beginning -------------------------------------------------------------------

  @impl true
  def on_quest_state_change(_player, @quest, @completed, _old, ctx) do
    if phase(ctx) in [:idle, :returning], do: [{:public_event, :start, @event}], else: :ok
  end

  def on_quest_state_change(_player, _quest, _new, _old, _ctx), do: :ok

  @impl true
  def on_signal(:pikefall_began, _data, ctx) do
    people = people(ctx)

    runs =
      for {who, _road, camp, way} <- people,
          do:
            {:patrol, who, way(way) ++ [camp],
             %{speed: @run_speed, mode: :one_shot, ground: true}}

    {[{:cancel_timers}] ++
       carts_gone() ++
       still(people) ++ runs ++ [{:timer, :camp, @camp_ms}], %{phase: :setting_out}}
  end

  def on_signal(:pikefall_deploy, player, ctx) do
    if phase(ctx) == :drills and Context.has_aura?(ctx, player, @pick_up),
      do: deploy(ctx, player),
      else: [{:remove_aura, player, @pick_up}]
  end

  def on_signal(_name, _data, _ctx), do: :ok

  # -- the steps -----------------------------------------------------------------------

  @impl true
  def on_timer(:camp, _data, _ctx) do
    {[
       cloud(),
       plug(@camp),
       {:public_event, :activate, @event, @bonus},
       {:public_event, :activate, @event, @supplies_step}
     ] ++
       Enum.map(
         @depots,
         &{:spawn, @depot, &1, %{tag: :depot, entity_type: @simple, ground: true}}
       ) ++
       Enum.map(@supply_spots, &supplies/1), %{phase: :supplies}}
  end

  def on_timer({:supplies, spot}, _data, ctx),
    do: if(phase(ctx) == :supplies, do: [supplies(spot)], else: :ok)

  def on_timer({:drill, spot}, _data, ctx),
    do: if(phase(ctx) == :drills, do: [drill(spot)], else: :ok)

  def on_timer({:deposit, spot}, _data, ctx),
    do: if(phase(ctx) == :drills, do: [deposit(spot)], else: :ok)

  def on_timer({:gone, tag}, _data, _ctx), do: [{:despawn, {:spawned, tag}}]

  def on_timer({:used, unit}, _data, _ctx), do: [{:despawn, unit}]

  # Back up the road each walks to his own place and turns to the road there. Once Pike stands, the carts go and he offers
  # the work again, wherever the Miners are by then.
  def on_timer({:home, person}, {who, road} = data, ctx) do
    with %{position: at} <- Context.creature(ctx, who),
         true <- Context.distance(at, road) > @there do
      [{:timer, {:home, person}, @home_check_ms, data}]
    else
      _ ->
        # (the way of one point ends his walk)
        rest = [
          {:patrol, who, [road], %{speed: @walk_speed, mode: :one_shot}},
          {:face, who, put_elem(@road_side, 1, elem(road, 1))}
        ]

        if person == 0, do: {carts_gone() ++ [busy(who, false) | rest], idle()}, else: rest
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok

  @impl true
  def on_public_event_objective(@event, @supplies_step, :succeeded, _count, ctx) do
    rounds =
      for {{who, _, _, _}, spline} <- Enum.zip(tl(people(ctx)), @rounds),
          do:
            {:patrol, who, way(spline),
             %{speed: @round_speed, mode: :back_and_forth, ground: true}}

    carts =
      for loop <- @cart_loops, tag = {:cart, loop}, [first | _] = way(loop) do
        [
          {:spawn, @platform, first,
           %{
             tag: tag,
             entity_type: @platform_type,
             rail: {loop, :loop},
             keep_height: true
           }}
        ] ++
          for(at <- @on_cart, do: cart_drill(tag, at))
      end

    {[
       cloud(),
       plug(@built_camp),
       {:despawn, {:spawned, :supplies}},
       {:despawn, {:spawned, :depot}},
       call(ctx, @drills_call)
     ] ++
       List.flatten(carts) ++
       Enum.map(@drill_spots, &drill/1) ++
       Enum.map(@deposit_spots, &deposit/1) ++
       Enum.map(@engineer_spots, &{:spawn, @engineer, &1, %{tag: :engineer, keep_height: true}}) ++
       rounds, %{phase: :drills}}
  end

  def on_public_event_objective(@event, @drills_step, :succeeded, _count, ctx),
    do: {[call(ctx, @beast_call), {:remove_aura, :players, @pick_up}], %{phase: :beast}}

  def on_public_event_objective(_event, _objective, _status, _count, _ctx), do: :ok

  # A crate is gone once it is emptied, and another lies there a while later; so is a drill.
  @impl true
  def on_activate(_player, %{creature_id: @supplies} = unit, _kind, ctx),
    do: used(ctx, unit, @supply_spots, :supplies, @again_ms)

  def on_activate(_player, %{creature_id: @drill} = unit, _kind, ctx),
    do: used(ctx, unit, @drill_spots, :drill, @drill_back_ms)

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  # -- the end -------------------------------------------------------------------------

  @impl true
  def on_public_event_finish(@event, :success, ctx) do
    people = people(ctx)

    back =
      for {who, road, _camp, way} <- people,
          do:
            {:patrol, who, Enum.reverse(way(way)) ++ [road],
             %{speed: @walk_speed, mode: :one_shot, ground: true}}

    # On the way back Pike has no mark over his head and is not to be spoken to: on film it is there again once he stands.
    busy = for {who, _, _, _} <- Enum.take(people, 1), do: busy(who, true)

    {[call(ctx, @thanks_call), {:cancel_timers}] ++
       busy ++ clear() ++ loftite() ++ back ++ home(people), %{phase: :returning}}
  end

  # Put there at once. First a way of one point: it ends the walk they are on, which would take them on from where they are.
  def on_public_event_finish(@event, _result, ctx) do
    people = people(ctx)

    put =
      for {who, road, _, _} <- people,
          action <- [
            {:patrol, who, [road], %{speed: @walk_speed, mode: :one_shot}},
            {:put, who, road}
          ],
          do: action

    {[{:cancel_timers}] ++ carts_gone() ++ clear() ++ put ++ home(people), idle()}
  end

  def on_public_event_finish(_event, _result, _ctx), do: :ok

  # The carts go ahead of Pike, up the road he ran down.
  defp loftite do
    [camp | _] = @in_camp
    [first | _] = up = Enum.reverse(way(5_843))

    for {{ahead, side}, i} <- Enum.with_index(@carts) do
      tag = {:loftite, i}
      [from | road] = beside_way([toward(camp, first, ahead) | up], side)

      [
        {:spawn, @cart, from, %{tag: tag, ground: true, display_info: @loaded}},
        {:set_flags, {:spawned, tag}, %{passive: true, invulnerable: true}},
        {:patrol, {:spawned, tag}, road, %{speed: @walk_speed, mode: :one_shot, ground: true}}
      ]
    end
    |> List.flatten()
  end

  defp carts_gone,
    do: for(i <- 0..(length(@carts) - 1), do: {:despawn, {:spawned, {:loftite, i}}})

  # The way, `side` metres to the right of itself.
  defp beside_way(points, side) do
    ahead = tl(points) ++ [List.last(points)]
    behind = [hd(points) | points]

    for {{x, y, z}, {{ax, _, az}, {bx, _, bz}}} <- Enum.zip(points, Enum.zip(ahead, behind)) do
      {dx, dz} = {ax - bx, az - bz}
      length = max(:math.sqrt(dx * dx + dz * dz), 0.01)
      {x - dz / length * side, y, z + dx / length * side}
    end
  end

  defp toward({ax, ay, az} = a, {bx, by, bz} = b, metres) do
    f = metres / Context.distance(a, b)
    {ax + (bx - ax) * f, ay + (by - ay) * f, az + (bz - az) * f}
  end

  defp clear do
    carts = for loop <- @cart_loops, do: {:despawn, {:spawned, {:cart, loop}}}

    [
      {:unplug, @socket},
      {:remove_aura, :players, @pick_up},
      {:despawn, {:creature_id, @deployed}}
    ] ++
      for(
        tag <- [:supplies, :depot, :cart_drill, :drill, :deposit, :engineer, :canimid],
        do: {:despawn, {:spawned, tag}}
      ) ++
      carts
  end

  # -- a drill in the ground -------------------------------------------------------------

  defp deploy(ctx, player) do
    %{position: at, rotation: rotation} = Context.player(ctx, player)
    deposit = nearest_deposit(ctx, at)

    {amount, line, canimids} =
      if deposit,
        do: {@rich, @rich_vein, @rich_canimids},
        else: {@weak, @weak_vein, @weak_canimids}

    tag = {:deployed, player, Context.now(ctx)}

    [
      {:remove_aura, player, @pick_up},
      {:spawn, @deployed, beside(at, rotation), %{tag: tag, birth: true, ground: true}},
      {:timer, {:gone, tag}, @deployed_ms},
      {:packet, player, ServerStoryPanelCustomShow.new(:default, line, duration_ms: 5_000)},
      {:public_event, :advance, @event, {@drills_step, amount, player}}
    ] ++
      spent(deposit) ++
      for _ <- List.duplicate(nil, Enum.random(canimids)) do
        {:spawn, @canimid, {:around, player, 4.0, :rand.uniform() * 6.28},
         %{tag: :canimid, birth: true, aggro: true, ground: true}}
      end
  end

  defp spent(nil), do: []
  defp spent({spot, guid}), do: [{:despawn, guid}, {:timer, {:deposit, spot}, @again_ms}]

  defp nearest_deposit(ctx, {x, _, z}) do
    for(
      guid <- Context.spawned(ctx, :deposit),
      %{position: {dx, _, dz}} <- [Context.creature(ctx, guid)],
      distance = :math.sqrt((dx - x) ** 2 + (dz - z) ** 2),
      distance <= @reach,
      do: {distance, {spot(@deposit_spots, {dx, dz}), guid}}
    )
    |> Enum.min(fn -> {nil, nil} end)
    |> elem(1)
  end

  # Two metres to the player's right.
  defp beside({x, y, z}, rotation) do
    yaw = elem(rotation, 0)
    {x + 2.0 * :math.cos(yaw), y, z - 2.0 * :math.sin(yaw)}
  end

  # -- pieces --------------------------------------------------------------------------

  defp phase(ctx), do: Map.get(Context.state(ctx) || %{}, :phase, :idle)

  # `{unit, by the road, in the camp, way}` of Pike and the Miners, as far as they stand in the zone.
  defp people(ctx) do
    guids =
      Enum.map(Context.creatures(ctx, @pike), & &1.guid) ++
        (ctx |> Context.creatures(@miner) |> Enum.map(& &1.guid) |> Enum.sort())

    Enum.zip([guids, @road, @in_camp, @ways])
  end

  defp still(people),
    do: for({who, _, _, _} <- people, do: {:set_flags, who, %{passive: true, invulnerable: true}})

  defp home(people),
    do:
      for(
        {{who, road, _, _}, person} <- Enum.with_index(people),
        do: {:timer, {:home, person}, @home_check_ms, {who, road}}
      )

  defp busy(pike, busy?), do: {:packet, :players, %ServerUnitInUse{unit_id: pike, in_use: busy?}}

  defp way(spline_id) do
    {:ok, %{nodes: nodes}} = BezgelorData.Store.get_spline(spline_id)
    nodes |> Enum.slice(1..-2//1) |> Enum.map(&{&1.position0, &1.position1, &1.position2})
  end

  defp cloud, do: {:visual_effect, {:creature_id, @worker_node}, @cloud}

  defp plug(id), do: {:plug, %{socket_id: @socket, plug_id: id, flags: @flags, area: @area, floors: @floors}}

  defp call(ctx, text),
    do: {:talking_head, Context.public_event_members(ctx, @event), {:text, text, @pike}}

  defp supplies({x, z} = _spot),
    do: {:spawn, @supplies, {x, ground(x, z), z}, %{tag: :supplies, entity_type: @collectible}}

  defp deposit({x, z}), do: {:spawn, @deposit, {x, ground(x, z), z}, %{tag: :deposit}}

  defp drill({x, nil, z}), do: {:spawn, @drill, {x, ground(x, z), z}, %{tag: :drill}}
  defp drill({_, _, _} = at), do: {:spawn, @drill, at, %{tag: :drill, keep_height: true}}

  defp cart_drill(cart, at),
    do: {:spawn, @drill, at, %{tag: :cart_drill, aboard: {:spawned, cart}, keep_height: true}}

  defp ground(x, z), do: BezgelorData.Terrain.height_at(51, x, z) || -967.0

  # The unit goes a moment after its use (which still has to pay), and another is there later. A drill off a moving cart
  # is on no list of places: the cart is left with one fewer.
  defp used(ctx, %{guid: guid, position: {x, _, z}}, spots, kind, back_ms) do
    if phase(ctx) in [:supplies, :drills] do
      again = if spot = spot(spots, {x, z}), do: [{:timer, {kind, spot}, back_ms}], else: []
      [{:timer, {:used, guid}, 500, nil} | again]
    else
      :ok
    end
  end

  defp spot(spots, {x, z}), do: Enum.find(spots, fn s -> near?(s, x, z) end)

  defp near?({sx, sz}, x, z), do: abs(sx - x) < 0.6 and abs(sz - z) < 0.6
  defp near?({sx, _, sz}, x, z), do: near?({sx, sz}, x, z)

  @doc "The yaw a unit by the road looks at the road with."
  def road_yaw(at), do: BossKit.yaw_toward(at, @road_side)
end
