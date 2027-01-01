defmodule BezgelorWorld.Quest.ExplosiveMammodinTest do
  @moduledoc """
  "Explosive Mammodin" (Quest2 5444, Deradune; GitHub #1215, report 1440): "Speak with Engineer Biba at Spearclaw
  Post to take control of a mammodin" (QuestObjective 8008) counted the talk and gave no mammodin. The client has
  it (`BezgelorWorld.Scripts.ExplosiveMammodin`): the vehicle 25121, its bar 201 with "Trigger Explosives" 30450,
  and the blast 31490 on the poachers of "Kill Poachers in Bloodfire Savannah" (8010, 7).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Store
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Scripts.ExplosiveMammodin
  alias BezgelorWorld.Zone.{Mounts, VehicleSeats}

  @quest 5444
  @biba 10_749
  @mammodin 25_121
  @standing 23_212
  @trigger 30_450
  @bar 201
  # The captured Engineer Biba, and beside him.
  @biba_at {-5446.0, -966.0, -1087.0}
  @by_biba {-5448.0, -966.0, -1088.5}
  # Amid the captured poachers 9633, 9634, 15756 and 23427 of the savannah, 45 m from the step's marker.
  @camp {-5292.0, -945.0, -1268.0}

  setup do
    id = 76_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    zone =
      start_zone(
        world_id: 22,
        instance_id: 876_000 + System.unique_integer([:positive]),
        load_timeout: 60_000,
        scripts: [
          {:map, :all, ExplosiveMammodin, nil},
          {:spell, [@trigger], ExplosiveMammodin.Trigger, nil}
        ]
      )

    {:ok, id: id, zone: zone}
  end

  test "the client's mammodin: one pilot seat, one button" do
    assert %{unit_vehicle_id: 352, seats: %{0 => 1}} = VehicleSeats.vehicle(@mammodin)
    assert {:ok, %{displayInfo: display}} = Store.get_mount_creature(@mammodin)
    assert display > 0
    assert {_, @trigger} = Store.action_bar_shortcut(@bar, 0)
    assert Store.action_bar_shortcut(@bar, 1) == nil
    # "Piloting Mammodin - Player Aggro & Damage Immune" (77134)
    assert Mounts.aggro_immune?(%{creature_id: @mammodin})

    for id <- [9_633, 9_634, 15_756, 23_427, 23_588, 23_589, 29_639, 61_532],
        do: assert(ExplosiveMammodin.poacher?(id), "poacher #{id}")

    # The savannah's own mammodin, and Biba.
    for id <- [15_600, 61_490, @biba], do: refute(ExplosiveMammodin.poacher?(id), "#{id}")
  end

  test "the talk with Biba seats the player on a mammodin with its bar", %{id: id, zone: zone} do
    guid = at(zone, id, [0, 0, 0], @by_biba)
    talk(zone, guid)

    assert eventually(fn -> riding(zone, guid) == @mammodin end, 3_000)
    assert Enum.at(objectives(id), 0) == 1
    assert bar(3_000) == {0, @bar}
    assert script_errors(zone) == []
  end

  test "no mammodin without the quest, or with the poachers done", %{id: id, zone: zone} do
    guid = at(zone, id, [1, 7, 0], @by_biba)
    talk(zone, guid)
    Process.sleep(1_000)
    assert riding(zone, guid) == nil

    other = id + 1_000_000
    MemoryStore.reset(other)
    on_exit(fn -> MemoryStore.reset(other) end)
    guid = enter(zone, connection(), id: other, position: @by_biba, character: character())
    talk(zone, guid)
    Process.sleep(1_000)
    assert riding(zone, guid) == nil
  end

  test "the button blows the mammodin up: the poachers around it count, nobody else is hurt", %{
    id: id,
    zone: zone
  } do
    guid = at(zone, id, [0, 0, 0], @by_biba)
    talk(zone, guid)
    assert eventually(fn -> riding(zone, guid) == @mammodin end, 3_000)

    Instance.player_moved(zone, guid, @camp, nil)
    # (the two who stand by the fire; one on patrol may walk in or out)
    near = for e <- poachers(zone, @camp, 12.0), e.creature_id in [9_633, 9_634], do: e.guid
    assert length(near) >= 2
    others = bystanders(zone, @camp, 20.0)

    assert press(zone, guid) == :cast
    # The pilot is off, the mammodin stands there, and nothing has happened yet.
    assert eventually(fn -> riding(zone, guid) == nil end, 2_000)
    assert eventually(fn -> creatures_of(zone, @standing, @camp, 10.0) != [] end, 1_000)
    assert Enum.at(objectives(id), 1) == 0

    assert eventually(fn -> Enum.at(objectives(id), 1) >= length(near) end, 5_000),
           inspect({objectives(id), length(near)})

    living = for e <- living(zone, @camp, 40.0), do: e.guid
    assert near -- living == near, "the poachers by the mammodin are dead"

    assert eventually(fn -> creatures_of(zone, @standing, @camp, 10.0) == [] end, 3_000)
    assert bystanders(zone, @camp, 20.0) == others
    assert script_errors(zone) == []
  end

  test "the mammodin that blows up is turned as its pilot rode", %{id: id, zone: zone} do
    guid = at(zone, id, [0, 0, 0], @by_biba)
    talk(zone, guid)
    assert eventually(fn -> riding(zone, guid) == @mammodin end, 3_000)

    Instance.player_moved(zone, guid, @camp, {1.2, 0.0, 0.0})
    assert press(zone, guid) == :cast
    assert eventually(fn -> creatures_of(zone, @standing, @camp, 10.0) != [] end, 3_000)

    [mammodin] = creatures_of(zone, @standing, @camp, 10.0)
    assert_in_delta elem(mammodin.entity.rotation, 0), 1.2, 0.001
  end

  test "the button off a mammodin does nothing", %{id: id, zone: zone} do
    guid = at(zone, id, [1, 0, 0], @camp)

    Instance.cast_spell(zone, guid, %{spell4_id: @trigger, target_id: guid, client_cast_id: 5})
    Process.sleep(3_500)
    assert Enum.at(objectives(id), 1) == 0
    assert creatures_of(zone, @standing, @camp, 10.0) == []
  end

  test "giving the quest up takes the mammodin", %{id: id, zone: zone} do
    guid = at(zone, id, [0, 0, 0], @by_biba)
    talk(zone, guid)
    assert eventually(fn -> riding(zone, guid) == @mammodin end, 3_000)
    Instance.quest_abandon(zone, guid, @quest)
    assert eventually(fn -> riding(zone, guid) == nil end, 3_000)
  end

  test "a pilot who dies is off the mammodin, and stays off when they are back", %{
    id: id,
    zone: zone
  } do
    guid = at(zone, id, [0, 0, 0], @by_biba)
    talk(zone, guid)
    assert eventually(fn -> riding(zone, guid) == @mammodin end, 3_000)

    assert {:ok, :killed} = Instance.death_admin(zone, guid, :kill)
    assert eventually(fn -> riding(zone, guid) == nil end, 3_000)
    assert {:ok, _} = Instance.death_admin(zone, guid, :revive)
    Process.sleep(1_000)
    assert riding(zone, guid) == nil
    assert press(zone, guid) == :none
    assert objectives(id) == [1, 0, 0]
    assert script_errors(zone) == []
  end

  test "a pilot who leaves the game comes back on foot", %{
    id: id,
    zone: zone
  } do
    guid = at(zone, id, [0, 0, 0], @by_biba)
    talk(zone, guid)
    assert eventually(fn -> riding(zone, guid) == @mammodin end, 3_000)
    assert eventually(fn -> Enum.at(objectives(id), 0) == 1 end, 3_000)

    {:ok, _} = Instance.leave(zone, guid)
    ^guid = enter(zone, connection(), id: id, position: @by_biba, character: character())
    Process.sleep(1_000)
    assert riding(zone, guid) == nil
    assert objectives(id) == [1, 0, 0]
    assert script_errors(zone) == []
  end

  # -- helpers -------------------------------------------------------------------------------------

  defp character, do: [level: 7, faction_id: 166, race: 13]

  defp at(zone, id, progress, position) do
    MemoryStore.save_quest(id, %{id: @quest, state: 1, flags: 2, objectives: progress, reset: nil})

    guid =
      enter(zone, connection(),
        id: id,
        position: position,
        character: character(),
        health: 1_000_000
      )

    Instance.player_moved(zone, guid, position, nil)
    guid
  end

  defp talk(zone, guid) do
    [biba] = creatures_of(zone, @biba, @biba_at, 10.0)
    Instance.entity_interact(zone, guid, biba.entity.guid)
  end

  # The vehicle bar's button (ClientGameCommand).
  defp press(zone, guid) do
    Instance.bar_button(zone, guid, %{
      set: 0,
      index: 0,
      target: 0,
      position: nil,
      client_cast_id: System.unique_integer([:positive])
    })
  end

  defp riding(zone, guid), do: get_in(state(zone).player_info, [guid, :mount, :creature_id])

  defp living(zone, at, range) do
    for {_, c} <- state(zone).zone_creatures.creatures,
        c.ai.state != :dead,
        distance(c.entity.position, at) <= range,
        do: c.entity
  end

  defp poachers(zone, at, range),
    do: Enum.filter(living(zone, at, range), &ExplosiveMammodin.poacher?(&1.creature_id))

  defp bystanders(zone, at, range) do
    for e <- living(zone, at, range),
        not ExplosiveMammodin.poacher?(e.creature_id),
        e.creature_id != @standing,
        into: %{},
        do: {e.guid, e.health}
  end

  defp state({w, i}), do: :sys.get_state(Instance.via_tuple(w, i), 30_000)

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) ** 2 + (y1 - y2) ** 2 + (z1 - z2) ** 2)

  defp objectives(id),
    do: (id |> MemoryStore.dump() |> get_in([:quests, @quest]) || %{})[:objectives]

  # The next bar shown, {ShortcutSet slot, ActionBarShortcutSet} (a bar taken away is set 0), or nil.
  defp bar(timeout) do
    receive do
      {:sent, :server_show_action_bar, data, _} ->
        {:ok, slot, r} = data |> PacketReader.new() |> PacketReader.read_bits(4)
        {:ok, set, _} = PacketReader.read_bits(r, 14)
        if set == 0, do: bar(timeout), else: {slot, set}
    after
      timeout -> nil
    end
  end
end
