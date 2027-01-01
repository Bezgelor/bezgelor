defmodule BezgelorWorld.Quest.CrowningCeremonyTest do
  @moduledoc """
  "Crowning Ceremony" (8759, Sylvan Glade in Celestion; GitHub #4913: "Attend the Crowning Ceremony" was done as the player
  arrived, with nobody there), as a recording from the retail servers shows it (`BezgelorWorld.Scripts.CrowningCeremony`;
  docs/design/designed-values.md, "Crowning Ceremony").
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.DesignedSpawns
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Scripts.CrowningCeremony
  alias BezgelorWorld.Zone.VisibilityGates

  @moduletag timeout: 300_000

  @quest 8759
  @ring {2762.078, -927.093, -2323.857}
  @away {2762.0, -927.0, -2250.0}
  @inside {2759.7, -926.9, -2328.3}

  @myala 34_662
  @consort 45_250
  @matria 45_255
  @confetti 45_335
  @lines [
    {4_000, :myala, 417_341},
    {8_000, :yaenna, 417_338},
    {12_000, :myala, 417_342},
    {16_000, :yaenna, 417_339},
    {20_000, :myala, 417_343},
    {24_000, :yaenna, 417_340}
  ]

  setup ctx do
    id = 78_700 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    zone =
      if ctx[:no_zone],
        do: nil,
        else:
          start_zone(
            world_id: 51,
            instance_id: 873_000 + System.unique_integer([:positive]),
            scripts: [{:map, :all, CrowningCeremony, nil}],
            load_timeout: 240_000
          )

    # The ceremony's timers are fired by hand.
    if zone, do: hold_timers(zone, script(zone, "CrowningCeremony").id)
    {:ok, id: id, zone: zone}
  end

  test "the queen and the consort wait, speak their lines, and then the step is done",
       %{zone: zone, id: id} = ctx do
    guid = at(ctx, [0, 0], @away)
    assert eventually(fn -> stand(zone, @myala) == 1 and stand(zone, @consort) == 1 end, 3_000)
    assert sees(zone, guid, @matria) == 0
    assert objectives(id) == [0, 0]

    Instance.player_moved(zone, guid, @inside, nil)
    assert eventually(fn -> hd(objectives(id)) == 1 end, 5_000), inspect(objectives(id))
    assert_action(zone, {:say, {:spawned, {:myala, ^guid}}, {:text_id, 416_729}})

    for {ms, who, text} <- @lines do
      assert_action(zone, {:timer, {:line, ^guid, ^text}, ^ms, ^who})
    end

    assert_action(zone, {:timer, {:crowned, ^guid}, 30_500})
    assert objectives(id) == [1, 0]

    for {_ms, who, text} <- @lines do
      trigger(zone, "CrowningCeremony", :on_timer, [{:line, guid, text}, who])
      assert_action(zone, {:say, {:spawned, {^who, ^guid}}, {:text_id, ^text}})
    end

    assert_action(zone, {:face, {:spawned, {:yaenna, ^guid}}, _})
    assert eventually(fn -> stand(zone, @confetti) == 1 end, 2_000)
    assert objectives(id) == [1, 0]

    trigger(zone, "CrowningCeremony", :on_timer, [{:crowned, guid}, nil])
    assert eventually(fn -> state(id) == 2 end, 3_000), inspect(objectives(id))
    assert eventually(fn -> stand(zone, @consort) == 0 end, 2_000)
    assert eventually(fn -> sees(zone, guid, @matria) == 1 end, 2_000)
    assert stand(zone, @confetti) == 0
    assert stand(zone, @myala) == 1
    assert script_errors(zone) == []
  end

  test "who comes back in the middle of the ceremony sees it from its start",
       %{zone: zone} = ctx do
    guid = at(ctx, [1, 0], @inside)
    assert_action(zone, {:say, {:spawned, {:myala, ^guid}}, {:text_id, 416_729}})
    assert_action(zone, {:timer, {:crowned, ^guid}, 30_500})

    # Another part of the world entered meanwhile starts nothing twice.
    Instance.zone_entered(zone, guid, 1580)
    Instance.zone_entered(zone, guid, 300)
    :sys.get_state(Instance.via_tuple(elem(zone, 0), elem(zone, 1)))
    assert [_] = for({_, {:timer, {:crowned, _}, _}} = a <- actions(zone), do: a)
    assert stand(zone, @myala) == 1
    assert stand(zone, @consort) == 1

    Instance.remove_entity(zone, guid)
    assert eventually(fn -> stand(zone, @myala) + stand(zone, @consort) == 0 end, 3_000)
    assert script_state(zone, "CrowningCeremony") == %{}
  end

  test "a quest dropped in the middle of the ceremony leaves nobody behind",
       %{zone: zone} = ctx do
    guid = at(ctx, [1, 0], @inside)
    assert_action(zone, {:timer, {:crowned, ^guid}, 30_500})
    Instance.quest_abandon(zone, guid, @quest)
    assert eventually(fn -> stand(zone, @myala) + stand(zone, @consort) == 0 end, 3_000)
    assert_action(zone, {:cancel_timer, {:crowned, ^guid}})
    for {_, _, text} <- @lines, do: assert_action(zone, {:cancel_timer, {:line, ^guid, ^text}})
    assert script_errors(zone) == []
  end

  @tag :no_zone
  test "the live server binds the script" do
    assert {CrowningCeremony, nil} in Registry.lookup(:map, 51)
    assert Registry.owned_objective?(15_675)
  end

  @tag :no_zone
  test "the citizens stand round the ring and look into it" do
    crowd =
      for s <- DesignedSpawns.for_world(51),
          s.creature_id in [45_314, 45_315, 45_317, 45_318, 52_577, 52_578],
          do: s

    assert length(crowd) == 34

    for %{position: [x, _, z], rotation: [yaw | _]} <- crowd do
      {dx, dz} = {elem(@ring, 0) - x, elem(@ring, 2) - z}
      distance = :math.sqrt(dx * dx + dz * dz)
      assert distance > 7.0 and distance < 15.0
      assert_in_delta dx, -:math.sin(yaw) * distance, 0.01
      assert_in_delta dz, -:math.cos(yaw) * distance, 0.01
    end
  end

  @tag :no_zone
  test "the light, the fireworks and the flowers appear with their own effect" do
    for {creature, count} <- [{53_253, 1}, {53_278, 1}, {53_288, 3}, {53_311, 6}] do
      units = Enum.filter(DesignedSpawns.for_world(51), &(&1.creature_id == creature))
      assert length(units) == count
      unit = %{entity: %{creature_id: creature}, spawn_def: hd(units)}
      assert VisibilityGates.appearing(unit).spawn_def.birth
    end
  end

  # -- helpers -------------------------------------------------------------------------------------

  defp at(ctx, objectives, position) do
    MemoryStore.save_quest(ctx.id, %{id: 7025, state: 3, flags: 0, objectives: [], reset: nil})

    MemoryStore.save_quest(ctx.id, %{
      id: @quest,
      state: 1,
      flags: 2,
      objectives: objectives,
      reset: nil
    })

    guid = enter(ctx.zone, connection(), id: ctx.id, position: position, character: [level: 9])
    Instance.zone_entered(ctx.zone, guid, 300)
    guid
  end

  defp stand(zone, creature_id), do: zone |> creatures_of(creature_id, @ring, 8.0) |> length()

  # How many of the creature in the ring the player's client is sent.
  defp sees({world, instance} = zone, guid, creature_id) do
    info = :sys.get_state(Instance.via_tuple(world, instance)).player_info[guid]

    zone
    |> creatures_of(creature_id, @ring, 8.0)
    |> Enum.count(&(not MapSet.member?(info.gated_units, &1.entity.guid)))
  end

  defp objectives(id), do: get_in(MemoryStore.dump(id), [:quests, @quest, :objectives])
  defp state(id), do: get_in(MemoryStore.dump(id), [:quests, @quest, :state])
end
