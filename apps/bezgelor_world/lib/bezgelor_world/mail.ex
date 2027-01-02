defmodule BezgelorWorld.Mail do
  @moduledoc """
  In-game mail, ported from NexusForever `MailManager` (docs/research/2026-10-11-mail.md).

  The operations a player's connection runs (`send_mail/2`, `take_attachment/2`,
  `take_cash/2`, `pay_cod/2`, `return_mail/2`, `delete_mail/2`, `mark_read/2`,
  `take_all/2`) and the ones the server runs (`send_system/2`, `send_system_many/3`).

  NexusForever keeps mail in memory and writes it when the character saves, so
  an item can sit in two places for up to a minute. Here every operation is one
  database transaction that moves the item or credits and changes the mail
  together, with each mail state change a compare-and-set
  (`BezgelorDb.Mail`): a duplicated request, a crash or a disconnect midway
  can't duplicate or lose either. The audit log (`mail_log`) is written in the
  same transaction.

  Each player operation returns the packet structs to reply with, in order;
  recipients who are online are told through `BezgelorWorld.Mail.Service`
  after the commit. The pure rules are `BezgelorWorld.Mail.Rules`.

  `ctx` is `%{character_id, character_name, at_mailbox?, near_mailbox?}` where
  `at_mailbox?` is a function from a mailbox unit id to "that unit is a mailbox
  in range" and `near_mailbox?` says whether any mailbox is in range (the
  handler knows the zone and the player's position).
  """

  import Bitwise, only: [|||: 2]

  alias BezgelorData.{RandomStats, ScaledItems, Store}
  alias BezgelorDb.{Characters, ItemNumber, Repo}
  alias BezgelorDb.Inventory, as: DbInventory
  alias BezgelorDb.Mail, as: Db
  alias BezgelorDb.Schema.Mail, as: MailRow
  alias BezgelorWorld.{EconomyEvents, Inventory, Runecrafting, Vendor}
  alias BezgelorWorld.Mail.{Rules, Service}
  alias BezgelorWorld.Social.Moderation

  alias BezgelorProtocol.Packets.World.{
    ServerCombatReward,
    ServerMailResult,
    ServerMailTakeAttachment,
    ServerMailUnavailable
  }

  require Logger

  @type ctx :: %{
          character_id: integer(),
          character_name: String.t(),
          at_mailbox?: (non_neg_integer() -> boolean()),
          near_mailbox?: (-> boolean())
        }

  # CurrencyType.Credits
  @credits 1

  # -- sending ---------------------------------------------------------------------------

  @doc """
  ClientMailSend: validate (`Rules.check_send/2`), then in one transaction take
  the postage and credits, remove the attached items from the bags and store
  the mail. Replies with the credits update, the item deletions and
  `ServerMailResult` (action 1, mail id 0 as NexusForever sends it).
  """
  @spec send_mail(ctx(), map()) :: [struct()]
  def send_mail(ctx, req) do
    cid = ctx.character_id

    if Service.allow_send?(cid) do
      do_send(ctx, req)
    else
      refuse(ctx, :send, :mail_busy, "rate limited")
      [send_result(0, :mail_busy)]
    end
  end

  # The client names a mailbox only when items are attached. Without any it sends unit 0, even
  # beside one, so credits are checked against whichever mailbox is in reach.
  defp send_at_mailbox?(ctx, %{item_guids: [], credits: credits}) when credits > 0,
    do: ctx.near_mailbox?.()

  defp send_at_mailbox?(ctx, req), do: ctx.at_mailbox?.(req.mailbox_unit_id)

  defp do_send(ctx, req) do
    cid = ctx.character_id
    recipient = Characters.get_character_by_name(String.trim(req.name))
    model = Inventory.load(cid)

    items =
      Enum.map(req.item_guids, fn guid ->
        %{guid: guid, item: Inventory.get_item_by_guid(model, guid)}
      end)

    facts = %{
      recipient: recipient && %{id: recipient.id},
      sender_id: cid,
      at_mailbox?: send_at_mailbox?(ctx, req),
      items: items,
      sell_credits: Enum.map(items, &sell_credits/1),
      credits: Map.get(DbInventory.money(cid), @credits, 0),
      recipient_mail_count: if(recipient, do: Db.count(recipient.id), else: 0),
      blocked?: blocked?(recipient, cid),
      same_account?: items != [] and same_account?(recipient, cid)
    }

    case Rules.check_send(req, facts) do
      {:error, reason} ->
        refuse(ctx, :send, reason, "to #{inspect(req.name)}")
        [send_result(0, reason)]

      {:ok, plan} ->
        # A shadow-muted sender pays and sees the mail sent; it is held back from the recipient.
        held_by = Moderation.shadow_mute(cid)

        case store_player_mail(ctx, req, plan, model, recipient, held_by && held_by.id) do
          {:ok, mail, balance, inventory_packets, item_deltas} ->
            if held_by == nil do
              mail_events(:sent, ctx, mail, recipient.id, %{
                kind: :player,
                credits: req.credits,
                items: length(req.item_guids),
                cod: req.cash_on_delivery
              })
            end

            EconomyEvents.currency(cid, @credits, -plan.postage, nil, :mail_postage, %{mail_id: mail.id})
            EconomyEvents.currency(cid, @credits, -req.credits, balance, :mail_send, %{mail_id: mail.id})
            EconomyEvents.items(cid, item_deltas, :mail_send, %{mail_id: mail.id})

            Logger.info(
              "[Mail] #{ctx.character_name} (#{cid}) sent mail #{mail.id} to #{recipient.name} " <>
                "(#{recipient.id}): #{length(req.item_guids)} item(s), #{req.credits} credits, " <>
                "COD #{req.cash_on_delivery}, #{plan.speed}"
            )

            if held_by == nil, do: Service.push(recipient.id, [mail.id])

            currency =
              if plan.postage + req.credits > 0,
                do: [ServerCombatReward.currency(@credits, balance)],
                else: []

            currency ++ inventory_packets ++ [send_result(0, :ok)]

          {:error, reason} ->
            refuse(ctx, :send, reason, "transaction failed")
            [send_result(0, error_atom(reason))]
        end
    end
  end

  # One transaction: credits, items, mail, log.
  defp store_player_mail(ctx, req, plan, model, recipient, held_mute_id) do
    now = DateTime.utc_now()

    tx(ctx, fn ->
      balance =
        case Db.adjust_credits(ctx.character_id, -(plan.postage + req.credits)) do
          {:ok, balance} -> balance
          {:error, :insufficient_funds} -> Repo.rollback(:mail_insufficient_funds)
        end

      {model, taken} =
        Enum.reduce(req.item_guids, {model, []}, fn guid, {model, taken} ->
          case Inventory.take_whole(model, guid, :mail) do
            {:ok, model, item} -> {model, [item | taken]}
            {:error, _} -> Repo.rollback(:mail_invalid_inventory_slot)
          end
        end)

      inventory_packets =
        case Inventory.commit(model, emit: false) do
          {:ok, packets} -> packets
          {:error, reason} -> Repo.rollback(reason)
        end

      attrs = %{
        recipient_id: recipient.id,
        sender_type: Rules.sender_player(),
        sender_id: ctx.character_id,
        sender_name: ctx.character_name,
        subject: req.subject,
        message: req.message,
        currency_type: Rules.credits(),
        currency_amount:
          if(req.cash_on_delivery > 0, do: req.cash_on_delivery, else: req.credits),
        is_cash_on_delivery: req.cash_on_delivery > 0,
        flags: 0,
        delivery_time: Rules.speed_value(plan.speed),
        create_time: now,
        deliver_at: Rules.deliver_at(now, plan.speed),
        expires_at: if(held_mute_id, do: nil, else: Rules.expires_at(now, :default)),
        held_mute_id: held_mute_id
      }

      attachments = taken |> Enum.reverse() |> Enum.map(&attachment_attrs/1)
      mail = insert!(attrs, attachments)
      log!("sent", mail, recipient.name, if(held_mute_id, do: %{held: true}, else: %{}), now)
      {mail, balance, inventory_packets, Inventory.item_deltas(model)}
    end)
    |> case do
      {:ok, {mail, balance, packets, deltas}} -> {:ok, mail, balance, packets, deltas}
      {:error, reason} -> {:error, reason}
    end
  end

  defp attachment_attrs(item) do
    stored = item.stored

    %{
      item_id: item.item_id,
      quantity: item.quantity,
      max_stack: item.info.max_stack,
      durability: Map.get(stored, :durability) || 100,
      max_durability: Map.get(stored, :max_durability) || 100,
      bound: Map.get(stored, :bound) || false,
      charges: Map.get(stored, :charges),
      random_seed: Inventory.kept_number(item),
      enchant_id: Map.get(stored, :enchant_id),
      gem_ids: Map.get(stored, :gem_ids) || [],
      circuit: Map.get(stored, :circuit),
      runes:
        Runecrafting.kept_runes(
          Map.merge(ScaledItems.carry(stored), %{id: item.id, item_id: item.item_id}),
          Map.get(stored, :runes)
        ),
      imbuement_progress: Map.get(stored, :imbuement_progress) || 0
    }
    |> Map.merge(ScaledItems.carry(stored))
  end

  # The item's stack at its vendor sell price, in credits (for instant postage).
  defp sell_credits(%{item: nil}), do: 0

  defp sell_credits(%{item: item}) do
    # An item the client tables don't know has no price.
    case Store.get(:items, item.item_id) do
      {:ok, _} ->
        saved = item.stored |> Map.put(:item_id, item.item_id) |> ScaledItems.saved()

        item.item_id
        |> Vendor.sell_price(saved)
        |> Enum.filter(fn {type, _} -> type == @credits end)
        |> Enum.map(fn {_, amount} -> amount * item.quantity end)
        |> Enum.sum()

      :error ->
        0
    end
  end

  # Is the recipient another character on the sender's account? Account tradeable items
  # (`Trade.Rules.account_tradeable?/1`) may then be attached although they are soulbound.
  defp same_account?(nil, _sender_id), do: false

  defp same_account?(recipient, sender_id) do
    case Characters.get_character(sender_id) do
      %{account_id: account_id} when is_integer(account_id) -> recipient.account_id == account_id
      _ -> false
    end
  end

  # Extension point for the ignore list (friends port): "recipient ignores sender".
  defp blocked?(_recipient, _sender_id), do: false

  # -- reading ---------------------------------------------------------------------------

  @doc "ClientMailOpen: mark mails read. No reply."
  @spec mark_read(ctx(), [integer()]) :: [struct()]
  def mark_read(ctx, ids) do
    Db.mark_read(ctx.character_id, ids)
    []
  end

  # -- taking ----------------------------------------------------------------------------

  @doc """
  ClientMailTakeAttachment: the attachment at `index` goes into the first free
  bag slot (never merged, as NexusForever's `AddItem`). Refused while the mail
  is an unpaid COD. Reply: the item packets and `ServerMailTakeAttachment`.
  """
  @spec take_attachment(ctx(), map()) :: [struct()]
  def take_attachment(ctx, %{mail_id: mail_id, index: index} = req) do
    result =
      tx(ctx, fn ->
        mail = lock_deliverable!(ctx, mail_id)
        require_mailbox!(ctx, req.mailbox_unit_id)
        if Rules.unpaid_cod?(mail), do: Repo.rollback(:mail_insufficient_funds)

        attachment =
          Enum.find(mail.attachments, &(&1.index == index)) || Repo.rollback(:mail_no_attachment)

        model = Inventory.load(ctx.character_id)

        model =
          case Inventory.add(
                 model,
                 attachment.item_id,
                 attachment.quantity,
                 :mail,
                 item_attrs(attachment)
               ) do
            {:ok, model} -> model
            {:error, :item_inventory_full} -> Repo.rollback(:item_inventory_full)
          end

        case Db.claim_attachment(mail.id, index) do
          {:ok, _} -> :ok
          :none -> Repo.rollback(:mail_no_attachment)
        end

        packets =
          case Inventory.commit(model, emit: false) do
            {:ok, packets} -> packets
            {:error, reason} -> Repo.rollback(reason)
          end

        log!("attachment_taken", mail, nil, %{index: index}, DateTime.utc_now(),
          attachments: [attachment],
          credits: 0
        )

        {packets, mail, attachment}
      end)

    case result do
      {:ok, {packets, mail, attachment}} ->
        mail_events(:taken, ctx, mail, nil, %{items: 1, credits: 0})
        # Loot that came by mail because the bags were full still counts as loot.
        reason = taken_reason(mail)
        EconomyEvents.items(ctx.character_id, [{attachment.item_id, attachment.quantity}], reason, %{mail_id: mail.id})

        Logger.info(
          "[Mail] #{ctx.character_name} (#{ctx.character_id}) took attachment #{index} of mail #{mail_id}"
        )

        packets ++ [%ServerMailTakeAttachment{mail_id: mail_id, result: :ok, index: index}]

      {:error, reason} ->
        refuse(ctx, :take_attachment, reason, "mail #{mail_id} index #{index}")
        [%ServerMailTakeAttachment{mail_id: mail_id, result: error_atom(reason), index: index}]
    end
  end

  defp item_attrs(a) do
    %{
      durability: a.durability,
      max_durability: a.max_durability,
      bound: a.bound,
      charges: a.charges,
      random_seed: ItemNumber.kept(a),
      enchant_id: a.enchant_id,
      gem_ids: a.gem_ids,
      circuit: a.circuit,
      runes: a.runes,
      imbuement_progress: a.imbuement_progress
    }
    |> Map.merge(ScaledItems.carry(a))
  end

  @doc """
  ClientMailTakeCash: collect the credits sent with a (non-COD) mail. Reply:
  the credits update and `ServerMailResult` (action 2).
  """
  @spec take_cash(ctx(), map()) :: [struct()]
  def take_cash(ctx, %{mail_id: mail_id} = req) do
    result =
      tx(ctx, fn ->
        mail = lock_deliverable!(ctx, mail_id)
        require_mailbox!(ctx, req.mailbox_unit_id)

        amount =
          case Db.claim_credits(mail) do
            {:ok, amount} -> amount
            :already -> Repo.rollback(:mail_no_attachment)
          end

        {:ok, balance} = Db.adjust_credits(ctx.character_id, amount)
        log!("credits_taken", mail, nil, %{}, DateTime.utc_now(), credits: amount)
        {amount, balance, mail}
      end)

    case result do
      {:ok, {amount, balance, mail}} ->
        mail_events(:taken, ctx, mail, nil, %{items: 0, credits: amount})
        EconomyEvents.currency(ctx.character_id, @credits, amount, balance, taken_reason(mail), %{mail_id: mail.id})

        Logger.info(
          "[Mail] #{ctx.character_name} (#{ctx.character_id}) took #{amount} credits from mail #{mail_id}"
        )

        [ServerCombatReward.currency(@credits, balance), cash_result(2, mail_id, :ok)]

      {:error, reason} ->
        refuse(ctx, :take_cash, reason, "mail #{mail_id}")
        [cash_result(2, mail_id, error_atom(reason))]
    end
  end

  @doc """
  ClientMailTakeAllFromSelection (not in NexusForever): per mail, the credits
  then every attachment in order, each its own transaction; stops at the first
  full bag. A COD that isn't paid is skipped.
  """
  @spec take_all(ctx(), map()) :: [struct()]
  def take_all(ctx, %{mail_ids: ids, mailbox_unit_id: unit}) do
    {packets, _full?} =
      Enum.reduce(ids, {[], false}, fn
        _id, {acc, true} ->
          {acc, true}

        id, {acc, false} ->
          case Db.get_mail(id) do
            %MailRow{recipient_id: cid} = mail when cid == ctx.character_id ->
              {more, full?} = take_all_one(ctx, mail, unit)
              {acc ++ more, full?}

            _ ->
              {acc ++ [cash_result(2, id, :mail_does_not_exist)], false}
          end
      end)

    packets
  end

  defp take_all_one(ctx, mail, unit) do
    cash =
      if Rules.uncollected_credits(mail) > 0,
        do: take_cash(ctx, %{mail_id: mail.id, mailbox_unit_id: unit}),
        else: []

    if Rules.unpaid_cod?(mail) do
      {cash, false}
    else
      # A take moves the later attachments up one index (as the client's list does), so the next
      # one to take is always at the first place.
      Enum.reduce_while(mail.attachments, {cash, false}, fn _att, {acc, _} ->
        packets = take_attachment(ctx, %{mail_id: mail.id, index: 0, mailbox_unit_id: unit})

        case List.last(packets) do
          %ServerMailTakeAttachment{result: :item_inventory_full} ->
            {:halt, {acc ++ packets, true}}

          %ServerMailTakeAttachment{result: :ok} ->
            {:cont, {acc ++ packets, false}}

          _ ->
            {:halt, {acc ++ packets, false}}
        end
      end)
    end
  end

  # -- COD -------------------------------------------------------------------------------

  @doc """
  ClientMailPayCod: pay the cash on delivery. The credits go to the sender in
  a mail of their own (NexusForever: "Cash from: <subject>", instant, from the
  payer), the COD is cleared and the mail can no longer be returned. Reply:
  the credits update and `ServerMailResult` (action 3).
  """
  @spec pay_cod(ctx(), map()) :: [struct()]
  def pay_cod(ctx, %{mail_id: mail_id} = req) do
    result =
      tx(ctx, fn ->
        mail = lock_deliverable!(ctx, mail_id)
        require_mailbox!(ctx, req.mailbox_unit_id)
        unless Rules.unpaid_cod?(mail), do: Repo.rollback(:mail_does_not_exist)

        balance =
          case Db.adjust_credits(ctx.character_id, -mail.currency_amount) do
            {:ok, balance} -> balance
            {:error, :insufficient_funds} -> Repo.rollback(:mail_insufficient_funds)
          end

        :ok = if(Db.pay_cod(mail) == :ok, do: :ok, else: Repo.rollback(:mail_busy))

        now = DateTime.utc_now()
        seller = Characters.get_character(mail.sender_id)

        payment =
          insert!(
            %{
              recipient_id: mail.sender_id,
              sender_type: Rules.sender_player(),
              sender_id: ctx.character_id,
              sender_name: ctx.character_name,
              subject: "Cash from: " <> mail.subject,
              message: "",
              currency_type: Rules.credits(),
              currency_amount: mail.currency_amount,
              flags: Rules.flag_not_returnable(),
              create_time: now,
              deliver_at: now,
              expires_at: Rules.expires_at(now, :default)
            },
            []
          )

        log!("cod_paid", mail, seller && seller.name, %{payment_mail_id: payment.id}, now,
          cod: mail.currency_amount
        )

        {payment, balance, mail.currency_amount}
      end)

    case result do
      {:ok, {payment, balance, amount}} ->
        telemetry(:cod_paid, %{credits: amount}, %{})
        EconomyEvents.currency(ctx.character_id, @credits, -amount, balance, :cod, %{mail_id: mail_id})

        Logger.info(
          "[Mail] #{ctx.character_name} (#{ctx.character_id}) paid COD #{amount} on mail #{mail_id}"
        )

        Service.push(payment.recipient_id, [payment.id])
        [ServerCombatReward.currency(@credits, balance), cash_result(3, mail_id, :ok)]

      {:error, reason} ->
        refuse(ctx, :pay_cod, reason, "mail #{mail_id}")
        [cash_result(3, mail_id, error_atom(reason))]
    end
  end

  # -- return and delete -----------------------------------------------------------------

  @doc """
  ClientMailReturn (also refusing a COD): back to the sender, who gets it
  again as a returned mail from the player returning it. Not possible once
  anything was taken or paid, for system mail, or when the sender is gone.
  Reply: `ServerMailUnavailable` and `ServerMailResult` (action 1).
  """
  @spec return_mail(ctx(), map()) :: [struct()]
  def return_mail(ctx, %{mail_id: mail_id}) do
    result =
      tx(ctx, fn ->
        mail = lock_deliverable!(ctx, mail_id)
        unless Rules.returnable?(mail), do: Repo.rollback(:mail_cannot_return)
        sender = Characters.get_character(mail.sender_id) || Repo.rollback(:mail_cannot_return)
        if sender.id == ctx.character_id, do: Repo.rollback(:mail_cannot_return)

        now = DateTime.utc_now()

        {:ok, returned} =
          Db.return_mail(mail, %{id: ctx.character_id, name: ctx.character_name},
            now: now,
            expires_at: Rules.expires_at(now, :default)
          )

        log!("returned", returned, sender.name, %{}, now)
        {returned, sender}
      end)

    case result do
      {:ok, {returned, sender}} ->
        telemetry(:returned, %{items: length(returned.attachments)}, %{})

        Logger.info(
          "[Mail] #{ctx.character_name} (#{ctx.character_id}) returned mail #{mail_id} to #{sender.name}"
        )

        Service.push(sender.id, [mail_id])
        [%ServerMailUnavailable{mail_id: mail_id}, send_result(mail_id, :ok)]

      {:error, reason} ->
        refuse(ctx, :return, reason, "mail #{mail_id}")
        [send_result(mail_id, error_atom(reason))]
    end
  end

  @doc """
  ClientMailDelete (one or several): only mail with nothing left to collect
  (the client only offers Delete then; NexusForever doesn't check, so a
  modified client could destroy items). Reply per mail: `ServerMailUnavailable`
  and `ServerMailResult` (action 5).
  """
  @spec delete_mail(ctx(), [integer()]) :: [struct()]
  def delete_mail(ctx, ids) do
    Enum.flat_map(ids, fn id ->
      result =
        tx(ctx, fn ->
          mail = lock_deliverable!(ctx, id)
          unless Rules.can_delete?(mail), do: Repo.rollback(:mail_cannot_delete)
          :ok = Db.delete_mail(id, ctx.character_id)
          mail
        end)

      case result do
        {:ok, _mail} ->
          telemetry(:deleted, %{count: 1}, %{by: :player})
          [%ServerMailUnavailable{mail_id: id}, cash_result(5, id, :ok)]

        {:error, reason} ->
          refuse(ctx, :delete, reason, "mail #{id}")
          [cash_result(5, id, error_atom(reason))]
      end
    end)
  end

  # -- system mail -----------------------------------------------------------------------

  @doc """
  Mail from the server to a character: quest and event rewards, GM compensation.

  Options:
    * `:sender` - `{:name, "Quartermaster"}` (default `{:name, "Server"}`; shown
      as a GM mail from that name), or `{:creature, creature_id}` (an NPC; the
      client names it from Creature2)
    * `:subject`, `:message` - text; or `:subject_text_id`, `:message_text_id`
      (LocalizedText ids the client translates)
    * `:credits` - credits to collect
    * `:items` - `[{item_id, count}]` (counts above a stack's size become several
      attachments; at most #{Rules.max_attachments()} attachments)
    * `:expires` - `:default` (30 days), `:never`, `{:days, n}`
    * `:speed` - `:instant` (default), `:hour`, `:day`
    * `:admin_account_id` - the admin who sent it (the log says `admin_sent`)
    * `:source` - what sent it, for the log (`"quest"`, `"admin"`, ...)

  System mail can't be returned or replied to, and ignores the inbox limit and
  the send rate limit. `{:ok, mail}` or `{:error, reason}`.
  """
  @spec send_system(integer(), keyword()) :: {:ok, MailRow.t()} | {:error, term()}
  def send_system(character_id, opts) do
    with {:ok, recipient} <- fetch_character(character_id),
         {:ok, attachments} <- build_attachments(Keyword.get(opts, :items, [])),
         :ok <- check_system(opts) do
      now = DateTime.utc_now()
      speed = Keyword.get(opts, :speed, :instant)
      expires = Keyword.get(opts, :expires, :default)
      credits = Keyword.get(opts, :credits, 0)

      tx(fn ->
        {sender_type, sender_id, sender_name, creature_id} =
          system_sender(Keyword.get(opts, :sender))

        attrs = %{
          recipient_id: recipient.id,
          sender_type: sender_type,
          sender_id: sender_id,
          sender_name: sender_name,
          creature_id: creature_id,
          subject: Keyword.get(opts, :subject, ""),
          message: Keyword.get(opts, :message, ""),
          text_entry_subject: Keyword.get(opts, :subject_text_id, 0),
          text_entry_message: Keyword.get(opts, :message_text_id, 0),
          currency_type: Rules.credits(),
          currency_amount: credits,
          flags: Rules.flag_not_returnable() ||| Rules.expiry_flags(expires),
          delivery_time: Rules.speed_value(speed),
          create_time: now,
          deliver_at: Rules.deliver_at(now, speed),
          expires_at: Rules.expires_at(now, expires)
        }

        mail = insert!(attrs, attachments)
        admin = Keyword.get(opts, :admin_account_id)

        log!(
          if(admin, do: "admin_sent", else: "sent"),
          mail,
          recipient.name,
          %{source: to_string(Keyword.get(opts, :source, "system"))},
          now, admin: admin)

        mail
      end)
      |> case do
        {:ok, mail} ->
          mail_events(:sent, %{character_id: nil}, mail, recipient.id, %{
            kind: if(Keyword.get(opts, :admin_account_id), do: :admin, else: :system),
            credits: credits,
            items: length(attachments),
            source: to_string(Keyword.get(opts, :source, "system")),
            account_id: Keyword.get(opts, :admin_account_id)
          })

          Logger.info(
            "[Mail] system mail #{mail.id} to #{recipient.name} (#{recipient.id}) from " <>
              "#{inspect(mail.sender_name || mail.creature_id)}: #{length(attachments)} attachment(s), #{credits} credits"
          )

          # Inside a caller's transaction the mail can only be read once that has ended.
          Repo.after_transaction(fn -> Service.push(recipient.id, [mail.id]) end)
          {:ok, mail}

        {:error, reason} ->
          Logger.warning("[Mail] system mail to #{recipient.id} failed: #{inspect(reason)}")
          {:error, reason}
      end
    else
      {:error, reason} = error ->
        Logger.warning("[Mail] system mail to #{character_id} refused: #{inspect(reason)}")
        error
    end
  end

  @doc """
  Loot that found no place in the bags, by mail. `item` is what it had when it dropped: of that the `random_seed`, which
  its random stats follow from, and the level of a copy with one of its own (`ScaledItems`) go with it.
  """
  @spec send_loot(integer(), pos_integer(), pos_integer(), map()) :: {:ok, MailRow.t()} | {:error, term()}
  def send_loot(character_id, item_id, count, item \\ %{}) do
    send_system(character_id,
      sender: {:name, "Loot"},
      subject: "Loot: your bags were full",
      message: "This was waiting for you when your bags were full.",
      items: [Map.merge(item, %{item_id: item_id, quantity: count})],
      source: "loot"
    )
  end

  @doc "What a player won with a roll after they had left (`BezgelorWorld.Zone.Loot`); `item` as for `send_loot/4`."
  @spec send_won(integer(), pos_integer(), pos_integer(), map()) :: {:ok, MailRow.t()} | {:error, term()}
  def send_won(character_id, item_id, count, item \\ %{}) do
    send_system(character_id,
      sender: {:name, "Loot"},
      subject: "Loot: you won a roll",
      message: "You won this with your roll after you had left.",
      items: [Map.merge(item, %{item_id: item_id, quantity: count})],
      source: "loot"
    )
  end

  @doc "Check system mail options without sending: `:ok` or `{:error, reason}` (as `send_system/2` would)."
  @spec validate_system(keyword()) :: :ok | {:error, term()}
  def validate_system(opts) do
    with {:ok, _attachments} <- build_attachments(Keyword.get(opts, :items, [])),
         do: check_system(opts)
  end

  @doc """
  `send_system/2` to each of `character_ids`. `%{sent: n, failed: [{id, reason}]}`.
  """
  @spec send_system_many([integer()], keyword()) :: %{sent: non_neg_integer(), failed: list()}
  def send_system_many(character_ids, opts) do
    Enum.reduce(character_ids, %{sent: 0, failed: []}, fn id, acc ->
      case send_system(id, opts) do
        {:ok, _} -> %{acc | sent: acc.sent + 1}
        {:error, reason} -> %{acc | failed: [{id, reason} | acc.failed]}
      end
    end)
  end

  defp fetch_character(id) do
    case Characters.get_character(id) do
      nil -> {:error, :no_such_character}
      character -> {:ok, character}
    end
  end

  defp check_system(opts) do
    credits = Keyword.get(opts, :credits, 0)
    subject? = Keyword.get(opts, :subject, "") != "" or Keyword.get(opts, :subject_text_id, 0) > 0

    cond do
      not is_integer(credits) or credits < 0 -> {:error, :invalid_credits}
      not subject? -> {:error, :no_subject}
      true -> :ok
    end
  end

  # [{item_id, count}] (or maps) -> attachment attrs, split into stacks. A map may carry the item's own level
  # (`BezgelorData.ScaledItems`): refused on an item whose level is fixed, as the inventory would not use it. It may
  # carry the item's number too; a new item with random stats draws its own here, each stack another.
  defp build_attachments(items) do
    items
    |> Enum.map(&normalize_item/1)
    |> Enum.reduce_while({:ok, []}, fn
      {item_id, count, own}, {:ok, acc}
      when is_integer(item_id) and is_integer(count) and count > 0 ->
        {number, level} = Map.split(own, [:random_seed])

        case {Store.get(:items, item_id), own_level(item_id, level)} do
          {{:ok, item}, {:ok, level}} ->
            max = max(Map.get(item, :max_stack_count) || 1, 1)

            new =
              for stack <- stacks(item_id, count, max),
                  do: item_id |> RandomStats.new_item(number) |> Map.merge(stack) |> Map.merge(level)

            {:cont, {:ok, acc ++ new}}

          {{:ok, _item}, {:error, reason}} ->
            {:halt, {:error, {reason, item_id}}}

          {:error, _} ->
            {:halt, {:error, {:unknown_item, item_id}}}
        end

      {item_id, count, _level}, _ ->
        {:halt, {:error, {:invalid_item, {item_id, count}}}}

      other, _ ->
        {:halt, {:error, {:invalid_item, other}}}
    end)
    |> case do
      {:ok, list} when length(list) > 10 -> {:error, :too_many_attachments}
      other -> other
    end
  end

  defp normalize_item({id, count}), do: {id, count, %{}}

  defp normalize_item(%{item_id: id, quantity: count} = item),
    do: {id, count, Map.merge(ScaledItems.carry(item), Map.take(item, [:random_seed]))}

  defp normalize_item(%{"item_id" => id, "quantity" => count}), do: {id, count, %{}}
  defp normalize_item(other), do: other

  defp own_level(item_id, level) do
    cond do
      Enum.all?(level, fn {_field, value} -> value == nil end) -> {:ok, %{}}
      saved = ScaledItems.saved(Map.put(level, :item_id, item_id)) -> {:ok, saved}
      true -> {:error, :invalid_item_level}
    end
  end

  defp stacks(item_id, count, max) do
    full = div(count, max)
    rest = rem(count, max)

    List.duplicate(%{item_id: item_id, quantity: max, max_stack: max}, full) ++
      if(rest > 0, do: [%{item_id: item_id, quantity: rest, max_stack: max}], else: [])
  end

  # {sender_type, sender_id, sender_name, creature_id}
  defp system_sender({:creature, creature_id}), do: {Rules.sender_creature(), 0, nil, creature_id}

  defp system_sender({:name, name}) do
    sender = Db.sender_for_name(name)
    {Rules.sender_gm(), Rules.system_identity(sender.id), name, 0}
  end

  defp system_sender(nil), do: system_sender({:name, "Server"})

  # -- helpers ---------------------------------------------------------------------------

  # Run in a transaction; a `Repo.rollback(reason)` gives `{:error, reason}`.
  # With the player's context, its queued write-behind writes (loot) land first.
  defp tx(%{character_id: cid}, fun), do: BezgelorDb.WriteBehind.after_flush(cid, fn -> tx(fun) end)

  defp tx(fun) do
    Repo.transaction(fun)
  rescue
    error ->
      Logger.error(
        "[Mail] transaction failed: " <> Exception.format(:error, error, __STACKTRACE__)
      )

      {:error, :mail_failed_to_create}
  end

  # The recipient's own mail that has arrived and not expired, locked.
  defp lock_deliverable!(ctx, mail_id) do
    now = DateTime.utc_now()

    case Db.lock_mail(mail_id, ctx.character_id) do
      nil ->
        Repo.rollback(:mail_does_not_exist)

      mail ->
        if mail.held_mute_id == nil and Rules.delivered?(mail, now) and not Rules.expired?(mail, now),
          do: mail,
          else: Repo.rollback(:mail_does_not_exist)
    end
  end

  defp require_mailbox!(ctx, unit_id) do
    if unit_id != 0 and ctx.at_mailbox?.(unit_id),
      do: :ok,
      else: Repo.rollback(:mail_mailbox_out_of_range)
  end

  defp insert!(attrs, attachments) do
    case Db.insert_mail(attrs, attachments) do
      {:ok, mail} -> mail
      {:error, changeset} -> Repo.rollback({:invalid_mail, changeset})
    end
  end

  # Append to the audit log; `extra` may carry :credits, :cod, :attachments, :admin.
  defp log!(event, %MailRow{} = mail, recipient_name, details, now, extra \\ []) do
    attachments = Keyword.get(extra, :attachments, mail.attachments)

    {:ok, _} =
      Db.log(%{
        at: now,
        event: event,
        mail_id: mail.id,
        sender_type: mail.sender_type,
        sender_id: mail.sender_id,
        sender_name: mail.sender_name,
        recipient_id: mail.recipient_id,
        recipient_name: recipient_name || character_name(mail.recipient_id),
        subject: mail.subject,
        message: mail.message,
        credits: Keyword.get(extra, :credits, uncollected_for_log(mail)),
        cod:
          Keyword.get(
            extra,
            :cod,
            if(mail.is_cash_on_delivery, do: mail.currency_amount, else: 0)
          ),
        attachments: Enum.map(attachments, &Rules.logged/1),
        admin_account_id: Keyword.get(extra, :admin),
        details: stringify(details)
      })

    :ok
  end

  defp uncollected_for_log(%MailRow{is_cash_on_delivery: true}), do: 0
  defp uncollected_for_log(%MailRow{currency_amount: amount}), do: amount

  defp stringify(map), do: Map.new(map, fn {k, v} -> {to_string(k), v} end)

  defp character_name(id) do
    case Characters.get_character(id) do
      nil -> nil
      character -> character.name
    end
  end

  defp send_result(mail_id, result),
    do: %ServerMailResult{
      action: ServerMailResult.action_send(),
      mail_id: mail_id,
      result: result
    }

  defp cash_result(action, mail_id, result),
    do: %ServerMailResult{action: action, mail_id: mail_id, result: result}

  # Rollback reasons are MailError atoms; anything else is a failure to store.
  defp error_atom(reason) when is_atom(reason) do
    if reason in BezgelorProtocol.Packets.World.MailError.atoms(),
      do: reason,
      else: :mail_failed_to_create
  end

  defp error_atom(_), do: :mail_failed_to_create

  defp refuse(ctx, action, reason, detail) do
    Logger.warning(
      "[Mail] #{ctx.character_name} (#{ctx.character_id}) #{action} refused: #{inspect(reason)} (#{detail})"
    )

    telemetry(:refused, %{count: 1}, %{action: action, reason: reason})
  end

  defp telemetry(event, measurements, metadata),
    do: :telemetry.execute([:bezgelor, :mail, event], measurements, metadata)

  # mail.sent / mail.taken on the event stream (which fires the same telemetry events):
  # metadata only, never the subject or text. The recipient is a participant.
  defp mail_events(:sent, ctx, mail, recipient_id, attrs) do
    Bezgelor.Events.emit(
      :mail_sent,
      Map.merge(attrs, %{
        character_id: ctx.character_id,
        mail_id: mail.id,
        participant_character_ids: List.wrap(recipient_id),
        recipient_character_id: recipient_id
      })
    )
  end

  defp mail_events(:taken, ctx, mail, _recipient, attrs) do
    sender = if mail.sender_type == Rules.sender_player(), do: mail.sender_id

    Bezgelor.Events.emit(
      :mail_taken,
      Map.merge(attrs, %{
        character_id: ctx.character_id,
        mail_id: mail.id,
        participant_character_ids: List.wrap(sender),
        sender_character_id: sender
      })
    )
  end

  defp loot_mail?(mail), do: mail.sender_type != Rules.sender_player() and mail.sender_name == "Loot"

  # Proceeds, refunds and goods from the commodity exchange and auction house are
  # `market` on the event stream (the credits and items they paid in were `sink: market`).
  defp market_mail?(mail),
    do: mail.sender_type != Rules.sender_player() and mail.sender_name in BezgelorWorld.Marketplace.sender_names()

  defp taken_reason(mail) do
    cond do
      loot_mail?(mail) -> :loot
      market_mail?(mail) -> :market
      true -> :mail
    end
  end
end
