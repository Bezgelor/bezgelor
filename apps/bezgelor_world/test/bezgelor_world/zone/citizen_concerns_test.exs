defmodule BezgelorWorld.Zone.CitizenConcernsTest do
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Script.Registry

  @quest 3751
  @crate 25_284
  @carry_spell 31_098
  @explosion 31_105
  @knockdown 8
  @health 1_000

  # Objective 8617, "Deliver Dealer Rakon's Crate to the City Hall": its marker (WorldLocation2 18778).
  @city_hall {-2513.945, -879.8436, -1840.444}

  test "the crate stays through delivery until the quest is successfully turned in" do
    id = 73_000 + System.unique_integer([:positive])
    on_exit(fn -> MemoryStore.reset(id) end)

    MemoryStore.save_quest(id, %{
      id: @quest,
      state: 1,
      flags: 2,
      objectives: [1, 1, 1, 1, 1, 0],
      reset: nil
    })

    zone = start_zone(scripts: nil)
    guid = enter(zone, connection(), id: id, character: [level: 15, faction_id: 166, class: 4])

    {:ok, crate} = Instance.spawn_creature(zone, 1, {0.0, 0.0, 0.0})

    :ok =
      Instance.update_creature(zone, crate, fn creature ->
        %{creature | entity: %{creature.entity | creature_id: @crate, faction: 219}}
        |> Map.put(:spawn_def, %{entity_type: 10, faction1: 219, faction2: 219})
      end)

    Instance.activate_unit(zone, guid, crate, :cast, 1)
    assert eventually(fn -> cargo(zone, guid) != nil end, 5_000)
    assert %{cast_id: cast, remaining_ms: nil} = cargo(zone, guid)
    removal = <<cast::little-32, 1::little-32, guid::little-32>>

    Instance.quest_complete(zone, guid, @quest, 0, true)
    assert %{cast_id: ^cast} = cargo(zone, guid)
    assert %{state: 1} = stored_quest(id)

    # Objective 8617 is EnterArea (22), trigger 2900.
    Instance.quest_objective(zone, guid, 22, 2900)
    assert %{cast_id: ^cast} = cargo(zone, guid)
    assert %{state: 2} = stored_quest(id)

    Instance.quest_complete(zone, guid, @quest, 0, true)
    remaining_cargo = cargo(zone, guid)
    assert %{state: 3} = stored_quest(id)
    refute remaining_cargo, "the completed quest still has its indefinite cargo aura"
    assert_receive {:sent, :server_spell_buff_remove, ^removal, :ok}, 3_000
  end

  # GitHub #2061 (player report 2627): nothing happened when the crate was delivered.
  describe "in Hycrest" do
    setup do
      zone =
        start_zone(
          world_id: 22,
          instance_id: 992_000 + System.unique_integer([:positive]),
          load_timeout: 120_000,
          scripts:
            for(
              {module, args} <- Registry.lookup(:quest, @quest),
              do: {:quest, [@quest], module, args}
            )
        )

      {:ok, zone: zone}
    end

    @tag timeout: 180_000
    test "delivering the crate knocks the player down for 6 s at most, unhurt, and nobody else",
         %{zone: zone} do
      {id, carrier} = enter_with_quest(zone, connection(), 1, 60.0)
      # One stands beside the marker without the quest, one is on the same step far away.
      bystander = enter_at(zone, connection(), 3.0, 73_000 + System.unique_integer([:positive]))
      {far_id, far} = enter_with_quest(zone, connection(), 1, 80.0)

      # A player's bar is the zone's own (zone/instance.ex:3210-3217): full health from the
      # character's properties, which supersedes the health `enter/3` was given. Each of them
      # starts full, and that is the bar the delivery must leave untouched.
      bars =
        for guid <- [carrier, bystander, far], into: %{} do
          {health, max_health} = bar(zone, guid)
          assert health > 0, "#{inspect(guid)} entered with #{health} health"
          assert health == max_health, "#{inspect(guid)} entered at #{health}/#{max_health}"
          {guid, {health, max_health}}
        end

      _ = collect_packets_for(1_500)
      refute down?(zone, carrier), "knocked down before the delivery"
      assert %{state: 1} = stored_quest(id)
      assert_bars(zone, bars)

      Instance.player_moved(zone, carrier, beside(2.0), {0.0, 0.0, 0.0})
      assert eventually(fn -> down?(zone, carrier) end, 5_000), "not knocked down"
      since = System.monotonic_time(:millisecond)
      assert %{state: 2} = stored_quest(id)
      # Unhurt while it is down as well, so a hit taken and healed before the end would show.
      assert_bars(zone, bars)

      for other <- [bystander, far], do: refute(down?(zone, other))

      assert eventually(fn -> not down?(zone, carrier) end, 10_000), "still down after 10 s"
      assert_in_delta System.monotonic_time(:millisecond) - since, 6_000, 1_500

      assert_bars(zone, bars)
      assert %{state: 1} = stored_quest(far_id)

      # Once: walking out and in again does nothing.
      Instance.player_moved(zone, carrier, beside(40.0), {0.0, 0.0, 0.0})
      Instance.player_moved(zone, carrier, beside(2.0), {0.0, 0.0, 0.0})
      _ = collect_packets_for(1_500)
      refute down?(zone, carrier)
      assert script_errors(zone) == []
    end

    @tag timeout: 180_000
    test "a player who comes back with the crate already delivered is left standing",
         %{zone: zone} do
      {id, guid} = enter_with_quest(zone, connection(), 2, 2.0)
      _ = collect_packets_for(2_000)
      refute down?(zone, guid)
      assert %{state: 2} = stored_quest(id)
      assert script_errors(zone) == []
    end
  end

  test "the explosion is the quest's own spell: a knockdown of its caster alone, no damage" do
    assert [%{effectType: 4, targetFlags: 1, dataBits00: @knockdown, durationTime: 6_000}] =
             BezgelorData.Store.get_spell4_effects(@explosion)
  end

  defp enter_with_quest(zone, conn, state, distance) do
    id = 73_000 + System.unique_integer([:positive])
    on_exit(fn -> MemoryStore.reset(id) end)
    last = if state == 2, do: 1, else: 0

    MemoryStore.save_quest(id, %{
      id: @quest,
      state: state,
      flags: 2,
      objectives: [1, 1, 1, 1, 1, last],
      reset: nil
    })

    {id, enter_at(zone, conn, distance, id)}
  end

  defp enter_at(zone, conn, distance, id) do
    enter(zone, conn,
      id: id,
      position: beside(distance),
      character: [level: 15, faction_id: 166, class: 4],
      health: @health
    )
  end

  defp beside(distance) do
    {x, y, z} = @city_hall
    {x + distance, y, z}
  end

  defp bar(zone, guid) do
    {:ok, entity} = Instance.get_entity(zone, guid)
    {entity.health, entity.max_health}
  end

  defp assert_bars(zone, bars) do
    for {guid, expected} <- bars do
      assert bar(zone, guid) == expected,
             "#{inspect(guid)} was hurt: #{inspect(bar(zone, guid))}, was #{inspect(expected)}"
    end
  end

  defp down?({world, instance}, guid) do
    auras =
      :sys.get_state(Instance.via_tuple(world, instance), 30_000).player_info[guid][:auras] || %{}

    Enum.any?(auras, fn {_, aura} -> Map.get(aura, :cc_state) == @knockdown end)
  end

  defp stored_quest(id), do: get_in(MemoryStore.dump(id), [:quests, @quest])

  defp cargo(zone, guid),
    do: Enum.find(Instance.spell_state(zone, guid).auras, &(&1.spell4_id == @carry_spell))
end
