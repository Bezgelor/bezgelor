defmodule BezgelorWorld.Quest.ArboretumCheckInTest do
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.ClientGate
  alias BezgelorWorld.Quest.{ClientActivation, MemoryStore}

  @refuge {-515.9, -905.2, -3312.3}
  @myala 27_730

  test "Myala thanks the player once when the check-in achieves The Arboretum" do
    id = System.unique_integer([:positive])
    zone = start_zone(world_id: 990, instance_id: id, scripts: nil)
    [queen] = creatures_of(zone, @myala, @refuge, 6.0)
    speaker = queen.entity.guid

    # The first three steps are done. Only TalkTo 15808 remains.
    progress = [1, 8, 1, 0]
    assert {:talk_to, 8804} in ClientActivation.dialog(@myala, %{8804 => {1, progress}})
    on_exit(fn -> MemoryStore.reset(id) end)
    MemoryStore.save_quest(id, %{id: 8804, state: 1, flags: 2, objectives: progress, reset: nil})

    player = enter(zone, connection(), id: id, position: @refuge, character: [race: 4])
    ClientGate.assert_offered(zone, player, queen)
    assert lines(zone, player) == []

    Instance.entity_interact(zone, player, speaker)
    replies = lines(zone, player)
    assert %{state: 2, objectives: [1, 8, 1, 1]} = MemoryStore.dump(id).quests[8804]
    assert replies == [{speaker, 426_910}]

    Instance.entity_interact(zone, player, speaker)
    assert lines(zone, player) == []
  end

  defp lines(zone, player) do
    for {:server_story_text_unit, <<text::little-32, 0::40, unit::little-32, _::binary>>} <-
          packets_so_far(zone, player),
        do: {unit, text}
  end
end
