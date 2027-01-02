defmodule BezgelorData.AchievementIndexTest do
  # Runs against the loaded game data (the Store starts with the application).
  use ExUnit.Case, async: false

  alias BezgelorData.{AchievementIndex, AchievementTypes, Store}

  setup_all do
    :ok = AchievementIndex.build_index()
  end

  test "indexes player achievements of implemented types only" do
    all = AchievementIndex.all()
    assert length(all) == AchievementIndex.count()
    assert AchievementIndex.count() > 1000
    # nothing is a guild achievement
    assert Enum.all?(all, &(Bitwise.band(&1.flags, 4) == 0))
    # nothing of an unreachable type (35, craft an item, is implemented by tradeskills)
    refute Enum.any?(all, &(&1.type_id in [12, 87]))
  end

  test "a creature kill finds its achievement by creature id" do
    # 1724 Firestorm Defeated!: type 1, Creature2 27575
    assert [%{def: %{id: 1724, kind: :kill_creature, value: 1}, row: nil}] =
             AchievementIndex.lookup(:kill_creature, 27_575)
             |> Enum.filter(&(&1.def.id == 1724))
  end

  test "a target group finds the achievements counting it" do
    # 1385 ARCHIVE - Dom - Granok - Article: type 2, TargetGroup 2790, Dominion only (prerequisite 18)
    assert %{def: %{id: 1385, prerequisite_ids: [18]}} =
             AchievementIndex.lookup(:kill_group, 2790) |> Enum.find(&(&1.def.id == 1385))
  end

  test "level achievements are counters on any level event, with their title" do
    assert %{def: %{id: 3382, value: 10, title_id: 173, points: 10, style: :reach}} =
             AchievementIndex.lookup(:level, 0) |> Enum.find(&(&1.def.id == 3382))
  end

  test "checklist achievements are indexed once per row" do
    # 3529 Quest Finder: Algoroc: 27 quests, row bit 0 = quest 4946
    entries = AchievementIndex.lookup(:quest, 4946)
    assert %{def: %{id: 3529, style: :checklist, value: 15}, row: %{bit: 0}} =
             Enum.find(entries, &(&1.def.id == 3529))

    assert %{def: %{checklist: rows}} = Enum.find(entries, &(&1.def.id == 3529))
    assert length(rows) == 27
  end

  test "reputation achievements key on the faction and need a level" do
    assert %{def: %{id: 3536, object_id_alt: 10, alt: :at_least}} =
             AchievementIndex.lookup(:reputation, 260) |> Enum.find(&(&1.def.id == 3536))
  end

  test "Soldier path level 30 is found under path 0, not as 'any path'" do
    assert Enum.any?(AchievementIndex.lookup(:path_level, 0), &(&1.def.id == 7038))
    refute Enum.any?(AchievementIndex.lookup(:path_level, 3), &(&1.def.id == 7038))
  end

  test "an achievement retail withdrew is not indexed, the others of its type are" do
    assert AchievementIndex.definition(4802) == nil
    assert Enum.map(AchievementIndex.lookup(:housing_plugs, 0), & &1.def.id) |> Enum.sort() == [4996, 4997, 4998]
  end

  test "every guild achievement of a counted type is found by what it counts" do
    guild = for a <- Store.list(:achievements), Bitwise.band(a.flags, 4) != 0, do: a

    lost =
      for a <- guild,
          type = AchievementTypes.guild_info(a.achievementTypeId),
          object <- objects(AchievementIndex.guild_definition(a.id)),
          found = AchievementIndex.guild_lookup(type.kind, object),
          not Enum.any?(found, &(&1.def.id == a.id)),
          do: {a.id, object}

    assert lost == []
    assert length(AchievementIndex.guild_all()) == AchievementIndex.guild_count()
  end

  test "totals without an object count any item, creature or challenge" do
    ids = fn kind ->
      AchievementIndex.guild_lookup(kind, 1) |> Enum.map(& &1.def.id) |> Enum.sort()
    end

    # Salvage Operation and One Man's Trash, Rousing the War Machine, Taming Nexus, Challenge Completionist
    assert ids.(:salvage) == [2949, 4188, 4189, 4190]
    assert ids.(:craft_item) == [2950]
    assert ids.(:kill_creature) == [2969]
    assert ids.(:challenge) == [4194, 4195, 4196]

    # The guild's salvage counts any item, as no row has an objective prerequisite.
    for id <- ids.(:salvage) do
      assert {:ok, %{prerequisiteIdObjective: 0}} = Store.get_achievement(id)
    end

    # The player's own: Accepting the Challenge
    own = for %{def: %{type_id: 72, id: id}} <- AchievementIndex.lookup(:challenge, 1), do: id
    assert Enum.sort(own) == [4390, 4391, 4392, 4393]
  end

  test "multi-kill achievements are found by CombatReward row, the guild's apart" do
    # 5 = Triple Kill: Triple Threat (4815-4819) and Guild: The Third Degree (4850-4854)
    player = for e <- AchievementIndex.lookup(:combat_reward, 5), do: {e.def.id, e.def.value}
    assert Enum.sort(player) == Enum.zip(4815..4819, [1, 100, 250, 500, 1000])

    guild = for e <- AchievementIndex.guild_lookup(:combat_reward, 5), do: e.def.value
    assert Enum.sort(guild) == [500, 1000, 2500, 5000, 10_000]
  end

  test "unknown objects find nothing" do
    assert AchievementIndex.lookup(:kill_creature, 999_999_999) == []
    assert AchievementIndex.definition(999_999_999) == nil
  end

  defp objects(%{checklist: [], object_id: id}), do: [id]
  defp objects(%{checklist: rows}), do: Enum.map(rows, & &1.object_id)
end
