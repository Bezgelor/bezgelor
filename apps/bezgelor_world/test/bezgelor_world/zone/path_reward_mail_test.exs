defmodule BezgelorWorld.Zone.PathRewardMailTest do
  @moduledoc """
  A path reward is given once: at the level, or with the last mission of an episode. With the bags full the item was
  lost and the player only read that the inventory is full (GitHub #1185). It comes by mail, as a quest's reward
  outside a turn-in does. Items a player gathers are not rewards: those are still refused.
  """
  use BezgelorDb.DataCase

  import Ecto.Query, only: [from: 2]
  import ExUnit.CaptureLog

  alias BezgelorData.Paths, as: PathData
  alias BezgelorDb.Schema.Character
  alias BezgelorWorld.{Inventory, MailFixtures}
  alias BezgelorWorld.Path.{MemoryStore, Missions}
  alias BezgelorWorld.Zone.PlayerPaths

  # Soldier level 3 (120 XP): Ammo Box, PathReward row 32. Episode 8 (Northern Wilds): item 15486.
  @ammo_box 12_886
  @episode 8
  @episode_item 15_486
  # The Soldier's items of levels 3 and 6 to 10 for an Exile (PathReward rows 32, 437, 36, 37, 438, 39; the rows of
  # levels 6 and 9 are the Exile's of a pair).
  @to_level_ten [{3, 12_886}, {6, 44_812}, {7, 19_258}, {8, 20_547}, {9, 44_810}, {10, 30_562}]
  # An item with no use spell and no quest.
  @filler 17_581

  setup do
    id = MailFixtures.player("Pathy").character.id
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    {:ok, id: id}
  end

  defp info(id) do
    character = %{id: id, faction_id: 167, active_path: 0, level: 10, class: 1, race: 1}

    %{
      character: character,
      guid: 0x0100_0001,
      connection: self(),
      spells: %{abilities: [], action_set: []}
    }
    |> Map.put(:path, PlayerPaths.load(character))
  end

  defp fill_bags(id, model \\ nil) do
    model = model || Inventory.load(id)

    case Inventory.create(model, @filler, 1, :loot) do
      {:ok, model} -> fill_bags(id, model)
      {:error, :item_inventory_full} -> {:ok, _} = Inventory.commit(model)
    end
  end

  defp in_bags(id), do: Enum.map(BezgelorDb.Inventory.get_items(id, :bag), & &1.item_id)

  defp mailed(id) do
    for mail <- BezgelorDb.Mail.list_all(id), a <- mail.attachments, do: {a.item_id, a.quantity}
  end

  defp to_level_three(id) do
    MemoryStore.save_entry(id, %{path: 0, unlocked: true, total_xp: 30, level_rewarded: 2})
    PlayerPaths.add_xp(info(id), 90)
  end

  # From path level 1 to 10 at once (2430 XP).
  defp to_level_ten(id) do
    MemoryStore.save_entry(id, %{path: 0, unlocked: true, total_xp: 0, level_rewarded: 1})
    PlayerPaths.add_xp(info(id), 2_430)
  end

  # Every mission of the episode but the last is done; the last one is done now.
  defp finish_episode(id) do
    [last | others] = PathData.episode_missions(@episode, 167)

    for row <- others,
        do: MemoryStore.save_mission(id, %{Missions.new(row) | completed: true})

    PlayerPaths.complete_mission(info(id), last.id)
  end

  defp refused?(out), do: Enum.any?(out, &match?({_, :server_item_error, _}, &1))

  test "a level's item comes by mail when the bags are full, once", %{id: id} do
    fill_bags(id)
    {info, out} = to_level_three(id)

    assert mailed(id) == [{@ammo_box, 1}]
    refute @ammo_box in in_bags(id)
    refute refused?(out)

    PlayerPaths.add_xp(info, 10)
    assert mailed(id) == [{@ammo_box, 1}]
  end

  test "several levels gained at once with the bags full mail every level's item", %{id: id} do
    fill_bags(id)
    {info, out} = to_level_ten(id)

    assert Enum.sort(mailed(id)) == Enum.sort(for {_level, item} <- @to_level_ten, do: {item, 1})
    assert info.path.entries[0].level_rewarded == 10
    refute refused?(out)
  end

  test "several levels gained at once with room put every level's item in the bags", %{id: id} do
    {_info, out} = to_level_ten(id)

    assert Enum.all?(@to_level_ten, fn {_level, item} -> item in in_bags(id) end)
    assert mailed(id) == []
    refute refused?(out)
  end

  test "with room for some of them, each item is in the bags or in the mail, none twice", %{id: id} do
    fill_bags(id)
    [one, two | _] = for i <- BezgelorDb.Inventory.get_items(id, :bag), i.item_id == @filler, do: i
    for i <- [one, two], do: {:ok, _} = BezgelorDb.Inventory.remove_item_at(id, :bag, i.bag_index, i.slot)
    to_level_ten(id)

    given = for {_level, item} <- @to_level_ten, do: item
    bags = Enum.filter(in_bags(id), &(&1 in given))
    assert length(bags) == 2
    assert Enum.sort(bags ++ for({item, 1} <- mailed(id), do: item)) == Enum.sort(given)
  end

  test "each mailed reward is on record with its level or its episode", %{id: id} do
    Bezgelor.Events.TestHelpers.subscribe([:path_reward_mailed])
    fill_bags(id)
    to_level_ten(id)

    for {level, item} <- @to_level_ten do
      assert_receive {:event, :path_reward_mailed, %{character_id: ^id, path: 0, level: ^level, item_id: ^item, count: 1}}
    end

    finish_episode(id)
    assert_receive {:event, :path_reward_mailed, %{character_id: ^id, episode_id: @episode, item_id: @episode_item}}
    refute_received {:event, :path_reward_mailed, _}
  end

  test "an episode's item comes by mail when the bags are full", %{id: id} do
    fill_bags(id)
    {_info, out} = finish_episode(id)

    assert mailed(id) == [{@episode_item, 1}]
    refute @episode_item in in_bags(id)
    refute refused?(out)
  end

  test "with room in the bags both go there and nothing is mailed", %{id: id} do
    to_level_three(id)
    finish_episode(id)

    assert @ammo_box in in_bags(id)
    assert @episode_item in in_bags(id)
    assert mailed(id) == []
  end

  test "a reward whose mail fails is refused, and the log says whose and what for", %{id: id} do
    fill_bags(id)
    # (the mail finds no recipient)
    BezgelorDb.Repo.update_all(from(c in Character, where: c.id == ^id), set: [deleted_at: DateTime.utc_now(:second)])

    log =
      capture_log(fn ->
        {_info, out} = to_level_three(id)
        assert refused?(out)
      end)

    assert log =~ "Reward item #{@ammo_box} x1 of character #{id} (path 0, %{level: 3}) was not given"
    assert mailed(id) == []
  end

  test "an item that is no reward is refused with the bags full, not mailed", %{id: id} do
    fill_bags(id)
    {_info, out} = PlayerPaths.give_items(info(id), [{@ammo_box, 1}])

    assert refused?(out)
    assert mailed(id) == []
  end
end
