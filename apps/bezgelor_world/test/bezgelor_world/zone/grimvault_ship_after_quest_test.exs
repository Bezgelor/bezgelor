defmodule BezgelorWorld.Zone.GrimvaultShipAfterQuestTest do
  @moduledoc """
  Each capital has two ships to Grimvault at one place: the client shows Thayd's 67488 and Illium's 67493 until
  "Endemic Eradication" (8052 Exile, 7662 Dominion) is achieved, and 70078 and 70079 from then on. The capture has
  only the first of each, so a player past the quest had no ship to Grimvault. The later ships stand where the
  earlier ones do (`designed_scenery.json`) and go to the faction's first hub (`transport_ships.json`).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Store
  alias BezgelorWorld.Instances
  alias BezgelorWorld.Quest.{MemoryStore, QuestLog}
  alias BezgelorWorld.Zone.VisibilityGates

  @moduletag timeout: 300_000

  @grimvault 1061

  # {capital, its world, faction, quest, ship before, ship after, where they stand, landing, ship home, its spaceport zone}
  @capitals [
    {"Thayd", 51, 167, 8052, 67_488, 70_078, {4085.641, -803.212, -2313.927}, 44_999, 70_405,
     2548},
    {"Illium", 22, 166, 7662, 67_493, 70_079, {-3618.704, -878.0894, -631.0012}, 44_957, 70_404,
     2193}
  ]

  setup do
    id = 74_200 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    {:ok, id: id}
  end

  for {name, world, faction, quest, before, later, at, landing, home, spaceport} <- @capitals do
    test "#{name}: one ship to Grimvault shows in every state of quest #{quest}" do
      quest = unquote(quest)

      gates =
        for ship <- [unquote(before), unquote(later)], do: {ship, VisibilityGates.gate(ship)}

      assert Enum.all?(gates, fn {_ship, gate} -> is_integer(gate) end)

      shown = fn log -> for {ship, gate} <- gates, VisibilityGates.shown?(gate, log), do: ship end

      held =
        &QuestLog.new([
          %{id: quest, state: QuestLog.state(&1), flags: 2, objectives: [], reset: nil}
        ])

      assert shown.(QuestLog.new([])) == [unquote(before)]
      assert shown.(held.(:accepted)) == [unquote(before)]
      assert shown.(held.(:achieved)) == [unquote(later)]
      assert shown.(held.(:completed)) == [unquote(later)]
    end

    test "#{name}: the ship stays in view when quest #{quest} is achieved", %{id: id} do
      at = unquote(Macro.escape(at))
      zone = zone(unquote(world))
      guid = player(zone, id, at, unquote(faction))

      assert in_view(zone, guid, at) == [unquote(before)]

      {:ok, _} = Instance.quest_command(zone, guid, {:add, unquote(quest)})
      assert in_view(zone, guid, at) == [unquote(before)]

      {:ok, _} = Instance.quest_command(zone, guid, {:complete, unquote(quest)})
      assert eventually(fn -> in_view(zone, guid, at) == [unquote(later)] end, 5_000)
    end

    test "#{name}: a player who finished quest #{quest} long ago goes to Grimvault and back", %{
      id: id
    } do
      # As the database gives a finished quest at login.
      MemoryStore.save_quest(id, %{
        id: unquote(quest),
        state: 3,
        flags: 0,
        objectives: [],
        reset: nil
      })

      at = unquote(Macro.escape(at))
      zone = zone(unquote(world))
      guid = player(zone, id, at, unquote(faction))
      assert in_view(zone, guid, at) == [unquote(later)]
      click(zone, guid, unquote(later), at)

      assert {:ok, %{direction: :travel, to: to}} = Instances.portal(unquote(later))
      {:ok, marker} = Store.get_world_location(unquote(landing))
      assert to.world_id == @grimvault
      assert_near(to.position, {marker.position0, marker.position1, marker.position2}, 0.01)

      # The way back: the ship home stands at the hub and has no quest condition.
      hub = zone(@grimvault)
      assert [ship] = creatures_of(hub, unquote(home), to.position, 120.0)
      there = ship.entity.position
      back = player(hub, id, there, unquote(faction))
      refute MapSet.member?(Instance.hidden_units(hub, back), ship.entity.guid)
      click(hub, back, unquote(home), there)

      assert {:ok,
              %{direction: :travel, to: %{world_id: unquote(world), zone_id: unquote(spaceport)}}} =
               Instances.portal(unquote(home))
    end
  end

  defp zone(world),
    do: start_zone(world_id: world, instance_id: 868_000 + System.unique_integer([:positive]))

  defp player(zone, id, at, faction),
    do:
      enter(zone, connection(),
        id: id,
        position: at,
        character: [level: 50, faction_id: faction],
        health: 100_000
      )

  # The ships to Grimvault at the place that the player sees.
  defp in_view(zone, guid, at) do
    hidden = Instance.hidden_units(zone, guid)

    for ship <- [67_488, 67_493, 70_078, 70_079],
        unit <- creatures_of(zone, ship, at, 5.0),
        not MapSet.member?(hidden, unit.entity.guid),
        do: ship
  end

  # The click: the activate spell is a yes/no prompt, answered yes as the client's window would; the zone then hands
  # the unit to the connection, which moves the player to the portal's place.
  defp click(zone, guid, creature, at) do
    collect_packets(200)
    assert [unit | _] = creatures_of(zone, creature, at, 5.0)
    ship = unit.entity.guid
    Instance.activate_unit(zone, guid, ship, :cast, 1)

    receive do
      {:sent, :server_spell_start, <<cast_id::little-32, _::binary>>, _} ->
        Instance.client_side_interaction(zone, guid, cast_id, 3)
        Instance.client_side_interaction(zone, guid, cast_id, 1)
    after
      2_000 -> flunk("no spell start for ship #{creature}")
    end

    assert_receive {:connection_message, {:use_portal, ^ship}}, 8_000
  end

  defp assert_near({x1, y1, z1}, {x2, y2, z2}, within) do
    assert :math.sqrt((x1 - x2) ** 2 + (y1 - y2) ** 2 + (z1 - z2) ** 2) <= within
  end
end
