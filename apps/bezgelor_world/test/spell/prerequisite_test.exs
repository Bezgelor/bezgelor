defmodule BezgelorWorld.Spell.PrerequisiteTest do
  use ExUnit.Case, async: true

  alias BezgelorWorld.Spell.Prerequisite

  # Warrior auto-attack (Spell4 55543) proxy prerequisites, all AND, type 221:
  #   23082: 18309 (Relentless Strikes) and 39339 (Menacing Strike) not on the LAS
  #   23083: 18309 on the LAS
  #   23084: 18309 not on the LAS, 39339 on it
  @relentless 18309
  @menacing 39339

  test "the two Bruiserbot summons choose one model by base faction even with a temporary faction" do
    for current <- [391, 392, 166, 167], {base, own, other} <- [{166, 30_101, 30_100}, {167, 30_100, 30_101}] do
      unit = %{faction: current, base_faction: base}
      assert Prerequisite.met?(own, unit)
      refute Prerequisite.met?(other, unit)
    end
  end

  test "no prerequisite is always met" do
    assert Prerequisite.met?(0, %{})
    assert Prerequisite.met?(nil, %{})
  end

  test "type 221 checks the Limited Action Set, with Equal/NotEqual and AND" do
    with_relentless = %{action_set: [@relentless, @menacing]}
    with_menacing = %{action_set: [@menacing]}
    neither = %{action_set: []}

    assert Prerequisite.met?(23083, with_relentless)
    refute Prerequisite.met?(23084, with_relentless)
    refute Prerequisite.met?(23082, with_relentless)

    refute Prerequisite.met?(23083, with_menacing)
    assert Prerequisite.met?(23084, with_menacing)
    refute Prerequisite.met?(23082, with_menacing)

    assert Prerequisite.met?(23082, neither)
  end

  test "type 221 is the action set, not known abilities" do
    refute Prerequisite.met?(23083, %{abilities: [@relentless], action_set: []})
  end

  # Comparison 3 is "greater than" in the client's evaluator (FUN_1404a2090:
  # `cmp r8d, r9d; seta`), not NexusForever's "greater than or equal".
  test "type 73 compares a vital: Rampage's 19411 is Kinetic Energy > 250 OR under 42908" do
    refute Prerequisite.met?(19411, %{vitals: %{}, auras: []})
    refute Prerequisite.met?(19411, %{vitals: %{6 => 250.0}, auras: []})
    assert Prerequisite.met?(19411, %{vitals: %{6 => 251.0}, auras: []})
    # The OR's other branch (type 15).
    assert Prerequisite.met?(19411, %{vitals: %{}, auras: [42908]})
  end

  test "type 15 is the spells a unit is under (none tracked yet)" do
    # Relentless Strikes' Kinetic Energy grant: not under 42908.
    assert Prerequisite.met?(24581, %{auras: []})
    refute Prerequisite.met?(24581, %{auras: [42908]})
    # Under 42908.
    refute Prerequisite.met?(19750, %{})
    assert Prerequisite.met?(19750, %{auras: [42908]})
  end

  test "type 59 counts an aura's stacks (Discharge's Power Charge, bez-dwi)" do
    # 33154: Power Charge 42569 stacks < 2; 32921: stacks == 2.
    assert Prerequisite.met?(33154, %{auras: [], aura_stacks: %{}})
    assert Prerequisite.met?(33154, %{auras: [42569], aura_stacks: %{42569 => 1}})
    refute Prerequisite.met?(33154, %{auras: [42569], aura_stacks: %{42569 => 2}})

    refute Prerequisite.met?(32921, %{auras: [42569], aura_stacks: %{42569 => 1}})
    assert Prerequisite.met?(32921, %{auras: [42569], aura_stacks: %{42569 => 2}})

    # Without :aura_stacks a listed aura counts 1.
    assert Prerequisite.met?(33154, %{auras: [42569]})
  end

  test "type 280 counts an aura's stacks, as 59 (Surgical's every second cast)" do
    # 43687: the counter 79283 below 1, and not under the Empower 79275; 43688: the counter above 0.
    none = %{auras: [], aura_stacks: %{}}
    counted = %{auras: [79_283], aura_stacks: %{79_283 => 1}}
    empowered = %{auras: [79_275], aura_stacks: %{79_275 => 1}}

    assert Prerequisite.met?(43_687, none)
    refute Prerequisite.met?(43_687, counted)
    refute Prerequisite.met?(43_687, empowered)

    refute Prerequisite.met?(43_688, none)
    assert Prerequisite.met?(43_688, counted)
    refute Prerequisite.met?(43_688, empowered)
  end

  # 43686 (Mending Probes' preferred AoE targets): type 130, NotEqual, Spell4Group 743, the
  # group of the probes' HoT 41334. The client (0x1404a2bd8 -> 0x140469a70) looks for a spell of
  # the group on the unit that the other unit cast.
  test "type 130 is a spell of a group on the unit that the other unit (the caster) cast" do
    medic = %{guid: 7}
    mine = %{auras: [41_334], aura_casters: [{41_334, 7}]}
    another_medics = %{auras: [41_334], aura_casters: [{41_334, 8}]}

    refute Prerequisite.met?(43_686, mine, medic)
    assert Prerequisite.met?(43_686, another_medics, medic)
    assert Prerequisite.met?(43_686, %{auras: [], aura_casters: []}, medic)
    # Without the other unit, NotEqual holds, as in the client.
    assert Prerequisite.met?(43_686, mine)
  end

  # 40089 (Annihilation's Tier 8 procs, tooltip 514800 "your"): type 50, Equal, Spell4 77045.
  test "type 50 of 40089 is a spell on the unit that the other unit (the caster) cast" do
    medic = %{guid: 7}
    mine = %{auras: [77_045], aura_casters: [{77_045, 7}]}
    another_medics = %{auras: [77_045], aura_casters: [{77_045, 8}]}
    both = %{auras: [77_045, 77_045], aura_casters: [{77_045, 8}, {77_045, 7}]}

    assert Prerequisite.met?(40_089, mine, medic)
    assert Prerequisite.met?(40_089, both, medic)
    refute Prerequisite.met?(40_089, another_medics, medic)
    refute Prerequisite.met?(40_089, %{auras: [], aura_casters: [{77_046, 7}]}, medic)
    refute Prerequisite.met?(40_089, mine)
  end

  # 20118 (Spell Surge): type 50, NotEqual, 47439. Every other type 50 row ignores the caster, as before.
  test "type 50 of any other prerequisite does not ask who cast the spell" do
    surge = %{auras: [47_439], aura_casters: [{47_439, 8}]}

    refute Prerequisite.met?(20_118, surge, %{guid: 7})
    assert Prerequisite.met?(20_118, %{auras: [], aura_casters: []}, %{guid: 7})
  end

  test "unknown prerequisites and unhandled types fail, as in NexusForever" do
    refute Prerequisite.met?(999_999_999, %{action_set: []})

    # Find an entry using only an unhandled type (e.g. Level, 2).
    {:ok, entry} =
      BezgelorData.Store.list(:prerequisites)
      |> Enum.find(
        &(&1.prerequisiteTypeId0 == 2 and &1.prerequisiteTypeId1 == 0 and
            Map.get(&1, :flags, 0) == 0)
      )
      |> then(&{:ok, &1})

    refute Prerequisite.met?(entry.id, %{action_set: [], abilities: []})
  end

  # The fixes the semantic registry's client reading proved
  # (apps/bezgelor_data/priv/semantics/prerequisites.json; WildStar64.exe
  # 1.7.8.16042, evaluator FUN_1404a1ca0 / FUN_1404a2100).
  describe "as the client evaluates" do
    alias BezgelorWorld.Quest.QuestLog

    # AchievementState (0x14049f770): completion (1 or 0) compared with `value`.
    test "type 7 compares the achievement's completion with value (22592, 10053, 23127, 2239, 19791)" do
      none = %{achievements: MapSet.new()}

      # 22592: 1151, 1172, 1270 all "== 0" (no Novice Weaponsmith, Armorer, Outfitter).
      assert Prerequisite.met?(22592, none)
      refute Prerequisite.met?(22592, %{achievements: MapSet.new([1151])})

      # 10053: 1730 "== 1" (the Crimson Isle Ship Controls): unchanged.
      refute Prerequisite.met?(10053, none)
      assert Prerequisite.met?(10053, %{achievements: MapSet.new([1730])})

      # 23127: 4243 "!= 1": holds while it is not completed.
      assert Prerequisite.met?(23127, none)
      refute Prerequisite.met?(23127, %{achievements: MapSet.new([4243])})

      # 2239: 367 "== 3" can never be true.
      refute Prerequisite.met?(2239, none)
      refute Prerequisite.met?(2239, %{achievements: MapSet.new([367])})

      # 19791 (Bone Cage gossip): 3178 "== 0" AND BaseFaction 167.
      assert Prerequisite.met?(19791, %{achievements: MapSet.new(), faction: 167})
      refute Prerequisite.met?(19791, %{achievements: MapSet.new([3178]), faction: 167})
    end

    test "comparisons 3-6 are >, >=, <, <= (627: level 4/50, 391: 3/8, 76: 6/5, 4106: 5/1)" do
      assert Prerequisite.met?(627, %{level: 50})
      refute Prerequisite.met?(627, %{level: 49})
      refute Prerequisite.met?(391, %{level: 8})
      assert Prerequisite.met?(391, %{level: 9})
      assert Prerequisite.met?(76, %{level: 5})
      refute Prerequisite.met?(76, %{level: 6})
      # "level < 1" never holds; NexusForever's "<= 1" would at level 1.
      refute Prerequisite.met?(4106, %{level: 1})
    end

    test "type 71 (VitalPercent) is a vital as a percentage of its maximum (client 0x1404a4e30)" do
      # 7371: Health (1) < 34%.
      assert Prerequisite.met?(7371, %{health: 330, max_health: 1000})
      refute Prerequisite.met?(7371, %{health: 340, max_health: 1000})
      # 20342: Shield (3) < 100%.
      assert Prerequisite.met?(20_342, %{shield: 50, max_shield: 100})
      refute Prerequisite.met?(20_342, %{shield: 100, max_shield: 100})
      # 6909: Resource1 (6) < 50%, its maximum the property ResourceMax_1 (10).
      assert Prerequisite.met?(6909, %{vitals: %{6 => 40.0}, properties: %{10 => 100.0}})
      refute Prerequisite.met?(6909, %{vitals: %{6 => 60.0}, properties: %{10 => 100.0}})
      # 15715: Focus (15) <= 10%, its maximum BaseFocusPool (5).
      assert Prerequisite.met?(15_715, %{vitals: %{15 => 100.0}, properties: %{5 => 1000.0}})
      # No maximum: the ordered comparison fails.
      refute Prerequisite.met?(7371, %{health: 0, max_health: 0})
    end

    test "type 12 (DeadState) is whether the unit is dead (client 0x14049c800)" do
      # 896: Equal 0, a living unit; 21: Equal 1, a dead one.
      assert Prerequisite.met?(896, %{alive?: true, health: 100})
      refute Prerequisite.met?(896, %{alive?: false, health: 0})
      assert Prerequisite.met?(21, %{alive?: false, health: 0})
      refute Prerequisite.met?(21, %{alive?: true, health: 100})
      # Without the flag, no health is dead.
      assert Prerequisite.met?(21, %{health: 0})
    end

    test "type 246 (Inventory) is an item held, the bank included (client 0x14049d240)" do
      # 33391: NotEqual 40689.
      assert Prerequisite.met?(33_391, %{items: [1, 2]})
      refute Prerequisite.met?(33_391, %{items: [40_689]})
      refute Prerequisite.met?(33_391, %{items: [], bank_items: [40_689]})
    end

    test "type 4 (Faction) is the unit's current faction (client 0x14049c620)" do
      # 1716: Equal 219.
      assert Prerequisite.met?(1716, %{faction: 219})
      refute Prerequisite.met?(1716, %{faction: 166})
    end

    test "types 69 and 74 are a challenge activated and unlocked (client 0x14049f990, 0x14049fa80)" do
      # 4974: challenge 39 activated (Equal); 4973: challenge 39 not unlocked (NotEqual).
      none = %{challenges_activated: MapSet.new(), challenges_unlocked: MapSet.new()}
      active = %{challenges_activated: MapSet.new([39]), challenges_unlocked: MapSet.new([39])}
      refute Prerequisite.met?(4974, none)
      assert Prerequisite.met?(4974, active)
      assert Prerequisite.met?(4973, none)
      refute Prerequisite.met?(4973, %{none | challenges_unlocked: MapSet.new([39])})
    end

    test "type 190 (PetFlair) is a flair the player has unlocked, false for any other unit (client 0x1404a14d0)" do
      # 37867: NotEqual flair 105.
      assert Prerequisite.met?(37_867, %{type: :player, pet_flairs: [1]})
      refute Prerequisite.met?(37_867, %{type: :player, pet_flairs: [105]})
      refute Prerequisite.met?(37_867, %{type: :creature, pet_flairs: []})
    end

    test "type 5 (Reputation) compares the reputation with a faction (client 0x1404a25aa)" do
      # 55: Faction2 260 >= 8000.
      assert Prerequisite.met?(55, %{reputation: %{260 => 8000.0}})
      refute Prerequisite.met?(55, %{reputation: %{260 => 7999.0}})
      refute Prerequisite.met?(55, %{reputation: %{}})
    end

    test "type 231 (UnlockedAmp) is an AMP the player has unlocked (client 0x14049d7b0)" do
      # 28243: NotEqual AMP 400.
      assert Prerequisite.met?(28_243, %{type: :player, unlocked_amp_ids: [1]})
      refute Prerequisite.met?(28_243, %{type: :player, unlocked_amp_ids: [400]})
      refute Prerequisite.met?(28_243, %{type: :creature})
    end

    test "type 245 (DyeKnown) is a dye the account knows (client 0x1404a1790)" do
      # 31656: NotEqual DyeColorRamp 2.
      assert Prerequisite.met?(31_656, %{type: :player, known_dye_ramps: MapSet.new()})
      refute Prerequisite.met?(31_656, %{type: :player, known_dye_ramps: MapSet.new([2])})
      refute Prerequisite.met?(31_656, %{type: :creature})
    end

    test "type 275 (CostumeUnlocked) is a costume item the account has unlocked (client 0x1404a17e0)" do
      # 39481's second condition: NotEqual costume item 77686.
      assert {:ok, _, [_, {{275, 2, 77_686, 0}, true}]} =
               Prerequisite.trace(39_481, %{type: :player, costume_unlocks: []})

      assert {:ok, _, [_, {{275, 2, 77_686, 0}, false}]} =
               Prerequisite.trace(39_481, %{type: :player, costume_unlocks: [77_686]})
    end

    test "type 270 (LoyaltyRewards) is the account's Cosmic Reward Points" do
      # 39261: 122000 or more, the step of the Cosmic Rewards that gives the sky 228's unlock item.
      assert Prerequisite.decide(39_261, %{type: :player, cosmic_points: 122_000}) == true
      assert Prerequisite.decide(39_261, %{type: :player, cosmic_points: 121_999}) == false
      refute Prerequisite.met?(39_261, %{type: :creature})

      # 39489: a second condition of fewer than 7750.
      assert {:ok, _, [_, {{270, 5, 0, 7750}, true}]} = Prerequisite.trace(39_489, %{type: :player, cosmic_points: 7749})
      assert {:ok, _, [_, {{270, 5, 0, 7750}, false}]} = Prerequisite.trace(39_489, %{type: :player, cosmic_points: 7750})
    end

    test "type 94 (ChecklistUnit) is the other unit's checklist bit of a quest objective (client 0x14049f5b0)" do
      alias BezgelorWorld.Quest.QuestLog

      # 11688: objective 1 of quest 6780 ("Lighting the Way") active, and the flare's bit clear.
      log = fn checklist ->
        QuestLog.new([%{id: 6780, state: QuestLog.state(:accepted), objectives: [0, 1], checklist: checklist}])
      end

      flare = %{type: :creature, quest_checklist_idx: 2}
      unit = fn checklist -> %{type: :player, quests: log.(checklist), prerequisite_other_unit: flare} end

      assert {:ok, _, [_, {{94, 2, 6780, 1}, true}]} = Prerequisite.trace(11_688, unit.(%{1 => 0b001}))
      assert {:ok, _, [_, {{94, 2, 6780, 1}, false}]} = Prerequisite.trace(11_688, unit.(%{1 => 0b100}))

      # No non-player unit: Equal fails, NotEqual holds.
      assert {:ok, _, [_, {{94, 2, 6780, 1}, true}]} =
               Prerequisite.trace(11_688, %{type: :player, quests: log.(%{1 => 0b100})})
    end

    test "path prerequisites 54, 67, 91 and 155 read the client's path manager" do
      mission = fn type, completed, flags ->
        %{row: %{pathMissionTypeEnum: type}, progress: %{completed: completed, state_flags: flags, objective_flags: 0}}
      end

      # 91 (23551): the active path's level >= 21.
      assert Prerequisite.met?(23_551, %{path_level: 21, path_missions: %{}})
      refute Prerequisite.met?(23_551, %{path_level: 20, path_missions: %{}})

      # 67 (5907): mission 665 (Demolition) not complete.
      assert Prerequisite.met?(5907, %{path_missions: %{665 => mission.(5, false, 0)}})
      refute Prerequisite.met?(5907, %{path_missions: %{665 => mission.(5, true, 0)}})
      assert Prerequisite.met?(5907, %{path_missions: %{}})

      # 155 (9430): mission 36 (Vista) in state 4, complete.
      assert Prerequisite.met?(9430, %{path_missions: %{36 => mission.(15, true, 0)}})
      refute Prerequisite.met?(9430, %{path_missions: %{36 => mission.(15, false, 0)}})

      # 54 (2382): mission 43 (an Area) known; 2670: mission 33 (a Holdout) under way.
      assert Prerequisite.met?(2382, %{path_missions: %{43 => mission.(3, false, 0)}})
      refute Prerequisite.met?(2382, %{path_missions: %{}})
      refute Prerequisite.met?(2670, %{path_missions: %{33 => mission.(0, false, 0)}})
      assert Prerequisite.met?(2670, %{path_missions: %{33 => mission.(0, false, 1)}})
    end

    test "types 53 and 61: the current path episode, and how many of an episode's missions are complete" do
      # 53 (3328, OR): the current episode is 28 or 29.
      assert Prerequisite.met?(3328, %{path_episode: 28})
      assert Prerequisite.met?(3328, %{path_episode: 29})
      refute Prerequisite.met?(3328, %{path_episode: 30})
      refute Prerequisite.met?(3328, %{path_episode: nil})

      # 61 (3661): exactly one mission of episode 41 (Exile) complete, and path 2.
      unit = fn completed -> %{path: 2, path_completed: MapSet.new(completed), path_faction: 167, path_episode: 0} end
      assert Prerequisite.met?(3661, unit.([201]))
      refute Prerequisite.met?(3661, unit.([]))
      refute Prerequisite.met?(3661, unit.([201, 218]))
      # Episode 41's missions are Exile ones: a Dominion player has none of them.
      refute Prerequisite.met?(3661, %{unit.([201]) | path_faction: 166})
      # A mission of another episode doesn't count.
      refute Prerequisite.met?(3661, unit.([860]))
    end

    test "types 10, 13, 51, 196 and 215 (community table of the client's processors, read in the client)" do
      # 1917: display gender 1; 20: gender 0.
      assert Prerequisite.met?(1917, %{type: :player, sex: 1})
      refute Prerequisite.met?(1917, %{type: :player, sex: 0})
      # 6489: item 12877 equipped.
      assert Prerequisite.met?(6489, %{equipped_items: MapSet.new([12_877])})
      refute Prerequisite.met?(6489, %{equipped_items: MapSet.new()})
      # 3040: two of item 6747.
      assert Prerequisite.met?(3040, %{item_counts: %{6747 => 2}})
      refute Prerequisite.met?(3040, %{item_counts: %{6747 => 1}})
      # 10374: UnitRace 121; a creature without one reads 0.
      assert Prerequisite.met?(10_374, %{type: :creature, unit_race: 121})
      refute Prerequisite.met?(10_374, %{type: :creature})
      # 19458: not UnitRace 149, the spiders.
      assert Prerequisite.met?(19_458, %{type: :creature, unit_race: 97})
      refute Prerequisite.met?(19_458, %{type: :creature, unit_race: 149})
      # 23408: shield > 75%.
      assert Prerequisite.met?(23_408, %{shield: 80, max_shield: 100})
      refute Prerequisite.met?(23_408, %{shield: 75, max_shield: 100})
    end

    test "no player is a spider (UnitRace 149): the gas of a Barkblight Egg, which spares spiders, is for a player" do
      assert Prerequisite.met?(19_458, %{type: :player})
      # (the other way round, which no row of the client asks: a row of our own)
      {:ok, row} = BezgelorData.Store.get_prerequisite(19_458)
      table = :bezgelor_data_prerequisites
      :ets.insert(table, {999_149, %{row | id: 999_149, prerequisiteComparisonId0: 1}})
      on_exit(fn -> :ets.delete(table, 999_149) end)
      refute Prerequisite.met?(999_149, %{type: :player})
      assert Prerequisite.met?(999_149, %{type: :creature, unit_race: 149})

      # What race a player's unit holds is not known: any other one is no answer (19197: not a buzzbing).
      refute Prerequisite.met?(19_197, %{type: :player})
    end

    test "type 16 is the distance to a WorldLocation2 of the unit's world (client 0x14049e490)" do
      # 4621: less than 20 from location 9357; 1364's location 4694 names no row.
      {:ok, %{worldId: world, position0: x, position1: y, position2: z}} =
        BezgelorData.Store.get_world_location(9357)

      assert Prerequisite.met?(4621, %{world_id: world, position: {x + 10.0, y, z}})
      refute Prerequisite.met?(4621, %{world_id: world, position: {x + 30.0, y, z}})
      refute Prerequisite.met?(4621, %{world_id: world + 1, position: {x, y, z}})
      refute Prerequisite.met?(1364, %{world_id: world, position: {x, y, z}})
    end

    test "type 141 is being in the area of a WorldLocation2 of the unit's world (client 0x14049e540)" do
      # 31473: in 46720 (radius 60). The one NotEqual condition, 7963, names a location the client has no row of: false.
      at = fn location, dx, dy ->
        {:ok, l} = BezgelorData.Store.get_world_location(location)
        %{world_id: l.worldId, position: {l.position0 + dx * l.radius, l.position1 + dy * l.radius, l.position2}}
      end

      assert Prerequisite.met?(31_473, at.(46_720, 0.95, 0.0))
      refute Prerequisite.met?(31_473, at.(46_720, 1.05, 0.0))
      # (the height counts too)
      refute Prerequisite.met?(31_473, at.(46_720, 0.8, 0.8))
      refute Prerequisite.met?(31_473, %{at.(46_720, 0.0, 0.0) | world_id: 51})
      refute Prerequisite.met?(7963, at.(46_720, 1.05, 0.0))
    end

    test "type 107 is the other unit's bit in a path mission's objective flags (client 0x14049fff0)" do
      # 5785: mission 654, Equal.
      mission = fn flags -> %{654 => %{row: %{pathMissionTypeEnum: 17}, progress: %{completed: false, state_flags: 0, objective_flags: flags}}} end
      other = %{type: :creature, quest_checklist_idx: 3}
      assert Prerequisite.met?(5785, %{type: :player, path_missions: mission.(0b1000), prerequisite_other_unit: other})
      refute Prerequisite.met?(5785, %{type: :player, path_missions: mission.(0b0100), prerequisite_other_unit: other})
      refute Prerequisite.met?(5785, %{type: :player, path_missions: mission.(0b1000)})
    end

    test "type 125 is a challenge on cooldown (client 0x14049fac0)" do
      # 8562: challenge 287 not on cooldown.
      assert Prerequisite.met?(8562, %{challenges_on_cooldown: MapSet.new()})
      refute Prerequisite.met?(8562, %{challenges_on_cooldown: MapSet.new([287])})
    end

    test "type 177 (TrueLevel) is the unit's own level (27883: >= 30, the creature telegraphs' CC gate)" do
      assert Prerequisite.met?(27_883, %{level: 30})
      refute Prerequisite.met?(27_883, %{level: 29})
      # A unit that carries its true level apart is judged by it.
      refute Prerequisite.met?(27_883, %{level: 30, true_level: 12})
      # 26696 (quests 10642 and 10643): TrueLevel == 50.
      assert Prerequisite.met?(26_696, %{level: 50})
      refute Prerequisite.met?(26_696, %{level: 49})
    end

    test "types 110 and 220: a path mission's completed count and objective bit (clients 0x1404a00e0, 0x14049fe80)" do
      mission = fn type, flags ->
        %{row: %{pathMissionTypeEnum: type, objectId: 0}, progress: %{completed: false, state_flags: 0, objective_flags: flags}}
      end

      # 5885: mission 678's count >= 30: a Scan counts its flags as a number, an Area its bits.
      assert Prerequisite.met?(5885, %{path_missions: %{678 => mission.(2, 30)}})
      refute Prerequisite.met?(5885, %{path_missions: %{678 => mission.(3, 30)}})
      refute Prerequisite.met?(5885, %{path_missions: %{}})

      # 30169: bit 2 of mission 3209's flags; 30152 its NotEqual.
      assert Prerequisite.met?(30_169, %{path_missions: %{3209 => mission.(13, 0b100)}})
      refute Prerequisite.met?(30_169, %{path_missions: %{3209 => mission.(13, 0b011)}})
      assert Prerequisite.met?(30_152, %{path_missions: %{}})
    end

    test "type 201 is a bit of an achievement's data (client 0x14049f810)" do
      # 18966: bit 1 of achievement 2696 clear.
      assert Prerequisite.met?(18_966, %{achievement_data: %{2696 => {0b01, 0}}})
      refute Prerequisite.met?(18_966, %{achievement_data: %{2696 => {0b10, 0}}})
      assert Prerequisite.met?(18_966, %{achievement_data: %{}})
    end

    test "type 123 is a public event objective's count (client 0x1404a09d0)" do
      # 12836: objective 952's count >= 1.
      assert Prerequisite.met?(12_836, %{public_event_objective_counts: %{952 => 1}})
      refute Prerequisite.met?(12_836, %{public_event_objective_counts: %{}})
    end

    test "type 31 is a creature of a Creature2 id within range (client 0x14049ed50)" do
      # 791: a Creature2 5468 within 15; 788 its NotEqual.
      near = fn wanted, at ->
        fn id, {x, _, _}, range -> id == wanted and abs(x - at) <= range end
      end

      unit = fn at -> %{position: {0.0, 0.0, 0.0}, creature_near?: near.(5468, at)} end
      assert Prerequisite.met?(791, unit.(10.0))
      refute Prerequisite.met?(791, unit.(20.0))
      assert Prerequisite.met?(788, unit.(20.0))
      assert {:ok, _, [{_, :unhandled}]} = Prerequisite.trace(791, %{position: {0.0, 0.0, 0.0}})
    end

    test "QuestState 0 is a quest not taken, or botched, mentioned, abandoned or ignored (13264: 4834 Equal 0)" do
      assert Prerequisite.met?(13264, %{quests: QuestLog.new()})
      refute Prerequisite.met?(13264, %{quests: QuestLog.new([%{id: 4834, state: 1}])})
      refute Prerequisite.met?(13264, %{quests: QuestLog.new([%{id: 4834, state: 3}])})

      for state <- 4..7 do
        assert Prerequisite.met?(13264, %{quests: QuestLog.new([%{id: 4834, state: state}])}),
               "state #{state} reads as 0"
      end
    end

    # The save of a quest could not be read: the player has it in a state nobody knows.
    test "QuestState of an unread quest is neither equal nor not equal (13264: 4834 Equal 0; 9042 asks that 9041 is not taken)" do
      log = fn quest_id -> %{QuestLog.new() | unread: %{quest_id => true}} end
      refute Prerequisite.met?(13264, %{quests: log.(4834)})
      assert Prerequisite.met?(13264, %{quests: log.(1)})

      {:ok, info} = BezgelorWorld.Quest.Info.get(9042)
      id = BezgelorWorld.Quest.Info.field(info, :prerequisiteId)
      assert Prerequisite.met?(id, %{quests: QuestLog.new()})
      refute Prerequisite.met?(id, %{quests: log.(9041)})
    end

    test "an objective of an unread quest is not \"not done\" or \"not open\" (5029: 4525's first; 3463: 3668's third)" do
      for {id, quest_id} <- [{5029, 4525}, {3463, 3668}] do
        assert Prerequisite.met?(id, %{quests: QuestLog.new()})
        refute Prerequisite.met?(id, %{quests: %{QuestLog.new() | unread: %{quest_id => "a row"}}})
      end
    end

    test "OtherPrerequisite with comparison 0 is Equal (707: 705 OR 706, quest 2506 achieved or completed)" do
      done = %{quests: QuestLog.new([%{id: 2506, state: 3}])}
      assert Prerequisite.met?(705, done)
      assert Prerequisite.met?(707, done)
      refute Prerequisite.met?(707, %{quests: QuestLog.new()})
    end

    test "Path NotEqual (8910: path != 2)" do
      assert Prerequisite.met?(8910, %{path: 1})
      refute Prerequisite.met?(8910, %{path: 2})
    end

    test "TradeSkillProfession compares the unit's tier with the tier row's (8825: comparison 5, row 28)" do
      %{tradeSkillId: ts, tier: tier} = BezgelorData.Tradeskills.tier_row(28)
      assert Prerequisite.met?(8825, %{tradeskills: %{ts => tier - 1}})
      refute Prerequisite.met?(8825, %{tradeskills: %{ts => tier}})
    end

    test "trace/2 reports unhandled conditions without changing met?/2" do
      assert {:ok, 0, [{{2, _, _, _}, :unhandled}]} =
               Prerequisite.trace(
                 BezgelorData.Store.list(:prerequisites)
                 |> Enum.find(
                   &(&1.prerequisiteTypeId0 == 2 and &1.prerequisiteTypeId1 == 0 and &1.flags == 0)
                 )
                 |> Map.fetch!(:id),
                 %{}
               )
    end
  end

  # Types 117 and 118, decoded from the client's evaluator (FUN_1404a0540 and
  # FUN_1404a0590): an event the client knows, and an objective's status.
  describe "public event prerequisites" do
    test "117 is an event the player is in: Equal (7049: event 87), NotEqual (6967: event 81)" do
      assert Prerequisite.met?(7049, %{public_events: MapSet.new([87])})
      refute Prerequisite.met?(7049, %{public_events: MapSet.new([88])})
      refute Prerequisite.met?(6967, %{public_events: MapSet.new([81])})
      assert Prerequisite.met?(6967, %{public_events: MapSet.new([87])})
    end

    test "117 reads no value (7750: event 95 with a value of 1)" do
      assert Prerequisite.met?(7750, %{public_events: MapSet.new([95])})
      refute Prerequisite.met?(7750, %{public_events: MapSet.new()})
    end

    test "a unit that is in no event: 117 Equal fails, NotEqual holds, 118 reads status 0" do
      refute Prerequisite.met?(7049, %{})
      assert Prerequisite.met?(6967, %{})
      # 11834: objective 799 Equal 0 (Inactive); 11789: objective 399 NotEqual 0.
      assert Prerequisite.met?(11834, %{})
      refute Prerequisite.met?(11789, %{})
      # 7051: objective 212 Equal 1 (Active).
      refute Prerequisite.met?(7051, %{})
    end

    test "118 compares the objective's status: 0 Inactive, 1 Active, 2 Succeeded, 3 Failed" do
      active = %{public_event_objectives: %{212 => 1}}
      done = %{public_event_objectives: %{212 => 2}}

      assert Prerequisite.met?(7051, active)
      refute Prerequisite.met?(7051, done)

      # 7765: objective 248 Equal 2; 8263: objective 339 NotEqual 2; 9648: objective 605 Equal 3.
      assert Prerequisite.met?(7765, %{public_event_objectives: %{248 => 2}})
      refute Prerequisite.met?(7765, %{public_event_objectives: %{248 => 1}})
      refute Prerequisite.met?(8263, %{public_event_objectives: %{339 => 2}})
      assert Prerequisite.met?(8263, %{public_event_objectives: %{339 => 1}})
      assert Prerequisite.met?(9648, %{public_event_objectives: %{605 => 3}})
    end

    test "118 in an OR over objectives (7365: 78, 100 or 108 Active) and an AND (7111: not under 29067 and 60 Active)" do
      refute Prerequisite.met?(7365, %{})
      assert Prerequisite.met?(7365, %{public_event_objectives: %{100 => 1}})
      refute Prerequisite.met?(7365, %{public_event_objectives: %{100 => 2, 78 => 3}})
      assert Prerequisite.met?(7111, %{auras: [], public_event_objectives: %{60 => 1}})
      refute Prerequisite.met?(7111, %{auras: [29067], public_event_objectives: %{60 => 1}})
    end

    test "both types are evaluated, not unhandled, for a unit with or without events" do
      for id <- [7049, 6967, 7051, 8263],
          unit <- [%{}, %{public_events: MapSet.new([87]), public_event_objectives: %{212 => 1}}] do
        assert {:ok, _, [{_condition, result}]} = Prerequisite.trace(id, unit)
        assert is_boolean(result)
      end

      assert 117 in Prerequisite.handled_types()
      assert 118 in Prerequisite.handled_types()
      assert 120 in Prerequisite.handled_types()

      # 119 and 200 stay unhandled (registry: decoded, but the client objects' answers are unknown).
      for type <- [119, 200], do: refute(type in Prerequisite.handled_types())
    end

    # Type 120 (#312), FUN_1404a0760: the event is active and the team the player joined (the client's
    # PublicEvent:GetJoinedTeam) is `value`; 0 asks only for the active event.
    test "120: Gargantua's Lethargic persistence 38825 is event 852 on team 1 and in combat" do
      fighting = %{in_combat?: true, public_event_teams: %{852 => 1}}
      assert Prerequisite.met?(38_825, fighting)
      refute Prerequisite.met?(38_825, %{fighting | in_combat?: false})
      # another team, another event, no event
      refute Prerequisite.met?(38_825, %{fighting | public_event_teams: %{852 => 2}})
      refute Prerequisite.met?(38_825, %{fighting | public_event_teams: %{851 => 1}})
      refute Prerequisite.met?(38_825, %{in_combat?: true})

      assert {:ok, 0, [{{120, 1, 852, 1}, true}, {{28, 1, 0, 0}, true}]} =
               Prerequisite.trace(38_825, fighting)
    end

    test "120 with a faction team (19449: Exile and event 400 on team 3) and an OR of two events (19607)" do
      assert Prerequisite.met?(19_449, %{faction: 167, public_event_teams: %{400 => 3}})
      refute Prerequisite.met?(19_449, %{faction: 167, public_event_teams: %{400 => 2}})
      # 19607 (OR): event 396 on team 3, or event 397 on team 2
      assert Prerequisite.met?(19_607, %{public_event_teams: %{397 => 2}})
      assert Prerequisite.met?(19_607, %{public_event_teams: %{396 => 3}})
      refute Prerequisite.met?(19_607, %{public_event_teams: %{396 => 2, 397 => 3}})
    end
  end

  # Type 227, decoded from the client's evaluator (case 0xe3 -> FUN_14049d760 -> FUN_1403cdf50):
  # the AMP `objectId` is in the active action set's AMP id list; `value` is not read.
  describe "227 EldanAugmentation (the AMP gate of the level 16 class abilities)" do
    alias BezgelorData.Store

    # The Warrior's Power Link (Spell4 53599) is gated on AMP 98.
    defp power_link_gate do
      Store.get_class_spell_levels(1)
      |> Enum.find(&(&1.spell4Id == 53_599))
      |> Map.fetch!(:prerequisiteId)
    end

    test "holds when the AMP is among the unit's AMP ids, not otherwise" do
      id = power_link_gate()

      assert {:ok, %{prerequisiteTypeId0: 227, prerequisiteComparisonId0: 1, objectId0: 98}} =
               Store.get_prerequisite(id)

      assert Prerequisite.met?(id, %{amp_ids: [98]})
      assert Prerequisite.met?(id, %{amp_ids: [12, 98, 300]})
      refute Prerequisite.met?(id, %{amp_ids: [12, 300]})
      refute Prerequisite.met?(id, %{amp_ids: []})
      refute Prerequisite.met?(id, %{})
    end

    test "compares objectId, not value or the AMP's augment spell" do
      id = power_link_gate()
      {:ok, amp} = BezgelorData.Amps.get(98)
      refute Prerequisite.met?(id, %{amp_ids: [amp.spell4IdAugment]})
      refute Prerequisite.met?(id, %{amps: [amp.spell4IdAugment]})
    end

    test "every one of the 18 gates holds for exactly its own AMP" do
      gates =
        for class <- [1, 2, 3, 4, 5, 7],
            entry <- Store.get_class_spell_levels(class),
            entry.prerequisiteId != 0,
            {:ok, %{prerequisiteTypeId0: 227, objectId0: amp}} <- [
              Store.get_prerequisite(entry.prerequisiteId)
            ],
            do: {entry.prerequisiteId, amp}

      assert length(gates) == 18
      assert gates |> Enum.map(&elem(&1, 1)) |> Enum.uniq() |> length() == 18

      for {id, amp} <- gates do
        assert Prerequisite.met?(id, %{amp_ids: [amp]})
        refute Prerequisite.met?(id, %{amp_ids: List.delete(Enum.map(gates, &elem(&1, 1)), amp)})
      end
    end

    test "is a handled type, so the registry generalisation test does not call it unhandled" do
      assert {:ok, _, [{{227, 1, 98, _}, false}]} =
               Prerequisite.trace(power_link_gate(), %{amp_ids: []})

      assert {:ok, _, [{{227, 1, 98, _}, true}]} =
               Prerequisite.trace(power_link_gate(), %{amp_ids: [98]})
    end
  end
end
