defmodule BezgelorWorld.Account.Rewards do
  @moduledoc """
  Reward properties (NexusForever `RewardPropertyManager`): the account's
  premium-system limits and rates (costume slots, bank slots, rested XP rates,
  trading and auction access, ...), sent to the client as ServerPremiumRewards
  (`ServerRewardPropertySet`) when the player enters the world.

  They come from RewardPropertyPremiumModifier.tbl: the Hybrid premium system's
  rows for the account's tier plus the lower tiers' rows that fall through
  (flag 1). A row's value is a fixed number from the table (float for additive
  and multiplicative properties, integer for discrete ones), or, when the row
  names an entitlement, that entitlement's count (the account's and the
  character's together; 0 for a disabled entitlement). The rows of one property
  and data value add up: **CostumeSlots is the base 4 plus both counts of the
  CostumeSlots entitlement (3)**. A property the client multiplies by starts at 1.0 (`@base`): the
  challenge track points, whose row is the Signature bonus alone.

  Pure: callers supply the entitlement counts.
  """

  import Bitwise

  alias BezgelorData.Store
  alias BezgelorProtocol.Packets.World.ServerRewardPropertySet
  alias BezgelorProtocol.Packets.World.ServerRewardPropertySet.RewardProperty

  # PremiumSystem.Hybrid
  @hybrid 1
  # RewardPropertyPremiumModiferFlags.FallThrough
  @fall_through 1
  # EntitlementFlags
  @disabled 2

  # RewardPropertyType
  @costume_slots 11
  @reward_track_points 4
  # RewardTrackType: the property's data
  @challenge_track 3
  # The client multiplies by the whole value and takes 1.0 when it was sent none (WildStar64.exe 0x1403ac060); the
  # table's row is the Signature quarter alone.
  @base %{{@reward_track_points, @challenge_track} => 1.0}

  @typedoc "Counts by entitlement id: `%{account: %{id => count}, character: %{id => count}}`"
  @type entitlements :: %{account: map(), character: map()}

  @doc "RewardPropertyType.CostumeSlots."
  def costume_slots_property, do: @costume_slots

  @doc "Base costume slots when the client table is missing (NexusForever's fallback)."
  def default_costume_slots, do: 4

  @doc """
  The reward properties for an account `tier` (0 Basic, 1 Signature) with these
  entitlement counts: `%{{property_id, data} => {value_type, value}}`.
  """
  @spec values(non_neg_integer(), entitlements()) :: %{{non_neg_integer(), non_neg_integer()} => {0..2, number()}}
  def values(tier, entitlements) do
    tier
    |> modifiers()
    |> Enum.reduce(%{}, fn modifier, acc ->
      property_id = modifier.rewardPropertyId
      type = value_type(property_id)
      value = modifier_value(modifier, type, entitlements)
      key = {property_id, modifier.rewardPropertyData}

      Map.update(acc, key, {type, Map.get(@base, key, 0) + value}, fn {t, v} -> {t, v + value} end)
    end)
  end

  @doc "The packet carrying all properties (or only those whose rows use one of `entitlement_ids`)."
  @spec packet(non_neg_integer(), entitlements(), keyword()) :: ServerRewardPropertySet.t()
  def packet(tier, entitlements, opts \\ []) do
    only = Keyword.get(opts, :only_entitlements)
    values = values(tier, entitlements)

    keep =
      case only do
        nil ->
          nil

        ids ->
          tier
          |> modifiers()
          |> Enum.filter(&(&1.entitlementIdModifierCount in ids))
          |> MapSet.new(&{&1.rewardPropertyId, &1.rewardPropertyData})
      end

    properties =
      for {{id, data}, {type, value}} <- Enum.sort(values),
          keep == nil or MapSet.member?(keep, {id, data}),
          do: %RewardProperty{id: id, data: data, type: type, value: value}

    %ServerRewardPropertySet{properties: properties}
  end

  @doc "A property's value (data 0), or `default` when the account has no such property."
  @spec value(non_neg_integer(), entitlements(), non_neg_integer(), number()) :: number()
  def value(tier, entitlements, property_id, default) do
    case Map.get(values(tier, entitlements), {property_id, 0}) do
      {_type, value} -> value
      nil -> default
    end
  end

  @doc """
  The reward track points of challenge medals worth `points` for an account `tier`: a quarter more for Signature, as the
  client's banner counts them (`GetRewardTrackInfo`, WildStar64.exe 0x140711220).
  """
  @spec challenge_track_points(non_neg_integer(), pos_integer()) :: pos_integer()
  def challenge_track_points(tier, points) do
    case values(tier, %{account: %{}, character: %{}}) do
      %{{@reward_track_points, @challenge_track} => {_type, multiplier}} ->
        trunc(points * multiplier)

      _ ->
        points
    end
  end

  @doc "How many costumes a character can have: the CostumeSlots property (12 at most, the client's array)."
  @spec costume_cap(non_neg_integer(), entitlements()) :: 0..12
  def costume_cap(tier, entitlements) do
    tier
    |> value(entitlements, @costume_slots, default_costume_slots())
    |> trunc()
    |> min(12)
    |> max(0)
  end

  @doc "Entitlement ids some reward property depends on for this tier."
  @spec dependent_entitlements(non_neg_integer()) :: [non_neg_integer()]
  def dependent_entitlements(tier) do
    tier |> modifiers() |> Enum.map(& &1.entitlementIdModifierCount) |> Enum.reject(&(&1 == 0)) |> Enum.uniq()
  end

  # -- table ----------------------------------------------------------------------

  # NexusForever AssetManager.CacheRewardPropertiesByTier: the tier's rows and
  # the lower tiers' fall-through rows.
  defp modifiers(tier) do
    :reward_property_premium_modifiers
    |> Store.list()
    |> Enum.filter(fn m ->
      m.premiumSystemEnum == @hybrid and
        (m.tier == tier or (m.tier < tier and (Map.get(m, :flags, 0) &&& @fall_through) != 0))
    end)
    |> Enum.sort_by(& &1.id)
  end

  defp value_type(property_id) do
    case Store.get(:reward_properties, property_id) do
      {:ok, %{rewardModifierValueTypeEnum: type}} -> type
      _ -> 1
    end
  end

  defp modifier_value(%{entitlementIdModifierCount: id}, _type, entitlements) when id != 0 do
    case Store.get_entitlement(id) do
      {:ok, %{flags: flags, maxCount: max}} ->
        if (flags &&& @disabled) != 0 do
          0
        else
          min(Map.get(entitlements.account, id, 0) + Map.get(entitlements.character, id, 0), max)
        end

      :error ->
        0
    end
  end

  defp modifier_value(modifier, 1, _entitlements), do: modifier.modifierValueInt
  defp modifier_value(modifier, _float_type, _entitlements), do: modifier.modifierValueFloat
end
