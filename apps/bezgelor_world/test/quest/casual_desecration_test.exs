defmodule BezgelorWorld.Quest.CasualDesecrationTest do
  @moduledoc """
  "Casual Desecration" (7410, Scourwind Peak, Malgrave): the player replaces Scourwind Feather Banners (Creature2
  59192, and 59191, which gives the quest) with Lopp banners. The client has the Lopp banners (59197, 59202), and no
  capture places them, so a replaced banner left an empty spot.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.MemoryStore

  @moduletag timeout: 240_000

  @world 1061
  @quest 7410
  @giver 59_191
  @feather 59_192
  @lopp 59_197
  @giver_lopp 59_202
  @peak {2085.123, -759.4773, 3271.57}
  @patience 30_000

  setup do
    id = 76_000 + 2 * System.unique_integer([:positive])
    for i <- [id, id + 1], do: MemoryStore.reset(i)
    on_exit(fn -> for i <- [id, id + 1], do: MemoryStore.reset(i) end)

    zone =
      start_zone(
        world_id: @world,
        instance_id: 860_000 + System.unique_integer([:positive]),
        load_timeout: 180_000
      )

    {:ok, id: id, zone: zone}
  end

  test "a Lopp banner stands where a Scourwind one was, for who has replaced that one", %{
    id: id,
    zone: zone
  } do
    pairs = pairs(zone)
    assert length(pairs) == 17
    save(id, 1, [0])
    guid = join(zone, id)
    assert_shown(zone, guid, feather: pairs)

    [{feather, _} = first, {next, _} = second | left] = pairs
    replace(zone, guid, feather)
    assert_shown(zone, guid, lopp: [first], feather: [second | left])

    replace(zone, guid, next)
    assert_shown(zone, guid, lopp: [first, second], feather: left)
  end

  test "who has completed the quest sees the Lopp banners alone", %{id: id, zone: zone} do
    pairs = pairs(zone)
    assert_shown(zone, join(zone, id), feather: pairs)

    save(id + 1, 3, [])
    assert_shown(zone, join(zone, id + 1), lopp: pairs)
  end

  test "the banner that gives the quest is a Lopp one once the quest is taken", %{
    id: id,
    zone: zone
  } do
    [giver] = creatures_of(zone, @giver, @peak, 1_000.0)
    [lopp] = creatures_of(zone, @giver_lopp, giver.spawn_position, 0.1)
    assert_shown(zone, join(zone, id), feather: [{giver, lopp}])

    save(id + 1, 1, [0])
    assert_shown(zone, join(zone, id + 1), lopp: [{giver, lopp}])
  end

  # Each Feather Banner of the step with the Lopp banner on its spot.
  defp pairs(zone) do
    for feather <- creatures_of(zone, @feather, @peak, 1_000.0) do
      assert [lopp] = creatures_of(zone, @lopp, feather.spawn_position, 0.1)
      {feather, lopp}
    end
  end

  defp join(zone, id) do
    enter(zone, connection(), id: id, position: @peak, character: [level: 48, faction_id: 166])
  end

  defp replace(zone, guid, feather) do
    Instance.player_moved(zone, guid, feather.spawn_position, nil)
    Instance.activate_unit(zone, guid, feather.entity.guid)
  end

  # Of these pairs the player sees the Feather Banner alone, or the Lopp banner alone.
  defp assert_shown(zone, guid, shown) do
    feather = for {f, l} <- Keyword.get(shown, :feather, []), do: {f.entity.guid, l.entity.guid}
    lopp = for {f, l} <- Keyword.get(shown, :lopp, []), do: {l.entity.guid, f.entity.guid}

    assert eventually(
             fn ->
               hidden = Instance.hidden_units(zone, guid)

               Enum.all?(feather ++ lopp, fn {seen, not_seen} ->
                 seen not in hidden and not_seen in hidden
               end)
             end,
             @patience
           )
  end

  defp save(id, state, progress) do
    MemoryStore.save_quest(id, %{
      id: @quest,
      state: state,
      flags: 2,
      objectives: progress,
      checklist: %{},
      reset: nil
    })
  end
end
