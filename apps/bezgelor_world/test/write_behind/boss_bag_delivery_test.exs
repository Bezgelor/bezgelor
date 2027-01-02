defmodule BezgelorWorld.WriteBehind.BossBagDeliveryTest do
  @moduledoc """
  A world boss's bag reaches its owner once, whatever happens to a write of it (`BezgelorWorld.Loot.BossBagDelivery`): a
  write into the bags that fails for good is followed by a mail, one that was stored and only looked failed is not.
  With real commits (`BezgelorWorld.RealCommits`).
  """
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog, only: [capture_log: 1]
  import Ecto.Query, only: [from: 2]

  alias BezgelorDb.{Repo, WriteBehind}
  alias BezgelorDb.Schema.InventoryItem
  alias BezgelorWorld.Loot.BossBagDelivery
  alias BezgelorWorld.RealCommits

  @moduletag :database

  # Scorchwing's bag
  @bag 85_092
  @kill %{event_id: 855, name: "Scorchwing", began: ~U[2026-12-31 12:00:00Z]}

  setup do
    :ok = RealCommits.setup()
    # (the tests' log starts at warnings, the live server's at info)
    Logger.put_module_level(BossBagDelivery, :info)
    on_exit(fn -> Logger.delete_module_level(BossBagDelivery) end)
    {:ok, id: RealCommits.player(level: 50).id}
  end

  defp stored(id),
    do:
      Repo.all(
        from(i in InventoryItem,
          where: i.character_id == ^id and i.item_id == @bag,
          select: i.quantity
        )
      )

  defp mailed(id),
    do:
      for(
        mail <- BezgelorDb.Mail.list_all(id),
        a <- mail.attachments,
        do: {a.item_id, a.quantity}
      )

  # The bag's own write first, then what its end left behind (the writer queues the mail): the character's writer does one
  # after the other.
  defp written(id) do
    for turn <- 1..2 do
      test = self()
      WriteBehind.enqueue(id, :turn, fn -> :ok end, after: fn _ -> send(test, {:turn, turn}) end)
      assert_receive {:turn, ^turn}, 60_000
    end
  end

  defp gives(id), do: BossBagDelivery.to_bags(id, @kill, [{:item, @bag, 1}])

  defp sends(id),
    do: BossBagDelivery.to_absent(id, @kill, fn %{level: 50} -> [{:item, @bag, 1}] end)

  test "into the bags, and no mail", %{id: id} do
    capture_log(fn ->
      gives(id)
      written(id)
    end)

    assert stored(id) == [1]
    assert mailed(id) == []
  end

  test "the write into the bags fails for good: one bag by mail", %{id: id} do
    RealCommits.refuse("inventory_items")

    log =
      capture_log(fn ->
        gives(id)
        written(id)
      end)

    RealCommits.slow("inventory_items", 0)
    assert stored(id) == []
    assert mailed(id) == [{@bag, 1}]
    assert log =~ "[BossBag] character #{id}, Scorchwing (event 855, begun 2026-12-31 12:00:00Z)"
    assert log =~ "by mail"
    refute log =~ "NOT DELIVERED"

    # What the character holds is what is stored: the bag is not in the bags as well.
    assert id |> BezgelorWorld.Inventory.load() |> BezgelorWorld.Inventory.item_count(@bag) == 0
  end

  test "the write into the bags is stored and only its answer lost: one bag, no mail", %{id: id} do
    capture_log(fn ->
      RealCommits.lost_answers()
      RealCommits.lose_answer("inventory_items")
      gives(id)
      written(id)
    end)

    assert RealCommits.answer_lost?()
    assert stored(id) == [1]
    assert mailed(id) == []
  end

  test "the mail is stored and only its answer lost: one mail", %{id: id} do
    capture_log(fn ->
      RealCommits.lost_answers()
      RealCommits.lose_answer("character_mail_attachments")
      sends(id)
      written(id)
    end)

    assert RealCommits.answer_lost?()
    assert stored(id) == []
    assert mailed(id) == [{@bag, 1}]
  end

  test "the write into the bags fails for good, and the mail is stored with its answer lost: one mail, not reported as lost",
       %{id: id} do
    RealCommits.refuse("inventory_items")

    log =
      capture_log(fn ->
        RealCommits.lost_answers()
        RealCommits.lose_answer("character_mail_attachments")
        gives(id)
        written(id)
      end)

    RealCommits.slow("inventory_items", 0)
    assert RealCommits.answer_lost?()
    assert stored(id) == []
    assert mailed(id) == [{@bag, 1}]
    refute log =~ "NOT DELIVERED"
  end

  test "neither way works: the log names the character, the boss and the kill", %{id: id} do
    RealCommits.refuse("inventory_items")
    RealCommits.refuse("character_mail_attachments")

    log =
      capture_log(fn ->
        gives(id)
        written(id)
      end)

    RealCommits.slow("inventory_items", 0)
    RealCommits.slow("character_mail_attachments", 0)
    assert stored(id) == [] and mailed(id) == []

    assert log =~
             "[BossBag] NOT DELIVERED: character #{id}, Scorchwing (event 855, begun 2026-12-31 12:00:00Z)"
  end
end
