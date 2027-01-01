defmodule BezgelorWorld.Quest.Asteroid3C48TripTest do
  @moduledoc """
  GitHub #4882: "Asteroid 3C48" (6433 Exile, 6443 Dominion, Farside) sends the player to Corporal Garen or Private Tafu
  "to go to Asteroid 3C48", and using them did nothing. Their activate spell (1817) is Activate only, so the trip is an
  entry of `objective_teleports.json`. Both stand on the asteroid too, and lead back from there.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.Teleport
  alias BezgelorWorld.ObjectiveTeleports
  alias BezgelorWorld.Quest.{Info, MemoryStore}
  alias BezgelorWorld.Zone.Instance

  # Every test loads the world, which can take long on a loaded machine.
  @moduletag timeout: 300_000

  @world 1421
  @asteroid 1473
  @arrival 20_861
  @enter_zone 17

  # {name, creature, quest, faction, its marker at the landing, the landing's zone, where it stands on the asteroid}
  @soldiers [
    {"Corporal Garen", 29_951, 6433, 167, 36_132, 1491, {9890.0, -759.62, -5835.0}},
    {"Private Tafu", 29_953, 6443, 166, 36_133, 1490, {9857.0, -759.19, -5844.0}}
  ]

  setup do
    id = 76_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    {:ok, id: id}
  end

  defp marker(id) do
    {:ok, %{position: position}} = Teleport.world_location(id)
    position
  end

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) ** 2 + (y1 - y2) ** 2 + (z1 - z2) ** 2)

  defp hold(id, quest, state, objectives),
    do:
      MemoryStore.save_quest(id, %{
        id: quest,
        state: state,
        flags: 2,
        objectives: objectives,
        reset: nil
      })

  # The player stands 2 m beside the soldier and presses them, as the client does: ClientActivateUnitCast.
  defp press(id, creature, faction, {x, y, z}) do
    zone =
      start_zone(
        world_id: @world,
        instance_id: 860_000 + System.unique_integer([:positive]),
        load_timeout: 240_000
      )

    at = {x + 1.4, y, z - 1.4}

    guid =
      enter(zone, connection(),
        id: id,
        position: at,
        character: [level: 33, faction_id: faction],
        health: 1_000_000
      )

    collect_packets(200)

    assert [soldier] = creatures_of(zone, creature, at, 10.0)
    Instance.activate_unit(zone, guid, soldier.entity.guid, :cast, 1)
  end

  for {name, creature, quest, faction, marker, landing, there} <- @soldiers do
    test "#{name} takes a player on the quest to the asteroid, once", %{id: id} do
      hold(id, unquote(quest), 1, [0, 0])
      press(id, unquote(creature), unquote(faction), marker(unquote(marker)))

      assert_receive {:teleport_to, to}, 8_000
      assert to.world_id == @world
      assert to.position == marker(@arrival)
      refute_receive {:teleport_to, _}, 1_000
    end

    for {log, state, objectives} <- [{"open", 1, [1, 0]}, {"handed in", 3, [1, 1]}] do
      test "#{name} on the asteroid takes the player back to the landing, the quest #{log}", %{
        id: id
      } do
        hold(id, unquote(quest), unquote(state), unquote(objectives))
        press(id, unquote(creature), unquote(faction), unquote(Macro.escape(there)))

        assert_receive {:teleport_to, to}, 8_000
        assert to.world_id == @world
        assert to.world_zone == unquote(landing)
        assert distance(to.position, marker(unquote(marker))) < 5.0
      end
    end

    test "#{name} takes nobody who does not have the quest", %{id: id} do
      press(id, unquote(creature), unquote(faction), marker(unquote(marker)))
      refute_receive {:teleport_to, _}, 3_000
    end

    test "the arrival of #{name}'s trip is in the zone the quest's first step asks for" do
      assert {:ok, info} = Info.get(unquote(quest))
      assert %{type: @enter_zone, data: @asteroid} = hd(info.objectives)
      log = %{quests: %{unquote(quest) => %{state: 1, objectives: [0, 0]}}}

      assert %{to: %{world_zone: @asteroid}} =
               ObjectiveTeleports.exit_unit(unquote(creature), log)
    end
  end

  test "an entry without a way back leads to the same place from everywhere" do
    log = %{quests: %{5263 => %{state: 1, objectives: [0, 0, 0, 0, 0, 0]}}}
    entry = ObjectiveTeleports.exit_unit(21_688, log)
    assert ObjectiveTeleports.for_place(entry, entry.to.position) == entry
  end
end
