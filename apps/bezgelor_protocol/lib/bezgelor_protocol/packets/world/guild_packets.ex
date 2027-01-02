defmodule BezgelorProtocol.Packets.World.Guild.Macros do
  @moduledoc false

  # A message module: `packet Name, :opcode, fields do body end`, where the body
  # sees the struct as `p` and the writer as `w` and returns the writer.
  defmacro packet(name, opcode, fields, do: body) do
    quote do
      defmodule unquote(name) do
        @moduledoc false
        @behaviour BezgelorProtocol.Packet.Writable
        alias BezgelorProtocol.Packets.World.Guild
        alias BezgelorProtocol.PacketWriter
        defstruct unquote(fields)

        @impl true
        def opcode, do: unquote(opcode)

        @impl true
        def write(var!(p), var!(w)), do: {:ok, unquote(body)}
      end
    end
  end
end

defmodule BezgelorProtocol.Packets.World.Guild do
  @moduledoc """
  The server's guild messages: guilds, circles, communities, war parties and
  arena teams (one wire family, told apart by the guild type), their banks,
  perks, event logs and recruitment.

  Layouts are the client's own pack/unpack functions
  (`docs/community/protocol/families/guilds.md`), which differ from
  NexusForever's in places (the event log entry has no identity, the bank
  messages carry full `Item` structures, the recruitment demands are 12 bytes);
  every message is checked by the client oracle in
  `test/client_oracle/guild_packets_test.exs`.

  Shared shapes, as maps:

    * identity `{realm_id, id}` (14 + 64 bits); a guild's is `{realm_id, guild_id}` with this node's realm
    * rank: `%{name, permissions, bank_permissions, money_limit, repair_limit}`
      (`nil` writes a free slot, permissions 0x1: a guild always sends ten ranks)
    * standard: `%{background: part, foreground: part, scan_lines: part}` with
      `part = %{id, ramps: [r1, r2, r3]}` (14 bits each)
    * member: `%{identity, rank, name, sex, class, path, level, last_logout_days,
      pvp: {wins, losses, draws}, note, recruitment, plot}`
    * guild data (`write_guild_data/2`): `%{id, name, flags, type, ranks,
      standard, member_count, online_count, influence, bonus_influence, money,
      war_coins, bank_tab_count, bank_tab_names, unlocked_perks, active_perks,
      motd, info, queue_state, pvp, created_days_ago}`
    * withdraw info: `%{money: n, tabs: [n * 10], repair: n}`
    * event entry: `%{id, type, character_id, item_id, amount, extra, days_ago}`
      (`days_ago`: the entry's age in days, zero or more)
    * bank item: an `Item` as `BezgelorProtocol.Packets.World.NetworkItem` writes it

  Guild types: 1 guild, 2 circle, 3 war party, 4-6 arena teams (2v2, 3v3, 5v5),
  7 community. The realm id is this node's (`BezgelorCore.Realm.id/0`).
  """

  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.NetworkItem

  @ranks 10
  @tabs 10

  @doc "The realm id every identity carries."
  def realm_id, do: BezgelorCore.Realm.id()

  @doc "A guild identity from its id."
  def guild_identity(id), do: {realm_id(), id}

  @doc false
  def identity(writer, {realm_id, id}) do
    writer |> PacketWriter.write_bits(realm_id, 14) |> PacketWriter.write_uint64(id)
  end

  @doc false
  def guild(writer, id), do: identity(writer, {realm_id(), id})

  @doc false
  # A free slot is written with permissions 0x1 (bit 0: the slot is unused; NexusForever's
  # `Disabled`). The client's GetRanks reports bit 0 inverted as `bValid` (0x140697551), and the
  # roster offers "add rank" only while a slot is not valid: with 0 every slot read as a rank with
  # an empty name and none could be added. Masks from the client have bit 0 cleared
  # (`BezgelorWorld.Guild.Permissions.clamp/2`), so a real rank never carries it.
  def rank(writer, nil),
    do: rank(writer, %{name: "", permissions: 0x1, bank_permissions: 0, money_limit: 0, repair_limit: 0})

  def rank(writer, r) do
    writer
    |> PacketWriter.write_wide_string(r.name)
    |> PacketWriter.write_bits(r.permissions, 32)
    |> PacketWriter.write_uint64(r.bank_permissions)
    |> PacketWriter.write_uint64(r.money_limit)
    |> PacketWriter.write_uint64(r.repair_limit)
  end

  @doc false
  def ranks(writer, ranks) do
    padded = Enum.take(ranks ++ List.duplicate(nil, @ranks), @ranks)
    Enum.reduce(padded, writer, &rank(&2, &1))
  end

  @doc false
  def standard_part(writer, part) do
    [r1, r2, r3] = Map.get(part, :ramps, [0, 0, 0])

    writer
    |> PacketWriter.write_bits(part.id, 14)
    |> PacketWriter.write_bits(r1, 14)
    |> PacketWriter.write_bits(r2, 14)
    |> PacketWriter.write_bits(r3, 14)
  end

  @doc false
  def standard(writer, nil), do: standard(writer, empty_standard())

  def standard(writer, s) do
    writer
    |> standard_part(s.background)
    |> standard_part(s.foreground)
    |> standard_part(s.scan_lines)
  end

  @doc "A standard with no parts (circles and other guilds without a holomark)."
  def empty_standard do
    part = %{id: 0, ramps: [0, 0, 0]}
    %{background: part, foreground: part, scan_lines: part}
  end

  @doc false
  def member(writer, m) do
    {wins, losses, draws} = Map.get(m, :pvp, {0, 0, 0})

    writer
    |> identity(m.identity)
    |> PacketWriter.write_bits(m.rank, 32)
    |> PacketWriter.write_character_name(m.name)
    |> PacketWriter.write_bits(m.sex, 2)
    |> PacketWriter.write_bits(m.class, 32)
    |> PacketWriter.write_bits(m.path, 32)
    |> PacketWriter.write_bits(m.level, 32)
    |> PacketWriter.write_last_online_days(m.last_logout_days)
    |> PacketWriter.write_bits(wins, 32)
    |> PacketWriter.write_bits(losses, 32)
    |> PacketWriter.write_bits(draws, 32)
    |> PacketWriter.write_wide_string(m.note || "")
    |> PacketWriter.write_bits(Map.get(m, :recruitment, 0), 32)
    |> PacketWriter.write_int32(Map.get(m, :plot, -1))
  end

  @doc false
  def withdraw_info(writer, nil), do: withdraw_info(writer, %{money: 0, tabs: [], repair: 0})

  def withdraw_info(writer, w) do
    tabs = Enum.take(w.tabs ++ List.duplicate(0, @tabs), @tabs)

    writer = PacketWriter.write_uint64(writer, w.money)
    writer = Enum.reduce(tabs, writer, &PacketWriter.write_bits(&2, &1, 32))
    PacketWriter.write_uint64(writer, w.repair)
  end

  @doc """
  Perk bits as the 16 bytes the client reads: perk id `n` is bit `n - 1`... in
  NexusForever's words "GuildPerkId = 1 is bit 0", least significant bit first.
  """
  def perk_bits(perk_ids) do
    value =
      Enum.reduce(perk_ids, 0, fn id, acc when id >= 1 and id <= 128 ->
        Bitwise.bor(acc, Bitwise.bsl(1, id - 1))
      end)

    <<value::little-128>>
  end

  @doc false
  def guild_data(writer, g) do
    names = Enum.take(Map.get(g, :bank_tab_names, []) ++ List.duplicate("", @tabs), @tabs)
    {wins, losses, draws, rating} = Map.get(g, :pvp, {0, 0, 0, 0})

    writer =
      writer
      |> PacketWriter.write_uint64(g.id)
      |> PacketWriter.write_wide_string(g.name)
      |> PacketWriter.write_bits(g.flags, 32)
      |> PacketWriter.write_bits(g.type, 4)
      |> ranks(g.ranks)
      |> standard(Map.get(g, :standard))
      |> PacketWriter.write_bits(g.member_count, 32)
      |> PacketWriter.write_bits(g.online_count, 32)
      |> PacketWriter.write_bits(Map.get(g, :influence, 0), 32)
      |> PacketWriter.write_bits(Map.get(g, :bonus_influence, 0), 32)
      |> PacketWriter.write_uint64(Map.get(g, :money, 0))
      |> PacketWriter.write_bits(Map.get(g, :war_coins, 0), 32)
      |> PacketWriter.write_bits(Map.get(g, :bank_tab_count, 0), 32)

    writer = Enum.reduce(names, writer, &PacketWriter.write_wide_string(&2, &1))
    writer = PacketWriter.write_bytes(writer, perk_bits(Map.get(g, :unlocked_perks, [])))
    active = Map.get(g, :active_perks, [])
    writer = PacketWriter.write_bits(writer, length(active), 32)

    writer =
      Enum.reduce(active, writer, fn {perk, days}, w ->
        w |> PacketWriter.write_bits(perk, 14) |> PacketWriter.write_float32(days * 1.0)
      end)

    writer
    |> PacketWriter.write_wide_string(Map.get(g, :motd, ""))
    |> PacketWriter.write_wide_string(Map.get(g, :info, ""))
    |> PacketWriter.write_bits(Map.get(g, :queue_state, 0), 3)
    |> PacketWriter.write_bits(wins, 32)
    |> PacketWriter.write_bits(losses, 32)
    |> PacketWriter.write_bits(draws, 32)
    |> PacketWriter.write_bits(rating, 32)
    |> PacketWriter.write_bits(0, 32)
    |> PacketWriter.write_bits(0, 32)
    |> PacketWriter.write_float32(Map.get(g, :created_days_ago, 0.0) * 1.0)
  end

  @doc false
  # The age goes out as a negative offset from now. The client adds it to its clock for the
  # guild news (0x14057e331) and turns its sign for the bank logs' `fOccuredAgoDays`
  # (0x14057dddd): a positive one is an age below zero there, which the add-on shows as a minute.
  def event_entry(writer, e) do
    writer
    |> PacketWriter.write_uint64(e.id)
    |> PacketWriter.write_bits(e.type, 17)
    |> PacketWriter.write_uint64(e.character_id)
    |> PacketWriter.write_uint64(e.item_id)
    |> PacketWriter.write_uint64(e.amount)
    |> PacketWriter.write_uint64(Map.get(e, :extra, 0))
    |> PacketWriter.write_last_online_days(e.days_ago)
  end

  @doc false
  def item(writer, item), do: NetworkItem.write_item(writer, item)

  @doc "The 12 bytes of recruitment demands: class assault/support levels (0-3), 6 classes."
  def demand_bytes(demands) do
    for class <- demand_classes(), role <- [:assault, :support], into: <<>> do
      <<Map.get(demands, {class, role}, 0)::8>>
    end
  end

  @doc "The classes of the recruitment demands, in wire order (Class ids 1, 2, 3, 4, 5, 7)."
  def demand_classes, do: [1, 2, 3, 4, 5, 7]
