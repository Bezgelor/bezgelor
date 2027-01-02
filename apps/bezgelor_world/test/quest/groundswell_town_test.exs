defmodule BezgelorWorld.Quest.GroundswellTownTest do
  @moduledoc """
  Reports 1214, 1773, 1957 and 1982: "the enemies do not appear in the village" / "the mobs dont spawn in
  town to kill, and the mobs outside town dont count". Tempest Refuge (quest 4753, step 6591) is "Kill
  Groundswell Operatives, Medics, and Sappers in Tempest Refuge": a kill of 6 from TargetGroup 2055, whose
  three markers (WorldLocation2 12921, 12924, 12926, world 51) stand in the town. Every captured member
  stands 100 m or more from those markers, outside the town, so none is in the town to kill.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.DesignedSpawns
  alias BezgelorWorld.Quest.QuestLog
  alias BezgelorWorld.Zone.{Creatures, VisibilityGates}

  @world 51
  @quest 4753
  @group [17_525, 17_526, 17_527, 17_669, 17_538, 21_222]
  @markers [
    {5079.0, -900.0, -2417.0},
    {5077.0, -906.0, -2387.0},
    {5107.0, -903.0, -2333.0}
  ]

  test "members of the Tempest Refuge group stand in the town, at the step's markers" do
    spawns = for s <- DesignedSpawns.for_world(@world), s.quest_id == @quest, do: s
    in_town = for s <- spawns, s.creature_id in @group, do: s

    assert length(in_town) >= 6

    for s <- in_town do
      {x, y, z} = List.to_tuple(s.position)

      near? =
        Enum.any?(@markers, fn {mx, my, mz} ->
          abs(x - mx) < 6.0 and abs(y - my) < 1.0 and abs(z - mz) < 6.0
        end)

      assert near?, "#{s.creature_id} at #{inspect({x, y, z})} is not at a marker"
    end
  end

  test "each Chua Tunnel Entrance has a Groundswell Drill on its own checklist bit" do
    {_count, zone} = Creatures.load_spawns(Creatures.new(@world))

    points = fn id ->
      for {_, %{entity: %{creature_id: ^id} = entity, spawn_def: spawn}} <- zone.creatures,
          do: {spawn.quest_checklist_idx, entity.position}
    end

    tunnels = Enum.sort(points.(17_549))
    assert Enum.map(tunnels, &elem(&1, 0)) == [0, 1, 2]
    assert Enum.sort(points.(20_414)) == tunnels

    for {_, %{entity: %{creature_id: 20_414} = entity, spawn_def: spawn}} <- zone.creatures do
      assert spawn.entity_type == 10
      assert entity.display_info == 24_287
    end
  end

  test "the drill and entrance share a visibility gate for each player" do
    zone = %{
      creatures:
        for id <- [17_549, 20_414], bit <- 0..1, into: %{} do
          {{id, bit}, %{entity: %{creature_id: id}, spawn_def: %{quest_checklist_idx: bit}}}
        end
    }

    gates = VisibilityGates.checklist_index(zone)

    hidden = &VisibilityGates.checklist_hidden(zone, gates, &1)

    loaded = fn state, checklist ->
      QuestLog.new([%{id: @quest, state: QuestLog.state(state), checklist: checklist}])
    end

    # The checklist as it stands while the player is there, not as a login reads it.
    now = fn checklist ->
      log = loaded.(:accepted, %{})
      %{log | quests: Map.update!(log.quests, @quest, &Map.put(&1, :checklist, checklist))}
    end

    # Prerequisite 26533 reads objective 1 for the animation. Visibility 26535 reads objective 2, whose bit
    # follows two seconds later (`QuestLog.tally/1`): until then both still show.
    gone = MapSet.new([{17_549, 0}, {20_414, 0}])
    assert hidden.(now.(%{1 => 1})) == MapSet.new()
    {:ok, followed, _events} = QuestLog.tally(now.(%{1 => 1}))
    assert hidden.(followed) == gone
    assert hidden.(now.(%{2 => 1})) == gone

    # A login brings the bit along at once: what was destroyed before is gone.
    assert hidden.(loaded.(:accepted, %{1 => 1})) == gone
    assert hidden.(loaded.(:accepted, %{2 => 1})) == gone

    for state <- [:achieved, :completed] do
      assert hidden.(loaded.(state, %{})) == MapSet.new(Map.keys(zone.creatures))
    end
  end
end
