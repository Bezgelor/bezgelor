defmodule BezgelorWorld.MailTest do
  @moduledoc """
  The mail operations against the database: items and credits move in one
  transaction with the mail, and each state change happens once.
  """
  use ExUnit.Case, async: false

  import Ecto.Query, only: [from: 2]
  import BezgelorWorld.MailFixtures

  alias BezgelorDb.Repo
  alias BezgelorDb.Inventory, as: DbInventory
  alias BezgelorDb.Mail, as: Db
  alias BezgelorDb.Schema.InventoryItem
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.{Mail, Runecrafting}
  alias BezgelorWorld.Mail.{Rules, Service}
  alias BezgelorWorld.Test.ModuleStub

  alias BezgelorProtocol.Packets.World.Chat.ServerChat

  alias BezgelorProtocol.Packets.World.{
    NetworkItem,
    ServerCombatReward,
    ServerItemAdd,
    ServerItemDelete,
    ServerMailResult,
    ServerMailTakeAttachment,
    ServerMailUnavailable
  }

  @moduletag :database

  # Item2 6066 stacks to 6; 175 does not stack. Neither carries a bind bit (Item2 bind_flags 0).
  # 12886 and 1, the items these tests used before, are bind-on-pickup (bind_flags 0x08), and
  # mail refuses soulbound items.
  @stackable 6_066
  @single 175

  setup do
    :ok = Ecto.Adapters.SQL.Sandbox.checkout(Repo)
    Ecto.Adapters.SQL.Sandbox.mode(Repo, {:shared, self()})

    sender = player("Sender")
    receiver = player("Receiver")
    {:ok, sender: sender, receiver: receiver}
  end

  defp send_req(to, extra \\ %{}) do
    Map.merge(
      %{
        name: to.character.name,
        realm: "",
        subject: "Hi",
        message: "Hello there",
        credits: 0,
        cash_on_delivery: 0,
        delivery_speed: 0,
        mailbox_unit_id: 99,
        item_guids: []
      },
      extra
    )
  end

  # Fill the bags (16 slots).
  defp fill_bags(p), do: for(_ <- 1..16, do: give(p, @single, 1))

  describe "sending" do
    test "a text mail costs the postage and arrives", %{sender: s, receiver: r} do
      assert [
               %ServerCombatReward{new_value: 99_950},
               %ServerMailResult{action: 1, mail_id: 0, result: :ok}
             ] =
               Mail.send_mail(ctx(s), send_req(r))

      assert credits(s) == 99_950
      [mail] = Db.list_inbox(r.character.id)
      assert %{subject: "Hi", message: "Hello there", sender_id: sid, sender_type: 0} = mail
      assert sid == s.character.id
      assert mail.sender_name == s.character.name
      assert DateTime.diff(mail.expires_at, mail.create_time) == 30 * 86_400
      assert [%{event: "sent"}] = Db.search_log(recipient_id: r.character.id)
    end

    test "items and credits move to the mail inside one transaction", %{sender: s, receiver: r} do
      sword = give(s, @single, 1)
      herbs = give(s, @stackable, 4, 6)

      packets =
        Mail.send_mail(ctx(s), send_req(r, %{credits: 1_000, item_guids: [sword.id, herbs.id]}))

      # speed 0 = instant: 1000 + 200... NexusForever: base 1000 + a sixteenth of each sell price
      assert [
               %ServerCombatReward{new_value: balance},
               %ServerItemDelete{reason: :mail},
               %ServerItemDelete{reason: :mail},
               %ServerMailResult{result: :ok}
             ] = packets

      assert balance == credits(s)
      assert credits(s) < 100_000 - 1_000 - 1_000 + 1
      assert bag_items(s) == []

      [mail] = Db.list_inbox(r.character.id)
      assert mail.currency_amount == 1_000
      refute mail.is_cash_on_delivery

      assert Enum.map(mail.attachments, &{&1.item_id, &1.quantity}) == [
               {@single, 1},
               {@stackable, 4}
             ]
    end

    # Issue #2309: the hook `may_interact`.
    test "a server module may refuse credits and items: nothing moves, and a letter still goes", %{
      sender: s,
      receiver: r
    } do
      sword = give(s, @single, 1)
      test = self()

      ModuleStub.install(
        check: [
          may_interact: fn asked ->
            send(test, {:asked, asked})
            {:deny, "They accept no gifts."}
          end
        ]
      )

      for extra <- [%{credits: 1_000}, %{item_guids: [sword.id]}] do
        assert [
                 %ServerMailResult{action: 1, result: :mail_cannot_send_attachments},
                 %ServerChat{text: "They accept no gifts."}
               ] = Mail.send_mail(Map.put(ctx(s), :level, 7), send_req(r, extra))

        assert_received {:asked, %{kind: :mail, level: 7, other_level: 3} = asked}
        assert {asked.character_id, asked.other_character_id} == {s.character.id, r.character.id}
      end

      assert credits(s) == 100_000
      assert [%{id: id}] = bag_items(s)
      assert id == sword.id
      assert Db.count(r.character.id) == 0

      assert [%ServerCombatReward{}, %ServerMailResult{result: :ok}] =
               Mail.send_mail(ctx(s), send_req(r))

      refute_received {:asked, _}
      assert Db.count(r.character.id) == 1
    end

    # The client names a mailbox only when items are attached; credits alone come with unit 0.
    test "credits alone are sent from beside a mailbox with unit 0", %{sender: s, receiver: r} do
      assert [%ServerCombatReward{}, %ServerMailResult{action: 1, result: :ok}] =
               Mail.send_mail(ctx(s), send_req(r, %{credits: 1_000, mailbox_unit_id: 0}))

      assert [%{currency_amount: 1_000}] = Db.list_inbox(r.character.id)
    end

    # With nothing attached the client disables its speed buttons but still sends
    # its default, Hour (1); the mail must not wait an hour the sender never chose.
    test "credits alone arrive at once even with the client's default Hour speed",
         %{sender: s, receiver: r} do
      assert [%ServerCombatReward{}, %ServerMailResult{action: 1, result: :ok}] =
               Mail.send_mail(
                 ctx(s),
                 send_req(r, %{credits: 100, mailbox_unit_id: 0, delivery_speed: 1})
               )

      assert [%{currency_amount: 100, delivery_time: 0}] = Db.list_inbox(r.character.id)
    end

    test "credits alone are refused away from any mailbox", %{sender: s, receiver: r} do
      assert [%ServerMailResult{result: :mail_mailbox_out_of_range}] =
               Mail.send_mail(ctx(s, false), send_req(r, %{credits: 1_000, mailbox_unit_id: 0}))

      assert credits(s) == 100_000
      assert Db.count(r.character.id) == 0
    end

    test "items still need the mailbox the client names", %{sender: s, receiver: r} do
      sword = give(s, @single, 1)

      assert [%ServerMailResult{result: :mail_mailbox_out_of_range}] =
               Mail.send_mail(ctx(s), send_req(r, %{item_guids: [sword.id], mailbox_unit_id: 0}))

      assert Db.count(r.character.id) == 0
    end

    test "unknown recipient, self, and bad items change nothing", %{sender: s, receiver: r} do
      sword = give(s, @single, 1)

      assert [%ServerMailResult{result: :mail_cannot_find_player}] =
               Mail.send_mail(ctx(s), send_req(r, %{name: "Nobody"}))

      assert [%ServerMailResult{result: :mail_cannot_mail_self}] =
               Mail.send_mail(ctx(s), send_req(s))

      assert [%ServerMailResult{result: :mail_invalid_inventory_slot}] =
               Mail.send_mail(ctx(s), send_req(r, %{item_guids: [sword.id + 10_000]}))

      # someone else's item
      theirs = give(r, @single, 1)

      assert [%ServerMailResult{result: :mail_invalid_inventory_slot}] =
               Mail.send_mail(ctx(s), send_req(r, %{item_guids: [theirs.id]}))

      assert [%ServerMailResult{result: :mail_mailbox_out_of_range}] =
               Mail.send_mail(ctx(s, false), send_req(r, %{item_guids: [sword.id]}))

      assert credits(s) == 100_000
      assert length(bag_items(s)) == 1
      assert Db.count(r.character.id) == 0
    end

    test "an equipped item cannot be mailed", %{sender: s, receiver: r} do
      worn =
        %InventoryItem{}
        |> InventoryItem.changeset(%{
          character_id: s.character.id,
          item_id: @single,
          container_type: :equipped,
          slot: 3,
          quantity: 1,
          max_stack: 1
        })
        |> Repo.insert!()

      assert [%ServerMailResult{result: :mail_invalid_inventory_slot}] =
               Mail.send_mail(ctx(s), send_req(r, %{item_guids: [worn.id]}))

      assert Repo.get(InventoryItem, worn.id)
    end

    test "not enough credits: the items stay", %{sender: s, receiver: r} do
      sword = give(s, @single, 1)
      {:ok, _} = DbInventory.modify_currency(s.character.id, :gold, -99_990)

      assert [%ServerMailResult{result: :mail_insufficient_funds}] =
               Mail.send_mail(ctx(s), send_req(r, %{item_guids: [sword.id]}))

      assert credits(s) == 10
      assert [_] = bag_items(s)
      assert Db.count(r.character.id) == 0
    end

    test "a COD needs an attachment and excludes a gift", %{sender: s, receiver: r} do
      sword = give(s, @single, 1)

      assert [%ServerMailResult{result: :mail_failed_to_create}] =
               Mail.send_mail(ctx(s), send_req(r, %{cash_on_delivery: 500}))

      assert [%ServerMailResult{result: :mail_cannot_have_cod_and_gift}] =
               Mail.send_mail(
                 ctx(s),
                 send_req(r, %{cash_on_delivery: 500, credits: 5, item_guids: [sword.id]})
               )
    end

    test "sending more than ten in a minute is refused (rate limit)", %{sender: s, receiver: r} do
      results = for _ <- 1..11, do: List.last(Mail.send_mail(ctx(s), send_req(r)))
      assert Enum.count(results, &(&1.result == :ok)) == 10
      assert List.last(results).result == :mail_busy
      assert Db.count(r.character.id) == 10
    end

    test "a full inbox refuses player mail", %{sender: s, receiver: r} do
      Application.put_env(:bezgelor_world, :mail_max_inbox, 2)
      on_exit(fn -> Application.delete_env(:bezgelor_world, :mail_max_inbox) end)

      assert [_, %{result: :ok}] = Mail.send_mail(ctx(s), send_req(r))
      assert [_, %{result: :ok}] = Mail.send_mail(ctx(s), send_req(r))

      assert [%ServerMailResult{result: :mail_failed_to_create}] =
               Mail.send_mail(ctx(s), send_req(r))
    end

    test "a timed delivery is stored but not shown until it arrives", %{sender: s, receiver: r} do
      sword = give(s, @single, 1)
      Mail.send_mail(ctx(s), send_req(r, %{delivery_speed: 1, item_guids: [sword.id]}))
      assert Db.count(r.character.id) == 1
      assert Db.list_inbox(r.character.id) == []
      later = DateTime.add(DateTime.utc_now(), 3601, :second)
      assert [_] = Db.list_inbox(r.character.id, later)
      assert [%{delivery_time: 1}] = Db.list_all(r.character.id)
    end
  end

  describe "atomicity: a failure midway undoes everything" do
    # A trigger that makes inserting into `table` fail; DDL is transactional, so
    # the sandbox rolls it back at the end of the test.
    defp fail_inserts_into(table) do
      Repo.query!("""
      CREATE FUNCTION mail_test_fail() RETURNS trigger AS $$
      BEGIN RAISE EXCEPTION 'injected failure'; END
      $$ LANGUAGE plpgsql
      """)

      Repo.query!(
        "CREATE TRIGGER mail_test_fail BEFORE INSERT ON #{table} FOR EACH ROW EXECUTE FUNCTION mail_test_fail()"
      )
    end

    test "a send that fails storing the attachments keeps the credits and the items", %{
      sender: s,
      receiver: r
    } do
      sword = give(s, @single, 1)
      fail_inserts_into("character_mail_attachments")

      ExUnit.CaptureLog.capture_log(fn ->
        assert [%ServerMailResult{result: :mail_failed_to_create}] =
                 Mail.send_mail(ctx(s), send_req(r, %{credits: 700, item_guids: [sword.id]}))
      end)

      assert credits(s) == 100_000
      assert [%{id: id}] = bag_items(s)
      assert id == sword.id
      assert Db.count(r.character.id) == 0
      assert Db.search_log(event: "sent") == []
    end

    test "taking an attachment that fails to reach the bag leaves it in the mail", %{
      sender: s,
      receiver: r
    } do
      sword = give(s, @single, 1)
      Mail.send_mail(ctx(s), send_req(r, %{item_guids: [sword.id]}))
      [mail] = Db.list_inbox(r.character.id)
      fail_inserts_into("inventory_items")

      ExUnit.CaptureLog.capture_log(fn ->
        assert [%ServerMailTakeAttachment{result: :mail_failed_to_create}] =
                 Mail.take_attachment(ctx(r), %{mail_id: mail.id, index: 0, mailbox_unit_id: 99})
      end)

      assert bag_items(r) == []
      assert [_] = Db.get_mail(mail.id).attachments
      assert Db.search_log(event: "attachment_taken") == []
    end

    test "paying a COD that fails to notify the seller keeps the buyer's credits", %{
      sender: s,
      receiver: r
    } do
      sword = give(s, @single, 1)
      Mail.send_mail(ctx(s), send_req(r, %{cash_on_delivery: 900, item_guids: [sword.id]}))
      [mail] = Db.list_inbox(r.character.id)
      fail_inserts_into("character_mail")

      ExUnit.CaptureLog.capture_log(fn ->
        assert [%ServerMailResult{result: :mail_failed_to_create}] =
                 Mail.pay_cod(ctx(r), %{mail_id: mail.id, mailbox_unit_id: 99})
      end)

      assert credits(r) == 100_000
      refute Db.get_mail(mail.id).has_paid_or_collected_currency
    end

    test "a return that fails changes nothing", %{sender: s, receiver: r} do
      Mail.send_mail(ctx(s), send_req(r, %{credits: 50}))
      [mail] = Db.list_inbox(r.character.id)

      Repo.query!("""
      CREATE FUNCTION mail_test_fail() RETURNS trigger AS $$
      BEGIN RAISE EXCEPTION 'injected failure'; END
      $$ LANGUAGE plpgsql
      """)

      Repo.query!(
        "CREATE TRIGGER mail_test_fail BEFORE INSERT ON mail_log FOR EACH ROW EXECUTE FUNCTION mail_test_fail()"
      )

      ExUnit.CaptureLog.capture_log(fn ->
        assert [%ServerMailResult{result: :mail_failed_to_create}] =
                 Mail.return_mail(ctx(r), %{mail_id: mail.id})
      end)

      back = Db.get_mail(mail.id)
      assert back.recipient_id == r.character.id
      assert back.subject == "Hi"
    end
  end

  describe "an online recipient" do
    test "is told about the new mail at once, not twice", %{sender: s, receiver: r} do
      online(r)
      Mail.send_mail(ctx(s), send_req(r))
      Service.sync()

      assert_receive {:"$gen_cast", {:send_packet, :server_mail_available, payload}}
      reader = PacketReader.new(payload)
      {:ok, 1, reader} = PacketReader.read_bits(reader, 1)
      assert {:ok, 1, _} = PacketReader.read_uint32(reader)
      assert [id] = MapSet.to_list(Service.known(r.character.id))
      assert Db.get_mail(id).subject == "Hi"

      # pushing the same mail again sends nothing
      Service.push(r.character.id, [id])
      Service.sync()
      refute_receive {:"$gen_cast", {:send_packet, :server_mail_available, _}}, 50
    end
  end

  describe "taking attachments" do
    setup %{sender: s, receiver: r} do
      sword = give(s, @single, 1)
      herbs = give(s, @stackable, 4, 6)
      Mail.send_mail(ctx(s), send_req(r, %{item_guids: [sword.id, herbs.id]}))
      [mail] = Db.list_inbox(r.character.id)
      {:ok, mail: mail}
    end

    test "an attachment goes to the first free slot and is gone from the mail", %{
      receiver: r,
      mail: mail
    } do
      assert [
               %ServerItemAdd{item_id: @stackable},
               %ServerMailTakeAttachment{result: :ok, index: 1, mail_id: id}
             ] =
               Mail.take_attachment(ctx(r), %{mail_id: mail.id, index: 1, mailbox_unit_id: 99})

      assert id == mail.id
      assert [%{item_id: @stackable, quantity: 4}] = bag_items(r)
      assert [%{index: 0, item_id: @single}] = Db.get_mail(mail.id).attachments
      assert [%{event: "attachment_taken"} | _] = Db.search_log(event: "attachment_taken")
    end

    test "asking again takes the next one, until nothing is left (#1738)", %{
      receiver: r,
      mail: mail
    } do
      req = %{mail_id: mail.id, index: 0, mailbox_unit_id: 99}
      assert [_, %{result: :ok}] = Mail.take_attachment(ctx(r), req)
      assert [_, %{result: :ok}] = Mail.take_attachment(ctx(r), req)

      assert [%ServerMailTakeAttachment{result: :mail_no_attachment}] =
               Mail.take_attachment(ctx(r), req)

      assert length(bag_items(r)) == 2
    end

    test "a full bag refuses and leaves the mail alone", %{receiver: r, mail: mail} do
      fill_bags(r)

      assert [%ServerMailTakeAttachment{result: :item_inventory_full}] =
               Mail.take_attachment(ctx(r), %{mail_id: mail.id, index: 0, mailbox_unit_id: 99})

      assert length(Db.get_mail(mail.id).attachments) == 2
      assert length(bag_items(r)) == 16
    end

    test "out of reach of a mailbox, or someone else's mail, is refused", %{
      sender: s,
      receiver: r,
      mail: mail
    } do
      assert [%{result: :mail_mailbox_out_of_range}] =
               Mail.take_attachment(ctx(r, false), %{
                 mail_id: mail.id,
                 index: 0,
                 mailbox_unit_id: 99
               })

      assert [%{result: :mail_does_not_exist}] =
               Mail.take_attachment(ctx(s), %{mail_id: mail.id, index: 0, mailbox_unit_id: 99})

      assert [%{result: :mail_does_not_exist}] =
               Mail.take_attachment(ctx(r), %{
                 mail_id: mail.id + 999,
                 index: 0,
                 mailbox_unit_id: 99
               })

      assert length(Db.get_mail(mail.id).attachments) == 2
    end

    test "an expired or not yet delivered mail cannot be taken from", %{receiver: r, mail: mail} do
      past = DateTime.add(DateTime.utc_now(), -5, :second)

      Repo.update_all(from(m in BezgelorDb.Schema.Mail, where: m.id == ^mail.id),
        set: [expires_at: past]
      )

      assert [%{result: :mail_does_not_exist}] =
               Mail.take_attachment(ctx(r), %{mail_id: mail.id, index: 0, mailbox_unit_id: 99})
    end

    test "taking all takes every attachment, stopping at a full bag", %{receiver: r, mail: mail} do
      packets = Mail.take_all(ctx(r), %{mail_ids: [mail.id], mailbox_unit_id: 99})
      assert Enum.count(packets, &match?(%ServerMailTakeAttachment{result: :ok}, &1)) == 2
      assert length(bag_items(r)) == 2
      assert Db.get_mail(mail.id).attachments == []
    end

    test "take all with room for one", %{receiver: r, mail: mail} do
      for _ <- 1..15, do: give(r, @single, 1)

      packets = Mail.take_all(ctx(r), %{mail_ids: [mail.id], mailbox_unit_id: 99})
      assert %ServerMailTakeAttachment{result: :item_inventory_full} = List.last(packets)
      assert length(bag_items(r)) == 16
      assert length(Db.get_mail(mail.id).attachments) == 1
    end
  end

  describe "an item's own state" do
    defp mail_and_take(s, r, item) do
      assert [_, _, %ServerMailResult{result: :ok}] =
               Mail.send_mail(ctx(s), send_req(r, %{item_guids: [item.id]}))

      [mail] = Db.list_inbox(r.character.id)

      assert [_, %ServerMailTakeAttachment{result: :ok}] =
               Mail.take_attachment(ctx(r), %{mail_id: mail.id, index: 0, mailbox_unit_id: 99})

      assert [taken] = bag_items(r)
      {mail, taken}
    end

    test "a crafted item arrives with its circuit, runes and imbuements", %{
      sender: s,
      receiver: r
    } do
      {_mail, taken} = mail_and_take(s, r, give_crafted(s))
      assert Map.take(taken, Map.keys(crafted_state())) == crafted_state()
    end

    # The slots of an item nobody engraved are drawn from its row's id, and the mail gives it another row.
    test "an item nobody engraved arrives with the rune slots it had", %{sender: s, receiver: r} do
      item = give(s, 81_698, 1)
      slots = Runecrafting.state(item, item.runes).slots
      assert length(slots) == 4

      {_mail, taken} = mail_and_take(s, r, item)
      assert Runecrafting.state(taken, taken.runes).slots == slots
    end

    # Item2 61610, a chest piece whose level belongs to the copy: it binds only once worn, so it can be mailed.
    test "an item with a level of its own arrives at that level, with the rune slots it had", %{sender: s, receiver: r} do
      {:ok, own} = BezgelorData.ScaledItems.at_level(61_610, 65)
      item = s |> give(61_610, 1) |> Ecto.Changeset.change(own) |> BezgelorDb.Repo.update!()
      slots = Runecrafting.state(item, item.runes).slots
      assert length(slots) == 3

      {_mail, taken} = mail_and_take(s, r, item)
      assert Map.take(taken, Map.keys(own)) == own
      assert Runecrafting.state(taken, taken.runes).slots == slots
    end

    test "the mailbox shows the item as the bags do", %{sender: s, receiver: r} do
      item = give_crafted(s)
      {mail, _taken} = mail_and_take(s, r, item)
      shown = NetworkItem.from_db(item)

      assert %{attachments: [attachment]} = Rules.to_wire(mail, DateTime.utc_now())
      assert attachment[:random_circuit_data] == shown.random_circuit_data
      assert attachment[:random_glyph_data] == shown.random_glyph_data
      assert attachment[:core_item_id] == 82_657
      assert attachment[:microchips] == shown.microchips
      assert attachment[:glyphs] == [78_240, 0, 0, 0]
    end
  end

  describe "credits" do
    test "a gift is collected once", %{sender: s, receiver: r} do
      Mail.send_mail(ctx(s), send_req(r, %{credits: 700}))
      [mail] = Db.list_inbox(r.character.id)
      before = credits(r)

      assert [%ServerCombatReward{new_value: total}, %ServerMailResult{action: 2, result: :ok}] =
               Mail.take_cash(ctx(r), %{mail_id: mail.id, mailbox_unit_id: 99})

      assert total == before + 700
      assert credits(r) == before + 700

      assert [%ServerMailResult{action: 2, result: :mail_no_attachment}] =
               Mail.take_cash(ctx(r), %{mail_id: mail.id, mailbox_unit_id: 99})

      assert credits(r) == before + 700
    end

    test "needs a mailbox", %{sender: s, receiver: r} do
      Mail.send_mail(ctx(s), send_req(r, %{credits: 700}))
      [mail] = Db.list_inbox(r.character.id)

      assert [%ServerMailResult{result: :mail_mailbox_out_of_range}] =
               Mail.take_cash(ctx(r, false), %{mail_id: mail.id, mailbox_unit_id: 99})

      assert credits(r) == 100_000
    end

    test "take all collects a gift and its items", %{sender: s, receiver: r} do
      sword = give(s, @single, 1)
      Mail.send_mail(ctx(s), send_req(r, %{credits: 300, item_guids: [sword.id]}))
      [mail] = Db.list_inbox(r.character.id)

      Mail.take_all(ctx(r), %{mail_ids: [mail.id], mailbox_unit_id: 99})
      assert credits(r) == 100_300
      assert length(bag_items(r)) == 1
    end
  end

  describe "cash on delivery" do
    setup %{sender: s, receiver: r} do
      sword = give(s, @single, 1)

      Mail.send_mail(
        ctx(s),
        send_req(r, %{cash_on_delivery: 5_000, item_guids: [sword.id], subject: "Pay me"})
      )

      [mail] = Db.list_inbox(r.character.id)
      {:ok, mail: mail}
    end

    test "the attachment cannot be taken before paying", %{receiver: r, mail: mail} do
      assert mail.is_cash_on_delivery and mail.currency_amount == 5_000

      assert [%ServerMailTakeAttachment{result: :mail_insufficient_funds}] =
               Mail.take_attachment(ctx(r), %{mail_id: mail.id, index: 0, mailbox_unit_id: 99})

      assert length(Db.get_mail(mail.id).attachments) == 1
    end

    test "paying moves the credits to the seller, once", %{sender: s, receiver: r, mail: mail} do
      seller_before = credits(s)

      assert [%ServerCombatReward{new_value: 95_000}, %ServerMailResult{action: 3, result: :ok}] =
               Mail.pay_cod(ctx(r), %{mail_id: mail.id, mailbox_unit_id: 99})

      assert credits(r) == 95_000
      # the seller gets a mail, not credits at once
      assert credits(s) == seller_before
      [payment] = Db.list_inbox(s.character.id)
      assert %{currency_amount: 5_000, subject: "Cash from: Pay me", sender_id: sid} = payment
      assert sid == r.character.id
      assert Bitwise.band(payment.flags, 0x08) != 0

      # paid: the COD is cleared and the item can be taken
      assert [_, %ServerMailTakeAttachment{result: :ok}] =
               Mail.take_attachment(ctx(r), %{mail_id: mail.id, index: 0, mailbox_unit_id: 99})

      # not twice
      assert [%ServerMailResult{result: :mail_does_not_exist}] =
               Mail.pay_cod(ctx(r), %{mail_id: mail.id, mailbox_unit_id: 99})

      assert credits(r) == 95_000

      # and the seller collects the proceeds
      Mail.take_cash(ctx(s), %{mail_id: payment.id, mailbox_unit_id: 99})
      assert credits(s) == seller_before + 5_000
      assert [%{event: "cod_paid"}] = Db.search_log(event: "cod_paid")
    end

    test "can't pay without the credits", %{receiver: r, mail: mail} do
      {:ok, _} = DbInventory.modify_currency(r.character.id, :gold, -98_000)

      assert [%ServerMailResult{result: :mail_insufficient_funds}] =
               Mail.pay_cod(ctx(r), %{mail_id: mail.id, mailbox_unit_id: 99})

      assert credits(r) == 2_000
      refute Db.get_mail(mail.id).has_paid_or_collected_currency
    end

    test "a plain gift is not a COD (NexusForever lets it be 'paid')", %{sender: s, receiver: r} do
      Mail.send_mail(ctx(s), send_req(r, %{credits: 100}))
      gift = Enum.find(Db.list_inbox(r.character.id), &(&1.currency_amount == 100))

      assert [%ServerMailResult{result: :mail_does_not_exist}] =
               Mail.pay_cod(ctx(r), %{mail_id: gift.id, mailbox_unit_id: 99})

      assert credits(r) == 100_000
    end

    test "refusing a COD returns it to the seller without the COD", %{
      sender: s,
      receiver: r,
      mail: mail
    } do
      assert [%ServerMailUnavailable{mail_id: id}, %ServerMailResult{result: :ok}] =
               Mail.return_mail(ctx(r), %{mail_id: mail.id})

      assert id == mail.id
      assert Db.list_inbox(r.character.id) == []
      [back] = Db.list_inbox(s.character.id)
      assert back.id == mail.id
      assert back.subject == "Returned: Pay me"
      refute back.is_cash_on_delivery
      assert length(back.attachments) == 1
      assert back.sender_id == r.character.id
    end
  end

  describe "returning" do
    test "player mail goes back once and not after taking anything", %{sender: s, receiver: r} do
      sword = give(s, @single, 1)
      herbs = give(s, @stackable, 2, 6)
      Mail.send_mail(ctx(s), send_req(r, %{item_guids: [sword.id, herbs.id]}))
      [mail] = Db.list_inbox(r.character.id)

      Mail.take_attachment(ctx(r), %{mail_id: mail.id, index: 0, mailbox_unit_id: 99})

      assert [%ServerMailResult{result: :mail_cannot_return}] =
               Mail.return_mail(ctx(r), %{mail_id: mail.id})

      assert [_] = Db.list_inbox(r.character.id)
    end

    test "a returned mail cannot be returned again", %{sender: s, receiver: r} do
      Mail.send_mail(ctx(s), send_req(r, %{credits: 50}))
      [mail] = Db.list_inbox(r.character.id)
      assert [_, %{result: :ok}] = Mail.return_mail(ctx(r), %{mail_id: mail.id})
      assert [%{result: :mail_cannot_return}] = Mail.return_mail(ctx(s), %{mail_id: mail.id})
    end

    test "system mail cannot be returned", %{receiver: r} do
      {:ok, mail} =
        Mail.send_system(r.character.id, subject: "Reward", message: "Thanks", credits: 10)

      assert [%{result: :mail_cannot_return}] = Mail.return_mail(ctx(r), %{mail_id: mail.id})
    end

    test "returns the returned mail to an online sender", %{sender: s, receiver: r} do
      Mail.send_mail(ctx(s), send_req(r, %{credits: 50}))
      [mail] = Db.list_inbox(r.character.id)
      online(s)
      Mail.return_mail(ctx(r), %{mail_id: mail.id})
      Service.sync()
      assert_receive {:"$gen_cast", {:send_packet, :server_mail_available, _}}
    end
  end

  describe "deleting" do
    test "empty mail goes; mail with contents stays", %{sender: s, receiver: r} do
      sword = give(s, @single, 1)
      Mail.send_mail(ctx(s), send_req(r, %{item_guids: [sword.id], subject: "With item"}))
      Mail.send_mail(ctx(s), send_req(r, %{subject: "Plain"}))
      Mail.send_mail(ctx(s), send_req(r, %{credits: 5, subject: "Gift"}))
      mails = Db.list_inbox(r.character.id)
      by = Map.new(mails, &{&1.subject, &1.id})

      assert [%ServerMailResult{action: 5, result: :mail_cannot_delete}] =
               Mail.delete_mail(ctx(r), [by["With item"]])

      assert [%ServerMailResult{result: :mail_cannot_delete}] =
               Mail.delete_mail(ctx(r), [by["Gift"]])

      assert [%ServerMailUnavailable{mail_id: id}, %ServerMailResult{action: 5, result: :ok}] =
               Mail.delete_mail(ctx(r), [by["Plain"]])

      assert id == by["Plain"]
      assert length(Db.list_inbox(r.character.id)) == 2

      assert [%ServerMailResult{result: :mail_does_not_exist}] =
               Mail.delete_mail(ctx(r), [by["Plain"]])

      assert [%ServerMailResult{result: :mail_does_not_exist}] =
               Mail.delete_mail(ctx(s), [by["Gift"]])
    end

    test "after taking everything the mail can be deleted", %{sender: s, receiver: r} do
      Mail.send_mail(ctx(s), send_req(r, %{credits: 5}))
      [mail] = Db.list_inbox(r.character.id)
      Mail.take_cash(ctx(r), %{mail_id: mail.id, mailbox_unit_id: 99})
      assert [_, %{result: :ok}] = Mail.delete_mail(ctx(r), [mail.id])
    end
  end

  describe "reading" do
    test "marks mail read", %{sender: s, receiver: r} do
      Mail.send_mail(ctx(s), send_req(r))
      [mail] = Db.list_inbox(r.character.id)
      assert Mail.mark_read(ctx(r), [mail.id]) == []
      assert Bitwise.band(Db.get_mail(mail.id).flags, 0x02) != 0
    end
  end

  describe "system mail" do
    test "from a name: GM type, a synthetic identity, never returnable", %{receiver: r} do
      {:ok, mail} =
        Mail.send_system(r.character.id,
          sender: {:name, "Quartermaster"},
          subject: "Welcome",
          message: "Here you go",
          credits: 250,
          items: [{@single, 1}]
        )

      assert mail.sender_type == 2
      assert mail.sender_name == "Quartermaster"

      assert BezgelorWorld.Mail.Rules.system_sender_row(mail.sender_id) ==
               Db.sender_for_name("Quartermaster").id

      assert Bitwise.band(mail.flags, 0x08) != 0
      assert [%{item_id: @single}] = mail.attachments

      assert [%{event: "sent", sender_name: "Quartermaster"}] =
               Db.search_log(recipient_id: r.character.id)
    end

    test "from a creature", %{receiver: r} do
      {:ok, mail} =
        Mail.send_system(r.character.id,
          sender: {:creature, 12_345},
          subject: "Quest done",
          message: "Well done"
        )

      assert {mail.sender_type, mail.creature_id, mail.sender_id} == {1, 12_345, 0}
    end

    test "counts above a stack become several attachments", %{receiver: r} do
      {:ok, mail} =
        Mail.send_system(r.character.id,
          subject: "Herbs",
          message: "x",
          items: [{@stackable, 14}]
        )

      assert Enum.map(mail.attachments, & &1.quantity) == [6, 6, 2]
    end

    test "refuses unknown items, too many attachments, bad credits, no subject, unknown characters",
         %{receiver: r} do
      assert {:error, {:unknown_item, 999_999_999}} =
               Mail.send_system(r.character.id, subject: "x", items: [{999_999_999, 1}])

      assert {:error, :too_many_attachments} =
               Mail.send_system(r.character.id, subject: "x", items: [{@stackable, 61}])

      assert {:error, :invalid_credits} =
               Mail.send_system(r.character.id, subject: "x", credits: -5)

      assert {:error, :no_subject} = Mail.send_system(r.character.id, message: "x")
      assert {:error, :no_such_character} = Mail.send_system(-1, subject: "x")
      assert Db.count(r.character.id) == 0
    end

    test "can be sent to a list, reporting failures", %{sender: s, receiver: r} do
      result =
        Mail.send_system_many([s.character.id, r.character.id, -1],
          subject: "Event",
          message: "Prize"
        )

      assert result.sent == 2
      assert [{-1, :no_such_character}] = result.failed
    end

    test "expiry options", %{receiver: r} do
      {:ok, never} = Mail.send_system(r.character.id, subject: "Keep", expires: :never)
      assert never.expires_at == nil
      assert Bitwise.band(never.flags, 0x20) != 0
      {:ok, short} = Mail.send_system(r.character.id, subject: "Soon", expires: {:days, 2})
      assert DateTime.diff(short.expires_at, short.create_time) == 2 * 86_400
    end

    test "ignores the inbox limit and the rate limit", %{receiver: r} do
      Application.put_env(:bezgelor_world, :mail_max_inbox, 1)
      on_exit(fn -> Application.delete_env(:bezgelor_world, :mail_max_inbox) end)
      for i <- 1..12, do: assert({:ok, _} = Mail.send_system(r.character.id, subject: "n#{i}"))
    end
  end
end
