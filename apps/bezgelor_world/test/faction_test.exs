defmodule BezgelorWorld.FactionTest do
  use ExUnit.Case, async: true

  alias BezgelorWorld.Faction

  # Client factions (Faction2): 165 Player (parent of) 166 Dominion and 167
  # Exiles; 164 NPC (parent of) 170 Dominion NPC and 171 Exile NPC; 219
  # "Friendly To All"; 1441/1442 the New Player Experience's sim enemies.
  @dominion 166
  @exile 167

  test "hostile creatures may attack (and be attacked by) players" do
    assert Faction.disposition(171, @dominion) == :hostile
    assert Faction.can_attack?(@dominion, 171)
  end

  test "a creature's own view: Friendly To All never attacks a player first" do
    # 219 is friends (Beloved) with 165, the parent of both player factions.
    assert Faction.disposition(219, @dominion) == :friendly
    refute Faction.can_attack?(@dominion, 219)
    assert Faction.client_disposition(219, @exile) == :friendly
  end

  test "Exile and Dominion are hostile to each other" do
    assert Faction.disposition(@exile, @dominion) == :hostile
    assert Faction.disposition(@dominion, @exile) == :hostile
  end

  test "unknown factions are neutral" do
    assert Faction.disposition(0, @dominion) == :neutral
  end

  test "FactionLevel to disposition" do
    assert Faction.level_disposition(0) == :hostile
    assert Faction.level_disposition(2) == :hostile
    assert Faction.level_disposition(3) == :neutral
    assert Faction.level_disposition(7) == :neutral
    assert Faction.level_disposition(8) == :friendly
    assert Faction.level_disposition(10) == :friendly
  end

  describe "the client's rule (CFactionTable::GetFactionLevel)" do
    test "only the unit's own rows count: a player sees Friendly To All as neutral" do
      # No row of 167, 165 towards 219: Neutral (5), although 219's own row says Beloved.
      assert Faction.client_level(@exile, 219) == 5
      assert Faction.client_level(@dominion, 219) == 5
      assert Faction.client_level(219, @exile) == 10
    end

    test "rows of the unit's faction and its ancestors, towards the target and its ancestors" do
      # 167 -> 171 Beloved, 167 -> 170 Reviled, 166 -> 170 Beloved, 166 -> 171 Reviled.
      assert Faction.client_disposition(@exile, 171) == :friendly
      assert Faction.client_disposition(@exile, 170) == :hostile
      assert Faction.client_disposition(@dominion, 170) == :friendly
      assert Faction.client_disposition(@dominion, 171) == :hostile
      # 1441 -> 167 Reviled (the sims attack Exiles); the Exiles have no row towards it.
      assert Faction.client_disposition(1441, @exile) == :hostile
      assert Faction.client_disposition(@exile, 1441) == :neutral
    end

    test "no row: Beloved towards its own faction, Neutral otherwise" do
      assert Faction.client_level(1277, 1277) == 10
      assert Faction.client_level(@exile, @exile) == 10
      assert Faction.client_level(0, 12_345_678) == 5
    end
  end

  describe "the player's reputation (asked before the rows)" do
    test "an amount with the faction or an ancestor sets the level, on the client's ladder" do
      # 255 Protostar (parent 232): no row of the Exiles towards either.
      assert Faction.client_level(@exile, 255) == 5
      assert Faction.client_level(@exile, 255, %{255 => 8_000.0}) == 8
      assert Faction.client_disposition(@exile, 255, %{232 => 8_000.0}) == :friendly
      assert Faction.client_disposition(@exile, 255, %{255 => -40_000.0}) == :hostile
      # The target's own amount beats its ancestor's.
      assert Faction.client_level(@exile, 255, %{255 => 0.0, 232 => 40_000.0}) == 5
    end

    test "reputation beats the rows (the Exile NPCs at Reviled)" do
      assert Faction.client_disposition(@exile, 171) == :friendly
      assert Faction.client_disposition(@exile, 171, %{171 => -40_000.0}) == :hostile
    end
  end

  describe "units_hostile?/2" do
    @player %{type: :player, faction: @exile}

    test "a player may hit a Friendly To All kill target, and it may hit back" do
      turret = %{type: :creature, faction: 219, creature_id: 73_494}
      assert Faction.units_hostile?(@player, turret)
      assert Faction.units_hostile?(turret, @player)
    end

    test "a Friendly To All creature no content asks to kill is at peace (report 26)" do
      # 11172 Crash Survivor (Northern Wilds): a Discharge at a yeti beside it hit it.
      survivor = %{type: :creature, faction: 219, creature_id: 11_172}
      refute Faction.kill_target?(11_172)
      assert Faction.at_peace?(@exile, %{}, survivor)
      refute Faction.units_hostile?(@player, survivor)
      refute Faction.units_hostile?(%{@player | faction: @dominion}, survivor)
      # One way only: a 219 unit's own (scripted) spells still reach the player (the NPE's
      # mines 73463/73667/73668 go off on a player inside their telegraph).
      assert Faction.units_hostile?(survivor, @player)

      assert Faction.units_hostile?(%{type: :creature, faction: 219, creature_id: 73_463}, @player)
      # A local faction's creature stays at peace both ways.
      refute Faction.units_hostile?(%{type: :creature, faction: 255, creature_id: 13_821}, @player)
      # A unit with no creature row is no kill target either.
      refute Faction.units_hostile?(@player, %{type: :creature, faction: 219})
    end

    test "the Overbot of Crimelords of Whitevale, spawned Friendly To All, can be fought on both difficulties" do
      # A unit of event 367 (objective 1400 names it in no table). It was a kill target only by chance: 23809 is also
      # the number of a kill cluster (8354 of quest 5578).
      for id <- [23_809, 52_097], side <- [166, 167] do
        overbot = %{type: :creature, faction: 219, creature_id: id}
        assert Faction.kill_target?(id)
        assert Faction.units_hostile?(%{type: :player, faction: side, reputation: %{}}, overbot)
      end
    end

    test "kill targets: quests, challenges, public events and Soldier holdouts" do
      # Q5905's Skeledroid Scrapper (219, KillTargetGroup), the NPE construct (219, KillCreature).
      assert Faction.kill_target?(26_326)
      assert Faction.kill_target?(73_499)
      # A Combat challenge's TargetGroup (Prehistoric Pumera, 219, Whitevale).
      assert Faction.kill_target?(19_968)
      # A holdout's attacker (M1009 Exile Warbot, 219 by its row): the soldier must stop it.
      assert Faction.kill_target?(23_638)
      # Not one who looks on as every player's friend (M2079 Protostar Honey Hunter, 219).
      refute Faction.kill_target?(42_729)
      refute Faction.units_hostile?(@player, %{type: :creature, faction: 219, creature_id: 42_729})
      # Not a thing of the same holdout (its Honeyhive, an object of difficulty 0).
      refute Faction.kill_target?(37_224)
    end

    # Exact Change 3.0 (46483, veteran 69204; Friendly To All), the last wave of Space Madness's lab, could be hurt by
    # nobody and the mission stopped there. The units are read from the documents as their scripts spawn them
    # (`Scripts.Shiphand`): of the faction the block names, else of their row's.
    test "whoever a wave of an expedition sends can be fought, by both factions, on normal and on veteran" do
      sent =
        for %{"shiphand" => shiphand, "slug" => slug} <- BezgelorData.Instances.all(),
            {creature, faction} <- expedition_waves(shiphand),
            id <- if(is_map(creature), do: Map.values(creature), else: [creature]) do
          {:ok, row} = BezgelorData.Store.get_creature_full(id)
          {slug, id, faction || row.factionId}
        end

      assert {"space-madness", 46_483, 219} in sent
      assert {"space-madness", 69_204, 219} in sent
      assert length(Enum.uniq(sent)) > 60

      at_peace =
        for {slug, id, faction} <- Enum.uniq(sent),
            side <- [@dominion, @exile],
            not Faction.units_hostile?(%{@player | faction: side}, %{
              type: :creature,
              faction: faction,
              creature_id: id
            }),
            do: {slug, id, side}

      assert at_peace == []
    end

    test "the crew and the friends of an expedition cannot be fought" do
      # Space Madness's Panicked and Hallucinating Workers (219, like Exact Change 3.0) and Captain Hugo, whom the waves
      # of Fragment Zero attack (466).
      friends =
        for(id <- [46_062, 46_063, 45_903, 45_904], do: {id, 219}) ++
          [{68_860, 466}, {69_695, 466}]

      for {id, faction} <- friends, side <- [@dominion, @exile] do
        refute Faction.kill_target?(id), "creature #{id} is a kill target"

        refute Faction.units_hostile?(%{@player | faction: side}, %{
                 type: :creature,
                 faction: faction,
                 creature_id: id
               })
      end
    end

    # Reports 84 and 168 (damage also in 73 and 81): captives the player is sent to free took
    # damage and died, and the kill counted. They are Friendly To All units with an activate
    # spell, named by an ActivateEntity (5) objective, whose kill-or-use rule made them kill
    # targets: the Captive Exile Soldiers of Q3781 (objective 4880, TargetGroup 2143) and the
    # Imprisoned Survivor of Q3668 (4745, TargetGroup 7261).
    test "a Friendly To All unit a quest asks the player to free or use is no kill target (reports 84, 168)" do
      for id <- [12_537, 21_015, 21_016, 14_124] do
        refute Faction.kill_target?(id), "creature #{id} is a kill target"
        refute Faction.units_hostile?(@player, %{type: :creature, faction: 219, creature_id: id})
        refute Faction.units_hostile?(%{@player | faction: @dominion}, %{type: :creature, faction: 219, creature_id: id})
      end

      # Fought, not freed (no activate spell): the NPE's Sim-Turrets and Eldan Defense Construct.
      for id <- [73_494, 74_862, 73_499] do
        assert Faction.kill_target?(id), "creature #{id} is no kill target"
        assert Faction.units_hostile?(@player, %{type: :creature, faction: 219, creature_id: id})
      end

      # A Combat challenge still makes one fightable (Warm-Weather Pumera, also thawed for Q5061).
      assert Faction.kill_target?(19_968)
    end

    test "freeing a captive still credits its objective" do
      alias BezgelorWorld.Quest.{ObjectiveRules, Relations}

      soldiers = %{type: 5, data: 2143, target_group: 2143}
      prisoners = %{type: 5, data: 0, target_group: 7261}

      for id <- [12_537, 21_015, 21_016] do
        assert ObjectiveRules.matches?(soldiers, {:activate, id}, Relations.target_groups(id))
      end

      assert ObjectiveRules.matches?(prisoners, {:activate, 14_124}, Relations.target_groups(14_124))
    end

    test "a neutral quest giver can't be fought; a neutral 219 Sim-Turret can" do
      # 13646 Senior Security Specialist (Protostar 255, gives quest 3891).
      giver = %{type: :creature, faction: 255, creature_id: 13_646}
      assert Faction.service_npc?(giver)
      refute Faction.units_hostile?(@player, giver)
      refute Faction.units_hostile?(giver, @player)
      # Reviled with Protostar: the player sees it hostile, quests or not.
      assert Faction.units_hostile?(Map.put(@player, :reputation, %{255 => -40_000.0}), giver)

      turret = %{type: :creature, faction: 219, creature_id: 73_494}
      refute Faction.service_npc?(turret)
      assert Faction.units_hostile?(@player, turret)

      assert Faction.units_hostile?(%{@player | faction: @dominion}, %{turret | creature_id: 74_862})
    end

    test "a local faction's creature is at peace with a player who has no reputation with it" do
      # 13821 Protostar Bot (255, no quests): Protostar's rows are Beloved towards players.
      bot = %{type: :creature, faction: 255, creature_id: 13_821}
      refute Faction.service_npc?(bot)
      refute Faction.kill_target?(13_821)
      assert Faction.at_peace?(@exile, %{}, bot)
      refute Faction.units_hostile?(@player, bot)
      refute Faction.units_hostile?(bot, @player)

      # A reputation the client shows hostile (Shunned or below: 0..2 on its ladder): fightable.
      assert Faction.units_hostile?(Map.put(@player, :reputation, %{255 => -10_000.0}), bot)
      # A reputation entry in the neutral range: no longer "no reputation".
      assert Faction.units_hostile?(Map.put(@player, :reputation, %{232 => 100.0}), bot)
    end

    test "Friendly To All and quest kill targets of local factions stay fightable" do
      assert Faction.units_hostile?(@player, %{type: :creature, faction: 219, creature_id: 73_494})
      # 7537 Shadeweb Queen (Spider Friendly 539) is a kill objective (3381).
      assert Faction.kill_target?(7_537)
      assert Faction.units_hostile?(@player, %{type: :creature, faction: 539, creature_id: 7_537})
    end

    test "a creature that is one side's friend is the other side's to kill" do
      # The striketeams of Grimvault: 56976 (1287, friendly to the Dominion) is rescued in 9323 and killed in the Exiles'
      # 9318; 56969 (1288, friendly to the Exiles) the other way round.
      striketeam = %{type: :creature, faction: 1287, creature_id: 56_976}
      crisis_crew = %{type: :creature, faction: 1288, creature_id: 56_969}
      dominion = %{@player | faction: @dominion}

      assert Faction.kill_target?(56_976) and Faction.kill_target?(56_969)
      refute Faction.units_hostile?(dominion, striketeam)
      assert Faction.units_hostile?(@player, striketeam)
      assert Faction.units_hostile?(dominion, crisis_crew)
      refute Faction.units_hostile?(@player, crisis_crew)
    end

    test "a one-sided friend its side cannot fight does not start a fight with that side either" do
      for faction <- [1250, 1251, 1287, 1288, 613, 615, 665, 865, 1030, 1441, 1442],
          side <- [@exile, @dominion],
          Faction.friend_of_one_side?(faction, side) do
        assert Faction.disposition(faction, side) == :friendly
      end

      for {side, creature, faction} <- [{@dominion, 52_906, 1250}, {@dominion, 33_721, 865}, {@exile, 24_521, 615}, {@exile, 31_872, 1030}] do
        unit = %{type: :creature, faction: faction, creature_id: creature}
        refute Faction.units_hostile?(%{@player | faction: side}, unit)
        refute Faction.units_hostile?(unit, %{@player | faction: side})
      end
    end

    test "a friend whose kill is asked of its own side stays fightable" do
      # 22821 Jagged Rock Mechanic (613, friendly to the Exiles): the target of the Soldier mission 865, which is for both sides
      # (PathMission pathMissionFactionEnum 2, PathSoldierAssassinate 15).
      assert Faction.friend_of_one_side?(613, @exile)
      assert Faction.kill_target?(22_821, @exile)
      assert Faction.units_hostile?(%{@player | faction: @exile}, %{type: :creature, faction: 613, creature_id: 22_821})
    end

    test "every quest's own side can fight what its kill steps name" do
      for q <- BezgelorData.Store.list(:quests),
          {:ok, info} <- [BezgelorWorld.Quest.Info.get(Map.get(q, :id) || Map.get(q, :ID))],
          side =
            %{0 => @exile, 1 => @dominion}[
              BezgelorWorld.Quest.Info.field(info, :questPlayerFactionEnum)
            ],
          objective <- info.objectives,
          objective.type in [2, 8],
          creature_id <- [
            objective.data | BezgelorData.Paths.target_group_creatures(objective.data)
          ],
          {:ok, creature} <- [BezgelorData.Store.get_creature_full(creature_id)],
          Faction.friend_of_one_side?(creature.factionId, side),
          Faction.kill_target?(creature_id) do
        assert Faction.kill_target?(creature_id, side),
               "#{creature_id} of objective #{objective.id}"
      end
    end

    test "a vendor spawn is a service NPC" do
      assert Faction.service_npc?(%{type: :creature, faction: 219, creature_id: 73_494, vendor?: true})
    end

    test "a player's own side's NPCs stay friendly both ways" do
      guard = %{type: :creature, faction: 171}
      refute Faction.units_hostile?(@player, guard)
      refute Faction.units_hostile?(guard, @player)
      assert Faction.units_hostile?(%{type: :player, faction: @dominion}, guard)
    end

    test "a pet takes its owner's view" do
      pet = %{type: :creature, faction: @exile, owner_guid: 42}
      assert Faction.units_hostile?(pet, %{type: :creature, faction: 219, creature_id: 73_494})
      refute Faction.units_hostile?(pet, %{type: :creature, faction: 219, creature_id: 11_172})
      refute Faction.units_hostile?(pet, %{type: :creature, faction: 171})
    end

    # (a duel and a match are asked first: `Spell.Caster.damageable?/2`, `Zone.Duels`, `Pvp.Combat`)
    test "between two players' sides nobody is a foe by faction, a pet as little as its owner" do
      sides =
        for faction <- [@dominion, @exile],
            side <- [
              %{type: :player, faction: faction},
              %{type: :creature, faction: faction, creature_id: 59_846, owner_guid: faction}
            ],
            do: side

      for attacker <- sides, victim <- sides do
        refute Faction.units_hostile?(attacker, victim), "#{inspect(attacker)} is a foe of #{inspect(victim)}"
      end

      # A creature is one of either's, both ways.
      for faction <- [@dominion, @exile],
          pet = %{type: :creature, faction: faction, creature_id: 59_846, owner_guid: 42},
          foe = %{type: :creature, faction: if(faction == @dominion, do: 171, else: 170)} do
        assert Faction.units_hostile?(pet, foe)
        assert Faction.units_hostile?(foe, pet)
      end
    end

    test "between creatures, NexusForever's target.CanAttack(caster)" do
      refute Faction.units_hostile?(%{type: :creature, faction: 1441}, %{type: :creature, faction: 219})
      assert Faction.units_hostile?(%{type: :creature, faction: 170}, %{type: :creature, faction: 171})
    end

    # Found over the wire (test/e2e/boss_abilities_15_20_session_test.exs): Blade-Wind's Electrostatic Pulse
    # hurt his own Static Wisps and the Thundercall Sentinels, all of Stormtalon's faction 586, which has no
    # relationship row towards itself. The client's rule: Beloved towards its own faction.
    test "between creatures, a unit's own faction with no row is friendly: a boss's area spell spares its own adds" do
      assert Faction.disposition(586, 586) == :friendly
      refute Faction.can_attack?(586, 586)
      refute Faction.units_hostile?(%{type: :creature, faction: 586}, %{type: :creature, faction: 586})
    end
  end

  # `{creature, faction}` of a document's `shiphand` block: the units of its `waves` and of its `holdouts` (`waves`, or the
  # waves of each of its `variants`); a creature is an id or a normal and a veteran one.
  defp expedition_waves(shiphand) do
    packs = for w <- shiphand["waves"] || [], c <- w["creatures"], do: {c, w["faction"]}

    holdouts =
      for h <- shiphand["holdouts"] || [],
          waves <- h["variants"] || [h["waves"]],
          wave <- waves,
          %{"creature" => c} <- wave,
          do: {c, h["faction"]}

    packs ++ holdouts
  end
end
