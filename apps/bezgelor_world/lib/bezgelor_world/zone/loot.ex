defmodule BezgelorWorld.Zone.Loot do
  @moduledoc """
  Loot inside a zone instance: corpse tags, loot pinatas, pickup, vacuum,
  group loot rules (need/greed rolls, round robin, master loot), bag-full
  overflow to mail, and the progression feed. Replaces the old
  "credits and junk straight into the bag" `KillLoot`.

  The zone calls one function per event: `damaged/3` (a player hit a
  creature: tagging), `killed/4` (a creature died), `request/3` (the loot
  messages from `BezgelorWorld.Handler.LootHandler`), `tick/2` (each second:
  roll and free-for-all timers, pinata expiry, stale tags), `left/2` (logout,
  teleport) and `introduce/3` (a player entering sees its party's pinatas).
  Its state lives in `state.loot`. Pure decisions are in
  `BezgelorWorld.Loot.{Profile, Roller, Rules}`.

  ## What the client expects (decompiled handlers)

    * A drop is a **PinataLoot unit** (EntityType 18; model CreatureId = the
      LootPinataInfo creature, ItemId, ItemCount, LootType) whose unit id is
      the drop's LootUnitId. ServerLootNotify (OwnerUnitId = the corpse)
      registers the drops in the client's loot manager and queues them on the
      corpse, which "explodes" them when its death animation reaches its loot
      event (or at once when no such event): the pinata bits fly out.
    * The client picks up **cash** by itself when the player walks within
      2 x radius of it (GameFormula 428), and **items** when the player clicks
      a pinata or presses the Vacuum key (ClientLootVacuum, enabled while a
      lootable item pinata is within 30 units, GameFormula 326, or a lootable
      cash pinata is anywhere, so the vacuum takes cash at any distance). Both send
      ClientLootItem (or ClientLootVacuum); the server decides.
    * The key is offered for the pinata **units the client has**, so a pinata is
      in view like any unit: destroyed for a member beyond 220 units, sent
      again within 200 (`tick/2`, `BezgelorProtocol.CreatureView`'s ranges).
    * ServerLootGrant removes the pinata (the client destroys the unit and
      fires LootTakenBy); the item itself arrives as ServerItemAdd, credits as
      ServerChannelUpdateLoot + ServerCombatReward.
    * Rolls: a drop with RequiresRoll is in GameLib.GetLootRolls (the
      NeedVsGreed popup); ClientLootRollAction answers; ServerLootRoll tells
      the party each choice; ServerLootWinner ends it, listing every Need and
      Greed roll, the winner's included (need rolls are sent as value + 100).
    * Master loot: a drop with a master list is in GameLib.GetMasterLoot;
      the master's ClientLootAssignMaster picks the member.

  ## Who loots (tagging)

  Solo-rank creatures are "soft kill" (the client's IsSoftKill): every player
  who fought it (its threat list) gets loot, one roll of the table per party
  (a player alone, or a group with its members near the corpse). Group and
  raid creatures are tagged by the first player to hit them
  (ServerUnitTagOwner 0x093E, which greys the nameplate for everyone else):
  only that player's party loots. A tag lapses when the creature leaves
  combat. See `BezgelorWorld.Loot.Profile` and `BezgelorWorld.Loot.Rules`.

  ## Personal loot

  Beside its party's loot, a kill can give each player items of their own
  (`Loot.Roller.own/3`: a boss of a veteran dungeon, in place of world gear;
  `Loot.Roller.personal/2`: any creature of the config, none so far). The party sees them and is
  told who took them, but only their owner can take them, whatever the group's
  loot rules: they are never rolled, never open to the others and not tradable
  to the group. In an instance every member of the party's group who is in it
  gets theirs, dead or far off too; who cannot get to theirs has it at once, and so
  has everyone where the group is moved on too soon (`DungeonLoot.at_once?/2`). A
  dungeon boss's item is for those of them who took part in its fight
  (`CreatureCombat.shared_fight?/2`), and by mail for who did and is not in the zone.
  """

  alias BezgelorCore.{AI, Entity, EntityId}
  alias BezgelorData.{DungeonLoot, RandomStats, ScaledItems}
  alias BezgelorDb.ItemNumber
  alias BezgelorProtocol.{Connection, CreatureView, PacketWriter}
  alias BezgelorProtocol.Packets.World.Chat.ServerChat

  alias BezgelorProtocol.Packets.World.{
    LootItem,
    NetworkItem,
    ServerChannelUpdateLoot,
    ServerCombatReward,
    ServerEntityCreate,
    ServerEntityDestroy,
    ServerItemAdd,
    ServerItemModified,
    ServerLootCanLoot,
    ServerLootGrant,
    ServerLootNotification,
    ServerLootNotify,
    ServerLootRemove,
    ServerLootRoll,
    ServerLootWinner,
    ServerUnitAware,
    ServerUnitTagOwner
  }

  alias BezgelorWorld.Group.Manager, as: Groups
  alias BezgelorWorld.Guild.Manager, as: Guilds
  alias BezgelorWorld.Loot.{BossBagDelivery, Config, DropLog, Place, Profile, Roller, Rules, Seed}
  alias BezgelorWorld.Zone.{CreatureCombat, Creatures, PendingSaves, PublicEvents, Stored}

  require Logger

  @currency_credits 1

  # (`paid`: the fights of several bosses that have given their personal items, `gives_own/2`)
  defstruct drops: %{}, tags: %{}, round_robin: %{}, paid: MapSet.new()

  @type t :: %__MODULE__{}

  @doc "A fresh loot state."
  def new, do: %__MODULE__{}

  defp loot(state), do: Map.get(state, :loot) || %__MODULE__{}
  defp put_loot(state, loot), do: Map.put(state, :loot, loot)

  # ---------------------------------------------------------------------------
  # Tagging
  # ---------------------------------------------------------------------------

  @doc "A player hit a creature: the first player hit tags it (`{player_guid, group_id}`)."
  @spec damaged(map(), non_neg_integer(), non_neg_integer()) :: map()
  def damaged(state, creature_guid, attacker_guid) do
    l = loot(state)

    with false <- Map.has_key?(l.tags, creature_guid),
         false <- undying?(state, creature_guid),
         true <- EntityId.player?(attacker_guid),
         %{character: %{id: cid}} <- state.player_info[attacker_guid] do
      group_id = Groups.group_id(cid) || 0
      tag = {attacker_guid, group_id}
      announce_aware(state, creature_guid, attacker_guid)
      state = set_creature_tag(state, creature_guid, tag)
      :telemetry.execute([:bezgelor, :loot, :tag], %{count: 1}, %{zone_id: state.zone_id})
      Logger.debug("[Loot] #{creature_guid} tagged by #{attacker_guid} (group #{group_id})")
      put_loot(state, %{loot(state) | tags: Map.put(l.tags, creature_guid, tag)})
    else
      _ -> state
    end
  end

  # A unit no hit kills (a script spawned it with `undying: true`) is nobody's to loot. ServerUnitAware would also end the
  # effects the client plays from its birth on (the arrow over Vicious Vlogg's ship, 6181).
  defp undying?(state, guid), do: match?(%{spawn_def: %{undying: true}}, Map.get(state.zone_creatures.creatures, guid))

  # Sent to whoever sees the creature at its first hit, once, before its tag owner, as retail captures show
  # (ServerUnitAware). Not for a unit that never fights (`Creatures.fights?/1`: a hit does not put it in combat), which
  # notices nobody: the client then draws the unit's effects for having noticed somebody (Creature2Action) in place of
  # those it appeared with. An Osun Ore Deposit or a Kel Ulgar War Drum is such an effect on an invisible model, has none
  # for noticing, and would be there unseen.
  defp announce_aware(state, creature_guid, attacker_guid) do
    creature = state.zone_creatures.creatures[creature_guid]

    if creature && Creatures.fights?(creature) do
      data = encode(%ServerUnitAware{unit_id: creature_guid, other_id: attacker_guid})

      for pid <- BezgelorWorld.CreatureViewers.viewers(creature_guid),
          do: Connection.send_packet(pid, :server_unit_aware, data)
    end

    :ok
  end

  defp set_creature_tag(state, creature_guid, {unit, group}) do
    packet = %ServerUnitTagOwner{unit_id: creature_guid, tag_owner_unit_id: unit, group_tag_owner: group}
    data = encode(packet)

    for pid <- BezgelorWorld.CreatureViewers.viewers(creature_guid),
        do: Connection.send_packet(pid, :server_unit_tag_owner, data)

    tag = if unit == 0 and group == 0, do: nil, else: {unit, group}

    %{
      state
      | zone_creatures:
          Creatures.update(state.zone_creatures, creature_guid, &Map.put(&1, :tag, tag))
    }
  end

  defp clear_tag(state, creature_guid) do
    l = loot(state)

    if Map.has_key?(l.tags, creature_guid) do
      state
      |> set_creature_tag(creature_guid, {0, 0})
      |> put_loot(%{l | tags: Map.delete(l.tags, creature_guid)})
    else
      state
    end
  end

  # ---------------------------------------------------------------------------
  # Kills
  # ---------------------------------------------------------------------------

  @doc """
  A creature died: roll its loot for each looting party and drop the pinatas, and drop the virtual
  items a running public event yields for it, one per credited player (`virtual_dropped/4`).
  `killer` and `guids` are the killer and the creature's threat list.
  """
  @spec killed(map(), non_neg_integer(), [non_neg_integer()], Entity.t()) :: map()
  def killed(state, killer, guids, %Entity{creature_id: creature_id} = creature)
      when is_integer(creature_id) do
    state =
      if no_loot?(state, creature.guid),
        do: forget(state, creature.guid),
        else: roll(state, killer, guids, creature)

    if flagged?(state, creature.guid, :no_gift),
      do: state,
      else: event_virtual_dropped(state, guids, creature)
  end

  def killed(state, _killer, _guids, _creature), do: state

  # A public event objective's item (types 22 and 28) comes off the unit as a pinata of the credited
  # players' own (`Zone.PublicEvents.virtual_yields/3`): looting it is the progress, nothing goes in the
  # bags.
  defp event_virtual_dropped(state, guids, %Entity{} = creature) do
    case BezgelorWorld.Zone.PublicEvents.virtual_yields(state, creature.creature_id) do
      [] ->
        state

      items ->
        Enum.reduce(Enum.uniq(List.wrap(guids)), state, fn guid, state ->
          virtual_dropped(state, guid, creature, items, :event)
        end)
    end
  end

  # Designed: a script marks a creature whose death is the mechanic's, not a fight's, with the flag `no_loot`
  # (`{:set_flags, who, %{no_loot: true}}`): Infestation's Contaminated Shiphands die of the medicine that heals them
  # (Scripts.InfestationShip marks them when they are contaminated, before the medicine can reach them) and drop
  # nothing. docs/design/designed-values.md ("Loot").
  defp no_loot?(state, guid), do: flagged?(state, guid, :no_loot)

  # The flag `no_gift` is the same for a public event's item: a unit the objective's TargetGroup lists but
  # that does not hold the item (the Doorbuster's store doors, listed beside the presents).
  @doc """
  Did a script mark the creature `no_experience` (`{:set_flags, who, %{no_experience: true}}`)? Its death gives no
  kill experience: a residence's level 50 Osun, killed by the powers of a challenge.
  """
  @spec no_experience?(map(), non_neg_integer()) :: boolean()
  def no_experience?(state, guid), do: flagged?(state, guid, :no_experience)

  # A training dummy (`CreatureCombat.training_dummy?/1`) gives neither, without a script. A unit whose spawn definition
  # has the flag has it from the moment it stands (the jabbits of the Hedge Maze: `Housing.Plugs`).
  defp flagged?(state, guid, flag) do
    case Map.get(state.zone_creatures.creatures, guid) do
      %{script_flags: %{^flag => true}} -> true
      %{spawn_def: %{^flag => true}} -> true
      %{} = c -> CreatureCombat.training_dummy?(c) or run_over?(c)
      nil -> false
    end
  end

  # (nor does one a hoverbike of Road Kill ran over)
  defp run_over?(creature), do: BezgelorWorld.Zone.RunOver.run_over?(creature, System.monotonic_time(:millisecond))

  @doc "A creature died and drops nothing: its tag goes."
  @spec forget(map(), non_neg_integer()) :: map()
  def forget(state, guid) do
    l = loot(state)
    state = put_loot(state, %{l | tags: Map.delete(l.tags, guid)})
    %{state | zone_creatures: Creatures.update(state.zone_creatures, guid, &Map.delete(&1, :tag))}
  end

  defp roll(state, killer, guids, %Entity{creature_id: creature_id} = creature) do
    tag = Map.get(loot(state).tags, creature.guid)
    state = forget(state, creature.guid)
    config = Config.get()
    profile = creature_id |> Profile.for_creature(creature.level || 1, config) |> instance_add(state) |> placed(state)

    if (Profile.lootable?(profile) or BezgelorData.Loot.path_resource_drops(creature_id) != []) and not summoned_add?(state, creature) do
      parties = parties(state, profile, tag, Enum.uniq([killer | guids]), creature.position, config)
      {{fighters, away}, state} = gives_own(state, profile, creature.guid)
      state = Enum.reduce(parties, state, &drop_for_party(&2, &1, profile, creature, config, fighters))
      own_by_mail(state, in_group(away, parties), profile, creature)
      state
    else
      state
    end
  rescue
    error ->
      Logger.warning("[Loot] Loot for #{creature.guid} failed: #{Exception.format(:error, error, __STACKTRACE__)}")
      state
  end

  # Designed: an add drops nothing. A creature another unit put into the world (a SummonCreature spell's
  # `summon`, a creature script's spawn: its spawn def's `add_of`) goes with its summoner, so it is
  # part of the summoner's fight, not loot of its own. A spawn that says `loot: true` has no summoner, and one the
  # instance names as a boss (a boss an encounter brings out) still drops. docs/design/designed-values.md ("Loot").
  defp summoned_add?(state, %Entity{guid: guid, creature_id: id}) do
    case Map.get(state.zone_creatures.creatures, guid) do
      %{spawn_def: %{summon: owner}} when not is_nil(owner) -> not instance_boss?(state, id)
      %{spawn_def: %{add_of: owner}} when not is_nil(owner) -> not instance_boss?(state, id)
      _ -> false
    end
  end

  @doc """
  Does a creature that has just died give kill experience, as far as it is a boss's add? With the zone's state, which
  keeps count.

  An add that a boss of the instance put into the world (its summoner, `summon` or `add_of`, is a boss the instance names,
  and it is none itself) gives none, as it drops no loot: a boss can bring such adds for as long as the fight lasts. Where
  a fight brings a fixed number of them, its script says how many (`experience: n` on the spawn, `"experience": n` in the
  instance's file): the first n of that creature give theirs in one run of the instance, however often the fight begins
  again. An add whose summoner is gone, and one of a creature that is no boss, pays as before. Designed:
  docs/design/designed-values.md ("Loot").
  """
  @spec add_experience(map(), Entity.t()) :: {boolean(), map()}
  def add_experience(state, %Entity{guid: guid, creature_id: id} = creature) do
    case Map.get(state.zone_creatures.creatures, guid) do
      %{spawn_def: %{experience: most}} when is_integer(most) ->
        paid = Map.get(state, :paid_adds, %{})
        n = Map.get(paid, id, 0)
        if n < most, do: {true, Map.put(state, :paid_adds, Map.put(paid, id, n + 1))}, else: {false, state}

      _ ->
        {not boss_add?(state, creature), state}
    end
  end

  defp boss_add?(state, %Entity{guid: guid, creature_id: id}) do
    creatures = state.zone_creatures.creatures

    with %{spawn_def: def} <- Map.get(creatures, guid),
         owner when not is_nil(owner) <- Map.get(def, :summon) || Map.get(def, :add_of),
         %{entity: %{creature_id: owner_id}} <- Map.get(creatures, owner) do
      instance_boss?(state, owner_id) and not instance_boss?(state, id)
    else
      _ -> false
    end
  end

  defp placed(nil, _state), do: nil

  defp placed(%Profile{creature_id: id} = profile, state) do
    world = Map.get(state, :zone_id)
    instance = get_in(state, [:zone_data, :instance])

    %{
      profile
      | place: Place.of_kill(world, instance, profile),
        dungeon: if(DungeonLoot.boss?(world, id), do: world),
        adventure: Place.adventure_fight(world, instance, profile)
    }
  end

  # The players this death gives an item of the dungeon's own (`Roller.own/3`): who took part in the fight, `{unit ids of
  # those in the zone, character ids of those who are not}`. Bosses fought together pay once between them: with the last of
  # them to die.
  defp gives_own(state, %Profile{dungeon: nil}, _guid), do: {{[], []}, state}

  defp gives_own(state, %Profile{dungeon: world, creature_id: id}, guid) do
    l = loot(state)

    case DungeonLoot.fight(world, id) do
      [_alone] ->
        {fighters(state, [state.zone_creatures.creatures[guid]]), state}

      fight ->
        if MapSet.member?(l.paid, fight) or Enum.any?(fight, &standing?(state, &1)),
          do: {{[], []}, state},
          else: {fighters(state, units_of(state, fight)), put_loot(state, %{l | paid: MapSet.put(l.paid, fight)})}
    end
  end

  # Who took part in the fight with these bosses, dead or alive, in the zone or not: as for a world boss's reward, the
  # Taunt besides, and as there one character of an account.
  defp fighters(state, dead) do
    part? = fn guid -> Enum.any?(dead, &CreatureCombat.shared_fight?(&1, guid)) end
    fought = PublicEvents.one_of_each_account(state, PublicEvents.fighters(state, part?))
    {here, away} = Enum.split_with(fought, fn {_cid, guid} -> is_map_key(state.player_info, guid) end)
    {Enum.map(here, &elem(&1, 1)), Enum.map(away, &elem(&1, 0))}
  end

  defp units_of(state, creature_ids) do
    units = Creatures.units_by_creature(state.zone_creatures)
    for id <- creature_ids, {guid, _} <- Map.get(units, id, %{}), do: state.zone_creatures.creatures[guid]
  end

  # Of the characters `away` those who are still in a group that loots here.
  defp in_group([], _parties), do: []

  defp in_group(away, parties) do
    members = for party <- parties, guid <- party.members, cid <- Groups.members(character_id(guid)), into: MapSet.new(), do: cid
    away |> Enum.filter(&(&1 in members)) |> Enum.sort()
  end

  # A dungeon boss's item for who took part and is not in the zone when it falls: drawn and written by the character's
  # writer. (Nothing of the zone's state goes into the function: it is kept in a table until then.)
  defp own_by_mail(state, away, profile, creature) do
    name = creature.name || profile.name || "Boss"
    kill = %{name: name, dungeon: {state.zone_id, state.instance_id}}

    for {cid, i} <- Enum.with_index(away) do
      send_own(cid, kill, fn character ->
        Roller.own(profile, Roller.looter(character), Seed.rand({:own_away, profile.creature_id, i}))
      end)
    end
  end

  # (what the others have got stands, whatever happens here)
  defp send_own(cid, kill, reward) do
    BossBagDelivery.to_absent(cid, kill, reward)
  rescue
    error -> own_not_sent(cid, kill, error)
  catch
    :exit, reason -> own_not_sent(cid, kill, reason)
  end

  defp own_not_sent(cid, kill, reason) do
    Logger.error("[Loot] The item of #{kill.name} for character #{cid} was not sent: #{inspect(reason, limit: 8)}", character_id: cid)
  end

  # (the one that has just died is dead already)
  defp standing?(state, creature_id) do
    state.zone_creatures
    |> Creatures.units_by_creature()
    |> Map.get(creature_id, %{})
    |> Enum.any?(fn {guid, _} -> Creatures.targetable?(state.zone_creatures, guid) end)
  end

  defp instance_boss?(state, id) do
    case BezgelorData.Instances.for_world(Map.get(state, :zone_id)) do
      %{} = doc -> MapSet.member?(Place.bosses(doc), id)
      _ -> false
    end
  end

  # Designed: inside an instance, boss loot is its bosses'. A creature whose Creature2Difficulty is Prime for a
  # group or a raid (the `:group_boss` / `:raid_boss` tiers) that the instance does not name as a boss (an
  # encounter's boss, its `defeated_by`, or a spawn with `role` "boss" or "miniboss") is an add a script brought,
  # and drops as the trash of its group size: Wrathbone's Flamelings (Creature2 67977, difficulty 12 like
  # Wrathbone; the veteran's 71229 is a group Fodder, 7) each dropped a boss's guaranteed gear.
  # docs/design/designed-values.md ("Loot").
  @add_tiers %{group_boss: :group_trash, raid_boss: :raid_trash}

  # A kit unit whose instance entry says `"loot": "none"` drops nothing at all: Wrathbone's Flamelings dropped
  # nothing on retail (a tester, 2026-12-09); as group trash they still dropped junk and materials.
  defp instance_add(%Profile{creature_id: id} = profile, state) when is_integer(id) do
    doc = BezgelorData.Instances.for_world(Map.get(state, :zone_id))

    if is_map(doc) and MapSet.member?(lootless(doc), id),
      do: %{profile | tier: nil},
      else: instance_add_tier(profile, doc)
  end

  defp instance_add(profile, _state), do: profile

  @doc """
  Is `creature_id` a kit unit of this zone's instance whose entry says `"loot": "none"`? Such a unit gives no kill
  experience either, and so no OmniBits: Wrathbone's Flamelings gave neither on retail (a tester, 2026-12-10).
  """
  @spec rewardless?(map(), integer()) :: boolean()
  def rewardless?(state, creature_id) when is_integer(creature_id) do
    case BezgelorData.Instances.for_world(Map.get(state, :zone_id)) do
      doc when is_map(doc) -> MapSet.member?(lootless(doc), creature_id)
      _ -> false
    end
  end

  def rewardless?(_state, _creature_id), do: false

  defp lootless(doc) do
    for %{"loot" => "none", "creature_id" => c} <- List.wrap(doc["trash"]),
        id <- if(is_map(c), do: Map.values(c), else: [c]),
        is_integer(id),
        into: MapSet.new(),
        do: id
  end

  defp instance_add_tier(%Profile{tier: tier, creature_id: id} = profile, doc) when is_map_key(@add_tiers, tier) do
    case doc do
      %{"kind" => kind} when kind != "world_boss" ->
        bosses = Place.bosses(doc)
        if bosses == MapSet.new() or MapSet.member?(bosses, id), do: profile, else: %{profile | tier: @add_tiers[tier]}

      _ ->
        profile
    end
  end

  defp instance_add_tier(profile, _doc), do: profile

  # The looting parties: `%{members: [guid], group_id, settings}`.
  defp parties(state, profile, tag, contributors, position, config) do
    players = Enum.filter(contributors, &Map.has_key?(state.player_info, &1))

    tagged =
      case {profile.hard_tag, tag} do
        {true, {tagger, group_id}} -> party_of(state, tagger, group_id, position, config)
        _ -> nil
      end

    if tagged do
      [tagged]
    else
      players
      |> Enum.map(&party_of(state, &1, current_group(state, &1), position, config))
      |> Enum.reject(&is_nil/1)
      |> Enum.uniq_by(& &1.key)
    end
  end

  defp current_group(state, guid) do
    case state.player_info[guid] do
      %{character: %{id: cid}} -> Groups.group_id(cid) || 0
      _ -> 0
    end
  end

  # A player's party: alone, or its group's members in this instance near the corpse.
  defp party_of(state, guid, group_id, position, config) do
    settings = if group_id not in [0, nil], do: Groups.loot_settings(group_id)

    cond do
      settings != nil ->
        cid = char_field(state, guid, :id)
        member_cids = if cid, do: Groups.members(cid), else: []

        members =
          for mcid <- member_cids,
              mguid = EntityId.player(mcid),
              eligible?(state, mguid, position, config.group_range),
              do: mguid

        members = if members == [] and Map.has_key?(state.player_info, guid), do: [guid], else: members

        if members == [],
          do: nil,
          else: %{
            key: {:group, group_id},
            group_id: group_id,
            members: Enum.sort(members),
            settings: settings
          }

      Map.has_key?(state.player_info, guid) ->
        %{key: {:solo, guid}, group_id: nil, members: [guid], settings: nil}

      true ->
        nil
    end
  end

  defp eligible?(state, guid, position, range) do
    with %{ghost: nil} <- state.player_info[guid],
         %Entity{position: p, health: h} when is_integer(h) and h > 0 <- state.entities[guid] do
      distance(p, position) <= range
    else
      _ -> false
    end
  end

  @doc """
  The players `guids` won a stage of a veteran adventure: its gear (`Roller.stage/4`) drops once for their group, which shares
  it by its loot rules. It lies beside the player who has the most of the others near. Of players in several parties the
  largest one gets it. `stage` is its public event, or a name when it is none (`{:adventure_gear, who, stage}` of a script).
  """
  @spec stage_won(map(), non_neg_integer() | String.t(), [non_neg_integer()]) :: map()
  def stage_won(state, stage, guids),
    do: adventure_gear(state, guids, "Stage #{stage}", &Roller.stage(state.zone_id, &1, &2, Seed.rand({:stage, stage})))

  @doc "The players `guids` finished a veteran adventure with `medal` (0 to 3): its gear drops as a stage's does (`stage_won/3`)."
  @spec adventure_medal(map(), [non_neg_integer()], 0..3) :: map()
  def adventure_medal(state, guids, medal) do
    rand = Seed.rand({:adventure_medal, state.zone_id})
    adventure_gear(state, guids, "Medal #{medal}", fn looters, _config -> Roller.adventure_medal(state.zone_id, medal, looters, rand) end)
  end

  # `roll` gives the drops for the looters, with the config.
  defp adventure_gear(state, guids, name, roll) do
    config = Config.get()

    with [_ | _] = present <- standing(state, guids),
         source = beside(present, config),
         [_ | _] = parties <- parties(state, %{hard_tag: false}, nil, Enum.map(present, & &1.guid), source.position, config) do
      party = Enum.max_by(parties, &length(&1.members))
      drops = roll.(for(guid <- party.members, do: looter(state, guid)), config)
      profile = %{tier: :adventure, creature_id: 0, name: name, level: 50}
      place_drops(state, party, drops, source, config, profile)
    else
      _ -> state
    end
  rescue
    error ->
      Logger.warning("[Loot] The loot of #{name} failed: #{Exception.format(:error, error, __STACKTRACE__)}")
      state
  end

  # Those of the players who are here, the living ones when there are any.
  defp standing(state, guids) do
    here = for guid <- Enum.sort(guids), is_map_key(state.player_info, guid), %Entity{} = e <- [state.entities[guid]], do: e

    case Enum.filter(here, &((&1.health || 0) > 0)) do
      [] -> here
      living -> living
    end
  end

  # Where the gear lies, and the unit it comes from: a player, since the client is told a unit it has.
  defp beside(present, config) do
    near = fn a -> Enum.count(present, &(distance(&1.position, a.position) <= config.group_range)) end
    player = Enum.max_by(present, near)
    %{guid: player.guid, creature_id: 0, position: player.position}
  end

  @doc """
  A harvest node was gathered (`BezgelorWorld.Zone.Harvest`): its `drops`
  (`%{kind: :item, item_id, count, quality, source: :harvest}`) appear as
  pinatas around the node. Who may take them follows the harvester's group
  **harvest rule** (GroupLib.HarvestLootRule, set in the group window):

    * **FirstTagger** (1, the default, shown as "Free for All"), or no group:
      the harvester alone;
    * **RoundRobin** (0): the group members near the node take the drops in
      turn, one drop each (a drop belongs to its turn's member for
      `round_robin_ffa_after_ms`, then anyone in the party).

  Picking one up puts a supply satchel material in the satchel when it has room.
  """
  @spec harvested(map(), non_neg_integer(), Entity.t(), [map()]) :: map()
  def harvested(state, _guid, _node, []), do: state

  def harvested(state, guid, %Entity{} = node, drops) do
    config = Config.get()
    {party, rule} = harvest_party(state, guid, node.position, config)

    # The node is destroyed before this function runs. Attach the loot
    # notification to the living harvester, not the destroyed node.
    loot_owner = %{node | guid: guid}

    place_drops(
      state,
      party,
      drops,
      loot_owner,
      config,
      %{tier: :harvest, creature_id: node.creature_id, name: node.name, level: node.level},
      rule
    )
  end

  @doc """
  The party that shares a harvest at `position` and the rule it uses (nil: by
  the item's quality, for a solo harvester). Pure given the zone state.
  """
  def harvest_party(state, guid, position, config) do
    solo = %{key: {:solo, guid}, group_id: nil, members: [guid], settings: nil}
    group_id = current_group(state, guid)

    with true <- group_id not in [0, nil],
         %{settings: %{harvest_rule: 0}} = party <- party_of(state, guid, group_id, position, config) do
      {party, :round_robin}
    else
      _ -> {solo, nil}
    end
  end

  @doc """
  A quest unit used by player `guid` drops these virtual items for the player alone
  (`PlayerQuests.virtual_drops/2`: the Pantaloons from the Clothesline of "So, Ye Wanna Be a Pirate"):
  one pinata each (LootItemType VirtualItem), at the unit, looted like an item. The pick-up
  is the quest progress (VirtualCollect with that item as `data`); nothing goes in the bags. An item
  the player already has a pinata of waiting is not dropped again.
  """
  @spec virtual_dropped(map(), non_neg_integer(), Entity.t(), [non_neg_integer()]) :: map()
  def virtual_dropped(state, guid, %Entity{} = unit, virtual_ids) do
    virtual_dropped(state, guid, unit, virtual_ids, :quest)
  end

  @doc """
  As `virtual_dropped/4`, with the drop's `source`: `:quest` for a quest unit's
  (`PlayerQuests.virtual_drops/2`) and `:event` for a public event objective's
  (`Zone.PublicEvents.virtual_yields/3`). `deliver/4` counts a pickup for the event either way.
  Only a quest unit's item waits for the one before it: an event's unit leaves its own each time, so
  ten units broken before a pick-up leave ten.
  """
  @spec virtual_dropped(map(), non_neg_integer(), Entity.t(), [non_neg_integer()], atom()) ::
          map()
  def virtual_dropped(state, guid, %Entity{} = unit, virtual_ids, source) do
    waiting =
      for {_id, %{drop: %{kind: :virtual, item_id: id}, members: [^guid]}} <- loot(state).drops,
          source == :quest,
          do: id

    case Enum.uniq(virtual_ids) -- waiting do
      [] ->
        state

      ids ->
        place_virtual(state, guid, unit, Enum.map(ids, &{&1, 1}), source)
    end
  end

  @doc """
  The kill of `unit` leaves these bags of virtual items, `{item, pieces}`, for player `guid` alone
  (`PlayerQuests.kill_drops/3`: the legs of a Sandwisp spider in "Deep-Fry Everything"), as does the use of an object
  that holds them (`PlayerQuests.use_drops/3`: the crates of "Frozen Dinners"); picking one up is the quest
  progress. Each kill leaves its own, whatever still lies there. A player who has the kill's credit but could not take
  them where they would lie, gets them at once: dead, beyond the group's loot range (an instance credits its whole
  party) or on another level (`can_fetch?/5`). A bag nobody takes goes as any other loot does.
  """
  @spec virtual_killed(map(), non_neg_integer(), Entity.t(), [{non_neg_integer(), pos_integer()}]) :: map()
  def virtual_killed(state, _guid, _unit, []), do: state

  def virtual_killed(state, guid, %Entity{} = unit, bags) do
    config = Config.get()

    if can_fetch?(state, guid, unit, resting_place(unit, state, [guid], config), config) do
      place_virtual(state, guid, unit, bags, :kill)
    else
      Enum.reduce(bags, state, fn {id, pieces}, state ->
        BezgelorWorld.Zone.Instance.virtual_looted(state, guid, id, pieces, :kill)
      end)
    end
  end

  @doc """
  `pieces` fragments of virtual item `virtual_id` fall off `unit` for player `guid` alone, one pinata each
  (`BezgelorWorld.Zone.QuestCrystals`). Picking one up is no quest progress.
  """
  @spec virtual_mined(map(), non_neg_integer(), Entity.t(), non_neg_integer(), non_neg_integer()) :: map()
  def virtual_mined(state, _guid, _unit, _virtual_id, 0), do: state

  def virtual_mined(state, guid, %Entity{} = unit, virtual_id, pieces),
    do: place_virtual(state, guid, unit, List.duplicate({virtual_id, 1}, pieces), :mined)

  # A little under a second in a recording (`BezgelorWorld.Zone.QuestCrystals`); `tick/2` looks once a second.
  @mined_gone_ms 500

  @doc "The fragments that fell off `unit` (`virtual_mined/5`) go about a second from now, picked up or not: it is broken."
  @spec mined_gone(map(), non_neg_integer()) :: map()
  def mined_gone(state, unit_guid) do
    at = now() + @mined_gone_ms

    drops =
      Map.new(loot(state).drops, fn
        {id, %{owner: ^unit_guid, drop: %{source: :mined}} = entry} -> {id, %{entry | expires_at: at}}
        drop -> drop
      end)

    put_loot(state, %{loot(state) | drops: drops})
  end

  @doc """
  A script has `unit` leave `drops` for player `guid` alone, a pinata each (`{:leave_loot, ...}`,
  `BezgelorWorld.Script.Actions`): items, `{:item, Item2 id, count}`, and copper, `{:credits, amount}`.
  """
  @spec left(map(), non_neg_integer(), Entity.t(), [{:item, pos_integer(), pos_integer()} | {:credits, pos_integer()}]) :: map()
  def left(state, guid, %Entity{} = unit, drops) do
    drops =
      for drop <- drops do
        case drop do
          {:item, id, count} -> %{kind: :item, item_id: id, count: count, quality: item_quality(id), source: :script}
          {:credits, amount} -> %{kind: :cash, item_id: @currency_credits, count: amount, quality: 0, source: :script}
        end
      end

    party = %{key: {:solo, guid}, group_id: nil, members: [guid], settings: nil}
    profile = %{tier: :script, creature_id: unit.creature_id, name: unit.name, level: unit.level}
    place_drops(state, party, drops, unit, Config.get(), profile)
  end

  defp item_quality(item_id) do
    case BezgelorData.get_item(item_id) do
      {:ok, item} -> Map.get(item, :quality_id) || 0
      _ -> 0
    end
  end

  # Can the player get to a bag that lies at `place`? At the corpse: from the group's loot range, on about its level.
  # At the player's own height above or below the corpse (`resting_place/4`): only from where they stand, since the way
  # to it may lead to another height.
  defp can_fetch?(state, guid, %{position: position}, position, config) do
    eligible?(state, guid, position, config.group_range) and
      abs(height_from(state, guid, position)) <= config.loot_range
  end

  defp can_fetch?(state, guid, _unit, place, config), do: eligible?(state, guid, place, config.loot_range)

  defp place_virtual(state, guid, unit, bags, source) do
    party = %{key: {:solo, guid}, group_id: nil, members: [guid], settings: nil}
    drops = for {id, n} <- bags, do: %{kind: :virtual, item_id: id, count: n, quality: 0, source: source}
    profile = %{tier: :quest, creature_id: unit.creature_id, name: unit.name, level: unit.level}
    place_drops(state, party, drops, unit, Config.get(), profile)
  end

  defp looter(state, guid), do: Roller.looter(%{class: char_field(state, guid, :class), faction_id: char_field(state, guid, :faction_id)})

  defp drop_for_party(state, party, profile, creature, config, fighters) do
    classes = for g <- party.members, c = looter(state, g), do: c
    # (the process's own generator, unless a test build has fixed the loot seed: BezgelorWorld.Loot.Seed)
    drops = Roller.roll(profile, config: config, classes: classes, rand: Seed.rand({:kill, creature.creature_id}))
    state = place_drops(state, party, drops, creature, config, profile)

    case {Roller.personal(profile, config), fighters} do
      {[], []} -> state
      {listed, _} -> drop_personal(state, personal_party(state, party), listed, profile, creature, config, fighters)
    end
  end

  # Each member's own drops, on the ground for the whole party. A member who cannot get to them where they lie
  # (`can_fetch?/5`, as for a quest's items) has them at once, and so has everyone in a room the group is moved from too
  # soon. `listed` is the same for all; a dungeon boss's item, for the `fighters` among them, is each one's own draw.
  defp drop_personal(state, party, listed, profile, creature, config, fighters) do
    place = resting_place(creature, state, party.members, config)
    moved_on? = fighters != [] and DungeonLoot.at_once?(profile.dungeon, profile.creature_id)

    party.members
    |> Enum.with_index()
    |> Enum.reduce(state, fn {guid, i}, state ->
      rand = Seed.rand({:own, profile.creature_id, i})
      drops = if guid in fighters, do: listed ++ Roller.own(profile, looter(state, guid), rand), else: listed

      config =
        if not moved_on? and can_fetch?(state, guid, creature, place, config),
          do: config,
          else: Map.put(config, :pinatas, false)

      place_drops(state, party, drops, creature, config, profile, {:personal, guid})
    end)
  end

  # Who gets personal loot: the party, and in an instance every member of its group who is in it, dead or alive, near or
  # far, as for a kill's quest credit (`BezgelorWorld.Group.ZoneHooks.quest_credited/3`). It has no group id: the group's
  # turns and its trade window are for what it shares.
  defp personal_party(state, party) do
    group =
      if party.group_id && get_in(state, [:zone_data, :instance]) != nil do
        for guid <- party.members,
            cid <- Groups.members(character_id(guid)),
            member = EntityId.player(cid),
            Map.has_key?(state.player_info, member),
            do: member
      else
        []
      end

    %{party | group_id: nil, members: Enum.sort(Enum.uniq(party.members ++ group))}
  end

  defp place_drops(state, party, drops, creature, config, profile, rule_override \\ nil) do
    now = now()
    drops = Enum.map(drops, &with_number(&1, creature.creature_id))

    {entries, rr} =
      Enum.map_reduce(drops, Map.get(loot(state).round_robin, party.group_id, []), fn drop, rr ->
        rule = rule_override || drop_rule(drop, party.settings)
        master = leader_guid(party)

        {rule_state, rr} =
          Rules.open(rule, party.members, %{
            now: now,
            round_robin: rr,
            rand: Seed.rand({:turn, creature.creature_id}),
            round_robin_ffa_after_ms: config.round_robin_ffa_after_ms,
            roll_time_ms: config.roll_time_ms,
            master_ffa_after_ms: config.master_ffa_after_ms,
            master: master
          })

        guid = BezgelorWorld.WorldManager.generate_guid(:object)

        entry =
          Map.merge(rule_state, %{
            id: guid,
            owner: creature.guid,
            creature_id: creature.creature_id,
            position: creature |> resting_place(state, party.members, config) |> scatter(config.pinata_scatter),
            drop: drop,
            members: party.members,
            group_id: party.group_id,
            pinata_creature: pinata_creature(drop),
            # The client throws a pinata the way its unit faces: each its own way, or all land in one heap.
            pinata_yaw: (:rand.uniform() - 0.5) * 2 * :math.pi(),
            pinata_faction: Map.get(config, :gm_faction, 0),
            # Every unit the client is sent carries its model; a pinata sent with
            # DisplayInfo 0 is the leading suspect for the 2026-10-12 crash.
            pinata_display: if(Map.get(config, :gm_no_display, false), do: 0, else: pinata_display(pinata_creature(drop))),
            created_at: now,
            expires_at: now + config.pinata_lifetime_ms,
            # The members whose client has the pinata unit now (see sync_views/1).
            shown_to: MapSet.new(),
            # GM `:notify` test aid: the drop is never sent as a unit.
            pinata_units: Map.get(config, :gm_show, :full) != :notify
          })

        {entry, rr}
      end)

    l = loot(state)
    l = %{l | round_robin: if(party.group_id, do: Map.put(l.round_robin, party.group_id, rr), else: l.round_robin)}

    state =
      if Map.get(config, :pinatas, true) do
        entries = show(state, entries, party.members, Map.get(config, :gm_show, :full))
        put_loot(state, %{l | drops: Enum.reduce(entries, l.drops, &Map.put(&2, &1.id, &1))})
      else
        hand_over(put_loot(state, l), entries)
      end

    for e <- entries do
      :telemetry.execute([:bezgelor, :loot, :drop], %{count: e.drop.count}, %{
        tier: profile.tier,
        source: e.drop.source,
        quality: e.drop.quality,
        creature_id: profile.creature_id,
        zone_id: state.zone_id
      })
    end

    if entries != [] do
      Logger.info(
        "[Loot] #{profile.name || profile.creature_id} (#{profile.tier}, level #{profile.level}) dropped " <>
          Enum.map_join(entries, ", ", &describe(&1.drop)) <> " for #{inspect(party.members)}",
        zone_id: state.zone_id
      )
    end

    state
  end

  # An item with random stats gets its number when it drops: the loot window and the Need or Greed window show the stats
  # it has in the bags, or in the mail when those are full.
  defp with_number(%{kind: :item, item_id: item_id} = drop, creature_id) do
    if Seed.seed() != nil and RandomStats.random?(item_id) do
      # (a test build with a fixed loot seed)
      draw = Seed.rand({:stats, creature_id, item_id})
      Map.put(drop, :random_seed, trunc(draw.() * ItemNumber.seeds()))
    else
      RandomStats.new_item(item_id, drop)
    end
  end

  defp with_number(drop, _creature_id), do: drop

  # What a dropped item has beside its id and count, as its row in the bags will have it (`attrs`: the level of a copy
  # that has its own).
  defp drop_state(drop), do: drop |> Map.get(:attrs, %{}) |> Map.merge(Map.take(drop, [:random_seed]))

  # The bytes of a drop's stats in the loot messages, as in its item message.
  defp circuit_data(%{kind: :item, item_id: item_id} = drop) do
    %{item_id: item_id, circuit: nil, runes: nil}
    |> Map.merge(drop_state(drop))
    |> NetworkItem.state_fields()
    |> Map.get(:random_circuit_data, 0)
  end

  defp circuit_data(_drop), do: 0

  # Pinatas off (`BezgelorWorld.Loot.Settings.pinatas?/0`): no pinata unit and
  # no loot notify; each drop goes straight to a party member, the one whose
  # turn it is (round robin) or in turn by drop (credits are still split
  # between the members near the corpse), a personal one to its owner.
  defp hand_over(state, entries) do
    entries
    |> Enum.with_index()
    |> Enum.reduce(state, fn {entry, i}, state ->
      recipient =
        cond do
          entry.owned_by -> entry.owned_by
          entry.rule == :round_robin -> entry.can_loot |> MapSet.to_list() |> hd()
          true -> Enum.at(entry.members, rem(i, length(entry.members)))
        end

      # (Theirs alone when it has to lie on the ground after all.)
      entry = %{entry | state: :open, can_loot: MapSet.new([recipient])}

      hand_over(state, entry, recipient)
    end)
  end

  defp hand_over(state, entry, recipient) do
    if PendingSaves.saving?(state, recipient) do
      PendingSaves.hold(state, recipient, &hand_over(&1, entry, recipient))
    else
      case deliver(state, entry, recipient, :direct) do
        {:ok, state} ->
          :telemetry.execute([:bezgelor, :loot, :pickup], %{count: entry.drop.count}, %{
            how: :direct,
            quality: entry.drop.quality,
            kind: entry.drop.kind,
            zone_id: state.zone_id
          })

          state

        # The bags or the mail are out of reach (`Zone.Stored`): it lies on the ground after all, theirs alone.
        {:error, :unavailable, left} ->
          state |> put_drop(put_in(entry.drop.count, left)) |> refuse(recipient, :direct, :unavailable)

        {:error, reason, _left} ->
          refuse(state, recipient, :direct, reason)

        {:error, reason} ->
          refuse(state, recipient, :direct, reason)
      end
    end
  end

  @doc """
  GM test aid (`/c loot pinata`): a cash pinata of `amount` copper at the
  player's feet, for the player alone, shown exactly as a kill's drop (the
  same ServerEntityCreate and ServerLootNotify) with the player as the
  notify's owner unit. `mode` narrows it down for a crash hunt: `:full` (as
  a kill drops it: the unit carries its creature's Creature2DisplayInfo),
  `:nodisplay` (the unit with DisplayInfo 0, as pinatas were sent until
  2026-10-13), `:unit` (only the PinataLoot unit), `:notify` (only the
  ServerLootNotify) or `:faction` (the unit carrying the player's faction
  instead of 0). `{reply, state}`.
  """
  @spec gm_pinata(map(), non_neg_integer(), pos_integer(), :full | :nodisplay | :unit | :notify | :faction) ::
          {String.t(), map()}
  def gm_pinata(state, guid, amount, mode \\ :full) do
    case state.entities[guid] do
      %Entity{position: position} = player ->
        config =
          Config.get()
          |> Map.put(:pinatas, true)
          |> Map.put(:gm_show, if(mode in [:faction, :nodisplay], do: :full, else: mode))
          |> Map.put(:gm_no_display, mode == :nodisplay)
          |> Map.put(:gm_faction, if(mode == :faction, do: player_faction(state, player), else: 0))

        party = %{key: {:solo, guid}, group_id: nil, members: [guid], settings: nil}
        source = %{guid: guid, creature_id: 0, position: position}
        profile = %{tier: :gm, creature_id: 0, name: "GM pinata", level: 1}
        drop = %{kind: :cash, item_id: @currency_credits, count: amount, quality: 0, source: :gm}
        {"Dropped a #{amount} copper pinata at your feet (#{mode}).", place_drops(state, party, [drop], source, config, profile)}

      _ ->
        {"You are not in this zone.", state}
    end
  end

  # The Creature2DisplayInfo of a pinata creature (its display group's entry).
  defp pinata_display(creature_id) do
    case BezgelorData.get_creature(creature_id) do
      {:ok, c} -> BezgelorData.Store.display_info_for_group(Map.get(c, :display_group_id, 0))
      _ -> 0
    end
  end

  defp player_faction(state, %Entity{guid: guid} = player) do
    case player.faction do
      f when is_integer(f) and f > 0 -> f
      _ -> char_field(state, guid, :faction_id) || 0
    end
  end

  defp leader_guid(%{settings: %{leader: leader}}) when is_integer(leader), do: EntityId.player(leader)
  defp leader_guid(_party), do: nil

  # The rule a drop is given by. A Settler's hub resource waits for no turn: only a Settler has a use for it.
  defp drop_rule(%{kind: :cash}, settings), do: Rules.rule_for(:cash, settings)

  defp drop_rule(%{quality: quality} = drop, settings) do
    rule = Rules.rule_for(quality, settings)
    if rule == :round_robin and Map.get(drop, :source) == :path_resource, do: :ffa, else: rule
  end

  # The pinatas appear for the `viewers` within view range of them, as any
  # unit does (BezgelorProtocol.CreatureView): one EntityCreate per drop (the
  # same for everyone, encoded once) and one ServerLootNotify per viewer (who
  # may loot what differs). A member further off is sent them when it comes
  # into view (sync_views/1). Returns the entries with `shown_to` filled in.
  # `mode` (GM test aids only): :full, :unit (the units without the notify) or
  # :notify (the notify without the units, to everyone in the party).
  defp show(_state, [], _viewers, _mode), do: []

  defp show(state, entries, viewers, mode) do
    creates = if mode == :notify, do: %{}, else: Map.new(entries, &{&1.id, encode(pinata_create(&1))})
    range = CreatureView.view_range()

    Enum.reduce(viewers, entries, fn guid, entries ->
      case state.player_info[guid] do
        %{connection: c} ->
          seen = if mode == :notify, do: entries, else: Enum.filter(entries, &in_view?(state, guid, &1, range))

          for e <- seen, data = creates[e.id], do: Connection.send_packet(c, :server_entity_create, data)
          if mode != :unit, do: notify(c, seen, guid)

          ids = if mode == :notify, do: MapSet.new(), else: MapSet.new(seen, & &1.id)

          Enum.map(entries, fn e ->
            if MapSet.member?(ids, e.id), do: %{e | shown_to: MapSet.put(e.shown_to, guid)}, else: e
          end)

        _ ->
          entries
      end
    end)
  end

  # One ServerLootNotify per corpse for the `entries` `viewer` is told about.
  defp notify(connection, entries, viewer) do
    entries
    |> Enum.group_by(& &1.owner)
    |> Enum.each(fn {owner, es} ->
      send_packet(connection, %ServerLootNotify{
        owner_unit_id: owner,
        parent_unit_id: 0,
        explosion: false,
        items: Enum.map(es, &loot_item(&1, viewer))
      })
    end)
  end

  defp in_view?(state, guid, entry, range) do
    case state.entities[guid] do
      %Entity{position: p} -> distance(p, entry.position) <= range
      _ -> false
    end
  end

  @doc "The unit a drop is shown as (`ServerEntityCreate`)."
  @spec pinata_create(map()) :: ServerEntityCreate.t()
  def pinata_create(entry) do
    {item_id, count, type} =
      case entry.drop do
        %{kind: :cash, count: amount} -> {@currency_credits, amount, LootItem.type_id(:cash)}
        %{item_id: id, count: n} = drop -> {id, n, wire_type(drop)}
      end

    ServerEntityCreate.pinata_loot(entry.id, %{
      creature_id: entry.pinata_creature,
      faction: Map.get(entry, :pinata_faction, 0),
      display_info: Map.get(entry, :pinata_display, 0),
      item_id: item_id,
      item_count: count,
      loot_type: type,
      position: entry.position,
      rotation: {Map.get(entry, :pinata_yaw, 0.0), 0.0, 0.0}
    })
  end

  # The level of a copy that has its own, as the item message carries it, in the loot messages' ItemQuality2 field: the
  # client's loot window shows it (tried in game, 2026-12-29).
  defp packed_level(%{attrs: attrs}), do: ScaledItems.pack(attrs)
  defp packed_level(_drop), do: 0

  # The LootItem `viewer` is told about. While a drop is another member's in turn, `viewer` is told
  # the amount 0: the client offers its "Loot" prompt, cursor and click by the amount and not by
  # CanLoot, and the click would be refused (docs/research/2026-10-11-loot.md, "Group rules").
  # to_ffa/2 tells the amount when the time is up.
  defp loot_item(entry, viewer) do
    {type, item_id} = {wire_type(entry.drop), wire_item_id(entry.drop)}

    rolling? = entry.state == :rolling

    %LootItem{
      loot_unit_id: entry.id,
      type: type,
      item_id: item_id,
      amount: if(waits_for_turn?(entry, viewer), do: 0, else: entry.drop.count),
      can_loot: entry.state == :open and MapSet.member?(entry.can_loot, viewer),
      item_quality2_id: packed_level(entry.drop),
      # (Not again for a member who has rolled: a fresh notify would reopen its popup.)
      requires_roll:
        rolling? and MapSet.member?(Map.get(entry, :rollers, MapSet.new()), viewer) and
          not Map.has_key?(Map.get(entry, :rolls, %{}), viewer),
      only_master_lootable: entry.state == :master,
      explosion: false,
      roll_time: if(rolling?, do: max(entry.roll_deadline - now(), 0), else: 0),
      random_circuit_data: circuit_data(entry.drop),
      master_list: if(entry.state == :master, do: Enum.map(entry.members, &identity/1), else: [])
    }
  end

  # Whether a drop is another member's in turn (round robin) and not yet `guid`'s to take.
  defp waits_for_turn?(entry, guid),
    do:
      entry.rule == :round_robin and entry.state == :open and
        not MapSet.member?(entry.can_loot, guid)

  defp identity(guid), do: {BezgelorCore.Realm.id(), character_id(guid)}

  defp character_id(guid), do: EntityId.character_id(guid) || 0

  # ---------------------------------------------------------------------------
  # Requests
  # ---------------------------------------------------------------------------

  @doc """
  A loot message from `guid`'s client: `{:loot_item, loot_unit_id}`,
  `:vacuum`, `{:roll, loot_unit_id, :need | :greed | :pass}` or
  `{:assign, loot_unit_id, character_id}`.
  """
  @spec request(map(), non_neg_integer(), term()) :: map()
  def request(state, guid, {:loot_item, loot_id}) do
    config = Config.get()

    case check_take(state, guid, loot_id, config) do
      {:ok, entry} -> state |> grant(entry, guid, :pickup) |> tap(&tell_left(&1, guid, [entry]))
      {:error, reason} -> refuse(state, guid, :loot_item, reason)
    end
  end

  def request(state, guid, :vacuum) do
    config = Config.get()

    loot(state).drops
    |> Map.values()
    |> Enum.filter(&(guid in &1.members))
    |> Enum.sort_by(& &1.id)
    |> Enum.reduce({state, []}, fn entry, {state, taken} ->
      case check_take(state, guid, entry.id, config, :vacuum) do
        {:ok, entry} ->
          {grant(state, entry, guid, :vacuum), [entry | taken]}

        {:error, reason} ->
          Logger.debug("[Loot] vacuum by #{guid} skipped #{entry.id} (#{describe(entry.drop)}): #{inspect(reason)}")
          {state, taken}
      end
    end)
    |> tap(fn {state, taken} -> tell_left(state, guid, taken) end)
    |> vacuumed_progress(guid)
  end

  def request(state, guid, {:roll, loot_id, action}) do
    with {:ok, entry} <- fetch(state, loot_id),
         true <- guid in entry.members || {:error, :not_in_party},
         need_ok = need_allowed?(state, guid, entry),
         rand = Seed.rand({:roll, entry.creature_id, entry.drop.item_id, Enum.find_index(entry.members, &(&1 == guid))}),
         {:ok, entry, taken} <- Rules.choose(entry, guid, action, need_ok, rand) do
      state = put_drop(state, entry)
      broadcast(state, entry.members, %ServerLootRoll{
        loot_unit_id: entry.id,
        realm_id: BezgelorCore.Realm.id(),
        character_id: character_id(guid),
        item_id: entry.drop.item_id,
        action: taken
      })

      :telemetry.execute([:bezgelor, :loot, :roll], %{count: 1}, %{action: taken, zone_id: state.zone_id})
      Logger.debug("[Loot] #{guid} rolled #{taken} on #{entry.id}")
      if Rules.rolls_complete?(entry), do: resolve_roll(state, entry), else: state
    else
      {:error, reason} -> refuse(state, guid, :roll, reason)
      _ -> refuse(state, guid, :roll, :unknown)
    end
  end

  def request(state, guid, {:assign, loot_id, target_character_id}) do
    config = Config.get()
    target = if is_integer(target_character_id) and target_character_id > 0, do: EntityId.player(target_character_id)

    with {:ok, entry} <- fetch(state, loot_id),
         true <- (entry.state == :master and entry.master == guid) || {:error, :not_master},
         true <- target in entry.members || {:error, :not_in_party},
         true <- eligible?(state, target, entry.position, config.group_range) || {:error, :out_of_range} do
      state = grant(state, entry, target, :master)

      broadcast(state, entry.members, %ServerLootWinner{
        loot_unit_id: entry.id,
        winner: {BezgelorCore.Realm.id(), target_character_id, ServerLootWinner.no_roll()},
        item_id: entry.drop.item_id,
        other_rolls: []
      })

      state
    else
      {:error, reason} -> refuse(state, guid, :assign, reason)
      _ -> refuse(state, guid, :assign, :unknown)
    end
  end

  def request(state, _guid, _other), do: state

  # The quest progress of the virtual items one vacuum took, all pieces of an item at once: the client shows a line for
  # each update it gets, three seconds each, and a recording of "Xenophobia" (8040) shows one, "(30%)", for the samples
  # of three kills taken together (https://www.youtube.com/watch?v=1GdPqRszfOE&t=932).
  defp vacuumed_progress({state, taken}, guid) do
    taken = for %{drop: %{kind: :virtual} = drop} <- Enum.reverse(taken), do: {{drop.item_id, drop.source}, drop.count || 1}
    pieces = Enum.group_by(taken, &elem(&1, 0), &elem(&1, 1))

    for {{virtual_id, source} = item, _} <- Enum.uniq_by(taken, &elem(&1, 0)), reduce: state do
      state -> BezgelorWorld.Zone.Instance.virtual_looted(state, guid, virtual_id, Enum.sum(pieces[item]), source)
    end
  end

  # What `guid` could take and is still there could not be given (`Zone.Stored`): said once, however many it is.
  defp tell_left(state, guid, entries) do
    with true <- Enum.any?(entries, &drop?(state, &1.id)),
         %{connection: conn} <- state.player_info[guid],
         do: send_packet(conn, ServerChat.system("You cannot loot this right now. Try again in a moment."))
  end

  defp check_take(state, guid, loot_id, config, how \\ :pickup) do
    with {:ok, entry} <- fetch(state, loot_id),
         true <- guid in entry.members || {:error, :not_in_party},
         %{ghost: nil} <- state.player_info[guid] || {:error, :not_here},
         %Entity{position: p, health: h} when is_integer(h) and h > 0 <- state.entities[guid] || {:error, :dead},
         true <- in_reach?(entry, p, config, how) || {:error, :out_of_range},
         true <- entry.state == :open || {:error, entry.state},
         true <- MapSet.member?(entry.can_loot, guid) || {:error, :not_yours} do
      {:ok, entry}
    else
      {:error, _} = error -> error
      %{} -> {:error, :dead}
      _ -> {:error, :dead}
    end
  end

  # Within the client's vacuum radius (GameFormula 326, 30 m) of the pinata. A cash pinata
  # is in reach of the Vacuum key anywhere: the client offers the key (CanVacuum) for a
  # lootable cash pinata with no range check, an item only within 30 m (0x1403a64f0:
  # LootItemType 2 skips the GameFormula 326 test 0x14039d230). Refusing cash further off
  # left "V - loot" on screen with nothing the key would take (report 34) until it expired.
  defp in_reach?(%{drop: %{kind: :cash}}, _position, _config, :vacuum), do: true
  defp in_reach?(entry, position, config, _how), do: distance(position, entry.position) <= config.loot_range

  @doc "Whether `loot_id` names a drop of this instance."
  def drop?(state, loot_id), do: Map.has_key?(loot(state).drops, loot_id)

  defp fetch(state, loot_id) do
    case Map.fetch(loot(state).drops, loot_id) do
      {:ok, entry} -> {:ok, entry}
      :error -> {:error, :no_such_loot}
    end
  end

  defp need_allowed?(state, guid, %{drop: %{kind: :item, item_id: item_id}}) do
    case BezgelorData.Loot.gear_item(item_id) do
      nil -> true
      item -> BezgelorData.Loot.usable_by?(item, looter(state, guid))
    end
  end

  defp need_allowed?(_state, _guid, _entry), do: true

  # A refused pickup is ordinary: the requests already on their way when the first one took the
  # loot find it gone. It is counted (telemetry) and logged at debug; rolls and assigns warn.
  defp refuse(state, guid, what, reason) do
    cid = char_field(state, guid, :id)
    level = if what == :loot_item, do: :debug, else: :warning
    Logger.log(level, "[Loot] #{what} by #{guid} refused: #{inspect(reason)}", character_id: cid, zone_id: state.zone_id)
    :telemetry.execute([:bezgelor, :loot, :refused], %{count: 1}, %{what: what, reason: reason})
    state
  end

  # ---------------------------------------------------------------------------
  # Granting
  # ---------------------------------------------------------------------------

  # Give a drop to `recipient` and remove its pinata. One that could not be given stays (`Zone.Stored`: the database did
  # not answer).
  # (A recipient with a save under way gets it right after: `Zone.PendingSaves`. The drop stays until then, `tick_drop/3`.)
  defp grant(state, entry, recipient, how) do
    if PendingSaves.saving?(state, recipient) do
      PendingSaves.hold(state, recipient, fn state ->
        case fetch(state, entry.id) do
          {:ok, entry} -> grant(state, entry, recipient, how)
          {:error, reason} -> refuse(state, recipient, how, reason)
        end
      end)
    else
      give(state, entry, recipient, how)
    end
  end

  defp give(state, entry, recipient, how) do
    case deliver(state, entry, recipient, how) do
      {:ok, state} ->
        state = remove_drop(state, entry.id)

        # "X looted Y" for the others first: the client builds it from its loot
        # entry (FUN_1403db1f0), which the grant then removes.
        notification = %ServerLootNotification{
          loot_unit_id: entry.id,
          item_id: wire_item_id(entry.drop),
          amount: entry.drop.count,
          looter_unit_id: recipient,
          type: wire_type(entry.drop),
          random_circuit_data: circuit_data(entry.drop),
          item_quality2_id: packed_level(entry.drop)
        }

        broadcast(state, entry.members -- [recipient], notification)

        broadcast(state, entry.members, %ServerLootGrant{
          owner_unit_id: entry.owner,
          looter_unit_id: recipient,
          item: %{loot_item(entry, recipient) | can_loot: true}
        })

        clear_owner(state, entry)
        state

      # The satchel may have taken a part of it: the rest is what lies there now.
      {:error, reason, left} ->
        state |> put_drop(put_in(entry.drop.count, left)) |> refuse(recipient, how, reason)

      {:error, reason} ->
        refuse(state, recipient, how, reason)
    end
  end

  # Credits: split between the party members near the pinata.
  defp deliver(state, %{drop: %{kind: :cash, count: amount}} = entry, recipient, how) do
    config = Config.get()
    sharers = Enum.filter(entry.members, &(&1 == recipient or eligible?(state, &1, entry.position, config.group_range)))
    sharers = if recipient in sharers, do: sharers, else: [recipient | sharers]
    share = div(amount, length(sharers))
    remainder = amount - share * length(sharers)

    state =
      Enum.reduce(sharers, state, fn guid, state ->
        give_credits(state, guid, if(guid == recipient, do: share + remainder, else: share), entry, how)
      end)

    {:ok, state}
  end

  # A virtual item (`virtual_dropped/5`, `virtual_killed/4`, `virtual_mined/5`): nothing for the bags. The public event
  # objective whose item it is (`Zone.PublicEvents.virtual_picked_up/5`) and the quest step that collects it
  # (`PlayerQuests.virtual_looted/4`) can progress; a crystal's fragment (`:mined`) moves no quest step. A vacuum counts
  # the quest's pieces together (`vacuumed_progress/2`).
  defp deliver(
         state,
         %{drop: %{kind: :virtual, item_id: virtual_id, count: count, source: source}},
         recipient,
         how
       ) do
    case state.player_info[recipient] do
      %{character: character} ->
        Logger.info("[Loot] #{character.name} looted virtual item #{virtual_id} (#{how})",
          character_id: character.id,
          zone_id: state.zone_id
        )

        state =
          if how == :vacuum,
            do: state,
            else: BezgelorWorld.Zone.Instance.virtual_looted(state, recipient, virtual_id, count, source)

        state =
          BezgelorWorld.Zone.PublicEvents.virtual_picked_up(
            state,
            recipient,
            virtual_id,
            count || 1,
            &BezgelorWorld.Zone.Instance.script_effects/2
          )

        {:ok, state}

      _ ->
        {:error, :not_here}
    end
  end

  defp deliver(state, %{drop: %{kind: :item, item_id: item_id, count: count, quality: _q}} = entry, recipient, how) do
    with %{character: %{id: cid} = character, connection: conn} <- state.player_info[recipient] do
      # Crafting materials go to the supply satchel while it has room (retail:
      # gathering and looting fill the satchel); the rest to the bags, and all of it when the satchel cannot be read.
      {left, satchel_packets} =
        case Stored.read("supply satchel", cid, fn -> to_satchel(cid, item_id, count, Map.get(entry.drop, :source)) end) do
          {:ok, {_left, _packets} = taken} -> taken
          {:error, :unavailable} -> {count, []}
        end

      Enum.each(satchel_packets, &send_packet(conn, &1))

      case to_bags(state, entry, recipient, left) do
        :ok ->
          log_item(state, character, entry, how)
          # Inventory.commit emitted item.acquired (source loot): achievements count it.
          GenServer.cast(self(), {:quest_event, recipient, {:items_changed, [item_id]}})
          {:ok, state}

        :mailed ->
          log_item(state, character, entry, {:mail, how})
          {:ok, state}

        {:error, reason} ->
          {:error, reason, left}
      end
    else
      # (who has left since the roll gets what it won by mail)
      _ when how == :roll -> won_by_mail(state, entry, recipient)
      _ -> {:error, :not_here}
    end
  end

  # What the satchel left of a drop goes to the bags, or by mail when they are full.
  defp to_bags(_state, _entry, _recipient, 0), do: :ok

  defp to_bags(state, %{drop: drop} = entry, recipient, left) do
    %{character: %{id: cid} = character, connection: conn} = state.player_info[recipient]
    reason = if Map.get(drop, :source) == :harvest, do: :harvest, else: :loot

    with {:ok, packets} <- bags_or_mail(character, drop, left, reason) do
      Enum.each(packets, &send_packet(conn, &1))
      open_trade_windows(state, entry, {recipient, cid}, packets, conn)
      :ok
    end
  end

  defp bags_or_mail(character, %{item_id: item_id} = drop, count, reason) do
    case add_to_bags(character.id, item_id, count, reason, drop_state(drop)) do
      {:ok, packets} -> {:ok, packets}
      {:error, :item_inventory_full} -> overflow(character, drop, count)
      # The database is away: the drop stays, and so does the zone.
      {:error, :unavailable} -> {:error, :unavailable}
      error -> {:error, {:inventory, error}}
    end
  end

  # A bind-on-pickup item looted in a group stays tradable to the other members
  # who were eligible for it (Trade.GroupWindow); the looter's client is told
  # which characters, and for how long (ServerItemModified).
  # Only unstacked items that no quest wants: the client refuses the rest.
  defp open_trade_windows(state, %{group_id: group_id, drop: %{item_id: item_id}} = entry, {recipient, holder}, packets, conn)
       when group_id not in [nil, 0] do
    others =
      for guid <- entry.members,
          guid != recipient,
          %{character: %{id: cid}} <- [state.player_info[guid]],
          do: cid

    with true <- others != [],
         {:ok, item} <- BezgelorData.Store.get(:items, item_id),
         true <- BezgelorWorld.Trade.Rules.bind_on_pickup?(item),
         true <- (Map.get(item, :max_stack_count) || 1) <= 1,
         false <- BezgelorWorld.Trade.Rules.quest_item?(item_id) do
      realm = BezgelorWorld.Social.realm_id()

      for %ServerItemAdd{guid: item_guid, item_id: ^item_id} <- packets, is_integer(item_guid) do
        BezgelorWorld.Trade.GroupWindow.open(item_guid, holder, others)

        send_packet(conn, %ServerItemModified{
          item_guid: item_guid,
          characters: Enum.map(others, &{realm, &1}),
          ms: BezgelorWorld.Trade.GroupWindow.window_ms()
        })
      end
    end

    :ok
  end

  defp open_trade_windows(_state, _entry, _recipient, _packets, _conn), do: :ok

  @doc """
  `Inventory.add_loot/6` for a zone (`Zone.Stored`): `{:error, :unavailable}` when the bags, or the ids for new items,
  could not be read. Nothing was given then.
  """
  @spec add_to_bags(integer(), pos_integer(), pos_integer(), atom(), map(), keyword()) ::
          {:ok, [struct()]} | {:error, term()}
  def add_to_bags(cid, item_id, count, reason, state \\ %{}, opts \\ []) do
    add = fn ->
      case BezgelorWorld.Inventory.add_loot(cid, item_id, count, reason, state, opts) do
        # (It answers this one itself.)
        {:error, {:reserve_ids, message}} -> raise DBConnection.ConnectionError, message
        result -> result
      end
    end

    with {:ok, result} <- Stored.read("bags", cid, add), do: result
  end

  # Put what fits of a material in the satchel: `{left_for_bags, packets}`. Under the lock of a vendor's exchange
  # (`Inventory.with_write_lock/2`), which takes from the satchel too: the amount saved here is an absolute one.
  defp to_satchel(cid, item_id, count, source) do
    alias BezgelorWorld.SupplySatchel

    # Not a material: no satchel to read.
    stored =
      if SupplySatchel.material_id(item_id) do
        BezgelorWorld.Inventory.with_write_lock(cid, fn ->
          satchel = SupplySatchel.load(cid)
          {satchel2, added, rest} = SupplySatchel.add(satchel, item_id, count)
          {added, rest, SupplySatchel.save(cid, satchel, satchel2, write_behind: true)}
        end)
      else
        {0, count, []}
      end

    case stored do
      {0, _, _} ->
        {count, []}

      {added, rest, packets} ->
        BezgelorWorld.EconomyEvents.items(cid, [{item_id, added}], if(source == :harvest, do: :harvest, else: :loot))
        {rest, packets}
    end
  end

  # Bags full: the item comes by mail.
  defp overflow(character, %{item_id: item_id} = drop, count) do
    # (It reads the character first, and answers an error of the write itself.)
    send = fn -> BezgelorWorld.Mail.send_loot(character.id, item_id, count, drop_state(drop)) end

    case Stored.read("mail", character.id, send) do
      {:ok, {:ok, _mail}} ->
        Logger.info("[Loot] #{character.name}'s bags are full: item #{item_id} x#{count} sent by mail",
          character_id: character.id
        )

        :telemetry.execute([:bezgelor, :loot, :overflow], %{count: count}, %{item_id: item_id})
        # Counted (item.acquired, source loot) when the mail is taken (Mail.take_attachment).
        :mailed

      {:ok, {:error, reason}} ->
        {:error, {:mail, reason}}

      {:error, :unavailable} ->
        {:error, :unavailable}
    end
  end

  # The winner of a roll is not here any more: the item comes by mail.
  defp won_by_mail(state, %{drop: %{item_id: item_id, count: count} = drop} = entry, recipient) do
    cid = character_id(recipient)

    case BezgelorWorld.Mail.send_won(cid, item_id, count, drop_state(drop)) do
      {:ok, _mail} ->
        log_item(state, %{id: cid, name: nil}, entry, {:mail, :roll})
        {:ok, state}

      {:error, reason} ->
        {:error, {:mail, reason}}
    end
  rescue
    # The database is away: the drop stays, and so does the zone.
    error in [DBConnection.ConnectionError, Postgrex.Error] -> {:error, {:mail, Exception.message(error)}}
  end

  defp give_credits(state, _guid, 0, _entry, _how), do: state

  defp give_credits(state, guid, looted, entry, how) do
    if PendingSaves.saving?(state, guid) do
      PendingSaves.hold(state, guid, &give_credits(&1, guid, looted, entry, how))
    else
      pay_credits(state, guid, looted, entry, how)
      state
    end
  end

  # A guild with taxes on keeps its share back: the player is given, told and logged the rest.
  defp pay_credits(state, guid, looted, entry, how) do
    with %{character: %{id: cid} = character, connection: conn} <- state.player_info[guid] do
      {tax, guild_id} = Guilds.loot_tax(cid, looted)
      amount = looted - tax

      # The new total is told now; the credits are written behind (bez-7pn).
      case BezgelorDb.Inventory.add_currency_behind(cid, :gold, amount) do
        {:ok, gold} ->
          BezgelorWorld.EconomyEvents.currency(cid, @currency_credits, amount, gold, :loot)
          send_packet(conn, %ServerChannelUpdateLoot{currency_id: @currency_credits, amount: amount})
          send_packet(conn, ServerCombatReward.currency(@currency_credits, gold))
          collect_tax(guild_id, tax)
          record_credits(state, character, amount, entry, how)

        # Queued, but the total could not be read: the loot line without a new total.
        {:queued, reason} ->
          Logger.warning("[Loot] Credits +#{amount} queued, no total: #{inspect(reason, limit: 8)}",
            character_id: cid
          )

          BezgelorWorld.EconomyEvents.currency(cid, @currency_credits, amount, nil, :loot)
          send_packet(conn, %ServerChannelUpdateLoot{currency_id: @currency_credits, amount: amount})
          collect_tax(guild_id, tax)
          record_credits(state, character, amount, entry, how)

        error ->
          Logger.warning("[Loot] Credits for #{guid} not added: #{inspect(error)}", character_id: cid)
      end
    end

    :ok
  end

  defp collect_tax(_guild_id, 0), do: :ok
  defp collect_tax(guild_id, tax), do: Guilds.collect_tax(guild_id, tax)

  defp record_credits(state, character, amount, entry, how) do
    DropLog.record(%{
      character_id: character.id,
      character_name: Map.get(character, :name),
      item_id: nil,
      count: 0,
      quality: 0,
      credits: amount,
      creature_id: entry.creature_id,
      zone_id: state.zone_id,
      how: how
    })
  end

  defp log_item(state, character, entry, how) do
    Logger.info(
      "[Loot] #{Map.get(character, :name)} got #{describe(entry.drop)} (#{inspect(how)})",
      character_id: character.id,
      zone_id: state.zone_id
    )

    DropLog.record(%{
      character_id: character.id,
      character_name: Map.get(character, :name),
      item_id: entry.drop.item_id,
      count: entry.drop.count,
      quality: entry.drop.quality,
      credits: 0,
      creature_id: entry.creature_id,
      zone_id: state.zone_id,
      how: how
    })
  end

  # ---------------------------------------------------------------------------
  # Rolls
  # ---------------------------------------------------------------------------

  defp resolve_roll(state, entry) do
    {winner, rolls} = Rules.decide(entry, Seed.rand({:decide, entry.creature_id, entry.drop.item_id}))

    encoded = fn {guid, action, value} ->
      v = if action == :pass, do: 0, else: ServerLootWinner.roll_value(action, value)
      {BezgelorCore.Realm.id(), character_id(guid), v}
    end

    # The roll list: every Need and Greed, the winner's own included. The client prints a roll
    # (LootRoll) only for the entries of this list; the winner field fires LootRollWon, which
    # carries no value (FUN_1403db610), so without its own entry the winner never sees their
    # number. A pass was already announced by ServerLootRoll and is not a roll: listed, it would
    # print as a Greed of 0.
    listed = rolls |> Enum.reject(&(elem(&1, 1) == :pass)) |> Enum.map(encoded)

    case winner do
      nil ->
        # Everyone passed: free for all.
        broadcast(state, entry.members, %ServerLootWinner{
          loot_unit_id: entry.id,
          winner: {0, 0, 0},
          item_id: entry.drop.item_id,
          other_rolls: listed
        })

        :telemetry.execute([:bezgelor, :loot, :winner], %{count: 1}, %{outcome: :all_passed})
        roll_event(state, entry, nil, rolls)
        to_ffa(state, entry)

      guid ->
        won = Enum.find(rolls, &(elem(&1, 0) == guid))

        broadcast(state, entry.members, %ServerLootWinner{
          loot_unit_id: entry.id,
          winner: encoded.(won),
          item_id: entry.drop.item_id,
          other_rolls: listed
        })

        :telemetry.execute([:bezgelor, :loot, :winner], %{count: 1}, %{outcome: :won})
        roll_event(state, entry, guid, rolls)
        Logger.info("[Loot] #{guid} won #{describe(entry.drop)} (#{elem(won, 1)} #{elem(won, 2)})")
        entry = %{entry | state: :open, can_loot: MapSet.new([guid])}
        state = put_drop(state, entry)
        grant(state, entry, guid, :roll)
    end
  end

  # loot.roll on the event stream: the winner is the actor, every roller a participant.
  defp roll_event(state, entry, winner, rolls) do
    Bezgelor.Events.emit(:loot_roll, %{
      character_id: winner && character_id(winner),
      participant_character_ids: rolls |> Enum.map(&character_id(elem(&1, 0))) |> Enum.reject(&(&1 == 0)),
      item_id: entry.drop.item_id,
      quality: entry.drop.quality,
      rolls: Enum.map(rolls, fn {_guid, action, value} -> [action, value] end),
      world_id: state.zone_id,
      instance_id: state.instance_id
    })
  end

  # The drop becomes free for all in its party, and stays long enough for them to take it, however long it was held.
  defp to_ffa(state, entry, now \\ now()) do
    entry = %{
      entry
      | state: :open,
        can_loot: MapSet.new(entry.members),
        ffa_at: nil,
        master: nil,
        expires_at: max(entry.expires_at, now + Config.get().free_for_all_min_ms)
    }

    state = put_drop(state, entry)

    for guid <- entry.members, %{connection: c} <- [state.player_info[guid]] do
      # A fresh notify takes it out of the client's master list and tells the amount to those
      # who waited (loot_item/2); CanLoot lets it be taken.
      send_packet(c, %ServerLootNotify{owner_unit_id: entry.owner, items: [loot_item(entry, guid)]})
      send_packet(c, %ServerLootCanLoot{loot_unit_id: entry.id})
    end

    state
  end

  # ---------------------------------------------------------------------------
  # Lifecycle
  # ---------------------------------------------------------------------------

  @doc """
  Each second: rolls whose time is up, free-for-all timers, expired pinatas,
  the pinatas each member is near enough to see (`sync_views/1`), lapsed tags.
  """
  @spec tick(map(), integer()) :: map()
  def tick(state, now) do
    l = loot(state)

    state =
      if map_size(l.drops) == 0 do
        state
      else
        l.drops
        |> Map.values()
        |> Enum.reduce(state, fn entry, state ->
          case Map.get(loot(state).drops, entry.id) do
            nil -> state
            entry -> tick_drop(state, entry, now)
          end
        end)
        |> sync_views()
      end

    expire_tags(state, now)
  end

  # A pinata is a unit like any other: a member who moves out of view range of
  # it (CreatureView's forget range, 220 units) is sent ServerEntityDestroy, and
  # it is sent again (EntityCreate and its ServerLootNotify) when the member
  # comes back within view range (200 units), as creatures are. The client
  # offers the Vacuum key for a lootable cash pinata it knows at any distance
  # (0x1403a64f0, called for every unit it has from 0x140459330): without this a
  # player who walked off from a drop kept "V - loot" on screen until the
  # pinata expired (bez-6a1). docs/research/2026-10-21-vacuum-prompt.md.
  defp sync_views(state) do
    view = CreatureView.view_range()
    forget = CreatureView.forget_range()

    loot(state).drops
    |> Map.values()
    |> Enum.filter(&Map.get(&1, :pinata_units, true))
    |> Enum.reduce(state, fn entry, state ->
      shown = Map.get(entry, :shown_to, MapSet.new())
      now_shown = Enum.reduce(entry.members, shown, &sync_view(state, entry, &1, &2, view, forget))
      if now_shown == shown, do: state, else: put_drop(state, Map.put(entry, :shown_to, now_shown))
    end)
  end

  defp sync_view(state, entry, guid, shown, view, forget) do
    seen? = MapSet.member?(shown, guid)

    case {state.player_info[guid], state.entities[guid]} do
      {%{connection: c}, %Entity{position: p}} ->
        d = distance(p, entry.position)

        cond do
          seen? and d > forget ->
            send_packet(c, %ServerEntityDestroy{guid: entry.id})
            MapSet.delete(shown, guid)

          not seen? and d <= view ->
            Connection.send_packet(c, :server_entity_create, encode(pinata_create(entry)))
            notify(c, [entry], guid)
            MapSet.put(shown, guid)

          true ->
            shown
        end

      _ ->
        MapSet.delete(shown, guid)
    end
  end

  defp tick_drop(state, %{state: :rolling} = entry, now) do
    if now >= entry.roll_deadline or Rules.rolls_complete?(entry),
      do: resolve_roll(state, entry),
      else: state
  end

  defp tick_drop(state, entry, now) do
    # The release comes first: a drop held for one member is offered to all before its pinata goes.
    cond do
      # Someone's pickup may be waiting for a save: it neither expires nor goes to the others under them.
      map_size(Map.get(state, :saving, %{})) > 0 and Enum.any?(entry.members, &PendingSaves.saving?(state, &1)) -> state
      entry.ffa_at != nil -> if now >= entry.ffa_at, do: to_ffa(state, entry, now), else: state
      now >= entry.expires_at -> despawn(state, entry)
      true -> state
    end
  end

  defp despawn(state, entry) do
    state = remove_drop(state, entry.id)
    broadcast(state, entry.members, %ServerEntityDestroy{guid: entry.id})

    clear_owner(state, entry)

    :telemetry.execute([:bezgelor, :loot, :despawn], %{count: 1}, %{zone_id: state.zone_id})
    Logger.debug("[Loot] Pinata #{entry.id} (#{describe(entry.drop)}) expired")
    state
  end

  # ServerLootRemove clears the corpse's vacuum prompt. Each player can have a different last
  # drop from the same corpse: a shared item and one private quest bag apiece.
  defp clear_owner(state, entry) do
    finished =
      Enum.reduce_while(loot(state).drops, entry.members, fn {_, other}, pending ->
        pending = if other.owner == entry.owner, do: pending -- other.members, else: pending
        if pending == [], do: {:halt, []}, else: {:cont, pending}
      end)

    if finished != [], do: broadcast(state, finished, %ServerLootRemove{owner_unit_id: entry.owner})
  end

  # A tag lapses when its creature is out of combat (evaded, reset) or gone.
  defp expire_tags(state, now) do
    tags = loot(state).tags

    if map_size(tags) == 0 do
      state
    else
      Enum.reduce(Map.keys(tags), state, fn guid, state ->
        case Creatures.get(state.zone_creatures, guid, now) do
          %{ai: ai} -> if AI.in_combat?(ai), do: state, else: clear_tag(state, guid)
          _ -> clear_tag(state, guid)
        end
      end)
    end
  end

  @doc """
  `guid` left the zone (logout, teleport): a roll it has not made is a pass (one it wins comes by mail), drops
  it alone could take (round robin) or assign (master) become free for all,
  and its tags lapse. Its personal drops stay its own.
  """
  @spec left(map(), non_neg_integer()) :: map()
  def left(state, guid) do
    # Its client has no pinata units any more (introduce/3 sends them again).
    l = loot(state)
    drops = Map.new(l.drops, fn {id, e} -> {id, Map.update(e, :shown_to, MapSet.new(), &MapSet.delete(&1, guid))} end)
    state = put_loot(state, %{l | drops: drops})

    state =
      loot(state).drops
      |> Map.values()
      |> Enum.filter(&(guid in &1.members))
      |> Enum.reduce(state, fn entry, state ->
        cond do
          entry.state == :rolling ->
            entry = Rules.remove_roller(entry, guid)
            state = put_drop(state, entry)
            if Rules.rolls_complete?(entry), do: resolve_roll(state, entry), else: state

          entry.state == :master and entry.master == guid ->
            to_ffa(state, entry)

          entry.state == :open and entry.owned_by == nil and entry.can_loot == MapSet.new([guid]) and
              length(entry.members) > 1 ->
            to_ffa(state, entry)

          true ->
            state
        end
      end)

    tags = for {c, {^guid, _}} <- loot(state).tags, do: c
    Enum.reduce(tags, state, &clear_tag(&2, &1))
  end

  @doc """
  A player entered: it sees its party's pinatas within view range (the others
  as it comes near them, `tick/2`).
  """
  @spec introduce(map(), non_neg_integer(), pid()) :: map()
  def introduce(state, guid, connection) do
    range = CreatureView.view_range()

    entries =
      for {_, e} <- loot(state).drops,
          guid in e.members,
          Map.get(e, :pinata_units, true),
          in_view?(state, guid, e, range),
          do: e

    for e <- entries do
      Connection.send_packet(connection, :server_entity_create, encode(pinata_create(e)))
    end

    notify(connection, entries, guid)

    Enum.reduce(entries, state, fn e, state ->
      put_drop(state, Map.update(e, :shown_to, MapSet.new([guid]), &MapSet.put(&1, guid)))
    end)
  end

  @doc "The instance's drops and tags, for the portal."
  @spec list(map()) :: %{drops: [map()], tags: map()}
  def list(state) do
    l = loot(state)
    %{drops: l.drops |> Map.values() |> Enum.sort_by(& &1.created_at), tags: l.tags}
  end

  # ---------------------------------------------------------------------------
  # Helpers
  # ---------------------------------------------------------------------------

  # A field of a player's character (a map in tests, a Character struct in play).
  defp char_field(state, guid, key) do
    case state.player_info[guid] do
      %{character: character} when is_map(character) -> Map.get(character, key)
      _ -> nil
    end
  end

  # The LootItemType and ItemId a drop is sent with.
  defp wire_type(%{kind: :cash}), do: LootItem.type_id(:cash)
  defp wire_type(%{kind: :virtual}), do: LootItem.type_id(:virtual_item)
  defp wire_type(_drop), do: LootItem.type_id(:static_item)

  defp wire_item_id(%{kind: :cash}), do: @currency_credits
  defp wire_item_id(%{item_id: id}), do: id

  defp put_drop(state, entry), do: put_loot(state, %{loot(state) | drops: Map.put(loot(state).drops, entry.id, entry)})
  defp remove_drop(state, id), do: put_loot(state, %{loot(state) | drops: Map.delete(loot(state).drops, id)})

  defp pinata_creature(%{kind: :cash, count: amount}), do: BezgelorData.Loot.cash_pinata_creature(amount)
  # A virtual item is a name and an icon: the default pinata.
  defp pinata_creature(%{kind: :virtual}), do: BezgelorData.Loot.pinata_creature(%{})

  defp pinata_creature(%{item_id: item_id}) do
    case BezgelorData.get_item(item_id) do
      {:ok, item} -> BezgelorData.Loot.pinata_creature(item)
      _ -> BezgelorData.Loot.pinata_creature(%{})
    end
  end

  # A unit that dies in the air comes to rest on the terrain (Zone.CorpseFall), which lies under the floors: a probe
  # killed on an upper floor of a building lands tens of metres below its killer. Loot that would lie further above or
  # below every member of the party than any of them can reach lies at the height of the nearest one instead. A unit
  # that cannot fall keeps its loot where it died.
  defp resting_place(%{position: {x, y, z} = position, creature_id: creature_id}, state, members, config) do
    offs = for guid <- members, is_map_key(state.entities, guid), do: height_from(state, guid, position)
    nearest = Enum.min_by(offs, &abs/1, fn -> 0.0 end)

    if abs(nearest) > config.loot_range and BezgelorWorld.Zone.CorpseFall.flyer?(creature_id),
      do: {x, y + nearest, z},
      else: position
  end

  defp resting_place(%{position: position}, _state, _members, _config), do: position

  # How far player `guid` stands above (or, below 0, under) a place.
  defp height_from(state, guid, {_, y, _}) do
    case state.entities[guid] do
      %Entity{position: {_, height, _}} -> height - y
      _ -> 0.0
    end
  end

  defp scatter({x, y, z}, radius) do
    angle = :rand.uniform() * 2 * :math.pi()
    r = radius * :math.sqrt(:rand.uniform())
    {x + r * :math.cos(angle), y, z + r * :math.sin(angle)}
  end

  defp scatter(position, _radius), do: position

  defp describe(%{kind: :cash, count: n}), do: "#{n} copper"
  defp describe(%{kind: :virtual, item_id: id}), do: "virtual item #{id}"
  defp describe(%{item_id: id, count: 1, quality: q}), do: "item #{id} (q#{q})"
  defp describe(%{item_id: id, count: n, quality: q}), do: "item #{id} x#{n} (q#{q})"

  defp broadcast(state, guids, %module{} = packet) do
    data = encode(packet)

    for guid <- guids, %{connection: c} <- [state.player_info[guid]],
        do: Connection.send_packet(c, module.opcode(), data)

    :ok
  end

  defp send_packet(connection, %module{} = packet),
    do: Connection.send_packet(connection, module.opcode(), encode(packet))

  defp encode(%module{} = packet) do
    {:ok, writer} = module.write(packet, PacketWriter.new())
    PacketWriter.to_binary(writer)
  end

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) * (x1 - x2) + (y1 - y2) * (y1 - y2) + (z1 - z2) * (z1 - z2))

  defp distance(_, _), do: :infinity

  defp now, do: System.monotonic_time(:millisecond)
end
