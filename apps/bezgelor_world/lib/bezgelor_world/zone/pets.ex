defmodule BezgelorWorld.Zone.Pets do
  @moduledoc """
  Class pets: the Engineer's bots (Artillerybot, Bruiser Bot) and the Esper's
  Geist, summoned by a SummonPet effect (Spell4Effects type 98,
  `BezgelorWorld.Spell.AuraEffects`). NexusForever has the packet models
  (ServerPetSpawned, ServerPetDespawned, PetEntityModel) and no pet code; the
  rest is designed:

    * **Summon:** the effect's dataBits00 is the pet's Creature2 (Artillerybot
      42683, Geist 32944). It appears 2 m behind its owner as an entity of
      type Pet (24) naming the owner, on the owner's faction and level, and
      the owner gets ServerPetSpawned (the pet frame). A pet with a duration
      (the Geist's 15 s, durationTime) goes when it runs out; one without
      (flag 0x2, the bots) stays until dismissed. Summoning the same spell
      again replaces its pet, except the pets of the same cast: Spectral
      Swarm (55666) has three Proxy rows that each cast its summon (55674),
      and its tooltip manifests three Phantoms ("All 3 Spectral Swarms",
      patch notes 2014-07-01). Each pet has a place, the first one none of
      the owner's other pets holds (of any spell: the Artillerybot and the
      Bruiser Bot are two spells): place 0 is 2 m straight behind the owner,
      the next ones alternately to one side and the other of it (designed:
      1.5 m apart, 2.5 m for the bots). A pet arrives facing its owner's way.
      Engineer bots replace by base ability across ranks and have a limit of two active bots.
    * **AI** (`Zone.CreatureCombat.pet_tick/4`, every creature tick): attack
      the owner's target when it is a living unit the owner's own spells could
      hurt (designed, the owner's rule C4: not an object the player uses),
      with the pet's auto-attack (`pet_attack/1`, else its model's, as
      creatures), with its owner's power (`with_owner_power/2`), turned to
      face its target; the pets of one cast take turns to swing
      (`swing_phase/2`). The Stalker's Clone has a rotation of its own spells
      instead (`pet_rotation/1`). Otherwise follow the owner, staying within 5 m of
      its place beside the owner's line (two on one point walked one path,
      merged); Go To sends each bot to its place beside the point.
    * **Players** (GitHub #4293): a player is a target as a creature is, by order and by stance, where the owner may
      hurt them: the opponent of an active duel and the other team of a running match (`player_target/3`). The Stop command
      holds a bot off all of them until its next order, a change of stance, the end of the duel or match, or, for the
      player who strikes the owner, that blow (`stopped?/4`). Never
      otherwise, nor one in stealth, dead, or more than 40 m from the owner. Two players fight each other from the start
      of their duel, or while they exchange hits in a match (`fighting?/5`), and a player's pet fights whom its owner does.
    * **Threat and credit:** the pet's damage counts as its owner's (the
      creature fights the owner, the owner gets the kill). A pet is on a threat
      list only with what it took from its owner: a Tier 8 Geist takes 75% of
      the owner's threat as it appears (`Creatures.take_threat/5`).
    * **Blitz** (the Bruiser Bot's Taunt): the creatures it holds attack the bot
      until it ends.
    * **Health** (the bots and the Esper's Geist, `hurtable?/1`): such a pet can be attacked and has its owner's
      maximum health at the summon, as its own auras then modify it (the Diminisherbot's Boost);
      a creature's area attacks do it a tenth of their damage, an attack aimed at it
      all (`Spell.DamageCalculator`). Between players a bot takes a tenth of an area attack too, a Geist all. Other players and their pets can hurt it only where they can hurt its
      owner, in a duel or a running match (`with_owner_side/2`). At 0 it is gone like a dismissed one (`died/3`),
      with what it gave its owner (the Geist's 15% less damage taken, Spell4 70277) and what it took of
      their threat, and is summoned again with its button, whose cooldown its death does not change. Out of combat a
      bot is whole again; a Geist is not. The other pets (Phantoms, the Figment, the Clone) take no attack.
    * **Bot bars** (retail's, from a contributor's packet logs): while the owner has a bot (a
      lasting, non-passive pet, not a companion), ServerShowActionBar shows ActionBarShortcutSet 299 in the pet
      bar slot (1): the pet commands 0, 1, 2 and "Go To Location" (41693). The first bot also
      has set 499 in slot 2 and the second in slot 3: one button, that bot's Dismiss. The
      message's unit is the pet (299 names the first bot); a bar is hidden with set 0, unit 0.
      A summon sends the slot 1 and slot 2 bars, ServerPetStanceChanged (Assist) for the new
      bot, the slot 3 bar, then ServerPetSpawned. When the last bot goes: slots 2 and 3 are
      hidden, then ServerPetDespawned, then slot 1; a replaced bot's bars are hidden and shown
      again. Designed: with one of two bots gone only its slot is hidden and slot 1 names the
      other; the next bot takes the free slot; a third has no Dismiss bar.
    * **Pet frames** (designed): a unit frame that draws the units of the player's cluster (Lua
      Unit:GetClusterUnits) shows the pets in it, with their health. A pet that can be hurt (`hurtable?/1`) is
      created in its owner's cluster (`:cluster_id`, the owner's guid), as is an Engineer's or an Esper's own unit on
      their own client (`MapEntry.cluster_id/1`). The client keys a cluster by that id and the unit's faction2, so
      both must be the same. (The stock player frame has code for clusters, but its `bDrawClusters` option skips it.)
    * **Orders** (the bots only), from the bars' buttons and `Pet_SetStance`:
        * A pet command button (shortcut type 11: ClientPetCommand; type 12: ClientPetBarCommand)
          sends the bar's slot and the button's index; the command is the button's object in
          the shown set. The client names them (229250, 232141, 232142): 0 "attack your target
          foe": the bots attack the owner's target until it dies, whatever their stance; 1
          "stop their current actions and return to you": the order and the held spot are dropped, and what the
          owner has selected, what fights the owner and what the bot was at are left alone (`held_now/5`) until
          the next order, a change of stance, or the end of that creature's fight with the owner. What enters
          combat with the owner afterwards is not held;
          2 "Bot Command (Despawn)": dismissed; from slot 2 or 3, only that bar's bot.
        * Go To Location (41693, NPCForceAIMovement), "go to a location and stay there" (368986): they go to its ground
          point and hold it; by stance they then attack only what they reach from there (`in_place?/3`). The attack order
          sends them off it, and they come back.
        * ClientPetSetStance, answered with ServerPetStanceChanged (a stance is one bit, see
          `@stances`). Stay and Passive end an attack order given before. The client says in a text what each does, the
          same to creatures and players:
            * Assist (563859, the default), "attack any foe that enters combat with you": the owner's target once the
              two fight (`joined?/5`), not when it is only selected (GitHub #3551), else the nearest that fights the
              owner (30 m);
            * Stay (563861), "stay at their current locations and remain out of combat": nothing, from the spot where
              it was given;
            * Follow, Passive on the bar (563863), "never enter combat": nothing;
            * Defensive (563865), "attack any foes that attack you": as Assist, but no unit that never fights back;
            * Aggressive (563867), "attack all foes which are within their agro range": the owner's target, else the
              nearest hostile creature (15 m).
    * **Gone:** with its owner's death, when the owner leaves the zone, by the
      Despawn order and by GM action (`dismiss_all/2`). The owner's client is told
      (ServerPetDespawned) and, with the last pet of its cast, loses the summon's
      listed effect (ServerSpellBuffRemove), which it counts the pet active by.
      A bot also goes when its summon leaves the active action set or ability book, or changes rank in the set.
      The buff a Tier 4 bot gives its owner (`Spell.DesignedLinks.bot_buff/1`) goes with it.
    * **The pet bar's label:** the stock bar has one for all the bots, Pet_GetStance(0), and for 0 the client answers
      with the stance of the first pet of its list, the one with the lowest unit id, bot or not (WildStar64.exe
      0x14050a130; the list is what ServerPetSpawned put in and ServerPetDespawned took out). So a pet that takes no
      stance (the Scientist's scanbot) is told to the client in the first bot's (`shown_stance/1`, GitHub #4078).
    * **On-death effects** (`death_effects/1`, `Zone.Instance` `hold_pet_death/3`): a pet that
      is killed holding a mode 2 DelayDeath casts its spell (Self-Destruct, Spectral Swarm
      tier 8), and dies after the hold. One that is dismissed, or whose time is up with no
      `DesignedLinks.life_end_ms/1`, does not die, so it casts nothing.

  A **companion** (`companion/4`) is a creature a quest gives the player for a while (the dagun freed in
  "Release the Hounds", `BezgelorWorld.Scripts.ReleaseTheHounds`). It lives here for a pet's following and
  fighting, in the Defensive stance: it attacks what fights its owner, who gets the credit. It is no pet to
  the client (no pet frame, no bar, an ordinary creature), and it has its own level and power, not its owner's.

  Pets live in `Zone.Creatures` (spawn definition `:pet`); the owner's player
  info lists them (`:pets`, `%{guid => %{spell4_id, expires_at}}`).
  """

  require Logger

  alias BezgelorCore.Entity
  alias BezgelorData.Store
  alias BezgelorProtocol.{AbilityPackets, Connection, CreatureView, PacketWriter}

  alias BezgelorProtocol.Packets.World.{
    ServerPetDespawned,
    ServerPetSpawned,
    ServerPetStanceChanged,
    ServerSpellBuffRemove
  }

  alias BezgelorWorld.CreatureViewers
  alias BezgelorWorld.Spell.PlayerProperties
  alias BezgelorWorld.Zone.{CreatureCombat, Creatures, PlayerAuras, PlayerResources, PvpHooks}

  @view_range 200.0
  # The ActionBarShortcutSets of the bots' bars (see the moduledoc): the commands in the pet
  # bar slot, and one bot's Dismiss in each of the two slots after it.
  @bot_bar 299
  @bot_slot 1
  @dismiss_bar 499
  @dismiss_slots [2, 3]
  # Pet command shortcut types (ClientPetCommand, ClientPetBarCommand) and the despawn command.
  @command_types [11, 12]
  @despawn 2
  # The stances as the messages carry them: bit n is GameLib.CodeEnumPetStance n. Lua's
  # Pet_SetStance / Pet_GetStance number them as the stock bot UI's stance menu does
  # (ClassResources: 1 Aggro, 2 Defend, 3 Passive, 4 Assist, 5 Stay), so Pet_SetStance(0, 1)
  # sends 16 and a pet spawned with 0 reads back as Assist.
  @assist 1
  @stay 2
  @passive 4
  @defensive 8
  @aggressive 16
  @stances [@aggressive, @assist, @defensive, @passive, @stay]
  @defend_range 30.0
  @aggro_range 15.0
  # Catch-up distance (designed, report 1344): about 13 s of running at 3 m/s slower, inside view range.
  @catch_up_distance 40.0
  # A pet held at a spot (`hold_spot/4`) goes to within this distance (m) of it.
  @at_spot 1.0
  @behind 2.0
  # Designed: the pets of one cast stand this far apart, side by side; the bots, which are
  # bigger and may be two of different spells, further.
  @spread 1.5
  @bot_spread 2.5
  # Property 7 (BaseHealth).
  @base_health 7
  @bot_limiter 56_487
  @bot_count_prerequisite 23_199
  @bot_limit 2
  # The Esper's Geist (Spell4Base): its nine summons, 36155 and 55888 to 55895.
  @geist_base 21_743

  @doc "The aura whose stacks limit active Engineer bots."
  def bot_limiter, do: @bot_limiter

  @doc "How many live pets of this owner count toward the Engineer bot limit?"
  def live_bot_count(state, owner), do: length(live_bot_families(state, owner))

  @doc "One summon family per live Engineer bot, for checking replacements."
  def live_bot_families(state, owner) do
    pets = get_in(state.player_info, [owner, :pets]) || %{}

    for {guid, %{counts_as_bot?: true, spell4_id: spell4_id}} <- pets,
        %{entity: %{health: health}} = creature <- [state.zone_creatures.creatures[guid]],
        is_number(health) and health > 0 and creature[:despawned] != true,
        do: bot_family(spell4_id)
  end

  @doc "For the bot count prerequisite, count only live bots not being replaced."
  def cast_prerequisite_unit(%{live_bot_families: families} = unit, @bot_count_prerequisite, spell4_id) do
    if bot_summon?(spell4_id) do
      put_in(unit.aura_stacks[@bot_limiter], other_bot_count(families, bot_family(spell4_id)))
    else
      unit
    end
  end

  def cast_prerequisite_unit(unit, _prerequisite, _spell4_id), do: unit

  @doc "Whether a summon would exceed the live bot limit after replacing its own family."
  def bot_summon_blocked?(%{live_bot_families: families}, spell4_id)
      when length(families) >= @bot_limit do
    bot_summon?(spell4_id) and bot_limit_reached?(families, bot_family(spell4_id))
  end

  def bot_summon_blocked?(_unit, _spell4_id), do: false

  defp bot_family(spell4_id), do: AbilityPackets.spell4_base(spell4_id) || {:spell4, spell4_id}

  defp other_bot_count(families, replacing_family),
    do: Enum.count(families, &(&1 != replacing_family))

  defp bot_limit_reached?(families, replacing_family),
    do: other_bot_count(families, replacing_family) >= @bot_limit

  defp replaces_pet?(pet, spell4_id, nil, cast_root),
    do: pet.spell4_id == spell4_id and not sibling?(pet, cast_root)

  defp replaces_pet?(pet, spell4_id, family, _cast_root) do
    pet.spell4_id == spell4_id or
      (pet[:counts_as_bot?] == true and bot_family(pet.spell4_id) == family)
  end

  # Each rank of the four Engineer summons proxies the limiter on its owner.
  defp bot_summon?(spell4_id) do
    spell4_id > 0 and
      Enum.any?(Store.get_spell4_effects(spell4_id), fn
        %{effectType: 26, dataBits00: @bot_limiter} -> true
        _ -> false
      end)
  end

  @doc """
  A SummonPet effect from `owner` (`%{effect, spell4_id}`, and `cast_root`, the
  cast it came from, when a spell cast it).
  """
  @spec summon(map(), non_neg_integer(), map()) :: map()
  def summon(state, owner, %{effect: effect, spell4_id: spell4_id} = spec) do
    cast_root = Map.get(spec, :cast_root)

    # Cast admission can precede another spawn. Check the current roster,
    # excluding the bot this spell would replace, before changing it.
    with %{} <- Map.get(state.player_info, owner),
         %Entity{} <- Map.get(state.entities, owner),
         counts_as_bot? = bot_summon?(spell4_id),
         family = if(counts_as_bot?, do: bot_family(spell4_id)),
         false <- counts_as_bot? and bot_limit_reached?(live_bot_families(state, owner), family) do
      now = System.monotonic_time(:millisecond)

      # Keep auras shared with the replacement and sync the limiter after the spawn attempt.
      state =
        dismiss_where(
          state,
          owner,
          fn _guid, pet -> replaces_pet?(pet, spell4_id, family, cast_root) end,
          replacing_with: spell4_id,
          sync_limiter: not counts_as_bot?
        )

      # Read after the dismissal: the pets it left are the ones to keep, and the owner's maximum health is without
      # the old bot's Boost.
      info = Map.get(state.player_info, owner)
      entity = Map.fetch!(state.entities, owner)
      siblings = Enum.count(Map.get(info, :pets, %{}), fn {_guid, pet} -> pet.spell4_id == spell4_id end)
      creature_id = Map.get(effect, :dataBits00, 0)
      duration = Map.get(effect, :durationTime) || 0
      expires_at = if duration > 0, do: now + duration
      faction = owner_faction(info)

      # A passive pet (the Scientist's scanbot) only follows. Its place: the first that none
      # of the owner's other pets holds, whatever spell summoned them.
      pet = %{
        owner: owner,
        spell4_id: spell4_id,
        cast_root: cast_root,
        expires_at: expires_at,
        passive: Map.get(effect, :passive, false),
        stance: @assist,
        place: free_place(info),
        counts_as_bot?: counts_as_bot?
      }

      # A marker (False Retreat's, Spell.DesignedLinks.marker?/1) is dropped at its owner's
      # feet and stays there: it holds that spot, attacks nothing and takes no place beside
      # the owner (place -1, which `free_place/1` never hands out).
      marker? = BezgelorWorld.Spell.DesignedLinks.marker?(creature_id)

      {pet, position} =
        if marker?,
          do: {%{pet | passive: true, place: -1} |> Map.put(:spot, entity.position), entity.position},
          else: {pet, behind(entity, pet)}

      # A bot's Dismiss bar: the first slot no other bot holds.
      pet =
        if bot?(pet),
          do: Map.put(pet, :dismiss_slot, Enum.find(@dismiss_slots, &(bar_unit(info, &1) == nil))),
          else: pet

      # In its owner's cluster, for the unit frames that draw one (the moduledoc's "Pet frames").
      pet = if hurtable?(pet), do: Map.put(pet, :cluster_id, owner), else: pet

      # It arrives facing its owner's way.
      rotation = {yaw(entity), 0.0, 0.0}

      level = entity.level || 1

      case Creatures.spawn_pet(state.zone_creatures, creature_id, position, level, faction, pet, rotation) do
        {{:ok, guid}, zone_creatures} ->
          # A pet whose model attack is not its own attacks with its pet spell; the pets of
          # one cast take turns to swing (`swing_phase/2`).
          zone_creatures =
            Creatures.update(zone_creatures, guid, fn c ->
              c = Map.put(c, :swing_phase, swing_phase(spell4_id, siblings))
              c = if hurtable?(pet), do: with_owner_health(c, entity), else: c

              c =
                case {pet_rotation(spell4_id), pet_attack(spell4_id)} do
                  # Its reach is its slash's.
                  {%{slash: slash} = rotation, _} ->
                    Map.merge(c, %{pet_rotation: rotation, pet_attack: slash})

                  {nil, nil} ->
                    c

                  {nil, attack} ->
                    c
                    |> Map.put(:pet_attack, attack)
                    |> Map.put(:pet_attack_interval, attack_interval(attack))
                end

              # A pace that is the summon's, whichever attack the pet swings.
              c =
                case summon_interval(spell4_id) do
                  nil -> c
                  interval -> Map.put(c, :pet_attack_interval, interval)
                end

              # A bot whose swing also restores its owner's shield (`pet_owner_heal/1`).
              c =
                case pet_owner_heal(spell4_id) do
                  nil -> c
                  heal -> Map.put(c, :pet_owner_heal, {heal, owner})
                end

              # A copy of its owner wears the owner's look (`mimic/2`).
              case mimic(creature_id, info) do
                nil -> c
                look -> Map.put(c, :mimic, look)
              end
            end)

          state = %{state | zone_creatures: zone_creatures}
          introduce(state, guid)
          # A bot may take any of the five stances.
          valid = if bot?(pet), do: Enum.sum(@stances), else: 0

          info = Map.update(info, :pets, %{guid => pet}, &Map.put(&1, guid, pet))

          # Retail's order: the bars of slots 1 and 2, the bot's stance, slot 3's bar.
          if bot?(pet) do
            for slot <- [@bot_slot, 2], bar_unit(info, slot), do: show_slot(info, owner, slot)
            send_to(info, %ServerPetStanceChanged{pet_unit_id: guid, stance: @assist})
            if bar_unit(info, 3), do: show_slot(info, owner, 3)
          end

          send_to(info, %ServerPetSpawned{
            pet_unit_id: guid,
            summoning_spell4_id: spell4_id,
            valid_stances: valid,
            stance: if(bot?(pet), do: @assist, else: shown_stance(info))
          })

          if bot?(pet), do: tell_shown_stance(info)

          Logger.info("[Pets] #{owner} summoned pet #{guid} (creature #{creature_id}, spell #{spell4_id})")
          :telemetry.execute([:bezgelor, :pet, :summon], %{count: 1}, %{creature_id: creature_id})

          state = put_in(state.player_info[owner], info)
          if counts_as_bot?, do: sync_bot_limiter(state, owner), else: state

        {{:error, reason}, _} ->
          Logger.warning("[Pets] #{owner}: pet creature #{creature_id} not summoned: #{inspect(reason)}")
          if pet.counts_as_bot?, do: sync_bot_limiter(state, owner), else: state
      end
    else
      _ -> state
    end
  end

  # The pets that are copies of their owner (GitHub #1258): the Stalker's Clone (Spell4Base 23337:
  # Creature2 35141, tiers 54277-54283 and 54285), its Milestone Clone (39016) and the Esper's Fade
  # Out decoy (52897). Each one's only model is Art\\NPC\\InvisibleMan (Creature2DisplayInfo 21780),
  # so its look is its owner's. The client has the spells that copied it, MimicDisguise (effect 100)
  # rows: "Stalker - Clone - Mimic" (38974) and "Esper - Fade Out - Decoy Mimic" (39043). No row
  # casts them, and MimicDisguise has no handler here, so the copy is made at the summon (designed):
  # the owner's race, sex, visuals and face bones, as a player's ServerEntityVisualUpdate and
  # ServerEntityBoneUpdate carry them (`BezgelorProtocol.CreatureView`).
  @mimic_creatures [
    35_141,
    54_277,
    54_278,
    54_279,
    54_280,
    54_281,
    54_282,
    54_283,
    54_285,
    39_016,
    52_897
  ]

  @doc "The look a pet of Creature2 `creature_id` copies from its owner's player info, or nil."
  @spec mimic(non_neg_integer(), map()) :: map() | nil
  def mimic(creature_id, %{character: %{} = character}) when creature_id in @mimic_creatures do
    %{
      race: Map.get(character, :race) || 0,
      sex: Map.get(character, :sex) || 0,
      class: Map.get(character, :class),
      item_visuals: BezgelorProtocol.Packets.World.ServerEntityCreate.player_visuals(character),
      bones: bones(Map.get(character, :appearance))
    }
  end

  def mimic(_creature_id, _info), do: nil

  defp bones(%{bones: [_ | _] = bones}), do: bones
  defp bones(_appearance), do: []

  # A companion walks out to its owner at this pace (m/s; the recording's dagun: about 4 m in 1.4 s).
  @companion_walk 3.0

  @doc """
  Give `owner` a companion (see the moduledoc): Creature2 `creature_id`, which comes in at `position`, walks
  to its place beside the owner and stays with them until `dismiss_companion/3`, its own death, or until a pet goes
  (its owner's death, leaving the zone).
  """
  @spec companion(map(), non_neg_integer(), non_neg_integer(), {float(), float(), float()}) :: map()
  def companion(state, owner, creature_id, position) do
    with %{} = info <- Map.get(state.player_info, owner),
         %Entity{} = entity <- Map.get(state.entities, owner) do
      now = System.monotonic_time(:millisecond)

      pet = %{
        owner: owner,
        spell4_id: nil,
        companion: creature_id,
        counts_as_bot?: false,
        expires_at: nil,
        passive: false,
        stance: @defensive,
        place: free_place(info)
      }

      level = BezgelorWorld.CreatureProperties.level(creature_id) || entity.level || 1
      faction = owner_faction(info)

      case Creatures.spawn_pet(state.zone_creatures, creature_id, position, level, faction, pet, {yaw(entity), 0.0, 0.0}) do
        {{:ok, guid}, zone_creatures} ->
          state = %{state | zone_creatures: zone_creatures}
          introduce(state, guid)

          walk = &CreatureCombat.script_move(&1, behind(entity, pet), @companion_walk, now)
          Logger.info("[Pets] #{owner} has companion #{guid} (creature #{creature_id})")

          put_in(
            %{state | zone_creatures: Creatures.update(state.zone_creatures, guid, walk)}.player_info[owner],
            Map.update(info, :pets, %{guid => pet}, &Map.put(&1, guid, pet))
          )

        {{:error, reason}, _} ->
          Logger.warning("[Pets] #{owner}: companion #{creature_id} not made: #{inspect(reason)}")
          state
      end
    else
      _ -> state
    end
  end

  @doc "Send `owner`'s companions of Creature2 `creature_id` away."
  @spec dismiss_companion(map(), non_neg_integer(), non_neg_integer()) :: map()
  def dismiss_companion(state, owner, creature_id),
    do: dismiss_where(state, owner, fn _guid, pet -> Map.get(pet, :companion) == creature_id end)

  @doc "Does the player info list a companion of Creature2 `creature_id`?"
  @spec companion?(map() | nil, non_neg_integer()) :: boolean()
  def companion?(info, creature_id),
    do: Enum.any?(Map.get(info || %{}, :pets, %{}), fn {_guid, pet} -> Map.get(pet, :companion) == creature_id end)

  @doc "Forget what the lookups have kept (tests, after reloading static data)."
  @spec reset() :: :ok
  def reset do
    for key <- :persistent_term.get() |> Enum.map(&elem(&1, 0)),
        is_tuple(key) and tuple_size(key) > 1 and elem(key, 0) == __MODULE__,
        do: :persistent_term.erase(key)

    :ok
  end

  @doc """
  The auto-attack of the pet a summoning spell makes, when its creature's model
  attack is not the pet's. No table joins them (designed links, by the spells'
  descriptions); cached.

    * The Engineer's bots have no Creature2ModelInfo (so no model auto-attack),
      but the tables have "Engineer - Pet - <Bot> - ... Auto Attack - Tier 1"
      spells (Artillery Bot 34521: 30 m, 0.5 s cast; Bruiser Bot 35503: 4 m
      melee), matched by the bot's name in the summoning spell's description
      ("Engineer - Pet Summon - Artillery Bot - Summon").
    * Spectral Swarm's Phantoms (Creature2 23207, 52772) share the Geist's model,
      whose attack is Shadow Peep's (4495: Moxie and Assault Power, which a pet
      has none of, so it hit for 0). "Esper - Spectral  Swarm- Summon Pet - Tier
      N" attacks with "Esper - Spectral Swarm - Auto Attack #1 - Tier N" (#2 is
      its second swing, `CreatureCombat`): the Spectral Swarm tooltip of tier N
      names that spell's damage row (tier 2, 55666: "each deal
      $(eff=132866.input0pct) magic damage", 132866 the row of 55682).
    * The Geist's own attacks are named "Esper - Pet - Geist - Auto Attack #1 - Tier N" (36174,
      55896 to 55903), its summons "Esper - Geist - Summon Pet - Tier N": the tooltip of tier N names
      that spell's damage row (tier 1, 36155: 74583, the row of 36174).
    * The Figment AMP's Figment (Creature2 40202) has the same model. "Esper - Damage -
      Inlaid - C7 T3 - Summon Figment Proc - Tier 1" (41775) attacks with "Esper - Figment -
      Auto Attack - Tier 1" (41906, 30 m): the AMP's tooltip names its damage row (94422).
  """
  @spec pet_attack(non_neg_integer()) :: non_neg_integer() | nil
  def pet_attack(summon_spell4_id) do
    key = {__MODULE__, :pet_attack, summon_spell4_id}

    case :persistent_term.get(key, :unset) do
      :unset ->
        attack = find_pet_attack(summon_spell4_id)
        :persistent_term.put(key, attack)
        attack

      attack ->
        attack
    end
  end

  defp find_pet_attack(summon_spell4_id) do
    with {:ok, %{description: description}} when is_binary(description) <-
           BezgelorData.Store.get(:spells, summon_spell4_id) do
      cond do
        match = Regex.run(~r/Pet Summon - (.+?) - /, description) ->
          prefix = "Engineer - Pet - #{Enum.at(match, 1)} - "

          find_attack(fn description, _spaced ->
            String.starts_with?(description, prefix) and
              String.ends_with?(description, "Auto Attack - Tier 1")
          end)

        match = Regex.run(~r/^Esper - (.+) - Summon Pet - Tier (\d+)$/, spaced(description)) ->
          [_, name, tier] = match
          attack = "#{name} - Auto Attack #1 - Tier #{tier}"
          wanted = ["Esper - " <> attack, "Esper - Pet - " <> attack]
          find_attack(fn _description, spaced -> spaced in wanted end)

        match = Regex.run(~r/^Esper - .+ - Summon (.+) Proc - Tier (\d+)$/, spaced(description)) ->
          [_, name, tier] = match
          wanted = "Esper - #{name} - Auto Attack - Tier #{tier}"
          find_attack(fn _description, spaced -> spaced == wanted end)

        true ->
          nil
      end
    else
      _ -> nil
    end
  end

  # The Figment's attack (41906): its AMP's tooltip (text 364188) says that attack's damage row
  # (94422) is dealt "per second". No table holds the interval; the spell's global cooldown (750 ms)
  # is only the least it could be.
  #
  # The Engineer's bots, by the tooltips of all their tiers: the Artillerybot (34521, text 390382) and
  # the Diminisherbot (34429, 390920) "every 2s", the Bruiserbot (35503, 392827) "twice every
  # $(eff=97895.data03MS)s", 2000 in that SummonPet row, one cast being both hits, and the Repairbot
  # (49983, 390229) "every 3s".
  @attack_intervals %{
    41_906 => 1_000,
    34_521 => 2_000,
    34_429 => 2_000,
    35_503 => 2_000,
    49_983 => 3_000
  }

  @doc """
  The time (ms) between two of a pet's attacks with `attack`, read from a tooltip
  (`@attack_intervals`); nil for the pets not listed there, which keep the creatures' pace
  (`CreatureCombat`, at least 2.5 s) unless their summon has one (`summon_interval/1`).
  """
  @spec attack_interval(non_neg_integer()) :: pos_integer() | nil
  def attack_interval(attack), do: Map.get(@attack_intervals, attack)

  # The Geist, by the tooltips of all its tiers (texts 291623, 490557 to 490564): "every 2.25s".
  @geist_attack_ms 2_250

  @doc """
  The time (ms) between two attacks of the pet of a summoning spell, where the tooltip gives it for the
  summon: the Esper's Geist, of any tier. nil for the others, whose attack may have a time of its own
  (`attack_interval/1`).
  """
  @spec summon_interval(non_neg_integer()) :: pos_integer() | nil
  def summon_interval(summon_spell4_id) do
    if AbilityPackets.spell4_base(summon_spell4_id) == @geist_base, do: @geist_attack_ms
  end

  # Spell4Base ids of the Stalker's Clone (23337) and of its pet's own spells: "Stalker - Clone Pet -
  # Slash - Base", "Stalker Clone Pet - Precision Strike" and "Stalker Clone Pet - Pounce w/ Snare".
  @clone_base 23_337
  @clone_slash_base 23_348
  @clone_strike_base 23_353
  @clone_pounce_base 23_613
  @clone_slash_ms 1_250
  @clone_strike_ms 5_000

  @doc """
  The spells the pet of a summoning spell casts in turn, when it has more than an auto-attack
  (`CreatureCombat.pet_tick/5`), else nil. Only the Stalker's Clone, each tier with its own tier's
  spells: every tier's tooltip names their effect rows and gives the times ("3 times every 1.25s",
  the three Proxy rows of one Slash - Base; "every 5s"; "if an enemy unit is out of range, the clone
  pounces"). Pounce's range and cooldown are its Spell4's (25 m, 15 s).
  """
  @spec pet_rotation(non_neg_integer()) ::
          %{
            slash: pos_integer(),
            slash_ms: pos_integer(),
            strike: pos_integer(),
            strike_ms: pos_integer(),
            pounce: pos_integer(),
            pounce_range: float(),
            pounce_ms: non_neg_integer()
          }
          | nil
  def pet_rotation(summon_spell4_id) do
    with {:ok, %{base_spell_id: @clone_base, tier_index: tier}} <-
           Store.get(:spells, summon_spell4_id),
         {:ok, %{id: slash}} <- Store.get_spell4_for_tier(@clone_slash_base, tier),
         {:ok, %{id: strike}} <- Store.get_spell4_for_tier(@clone_strike_base, tier),
         {:ok, %{id: pounce} = pounce_spell} <-
           Store.get_spell4_for_tier(@clone_pounce_base, tier) do
      %{
        slash: slash,
        slash_ms: @clone_slash_ms,
        strike: strike,
        strike_ms: @clone_strike_ms,
        pounce: pounce,
        pounce_range: pounce_spell.max_range / 1,
        pounce_ms: pounce_spell.cooldown
      }
    else
      _ -> nil
    end
  end

  @doc """
  The spell an Engineer bot casts at its owner with each swing, or nil: the Repair Bot's "Auto Heal"
  (70622, "Engineer - Pet - Repair Bot - Auto Heal - Tier 1", a HealShields row). Its summon's tooltip:
  "Create a Repairbot that deals ... technology damage to 1 foe and restores ... shield to you every 3s"
  (Spell4 42810), the auto attack's 3 s. In the tables the auto attack (49983) proxies the Auto Heal to
  itself (row 179678, targetFlags 1), and that cast finds nobody to heal here (GitHub #2522), so the heal
  goes with the swing (designed), found by name as `pet_attack/1` finds the attack. If that proxy ever
  reaches the owner, this one has to go, or the shield comes twice.
  """
  @spec pet_owner_heal(non_neg_integer()) :: non_neg_integer() | nil
  def pet_owner_heal(summon_spell4_id) do
    key = {__MODULE__, :pet_owner_heal, summon_spell4_id}

    case :persistent_term.get(key, :unset) do
      :unset ->
        heal = find_pet_owner_heal(summon_spell4_id)
        :persistent_term.put(key, heal)
        heal

      heal ->
        heal
    end
  end

  defp find_pet_owner_heal(summon_spell4_id) do
    with {:ok, %{description: description}} when is_binary(description) <-
           BezgelorData.Store.get(:spells, summon_spell4_id),
         [_, name] <- Regex.run(~r/Pet Summon - (.+?) - /, description) do
      wanted = "Engineer - Pet - #{name} - Auto Heal - Tier 1"
      find_attack(fn description, _spaced -> description == wanted end)
    else
      _ -> nil
    end
  end

  @doc """
  When the `index`th pet (from 0) of one cast of `summon_spell4_id` makes its first swing,
  as a fraction of its swing interval (`CreatureCombat.pet_tick/4`): the pets of one cast
  take turns, evenly spread over one swing (index / n), so that they don't all start the
  same attack animation on the same tick for as long as they live. n is how many of these
  pets one cast summons: the most Proxy rows (Spell4Effects type 26) one spell has that cast
  this summon (Spectral Swarm: 3, so 0, 1/3, 2/3); a pet summoned alone (n 1) swings at once.
  Designed: the tables say all three Phantoms of tiers 2 to 9 arrive together (three Proxy
  rows, no delay; tier 1 delays its second by 50 ms) and nothing about when each swings.
  """
  @spec swing_phase(non_neg_integer(), non_neg_integer()) :: float()
  def swing_phase(summon_spell4_id, index) do
    index / max(per_cast(summon_spell4_id), index + 1)
  end

  @proxy 26

  # The most Proxy rows one spell has that cast `summon_spell4_id`, at least 1.
  defp per_cast(summon_spell4_id), do: Map.get(proxy_counts(), summon_spell4_id, 1)

  # Summon spell => the most Proxy rows one spell has that cast it, from the Spell4Effect table
  # (273,000 rows, read once, not once for each summon spell).
  defp proxy_counts do
    cached(:proxy_counts, fn ->
      BezgelorData.Store.list(:spell4_effects)
      |> Enum.reduce(%{}, fn effect, counts ->
        if Map.get(effect, :effectType) == @proxy,
          do:
            Map.update(
              counts,
              {Map.get(effect, :dataBits00), Map.get(effect, :spellId)},
              1,
              &(&1 + 1)
            ),
          else: counts
      end)
      |> Enum.reduce(%{}, fn {{summon, _spell}, n}, by_summon ->
        Map.update(by_summon, summon, n, &max(&1, n))
      end)
    end)
  end

  @pet_cast_spell 111
  @self_destruct_armed 60_615

  @doc """
  The on-death effects the pet of `summon_spell4_id` carries while its owner has the AMP for them,
  as `{spell4_id, prerequisite_id}`: the PetCastSpell rows (Spell4Effects 111: summon, spell) that
  cast the Engineer's Self-Destruct, 60615 (a mode 2 DelayDeath), on every bot under prerequisite
  24257 (rows of 58755 to 58804, "... bot - AMP - Tier N", which no row casts). The other rows of
  those spells are not cast, among them 62745 (a heal on death, another AMP's).
  """
  @spec death_effects(non_neg_integer()) :: [{non_neg_integer(), non_neg_integer()}]
  def death_effects(summon_spell4_id), do: Map.get(all_death_effects(), summon_spell4_id, [])

  defp all_death_effects do
    cached(:death_effects, fn ->
      for(
        %{effectType: @pet_cast_spell, dataBits00: summon, dataBits01: @self_destruct_armed} = row <-
          BezgelorData.Store.list(:spell4_effects),
        uniq: true,
        do: {summon, {@self_destruct_armed, Map.get(row, :prerequisiteIdCasterApply, 0)}}
      )
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    end)
  end

  # The first spell, in the table's order, whose description (and its spaced form) `fun` accepts.
  defp find_attack(fun) do
    Enum.find_value(attack_descriptions(), fn {description, spaced, id} ->
      if fun.(description, spaced), do: id
    end)
  end

  # The descriptions a pet attack can be found by, in the Spell4 table's order, with the Esper's
  # spaced form: the Engineer's bots' ("Engineer - Pet - <Bot> - ... Auto Attack - Tier 1") and the
  # Esper's ("Esper - <Pet> - Auto Attack #1 - Tier N"). The other 66,000 spells are left out, so a
  # summon spell's first cast looks at a few hundred rows, and the table is read once.
  defp attack_descriptions do
    cached(:attack_descriptions, fn ->
      for spell <- BezgelorData.Store.list(:spells),
          {description, spaced} <- [attack_entry(Map.get(spell, :description))],
          do: {description, spaced, spell.id}
    end)
  end

  defp attack_entry(description) when is_binary(description) do
    engineer? = String.starts_with?(description, "Engineer - Pet - ")
    esper? = String.contains?(description, "Esper")
    if engineer? or esper?, do: {description, if(esper?, do: spaced(description))}
  end

  defp attack_entry(_description), do: nil

  @doc """
  Read the tables the summon spells look their pets' attacks up in, now: called once at start
  (`BezgelorWorld.Application`), so that no zone's first cast of a summon spell does it.
  """
  @spec warm() :: :ok
  def warm do
    attack_descriptions()
    proxy_counts()
    all_death_effects()
    :ok
  end

  # Kept in `:persistent_term` (a read copies nothing); an empty answer is the static data not
  # loaded yet, and is not kept.
  defp cached(name, build) do
    key = {__MODULE__, name}

    case :persistent_term.get(key, :unset) do
      :unset ->
        value = build.()
        if value not in [[], %{}], do: :persistent_term.put(key, value)
        value

      value ->
        value
    end
  end

  # A description with its dashes and spaces evened out ("Spectral  Swarm- Summon").
  defp spaced(description),
    do: description |> String.replace(~r/\s*-\s*/, " - ") |> String.replace(~r/\s+/, " ") |> String.trim()

  @doc """
  A pet's unit for its own casts, with its owner's power: the owner's unit
  properties (Assault and Support Power, ratings, damage and healing
  multipliers) over the pet's own. Designed from three pieces of evidence:
  the summoning abilities' tooltips print the pet's damage row with the same
  token as the player's own hits, computed by the client with the player as
  the caster (Spectral Swarm, Geist, the Engineer's bots); the pet rows scale
  with Assault Power and each tier raises only that coefficient (Spectral
  Swarm 0.05316, 0.0579, 0.06264 ... x Assault Power, 2.838 x level in all), so
  with a pet's own (none) a higher tier would add nothing; and retail pets did
  inherit their owner's properties ("Companion: Fixed an issue in which the
  pet would inherit a 0 base healing multiplier", patch notes 2016-08-31). The
  pet stays a non-player caster (the client's GameFormula 712 cap), its
  level is its owner's.

  `:heals_as` is who the owner is to the heal rules (a player, its faction and match team):
  the pet heals whom its owner could (`Spell.SupportEffects.healable?/2`). Read for heals only.
  """
  @spec with_owner_power(map(), map() | nil) :: map()
  def with_owner_power(%{properties: own} = pet_unit, %{properties: owner} = owner_unit)
      when is_map(owner) do
    pet_unit
    |> Map.put(:properties, Map.merge(own || %{}, owner))
    |> Map.put(:heals_as, Map.take(owner_unit, [:guid, :type, :faction, :pvp_team]))
  end

  def with_owner_power(pet_unit, _owner_unit), do: pet_unit

  @doc """
  A creature's spell unit (`Spell.Unit.from_creature/1`, `target_fields/1`) with what the rules between players
  read of its owner, when it is a player's pet: the duel opponent (`Zone.Duels.hostile?/2`) and the team, the
  state and the faction of its match (`Pvp.Combat.hostile?/2`, `Zone.PvpHooks.unit_fields_of/1`). Between two
  players' sides a pet counts as its owner: whoever may fight the owner may fight the pet, and nobody else
  (`Faction.units_hostile?/2` never makes two player sides enemies). Designed
  (docs/design/designed-values.md, "A pet counts as its owner between players"). `player_info` is the
  zone's; any other unit, and a pet whose owner has left, is unchanged.
  """
  @spec with_owner_side(map(), map()) :: map()
  def with_owner_side(%{owner_guid: owner} = unit, player_info) when is_map_key(player_info, owner) do
    info = Map.fetch!(player_info, owner)

    unit
    |> Map.put(:duel_opponent, info[:duel_opponent])
    |> Map.merge(PvpHooks.unit_fields_of(info))
  end

  def with_owner_side(unit, _player_info), do: unit

  @doc "Dismiss the pets `owner` summoned with `spell4_id` (the scanbot: 0)."
  @spec dismiss_spell(map(), non_neg_integer(), non_neg_integer()) :: map()
  def dismiss_spell(state, owner, spell4_id),
    do: dismiss_where(state, owner, fn _guid, pet -> pet.spell4_id == spell4_id end)

  @doc """
  Dismiss Engineer bots whose summon bases left the owner's active build, or changed rank in it. The client's
  button casts a bot's ability only while a pet of its present rank's summon is out (`Spell.Caster` `pet_switch/3`);
  otherwise it is the summon, which the client refuses by itself while two bots are out (prerequisite 23199, the sum of
  the limiter's stacks on the player, WildStar64.exe 0x1404a4f60).
  """
  @spec dismiss_bots(map(), non_neg_integer(), [non_neg_integer()]) :: map()
  def dismiss_bots(state, _owner, []), do: state

  def dismiss_bots(state, owner, removed_bases) do
    dismiss_where(state, owner, fn _guid, pet ->
      pet[:counts_as_bot?] && AbilityPackets.spell4_base(pet.spell4_id) in removed_bases
    end)
  end

  @doc "The guid of `owner`'s pet summoned with `spell4_id`, or nil."
  @spec pet_of(map(), non_neg_integer(), non_neg_integer()) :: non_neg_integer() | nil
  def pet_of(state, owner, spell4_id) do
    pets = get_in(state.player_info, [owner, :pets]) || %{}
    Enum.find_value(pets, fn {guid, pet} -> if pet.spell4_id == spell4_id, do: guid end)
  end

  @doc """
  Hold `owner`'s pet `guid` at `spot` (a point it walks to and stays at), or send it back to
  its owner's side with nil. The Scientist scanbot goes to the unit it scans this way. It goes within 1 m of the
  spot: at the 5 m a pet leaves to its owner it could stay out of the scan's reach.
  """
  @spec hold_spot(map(), non_neg_integer(), non_neg_integer(), tuple() | nil) :: map()
  def hold_spot(state, owner, guid, spot) do
    case get_in(state.player_info, [owner, :pets, guid]) do
      %{} = pet ->
        put_in(
          state.player_info[owner].pets[guid],
          Map.merge(pet, %{spot: spot, near: spot && @at_spot})
        )

      nil ->
        state
    end
  end

  @doc """
  An order to `owner`'s bots (see the moduledoc): `{:button, slot, index}` (a pet command
  button of a shown bar), `{:command, n}` (to every bot), `{:stance, pet, stance}`
  (ClientPetSetStance, pet 0 for every bot) or `{:go_to, point}`.
  """
  @spec order(map(), non_neg_integer(), tuple(), integer()) :: map()
  def order(state, owner, {:button, slot, index}, now) do
    info = state.player_info[owner]

    with set when is_integer(set) <-
           shown_bar(info, slot) || BezgelorWorld.Zone.PlayerAuras.shown_bar(info, slot),
         {type, command} when type in @command_types <-
           BezgelorData.Store.action_bar_shortcut(set, index) do
      case bar_unit(info, slot) do
        bot when command == @despawn and slot in @dismiss_slots and is_integer(bot) ->
          dismiss_where(state, owner, fn guid, _pet -> guid == bot end)

        _ ->
          order(state, owner, {:command, command}, now)
      end
    else
      _ ->
        Logger.debug("[Pets] #{owner}: no pet command on button #{index} of slot #{slot}")
        state
    end
  end

  def order(state, owner, {:command, @despawn}, _now),
    do: dismiss_where(state, owner, fn _guid, pet -> bot?(pet) end)

  def order(state, owner, {:command, 0}, now) do
    with %{} = info <- state.player_info[owner],
         %{guid: target} <- unit_target(state, info, Map.get(info, :target), now),
         do:
           update_bots(state, owner, fn _guid, pet ->
             free(%{pet | attack: target})
           end),
         else: (_ -> state)
  end

  def order(state, owner, {:command, 1}, now) do
    update_bots(state, owner, fn guid, pet ->
      held = held_now(state, owner, guid, pet, now)
      %{pet | attack: nil, spot: nil, hold_off: held, stopped: now}
    end)
  end

  def order(state, owner, {:go_to, {_, _, _} = point}, _now) do
    # Each bot holds its own spot beside the point, as it stands beside its owner.
    yaw = yaw(Map.get(state.entities, owner))

    update_bots(state, owner, fn _guid, pet ->
      free(%{pet | attack: nil, spot: aside(point, yaw, side(pet))})
    end)
  end

  def order(state, owner, {:stance, which, stance}, now) when stance in @stances do
    info = state.player_info[owner]

    state =
      update_bots(state, owner, fn guid, pet ->
        if which in [0, guid] do
          send_to(info, %ServerPetStanceChanged{pet_unit_id: guid, stance: stance})
          pet = if stance == pet.stance, do: pet, else: free(pet)
          # Out of combat, also out of the one it was sent into.
          pet = if stance in [@passive, @stay], do: %{pet | attack: nil}, else: pet
          %{pet | stance: stance, spot: if(stance == @stay, do: pet_position(state, guid, now))}
        else
          pet
        end
      end)

    tell_shown_stance(state.player_info[owner])
    state
  end

  def order(state, owner, order, _now) do
    Logger.debug("[Pets] #{owner}: order #{inspect(order)} not known")
    state
  end

  # The stance the pet bar's one label stands for: the first bot's, as the client orders its pets; Assist without a bot.
  defp shown_stance(info) do
    bots =
      for {guid, pet} <- Map.get(info || %{}, :pets) || %{},
          bot?(pet),
          do: {guid, Map.get(pet, :stance, @assist)}

    bots |> Enum.min(fn -> {nil, @assist} end) |> elem(1)
  end

  # The client's label reads the first pet of its list, which may be one that takes no stance (see the moduledoc):
  # those get the bots'. After the bots' own, since the client reads the label anew at each message. The pet
  # itself does as before; a companion is no pet to the client.
  defp tell_shown_stance(info) do
    pets = Map.get(info || %{}, :pets) || %{}
    others = for {guid, pet} <- pets, not bot?(pet), not is_map_key(pet, :companion), do: guid

    if others != [] and has_bot?(info) do
      stance = shown_stance(info)

      for guid <- others,
          do: send_to(info, %ServerPetStanceChanged{pet_unit_id: guid, stance: stance})
    end

    :ok
  end

  # Apply `fun` to each of `owner`'s bots (the fields an order uses filled in).
  defp update_bots(state, owner, fun) do
    case Map.get(state.player_info, owner) do
      %{pets: pets} = info when map_size(pets) > 0 ->
        pets =
          Map.new(pets, fn {guid, pet} ->
            pet =
              Map.merge(
                %{stance: @assist, attack: nil, spot: nil, hold_off: nil, stopped: nil},
                pet
              )

            {guid, if(bot?(pet), do: fun.(guid, pet), else: pet)}
          end)

        put_in(state.player_info[owner], %{info | pets: pets})

      _ ->
        state
    end
  end

  defp pet_position(state, guid, now) do
    case Map.get(state.zone_creatures.creatures, guid) do
      %{} = c -> CreatureCombat.current_position(c, now)
      nil -> nil
    end
  end

  @doc "Dismiss every pet of `owner` (death, leaving, GM)."
  @spec dismiss_all(map(), non_neg_integer()) :: map()
  def dismiss_all(state, owner) do
    state
    |> dismiss_where(owner, fn _guid, _pet -> true end, sync_limiter: false)
    |> sync_bot_limiter(owner)
  end

  # Each tick: a bot hurt in a fight is whole again once its owner is out of combat. (A quest's companion is not, nor a
  # bot whose death is held, `Zone.Instance` `hold_pet_death/3`.)
  defp recover(state, owner, guid) do
    zone_creatures =
      case state.zone_creatures.creatures[guid] do
        %{pending_death: _} ->
          state.zone_creatures

        %{entity: %{health: health, max_health: max}, spawn_def: %{pet: pet}} when health < max ->
          if MapSet.member?(state.players_in_combat, owner) or not bot?(pet),
            do: state.zone_creatures,
            else: state.zone_creatures |> Creatures.heal(guid, max) |> elem(1)

        _ ->
          state.zone_creatures
      end

    %{state | zone_creatures: zone_creatures}
  end

  # The health of a pet that can be hurt (`hurtable?/1`) is its owner's maximum health. Its own auras modify that
  # (`Creatures`, `:pet_base_health`: the Diminisherbot's Boost).
  defp with_owner_health(%{entity: pet} = c, %{max_health: max}) when is_integer(max) and max > 0,
    do: c |> Map.put(:pet_base_health, max) |> Map.put(:entity, %{pet | health: max, max_health: max})

  defp with_owner_health(c, _owner), do: c

  @doc "Pet `guid` of `owner` was killed: it is gone, and its button summons it again."
  @spec died(map(), non_neg_integer(), non_neg_integer()) :: map()
  def died(state, owner, guid), do: dismiss_where(state, owner, fn pet, _ -> pet == guid end)

  defp dismiss_where(state, owner, fun, opts \\ []) do
    case Map.get(state.player_info, owner) do
      %{pets: pets} = info when map_size(pets) > 0 ->
        {gone, kept} = Enum.split_with(pets, fn {guid, pet} -> fun.(guid, pet) end)

        # The bars of a bot that goes are hidden before it does; with the last bot, both
        # Dismiss slots.
        left = %{info | pets: Map.new(kept)}
        gone_bots = for {_, p} <- gone, bot?(p), do: p

        hidden =
          cond do
            gone_bots == [] -> []
            has_bot?(left) -> for %{dismiss_slot: slot} <- gone_bots, slot != nil, do: slot
            true -> @dismiss_slots
          end

        Enum.each(hidden, &show_slot(left, owner, &1))

        state =
          Enum.reduce(gone, state, fn {guid, pet}, state ->
            if not is_map_key(pet, :companion), do: send_to(info, %ServerPetDespawned{pet_unit_id: guid})

            # The summon's ServerSpellGo listed its SummonPet row on the owner with no end: the
            # client counts the pet active by it (a bot's button stays its Bot Ability) until the
            # cast's entry is removed. The pets of one cast (Spectral Swarm) share it.
            cast = Map.get(pet, :cast_root)

            if is_integer(cast) and
                 not Enum.any?(kept, fn {_, p} -> Map.get(p, :cast_root) == cast end),
               do: send_to(info, %ServerSpellBuffRemove{server_unique_id: cast, targets: [owner]})

            Logger.info("[Pets] #{owner}: pet #{guid} dismissed")

            %{
              state
              | zone_creatures: Creatures.remove(state.zone_creatures, guid),
                creature_casters: Map.delete(state.creature_casters, guid)
            }
          end)

        # Then the bot bar: it names another bot, or goes with the last.
        if bar_unit(info, @bot_slot) != bar_unit(left, @bot_slot),
          do: show_slot(left, owner, @bot_slot)

        info = drop_summon_auras(left, owner, gone, kept, opts[:replacing_with])
        state = state |> put_in([:player_info, owner], info) |> drop_bot_buffs(owner, gone)

        if Keyword.get(opts, :sync_limiter, true) and Enum.any?(gone, fn {_guid, pet} -> pet[:counts_as_bot?] end),
          do: sync_bot_limiter(state, owner),
          else: state

      _ ->
        state
    end
  end

  # The limiter is a fluff aura, so changing its count only updates the buff.
  # Its first application still comes from the actual Spell4 proxy.
  defp sync_bot_limiter(state, owner) do
    case state.player_info[owner] do
      %{auras: auras} = info when map_size(auras) > 0 ->
        {info, outbound, _changes} =
          PlayerAuras.set_stack_count(info, owner, @bot_limiter, live_bot_count(state, owner))

        send_to_all(state, outbound)
        put_in(state.player_info[owner], info)

      _ ->
        state
    end
  end

  # The buff a bot's Tier 4 put on its owner (`Spell.DesignedLinks.bot_buff/1`) goes with the bot,
  # also when a new one replaces it: the new bot's summon casts it again, and a cast on top of the
  # old one would stack. The bot's own went with the bot.
  defp drop_bot_buffs(state, owner, gone) do
    buffs =
      for {_, p} <- gone, buff = BezgelorWorld.Spell.DesignedLinks.bot_buff(p.spell4_id), do: buff

    if buffs == [] do
      state
    else
      {info, outbound, changes} =
        PlayerAuras.remove(state.player_info[owner], owner, &(&1.spell4_id in buffs), :removed)

      send_to_all(state, outbound)
      properties = Map.get(changes, :properties, [])
      # The zone works out a player's properties (Zone.Instance).
      if properties != [], do: send(self(), {:pet_buff_ended, owner, properties})
      state = put_in(state.player_info[owner], info)
      if @base_health in properties, do: lower_owner_maximum(state, owner), else: state
    end
  end

  # The Diminisherbot's Boost ended: the owner's maximum is the one without it at once, because a bot summoned in
  # its place takes the owner's maximum in this same step. The zone then brings the owner's health down to it and
  # tells the clients (`{:pet_buff_ended, ...}`).
  defp lower_owner_maximum(state, owner) do
    case state.entities[owner] do
      %Entity{max_health: max} = entity when is_integer(max) ->
        properties = PlayerResources.effective_properties(state.player_info[owner])
        put_in(state.entities[owner], %{entity | max_health: PlayerProperties.max_health(properties, max)})

      _ ->
        state
    end
  end

  defp send_to_all(state, outbound) do
    for {:to_all, opcode, data} <- outbound,
        {_guid, %{connection: connection}} <- state.player_info,
        do: Connection.send_packet(connection, opcode, data)
  end

  @doc """
  Every pet's tick: expired pets go; the others follow or attack
  (`CreatureCombat.pet_tick/4`). Returns the state and the casts
  (`{pet_guid, request}`) for the zone to run. O(pets).
  """
  @spec tick(map(), integer()) :: {map(), [{non_neg_integer(), map()}]}
  def tick(state, now) do
    Enum.reduce(state.player_info, {state, []}, fn
      {owner, %{pets: pets}}, {state, casts} when map_size(pets) > 0 ->
        state =
          dismiss_where(state, owner, fn _guid, pet -> is_integer(pet.expires_at) and pet.expires_at <= now end)

        pets = get_in(state.player_info, [owner, :pets]) || %{}

        Enum.reduce(Map.keys(pets), {state, casts}, fn guid, {state, casts} ->
          {state, more} = state |> recover(owner, guid) |> pet_tick(owner, guid, now)
          {state, casts ++ more}
        end)

      _, acc ->
        acc
    end)
  end

  defp pet_tick(state, owner, guid, now) do
    with %{} = info <- state.player_info[owner],
         %Entity{position: owner_position} = entity <- state.entities[owner],
         %{ai: %{state: ai_state}} = c <- Map.get(state.zone_creatures.creatures, guid),
         pet = info.pets[guid],
         :alive <- pet_life(pet, ai_state) do
      {target, pet} = plan(state, info, owner, pet, c, now)
      # It follows its own place beside the owner: two pets on one point would walk one path.
      follow = Map.get(pet, :spot) || aside(owner_position, yaw(entity), side(pet))

      {c, casts} =
        CreatureCombat.pet_tick(
          c,
          follow,
          target,
          now,
          catch_up(owner_position, pet),
          Map.get(pet, :near)
        )

      zone_creatures = Creatures.update(state.zone_creatures, guid, fn _ -> c end)
      state = put_in(state.player_info[owner].pets[guid], pet)
      {%{state | zone_creatures: zone_creatures}, casts}
    else
      # A companion that fell is its owner's no more; its body goes as any creature's does.
      :fallen_companion -> {update_in(state.player_info[owner].pets, &Map.delete(&1, guid)), []}
      # A dead class pet lies where it fell until it is dismissed.
      _ -> {state, []}
    end
  end

  defp pet_life(%{companion: _}, :dead), do: :fallen_companion
  defp pet_life(_pet, :dead), do: :dead
  defp pet_life(_pet, _ai_state), do: :alive

  # Catch-up (report 1344, designed): a bot that its owner leaves more than `combat_pet_catch_up_distance`
  # behind, out of combat, is placed beside the owner (CreatureCombat.pet_tick/5). A pet with a held spot
  # (a stay stance, a marker) keeps it: its follow point is the spot, not the owner's side. nil when
  # the pet holds a spot.
  defp catch_up(owner_position, pet) do
    if Map.get(pet, :spot) == nil do
      {owner_position, Application.get_env(:bezgelor_world, :combat_pet_catch_up_distance, @catch_up_distance)}
    end
  end

  # The owner as the rules of who may hurt whom see it: its faction, its reputation as its auras make it (a Marauder
  # disguise: who is at peace with the owner is with the pet), its match, and its guid (a pet of `info`'s names it),
  # by which a duel opponent's pet knows it (`Zone.Duels.hostile?/2`).
  defp owner_unit(info) do
    character = Map.get(info, :character) || %{}

    %{
      guid: Enum.find_value(Map.get(info, :pets) || %{}, fn {_guid, pet} -> Map.get(pet, :owner) end),
      type: :player,
      faction: Map.get(character, :faction_id) || 166,
      reputation:
        character
        |> Map.get(:id)
        |> BezgelorWorld.Progress.ReputationCache.get()
        |> PlayerAuras.with_overrides(info)
    }
    |> Map.merge(PvpHooks.unit_fields_of(info))
  end

  # The faction a pet is made with, which its owner's allies and foes see: its team's in a match, else its own.
  defp owner_faction(info) do
    Map.get(PvpHooks.unit_fields_of(info), :faction) || Map.get(info.character, :faction_id) ||
      166
  end

  defp gathering_node?(%{entity_type: 5, creature_id: id}),
    do: BezgelorWorld.Zone.Harvest.gathering_node(id) != nil

  defp gathering_node?(_unit), do: false

  # What a pet attacks (see the moduledoc), and the pet with what is over dropped: an order whose target died, a Stop.
  defp plan(_state, _info, _owner, %{passive: true} = pet, _c, _now), do: {nil, pet}

  defp plan(state, info, owner, pet, c, now) do
    pet = still_held(state, info, owner, pet, now)

    case unit_target(state, info, Map.get(pet, :attack), now) do
      %{} = target ->
        {target, pet}

      nil ->
        pet = if Map.get(pet, :attack), do: %{pet | attack: nil}, else: pet
        {stance_target(state, info, owner, pet, c, now), pet}
    end
  end

  defp stance_target(state, info, owner, pet, c, now) do
    selected = Map.get(info, :target)

    owners =
      if held_off?(state, selected, owner, pet),
        do: nil,
        else: unit_target(state, info, selected, now)

    owners = if in_place?(pet, c, owners), do: owners

    case Map.get(pet, :stance, @assist) do
      stance when stance in [@passive, @stay] ->
        nil

      @defensive ->
        if owners && fighting?(state, owners.guid, owner, pet, now),
          do: owners,
          else: nearest_fighter(state, info, owner, pet, c, now)

      @aggressive ->
        owners || nearest(state, info, pet, c, @aggro_range, now, fn _ -> true end)

      @assist ->
        cond do
          owners && joined?(state, owners.guid, owner, pet, now) -> owners
          bot?(pet) -> nearest_fighter(state, info, owner, pet, c, now)
          true -> nil
        end
    end
  end

  # May the pet attack `target` (or nil) by its stance from where it is told to be? A bot that holds a spot (Go To Location)
  # only what it reaches from there.
  defp in_place?(_pet, _c, nil), do: false

  defp in_place?(pet, c, target) do
    case Map.get(pet, :spot) do
      {_, _, _} = spot -> not bot?(pet) or CreatureCombat.pet_reaches?(c, spot, target)
      _ -> true
    end
  end

  # Is `guid` one the Stop command keeps the pet off?
  defp held_off?(_state, nil, _owner, _pet), do: false

  defp held_off?(state, guid, owner, pet),
    do: is_map_key(Map.get(pet, :hold_off) || %{}, guid) or stopped?(state, guid, owner, pet)

  # Stop is over: the bot has another order or another stance.
  defp free(pet), do: %{pet | hold_off: nil, stopped: nil}

  # The creatures the Stop command holds the bot `guid` off (the players by `stopped?/4`): what the owner has selected,
  # what fights the owner, and what the bot is at, whose fight may start with a shot under way; also what an earlier Stop
  # holds it off. `%{guid => does it fight the owner?}`.
  defp held_now(state, owner, guid, pet, now) do
    info = state.player_info[owner]

    at =
      with %{} = c <- state.zone_creatures.creatures[guid],
           {%{guid: target}, _pet} <- plan(state, info, owner, pet, c, now),
           do: target,
           else: (_ -> nil)

    fighters =
      state.zone_creatures
      |> Creatures.fighters()
      |> Enum.filter(&fighting?(state, &1, owner, %{}, now))

    for target <- [Map.get(info, :target), at | fighters],
        is_integer(target) and rival_of(state, target) == nil,
        into: Map.get(pet, :hold_off) || %{},
        do: {target, target in fighters}
  end

  # The pet with what the Stop command still holds it off: not a creature whose fight with the owner is over (dead, or gone
  # home), which is a new foe when it comes again; no player once the duel or the match it was given in is over.
  defp still_held(state, info, owner, pet, now) do
    pet =
      if Map.get(pet, :stopped) && rivals(state, info) == [], do: %{pet | stopped: nil}, else: pet

    case Map.get(pet, :hold_off) do
      %{} = held ->
        held =
          for {guid, fought?} <- held,
              fights? <- [fighting?(state, guid, owner, pet, now)],
              fights? or not fought?,
              into: %{},
              do: {guid, fights?}

        %{pet | hold_off: if(held != %{}, do: held)}

      _ ->
        pet
    end
  end

  # A player, or a player's pet, that a stopped pet leaves alone: until that player strikes the owner again. (Not the other
  # way round: the owner's own hits are also the shots the pet had under way, and damage over time.)
  defp stopped?(state, guid, owner, %{stopped: at}) when is_integer(at) do
    case rival_of(state, guid) do
      nil -> false
      rival -> (get_in(state.player_info, [owner, :pvp_struck, rival]) || at) <= at
    end
  end

  defp stopped?(_state, _guid, _owner, _pet), do: false

  # The player whose side `guid` is on: a player themselves, or the owner of a pet; nil for any other creature.
  defp rival_of(state, guid),
    do: if(is_map_key(state.player_info, guid), do: guid, else: owner(state, guid))

  # May an Assist bot join in on its owner's target? Once it fights the owner (GitHub #3551: it attacked whatever
  # the owner selected). A unit that never fights back (an object to destroy) is on nobody's threat list: it counts once it
  # is hurt. A pet that is no bot (the Esper's Phantoms) has no stance to choose, and attacks the target it was summoned at.
  defp joined?(state, guid, owner, pet, now) do
    not bot?(pet) or fighting?(state, guid, owner, pet, now) or
      case Map.get(state.zone_creatures.creatures, guid) do
        nil -> false
        c -> not Creatures.fights?(c) and c.entity.health < c.entity.max_health
      end
  end

  # Does `guid` fight `owner`: a creature in combat with the owner on its threat list, or a player, or a player's pet, whose
  # side is in a duel or exchanges hits in a match with the owner? A quest's companion minds the creatures only.
  defp fighting?(state, guid, owner, pet, now) do
    case Map.get(state.zone_creatures.creatures, guid) do
      %{ai: %{state: :combat, threat_table: %{^owner => _}}} ->
        true

      _ ->
        rival = rival_of(state, guid)

        is_integer(rival) and not is_map_key(pet, :companion) and
          (get_in(state.player_info, [owner, :duel_opponent]) == rival or
             PvpHooks.fighting?(state, owner, rival, now))
    end
  end

  # The players the owner may be at blows with now: its duel's opponent, the other team of its running match. Nobody,
  # and no look at the zone's players, for an owner in neither. (`unit_target/5` has the last word on each.)
  defp rivals(_state, %{duel_opponent: opponent}) when is_integer(opponent), do: [opponent]

  defp rivals(state, %{pvp_active: true, pvp_team: team}) when team != nil,
    do: for({guid, %{pvp_team: other}} <- state.player_info, other not in [nil, team], do: guid)

  defp rivals(_state, _info), do: []

  # The nearest unit that fights the owner: from the zone's fighting creatures and the owner's rivals with their pets, not
  # a range query over every creature.
  defp nearest_fighter(state, info, owner, pet, c, now) do
    position = CreatureCombat.current_position(c, now)

    theirs =
      state
      |> rivals(info)
      |> Enum.flat_map(&[&1 | Map.keys(get_in(state.player_info, [&1, :pets]) || %{})])

    state.zone_creatures
    |> Creatures.fighters()
    |> Enum.concat(theirs)
    |> Enum.reject(&held_off?(state, &1, owner, pet))
    |> Enum.filter(&fighting?(state, &1, owner, pet, now))
    |> unit_targets(state, info, now)
    |> Enum.filter(&(in_place?(pet, c, &1) and distance(&1.position, position) <= @defend_range))
    |> Enum.min_by(&distance(&1.position, position), fn -> nil end)
  end

  # ponytail: a scan of the creatures in range each tick; a pet has few around it.
  defp nearest(state, info, pet, c, range, now, keep?) do
    position = CreatureCombat.current_position(c, now)

    state.zone_creatures
    |> Creatures.in_range(position, range, false, now)
    |> Enum.map(& &1.entity.guid)
    |> Enum.concat(rivals_in_range(state, info, position, range))
    |> Enum.reject(&held_off?(state, &1, pet.owner, pet))
    |> Enum.filter(keep?)
    |> unit_targets(state, info, now)
    |> Enum.filter(&in_place?(pet, c, &1))
    |> Enum.min_by(&distance(&1.position, position), fn -> nil end)
  end

  defp rivals_in_range(state, info, position, range) do
    for guid <- rivals(state, info),
        %Entity{position: {_, _, _} = at} <- [state.entities[guid]],
        distance(at, position) <= range,
        do: guid
  end

  # `unit_target/5` of each: the owner as the rules see it is the same for all, so it is built once.
  defp unit_targets([], _state, _info, _now), do: []

  defp unit_targets(guids, state, info, now) do
    owner = owner_unit(info)
    Enum.map(guids, &unit_target(state, info, &1, now, owner))
  end

  # The unit `guid`, when it is a living creature or player the owner may fight.
  defp unit_target(state, info, guid, now, owner \\ nil)

  defp unit_target(%{player_info: players} = state, info, guid, _now, owner)
       when is_map_key(players, guid),
       do: player_target(state, guid, owner || owner_unit(info))

  defp unit_target(state, info, guid, now, owner) do
    with guid when is_integer(guid) <- guid,
         %{entity: entity} = c <- Creatures.get(state.zone_creatures, guid, now),
         true <- (entity.health || 0) > 0,
         owner = owner || owner_unit(info),
         # Not a unit that is there for another player alone.
         true <- CreatureView.shown_to?(c, owner.guid),
         # Not the whole unit: a pet asks this of the creatures around it four times a second.
         unit = c |> BezgelorWorld.Spell.Unit.target_fields() |> with_owner_side(state.player_info),
         # A pet leaves gathering nodes alone (Zone.Harvest), whatever its order or stance.
         false <- gathering_node?(unit),
         true <- owner_may_hurt?(owner, unit),
         position = CreatureCombat.current_position(c, now),
         # (a player's pet is let go as its owner is, `player_target/3`)
         true <-
           not is_map_key(state.player_info, unit.owner_guid) or
             near_owner?(state, owner, position) do
      %{guid: guid, position: position, hit_radius: 1.0}
    else
      _ -> nil
    end
  end

  # The player `guid`, when the owner may hurt them (the rule of its own spells, `owner_may_hurt?/2`: a duel or a running
  # match). One in stealth is out of the pet's sight, and one further from the owner than a pet is let to stray
  # (`@catch_up_distance`) is let go: a player has no leash to bring the pet back.
  defp player_target(state, guid, owner) do
    with %{} = info <- state.player_info[guid],
         %Entity{position: {_, _, _} = position} = entity <- state.entities[guid],
         true <-
           owner_may_hurt?(owner, BezgelorWorld.Spell.Unit.player_target_fields(entity, info)),
         false <- PlayerAuras.stealthed?(info),
         true <- near_owner?(state, owner, position) do
      %{guid: guid, position: position, hit_radius: 1.0}
    else
      _ -> nil
    end
  end

  defp near_owner?(state, owner, position) do
    case state.entities[owner.guid] do
      %Entity{position: {_, _, _} = home} -> distance(position, home) <= @catch_up_distance
      _ -> false
    end
  end

  # A pet attacks only what its owner's own spells could hurt (`Spell.Caster.damageable?/2`: an
  # attackable unit, `Spell.Unit.attackable?/1`, that the faction rules let the owner fight), the
  # owner's rule C4 (designed): not the crates, terminals, mailboxes and other objects the player
  # clicks to use (reports 1510, 1711).
  defp owner_may_hurt?(owner, unit), do: BezgelorWorld.Spell.Caster.damageable?(unit, owner)

  @doc "The owner of `guid` when it is a pet, else nil."
  @spec owner(map(), non_neg_integer()) :: non_neg_integer() | nil
  def owner(state, guid), do: Creatures.pet_owner(state.zone_creatures, guid)

  @doc "The owner whose power `guid` attacks with: a class pet's. nil for a companion, which has its own."
  @spec power_owner(map(), non_neg_integer()) :: non_neg_integer() | nil
  def power_owner(state, guid) do
    case get_in(state.zone_creatures.creatures, [guid, :spawn_def, :pet]) do
      %{companion: _} -> nil
      %{owner: owner} -> owner
      _ -> nil
    end
  end

  # The pet appears for every player in view range.
  defp introduce(state, guid) do
    with %{entity: %{position: position}} = creature <- Map.get(state.zone_creatures.creatures, guid) do
      packets = CreatureView.packets_for(creature)

      for {player_guid, %{connection: connection}} <- state.player_info,
          %Entity{position: player_position} <- [state.entities[player_guid]],
          distance(player_position, position) <= @view_range do
        CreatureViewers.add(guid, connection)
        send(connection, {:remember_creature, guid})
        Enum.each(packets, fn {opcode, data} -> Connection.send_packet(connection, opcode, data) end)
      end
    end

    :ok
  end

  # A pet of the cast being summoned (`cast_root`, not nil) is kept.
  defp sibling?(pet, cast_root), do: cast_root != nil and Map.get(pet, :cast_root) == cast_root

  # The first place none of the owner's pets holds (`summon/3`).
  defp free_place(info) do
    taken = MapSet.new(Map.get(info, :pets, %{}), fn {_guid, pet} -> Map.get(pet, :place, 0) end)
    Enum.find(Stream.iterate(0, &(&1 + 1)), &(not MapSet.member?(taken, &1)))
  end

  # A pet stands behind its owner: in place 0 straight behind, in the next places alternately
  # to one side and the other of it (`side/1`).
  defp behind(%Entity{position: {x, y, z}} = entity, pet) do
    yaw = yaw(entity)
    # Forward is (-sin yaw, -cos yaw); behind is the opposite.
    aside({x + :math.sin(yaw) * @behind, y, z + :math.cos(yaw) * @behind}, yaw, side(pet))
  end

  # How far to the side of its owner's line a pet's place is: 0, then +1, -1, +2 ... spreads.
  defp side(pet) do
    place = Map.get(pet, :place, 0)
    spread = if bot?(pet), do: @bot_spread, else: @spread
    div(place + 1, 2) * spread * if(rem(place, 2) == 1, do: 1, else: -1)
  end

  # `side` metres square to the facing `yaw` from `point`: (cos yaw, -sin yaw).
  defp aside({x, y, z}, yaw, side), do: {x + :math.cos(yaw) * side, y, z - :math.sin(yaw) * side}

  defp yaw(%Entity{rotation: {yaw, _, _}}) when is_number(yaw), do: yaw / 1
  defp yaw(_entity), do: 0.0

  # The auras a summon put on its owner through its Proxy rows (the Engineer's bots: "Engineer -
  # Limiter" 56487, a lasting Fluff) go with its pets, unless a pet left was summoned by a spell
  # that proxies the same one, including an incoming replacement. The limiter is synced
  # separately from the live roster. Other removals are told to the owner only, and so are the
  # properties they changed (the Geist's "Damage Taken is reduced by 15%", 70277).
  defp drop_summon_auras(info, owner, gone, kept, replacing_with) do
    still = Enum.flat_map(kept, fn {_, p} -> summon_proxies(p.spell4_id) end)
    still = MapSet.new(if replacing_with, do: summon_proxies(replacing_with) ++ still, else: still)

    spells =
      gone
      |> Enum.flat_map(fn {_, p} ->
        proxies = summon_proxies(p.spell4_id)
        if p[:counts_as_bot?], do: List.delete(proxies, @bot_limiter), else: proxies
      end)
      |> Enum.reject(&MapSet.member?(still, &1))

    if spells == [] do
      info
    else
      {info, outbound, changes} =
        BezgelorWorld.Zone.PlayerAuras.remove(info, owner, &(&1.spell4_id in spells), :removed)

      for {_to, opcode, bin} <- outbound, do: Connection.send_packet(info.connection, opcode, bin)
      properties = Map.get(changes, :properties, [])
      if properties != [], do: send(self(), {:pet_buff_ended, owner, properties})
      info
    end
  end

  defp summon_proxies(spell4_id) do
    for e <- BezgelorData.Store.get_spell4_effects(spell4_id),
        Map.get(e, :effectType) == @proxy,
        id = Map.get(e, :dataBits00, 0),
        id > 0,
        uniq: true,
        do: id
  end

  @doc "The ActionBarShortcutSet the bots show in ShortcutSet slot `slot`, or nil."
  @spec shown_bar(map() | nil, non_neg_integer()) :: non_neg_integer() | nil
  def shown_bar(info, slot) do
    if bar_unit(info, slot), do: if(slot == @bot_slot, do: @bot_bar, else: @dismiss_bar)
  end

  @doc """
  The bot the bar in ShortcutSet slot `slot` names, or nil: the bot bar's is the bot with the
  first Dismiss slot, a Dismiss bar's the bot that holds the slot.
  """
  @spec bar_unit(map() | nil, non_neg_integer()) :: non_neg_integer() | nil
  def bar_unit(info, slot) do
    pets = Map.get(info || %{}, :pets, %{})
    bots = for {guid, pet} <- pets, bot?(pet), do: {Map.get(pet, :dismiss_slot), guid}

    case slot do
      @bot_slot ->
        # nil (no Dismiss slot) sorts after the numbers.
        bots |> Enum.min(fn -> {nil, nil} end) |> elem(1)

      slot when slot in @dismiss_slots ->
        Enum.find_value(bots, fn {held, guid} -> if held == slot, do: guid end)

      _ ->
        nil
    end
  end

  @doc """
  Is this pet (a spawn definition's `:pet`) an Engineer's bot: lasting, and not passive? (A quest's
  companion has no end of its own either, and is no bot.)
  """
  @spec bot?(map() | nil) :: boolean()
  def bot?(%{expires_at: nil, passive: passive} = pet), do: not passive and not is_map_key(pet, :companion)
  def bot?(_pet), do: false

  @doc """
  Can this pet (a spawn definition's `:pet`) be hurt and killed? An Engineer's bot and the Esper's Geist, of any
  tier. Everything else a bot has (bars, stances, orders, the limit, its recovery) is `bot?/1`'s.
  """
  @spec hurtable?(map() | nil) :: boolean()
  def hurtable?(nil), do: false
  def hurtable?(pet), do: bot?(pet) or geist?(pet)

  defp geist?(%{spell4_id: spell4_id}) when is_integer(spell4_id),
    do: AbilityPackets.spell4_base(spell4_id) == @geist_base

  defp geist?(_pet), do: false

  defp has_bot?(info), do: Enum.any?(Map.get(info || %{}, :pets, %{}), fn {_, p} -> bot?(p) end)

  # Send the owner what slot `slot` shows now: the bots' bar, else an ActionBarSet aura's, else
  # nothing.
  defp show_slot(%{connection: connection} = info, owner, slot) do
    {unit, set} =
      case bar_unit(info, slot) do
        nil -> {owner, BezgelorWorld.Zone.PlayerAuras.shown_bar(info, slot) || 0}
        bot -> {bot, shown_bar(info, slot)}
      end

    {:to_player, opcode, bin} = BezgelorWorld.Zone.PlayerAuras.action_bar(unit, slot, set)
    Connection.send_packet(connection, opcode, bin)
  end

  defp send_to(%{connection: connection}, %module{} = packet) do
    {:ok, writer} = module.write(packet, PacketWriter.new())
    Connection.send_packet(connection, module.opcode(), PacketWriter.to_binary(writer))
  end

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) * (x1 - x2) + (y1 - y2) * (y1 - y2) + (z1 - z2) * (z1 - z2))
end
