defmodule BezgelorProtocol.Packets.World.MailError do
  @moduledoc """
  The GenericError codes mail replies carry (NexusForever `GenericError`; the
  Lua `GameLib.CodeEnumGenericError.Mail_*` values the client maps to its
  `GenericError_Mail_*` strings; a code the client doesn't know is ignored).
  """

  @codes %{
    ok: 0x00,
    item_inventory_full: 0x1B,
    mail_cannot_find_player: 0x35,
    mail_failed_to_create: 0x36,
    player_cannot_while_in_combat: 0x3F,
    mail_busy: 0x40,
    mail_mailbox_out_of_range: 0x41,
    mail_no_attachment: 0x42,
    mail_insufficient_funds: 0x43,
    mail_invalid_inventory_slot: 0x44,
    mail_unique_exists: 0x45,
    mail_cannot_delete: 0x46,
    mail_does_not_exist: 0x47,
    mail_cannot_transfer_item: 0x5B,
    mail_invalid_text: 0x5C,
    mail_cannot_have_cod_and_gift: 0x5D,
    mail_invalid_delivery_speed: 0x65,
    mail_cannot_return: 0x77,
    mail_cannot_mail_self: 0x78,
    mail_cannot_mail_trial_account: 0x7D,
    missing_entitlement: 0x7E,
    mail_squelched: 0x86,
    mail_cannot_send_attachments: 0x9E,
    mail_level_requirement: 0xA1
  }

  @doc "The GenericError value of an error atom (or an integer as is)."
  @spec code(atom() | non_neg_integer()) :: non_neg_integer()
  def code(code) when is_integer(code), do: code
  def code(atom), do: Map.fetch!(@codes, atom)

  @doc "All mail error atoms."
  def atoms, do: Map.keys(@codes)
end

defmodule BezgelorProtocol.Packets.World.ServerMailResult do
  @moduledoc """
  ServerMailResult (0x05A2): the outcome of a mail request.

  Layout (client-verified): `Action u32, MailId u64, Result 8 bits`
  (GenericError, 0 = ok).

  NexusForever's actions: 1 send (MailId 0) and return, 2 take credits,
  3 pay COD, 5 delete. Actions 2 and 3 make the client refresh the mail
  (`RefreshMail`); the others only show an error if `Result` is not 0.
  """
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.MailError

  @action_send 1
  @action_take_cash 2
  @action_pay_cod 3
  @action_delete 5

  defstruct action: 0, mail_id: 0, result: 0

  @doc "Action 1: send (and return)."
  def action_send, do: @action_send
  @doc "Action 2: take credits."
  def action_take_cash, do: @action_take_cash
  @doc "Action 3: pay COD."
  def action_pay_cod, do: @action_pay_cod
  @doc "Action 5: delete."
  def action_delete, do: @action_delete

  @impl true
  def opcode, do: :server_mail_result

  @impl true
  def write(%__MODULE__{} = p, writer) do
    {:ok,
     writer
     |> PacketWriter.write_uint32(p.action)
     |> PacketWriter.write_uint64(p.mail_id)
     |> PacketWriter.write_bits(MailError.code(p.result), 8)}
  end
end

defmodule BezgelorProtocol.Packets.World.ServerMailTakeAttachment do
  @moduledoc """
  ServerMailTakeAttachment (0x05A8): the outcome of taking an attachment.

  Layout (client-verified): `MailId u64, Result 8 bits (GenericError), Index u32`.
  The client refreshes the mail (`RefreshMail`).
  """
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.MailError

  defstruct mail_id: 0, result: 0, index: 0

  @impl true
  def opcode, do: :server_mail_take_attachment

  @impl true
  def write(%__MODULE__{} = p, writer) do
    {:ok,
     writer
     |> PacketWriter.write_uint64(p.mail_id)
     |> PacketWriter.write_bits(MailError.code(p.result), 8)
     |> PacketWriter.write_uint32(p.index)}
  end
end

