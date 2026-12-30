defmodule BezgelorProtocol.Packets.World.ClientGuild do
  @moduledoc """
  Readers for the client's guild messages. Layouts are the client's own pack
  functions (`docs/community/protocol/families/guilds.md`; the decompiled
  senders are described in `docs/research/2026-10-11-guilds.md`). An identity
  is realm 14 bits + id uint64; the readers return `{realm_id, id}`.

  | Opcode | Message | Fields |
  |---|---|---|
  | 0x04B1 | ClientGuildOperation | guild identity, rank u32, data u64, text, operation 6 |
  | 0x04B2 | ClientGuildPerkActivate | same body; operation 26, data = perk id |
  | 0x04B3 | ClientGuildBankTabRename | same body; operation 22, data = tab index, text = name |
  | 0x0481 | ClientGuildRegister | unit u32, type 4, name, master, council, member, standard, alternate cost 1 |
  | 0x0490 | ClientGuildInviteResponse | accepted 1 |
  | 0x010C | ClientGuildHolomarkUpdate | left, right, back hidden (1 each), near 1 |
  | 0x04A6 | ClientGuildStandardModify | guild identity, three standard parts |
  | 0x04CF | ClientGuildSetStandard | same body |
  | 0x0471 | ClientGuildBankTransaction | guild identity, item guids u64 x2 (source, destination slot), locations: source then destination, count u32 (a move inside the bank) |
  | 0x0473 | ClientGuildBankTransaction2 | guild identity, item guids u64 x2, item id 18, location x2, first free slot 1, count u32 (deposit or withdrawal) |
  | 0x04A8 | ClientGuildBankMoneyTransaction | guild identity, amount i64 (negative = deposit, positive = withdrawal) |
  | 0x0477 | ClientGuildBankTabOpen | guild identity, location 9 bits (100 + tab) |
  | 0x076F | ClientRecruitmentGuildSubscribe | subscribe 1 |
  | 0x0956 | ClientWarPartyBossTokensRequest | guild identity |
  | 0x094F | ClientCastGuildBossToken | guild identity, item id 18, u32 (the client's cast counter) |

  `ClientGuildOperation`'s `data` means (by operation, from the senders in the
  client): MemberInvite/Promote/Demote/Kick/MakeLeader/Vote the name in `text`
  (MakeLeader also data 1); RankAdd rank + name; RankDelete rank; RankRename
  rank + name; RankPermissions rank + permission mask; BankTabPermissions rank +
  tab bits (6 per tab: withdraw limit - 1 in 3, visible 8, deposit 16,
  authenticator 32); WithdrawalLimitChange / RepairLimitChange rank + limit
  (all ones = unlimited); PurchasePerk perk id; MessageOfTheDay,
  EditPlayerNote, AdditionalInfo, GuildRename, RecruitmentDescription the
  text; TaxUpdate the flags; RequestBankLog `1000 * kind + tab` (100000 + tab *
  1000 for a tab, 1000 money, 2000 repairs); RecruitmentDemand rank = demand
  level, data low = class, data high = 0/1 (assault/support);
  GuildClassification, RecruitmentMinLevel, SetMyRecruitmentAvailability the
  value in data.

  `read(opcode, payload)` returns `{:ok, map}`.
  """

  alias BezgelorProtocol.PacketReader

  @operations %{
    1 => :disband,
    2 => :rank_add,
    3 => :rank_delete,
    4 => :rank_permissions,
    5 => :nominate_or_vote,
    6 => :member_promote,
    7 => :member_demote,
    8 => :member_invite,
    9 => :member_remove,
    10 => :member_quit,
    11 => :roster_request,
    15 => :rank_rename,
    16 => :set_nameplate_affiliation,
    21 => :make_leader,
    22 => :bank_tab_rename,
    23 => :bank_tab_permissions,
    24 => :withdrawal_limit_change,
    25 => :purchase_perk,
    26 => :activate_perk,
    27 => :message_of_the_day,
    28 => :edit_player_note,
    29 => :tax_update,
    30 => :repair_limit_change,
    31 => :request_bank_log,
    32 => :request_event_log,
    33 => :additional_info,
    34 => :guild_rename,
    35 => :recruitment_description,
    36 => :recruitment_demand,
    37 => :guild_classification,
    38 => :recruitment_min_level,
    39 => :set_my_recruitment_availability,
    41 => :plot_reservation,
    42 => :plot_reservation_removal
  }

  @doc "The operation atom of a ClientGuildOperation number (`{:unknown, n}` for others)."
  def operation(n), do: Map.get(@operations, n, {:unknown, n})

  @doc "The number of an operation atom."
  def operation_number(atom) do
    Enum.find_value(@operations, fn {n, a} -> if a == atom, do: n end)
  end

  @spec read(atom(), binary()) :: {:ok, map()} | {:error, term()}
  def read(opcode, payload), do: do_read(opcode, PacketReader.new(payload))

  defp do_read(op, r) when op in [:client_guild_operation, :client_guild_perk_activate, :client_guild_bank_tab_rename] do
    with {:ok, guild, r} <- identity(r),
         {:ok, rank, r} <- PacketReader.read_uint32(r),
         {:ok, data, r} <- PacketReader.read_uint64(r),
         {:ok, text, r} <- PacketReader.read_wide_string(r),
         {:ok, number, _r} <- PacketReader.read_bits(r, 6) do
      {:ok,
       %{
         guild: guild,
         rank: rank,
         data: data,
         text: text,
         operation: operation(number),
         operation_number: number
       }}
    end
  end

  defp do_read(:client_guild_register, r) do
    with {:ok, unit_id, r} <- PacketReader.read_uint32(r),
         {:ok, type, r} <- PacketReader.read_bits(r, 4),
         {:ok, name, r} <- PacketReader.read_wide_string(r),
         {:ok, master, r} <- PacketReader.read_wide_string(r),
         {:ok, council, r} <- PacketReader.read_wide_string(r),
         {:ok, member, r} <- PacketReader.read_wide_string(r),
         {:ok, standard, r} <- standard(r),
         {:ok, alternate, _r} <- PacketReader.read_bit(r) do
      {:ok,
       %{
         unit_id: unit_id,
         type: type,
         name: name,
         master_title: master,
         council_title: council,
         member_title: member,
         standard: standard,
         alternate_cost: alternate == 1
       }}
    end
  end

  defp do_read(:client_guild_invite_response, r) do
    with {:ok, bit, _r} <- PacketReader.read_bit(r), do: {:ok, %{accepted: bit == 1}}
  end

  defp do_read(:client_guild_holomark_update, r) do
    with {:ok, left, r} <- PacketReader.read_bit(r),
         {:ok, right, r} <- PacketReader.read_bit(r),
         {:ok, back, r} <- PacketReader.read_bit(r),
         {:ok, near, _r} <- PacketReader.read_bit(r) do
      {:ok, %{left_hidden: left == 1, right_hidden: right == 1, back_hidden: back == 1, near: near == 1}}
    end
  end

  defp do_read(op, r) when op in [:client_guild_standard_modify, :client_guild_set_standard] do
    with {:ok, guild, r} <- identity(r),
         {:ok, standard, _r} <- standard(r) do
      {:ok, %{guild: guild, standard: standard}}
    end
  end

  defp do_read(:client_guild_bank_transaction, r) do
    with {:ok, guild, r} <- identity(r),
         {:ok, source_guid, r} <- PacketReader.read_uint64(r),
         {:ok, dest_guid, r} <- PacketReader.read_uint64(r),
         {:ok, location, r} <- location(r),
         {:ok, location2, r} <- location(r),
         {:ok, count, _r} <- PacketReader.read_uint32(r) do
      {:ok,
       %{
         guild: guild,
         source_guid: source_guid,
         dest_guid: dest_guid,
         location: location,
         location2: location2,
         count: count
       }}
    end
  end

  defp do_read(:client_guild_bank_transaction2, r) do
    with {:ok, guild, r} <- identity(r),
         {:ok, source_guid, r} <- PacketReader.read_uint64(r),
         {:ok, dest_guid, r} <- PacketReader.read_uint64(r),
         {:ok, item_id, r} <- PacketReader.read_bits(r, 18),
         {:ok, location, r} <- location(r),
         {:ok, location2, r} <- location(r),
         {:ok, first_free, r} <- PacketReader.read_bit(r),
         {:ok, count, _r} <- PacketReader.read_uint32(r) do
      {:ok,
       %{
         guild: guild,
         bank_guid: source_guid,
         inventory_guid: dest_guid,
         item_id: item_id,
         dest: location,
         source: location2,
         first_free_slot: first_free == 1,
         count: count
       }}
    end
  end

  defp do_read(:client_guild_bank_money_transaction, r) do
    with {:ok, guild, r} <- identity(r),
         {:ok, amount, _r} <- PacketReader.read_uint64(r) do
      # Signed: the client sends a deposit as a negative amount.
      <<signed::signed-64>> = <<amount::64>>
      {:ok, %{guild: guild, amount: signed}}
    end
  end

  defp do_read(:client_guild_bank_tab_open, r) do
    with {:ok, guild, r} <- identity(r),
         {:ok, tab, _r} <- PacketReader.read_bits(r, 9) do
      {:ok, %{guild: guild, tab: tab}}
    end
  end

  defp do_read(:client_recruitment_guild_subscribe, r) do
    with {:ok, bit, _r} <- PacketReader.read_bit(r), do: {:ok, %{subscribe: bit == 1}}
  end

  defp do_read(:client_war_party_boss_tokens_request, r) do
    with {:ok, guild, _r} <- identity(r), do: {:ok, %{guild: guild}}
  end

  defp do_read(:client_cast_guild_boss_token, r) do
    with {:ok, guild, r} <- identity(r),
         {:ok, item_id, r} <- PacketReader.read_bits(r, 18),
         {:ok, cast_id, _r} <- PacketReader.read_bits(r, 32) do
      {:ok, %{guild: guild, item_id: item_id, client_cast_id: cast_id}}
    end
  end

  defp do_read(opcode, _r), do: {:error, {:unknown_guild_message, opcode}}

  defp identity(r) do
    with {:ok, realm, r} <- PacketReader.read_bits(r, 14),
         {:ok, id, r} <- PacketReader.read_uint64(r) do
      {:ok, {realm, id}, r}
    end
  end

  defp location(r) do
    with {:ok, location, r} <- PacketReader.read_bits(r, 9),
         {:ok, index, r} <- PacketReader.read_uint32(r) do
      {:ok, {location, index}, r}
    end
  end

  defp standard_part(r) do
    with {:ok, id, r} <- PacketReader.read_bits(r, 14),
         {:ok, r1, r} <- PacketReader.read_bits(r, 14),
         {:ok, r2, r} <- PacketReader.read_bits(r, 14),
         {:ok, r3, r} <- PacketReader.read_bits(r, 14) do
      {:ok, %{id: id, ramps: [r1, r2, r3]}, r}
    end
  end

  defp standard(r) do
    with {:ok, background, r} <- standard_part(r),
         {:ok, foreground, r} <- standard_part(r),
         {:ok, scan_lines, r} <- standard_part(r) do
      {:ok, %{background: background, foreground: foreground, scan_lines: scan_lines}, r}
    end
  end
end
