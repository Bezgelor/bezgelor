defmodule BezgelorWorld.Handler.TradeskillHandler.Macros do
  @moduledoc false

  defmacro message(name, opcode) do
    quote do
      defmodule unquote(name) do
        @moduledoc false
        @behaviour BezgelorProtocol.Handler

        @impl true
        def handle(payload, state),
          do: BezgelorWorld.Handler.TradeskillHandler.handle(unquote(opcode), payload, state)
      end
    end
  end
end

defmodule BezgelorWorld.Handler.TradeskillHandler do
  @moduledoc """
  The client's tradeskill, crafting and supply satchel messages (none handled
  by NexusForever except the satchel moves). Each is parsed by
  `Packets.World.ClientTradeskills`, checked for a player in the world, and
  run in the player's connection process (so one player's crafts are
  serial):

  - learning at a trainer: `BezgelorWorld.Tradeskills.learn/3`;
  - crafting: `BezgelorWorld.Crafting` (auto-craft, start, additive,
    complete, abandon);
  - the supply satchel: `BezgelorWorld.SupplySatchel.Moves`;
  - salvage and loot bags (ClientItemUseLootBag): `BezgelorWorld.Crafting.Salvage.use_item/2`;
  - talents (ClientTradeskillPickTalent / ResetTalents):
    `BezgelorWorld.Tradeskills.pick_talent/4`, `reset_talents/2`.
  """

  import BezgelorWorld.Handler.TradeskillHandler.Macros

  alias BezgelorProtocol.Packets.World.Chat.ServerChat
  alias BezgelorProtocol.Packets.World.{ClientTradeskills, ServerItemError}
  alias BezgelorWorld.{Crafting, Housing, Runecrafting, Tradeskills}
  alias BezgelorWorld.Bank.Access
  alias BezgelorWorld.Crafting.{LootBags, QuestMaterials, Salvage}
  alias BezgelorWorld.Handler.InventoryHandler
  alias BezgelorWorld.SupplySatchel.Moves

  require Logger

  message(Learn, :client_tradeskill_learn)
  message(PickTalent, :client_tradeskill_pick_talent)
  message(ResetTalents, :client_tradeskill_reset_talents)
  message(AutoCraft, :client_crafting_craft_item_auto_craft)
  message(CraftItem, :client_crafting_craft_item)
  message(Additive, :client_crafting_additive)
  message(SimpleCraft, :client_crafting_simple_craft)
  message(ComplexCraft, :client_crafting_complex_craft)
  message(Abandon, :client_crafting_abandon)
  message(RuneInstall, :client_crafting_rune_install)
  message(RuneSlotClear, :client_crafting_rune_slot_clear)
  message(RuneSlotAdd, :client_crafting_rune_slot_add)
  message(RuneSlotReroll, :client_crafting_rune_slot_reroll)
  message(MoveToSatchel, :client_item_move_to_supply_satchel)
  message(MoveFromSatchel, :client_item_move_from_supply_satchel)
  message(UseLootBag, :client_item_use_loot_bag)

  @doc "Every opcode this handler serves, with its module (for HandlerRegistration)."
  def registrations do
    [
      {:client_tradeskill_learn, Learn},
      {:client_tradeskill_pick_talent, PickTalent},
      {:client_tradeskill_reset_talents, ResetTalents},
      {:client_crafting_craft_item_auto_craft, AutoCraft},
      {:client_crafting_craft_item, CraftItem},
      {:client_crafting_additive, Additive},
      {:client_crafting_simple_craft, SimpleCraft},
      {:client_crafting_complex_craft, ComplexCraft},
      {:client_crafting_abandon, Abandon},
      {:client_crafting_rune_install, RuneInstall},
      {:client_crafting_rune_slot_clear, RuneSlotClear},
      {:client_crafting_rune_slot_add, RuneSlotAdd},
      {:client_crafting_rune_slot_reroll, RuneSlotReroll},
      {:client_item_move_to_supply_satchel, MoveToSatchel},
      {:client_item_move_from_supply_satchel, MoveFromSatchel},
      {:client_item_use_loot_bag, UseLootBag}
    ]
  end

  @doc false
  def handle(opcode, payload, state) do
    with {:ok, message} <- ClientTradeskills.read(opcode, payload),
         %{id: cid} = stored when is_integer(cid) <- state.session_data[:character],
         true <- state.session_data[:entity_guid] != nil do
      # The session's character may be a schema struct: a plain map for the rest.
      character = %{id: cid, name: Map.get(stored, :name), level: Map.get(stored, :level, 1)}
      Logger.metadata(character_id: cid, character: character.name)
      Logger.debug("[Tradeskill] #{opcode} from #{character.name}: #{inspect(message, limit: 12)}")
      ctx = %{character: character, session: state.session_data}
      ctx |> run(opcode, message) |> reply(state)
    else
      {:error, reason} ->
        Logger.warning("[Tradeskill] could not read #{opcode}: #{inspect(reason)}")
        {:ok, state}

      _ ->
        Logger.warning("[Tradeskill] #{opcode} outside the world")
        {:ok, state}
    end
  end

  @doc false
  def run(ctx, :client_tradeskill_learn, %{learn: learn, drop: drop}) do
    case Tradeskills.learn(ctx.character, learn, drop) do
      {:ok, _} = ok ->
        BezgelorWorld.Tradeskills.QuestHooks.learned(ctx.session)
        tradeskills_changed(ctx.session)
        ok

      # Said out loud: the trainer's window shows nothing for a refusal
      {:error, :level_too_low} ->
        level = BezgelorWorld.Tradeskills.Rules.learn_level()
        {:ok, [BezgelorProtocol.Packets.World.Chat.ServerChat.system("You can learn tradeskills from level #{level}.")]}

      error ->
        error
    end
  end

  def run(ctx, :client_tradeskill_pick_talent, %{tradeskill_id: ts, tier: tier, bonus_id: bonus}),
    do: Tradeskills.pick_talent(ctx.character, ts, tier, bonus)

  def run(ctx, :client_tradeskill_reset_talents, %{tradeskill_id: ts}),
    do: Tradeskills.reset_talents(ctx.character, ts)

  def run(ctx, :client_crafting_craft_item_auto_craft, message),
    do: ctx |> Crafting.auto_craft(message) |> or_fail_work_order(ctx, message)

  def run(ctx, :client_crafting_craft_item, message),
    do: ctx |> Crafting.start(message) |> or_refuse_start(ctx)

  def run(ctx, :client_crafting_additive, message), do: Crafting.add_additive(ctx, message)
  def run(ctx, :client_crafting_simple_craft, message), do: ctx |> Crafting.complete(:grid, station(message)) |> or_fail(ctx, message)
  def run(ctx, :client_crafting_complex_craft, message), do: ctx |> Crafting.complete(:circuit, station(message)) |> or_fail(ctx, message)
  def run(ctx, :client_crafting_abandon, _message), do: Crafting.abandon(ctx)
  def run(ctx, :client_crafting_rune_install, message), do: ctx |> Runecrafting.install(message) |> rune_reply(ctx)
  def run(ctx, :client_crafting_rune_slot_clear, message), do: ctx |> Runecrafting.clear(message) |> rune_reply(ctx)
  def run(ctx, :client_crafting_rune_slot_add, message), do: ctx |> Runecrafting.add_slot(message) |> rune_reply(ctx)
  def run(ctx, :client_crafting_rune_slot_reroll, message), do: ctx |> Runecrafting.reroll(message) |> rune_reply(ctx)

  def run(ctx, :client_item_move_to_supply_satchel, message) do
    case Access.check_item(ctx.session, ctx.character.id, message.item_guid) do
      :ok ->
        Moves.to_satchel(ctx.character, message)

      {:error, reason} ->
        {:ok, [%ServerItemError{item_guid: message.item_guid, error_code: reason}]}
    end
  end

  def run(ctx, :client_item_move_from_supply_satchel, message), do: Moves.from_satchel(ctx.character, message)

  def run(ctx, :client_item_use_loot_bag, message),
    do: ctx.character |> Salvage.use_item(message) |> loot_bag_result(ctx, message)

  @doc false
  # The answer to ClientItemUseLootBag from what `Salvage.use_item/2` returned.
  def loot_bag_result({:ok, packets, yield}, ctx, _message) do
    # The bags changed: a quest collecting what the salvage gave (or the item it took) recounts
    BezgelorWorld.Tradeskills.QuestHooks.items_changed(ctx.session)
    {:ok, packets ++ crate_decor(ctx, yield)}
  end

  # No room for what the salvage gives: the client's own "inventory full" message (as for a loot or
  # mail reward), not silence. Without it the item seems to go and comes back with nothing
  # (owner's retest 2026-11-30: 'the item is salvaged but just returns to the inventory').
  def loot_bag_result({:error, :item_inventory_full}, _ctx, message),
    do: {:ok, [%ServerItemError{item_guid: Map.get(message, :item_guid, 0), error_code: :item_inventory_full}]}

  # A currency the wallet can't hold in full: the client has no message of its own for it.
  def loot_bag_result({:error, :currency_full}, _ctx, _message) do
    text = "You can't hold that much more of this currency. The item is still in your inventory."
    {:ok, [BezgelorProtocol.Packets.World.Chat.ServerChat.system(text)]}
  end

  # The client's Salvage icon is grey for the login decor (seen in game). A request that comes all the same
  # is told in the chat, as the client has no error for it.
  def loot_bag_result({:error, :multi_claim}, _ctx, _message),
    do: {:ok, [ServerChat.system("Items from a Multi-Claim account item can't be salvaged.")]}

  def loot_bag_result({:error, _} = error, _ctx, _message), do: error

  # The Promotional Pack's own decor goes straight to the crate ("sent to your Crate", as seen in the recording);
  # decor from any other bag stays in the bags. `Housing.add_item_to_crate/2` refuses it for a character with
  # no residence yet (below the housing level), with the crate full (the owned-decor limit) or for an unknown
  # decor: the item then stays in the bags and the player can add it later.
  defp crate_decor(ctx, yield) do
    for {item_id, _} <- yield,
        LootBags.pack_decor?(item_id),
        item =
          ctx.character.id
          |> BezgelorWorld.Inventory.load()
          |> BezgelorWorld.Inventory.items()
          |> Enum.find(&(&1.item_id == item_id)),
        packet <- crate_packets(ctx, item) do
      packet
    end
  end

  # A refused crate gives the item back: the client is told of the delete and of the item it gets back
  # (it may have a new guid), so it can still use it.
  defp crate_packets(ctx, item) do
    case Housing.add_item_to_crate_packets(%{character: ctx.character}, item.id) do
      {:ok, packets} -> packets
      {:error, _reason, packets} -> packets
      {:error, _reason} -> []
    end
  end

  # A refused completion still ends the client's craft (its window waits for
  # ServerCraftingFinish): a fail with no item and no XP; a grid craft paid for
  # at its start is kept and handed back (`Crafting.refused_completion/3`, designed).
  defp or_fail({:ok, _} = ok, _ctx, _message), do: ok

  defp or_fail({:error, reason}, ctx, message),
    do: {:ok, Crafting.refused_completion(ctx.character.id, message.schematic_id, reason)}

  # A refused work order (an auto-craft or rune craft, whose bar filled) ends the client's craft too
  # (reports 2463, 2462); any other schematic here is the start of a circuit craft.
  defp or_fail_work_order({:error, reason} = error, ctx, %{schematic_id: schematic_id}) do
    if Crafting.work_order?(schematic_id),
      do: {:ok, Crafting.refused_auto_craft(schematic_id, reason)},
      else: or_refuse_start(error, ctx)
  end

  defp or_fail_work_order(ok, _ctx, _message), do: ok

  # A refused start gives the client the craft the server has, or none, and says why
  # (`Crafting.refused_start/2`).
  defp or_refuse_start({:error, reason}, ctx),
    do: {:ok, Crafting.refused_start(ctx.character.id, reason)}

  defp or_refuse_start(ok, _ctx), do: ok

  # Rune messages answer with ServerTradeskillSigilResult (the refusal's reason, or Success after the
  # item's new state); a changed equipped item changes the character's properties.
  defp rune_reply({:ok, packets, equipped?}, ctx) do
    if equipped?, do: refresh_equipment(ctx.session)
    {:ok, packets}
  end

  defp rune_reply({:error, reason}, _ctx), do: {:ok, Runecrafting.refusal(reason)}

  defp refresh_equipment(session) do
    with world_id when not is_nil(world_id) <- session[:world_id],
         guid when not is_nil(guid) <- session[:entity_guid] do
      BezgelorWorld.Zone.Instance.refresh_equipment({world_id, session[:instance_id] || 1}, guid)
    end
  end

  # A newly learned or dropped tradeskill changes the harvesting abilities the zone keeps for the player.
  defp tradeskills_changed(session) do
    with world_id when not is_nil(world_id) <- session[:world_id],
         guid when not is_nil(guid) <- session[:entity_guid] do
      BezgelorWorld.Zone.Instance.tradeskills_changed({world_id, session[:instance_id] || 1}, guid)
    end
  end

  # A station unit id of 0 means "the one the craft started at".
  defp station(%{station_unit_id: 0} = m), do: %{m | station_unit_id: nil}
  defp station(m), do: m

  defp reply({:ok, []}, state), do: {:ok, state}

  defp reply({:ok, packets}, state) do
    # The character has now read the warning about the materials of Basic Rune Crafting: once per session.
    state =
      if Enum.any?(packets, &QuestMaterials.warning?/1),
        do: put_in(state.session_data[:quest_materials_warned], state.session_data.character.id),
        else: state

    {:reply_multi_world_encrypted, Enum.map(packets, &Housing.encode/1), state}
  end

  defp reply({:error, :not_openable}, state) do
    text = "Opening this item isn't enabled on this server. It's still in your inventory."
    reply({:ok, [BezgelorProtocol.Packets.World.Chat.ServerChat.system(text)]}, state)
  end

  # A salvage or a satchel move.
  defp reply({:error, :timeout}, state), do: reply({:ok, [InventoryHandler.still_saving()]}, state)

  defp reply({:error, _reason}, state), do: {:ok, state}
end
