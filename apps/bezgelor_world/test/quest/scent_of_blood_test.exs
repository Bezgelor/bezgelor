defmodule BezgelorWorld.Quest.ScentOfBloodTest do
  @moduledoc """
  Scent of Blood (3167, Deradune, GitHub #1436): the steps "Follow the Scent Trail" (QuestObjective 4145, 9033 and
  18864) had no trail. Spell4 7666 "View Scent Trail" is their quest ability now, and its cast sends the Scent Trail
  (10597) from the player to the step's marker (`BezgelorWorld.Scripts.ScentOfBlood`).
  """
  use BezgelorWorld.ScriptCase, async: false

  # A zone of a continent can take up to a minute to load on a loaded machine.
  @moduletag timeout: 180_000

  alias BezgelorWorld.Quest.{Abilities, MemoryStore, QuestLog}
  alias BezgelorWorld.Script.Registry

  @quest 3167
  @view 7666
  @trail 10_597
  # At the Poacher Camp's corpses.
  @camp {-5239.2, -981.0, -675.8}
  # {the quest's progress, the step, the client's marker of the step, the creature that does it (nil: a place)}
  @steps [
    {[1, 0, 0, 0, 0, 0], 4145, 7326, 10_571},
    {[1, 1, 0, 0, 0, 0], 9033, 7327, 10_573},
    {[1, 1, 1, 0, 0, 0], 18_864, 6907, nil}
  ]

  defp log(objectives),
    do: QuestLog.new([%{id: @quest, state: 1, flags: 2, objectives: objectives, reset: nil}])

  defp progress(id), do: (id |> MemoryStore.dump() |> get_in([:quests, @quest]))[:objectives]

  test "the way to see the trail is on the tracker for the trail steps, one at a time, and for no other" do
    for {objectives, step, _marker, _unit} <- @steps,
        do: assert(MapSet.to_list(Abilities.wanted(log(objectives))) == [{@view, step}])

    refute Abilities.allowed?(log([0, 0, 0, 0, 0, 0]), @view)
    refute Abilities.allowed?(log([1, 1, 1, 1, 0, 0]), @view)
  end

  for {{objectives, step, marker, unit}, n} <- Enum.with_index(@steps) do
    test "step #{step}: the trail runs from the player to the step's marker, and does not do the step" do
      id = 97_000 + 10 * System.unique_integer([:positive]) + unquote(n)
      MemoryStore.reset(id)
      on_exit(fn -> MemoryStore.reset(id) end)

      scripts =
        for {module, args} <- Registry.lookup(:spell, @view), do: {:spell, [@view], module, args}

      MemoryStore.save_quest(id, %{
        id: @quest,
        state: 1,
        flags: 2,
        objectives: unquote(objectives),
        checklist: %{},
        reset: nil
      })

      zone =
        start_zone(
          world_id: 22,
          instance_id: 891_000 + System.unique_integer([:positive]),
          scripts: scripts,
          load_timeout: 60_000
        )

      guid =
        enter(zone, connection(),
          id: id,
          position: @camp,
          character: [level: 6, faction_id: 166],
          health: 5_000_000
        )

      collect_packets(200)
      press(zone, guid, 1)
      assert eventually(fn -> length(trails(zone)) == 1 end, 10_000), "no trail came"
      [trail] = trails(zone)

      {:ok, at} = BezgelorData.Store.get(:world_locations, unquote(marker))
      assert %{from: {fx, _, fz}, to: {tx, _, tz}} = trail.move
      assert distance({fx, fz}, {elem(@camp, 0), elem(@camp, 2)}) < 5.0, "it starts by the player"
      assert distance({tx, tz}, {at.position0, at.position2}) < 1.0, "it runs to the marker"

      if unquote(unit) do
        assert Enum.any?(creatures_of(zone, unquote(unit), {tx, elem(@camp, 1), tz}, 20.0)),
               "what the step asks for is at the end of the trail"
      end

      assert progress(id) == unquote(objectives), "seeing the trail is not following it"

      # Looked for again: the new trail takes the place of the old one.
      Process.sleep(7_000)
      press(zone, guid, 2)

      assert eventually(
               fn ->
                 match?([%{entity: %{guid: g}}] when g != trail.entity.guid, trails(zone))
               end,
               10_000
             ),
             "one trail, a new one"

      assert eventually(fn -> trails(zone) == [] end, 30_000), "the trail fades"
      assert script_errors(zone) == []
    end
  end

  defp trails(zone), do: creatures_of(zone, @trail, @camp, 500.0)

  defp distance({ax, az}, {bx, bz}), do: :math.sqrt((ax - bx) ** 2 + (az - bz) ** 2)

  defp press(zone, guid, client_cast_id) do
    Instance.cast_objective_ability(zone, guid, %{
      spell4_id: @view,
      target_id: 0,
      client_cast_id: client_cast_id
    })
  end
end
