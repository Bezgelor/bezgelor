defmodule BezgelorWorld.Scripts.VeggingOutTest do
  @moduledoc """
  "Vegging Out" (6665): the Veggie Disguise (Spell4 34861) the shroom gives has no duration, so the player stayed a
  sprout after the quest. It ends when the quest is handed in or abandoned, with the client's own spell for it (53224,
  "Veggie Disguise Remove Visuals"), and the player is sent its own look (`BezgelorWorld.Scripts.VeggingOut`).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.PacketReader
  alias BezgelorProtocol.Packets.World.ServerEntityVisualUpdate
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Scripts.VeggingOut

  @quest 6665
  @shroom 30_920
  @disguise 34_861
  @remove_visuals 53_224
  @sprout 30_453

  setup do
    id = 74_200 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    {:ok, id: id}
  end

  # A player with the quest in `state`, who communed with the shroom.
  defp disguised(id, state, objectives) do
    MemoryStore.save_quest(id, %{
      id: @quest,
      state: state,
      flags: 2,
      objectives: objectives,
      reset: nil
    })

    # (no `scripts:` list: the quest's own binding in the registry is part of what is tested)
    zone = start_zone(scripts: nil)
    guid = enter(zone, connection(), id: id, character: [level: 8, faction_id: 167, class: 1])
    {:ok, shroom} = Instance.spawn_creature(zone, 1, {0.0, 0.0, 0.0})

    :ok =
      Instance.update_creature(zone, shroom, fn creature ->
        %{creature | entity: %{creature.entity | creature_id: @shroom, faction: 219}}
        |> Map.put(:spawn_def, %{entity_type: 10, faction1: 219, faction2: 219})
      end)

    Instance.activate_unit(zone, guid, shroom, :cast, 1)
    # The shroom's spell takes 5 s to cast.
    assert eventually(fn -> disguise(zone, guid) != nil end, 10_000),
           "the shroom gave no disguise"

    assert %{remaining_ms: nil} = disguise(zone, guid)

    assert Enum.any?(looks(guid, 300), &(&1.creature_id == @sprout)),
           "the sprout's look was not sent"

    {zone, guid}
  end

  defp disguise(zone, guid),
    do: Enum.find(Instance.spell_state(zone, guid).auras, &(&1.spell4_id == @disguise))

  # The looks of the player sent within `ms`, in order.
  defp looks(guid, ms) do
    for {:server_entity_visual_update, data} <- collect_packets(ms),
        {:ok, update, _} = ServerEntityVisualUpdate.read(PacketReader.new(data)),
        update.unit_id == guid,
        do: update
  end

  defp assert_own_look_back(zone, guid) do
    assert eventually(fn -> disguise(zone, guid) == nil end, 3_000),
           "the player is still a sprout"

    assert_action(zone, {:visual, ^guid, @remove_visuals})
    assert %{creature_id: 0, display_info: 0} = List.last(looks(guid, 500))
  end

  test "handing the quest in takes the disguise off", %{id: id} do
    {zone, guid} = disguised(id, 2, [1, 1, 6, 1])

    # (the completion itself, without its giver in range)
    assert {:ok, _} = Instance.quest_command(zone, guid, {:finish, @quest})

    assert_own_look_back(zone, guid)
    assert %{state: 3} = get_in(MemoryStore.dump(id), [:quests, @quest])
  end

  test "abandoning the quest takes the disguise off", %{id: id} do
    {zone, guid} = disguised(id, 1, [1, 0, 0, 0])

    Instance.quest_abandon(zone, guid, @quest)

    assert_own_look_back(zone, guid)
  end

  test "the disguise stays while the quest runs, and a player without it is shown nothing", %{
    id: id
  } do
    # Accepted, and achieved (the veggies are out of the stew, the walk back to the giver is left).
    player = %{guid: player_guid(id)}
    assert VeggingOut.on_quest_state_change(player, @quest, 1, nil, nil) == :ok
    assert VeggingOut.on_quest_state_change(player, @quest, 2, 1, nil) == :ok

    MemoryStore.save_quest(id, %{
      id: @quest,
      state: 1,
      flags: 2,
      objectives: [1, 0, 0, 0],
      reset: nil
    })

    zone = start_zone(scripts: nil)
    guid = enter(zone, connection(), id: id, character: [level: 8, faction_id: 167, class: 1])
    Instance.quest_abandon(zone, guid, @quest)

    # (a call delivers this quest: abandoned, it is Mentioned again)
    assert eventually(
             fn -> get_in(MemoryStore.dump(id), [:quests, @quest, :state]) == 5 end,
             3_000
           )

    refute Enum.any?(actions(zone), &match?({_, {:visual, _, @remove_visuals}}, &1))
  end
end
