defmodule BezgelorWorld.Quest.CriesOfTheForestTest do
  @moduledoc """
  "The Cries of the Forest" (Quest2 5118, Whitevale; GitHub #2470 and #1677): five Soul Sprouts get a protective ward
  each, and the quest goes back to its giver. Players used all five and could not hand it in: the hidden steps 7344 to
  7348, "Place protective wards on Elder Tree saplings", stayed at 0/1.

  The client's tables tie the two together. The text of a sprout's activation is "Casting Protective Ward on Soul Sprout"
  (LocalizedText 407448 to 407454), and sprout n can be used only while hidden step n is not done (Prerequisites 17564 to
  17568). So the use of a sprout does its hidden step, and the sprout cannot be used again.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.{Info, MemoryStore, ObjectiveRules}

  # World 51 (Alizar) loads thousands of spawns.
  @moduletag timeout: 240_000

  @world 51
  @quest 5118
  # Each sprout at the marker of its hidden step (WorldLocation2 14962 to 14966).
  @sprouts [
    {20_201, {5084.425, -953.634, -67.11}},
    {20_203, {5095.585, -961.8, 70.32}},
    {20_204, {5071.971, -940.972, -182.96}},
    {20_205, {4882.716, -938.199, -58.612}},
    {20_206, {4926.722, -940.169, -201.46}}
  ]
  @giver 20_120
  @giver_at {5218.4, -969.0, -85.5}
  @snowfade_grounds 1091

  setup do
    id = 74_500 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    zone = start_zone(world_id: @world, instance_id: 846_000 + System.unique_integer([:positive]))
    {:ok, id: id, zone: zone}
  end

  test "each sprout takes one ward, and the fifth makes the quest ready to hand in", %{
    id: id,
    zone: zone
  } do
    save(id, [0, 0, 0, 0, 0, 0])
    guid = enter_at(zone, id, elem(hd(@sprouts), 1))

    for {sprout, n} <- Enum.with_index(@sprouts, 1) do
      use_sprout(zone, guid, sprout)

      assert eventually(fn -> objectives(id) == [n | wards(n)] end, 6_000),
             "after sprout #{n}: #{inspect(quest(id))}"
    end

    assert state(id) == 2, "after the fifth sprout: #{inspect(quest(id))}"
    hand_in(zone, id, guid)
  end

  test "a sprout with its ward stays where it is and cannot be used again", %{id: id, zone: zone} do
    save(id, [0, 0, 0, 0, 0, 0])
    [first, second | _] = @sprouts
    guid = enter_at(zone, id, elem(first, 1))

    use_sprout(zone, guid, first)
    assert eventually(fn -> objectives(id) == [1, 1, 0, 0, 0, 0] end, 6_000), inspect(quest(id))

    # In the retail recording the plant still stands after the ward, without its glow and its prompt.
    collect_packets(1_000)
    [sprout] = creatures_of(zone, elem(first, 0), elem(first, 1), 3.0)

    refute MapSet.member?(Instance.hidden_units(zone, guid), sprout.entity.guid),
           "the sprout went out of view"

    use_sprout(zone, guid, first)
    refute_packet(:server_spell_start, 1_500)

    use_sprout(zone, guid, second)
    assert eventually(fn -> objectives(id) == [2, 1, 1, 0, 0, 0] end, 6_000), inspect(quest(id))
  end

  describe "a quest saved before the sprouts counted for the hidden steps" do
    test "with all five sprouts used is ready as the player comes in, and is handed in", %{
      id: id,
      zone: zone
    } do
      save(id, [5, 0, 0, 0, 0, 0])
      guid = enter_at(zone, id, @giver_at)
      # What the client reports as it enters the world.
      Instance.zone_entered(zone, guid, @snowfade_grounds)
      assert eventually(fn -> state(id) == 2 end, 5_000), inspect(quest(id))
      hand_in(zone, id, guid)
    end

    test "with three used goes on to the end with any two more", %{id: id, zone: zone} do
      # The first three are counted, each with its bit of the checklist.
      save(id, [3, 0, 0, 0, 0, 0], %{checklist: %{0 => 0b00111}})
      [first, _, _, fourth, _] = @sprouts
      guid = enter_at(zone, id, elem(fourth, 1))
      Instance.zone_entered(zone, guid, @snowfade_grounds)

      use_sprout(zone, guid, fourth)
      assert eventually(fn -> objectives(id) == [4, 0, 0, 0, 1, 0] end, 6_000), inspect(quest(id))
      assert state(id) == 1

      # Its ward step is open, so the client still offers it.
      use_sprout(zone, guid, first)
      assert eventually(fn -> state(id) == 2 end, 6_000), inspect(quest(id))
      assert objectives(id) == [5, 1, 1, 1, 1, 1]
      hand_in(zone, id, guid)
    end
  end

  test "only the sprouts and their wards are tied this way in the client's tables" do
    pairs =
      for creature <- BezgelorData.Store.list(:creatures_full),
          id = Map.get(creature, :ID) || Map.get(creature, :id),
          objective <- ObjectiveRules.steps_shut_by_use(id),
          do: {id, objective}

    assert Enum.sort(pairs) == [
             {20_201, 7344},
             {20_203, 7345},
             {20_204, 7346},
             {20_205, 7347},
             {20_206, 7348}
           ]

    nameless =
      for quest <- BezgelorData.Store.list(:quests),
          {:ok, info} <- [Info.get(Map.get(quest, :ID) || Map.get(quest, :id))],
          objective <- info.objectives,
          ObjectiveRules.nameless_csi?(objective),
          do: {info.id, objective.id}

    assert Enum.sort(nameless) == for(step <- 7344..7348, do: {@quest, step})
  end

  test "the sprouts stand at their own markers, not together", %{zone: zone} do
    for {creature, {x, y, z}} <- @sprouts do
      assert [%{entity: %{position: {sx, sy, sz}}}] =
               creatures_of(zone, creature, {5000.0, -950.0, -70.0}, 400.0)

      assert_in_delta sx, x, 0.1
      assert_in_delta sy, y, 1.0
      assert_in_delta sz, z, 0.1
    end
  end

  # -- helpers --------------------------------------------------------------------------------

  defp enter_at(zone, id, {x, y, z}),
    do: enter(zone, connection(), id: id, position: {x + 2.0, y, z}, character: [level: 23])

  defp use_sprout(zone, guid, {creature, {x, y, z} = at}) do
    Instance.player_moved(zone, guid, {x + 2.0, y, z}, nil)
    assert [sprout] = creatures_of(zone, creature, at, 3.0)
    Instance.activate_unit(zone, guid, sprout.entity.guid)
  end

  defp hand_in(zone, id, guid) do
    assert [_ | _] = creatures_of(zone, @giver, @giver_at, 5.0)
    Instance.player_moved(zone, guid, @giver_at, nil)
    Instance.quest_complete(zone, guid, @quest, 0, false)
    assert eventually(fn -> state(id) == 3 end, 5_000), "not handed in: #{inspect(quest(id))}"
  end

  defp wards(n), do: List.duplicate(1, n) ++ List.duplicate(0, 5 - n)

  defp save(id, objectives, more \\ %{}) do
    quest = %{id: @quest, state: 1, flags: 2, objectives: objectives, reset: nil}
    MemoryStore.save_quest(id, Map.merge(quest, more))
  end

  defp quest(id), do: get_in(MemoryStore.dump(id), [:quests, @quest])
  defp state(id), do: quest(id)[:state]
  defp objectives(id), do: quest(id)[:objectives]
end
