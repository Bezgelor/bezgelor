defmodule BezgelorProtocol.Packets.World.ServerActionSet do
  @moduledoc """
  ServerActionSet (0x019D): one Limited Action Set spec (NexusForever `ServerActionSet`).

  ```
  spec_index   : 3 bits
  unlocked     : 2 bits (bit 0: the set is open; `AbilityBook.GetNumUnlockedSpecs` counts them)
  result       : 6 bits (LimitedActionSetResult, 1 = Ok: the client fires ActionSetError for
                 anything else, handler at 0x1403b97a0; NexusForever's enum agrees)
  action_count : 6 bits
  actions      : Action * action_count

  Action: ShortcutType(4), ItemLocation{Location(9), BagIndex uint32}, ObjectId uint32
  ```

  NexusForever (following retail) always sends all 48 slots; empty slots use
  ShortcutType None with location 300 and the slot index as BagIndex. Slots 0
  to 11 hold the Limited Action Set abilities (`spells`, Spell4Base ids);
  slots 12 to 47 the three action bars' item / macro / game command shortcuts
  (`shortcuts`, `{shortcut_type, object_id}`). The gadget's slot, 8, holds a game
  command too (`BezgelorProtocol.AbilityPackets`).
  """
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter

  @max_actions 48
  # InventoryLocation.Ability
  @location_ability 4
  # Unused location retail sent for empty slots.
  @location_empty 300
  # ShortcutType.SpellbookItem
  @shortcut_spellbook_item 4

  @type t :: %__MODULE__{
          spec_index: non_neg_integer(),
          unlocked: non_neg_integer(),
          result: non_neg_integer(),
          spells: %{non_neg_integer() => non_neg_integer()},
          shortcuts: %{non_neg_integer() => {non_neg_integer(), non_neg_integer()}}
        }

  # spells: UI slot => Spell4Base id; shortcuts: UI slot => {shortcut type, object id}
  defstruct spec_index: 0, unlocked: 1, result: 1, spells: %{}, shortcuts: %{}

  @impl true
  def opcode, do: :server_action_set

  @doc "Number of action slots per spec."
  def max_actions, do: @max_actions

  @impl true
  def write(%__MODULE__{} = packet, writer) do
    writer =
      writer
      |> PacketWriter.write_bits(packet.spec_index, 3)
      |> PacketWriter.write_bits(packet.unlocked, 2)
      |> PacketWriter.write_bits(packet.result, 6)
      |> PacketWriter.write_bits(@max_actions, 6)

    writer =
      Enum.reduce(0..(@max_actions - 1), writer, fn slot, w ->
        case {Map.get(packet.spells, slot), Map.get(packet.shortcuts, slot)} do
          {nil, nil} ->
            write_action(w, 0, @location_empty, slot, 0)

          {nil, {type, object_id}} ->
            write_action(w, type, @location_ability, slot, object_id)

          {spell4_base_id, _} ->
            write_action(w, @shortcut_spellbook_item, @location_ability, slot, spell4_base_id)
        end
      end)

    {:ok, writer}
  end

  defp write_action(writer, shortcut_type, location, bag_index, object_id) do
    writer
    |> PacketWriter.write_bits(shortcut_type, 4)
    |> PacketWriter.write_bits(location, 9)
    |> PacketWriter.write_uint32(bag_index)
    |> PacketWriter.write_uint32(object_id)
  end
end
