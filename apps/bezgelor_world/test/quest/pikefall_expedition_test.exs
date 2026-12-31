defmodule BezgelorWorld.Quest.PikefallExpeditionTest do
  @moduledoc """
  "Mining Opportunity" (5284, GitHub #3457) and the public event it starts, Pikefall Expedition (49): one click on "Loftite"
  Pike, the run to the camp, supplies, drills, the Stalagmight, and the way back (`BezgelorWorld.Scripts.PikefallExpedition`).
  """
  use BezgelorWorld.ScriptCase, async: false

  # World 51 loads, and the camp takes its 20 s.
  @moduletag timeout: 300_000

  alias BezgelorWorld.PublicEvent
  alias BezgelorWorld.PublicEvent.{Definitions, Rewards}
  alias BezgelorWorld.Scripts.PikefallExpedition
  alias BezgelorWorld.Zone.Instance

  @world 51
  @quest 5284
  @event 49
  @bonus 214
  @supplies_step 59
  @drills_step 60
  @beast_step 61
  @demonclaw_pass 694

  @pike 21_146
  @miner 21_302
  @depot 21_131
  @supplies 22_139
  @drill 21_808
  @platform 21_153
  @deposit 21_818
  @canimid 21_809
  @stalagmight 18_628
  @cart 23_130
  @deployed 21_843
  @engineer 22_132

  @road {2963.3, -970.2, -3833.8}

  @scripts [
    {:map, @world, PikefallExpedition, nil},
    {:public_event, @event, PikefallExpedition.Event, nil},
    {:spell, [29_066], PikefallExpedition.Deploy, nil}
  ]

  @member %{guid: 0x2000_0001, character_id: 1, name: "Tester", class: 1, path: 0, level: 9}

  describe "the event's rules" do
    setup do
      {e, _} =
        PublicEvent.new(BezgelorData.PublicEvents.template(@event), Definitions.get(@event), 0)

      {e, _} = PublicEvent.join(e, @member, 0)
      {:ok, event: e}
    end

    test "nothing is open until the camp stands, and the Stumpkins (218) are no part of it", %{
      event: e
    } do
      assert Map.new(e.objectives, fn {id, o} -> {id, o.status} end) ==
               %{
                 @bonus => :inactive,
                 @supplies_step => :inactive,
                 @drills_step => :inactive,
                 @beast_step => :inactive
               }
    end

    test "supplies, drills, the Stalagmight: each step opens the next, a Canimid counts 2", %{
      event: e
    } do
      {e, _} = PublicEvent.activate(e, @supplies_step, 10)
      assert PublicEvent.virtual_yields(e, @supplies, []) == [876]
      {e, _} = PublicEvent.credit(e, @member.guid, {:virtual_item, 876, 15}, 20)
      {e, _} = PublicEvent.credit(e, @member.guid, {:virtual_deposit, 9}, 30)
      assert e.objectives[@supplies_step].status == :succeeded
      assert e.objectives[@drills_step].status == :active

      {e, _} = PublicEvent.unit_killed(e, 99, @canimid, [], @member.guid, 40)
      assert e.objectives[@drills_step].count == 2
      {e, _} = PublicEvent.advance(e, @drills_step, 48, 50, @member.guid)
      assert e.objectives[@beast_step].status == :active
    end

    test "the bonus running out does not fail the event", %{event: e} do
      {e, _} = PublicEvent.activate(e, @bonus, 10)
      {e, _} = PublicEvent.tick(e, 700_000, %{})
      assert e.objectives[@bonus].status == :failed
      assert e.status == :active
    end

    test "gold pays what the chat of the recordings shows, and more inside the ten minutes" do
      %{medals: %{3 => gold}, objectives: %{@bonus => extra}} = Definitions.get(@event).end_reward
      assert gold == [{:gear, 4}, {:item, 83_755, 1}, {:currency, 2, 1500}]
      assert extra == [{:item, 83_755, 1}, {:gear, 3}, {:currency, 2, 630}]

      assert [{:item, gear, 1}, {:item, 83_755, 1}, {:currency, 2, 1500}] =
               Rewards.own(gold, 9, %{class: 1, faction: :exile}, fn -> 0.5 end)

      assert {:ok, %{quality_id: 4}} = BezgelorData.get_item(gear)
    end
  end

  describe "a run in the zone" do
    setup do
      zone = start_zone(world_id: @world, scripts: @scripts, load_timeout: 240_000)
      guid = enter(zone, connection(), position: @road, character: [level: 9])
      Instance.zone_entered(zone, guid, @demonclaw_pass)
      {:ok, zone: zone, guid: guid}
    end

    test "from the click to the way back", %{zone: zone, guid: guid} do
      [pike] = creatures_of(zone, @pike, @road, 5.0)
      assert length(creatures_of(zone, @miner, @road, 10.0)) == 2

      # One click completes the quest and starts the event; Pike sets out.
      Instance.quest_complete(zone, guid, @quest, 0, false)
      assert eventually(fn -> running(zone) end, 5_000)
      assert objective(zone, @supplies_step) == :inactive
      assert eventually(fn -> away?(zone, pike.entity.guid, 8.0) end, 8_000)

      # The camp.
      assert eventually(
               fn -> objective(zone, @supplies_step) == :active end,
               PikefallExpedition.camp_ms() + 5_000
             )

      assert objective(zone, @bonus) == :active
      assert plug(zone) == 1_262
      assert length(near(zone, @supplies)) == 20
      assert near(zone, @depot) != []

      # A crate opened: its supplies are in hand at once (they fly to the player), and count at a depot.
      [%{entity: crate} | _] = near(zone, @supplies)
      Instance.player_moved(zone, guid, crate.position, {0.0, 0.0, 0.0})
      Instance.activate_unit(zone, guid, crate.guid)

      assert eventually(
               fn -> PublicEvent.held_virtual_items(event(zone), guid) == %{876 => 1} end,
               6_000
             )

      assert_receive {:sent, :server_loot_grant, _, _}, 2_000
      assert count(zone, @supplies_step) == 0
      assert eventually(fn -> length(near(zone, @supplies)) == 19 end, 3_000)
      [%{entity: depot} | _] = near(zone, @depot)
      Instance.player_moved(zone, guid, depot.position, {0.0, 0.0, 0.0})
      Instance.entity_interact(zone, guid, depot.guid)
      assert eventually(fn -> count(zone, @supplies_step) == 1 end, 3_000)

      # 15 supplies in: the camp grows.
      act(zone, {:advance, @event, @supplies_step, 15})

      assert eventually(
               fn -> objective(zone, @drills_step) == :active and plug(zone) == 1_259 end,
               5_000
             )

      assert eventually(fn -> near(zone, @supplies) == [] and near(zone, @depot) == [] end, 5_000)
      assert length(near(zone, @platform)) == 2
      assert length(near(zone, @drill)) == 18
      assert [%{entity: %{position: deposit}} | _] = near(zone, @deposit)

      # A drill set beside a glint finds the rich vein; away from any, a weak one.
      deploy(zone, guid, deposit)
      assert eventually(fn -> count(zone, @drills_step) >= 3 end, 5_000)
      before = count(zone, @drills_step)
      deploy(zone, guid, {2950.0, -970.0, -3820.0})
      assert eventually(fn -> count(zone, @drills_step) == before + 1 end, 5_000)

      # Nothing carried: the spell does nothing.
      trigger(zone, "PikefallExpedition", :on_signal, [
        :pikefall_deploy,
        guid
      ])

      Process.sleep(300)
      assert count(zone, @drills_step) == before + 1

      act(zone, {:advance, @event, @drills_step, 50})
      assert eventually(fn -> objective(zone, @beast_step) == :active end, 5_000)

      # The Stalagmight dies: the camp goes, the carts come up the road, and all are back where they were.
      # Who stands on a drill platform is set down on the ground; who jumps off as it goes is not moved.
      platform = {2813.5, -960.27, -3762.5}
      rock = {2836.75, -960.87, -3715.25}
      climber = enter(zone, connection(), id: 7_736, position: rock, character: [level: 9])
      assert eventually(fn -> plugs_of(zone, climber) == [1_259] end, 3_000)
      jumper = enter(zone, connection(), id: 7_735, position: platform, character: [level: 9])
      Instance.player_moved(zone, guid, platform, {0.0, 0.0, 0.0})
      assert eventually(fn -> state(zone).entities[guid].position == platform end, 3_000)

      assert eventually(
               fn -> plugs_of(zone, jumper) == [1_259] and plugs_of(zone, guid) == [1_259] end,
               3_000
             )

      act(zone, {:advance, @event, @beast_step, 1})
      Instance.player_moved(zone, jumper, {2813.5, -962.0, -3763.0}, {0.0, 0.0, 0.0})
      assert eventually(fn -> not running(zone) end, 5_000)
      assert_receive {:teleport_to, %{world_id: @world, position: {2813.5, y, -3762.5}}}, 4_000
      assert_in_delta y, -964.83, 0.1
      # (nor who stands on a rock of the world's own beside it)
      refute_receive {:teleport_to, _}, 1_500
      assert plug(zone) == nil
      assert near(zone, @drill) == [] and near(zone, @platform) == []
      # Those deployed a moment ago as well.
      assert near(zone, @deployed) == []
      assert length(near(zone, @cart)) == 4
      # (the walk takes 45 s: Pike is set down at its end)
      assert %{phase: :returning} = script_state(zone, "PikefallExpedition")

      miners =
        for %{entity: %{guid: guid}} <-
              creatures_of(zone, @miner, {2900.0, -967.0, -3800.0}, 300.0),
            do: guid

      assert length(miners) == 2
      arrive(zone, pike.entity.guid)
      assert eventually(fn -> near(zone, @cart) == [] end, 5_000)
      assert %{phase: :idle} = script_state(zone, "PikefallExpedition")
      # The Miners are still on their way, and walk on.
      before = Map.new(miners, &{&1, now_at(zone, &1)})
      Process.sleep(1_500)
      for miner <- miners, do: assert(now_at(zone, miner) != before[miner])

      # And again.
      Instance.quest_complete(zone, guid, @quest, 0, false)
      assert eventually(fn -> running(zone) end, 5_000)
      assert script_errors(zone) == []
    end

    test "a run reset among the drills leaves nothing of itself, and a late player finds the camp",
         %{zone: zone, guid: guid} do
      act(zone, {:start, @event, :gm})

      assert eventually(
               fn -> objective(zone, @supplies_step) == :active end,
               PikefallExpedition.camp_ms() + 5_000
             )

      act(zone, {:advance, @event, @supplies_step, 15})
      assert eventually(fn -> objective(zone, @drills_step) == :active end, 5_000)

      late =
        enter(zone, connection(),
          id: 7_734,
          position: {2850.0, -967.0, -3790.0},
          character: [level: 9]
        )

      Instance.zone_entered(zone, late, @demonclaw_pass)
      assert eventually(fn -> Map.has_key?(event(zone).members, late) end, 5_000)

      assert eventually(
               fn ->
                 [1_259] ==
                   for(%{plug_id: id} <- state(zone).player_info[late][:live_plugs] || [], do: id)
               end,
               5_000
             )

      [%{entity: %{position: deposit}} | _] = near(zone, @deposit)
      deploy(zone, guid, deposit)
      assert near(zone, @deployed) != []
      pick_up(zone, guid)

      act(zone, {:stop, @event, :reset})
      assert eventually(fn -> not running(zone) end, 5_000)
      assert plug(zone) == nil

      for id <- [
            @supplies,
            @depot,
            @drill,
            @deployed,
            @deposit,
            @platform,
            @engineer,
            @canimid,
            @cart
          ],
          do: assert(near(zone, id) == [], "#{id} is still there")

      assert eventually(fn -> not carrying?(zone, guid) end, 3_000)

      assert eventually(
               fn ->
                 [] ==
                   for(%{plug_id: id} <- state(zone).player_info[late][:live_plugs] || [], do: id)
               end,
               5_000
             )

      assert [_] = creatures_of(zone, @pike, @road, 2.0)
      # The Miners were on their rounds.
      assert [_, _] = creatures_of(zone, @miner, @road, 10.0)
      assert script_errors(zone) == []
    end

    test "a run that is reset puts everybody back by the road at once", %{zone: zone} do
      [pike] = creatures_of(zone, @pike, @road, 5.0)
      act(zone, {:start, @event, :gm})

      # Well on his way (`away?/3` reads the record, which holds the end of his walk from the first step).
      {rx, _, rz} = @road

      assert eventually(
               fn ->
                 {x, _, z} = now_at(zone, pike.entity.guid)
                 :math.sqrt((x - rx) ** 2 + (z - rz) ** 2) > 8.0
               end,
               8_000
             )

      act(zone, {:stop, @event, :reset})
      assert eventually(fn -> not away?(zone, pike.entity.guid, 1.0) end, 5_000)
      # And there he stays.
      Process.sleep(2_000)
      refute away?(zone, pike.entity.guid, 1.0)
      assert [_] = creatures_of(zone, @stalagmight, {2883.3, -967.2, -3906.3}, 30.0)
      assert script_errors(zone) == []
    end
  end

  defp plugs_of(zone, guid),
    do: for(%{plug_id: id} <- state(zone).player_info[guid][:live_plugs] || [], do: id)

  defp act(zone, request), do: assert(:ok = activity(zone, request))
  defp near(zone, id), do: creatures_of(zone, id, {2850.0, -967.0, -3820.0}, 250.0)

  defp state(zone),
    do:
      :sys.get_state(GenServer.whereis(Instance.via_tuple(elem(zone, 0), elem(zone, 1))), 30_000)

  defp event(zone), do: state(zone).public_events.events[@event]
  defp running(zone), do: event(zone) != nil
  defp objective(zone, id), do: event(zone).objectives[id].status
  defp count(zone, id), do: event(zone).objectives[id].count
  defp plug(zone), do: get_in(state(zone), [Access.key(:script_plugs, %{}), 1167, :plug_id])

  defp away?(zone, guid, metres) do
    %{entity: %{position: {x, _, z}}} = state(zone).zone_creatures.creatures[guid]
    {rx, _, rz} = @road
    :math.sqrt((x - rx) ** 2 + (z - rz) ** 2) > metres
  end

  # The unit's walk is over: it stands where the walk leads (a walking unit's record has its end as the position).
  defp arrive(zone, guid) do
    :sys.replace_state(
      GenServer.whereis(Instance.via_tuple(elem(zone, 0), elem(zone, 1))),
      fn state ->
        update_in(state.zone_creatures.creatures[guid], fn c ->
          %{
            c
            | move: nil,
              ai: BezgelorCore.AI.new(@road, wander_enabled: false),
              entity: %{c.entity | position: @road}
          }
        end)
      end
    )
  end

  # Where a unit is now (the record of a walking one holds the end of its way).
  defp now_at(zone, guid),
    do:
      BezgelorWorld.Zone.CreatureCombat.current_position(
        state(zone).zone_creatures.creatures[guid],
        System.monotonic_time(:millisecond)
      )

  # The player picks a drill up (its spell takes 2 s).
  defp pick_up(zone, guid) do
    %{entity: drill} =
      Enum.find(
        near(zone, @drill),
        &match?({_, y, _} when y > -965.5 and y < -964.5, &1.entity.position)
      )

    Instance.player_moved(zone, guid, drill.position, {0.0, 0.0, 0.0})
    Instance.activate_unit(zone, guid, drill.guid)
    assert eventually(fn -> carrying?(zone, guid) end, 6_000)
    # (a drill that was taken goes)
    assert eventually(
             fn -> drill.guid not in Enum.map(near(zone, @drill), & &1.entity.guid) end,
             3_000
           )
  end

  # And stands at `at` with it and presses "Deploy Mining Drill".
  defp deploy(zone, guid, at) do
    pick_up(zone, guid)
    Instance.player_moved(zone, guid, at, {0.0, 0.0, 0.0})
    trigger(zone, "PikefallExpedition", :on_signal, [:pikefall_deploy, guid])
    assert eventually(fn -> not carrying?(zone, guid) end, 3_000)
  end

  defp carrying?(zone, guid) do
    auras = Map.get(state(zone).player_info[guid], :auras) || %{}
    Enum.any?(auras, fn {_id, aura} -> aura.spell4_id == PikefallExpedition.carry_spell() end)
  end
end
