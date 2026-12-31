defmodule BezgelorWorld.Scripts.MessageInABottle do
  @moduledoc """
  The three bottles on the shores and in the caves of Algoroc, "Message in a Bottle" (Creature2 19245 near Demonclaw Pass,
  19834 in Halsen's Claim, 19556 in the Skittering Grotto; GitHub #4382, #4108, #4104, #3990). Each is there to be collected
  (activate spell 1817, 2 s), and nothing came of it: the quest they belonged to, 5047, is not in this client.

  The client still has what lay in them: three "Cryptic Message" items (Item2 12653, 12767, 12814), each with a text of its
  own. A bottle gives its message to a player who has it neither in the bags nor in the bank.

  Which bottle holds which: the bottles' own prerequisites (6535 of 19556, 6536 of 19834) ask for 12767 and 12814 beside
  quest 5047 (derived); 12653 is the one left for 19245, whose row has the prerequisite of 19834 (a guess). No vendor buys a
  message (`BezgelorWorld.Vendor.sell/4`): it can be had again (designed).
  """
  use BezgelorWorld.Script, creature: [19_245, 19_556, 19_834]

  alias BezgelorWorld.Script.Context

  @messages %{19_245 => 12_653, 19_556 => 12_767, 19_834 => 12_814}
  @items Map.values(@messages)

  @doc "The message in each bottle: `%{Creature2 id => Item2 id}`."
  def messages, do: @messages

  @doc "Is this item one of the messages?"
  @spec message?(non_neg_integer()) :: boolean()
  def message?(item_id), do: item_id in @items

  @impl true
  def on_activate(%{guid: player}, %{creature_id: bottle}, kind, ctx) when kind != :scan do
    item = @messages[bottle]
    if Context.held_count(ctx, player, item) == 0, do: [{:give_item, player, item, 1}], else: :ok
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok
end
