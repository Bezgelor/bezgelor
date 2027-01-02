defmodule BezgelorWorld.Zone.PathFactionRewardsTest do
  @moduledoc """
  Path level rewards with a faction prerequisite (reports 1415: "Did not receive/unlock the first
  title from Path Rank 1 Reward like 'Volunteer' Title for the Soldier", and 1770 (1.1.4 build):
  path titles the game announces are never awarded). The client's PathReward rows give most path
  titles and the path uniforms per faction: Soldier level 2 (PathLevel 7) has Volunteer (title 18,
  row 374, Prerequisite 19) and Conscript (title 200, row 375, Prerequisite 18); level 6 (PathLevel
  11) the Soldier's Uniform Helmet (19282, row 35, Prerequisite 18) and the Soldier's Combat Cap
  (44812, row 437, Prerequisite 19). Prerequisites 18 and 19 are one condition each,
  BaseFaction (type 250) equal to 166 (Dominion) or 167 (Exile). NexusForever
  `PathManager.GrantLevelUpReward` grants a row whose prerequisite the player meets; the server
  granted only rows with no prerequisite.
  """
  use BezgelorDb.DataCase

  alias BezgelorWorld.Path.MemoryStore
  alias BezgelorWorld.Zone.PlayerPaths

  @exile 167
  @dominion 166

  @volunteer 18
  @conscript 200
  @uniform_helmet 19_282
  @combat_cap 44_812

  # A stored character, so the reward items can be saved (inventory rows reference it).
  setup do
    id = BezgelorWorld.MailFixtures.player("Pathy").character.id
    MemoryStore.reset(id)
    {:ok, _} = Registry.register(BezgelorWorld.Progress.Registry, id, nil)

    on_exit(fn -> MemoryStore.reset(id) end)
    {:ok, id: id}
  end

  defp info(id, faction) do
    character = %{id: id, faction_id: faction, active_path: 0, level: 10, class: 1, race: 1}

    %{character: character, guid: 0x0100_0001, connection: self(), spells: %{abilities: [], action_set: []}}
    |> Map.put(:path, PlayerPaths.load(character))
  end

  defp titles_granted do
    receive do
      {:progress, {:title_grant, id}} -> [id | titles_granted()]
    after
      0 -> []
    end
  end

  defp item_ids(id), do: Enum.map(BezgelorDb.Inventory.get_items(id, :bag), & &1.item_id)

  test "an Exile Soldier reaching path level 2 gets Volunteer, not the Dominion's Conscript", %{id: id} do
    MemoryStore.save_entry(id, %{path: 0, unlocked: true, total_xp: 0, level_rewarded: 1})
    {_info, _out} = PlayerPaths.add_xp(info(id, @exile), 30)

    assert titles_granted() == [@volunteer]
  end

  test "a Dominion Soldier reaching path level 2 gets Conscript, not Volunteer", %{id: id} do
    MemoryStore.save_entry(id, %{path: 0, unlocked: true, total_xp: 0, level_rewarded: 1})
    {_info, _out} = PlayerPaths.add_xp(info(id, @dominion), 30)

    assert titles_granted() == [@conscript]
  end

  test "an Exile Soldier reaching path level 6 gets the Exile uniform piece only", %{id: id} do
    # Level 5 is 480 XP (PathLevel 10), level 6 750.
    MemoryStore.save_entry(id, %{path: 0, unlocked: true, total_xp: 480, level_rewarded: 5})
    {_info, out} = PlayerPaths.add_xp(info(id, @exile), 270)

    assert Enum.any?(out, &match?({_, :server_item_add, _}, &1))
    assert @combat_cap in item_ids(id)
    refute @uniform_helmet in item_ids(id)
  end

  # Control: a reward with no prerequisite is granted as before (Soldier level 3, PathLevel 8,
  # row 32: item 12886), and nothing is granted below a level.
  test "a reward with no prerequisite is still given, and XP inside a level gives nothing", %{id: id} do
    MemoryStore.save_entry(id, %{path: 0, unlocked: true, total_xp: 30, level_rewarded: 2})
    {_info, _out} = PlayerPaths.add_xp(info(id, @exile), 90)
    assert 12_886 in item_ids(id)
    assert titles_granted() == []

    {_info, out} = PlayerPaths.add_xp(info(id, @exile), 10)
    refute Enum.any?(out, &match?({_, :server_item_add, _}, &1))
  end

  # Before 1.2.0 the faction titles were not given, and the levels do not come again. A map entry asks for the titles
  # of the levels reached; the tracker gives the ones it has no record of (progress/engine_test.exs).
  test "a map entry asks for the faction's titles of the levels reached, on every path", %{id: id} do
    # Soldier level 6 (750 XP), Explorer level 2 (30 XP), nothing on the other two.
    MemoryStore.save_entry(id, %{path: 0, unlocked: true, total_xp: 750, level_rewarded: 6})
    MemoryStore.save_entry(id, %{path: 3, unlocked: true, total_xp: 30, level_rewarded: 2})

    PlayerPaths.entered(info(id, @exile), 13)
    assert_received {:progress, {:titles_due, titles}}
    assert Enum.sort(titles) == [@volunteer, 19, 39]

    PlayerPaths.entered(info(id, @dominion), 13)
    assert_received {:progress, {:titles_due, titles}}
    assert Enum.sort(titles) == [@conscript, 201, 212]
    refute @uniform_helmet in item_ids(id)
  end

  test "a character with no path level asks for none", %{id: id} do
    PlayerPaths.entered(info(id, @exile), 13)
    refute_received {:progress, {:titles_due, _}}
  end
end
