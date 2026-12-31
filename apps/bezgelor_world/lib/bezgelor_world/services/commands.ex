defmodule BezgelorWorld.Services.Commands do
  @moduledoc """
  Chat commands for the everyday services (not in NexusForever). Run by
  `BezgelorWorld.Handler.ClientChatHandler` inside the player's connection, so
  the operations run directly on its state (`BezgelorWorld.Services`):

      /c bank                       the bank's capacity and bag slots
      /c bank buyslot               buy the next bank bag slot with credits
                                  (anyone; the stand-in for the store's BankSlots)
      /c bank slots <0-8>           (GM) set the bank bag slots bought
      /c bank give <itemId> [n]     (GM) put items into the bank
      /c durability                 the equipment's durability and the repair cost
      /c durability set <0-100>     (GM) set every equipped item's durability
      /c durability repair          (GM) repair everything for free
      /c bindpoint                  the bind point and the recall cooldown
      /c bindpoint set <id>         (GM) bind to a BindPoint.tbl row
      /c bindpoint clear            (GM) forget the bind point
      /c recall reset               (GM) end the recall cooldown

  Each returns `{packets, state}` for the chat handler: a System chat line and
  whatever the operation sent to the client.
  """

  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.Chat.ServerChat
  alias BezgelorWorld.Services

  @doc "Commands anyone may run (the others need the GM permission)."
  @spec public?(String.t(), [String.t()]) :: boolean()
  def public?("bank", ["buyslot"]), do: true
  def public?("bank", []), do: true
  def public?("durability", []), do: true
  def public?("bindpoint", []), do: true
  def public?(_category, _args), do: false

  @spec run(String.t(), [String.t()], map()) :: {[{atom(), binary()}], map()}
  def run(category, args, state) do
    case state.session_data[:character_id] do
      nil -> {system("No character."), state}
      character_id -> run(category, args, character_id, state)
    end
  end

  defp run("bank", [], cid, state) do
    b = Services.bank_state(cid)

    text =
      "Bank: #{length(b.items)}/#{b.capacity} slots used, #{b.bag_slots} bag slots " <>
        "(#{b.base_slots} free + #{b.bought} bought#{store_slots(b.account_slots)})" <>
        case b.next_price do
          :none -> "; every bag slot is open."
          price -> "; the next costs #{price} copper (/c bank buyslot)."
        end

    {system(text), state}
  end

  defp run("bank", ["buyslot"], cid, state) do
    exec(state, Services.buy_bank_slot_fun(cid), fn
      {:ok, r} ->
        "Bought bank bag slot #{r.bought} for #{r.price} copper. You now have #{r.bag_slots}."

      {:error, :maxed} ->
        "Every bank bag slot is open already. Nothing was charged."

      {:error, :not_enough_credits} ->
        "You can't afford the next bank bag slot."

      {:error, :timeout} ->
        "Your last changes are still being saved. Nothing was charged. Please try again."

      {:error, reason} ->
        "Could not buy a bank bag slot: #{reason}."
    end)
  end

  defp run("bank", ["slots", n], cid, state) do
    case Integer.parse(n) do
      {count, ""} when count in 0..8 ->
        exec(state, Services.set_bank_slots_fun(cid, count), fn
          {:ok, r} -> "Bank bag slots bought: #{r.bought} (#{r.bag_slots} in all)."
          {:error, reason} -> "Could not set the bank slots: #{reason}."
        end)

      _ ->
        {system("Usage: /c bank slots <0-8>"), state}
    end
  end

  defp run("bank", ["give", id | rest], cid, state) do
    with {item_id, ""} <- Integer.parse(id),
         {quantity, ""} when quantity > 0 <- Integer.parse(List.first(rest) || "1") do
      exec(state, Services.bank_grant_fun(cid, item_id, quantity), fn
        {:ok, r} -> "Put #{r.quantity} x item #{r.item_id} in the bank."
        {:error, :bank_full} -> "The bank is full."
        {:error, reason} -> "Could not put that in the bank: #{reason}."
      end)
    else
      _ -> {system("Usage: /c bank give <itemId> [quantity]"), state}
    end
  end

  defp run("bank", _args, _cid, state),
    do: {system("Usage: /c bank | buyslot | slots <0-8> | give <itemId> [quantity]"), state}

  defp run("durability", [], cid, state) do
    d = Services.durability_state(cid)

    lines =
      for i <- d.items,
          do: "item #{i.item_id} (slot #{i.slot}): #{i.percent}%, repair #{i.repair_cost} copper"

    text =
      case lines do
        [] -> "No equipment with durability."
        _ -> Enum.join(lines, " | ") <> " | Repair all: #{d.repair_all_cost} copper."
      end

    {system(text), state}
  end

  defp run("durability", ["set", n], cid, state) do
    case Integer.parse(n) do
      {percent, ""} when percent in 0..100 ->
        exec(state, Services.set_durability_fun(cid, percent), fn
          {:ok, r} -> "Set the durability of #{r.items} item(s) to #{percent}%."
          {:error, reason} -> "Could not set the durability: #{reason}."
        end)

      _ ->
        {system("Usage: /c durability set <0-100>"), state}
    end
  end

  defp run("durability", ["repair"], cid, state) do
    exec(state, Services.repair_all_fun(cid), fn
      {:ok, r} -> "Repaired #{r.repaired} item(s)."
      {:error, :nothing_to_repair} -> "Nothing needs repair."
      {:error, reason} -> "Could not repair: #{reason}."
    end)
  end

  defp run("durability", _args, _cid, state),
    do: {system("Usage: /c durability | set <0-100> | repair"), state}

  defp run("bindpoint", [], cid, state) do
    b = Services.bind_state(cid)

    text =
      case b.bind_point_id do
        0 -> "You are not bound to a bind point."
        id -> "Bound to #{b.name} (bind point #{id})."
      end

    cooldown =
      if b.recall_remaining_ms > 0,
        do: " Recall ready in #{div(b.recall_remaining_ms, 1000)} s.",
        else: ""

    {system(text <> cooldown), state}
  end

  defp run("bindpoint", ["set", id], cid, state) do
    case Integer.parse(id) do
      {n, ""} when n > 0 ->
        exec(state, Services.set_bind_point_fun(cid, n), fn
          {:ok, r} -> "Bound to bind point #{r.bind_point_id}."
          {:error, reason} -> "Could not bind: #{reason}."
        end)

      _ ->
        {system("Usage: /c bindpoint set <id>"), state}
    end
  end

  defp run("bindpoint", ["clear"], cid, state) do
    exec(state, Services.set_bind_point_fun(cid, 0), fn
      {:ok, _} -> "Your bind point is cleared."
      {:error, reason} -> "Could not clear the bind point: #{reason}."
    end)
  end

  defp run("bindpoint", _args, _cid, state),
    do: {system("Usage: /c bindpoint | set <id> | clear"), state}

  defp run("recall", ["reset"], cid, state) do
    case Services.reset_recall_cooldown(cid) do
      :ok -> {system("The recall cooldown is over (relog to clear the client's timer)."), state}
      {:error, reason} -> {system("Could not reset the cooldown: #{reason}."), state}
    end
  end

  defp run("recall", _args, _cid, state), do: {system("Usage: /c recall reset"), state}

  # Run an operation on the player's own state; the reply line first, then its packets.
  defp exec(state, fun, format) do
    {result, packets, state} = fun.(state)
    {system(format.(result)) ++ packets, state}
  end

  defp store_slots(0), do: ""
  defp store_slots(n), do: " + #{n} from the store"

  defp system(text), do: [{:server_chat, encode(ServerChat.system(text))}]

  defp encode(%module{} = packet) do
    {:ok, writer} = module.write(packet, PacketWriter.new())
    PacketWriter.to_binary(writer)
  end
end
