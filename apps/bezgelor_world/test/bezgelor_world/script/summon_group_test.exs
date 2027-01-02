defmodule BezgelorWorld.SummonGroupTest.Spawner do
  @moduledoc false
  use BezgelorWorld.Script

  @impl true
  def on_signal(:spawn, {creature_id, position}, _ctx),
    do: [{:spawn, creature_id, position, level: 40, faction: 978}]

  def on_signal(:start, {key, module}, _ctx), do: [{:start_script, key, module, nil}]

  def on_signal(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.SummonGroupTest.Started do
  @moduledoc false
  use BezgelorWorld.Script
end

defmodule BezgelorWorld.SummonGroupTest do
  @moduledoc """
  "Summon Group" (Spell4 69692, 69715, 69716; GitHub #3128, #3354): "Gives all members of your group the option to teleport to
  your current location. ... Cooldown is reduced if nobody uses the teleport." The cast did nothing to the group. Each
  member on the map now gets the client's window (Spell4 69685); a yes brings them to the caster, and nobody's yes
  leaves the caster the minute of Spell4 69697.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Group.{Core, Manager}
  alias BezgelorWorld.Instances
  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Scripts.SummonGroup
  alias BezgelorWorld.SummonGroupTest.{Spawner, Started}
  alias BezgelorWorld.Zone.ScriptHooks

  # Tier 3: a cast of 10 s, a cooldown of 30 minutes.
  @summon 69_716
  @question 69_685
  @cooldown_reset 69_697

  @caster 7_731
  @member 7_732
  @other_member 7_733
  @stranger 7_734

  # The Sanctuary of the Swordmaiden.
  @sanctuary 1271

  @place {40.0, 0.0, 12.0}
  @started 3
  @yes 1
  @no 0

  setup do
    test = self()
    online([@caster, @member, @other_member, @stranger])
    {:ok, _} = Manager.form_group([@caster, @member, @other_member], @caster)

    zone = start_zone(scripts: [{:spell, [@summon], SummonGroup, nil}])
    {:ok, zone: zone, conn: connection(test)}
  end

  # An instance of the dungeon with the ability's script, and where its players arrive.
  defp sanctuary do
    zone =
      start_zone(
        world_id: @sanctuary,
        instance_id: 810_000 + System.unique_integer([:positive]),
        scripts: [{:spell, [@summon], SummonGroup, nil}, {:map, :all, Spawner, nil}]
      )

    start = BezgelorData.Instances.start(BezgelorData.Instances.for_world(@sanctuary))
    {zone, start.position}
  end

  # The characters are online for the groups until the test ends.
  defp online(cids) do
    # The group's own packets go to a process that reads none of them.
    sink = spawn_link(fn -> Process.sleep(:infinity) end)

    for cid <- cids do
      Manager.player_online(cid, %{
        name: "Summon#{cid}",
        faction: 167,
        race: 1,
        class: 1,
        sex: 0,
        level: 50,
        path: 2,
        guid: player_guid(cid),
        connection: sink,
        world_id: 426,
        world_zone_id: 647,
        instance_id: 1,
        position: {0.0, 0.0, 0.0},
        health: 1000,
        health_max: 1000
      })
    end

    on_exit(fn ->
      for cid <- cids do
        if id = Manager.group_id(cid), do: Manager.leave_group(cid, id)
        Manager.player_offline(cid)
      end

      Manager.sync()
    end)
  end

  defp stand(zone, conn, cid, position),
    do: enter(zone, conn, id: cid, position: position, character: %{level: 50})

  defp caster_state(zone, guid) do
    {world_id, instance_id} = zone
    :sys.get_state(Instance.via_tuple(world_id, instance_id)).player_info[guid].caster
  end

  defp in_combat?({world_id, instance_id}, guid) do
    MapSet.member?(
      :sys.get_state(Instance.via_tuple(world_id, instance_id)).players_in_combat,
      guid
    )
  end

  # The server's id of the player's open window, or nil.
  defp window(zone, guid) do
    Enum.find_value(caster_state(zone, guid).pending, fn {cast_id, cast} ->
      match?(%{csi: :waiting, spell4: %{id: @question}}, cast) && cast_id
    end)
  end

  defp await_window(zone, guid, timeout \\ 3_000) do
    cast_id = eventually(fn -> window(zone, guid) end, timeout)
    assert cast_id, "no window for #{guid}: #{inspect(actions(zone))}"
    cast_id
  end

  defp answer(zone, guid, cast_id, answer) do
    Instance.client_side_interaction(zone, guid, cast_id, @started)
    Instance.client_side_interaction(zone, guid, cast_id, answer)
  end

  # What is left of the ability's cooldown, in ms.
  defp cooldown(zone, guid) do
    case caster_state(zone, guid).cooldowns[@summon] do
      nil -> 0
      until -> until - System.monotonic_time(:millisecond)
    end
  end

  defp cast(zone, guid) do
    Instance.cast_spell(zone, guid, %{spell4_id: @summon, target_id: guid, user_initiated: false})
  end

  defp done(zone, guid), do: trigger(zone, "SummonGroup", :on_cast, [guid, @summon, []])

  defp asked(zone), do: for({_, {:apply_aura, guid, @question}} <- actions(zone), do: guid)
  defp resets(zone), do: for({_, {:apply_aura, guid, @cooldown_reset}} <- actions(zone), do: guid)

  defp teleports(zone),
    do: for({_, {:teleport, guid, to}} <- actions(zone), do: {guid, to.position})

  test "every rank of the ability has the script, and the members have the window's 30 s to answer" do
    for spell4_id <- [69_692, 69_715, 69_716],
        do: assert({SummonGroup, nil} in Registry.lookup(:spell, spell4_id))

    # ClientSideInteraction 1077, and the server's grace.
    assert SummonGroup.answer_ms() == 32_000
  end

  @tag timeout: 120_000
  test "a cast asks the group's members on the map, and a yes brings that member to the caster",
       %{
         zone: zone,
         conn: conn
       } do
    caster = stand(zone, conn, @caster, @place)
    member = stand(zone, conn, @member, {300.0, 0.0, 0.0})
    other = stand(zone, conn, @other_member, {-300.0, 0.0, 0.0})
    stranger = stand(zone, conn, @stranger, {41.0, 0.0, 12.0})

    cast(zone, caster)
    cast_id = await_window(zone, member, 20_000)
    other_id = await_window(zone, other)
    assert window(zone, caster) == nil
    assert window(zone, stranger) == nil
    assert Enum.sort(asked(zone)) == Enum.sort([member, other])

    {world_id, _} = zone
    answer(zone, member, cast_id, @yes)
    assert_receive {:teleport_to, %{world_id: ^world_id, position: @place}}, 3_000

    # The other's no: the teleport was used, so the cooldown stays as it is.
    answer(zone, other, other_id, @no)
    assert eventually(fn -> script_state(zone, "SummonGroup") == %{} end, 3_000)
    assert teleports(zone) == [{member, @place}]
    assert resets(zone) == []
    assert cooldown(zone, caster) > 1_700_000

    collect_packets(200)
    assert script_errors(zone) == []
  end

  @tag timeout: 120_000
  test "when every member says no the cooldown drops to a minute", %{zone: zone, conn: conn} do
    caster = stand(zone, conn, @caster, @place)
    member = stand(zone, conn, @member, {300.0, 0.0, 0.0})

    cast(zone, caster)
    cast_id = await_window(zone, member, 20_000)
    assert cooldown(zone, caster) > 1_700_000

    answer(zone, member, cast_id, @no)

    assert eventually(fn -> cooldown(zone, caster) in 1..60_000 end, 3_000),
           "#{cooldown(zone, caster)} ms left"

    assert teleports(zone) == []
    refute_received {:teleport_to, _}
    assert script_errors(zone) == []
  end

  test "without an answer the summon ends with the window's time, and a late yes does nothing", %{
    zone: zone,
    conn: conn
  } do
    caster = stand(zone, conn, @caster, @place)
    member = stand(zone, conn, @member, {300.0, 0.0, 0.0})

    done(zone, caster)
    cast_id = await_window(zone, member)
    assert resets(zone) == []

    trigger(zone, "SummonGroup", :on_timer, [{:answers, caster}, nil])
    assert eventually(fn -> resets(zone) == [caster] end, 3_000)

    answer(zone, member, cast_id, @yes)
    assert eventually(fn -> window(zone, member) == nil end, 3_000)
    assert teleports(zone) == []
    assert script_errors(zone) == []
  end

  @tag timeout: 120_000
  test "a caster whose group is not on the map has the short cooldown at once", %{
    zone: zone,
    conn: conn
  } do
    caster = stand(zone, conn, @caster, @place)
    stand(zone, conn, @stranger, {41.0, 0.0, 12.0})

    # The whole cast: its own 30 minutes start with it, and the minute has to come after them.
    cast(zone, caster)
    assert eventually(fn -> resets(zone) == [caster] end, 20_000)

    assert eventually(fn -> cooldown(zone, caster) in 1..60_000 end, 3_000),
           "#{cooldown(zone, caster)} ms left"

    assert asked(zone) == []
    assert script_errors(zone) == []
  end

  test "a raid of twenty: all nineteen others are asked, and each one's yes brings them", %{
    zone: zone,
    conn: conn
  } do
    others = [@member, @other_member | Enum.to_list(7_741..7_757)]
    online(others -- [@member, @other_member])
    group = Manager.group_id(@caster)
    Manager.request(:set_flags, [@caster, group, Core.flag(:raid)])
    for cid <- others, do: Manager.add_to_group(group, cid)
    assert Manager.raid?(group)
    assert length(Manager.members(@caster)) == 20

    caster = stand(zone, conn, @caster, @place)

    members =
      for {cid, i} <- Enum.with_index(others),
          do: stand(zone, conn, cid, {300.0 + i, 0.0, 0.0})

    done(zone, caster)
    windows = for member <- members, do: {member, await_window(zone, member)}
    assert Enum.sort(asked(zone)) == Enum.sort(members)

    for {member, cast_id} <- windows, do: answer(zone, member, cast_id, @yes)
    assert eventually(fn -> script_state(zone, "SummonGroup") == %{} end, 3_000)
    assert Enum.sort(teleports(zone)) == Enum.sort(for member <- members, do: {member, @place})
    assert resets(zone) == []
    assert script_errors(zone) == []
  end

  # GitHub #3354: the report comes from the Sanctuary of the Swordmaiden. The press is the player's own, so the
  # ability's conditions on the map and on combat are asked.
  @tag timeout: 120_000
  test "in a dungeon the player's own press asks the group, and the yes stays in the group's instance",
       %{conn: conn} do
    {{_, instance_id} = zone, {x, y, z} = place} = sanctuary()

    caster = stand(zone, conn, @caster, place)
    member = stand(zone, conn, @member, {x + 5.0, y, z})

    Instance.cast_spell(zone, caster, %{
      spell4_id: @summon,
      target_id: caster,
      user_initiated: true
    })

    cast_id = await_window(zone, member, 20_000)
    answer(zone, member, cast_id, @yes)
    assert_receive {:teleport_to, %{world_id: @sanctuary, position: ^place} = to}, 3_000

    # What the member's connection makes of it (`Instances.destination/2`).
    session = %{character_id: @member, world_id: @sanctuary, instance_id: instance_id}

    assert {:ok, %{instance_id: ^instance_id, position: ^place}} =
             Instances.destination(session, to)

    assert script_errors(zone) == []
  end

  test "a member whose window is not open is not waited for", %{zone: zone, conn: conn} do
    caster = stand(zone, conn, @caster, @place)
    member = stand(zone, conn, @member, {300.0, 0.0, 0.0})
    other = stand(zone, conn, @other_member, {-300.0, 0.0, 0.0})

    done(zone, caster)
    await_window(zone, member)
    cast_id = await_window(zone, other)
    Instance.leave(zone, member)

    trigger(zone, "SummonGroup", :on_timer, [{:opened, caster}, nil])
    assert %{^caster => %{asked: [^other]}} = script_state(zone, "SummonGroup")
    assert resets(zone) == []

    # The other's no is the last answer.
    answer(zone, other, cast_id, @no)
    assert eventually(fn -> resets(zone) == [caster] end, 3_000)
    assert script_errors(zone) == []
  end

  # A script started on demand is a map script with a key of its own, whose second element is no module. An answer
  # anywhere in its zone ended the zone's process, and everybody in it was disconnected.
  for {what, key} <- [
        {"a path's holdout", {:path_holdout, 1328}},
        {"a quest's holdout", {:quest_holdout, 10_251}},
        {"a holdout's attacker", {:creature, 501, Started}}
      ] do
    test "an answer is heard, and the zone goes on, while #{what} runs there", %{conn: conn} do
      zone =
        start_zone(scripts: [{:spell, [@summon], SummonGroup, nil}, {:map, :all, Spawner, nil}])

      {world_id, instance_id} = zone
      pid = GenServer.whereis(Instance.via_tuple(world_id, instance_id))
      ref = Process.monitor(pid)

      caster = stand(zone, conn, @caster, @place)
      member = stand(zone, conn, @member, {300.0, 0.0, 0.0})
      Instance.scripts(zone, {:signal_maps, :start, {unquote(Macro.escape(key)), Started}})
      assert ScriptHooks.running?(:sys.get_state(pid), unquote(Macro.escape(key)))

      done(zone, caster)
      answer(zone, member, await_window(zone, member), @no)

      refute_receive {:DOWN, ^ref, :process, _, _}, 500
      assert eventually(fn -> resets(zone) == [caster] end, 3_000)
      assert script_errors(zone) == []
    end
  end

  test "a member who has left the group in the meantime is not brought along", %{
    zone: zone,
    conn: conn
  } do
    caster = stand(zone, conn, @caster, @place)
    member = stand(zone, conn, @member, {300.0, 0.0, 0.0})

    done(zone, caster)
    cast_id = await_window(zone, member)
    Manager.leave_group(@member, Manager.group_id(@member))
    Manager.sync()

    answer(zone, member, cast_id, @yes)
    assert eventually(fn -> resets(zone) == [caster] end, 3_000)
    assert teleports(zone) == []
    assert script_errors(zone) == []
  end

  # One member is asked, `meanwhile` happens to it, and its yes moves nobody: nobody used the teleport, so the caster has
  # the short cooldown.
  defp refuse_yes(zone, conn, meanwhile) do
    caster = stand(zone, conn, @caster, @place)
    member = stand(zone, conn, @member, {300.0, 0.0, 0.0})

    done(zone, caster)
    cast_id = await_window(zone, member)
    meanwhile.(member)
    answer(zone, member, cast_id, @yes)
    # A death closes the window: the script hears that yes all the same.
    trigger(zone, "SummonGroup", :on_interaction_answer, [member, @question, :succeeded])

    assert eventually(fn -> resets(zone) == [caster] end, 3_000)
    assert teleports(zone) == []
    refute_received {:teleport_to, _}
    assert script_state(zone, "SummonGroup") == %{}
    assert script_errors(zone) == []
  end

  test "a yes given in combat moves nobody", %{zone: zone, conn: conn} do
    fight = fn member ->
      {:ok, creature} = Instance.spawn_creature(zone, 1, {301.0, 0.0, 0.0})
      Instance.creature_enter_combat(zone, creature, member)
      assert eventually(fn -> in_combat?(zone, member) end, 3_000)
    end

    refuse_yes(zone, conn, fight)
  end

  test "a caster in combat when the cast ends asks nobody and has the short cooldown", %{
    zone: zone,
    conn: conn
  } do
    caster = stand(zone, conn, @caster, @place)
    member = stand(zone, conn, @member, {300.0, 0.0, 0.0})
    {:ok, creature} = Instance.spawn_creature(zone, 1, {42.0, 0.0, 12.0})
    Instance.creature_enter_combat(zone, creature, caster)
    assert eventually(fn -> in_combat?(zone, caster) end, 3_000)

    done(zone, caster)
    assert eventually(fn -> resets(zone) == [caster] end, 3_000)
    assert asked(zone) == []
    assert window(zone, member) == nil
    assert script_state(zone, "SummonGroup") == %{}
    assert script_errors(zone) == []
  end

  # Deadringer Shallaos, the Sanctuary's first boss, and one of the zealots before her.
  for {what, creature_id, comes?} <- [
        {"while a boss of the instance fights moves nobody", 28_600, false},
        {"while only an ordinary creature fights brings the member", 28_580, true}
      ] do
    test "a yes given #{what}", %{conn: conn} do
      {zone, {x, y, z} = place} = sanctuary()

      caster = stand(zone, conn, @caster, place)
      member = stand(zone, conn, @member, {x + 5.0, y, z})
      far = {x, y, z + 400.0}

      fighter =
        enter(zone, conn,
          id: @stranger,
          position: far,
          health: 100_000_000,
          character: %{level: 50}
        )

      done(zone, caster)
      cast_id = await_window(zone, member)
      Instance.scripts(zone, {:signal_maps, :spawn, {unquote(creature_id), far}})

      creature =
        eventually(
          fn -> List.first(creatures_of(zone, unquote(creature_id), far, 5.0)) end,
          3_000
        )

      assert creature, "it did not spawn: #{inspect(script_errors(zone))}"
      Instance.creature_enter_combat(zone, creature.entity.guid, fighter)
      assert eventually(fn -> in_combat?(zone, fighter) end, 3_000)
      answer(zone, member, cast_id, @yes)

      assert eventually(fn -> script_state(zone, "SummonGroup") == %{} end, 3_000)
      refute in_combat?(zone, member)
      assert teleports(zone) == if(unquote(comes?), do: [{member, place}], else: [])
      assert resets(zone) == if(unquote(comes?), do: [], else: [caster])
      assert script_errors(zone) == []
    end
  end

  test "a yes from a member on a taxi moves nobody", %{zone: zone, conn: conn} do
    vehicle = BezgelorWorld.Taxi.vehicle(elem(zone, 0))
    board = fn member -> assert {:ok, _taxi} = Instance.board_taxi(zone, member, vehicle) end
    refuse_yes(zone, conn, board)
  end

  test "a yes from a member who has died moves nobody", %{zone: zone, conn: conn} do
    die = fn member -> assert {:ok, :killed} = Instance.death_admin(zone, member, :kill) end
    refuse_yes(zone, conn, die)
  end

  test "when the caster is gone, a member still in the group comes and one who has left it does not",
       %{zone: zone, conn: conn} do
    caster = stand(zone, conn, @caster, @place)
    member = stand(zone, conn, @member, {300.0, 0.0, 0.0})
    other = stand(zone, conn, @other_member, {-300.0, 0.0, 0.0})

    done(zone, caster)
    member_window = await_window(zone, member)
    other_window = await_window(zone, other)
    Instance.leave(zone, caster)
    Manager.leave_group(@other_member, Manager.group_id(@other_member))
    Manager.sync()

    answer(zone, other, other_window, @yes)
    answer(zone, member, member_window, @yes)
    assert_receive {:teleport_to, %{position: @place}}, 3_000
    assert eventually(fn -> script_state(zone, "SummonGroup") == %{} end, 3_000)
    assert teleports(zone) == [{member, @place}]
    assert script_errors(zone) == []
  end

  test "a member asked by a second caster, of another rank, no longer answers the first", %{
    conn: conn
  } do
    [first_rank, second_rank] = [69_692, @summon]
    zone = start_zone(scripts: [{:spell, [first_rank, second_rank], SummonGroup, nil}])
    second_place = {-300.0, 0.0, 0.0}
    first = stand(zone, conn, @caster, @place)
    second = stand(zone, conn, @other_member, second_place)
    member = stand(zone, conn, @member, {300.0, 0.0, 0.0})

    cast = fn guid, spell4_id ->
      Instance.scripts(
        zone,
        {:trigger, {:spell, spell4_id, SummonGroup}, :on_cast, [guid, spell4_id, []]}
      )
    end

    cast.(first, first_rank)
    await_window(zone, member)
    second_window = await_window(zone, second)

    # A death closes the window, and nobody has answered it.
    assert {:ok, :killed} = Instance.death_admin(zone, member, :kill)
    assert eventually(fn -> window(zone, member) == nil end, 3_000)
    assert {:ok, :revived} = Instance.death_admin(zone, member, :revive)

    cast.(second, second_rank)
    cast_id = await_window(zone, member)
    answer(zone, member, cast_id, @yes)
    assert eventually(fn -> teleports(zone) == [{member, second_place}] end, 3_000)

    # The first caster waits for the second alone, whose no leaves the short cooldown.
    assert resets(zone) == []
    answer(zone, second, second_window, @no)
    assert eventually(fn -> resets(zone) == [first] end, 3_000)
    assert teleports(zone) == [{member, second_place}]
    assert script_errors(zone) == []
  end
end
