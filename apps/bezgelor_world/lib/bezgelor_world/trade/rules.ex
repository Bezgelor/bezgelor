defmodule BezgelorWorld.Trade.Rules do
  @moduledoc """
  What a player-to-player trade allows. The client fixes two limits in its
  trade window (`Trading.lua`: `knMaxTradeItems` 8 and `knMaxCopperTrade`
  2147483648); everything else here is designed and recorded in
  `docs/design/designed-values.md` (area "Trade"), tunable under
  `config :bezgelor_world, :trade`.

  Items that can't be traded:

    * **soulbound** - the item row is `bound`, or its Item2 `bind_flags` has a
      bit of the bind-on-pickup mask (default `0x08`: the PvP and boss gear
      carries it, the bind-on-equip gear `0x10` doesn't). Bind-on-equip items
      trade until they are equipped, which binds them.
    * **quest items** - the item is pushed by a quest or collected by a
      CollectItem objective (Quest2 `pushed_itemId*`, QuestObjective type 4):
      the quest needs them from this character. Ordinary goods a quest merely
      asks for (crafted gear, ore, medishots, decor) trade like any other
      (`quest_items/0`).
    * an item the client tables don't know.
  """

  alias BezgelorData.Store

  # QuestObjectiveType CollectItem.
  @collect_item 4
  # Item2Family "Quest Item".
  @quest_item_family 24
  @pushed_item_keys ~w(pushed_itemId0 pushed_itemId01 pushed_itemId02 pushed_itemId03 pushed_itemId04 pushed_itemId05)a

  @defaults [
    max_items: 8,
    max_credits: 2_147_483_648,
    invite_range: 15.0,
    cancel_range: 25.0,
    invite_timeout_ms: 30_000,
    idle_timeout_ms: 600_000,
    probe_ms: 1_000,
    bop_mask: 0x08
  ]

  @doc "A trade setting (`config :bezgelor_world, :trade, key: value`)."
  @spec setting(atom()) :: term()
  def setting(key) do
    config = Application.get_env(:bezgelor_world, :trade, [])
    Keyword.get(config, key, Keyword.fetch!(@defaults, key))
  end

  @doc "Items per player in a trade (the client window has 8 slots)."
  def max_items, do: setting(:max_items)

  @doc "Credits per player in a trade (the client's `knMaxCopperTrade`)."
  def max_credits, do: setting(:max_credits)

  @doc """
  May this stored item be traded (to `partner_character_id`, when known)?
  `:ok`, or `{:error, reason}` with `reason` one of `:soulbound`,
  `:quest_item`, `:unknown_item`. A soulbound item looted in a group may go to
  the group members while its window is open (`Trade.GroupWindow`).
  """
  @spec tradable(map(), integer() | nil) :: :ok | {:error, :soulbound | :quest_item | :unknown_item}
  def tradable(%{item_id: item_id} = row, partner_character_id \\ nil) do
    case Store.get(:items, item_id) do
      {:ok, _item} ->
        cond do
          group_window?(row, partner_character_id) ->
            :ok

          soulbound?(item_id, Map.get(row, :bound) == true) -> {:error, :soulbound}
          quest_item?(item_id) -> {:error, :quest_item}
          true -> :ok
        end

      :error ->
        {:error, :unknown_item}
    end
  end

  @doc """
  Is an item soulbound: its row is `bound`, or its Item2 `bind_flags` carries the
  bind-on-pickup bit. Mail, the auction house and the guild bank refuse these
  too (the client does the same: Mail.lua and GuildBank.lua accept only items
  that are always or account tradeable); mail lets an account tradeable one
  (`account_tradeable?/1`) go to another character on the same account. An
  unknown item is not soulbound here.
  """
  @spec soulbound?(non_neg_integer(), boolean()) :: boolean()
  def soulbound?(item_id, bound \\ false) do
    bound == true or
      case Store.get(:items, item_id) do
        {:ok, item} -> Bitwise.band(Map.get(item, :bind_flags) || 0, setting(:bop_mask)) != 0
        :error -> false
      end
  end

  # The group loot window: the holder may give the item to a listed member, unless
  # it has bound since (equipped) or a quest needs it.
  defp group_window?(%{item_id: item_id} = row, partner_character_id) do
    Map.get(row, :bound) != true and not quest_item?(item_id) and
      BezgelorWorld.Trade.GroupWindow.allows?(Map.get(row, :id), Map.get(row, :character_id), partner_character_id)
  end

  # Item2 flags: account tradeable. The client's `Item:IsAccountTradeable()` (WildStar64.exe
  # 0x140419cb0) is true when the item's Item2 `flags` (record +0x14c, the field
  # `Item:IsAuctionable()` tests for 0xc0) has this bit, or the item's own flags byte has
  # AccountTradeable 0x40 (ServerItemFlags), which this server never sets.
  @account_tradeable 0x40000

  @doc """
  Is `item_id` account tradeable (Item2 `flags` bit 0x40000): soulbound, but free to move
  between the characters of one account? Mail.lua accepts these as attachments like any
  tradeable item; whether the recipient is on the sender's account is for the server
  (`BezgelorWorld.Mail.Rules.check_send/2`). An unknown item is not.
  """
  @spec account_tradeable?(non_neg_integer()) :: boolean()
  def account_tradeable?(item_id) do
    case Store.get(:items, item_id) do
      {:ok, item} -> Bitwise.band(Map.get(item, :flags) || 0, @account_tradeable) != 0
      :error -> false
    end
  end

  @doc "Does an Item2 row bind when picked up?"
  @spec bind_on_pickup?(map()) :: boolean()
  def bind_on_pickup?(item), do: Bitwise.band(Map.get(item, :bind_flags) || 0, setting(:bop_mask)) != 0

  @doc "Is `item_id` a quest's own item (`quest_items/0`)?"
  @spec quest_item?(non_neg_integer()) :: boolean()
  def quest_item?(item_id), do: MapSet.member?(quest_items(), item_id)

  @doc """
  Every quest item id (computed once from the quest tables): what a quest
  pushes, and what a CollectItem objective collects, unless that is ordinary
  goods, neither of the client's quest item family nor bound when picked up.
  """
  @spec quest_items() :: MapSet.t()
  def quest_items do
    case :persistent_term.get({__MODULE__, :quest_items}, nil) do
      nil ->
        set = build_quest_items()
        :persistent_term.put({__MODULE__, :quest_items}, set)
        set

      set ->
        set
    end
  end

  defp build_quest_items do
    pushed =
      for quest <- Store.list(:quests), key <- @pushed_item_keys, id = Map.get(quest, key, 0), id != 0, do: id

    collected =
      for objective <- Store.list(:quest_objectives),
          Map.get(objective, :type) == @collect_item,
          id = Map.get(objective, :data, 0),
          id != 0,
          not ordinary_goods?(id),
          do: id

    MapSet.new(pushed ++ collected)
  end

  # Crafting and gathering quests collect what anybody can make, find or buy.
  defp ordinary_goods?(item_id) do
    case Store.get(:items, item_id) do
      {:ok, item} -> Map.get(item, :family_id) != @quest_item_family and not bind_on_pickup?(item)
      :error -> false
    end
  end

  @doc "Horizontal-and-vertical distance between two positions, or nil when one is unknown."
  @spec distance({number(), number(), number()} | nil, {number(), number(), number()} | nil) :: float() | nil
  def distance({x1, y1, z1}, {x2, y2, z2}) do
    :math.sqrt(:math.pow(x1 - x2, 2) + :math.pow(y1 - y2, 2) + :math.pow(z1 - z2, 2))
  end

  def distance(_, _), do: nil
end
