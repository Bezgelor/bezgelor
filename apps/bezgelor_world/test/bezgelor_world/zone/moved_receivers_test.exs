defmodule BezgelorWorld.Zone.MovedReceiversTest do
  @moduledoc """
  GitHub #1457 and #2273: Arwick Redleaf (30542) of Woodhaven stood by the mailbox and by the
  bridge at the same time. The client's quest rows put him at the mailbox (WorldLocation2 23430) until "The
  Watcher's Way" (6619) is achieved (prerequisite 11380) and at the bridge (24402) from then on (11381).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.{Info, MemoryStore, QuestLog}
  alias BezgelorWorld.Zone.{Creatures, MovedReceivers}

  @arwick 30_542
  @mailbox {1098.0, -950.4, -2446.2}
  @bridge {1106.5, -952.1, -2372.4}
  @sanctuary_enshrined 6618
  @watchers_way 6619
  @journey_to_woodhaven 6805

  @kezzia 9611
  @blood_for_blood 3170
  @bloodrush 3165

  test "Arwick waits by the mailbox until The Watcher's Way is achieved, and by the bridge from then on" do
    {zone, index} = world(51)
    mailbox = unit_at(zone, @arwick, @mailbox)
    bridge = unit_at(zone, @arwick, @bridge)
    assert mailbox != bridge

    for quests <- [[], [{@sanctuary_enshrined, :achieved}], [{@watchers_way, :accepted}]] do
      hidden = MovedReceivers.hidden(index, log(quests))
      assert MapSet.member?(hidden, bridge), inspect(quests)
      refute MapSet.member?(hidden, mailbox), inspect(quests)
    end

    for state <- [:achieved, :completed] do
      hidden = MovedReceivers.hidden(index, log([{@watchers_way, state}]))
      assert MapSet.member?(hidden, mailbox), inspect(state)
      refute MapSet.member?(hidden, bridge), inspect(state)
    end
  end

  test "he stays by the mailbox while a quest is ready to hand in there" do
    {zone, index} = world(51)
    mailbox = unit_at(zone, @arwick, @mailbox)

    quests = [{@watchers_way, :completed}, {@journey_to_woodhaven, :achieved}]
    refute MapSet.member?(MovedReceivers.hidden(index, log(quests)), mailbox)

    quests = [{@watchers_way, :completed}, {@journey_to_woodhaven, :accepted}]
    assert MapSet.member?(MovedReceivers.hidden(index, log(quests)), mailbox)
  end

  test "Huntress Kezzia is at the hand-in of Blood for Blood once it is ready, whatever Bloodrush says" do
    {zone, index} = world(22)
    {:ok, l} = BezgelorData.Store.get_world_location(6845)
    camp = unit_at(zone, @kezzia, {l.position0, l.position1, l.position2})

    assert MapSet.member?(MovedReceivers.hidden(index, log([])), camp)

    refute MapSet.member?(
             MovedReceivers.hidden(index, log([{@blood_for_blood, :achieved}])),
             camp
           )

    refute MapSet.member?(MovedReceivers.hidden(index, log([{@bloodrush, :achieved}])), camp)

    # Accepted, but not yet ready to hand in: one Kezzia, not two.
    assert MapSet.member?(
             MovedReceivers.hidden(index, log([{@blood_for_blood, :accepted}])),
             camp
           )
  end

  test "four creatures have such a pair, and in every quest state one of the two is in view" do
    found =
      for world <- [22, 51, 426, 870, 990, 1387],
          {zone, index} = world(world),
          {unit, entry} <- index do
        assert zone.creatures[unit].entity.creature_id == entry.creature
        assert entry.others != []

        for quests <- [
              [],
              [{6619, :completed}],
              [{3165, :completed}],
              [{5621, :completed}],
              [{5349, :achieved}]
            ] do
          hidden = MovedReceivers.hidden(index, log(quests))

          refute Enum.all?([unit | entry.others], &MapSet.member?(hidden, &1)),
                 "#{entry.creature} #{inspect(quests)}"
        end

        entry.creature
      end

    assert found |> Enum.uniq() |> Enum.sort() == [7030, @kezzia, 22_856, @arwick]
  end

  test "no quest log, no pair: nothing is hidden" do
    assert MovedReceivers.index(51, %{creatures: %{1 => %{entity: %{creature_id: @arwick}}}}) ==
             %{}

    assert MovedReceivers.hidden(%{}, log([])) == MapSet.new()
    assert MovedReceivers.hidden(elem(world(51), 1), nil) == MapSet.new()
  end

  test "in Woodhaven a player with Sanctuary Enshrined to hand in sees one Arwick, by the mailbox" do
    id = 72_700 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    MemoryStore.save_quest(id, %{
      id: @sanctuary_enshrined,
      state: 2,
      flags: 2,
      objectives: [],
      reset: nil
    })

    zone = start_zone(world_id: 51, instance_id: 830_000 + System.unique_integer([:positive]))

    guid =
      enter(zone, connection(), id: id, position: @bridge, character: [level: 8, faction_id: 167])

    hidden = Instance.hidden_units(zone, guid)

    assert [seen] =
             for(
               c <- creatures_of(zone, @arwick, @bridge, 200.0),
               not MapSet.member?(hidden, c.entity.guid),
               do: c.entity.position
             )

    assert distance(seen, @mailbox) < 5.0
  end

  # The world's spawns as the zone loads them, a unit each, and their index.
  defp world(world_id) do
    {:ok, defs, _} = Creatures.world_spawn_defs(world_id)

    creatures =
      for {d, i} <- Enum.with_index(defs, 1),
          into: %{},
          do: {i, %{entity: %{creature_id: d.creature_id, position: tuple(d.position)}}}

    zone = %{creatures: creatures}
    {zone, MovedReceivers.index(world_id, zone)}
  end

  defp unit_at(zone, creature_id, at) do
    assert [unit] =
             for(
               {unit, %{entity: e}} <- zone.creatures,
               e.creature_id == creature_id and distance(e.position, at) < 8.0,
               do: unit
             )

    unit
  end

  defp log(quests) do
    QuestLog.new(
      for {id, state} <- quests do
        {:ok, info} = Info.get(id)
        done? = state != :accepted
        goals = Enum.map(info.objectives, &if(done?, do: Info.max_progress(&1), else: 0))
        %{id: id, state: QuestLog.state(state), flags: 2, objectives: goals, reset: nil}
      end
    )
  end

  defp tuple(p) when is_list(p), do: List.to_tuple(p)
  defp tuple(p), do: p

  defp distance({a, b, c}, {x, y, z}), do: :math.sqrt((a - x) ** 2 + (b - y) ** 2 + (c - z) ** 2)
end
