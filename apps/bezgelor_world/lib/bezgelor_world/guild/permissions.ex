defmodule BezgelorWorld.Guild.Permissions do
  @moduledoc """
  Rank permissions and the bank bits of a rank, as pure functions.

  ## The permission mask

  A rank's `permissions` is a 32-bit mask. **Bit n is the GuildPermission.tbl
  row with id n** (NexusForever's `GuildRankPermission`: `ReserveCommunityPlot`
  is row 1 = `0x2`, `Invite` row 8 = `0x100`, ...); bit 0 (`Disabled`) is never
  set. The table's `luaVariable` is the field the Lua UI reads (`bInvite`, ...)
  and `guildTypeEnumFlags` has bit `type` set for the guild types a permission
  applies to; `allowed(type)` is the mask of those, so a rank can't be given
  an officer-chat permission in a circle or a war-plot permission in a guild.

  ## The bank bits

  `bank_permissions` has six bits per tab, tab 0 in the lowest (from the client's
  own `Guild:SetBankTabPermissions`): bits 0-2 the withdraw-limit id minus
  one (`0..7`, see `withdraw_limits/0`), `8` visible, `16` may deposit, `32`
  needs an authenticator (not used here: there are no authenticators).
  """

  import Bitwise

  alias BezgelorData.Store
  alias BezgelorWorld.Guild.Types

  @names %{
    reserve_community_plot: 1,
    create_and_remove_rank: 2,
    edit_lower_rank_permissions: 3,
    spend_influence: 4,
    rename_rank: 5,
    vote: 6,
    change_member_rank: 7,
    invite: 8,
    kick: 9,
    edit_holomark: 10,
    member_chat: 11,
    officer_chat: 12,
    bank_tab_rename: 13,
    remove_community_plot_reservation: 14,
    # A warparty's warplot (GuildPermission.tbl's luaVariable beside each).
    # bCanActivatePlugs
    activate_plug: 15,
    # bCanAddDeployablesHousing
    decorate_warplot: 16,
    # bCanAddPlugHousing
    add_plug: 17,
    # bCanUpgradePlugWarplot
    upgrade_plug: 18,
    # bCanRemovePlugHousing
    remove_plug: 19,
    # bCanPayUpkeepPlugsHousing: repairs at home, not in a battle (the permission's name, text 375460)
    repair_plug: 20,
    # bCanRepairPlugsInMatch
    repair_plug_in_match: 21,
    warplot_surrender_vote: 22,
    queue_warparty: 23,
    warplot_vehicles: 24,
    kick_from_warplot: 25,
    message_of_the_day: 27,
    delete_community_decor: 28,
    bank_tab_log: 29,
    decorate_community: 30,
    change_community_remodel_options: 31
  }

  # Everything the default council has (NexusForever `Council`).
  @council [:officer_chat, :member_chat, :kick, :invite, :change_member_rank, :vote]

  @tab_bits 6
  @tabs 10
  @visible 8
  @deposit 16
  @authenticator 32
  @limit_mask 7

  # The items a rank may take from a tab per day, by withdraw-limit id 1..8
  # (the Lua UI's `ktWithdrawLimit`, from `GuildLib.GetBankWithdrawLimits`);
  # -1 is unlimited.
  @withdraw_limits [0, 1, 2, 5, 10, 25, 50, -1]

  @unlimited -1

  @doc "The bit of a named permission."
  @spec bit(atom()) :: non_neg_integer()
  def bit(name), do: 1 <<< Map.fetch!(@names, name)

  @doc "Does the permission mask include this permission?"
  @spec has?(integer(), atom()) :: boolean()
  def has?(mask, name), do: (mask &&& bit(name)) != 0

  @doc "The names of the permissions in a mask (the ones this module knows)."
  @spec names(integer()) :: [atom()]
  def names(mask), do: for({name, _} <- Enum.sort_by(@names, &elem(&1, 1)), has?(mask, name), do: name)

  @doc """
  The mask of permissions that apply to a guild type (GuildPermission.tbl
  `guildTypeEnumFlags`); falls back to the named permissions when the table
  is not loaded.
  """
  @spec allowed(integer()) :: non_neg_integer()
  def allowed(type) do
    rows = Store.guild_permissions()

    if rows == [] do
      Enum.reduce(@names, 0, fn {_, id}, acc -> acc ||| 1 <<< id end)
    else
      for row <- rows, (row.guildTypeEnumFlags &&& 1 <<< type) != 0, reduce: 0 do
        acc -> acc ||| 1 <<< row.id
      end
    end
  end

  @doc "The permission rows for the client-facing list: `[%{id, lua_variable, type_flags}]`."
  def table, do: for(r <- Store.guild_permissions(), do: %{id: r.id, lua_variable: r.luaVariable, type_flags: r.guildTypeEnumFlags})

  @doc "Drop what a type can't have (and the unused bit 0) from a requested mask."
  @spec clamp(integer(), integer()) :: non_neg_integer()
  def clamp(mask, type), do: mask &&& allowed(type) &&& 0xFFFFFFFE

  @doc "The leader's mask: every permission the type has."
  def leader_mask(type), do: allowed(type)

  @doc "The default council rank's mask for a type."
  def council_mask(type), do: clamp(Enum.reduce(@council, 0, &(&2 ||| bit(&1))), type)

  @doc "The default member rank's mask: may talk in guild chat."
  def member_mask(type), do: clamp(bit(:member_chat), type)

  ## Bank bits

  @doc "How many bank tabs the wire has room for."
  def max_tabs, do: @tabs

  @doc "The withdraw-limit ids' item counts per day (`-1` unlimited), id 1 first."
  def withdraw_limits, do: @withdraw_limits

  @doc "The items per day a withdraw-limit id (1..8) allows, `-1` for unlimited."
  @spec items_per_day(integer()) :: integer()
  def items_per_day(id) when id in 1..8, do: Enum.at(@withdraw_limits, id - 1)
  def items_per_day(_), do: 0

  @doc """
  The bits for a rank that sees every tab, may deposit, and withdraws without
  limit (what the leader and the default council have).
  """
  @spec full_bank() :: non_neg_integer()
  def full_bank do
    tab = @limit_mask ||| @visible ||| @deposit
    Enum.reduce(0..(@tabs - 1), 0, fn i, acc -> acc ||| tab <<< (i * @tab_bits) end)
  end

  @doc "A rank's permissions for one tab: `%{visible, deposit, authenticator, limit_id}`."
  @spec tab(integer(), integer()) :: %{
          visible: boolean(),
          deposit: boolean(),
          authenticator: boolean(),
          limit_id: 1..8
        }
  def tab(bank_permissions, index) when index in 0..9 do
    bits = bank_permissions >>> (index * @tab_bits) &&& 0x3F

    %{
      visible: (bits &&& @visible) != 0,
      deposit: (bits &&& @deposit) != 0,
      authenticator: (bits &&& @authenticator) != 0,
      limit_id: (bits &&& @limit_mask) + 1
    }
  end

  @doc "Replace one tab's six bits (the `SetBankTabPermissions` of the client sends the whole mask; this is for the portal and tests)."
  @spec put_tab(integer(), integer(), map()) :: non_neg_integer()
  def put_tab(bank_permissions, index, %{} = tab) do
    bits =
      (tab.limit_id - 1 &&& @limit_mask) ||| if(tab.visible, do: @visible, else: 0) |||
        if(tab.deposit, do: @deposit, else: 0)

    cleared = bank_permissions &&& bnot(0x3F <<< (index * @tab_bits))
    cleared ||| bits <<< (index * @tab_bits)
  end

  @doc """
  The mask the client sends for `BankTabPermissions` with the authenticator bits
  removed (nothing here asks for one) and limited to the first ten tabs.
  """
  @spec clean_bank(integer()) :: non_neg_integer()
  def clean_bank(bits) do
    mask =
      Enum.reduce(0..(@tabs - 1), 0, fn i, acc -> acc ||| (@limit_mask ||| @visible ||| @deposit) <<< (i * @tab_bits) end)

    bits &&& mask
  end

  @doc "Money limits on the wire: all ones means unlimited; here `-1`."
  def unlimited, do: @unlimited

  @doc "A stored limit (`-1` unlimited) as the 64 bits the client reads."
  @spec limit_to_wire(integer()) :: non_neg_integer()
  def limit_to_wire(limit) when limit < 0, do: 0xFFFFFFFFFFFFFFFF
  def limit_to_wire(limit), do: limit

  @doc "The limit the client sent (all ones = unlimited) as stored."
  @spec limit_from_wire(non_neg_integer()) :: integer()
  def limit_from_wire(0xFFFFFFFFFFFFFFFF), do: @unlimited
  def limit_from_wire(limit) when limit > 0x7FFFFFFFFFFFFFFF, do: @unlimited
  def limit_from_wire(limit), do: limit

  @doc "Is this a rank that may change `rank`'s permissions (strictly higher: lower index)?"
  @spec outranks?(integer(), integer()) :: boolean()
  def outranks?(mine, theirs), do: mine < theirs

  @doc "The default ranks of a new guild of `type` with the three titles the founder chose."
  @spec default_ranks(integer(), String.t(), String.t(), String.t()) :: [map()]
  def default_ranks(type, leader_title, council_title, member_title) do
    [
      %{
        index: 0,
        name: leader_title,
        permissions: leader_mask(type),
        bank_permissions: full_bank(),
        money_withdrawal_limit: @unlimited,
        repair_limit: @unlimited
      },
      %{
        index: 1,
        name: council_title,
        permissions: council_mask(type),
        bank_permissions: full_bank(),
        money_withdrawal_limit: @unlimited,
        repair_limit: @unlimited
      },
      %{
        index: 9,
        name: member_title,
        permissions: member_mask(type),
        bank_permissions: 0,
        money_withdrawal_limit: 0,
        repair_limit: 0
      }
    ]
  end

  @doc false
  def types, do: Types
end