end

# --- Membership ---------------------------------------------------------------

defmodule BezgelorProtocol.Packets.World.Guild.Messages do
  @moduledoc false
  import BezgelorProtocol.Packets.World.Guild.Macros

  # 0x0497: every guild the player belongs to, at login. `guilds`, `selves` and
  # `withdraw` are parallel lists; `nameplate_index` is the guild shown on the
  # nameplate.
  packet Init, :server_guild_init, nameplate_index: 0, guilds: [], selves: [], withdraw: [] do
    n = length(p.guilds)

    w =
      w
      |> PacketWriter.write_bits(n, 32)
      |> PacketWriter.write_bits(p.nameplate_index, 32)

    w = Enum.reduce(p.guilds, w, &Guild.guild_data(&2, &1))
    w = Enum.reduce(p.selves, w, &Guild.member(&2, &1))
    Enum.reduce(p.withdraw, w, &Guild.withdraw_info(&2, &1))
  end

  # 0x0493: the player joined (or created) a guild.
  packet Join, :server_guild_join, guild: nil, self: nil, withdraw: nil, nameplate: false do
    w
    |> Guild.guild_data(p.guild)
    |> Guild.member(p.self)
    |> Guild.withdraw_info(p.withdraw)
    |> PacketWriter.write_bits(if(p.nameplate, do: 1, else: 0), 1)
  end

  # 0x0495: the player left (or was removed from) a guild.
  packet Remove, :server_guild_remove, id: 0 do
    Guild.guild(w, p.id)
  end

  # 0x04A0: the roster; the client asks again after every member change.
  packet Roster, :server_guild_roster, id: 0, members: [], done: true do
    w = w |> Guild.guild(p.id) |> PacketWriter.write_bits(length(p.members), 32)
    w = Enum.reduce(p.members, w, &Guild.member(&2, &1))
    PacketWriter.write_bits(w, if(p.done, do: 1, else: 0), 1)
  end

  # 0x04A3: one member changed (note, rank, level, online); counts follow.
  packet MemberChange, :server_guild_member_change, id: 0, member: nil, member_count: 0, online_count: 0 do
    w
    |> Guild.guild(p.id)
    |> Guild.member(p.member)
    |> PacketWriter.write_bits(p.member_count, 16)
    |> PacketWriter.write_bits(p.online_count, 16)
  end

  # 0x04A2: a member left.
  packet MemberRemove, :server_guild_member_remove, id: 0, member: {1, 0}, member_count: 0, online_count: 0 do
    w
    |> Guild.guild(p.id)
    |> Guild.identity(p.member)
    |> PacketWriter.write_bits(p.member_count, 16)
    |> PacketWriter.write_bits(p.online_count, 16)
  end

  # 0x04C5: the ranks changed (added, deleted, renamed, permissions).
  packet RankChange, :server_guild_rank_change, id: 0, ranks: [] do
    w |> Guild.guild(p.id) |> Guild.ranks(p.ranks)
  end

  # 0x04C9: the outcome of a request (also announcements: member online, ...).
  # `reference_id` is the rank index for rank results; `target_name` the
  # character or rank name the result is about.
  packet Result, :server_guild_result, id: 0, reference_id: 0, target_name: "", result: 0 do
    w
    |> Guild.guild(p.id)
    |> PacketWriter.write_bits(p.reference_id, 32)
    |> PacketWriter.write_character_name(p.target_name)
    |> PacketWriter.write_bits(p.result, 8)
  end

  # 0x0491: an invitation. The trailing 64 bits are unused by the client.
  packet Invite, :server_guild_invite, inviter: "", guild_name: "", flags: 0, type: 1 do
    w
    |> PacketWriter.write_character_name(p.inviter)
    |> PacketWriter.write_wide_string(p.guild_name)
    |> PacketWriter.write_bits(p.flags, 32)
    |> PacketWriter.write_bits(p.type, 4)
    |> PacketWriter.write_uint64(0)
  end

  ## Guild properties

  # 0x04AF
  packet Rename, :server_guild_rename, id: 0, name: "" do
    w |> Guild.guild(p.id) |> PacketWriter.write_wide_string(p.name)
  end

  # 0x04A5
  packet Motd, :server_guild_motd_update, id: 0, text: "" do
    w |> Guild.guild(p.id) |> PacketWriter.write_wide_string(p.text)
  end

  # 0x048F
  packet InfoMessage, :server_guild_info_message_update, id: 0, text: "" do
    w |> Guild.guild(p.id) |> PacketWriter.write_wide_string(p.text)
  end

  # 0x048B: taxes / recruiting flags.
  packet Flags, :server_guild_flags_update, id: 0, flags: 0 do
    w |> Guild.guild(p.id) |> PacketWriter.write_bits(p.flags, 32)
  end

  # 0x04D0: the holomark.
  packet Standard, :server_guild_standard, id: 0, standard: nil do
    w |> Guild.guild(p.id) |> Guild.standard(p.standard)
  end

  # 0x04AC: the player changed the guild on their own nameplate.
  packet NameplateChange, :server_guild_nameplate_change, id: 0 do
    Guild.guild(w, p.id)
  end

  # 0x04AE: a nearby player's nameplate guild changed.
  packet UnitNameplateChanged, :server_unit_guild_nameplate_changed, unit_id: 0, name: "", type: 0 do
    w
    |> PacketWriter.write_bits(p.unit_id, 32)
    |> PacketWriter.write_wide_string(p.name)
    |> PacketWriter.write_bits(p.type, 4)
  end

  # 0x04D4: the guilds a nearby player is a member of.
  packet UnitMemberOfGuildChange, :server_unit_member_of_guild_change, unit_id: 0, guild_ids: [] do
    w = w |> PacketWriter.write_bits(p.unit_id, 32) |> PacketWriter.write_bits(length(p.guild_ids), 8)
    Enum.reduce(p.guild_ids, w, &PacketWriter.write_uint64(&2, &1))
  end

  # 0x048D: influence and the bank's money.
  packet InfluenceAndMoney, :server_guild_influence_and_money,
    id: 0, influence: 0, bonus_influence: 0, money: 0, war_coins: 0 do
    w
    |> Guild.guild(p.id)
    |> PacketWriter.write_bits(p.influence, 32)
    |> PacketWriter.write_bits(p.bonus_influence, 32)
    |> PacketWriter.write_uint64(p.money)
    |> PacketWriter.write_bits(p.war_coins, 32)
  end

  # 0x0480: the guild's classification (leveling, raiding, ...); 3 bits.
  packet Classification, :server_guild_classification, id: 0, classification: 0 do
    w |> Guild.guild(p.id) |> PacketWriter.write_bits(p.classification, 3)
  end

  ## Perks

  # 0x04BD
  packet PerkUnlocked, :server_guild_perk_unlocked, id: 0, perk: 0 do
    w |> Guild.guild(p.id) |> PacketWriter.write_bits(p.perk, 14)
  end

  # 0x04B6: `days` is the duration the perk now has left.
  packet PerkActivated, :server_guild_perk_activated, id: 0, perk: 0, days: 0.0 do
    w
    |> Guild.guild(p.id)
    |> PacketWriter.write_bits(p.perk, 14)
    |> PacketWriter.write_float32(p.days * 1.0)
  end

  # 0x04BA
  packet PerkDeactivated, :server_guild_perk_deactivated, id: 0, perk: 0 do
    w |> Guild.guild(p.id) |> PacketWriter.write_bits(p.perk, 14)
  end

  ## Logs

  # 0x0489: the event log (guild news) or one bank log: `entries` are event
  # entries, newest first.
  packet EventLog, :server_guild_event_log, id: 0, bank_log: false, entries: [] do
    w =
      w
      |> Guild.guild(p.id)
      |> PacketWriter.write_bits(if(p.bank_log, do: 1, else: 0), 1)
      |> PacketWriter.write_bits(length(p.entries), 32)

    Enum.reduce(p.entries, w, &Guild.event_entry(&2, &1))
  end

  # 0x0487: one entry added or changed.
  packet EventLogChange, :server_guild_event_log_change, id: 0, entry: nil do
    w |> Guild.guild(p.id) |> Guild.event_entry(p.entry)
  end

  # 0x048A
  packet EventLogDeleteEntry, :server_guild_event_log_delete_entry, id: 0, entry_id: 0 do
    w |> Guild.guild(p.id) |> PacketWriter.write_uint64(p.entry_id)
  end

  ## Bank

  # 0x0478: how many tabs the bank has (a tab perk was bought).
  packet BankTabCount, :server_guild_bank_tab_count, id: 0, count: 0 do
    w |> Guild.guild(p.id) |> PacketWriter.write_bits(p.count, 32)
  end

  # 0x0479: all ten tab names.
  packet BankTabRename, :server_guild_bank_tab_rename, id: 0, names: [] do
    w = Guild.guild(w, p.id)
    names = Enum.take(p.names ++ List.duplicate("", 10), 10)
    Enum.reduce(names, w, &PacketWriter.write_wide_string(&2, &1))
  end

  # 0x047A: the contents of a tab (`tab` is the InventoryLocation, 100 + index).
  packet BankTabInventory, :server_guild_bank_tab_inventory, id: 0, tab: 100, items: [] do
    w =
      w
      |> Guild.guild(p.id)
      |> PacketWriter.write_bits(p.tab, 9)
      |> PacketWriter.write_bits(length(p.items), 32)

    Enum.reduce(p.items, w, &Guild.item(&2, &1))
  end

  # 0x046F: an item appeared in a tab.
  packet BankInventoryAdd, :server_guild_bank_inventory_add, id: 0, item: nil do
    w |> Guild.guild(p.id) |> Guild.item(p.item)
  end

  # 0x0470: an item left a tab.
  packet BankInventoryRemove, :server_guild_bank_inventory_remove, id: 0, item_guid: 0 do
    w |> Guild.guild(p.id) |> PacketWriter.write_uint64(p.item_guid)
  end

  # 0x0476: a stack in a tab changed its count.
  packet BankInventoryCount, :server_guild_bank_inventory_count, id: 0, item_guid: 0, count: 0 do
    w
    |> Guild.guild(p.id)
    |> PacketWriter.write_uint64(p.item_guid)
    |> PacketWriter.write_bits(p.count, 32)
  end

  # 0x04A1: what the player has withdrawn today (sent to the player who withdrew).
  packet BankWithdraw, :server_guild_bank_withdraw, id: 0, withdraw: nil do
    w |> Guild.guild(p.id) |> Guild.withdraw_info(p.withdraw)
  end

  ## PvP teams

  # 0x04C1
  packet PvpStatsUpdate, :server_guild_pvp_stats_update, id: 0, wins: 0, losses: 0, draws: 0, rating: 0 do
    w
    |> Guild.guild(p.id)
    |> PacketWriter.write_bits(p.wins, 32)
    |> PacketWriter.write_bits(p.losses, 32)
    |> PacketWriter.write_bits(p.draws, 32)
    |> PacketWriter.write_bits(p.rating, 32)
  end

  # 0x04C3
  packet QueueStateChanged, :server_guild_queue_state_changed, id: 0, state: 0 do
    w |> Guild.guild(p.id) |> PacketWriter.write_bits(p.state, 3)
  end

  # 0x0951
  packet WarPartyBossTokens, :server_war_party_boss_tokens, id: 0, tokens: [] do
    w = w |> Guild.guild(p.id) |> PacketWriter.write_bits(length(p.tokens), 32)

    Enum.reduce(p.tokens, w, fn {item_id, count}, w ->
      w |> PacketWriter.write_bits(item_id, 18) |> PacketWriter.write_bits(count, 32)
    end)
  end

  ## Recruitment

  # 0x049F: the player's own recruitment availability for a guild (two identities:
  # the guild and, as the client reads it, the guild again).
  packet RecruitmentAvailability, :server_guild_recruitment_availability,
    id: 0, availability: 0 do
    w
    |> Guild.guild(p.id)
    |> Guild.guild(p.id)
    |> PacketWriter.write_bits(p.availability, 32)
  end

  # 0x0767: the recruiting guilds the player subscribed to.
  # entries: %{id, name, leader, member_count, perk_count, classification, recruiters: [name]}
  packet RecruitmentGuildsList, :server_recruitment_guilds_list, guilds: [] do
    w = PacketWriter.write_bits(w, length(p.guilds), 32)

    Enum.reduce(p.guilds, w, fn g, w ->
      w = Guild.Messages.recruit_info(w, g)
      w = PacketWriter.write_bits(w, length(g.recruiters), 32)
      Enum.reduce(g.recruiters, w, &PacketWriter.write_character_name(&2, &1))
    end)
  end

  # 0x076B: guilds whose recruiting state changed.
  packet RecruitmentGuildsUpdate, :server_recruitment_guilds_update, guilds: [] do
    w = PacketWriter.write_bits(w, length(p.guilds), 32)
    Enum.reduce(p.guilds, w, &Guild.Messages.recruit_info(&2, &1))
  end

  # 0x0768: a guild's class demands (12 bytes).
  packet RecruitmentGuildDemands, :server_recruitment_guild_demands, id: 0, demands: %{} do
    w |> Guild.guild(p.id) |> PacketWriter.write_bytes(Guild.demand_bytes(p.demands))
  end

  # 0x0769
  packet RecruitmentGuildDescription, :server_recruitment_guild_description, id: 0, text: "" do
    w |> Guild.guild(p.id) |> PacketWriter.write_wide_string(p.text)
  end

  # 0x076C
  packet RecruitmentGuildMinLevel, :server_recruitment_guild_min_level, id: 0, level: 0 do
    w |> Guild.guild(p.id) |> PacketWriter.write_bits(p.level, 32)
  end

  # 0x076A: one guild's recruitment details.
  packet RecruitmentGuildDetails, :server_recruitment_guild_details,
    id: 0, description: "", days_old: 0.0, taxes: false, min_level: 0, demands: %{} do
    w
    |> Guild.guild(p.id)
    |> PacketWriter.write_wide_string(p.description)
    |> PacketWriter.write_float32(p.days_old * 1.0)
    |> PacketWriter.write_bits(if(p.taxes, do: 1, else: 0), 1)
    |> PacketWriter.write_bits(p.min_level, 32)
    |> PacketWriter.write_bytes(Guild.demand_bytes(p.demands))
  end

  # 0x076D: the recruiters of the recruiting guilds.
  # guilds: [%{id, recruiting, recruiters: [{name, online?}]}]
  packet RecruitmentGuildsRecruiters, :server_recruitment_guilds_recruiters, guilds: [] do
    w = PacketWriter.write_bits(w, length(p.guilds), 32)

    Enum.reduce(p.guilds, w, fn g, w ->
      w =
        w
        |> PacketWriter.write_uint64(g.id)
        |> PacketWriter.write_bits(if(g.recruiting, do: 1, else: 0), 1)
        |> PacketWriter.write_bits(length(g.recruiters), 32)

      w = Enum.reduce(g.recruiters, w, fn {name, _}, w -> PacketWriter.write_character_name(w, name) end)

      Enum.reduce(g.recruiters, w, fn {_, online?}, w ->
        PacketWriter.write_bits(w, if(online?, do: 1, else: 0), 1)
      end)
    end)
  end

  @doc false
  # Struct_140091390 / RecruitmentGuildInfo head: GuildId 64, GuildName, GuildMasterName,
  # member count 16, perk count 16, classification 3.
  def recruit_info(w, g) do
    w
    |> BezgelorProtocol.PacketWriter.write_uint64(g.id)
    |> BezgelorProtocol.PacketWriter.write_wide_string(g.name)
    |> BezgelorProtocol.PacketWriter.write_wide_string(g.leader)
    |> BezgelorProtocol.PacketWriter.write_bits(g.member_count, 16)
    |> BezgelorProtocol.PacketWriter.write_bits(g.perk_count, 16)
    |> BezgelorProtocol.PacketWriter.write_bits(g.classification, 3)
  end
end
