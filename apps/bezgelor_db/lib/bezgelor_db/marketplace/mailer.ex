defmodule BezgelorDb.Marketplace.Mailer do
  @moduledoc """
  The mail the marketplace sends: sale proceeds, bought items, refunds of
  outbid bids, cancelled and expired listings. Every payout goes through the
  mail system (`BezgelorDb.Mail`), inserted in the same transaction as the
  change that causes it, so a crash can never leave an order closed without its
  payout or a payout without its order.

  The mail comes from a named system sender ("Commodities Exchange", "Auction
  House") with the client's own sender types for the two, and from the sender's
  system identity (the same identity the mail system gives every named sender,
  answered by `ClientPlayerInfoRequest`). It cannot be returned, and expires after `Settings.mail_days`. A mail holds
  at most 10 attachments (the client's limit), so more items go in several
  mails. Call inside a transaction.
  """

  alias BezgelorDb.Mail
  alias BezgelorDb.Marketplace.Settings
  alias BezgelorDb.Repo
  alias BezgelorDb.Schema.Character

  # MailFlag.NotReturnable
  @not_returnable 0x08
  # SenderType.CommodityAuction and ItemAuction
  @sender_types %{commodity: 4, auction: 5}
  @system_identity_base 0x4000_0000_0000_0000
  @max_attachments 10
  @credits 1

  @type kind :: :commodity | :auction

  @doc """
  Mail `credits` and `items` to a character from the exchange (`kind`
  `:commodity`) or the auction house (`:auction`). `items` are attachment maps
  (`%{item_id, quantity, max_stack, ...}`) or `{item_id, count}` tuples, split
  into stacks. Returns the mails inserted (`[]` when there is nothing to send).
  Raises (rolling the transaction back) when the mail cannot be stored.
  """
  @spec deliver(integer(), kind(), keyword()) :: [map()]
  def deliver(recipient_id, kind, opts) do
    settings = Keyword.get(opts, :settings, %Settings{})
    now = Keyword.fetch!(opts, :now)
    credits = Keyword.get(opts, :credits, 0)
    attachments = opts |> Keyword.get(:items, []) |> Enum.flat_map(&expand(&1, settings))

    if credits <= 0 and attachments == [] do
      []
    else
      sender_name = if kind == :commodity, do: settings.mail_sender_commodity, else: settings.mail_sender_auction
      sender = Mail.sender_for_name(sender_name)
      recipient = Repo.get!(Character, recipient_id)
      chunks = chunk(attachments)
      total = length(chunks)

      chunks
      |> Enum.with_index(1)
      |> Enum.map(fn {chunk, index} ->
        subject = Keyword.fetch!(opts, :subject)
        subject = if total > 1, do: "#{subject} (#{index}/#{total})", else: subject

        attrs = %{
          recipient_id: recipient_id,
          sender_type: Map.fetch!(@sender_types, kind),
          sender_id: @system_identity_base + sender.id,
          sender_name: sender_name,
          subject: subject,
          message: Keyword.get(opts, :message, ""),
          currency_type: @credits,
          # the credits ride on the first mail
          currency_amount: if(index == 1, do: credits, else: 0),
          flags: @not_returnable,
          delivery_time: 0,
          create_time: now,
          deliver_at: now,
          expires_at: DateTime.add(now, settings.mail_days * 86_400, :second)
        }

        {:ok, mail} = Mail.insert_mail(attrs, chunk)

        {:ok, _} =
          Mail.log(%{
            at: now,
            event: "sent",
            mail_id: mail.id,
            sender_type: attrs.sender_type,
            sender_id: attrs.sender_id,
            sender_name: sender_name,
            recipient_id: recipient_id,
            recipient_name: recipient.name,
            subject: subject,
            message: attrs.message,
            credits: attrs.currency_amount,
            cod: 0,
            attachments: Enum.map(mail.attachments, &%{"item_id" => &1.item_id, "quantity" => &1.quantity}),
            details: %{"source" => "market", "kind" => Atom.to_string(kind)}
          })

        mail
      end)
    end
  end

  # An item to attachments: a map is one attachment, `{item_id, count}` is split in stacks.
  defp expand({item_id, count}, settings) when is_integer(item_id) and is_integer(count) and count > 0 do
    max = max(settings.max_stack.(item_id), 1)
    full = div(count, max)
    rest = rem(count, max)

    List.duplicate(%{item_id: item_id, quantity: max, max_stack: max}, full) ++
      if(rest > 0, do: [%{item_id: item_id, quantity: rest, max_stack: max}], else: [])
  end

  defp expand(%{} = attachment, _settings), do: [attachment]

  # Credits-only mail is one mail with no attachments.
  defp chunk([]), do: [[]]
  defp chunk(list), do: Enum.chunk_every(list, @max_attachments)
end
