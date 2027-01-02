defmodule BezgelorWorld.Mail.Rules do
  @moduledoc """
  The pure rules of mail: what a request may do, what it costs, when mail
  arrives and expires, and how a stored mail looks to the client. No process
  state and no database; `BezgelorWorld.Mail` gathers the facts and applies the
  results in one transaction.

  Ported from NexusForever `MailManager`/`MailItem` where it has logic;
  deviations and designed values are in `docs/design/designed-values.md`
  (area "Mail") and `docs/research/2026-10-11-mail.md`.
  """

  import Bitwise

  alias BezgelorData.Store
  alias BezgelorDb.ItemNumber
  alias BezgelorDb.Schema.{Character, Mail}
  alias BezgelorProtocol.Packets.World.NetworkItem

  # NexusForever MailFlag
  @flag_read 0x02
  @flag_saved 0x04
  @flag_not_returnable 0x08
  @flag_no_expiry 0x20

  # NexusForever SenderType
  @sender_player 0
  @sender_creature 1
  @sender_gm 2

  # NexusForever CurrencyType.Credits
  @credits 1

  # GM mail's sender identity: this plus the mail_senders row id. Far above any
  # character id.
  @system_identity_base 0x4000_0000_0000_0000

  # Designed limits (docs/design/designed-values.md, "Mail").
  @max_attachments 10
  @max_subject 128
  @max_message 4_096
  @max_name Character.name_length_range().last
  @default_expiry_days 30
  @max_inbox 200
  @send_limit {10, 60_000}

  @doc "Realm id used in mail identities."
  def realm_id, do: BezgelorCore.Realm.id()
  @doc "First id of the synthetic identities of system senders."
  def system_identity_base, do: @system_identity_base
  @doc "Attachments per mail (the client's `GetAttachmentMaxCount`; GameFormula 864)."
  def max_attachments, do: @max_attachments
  @doc "MailFlag IsRead."
  def flag_read, do: @flag_read
  @doc "MailFlag IsSaved."
  def flag_saved, do: @flag_saved
  @doc "MailFlag NotReturnable."
  def flag_not_returnable, do: @flag_not_returnable
  @doc "MailFlag NoExpiry."
  def flag_no_expiry, do: @flag_no_expiry
  @doc "SenderType Player."
  def sender_player, do: @sender_player
  @doc "SenderType Creature."
  def sender_creature, do: @sender_creature
  @doc "SenderType GM."
  def sender_gm, do: @sender_gm
  @doc "CurrencyType of mailed credits."
  def credits, do: @credits

  @doc "Mails a character may hold before player mail to them is refused."
  def max_inbox, do: Application.get_env(:bezgelor_world, :mail_max_inbox, @max_inbox)

  @doc "`{count, window_ms}`: how many mails a player may send per window."
  def send_limit, do: Application.get_env(:bezgelor_world, :mail_send_limit, @send_limit)

  @doc "Days mail lasts."
  def expiry_days,
    do: Application.get_env(:bezgelor_world, :mail_expiry_days, @default_expiry_days)

  # -- delivery speed and postage ---------------------------------------------------------

  @doc "DeliverySpeed from the wire value: `{:ok, :instant | :hour | :day}` or `:error`."
  @spec speed(non_neg_integer()) :: {:ok, :instant | :hour | :day} | :error
  def speed(0), do: {:ok, :instant}
  def speed(1), do: {:ok, :hour}
  def speed(2), do: {:ok, :day}
  def speed(_), do: :error

  @doc "The wire value of a delivery speed."
  def speed_value(:instant), do: 0
  def speed_value(:hour), do: 1
  def speed_value(:day), do: 2

  # GameFormula entries (the client's MailSystemLib.GetSendCost reads the same):
  # 860 text only, 861 instant, 862 hour, 863 day.
  @formula_defaults %{
    860 => %{dataint0: 50, dataint01: 0, datafloat0: 0.0, datafloat01: 0.0},
    861 => %{dataint0: 1000, dataint01: 0, datafloat0: 0.0, datafloat01: 0.0625},
    862 => %{dataint0: 100, dataint01: 200, datafloat0: 0.041667, datafloat01: 0.0},
    863 => %{dataint0: 50, dataint01: 50, datafloat0: 1.0, datafloat01: 0.0}
  }

  defp formula(id) do
    case Store.get_game_formula(id) do
      {:ok, f} -> f
      _ -> Map.fetch!(@formula_defaults, id)
    end
  rescue
    ArgumentError -> Map.fetch!(@formula_defaults, id)
  end

  @doc """
  The postage in copper (NexusForever `CalculateMailCost`): no items cost
  GameFormula 860 whatever the speed; with items the speed's formula (861
  instant, 862 hour, 863 day) gives a base, a price per item, and for instant
  delivery a share of each item's vendor sell price in credits.

  `sell_credits` is the vendor sell price in credits of each attached item
  (the whole stack).
  """
  @spec postage(:instant | :hour | :day, [non_neg_integer()]) :: non_neg_integer()
  def postage(_speed, []), do: formula(860).dataint0

  def postage(speed, sell_credits) do
    f =
      formula(
        case speed do
          :instant -> 861
          :hour -> 862
          :day -> 863
        end
      )

    Enum.reduce(sell_credits, f.dataint0, fn sell, cost ->
      cost + f.dataint01 + trunc(sell * (f.datafloat01 || 0.0))
    end)
  end

  @doc """
  When a mail sent at `now` arrives. Instant is immediate; the others wait
  GameFormula 862/863 `datafloat0` days (an hour, a day); NexusForever hardcodes
  the same.
  """
  @spec deliver_at(DateTime.t(), :instant | :hour | :day) :: DateTime.t()
  def deliver_at(now, :instant), do: now

  def deliver_at(now, speed) do
    days = formula(if(speed == :hour, do: 862, else: 863)).datafloat0
    DateTime.add(now, round(days * 86_400), :second)
  end

  # -- expiry -------------------------------------------------------------------------------

  @doc """
  When a mail created at `now` expires: `:default` is `expiry_days/0` from
  `now`, `:never` is nil (and the NoExpiry flag), `{:days, n}` is `n` days.
  """
  @spec expires_at(DateTime.t(), :default | :never | {:days, number()}) :: DateTime.t() | nil
  def expires_at(now, :default), do: expires_at(now, {:days, expiry_days()})
  def expires_at(_now, :never), do: nil
  def expires_at(now, {:days, days}), do: DateTime.add(now, round(days * 86_400), :second)

  @doc "Flags a new mail gets for an expiry policy."
  def expiry_flags(:never), do: @flag_no_expiry
  def expiry_flags(_), do: 0

  @doc """
  What expiry does to a mail: `:delete` (nothing of value, or nobody to give it
  back to; what it held is destroyed, the log keeps it) or `:return` (a player's
  mail with something in it goes back to its sender).
  """
  @spec expiry_action(Mail.t(), boolean()) :: :delete | :return
  def expiry_action(%Mail{} = mail, sender_alive?) do
    cond do
      not has_contents?(mail) -> :delete
      returnable?(mail) and sender_alive? -> :return
      true -> :delete
    end
  end

  # -- state of a stored mail ---------------------------------------------------------

  @doc "Does the mail hold anything to collect: attachments, credits, or a COD to settle?"
  def has_contents?(%Mail{} = mail) do
    mail.attachments != [] or uncollected_credits(mail) > 0 or unpaid_cod?(mail)
  end

  @doc "An unpaid cash on delivery."
  def unpaid_cod?(%Mail{} = m),
    do: m.is_cash_on_delivery and not m.has_paid_or_collected_currency and m.currency_amount > 0

  @doc "Credits still to collect (a gift, not a COD)."
  def uncollected_credits(%Mail{} = m) do
    if m.is_cash_on_delivery or m.has_paid_or_collected_currency, do: 0, else: m.currency_amount
  end

  @doc "May the mail be returned to its sender (NexusForever: not flagged NotReturnable; here also a player sender)?"
  def returnable?(%Mail{} = m),
    do:
      m.sender_type == @sender_player and m.sender_id > 0 and
        (m.flags &&& @flag_not_returnable) == 0

  @doc "Has the mail arrived (its delivery time passed)?"
  def delivered?(%Mail{deliver_at: at}, now), do: DateTime.compare(at, now) != :gt

  @doc "Has the mail expired?"
  def expired?(%Mail{expires_at: nil}, _now), do: false
  def expired?(%Mail{expires_at: at}, now), do: DateTime.compare(at, now) != :gt

  @doc "Can the recipient delete it (the client only enables Delete on an empty mail)?"
  def can_delete?(%Mail{} = m), do: not has_contents?(m)

  # -- sending ---------------------------------------------------------------------------

  @doc """
  Validate a player's ClientMailSend against the facts the caller gathered.

  `req` is `ClientMail.read(:client_mail_send, ...)`. `facts`:

    * `:recipient` - the character called `req.name` (`%{id: id}`) or nil
    * `:sender_id`
    * `:at_mailbox?` - the request's mailbox unit is a mailbox in range
    * `:items` - one `%{guid, item}` per attached guid, `item` the inventory
      model item (nil when the sender has no such item); an item has
      `:location` (1 = bags), `:item_id`, `:stored` (`bound`)
    * `:sell_credits` - each attached item's vendor sell price in credits
    * `:credits` - the sender's credits
    * `:recipient_mail_count`, `:blocked?`
    * `:same_account?` - the recipient is another character on the sender's
      account (missing counts as false)

  `{:ok, %{speed, postage}}` or `{:error, reason}` with the `MailError` atom
  the client is told. Checks run in NexusForever's order, with the designed
  ones added.
  """
  @spec check_send(map(), map()) :: {:ok, map()} | {:error, atom()}
  def check_send(req, facts) do
    items = facts.items
    attach? = items != []

    with {:ok, speed} <- check_speed(req.delivery_speed),
         :ok <- check_text(req.name, req.subject, req.message),
         :ok <- check_recipient(facts.recipient, facts.sender_id),
         :ok <- check_not_blocked(facts[:blocked?]),
         :ok <- check_cod(req, attach?),
         :ok <- check_mailbox(attach? or req.credits > 0, facts.at_mailbox?),
         :ok <- check_items(items, facts[:same_account?] == true),
         :ok <- check_inbox(facts[:recipient_mail_count] || 0),
         postage = postage(speed, facts[:sell_credits] || []),
         :ok <- check_funds(facts.credits, postage + req.credits) do
      {:ok, %{speed: effective_speed(speed, attach?), postage: postage}}
    end
  end

  # The delivery speed applies to attached items only. Without attachments the
  # client disables its speed buttons but still sends the default (Hour), and the
  # postage is the text rate whatever the speed, so text and credits go instantly.
  defp effective_speed(speed, true), do: speed
  defp effective_speed(_speed, false), do: :instant

  defp check_speed(value) do
    case speed(value) do
      {:ok, speed} -> {:ok, speed}
      :error -> {:error, :mail_invalid_delivery_speed}
    end
  end

  # The client refuses an empty subject or body; text is wide-string UTF-8 here.
  defp check_text(name, subject, message) do
    cond do
      String.length(name) > @max_name -> {:error, :mail_cannot_find_player}
      subject == "" or message == "" -> {:error, :mail_invalid_text}
      String.length(subject) > @max_subject -> {:error, :mail_invalid_text}
      String.length(message) > @max_message -> {:error, :mail_invalid_text}
      not printable?(subject) or not printable?(message) -> {:error, :mail_invalid_text}
      true -> :ok
    end
  end

  # No control characters (newline and tab are fine in a body).
  defp printable?(text), do: not String.match?(text, ~r/[\x00-\x08\x0B\x0C\x0E-\x1F\x7F]/)

  defp check_recipient(nil, _sender), do: {:error, :mail_cannot_find_player}
  defp check_recipient(%{id: id}, id), do: {:error, :mail_cannot_mail_self}
  defp check_recipient(_recipient, _sender), do: :ok

  defp check_not_blocked(true), do: {:error, :mail_squelched}
  defp check_not_blocked(_), do: :ok

  # NexusForever: COD and a gift are exclusive; a COD needs an attachment.
  defp check_cod(%{cash_on_delivery: cod, credits: credits}, attach?) do
    cond do
      cod > 0 and credits > 0 -> {:error, :mail_cannot_have_cod_and_gift}
      cod > 0 and not attach? -> {:error, :mail_failed_to_create}
      true -> :ok
    end
  end

  defp check_mailbox(false, _at_mailbox?), do: :ok
  defp check_mailbox(true, true), do: :ok
  defp check_mailbox(true, false), do: {:error, :mail_mailbox_out_of_range}

  defp check_items(items, same_account?) do
    guids = Enum.map(items, & &1.guid)

    cond do
      length(items) > @max_attachments ->
        {:error, :mail_cannot_send_attachments}

      length(Enum.uniq(guids)) != length(guids) ->
        {:error, :mail_invalid_inventory_slot}

      Enum.any?(items, &(&1.item == nil or &1.item.location != 1)) ->
        {:error, :mail_invalid_inventory_slot}

      Enum.any?(items, &(soulbound?(&1.item) and not account_move?(&1.item, same_account?))) ->
        {:error, :mail_cannot_transfer_item}

      true ->
        :ok
    end
  end

  # The row's `bound` or the item's bind-on-pickup bit (Trade.Rules.soulbound?/2).
  defp soulbound?(%{item_id: item_id, stored: stored}),
    do: BezgelorWorld.Trade.Rules.soulbound?(item_id, Map.get(stored, :bound) == true)

  # A soulbound item that is account tradeable (Item2 flags 0x40000) may go to another
  # character on the sender's account, and to nobody else.
  defp account_move?(_item, false), do: false

  defp account_move?(%{item_id: item_id}, true),
    do: BezgelorWorld.Trade.Rules.account_tradeable?(item_id)

  defp check_inbox(count),
    do: if(count >= max_inbox(), do: {:error, :mail_failed_to_create}, else: :ok)

  defp check_funds(have, need) when have >= need, do: :ok
  defp check_funds(_have, _need), do: {:error, :mail_insufficient_funds}

  # -- rate limit -----------------------------------------------------------------------

  @doc """
  Sliding-window rate limit. `history` is the sender's earlier send times (ms,
  monotonic); `{allowed?, history'}` with `now` added when allowed.
  """
  @spec rate_limit([integer()], integer(), {pos_integer(), pos_integer()}) ::
          {boolean(), [integer()]}
  def rate_limit(history, now, {count, window}) do
    recent = Enum.filter(history, &(&1 > now - window))
    if length(recent) >= count, do: {false, recent}, else: {true, [now | recent]}
  end

  # -- wire --------------------------------------------------------------------------------

  @doc """
  A stored mail (attachments preloaded) as a `ServerMailAvailable` mail map
  (NexusForever `MailItem.Build`): credits to collect only until collected,
  a COD only until paid, the days left to expiry, and the sender's identity
  (a player or GM; creatures are named by `from_creature_id`).
  """
  @spec to_wire(Mail.t(), DateTime.t()) :: map()
  def to_wire(%Mail{} = m, now) do
    player? = m.sender_type in [@sender_player, @sender_gm]

    %{
      mail_id: m.id,
      sender_type: m.sender_type,
      content_type: 0,
      subject: if(m.text_entry_subject > 0, do: "", else: m.subject),
      message: if(m.text_entry_message > 0, do: "", else: m.message),
      subject_string_id: m.text_entry_subject,
      body_string_id: m.text_entry_message,
      from_creature_id: if(player?, do: 0, else: m.creature_id),
      currency_sent_type: m.currency_type - 1,
      currency_sent_amount: uncollected_credits(m),
      cost_on_delivery_amount: if(unpaid_cod?(m), do: m.currency_amount, else: 0),
      expiry_days: expiry_days_left(m, now),
      flags: wire_flags(m),
      sender: {if(player?, do: realm_id(), else: 0), if(player?, do: m.sender_id, else: 0)},
      attachments: Enum.map(m.attachments, &attachment_wire/1)
    }
  end

  defp wire_flags(%Mail{expires_at: nil, flags: flags}), do: flags ||| @flag_no_expiry
  defp wire_flags(%Mail{flags: flags}), do: flags

  defp attachment_wire(a) do
    %{item_id: a.item_id, stack_count: a.quantity, charges: a.charges || 0}
    |> Map.merge(NetworkItem.state_fields(a))
  end

  @doc """
  An attachment as the mail log keeps it: the item, how many, and its number (`BezgelorDb.ItemNumber`), so that one a
  game master restores has the random stats it had.
  """
  @spec logged(map()) :: %{String.t() => integer()}
  def logged(attachment) do
    item = %{"item_id" => attachment.item_id, "quantity" => attachment.quantity}

    case ItemNumber.kept(attachment) do
      nil -> item
      number -> Map.put(item, "random_seed", number)
    end
  end

  @doc "Days until a mail expires (negative once expired; 0 when it never does)."
  @spec expiry_days_left(Mail.t(), DateTime.t()) :: float()
  def expiry_days_left(%Mail{expires_at: nil}, _now), do: 0.0

  def expiry_days_left(%Mail{expires_at: at}, now),
    do: DateTime.diff(at, now, :millisecond) / 86_400_000

  @doc "The identity id of a system sender row."
  def system_identity(sender_row_id), do: @system_identity_base + sender_row_id

  @doc "The system sender row id of an identity id, or nil for a character."
  def system_sender_row(id) when id > @system_identity_base, do: id - @system_identity_base
  def system_sender_row(_), do: nil
end
