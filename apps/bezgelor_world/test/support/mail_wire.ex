defmodule BezgelorWorld.MailWire do
  @moduledoc """
  Decodes a `ServerMailAvailable` payload whole: every mail in it with its attachments, in order.

  The service tests and the mail session test read what the server sends, so a mail must not be
  read partly: the payload's count says how many mails follow, and each mail ends with the
  attachments its own count names.
  """

  alias BezgelorProtocol.PacketReader

  @doc "`{new_mail?, [mail]}` of a ServerMailAvailable payload."
  @spec decode_available(binary()) :: {boolean(), [map()]}
  def decode_available(payload) do
    r = PacketReader.new(payload)
    {:ok, new, r} = PacketReader.read_bits(r, 1)
    {:ok, count, r} = PacketReader.read_uint32(r)
    {mails, _r} = Enum.map_reduce(List.duplicate(nil, count), r, fn _, r -> decode_mail(r) end)
    {new == 1, mails}
  end

  @doc "One mail of a ServerMailAvailable payload; returns `{mail, reader}`."
  @spec decode_mail(PacketReader.t()) :: {map(), PacketReader.t()}
  def decode_mail(r) do
    {:ok, id, r} = PacketReader.read_uint64(r)
    {:ok, sender_type, r} = PacketReader.read_bits(r, 32)
    {:ok, _content, r} = PacketReader.read_bits(r, 14)
    {:ok, subject, r} = PacketReader.read_wide_string(r)
    {:ok, message, r} = PacketReader.read_wide_string(r)
    {:ok, _, r} = PacketReader.read_bits(r, 21)
    {:ok, _, r} = PacketReader.read_bits(r, 21)
    {:ok, creature, r} = PacketReader.read_bits(r, 18)
    {:ok, _, r} = PacketReader.read_bits(r, 4)
    {:ok, credits, r} = PacketReader.read_uint64(r)
    {:ok, cod, r} = PacketReader.read_uint64(r)
    {:ok, days, r} = PacketReader.read_float32(r)
    {:ok, flags, r} = PacketReader.read_bits(r, 32)
    {:ok, realm, r} = PacketReader.read_bits(r, 14)
    {:ok, sender, r} = PacketReader.read_uint64(r)
    {:ok, n, r} = PacketReader.read_uint32(r)

    {attachments, r} =
      Enum.map_reduce(List.duplicate(nil, n), r, fn _, r ->
        {:ok, item, r} = PacketReader.read_bits(r, 18)
        {:ok, stack, r} = PacketReader.read_uint32(r)
        {:ok, _charges, r} = PacketReader.read_uint32(r)
        {:ok, _, r} = PacketReader.read_uint64(r)
        {:ok, _, r} = PacketReader.read_uint32(r)
        {:ok, _, r} = PacketReader.read_uint64(r)
        {:ok, _, r} = PacketReader.read_bits(r, 18)
        {:ok, _, r} = PacketReader.read_bytes(r, 20 + 32)
        {{item, stack}, r}
      end)

    {%{
       id: id,
       sender_type: sender_type,
       subject: subject,
       message: message,
       creature: creature,
       credits: credits,
       cod: cod,
       days: days,
       flags: flags,
       sender: {realm, sender},
       attachments: attachments
     }, r}
  end
end
