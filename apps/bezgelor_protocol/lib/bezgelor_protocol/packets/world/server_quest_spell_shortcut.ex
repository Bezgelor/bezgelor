defmodule BezgelorProtocol.Packets.World.ServerQuestSpellShortcut do
  @moduledoc """
  ServerQuestSpellShortcut (0x0176): a quest ability appears on, or leaves, the
  player's quest tracker (the "Use quest ability" button, cast with the
  `CastObjectiveAbility` key through ClientCastObjectiveAbility 0x009D).

  Layout (client unpack at 0x14008dd40, bit-packed):

  ```
  spell4_id  : 18 bits - the Spell4 id (a SpellSuccess objective's data)
  reason     : 3 bits  - what the source id names (below)
  source_id  : uint32
  add        : 1 bit   - 1 adds the shortcut, 0 removes it
  ```

  Reason, read from the client's handler (0x1403b9fb0; NexusForever has the
  message but never sends it): 0 a path mission (source = mission id), 1 a
  quest (source = Quest2 id; the button sits under the quest in the tracker),
  2 a quest objective (source = QuestObjective id; the button sits under the
  objective in the tracker and quest log), 3 a public event objective (source =
  PublicEventObjective id; the handler fires no tracker event for it, but
  PublicEventObjective:GetSpell, 0x14068dc10, looks the shortcut up by reason 3
  and the objective id, 0x1403ba420), 4 a challenge (source = Challenge id; the
  button sits on the challenge tracker: a button given a challenge by
  SetContentId becomes a `TSCBar` button, 0x1406ca6fc, and that bar looks its
  spell up by reason 4, 0x1406c580c; the handler fires only `AddSpellShortcut`
  and `RemoveSpellShortcut` for it). The client keys its shortcuts by
  (spell, reason, source), so a repeated add is harmless.
  """
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter

  @reason_path 0
  @reason_quest 1
  @reason_objective 2
  @reason_public_event_objective 3
  @reason_challenge 4

  @type t :: %__MODULE__{
          spell4_id: non_neg_integer(),
          reason: non_neg_integer(),
          source_id: non_neg_integer(),
          add: boolean()
        }

  defstruct spell4_id: 0, reason: @reason_objective, source_id: 0, add: true

  def reason_path, do: @reason_path
  def reason_quest, do: @reason_quest
  def reason_objective, do: @reason_objective
  def reason_public_event_objective, do: @reason_public_event_objective
  def reason_challenge, do: @reason_challenge

  @impl true
  def opcode, do: :server_quest_spell_shortcut

  @impl true
  def write(%__MODULE__{} = p, writer) do
    {:ok,
     writer
     |> PacketWriter.write_bits(p.spell4_id, 18)
     |> PacketWriter.write_bits(p.reason, 3)
     |> PacketWriter.write_uint32(p.source_id)
     |> PacketWriter.write_bits(if(p.add, do: 1, else: 0), 1)}
  end
end
