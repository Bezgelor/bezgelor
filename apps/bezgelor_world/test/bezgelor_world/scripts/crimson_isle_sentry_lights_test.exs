defmodule BezgelorWorld.Scripts.CrimsonIsleSentryLightsTest do
  @moduledoc """
  The sentry lights of Crimson Isle (Creature2 25118, 25777) glided over the players and nothing happened (#3902). A
  recording of the live game (youtube 9Z5Q6JaJTq4, 0:51 to 1:02, 2016) shows one catch a player: it stops and turns red,
  a panel warns, and some 7.5 s later a mortar shell hurts whoever is in it and knocks them down, and the light is gone.
  """
  use BezgelorWorld.ScriptCase, async: false

  import Bitwise

  alias BezgelorData.Store
  alias BezgelorWorld.CreatureViewers
  alias BezgelorWorld.Script.Registry, as: Scripts
  alias BezgelorWorld.Zone.Creatures

  @moduletag timeout: 180_000

  @world 870
  # Creature2 of the lights => the mortar of the same number, the warning.
  @lights %{25_118 => {25_683, 221_695}, 25_777 => {25_685, 221_696}}
  @shot 31_318
  @blast 63_495
  @incoming 3484
  @dominion 166
  @exile 167
  @white 0
  @red 3
  # Between the two groups of lights.
  @middle {-7800.0, -960.0, -220.0}
  # ServerStoryPanelCustomShow: the Default panel, 5 s.
  @default_panel 1

  setup do
    scripts =
      for {light, {gun, _}} <- @lights,
          unit <- [light, gun],
          {module, args} <- Scripts.lookup(:creature, unit),
          do: {:creature, [unit], module, args}

    zone =
      start_zone(
        world_id: @world,
        instance_id: 902_000 + System.unique_integer([:positive]),
        load_timeout: 120_000,
        scripts: scripts
      )

    {:ok, zone: zone}
  end

  describe "a Dominion player in the light" do
    test "is shelled where the light stopped, knocked down, and gets Incoming!", %{zone: zone} do
      light = light(zone, 25_777)
      conn = viewer(zone, light)
      player = player(zone, conn, position(zone, light))
      whole = health(zone, player)

      # It turns red, and the warning of its group comes up.
      assert stand_state_sent?(light, @red, 2_000), "the light did not turn red"
      spotted = now()
      assert await_panel(221_696), "no warning"
      stopped = position(zone, light)

      # The mortar's shot starts at once, and nobody is hurt for its 6 s and the flight.
      Process.sleep(5_500)
      assert health(zone, player) == whole, "hurt before the shell can be there"
      assert position(zone, light) == stopped, "the light went on"

      assert eventually(fn -> health(zone, player) < whole end, 4_000), "the shell hurt nobody"
      took = now() - spotted
      flight = distance(stopped, position(zone, mortar(zone, 25_685))) / 100 * 1000
      assert_in_delta took, 6_000 + flight, 800

      assert Enum.any?(collect_packets_for(300), &match?({:server_entity_cc_state_set, _}, &1)),
             "not knocked down"

      # The light goes half a second after the shell.
      assert eventually(fn -> gone?(zone, light) end, 1_500), "the light stayed"

      # The player has survived it once they get up.
      refute_received {:progress, {:scripted_grant, @incoming}}
      assert_receive {:progress, {:scripted_grant, @incoming}}, 3_000
      assert script_errors(zone) == []
    end

    test "is spared once out of the circle", %{zone: zone} do
      light = light(zone, 25_118)
      {x, y, z} = at = position(zone, light)
      player = player(zone, viewer(zone, light), at)
      assert stand_state_sent?(light, @red, 2_000), "the light did not turn red"
      whole = health(zone, player)

      Instance.player_moved(zone, player, {x + 12.0, y, z}, {0.0, 0.0, 0.0})
      fall(zone, light)

      assert eventually(fn -> cast?(zone, @blast) end, 2_000), "no shell came down"
      Process.sleep(300)
      assert health(zone, player) == whole
      assert eventually(fn -> gone?(zone, light) end, 2_000), "the light stayed"
      refute_receive {:progress, {:scripted_grant, @incoming}}, 2_500
    end

    test "who dies of the shell has not survived it", %{zone: zone} do
      light = light(zone, 25_118)
      player = player(zone, viewer(zone, light), position(zone, light))
      assert stand_state_sent?(light, @red, 2_000), "the light did not turn red"
      whole = health(zone, player)

      fall(zone, light)
      assert eventually(fn -> health(zone, player) < whole end, 2_000), "the shell hurt nobody"
      assert {:ok, :killed} = Instance.death_admin(zone, player, :kill)
      refute_receive {:progress, {:scripted_grant, @incoming}}, 3_000
    end

    test "one 7 m away is not seen", %{zone: zone} do
      light = light(zone, 25_118)
      still(zone, light)
      {x, y, z} = position(zone, light)
      player(zone, viewer(zone, light), {x + 7.0, y, z})

      refute stand_state_sent?(light, @red, 1_000)
      refute cast?(zone, @shot)
    end
  end

  test "an Exile is no matter to them", %{zone: zone} do
    light = light(zone, 25_118)
    player(zone, viewer(zone, light), position(zone, light), @exile)

    refute stand_state_sent?(light, @red, 1_000)
    refute cast?(zone, @shot)
  end

  test "an Exile beside the one who is caught is spared", %{zone: zone} do
    light = light(zone, 25_118)
    caught = player(zone, viewer(zone, light), position(zone, light))
    beside = player(zone, connection(), position(zone, light), @exile)
    assert stand_state_sent?(light, @red, 2_000), "the light did not turn red"
    {whole, exile} = {health(zone, caught), health(zone, beside)}

    fall(zone, light)
    assert eventually(fn -> health(zone, caught) < whole end, 2_000), "the shell hurt nobody"
    Process.sleep(300)
    assert health(zone, beside) == exile, "the shell hurt an Exile"

    # One "Incoming!", for the one it was meant for.
    assert_receive {:progress, {:scripted_grant, @incoming}}, 3_000
    refute_receive {:progress, {:scripted_grant, @incoming}}, 500
  end

  test "the light comes back white, and goes its way", %{zone: zone} do
    light = light(zone, 25_118)
    conn = viewer(zone, light)
    player = player(zone, conn, position(zone, light))
    assert stand_state_sent?(light, @red, 2_000), "the light did not turn red"
    assert shown_as(zone, light) == @red, "who comes later is shown a white light"

    # Calling the timer by hand leaves the real shell in flight and the patrol paused across
    # the forced respawn. Let the mortar finish this shot before bringing the light back.
    timers = fn -> Enum.find(script_list(zone), &(&1.owner == light)).timers end
    assert :shell in timers.()
    assert eventually(fn -> cast?(zone, @blast) end, 12_000), "no shell came down"
    assert eventually(fn -> gone?(zone, light) end, 3_000), "the light stayed"
    refute :shell in timers.()
    refute :gone in timers.()

    # Whoever stands where it was is not spotted by a light that is not there.
    before = Enum.count(actions(zone), &match?({_, {:cast, _, @shot, _, _}}, &1))
    Process.sleep(600)
    assert Enum.count(actions(zone), &match?({_, {:cast, _, @shot, _, _}}, &1)) == before

    Instance.player_moved(zone, player, @middle, {0.0, 0.0, 0.0})
    send(pid(zone), {:respawn_creature, light})
    assert eventually(fn -> not gone?(zone, light) end, 2_000)
    assert shown_as(zone, light) == @white, "the light came back red"
    from = position(zone, light)

    assert eventually(fn -> distance(position(zone, light), from) > 1.0 end, 5_000),
           "it stands still"

    # And it sees the next one.
    CreatureViewers.add(light, conn)
    Instance.player_moved(zone, player, position(zone, light), {0.0, 0.0, 0.0})
    assert stand_state_sent?(light, @red, 2_000), "the light is blind after its return"
  end

  test "one mortar serves two lights at once", %{zone: zone} do
    [one, two | _] = lights(zone, 25_118)
    first = player(zone, viewer(zone, one), position(zone, one))
    second = player(zone, viewer(zone, two), position(zone, two))

    for {player, light, whole} <- [
          {first, one, health(zone, first)},
          {second, two, health(zone, second)}
        ] do
      assert eventually(fn -> health(zone, player) < whole end, 12_000),
             "no shell for one of the two"

      assert eventually(fn -> gone?(zone, light) end, 3_000)
    end

    assert script_errors(zone) == []
  end

  describe "without its mortar" do
    test "a light sees nobody", %{zone: zone} do
      kill(zone, mortar(zone, 25_683))
      light = light(zone, 25_118)
      player(zone, viewer(zone, light), position(zone, light))
      refute stand_state_sent?(light, @red, 1_000)
    end

    test "that fell while the shell was due, the light turns white again", %{zone: zone} do
      light = light(zone, 25_118)
      player(zone, viewer(zone, light), position(zone, light))
      assert stand_state_sent?(light, @red, 2_000), "the light did not turn red"

      kill(zone, mortar(zone, 25_683))
      fall(zone, light)

      assert stand_state_sent?(light, @white, 2_000), "the light stayed red"
      refute gone?(zone, light)
      refute cast?(zone, @blast)
    end
  end

  test "who is at a light has the client's unit of the mortar, wherever the light is", %{
    zone: zone
  } do
    for {creature, {gun, _}} <- @lights do
      mortar = Instance.get_creature(zone, mortar(zone, gun))

      for light <- lights(zone, creature),
          {:ok, %{nodes: nodes}} =
            Store.get_spline(Instance.get_creature(zone, light).spawn_def.patrol_path_id),
          node <- nodes do
        at = {node.position0, node.position1, node.position2}

        assert mortar.spawn_def[:far_view] &&
                 Creatures.seen_from_afar?(mortar, mortar.entity.position, at),
               "#{gun} is not shown from #{inspect(at)}, #{round(distance(at, mortar.entity.position))} m away"
      end
    end
  end

  test "the units, the spells and the warnings are those of the client data" do
    for {light, {gun, text}} <- @lights do
      assert {:ok, %{description: "Crimson Isle - Spot Light Flavor - " <> n}} =
               Store.get_creature_full(light)

      assert {:ok, %{description: "Exile Mortar - Crimson Isle - Flavor - " <> ^n}} =
               Store.get_creature_full(gun)

      assert {:ok, "You've been spotted by a sentry light!" <> _} = BezgelorData.get_text(text)
    end

    assert Enum.any?(
             Store.get_spell4_effects(@shot),
             &match?(%{effectType: 26, dataBits00: @blast}, &1)
           )

    # Its target, the light, is taken away 500 ms after.
    assert Enum.any?(
             Store.get_spell4_effects(@shot),
             &match?(%{effectType: 97, delayTime: 500}, &1)
           )

    # The knockdown (CC state 8) and the achievement.
    assert Enum.any?(
             Store.get_spell4_effects(@blast),
             &match?(%{effectType: 4, dataBits00: 8, durationTime: 2_500}, &1)
           )

    assert Enum.any?(
             Store.get_spell4_effects(@blast),
             &match?(%{effectType: 92, dataBits00: @incoming, delayTime: 2_500}, &1)
           )

    # The circle of the light, 6 m.
    assert [%{param00: 6.0} | _] = Store.get_spell4_telegraphs(@blast)
  end

  # -- helpers -----------------------------------------------------------------------

  defp now, do: System.monotonic_time(:millisecond)
  defp distance(a, b), do: BezgelorCore.AI.distance(a, b)
  defp pid({world, instance}), do: GenServer.whereis(Instance.via_tuple(world, instance))

  defp lights(zone, creature),
    do:
      zone |> creatures_of(creature, @middle, 600.0) |> Enum.map(& &1.entity.guid) |> Enum.sort()

  defp light(zone, creature), do: zone |> lights(creature) |> hd()

  defp mortar(zone, creature) do
    assert [%{entity: %{guid: guid}}] = creatures_of(zone, creature, @middle, 600.0)
    guid
  end

  defp position(zone, guid), do: Instance.get_creature(zone, guid).entity.position
  defp gone?(zone, guid), do: Map.get(Instance.get_creature(zone, guid), :despawned, false)

  # The StandState (stat 12) the unit is created in for a client that comes to see it now.
  defp shown_as(zone, guid) do
    creature = Instance.get_creature(zone, guid)
    stats = BezgelorProtocol.Packets.World.ServerEntityCreate.from_creature(creature).stats
    Enum.find_value(stats, 0, fn {id, _type, value} -> id == 12 && value end)
  end

  # A connection whose client has the light (a real one records it when it is sent the unit).
  defp viewer(_zone, light) do
    conn = connection()
    CreatureViewers.add(light, conn)
    on_exit(fn -> CreatureViewers.remove(light, conn) end)
    conn
  end

  defp player(zone, conn, at, faction \\ @dominion) do
    id = 9_702_000 + System.unique_integer([:positive])
    {:ok, _} = Registry.register(BezgelorWorld.Progress.Registry, id, nil)

    enter(zone, conn,
      id: id,
      position: at,
      health: 10_000,
      luck: false,
      character: [level: 3, faction_id: faction, world_zone_id: 1236]
    )
  end

  defp health(zone, guid) do
    {:ok, %{health: health}} = Instance.get_entity(zone, guid)
    health
  end

  defp kill(zone, guid) do
    damage(zone, guid, player_guid(), 1_000_000)
    assert eventually(fn -> Instance.get_creature(zone, guid).ai.state == :dead end, 2_000)
  end

  # The light stands where it is.
  defp still(zone, light) do
    :sys.replace_state(pid(zone), fn state ->
      update_in(state.zone_creatures, fn creatures ->
        Creatures.update(
          creatures,
          light,
          &BezgelorWorld.Zone.CreatureCombat.script_pause_patrol(&1, now(), 60_000)
        )
      end)
    end)
  end

  # The shell comes down now.
  defp fall(zone, light) do
    %{id: id} =
      Enum.find(script_list(zone), &(&1.owner == light)) || flunk("no script on the light")

    Instance.scripts(zone, {:trigger, id, :on_timer, [:shell, nil]})
  end

  defp cast?(zone, spell),
    do: Enum.any?(actions(zone), &(elem(&1, 1) |> Tuple.to_list() |> cast_of?(spell)))

  defp cast_of?([:cast, _who, spell | _], spell), do: true
  defp cast_of?(_action, _spell), do: false

  # ServerEntityStandState: unit 32 bits, then the state in 4 bits.
  defp stand_state_sent?(guid, value, ms) do
    receive do
      {:sent, :server_entity_stand_state, <<^guid::little-32, b, _::binary>>, verdict}
      when (b &&& 0xF) == value ->
        verdict == :ok
    after
      ms -> false
    end
  end

  defp await_panel(text) do
    receive do
      {:sent, :server_story_panel_custom_show,
       <<^text::little-32, 0::little-32, 0, 0::little-32, @default_panel::little-32,
         5_000::little-32, 0::little-32>>, :ok} ->
        true
    after
      1_000 -> false
    end
  end
end
