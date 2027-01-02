defmodule BezgelorWorld.Guild.Rules do
  @moduledoc """
  Validation rules for guild text and numbers, as pure functions. The client
  checks the same things first (`GameLib.IsTextValid` with the UserText kinds
  GuildName, GuildRankName, GuildMemberNote, GuildMessageOfTheDay, GuildInfoMessage,
  GuildBankTabName) and the server must not trust it. NexusForever asks its
  text filter; we have no filter data, so the rules are the column sizes of
  NexusForever's tables and the Lua UI's limits plus a character set, all
  designed (docs/design/designed-values.md, area Guilds):

  | Text | Length | Characters |
  |---|---|---|
  | Guild, circle, ... name | 3-30 | letters, digits, space, `'` `-` `.`; no leading, trailing or double spaces |
  | Rank name | 1-16 | the same |
  | Bank tab name | 1-20 (the UI's `knMaxBankTabNameLength`) | the same |
  | Member note | 0-32 | printable |
  | Message of the day | 0-200 | printable |
  | Guild info | 0-400 | printable |
  | Recruitment description | 0-200 | printable |
  """

  alias BezgelorWorld.Guild.Types
  alias BezgelorWorld.Quest.HolidayDailies

  @name_range 3..30
  @rank_range 1..16
  @tab_range 1..20

  @doc "Is this a valid guild (circle, ...) name?"
  @spec valid_name?(term()) :: boolean()
  def valid_name?(name) when is_binary(name), do: name_text?(name, @name_range)
  def valid_name?(_), do: false

  @doc "Is this a valid rank name?"
  @spec valid_rank_name?(term()) :: boolean()
  def valid_rank_name?(name) when is_binary(name), do: name_text?(name, @rank_range)
  def valid_rank_name?(_), do: false

  @doc "Is this a valid bank tab name?"
  @spec valid_tab_name?(term()) :: boolean()
  def valid_tab_name?(name) when is_binary(name), do: name_text?(name, @tab_range)
  def valid_tab_name?(_), do: false

  @doc "Is this a valid member note (empty clears it)?"
  def valid_note?(text), do: free_text?(text, 32)

  @doc "Is this a valid message of the day (empty clears it)?"
  def valid_motd?(text), do: free_text?(text, 200)

  @doc "Is this a valid guild info message (empty clears it)?"
  def valid_info?(text), do: free_text?(text, 400)

  @doc "Is this a valid recruitment description (empty clears it)?"
  def valid_description?(text), do: free_text?(text, 200)

  # Letters (any script), digits, space and a few marks; trimmed, no runs of spaces.
  defp name_text?(name, range) do
    String.length(name) in range and name == String.trim(name) and
      not String.contains?(name, "  ") and
      String.match?(name, ~r/\A[\p{L}\p{N} '\-.]+\z/u)
  end

  defp free_text?(text, max) when is_binary(text),
    do: String.length(text) <= max and String.printable?(text) and not String.contains?(text, ["\n", "\r", "\t"])

  defp free_text?(_, _), do: false

  ## Holomark

  @doc """
  Is this holomark valid? Each part must exist in GuildStandardPart.tbl with
  the type of its slot (background 3, foreground 4, scan lines 5; NexusForever
  `GuildStandardPart.Validate`) and each dye ramp must be 0 or a DyeColorRamp row.
  """
  @spec valid_standard?(map() | nil) :: boolean()
  def valid_standard?(%{background: bg, foreground: fg, scan_lines: sl}) do
    part_ok?(bg, 3) and part_ok?(fg, 4) and part_ok?(sl, 5)
  end

  def valid_standard?(_), do: false

  defp part_ok?(%{id: id, ramps: ramps}, type) do
    case BezgelorData.Store.get_guild_standard_part(id) do
      {:ok, %{guildStandardPartTypeEnum: ^type}} ->
        Enum.all?(ramps, &(&1 == 0 or match?({:ok, _}, BezgelorData.Store.get_dye_color_ramp(&1))))

      _ ->
        false
    end
  end

  defp part_ok?(_, _), do: false

  ## Perks

  @doc """
  What stands between a guild and unlocking a perk, from GuildPerk.tbl: the
  influence cost, the perks it needs (`guildPerkIdRequired00-02`) and the
  achievement it needs (`achievementIdRequired`). Returns `:ok` or an error
  atom the caller turns into a GuildResult: `:does_not_exist`,
  `:already_unlocked`, `:requires_perk`, `:requires_achievement`,
  `:insufficient_influence`.
  """
  @spec check_purchase(integer(), %{optional(integer()) => any()}, MapSet.t() | list(), integer()) ::
          :ok | {:error, atom()}
  def check_purchase(perk_id, unlocked, completed_achievements, influence) do
    case BezgelorData.Store.get_guild_perk(perk_id) do
      :error ->
        {:error, :does_not_exist}

      {:ok, perk} ->
        required = for k <- [:guildPerkIdRequired00, :guildPerkIdRequired01, :guildPerkIdRequired02], (id = Map.get(perk, k, 0)) > 0, do: id
        achievement = Map.get(perk, :achievementIdRequired, 0)

        cond do
          Map.has_key?(unlocked, perk_id) -> {:error, :already_unlocked}
          not Enum.all?(required, &Map.has_key?(unlocked, &1)) -> {:error, :requires_perk}
          achievement > 0 and not Enum.member?(completed_achievements, achievement) -> {:error, :requires_achievement}
          influence < Map.get(perk, :purchaseInfluenceCost, 0) -> {:error, :insufficient_influence}
          true -> :ok
        end
    end
  end

  @doc "The bank tab perks: perk id by tab number 1..5 (`luaName` BankTab1..BankTab5, GuildPerk.tbl)."
  @spec tab_perks() :: %{integer() => integer()}
  def tab_perks, do: %{1 => 36, 2 => 3, 3 => 7, 4 => 8, 5 => 9}

  @doc "How many bank tabs a guild has with these perks unlocked (the tab perks are a chain: 36, 3, 7, 8, 9)."
  @spec bank_tab_count(%{optional(integer()) => any()}) :: 0..5
  def bank_tab_count(unlocked) do
    Enum.count(1..5, fn n -> Map.has_key?(unlocked, Map.fetch!(tab_perks(), n)) end)
  end

  # What an active perk lasts when its spell names no time (designed).
  @perk_days 1.0
  @ms_per_day 86_400_000

  @doc """
  How many days an activated perk lasts: the time of the spell it casts (`spell4IdActivate`). The
  enhancers have seven days there, as their descriptions say ("Lasts for 7 days", text 429431).
  """
  @spec perk_days(map()) :: float()
  def perk_days(perk) do
    times = for effect <- perk_effects(perk), do: Map.get(effect, :durationTime, 0)

    case Enum.max(times, fn -> 0 end) do
      0 -> @perk_days
      ms -> ms / @ms_per_day
    end
  end

  # GuildPerk 10, the Guild Influence Enhancer, and the property its spell (45838) raises.
  @influence_enhancer 10
  @influence_property 116

  @doc """
  The experience that counts for a guild's influence: what a member gained, and 8 % more while the Guild
  Influence Enhancer is active (the factor 1.08 of its spell's row).
  """
  @spec influence_experience(map(), non_neg_integer(), DateTime.t()) :: non_neg_integer()
  def influence_experience(perks, xp, now) do
    if perk_active?(perks, @influence_enhancer, now), do: round(xp * influence_factor()), else: xp
  end

  defp perk_active?(perks, id, now) do
    case perks do
      %{^id => %DateTime{} = until} -> DateTime.compare(until, now) == :gt
      _ -> false
    end
  end

  defp influence_factor do
    with {:ok, perk} <- BezgelorData.Store.get_guild_perk(@influence_enhancer),
         %{dataBits02: bits} <-
           Enum.find(perk_effects(perk), &(Map.get(&1, :dataBits00) == @influence_property)),
         <<factor::float-32>> <- <<bits::32>> do
      factor
    else
      _ -> 1.0
    end
  end

  defp perk_effects(perk),
    do: perk |> Map.get(:spell4IdActivate, 0) |> BezgelorData.Store.get_spell4_effects()

  ## Time

  @doc "The date a bank day belongs to (UTC): withdrawals count for it and restart on the next."
  @spec bank_day(DateTime.t()) :: Date.t()
  def bank_day(%DateTime{} = now), do: DateTime.to_date(now)

  @doc """
  The day earned influence counts for: the server's quest day, from one daily reset
  (`Quest.QuestLog.next_reset/2`, 10:00 UTC) to the next, named by the date it began.
  """
  @spec influence_day(DateTime.t()) :: Date.t()
  def influence_day(%DateTime{} = now), do: HolidayDailies.day(now)

  @doc """
  The influence a guild may still earn today: a new day (`influence_day/1`) starts with the whole
  allowance (`Types.daily_bonus/0`).
  """
  @spec influence_left(map(), DateTime.t()) :: non_neg_integer()
  def influence_left(guild, now) do
    if guild.bonus_day == influence_day(now), do: guild.bonus_influence, else: Types.daily_bonus()
  end

  @doc """
  Days offline for the roster: 0 when online (the UI tests `fLastOnline == 0`),
  otherwise positive and never less than a minute so it can't read as online.
  """
  @spec days_offline(DateTime.t() | nil, DateTime.t()) :: float()
  def days_offline(nil, _now), do: 1.0
  def days_offline(%DateTime{} = last, now), do: max(DateTime.diff(now, last, :second) / 86_400, 1 / 1440)
  def days_offline(%NaiveDateTime{} = last, now), do: days_offline(DateTime.from_naive!(last, "Etc/UTC"), now)
end
