defmodule BezgelorWorld.Quest.LoppWeddingTest do
  @moduledoc """
  "A Shiny Wedding at Last" (5547, Whitevale) ends with the wedding: the relic on the altar starts the scene
  (`BezgelorWorld.Cinematic.LoppWedding`), and its end does the step "Observe Dawa and Kamala exchange vows"
  (`BezgelorWorld.Scripts.LoppWedding`). Before, the step was a click on Dak-Buun and nothing was to be seen.
  """
  use BezgelorWorld.ScriptCase, async: false

  @moduletag timeout: 300_000

  alias BezgelorData.Store
  alias BezgelorWorld.Cinematic.LoppWedding, as: Scene
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Scripts.LoppWedding
  alias BezgelorWorld.Zone.Instance

  @quest 5547
  @altar 24_373
  @dak_buun 24_377
  @altar_at {3603.281, -936.545, -552.387}
  @ended 3
  @patience 15_000

  test "the script is bound to its map, and the scene's length and lines are the client's" do
    assert {LoppWedding, nil} in Registry.lookup(:map, 51)
    assert LoppWedding.hold_ms() > Scene.duration_ms()

    {:ok, quest} = Store.get(:quests, @quest)
    assert [quest[:objective0], quest[:objective01], quest[:objective02]] == [8212, 8327, 8328]
  end

  describe "at the altar" do
    setup do
      id = 98_000 + 10 * System.unique_integer([:positive])
      ids = [id, id + 1, id + 2]
      Enum.each(ids, &MemoryStore.reset/1)
      on_exit(fn -> Enum.each(ids, &MemoryStore.reset/1) end)

      zone =
        start_zone(
          world_id: 51,
          instance_id: 890_000 + System.unique_integer([:positive]),
          scripts: [{:map, :all, LoppWedding, nil}],
          load_timeout: 240_000
        )

      {:ok, ids: ids, zone: zone}
    end

    test "the relic starts the wedding, and its end does the step", %{
      ids: [first, second, third],
      zone: zone
    } do
      # One who watches to the end, or skips: the client says "ended" either way.
      guid = guest(zone, first, [1, 0, 0])
      lay_relic(zone, guid)
      assert_action(zone, {:cinematic, ^guid, Scene}, @patience)
      assert objectives(first) == [1, 1, 0], "the step waits for the scene"
      Instance.cinematic_state(zone, guid, @ended)
      assert eventually(fn -> objectives(first) == [1, 1, 1] end, @patience)
      # (once)
      Instance.cinematic_state(zone, guid, @ended)
      _ = Instance.info(zone)
      assert objectives(first) == [1, 1, 1]

      # A client that never says so: the clock does it.
      guid = guest(zone, second, [1, 0, 0])
      lay_relic(zone, guid)
      assert_action(zone, {:timer, {:wed, ^guid}, _, _}, @patience)
      trigger(zone, "LoppWedding", :on_timer, [{:wed, guid}, nil])
      assert eventually(fn -> objectives(second) == [1, 1, 1] end, @patience)

      # The relic already lay there (they left during the scene): a talk with Dak-Buun does it, without a wedding.
      refute Registry.owned_objective?(8328), "no talk would count"
      guid = guest(zone, third, [1, 1, 0])
      [dak_buun] = creatures_of(zone, @dak_buun, @altar_at, 10.0)
      Instance.entity_interact(zone, guid, dak_buun.entity.guid)
      assert eventually(fn -> objectives(third) == [1, 1, 1] end, @patience)
      refute Enum.any?(actions(zone), &match?({_, {:cinematic, ^guid, _}}, &1))
      assert script_errors(zone) == []
    end

    test "who drops the quest during the scene, or leaves, gets nothing later", %{
      ids: [first, second, _],
      zone: zone
    } do
      guid = guest(zone, first, [1, 0, 0])
      lay_relic(zone, guid)
      assert_action(zone, {:cinematic, ^guid, Scene}, @patience)
      {:ok, _} = Instance.quest_command(zone, guid, {:abandon, @quest})
      assert eventually(fn -> watching(zone) == MapSet.new() end, @patience)

      guid = guest(zone, second, [1, 0, 0])
      lay_relic(zone, guid)
      assert eventually(fn -> MapSet.member?(watching(zone), guid) end, @patience)
      Instance.remove_entity(zone, guid)
      assert eventually(fn -> watching(zone) == MapSet.new() end, @patience)
      assert objectives(second) == [1, 1, 0]
      assert script_errors(zone) == []
    end
  end

  defp guest(zone, id, objectives) do
    MemoryStore.save_quest(id, %{
      id: @quest,
      state: 1,
      flags: 2,
      objectives: objectives,
      reset: nil
    })

    guid =
      enter(zone, connection(),
        id: id,
        position: @altar_at,
        character: [level: 27, faction_id: 167],
        health: 5_000
      )

    Instance.player_moved(zone, guid, @altar_at, nil)
    _ = Instance.info(zone)
    guid
  end

  defp lay_relic(zone, guid) do
    [altar] = creatures_of(zone, @altar, @altar_at, 3.0)
    Instance.activate_unit(zone, guid, altar.entity.guid, :cast)
  end

  defp watching(zone), do: script_state(zone, "LoppWedding")
  defp objectives(id), do: MemoryStore.dump(id).quests[@quest].objectives
end
