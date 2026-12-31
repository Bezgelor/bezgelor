defmodule BezgelorWorld.Quest.ItemRewards do
  @moduledoc """
  Quest items, as NexusForever's QuestManager does them, through the inventory
  port (`BezgelorWorld.Inventory`):

    * `:item` - a Quest2Reward of type Item: `Inventory.ItemCreate(Inventory, id, count)`
    * `:push_item` - Quest2 pushed items on accept: the same
    * `:take_item` - pushed items (and CollectItem items) reclaimed on completion:
    `Inventory.ItemDelete(id, count)`. At a turn-in, what the bags do not hold of a crafting
    material is taken from the supply satchel (an abandon takes nothing from the satchel)
    * `:hand_in_item` - the items a work order asked for: all `count` from the bags, or the turn-in is
      undone (they may leave the bags while it runs)
    * `:return_item` - a starter item an abandoned quest gives back (`Quest.StarterItems`): given
      only when the player doesn't hold it, mailed when the bags are full, so it is never lost
    * `:supply_item` - a quest-gated item nothing else supplies, given on accept
    only when the player doesn't have it already (a design, docs/design/designed-values.md, Quests)
  * `:quest_drop` - a quest item a kill dropped (`Zone.PlayerQuests.quest_drops/2`),
    reason Loot

  Returns the packets to send the player (ServerItemAdd / ServerItemStackCountUpdate /
  ServerItemDelete, reason Quest). A full inventory sends ServerItemError
  ItemInventoryFull (NexusForever GenericError) and changes nothing, except for
  `:item` rewards, which are mailed to the player instead so a reward is never
  lost (designed: docs/design/designed-values.md, "Mail").
  """

  require Logger

  alias BezgelorProtocol.Packets.World.ServerItemError
  alias BezgelorWorld.{Inventory, SupplySatchel}

  @type kind ::
          :item
          | :push_item
          | :take_item
          | :hand_in_item
          | :quest_drop
          | :supply_item
          | :return_item

  @doc "`attrs` are the stored fields of a copy with a level of its own (`BezgelorData.ScaledItems`), of an `:item` or `:event_item` only."
  @spec handle(kind(), integer() | nil, non_neg_integer(), non_neg_integer(), map()) :: [struct()]
  def handle(kind, character_id, item_id, count, attrs \\ %{})
  def handle(_kind, nil, _item_id, _count, _attrs), do: []
  def handle(_kind, _character_id, _item_id, count, _attrs) when count < 1, do: []

  # A supplied quest item is given once: the player keeps the one they have.
  def handle(:supply_item, character_id, item_id, count, _attrs) do
    if Inventory.item_count(Inventory.load(character_id), item_id) > 0 do
      []
    else
      handle(:push_item, character_id, item_id, count)
    end
  end

  def handle(:return_item, character_id, item_id, count, _attrs) do
    if Inventory.item_count(Inventory.load(character_id), item_id) > 0,
      do: [],
      else: handle(:item, character_id, item_id, count)
  end

  def handle(:hand_in_item, character_id, item_id, count, _attrs) do
    model = Inventory.load(character_id)

    with true <- Inventory.item_count(model, item_id) >= count,
         {:ok, packets} <-
           model
           |> Inventory.remove_count(item_id, count, :quest)
           |> Inventory.commit(check_stack_changes: true) do
      packets
    else
      reason ->
        Logger.warning(
          "[Quest] hand-in item #{item_id} x#{count} not in the bags: #{inspect(reason)}"
        )

        # The whole turn-in is undone (Zone.PlayerQuests.atomically/3).
        if Process.get(:quest_tx), do: raise("hand-in item #{item_id} x#{count} not in the bags")
        []
    end
  end

  def handle(kind, character_id, item_id, count, attrs) do
    model = Inventory.load(character_id)
    turn_in? = Process.get(:quest_turn_in) == true

    result =
      case kind do
        :take_item ->
          {:ok, Inventory.remove_count(model, item_id, count, :quest)}

        # (the client's loot chat has a line for these)
        kind when kind in [:quest_drop, :event_item] ->
          Inventory.create(model, item_id, count, :loot, attrs: attrs)

        _ ->
          Inventory.create(model, item_id, count, :quest, attrs: attrs)
      end

    # What a turn-in takes and the bags do not hold comes from the supply satchel, where
    # CollectItem objectives count it. Read the bag count before the take.
    short =
      if kind == :take_item and turn_in?,
        do: count - Inventory.item_count(Inventory.load(character_id), item_id),
        else: 0

    with {:ok, model} <- result,
         {:ok, packets} <- Inventory.commit(model) do
      packets ++ take_from_satchel(character_id, item_id, short)
    else
      {:error, :item_inventory_full} when kind == :item and turn_in? ->
        raise "reward item #{item_id} x#{count} does not fit the bags"

      {:error, :item_inventory_full} when kind in [:item, :event_item] ->
        Logger.info("[Quest] reward item #{item_id} x#{count}: inventory full, mailing it")
        mail_reward(character_id, item_id, count, attrs)

      {:error, :item_inventory_full} ->
        Logger.info("[Quest] #{kind} item #{item_id} x#{count}: inventory full")
        [%ServerItemError{error_code: :item_inventory_full}]

      {:error, reason} ->
        Logger.warning("[Quest] #{kind} item #{item_id} x#{count} failed: #{inspect(reason)}")
        []
    end
  rescue
    error ->
      Logger.warning("[Quest] #{kind} item #{item_id} x#{count} failed: #{Exception.message(error)}")
      # Inside a turn-in the whole turn-in is undone (Zone.PlayerQuests.complete/5).
      if Process.get(:quest_tx), do: reraise(error, __STACKTRACE__)
      []
  end

  # Takes up to `count` of a crafting material from the supply satchel (nothing for other items).
  # Inside a turn-in's transaction, so a rollback puts it back.
  defp take_from_satchel(_character_id, _item_id, count) when count < 1, do: []

  defp take_from_satchel(character_id, item_id, count) do
    case SupplySatchel.material_id(item_id) do
      nil ->
        []

      material_id ->
        transaction =
          if BezgelorDb.Repo.in_transaction?(),
            do: &BezgelorDb.Repo.transaction/1,
            else: &BezgelorDb.WriteBehind.transaction(character_id, &1)

        taken =
          transaction.(fn ->
            BezgelorDb.Tradeskills.lock_character!(character_id)
            satchel = SupplySatchel.load(character_id)

            case min(count, SupplySatchel.count(satchel, item_id)) do
              0 ->
                []

              n ->
                {:ok, left} = SupplySatchel.take(satchel, material_id, n)
                BezgelorWorld.EconomyEvents.items(character_id, [{item_id, -n}], :quest)
                SupplySatchel.save(character_id, satchel, left)
            end
          end)

        case taken do
          {:ok, packets} -> packets
          # Undoes a turn-in (`handle/4`).
          {:error, reason} -> raise "item #{item_id} x#{count} not taken from the satchel: #{inspect(reason)}"
        end
    end
  end

  # A reward that doesn't fit the bags arrives by mail instead.
  defp mail_reward(character_id, item_id, count, attrs) do
    case BezgelorWorld.Mail.send_system(character_id,
           sender: {:name, "Quest Rewards"},
           subject: "Your quest reward",
           message: "Your bags were full, so your reward was sent to you by mail.",
           items: [Map.merge(attrs, %{item_id: item_id, quantity: count})],
           source: "quest_overflow"
         ) do
      {:ok, _mail} ->
        []

      {:error, reason} ->
        Logger.warning(
          "[Quest] reward item #{item_id} x#{count} for character #{character_id} couldn't be mailed: #{inspect(reason)}"
        )
        [%ServerItemError{error_code: :item_inventory_full}]
    end
  end
end
