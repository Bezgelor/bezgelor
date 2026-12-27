defmodule BezgelorWorld.Guild.View do
  @moduledoc """
  A guild's state as the maps `BezgelorProtocol.Packets.World.Guild` writes:
  guild data, ranks, members, withdrawal info, log entries. Pure; `chars` is
  the table of character facts the core keeps (`%{character_id => %{name, sex,
  class, path, level, faction, last_online}}`) and `online` the set of online
  character ids.
  """

  alias BezgelorWorld.Guild.{Permissions, Rules, Types}

  @doc "The wire form of a rank (limits as 64-bit values)."
  @spec rank(map() | nil) :: map() | nil
  def rank(nil), do: nil

  def rank(r) do
    %{
      name: r.name,
      permissions: r.permissions,
      bank_permissions: r.bank_permissions,
      money_limit: Permissions.limit_to_wire(r.money_limit),
      repair_limit: Permissions.limit_to_wire(r.repair_limit)
    }
  end

  @doc "The ten rank slots (`nil` for a rank the guild doesn't have)."
  @spec ranks(map()) :: [map() | nil]
  def ranks(guild), do: for(i <- 0..9, do: rank(Map.get(guild.ranks, i)))

  @doc "The holomark as the packet writes it (ramps are not stored; zero)."
  @spec standard(map()) :: map()
  def standard(%{standard: %{background: bg, foreground: fg, scan_lines: sl}}) do
    %{
      background: %{id: bg, ramps: [0, 0, 0]},
      foreground: %{id: fg, ramps: [0, 0, 0]},
      scan_lines: %{id: sl, ramps: [0, 0, 0]}
    }
  end

  @doc "A member as the roster lists them."
  @spec member(map(), map(), MapSet.t(), integer(), DateTime.t()) :: map()
  def member(%{members: members}, chars, online, cid, now) do
    m = Map.fetch!(members, cid)
    c = Map.get(chars, cid, %{})

    %{
      identity: {BezgelorWorld.Social.realm_id(), cid},
      rank: m.rank,
      name: Map.get(c, :name, "Unknown"),
      sex: Map.get(c, :sex, 0),
      class: Map.get(c, :class, 1),
      path: Map.get(c, :path, 0),
      level: Map.get(c, :level, 1),
      last_logout_days: if(MapSet.member?(online, cid), do: 0.0, else: Rules.days_offline(Map.get(c, :last_online), now)),
      pvp: {0, 0, 0},
      note: m.note,
      recruitment: Map.get(m, :recruitment, 0),
      plot: Map.get(m, :plot, -1)
    }
  end

  @doc "All members, leader first then by rank and name."
  @spec members(map(), map(), MapSet.t(), DateTime.t()) :: [map()]
  def members(guild, chars, online, now) do
    guild.members
    |> Map.keys()
    |> Enum.map(&member(guild, chars, online, &1, now))
    |> Enum.sort_by(&{&1.rank, String.downcase(&1.name)})
  end

  @doc "Today's withdrawals of a member as the packet writes them (zero after the day changed)."
  @spec withdraw_info(map(), integer(), DateTime.t()) :: map()
  def withdraw_info(guild, cid, now) do
    today = Rules.bank_day(now)

    case get_in(guild, [:members, cid, :withdraw]) do
      %{day: ^today} = w -> %{money: w.money, tabs: w.tabs, repair: w.repair}
      _ -> %{money: 0, tabs: [], repair: 0}
    end
  end

  @doc "The online members' count."
  def online_count(guild, online), do: Enum.count(guild.members, fn {cid, _} -> MapSet.member?(online, cid) end)

  @doc "Guild data for ServerGuildInit / ServerGuildJoin."
  @spec guild_data(map(), map(), MapSet.t(), DateTime.t()) :: map()
  def guild_data(guild, _chars, online, now) do
    %{
      id: guild.id,
      name: guild.name,
      flags: guild.flags,
      type: guild.type,
      ranks: ranks(guild),
      standard: standard(guild),
      member_count: map_size(guild.members),
      online_count: online_count(guild, online),
      influence: guild.influence,
      bonus_influence: Rules.influence_left(guild, now),
      money: guild.money,
      war_coins: guild.war_coins,
      bank_tab_count: Rules.bank_tab_count(guild.perks) |> bank_tab_count(guild),
      bank_tab_names: guild.bank_tab_names,
      unlocked_perks: Map.keys(guild.perks),
      active_perks: active_perks(guild, now),
      motd: guild.motd,
      info: guild.info,
      queue_state: 0,
      pvp: guild.pvp,
      created_days_ago: -(DateTime.diff(now, guild.created_at, :second) / 86_400)
    }
  end

  # Only guilds have bank tabs (and war parties, whose bank this port doesn't open).
  defp bank_tab_count(n, %{type: type}) when type in [1, 3], do: n
  defp bank_tab_count(_n, _guild), do: 0

  @doc "How many bank tabs a guild has."
  def bank_tabs(%{type: type, perks: perks}) when type in [1, 3], do: Rules.bank_tab_count(perks)
  def bank_tabs(_guild), do: 0

  @doc "The perks currently active with the days they have left."
  @spec active_perks(map(), DateTime.t()) :: [{integer(), float()}]
  def active_perks(guild, now) do
    for {id, until} <- guild.perks,
        until != nil,
        DateTime.compare(until, now) == :gt,
        do: {id, DateTime.diff(until, now, :second) / 86_400}
  end

  @doc "The guild as the recruitment list shows it."
  @spec recruit_info(map(), map()) :: map()
  def recruit_info(guild, chars) do
    %{
      id: guild.id,
      name: guild.name,
      leader: get_in(chars, [guild.leader_id, :name]) || "",
      member_count: map_size(guild.members),
      perk_count: map_size(guild.perks),
      classification: guild.classification,
      recruiters: []
    }
  end

  @doc "Is this guild a place players may recruit for (guilds that turned recruiting on)?"
  def recruiting?(%{flags: flags}), do: Bitwise.band(flags, Types.flag(:recruiting)) != 0

  @doc "A log row as the event entry the packet writes."
  @spec event_entry(map(), DateTime.t()) :: map()
  def event_entry(row, now) do
    %{
      id: row.id,
      type: row.type,
      character_id: row.character_id,
      item_id: row.item_id,
      amount: row.amount,
      extra: row.extra,
      days_ago: max(DateTime.diff(now, row.at, :second), 0) / 86_400
    }
  end
end
