defmodule BezgelorWorld.Quest.GuardingTheFrontTest do
  @moduledoc """
  Guarding the Front (7463 Exile, 7467 Dominion; Crimson Badlands): "Recover Stolen Munitions" (VirtualCollect, 20 of
  virtual item 380) could not move, because no Stolen Munitions (36211) stood anywhere. The crates stand in both Dreg
  camps, where the archive of retail sightings and a recording have them, and one counts two to four
  (https://www.youtube.com/watch?v=cK2sqiyaDn8&t=204: seven crates finish the step for an Exile at Megatech Station;
  &t=1212: eight for a Dominion player at the Megatech Shield Generator). The Field Depot of the player's side ends it.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.{Info, KillDrops, MemoryStore}
  alias BezgelorWorld.Zone.Instance

  @world 2997
  @crate 36_211
  @count 20
  # Munitions the player has at the start: a use takes its 2 s, and the last ten show what all twenty do.
  @before 10
  @lasting 100_000_000
  @station {-22_650.0, -945.0, -28_500.0}
  @generator {-22_550.0, -947.0, -27_460.0}

  test "a crate counts two to four, by itself" do
    draws =
      for r <- [0.0, 0.34, 0.5, 0.67, 0.999],
          uniq: true,
          do: KillDrops.collected_pieces(@crate, fn -> r end)

    assert Enum.sort(draws) == [2, 3, 4]

    for quest <- [7463, 7467] do
      {:ok, info} = Info.get(quest)
      refute KillDrops.use_leaves?(hd(info.objectives), @crate)
    end
  end

  for {quest, faction, side, camp, depot} <- [
        {7463, 167, "an Exile", @station, {36_216, {-22_079.0, -987.5, -28_207.0}}},
        {7467, 166, "a Dominion", @generator, {36_204, {-22_496.0, -941.5, -27_616.0}}}
      ] do
    test "#{side} player finishes #{quest} on the crates of a camp and the depot" do
      quest = unquote(quest)
      {depot, depot_at} = unquote(Macro.escape(depot))
      id = 76_800 + System.unique_integer([:positive])
      MemoryStore.reset(id)
      on_exit(fn -> MemoryStore.reset(id) end)

      MemoryStore.save_quest(id, %{
        id: quest,
        state: 1,
        flags: 0,
        objectives: [@before, 0],
        reset: nil
      })

      zone =
        start_zone(
          world_id: @world,
          instance_id: 870_000 + System.unique_integer([:positive]),
          load_timeout: 60_000
        )

      crates = creatures_of(zone, @crate, unquote(Macro.escape(camp)), 260.0)
      assert length(crates) >= 20, "#{length(crates)} Stolen Munitions in the camp"

      guid =
        enter(zone, connection(),
          id: id,
          position: hd(crates).entity.position,
          character: [level: 50, faction_id: unquote(faction)]
        )

      # The Dreg beside a crate attack, as they should: a few of them can kill a player of 10,000 health. The zone works
      # a player's health out itself as they enter; one that lasts is set here.
      :ok = Instance.update_entity(zone, guid, &%{&1 | health: @lasting, max_health: @lasting})

      progress = fn -> get_in(MemoryStore.dump(id), [:quests, quest, :objectives]) end

      # One crate after another until the step has its munitions: three to five, as each holds two to four.
      {uses, munitions} =
        Enum.reduce_while(crates, {0, @before}, fn %{entity: crate}, {uses, had} ->
          Instance.player_moved(zone, guid, crate.position, nil)
          Instance.activate_unit(zone, guid, crate.guid)

          counted? = eventually(fn -> hd(progress.()) > had end, 8_000)
          {:ok, %{health: health}} = Instance.get_entity(zone, guid)
          assert health > 0, "the camp killed the player before crate #{uses + 1} counted"
          assert counted?, "crate #{uses + 1} counted nothing"

          has = hd(progress.())
          assert (has - had) in 2..4 or has == @count, "a crate counted #{has - had}"
          {if(has == @count, do: :halt, else: :cont), {uses + 1, has}}
        end)

      assert munitions == @count
      assert uses in 3..5
      assert progress.() == [@count, 0]

      [%{entity: unit}] = creatures_of(zone, depot, depot_at, 5.0)
      Instance.player_moved(zone, guid, unit.position, nil)
      Instance.activate_unit(zone, guid, unit.guid)
      assert eventually(fn -> progress.() == [@count, 1] end, 8_000), "the depot took nothing"
      assert script_errors(zone) == []
    end
  end
end
