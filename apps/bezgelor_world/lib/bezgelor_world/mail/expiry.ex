defmodule BezgelorWorld.Mail.Expiry do
  @moduledoc """
  Mail expiry. NexusForever has `// TODO: remove expired mail`; this is the
  design (docs/design/designed-values.md, area "Mail"):

    * mail lasts `Rules.expiry_days/0` (30, NexusForever's `ExpiryTime`) from
      when it was sent, returned or paid; mail an admin sent as "never expires"
      has no expiry;
    * the client shows the days left (`ExpiryTimeInDays`) and "Expired" below
      zero; expired mail is no longer sent to clients;
    * when it expires, mail with nothing in it is deleted; a player's mail that
      still holds attachments, credits or an unpaid COD goes back to its sender
      (a fresh 30 days, "Returned: ..."); everything else (system mail, mail
      already returned or with a sender who was deleted) is deleted with its
      contents, which the log keeps (`expired_deleted`, with the attachments
      and credits) so an admin can send them again.

  `sweep/1` does one pass (at most 200 mails) and returns the effects for
  `BezgelorWorld.Mail.Service`: `{:unavailable, character_id, mail_ids}` for
  who lost a mail and `{:push, character_id, mail_ids}` for who got one back.
  Each mail is handled in its own transaction and re-checked under its lock,
  so a mail taken or deleted meanwhile is left alone and a crash midway
  repeats safely.
  """

  alias BezgelorDb.{Characters, Repo}
  alias BezgelorDb.Mail, as: Db
  alias BezgelorWorld.Mail.Rules

  require Logger

  @batch 100
  @max_batches 2

  @type effect ::
          {:unavailable, integer(), [integer()]} | {:push, integer(), [integer()]}

  @doc "Expire what is due at `now`. Returns the effects."
  @spec sweep(DateTime.t()) :: [effect()]
  def sweep(now \\ DateTime.utc_now()), do: sweep(now, @max_batches, [])

  defp sweep(_now, 0, acc), do: Enum.reverse(acc)

  defp sweep(now, batches, acc) do
    case Db.expired(now, @batch) do
      [] ->
        Enum.reverse(acc)

      mails ->
        acc = Enum.reduce(mails, acc, &(expire_one(&1, now) ++ &2))
        if length(mails) < @batch, do: Enum.reverse(acc), else: sweep(now, batches - 1, acc)
    end
  end

  defp expire_one(mail, now) do
    case Repo.transaction(fn -> expire_locked(mail, now) end) do
      {:ok, effects} ->
        effects

      {:error, reason} ->
        Logger.warning("[Mail] expiry of mail #{mail.id} failed: #{inspect(reason)}")
        []
    end
  rescue
    error ->
      Logger.error("[Mail] expiry of mail #{mail.id} raised: " <> Exception.message(error))
      []
  end

  defp expire_locked(%{id: id, recipient_id: recipient_id}, now) do
    mail = Db.lock_mail(id, recipient_id)

    if mail == nil or not Rules.expired?(mail, now) do
      # taken, deleted or extended meanwhile
      []
    else
      sender = if Rules.returnable?(mail), do: Characters.get_character(mail.sender_id)
      recipient = Characters.get_character(mail.recipient_id)

      case Rules.expiry_action(mail, sender != nil and sender.id != mail.recipient_id) do
        :return ->
          {:ok, returned} =
            Db.return_mail(mail, %{id: recipient_id, name: recipient && recipient.name},
              now: now,
              expires_at: Rules.expires_at(now, :default),
              subject_prefix: "Expired: "
            )

          log(returned, "expired_returned", sender.name, now)
          telemetry(:expired, %{returned: 1}, %{})

          Logger.info(
            "[Mail] mail #{id} expired and went back to #{sender.name} (#{sender.id}) " <>
              "with #{length(returned.attachments)} attachment(s)"
          )

          [{:unavailable, recipient_id, [id]}, {:push, sender.id, [id]}]

        :delete ->
          log(mail, "expired_deleted", recipient && recipient.name, now)
          :ok = Db.delete_mail(id)
          telemetry(:expired, %{deleted: 1}, %{lost_items: length(mail.attachments)})

          if Rules.has_contents?(mail) do
            Logger.warning(
              "[Mail] mail #{id} expired with #{length(mail.attachments)} attachment(s) and " <>
                "#{Rules.uncollected_credits(mail)} credits for character #{recipient_id}; deleted (see mail_log)"
            )
          end

          [{:unavailable, recipient_id, [id]}]
      end
    end
  end

  defp log(mail, event, recipient_name, now) do
    {:ok, _} =
      Db.log(%{
        at: now,
        event: event,
        mail_id: mail.id,
        sender_type: mail.sender_type,
        sender_id: mail.sender_id,
        sender_name: mail.sender_name,
        recipient_id: mail.recipient_id,
        recipient_name: recipient_name,
        subject: mail.subject,
        message: mail.message,
        credits: Rules.uncollected_credits(mail),
        cod: if(Rules.unpaid_cod?(mail), do: mail.currency_amount, else: 0),
        attachments: Enum.map(mail.attachments, &Rules.logged/1)
      })
  end

  defp telemetry(event, measurements, metadata),
    do: :telemetry.execute([:bezgelor, :mail, event], measurements, metadata)
end
