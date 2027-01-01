defmodule BezgelorWorld.AdminActionsTest do
  @moduledoc """
  The admin API's game-master actions (`BezgelorWorld.AdminActions`): moving an offline character
  to safety, giving an item by mail, listing and restoring removed mail, and the audit entry each
  one writes.
  """
  use ExUnit.Case, async: false

  import Ecto.Query, only: [from: 2]
  import BezgelorWorld.MailFixtures

  alias BezgelorDb.{Characters, Repo, WriteBehind}
  alias BezgelorDb.Mail, as: Db
  alias BezgelorDb.Schema.AdminAuditLog
  alias BezgelorWorld.AdminActions
  alias BezgelorWorld.Housing.Exit
  alias BezgelorWorld.Mail
  alias BezgelorWorld.Mail.Admin

  @moduletag :database
  @single 1

  setup do
    :ok = Ecto.Adapters.SQL.Sandbox.checkout(Repo)
    Ecto.Adapters.SQL.Sandbox.mode(Repo, {:shared, self()})
    owner = player("Owner")
    {:ok, owner: owner, actor: %{id: owner.account.id}, p: player("Stuck")}
  end

  defp audits(action) do
    Repo.all(from(a in AdminAuditLog, where: a.action == ^action, order_by: a.id))
  end

  describe "to_safety/3" do
    test "the place of a logout that is still being written does not undo the move", %{p: p, actor: actor} do
      stored = Characters.get_character(p.character.id)
      expected = Exit.fallback(stored)
      {x, y, z} = expected.position
      # The row has the safe place already; the logout's is on its way.
      :ok = Characters.save_position(stored.id, %{world_id: expected.world_id, location_x: x, location_y: y, location_z: z})
      place = %{world_id: 990, location_x: 7.0, location_y: 8.0, location_z: 9.0}
      :ok = WriteBehind.enqueue(stored.id, :character, fn -> Characters.save_position(stored.id, place) end)

      assert {:ok, _} = AdminActions.to_safety(stored.name, "fell through the floor", actor)
      :ok = WriteBehind.flush(stored.id)
      saved = Characters.get_character(stored.id)
      assert {saved.world_id, saved.location_x, saved.location_y, saved.location_z} == {expected.world_id, x, y, z}
    end

    test "an offline character's saved place becomes its safe place, and it is audited", %{
      p: p,
      actor: actor
    } do
      name = String.upcase(p.character.name)
      expected = Exit.fallback(Characters.get_character(p.character.id))
      {x, y, z} = expected.position

      assert {:ok, result} = AdminActions.to_safety(name, "fell through the floor", actor)
      assert result.character == p.character.name
      assert result.online == false
      assert result.via in [:bind_point, :capital, :start]
      assert result.world_id == expected.world_id

      saved = Characters.get_character(p.character.id)

      assert {saved.world_id, saved.location_x, saved.location_y, saved.location_z} ==
               {expected.world_id, x, y, z}

      assert [entry] = audits("character.teleport")
      assert entry.admin_account_id == actor.id
      assert entry.target_id == p.character.id
      assert entry.details["via"] == "admin_api"
      assert entry.details["reason"] == "fell through the floor"
    end

    test "an unknown or deleted character is refused and nothing is audited", %{
      p: p,
      actor: actor
    } do
      assert {:error, :no_such_character} = AdminActions.to_safety("Nobodyxyz", "", actor)
      assert {:error, :no_such_character} = AdminActions.to_safety("  ", "", actor)

      Repo.update_all(from(c in BezgelorDb.Schema.Character, where: c.id == ^p.character.id),
        set: [deleted_at: DateTime.utc_now()]
      )

      assert {:error, :no_such_character} = AdminActions.to_safety(p.character.name, "", actor)
      assert audits("character.teleport") == []
    end
  end

  describe "give_item/5" do
    test "mails the item from the Game Master and audits it", %{p: p, actor: actor} do
      assert {:ok, result} =
               AdminActions.give_item(p.character.name, @single, 1, "lost on a bug", actor)

      assert result.character_id == p.character.id
      assert result.item_id == @single and result.count == 1
      assert is_binary(result.item)

      assert [mail] = Admin.mailbox(p.character.id)
      assert mail.subject == "Returned to you"
      assert [%{item_id: @single, quantity: 1}] = mail.attachments

      assert [entry] = audits("mail.give_item")
      assert entry.details["item_id"] == @single
      assert entry.details["reason"] == "lost on a bug"
    end

    test "refuses bad counts, unknown items and unknown characters", %{p: p, actor: actor} do
      assert {:error, :invalid_count} =
               AdminActions.give_item(p.character.name, @single, 0, "", actor)

      assert {:error, :invalid_count} =
               AdminActions.give_item(p.character.name, @single, 1001, "", actor)

      assert {:error, {:unknown_item, 999_999_999}} =
               AdminActions.give_item(p.character.name, 999_999_999, 1, "", actor)

      assert {:error, :no_such_character} =
               AdminActions.give_item("Nobodyxyz", @single, 1, "", actor)

      assert Admin.mailbox(p.character.id) == []
      assert audits("mail.give_item") == []
    end
  end

  describe "removed mail" do
    setup %{p: p, actor: actor} do
      {:ok, mail} = Mail.send_system(p.character.id, subject: "Loot", credits: 900)
      {:ok, _} = Admin.delete_mail(mail.id, actor.id, "oops")
      [row] = Db.search_log(event: "admin_deleted", recipient_id: p.character.id)
      {:ok, row: row}
    end

    test "lists removed mail with contents, then restores it once", %{
      p: p,
      actor: actor,
      row: row
    } do
      assert {:ok, %{character_id: id, mails: [listed]}} =
               AdminActions.removed_mail(p.character.name)

      assert id == p.character.id
      assert listed.log_id == row.id
      assert listed.credits == 900
      assert listed.restored == false

      assert {:ok, %{log_id: log_id, character_id: ^id}} =
               AdminActions.restore_mail(row.id, false, "expired early", actor)

      assert log_id == row.id
      assert {:ok, %{mails: [%{restored: true}]}} = AdminActions.removed_mail(p.character.name)

      # The second time only on purpose.
      assert {:error, :already_restored} = AdminActions.restore_mail(row.id, false, "", actor)
      assert {:ok, _} = AdminActions.restore_mail(row.id, true, "again", actor)
      assert length(audits("mail.restore")) == 2
    end

    test "a mail restored on the portal counts as restored", %{actor: actor, row: row} do
      {:ok, _} =
        BezgelorDb.Authorization.log_action(
          actor,
          "mail.restore",
          "character",
          row.recipient_id,
          %{
            log_id: row.id
          }
        )

      assert {:error, :already_restored} = AdminActions.restore_mail(row.id, false, "", actor)
    end

    test "mail that held nothing is not listed", %{p: p, actor: actor} do
      {:ok, plain} = Mail.send_system(p.character.id, subject: "Plain")
      {:ok, _} = Admin.delete_mail(plain.id, actor.id)
      assert {:ok, %{mails: [only]}} = AdminActions.removed_mail(p.character.name)
      assert only.subject == "Loot"
    end
  end
end
