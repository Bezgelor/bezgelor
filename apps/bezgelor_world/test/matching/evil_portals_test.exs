defmodule BezgelorWorld.Matching.EvilPortalsTest do
  @moduledoc """
  Evil from the Ether's portal steps through the real steps (#2560): the Tethered Organisms stand round the
  hall's portal, each is tied to it, and the portal is destroyed (the kill objective 4921 waits for) when the
  last of them is gone, killed or taken out of the zone any other way. The bridge's portals the same, one at a
  time (objective 4923 counts three). A member who joins during the step is credited like the others.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Scripts.EvilFromTheEther

  @organism 71_133
  @portal 71_132
  @large 71_221

  defp wl(id) do
    {:ok, w} = BezgelorData.get_world_location(id)
    {w.position0 / 1, w.position1 / 1, w.position2 / 1}
  end

  defmodule Despawner do
    @moduledoc false
    use BezgelorWorld.Script, map: 3404
    @impl true
    def on_signal(:go, _data, _ctx), do: [{:despawn, {:creature_id, 71_133}}]
    def on_signal(:home, _data, _ctx), do: [{:evade, {:creature_id, 71_133}}]
    def on_signal(_name, _data, _ctx), do: :ok
  end

  defp efte_zone(opts \\ []),
    do:
      start_zone(
        [
          scripts: [
            {:map, :all, EvilFromTheEther, nil},
            {:map, :all, Despawner, nil},
            {:public_event, [781], EvilFromTheEther.Event, nil}
          ]
        ] ++ opts
      )

  defp objective(zone, objective) do
    case public_events(zone)[781] do
      nil -> nil
      e -> Enum.find(e.objective_states, &(&1.id == objective))
    end
  end

  defp status(zone, objective, wanted),
    do:
      eventually(fn -> match?(%{status: ^wanted}, objective(zone, objective)) end, 30_000) ||
        flunk("objective #{objective} is #{inspect(objective(zone, objective))}, not #{wanted}")

  defp advance(zone, objective, n \\ 1),
    do: assert(:ok = activity(zone, {:advance, 781, objective, n}))

  # A step is advanced when it is open, unless it is done already (its creature was among those put down).
  defp do_step(zone, objective, n) do
    assert eventually(
             fn ->
               match?(%{status: s} when s in [:active, :succeeded], objective(zone, objective))
             end,
             30_000
           ),
           "objective #{objective} is #{inspect(objective(zone, objective))}"

    if objective(zone, objective).status == :active, do: advance(zone, objective, n)
    status(zone, objective, :succeeded)
  end

  defp move(zone, player, position),
    do: Instance.player_moved(zone, player, position, {0.0, 0.0, 0.0})

  # Everything the fake connection passed on, the event's own moves of the group too.
  defp flush,
    do:
      receive(
        do: (
          {tag, _, _, _} when tag == :sent -> flush()
          {:teleport_to, _} -> flush()
        ),
        after: (30 -> :ok)
      )

  defp alive(zone, id), do: BezgelorWorld.GroupRun.alive(zone, id)

  defp signal(zone, name) do
    %{id: id} = Enum.find(script_list(zone), &(&1.module == Despawner))
    Instance.scripts(zone, {:trigger, id, :on_signal, [name, nil]})
  end

  defp count(zone, id), do: length(alive(zone, id))

  defp kill(zone, creature, who \\ nil),
    do: damage(zone, creature.entity.guid, who || player_guid(), 100_000_000)

  # From the first talk to the teleport controls (4978), which are not used yet.
  defp to_controls(zone, player, step) do
    advance(zone, 4895)
    move(zone, player, wl(50_278))
    for {o, n} <- [{4937, 1}, {4956, 3}, {4957, 1}, {4938, 1}, {4939, 1}], do: step.(o, n)
    move(zone, player, wl(50_631))
    status(zone, 4940, :succeeded)
    step.(4941, 2)
    move(zone, player, wl(50_622))
    status(zone, 4974, :succeeded)
    step.(4975, 1)
    status(zone, 4978, :active)
  end

  # Up to the hall's portal step (phase 17): the earlier steps are advanced (they are tested in
  # expedition_zone_test.exs); the teleports are not followed (the fake connection moves nobody).
  defp to_hall(zone, player) do
    pacify = fn ->
      for id <- [
            71_025,
            71_037,
            71_040,
            71_042,
            71_066,
            71_068,
            71_074,
            71_287,
            71_466,
            71_467,
            71_468,
            71_469,
            71_621,
            71_628,
            71_630
          ],
          c <- alive(zone, id),
          do: damage(zone, c.entity.guid, player_guid(), 100_000_000)
    end

    step = fn objective, n ->
      pacify.()
      do_step(zone, objective, n)
    end

    to_controls(zone, player, step)
    step.(4978, 1)
    # (where the player of issue 2594 stood: in the teleporter's room, 10.7 m from the marker)
    status(zone, 4976, :active)
    move(zone, player, {13.1, -840.2, 169.7})
    status(zone, 4976, :succeeded)
    step.(4977, 2)
    move(zone, player, wl(50_632))
    status(zone, 4979, :succeeded)
    pacify.()
    move(zone, player, wl(50_348))
    status(zone, 4920, :succeeded)
  end

  setup ctx, do: if(ctx[:pure], do: :ok, else: start(ctx))

  defp start(ctx) do
    zone = efte_zone()
    conn = connection()
    player = enter(zone, conn, position: wl(50_210), id: 7_701, health: 100_000_000)
    # (the ship's creatures fight back: a player who dies on the way would leave its body behind)
    BezgelorWorld.GodMode.set(player, true)
    on_exit(fn -> BezgelorWorld.GodMode.set(player, false) end)
    flush()
    assert eventually(fn -> public_events(zone)[781] end, 3_000)

    if ctx[:controls] do
      to_controls(zone, player, &do_step(zone, &1, &2))
    else
      to_hall(zone, player)
      assert eventually(fn -> count(zone, @portal) == 1 end, 10_000)
    end

    {:ok, zone: zone, player: player}
  end

  test "the hall's portal stands with three organisms, none of them kills it, the last one does",
       %{zone: zone} do
    assert eventually(fn -> count(zone, @organism) == 3 end, 10_000),
           "three Tethered Organisms round the portal"

    [one, two, three] = alive(zone, @organism)
    assert %{status: :active} = objective(zone, 4921)

    kill(zone, one)
    kill(zone, two)
    assert eventually(fn -> count(zone, @organism) == 1 end, 5_000)
    assert count(zone, @portal) == 1, "one organism left: the portal stands"
    assert %{status: :active} = objective(zone, 4921)

    kill(zone, three)
    status(zone, 4921, :succeeded)
    assert count(zone, @portal) == 0
    assert script_errors(zone) == []
  end

  test "organisms taken out of the zone any other way do not leave the portal standing for good",
       %{zone: zone} do
    assert eventually(fn -> count(zone, @organism) == 3 end, 10_000)
    signal(zone, :go)
    assert eventually(fn -> count(zone, @organism) == 0 end, 5_000), "the organisms are gone"

    assert eventually(fn -> count(zone, @portal) == 0 end, 5_000),
           "the portal went with its last organism"

    assert script_errors(zone) == []
  end

  test "organisms that lose their target and go home stand there still, and can be killed", %{
    zone: zone
  } do
    assert eventually(fn -> count(zone, @organism) == 3 end, 10_000)
    for c <- alive(zone, @organism), do: damage(zone, c.entity.guid, player_guid(7_701), 1)
    signal(zone, :home)
    Process.sleep(1_500)
    assert count(zone, @organism) == 3
    assert count(zone, @portal) == 1
    assert %{status: :active} = objective(zone, 4921)

    assert eventually(
             fn ->
               for(c <- alive(zone, @organism), do: kill(zone, c, player_guid(7_701))) &&
                 count(zone, @organism) == 0
             end,
             15_000
           )

    status(zone, 4921, :succeeded)
  end

  test "the bridge: each portal goes with its own four organisms, and the step counts the portals",
       %{zone: zone, player: player} do
    for c <- alive(zone, @organism), do: kill(zone, c)
    status(zone, 4922, :active)
    move(zone, player, wl(50_349))
    status(zone, 4923, :active)
    assert eventually(fn -> count(zone, @large) == 3 and count(zone, @organism) == 12 end, 10_000)

    for left <- [2, 1, 0] do
      [portal | _] = alive(zone, @large)

      alive(zone, @organism)
      |> Enum.sort_by(
        &BezgelorWorld.Script.Context.distance(&1.entity.position, portal.entity.position)
      )
      |> Enum.take(4)
      |> Enum.each(&kill(zone, &1))

      assert eventually(fn -> count(zone, @large) == left end, 5_000), "#{left} portals left"
      refute portal.entity.guid in Enum.map(alive(zone, @large), & &1.entity.guid)
      if left > 0, do: assert(%{status: :active} = objective(zone, 4923))
    end

    status(zone, 4923, :succeeded)
    assert script_errors(zone) == []
  end

  @tag :pure
  test "Prime brings the veteran organisms, and they count the same" do
    {actions, _state} =
      EvilFromTheEther.Event.on_public_event_phase(17, %BezgelorWorld.Script.Context{
        z: %{zone_data: %{instance: %{difficulty: 1}}}
      })

    assert Enum.count(actions, &match?({:spawn, 71_135, _, _}, &1)) == 3
    refute Enum.any?(actions, &match?({:spawn, 71_133, _, _}, &1))
  end

  @tag :pure
  test "a portal cannot be targeted" do
    assert [{:set_flags, 5, %{untargetable: true}}] ==
             EvilFromTheEther.on_add_to_map(
               %{type: :creature, creature_id: @portal, guid: 5},
               nil
             )

    assert [{:set_flags, 6, %{untargetable: true}}] ==
             EvilFromTheEther.on_add_to_map(%{type: :creature, creature_id: @large, guid: 6}, nil)
  end

  test "a member who joins during the step is credited with the organisms' kills", %{zone: zone} do
    assert eventually(fn -> count(zone, @organism) == 3 end, 10_000)
    conn2 = connection()
    late = enter(zone, conn2, position: wl(50_348), id: 7_702, health: 100_000_000)
    flush()

    assert eventually(fn -> public_events(zone)[781].members == 2 end, 5_000),
           "the late one is a member"

    for c <- alive(zone, @organism), do: kill(zone, c, player_guid(7_702))
    _ = late
    status(zone, 4921, :succeeded)
  end

  describe "finding the teleporter (issue 2594)" do
    @describetag :controls
    @in_the_room {13.1, -840.2, 169.7}

    test "a player who stands in the room when the step begins has found it", %{
      zone: zone,
      player: player
    } do
      move(zone, player, @in_the_room)
      advance(zone, 4978)
      status(zone, 4976, :succeeded)
      status(zone, 4977, :active)
    end

    test "one member in the room finds it for a group whose others are behind, once", %{
      zone: zone
    } do
      behind = enter(zone, connection(), position: wl(50_622), id: 7_702, health: 100_000_000)
      second = enter(zone, connection(), position: wl(50_622), id: 7_703, health: 100_000_000)
      assert eventually(fn -> public_events(zone)[781].members == 3 end, 5_000)
      advance(zone, 4978)
      status(zone, 4976, :active)
      move(zone, second, @in_the_room)
      status(zone, 4976, :succeeded)
      status(zone, 4977, :active)
      assert eventually(fn -> count(zone, 71_628) == 2 end, 5_000), "the two organisms, once"
      move(zone, behind, @in_the_room)
      Process.sleep(2_500)
      assert count(zone, 71_628) == 2
      assert %{status: :active, count: 0} = objective(zone, 4977)
    end

    test "nobody on the way there has found it: the controls, the door, the crew logs, the deck above",
         %{zone: zone, player: player} do
      advance(zone, 4978)
      status(zone, 4976, :active)

      for at <- [
            {10.28, -845.18, 111.18},
            {0.2, -844.9, 119.0},
            {-8.6, -845.2, 126.7},
            {-32.9, -844.0, 143.4},
            {-53.4, -845.0, 164.5}
          ] do
        move(zone, player, at)
        Process.sleep(1_500)
        assert %{status: :active} = objective(zone, 4976), "found at #{inspect(at)}"
      end
    end
  end

  describe "the way back to the group" do
    @tag :pure
    test "the dead wake at the nearest place the group has reached, never back on the ship from the upper deck" do
      wake = fn at, reached ->
        {:ok, %{position: to}, _} =
          BezgelorWorld.HoloCrypt.instance(
            %{world_id: 3404, position: at, faction_id: 167},
            &(&1 in reached)
          )

        to
      end

      near = fn at, marker -> BezgelorWorld.Script.Context.distance(at, wl(marker)) < 0.1 end

      # (a death on the ship; in the Medical Bay; the power plant; by the controls; in the teleporter's room; on the bridge)
      assert near.(wake.({-420.0, -845.0, 119.0}, []), 50_210)
      assert near.(wake.({50.0, -850.0, -100.0}, [4908]), 50_688)
      assert near.(wake.({-53.0, -846.0, 33.0}, [4908]), 50_688)
      assert near.(wake.({10.3, -845.2, 111.2}, [4908, 4974]), 50_622)
      assert near.(wake.({-32.9, -844.0, 143.4}, [4908, 4974]), 50_622)
      assert near.(wake.({37.3, -840.1, 173.4}, [4908, 4974, 4976]), 50_623)
      assert near.(wake.({-54.0, -836.0, 362.0}, [4908, 4974, 4976, 4979]), 50_343)
      # (beside the deck's start, with the teleporter's room below)
      assert near.(wake.({-40.0, -842.0, 175.0}, [4908, 4974, 4976, 4979]), 50_343)
    end

    test "a player who joins on the ship, or steps into its airlock, is taken to the group once",
         %{zone: zone} do
      # (the place counts ten seconds after the group was moved)
      Process.sleep(10_500)
      flush()
      late = enter(zone, connection(), position: wl(50_210), id: 7_702, health: 100_000_000)
      assert_receive {:teleport_to, %{world_id: 3404, position: to}}, 5_000
      assert BezgelorWorld.Script.Context.distance(to, wl(50_343)) < 0.1

      # (the fake connection moved nobody: still on the ship, in the airlock, not taken a second time at once)
      move(zone, late, wl(50_278))
      refute_receive {:teleport_to, _}, 3_000
      assert_receive {:teleport_to, %{position: ^to}}, 15_000
      assert script_errors(zone) == []
    end

    test "a dead player in the ship's airlock stays until they wake, then goes after the group",
         %{zone: zone, player: player} do
      Process.sleep(10_500)
      move(zone, player, wl(50_278))
      assert {:ok, :killed} = Instance.death_admin(zone, player, :kill)
      flush()
      refute_receive {:teleport_to, _}, 17_000
      assert {:ok, :revived} = Instance.death_admin(zone, player, :revive)
      assert_receive {:teleport_to, %{world_id: 3404, position: to}}, 5_000
      assert BezgelorWorld.Script.Context.distance(to, wl(50_343)) < 0.1
      assert script_errors(zone) == []
    end
  end
end
