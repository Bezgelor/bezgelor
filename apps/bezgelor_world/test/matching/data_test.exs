defmodule BezgelorWorld.Matching.DataTest do
  @moduledoc "The client's matching tables as the finder reads them, roles, rules and rewards."
  use ExUnit.Case, async: true

  alias BezgelorProtocol.Packets.World.Chat.ServerChat
  alias BezgelorProtocol.Packets.World.ServerMatchingQueueResultAnnounce
  alias BezgelorWorld.Matching.{Core, Data, Result, Rewards, Roles, Rules}

  describe "tables" do
    test "the maps join the game types" do
      assert length(Data.maps()) > 80
      efte = Data.map(107)
      assert efte.name =~ "Evil from the Ether"
      assert %{match_type: 8, team_size: 5, min_level: 22, world_id: 3404} = efte
      assert %{match_type: 8, min_level: 12, world_id: 1319} = Data.map(73)
      assert Data.map(10).name =~ "Stormtalon"
    end

    test "only maps with instance data and not PvP are available" do
      assert Data.available?(Data.map(107))
      assert Data.available?(Data.map(73))
      assert Data.available?(Data.map(10))
      # the six shiphands of 2026-10-13 have instance data: Fragment Zero 72, Infestation 74, Rage Logic 75, Space Madness 76, Deep Space Exploration 77, The Gauntlet 78
      for id <- 72..78, do: assert(Data.available?(Data.map(id)), "map #{id}")
      # the holiday expeditions (97, 98) have none; map 2 is the rated Slaughterdome (rated arenas need arena teams)
      refute Data.available?(Data.map(97))
      # Crimelords of Whitevale is left out of the finder and of the random draw
      for id <- [25, 51], do: refute(Data.available?(Data.map(id)), "map #{id}")

      for veteran? <- [false, true],
          do: refute(1323 in Enum.map(Data.random_pool(2, [50], veteran?), & &1.world_id))

      refute Data.available?(Data.map(2))
    end

    test "a random queue picks available maps the levels admit" do
      ids = fn levels, vet? -> Data.random_pool(8, levels, vet?) |> Enum.map(& &1.id) |> Enum.sort() end
      assert ids.([30], false) == [72, 73, 74, 75, 107]
      assert ids.([15], false) == [72, 73]
      assert ids.([5], false) == []
      # match type 8 has no veteran maps; the veteran expeditions are types 11 and 15, for level 50 alone
      assert ids.([50], true) == []
      veteran = fn type, levels -> Data.random_pool(type, levels, true) |> Enum.map(& &1.id) |> Enum.sort() end
      assert veteran.(11, [50]) == [115, 116, 117, 118, 119, 120, 121, 130]
      assert veteran.(15, [50]) == [79, 80, 81, 82, 83, 84, 85, 106]
      assert veteran.(11, [50, 49]) == []
    end

    test "an adventure made for one side is open to that side alone" do
      {exile, dominion} = {167, 166}
      hycrest = Data.map(57).prerequisite_id
      riot = Data.map(58).prerequisite_id
      assert Data.side_met?(hycrest, exile) and not Data.side_met?(hycrest, dominion)
      assert Data.side_met?(riot, dominion) and not Data.side_met?(riot, exile)
      # The holiday expeditions ask for something else, which is not looked at here.
      for id <- [97, 98], side <- [exile, dominion], do: assert(Data.side_met?(Data.map(id).prerequisite_id, side))
    end

    test "the group finder keeps a Dominion player out of The Hycrest Insurrection, asked for or at random" do
      {exile, dominion} = {167, 166}
      core = Core.new(shuffle: & &1)
      member = fn cid, level, faction -> %{cid: cid, name: "P#{cid}", level: level, class: 1, faction: faction, online: true} end

      ask = fn members, kind ->
        req = %{
          kind: kind, party?: length(members) > 1, player: hd(members), members: members, match_type: 2,
          map_ids: if(kind == :maps, do: [57], else: []), game_type_id: 0, flags: 0, roles: Roles.dps(), prime_level: 0
        }

        {state, effects} = Core.queue(core, req, 0)
        refusals = for {:send, 1, %ServerMatchingQueueResultAnnounce{result: r}} <- effects, do: Result.name(r)
        # (a group's request waits for its members' roles first)
        maps =
          case {Core.entries_of(state, 1), Core.role_check_of(state, 1)} do
            {[entry], nil} -> entry.map_ids
            {[], %{maps: maps}} -> Enum.map(maps, & &1.id)
            {[], nil} -> []
          end

        {refusals, Enum.sort(maps)}
      end

      # It is the one adventure of level 15 to 24.
      assert {[], [57]} = ask.([member.(1, 20, exile)], :maps)
      assert {[], [57]} = ask.([member.(1, 20, exile)], :random)
      assert {[:dungeon_prerequisite], []} = ask.([member.(1, 20, dominion)], :maps)
      assert {[:not_eligible_for_random], []} = ask.([member.(1, 20, dominion)], :random)

      # At level 50 there are others to draw from.
      assert {[], maps} = ask.([member.(1, 50, exile)], :random)
      assert 57 in maps
      assert {[], others} = ask.([member.(1, 50, dominion)], :random)
      assert others == maps -- [57] and others != []

      # A group goes where every member may: one of the other side is enough.
      mixed = fn level -> [member.(1, level, exile), member.(2, level, dominion)] end
      assert {[], [57]} = ask.([member.(1, 20, exile), member.(2, 20, exile)], :random)
      assert {[:dungeon_prerequisite], []} = ask.(mixed.(20), :maps)
      assert {[:not_eligible_for_random], []} = ask.(mixed.(20), :random)
      assert {[], ^others} = ask.(mixed.(50), :random)
    end

    test "who is refused for their side is told so in chat, and what opens next" do
      dominion = %{cid: 1, name: "P1", level: 20, class: 1, faction: 166, online: true}

      lines = fn player, kind ->
        req = %{
          kind: kind, party?: false, player: player, members: [player], match_type: 2, map_ids: [57], game_type_id: 0,
          flags: 0, roles: Roles.dps(), prime_level: 0
        }

        {_state, effects} = Core.queue(Core.new(), req, 0)
        for {:send, 1, %ServerChat{text: text}} <- effects, do: text
      end

      assert lines.(dominion, :maps) == ["The Hycrest Insurrection is for Exile characters only."]

      assert lines.(dominion, :random) ==
               ["The Hycrest Insurrection is for Exile characters only. Your next adventure, War of the Wilds, opens at level 25."]

      # A refusal for another reason says nothing more than before.
      assert lines.(%{dominion | faction: 167, level: 10}, :maps) == []
      assert lines.(%{dominion | faction: 167}, :maps) == []
      # From level 25 there is another adventure to draw: no refusal, no line.
      assert lines.(%{dominion | level: 25}, :random) == []
    end

    test "who asks for an adventure that is not in the finder is told its way in" do
      player = %{cid: 1, name: "P1", level: 50, class: 1, faction: 167, online: true}

      line =
        "Crimelords of Whitevale is not in the group finder for now. The way in is the Simulation Entrance in Sim Core W-28, in Northern Wilderrun."

      ask = fn maps ->
        req = %{
          kind: :maps,
          party?: false,
          player: player,
          members: [player],
          match_type: 2,
          map_ids: maps,
          game_type_id: 0,
          flags: 0,
          roles: Roles.dps(),
          prime_level: 0
        }

        {state, effects} = Core.queue(Core.new(), req, 0)

        {for({:send, 1, %ServerChat{text: text}} <- effects, do: text),
         Enum.flat_map(Core.entries_of(state, 1), & &1.map_ids)}
      end

      assert ask.([25]) == {[line], []}
      # (ticked with another one: that one is queued for)
      assert ask.([25, 57]) == {[line], [57]}
      assert ask.([57]) == {[], [57]}
    end

    test "random rewards by match type and difficulty" do
      assert %{xpEarned: 75_000, currencyValue: 150_000} = Data.random_reward(8, 0)

      # The scaled prime types are looked up by difficulty; the client asks for 10 and 11 at 0, where they have no row.
      assert Data.random_reward(14, 1).xpEarned == 250_000
      assert Data.random_reward(10, 1) == nil
      assert Data.random_reward(11, 1) == nil
      # Adventures have a row for veteran runs only.
      assert Data.random_reward(2, 0) == nil
      assert Data.random_reward(2, 1).xpEarned == 100_000
      # Dungeons, expeditions and type 13 are looked up by difficulty too, and their only row is for normal runs.
      for type <- [1, 8, 13], do: assert(Data.random_reward(type, 1) == nil)
      # Type 12 is always looked up at 0, so a veteran run finds the row.
      assert Data.random_reward(12, 1).xpEarned == 100
    end

    test "world difficulty follows the veteran flag of the game type" do
      assert Data.difficulty(Data.map(107)) == 0
      assert Data.difficulty(Data.map(106)) == 1
    end
  end

  describe "roles" do
    test "what each class may queue as (from the client's Lua)" do
      assert Roles.eligible(1) == 0x5
      assert Roles.eligible(3) == 0x6
      assert Roles.names(0x7) == [:tank, :healer, :dps]
      assert Roles.mask([:healer, :dps]) == 0x6
      assert Roles.limit_to_class(0x7, 1) == 0x5
    end

    test "one tank, one healer, three damage dealers" do
      assert {:ok, a} = Roles.enforce([{1, 0x5}, {2, 0x6}, {3, 0x4}, {4, 0x4}, {5, 0x4}])
      assert a == %{1 => 1, 2 => 2, 3 => 4, 4 => 4, 5 => 4}
      assert :error = Roles.enforce([{1, 0x1}, {2, 0x1}])
      assert :error = Roles.enforce([{1, 0x4}, {2, 0x4}, {3, 0x4}, {4, 0x4}])
      assert :error = Roles.enforce([{1, 0}])
      # flexible members are placed where they fit: both can tank/dps, only one tank is allowed
      assert {:ok, %{1 => 1, 2 => 4}} = Roles.enforce([{1, 0x5}, {2, 0x5}])
    end

    test "which roles a team still lacks" do
      assert Roles.open(%{1 => 1, 2 => 4}, 5) == {0x6, 3}
      assert Roles.open(%{1 => 1, 2 => 2, 3 => 4, 4 => 4, 5 => 4}, 5) == {0, 0}
    end
  end

  describe "rules" do
    test "short teams: expeditions scale to one, adventures need two, dungeons are full" do
      assert Rules.min_team_size(8, 5) == 1
      assert Rules.min_team_size(2, 5) == 2
      assert Rules.min_team_size(1, 5) == 5
    end

    test "composition is enforced for dungeons and adventures, not expeditions" do
      assert Rules.composition_enforced?(1)
      assert Rules.composition_enforced?(2)
      refute Rules.composition_enforced?(8)
    end

    test "PvP match types, names and re-entry" do
      assert Rules.pvp?(3)
      refute Rules.pvp?(8)
      assert Rules.match_type(:shiphand) == 8
      assert Rules.match_type_name(8) == :shiphand
      assert Rules.can_reenter?(8)
      refute Rules.can_reenter?(0)
    end

    test "the close timer is GameFormula 656" do
      assert Rules.close_after_finish_ms() > 0
    end
  end

  describe "rewards" do
    test "the random bonus: what the Content Finder shows, by level; nothing for a normal queue" do
      match = %{match_type: 8, difficulty: 0}
      assert Rewards.random_bonus(match, false, 50) == []
      full = Rewards.random_bonus(match, true, 50)
      assert {:xp, 75_000, _} = Enum.find(full, &match?({:xp, _, _}, &1))
      assert {:currency, 1, 150_000} in full

      # Below the cap: the level-scale columns (37,500 and 75,000) times level / 50, and no item.
      assert [{:xp, 22_500, _}, {:currency, 1, 45_000}] = Rewards.random_bonus(match, true, 30)
      assert [{:xp, 4_500, _}, {:currency, 1, 9_000}] = Rewards.random_bonus(match, true, 6)

      # A dungeon at level 20: "25,000 experience and 5 gold" (GitHub #2585).
      dungeon = %{match_type: 1, difficulty: 0}
      assert [{:xp, 25_000, _}, {:currency, 1, 50_000}] = Rewards.random_bonus(dungeon, true, 20)

      # The client shows a bonus for a veteran adventure, and none for a normal one or below the cap.
      adventure = %{match_type: 2, difficulty: 1}
      assert Rewards.random_bonus(%{adventure | difficulty: 0}, true, 50) == []
      assert Rewards.random_bonus(%{adventure | difficulty: 0}, true, 30) == []
      assert Rewards.random_bonus(adventure, true, 30) == []

      assert {:xp, 100_000, _} =
               adventure |> Rewards.random_bonus(true, 50) |> Enum.find(&match?({:xp, _, _}, &1))

      # Nor for the prime types 10 and 11.
      assert Rewards.random_bonus(%{match_type: 10, difficulty: 1}, true, 50) == []
      assert Rewards.random_bonus(%{match_type: 11, difficulty: 1}, true, 50) == []
    end
  end
end
