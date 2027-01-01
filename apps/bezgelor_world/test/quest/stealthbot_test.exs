defmodule BezgelorWorld.Quest.StealthbotTest do
  @moduledoc """
  "Bot's Eye View" (Quest2 5393, Whitevale, Dominion; GitHub #1377) on the world's own spawns (world 51): the Stealthbot
  Controller in Camp Virtue gives the bot, its bar scans the Truthbound, stuns a Sentinel and gives the bot up. A bot
  that is lost leaves the counts and the controller gives another one; kills count as they did.

  Objectives: 8020 "Use the Stealthbot Controller" (index 0), 7985 the five Truthbound (index 1), 7906 the place the
  Initiates are taken (index 2).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.{MemoryStore, Relations, RemoteProbes}
  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Zone.{CreatureCombat, Mounts}

  @moduletag timeout: 300_000

  @quest 5393
  @controller 23_022
  @bot 22_527
  @sentinel 23_519
  @cultists 2365
  @connect 29_499
  @bio_scan 29_509
  @stun_gun 30_412
  @self_destruct 29_693
  @scanned 29_809
  @bar 189

  # WorldLocation2 16641, the controller; the Encampment's middle; 16345, the last step's place.
  @camp {2185.88, -982.59, 139.87}
  @encampment {2500.0, -1020.0, 130.0}
  @goal {2529.92, -998.99, 136.8}

  # One zone for the module: world 51 takes a while to load. A test takes cultists that no test before it used
  # (`cultists/2`).
  setup_all do
    scripts =
      for {type, ids} <- [creature: [@controller], quest: [@quest], spell: [@connect, @bio_scan, @self_destruct]],
          id <- ids,
          {module, args} <- Registry.lookup(type, id),
          do: {type, [id], module, args}

    zone =
      start_zone(
        world_id: 51,
        instance_id: 893_000 + System.unique_integer([:positive]),
        load_timeout: 240_000,
        scripts: scripts
      )

    {:ok, zone: zone}
  end

  test "the client's rows of the bot" do
    assert RemoteProbes.probe(@controller) == %{quest: @quest, vehicle: @bot}
    assert Mounts.vehicle_bar(%{creature_id: @bot}) == @bar
    assert Mounts.bar_spells(%{creature_id: @bot}) == [@bio_scan, @stun_gun, @self_destruct]
    refute Mounts.cast_dismounts?(%{creature_id: @bot})
    refute Mounts.damage_dismounts?(%{creature_id: @bot})
  end

  test "the controller gives the bot; scans count one each, and the walk to the Initiates ends the quest", %{zone: zone} do
    {id, guid} = in_bot(zone, [0, 0, 0])
    assert eventually(fn -> steps(id) == [1, 0, 0] end, 3_000)
    [first | others] = cultists(zone, 5)

    scan(zone, guid, first)
    assert eventually(fn -> steps(id) == [1, 1, 0] end, 3_000)
    assert eventually(fn -> marked?(zone, first) end, 2_000)

    # The one just scanned counts no second time.
    Process.sleep(3_100)
    scan(zone, guid, first)
    Process.sleep(1_000)
    assert steps(id) == [1, 1, 0]

    for {unit, n} <- Enum.with_index(others, 2) do
      Process.sleep(3_100)
      scan(zone, guid, unit)
      assert eventually(fn -> steps(id) == [1, n, 0] end, 3_000), "scan #{n}"
    end

    # The scans hurt nobody and start no fight.
    assert Enum.all?([first | others], &(unit(zone, &1).ai.state != :combat))

    drive(zone, guid, near(@goal, 30.0))
    drive(zone, guid, @goal)
    assert eventually(fn -> steps(id) == [1, 5, 1] end, 3_000)
    assert riding?(zone, guid)
    assert script_errors(zone) == []
  end

  test "a player without the quest gets no bot", %{zone: zone} do
    guid = enter_at_camp(zone, new_id())
    Instance.activate_unit(zone, guid, controller(zone), :cast, 1)
    Process.sleep(3_500)
    refute riding?(zone, guid)
  end

  test "a Sentinel sees the bot from 20 m and attacks; the Stun Gun holds it", %{zone: zone} do
    {_id, guid} = in_bot(zone, [1, 0, 0])
    %{entity: %{guid: sentinel, position: at}} = lone_sentinel(zone)

    # (past the 12 m a creature notices a player at)
    drive(zone, guid, near(at, 16.0))
    assert eventually(fn -> unit(zone, sentinel).ai.state == :combat end, 3_000)
    assert riding?(zone, guid)

    press(zone, guid, @stun_gun, sentinel)
    assert eventually(fn -> stunned?(zone, sentinel) end, 2_000)
    assert riding?(zone, guid)
  end

  test "Self-Destruct puts the player back beside the controller after 5 s, and it gives another bot", %{zone: zone} do
    {id, guid} = in_bot(zone, [1, 2, 0])
    drive(zone, guid, @encampment)
    press(zone, guid, @self_destruct, guid)
    Process.sleep(3_500)
    assert riding?(zone, guid)
    assert eventually(fn -> not riding?(zone, guid) end, 4_000)
    assert position(zone, guid) == near(@camp, 2.0)
    assert steps(id) == [1, 2, 0]

    connect(zone, guid)
    [unit] = cultists(zone, 1)
    scan(zone, guid, unit)
    assert eventually(fn -> steps(id) == [1, 3, 0] end, 3_000)
  end

  test "Self-Destruct of a bot that was left does nothing to the next one", %{zone: zone} do
    {_id, guid} = in_bot(zone, [1, 2, 0])
    press(zone, guid, @self_destruct, guid)
    Process.sleep(200)
    Instance.dismount(zone, guid)
    assert eventually(fn -> not riding?(zone, guid) end, 1_000)
    connect(zone, guid)
    %{guid: bot} = ride(zone, guid)
    Process.sleep(6_000)
    assert %{guid: ^bot} = ride(zone, guid)
  end

  test "abandoning the quest ends the connection", %{zone: zone} do
    {_id, guid} = in_bot(zone, [1, 3, 0])
    drive(zone, guid, @encampment)
    Instance.quest_abandon(zone, guid, @quest)
    assert eventually(fn -> not riding?(zone, guid) end, 3_000)
    assert position(zone, guid) == near(@camp, 2.0)
  end

  test "kills count as they did, without a bot", %{zone: zone} do
    id = new_id()
    save(id, [1, 0, 0])
    guid = enter_at_camp(zone, id)

    for {unit, n} <- Enum.with_index(cultists(zone, 2), 1) do
      drive(zone, guid, near(unit(zone, unit).entity.position, 2.5))
      damage(zone, unit, guid, unit(zone, unit).entity.health)
      assert eventually(fn -> steps(id) == [1, n, 0] end, 5_000), "kill #{n}"
    end
  end

  # -- helpers -----------------------------------------------------------------------------

  defp new_id do
    id = 81_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    id
  end

  defp save(id, objectives),
    do: MemoryStore.save_quest(id, %{id: @quest, state: 1, flags: 2, objectives: objectives, reset: nil})

  defp steps(id), do: get_in(MemoryStore.dump(id), [:quests, @quest, :objectives])

  defp enter_at_camp(zone, id) do
    guid =
      enter(zone, connection(),
        id: id,
        position: near(@camp, 2.0),
        character: [level: 25, faction_id: 166],
        health: 1_000_000,
        luck: false
      )

    collect_packets(200)
    guid
  end

  defp in_bot(zone, objectives) do
    id = new_id()
    save(id, objectives)
    guid = enter_at_camp(zone, id)
    connect(zone, guid)
    {id, guid}
  end

  defp connect(zone, guid) do
    Instance.activate_unit(zone, guid, controller(zone), :cast, System.unique_integer([:positive]))
    assert eventually(fn -> riding?(zone, guid) end, 6_000), "the controller gave no bot"
  end

  defp controller(zone) do
    [%{entity: %{guid: controller}}] = creatures_of(zone, @controller, @camp, 10.0)
    controller
  end

  # `n` living cultists that carry no mark, those farthest from the Sentinels (which patrol) first.
  defp cultists(zone, n) do
    sentinels = for c <- creatures_of(zone, @sentinel, @encampment), do: c.entity.position

    found =
      for c <- Instance.creatures_in_range(zone, @encampment, 500.0, true),
          @cultists in Relations.target_groups(c.entity.creature_id),
          c.entity.health > 0 and c.ai.state not in [:dead, :combat],
          clear = sentinels |> Enum.map(&distance(&1, c.entity.position)) |> Enum.min(),
          clear > 30.0,
          not marked?(zone, c.entity.guid),
          do: {-clear, c.entity.guid}

    assert length(found) >= n, "only #{length(found)} cultists left"
    for {_, guid} <- found |> Enum.sort() |> Enum.take(n), do: guid
  end

  # A living Sentinel with no other one within 45 m.
  defp lone_sentinel(zone) do
    all = creatures_of(zone, @sentinel, @encampment)

    Enum.find(all, fn one ->
      Enum.all?(all, &(&1.entity.guid == one.entity.guid or distance(&1.entity.position, one.entity.position) > 45.0))
    end) || flunk("no Sentinel stands alone")
  end

  defp scan(zone, guid, unit) do
    drive(zone, guid, near(unit(zone, unit).entity.position, 2.5))
    press(zone, guid, @bio_scan, unit)
  end

  defp press(zone, guid, spell4_id, target) do
    index = Enum.find_index([@bio_scan, @stun_gun, @self_destruct], &(&1 == spell4_id))
    button = %{set: 0, index: index, target: target, position: nil, client_cast_id: System.unique_integer([:positive])}
    Instance.bar_button(zone, guid, button)
  end

  defp drive(zone, guid, position) do
    Instance.player_moved(zone, guid, position, nil)
    _ = Instance.info(zone)
  end

  defp near({x, y, z}, dx), do: {x + dx, y, z}

  defp state({world, instance}), do: :sys.get_state(Instance.via_tuple(world, instance), 30_000)
  defp unit(zone, guid), do: state(zone).zone_creatures.creatures[guid]
  defp position(zone, guid), do: state(zone).entities[guid].position
  defp ride(zone, guid), do: get_in(state(zone).player_info, [guid, :mount])
  defp riding?(zone, guid), do: match?(%{creature_id: @bot}, ride(zone, guid))

  defp marked?(zone, guid) do
    now = System.monotonic_time(:millisecond)

    Enum.any?(unit(zone, guid)[:auras] || %{}, fn {_, aura} ->
      Map.get(aura, :spell4_id) == @scanned and not BezgelorWorld.Spell.Auras.expired?(aura, now)
    end)
  end

  defp stunned?(zone, guid), do: CreatureCombat.incapacitated?(unit(zone, guid), System.monotonic_time(:millisecond))

  defp distance({ax, ay, az}, {bx, by, bz}), do: :math.sqrt((ax - bx) ** 2 + (ay - by) ** 2 + (az - bz) ** 2)
end
