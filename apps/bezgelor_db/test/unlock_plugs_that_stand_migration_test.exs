defmodule BezgelorDb.UnlockPlugsThatStandMigrationTest do
  @moduledoc """
  The migration that gives the owner of a standing plug the achievement its FABkit would have given
  (priv/repo/migrations/20261227100000_unlock_plugs_that_stand.exs).
  """
  use BezgelorDb.DataCase

  import Ecto.Query, only: [from: 2]

  alias BezgelorDb.{Achievements, Housing, Repo}

  @migration Path.expand(
               "../priv/repo/migrations/20261227100000_unlock_plugs_that_stand.exs",
               __DIR__
             )

  defp run do
    mod = BezgelorDb.Repo.Migrations.UnlockPlugsThatStand
    unless Code.ensure_loaded?(mod), do: Code.require_file(@migration)
    Repo.query!(mod.sql())
  end

  defp home(plugs) do
    {_account, character} = account_with_character()

    plots =
      for {plug, index} <- Enum.with_index(plugs),
          do: %{
            index: index,
            plot_info_id: 165 + index,
            plug_item_id: plug,
            plug_facing: 2,
            build_state: 4
          }

    {:ok, _} = Housing.create(character.id, %{property_info_id: 35, name: "Home"}, plots)
    character.id
  end

  defp completed(character_id) do
    for %{achievement_id: id, data0: 1, data1: 0, date_completed: %DateTime{}} <-
          Achievements.list(character_id),
        do: id
  end

  test "the owner of a standing plug has its achievement, once, and nobody else has" do
    # The Spaceship on the house plot, the Autumn Park twice, the Arborian Festival, a mining plug.
    owner = home([367, 549, 565, 565, 25])
    # The Osun House, which asks for more than its item.
    other = home([543, 25])

    run()
    assert Enum.sort(completed(owner)) == [4726, 6897, 7082]
    assert completed(other) == []

    # A second run changes nothing.
    before = Achievements.list(owner)
    run()
    assert Achievements.list(owner) == before
  end

  test "a residence without an owner gives nobody anything" do
    owner = home([549])

    {1, _} =
      Repo.update_all(from(r in "residences", where: r.owner_id == ^owner), set: [owner_id: nil])

    run()
    assert completed(owner) == []
    assert Repo.aggregate(from(a in "achievements", where: a.achievement_id == 6897), :count) == 0
  end

  test "an achievement earned with the kit keeps its date" do
    owner = home([531, 549])
    earned = ~U[2026-12-01 10:00:00Z]

    :ok =
      Achievements.save_all(owner, [
        %{achievement_id: 6897, data0: 1, data1: 0, date_completed: earned}
      ])

    run()
    assert [%{date_completed: ^earned}] = Achievements.list(owner)
  end

  test "an achievement that is not completed yet is completed" do
    owner = home([531, 549])

    :ok =
      Achievements.save_all(owner, [
        %{achievement_id: 6897, data0: 0, data1: 0, date_completed: nil}
      ])

    run()
    assert completed(owner) == [6897]
  end
end
