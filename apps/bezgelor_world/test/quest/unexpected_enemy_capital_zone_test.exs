defmodule BezgelorWorld.Quest.UnexpectedEnemyCapitalZoneTest do
  @moduledoc """
  "An Unexpected Enemy" (9069 Dominion, 9070 Exile) played from the capital (GitHub 1156): in the real Illium and
  Thayd the player speaks with the contact at the map marker, which does the first step; "Enter Grimvault" has the
  same marker and is done there too; the quest is then ready to hand in, to a receiver at its marker in Grimvault,
  where the capital's transport ship goes.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Store
  alias BezgelorWorld.Quest.{MemoryStore, Relations}
  alias BezgelorWorld.TransportShips
  alias BezgelorWorld.Zone.Creatures

  @moduletag timeout: 180_000

  @grimvault 1061
  # quest, capital, contact and its marker there, faction, hand-in {receiver, marker}, the capital's ship
  @cases [
    {9069, 22, 53_238, 41_874, 166, {37_861, 41_890}, 67_493},
    {9070, 51, 53_237, 41_875, 167, {40_147, 41_891}, 67_488}
  ]

  for {quest, capital, contact, marker, faction, hand_in, ship} <- @cases do
    test "quest #{quest}: the contact in world #{capital} does the first two steps, and Grimvault is next" do
      quest = unquote(quest)
      capital = unquote(capital)
      id = 64_500 + System.unique_integer([:positive])
      MemoryStore.reset(id)
      on_exit(fn -> MemoryStore.reset(id) end)

      MemoryStore.save_quest(id, %{
        id: quest,
        state: 1,
        flags: 2,
        objectives: [0, 0, 0],
        reset: nil
      })

      zone =
        start_zone(world_id: capital, instance_id: 862_000 + System.unique_integer([:positive]))

      assert [%{entity: %{guid: unit, position: at}}] =
               creatures_of(zone, unquote(contact), place(unquote(marker)), 6.0)

      guid =
        enter(zone, connection(),
          id: id,
          position: at,
          character: [faction_id: unquote(faction), class: 1, level: 46],
          health: 100_000
        )

      Instance.entity_interact(zone, guid, unit)
      assert eventually(fn -> match?([1 | _], held(id, quest).objectives) end, 5_000), "the talk"

      # A step counts a place only when the player moves (standing still is no move).
      {x, y, z} = at
      Instance.player_moved(zone, guid, {x + 1.0, y, z}, nil)

      assert eventually(
               fn -> match?(%{state: 2, objectives: [1, 1 | _]}, held(id, quest)) end,
               5_000
             ),
             "Enter Grimvault: #{inspect(held(id, quest))}"

      # What the map shows next: the hand-in in Grimvault, with its receiver there, and the ship that goes there.
      {receiver, receiver_marker} = unquote(Macro.escape(hand_in))
      assert receiver in Relations.receivers(quest)
      {rx, _, rz} = place(receiver_marker)
      {:ok, defs, _designed} = Creatures.world_spawn_defs(@grimvault)

      assert Enum.any?(defs, fn d ->
               [dx, _, dz] = d.position

               d.creature_id == receiver and
                 :math.sqrt((dx - rx) * (dx - rx) + (dz - rz) * (dz - rz)) < 3.0
             end)

      assert %{to: %{world_id: @grimvault}} = TransportShips.get(unquote(ship))
      assert [_ | _] = creatures_of(zone, unquote(ship), at, 1_000.0)
    end
  end

  defp place(marker) do
    {:ok, m} = Store.get_world_location(marker)
    {m.position0, m.position1, m.position2}
  end

  defp held(id, quest), do: id |> MemoryStore.dump() |> get_in([:quests, quest])
end
