defmodule BezgelorData.CreatureAbilitiesTest do
  @moduledoc """
  The creature ability lists (`BezgelorData.CreatureAbilities`): the committed
  `creature_abilities.json`, merged from the archived Jabbithole lists and the
  spells seen cast in captured traffic (which win; a page adds at most two), with designed overrides.
  """
  use ExUnit.Case, async: true
  @moduletag :no_client_data

  alias BezgelorData.CreatureAbilities

  @record_keys ~w(abilities unwarned opens source provenance basis jabbithole_only from_page)

  setup do
    dir = Path.join(System.tmp_dir!(), "creature_abilities_#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    on_exit(fn -> File.rm_rf!(dir) end)
    {:ok, dir: dir}
  end

  defp write(dir, doc) do
    path = Path.join(dir, "creature_abilities.json")
    File.write!(path, Jason.encode!(doc))
    path
  end

  defp shipped do
    [:code.priv_dir(:bezgelor_data), "data", "creature_abilities.json"]
    |> Path.join()
    |> File.read!()
    |> Jason.decode!()
  end

  test "records are read by Creature2 id with their source; other sections are not read", %{
    dir: dir
  } do
    path =
      write(dir, %{
        "creatures" => %{
          "11441" => %{"abilities" => [3943, 7935], "source" => "jabbithole"},
          "2" => %{"abilities" => [20, 21], "source" => "both", "jabbithole_only" => [21]},
          "3" => %{"abilities" => [30], "source" => "ours"},
          "4" => %{"abilities" => [], "source" => "designed"},
          "7" => %{"abilities" => [70], "source" => "derived"}
        },
        "held_back" => %{"7" => %{"71" => "one hit takes 50 % of the health at level 50"}},
        "conflicts" => %{"5" => %{"jabbithole" => [50], "ours" => [51]}}
      })

    assert CreatureAbilities.build(path) == %{
             11441 => {:jabbithole, [3943, 7935]},
             2 => {:both, [20, 21]},
             3 => {:ours, [30]},
             4 => {:designed, []},
             7 => {:derived, [70]}
           }
  end

  test "a missing file, bad ids and an unknown source", %{dir: dir} do
    assert CreatureAbilities.build(Path.join(dir, "absent.json")) == %{}

    path =
      write(dir, %{
        "creatures" => %{
          "x" => %{"abilities" => [1]},
          "0" => %{"abilities" => [2]},
          "5" => %{"abilities" => [0, -1, "7", 8, 8]},
          "6" => %{"source" => "jabbithole"}
        }
      })

    assert CreatureAbilities.build(path) == %{5 => {:designed, [8]}}
  end

  test "the shipped file: ids only, a source, provenance and basis per record" do
    doc = shipped()
    assert doc["schema"] == "bezgelor.creature_abilities.v3"
    assert doc["credit"] =~ "Jabbithole"
    assert doc["credit"] =~ "quanticascience"
    refute Map.has_key?(doc, "conflicts")
    creatures = doc["creatures"]

    for {id, rec} <- creatures do
      assert {n, ""} = Integer.parse(id)
      assert n > 0
      assert Map.keys(rec) -- ["pauses" | @record_keys] == [], "creature #{id}: only ids and tags"
      assert rec["abilities"] != [] or rec["source"] == "designed", "creature #{id}: empty list"
      assert Enum.all?(rec["abilities"], &(is_integer(&1) and &1 > 0)), "creature #{id}: ids"
      assert rec["source"] in ~w(jabbithole ours both derived designed), "creature #{id}: source"
      assert rec["provenance"] in ~w(reference derived guess), "creature #{id}: provenance"

      if rec["source"] in ~w(ours both),
        do: assert(rec["basis"] =~ "quanticascience", "creature #{id}: capture credit")

      # (cast although they hit as their telegraph appears: spells of the list, and the basis says who shows it)
      if ids = rec["unwarned"] do
        assert ids != [] and ids -- rec["abilities"] == [], "creature #{id}: unwarned"
        assert rec["basis"] =~ "recording", "creature #{id}: unwarned"
        assert CreatureAbilities.unwarned(String.to_integer(id)) == ids
      end

      # (the one it begins a fight with: a spell of the list, and the basis says who shows it)
      if spell = rec["opens"] do
        assert spell in rec["abilities"], "creature #{id}: opens"
        assert rec["basis"] =~ "recording", "creature #{id}: opens"
        assert CreatureAbilities.opens(String.to_integer(id)) == spell
      end

      # Captured spells win: of a page's others the creature casts at most two, by the rule that `from_page` and the
      # basis name, and the rest is named, never cast.
      if ids = rec["from_page"] do
        assert rec["source"] == "both" and rec["provenance"] == "derived", "creature #{id}: from_page"
        assert length(ids) in 1..2 and ids -- rec["abilities"] == [], "creature #{id}: from_page"
        assert rec["abilities"] -- ids != [], "creature #{id}: nothing captured"
        assert rec["basis"] =~ "Jabbithole page", "creature #{id}: from_page"
        assert Enum.all?(ids, &(rec["basis"] =~ "#{&1}")), "creature #{id}: from_page"
      end

      if ids = rec["jabbithole_only"] do
        assert rec["source"] == "both"
        assert ids -- rec["abilities"] == ids, "creature #{id}: casts a page-only spell"
      end
    end

    by_source = Enum.frequencies_by(Map.values(creatures), & &1["source"])
    assert by_source["jabbithole"] > 1_000
    assert by_source["both"] > 100
    assert by_source["ours"] > 100
  end

  test "a derived list says so and names its peers, and what it leaves out is listed" do
    %{"creatures" => creatures, "held_back" => held_back} = shipped()
    derived = for {id, %{"source" => "derived"} = rec} <- creatures, do: {id, rec}

    # The generator's result: a new number is a change to look at (docs/design/designed-values.md names it too).
    assert length(derived) == 75

    for {id, rec} <- derived do
      assert rec["provenance"] == "derived", "creature #{id}"
      assert rec["basis"] =~ "same body, race, weapon and role", "creature #{id}"

      for {spell, why} <- Map.get(held_back, id, %{}) do
        assert why != "", "creature #{id}"
        refute String.to_integer(spell) in rec["abilities"], "creature #{id} casts #{spell}"
      end
    end

    # A recorded or hand-written list always wins over the rule.
    for id <- Map.keys(held_back), rec = creatures[id], do: assert(rec["source"] == "derived")
    assert %{"source" => "designed", "abilities" => [73113, 73116]} = creatures["22356"]
    refute Map.has_key?(creatures, "30321")
  end

  test "a captured creature casts what the capture holds, and the abilities with a telegraph its page adds" do
    creatures = shipped()["creatures"]
    # Creature2 11948 (Yeti Frostclaw): the page lists two swings and two tiers of Claw Slam, the capture one other spell.
    assert %{"abilities" => [47143, 55632], "source" => "both", "from_page" => [55632]} = creatures["11948"]
    assert creatures["11948"]["jabbithole_only"] == [33251, 33252, 55633]

    # The Northern Wilds yeti 51126: four captured animations, and the Ice Breath of its page, which the capture
    # holds of the other yeti of its name.
    assert %{"abilities" => [47143, 47144, 47145, 47146, 55635], "from_page" => [55635]} = creatures["51126"]
    assert %{"abilities" => [55635]} = other = creatures["11945"]
    refute Map.has_key?(other, "from_page")

    # The generator's result: a new number is a change to look at (docs/design/designed-values.md names it too).
    added = for {_id, %{"from_page" => ids}} <- creatures, do: length(ids)
    assert {length(added), Enum.sum(added)} == {42, 53}

    # A page that names spells of other bodies mixes several creatures: Squirg Zombie 24042.
    refute Map.has_key?(creatures["24042"], "from_page")
  end

  test "a pause is one of the creature's own abilities, longer than the general pace, and recorded" do
    CreatureAbilities.reload()
    with_pauses = for {id, %{"pauses" => _} = rec} <- shipped()["creatures"], do: {String.to_integer(id), rec}
    assert with_pauses |> Enum.map(&elem(&1, 0)) |> Enum.sort() == [22_945, 51_042]

    for {id, rec} <- with_pauses do
      pauses = CreatureAbilities.pauses(id)
      assert map_size(pauses) == map_size(rec["pauses"])
      assert Map.keys(pauses) -- rec["abilities"] == []
      assert Enum.all?(pauses, fn {_spell, ms} -> ms in 10_001..120_000 end)
      assert rec["basis"] =~ ~r/median gap|not cast again/
    end

    assert CreatureAbilities.pauses(51_042) == %{82_282 => 26_653}
    assert CreatureAbilities.pauses(51_126) == %{}
    assert CreatureAbilities.pauses(nil) == %{}
  end

  test "no summoned pet is listed" do
    creatures = shipped()["creatures"]

    for pet <- ~w(35141 42682 42683 42685 54277 54279 54281 54285 59846 59847 59848),
        do: refute(Map.has_key?(creatures, pet), "pet #{pet}")
  end

  test "the shipped file is what the loader reads" do
    index =
      CreatureAbilities.build(
        Path.join([:code.priv_dir(:bezgelor_data), "data", "creature_abilities.json"])
      )

    assert map_size(index) == map_size(shipped()["creatures"])
    # Creature2 2409 (an Algoroc boulderback): its archived page lists six abilities.
    assert {:jabbithole, ids} = index[2409]
    assert length(ids) == 6
  end
end
