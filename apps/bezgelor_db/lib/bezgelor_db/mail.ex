defmodule BezgelorDb.Mail do
  @moduledoc """
  Mail persistence (NexusForever `character_mail` / `character_mail_attachment`)
  plus the audit log, system senders and admin templates.

  The functions that change a mail's state are written to be called inside the
  caller's `Repo.transaction/1` together with the item and credit changes they
  belong to (`BezgelorWorld.Mail`). Each state change is a compare-and-set on
  the row (`claim_credits/1`, `claim_attachment/2`, `pay_cod/1`,
  `return_mail/3`, `delete_mail/2`), so a duplicated or racing request,
  or a retry after a crash, changes it at most once: the item or credits move
  exactly once.
  """

  import Ecto.Query
  import Bitwise

  alias BezgelorDb.Repo

  alias BezgelorDb.Schema.{
    CharacterCurrency,
    Mail,
    MailAttachment,
    MailLog,
    MailSender,
    MailTemplate
  }

  # MailFlag
  @flag_read 0x02
  @flag_not_returnable 0x08

  @doc "MailFlag IsRead."
  def flag_read, do: @flag_read
  @doc "MailFlag NotReturnable."
  def flag_not_returnable, do: @flag_not_returnable

  # -- reading ------------------------------------------------------------------------

  @doc "A mail with its attachments, or nil."
  @spec get_mail(integer()) :: Mail.t() | nil
  def get_mail(id) do
    Mail |> Repo.get(id) |> preload_attachments()
  end

  @doc """
  A mail owned by `recipient_id`, locked for the rest of the transaction
  (`SELECT ... FOR UPDATE`), with its attachments. Call inside a transaction.
  """
  @spec lock_mail(integer(), integer()) :: Mail.t() | nil
  def lock_mail(id, recipient_id) do
    from(m in Mail, where: m.id == ^id and m.recipient_id == ^recipient_id, lock: "FOR UPDATE")
    |> Repo.one()
    |> preload_attachments()
  end

  @doc """
  The mail a client is shown: delivered (`deliver_at` reached) and not expired,
  oldest first, with attachments.
  """
  @spec list_inbox(integer(), DateTime.t()) :: [Mail.t()]
  def list_inbox(recipient_id, now \\ DateTime.utc_now()) do
    from(m in Mail,
      where: m.recipient_id == ^recipient_id and m.deliver_at <= ^now and is_nil(m.held_mute_id),
      where: is_nil(m.expires_at) or m.expires_at > ^now,
      order_by: [asc: m.id],
      preload: [attachments: ^attachments_query()]
    )
    |> Repo.all()
  end

  @doc "Every mail of a character, pending and expired ones included (admin view)."
  @spec list_all(integer()) :: [Mail.t()]
  def list_all(recipient_id) do
    from(m in Mail,
      where: m.recipient_id == ^recipient_id,
      order_by: [desc: m.id],
      preload: [attachments: ^attachments_query()]
    )
    |> Repo.all()
  end

  @doc "How many mails (delivered or not) a character has."
  @spec count(integer()) :: non_neg_integer()
  def count(recipient_id) do
    Repo.aggregate(
      from(m in Mail, where: m.recipient_id == ^recipient_id and is_nil(m.held_mute_id)),
      :count
    )
  end

  @doc "`{recipient_id, mail_id}` of mail whose `deliver_at` is in `(from, to]` (timed deliveries that arrived)."
  @spec due_deliveries(DateTime.t(), DateTime.t()) :: [{integer(), integer()}]
  def due_deliveries(from, to) do
    from(m in Mail,
      where: m.deliver_at > ^from and m.deliver_at <= ^to and is_nil(m.held_mute_id),
      order_by: [asc: m.id],
      select: {m.recipient_id, m.id}
    )
    |> Repo.all()
  end

  @doc "The delivered, unexpired mails of a recipient among `ids`, oldest first, with attachments."
  @spec list_by_ids(integer(), [integer()], DateTime.t()) :: [Mail.t()]
  def list_by_ids(_recipient_id, [], _now), do: []

  def list_by_ids(recipient_id, ids, now) do
    from(m in Mail,
      where:
        m.recipient_id == ^recipient_id and m.id in ^ids and m.deliver_at <= ^now and
          is_nil(m.held_mute_id),
      where: is_nil(m.expires_at) or m.expires_at > ^now,
      order_by: [asc: m.id],
      preload: [attachments: ^attachments_query()]
    )
    |> Repo.all()
  end

  @doc """
  Renumber the attachments of a recipient's mails to 0, 1, 2, ... (no gaps
  where some were taken). The client names an attachment by its position in
  the list it was sent, so this is done when a client starts with a fresh
  inbox (login), never while it holds the old numbering. Returns how many
  attachments changed index.
  """
  @spec compact_attachment_indexes(integer()) :: non_neg_integer()
  def compact_attachment_indexes(recipient_id) do
    from(a in MailAttachment,
      join: m in Mail,
      on: m.id == a.mail_id,
      where: m.recipient_id == ^recipient_id,
      order_by: [asc: a.mail_id, asc: a.index],
      select: {a.id, a.mail_id, a.index}
    )
    |> Repo.all()
    |> Enum.group_by(&elem(&1, 1))
    |> Enum.reduce(0, fn {_mail_id, rows}, changed ->
      # Ascending: a new index is always lower than the old one and free by then.
      rows
      |> Enum.with_index()
      |> Enum.reduce(changed, fn
        {{_id, _mail, index}, index}, acc ->
          acc

        {{id, _mail, _old}, new}, acc ->
          {1, _} =
            from(a in MailAttachment, where: a.id == ^id) |> Repo.update_all(set: [index: new])

          acc + 1
      end)
    end)
  end

  @doc "Mail whose `expires_at` has passed, oldest first (at most `limit`), with attachments."
  @spec expired(DateTime.t(), pos_integer()) :: [Mail.t()]
  def expired(now, limit \\ 100) do
    from(m in Mail,
      where: not is_nil(m.expires_at) and m.expires_at <= ^now and is_nil(m.held_mute_id),
      order_by: [asc: m.id],
      limit: ^limit,
      preload: [attachments: ^attachments_query()]
    )
    |> Repo.all()
  end

  @doc """
  Mail held back from its recipient because its sender was shadow-muted (newest first, with
  attachments). Options: `:character_id` (sent by this character), `:recipient_id`, `:limit`
  (default 200).
  """
  @spec list_held(keyword()) :: [Mail.t()]
  def list_held(opts \\ []) do
    from(m in Mail,
      where: not is_nil(m.held_mute_id),
      order_by: [desc: m.id],
      limit: ^Keyword.get(opts, :limit, 200),
      preload: [attachments: ^attachments_query()]
    )
    |> filter_held(opts)
    |> Repo.all()
  end

  defp filter_held(query, opts) do
    Enum.reduce(opts, query, fn
      {:character_id, id}, q when is_integer(id) -> where(q, [m], m.sender_id == ^id)
      {:recipient_id, id}, q when is_integer(id) -> where(q, [m], m.recipient_id == ^id)
      _, q -> q
    end)
  end

  @doc """
  Let a held mail through: it is the recipient's from `now` on (its expiry starts then). `{:ok,
  mail}`, or `{:error, :not_held}`.
  """
  @spec release_held(integer(), DateTime.t(), DateTime.t() | nil) ::
          {:ok, Mail.t()} | {:error, :not_held}
  def release_held(id, now, expires_at) do
    {n, _} =
      from(m in Mail, where: m.id == ^id and not is_nil(m.held_mute_id))
      |> Repo.update_all(set: [held_mute_id: nil, deliver_at: now, expires_at: expires_at])

    if n == 1, do: {:ok, get_mail(id)}, else: {:error, :not_held}
  end

  defp attachments_query, do: from(a in MailAttachment, order_by: [asc: a.index])

  defp preload_attachments(nil), do: nil

  defp preload_attachments(mail),
    do: Repo.preload(mail, [attachments: attachments_query()], force: true)

  # -- writing ------------------------------------------------------------------------

  @doc """
  Insert a mail with its attachments (maps of item fields; indexes 0, 1, ...
  are assigned in order). `{:ok, mail}` with attachments loaded.
  """
  @spec insert_mail(map(), [map()]) :: {:ok, Mail.t()} | {:error, Ecto.Changeset.t()}
  def insert_mail(attrs, attachments \\ []) do
    Repo.transaction(fn ->
      with {:ok, mail} <- %Mail{} |> Mail.changeset(attrs) |> Repo.insert() do
        attachments
        |> Enum.with_index()
        |> Enum.each(fn {att, index} ->
          attrs = att |> Map.new() |> Map.merge(%{mail_id: mail.id, index: index})

          case %MailAttachment{} |> MailAttachment.changeset(attrs) |> Repo.insert() do
            {:ok, _} -> :ok
            {:error, changeset} -> Repo.rollback(changeset)
          end
        end)

        get_mail(mail.id)
      else
        {:error, changeset} -> Repo.rollback(changeset)
      end
    end)
  end

  @doc "Set the IsRead flag on the recipient's mails `ids`."
  @spec mark_read(integer(), [integer()]) :: non_neg_integer()
  def mark_read(recipient_id, ids) when is_list(ids) do
    {n, _} =
      from(m in Mail,
        where: m.recipient_id == ^recipient_id and m.id in ^ids,
        update: [set: [flags: fragment("? | ?", m.flags, ^@flag_read)]]
      )
      |> Repo.update_all([])

    n
  end

  @doc """
  Take the credits of a mail (gift or paid COD proceeds): sets
  `has_paid_or_collected_currency` and NotReturnable, only if it was still
  unset. `{:ok, amount}` or `:already`.
  """
  @spec claim_credits(Mail.t()) :: {:ok, non_neg_integer()} | :already
  def claim_credits(%Mail{} = mail) do
    {n, _} =
      from(m in Mail,
        where:
          m.id == ^mail.id and not m.has_paid_or_collected_currency and
            not m.is_cash_on_delivery and m.currency_amount > 0,
        update: [
          set: [
            has_paid_or_collected_currency: true,
            flags: fragment("? | ?", m.flags, ^@flag_not_returnable)
          ]
        ]
      )
      |> Repo.update_all([])

    if n == 1, do: {:ok, mail.currency_amount}, else: :already
  end

  @doc "Mark a COD mail paid (only if it was unpaid); NotReturnable. `:ok` or `:already`."
  @spec pay_cod(Mail.t()) :: :ok | :already
  def pay_cod(%Mail{id: id}) do
    {n, _} =
      from(m in Mail,
        where: m.id == ^id and m.is_cash_on_delivery and not m.has_paid_or_collected_currency,
        update: [
          set: [
            has_paid_or_collected_currency: true,
            flags: fragment("? | ?", m.flags, ^@flag_not_returnable)
          ]
        ]
      )
      |> Repo.update_all([])

    if n == 1, do: :ok, else: :already
  end

  @doc """
  Take one attachment out of a mail: deletes its row, moves the later attachments up one
  index (the client numbers them by place in its list and moves the rest up after a take,
  GitHub #1738) and marks the mail NotReturnable. `{:ok, attachment}` or
  `:none` when there is no such attachment (already taken).
  """
  @spec claim_attachment(integer(), integer()) :: {:ok, MailAttachment.t()} | :none
  def claim_attachment(mail_id, index) do
    {:ok, result} =
      Repo.transaction(fn ->
        {n, rows} =
          from(a in MailAttachment,
            where: a.mail_id == ^mail_id and a.index == ^index,
            select: a
          )
          |> Repo.delete_all()

        case {n, rows} do
          {1, [attachment]} ->
            # (mail_id, index) is unique and not deferrable: park the later rows at -index, then
            # put them one place below their old index, so no statement meets a row in its way.
            from(a in MailAttachment,
              where: a.mail_id == ^mail_id and a.index > ^index,
              update: [set: [index: fragment("-?", a.index)]]
            )
            |> Repo.update_all([])

            from(a in MailAttachment,
              where: a.mail_id == ^mail_id and a.index < 0,
              update: [set: [index: fragment("-? - 1", a.index)]]
            )
            |> Repo.update_all([])

            from(m in Mail,
              where: m.id == ^mail_id,
              update: [set: [flags: fragment("? | ?", m.flags, ^@flag_not_returnable)]]
            )
            |> Repo.update_all([])

            {:ok, attachment}

          _ ->
            :none
        end
      end)

    result
  end

  @doc """
  Return a mail to its sender: the recipient becomes `new_recipient_id` (the
  sender), the sender becomes the old recipient, the subject gets
  `subject_prefix`, a COD is dropped, the read flag is cleared, the mail
  becomes NotReturnable, and the delivery and expiry are reset.
  """
  @spec return_mail(Mail.t(), map(), keyword()) :: {:ok, Mail.t()} | {:error, term()}
  def return_mail(%Mail{} = mail, new_sender, opts) do
    now = Keyword.fetch!(opts, :now)
    expires_at = Keyword.get(opts, :expires_at)
    prefix = Keyword.get(opts, :subject_prefix, "Returned: ")

    flags = (mail.flags &&& bnot(@flag_read)) ||| @flag_not_returnable

    attrs = %{
      recipient_id: mail.sender_id,
      sender_type: 0,
      sender_id: new_sender.id,
      sender_name: new_sender.name,
      subject: prefix <> mail.subject,
      is_cash_on_delivery: false,
      # a returned COD has nothing to collect; a gift keeps its credits
      currency_amount: if(mail.is_cash_on_delivery, do: 0, else: mail.currency_amount),
      flags: flags,
      delivery_time: 0,
      deliver_at: now,
      expires_at: expires_at,
      held_mute_id: nil
    }

    {n, _} =
      from(m in Mail, where: m.id == ^mail.id and m.recipient_id == ^mail.recipient_id)
      |> Repo.update_all(set: Map.to_list(attrs))

    if n == 1, do: {:ok, get_mail(mail.id)}, else: {:error, :not_found}
  end

  @doc "Delete a mail (its attachments go with it). `:ok` or `:none`."
  @spec delete_mail(integer(), integer() | nil) :: :ok | :none
  def delete_mail(id, recipient_id \\ nil) do
    query = from(m in Mail, where: m.id == ^id)
    query = if recipient_id, do: where(query, [m], m.recipient_id == ^recipient_id), else: query
    {n, _} = Repo.delete_all(query)
    if n == 1, do: :ok, else: :none
  end

  # -- credits ------------------------------------------------------------------------

  @doc """
  Add (or take, with a negative `delta`) credits atomically: one `UPDATE` that
  refuses to go below zero. `{:ok, new_total}` or `{:error, :insufficient_funds}`.
  """
  @spec adjust_credits(integer(), integer()) :: {:ok, integer()} | {:error, :insufficient_funds}
  def adjust_credits(character_id, delta) do
    BezgelorDb.WriteBehind.flush(character_id, [:currency])
    BezgelorDb.Inventory.get_or_create_currency(character_id)

    {n, rows} =
      from(c in CharacterCurrency,
        where: c.character_id == ^character_id and c.gold + ^delta >= 0,
        select: c.gold
      )
      |> Repo.update_all(inc: [gold: delta])

    if n == 1, do: {:ok, hd(rows)}, else: {:error, :insufficient_funds}
  end

  # -- system senders -----------------------------------------------------------------

  @doc "The sender row for `name`, created if needed."
  @spec sender_for_name(String.t()) :: MailSender.t()
  def sender_for_name(name) do
    case Repo.get_by(MailSender, name: name) do
      nil ->
        case %MailSender{} |> MailSender.changeset(%{name: name}) |> Repo.insert() do
          {:ok, sender} -> sender
          # a concurrent insert won
          {:error, _} -> Repo.get_by!(MailSender, name: name)
        end

      sender ->
        sender
    end
  end

  @doc "A sender row by id, or nil."
  @spec get_sender(integer()) :: MailSender.t() | nil
  def get_sender(id), do: Repo.get(MailSender, id)

  # -- audit log ----------------------------------------------------------------------

  @doc "Append a mail log row (`event` and the fields of `MailLog`)."
  @spec log(map()) :: {:ok, MailLog.t()} | {:error, Ecto.Changeset.t()}
  def log(attrs) do
    attrs = Map.put_new(attrs, :at, DateTime.utc_now())
    %MailLog{} |> MailLog.changeset(attrs) |> Repo.insert()
  end

  @doc """
  Search the mail log, newest first. Options: `:event`, `:character_id`
  (sender or recipient), `:sender_id`, `:recipient_id`, `:text` (subject,
  message, sender or recipient name), `:item_id` (an attachment of that item),
  `:admin_account_id`, `:from`, `:to`, `:limit` (default 100), `:offset`.
  """
  @spec search_log(keyword()) :: [MailLog.t()]
  def search_log(opts \\ []) do
    from(l in MailLog,
      order_by: [desc: l.at, desc: l.id],
      limit: ^Keyword.get(opts, :limit, 100),
      offset: ^Keyword.get(opts, :offset, 0)
    )
    |> filter_log(opts)
    |> Repo.all()
  end

  @doc "How many log rows match `search_log/1`'s filters."
  @spec count_log(keyword()) :: non_neg_integer()
  def count_log(opts \\ []) do
    from(l in MailLog) |> filter_log(opts) |> Repo.aggregate(:count)
  end

  defp filter_log(query, opts) do
    Enum.reduce(opts, query, fn
      {:event, v}, q when v not in [nil, ""] ->
        where(q, [l], l.event == ^v)

      {:character_id, v}, q when is_integer(v) ->
        where(q, [l], l.recipient_id == ^v or (l.sender_id == ^v and l.sender_type == 0))

      {:sender_id, v}, q when is_integer(v) ->
        where(q, [l], l.sender_id == ^v)

      {:recipient_id, v}, q when is_integer(v) ->
        where(q, [l], l.recipient_id == ^v)

      {:admin_account_id, v}, q when is_integer(v) ->
        where(q, [l], l.admin_account_id == ^v)

      {:text, v}, q when is_binary(v) and v != "" ->
        like = "%" <> String.replace(v, ["\\", "%", "_"], &"\\#{&1}") <> "%"

        where(
          q,
          [l],
          ilike(l.subject, ^like) or ilike(l.message, ^like) or ilike(l.sender_name, ^like) or
            ilike(l.recipient_name, ^like)
        )

      {:item_id, v}, q when is_integer(v) ->
        where(
          q,
          [l],
          fragment(
            "EXISTS (SELECT 1 FROM unnest(?) a WHERE (a->>'item_id')::int = ?)",
            l.attachments,
            ^v
          )
        )

      {:from, %DateTime{} = v}, q ->
        where(q, [l], l.at >= ^v)

      {:to, %DateTime{} = v}, q ->
        where(q, [l], l.at <= ^v)

      _, q ->
        q
    end)
  end

  @doc "`%{account_id => email}` of the admins who appear in the log."
  @spec admin_emails([integer()]) :: %{integer() => String.t()}
  def admin_emails([]), do: %{}

  def admin_emails(ids) do
    Repo.all(from(a in BezgelorDb.Schema.Account, where: a.id in ^ids, select: {a.id, a.email}))
    |> Map.new()
  end

  # -- templates ----------------------------------------------------------------------

  @doc "Saved admin templates, by name."
  @spec list_templates() :: [MailTemplate.t()]
  def list_templates, do: Repo.all(from(t in MailTemplate, order_by: t.name))

  @doc "A template by id, or nil."
  @spec get_template(integer()) :: MailTemplate.t() | nil
  def get_template(id), do: Repo.get(MailTemplate, id)

  @doc "Create a template."
  @spec create_template(map()) :: {:ok, MailTemplate.t()} | {:error, Ecto.Changeset.t()}
  def create_template(attrs),
    do: %MailTemplate{} |> MailTemplate.changeset(attrs) |> Repo.insert()

  @doc "Update a template."
  @spec update_template(MailTemplate.t(), map()) ::
          {:ok, MailTemplate.t()} | {:error, Ecto.Changeset.t()}
  def update_template(template, attrs),
    do: template |> MailTemplate.changeset(attrs) |> Repo.update()

  @doc "Delete a template."
  @spec delete_template(MailTemplate.t()) :: {:ok, MailTemplate.t()} | {:error, term()}
  def delete_template(template), do: Repo.delete(template)
end
