defmodule BezgelorWorld.Zone.CrashedShipPodsTest do
  @moduledoc """
  "Freedom" (Exile 8097, Dominion 7683): somebody comes out of an opened cryo pod
  (`BezgelorWorld.Scripts.CrashedShipPods`).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Store
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.CrashedShipPods

  # The middle of the Widowmaker's cryo hall.
  @hall {1906.0, -1535.0, -4075.0}

  for {%{quest: quest} = ship, faction, at} <-
        Enum.zip([CrashedShipPods.ships(), [167, 166], [{1906.0, -1535.0, -4075.0}, {1406.0, -1535.0, -4075.0}]]) do
    test "#{quest}: opened pods let out freed people and enemies, each at its own pod" do
      ship = unquote(Macro.escape(ship))
      at = unquote(Macro.escape(at))
      id = 77_300 + System.unique_integer([:positive])
      MemoryStore.reset(id)
      on_exit(fn -> MemoryStore.reset(id) end)
      MemoryStore.save_quest(id, %{id: ship.quest, state: 1, flags: 2, objectives: [0, 0], reset: nil})

      zone =
        start_zone(
          world_id: 1061,
          instance_id: 867_000 + System.unique_integer([:positive]),
          scripts: [{:map, 1061, CrashedShipPods, nil}]
        )

      guid =
        enter(zone, connection(),
          id: id,
          position: at,
          character: [level: 48, faction_id: unquote(faction), race: 1]
        )

      # Entry recalculates health from the level. Keep the opener alive through
      # nearby attacks while all fifteen pods open and their occupants engage.
      :ok = Instance.update_entity(zone, guid, &%{&1 | health: 5_000_000, max_health: 5_000_000})
      assert {:ok, %{max_health: 5_000_000}} = Instance.get_entity(zone, guid)

      freed = Enum.map(ship.freed, &elem(&1, 0))
      who = freed ++ ship.corrupted
      before = who_guids(zone, who, at)
      new = fn -> for u <- people(zone, who, at), u.entity.guid not in before, do: u end

      pods = creatures_of(zone, ship.upright, at, 80.0) ++ creatures_of(zone, ship.lying, at, 80.0)
      assert length(pods) == 15

      for pod <- pods do
        Instance.player_relocated(zone, guid, pod.entity.position, nil)
        Instance.activate_unit(zone, guid, pod.entity.guid, :plain)
      end

      assert eventually(fn -> length(new.()) == 15 end, 15_000)

      # (4.5 m before an upright pod, 3.6 m from a lying one.)
      for unit <- new.() do
        assert Enum.any?(pods, &(Context.distance(&1.entity.position, unit.spawn_position) < 6.0))
      end

      corrupted = for u <- new.(), u.entity.creature_id in ship.corrupted, do: u.entity.guid
      attackers = fn -> for u <- new.(), Map.has_key?(u.ai.threat_table, guid), do: u.entity.guid end
      assert corrupted == [] or eventually(fn -> attackers.() != [] end, 5_000)
      assert {:ok, %{health: health}} = Instance.get_entity(zone, guid)
      assert health > 0

      # The freed ones go, the enemies stay.
      assert eventually(fn -> Enum.sort(Enum.map(new.(), & &1.entity.guid)) == Enum.sort(corrupted) end, 20_000)
    end
  end

  test "a pod answers a player once, and again after a dropped quest" do
    {zone, guid, id} = widowmaker([0, 0])
    MemoryStore.save_quest(id, %{id: 8096, state: 3, flags: 0, objectives: [1, 6, 1, 0], reset: nil})
    pod = upright(zone)
    out = came_out(zone)
    Instance.player_relocated(zone, guid, pod.entity.position, nil)

    Instance.activate_unit(zone, guid, pod.entity.guid, :plain)
    assert eventually(fn -> length(out.()) == 1 end, 8_000)
    [first] = out.()
    Instance.activate_unit(zone, guid, pod.entity.guid, :plain)
    Process.sleep(5_500)
    assert out.() -- [first] == []

    # Dropped: who came out goes, and the pod is the player's again.
    Instance.quest_abandon(zone, guid, 8097)
    assert eventually(fn -> out.() == [] end, 5_000)
    assert script_state(zone, "CrashedShipPods") == %{}
    {:ok, _} = Instance.quest_command(zone, guid, {:add, 8097})
    Instance.activate_unit(zone, guid, pod.entity.guid, :plain)
    assert eventually(fn -> length(out.() -- [first]) == 1 end, 8_000)
  end

  test "two players at one pod get somebody each" do
    {zone, first, _} = widowmaker([0, 0])
    {second, _} = player(zone, [0, 0])
    pod = upright(zone)
    out = came_out(zone)

    for guid <- [first, second] do
      Instance.player_relocated(zone, guid, pod.entity.position, nil)
      Instance.activate_unit(zone, guid, pod.entity.guid, :plain)
    end

    assert eventually(fn -> length(out.()) == 2 end, 8_000)
  end

  test "an enemy nobody fights goes after its minute" do
    {zone, guid, _} = widowmaker([0, 0])
    name = "CrashedShipPods"
    out = came_out(zone)
    pod = upright(zone)
    # (Pressed until an enemy comes: one in two, each pod once.)
    pods = creatures_of(zone, pod.entity.creature_id, @hall, 80.0)
    corrupted = hd(CrashedShipPods.ships() |> Enum.filter(&(&1.quest == 8097))).corrupted

    for p <- pods do
      Instance.player_relocated(zone, guid, p.entity.position, nil)
      Instance.activate_unit(zone, guid, p.entity.guid, :plain)
    end

    assert eventually(fn -> length(out.()) == length(pods) end, 10_000)
    enemies = fn -> for u <- people(zone, corrupted, @hall), u.entity.guid in out.(), do: u end

    uses = Map.values(script_state(zone, name))

    if enemies.() != [] do
      # In a fight it stays; with the player gone it is back at rest, and goes.
      fire = fn -> for use <- uses, do: trigger(zone, name, :on_timer, [{:idle, use}, {:from_pod, use}]) end
      Instance.leave(zone, guid)
      assert eventually(fn -> fire.() && enemies.() == [] end, 60_000)
    end
  end

  test "a pod of an open quest stays before the player who used it, and goes once out of range" do
    {zone, guid, _} = widowmaker([0, 0])
    pod = upright(zone)
    unit = pod.entity.guid
    Instance.player_relocated(zone, guid, pod.entity.position, nil)
    Instance.activate_unit(zone, guid, unit)
    # Gone at once, the closed prop of the map would show in its place.
    assert_receive {:connection_message, {:hide_creature_later, ^unit}}, 10_000
    refute_received {:connection_message, {:hide_creature, ^unit}}
  end

  test "the last pod stays open before the player too, and its line comes over the Datachron" do
    # (The kills are done: the use of the fifteenth pod achieves the quest before the script hears of it.)
    {zone, guid, id} = widowmaker([14, 1000])
    pod = upright(zone)
    unit = pod.entity.guid
    out = came_out(zone)
    Instance.player_relocated(zone, guid, pod.entity.position, nil)
    # Used as the client does, by the pod's own spell.
    Instance.activate_unit(zone, guid, unit)

    # (ChatChannelType 23 is the packet's first 14 bits.)
    <<23, 0, _::binary>> = await_packet(:server_chat, 10_000)
    assert eventually(fn -> MemoryStore.dump(id).quests[8097].state == 2 end, 5_000)
    assert eventually(fn -> length(out.()) == 1 end, 8_000)
    # The quest is achieved: the client draws the pod open by its own row, so it is not taken from the view at all.
    refute_received {:connection_message, {:hide_creature, ^unit}}
    refute MapSet.member?(Instance.hidden_units(zone, guid), unit)
  end

  test "everybody who can come out, and every line, is in the client's tables" do
    for ship <- CrashedShipPods.ships(), {creature, lines} <- ship.freed ++ Enum.map(ship.corrupted, &{&1, []}) do
      assert {:ok, _} = Store.get_creature_full(creature)
      for line <- lines, do: assert(is_binary(BezgelorData.Names.text(line)))
    end
  end

  defp widowmaker(objectives) do
    zone =
      start_zone(
        world_id: 1061,
        instance_id: 867_000 + System.unique_integer([:positive]),
        scripts: [{:map, 1061, CrashedShipPods, nil}]
      )

    {guid, id} = player(zone, objectives)
    {zone, guid, id}
  end

  defp player(zone, objectives) do
    id = 77_300 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    MemoryStore.save_quest(id, %{id: 8097, state: 1, flags: 2, objectives: objectives, checklist: %{}, reset: nil})

    guid =
      enter(zone, connection(),
        id: id,
        position: @hall,
        character: [level: 48, faction_id: 167, race: 1]
      )

    # (the entry sets the health of the level, which those who come out of the pods take in a few blows)
    :ok = Instance.update_entity(zone, guid, &%{&1 | health: 5_000_000, max_health: 5_000_000})

    {guid, id}
  end

  defp upright(zone), do: hd(creatures_of(zone, 58_526, @hall, 80.0))

  # The ids of everybody who has come out of a pod since this was called and is there now.
  defp came_out(zone) do
    [ship] = Enum.filter(CrashedShipPods.ships(), &(&1.quest == 8097))
    who = Enum.map(ship.freed, &elem(&1, 0)) ++ ship.corrupted
    before = who_guids(zone, who, @hall)
    fn -> who_guids(zone, who, @hall) -- before end
  end

  defp who_guids(zone, who, at), do: for(u <- people(zone, who, at), do: u.entity.guid)
  defp people(zone, who, at), do: Enum.flat_map(who, &creatures_of(zone, &1, at, 80.0))
end
