defmodule BezgelorProtocol.Packets.World.ServerMailAvailableSplitTest do
  @moduledoc """
  The client drops a message over its size limit (131,070 bytes for a message without an entry
  in its size table) and says nothing, which leaves a very full mailbox looking empty. So a list
  of mails goes out in several messages of at most `limits().bytes` bytes each, the new-mail flag
  on the first part only (the client fires AvailableMail per message, and the stock Mail.lua
  plays the chime for each message that carries the flag).

  The client adds the mails of every ServerMailAvailable to the list it holds and never clears
  it, so the parts add up to the whole list.
  """
  use ExUnit.Case, async: true

  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.ServerMailAvailable

  @client_limit 131_070

  defp mail(id, attachments \\ []) do
    %{
      mail_id: id,
      sender_type: 0,
      subject: "Loot: your bags were full",
      message: "This was waiting for you when your bags were full.",
      from_creature_id: 0,
      currency_sent_amount: 0,
      cost_on_delivery_amount: 0,
      expiry_days: 29.5,
      flags: 0,
      sender: {1, 101},
      attachments: attachments
    }
  end

  defp size(packet) do
    {:ok, writer} = ServerMailAvailable.write(packet, PacketWriter.new())
    writer |> PacketWriter.to_binary() |> byte_size()
  end

  test "no mails is one empty packet" do
    assert [%ServerMailAvailable{new_mail: false, mails: []}] = ServerMailAvailable.split([])
    assert [%ServerMailAvailable{new_mail: true, mails: []}] = ServerMailAvailable.split([], true)
  end

  test "a small list is one packet holding it all, as it was before the split" do
    mails = [mail(1), mail(2, [%{item_id: 12_345, stack_count: 3}])]

    # What send_inbox built before the split: the whole list in one packet.
    before = %ServerMailAvailable{new_mail: true, mails: mails}

    assert [packet] = ServerMailAvailable.split(mails, true)
    assert packet == before
    assert size(packet) == size(before)
  end

  test "700 mails go out in several parts, each within the limit, in order, one chime" do
    mails = for id <- 1..700, do: mail(id, [%{item_id: 1000, stack_count: 1}])
    packets = ServerMailAvailable.split(mails, true)

    assert length(packets) > 1
    assert Enum.all?(packets, &(size(&1) <= ServerMailAvailable.limits().bytes))
    assert Enum.all?(packets, &(size(&1) < @client_limit))

    assert Enum.flat_map(packets, &Enum.map(&1.mails, fn m -> m.mail_id end)) ==
             Enum.to_list(1..700)

    assert Enum.count(packets, & &1.new_mail) == 1
    assert hd(packets).new_mail
  end

  test "a mail larger than the limit alone gets a part of its own, between its neighbours" do
    small = mail(1)
    big = mail(2, for(i <- 1..10, do: %{item_id: 1000 + i, stack_count: 1}))
    big = %{big | message: String.duplicate("m", 60_000)}
    other = mail(3)

    assert size(%ServerMailAvailable{mails: [big]}) > ServerMailAvailable.limits().bytes
    assert size(%ServerMailAvailable{mails: [big]}) < @client_limit

    packets = ServerMailAvailable.split([small, big, other], true)

    assert Enum.map(packets, &Enum.map(&1.mails, fn m -> m.mail_id end)) == [[1], [2], [3]]
    assert Enum.count(packets, & &1.new_mail) == 1
  end

  test "without the flag no part has it" do
    mails = for id <- 1..700, do: mail(id)

    for packet <- ServerMailAvailable.split(mails, false) do
      refute packet.new_mail
    end

    assert Enum.all?(ServerMailAvailable.split(mails), &(not &1.new_mail))
  end

  test "the limit is the store's" do
    assert ServerMailAvailable.limits().bytes == 48_000
  end
end
