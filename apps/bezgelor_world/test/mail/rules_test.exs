defmodule BezgelorWorld.Mail.RulesTest do
  @moduledoc "The pure rules of mail: validation, postage, COD, delivery, expiry, wire form."
  use ExUnit.Case, async: true

  alias BezgelorDb.Schema.{Character, Mail, MailAttachment}
  alias BezgelorWorld.Mail.Rules

  @now ~U[2026-10-11 12:00:00.000000Z]

  defp req(extra \\ %{}) do
    Map.merge(
      %{
        name: "Robot",
        realm: "",
        subject: "Hi",
        message: "Body",
        credits: 0,
        cash_on_delivery: 0,
        delivery_speed: 1,
        mailbox_unit_id: 0,
        item_guids: []
      },
      extra
    )
  end

  defp item(guid, extra \\ %{}) do
    %{
      guid: guid,
      item:
        Map.merge(
          %{id: guid, item_id: 100 + guid, location: 1, quantity: 1, stored: %{bound: false}},
          extra
        )
    }
  end

  defp facts(extra \\ %{}) do
    Map.merge(
      %{
        recipient: %{id: 2},
        sender_id: 1,
        at_mailbox?: true,
        items: [],
        sell_credits: [],
        credits: 100_000,
        recipient_mail_count: 0,
        blocked?: false
      },
      extra
    )
  end

  defp mail(extra \\ %{}) do
    struct!(
      Mail,
      Map.merge(
        %{
          id: 9,
          recipient_id: 2,
          sender_type: 0,
          sender_id: 1,
          subject: "S",
          message: "M",
          currency_type: 1,
          currency_amount: 0,
          is_cash_on_delivery: false,
          has_paid_or_collected_currency: false,
          flags: 0,
          delivery_time: 0,
          create_time: @now,
          deliver_at: @now,
          expires_at: DateTime.add(@now, 30 * 86_400),
          attachments: []
        },
        extra
      )
    )
  end

  defp attachment(extra \\ %{}) do
    struct!(MailAttachment, Map.merge(%{index: 0, item_id: 50, quantity: 2, charges: nil}, extra))
  end

  describe "check_send/2" do
    test "a plain text mail passes and costs GameFormula 860" do
      assert {:ok, %{postage: 50}} = Rules.check_send(req(), facts())
    end

    test "the delivery speed applies to attachments only: text and credits go instantly" do
      assert {:ok, %{speed: :instant}} = Rules.check_send(req(%{delivery_speed: 1}), facts())

      assert {:ok, %{speed: :instant}} =
               Rules.check_send(req(%{delivery_speed: 2, credits: 100}), facts())

      assert {:ok, %{speed: :hour}} =
               Rules.check_send(
                 req(%{delivery_speed: 1, item_guids: [1]}),
                 facts(%{items: [item(1)], sell_credits: [0]})
               )
    end

    test "the delivery speed must be 0, 1 or 2" do
      assert {:error, :mail_invalid_delivery_speed} =
               Rules.check_send(req(%{delivery_speed: 3}), facts())
    end

    test "the recipient must exist and not be the sender" do
      assert {:error, :mail_cannot_find_player} =
               Rules.check_send(req(), facts(%{recipient: nil}))

      assert {:error, :mail_cannot_mail_self} =
               Rules.check_send(req(), facts(%{recipient: %{id: 1}}))
    end

    test "a character with the longest allowed name gets mail" do
      longest = Character.name_length_range().last

      assert {:ok, _} = Rules.check_send(req(%{name: String.duplicate("a", longest)}), facts())

      assert {:error, :mail_cannot_find_player} =
               Rules.check_send(req(%{name: String.duplicate("a", longest + 1)}), facts())
    end

    test "a blocked sender is squelched" do
      assert {:error, :mail_squelched} = Rules.check_send(req(), facts(%{blocked?: true}))
    end

    test "text: both parts needed, bounded, no control characters" do
      assert {:error, :mail_invalid_text} = Rules.check_send(req(%{subject: ""}), facts())
      assert {:error, :mail_invalid_text} = Rules.check_send(req(%{message: ""}), facts())

      assert {:error, :mail_invalid_text} =
               Rules.check_send(req(%{subject: String.duplicate("x", 129)}), facts())

      assert {:error, :mail_invalid_text} =
               Rules.check_send(req(%{message: String.duplicate("x", 4097)}), facts())

      assert {:error, :mail_invalid_text} = Rules.check_send(req(%{message: "a\u0007b"}), facts())
      assert {:ok, _} = Rules.check_send(req(%{message: "line one\nline two\ttab"}), facts())
      assert {:ok, _} = Rules.check_send(req(%{subject: String.duplicate("é", 128)}), facts())
    end

    test "a COD and a gift are exclusive; a COD needs an attachment" do
      assert {:error, :mail_cannot_have_cod_and_gift} =
               Rules.check_send(
                 req(%{cash_on_delivery: 5, credits: 5}),
                 facts(%{items: [item(1)]})
               )

      assert {:error, :mail_failed_to_create} =
               Rules.check_send(req(%{cash_on_delivery: 5}), facts())

      assert {:ok, _} =
               Rules.check_send(
                 req(%{cash_on_delivery: 5, item_guids: [1]}),
                 facts(%{items: [item(1)]})
               )
    end

    test "attachments and credits need a mailbox in range" do
      assert {:error, :mail_mailbox_out_of_range} =
               Rules.check_send(req(), facts(%{items: [item(1)], at_mailbox?: false}))

      assert {:error, :mail_mailbox_out_of_range} =
               Rules.check_send(req(%{credits: 10}), facts(%{at_mailbox?: false}))

      assert {:ok, _} = Rules.check_send(req(), facts(%{at_mailbox?: false}))
    end

    test "attached items must be the sender's, in the bags, once each, and not bound" do
      assert {:error, :mail_invalid_inventory_slot} =
               Rules.check_send(req(), facts(%{items: [%{guid: 5, item: nil}]}))

      assert {:error, :mail_invalid_inventory_slot} =
               Rules.check_send(req(), facts(%{items: [item(1, %{location: 0})]}))

      assert {:error, :mail_invalid_inventory_slot} =
               Rules.check_send(req(), facts(%{items: [item(1), item(1)]}))

      assert {:error, :mail_cannot_transfer_item} =
               Rules.check_send(req(), facts(%{items: [item(1, %{stored: %{bound: true}})]}))
    end

    test "bind-on-equip gear (Item2 bind bit 0x10) can be sent until it is equipped" do
      boe =
        Enum.find(
          BezgelorData.Store.list(:items),
          &(Bitwise.band(&1.bind_flags, 0x10) != 0 and Bitwise.band(&1.bind_flags, 0x08) == 0 and &1.flags == 0)
        )

      assert {:ok, _} =
               Rules.check_send(
                 req(),
                 facts(%{items: [item(1, %{item_id: boe.id, stored: %{bound: false}})]})
               )
    end

    test "bind-on-pickup gear is refused although its row is not bound (Item2 bind_flags 0x08)" do
      items = BezgelorData.Store.list(:items)
      bop = Enum.find(items, &(Bitwise.band(&1.bind_flags, 0x08) != 0))
      plain = Enum.find(items, &(Bitwise.band(&1.bind_flags, 0x18) == 0 and &1.flags == 0))

      assert {:error, :mail_cannot_transfer_item} =
               Rules.check_send(
                 req(),
                 facts(%{items: [item(1, %{item_id: bop.id, stored: %{bound: false}})]})
               )

      assert {:ok, _} =
               Rules.check_send(
                 req(),
                 facts(%{items: [item(1, %{item_id: plain.id, stored: %{bound: false}})]})
               )
    end

    test "at most ten attachments" do
      many = for i <- 1..11, do: item(i)

      assert {:error, :mail_cannot_send_attachments} =
               Rules.check_send(req(), facts(%{items: many}))

      assert {:ok, _} = Rules.check_send(req(), facts(%{items: Enum.take(many, 10)}))
    end

    test "a full inbox refuses player mail" do
      assert {:error, :mail_failed_to_create} =
               Rules.check_send(req(), facts(%{recipient_mail_count: Rules.max_inbox()}))
    end

    test "postage plus credits must be affordable" do
      assert {:error, :mail_insufficient_funds} = Rules.check_send(req(), facts(%{credits: 49}))
      assert {:ok, _} = Rules.check_send(req(), facts(%{credits: 50}))

      assert {:error, :mail_insufficient_funds} =
               Rules.check_send(req(%{credits: 1000}), facts(%{credits: 1049}))

      assert {:ok, _} = Rules.check_send(req(%{credits: 1000}), facts(%{credits: 1050}))
    end

    test "checks run in order: speed, text, recipient, ..." do
      assert {:error, :mail_invalid_delivery_speed} =
               Rules.check_send(req(%{delivery_speed: 3, subject: ""}), facts(%{recipient: nil}))

      assert {:error, :mail_invalid_text} =
               Rules.check_send(req(%{subject: ""}), facts(%{recipient: nil}))
    end
  end

  describe "postage (NexusForever CalculateMailCost, GameFormula 860-863)" do
    test "no items: 50 whatever the speed" do
      for speed <- [:instant, :hour, :day], do: assert(Rules.postage(speed, []) == 50)
    end

    test "instant: 1000 plus a 16th (0.0625) of each item's sell price" do
      assert Rules.postage(:instant, [160]) == 1010
      assert Rules.postage(:instant, [160, 320]) == 1030
      assert Rules.postage(:instant, [15]) == 1000
    end

    test "hour: 100 plus 200 per item; day: 50 plus 50 per item" do
      assert Rules.postage(:hour, [999, 999]) == 500
      assert Rules.postage(:day, [999, 999, 999]) == 200
    end
  end

  describe "delivery and expiry times" do
    test "instant now, hour in 1 h, day in 24 h (GameFormula 862/863)" do
      assert Rules.deliver_at(@now, :instant) == @now
      assert DateTime.diff(Rules.deliver_at(@now, :hour), @now) == 3600
      assert DateTime.diff(Rules.deliver_at(@now, :day), @now) == 86_400
    end

    test "mail lasts 30 days unless it never expires" do
      assert DateTime.diff(Rules.expires_at(@now, :default), @now) == 30 * 86_400
      assert DateTime.diff(Rules.expires_at(@now, {:days, 2}), @now) == 2 * 86_400
      assert Rules.expires_at(@now, :never) == nil
      assert Rules.expiry_flags(:never) == 0x20
      assert Rules.expiry_flags(:default) == 0
    end

    test "expired? and delivered?" do
      m = mail(%{deliver_at: DateTime.add(@now, 60), expires_at: DateTime.add(@now, 120)})
      refute Rules.delivered?(m, @now)
      assert Rules.delivered?(m, DateTime.add(@now, 60))
      refute Rules.expired?(m, DateTime.add(@now, 119))
      assert Rules.expired?(m, DateTime.add(@now, 120))
      refute Rules.expired?(mail(%{expires_at: nil}), DateTime.add(@now, 10 * 365 * 86_400))
    end

    test "days left (negative once expired, 0 when never)" do
      assert_in_delta Rules.expiry_days_left(mail(), @now), 30.0, 0.001

      assert Rules.expiry_days_left(mail(%{expires_at: DateTime.add(@now, -43_200)}), @now) ==
               -0.5

      assert Rules.expiry_days_left(mail(%{expires_at: nil}), @now) == 0.0
    end
  end

  describe "what is in a mail" do
    test "attachments, a gift and an unpaid COD are contents" do
      refute Rules.has_contents?(mail())
      assert Rules.has_contents?(mail(%{attachments: [attachment()]}))
      assert Rules.has_contents?(mail(%{currency_amount: 10}))
      assert Rules.has_contents?(mail(%{currency_amount: 10, is_cash_on_delivery: true}))
    end

    test "collected credits and a paid COD are not" do
      refute Rules.has_contents?(
               mail(%{currency_amount: 10, has_paid_or_collected_currency: true})
             )

      refute Rules.has_contents?(
               mail(%{
                 currency_amount: 10,
                 is_cash_on_delivery: true,
                 has_paid_or_collected_currency: true
               })
             )
    end

    test "credits to collect exclude a COD" do
      assert Rules.uncollected_credits(mail(%{currency_amount: 10})) == 10

      assert Rules.uncollected_credits(mail(%{currency_amount: 10, is_cash_on_delivery: true})) ==
               0

      assert Rules.unpaid_cod?(mail(%{currency_amount: 10, is_cash_on_delivery: true}))
      refute Rules.unpaid_cod?(mail(%{currency_amount: 10}))
    end

    test "only empty mail can be deleted" do
      assert Rules.can_delete?(mail())
      refute Rules.can_delete?(mail(%{attachments: [attachment()]}))
      refute Rules.can_delete?(mail(%{currency_amount: 5}))
    end

    test "returnable: a player's mail not flagged, with a real sender" do
      assert Rules.returnable?(mail())
      refute Rules.returnable?(mail(%{flags: 0x08}))
      refute Rules.returnable?(mail(%{sender_type: 1, sender_id: 0}))
      refute Rules.returnable?(mail(%{sender_type: 2, sender_id: 0x4000_0000_0000_0001}))
    end
  end

  describe "expiry_action/2" do
    test "empty mail is deleted" do
      assert Rules.expiry_action(mail(), true) == :delete
    end

    test "a player's mail with contents goes back to a living sender" do
      assert Rules.expiry_action(mail(%{attachments: [attachment()]}), true) == :return
      assert Rules.expiry_action(mail(%{currency_amount: 5}), true) == :return

      assert Rules.expiry_action(
               mail(%{
                 currency_amount: 5,
                 is_cash_on_delivery: true,
                 attachments: [attachment()]
               }),
               true
             ) == :return
    end

    test "otherwise the contents are destroyed (and logged)" do
      assert Rules.expiry_action(mail(%{attachments: [attachment()]}), false) == :delete

      assert Rules.expiry_action(mail(%{attachments: [attachment()], flags: 0x08}), true) ==
               :delete

      assert Rules.expiry_action(mail(%{attachments: [attachment()], sender_type: 2}), true) ==
               :delete
    end
  end

  describe "rate_limit/3" do
    test "ten per minute, sliding" do
      limit = {10, 60_000}

      {history, last} =
        Enum.reduce(1..10, {[], nil}, fn i, {h, _} ->
          {true, h} = Rules.rate_limit(h, i * 1000, limit)
          {h, i}
        end)

      assert last == 10
      assert {false, ^history} = Rules.rate_limit(history, 20_000, limit)
      # the oldest send leaves the window
      assert {true, new} = Rules.rate_limit(history, 61_500, limit)
      assert length(new) == 10
    end
  end

  describe "to_wire/2" do
    test "a player's mail with a gift and attachments" do
      m =
        mail(%{
          currency_amount: 77,
          flags: 0x02,
          subject: "Hello",
          attachments: [attachment(%{item_id: 55, quantity: 3, charges: 4})]
        })

      wire = Rules.to_wire(m, @now)
      assert wire.mail_id == 9
      assert wire.sender_type == 0
      assert wire.sender == {1, 1}
      assert wire.subject == "Hello"
      assert wire.currency_sent_amount == 77
      assert wire.cost_on_delivery_amount == 0
      assert wire.currency_sent_type == 0
      assert wire.flags == 0x02
      assert_in_delta wire.expiry_days, 30.0, 0.001
      assert wire.attachments == [%{item_id: 55, stack_count: 3, charges: 4}]
    end

    test "an unpaid COD shows the cost and no credits; collected credits show nothing" do
      cod = Rules.to_wire(mail(%{currency_amount: 500, is_cash_on_delivery: true}), @now)
      assert {cod.cost_on_delivery_amount, cod.currency_sent_amount} == {500, 0}

      paid =
        Rules.to_wire(
          mail(%{
            currency_amount: 500,
            is_cash_on_delivery: true,
            has_paid_or_collected_currency: true
          }),
          @now
        )

      assert {paid.cost_on_delivery_amount, paid.currency_sent_amount} == {0, 0}

      taken =
        Rules.to_wire(mail(%{currency_amount: 500, has_paid_or_collected_currency: true}), @now)

      assert taken.currency_sent_amount == 0
    end

    test "a creature's mail is named by creature and has no sender identity" do
      wire = Rules.to_wire(mail(%{sender_type: 1, sender_id: 0, creature_id: 1234}), @now)
      assert wire.from_creature_id == 1234
      assert wire.sender == {0, 0}
    end

    test "a GM mail carries the synthetic identity" do
      id = Rules.system_identity(3)
      wire = Rules.to_wire(mail(%{sender_type: 2, sender_id: id}), @now)
      assert wire.sender == {1, id}
      assert wire.from_creature_id == 0
      assert Rules.system_sender_row(id) == 3
      assert Rules.system_sender_row(12_345) == nil
    end

    test "the exchange's and the auction house's mail carries the identity that names them" do
      for type <- [4, 5] do
        m = mail(%{sender_type: type, sender_id: Rules.system_identity(3)})
        wire = Rules.to_wire(m, @now)
        assert wire.sender_type == type
        assert wire.sender == {1, Rules.system_identity(3)}
        assert wire.from_creature_id == 0
        refute Rules.returnable?(m)
      end
    end

    test "localized text ids replace the text" do
      wire = Rules.to_wire(mail(%{text_entry_subject: 77, text_entry_message: 78}), @now)

      assert {wire.subject, wire.message, wire.subject_string_id, wire.body_string_id} ==
               {"", "", 77, 78}
    end

    test "mail that never expires carries the NoExpiry flag" do
      assert Rules.to_wire(mail(%{expires_at: nil}), @now).flags == 0x20
    end
  end

  test "the GameFormula values in the client tables are the ones the rules assume" do
    {:ok, _} = Application.ensure_all_started(:bezgelor_data)
    alias BezgelorData.Store
    assert {:ok, %{dataint0: 50}} = Store.get_game_formula(860)
    assert {:ok, %{dataint0: 1000, datafloat01: 0.0625}} = Store.get_game_formula(861)
    assert {:ok, %{dataint0: 100, dataint01: 200}} = Store.get_game_formula(862)
    assert {:ok, %{dataint0: 50, dataint01: 50, datafloat0: 1.0}} = Store.get_game_formula(863)
    assert {:ok, %{datafloat0: 20.0}} = Store.get_game_formula(237)
  end
end
