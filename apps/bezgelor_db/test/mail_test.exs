defmodule BezgelorDb.MailTest do
  @moduledoc """
  Mail persistence: stored mail and attachments, and the compare-and-set state
  changes that keep items and credits from being duplicated or lost.
  """
  use ExUnit.Case

  alias BezgelorDb.{Accounts, Characters, Inventory, Mail, Repo}

  @moduletag :database

  setup do
    case Repo.start_link([]) do
      {:ok, _pid} -> :ok
      {:error, {:already_started, _pid}} -> :ok
    end

    :ok = Ecto.Adapters.SQL.Sandbox.checkout(Repo)
    Ecto.Adapters.SQL.Sandbox.mode(Repo, {:shared, self()})

    {:ok, alice: character("Alice"), bob: character("Bob")}
  end

  defp character(prefix) do
    email = "mail_test#{System.unique_integer([:positive])}@test.com"
    {:ok, account} = Accounts.create_account(email, "password123")

    realm =
      List.first(BezgelorDb.Realms.list_realms()) ||
        elem(
          BezgelorDb.Realms.create_realm(%{
            name: "MailRealm#{System.unique_integer([:positive])}",
            address: "127.0.0.1",
            port: 24000,
            type: :pve
          }),
          1
        )

    {:ok, character} =
      Characters.create_character(account.id, %{
        realm_id: realm.id,
        name: "#{prefix}#{System.unique_integer([:positive])}",
        sex: 0,
        race: 1,
        class: 1,
        faction_id: 167,
        world_id: 1,
        world_zone_id: 1
      })

    character
  end

  defp attrs(to, from, extra \\ %{}) do
    now = DateTime.utc_now()

    Map.merge(
      %{
        recipient_id: to.id,
        sender_type: 0,
        sender_id: from.id,
        sender_name: from.name,
        subject: "Hello",
        message: "World",
        create_time: now,
        deliver_at: now,
        expires_at: DateTime.add(now, 30 * 86_400, :second)
      },
      extra
    )
  end

  defp items(n), do: for(i <- 1..n, do: %{item_id: 1000 + i, quantity: i, max_stack: 10})

  describe "storing" do
    test "a mail keeps its attachments in order with indexes 0, 1, 2", %{alice: a, bob: b} do
      {:ok, mail} = Mail.insert_mail(attrs(b, a), items(3))

      assert Enum.map(mail.attachments, &{&1.index, &1.item_id, &1.quantity}) ==
               [{0, 1001, 1}, {1, 1002, 2}, {2, 1003, 3}]

      assert Mail.get_mail(mail.id).subject == "Hello"
    end

    test "an attachment carries the item state", %{alice: a, bob: b} do
      {:ok, mail} =
        Mail.insert_mail(attrs(b, a), [
          %{item_id: 5, durability: 40, bound: false, charges: 3, gem_ids: [7, 8], enchant_id: 9}
        ])

      [att] = Mail.get_mail(mail.id).attachments
      assert %{durability: 40, charges: 3, gem_ids: [7, 8], enchant_id: 9} = att
    end

    test "a failing attachment rolls the whole mail back", %{alice: a, bob: b} do
      assert {:error, _} = Mail.insert_mail(attrs(b, a), [%{item_id: 5}, %{quantity: 1}])
      assert Mail.count(b.id) == 0
    end
  end

  describe "what the client is shown" do
    test "only delivered, unexpired mail", %{alice: a, bob: b} do
      now = DateTime.utc_now()
      {:ok, ready} = Mail.insert_mail(attrs(b, a), [])

      {:ok, _later} =
        Mail.insert_mail(attrs(b, a, %{deliver_at: DateTime.add(now, 3600, :second)}), [])

      {:ok, _old} =
        Mail.insert_mail(attrs(b, a, %{expires_at: DateTime.add(now, -1, :second)}), [])

      {:ok, forever} = Mail.insert_mail(attrs(b, a, %{expires_at: nil}), [])

      assert Enum.map(Mail.list_inbox(b.id, DateTime.utc_now()), & &1.id) == [
               ready.id,
               forever.id
             ]

      assert Mail.count(b.id) == 4
      assert length(Mail.list_all(b.id)) == 4
    end

    test "list_by_ids is limited to the recipient's own delivered mail", %{alice: a, bob: b} do
      {:ok, mine} = Mail.insert_mail(attrs(b, a), [])
      {:ok, theirs} = Mail.insert_mail(attrs(a, b), [])
      now = DateTime.utc_now()

      assert [%{id: id}] = Mail.list_by_ids(b.id, [mine.id, theirs.id], now)
      assert id == mine.id
      assert Mail.list_by_ids(b.id, [], now) == []
    end

    test "timed deliveries that arrived in a window", %{alice: a, bob: b} do
      now = DateTime.utc_now()

      {:ok, soon} =
        Mail.insert_mail(attrs(b, a, %{deliver_at: DateTime.add(now, 5, :second)}), [])

      {:ok, _later} =
        Mail.insert_mail(attrs(b, a, %{deliver_at: DateTime.add(now, 500, :second)}), [])

      assert Mail.due_deliveries(now, DateTime.add(now, 10, :second)) == [{b.id, soon.id}]

      assert Mail.due_deliveries(DateTime.add(now, 10, :second), DateTime.add(now, 20, :second)) ==
               []
    end

    test "expired mail, oldest first", %{alice: a, bob: b} do
      now = DateTime.utc_now()
      past = DateTime.add(now, -5, :second)
      {:ok, one} = Mail.insert_mail(attrs(b, a, %{expires_at: past}), [%{item_id: 1}])
      {:ok, _fresh} = Mail.insert_mail(attrs(b, a), [])
      {:ok, two} = Mail.insert_mail(attrs(a, b, %{expires_at: past}), [])

      assert [%{id: id1, attachments: [_]}, %{id: id2}] = Mail.expired(now)
      assert [id1, id2] == [one.id, two.id]
    end
  end

  describe "marking read" do
    test "sets the read flag for the recipient's mail only", %{alice: a, bob: b} do
      {:ok, mine} = Mail.insert_mail(attrs(b, a), [])
      {:ok, theirs} = Mail.insert_mail(attrs(a, b), [])

      assert Mail.mark_read(b.id, [mine.id, theirs.id]) == 1
      assert Bitwise.band(Mail.get_mail(mine.id).flags, Mail.flag_read()) != 0
      assert Mail.get_mail(theirs.id).flags == 0
    end
  end

  describe "taking credits" do
    test "a gift is claimed once", %{alice: a, bob: b} do
      {:ok, mail} = Mail.insert_mail(attrs(b, a, %{currency_amount: 500}), [])
      mail = Mail.get_mail(mail.id)

      assert {:ok, 500} = Mail.claim_credits(mail)
      assert :already = Mail.claim_credits(mail)
      assert Bitwise.band(Mail.get_mail(mail.id).flags, Mail.flag_not_returnable()) != 0
    end

    test "a COD has nothing to claim and a mail without credits neither", %{alice: a, bob: b} do
      {:ok, cod} =
        Mail.insert_mail(
          attrs(b, a, %{currency_amount: 500, is_cash_on_delivery: true}),
          items(1)
        )

      {:ok, none} = Mail.insert_mail(attrs(b, a), [])
      assert :already = Mail.claim_credits(Mail.get_mail(cod.id))
      assert :already = Mail.claim_credits(Mail.get_mail(none.id))
    end

    test "paying a COD once", %{alice: a, bob: b} do
      {:ok, mail} =
        Mail.insert_mail(
          attrs(b, a, %{currency_amount: 700, is_cash_on_delivery: true}),
          items(1)
        )

      mail = Mail.get_mail(mail.id)
      assert :ok = Mail.pay_cod(mail)
      assert :already = Mail.pay_cod(mail)
      assert Mail.get_mail(mail.id).has_paid_or_collected_currency
    end
  end

  describe "taking an attachment" do
    test "the client numbers attachments by place in its list, so a take closes the gap (#1738)", %{
      alice: a,
      bob: b
    } do
      {:ok, mail} = Mail.insert_mail(attrs(b, a), items(3))

      # The client lists the items by position and moves the rest up after a take: its second click
      # on the first slot sends index 0 again and must get the item that moved up.
      assert {:ok, %{item_id: 1001}} = Mail.claim_attachment(mail.id, 0)
      assert {:ok, %{item_id: 1002}} = Mail.claim_attachment(mail.id, 0)
      assert {:ok, %{item_id: 1003}} = Mail.claim_attachment(mail.id, 0)
      assert :none = Mail.claim_attachment(mail.id, 0)
    end

    test "taking the last slot first leaves the earlier ones where they are (#1738)", %{
      alice: a,
      bob: b
    } do
      {:ok, mail} = Mail.insert_mail(attrs(b, a), items(3))
      assert {:ok, %{item_id: 1003}} = Mail.claim_attachment(mail.id, 2)

      assert Enum.map(Mail.get_mail(mail.id).attachments, &{&1.index, &1.item_id}) == [
               {0, 1001},
               {1, 1002}
             ]
    end

    test "removes that row and moves the later ones up", %{alice: a, bob: b} do
      {:ok, mail} = Mail.insert_mail(attrs(b, a), items(3))

      assert {:ok, %{item_id: 1001}} = Mail.claim_attachment(mail.id, 0)
      assert :none = Mail.claim_attachment(mail.id, 2)

      remaining = Mail.get_mail(mail.id)
      assert Enum.map(remaining.attachments, &{&1.index, &1.item_id}) == [{0, 1002}, {1, 1003}]
      assert Bitwise.band(remaining.flags, Mail.flag_not_returnable()) != 0
    end

    test "an unknown index takes nothing", %{alice: a, bob: b} do
      {:ok, mail} = Mail.insert_mail(attrs(b, a), items(1))
      assert :none = Mail.claim_attachment(mail.id, 7)
      assert length(Mail.get_mail(mail.id).attachments) == 1
    end

    test "takes leave no gaps, so a fresh login has nothing to renumber", %{alice: a, bob: b} do
      {:ok, mail} = Mail.insert_mail(attrs(b, a), items(4))
      {:ok, _} = Mail.claim_attachment(mail.id, 0)
      {:ok, _} = Mail.claim_attachment(mail.id, 1)

      assert Enum.map(Mail.get_mail(mail.id).attachments, &{&1.index, &1.item_id}) == [
               {0, 1002},
               {1, 1004}
             ]

      # already compact
      assert Mail.compact_attachment_indexes(b.id) == 0
    end
  end

  describe "returning" do
    test "swaps sender and recipient, drops a COD, resets the clock", %{alice: a, bob: b} do
      past = DateTime.add(DateTime.utc_now(), -3600, :second)

      {:ok, mail} =
        Mail.insert_mail(
          attrs(b, a, %{
            currency_amount: 900,
            is_cash_on_delivery: true,
            flags: Mail.flag_read(),
            deliver_at: past,
            delivery_time: 1
          }),
          items(2)
        )

      now = DateTime.utc_now()
      expires = DateTime.add(now, 86_400, :second)

      assert {:ok, returned} =
               Mail.return_mail(Mail.get_mail(mail.id), %{id: b.id, name: b.name},
                 now: now,
                 expires_at: expires
               )

      assert returned.recipient_id == a.id
      assert returned.sender_id == b.id
      assert returned.sender_name == b.name
      assert returned.subject == "Returned: Hello"
      refute returned.is_cash_on_delivery
      assert returned.currency_amount == 0
      assert returned.flags == Mail.flag_not_returnable()
      assert length(returned.attachments) == 2
      assert returned.expires_at == expires
      assert [%{id: id}] = Mail.list_inbox(a.id)
      assert id == mail.id
      assert Mail.list_inbox(b.id) == []
    end

    test "a gift keeps its credits", %{alice: a, bob: b} do
      {:ok, mail} = Mail.insert_mail(attrs(b, a, %{currency_amount: 900}), [])

      {:ok, returned} =
        Mail.return_mail(Mail.get_mail(mail.id), %{id: b.id, name: b.name},
          now: DateTime.utc_now()
        )

      assert returned.currency_amount == 900
      assert returned.expires_at == nil
    end
  end

  describe "deleting" do
    test "removes the mail and its attachments", %{alice: a, bob: b} do
      {:ok, mail} = Mail.insert_mail(attrs(b, a), items(2))
      assert :none = Mail.delete_mail(mail.id, a.id)
      assert :ok = Mail.delete_mail(mail.id, b.id)
      assert Mail.get_mail(mail.id) == nil
      assert Repo.all(BezgelorDb.Schema.MailAttachment) == []
    end

    test "deleting a character deletes their mail", %{alice: a, bob: b} do
      {:ok, mail} = Mail.insert_mail(attrs(b, a), items(1))
      Repo.delete!(b)
      assert Mail.get_mail(mail.id) == nil
    end
  end

  describe "credits" do
    test "adjust_credits adds and takes atomically, never below zero", %{alice: a} do
      assert {:ok, 500} = Mail.adjust_credits(a.id, 500)
      assert {:ok, 200} = Mail.adjust_credits(a.id, -300)
      assert {:error, :insufficient_funds} = Mail.adjust_credits(a.id, -201)
      assert Inventory.get_currency(a.id, :gold) == 200
      assert {:ok, 0} = Mail.adjust_credits(a.id, -200)
    end
  end

  describe "system senders" do
    test "one row per name, same identity every time" do
      s1 = Mail.sender_for_name("Quartermaster")
      s2 = Mail.sender_for_name("Quartermaster")
      s3 = Mail.sender_for_name("Game Master")
      assert s1.id == s2.id
      refute s1.id == s3.id
      assert Mail.get_sender(s3.id).name == "Game Master"
    end
  end

  describe "the audit log" do
    setup %{alice: a, bob: b} do
      {:ok, _} =
        Mail.log(%{
          event: "sent",
          mail_id: 1,
          sender_type: 0,
          sender_id: a.id,
          sender_name: a.name,
          recipient_id: b.id,
          recipient_name: b.name,
          subject: "Sword for you",
          message: "Enjoy it",
          credits: 10,
          attachments: [%{"item_id" => 123, "quantity" => 2}]
        })

      {:ok, _} =
        Mail.log(%{
          event: "returned",
          mail_id: 1,
          sender_type: 0,
          sender_id: b.id,
          sender_name: b.name,
          recipient_id: a.id,
          recipient_name: a.name,
          subject: "Returned: Sword for you"
        })

      :ok
    end

    test "search by event, character, text, item and date", %{alice: a, bob: b} do
      assert length(Mail.search_log()) == 2
      assert [%{event: "returned"}] = Mail.search_log(event: "returned")
      assert length(Mail.search_log(character_id: a.id)) == 2
      assert [%{event: "sent"}] = Mail.search_log(sender_id: a.id)
      assert [%{event: "sent"}] = Mail.search_log(recipient_id: b.id)
      assert length(Mail.search_log(text: "sword")) == 2
      assert [%{event: "sent"}] = Mail.search_log(text: "enjoy")
      assert [%{event: "sent"}] = Mail.search_log(item_id: 123)
      assert Mail.search_log(item_id: 124) == []
      assert Mail.search_log(from: DateTime.add(DateTime.utc_now(), 3600, :second)) == []
      assert Mail.count_log(event: "sent") == 1
    end

    test "the text search takes %, _ and \\ as they are written" do
      for subject <- ["100% wool", "1000 nails", "red_dye", "red dye", "a\\b", "ab"] do
        {:ok, _} = Mail.log(%{event: "sent", mail_id: 2, sender_type: 0, subject: subject})
      end

      found = fn text -> Enum.map(Mail.search_log(text: text), & &1.subject) end
      assert found.("100%") == ["100% wool"]
      assert found.("red_dye") == ["red_dye"]
      assert found.("a\\b") == ["a\\b"]
    end

    test "paginates newest first" do
      assert [%{event: "returned"}] = Mail.search_log(limit: 1)
      assert [%{event: "sent"}] = Mail.search_log(limit: 1, offset: 1)
    end
  end

  describe "templates" do
    test "create, update, list and delete" do
      {:ok, t} =
        Mail.create_template(%{
          name: "Apology",
          subject: "Sorry",
          message: "Here is a gift",
          credits: 5000,
          attachments: [%{"item_id" => 12, "quantity" => 1}]
        })

      assert [%{name: "Apology"}] = Mail.list_templates()
      assert {:error, _} = Mail.create_template(%{name: "Apology"})
      {:ok, t} = Mail.update_template(t, %{credits: 7000})
      assert Mail.get_template(t.id).credits == 7000
      {:ok, _} = Mail.delete_template(t)
      assert Mail.list_templates() == []
    end
  end
end
