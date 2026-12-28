defmodule BezgelorWorld.Quest.ResonanceTowerTest do
  @moduledoc """
  The Exanite Resonance Tower of "The Game's Afoot" (9179 Exile, 9185 Dominion) and "Endgame" (9180, 9186). GitHub
  #2742 (report 3292): the step that finds Stephanus named a placeholder creature and did nothing, and the Control Room
  under the tower, where he and Trinette stand, had no way in. The step is now done in the tower's centre and moves the
  player into the room of their faction; a panel there leads back in, one in the room leads out.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Store
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Zone.Instance

  @world 1061
  @centre 43_518
  @outside 46_995
  @way_in 25_454
  @way_out 51_123

  # {quest, the step that finds the target, how many steps, faction, where the player arrives, the target}
  @quests [
    {9185, 2, 4, 166, 44_329, 55_079},
    {9179, 2, 4, 167, 43_517, 55_061},
    {9186, 0, 2, 166, 44_329, 55_079},
    {9180, 0, 2, 167, 43_517, 55_061}
  ]

  setup do
    id = 70_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    zone = start_zone(world_id: @world, instance_id: 800_000 + System.unique_integer([:positive]))
    {:ok, id: id, zone: zone}
  end

  for {quest, index, steps, faction, arrival, target} <- @quests do
    describe "quest #{quest}" do
      test "reaching the tower's centre finds the target and moves the player into the room",
           ctx do
        {x, y, z} = at(@centre)
        hold(ctx.id, unquote(quest), unquote(index), unquote(steps))
        guid = enter_at(ctx, {x + 40.0, y, z}, unquote(faction))
        Instance.player_moved(ctx.zone, guid, {x + 30.0, y, z}, nil)
        refute_receive {:teleport_to, _}, 300
        assert progress(ctx.id, unquote(quest)) |> Enum.at(unquote(index)) == 0

        Instance.player_moved(ctx.zone, guid, {x + 5.0, y, z}, nil)
        assert_receive {:teleport_to, location}, 6_000
        assert location.world_id == @world
        assert distance(location.position, at(unquote(arrival))) < 1.0
        assert progress(ctx.id, unquote(quest)) |> Enum.at(unquote(index)) == 1
      end

      test "the target stands in the room the player arrives in, and fights", ctx do
        assert [_ | _] = creatures_of(ctx.zone, unquote(target), at(unquote(arrival)), 45.0)
        {:ok, row} = Store.get_creature_full(unquote(target))

        assert BezgelorWorld.Faction.units_hostile?(
                 %{type: :player, faction: unquote(faction), reputation: %{}},
                 %{type: :creature, creature_id: unquote(target), faction: row.factionId}
               )
      end

      test "the tower's panel takes a player who left the room back into it", ctx do
        hold(ctx.id, unquote(quest), unquote(index) + 1, unquote(steps))
        guid = enter_at(ctx, at(@centre), unquote(faction))
        press(ctx.zone, guid, unit(ctx.zone, @way_in, at(@centre)))
        assert_receive {:teleport_to, location}, 6_000
        assert distance(location.position, at(unquote(arrival))) < 1.0
      end

      test "the room's panel leads out, with the quest and without it", ctx do
        hold(ctx.id, unquote(quest), unquote(index) + 1, unquote(steps))
        assert_way_out(ctx, at(unquote(arrival)), unquote(faction))
        MemoryStore.reset(ctx.id)
        assert_way_out(ctx, at(unquote(arrival)), unquote(faction))
      end
    end
  end

  test "the tower's panel moves nobody without one of the quests", ctx do
    guid = enter_at(ctx, at(@centre), 166)
    press(ctx.zone, guid, unit(ctx.zone, @way_in, at(@centre)))
    refute_receive {:teleport_to, _}, 3_500
  end

  test "Trinette's Datachron, far from the tower, does not find her" do
    {:ok, info} = BezgelorWorld.Quest.Info.get(9179)
    step = Enum.find(info.objectives, &(&1.id == 17_645))

    refute BezgelorWorld.Quest.ObjectiveRules.matches?(step, {:activate, 55_057}, [])
    refute BezgelorWorld.Quest.ObjectiveRules.matches?(step, {:interact, 55_057}, [])
    assert BezgelorWorld.Quest.ObjectiveRules.location_objective?(step)
  end

  defp assert_way_out(ctx, arrival, faction) do
    guid = enter_at(ctx, arrival, faction)
    assert [panel | _] = creatures_of(ctx.zone, @way_out, arrival, 20.0)
    Instance.player_moved(ctx.zone, guid, panel.entity.position, nil)
    press(ctx.zone, guid, panel.entity.guid)
    assert_receive {:teleport_to, location}, 6_000
    assert distance(location.position, at(@outside)) < 1.0
  end

  defp hold(id, quest, done, steps) do
    objectives = List.duplicate(1, done) ++ List.duplicate(0, steps - done)

    MemoryStore.save_quest(id, %{
      id: quest,
      state: 1,
      flags: 2,
      objectives: objectives,
      reset: nil
    })
  end

  defp progress(id, quest), do: get_in(MemoryStore.dump(id), [:quests, quest, :objectives])

  defp enter_at(ctx, position, faction) do
    guid =
      enter(ctx.zone, connection(),
        id: ctx.id,
        position: position,
        character: [level: 50, faction_id: faction],
        health: 100_000
      )

    collect_packets(200)
    guid
  end

  # ClientActivateUnitCast, as the client sends it for a unit with an activate spell.
  defp press(zone, guid, unit), do: Instance.activate_unit(zone, guid, unit, :cast, 1)

  defp unit(zone, creature_id, near) do
    assert [creature | _] = creatures_of(zone, creature_id, near, 5.0)
    creature.entity.guid
  end

  defp at(location_id) do
    {:ok, l} = Store.get_world_location(location_id)
    {l.position0 / 1, l.position1 / 1, l.position2 / 1}
  end

  defp distance({ax, ay, az}, {bx, by, bz}),
    do: :math.sqrt((ax - bx) ** 2 + (ay - by) ** 2 + (az - bz) ** 2)
end
