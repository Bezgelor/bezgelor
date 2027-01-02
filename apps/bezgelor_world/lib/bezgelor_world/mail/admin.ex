defmodule BezgelorWorld.Mail.Admin do
  @moduledoc """
  What the admin portal does with mail (the portal reaches the world only
  through modules like this and `BezgelorWorld.Portal`):

    * `send_system/3` - system mail to one character, a list, everyone, or
      everyone online, with credits and attachments (item id and count)
    * `restore/2` - send what an expired or admin-deleted mail held again
    * `delete_mail/3` - delete a mail (also one with attachments), logged
    * `mailbox/1` - a character's whole mailbox, for the read-only viewer
    * `held/1`, `release_held/2`, `return_held/2` - mail held back because its sender is
      under a shadow mute (`BezgelorWorld.Social.Moderation`): read it, let it through, or
      give it (items and credits too) back to the sender

  Every mail sent here is logged (`admin_sent`, with the admin's account id) in
  the same transaction as the mail; the LiveViews add the portal audit log
  entry. A recipient who is online is told at once.
  """

  alias BezgelorDb.{Characters, Repo}
  alias BezgelorDb.Mail, as: Db
  alias BezgelorWorld.Mail
  alias BezgelorWorld.Mail.Service
  alias BezgelorWorld.WorldManager

  require Logger

  @concurrency 4

  @type spec ::
          {:characters, [integer()]}
          | {:names, [String.t()]}
          | :all
          | :online

  @doc """
  Resolve a recipient spec to `{:ok, [%{id, name}]}` plus names that matched no
  character: `{:ok, recipients, unknown_names}`.
  """
  @spec resolve(spec()) :: {:ok, [%{id: integer(), name: String.t()}], [String.t()]}
  def resolve({:names, names}) do
    names = names |> Enum.map(&String.trim/1) |> Enum.reject(&(&1 == "")) |> Enum.uniq()

    {found, unknown} =
      Enum.reduce(names, {[], []}, fn name, {found, unknown} ->
        case Characters.get_character_by_name(name) do
          nil -> {found, unknown ++ [name]}
          c -> {found ++ [%{id: c.id, name: c.name}], unknown}
        end
      end)

    {:ok, Enum.uniq_by(found, & &1.id), unknown}
  end

  def resolve({:characters, ids}) do
    names = Characters.names_by_id(ids)
    {:ok, for(id <- Enum.uniq(ids), Map.has_key?(names, id), do: %{id: id, name: names[id]}), []}
  end

  def resolve(:all) do
    ids = Characters.list_character_ids()
    names = Characters.names_by_id(ids)
    {:ok, Enum.map(ids, &%{id: &1, name: names[&1]}), []}
  end

  def resolve(:online) do
    ids =
      for {_account, %{character_id: id}} <- WorldManager.list_sessions(), is_integer(id), do: id

    resolve({:characters, ids})
  end

  @doc """
  Send system mail. `opts` as `BezgelorWorld.Mail.send_system/2` (`:sender`,
  `:subject`, `:message`, `:credits`, `:items`, `:expires`); the admin's account
  id is added. The options are checked once before anything is sent, so a bad
  item id fails the request, not each recipient.

  `{:ok, %{sent: n, failed: [{character_id, reason}], recipients: [%{id, name}], unknown: [names]}}`
  or `{:error, reason}` (invalid options, or no recipients).
  """
  @spec send_system(spec(), keyword(), integer() | nil) :: {:ok, map()} | {:error, term()}
  def send_system(spec, opts, admin_account_id) do
    opts = Keyword.merge(opts, admin_account_id: admin_account_id, source: "admin")

    with :ok <- Mail.validate_system(opts),
         {:ok, recipients, unknown} <- resolve(spec),
         :ok <- if(recipients == [], do: {:error, :no_recipients}, else: :ok) do
      results =
        recipients
        |> Task.async_stream(&{&1.id, Mail.send_system(&1.id, opts)},
          max_concurrency: @concurrency,
          timeout: 60_000,
          ordered: false
        )
        |> Enum.map(fn {:ok, result} -> result end)

      failed = for {id, {:error, reason}} <- results, do: {id, reason}
      sent = Enum.count(results, &match?({_, {:ok, _}}, &1))

      Logger.info(
        "[Mail] admin #{inspect(admin_account_id)} sent system mail #{inspect(Keyword.get(opts, :subject))} " <>
          "to #{sent} of #{length(recipients)} character(s)"
      )

      :telemetry.execute([:bezgelor, :mail, :admin_sent], %{count: sent}, %{
        admin_account_id: admin_account_id,
        failed: length(failed)
      })

      {:ok, %{sent: sent, failed: failed, recipients: recipients, unknown: unknown}}
    end
  end

  @doc """
  Send again what a log row says an expired or deleted mail held (attachments
  and uncollected credits) to its recipient, as new system mail.
  """
  @spec restore(integer(), integer() | nil) ::
          {:ok, BezgelorDb.Schema.Mail.t()} | {:error, term()}
  def restore(log_id, admin_account_id) do
    case Repo.get(BezgelorDb.Schema.MailLog, log_id) do
      %{event: event} = row when event in ["expired_deleted", "admin_deleted"] ->
        if row.attachments == [] and row.credits == 0 do
          {:error, :nothing_to_restore}
        else
          Mail.send_system(row.recipient_id,
            sender: {:name, "Game Master"},
            subject: "Restored: " <> (row.subject || ""),
            message:
              "This mail was removed. Its contents are returned to you.\n\n" <>
                (row.message || ""),
            credits: row.credits,
            items:
              Enum.map(
                row.attachments,
                &%{item_id: &1["item_id"], quantity: &1["quantity"], random_seed: &1["random_seed"]}
              ),
            expires: :default,
            admin_account_id: admin_account_id,
            source: "restore"
          )
        end

      %{} ->
        {:error, :not_restorable}

      nil ->
        {:error, :not_found}
    end
  end

  @doc "Mail held back from its recipient by a shadow mute, newest first (see `BezgelorDb.Mail.list_held/1`)."
  @spec held(keyword()) :: [BezgelorDb.Schema.Mail.t()]
  def held(opts \\ []), do: Db.list_held(opts)

  @doc """
  Let a held mail through: it is delivered to its recipient now (the recipient is told if
  online) and its expiry starts. Logged as `held_released`.
  """
  @spec release_held(integer(), integer() | nil) ::
          {:ok, BezgelorDb.Schema.Mail.t()} | {:error, :not_held}
  def release_held(mail_id, admin_account_id) do
    now = DateTime.utc_now()

    with %{held_mute_id: held} when not is_nil(held) <- Db.get_mail(mail_id),
         {:ok, mail} <- Db.release_held(mail_id, now, Mail.Rules.expires_at(now, :default)) do
      log_held("held_released", mail, admin_account_id, now)
      Service.push(mail.recipient_id, [mail.id])
      Logger.info("[Mail] admin #{inspect(admin_account_id)} released held mail #{mail.id}")
      {:ok, mail}
    else
      _ -> {:error, :not_held}
    end
  end

  @doc """
  Give a held mail back to its sender with its items and credits, as a returned mail from the
  recipient. Logged as `held_returned`. `{:error, :not_held}` or `{:error, :sender_gone}`.
  """
  @spec return_held(integer(), integer() | nil) ::
          {:ok, BezgelorDb.Schema.Mail.t()} | {:error, :not_held | :sender_gone}
  def return_held(mail_id, admin_account_id) do
    now = DateTime.utc_now()

    with %{held_mute_id: held} = mail when not is_nil(held) <- Db.get_mail(mail_id),
         %{} = sender <- Characters.get_character(mail.sender_id),
         %{} = recipient <- Characters.get_character(mail.recipient_id) do
      {:ok, returned} =
        Db.return_mail(mail, %{id: recipient.id, name: recipient.name},
          now: now,
          expires_at: Mail.Rules.expires_at(now, :default)
        )

      log_held("held_returned", returned, admin_account_id, now)
      Service.push(sender.id, [returned.id])

      Logger.info(
        "[Mail] admin #{inspect(admin_account_id)} returned held mail #{mail_id} to its sender"
      )

      {:ok, returned}
    else
      nil -> {:error, :sender_gone}
      _ -> {:error, :not_held}
    end
  end

  defp log_held(event, mail, admin_account_id, now) do
    {:ok, _} =
      Db.log(%{
        at: now,
        event: event,
        mail_id: mail.id,
        sender_type: mail.sender_type,
        sender_id: mail.sender_id,
        sender_name: mail.sender_name,
        recipient_id: mail.recipient_id,
        recipient_name: Characters.names_by_id([mail.recipient_id])[mail.recipient_id],
        subject: mail.subject,
        message: mail.message,
        credits: BezgelorWorld.Mail.Rules.uncollected_credits(mail),
        cod: 0,
        attachments: Enum.map(mail.attachments, &BezgelorWorld.Mail.Rules.logged/1),
        admin_account_id: admin_account_id,
        details: %{}
      })

    :ok
  end

  @doc """
  Delete a mail whatever it holds (a player can't delete one with contents).
  The log keeps it as `admin_deleted` with its attachments and credits, and
  the recipient's client is told if online. `reason` goes in the log.
  """
  @spec delete_mail(integer(), integer() | nil, String.t()) ::
          {:ok, BezgelorDb.Schema.Mail.t()} | {:error, :not_found}
  def delete_mail(mail_id, admin_account_id, reason \\ "") do
    result =
      Repo.transaction(fn ->
        with %{recipient_id: recipient_id} <- Db.get_mail(mail_id),
             %{} = mail <- Db.lock_mail(mail_id, recipient_id) do
          recipient = Characters.names_by_id([recipient_id])[recipient_id]

          {:ok, _} =
            Db.log(%{
              event: "admin_deleted",
              mail_id: mail.id,
              sender_type: mail.sender_type,
              sender_id: mail.sender_id,
              sender_name: mail.sender_name,
              recipient_id: mail.recipient_id,
              recipient_name: recipient,
              subject: mail.subject,
              message: mail.message,
              credits: BezgelorWorld.Mail.Rules.uncollected_credits(mail),
              cod:
                if(BezgelorWorld.Mail.Rules.unpaid_cod?(mail), do: mail.currency_amount, else: 0),
              attachments: Enum.map(mail.attachments, &BezgelorWorld.Mail.Rules.logged/1),
              admin_account_id: admin_account_id,
              details: %{"reason" => reason}
            })

          :ok = Db.delete_mail(mail.id)
          mail
        else
          _ -> Repo.rollback(:not_found)
        end
      end)

    case result do
      {:ok, mail} ->
        Service.unavailable(mail.recipient_id, [mail.id])

        Logger.info(
          "[Mail] admin #{inspect(admin_account_id)} deleted mail #{mail.id} of character #{mail.recipient_id}"
        )

        :telemetry.execute([:bezgelor, :mail, :deleted], %{count: 1}, %{by: :admin})
        {:ok, mail}

      {:error, _} = error ->
        error
    end
  end

  @doc "A character's whole mailbox, newest first: pending and expired mail too."
  @spec mailbox(integer()) :: [BezgelorDb.Schema.Mail.t()]
  def mailbox(character_id), do: Db.list_all(character_id)
end
