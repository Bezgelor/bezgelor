defmodule BezgelorMod.Rulesets.RulesTest do
  @moduledoc "What the rulesets do, and how names, commands and reward lists are read: pure functions."
  use ExUnit.Case, async: true

  @moduletag :no_client_data

  alias Bezgelor.Hooks.{MayEquip, MayInteract, PlayerDeath, RestAccrual, XpAward}
  alias BezgelorMod.Rulesets
  alias BezgelorMod.Rulesets.{Command, Milestones, Rewards, Rules, Ruleset}

  @settings Bezgelor.Module.Settings.defaults(BezgelorMod.Rulesets.settings())

  defp xp(active, opts \\ []) do
    award = XpAward.new(101, 2, [source: :kill, character_id: 1] ++ opts)
    Rules.xp(award, active, @settings)
  end

  describe "experience" do
    test "without a ruleset an award is left as it is" do
      award = XpAward.new(101, 2, source: :kill)
      assert Rules.xp(award, [], @settings) == award
    end

    test "Slow & Steady halves a kill and nothing else" do
      assert %{amount: 51, rested: true, modifiers: [rulesets: 0.5]} = xp([:slow_and_steady])

      for source <- [:quest, :explore, :event, :match, :other, :gm],
          do: assert(%{amount: 101, modifiers: []} = xp([:slow_and_steady], source: source))
    end

    test "Exhaustion leaves the amount and takes the rested bonus" do
      assert %{amount: 101, rested: false} = xp([:exhaustion])
    end

    test "every rule of every ruleset applies" do
      assert %{amount: 51, rested: false} = xp([:hardcore, :slow_and_steady, :exhaustion])
    end

    test "Lunatic gives nothing, from anywhere but a Game Master" do
      for source <- [:kill, :quest, :explore, :event, :match, :other],
          do: assert(%{amount: 0} = xp([:lunatic], source: source))

      assert %{amount: 101} = xp([:lunatic], source: :gm)
    end

    test "a Trial of Heroism pays for enemies three levels above, and for quests" do
      trial = &xp([:trial_of_heroism], [level: 10] ++ &1)
      assert %{amount: 101, rested: true} = trial.(creature_level: 13)
      assert %{amount: 0, rested: false} = trial.(creature_level: 12)
      assert %{amount: 0} = trial.(creature_level: nil)
      assert %{amount: 0} = trial.(creature_level: 13, level_adjusted: true)

      for source <- [:explore, :match], do: assert(%{amount: 0} = trial.(source: source))
      for source <- [:quest, :event, :other], do: assert(%{amount: 101} = trial.(source: source))
    end

    test "Together Forever pays for kills and matches only when nobody is missing" do
      pay = fn together, opts ->
        award = XpAward.new(101, 2, [source: :kill, place: :open] ++ opts)
        asked = %{hunted?: fn _ -> false end, together?: fn -> together end}
        Rules.xp(award, [:together_forever], @settings, asked).amount
      end

      for source <- [:kill, :match] do
        assert pay.(true, source: source) == 101
        assert pay.(false, source: source) == 0
        assert pay.(false, source: source, place: :instance) == 0
        assert pay.(false, source: source, place: :pvp) == 101
      end

      for source <- [:quest, :event, :explore, :other, :gm],
          do: assert(pay.(false, source: source) == 101)

      assert Rules.together?([2, 3], [3, 9, 2])
      refute Rules.together?([2, 3], [3, 9])
      assert Rules.together?([], [])
      refute Rules.together?(nil, [3])
    end

    test "a Boaring Adventure pays for its beasts alone, from level 6" do
      hunt = fn active, opts ->
        award = XpAward.new(101, 2, [source: :kill, creature_id: 7, level: 6] ++ opts)
        asked = %{hunted?: &(&1 == 7), together?: fn -> true end}
        Rules.xp(award, active, @settings, asked).amount
      end

      boaring = [:boaring_adventure]
      assert hunt.(boaring, []) == 101
      assert hunt.(boaring, creature_id: 8) == 0
      for source <- [:quest, :explore, :event], do: assert(hunt.(boaring, source: source) == 0)
      assert hunt.(boaring, level: 5, source: :quest) == 101
      assert hunt.(boaring, source: :gm) == 101

      # With a Trial of Heroism a beast has to be strong as well.
      both = [:trial_of_heroism, :boaring_adventure]
      assert hunt.(both, creature_level: 8) == 0
      assert hunt.(both, creature_level: 9) == 101
      assert hunt.(both, creature_level: 9, creature_id: 8) == 0
    end

    test "Hardcore and Vagrant change none" do
      assert %{amount: 101, rested: true, modifiers: []} = xp([:hardcore, :vagrant])
    end
  end

  describe "a death" do
    defp death(opts \\ []),
      do: struct!(PlayerDeath, [character_id: 1, cause: :creature, place: :open] ++ opts)

    test "costs 5% of the level with Slow & Steady, and says so" do
      assert %{xp_loss: 0.05, message: message} =
               Rules.death(death(), [:slow_and_steady], @settings)

      assert message =~ "up to 5%"
      assert Rules.death(death(), [:hardcore], @settings) == death()
    end

    test "adds to what another module takes, and never passes the whole level" do
      before = death(xp_loss: 0.98, message: "First.")

      assert %{xp_loss: 1.0, message: "First. " <> _} =
               Rules.death(before, [:slow_and_steady], @settings)
    end

    test "is a Hardcore fall to a creature, by falling, or when nothing says by what" do
      for cause <- [:creature, :fall, :unknown], place <- [:open, :instance] do
        assert Rules.fall?(death(cause: cause, place: place), [:vagrant, :hardcore])
      end

      refute Rules.fall?(death(), [:vagrant])
    end

    test "to a player, in a match, by Stuck or by a Game Master counts for nothing" do
      for opts <- [[cause: :player], [cause: :stuck], [cause: :gm], [place: :pvp]] do
        refute Rules.fall?(death(opts), [:hardcore]), inspect(opts)
        assert Rules.death(death(opts), [:slow_and_steady], @settings).xp_loss == 0.0
      end
    end

    test "shares are said without needless decimals" do
      assert Enum.map([0.05, 0.125, 1.0], &Rules.percent/1) == ["5", "12.5", "100"]
    end
  end

  test "rested experience is added for everyone but Exhaustion" do
    rest = %RestAccrual{amount: 500, source: :offline, character_id: 1}
    assert Rules.rest(rest, [:hardcore]) == rest
    assert Rules.rest(rest, [:exhaustion]).amount == 0
  end

  describe "gear" do
    defp gear(opts), do: struct!(MayEquip, [character_id: 1, item_id: 2, family_id: 2] ++ opts)

    test "a Vagrant puts on grey and white gear without runes" do
      for quality <- [1, 2], do: assert(Rules.equip(gear(quality: quality), [:vagrant]) == :ok)

      for quality <- 3..7,
          do: assert({:deny, _} = Rules.equip(gear(quality: quality), [:vagrant]))

      assert {:deny, _} = Rules.equip(gear(quality: 2, runes: 1), [:vagrant])
      assert Rules.equip(gear(quality: 6, runes: 3), [:hardcore]) == :ok
    end

    test "costumes and gathering tools are free" do
      for family <- [26, 28],
          do: assert(Rules.equip(gear(quality: 4, family_id: family), [:vagrant]) == :ok)
    end

    test "no runes go into a Vagrant's gear" do
      assert {:deny, _} = Rules.install_rune([:vagrant])
      assert Rules.install_rune([:hardcore]) == :ok
    end
  end

  describe "dealing with others" do
    defp deal(kind, opts \\ []) do
      struct!(
        MayInteract,
        [kind: kind, character_id: 1, level: 10, other_character_id: 2, other_level: 15] ++ opts
      )
    end

    defp interact(deal, mine, theirs), do: Rules.interact(deal, mine, theirs, @settings)

    test "Hardcore deals with Hardcore within the level range, whoever asks" do
      for kind <- [:trade, :group, :mail] do
        assert interact(deal(kind), [], []) == :ok
        assert interact(deal(kind), [:hardcore], [:hardcore]) == :ok
        assert {:deny, _} = interact(deal(kind), [:hardcore], [])
        assert {:deny, _} = interact(deal(kind), [:slow_and_steady], [:hardcore])
        assert {:deny, text} = interact(deal(kind, other_level: 16), [:hardcore], [:hardcore])
        assert text =~ "within 5 levels"
        assert {:deny, _} = interact(deal(kind, other_level: 4), [:hardcore], [:hardcore])
      end
    end

    test "Hardcore uses neither the market nor the group finder" do
      for kind <- [:market, :group_finder] do
        alone = deal(kind, other_character_id: nil, other_level: nil)
        assert {:deny, _} = interact(alone, [:hardcore], [])
        assert interact(alone, [:vagrant], []) == :ok
      end
    end
  end

  test "Lunatic excludes the rulesets about earning experience, both ways" do
    for other <- [:slow_and_steady, :exhaustion, :trial_of_heroism, :boaring_adventure] do
      assert Rules.conflict(:lunatic, [:hardcore, other]) == other
      assert Rules.conflict(other, [:lunatic]) == :lunatic
    end

    assert Rules.conflict(:lunatic, [:hardcore, :vagrant]) == nil
    assert Rules.conflict(:exhaustion, [:slow_and_steady, :hardcore, :vagrant]) == nil
  end

  describe "the words typed" do
    test "name a ruleset however they are written" do
      for words <- [["slow"], ["Slow", "&", "Steady"], ["slow", "and", "steady"], ["SLOW&STEADY"]],
          do: assert({:ok, %{id: :slow_and_steady}} = Ruleset.named(words))

      for words <- [[], ["steady"], ["and"], ["hard"]], do: assert(Ruleset.named(words) == :error)
    end

    test "say what is asked for" do
      assert Command.parse([]) == :list
      assert {:explain, %{id: :hardcore}} = Command.parse(["Hardcore"])
      assert {:join, %{id: :slow_and_steady}} = Command.parse(~w(slow and steady confirm))
      assert {:ask_leave, %{id: :hardcore}} = Command.parse(~w(hardcore leave))
      assert {:leave, %{id: :hardcore}} = Command.parse(~w(hardcore Leave CONFIRM))
      assert {:top, %{id: :lunatic}} = Command.parse(~w(lunatic top))
      assert Command.parse(~w(public on)) == {:public, :on}
      assert Command.parse(~w(public)) == {:public, nil}
      assert Command.parse(~w(restore Ann Bee)) == {:restore, "Ann Bee"}
      assert Command.parse(~w(war)) == {:unknown, "war"}
      assert {:join, %{id: :trial_of_heroism}} = Command.parse(~w(trial of heroism confirm))
      assert {:explain, %{id: :boaring_adventure}} = Command.parse(~w(boaring))
    end
  end

  describe "a reward list" do
    test "is read, and what cannot be read is left out" do
      assert Rewards.parse(" 10 = item:5 ; 50=title:78, item:9x2 ") ==
               [{"10", [{:item, 5, 1}]}, {"50", [{:title, 78}, {:item, 9, 2}]}]

      assert Rewards.parse("10=item:x;=item:1;20;30=pet:5,item:0,item:4x0;40=item:6") ==
               [{"40", [{:item, 6, 1}]}]

      assert Rewards.parse("") == []
    end

    test "reads what it wrote" do
      gifts = [{:title, 78}, {:item, 9, 2}, {:item, 5, 1}]
      assert gifts |> Rewards.encode() |> Rewards.gifts() == gifts
    end

    test "gives the levels reached, and no milestone" do
      list = Rewards.parse("10=item:1;20=item:2;quests=item:3")
      assert Rewards.due(list, 1, 9) == []
      assert [{"10", _}] = Rewards.due(list, 1, 19)
      assert [{"10", _}, {"20", _}] = Rewards.due(list, 1, 20)
      # Levels from before the run earn nothing.
      assert [{"20", _}] = Rewards.due(list, 10, 20)
    end
  end

  describe "the module as shipped" do
    test "offers nothing" do
      for id <- Ruleset.ids(), do: assert(@settings[Ruleset.offer_key(id)] == false)
    end

    test "has a reward at every level and milestone its lists name" do
      keys = fn id ->
        Enum.map(Rewards.parse(@settings[Ruleset.rewards_key(id)]), &elem(&1, 0))
      end

      assert keys.(:hardcore) == ~w(10 20 30 40 50)
      assert keys.(:slow_and_steady) == ~w(10 20 30 40 50)
      assert keys.(:vagrant) == ~w(50)
      assert keys.(:trial_of_heroism) == ~w(48)
      assert keys.(:boaring_adventure) == ~w(50)
      assert keys.(:lunatic) == Enum.map(Milestones.goals(), &elem(&1, 0))
    end

    test "has more for two combinations" do
      keys = fn id ->
        Enum.map(Rewards.parse(@settings[Ruleset.combined_key(id)]), &elem(&1, 0))
      end

      assert keys.(:trial_of_heroism) == ~w(10 20 30 40 48)
      assert keys.(:boaring_adventure) == ~w(50)
      for %{with: others} <- Ruleset.all(), id <- others, do: assert(id in Ruleset.ids())
    end

    test "each side can explore as many zones as the milestone asks for" do
      # Three of its own and the eight both sides share.
      assert length(Milestones.zones()) == 14
      assert @settings.lunatic_zones == 11
    end

    test "every setting has a default inside its bounds" do
      for {key, spec} <- Rulesets.settings() do
        assert {:ok, _} = Bezgelor.Module.Settings.cast(spec, spec[:default]), inspect(key)
      end
    end
  end
end
