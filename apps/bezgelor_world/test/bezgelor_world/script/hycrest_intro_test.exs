defmodule BezgelorWorld.Script.HycrestIntroTest do
  @moduledoc """
  The Hycrest Insurrection's intro (public event 418) as retail had it: the group starts in the hold of the drop ship
  (Creature2 17722, a Platform unit) 100 m above the abandoned barn, talks to Vice-Marshal Dawson on board, hears his
  briefing, then jumps out and lands at the barn to meet Vesna Taranoft.

  Retail: the client's Spline2 4643 (the ship's loop over the barn) and WorldLocation2 13390 (the start, in the hold);
  98 Jabbithole sightings of Dawson on that loop, 4.4 m below it; a 2015 video that starts in the hold and lands at the
  barn (https://www.youtube.com/watch?v=yzNJAjNUurc&t=0); Spell4 47734, the adventure's rocket pack. The ship is parked
  at the loop's first node, and a player who fell through it on arrival is put back in the hold (designed).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.{Instances, Store}
  alias BezgelorWorld.Scripts.HycrestInsurrection, as: Adventure
  alias BezgelorWorld.Scripts.HycrestInsurrection.Stage
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Zone.Platforms

  @world 1149
  @ship 17_722
  @dawson 18_365
  @vesna 17_778
  @caretaker 56_685
  @spline 4643
  # "Hycrest Adventure - Fire Jetpack / Rocketpack": GravityMultiplier 0.1 (5 s, designed), no fall damage
  @rocket_pack 47_734

  defp doc, do: Instances.for_world(@world)
  defp ship_spawn, do: Enum.find(doc()["spawns"], &(&1["id"] == "hyc-intro-dropship"))
  defp start, do: Instances.start(doc())

  defp intro_spawn(id) do
    Stage.routes()["stages"]["418"]["triggers"]
    |> Enum.flat_map(& &1["do"])
    |> Enum.find(&(&1["spawn"] == id))
  end

  defp horizontal({ax, _, az}, {bx, _, bz}), do: :math.sqrt((ax - bx) ** 2 + (az - bz) ** 2)
  defp vec([x, y, z]), do: {x / 1, y / 1, z / 1}

  describe "the data" do
    test "the drop ship is a parked Platform unit at the first node of its loop over the barn, and forgives the jump" do
      s = ship_spawn()

      assert s["creature_id"]["normal"] == @ship and s["entity_type"] == 11 and
               s["display_info"] == 23_787

      assert s["platform"] == %{
               "parked" => true,
               "spline" => @spline,
               "mode" => 2,
               "fall_grace_ms" => 20_000,
               "leave_spell" => @rocket_pack,
               "leave_spell_delay_ms" => 800
             }

      assert s["phase"] == 0

      {:ok, %{nodes: nodes}} = Store.get_spline(@spline)
      first = Enum.find(nodes, &(&1.ordinal == 1))

      assert horizontal(vec(s["position"]), {first.position0, first.position1, first.position2}) <
               0.5

      assert_in_delta Enum.at(s["position"], 1), first.position1, 0.5

      # 100 m above the barn
      {_, barn_y, _} = Stage.anchor(13_091)
      assert Enum.at(s["position"], 1) - barn_y > 95.0
    end

    test "the group starts in the hold (WL13390), Dawson stands on the deck, Vesna at the barn" do
      ship = vec(ship_spawn()["position"])
      # (on the ship: a player who comes after it has set off arrives in its hold wherever it then is)
      %{position: {_, start_y, _} = at, world_location_id: 13_390, on_platform: @ship} = start()
      assert horizontal(at, ship) < 15.0

      dawson = intro_spawn(@dawson)
      deck = vec(dawson["at"])
      assert dawson["keep_height"] == true
      assert horizontal(deck, ship) < 25.0
      {_, deck_y, _} = deck
      {_, ship_y, _} = ship
      assert ship_y - deck_y > 2.0 and ship_y - deck_y < 6.0
      # (the arrival is a little above the deck: the player drops onto it)
      assert start_y - deck_y > 0.5 and start_y - deck_y < 2.0
      assert horizontal(at, deck) < 15.0

      vesna = intro_spawn(@vesna)
      assert horizontal(vec(vesna["at"]), Stage.anchor(13_091)) < 3.0
    end
  end

  describe "the flight" do
    test "the ship flies its loop (Spline2 4643) round and round, the Caretaker and Dawson on its deck" do
      assert %{"parked" => true, "spline" => @spline, "mode" => 2} = ship_spawn()["platform"]

      triggers = Stage.routes()["stages"]["418"]["triggers"]
      # (10 s after the first arrival, as the retail video has it; then its door opens, 59 s after the arrival)
      assert %{"on" => "timer:takeoff", "do" => [%{"launch" => @ship}]} = Enum.find(triggers, &(&1["id"] == "takeoff"))
      # (its doors are units of their own, riding it: Creature2 18338 and 28509)
      assert %{"do" => [%{"stand_state" => 18_338}, %{"stand_state" => 28_509}]} = Enum.find(triggers, &(&1["id"] == "door"))
      assert intro_spawn(18_338)["ride"] == @ship and intro_spawn(28_509)["ride"] == @ship
      assert intro_spawn(@caretaker)["ride"] == @ship
      assert intro_spawn(@dawson)["ride"] == @ship
    end

    test "a place on the parked deck is the same place on the flying ship" do
      at = {-2522.0, -824.0, -1147.0}
      yaw = 82.0 * :math.pi() / 180
      parked = %{spline: nil, started: nil, yaw: yaw, at: at}
      deck = {-2541.33, -827.42, -1148.27}

      # (parked: the relative place turns back into the point)
      {x, y, z} = Platforms.to_world(parked, 0, Platforms.relative(parked, deck))
      {dx, dy, dz} = deck
      assert_in_delta x, dx, 0.01
      assert_in_delta y, dy, 0.01
      assert_in_delta z, dz, 0.01

      # (flying: the place keeps its distance to the ship, whichever way the ship now faces)
      {:ok, spline} = Platforms.build(%{spline_id: @spline, mode: 2, speed: -1.0, launched: true})
      facings = [{0.0, yaw}, {92.0, yaw + :math.pi()}, {184.0, yaw + 2 * :math.pi()}]
      flying = %{spline: spline, started: 0, yaw: yaw, at: at, facings: facings}
      %{position: carried, turned: turned} = Platforms.carried(flying, 92_000, deck)
      ship_now = Platforms.position(flying, 92_000)
      assert_in_delta turned, :math.pi(), 0.01

      assert_in_delta Context.distance(carried, ship_now), Context.distance(deck, at), 0.01
    end
  end

  describe "the lines" do
    test "the Caretaker welcomes the group, Dawson briefs it and Vesna greets it at the barn, with the client's lines" do
      triggers = Stage.routes()["stages"]["418"]["triggers"]
      said = for t <- triggers, v <- t["do"], v["say"], do: {t["on"], v["by"], v["say"]}

      # (as the retail video has them: the Caretaker on arrival and between his communicator lines, Dawson three lines)
      assert {"signal:arrived", @caretaker, 745_369} in said
      assert {"timer:caretaker_harm", @caretaker, 745_370} in said
      assert {"timer:caretaker_done", @dawson, 162_291} in said
      assert {"timer:dawson2", @dawson, 162_292} in said
      assert {"timer:dawson3", @dawson, 455_316} in said

      # the Caretaker's two communicator lines, then Dawson
      heads =
        for t <- triggers,
            v <- t["do"],
            v["talking_head"],
            do: {t["on"], v["by"], v["talking_head"]}

      assert heads == [
               {"timer:caretaker1", @caretaker, 534_606},
               {"timer:caretaker2", @caretaker, 534_607}
             ]

      assert Enum.find(triggers, &(&1["id"] == "dawson"))["on"] == "timer:caretaker_done"
      assert {"done:189", @vesna, 160_643} in said
    end
  end

  describe "in the zone" do
    setup do
      zone =
        start_zone(
          world_id: @world,
          instance_id: 870_000 + System.unique_integer([:positive]),
          scripts: [{:map, :all, Adventure, nil}],
          instance: %{kind: :adventure, owner: nil, difficulty: 0, defeated: []}
        )

      assert eventually(fn -> public_events(zone)[418] end, 3_000),
             "event 418 did not start: #{inspect(script_errors(zone), limit: 3)}"

      %{zone: zone}
    end

    defp zone_state({zone_id, instance_id}),
      do: :sys.get_state(Instance.via_tuple(zone_id, instance_id))

    defp status_of(zone, objective) do
      case public_events(zone)[418] do
        %{objective_states: states} ->
          Enum.find_value(states, &if(&1.id == objective, do: &1.status))

        _ ->
          nil
      end
    end

    test "the ship is a parked platform that places its riders", %{zone: zone} do
      [ship] = creatures_of(zone, @ship, vec(ship_spawn()["position"]), 5.0)
      platform = Platforms.get(zone_state(zone), ship.entity.guid)
      assert %{spline: nil, at: at} = platform
      assert Platforms.position(platform, 0) == at
      assert Platforms.position(platform, 3_600_000) == at
      assert ship.spawn_def[:keep_height] and ship.spawn_def[:plain]

      # (a player on it sends positions relative to it: the zone turns them into its own)
      assert {:ok, ^at} = Instance.platform_to_world(zone, ship.entity.guid, {0.0, 0.0, 0.0})
    end

    test "talking to Dawson on the ship starts the briefing", %{zone: zone} do
      %{position: at} = start()
      player = enter(zone, connection(), position: at, character: %{level: 15})
      # (the Caretaker's welcome is over: Dawson appears)
      assert eventually(fn -> creatures_of(zone, @caretaker, at, 20.0) != [] end, 3_000)
      trigger(zone, "HycrestInsurrection", :on_timer, [{:stage, 418, "caretaker_done"}, nil])

      assert eventually(fn -> creatures_of(zone, @dawson, at, 20.0) != [] end, 3_000),
             "Dawson is not on the ship"

      [dawson] = creatures_of(zone, @dawson, at, 20.0)
      assert status_of(zone, 2113) == :active

      Instance.entity_interact(zone, player, dawson.entity.guid)

      assert eventually(fn -> status_of(zone, 2113) == :succeeded end, 3_000),
             "talking to Dawson did not count"

      assert eventually(fn -> status_of(zone, 2155) == :active end, 3_000)
    end

    test "the Caretaker's welcome turns the players green (57750), then lets go", %{zone: zone} do
      %{position: at} = start()
      player = enter(zone, connection(), position: at, character: %{level: 15})
      on? = fn -> 57_750 in Enum.map(Instance.spell_state(zone, player)[:auras] || [], & &1.spell4_id) end

      assert eventually(on?, 3_000), "no Transimulator Synchronization (57750) on the player"
      trigger(zone, "HycrestInsurrection", :on_timer, [{:stage, 418, "caretaker_done"}, nil])
      assert eventually(fn -> not on?.() end, 3_000), "57750 stayed after the welcome"
    end

    test "a player added during the welcome (back from a fall, or late) turns green too; after it, not", %{zone: zone} do
      %{position: at} = start()
      first = enter(zone, connection(), position: at, character: %{level: 15})
      on? = fn guid -> 57_750 in Enum.map(Instance.spell_state(zone, guid)[:auras] || [], & &1.spell4_id) end
      assert eventually(fn -> on?.(first) end, 3_000)

      second = enter(zone, connection(), position: at, character: %{level: 15})
      assert eventually(fn -> on?.(second) end, 3_000), "the player added during the welcome is not green"

      trigger(zone, "HycrestInsurrection", :on_timer, [{:stage, 418, "caretaker_done"}, nil])
      assert eventually(fn -> not on?.(first) and not on?.(second) end, 3_000)

      third = enter(zone, connection(), position: at, character: %{level: 15})
      Process.sleep(300)
      refute on?.(third), "the player added after the welcome is green"
    end

    test "stepping off the ship, no fall counts for 20 s: the jump down to the barn", %{
      zone: zone
    } do
      %{position: at} = start()
      player = enter(zone, connection(), position: at, character: %{level: 15})
      [ship] = creatures_of(zone, @ship, vec(ship_spawn()["position"]), 5.0)

      Instance.player_platform(zone, player, ship.entity.guid)
      Instance.player_platform(zone, player, 0)
      info = eventually(fn -> zone_state(zone).player_info[player] end, 1_000)

      assert eventually(
               fn -> zone_state(zone).player_info[player][:fall_platform] == false end,
               1_000
             )

      left =
        zone_state(zone).player_info[player][:fall_exempt_until] -
          System.monotonic_time(:millisecond)

      assert left > 18_000 and left <= 20_000,
             "#{left} ms (#{inspect(Map.take(info, [:fall_platform, :fall_platform_unit]))})"
    end

    test "stepping off the ship fires the rocket pack a second later", %{zone: zone} do
      %{position: at} = start()
      player = enter(zone, connection(), position: at, character: %{level: 15})
      [ship] = creatures_of(zone, @ship, vec(ship_spawn()["position"]), 5.0)

      Instance.player_platform(zone, player, ship.entity.guid)
      Instance.player_platform(zone, player, 0)
      # (0.8 s into the fall)
      assert await_spell_start(@rocket_pack, 3_000)
    end

    test "the ship sets off and carries the Caretaker on its deck", %{zone: zone} do
      [ship] = creatures_of(zone, @ship, vec(ship_spawn()["position"]), 5.0)
      %{position: at} = start()
      enter(zone, connection(), position: at, character: %{level: 15})
      assert eventually(fn -> creatures_of(zone, @caretaker, at, 30.0) != [] end, 3_000)
      # (the takeoff, 10 s after the arrival)
      trigger(zone, "HycrestInsurrection", :on_timer, [{:stage, 418, "takeoff"}, nil])

      assert eventually(fn -> match?(%{spline: %BezgelorCore.Spline{}}, Platforms.get(zone_state(zone), ship.entity.guid)) end, 3_000),
             "the ship did not set off"

      [caretaker] = creatures_of(zone, @caretaker, at, 30.0)
      assert %{platform: platform_guid, relative: relative} = caretaker.spawn_def.riding
      assert platform_guid == ship.entity.guid

      # (a moment later the ship has moved, and the Caretaker with it)
      Process.sleep(1_500)
      state = zone_state(zone)
      platform = Platforms.get(state, ship.entity.guid)
      ship_at = state.zone_creatures.creatures[ship.entity.guid].entity.position
      assert Context.distance(ship_at, vec(ship_spawn()["position"])) > 1.0
      carried = state.zone_creatures.creatures[caretaker.entity.guid].entity.position
      assert Context.distance(carried, Platforms.to_world(platform, System.monotonic_time(:millisecond), relative)) < 1.0
    end

    # Teleport to House (38408) is a cast of 10 s that a step breaks. The client sends its player's place aboard, which
    # the server turns into the zone's: the ship's way is in it (issue 4873).
    @teleport_to_house 38_408

    defp cast_aboard(zone, player) do
      request = %{spell4_id: @teleport_to_house, tier: 1, target_id: 0, client_cast_id: 1}
      Instance.cast_spell(zone, player, request)
      assert eventually(fn -> casting?(zone, player) end, 2_000), "the cast did not start"
    end

    defp casting?(zone, player) do
      pending = zone_state(zone).player_info[player].caster.pending
      Enum.any?(pending, fn {_id, cast} -> cast.spell4.id == @teleport_to_house end)
    end

    # The player's movement packets for `ticks` x 100 ms; `place` gives the place aboard at each.
    defp stand_aboard(zone, player, ship, ticks, place) do
      for tick <- 1..ticks do
        platform = Platforms.get(zone_state(zone), ship)
        at = Platforms.to_world(platform, System.monotonic_time(:millisecond), place.(tick))
        Instance.player_moved(zone, player, at, nil)
        Process.sleep(100)
      end
    end

    defp take_off(zone) do
      [ship] = creatures_of(zone, @ship, vec(ship_spawn()["position"]), 5.0)
      %{position: at} = start()
      player = enter(zone, connection(), position: at, character: %{level: 15})
      # (the server holds an arriving player in the hold from 0.3 s on, for 2 s: nobody casts in that time)
      Process.sleep(2_600)
      Instance.player_platform(zone, player, ship.entity.guid)
      aboard = Platforms.relative(Platforms.get(zone_state(zone), ship.entity.guid), at)
      trigger(zone, "HycrestInsurrection", :on_timer, [{:stage, 418, "takeoff"}, nil])
      flying? = fn -> Platforms.moving?(zone_state(zone), ship.entity.guid) end
      assert eventually(flying?, 3_000), "the ship did not set off"
      {player, ship.entity.guid, aboard}
    end

    test "a player who stands on the flying ship can cast: the flight is no movement of theirs", %{zone: zone} do
      {player, ship, aboard} = take_off(zone)
      # (no step since the ship set off: the first one comes in the middle of the cast)
      cast_aboard(zone, player)
      Process.sleep(2_500)
      stand_aboard(zone, player, ship, 30, fn _tick -> aboard end)
      assert casting?(zone, player), "the flight broke the cast"
    end

    test "a player who walks about on the flying ship breaks their cast", %{zone: zone} do
      {player, ship, {x, y, z} = aboard} = take_off(zone)
      stand_aboard(zone, player, ship, 2, fn _tick -> aboard end)
      cast_aboard(zone, player)
      stand_aboard(zone, player, ship, 30, fn tick -> {x + tick * 0.1, y, z} end)
      assert eventually(fn -> not casting?(zone, player) end, 1_000), "a walk of 3 m did not break the cast"
    end

    test "a player who fell through the ship on arrival is put back in the hold", %{zone: zone} do
      %{position: {x, y, z} = at} = start()
      player = enter(zone, connection(), position: at, character: %{level: 15})

      # (the client had not loaded the ship: after the 2 s the server holds it in the hold, the player drops 40 m)
      Process.sleep(2_500)
      Instance.player_moved(zone, player, {x, y - 40.0, z}, {0.0, 0.0, 0.0})

      assert_receive {:teleport_to, %{world_id: @world, position: {_, back_y, _}}}, 6_000
      assert_in_delta back_y, y, 1.0
    end

    defp holds(zone, player), do: for({_, {:push, ^player, {:on_platform, _, _, _}, _}} <- actions(zone), do: player)
    defp put_backs(zone, player), do: for({_, {:teleport, ^player, _}} <- actions(zone), do: player)

    # The intro runs, the ship has set off, and the player leaves and comes back with the same unit id, at the place in
    # the world where it was.
    defp come_back(zone, at, before \\ fn -> :ok end) do
      player = enter(zone, connection(), position: at, character: %{level: 15})
      assert eventually(fn -> length(holds(zone, player)) == 1 end, 3_000), "the first arrival was not held in the hold"
      trigger(zone, "HycrestInsurrection", :on_timer, [{:stage, 418, "takeoff"}, nil])
      before.()
      Process.sleep(1_500)
      Instance.remove_entity(zone, player)
      ^player = enter(zone, connection(), position: at, character: %{level: 15})
      assert public_events(zone)[418].status == :active
      player
    end

    test "a player who comes back during the intro is held in the hold of the ship again, wherever it has flown", %{zone: zone} do
      %{position: at} = start()
      player = come_back(zone, at)

      assert eventually(fn -> length(holds(zone, player)) == 2 end, 3_000),
             "the player who came back was left in the air: the ship has flown on"

      {:ok, hold, _turned} = Instance.carried_point(zone, @ship, at)
      now_at = Instance.player_position(zone, player)
      assert now_at != at
      # (put where the hold will be 2 s later)
      assert Context.distance(now_at, hold) < 12.0, "#{inspect(now_at)}, the hold is at #{inspect(hold)}"

      # (and looked after as at the first arrival)
      {x, y, z} = now_at
      Process.sleep(2_300)
      Instance.player_moved(zone, player, {x, y - 40.0, z}, {0.0, 0.0, 0.0})
      assert eventually(fn -> put_backs(zone, player) != [] end, 5_000), "the player fell and was not put back"
    end

    test "a player who comes back once the ship's door is open may jump: after 6 s it is not put back", %{zone: zone} do
      %{position: {x, y, z} = at} = start()
      player = come_back(zone, at, fn -> trigger(zone, "HycrestInsurrection", :on_timer, [{:stage, 418, "door"}, nil]) end)

      Process.sleep(6_800)
      Instance.player_moved(zone, player, {x, y - 40.0, z}, {0.0, 0.0, 0.0})
      Process.sleep(3_000)
      assert put_backs(zone, player) == []
    end

    test "a player whose client never loads the ship is put back five times, then lands", %{zone: zone} do
      %{position: {x, y, z} = at} = start()
      player = enter(zone, connection(), position: at, character: %{level: 15})
      assert eventually(fn -> length(holds(zone, player)) == 1 end, 3_000)
      Process.sleep(2_300)
      Instance.player_moved(zone, player, {x, y - 40.0, z}, {0.0, 0.0, 0.0})
      assert eventually(fn -> match?({_, low, _} when low < y - 30.0, Instance.player_position(zone, player)) end, 2_000)
      for _ <- 1..8, do: trigger(zone, "HycrestInsurrection", :on_timer, [{:aboard, player, 1}, nil])
      assert eventually(fn -> length(put_backs(zone, player)) >= 5 end, 3_000)
      Process.sleep(2_500)
      assert length(put_backs(zone, player)) == 5
    end

    test "a player who stays in the hold is left there", %{zone: zone} do
      %{position: at} = start()
      enter(zone, connection(), position: at, character: %{level: 15})
      refute_receive {:teleport_to, _}, 4_500
    end
  end
end
