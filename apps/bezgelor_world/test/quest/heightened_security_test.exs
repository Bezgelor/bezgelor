defmodule BezgelorWorld.Quest.HeightenedSecurityTest do
  @moduledoc """
  "Heightened Security" (6607, Ellevar, GitHub #4983): an activated Lightreach Defense Turret brings two Highland Stalkers and a
  Highland Howler, which attack the player, and shoots at them (`BezgelorWorld.Scripts.HeightenedSecurity`).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Terrain
  alias BezgelorWorld.ClientGate
  alias BezgelorWorld.Quest.{Info, MemoryStore, Relations}
  alias BezgelorWorld.Scripts.HeightenedSecurity
  alias BezgelorWorld.Script.Context

  @ellevar 22
  @quest 6607
  @turret 30_470
  @stalker 52_559
  @howler 35_562
  # The easternmost turret, and a place 2 m from it towards the road.
  @turret_at {-2381.166, -781.3363, -3793.574}
  @at {-2382.5, -781.3, -3792.1}

  test "the script runs in Ellevar, and its attackers count for the kill step" do
    assert {HeightenedSecurity, nil} in BezgelorWorld.Script.Registry.lookup(:map, @ellevar)
    ids = Enum.map(HeightenedSecurity.attackers(), &elem(&1, 0))
    assert Enum.sort(ids) == [@howler, @stalker, @stalker]
    for id <- ids, do: assert(7541 in Relations.target_groups(id))
  end

  test "the attackers come from 10 m, on the player's side of the turret" do
    places = HeightenedSecurity.places({0.0, 5.0, 0.0}, {2.0, 5.0, 0.0})
    assert length(places) == 3

    for {x, y, _} = place <- places do
      assert_in_delta Context.distance(place, {0.0, 5.0, 0.0}), 10.0, 0.01
      assert y == 5.0 and x > 9.0
    end
  end

  test "the turret shoots the Howler first, then the nearest, and nobody who is out of range or not in the fight" do
    unit = fn guid, id, x, fights? ->
      %{guid: guid, creature_id: id, position: {x, 0.0, 0.0}, in_combat?: fights?}
    end

    near = unit.(1, @stalker, 2.0, true)
    far = unit.(2, @stalker, 6.0, true)
    howler = unit.(3, @howler, 9.0, true)
    at = {0.0, 0.0, 0.0}

    assert HeightenedSecurity.target(at, [near, far, howler]).guid == 3
    assert HeightenedSecurity.target(at, [far, near]).guid == 1
    assert HeightenedSecurity.target(at, [far, near, unit.(3, @howler, 25.0, true)]).guid == 1
    assert HeightenedSecurity.target(at, [unit.(1, @stalker, 2.0, false)]) == nil
  end

  describe "in Ellevar" do
    setup do
      id = 74_980 + System.unique_integer([:positive])
      MemoryStore.reset(id)
      on_exit(fn -> MemoryStore.reset(id) end)

      zone =
        start_zone(
          world_id: @ellevar,
          instance_id: 874_980 + System.unique_integer([:positive]),
          load_timeout: 240_000,
          scripts: [{:map, @ellevar, HeightenedSecurity, nil}]
        )

      {:ok, id: id, zone: zone}
    end

    defp on_quest(id, objectives \\ [0, 0]) do
      MemoryStore.save_quest(id, %{
        id: @quest,
        state: 1,
        flags: 2,
        objectives: objectives,
        reset: nil
      })
    end

    defp defender(zone, id, conn \\ nil) do
      enter(zone, conn || connection(),
        id: id,
        position: @at,
        character: [level: 7, race: 1, faction_id: 166],
        health: 5_000_000,
        luck: false
      )
    end

    defp quest(id), do: MemoryStore.dump(id).quests[@quest]

    defp attackers(zone) do
      for creature <- [@stalker, @howler],
          c <- creatures_of(zone, creature, @turret_at, 60.0),
          c.ai.state != :dead,
          do: c
    end

    defp turret(zone) do
      [turret] = creatures_of(zone, @turret, @turret_at, 1.0)
      turret.entity.guid
    end

    # The press, and the client's answer to the spell's window of two timed presses: started, done (or `answer`).
    defp activate(zone, player, turret, answer \\ 1) do
      Instance.activate_unit(zone, player, turret, :cast, 1)
      <<cast::little-32, _::binary>> = await_spell_start([34_282])
      Instance.client_side_interaction(zone, player, cast, 3)
      Instance.client_side_interaction(zone, player, cast, answer)
    end

    test "an activated turret brings three, who attack the player, and it shoots at them", %{
      id: id,
      zone: zone
    } do
      on_quest(id)
      conn = connection()
      player = defender(zone, id, conn)
      turret = turret(zone)
      BezgelorWorld.CreatureViewers.add(turret, conn)

      ClientGate.assert_offered(zone, player, Instance.get_creature(zone, turret))
      activate(zone, player, turret)
      assert eventually(fn -> length(attackers(zone)) == 3 end, 8_000)
      assert hd(quest(id).objectives) > 0

      assert Enum.sort(Enum.map(attackers(zone), & &1.entity.creature_id)) == [
               @howler,
               @stalker,
               @stalker
             ]

      assert eventually(
               fn -> Enum.all?(attackers(zone), &(&1.ai.target_guid == player)) end,
               2_000
             )

      # On the ground.
      for %{spawn_position: {x, y, z}} <- attackers(zone),
          do: assert_in_delta(y, Terrain.height_at(@ellevar, x, z), 0.5)

      # Nobody else hurts them: the Howler loses a shot's health, and the Stalkers none.
      await_spell_start([23_121], 6_000)
      # Its shots are seen, as it stays before the player.
      assert conn in BezgelorWorld.CreatureViewers.viewers(turret)
      hurt = fn -> Enum.filter(attackers(zone), &(&1.entity.health < &1.entity.max_health)) end
      assert eventually(fn -> hurt.() != [] end, 2_000)
      assert [%{entity: %{creature_id: @howler} = howler}] = hurt.()
      assert howler.max_health - howler.health == HeightenedSecurity.shot_damage()
    end

    test "a kill by the turret counts for the player", %{id: id, zone: zone} do
      on_quest(id)
      player = defender(zone, id)
      activate(zone, player, turret(zone))
      assert eventually(fn -> length(attackers(zone)) == 3 end, 8_000)
      assert Enum.at(quest(id).objectives, 1) == 0

      [howler] = Enum.filter(attackers(zone), &(&1.entity.creature_id == @howler))

      :ok =
        Instance.update_creature(
          zone,
          howler.entity.guid,
          &put_in(&1, [:entity, Access.key!(:health)], 50)
        )

      assert eventually(fn -> length(attackers(zone)) == 2 end, 8_000)
      assert eventually(fn -> Enum.at(quest(id).objectives, 1) > 0 end, 2_000)
    end

    test "the use that does the quest brings them too", %{id: id, zone: zone} do
      {:ok, info} = Info.get(@quest)
      [turrets, kills] = Enum.map(info.objectives, &Info.max_progress/1)
      on_quest(id, [turrets - 1, kills])
      player = defender(zone, id)
      activate(zone, player, turret(zone))
      assert eventually(fn -> length(attackers(zone)) == 3 end, 8_000)
      assert quest(id).state == 2
    end

    test "a used turret answers its user again once the quest is dropped", %{id: id, zone: zone} do
      on_quest(id)
      player = defender(zone, id)
      turret = turret(zone)
      activate(zone, player, turret)
      assert eventually(fn -> length(attackers(zone)) == 3 end, 8_000)
      assert_receive {:sent, :server_unit_in_use, <<^turret::little-32, 1, _::binary>>, :ok}
      # (in combat: its guns stay up between two shots)
      assert_receive {:sent, :server_unit_entered_combat, <<^turret::little-32, 1, _::binary>>,
                      :ok}

      :ok =
        trigger(zone, "HeightenedSecurity", :on_quest_state_change, [
          %{guid: player},
          @quest,
          nil,
          1
        ])

      assert_receive {:sent, :server_unit_in_use, <<^turret::little-32, 0, _::binary>>, :ok},
                     2_000

      assert_receive {:sent, :server_unit_entered_combat, <<^turret::little-32, 0, _::binary>>,
                      :ok},
                     2_000
    end

    test "a player who is not on the quest brings nobody", %{id: id, zone: zone} do
      player = defender(zone, id)
      Instance.activate_unit(zone, player, turret(zone), :cast, 1)
      Process.sleep(3_000)
      assert attackers(zone) == []
    end

    test "a missed press brings nobody", %{id: id, zone: zone} do
      on_quest(id)
      player = defender(zone, id)
      activate(zone, player, turret(zone), 0)
      Process.sleep(3_000)
      assert attackers(zone) == []
      assert quest(id).objectives == [0, 0]
    end

    test "attackers whom nobody fights go", %{id: id, zone: zone} do
      on_quest(id)
      player = defender(zone, id)
      turret = turret(zone)
      activate(zone, player, turret)
      assert eventually(fn -> length(attackers(zone)) == 3 end, 8_000)

      Instance.remove_entity(zone, player)
      assert eventually(fn -> Enum.all?(attackers(zone), &(&1.ai.state != :combat)) end, 10_000)
      :ok = trigger(zone, "HeightenedSecurity", :on_timer, [{:idle, turret, player}, nil])
      assert eventually(fn -> attackers(zone) == [] end, 3_000)
    end

    test "every turret's attackers come from level ground", %{zone: zone} do
      turrets = creatures_of(zone, @turret, {-2450.0, -789.0, -3774.0}, 90.0)
      assert length(turrets) == 8

      steep =
        for %{entity: %{position: {x, y, z} = at}} <- turrets,
            quarter <- 0..7,
            angle = quarter * :math.pi() / 4,
            place =
              HeightenedSecurity.places(at, {x + :math.cos(angle), y, z + :math.sin(angle)})
              |> Enum.at(1),
            {px, _, pz} = place,
            drop = Terrain.height_at(@ellevar, px, pz) - y,
            abs(drop) > 5.0,
            do: {at, quarter, drop}

      assert steep == []
    end
  end
end
