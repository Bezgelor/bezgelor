defmodule BezgelorWorld.Quest.PowerByProxyTest do
  @moduledoc """
  "Power by Proxy" (9086 Exile, 9089 Dominion; issue #2436), part 1: Drusera's portals in Thayd and Illium
  (Creature2 56259, 56258), the arrival in world 2967 and the way out, in the real worlds on the real data.

  Before, no portal stood in either city, so the quest stopped at its second step. Characters hold it at each
  of its first three steps (nothing done; the way to the portal done; the portal done), and each must be able
  to go on from there: see `@saved`.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.{Instances, Store}
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Scripts.PowerByProxy
  alias BezgelorWorld.Zone.PortalPads

  @world 2967
  @event 512
  @meet_drusera 2223
  @drusera 53_461
  @rift 54_352
  # The rift's activate spell, a yes/no window (Spell4 70176, castMethod 5).
  @rift_spell 70_176
  @arrival 41_310

  # {quest, faction, city world, the portal, the marker it stands at, its last step}
  @sides [
    {9086, 167, 51, 56_259, 40_023, 16_420},
    {9089, 166, 22, 56_258, 40_027, 16_426}
  ]
  # The objectives of a character who has the quest open.
  @saved [[0, 0, 0], [1, 0, 0], [1, 1, 0]]

  setup do
    id = 82_000 + System.unique_integer([:positive])
    for n <- 0..3, do: MemoryStore.reset(id + n)
    on_exit(fn -> for n <- 0..3, do: MemoryStore.reset(id + n) end)
    {:ok, id: id}
  end

  defp place(id) do
    {:ok, l} = Store.get_world_location(id)
    {l.position0 / 1, l.position1 / 1, l.position2 / 1}
  end

  defp distance(a, b), do: BezgelorWorld.Script.Context.distance(a, b)

  defp hold(id, quest, objectives, state \\ 1),
    do:
      MemoryStore.save_quest(id, %{
        id: quest,
        state: state,
        flags: 2,
        objectives: objectives,
        reset: nil
      })

  defp progress(id, quest),
    do: Enum.find_value(MemoryStore.load(id), &(&1.id == quest && {&1.state, &1.objectives}))

  defp proxy_zone,
    do:
      start_zone(
        world_id: @world,
        instance_id: System.unique_integer([:positive]),
        instance: %{kind: :micro, difficulty: 0, owner: {:solo, 1}},
        scripts: [{:map, [@world], PowerByProxy, nil}]
      )

  defp come_in(zone, id, faction, at \\ nil),
    do:
      enter(zone, connection(),
        id: id,
        position: at || place(@arrival),
        character: [level: 45, faction_id: faction],
        health: 100_000
      )

  defp event(zone), do: public_events(zone)[@event]

  describe "the portals" do
    for {quest, faction, world, portal, marker, _last} <- @sides do
      test "#{portal} stands at the marker of quest #{quest}, shown at each open step and not before or after",
           %{id: id} do
        {quest, portal, at} = {unquote(quest), unquote(portal), place(unquote(marker))}

        zone =
          start_zone(
            world_id: unquote(world),
            instance_id: 820_000 + System.unique_integer([:positive]),
            load_timeout: 120_000
          )

        for {objectives, n} <- Enum.with_index(@saved), do: hold(id + n, quest, objectives)
        # (done, and not handed in: the client's own condition is the accepted state alone)
        hold(id + 3, quest, [1, 1, 1], 2)

        seen =
          for n <- 0..3 do
            guid = come_in(zone, id + n, unquote(faction), at)
            collect_packets_for(300)
            assert [%{entity: unit}] = creatures_of(zone, portal, at, 15.0)
            assert distance(unit.position, at) < 5.0
            not MapSet.member?(Instance.hidden_units(zone, guid), unit.guid)
          end

        assert seen == [true, true, true, false]

        none = come_in(zone, id + 50, unquote(faction), at)
        collect_packets_for(300)
        [%{entity: unit}] = creatures_of(zone, portal, at, 15.0)
        assert MapSet.member?(Instance.hidden_units(zone, none), unit.guid)

        # Walking up to the marker is the step "Travel to Drusera's portal".
        {x, y, z} = at
        for x <- [x + 3.0, x], do: Instance.player_moved(zone, player_guid(id), {x, y, z}, nil)
        assert eventually(fn -> progress(id, quest) == {1, [1, 0, 0]} end, 5_000)

        guid = player_guid(id)
        Instance.activate_unit(zone, guid, unit.guid, :plain)
        unit_id = unit.guid
        assert_receive {:connection_message, {:use_portal, ^unit_id}}, 3_000
      end

      test "#{portal} is clicked and leads to WorldLocation2 41310, which looks at Drusera" do
        assert PortalPads.clickable_portal?(unquote(portal))
        refute PortalPads.walk_in?(unquote(portal))

        assert {:ok, %{direction: :enter, world_id: @world, type: 1}} =
                 BezgelorWorld.Instances.portal(unquote(portal))

        assert %{world_location_id: @arrival, position: at, yaw: yaw} =
                 Instances.start(Instances.for_world(@world), unquote(portal))

        assert distance(at, place(@arrival)) < 0.01
        # Forward is (-sin yaw, -cos yaw).
        {x, _, z} = at
        {dx, _, dz} = place(42_025)
        off = :math.atan2(-(dx - x), -(dz - z)) - yaw
        assert abs(off) < 0.2, "the arrival looks #{off} rad past Drusera"
      end
    end
  end

  describe "in the instance" do
    for {quest, faction, _world, _portal, _marker, last} <- @sides do
      test "quest #{quest}: arriving is 'Enter Drusera's portal' and never its last step", %{
        id: id
      } do
        {quest, last} = {unquote(quest), unquote(last)}
        assert Registry.owned_objective?(last)
        zone = proxy_zone()

        for {objectives, n} <- Enum.with_index([[1, 0, 0], [1, 1, 0]]) do
          hold(id + n, quest, objectives)
          come_in(zone, id + n, unquote(faction))
          assert eventually(fn -> progress(id + n, quest) == {1, [1, 1, 0]} end, 3_000)
        end

        # The last step's marker, WorldLocation2 48762, is 500 m wide: the arrival and the whole map stand in
        # it. A player at its very centre does not do the step either.
        {x, y, z} = place(48_762)
        hold(id + 2, quest, [1, 1, 0])
        come_in(zone, id + 2, unquote(faction), {x, y, z})
        collect_packets_for(1_500)

        for n <- 0..2, do: assert(progress(id + n, quest) == {1, [1, 1, 0]})
        assert script_errors(zone) == []
      end
    end

    test "the group shares one run of the event, which a relog and a second member do not start again",
         %{id: id} do
      zone = proxy_zone()
      for n <- 0..1, do: hold(id + n, 9086, [1, 0, 0])
      first = come_in(zone, id, 167)

      assert eventually(fn -> match?(%{status: :active, members: 1}, event(zone)) end, 5_000)
      assert_receive {:sent, :server_public_event_start, _, :ok}, 3_000
      assert %{status: :active} = step(zone, @meet_drusera)
      active = for %{status: :active, id: o} <- event(zone).objective_states, do: o
      assert active == [@meet_drusera]
      ran = event(zone).elapsed_ms

      come_in(zone, id + 1, 167)
      assert eventually(fn -> event(zone).members == 2 end, 5_000)

      {:ok, _} = Instance.leave(zone, first)
      assert eventually(fn -> event(zone).members == 1 end, 5_000)
      come_in(zone, id, 167)
      assert eventually(fn -> event(zone).members == 2 end, 5_000)
      assert event(zone).elapsed_ms > ran
      assert script_errors(zone) == []
    end

    test "a visitor without the open quest starts nothing", %{id: id} do
      zone = proxy_zone()
      hold(id, 9086, [1, 1, 1], 2)
      come_in(zone, id, 167)
      come_in(zone, id + 1, 166)
      collect_packets_for(1_000)
      assert event(zone) == nil
      assert progress(id, 9086) == {2, [1, 1, 1]}
      assert script_errors(zone) == []
    end

    test "Drusera waits ahead of the arrival", %{id: id} do
      zone = proxy_zone()
      hold(id, 9086, [1, 0, 0])
      guid = come_in(zone, id, 167)
      collect_packets_for(300)
      assert [%{entity: drusera}] = creatures_of(zone, @drusera, place(42_025), 3.0)
      refute MapSet.member?(Instance.hidden_units(zone, guid), drusera.guid)
    end

    test "the Escape Rift takes the player out on a yes, not on a no or by being walked into", %{
      id: id
    } do
      assert PortalPads.clickable_portal?(@rift)
      refute PortalPads.walk_in?(@rift)
      assert {:ok, %{direction: :exit}} = BezgelorWorld.Instances.portal(@rift)

      zone = proxy_zone()
      hold(id, 9086, [1, 0, 0])
      assert [%{entity: rift}] = creatures_of(zone, @rift, place(@arrival), 12.0)
      assert distance(rift.position, place(@arrival)) > 6.0

      guid = come_in(zone, id, 167, rift.position)
      collect_packets_for(1_000)
      refute_received {:connection_message, {:use_portal, _}}

      answer(zone, guid, rift.guid, 0)
      refute_receive {:connection_message, {:use_portal, _}}, 1_000

      answer(zone, guid, rift.guid, 1)
      unit = rift.guid
      assert_receive {:connection_message, {:use_portal, ^unit}}, 3_000
      assert script_errors(zone) == []
    end
  end

  defp step(zone, id), do: Enum.find(event(zone).objective_states, &(&1.id == id))

  # The rift's window opens (ServerSpellStart) and the client answers it.
  defp answer(zone, guid, unit, response) do
    collect_packets_for(300)
    Instance.activate_unit(zone, guid, unit, :cast, 1)
    <<cast_id::little-32, _::binary>> = await_spell_start(@rift_spell)
    Instance.client_side_interaction(zone, guid, cast_id, 3)
    Instance.client_side_interaction(zone, guid, cast_id, response)
  end
end