defmodule BezgelorProtocol.Packets.World.ServerMailUnavailable do
  @moduledoc """
  ServerMailUnavailable (0x05A7): a mail is gone from the inbox (deleted,
  returned, expired). Layout: `MailId u64`.
  """
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter

  defstruct mail_id: 0

  @impl true
  def opcode, do: :server_mail_unavailable

  @impl true
  def write(%__MODULE__{mail_id: id}, writer), do: {:ok, PacketWriter.write_uint64(writer, id)}
end

defmodule BezgelorProtocol.Packets.World.ServerMailItemDeprecation do
  @moduledoc """
  ServerMailItemDeprecation (0x0566): mails whose attached items are
  deprecated (the client fires `ItemDeprecationAlert`). Layout:
  `Count u32, MailIds u64[Count]`.
  """
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter

  defstruct mail_ids: []

  @impl true
  def opcode, do: :server_mail_item_deprecation

  @impl true
  def write(%__MODULE__{mail_ids: ids}, writer) do
    writer = PacketWriter.write_uint32(writer, length(ids))
    {:ok, Enum.reduce(ids, writer, &PacketWriter.write_uint64(&2, &1))}
  end
end

defmodule BezgelorProtocol.Packets.World.ServerMailAvailable do
  @moduledoc """
  ServerMailAvailable (0x05A3): the player's inbox (or mail added to it).
  The client fires `AvailableMail(mails, new_mail)`.

  Layout (NexusForever, client-verified; bit-packed):

  ```
  NewMail          : 1 bit
  Count            : uint32
  Mail[Count]:
    MailId               : uint64
    SenderType           : 32 bits (0 Player, 1 Creature, 2 GM, ...)
    ContentType          : 14 bits
    Subject, Message     : wide strings
    SubjectStringId      : 21 bits  (LocalizedText; replaces Subject when set)
    BodyStringId         : 21 bits
    FromCreatureId       : 18 bits
    CurrencySentType     : 4 bits
    CurrencySentAmount   : uint64   (credits to collect)
    CostOnDeliveryAmount : uint64
    ExpiryTimeInDays     : float32  (days left)
    Flags                : 32 bits  (MailFlag)
    Sender               : Identity (realm 14 bits + uint64)
    AttachmentCount      : uint32
    Attachment[]:
      Item2Id 18, StackCount u32, Charges u32, RandomCircuitData u64,
      RandomGlyphData u32, ThresholdData u64, CoreItem2Id 18,
      Microchip u32[5], Glyph u32[8]
  ```

  A mail is a map with `:mail_id, :sender_type, :subject, :message,
  :from_creature_id, :currency_sent_amount, :cost_on_delivery_amount,
  :expiry_days, :flags, :sender` (`{realm_id, id}`), `:attachments` and
  optionally `:content_type, :subject_string_id, :body_string_id,
  :currency_sent_type`; an attachment is a map with `:item_id` and
  `:stack_count` (and optionally the item data fields).

  ## Several messages for one list

  The client skips a message over 131,070 bytes without a word, so an inbox
  that holds thousands of mails in one message looks empty. `split/2` divides
  a list into packets of at most `limits().bytes` bytes, each measured on its
  encoded form with the 5 header bytes (1 bit flag and the uint32 count). Send
  them in order: the client adds the mails of every ServerMailAvailable to the
  list it holds and never clears it, so the parts add up. It fires
  `AvailableMail(mails, new_mail)` per message, and the stock Mail.lua chimes
  for each message whose flag is set, so the flag goes on the first part only.
  A mail larger than the limit by itself gets a part of its own.
  """
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter

  defstruct new_mail: false, mails: []

  @type t :: %__MODULE__{new_mail: boolean(), mails: [map()]}

  # About a third of the client's limit; the decoded mails stay far under the
  # 2 x limit the client allows for decoded data. The same value as the store's.
  @max_packet_bytes 48_000
  # The 1 bit flag and the uint32 count, padded to whole bytes.
  @header_bytes 5

  @doc "Bytes per packet that `split/2` stays within."
  @spec limits() :: %{bytes: pos_integer()}
  def limits, do: %{bytes: @max_packet_bytes}

  @doc """
  Split `mails` into packets the client accepts, in order, the new-mail flag
  on the first part only. No mails gives one empty packet; a mail over the
  limit by itself gets a part of its own.
  """
  @spec split([map()], boolean()) :: [t()]
  def split(mails, new_mail \\ false)

  def split([], new_mail), do: [%__MODULE__{new_mail: new_mail, mails: []}]

  def split(mails, new_mail) do
    mails
    |> Enum.chunk_while(
      {[], @header_bytes},
      fn mail, {acc, bytes} ->
        size = mail_size(mail)

        cond do
          acc == [] ->
            {:cont, {[mail], @header_bytes + size}}

          bytes + size > @max_packet_bytes ->
            {:cont, Enum.reverse(acc), {[mail], @header_bytes + size}}

          true ->
            {:cont, {[mail | acc], bytes + size}}
        end
      end,
      fn
        {[], _} -> {:cont, []}
        {acc, _} -> {:cont, Enum.reverse(acc), []}
      end
    )
    |> Enum.with_index()
    |> Enum.map(fn {part, index} ->
      %__MODULE__{new_mail: new_mail and index == 0, mails: part}
    end)
  end

  # Encoded size of one mail in bytes, written the way it is sent (the format
  # is bit-packed, so a part is the header plus its mails' bytes).
  defp mail_size(mail) do
    PacketWriter.new()
    |> write_mail(mail)
    |> PacketWriter.to_binary()
    |> byte_size()
  end

  @impl true
  def opcode, do: :server_mail_available

  @impl true
  def write(%__MODULE__{new_mail: new_mail, mails: mails}, writer) do
    writer =
      writer
      |> PacketWriter.write_bits(if(new_mail, do: 1, else: 0), 1)
      |> PacketWriter.write_uint32(length(mails))

    {:ok, Enum.reduce(mails, writer, &write_mail(&2, &1))}
  end

  defp write_mail(writer, mail) do
    {realm_id, sender_id} = mail[:sender] || {0, 0}
    attachments = mail[:attachments] || []

    writer
    |> PacketWriter.write_uint64(mail.mail_id)
    |> PacketWriter.write_bits(mail[:sender_type] || 0, 32)
    |> PacketWriter.write_bits(mail[:content_type] || 0, 14)
    |> PacketWriter.write_wide_string(mail[:subject] || "")
    |> PacketWriter.write_wide_string(mail[:message] || "")
    |> PacketWriter.write_bits(mail[:subject_string_id] || 0, 21)
    |> PacketWriter.write_bits(mail[:body_string_id] || 0, 21)
    |> PacketWriter.write_bits(mail[:from_creature_id] || 0, 18)
    |> PacketWriter.write_bits(mail[:currency_sent_type] || 0, 4)
    |> PacketWriter.write_uint64(mail[:currency_sent_amount] || 0)
    |> PacketWriter.write_uint64(mail[:cost_on_delivery_amount] || 0)
    |> PacketWriter.write_float32((mail[:expiry_days] || 0.0) / 1)
    |> PacketWriter.write_bits(mail[:flags] || 0, 32)
    |> PacketWriter.write_bits(realm_id, 14)
    |> PacketWriter.write_uint64(sender_id)
    |> PacketWriter.write_uint32(length(attachments))
    |> then(fn w -> Enum.reduce(attachments, w, &write_attachment(&2, &1)) end)
  end

  defp write_attachment(writer, att) do
    microchips = pad(att[:microchips] || [], 5)
    glyphs = pad(att[:glyphs] || [], 8)

    writer
    |> PacketWriter.write_bits(att.item_id, 18)
    |> PacketWriter.write_uint32(att[:stack_count] || 1)
    |> PacketWriter.write_uint32(att[:charges] || 0)
    |> PacketWriter.write_uint64(att[:random_circuit_data] || 0)
    |> PacketWriter.write_uint32(att[:random_glyph_data] || 0)
    |> PacketWriter.write_uint64(att[:threshold_data] || 0)
    |> PacketWriter.write_bits(att[:core_item_id] || 0, 18)
    |> then(fn w -> Enum.reduce(microchips, w, &PacketWriter.write_uint32(&2, &1)) end)
    |> then(fn w -> Enum.reduce(glyphs, w, &PacketWriter.write_uint32(&2, &1)) end)
  end

  defp pad(list, n), do: Enum.take(list ++ List.duplicate(0, n), n)
end
