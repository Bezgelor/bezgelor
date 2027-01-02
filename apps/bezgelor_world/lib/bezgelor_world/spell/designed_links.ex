defmodule BezgelorWorld.Spell.DesignedLinks do
  @moduledoc """
  Spells an ability casts that no client table links to, restored from the
  ability's own tooltip. Carbine's server cast these from data the client
  never had; each entry names its evidence.

    * Pulse Blast (Spell4Base 26468, Engineer, level 1): its tooltip says it
      generates `$(eff=95337.data02rawint)` Volatility, an effect of
      "[Hidden] Engineer - Add 15 Volatility" (Spell4 42148: VitalModifier +15
      to Resource1, only in combat), which nothing references. Without it an
      Engineer's level 1 builder builds nothing and Electrocute (8 Volatility a
      pulse) can't be cast. Cast on the caster when the last of the blast's
      three hits executes (its damage spell, Spell4Base 22522, which only
      Pulse Blast casts): an Engineer is in combat from the blast's hit on
      (`Spell.Caster`), so the first blast at a creature builds too. Cast when
      Pulse Blast's own last phase executed, before its damage spell had hit
      anything, it built nothing until the zone had put the Engineer in combat.
      From displayed Tier 4 (tier index 5) it also casts "Add 5 Volatility" (70453): text 491161
      gives "an additional `$(eff=178842.data01rawint)` Volatility" between 30 and 70, and 178842's
      own prerequisite 38896 is that range. At Tier 8 (tier index 9) it also casts "Pulse Blast - T8
      Buff" (42277), the Empower of text 491180. No live row casts either: 42277's only Proxy is in
      the "[DEPRECATED]" 42279, which nothing casts.

    * Volatile Injection (Spell4Base 25951, Engineer, level 5): its tooltip
      says "Generate `$(eff=95324.data01rawint)` Volatility every
      `$(eff=204468.tickTimeMS)`s for `$(eff=204468.durationMS)`s"; 204468 is
      the periodic Proxy of "Volatile Injection - Volatility Gain" (Spell4
      78061: +5 Volatility, Spell4 42145, every 1 s for 10 s), which nothing
      references. Cast on the caster when Volatile Injection executes.

  Found by checking every level 1-6 ability's tooltip references against the
  spells its effects and thresholds reach (2026-10-10).

    * Ricochet (Spell4Base 25626) and Bio Shell (Spell4Base 25538), Engineer
      (player reports 1076, 1854, 1855): their tooltips (texts 361760, 360858)
      generate `$(eff=72569.data02rawint)` and `$(eff=73590.data02rawint)`
      Volatility, effects of "[Hidden] Add 20 Volatility" (Spell4 35741) and
      "Add 30 Volatility" (35967), both only in combat, which no row of either
      ability casts. Cast on the caster when the ability executes.

    * Pounce with no foe in reach (Spell4Base 26865, Stalker; player reports
      596, 599, 1143, 1428): its only Proxy row casts "Pounce - Blink to
      Target" (Spell4Base 26866, ForcedMove kind 9) on the nearest foe within
      25 m (Spell4AoeTarget 42676: constraints 404). The client also has
      "Pounce - Blink no Target" (Spell4Base 26867, Spell4 42678 and tiers 2-9
      60535-60542: ForcedMove kind 3, 25 m forward in 250 ms, then the Pounce AE
      42683), which no row casts. When the cast took no foe (none of its proxies
      fired), the same tier of Blink no Target is cast on the caster
      (`unaimed/2`). Which press retail cast it on is not in the data (archive:
      the 2014-07-31 notes count Pounce among the "forward movement spells", the
      2015-05-05 notes speak of a Pounce where "no enemies are hit"), so this is
      designed. Issue 1001 expects the leap with no enemy target.

    * Engineer bot commands (GitHub #2765): while a bot is out its summon button becomes the
      bot's ability (Spell4.spell4IdPetSwitch, `Zone.Pets`): Artillerybot's "Barrage - Base"
      (Spell4Base 34051, Spell4 51365 and tiers 56267-56274), Bruiserbot's "Blitz - Base" (21192)
      and Diminisherbot's "Strobe - Base" (47569). Their only row is a Fluff. The spell that
      commands the bot is a second Spell4Base of the same name and icon ("Player Cast - Barrage",
      20884; "Player Cast - Blitz", 34410; "Strobe - Targeting", 58362): its PetCastSpell row
      has that tier's bot cast its attack (35123: summon 42814, target finder 49502), and no
      row casts it. Cast on the caster, at the same tier, when the button's spell executes
      (`on_finish/1`). The Repair Bot's Shield Boost (35657) commands its bot itself.

    * Blitz (Spell4Base 21192, the Bruiser Bot's button; tiers 35501, 56334-56341): its tooltip
      (281281) "interrupts the target and
      `$(spell=83018.aoetc)` foes within `$(spell=83018.aoeMax)`m, then commands your Bruiser Bot
      to leap to the target, dealing `$(eff=120819.input0pct)` physical damage and Taunting up to
      `$(spell=51322.aoeTc)` foes". So its command, which proxies the interrupt 83018 and has the
      bot cast its "AoE finder", whose proxy is the leap "Force Move" (21195), is cast at the unit
      Blitz took (`aimed_command?/1`), and on the caster only when it took none. That unit is the one
      the command takes (its constraints: 1 target, the closest), so the interrupt is cast round it.
      "Blitz - Proxy Damage" (55469) proxies 51322, the damage and the Taunt: cast by the bot when
      its leap has executed (`on_finish/1`). Each in the tier of the spell before it.

    * Barrage (Spell4Base 34051, the Artillerybot's button; tiers 51365, 56267-56274): its tooltip
      (465895) deals `$(eff=71574.input0pct)` damage to `$(spell=34589.aoeTc)` foes every
      `$(spell=49502.channelPulseMS)`s: 49502 is the channel the bot casts for its command. That is
      cast at the unit Barrage took, as Blitz's. The hits 34589 and 35548 are spells for a point (Spell4TargetMechanics
      19) and name the invisible unit for field spells 16623 (creature2IdPositionalAoe). So the bot channels at that
      unit, placed where its target stands as the channel begins (`field_hit/1`): the area stays there.

    * Strobe (Spell4Base 47569, the Diminisherbot's button; tiers 70593, 70673-70680): its command has the
      bot cast "Strobe - Proxy Move" (47570), whose proxy "Strobe - Move" (47622) takes it to the target, and
      there the client's rows end. Its tooltip (390920 and one per tier) "deals
      `$(eff=123310.input0pct)` technology damage to `$(spell=42963.aoeTc)` foes every
      `$(spell=42963.channelPulseMS)`s for `$(spell=42963.channelMaxMS)`s and creates a
      `$(spell=56076.aoeMax)`m field that applies Snare", the Snare being the row 131273 of 55049. 42963 is
      the channel "Strobe - Base" (27143: 42958) proxies, 55049 is "Strobe - Aura" (35782), and no row casts
      either base. The bot casts the base when its move has executed (`on_finish/1`), and the field when the
      base has, each in the tier of the spell before it. The field waits for the base because a spell cast as
      the move executes is still placed where the bot was. At Tier 8 (text 491783: foes are "pulled
      toward" the bot) the base also casts 56076, before the field: its one
      row is a Pull (133812) on 5 foes within 10 m by the move Collapse's names (72356), and no row casts it.

    * Shield Boost (Spell4Base 21307, the Repairbot's button; issue 2911): its tooltips (284889,
      490474 to 490481) "command the" Repairbot "to return to you". The spell its PetCastSpell has
      the bot cast (Spell4Base 47607), whose proxy is the move (47609), is cast at the owner
      (`owner_command?/1`): at the owner's target, as the other bots' commands are, the bot went to
      the foe. Displayed Tier 8 (text 491770) "grants a Defense: Technology and Magic Damage Taken
      reduced by `$(eff=133445.data02pctSub)`", a row of 55919 (4 s, 5 allies within 10 m of its
      caster), which no row casts: cast by the bot when that tier's move (70651) is done
      (`after_move/1`). Every tier's tooltip also has the bot "restore `$(eff=72905.input0pct)`
      shield to `$(spell=35658.aoeTc)` allies within `$(spell=35658.aoeMax)`m every
      `$(spell=35658.channelPulseMS)`s for `$(spell=35658.channelMaxMS)`s": the channel 21308 (35658
      and its tiers), which no row casts either. The bot casts it in the move's tier, at the same
      moment. The shield of the bot's swings (70622, its owner's alone) is apart (`Zone.Pets`).

    * Preparation (Spell4Base 32921, Stalker; issue 2050): its tooltips (463323 and one per tier)
      say "At the end of the channel, gain an Empower and a Defense for
      `$(eff=119526.durationMS)`s", the rows of "Preparation - Proxy Buff" (Spell4Base 32954, the
      same tiers), which no row casts. Cast on the caster when the channel ends: when it has
      run, or as soon as the player stops it, dashes or casts anything else, which always
      ends it (designed). Crowd control and death give nothing (designed).

    * Neutralize (Spell4Base 23218, Stalker): its tooltip (Spell4 38838 and its tiers) says "Each use
      increases the Suit Power cost by `$(smod=399.mod01rawInt)` for `$(eff=140721.durationMs)`s. Stacks
      `$(spell=58664.sc)` times": the ModifySpell row 140721 of "Stalker - Neutralize - Debuff" (Spell4
      58664, +5 Suit Power for Neutralize's group, 8 s; `Spell.SpellModification`), which no row of
      Neutralize casts ("Neutralize - Cost Proxy", 82549, proxies it and nothing casts that). Cast on the
      caster when Neutralize executes; a second cast adds a stack.

    * Triage (Spell4Base 16336, Medic; GitHub #1054): the tooltip of each of its nine ranks (195454,
      514687-514694) ends "and build `$(eff=96818.data01rawint)` Actuator", the one effect of "Medic -
      Add 1 Power Core" (Spell4 42568: VitalModifier +1 to Resource1 on its caster), which no row of
      Triage casts (Atomize, 41496, has a Proxy row for it). Cast on the Medic when Triage executes,
      whoever it heals. The Engineer's rows above need combat (prerequisite 903); 96818 does not.

    * Tier 8 Whirlwind (Spell4 48302, Warrior, issue 2911). Text 516891 links
      the opening damage (127215) and pull to 53597, which no row casts.
      Cast it once around the caster at the first pulse (`on_cast/1`).

    * Meditate (Spell4Base 19028, Esper, issues 1122 and 2911): from Tier 4 its tooltips say "Damage taken
      while channeling reduced by `$(eff=131893.data02pctSub)`", a row of "Esper - Meditate - T4 Damage
      Reduction" (Spell4 55281: properties 159-161 times 0.5, 5 s), which no row casts. Cast on the caster
      with its press (`on_start/1`) and taken off when the channel ends, however it ends
      (`while_channeling/1`): the row's 5 s outlast the 2 s channel of Tier 8 and any interrupted one.
      Its own caster persistence is not asked (`while_channeling?/1`).

    * Whirlwind's Swiftness (Spell4Base 19778, Warrior, every tier; issue 2911): its tooltips (texts
      251682, 452850 to 452860) promise the one of 79695 for as long as it channels. 79695,
      "Warrior - Whirlwind - Swiftness", has one row, 25% movement speed for 3 s, and no row casts
      it. Nor does one cast "Remove Swiftness" (79696), which force-removes it. It goes on and off as
      Meditate's does: the row's 3 s outlast the 2.5 s channel.

    * Regenerative Pulse (Spell4Base 23959, surged 31034, Spellslinger, issue 2911) from Tier 4 and
      at Tier 8. Text 506197: "Cooldown is only triggered if `$(spell=39646)` is cast a second time
      within `$(eff=204584.durationMS)`s"; 204584 is the 5 s Fluff row of "CD Debuff" (78082), whose
      other row sets shared cooldown 217, the ability's, to 0. 83946 proxies 78082 while the caster
      is not under 204584 (Prerequisite 36533) and 78083, which removes 78082, while it is (36534).
      Text 506198: "Restore `$(eff=205154.data01rawInt)` Spell Power to yourself", the row of 78232.
      No row casts 83946 or 78232. Cast on the caster when the ability executes, after its cooldown
      has started (`@tier_links`).

    * Disruptive Module (Spell4Base 26010, Engineer, issue 2911) from displayed Tier 4 up: text
      491707, "Increases your Shield Mitigation by `$(eff=179117.data03pct)` for
      `$(eff=179117.durationMS)`s", the one row of "Disruptive Module - T4 Buff" (Spell4 70508, only
      in combat), which no row casts. Cast on the caster when the ability executes.

    * Void Pact (Spell4Base 34372, Spellslinger, issues 990 and 2911) from displayed Tier 4 up: text
      508353, "Reduce your active Assault and Support ability cooldowns by
      `$(eff=177231.data03pctSub)`", a row of "Void Pact - CDR" (Spell4 70075: ModifySpellCooldown
      x 0.5 on spell groups 559 and 560, on its caster), which no row casts. Cast on the caster
      when the ability executes. Void Pact is in neither group, so its own cooldown stays whole.

    * Thresher (Spell4Base 34347, Engineer, issues 990 and 2911) from displayed Tier 4 up: text
      491714, "Applies a buff that decreases $(spell=52133)'s Volatility cost by
      `$(spell=70549.lasData00pct)` for `$(eff=179296.durationMS)`s", the one row of "Engineer -
      Thresher - T4 Cost Mod" (Spell4 70549: ModifySpell on spell group 495, on its caster;
      `Spell.SpellModification`), which no row casts. Cast on the caster when the ability executes,
      after its own cost is paid.

    * Obstruct Vision (Spell4Base 34176, Engineer, issue 2911) from displayed Tier 4 up: text
      491787 grants Interrupt Armor "to yourself and `$(spell=70543.aoeTc)` allies within
      `$(spell=70543.aoeMax)`m": "Obstruct Vision - T4" (Spell4 70543), which no row casts. Cast by
      the caster, its area round them, when the ability executes (`on_finish_around/1`).

    * Personal Defense Unit (Spell4Base 28614, Engineer, issue 2911): its tooltips (419979 and
      490219-490226) say "Gain a Defense for `$(eff=102711.durationMS)`s and on expiration gain
      `$(eff=117263.input0pct)` Absorb for `$(eff=117263.durationMS)`s", a row of its Buff (28664)
      and the one row of its Absorb (32714), each in the ability's tier. Only "Delay Death" (70562,
      row 179343) names an Absorb, and nothing casts that. Cast on the Engineer when the
      Defense runs out (`on_expire/1`).

    * Quick Draw (Spell4Base 27638, surged 52215; Spellslinger, issue 2911). Tier 4 (text 506142):
      "Each hit grants a Swiftness for `$(eff=84403.durationMS)s`", the row of "Quick Draw - Speed
      Buff" (38940). Tier 8 (text 506143): "On channel end, grants an Empower for
      `$(eff=177990.durationMS)s`", a row of "Quick Draw - Damage Dealt Buff" (70264). No row of
      Quick Draw casts either; the one row that casts 38940 is in the deprecated Precision Fire
      (34606), next to a damage row of its own. The Swiftness is cast on the caster when a shot's
      damage spell lands on a foe (`on_hit/1`), the Empower when the cast ends (`on_finish/1`).

    * Gate (Spell4Base 20325, Spellslinger, issue 2911) from displayed Tier 4 up: text 506206,
      "In addition, grants a Swiftness for `$(eff=210600.durationMS)`s", the one row of
      "Spellslinger - Gate - Swiftness" (Spell4 79822), which no row casts. Cast on the caster when
      Gate executes, whatever it strikes.

    * Bolster (Spell4Base 19031, Esper, every tier; issue 2911): its tooltip (243895 and one per
      tier) says "If your Support Power is greater than your Assault Power generate a Psi Point".
      Spell4 87530, "Focus Point Add (1) - Caster - Combat Check", gives one Psi Point and asks for
      just that: its cast prerequisite 43986 is SupportRating above AssaultRating, in combat. No row
      casts it. Cast on the caster when Bolster executes, if the caster meets that prerequisite
      (`on_finish_if_met/2`: a linked cast's own cast prerequisites are not checked by `Spell.Caster`).

    * Epiphany (Spell4Base 63408, Esper, every tier; issue 2911): its tooltips (769823-769831) say that
      after 5 s "the thought seed manifests healing the target and up to `$(spell=87963.aoeTc)` allies ...
      and generating `$(eff=229002.data01rawint)` Psi Point": 229002 is the row of the same 87530, which
      no row of Epiphany casts. Cast on the caster, as Bolster's, when the seed's heal (63025, one cast for
      each press) executes; Tier 8's lesser seeds heal with another base (63178) and give none.

    * Tier 8 Blade Dance (Spell4 54369, Esper, issue 2911): text 507899 says "On channel end, deal
      an additional tick of damage". "Esper - Blade Dance - T8 Damage" (54385) has the channel's five
      damage rows, its AoE constraints and a cast time of one pulse (500 ms), and no row casts it.
      Cast round the caster when the channel's last pulse executes, so it hits one pulse later. A
      channel that is cut short casts nothing (designed).

    * Tier 8 Frenzy (Spell4 59832, Stalker, issue 2911): text 514857 says "Landing a hit on a foe
      grants a Defense: Increases Deflect Chance by `$(eff=97831.data03pct)` while channeling", the
      one row of "Stalker - Frenzy - Deflect Buff" (42872), on its caster and until removed. The one
      row that casts it is that of "Frenzy - Deflect Buff Proxy" (39657), which no row casts. Cast on
      the caster when a pulse's damage spell (59840) lands on a foe (`on_hit/1`), and taken off when
      the channel ends, however it ends (`while_channeling/1`).

    * Mortar Strike (Spell4Base 25739, Engineer, issue 2911) from displayed Tier 4 up: text 491672,
      under Overcharge (77119) it is free "and the cooldown is reduced by
      `$(eff=200534.data03msfabs)`s", the row of "Mortar Strike - Cooldown reduction" (77135).
      "Mortar Strike - Remove Mortar Strike" (77128) takes Overcharge off and casts 77135 50 ms later,
      both only while the caster is under Overcharge (Prerequisite 35923), and no row casts 77128.
      Cast on the caster when the ability executes, after its cooldown has started.

    * Tier 8 Flash Freeze (Spell4 48899, Spellslinger, issue 2911): text 506217 says "When the Root
      ends foes are Snared by `$(cc=141304.dataFloat00pct)` for `$(eff=141304.durationMS)`s", the one
      row of "Spellslinger - Flash Freeze - Snare" (58814), which no row casts. Cast by the
      Spellslinger at the foe when that tier's Root (49493) ends, by its time or early (`on_end/1`).

    * Tier 8 Impale (Spell4 59362, Stalker, issue 2911): text 510648 says "Regenerate
      `$(eff=142304.data02rawInt)` Suit Power if used to kill a foe", the one row of "Stalker -
      Impale - Tier 9" (59421: +12 of vital 8 on its caster), which no row casts. Cast on the caster
      when either of the rank's damage spells (59371, 59380) kills a foe, once for each press
      (`on_kill/1`).

    * Jolt (Spell4Base 35468, Warrior, issue 2911) from displayed Tier 4 up: text 516913, "Grants you
      a Threaten for `$(eff=118354.durationMS)`s", the one row of "Warrior - Jolt - Threaten T4" (Spell4
      49855: threat x1.2, 3 s, aimed at the primary target). Only the "[DEPRECATED]" Cannon Volley
      (49823-49847) and a quest's teleport (79761) name it. Cast with the Warrior as its target when
      Jolt executes, hit or not (`on_finish_self/1`): Atomic Surge's Threaten (57616) is a caster-aimed
      Proxy of its own, and the Threatens that need a hit say so ("Landing a hit grants", 530912).

    * Tier 8 Relentless Strikes (Spell4Base 18309 and its combo's later hits 18310, 18311 and 55309;
      Warrior, issue 2911): text 509188 promises Kinetic Boost (55534) on the third use of the ability,
      for the 3 s of row 132539. "Relentless Strikes - Counter - T8" (77319) counts the uses: a mark of
      3 s, two stacks at most, whose own Proxy casts 55534 while the caster has two and is in combat
      (Prerequisite 36077), and 55534 takes the marks off. No row casts 77319. Cast on the caster when
      a hit of the combo executes.

    * Magnum's void casing (Spell4Base 63078, Spell Surge 63193, Spellslinger; issue 2911): text
      767524 promises half of Magnum's cooldown back, and with Spell Surge 20% damage for 7.5 s, to
      who catches it. That is "Magnum - Recharge" (88041, surged 88308), which no row casts: `casing/1`.

    * Fusion Probe (Spell4Base 63410, Medic, issue 2911): each rank launches the probe (63021) while its
      Medic is not under "Active Probe Fluff" (88570, Prerequisite 44533) and looks for one to detonate
      while they are (44532). 88570 also has the rows that make Crisis Wave and Flash crit at Tier 8
      (231975, 231980; text 769874, "while you have an active" probe; `Spell.ForcedAction`). "Remove
      Fluff" (88590) takes 88570 off. No row casts either. Cast on the Medic: the marker when the launch
      executes, the removal when a detonation (63022) does.

  Crafted food casts the buff its tooltip promises after eating when the meal's
  channel ends (`BezgelorWorld.Spell.FoodBuffs`, links derived by
  `tools/food_buffs.py`).
  """

  alias BezgelorCore.Telegraph
  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{FoodBuffs, Prerequisite, SupportEffects}

  @links %{
    22522 => [42148],
    25951 => [78061],
    # Triage's Actuator (moduledoc).
    16336 => [42568],
    # Neutralize's Suit Power cost debuff (moduledoc).
    23218 => [58664],
    # Fusion Probe's launch and detonation: its marker goes on and comes off (moduledoc).
    63021 => [88570],
    63022 => [88590]
  }

  # Pulse Blast's damage spell (Spell4Base) => `{tier index, bonus}`: cast from that tier index up
  # (5 is the displayed Tier 4, 9 is Tier 8). They go before `@links`, so that the Volatility range
  # of 70453 is checked before the blast's own 15 is added.
  @pulse_blast_bonuses %{22_522 => [{5, 70_453}, {9, 42_277}]}

  # Ricochet and Bio Shell's Volatility, by Spell4Base.
  @volatility_links %{
    25626 => [35741],
    25538 => [35967]
  }

  # Gate, Regenerative Pulse, Quick Draw (these two normal and surged), Disruptive Module, Mortar Strike,
  # Void Pact, Thresher, Relentless Strikes and the Diminisherbot's Strobe:
  # `{tier index, spell}`, cast from that tier index up (5 is the displayed Tier 4, 9 is Tier 8).
  @tier_links %{
    20_325 => [{5, 79_822}],
    23_959 => [{5, 83_946}, {9, 78_232}],
    31_034 => [{5, 83_946}, {9, 78_232}],
    27_638 => [{9, 70_264}],
    52_215 => [{9, 70_264}],
    26_010 => [{5, 70_508}],
    25_739 => [{5, 77_128}],
    34_372 => [{5, 70_075}],
    34_347 => [{5, 70_549}],
    # Relentless Strikes' four hits (moduledoc): the counter of its uses.
    18_309 => [{9, 77_319}],
    18_310 => [{9, 77_319}],
    18_311 => [{9, 77_319}],
    55_309 => [{9, 77_319}],
    # "Strobe - Base", cast by the Diminisherbot (moduledoc): its pull.
    27_143 => [{9, 56_076}]
  }

  # The Psi Point of Bolster and of Epiphany's heal, by Spell4Base: cast only when the linked spell's own
  # prerequisite holds.
  @conditional_links %{19_031 => [87_530], 63_025 => [87_530]}

  # Tier 8 Whirlwind's opening hit and pull, by Spell4.
  @cast_links %{48_302 => [53_597]}

  # Obstruct Vision grants Interrupt Armor around the caster.
  # The Orbital Strike of "SWAT: Air Superiority" (path missions 1110 and 1121): its own row is the look of the locator.
  # The strike is "Marked Target" 44881, 5 s later within 10 m of it; no row of the client's tables casts it.
  @tier_around_links %{34_176 => [{5, 70_543}], 23_443 => [{1, 44_881}]}

  # Tier 8 Blade Dance's channel => its tick on channel end, by Spell4.
  @channel_end_ticks %{54_369 => [54_385]}

  @assassinate_tier_8 49_058
  @assassinate_refill 54_652

  # By one rank (Spell4), cast with the caster as its target: their rows aim at the primary target.
  #   * Triage at its eighth tier (Spell4 60002, the Medic; GitHub #2588): its tier text is "Gain an
  #     Efficiency for $(eff=204080.durationMS)s. $(spell=70662.cTooltip)", and 204080 is the one row of
  #     "Triage - T8 Efficiency" (70662: UnitPropertyModifier 135, 4 s, aimed at the primary target).
  #     60002's own rows (a heal and a 118) cast nothing; the only row that proxies 70662 belongs to
  #     "[DEP] Medic - Triage - T4" (76734), which nothing casts.
  @self_links %{
    60_002 => [70_662]
  }

  # The same by Spell4Base, from a tier index up: Jolt's Threaten (see the moduledoc).
  @self_tier_links %{35_468 => [{5, 49_855}]}

  # An Engineer bot's ability button (Spell4Base) -> the Spell4Base that commands the bot.
  @bot_commands %{
    34_051 => 20_884,
    21_192 => 34_410,
    47_569 => 58_362
  }

  # The buttons whose command is cast at the unit the button took (see the moduledoc).
  @aimed_commands [21_192, 34_051]

  # Blitz's leap -> its damage and Taunt (see the moduledoc).
  @blitz_leap %{21_195 => 55_469}

  # Strobe's move -> its base, which proxies the damage -> its Snare field (see the moduledoc).
  @strobe_chain %{47_622 => 27_143, 27_143 => 35_782}

  # The Repairbot's Shield Boost (see the moduledoc): the command its bot casts at its owner, by
  # Spell4Base, and what the last tier's move casts once it is done, by Spell4.
  @owner_commands [47_607]
  @after_move %{70_651 => [55_919]}
  # ... and the channel every tier's move casts then, by Spell4Base, tier for tier: the shield.
  @after_move_channel %{47_609 => 21_308}

  @doc "Does a bot cast this spell of its owner's command at the owner, whatever the owner has targeted?"
  @spec owner_command?(non_neg_integer()) :: boolean()
  def owner_command?(spell4_id) do
    case Store.get(:spells, spell4_id) do
      {:ok, %{base_spell_id: base}} -> base in @owner_commands
      _ -> false
    end
  end

  @doc "Spell4 ids to cast on the caster once the move of a Spell4 is done, from where it then stands."
  @spec after_move(map()) :: [non_neg_integer()]
  def after_move(spell4),
    do: Map.get(@after_move, Map.get(spell4, :id), []) ++ same_tier(@after_move_channel, spell4)

  # Barrage's channel -> the hit whose positional unit it is cast at (see the moduledoc).
  @field_channels %{32_710 => 20_559}

  @doc "The Spell4, of its tier, whose positional unit a bot's channel is cast at, or nil: its area stays on the ground."
  @spec field_hit(non_neg_integer()) :: map() | nil
  def field_hit(spell4_id) do
    with {:ok, channel} <- Store.get(:spells, spell4_id),
         [hit] <- same_tier(@field_channels, channel),
         {:ok, spell4} <- Store.get(:spells, hit) do
      spell4
    else
      _ -> nil
    end
  end

  @doc "Is what a Spell4Base's cast casts when it finishes (`on_finish/1`) cast at the unit it took?"
  @spec aimed_command?(map()) :: boolean()
  def aimed_command?(spell4), do: Map.get(spell4, :base_spell_id) in @aimed_commands

  @aimed_command_bases Enum.map(@aimed_commands, &Map.fetch!(@bot_commands, &1))

  @doc "Is this spell the command of an aimed button (`aimed_command?/1`: Blitz's 34410, Barrage's 20884)?"
  @spec bot_command?(map()) :: boolean()
  def bot_command?(spell4), do: Map.get(spell4, :base_spell_id) in @aimed_command_bases

  defp same_tier(links, %{base_spell_id: base} = spell4) when is_map_key(links, base) do
    case Store.get_spell4_for_tier(links[base], Map.get(spell4, :tier_index) || 1) do
      {:ok, %{id: id}} -> [id]
      _ -> []
    end
  end

  defp same_tier(_links, _spell4), do: []

  @doc "Spell4 ids to cast on the caster when a Spell4 first executes (a channel: with its first pulse)."
  @spec on_cast(map()) :: [non_neg_integer()]
  def on_cast(spell4), do: Map.get(@cast_links, Map.get(spell4, :id), [])

  # Spell4Base => `{tier index, spell}`, from that tier index up (5 is the displayed Tier 4, 9 is
  # Tier 8). Quick Draw's damage spells (Impact Right and Left, normal and surged) => its Swiftness;
  # Frenzy's => its Defense.
  @hit_links [27_668, 27_669, 52_216, 52_217]
             |> Map.new(&{&1, [{5, 38_940}]})
             |> Map.put(23_700, [{9, 42_872}])

  @doc """
  Spell4 ids to cast on the caster when an execution of a Spell4 has landed damage on a unit: once,
  however many units it struck.
  """
  @spec on_hit(map()) :: [non_neg_integer()]
  def on_hit(spell4),
    do: from_tier(@hit_links, Map.get(spell4, :base_spell_id), Map.get(spell4, :tier_index) || 1)

  @doc "Spell4 ids to cast on the caster when a Spell4Base's cast finishes executing."
  @spec on_finish(map()) :: [non_neg_integer()]
  def on_finish(spell4) when is_map(spell4) do
    base = Map.get(spell4, :base_spell_id)

    from_tier(@pulse_blast_bonuses, base, Map.get(spell4, :tier_index) || 1) ++
      Map.get(@links, base, []) ++
      Map.get(@channel_end_ticks, Map.get(spell4, :id), []) ++
      volatility(base) ++
      from_tier(@tier_links, base, Map.get(spell4, :tier_index) || 1) ++
      food(spell4) ++
      same_tier(@bot_commands, spell4) ++
      same_tier(@blitz_leap, spell4) ++
      same_tier(@strobe_chain, spell4) ++ channel_end_buff(spell4)
  end

  def on_finish(_spell4), do: []

  @doc """
  Spell4 ids to cast round the caster (the cast's point is where they stand) when a Spell4Base's cast
  finishes executing. Obstruct Vision's 70543 has no telegraph and its one row is a Proxy, so without
  a point it takes no unit but its caster (`Spell.AoeTargets.starts_at_caster?/1`). The Orbital Strike's
  44881 comes down where the locator was put, wherever the Soldier has gone since.
  """
  @spec on_finish_around(map()) :: [non_neg_integer()]
  def on_finish_around(spell4),
    do:
      from_tier(
        @tier_around_links,
        Map.get(spell4, :base_spell_id),
        Map.get(spell4, :tier_index) || 1
      )

  @doc """
  Spell4 ids to cast on the caster when a Spell4Base's cast finishes executing, those whose own
  target cast prerequisite the caster (`unit`, the one they are cast on) meets.
  """
  @spec on_finish_if_met(map(), map()) :: [non_neg_integer()]
  def on_finish_if_met(spell4, unit) do
    for id <- conditional(spell4),
        casting = Store.get_spell4_casting(id),
        Prerequisite.met?(Map.get(casting, :prerequisiteIdTargetCast, 0), unit),
        do: id
  end

  defp conditional(spell4), do: Map.get(@conditional_links, Map.get(spell4, :base_spell_id), [])

  # Spell4Base of a channel => the Spell4Base of the buff its end gives, tier for tier.
  @channel_end_buffs %{32_921 => 32_954}

  defp channel_end_buff(%{base_spell_id: base} = spell4)
       when is_map_key(@channel_end_buffs, base) do
    case Store.get_spell4_for_tier(@channel_end_buffs[base], Map.get(spell4, :tier_index) || 1) do
      {:ok, %{id: id}} -> [id]
      _ -> []
    end
  end

  defp channel_end_buff(_spell4), do: []

  @doc "Spell4 ids to cast on the caster when the player ends a channel before its time."
  @spec on_early_end(map()) :: [non_neg_integer()]
  def on_early_end(spell4), do: channel_end_buff(spell4)

  @doc """
  Whether any cast of the player's own ends this running channel, even one that may be cast while
  another cast runs (Impale, Punish). Only Preparation.
  """
  @spec any_cast_ends?(map()) :: boolean()
  def any_cast_ends?(spell4), do: is_map_key(@channel_end_buffs, Map.get(spell4, :base_spell_id))

  @doc """
  Spell4 ids to cast at the caster itself (as the cast's target) when a rank's cast finishes
  executing (`@self_links`, `@self_tier_links`).
  """
  @spec on_finish_self(map()) :: [non_neg_integer()]
  def on_finish_self(%{id: id} = spell4) do
    Map.get(@self_links, id, []) ++
      from_tier(
        @self_tier_links,
        Map.get(spell4, :base_spell_id),
        Map.get(spell4, :tier_index) || 1
      )
  end

  def on_finish_self(_spell4), do: []

  # Spell4Base of an aura => the Spell4Base its running out casts, tier for tier (Personal Defense
  # Unit's Buff and Absorb, see the moduledoc).
  @expiry_links %{28_664 => 32_714}
  # The property of the row those tooltips time (102711 and its tiers). One row stands for the
  # aura, so its three rows give one cast, and Tier 8's heal over time (133879) gives none.
  @expiry_property 160

  @doc "Spell4 ids to cast on the holder of `aura` (one effect row, `Spell.Auras`) when it runs out."
  @spec on_expire(map()) :: [non_neg_integer()]
  def on_expire(%{spell4_id: id, modifier: %{property: @expiry_property}}) do
    case Store.get(:spells, id) do
      {:ok, spell4} -> same_tier(@expiry_links, spell4)
      :error -> []
    end
  end

  def on_expire(_aura), do: []

  # An aura (Spell4) => what its end casts at the unit that held it: the Root of Tier 8 Flash Freeze
  # => its Snare (see the moduledoc).
  @end_links %{49_493 => [58_814]}

  @doc """
  Spell4 ids the caster of `aura` casts at the unit that held it when it ends, by its time or early.
  Which endings count is designed (docs/design/designed-values.md, `Zone.Instance`).
  """
  @spec on_end(map()) :: [non_neg_integer()]
  def on_end(%{spell4_id: id}), do: Map.get(@end_links, id, [])

  # -- the tier passives of a press ----------------------------------------------------------

  # Spell4Base of an ability's first press (normal and surged) => `{tier index, holder}`: the
  # holder spell goes on with a cast of that tier index or a higher one (5 is the displayed
  # Tier 4, 9 is Tier 8).
  @tier_passives %{
    # Arcane Missiles: 77184 (a hit casts 77180, +5 Spell Power), 77186 (a hit casts 77181, an Empower).
    27_736 => [{5, 77_184}, {9, 77_186}],
    27_784 => [{5, 77_184}, {9, 77_186}],
    # Rapid Fire: 77240 (a critical casts 70316, an Empower).
    21_056 => [{5, 77_240}],
    53_001 => [{5, 77_240}],
    # True Shot: 77226 (a hit casts 77172: True Power 77171, then 77173, +15 Spell Power).
    21_650 => [{5, 77_226}],
    21_677 => [{5, 77_226}],
    # Meditate: 55281 (damage taken halved while it channels, `while_channeling/1`).
    19_028 => [{5, 55_281}],
    # The Warrior's Whirlwind, every tier: 79695 (+25% movement speed while it channels, `while_channeling/1`).
    19_778 => [{1, 79_695}],
    # The Medic's Crisis Wave (GitHub #2588): 41385 (a Multi-Heal of the wave casts 83461, +1 Actuator).
    25_579 => [{5, 41_385}],
    # The Medic's Collider: 79737 (a hit casts 79729, a stack of Residual Energy; two build an Actuator).
    47_793 => [{5, 79_737}],
    # The Medic's Dematerialize: 79746 (its purge, 79747, casts 52498, +1 Actuator).
    25_735 => [{5, 79_746}],
    # The Medic's Quantum Cascade: 79268 (+3% damage dealt while it channels, `while_channeling/1`).
    26_061 => [{9, 79_268}]
  }

  # Those that last only while the ability channels (their tooltips say "while channeling").
  @while_channeling [55_281, 79_268, 42_872, 79_695]

  # A channel (Spell4) => the one of those its hits give (`on_hit/1`), not its press: Tier 8 Frenzy's
  # Defense.
  @channel_hit_buffs %{59_832 => [42_872]}

  @doc """
  The passives of `on_start/1`, and the buffs a channel's own hits give (`on_hit/1`), that end with
  the ability's channel, whether it runs to its last pulse or is stopped or interrupted before
  (`Spell.Caster`).
  """
  @spec while_channeling(map()) :: [non_neg_integer()]
  def while_channeling(spell4) do
    Enum.filter(on_start(spell4), &while_channeling?/1) ++
      Map.get(@channel_hit_buffs, Map.get(spell4, :id), [])
  end

  # The channels that carry their own "while channeling" buff: Blade Dance from Tier 4 up, whose Swiftness is a row of the
  # channel itself (2.5 s, put on anew by each of its five pulses).
  @channels_with_own_buff 54_365..54_369

  @doc """
  The channel's own spell when it carries a buff its tooltip gives "while channeling" (Blade Dance's Swiftness from
  Tier 4 up, text 507897): what it left on its caster goes with the channel, whoever cast it.
  """
  @spec own_channel_buff(map()) :: [non_neg_integer()]
  def own_channel_buff(%{id: id}) when id in @channels_with_own_buff, do: [id]
  def own_channel_buff(_spell4), do: []

  @doc """
  Is Spell4 `id` a buff that lasts while its ability channels (`while_channeling/1`)? The channel
  holds it, not the caster persistence of its own Spell4 row: 55281's (prerequisite 43670, type 191
  equal to 0) asks for a caster that casts nothing, which fails for the whole channel.
  """
  @spec while_channeling?(non_neg_integer()) :: boolean()
  def while_channeling?(id), do: id in @while_channeling

  @doc """
  Spell4 ids to cast on the caster with its own press of an ability, as the cast starts (a
  Multiphase ability, Arcane Missiles: as its first phase runs): the passives of the
  Spellslinger's Arcane Missiles, Rapid Fire and True Shot at Tier 4 and Tier 8, each a spell
  with a Proc row for the ability's own damage, that of the Medic's Collider at Tier 4 (79737,
  "Medic - Collider - T4 - Residual Energy"; tooltip text 575288), the damage reduction of the
  Esper's Meditate at Tier 4 and the Swiftness of the Warrior's Whirlwind at every tier. No client row casts them. `root` is the spell of
  the ability's first press, which carries the tier: a later tap (Rapid Fire, True Shot) is a
  spell of its own whose tier index is not the ability's.

  The Spellslinger's and Collider's holders last 1 to 8 s, as long as the ability's cast and tap window (True
  Shot: 8000 ms, its 2000 ms cast and the 6000 ms window of Tier 8; Collider: 1000 ms, its hits at 200 and
  533 ms), so they go on with each press and not once with the action set. Designed (docs/design/designed-values.md).

  The Medic's Crisis Wave from Tier 4 up too: "Landing a Multi-Hit restores 1 Actuator" (text 515302)
  prints row 220599 of 83461, which "Crisis Wave - T4" (41385) casts on a Multi-Heal of group 497, the
  wave's own ranks from Tier 4 up. Only a deprecated proxy (79430) casts 41385. It lasts 2 s and the
  wave takes 1.25 s, so it goes on with the press, before the heal it listens for.

  The Medic's Dematerialize from Tier 4 up (issue 2911): "Purging a buff builds 1 Actuator" (text 512951)
  prints row 124105 of 52498, which "Dematerialize - T4 Proc" (79746) casts when the purge 79747 lands. It
  lasts 500 ms and answers once in 500 ms, so a press builds one Actuator however many buffs it takes.

  The Medic's Quantum Cascade at Tier 8 (issue 2911), text 514901: "grants an Empower while channeling.
  $(spell=79268.cTooltip)". 79268, "Medic - Quantum Cascade - T8 Buff", is three rows on its caster (+3%
  damage dealt) that last until removed, and no client row casts it. "T8 Removal" (69428) force-removes its
  Spell4Base (row 208409); only the deprecated counter (60094) casts that. It goes on with the channel's
  first phase, which has no tick, and comes off when the channel ends, however it ends (`while_channeling/1`).
  """
  @spec on_start(map() | nil) :: [non_neg_integer()]
  def on_start(%{base_spell_id: base} = root),
    do: tier_passives(base, Map.get(root, :tier_index) || 1)

  def on_start(_root), do: []

  @doc """
  The passives a Spell4Base gives at a tier index (`on_start/1`). A loadout change takes off the
  ones the new loadout does not give (`BezgelorWorld.Zone.SpecHooks`).
  """
  @spec tier_passives(non_neg_integer() | nil, pos_integer()) :: [non_neg_integer()]
  def tier_passives(base, tier), do: from_tier(@tier_passives, base, tier)

  defp from_tier(links, base, tier),
    do: for({from, spell4_id} <- Map.get(links, base, []), tier >= from, do: spell4_id)

  # -- False Retreat's marker ---------------------------------------------------------------

  # The second press of False Retreat, "Return" (Spell4Base 23592), and the marker the first
  # press summons (SummonPet 85571 and its tiers: Creature2 35444 "Stalker - Fluff", 5 s).
  @marker_returns [23_592]
  @markers [35_444]
  @effect_summon_pet 0x62

  @doc """
  False Retreat (player reports 672, 1715). Client data: tooltip 317268, "1st Press: Drop a
  marker at your position for 5s and leap backwards 15m. 2nd Press: Leap back to your marker,
  dealing ... physical damage and Knocking Down 5 foes within 8m"; the archive's 2015-09-29 notes,
  "The jump will no longer fail if the Stalker is too far away from the initial position". The
  Return's only Proxy row (targetFlags 4, one cast) casts "Return Proxy" (39254: ForcedMove kind
  9, to its target) and that one "Damage Proxy" (39255: Spell4AoeTargetConstraints 299, 5 foes
  within 8 m). Not in the data, so **designed**:

    * the marker stays where it was dropped, at the Stalker's feet, and attacks nothing
      (`marker?/1`, `Zone.Pets`): it was summoned as a class pet behind its owner and followed;
    * the Return's target is the caster's own marker, the unit of the creature its first press
      summoned (`marker_creature/2`): the Return has no telegraph and no AoE prerequisite, so it
      took nothing and never left;
    * the Return Proxy carries the marker's position as its point, so the Damage Proxy (no
      telegraph) takes its foes round the marker by its constraints (`Spell.AoeTargets`).

  `marker?/1` is true for Creature2 `creature_id` of a marker that stays where it was summoned.
  """
  @spec marker?(non_neg_integer()) :: boolean()
  def marker?(creature_id), do: creature_id in @markers

  @doc """
  The Creature2 of the marker an execution of `spell4` returns to: for a Return, the marker
  its root spell (`root_spell4_id`, the first press of that tier) summons; nil otherwise.
  """
  @spec marker_creature(map(), non_neg_integer()) :: non_neg_integer() | nil
  def marker_creature(%{base_spell_id: base}, root_spell4_id) when base in @marker_returns do
    root_spell4_id
    |> Store.get_spell4_effects()
    |> Enum.find_value(fn row ->
      id = Map.get(row, :dataBits00, 0)
      if Map.get(row, :effectType) == @effect_summon_pet and id in @markers, do: id
    end)
  end

  def marker_creature(_spell4, _root_spell4_id), do: nil

  # The Spell4 whose crowd control stopped a cast => the spell whose Proxy rows are then due: the
  # Knockdown of the Damage Proxy of False Retreat's displayed Tier 8 (tier index 9) =>
  # "Stalker - Proxy Cooldown".
  @interrupt_links %{60_313 => 60_340}
  @effect_proxy 0x1A

  @doc """
  Spell4 ids to cast on the player whose spell `spell4_id` just stopped a foe's cast. Tier 8 False
  Retreat (text 515310): "If you successfully interrupt a foe's spell cast there is a
  $(eff=145697.data03pct) chance that False Retreat's cooldown is reduced by
  $(eff=145698.data03msfabs)s". 145697 is the Proxy row of 60340 (dataBits03 0.5) and casts 60341,
  whose row 145698 takes 6000 ms off the cooldown of 60287; no row casts 60340. The chance and the
  spell are read from that row and rolled here, once for each foe interrupted. Designed
  (docs/design/designed-values.md): the link, and that only False Retreat's own Knockdown counts.
  """
  @spec on_interrupt(non_neg_integer() | nil, (-> float())) :: [non_neg_integer()]
  def on_interrupt(spell4_id, random \\ &:rand.uniform/0) do
    with id when is_integer(id) <- Map.get(@interrupt_links, spell4_id) do
      for %{effectType: @effect_proxy} = row <- Store.get_spell4_effects(id),
          random.() < SupportEffects.bits_to_float(Map.get(row, :dataBits03)),
          do: row.dataBits00
    else
      nil -> []
    end
  end

  # Spell4Base of a tap ability => `{tier index, spell}`, from that tier index up (5 is the
  # displayed Tier 4): "False Retreat - T4 Cooldown".
  @unused_tap_links %{23_587 => [{5, 70_718}]}

  @doc """
  Spell4 ids to cast on the caster when the tap window `spell4` opened ran out with no further
  press, once its cooldown has started. False Retreat from displayed Tier 4 up (text 515284, issue
  2911): "if the 2nd press is not used the cooldown is reduced to $(spell=39246.lasdata04ms)s". The
  one row of 70718 (180024, ModifySpellCooldown) sets the cooldown of spell group 507, which only
  False Retreat's ranks are in, to 10000 ms while the caster is not under a spell of group 508
  (Prerequisite 29926), which only the second press's Damage Proxy is in. No row casts 70718.
  Designed (docs/design/designed-values.md): the link and its moment.
  """
  @spec on_unused_tap(map()) :: [non_neg_integer()]
  def on_unused_tap(spell4) do
    tier = Map.get(spell4, :tier_index) || 1
    from_tier(@unused_tap_links, Map.get(spell4, :base_spell_id), tier)
  end

  # Spell4Base whose cast, when it fired none of its proxies, casts this Spell4Base's spell of
  # the same tier on the caster: Pounce -> Pounce - Blink no Target.
  @unaimed %{26_865 => 26_867}

  @doc """
  Spell4 ids to cast on the caster when an execution of `spell4` fired none of its
  `proxies` (Pounce with no foe in reach: Blink no Target of the same tier).
  """
  @spec unaimed(map(), list()) :: [non_neg_integer()]
  def unaimed(%{base_spell_id: base} = spell4, []) when is_map_key(@unaimed, base) do
    case Store.get_spell4_for_tier(@unaimed[base], Map.get(spell4, :tier_index) || 1) do
      {:ok, %{id: id}} -> [id]
      _ -> []
    end
  end

  def unaimed(_spell4, _proxies), do: []

  # -- Magnum's void casing ------------------------------------------------------------------

  # Magnum's Spell4Base (normal, surged) => the Spell4 of its casing, the same for every tier.
  @casings %{63_078 => 88_041, 63_193 => 88_308}
  @casing_bases [63_079, 63_194]
  # "Magnum - Fluff", 3 s: the casing's AoE prerequisite (44293) asks for it and its rows remove it.
  @casing_marker 88_318

  @doc """
  The void casing a Magnum shot throws, or nil: `recharge`, the spell of the casing in flight, and
  `marker`, the aura on its shooter that lets its carrier catch a casing.

  Not checked in a client: it may take the casing's 2 s cast for the shooter's current one and refuse
  their other abilities until it lands. Nobody has Magnum before the Primal Matrix (issue 3273) gives
  it out, and that is when to look.

  Client data: the casing's spell is a 2 s cast with a missile of 5 m/s, placed 10 m away
  (`casing_point/4`), on a positional unit (Creature2 16623) with a 2 m circle round it. It takes who
  stands in the circle and carries the marker, halves what is left of Magnum's cooldown (268), and
  surged also casts "Surged Buff" 88319. Not in the data, so **designed**
  (docs/design/designed-values.md): that Magnum casts the marker and the casing, as its shot goes off.
  """
  @spec casing(map()) :: %{recharge: non_neg_integer(), marker: non_neg_integer()} | nil
  def casing(%{base_spell_id: base}) when is_map_key(@casings, base),
    do: %{recharge: @casings[base], marker: @casing_marker}

  def casing(_spell4), do: nil

  @doc "Is this spell a void casing in flight (`casing/1`)?"
  @spec casing?(map()) :: boolean()
  def casing?(spell4), do: Map.get(spell4, :base_spell_id) in @casing_bases

  @doc """
  Where a casing falls for a shooter at `position` facing `yaw`: at the distance of its Spell4Base's
  `parameterAEDistance`..`parameterAEMaxDistance` (10 m) and at a random whole degree of
  `parameterAEAngle`..`parameterAEMaxAngle` (-150 to 150) off the facing. `random` is C#'s
  `Random.Next` (the upper bound is not drawn).
  """
  @spec casing_point(map(), tuple(), number(), (integer(), integer() -> integer())) :: tuple()
  def casing_point(%{base_spell_id: base}, position, yaw, random) do
    {:ok, row} = Store.get_spell4_base(base)
    degrees = random.(trunc(row.parameterAEAngle), trunc(row.parameterAEMaxAngle) + 1)
    distance = (row.parameterAEDistance + row.parameterAEMaxDistance) / 2
    angle = yaw + degrees * :math.pi() / 180 + :math.pi() / 2
    Telegraph.point_for_telegraph(position, angle, distance)
  end

  defp casing_spells(spell4) do
    case casing(spell4) do
      %{recharge: recharge, marker: marker} -> [marker, recharge]
      nil -> []
    end
  end

  defp volatility(base), do: Map.get(@volatility_links, base, [])

  # The displayed Tier 8 tooltip (text 506153) promises a full refill on a
  # killing blow. Rank index 9 is the root and these are its normal and surged
  # damage children, not its visual or any other spell triggered by the cast.
  # The unlinked child 54652 already grants three charges to base 23274.
  @doc "The Spell4 supplying charge effects earned when this source kills its target."
  @spec on_killing_blow(map() | nil) :: non_neg_integer() | nil
  def on_killing_blow(%{root_spell4_id: @assassinate_tier_8, spell4_id: hit})
      when hit in [49_067, 49_076, 76_937, 76_946],
      do: @assassinate_refill

  def on_killing_blow(_source), do: nil

  # {the ability's Spell4, its damage spell} => the spell its kill casts (see the moduledoc).
  @kill_links %{
    {59_362, 59_371} => 59_421,
    {59_362, 59_380} => 59_421
  }

  @doc """
  Spell4 ids to cast on the caster when a hit of `source` (`%{spell4_id, root_spell4_id}`) kills a
  foe: once for each press, however many foes it kills (`Zone.Instance` `kill_links/3`).
  """
  @spec on_kill(term()) :: [non_neg_integer()]
  def on_kill(%{root_spell4_id: root, spell4_id: hit}),
    do: List.wrap(Map.get(@kill_links, {root, hit}))

  def on_kill(_source), do: []

  defp kill_links_of(spell4),
    do: Enum.uniq(for {{root, _hit}, id} <- @kill_links, root == Map.get(spell4, :id), do: id)

  @doc "All designed destinations for a spell, including conditional casts."
  @spec reachable(map()) :: [non_neg_integer()]
  def reachable(%{id: @assassinate_tier_8} = spell4),
    do: [@assassinate_refill | on_finish(spell4)]

  def reachable(spell4),
    do:
      List.wrap(bot_buff_of(spell4)) ++
        List.wrap(pet_opener(Map.get(spell4, :id))) ++
        List.wrap(Map.get(@interrupt_links, Map.get(spell4, :id))) ++
        on_cast(spell4) ++
        on_hit(spell4) ++
        on_finish(spell4) ++
        on_finish_self(spell4) ++
        on_finish_around(spell4) ++
        after_move(spell4) ++
        kill_links_of(spell4) ++
        conditional(spell4) ++
        on_unused_tap(spell4) ++
        on_start(spell4) ++
        same_tier(@expiry_links, spell4) ++
        Map.get(@end_links, Map.get(spell4, :id), []) ++
        on_absorb_end([Map.get(spell4, :id)]) ++
        casing_spells(spell4)

  # A summon (Spell4) => the spell its new pet casts at its owner.
  @pet_openers %{55_895 => 36_737}

  @doc """
  The Spell4 that the pet of `summon_spell4_id` casts at its owner as it appears, or nil. Displayed Tier 8 Geist
  (55895, tier index 9): text 508581, "On summon, Geist takes $(eff=85699.data01pct) of your current Threat",
  names the one row of "Esper - Pet - Geist - Enrage" (36737), which no row casts. The row aims at the primary
  target, and the spell is for "yourself or an ally" (Spell4TargetMechanic 4): the unit whose threat is taken.
  Designed (docs/design/designed-values.md): the link.
  """
  @spec pet_opener(non_neg_integer() | nil) :: non_neg_integer() | nil
  def pet_opener(summon_spell4_id), do: Map.get(@pet_openers, summon_spell4_id)

  # -- the Engineer's bots' Tier 4 -----------------------------------------------------------

  # A bot's summon (Spell4Base) => the buff its displayed Tier 4 gives the Engineer and the bot.
  @bot_buffs %{
    # Artillerybot, text 491666: "Grant yourself and your Artillerybot an Empower.
    # $(spell=56265.cTooltip)".
    27_002 => 56_265,
    # Bruiserbot, text 491706: "Grant yourself and $(spell=56313) a $(spell=56308.cTooltip)".
    27_082 => 56_308,
    # Repairbot, text 491774: "Grant yourself and Repairbot increased Shield Mitigation by
    # $(eff=133304.data03pct)", the row of 55852.
    26_998 => 55_852,
    # Diminisherbot, text 491785: "Grant yourself and Diminisherbot a Boost: Increases Maximum
    # Health by $(eff=133729.data02pctAdd)", the row of 56022.
    27_021 => 56_022
  }
  # The displayed Tier 4 is Spell4 tier index 5 (index 1 is the untiered ability).
  @bot_buff_tier_index 5

  @doc """
  The Spell4 that the Engineer and the new bot each cast on themselves when `summon_spell4_id`
  summons a bot, or nil. The client names the four spells "Engineer - <Bot> - Tier 4"; each has
  one row, a property modifier on its own caster until removed, and no row of a summon casts it.
  Higher tiers keep it, as they keep every tier's bonus. Designed (docs/design/designed-values.md):
  the link, and that the Engineer's buff ends with the bot (`Zone.Pets`).
  """
  @spec bot_buff(non_neg_integer()) :: non_neg_integer() | nil
  def bot_buff(summon_spell4_id) do
    case Store.get(:spells, summon_spell4_id) do
      {:ok, spell4} -> bot_buff_of(spell4)
      :error -> nil
    end
  end

  defp bot_buff_of(%{base_spell_id: base, tier_index: tier}) when tier >= @bot_buff_tier_index,
    do: Map.get(@bot_buffs, base)

  defp bot_buff_of(_spell4), do: nil

  defp food(%{id: id}) when is_integer(id), do: List.wrap(FoodBuffs.buff(id))
  defp food(_spell4), do: []

  # -- the buffs of the proximity AMPs -------------------------------------------------------

  # A pulse's spell (the cooldown it puts on a foe) => the buff its AMP's tooltip gives the holder.
  @pulse_links %{
    # Medic, Danger Zone (58912, text 533200): "While within 8m of a foe gain an Empower ...
    # Can only be triggered by the same foe every 15s"; the Empower is 60918 (effect 147846).
    60_920 => [60_918],
    # Warrior, Fortitude (59166, text 530965): a Beacon, 60930 (effect 147880).
    80_009 => [60_930],
    # Warrior, No Escape (59121, text 532182): a Swiftness, 61013 (effect 148165).
    61_012 => [61_013],
    # Warrior, Recklessness (59122, text 532169): an Empower, 61016 (effect 148173).
    61_015 => [61_016]
  }

  @doc """
  Spell4 ids to cast on the caster when a pulse (`Spell.Caster.pulse_targets/4`) casts
  `spell4_id` at a foe. The proximity AMPs (Danger Zone, Fortitude, No Escape, Recklessness)
  each have a periodic Proxy that puts a cooldown spell on every foe near the holder that does
  not carry it yet (its target prerequisite, Prerequisite type 50 NotEqual), and a buff spell
  ("<AMP> - Buff") that their tooltips name and that no client row casts. Each cooldown put on a
  foe gives the holder the buff, so a foe gives it once per cooldown, as the tooltips say ("Can
  only be triggered by the same foe every 15s"). Designed (docs/design/designed-values.md).
  """
  @spec pulse_links(non_neg_integer()) :: [non_neg_integer()]
  def pulse_links(spell4_id), do: Map.get(@pulse_links, spell4_id, [])

  # -- the end of an absorb ------------------------------------------------------------------

  # A passive on an absorb's caster => the spell it casts at the unit whose absorb ended.
  @absorb_end_links %{57_044 => 57_656}

  @doc """
  Spell4 ids an absorb's caster casts at the unit that held it when the absorb ends, by the spells
  the caster is under (`held`). The Spellslinger AMP Enhanced Shields (57044, issue 2911): text
  532584, "When an absorb that you applied is removed, grant a Defense to that ally for ...s", names
  row 137921 of 57656. The AMP's own row is a Fluff. The client's link is "Spellslinger -
  OnAbsorbEnd - Proxy" (57655): its row 137916 casts 57656 at the target while the caster is under
  57044 (Prerequisite 37095), and no row casts 57655, so the server did as an absorb ended. Its other
  row (217136) is a rune set's heal and is not run here. Which endings count is designed
  (docs/design/designed-values.md, `Zone.Instance`).
  """
  @spec on_absorb_end([non_neg_integer()]) :: [non_neg_integer()]
  def on_absorb_end(held),
    do: for({passive, spell4_id} <- @absorb_end_links, passive in held, do: spell4_id)

  # -- a pet's death at the end of its life --------------------------------------------------

  # A summon spell => the spell its pet dies by when its life runs out.
  @life_ends %{55_681 => 77_094}

  @doc """
  How long after its summon by `spell4_id` a pet dies of its own accord, in ms; nil for a pet
  that is only dismissed when its time is up. Spectral Swarm tier 8 (55681): its tooltip has the
  Phantoms explode "on death", and "Esper - Spectral Swarm - Death Explosion - Despawn" (77094),
  which no row casts, is twice the caster's maximum health in damage to itself after a delay of
  9 s, so a Phantom dies, with its on-death effect, before its 10 s are over. Designed
  (docs/design/designed-values.md).
  """
  @spec life_end_ms(non_neg_integer()) :: non_neg_integer() | nil
  def life_end_ms(spell4_id) do
    with id when is_integer(id) <- Map.get(@life_ends, spell4_id),
         [row | _] <- Store.get_spell4_effects(id) do
      Map.get(row, :delayTime, 0)
    else
      _ -> nil
    end
  end
end
