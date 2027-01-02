defmodule BezgelorWorld.Scripts.MessageInABottle do
  @moduledoc """
  The three bottles on the shores and in the caves of Algoroc, "Message in a Bottle" (Creature2 19245 near Demonclaw Pass,
  19834 in Halsen's Claim, 19556 in the Skittering Grotto; GitHub #4382, #4108, #4104, #3990). Each is there to be collected
  (activate spell 1817, 2 s) and counts for achievement 2464, but it held nothing: the quest the bottles belonged to, 5047,
  is not in this client.

  The client still has what lay in them: three "Cryptic Message" items (Item2 12653, 12767, 12814), each with a text of its
  own. A bottle gives its message to a player who has it neither in the bags nor in the bank, and says so to one who has.

  Which bottle holds which: the bottles' own prerequisites (6535 of 19556, 6536 of 19834) ask for 12767 and 12814 beside
  quest 5047, and prerequisite 5963, which nothing uses now, asks for 12653 in the same way (derived); 19245 is the bottle
  left for it. No vendor buys a message (`BezgelorWorld.Vendor.sell/4`): it can be had again (designed).

  19245 has the prerequisite of 19834 today, so a client that holds 12814 no longer offers the bottle near Demonclaw Pass.
  The one in Halsen's Claim therefore gives its message only to a player who has the first one, and tells anybody else
  where to go: in every order of visits all three can be used (designed).
  """
  use BezgelorWorld.Script, creature: [19_245, 19_556, 19_834]

  alias BezgelorProtocol.Packets.World.Chat.ServerChat
  alias BezgelorWorld.Script.Context

  @messages %{19_245 => 12_653, 19_556 => 12_767, 19_834 => 12_814}
  @items Map.values(@messages)

  # The bottle whose message shuts the other one in the client, and the message of that other one.
  @last 19_834
  @first_message 12_653

  @has_it "You already have the message from this bottle."
  @other_first "Collect the Message in a Bottle near Demonclaw Pass first, then come back to this one."

  @doc "The message in each bottle: `%{Creature2 id => Item2 id}`."
  def messages, do: @messages

  @doc "Is this item one of the messages?"
  @spec message?(non_neg_integer()) :: boolean()
  def message?(item_id), do: item_id in @items

  @impl true
  def on_activate(%{guid: player}, %{creature_id: bottle}, kind, ctx) when kind != :scan do
    item = @messages[bottle]

    case Context.held_count(ctx, player, item) do
      0 when bottle == @last -> last(ctx, player, item)
      0 -> [{:give_item, player, item, 1}]
      n when is_integer(n) -> told(player, @has_it)
      :unknown -> :ok
    end
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  defp last(ctx, player, item) do
    if Context.held_count(ctx, player, @first_message) == 0,
      do: told(player, @other_first),
      else: [{:give_item, player, item, 1}]
  end

  defp told(player, text), do: [{:packet, player, ServerChat.system(text)}]
end
