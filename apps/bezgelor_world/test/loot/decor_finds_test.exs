defmodule BezgelorWorld.Loot.DecorFindsTest do
  @moduledoc """
  The housing decor and the FABkits of kills, content, challenges, matches and expeditions (`BezgelorWorld.Loot.DecorFinds`). The
  random source is a fixed list of draws.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.DecorSources
  alias BezgelorWorld.Challenge
  alias BezgelorWorld.Loot.{Config, DecorFinds, Profile, Roller}
  alias BezgelorWorld.PublicEvent.Definitions

  @octog 24_486
  @boar 0
  # Forgemaster Trogun of Kel Voreth, the only creature that had the Kel Voreth Underforge FABkit
  @trogun 32_531

  # A random source that gives `draws` in order, then 0.999.
  defp draws(draws) do
    {:ok, agent} = Agent.start_link(fn -> draws end)

    fn ->
      Agent.get_and_update(agent, fn
        [d | rest] -> {d, rest}
        [] -> {0.999, []}
      end)
    end
  end

  defp tier(name), do: Config.tier(Config.get(), name)

  test "a kill gives world decor in its recorded proportion to the gear of the tier" do
    ratio = DecorSources.world().ratio
    gear = DecorFinds.expected_gear(tier(:standard), 1.0)
    profile = %Profile{creature_id: @boar, level: 20}

    # A standard kill: about 0.05 pieces of gear, so decor from about one kill in 270.
    assert_in_delta gear, 0.0465, 0.0001

    assert [%{source: :decor, kind: :item, count: 1, item_id: id}] =
             DecorFinds.kill(profile, tier(:standard), 1.0, 1.0, draws([ratio * gear - 0.00001, 0.0]))

    assert id == DecorSources.world().items |> hd() |> elem(0)

    assert [] =
             DecorFinds.kill(profile, tier(:standard), 1.0, 1.0, draws([ratio * gear + 0.00001]))
  end

  test "the realm's gear multiplier moves the chance" do
    ratio = DecorSources.world().ratio
    gear = DecorFinds.expected_gear(tier(:standard), 1.0)
    profile = %Profile{creature_id: @boar, level: 20}

    assert [_] = DecorFinds.kill(profile, tier(:standard), 2.0, 1.0, draws([ratio * gear * 1.9, 0.0]))
    assert [] = DecorFinds.kill(profile, tier(:standard), 0.0, 1.0, draws([0.0, 0.0]))

    # At 0 nothing falls, not even from a boss, whose tier has pieces of gear for sure.
    boss = %Profile{creature_id: @octog, level: 50}
    assert [_, _, _] = DecorFinds.kill(boss, tier(:group_boss), 1.0, 1.0, fn -> 0.0 end)
    assert [] = DecorFinds.kill(boss, tier(:group_boss), 0.0, 1.0, fn -> 0.0 end)
  end

  test "the setting for decor alone moves a boss's chance too, and at 0 nothing gives decor" do
    boss = %Profile{creature_id: @octog, level: 50}
    chance = DecorSources.boss(@octog).ratio * DecorFinds.expected_gear(tier(:raid_boss), 1.0)
    # (no world decor; then the boss's chance and the pick)
    roll = &DecorFinds.kill(boss, tier(:raid_boss), 1.0, &1, draws([0.999, &2]))

    assert [_] = roll.(1.0, chance * 0.9)
    assert [] = roll.(0.5, chance * 0.9)
    assert [_] = roll.(0.5, chance * 0.4)

    none = fn -> 0.0 end
    assert [] = DecorFinds.kill(boss, tier(:raid_boss), 1.0, 0, none)
    assert [_] = DecorFinds.event(146, none, 1.0)
    assert [] = DecorFinds.event(146, none, 0)
    assert [_, _] = DecorFinds.match(none, 1.0)
    assert [] = DecorFinds.match(none, 0)

    %{tier: tier} = DecorSources.challenge(631)
    assert [_] = DecorFinds.challenge(631, tier, none, 1.0)
    assert [] = DecorFinds.challenge(631, tier, none, 0)
    assert [_] = DecorFinds.challenge(631, tier, draws([0.4, 0.0]), 0.5)
    assert [] = DecorFinds.challenge(631, tier, draws([0.6, 0.0]), 0.5)
  end

  test "a boss gives of its own list besides, by the recorded weights" do
    own = DecorSources.boss(@octog).items
    profile = %Profile{creature_id: @octog, level: 50}
    # (no world decor; then the boss's chance and the pick)
    pick = fn point ->
      DecorFinds.kill(profile, tier(:group_boss), 1.0, 1.0, draws([0.999, 0.0, point]))
    end

    assert [%{item_id: first}] = pick.(0.0)
    assert [%{item_id: last}] = pick.(0.9999)
    assert first == own |> hd() |> elem(0)
    assert last == own |> List.last() |> elem(0)
    assert Enum.any?(own, &(elem(&1, 0) == 30_696)), "the Possibly Accurate Treasure Map"
  end

  test "every boss of the list drops loot at all" do
    for id <- 1..80_000, DecorSources.boss(id) do
      profile = Profile.for_creature(id, 50)
      assert Profile.lootable?(profile), "creature #{id}"
      assert DecorFinds.expected_gear(tier(profile.tier), 1.0) > 0, "creature #{id}"
    end
  end

  test "the roller gives it with the rest of the kill" do
    profile = Profile.for_creature(@octog, 50)
    drops = Roller.roll(profile, rand: fn -> 0.0 end)
    assert Enum.count(drops, &(&1.source == :decor)) == 2
    assert Enum.count(drops, &(&1.source == :fabkit)) == 1
  end

  test "a kill gives a FABkit in its recorded proportion to the gear, after the decor" do
    %{ratio: ratio, items: [{first, _} | _]} = DecorSources.kit_world()
    gear = DecorFinds.expected_gear(tier(:standard), 1.0)
    profile = %Profile{creature_id: @boar, level: 20}
    # (no world decor; then the FABkits' chance and the pick)
    roll = &DecorFinds.kill(profile, tier(:standard), 1.0, 1.0, draws([0.999, &1, 0.0]))

    assert [%{source: :fabkit, kind: :item, count: 1, item_id: ^first}] = roll.(ratio * gear - 0.000001)
    assert [] = roll.(ratio * gear + 0.000001)
  end

  test "Forgemaster Trogun gives the Kel Voreth Underforge FABkit, as often as recorded for his gear" do
    %{ratio: ratio, items: [{31_378, _}]} = DecorSources.kit_creature(@trogun)
    profile = Profile.for_creature(@trogun, 20)
    chance = ratio * DecorFinds.expected_gear(tier(profile.tier), 1.0)
    # (no decor, the world's nor his own, and no FABkit of the world's)
    roll = &DecorFinds.kill(profile, tier(profile.tier), 1.0, 1.0, draws([0.999, 0.999, 0.999, &1, 0.0]))

    assert chance > 0.2
    assert [%{source: :fabkit, item_id: 31_378}] = roll.(chance - 0.001)
    assert [] = roll.(chance + 0.001)
  end

  test "every creature with a FABkit of its own drops loot at all" do
    for id <- 1..80_000, DecorSources.kit_creature(id) do
      profile = Profile.for_creature(id, 50)
      assert Profile.lootable?(profile), "creature #{id}"
      assert DecorFinds.expected_gear(tier(profile.tier), 1.0) > 0, "creature #{id}"
    end
  end

  test "the end chest of content gives one with its ratio as the chance" do
    %{ratio: ratio, items: items} = DecorSources.event(146)
    assert [{:item, id, 1}] = DecorFinds.event(146, draws([ratio - 0.001, 0.0]))
    assert id == items |> hd() |> elem(0)
    assert [] = DecorFinds.event(146, draws([ratio + 0.001, 0.0]))
    assert [] = DecorFinds.event(9_999_999, draws([0.0, 0.0]))
  end

  test "every end chest is of an event the server runs" do
    for id <- [419, 53, 173, 174, 146, 158, 145, 161, 157, 595] do
      assert DecorSources.event(id)
      assert is_map_key(Definitions.all(), id), "public event #{id}"
    end
  end

  test "a challenge gives one of its recorded items once its tier is reached" do
    %{tier: tier, items: items} = DecorSources.challenge(631)
    got = for point <- [0.0, 0.5, 0.999], do: DecorFinds.challenge(631, tier, draws([point]))
    assert got == Enum.map(items, &[{:item, &1, 1}])
    assert [] = DecorFinds.challenge(631, 0, draws([0.0]))
  end

  test "a home plug's challenge without recorded items gives one of a home plot's chest, no other challenge does" do
    home = DecorSources.home_challenge_items()
    challenges = for c <- BezgelorData.Store.list(:challenges), do: {c.id, Challenge.info(c.id)}

    plug =
      for {id, %{plug: p}} when is_integer(p) <- challenges, !DecorSources.challenge(id), do: id

    assert plug != []

    for id <- plug do
      assert [{:item, item, 1}] = DecorFinds.challenge(id, 1, draws([0.0]))
      assert item in home
    end

    {open_world, _} = Enum.find(challenges, &match?({_, %{plug: nil}}, &1))
    assert [] = DecorFinds.challenge(open_world, 3, draws([0.0]))
  end

  test "a match gives one now and then" do
    assert [{:item, id, 1}] = DecorFinds.match(draws([0.2, 0.0]))
    assert List.keymember?(DecorSources.matches().items, id, 0)
    assert [] = DecorFinds.match(draws([0.3]))
  end

  test "a match gives a FABkit besides, more rarely" do
    %{chance: chance, items: items} = DecorSources.kit_matches()
    assert chance < DecorSources.matches().chance / 5
    assert [{:item, id, 1}] = DecorFinds.match(draws([0.999, chance - 0.001, 0.0]))
    assert List.keymember?(items, id, 0)
    assert [] = DecorFinds.match(draws([0.999, chance + 0.001, 0.0]))
  end

  test "an expedition of the group finder gives the supplies of its medal" do
    # Infestation (world 1232) is one; 1229, the housing sky plots, is not.
    supplies = for medal <- 0..3, do: DecorFinds.expedition(:expedition, 1232, medal)

    assert supplies == [
             [{:item, 55_396, 1}],
             [{:item, 55_396, 1}],
             [{:item, 55_397, 1}],
             [{:item, 55_398, 1}]
           ]

    assert [] = DecorFinds.expedition(:expedition, 1229, 3)
    assert [] = DecorFinds.expedition(:dungeon, 1232, 3)
    assert [] = DecorFinds.expedition(nil, 1232, 3)
  end
end
