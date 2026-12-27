defmodule BezgelorWorld.Housing.DecorLimitTest do
  @moduledoc """
  The decor limits of a residence: inside, outside and owned, raised by the
  owner's ExtraDecorSlots (entitlement 26, the store's Décor Limit).
  """
  use BezgelorDb.DataCase, async: false

  alias BezgelorData.Housing, as: Data
  alias BezgelorData.Store
  alias BezgelorWorld.Account.Entitlements
  alias BezgelorWorld.Housing
  alias BezgelorWorld.Housing.{Residence, Rules}

  setup do
    ensure_realm()
    {account, character} = account_with_character(%{level: 14})
    %{account: account, character: character}
  end

  # A residence as the zone holds it: 7 plots, no decor.
  defp residence(account, opts \\ []) do
    plots = Map.new(Rules.default_plots(35), &{&1.index, &1})

    %{
      id: 1,
      owner_id: 100,
      owner_account_id: account.id,
      owner_name: "Owner",
      name: "Owner's House",
      property_info_id: 35,
      privacy_level: 0,
      wallpaper_id: 0,
      roof_decor_info_id: 0,
      entryway_decor_info_id: 0,
      door_decor_info_id: 0,
      ground_wallpaper_id: 0,
      music_id: 0,
      sky_wallpaper_id: 0,
      flags: 0,
      resource_sharing: 0,
      garden_sharing: 0,
      plots: plots,
      decor: Keyword.get(opts, :decor, %{}),
      neighbours: %{}
    }
  end

  defp update(attrs) do
    Map.merge(
      %{
        id: 0,
        decor_info_id: 4,
        decor_type: 4,
        hook_index: 0,
        plot_index: 0,
        scale: 1.0,
        position: {0.0, 0.0, 0.0},
        rotation: {0.0, 0.0, 0.0, 1.0},
        parent_id: 0,
        colour_shift: 0
      },
      Map.new(attrs)
    )
  end

  # A placed piece: y = 0.0 outside the house, y = -300.0 inside.
  defp piece(n, y, type \\ 4) do
    %{
      id: n,
      decor_info_id: 4,
      decor_type: type,
      plot_index: 0,
      hook_index: 0,
      zone_id: 0,
      scale: 1.0,
      position: {0.0, y, 0.0},
      rotation: {0.0, 0.0, 0.0, 1.0},
      parent_id: 0,
      colour_shift: 0,
      mannequin: nil
    }
  end

  defp pieces(count, y, type \\ 4) do
    Map.new(1..count, &{&1, piece(&1, y, type)})
  end

  defp crated(n), do: %{Residence.new_crated(4) | id: n}

  test "the most there is, from the tables: 2500 inside, 2500 outside, 5000 owned", %{
    account: account
  } do
    {:ok, %{maxCount: max}} = Store.get_entitlement(26)

    assert Rules.placed_limit(:interior) == 500
    assert Rules.placed_limit(:exterior) == 500
    assert Rules.owned_limit() == 1000

    assert {:ok, _, _} = Entitlements.set(%{account_id: account.id}, 26, max)
    r = residence(account)

    assert Rules.placed_limit(:interior, Rules.extra_decor(r)) == 2500
    assert Rules.placed_limit(:exterior, Rules.extra_decor(r)) == 2500
    assert Rules.owned_limit(Rules.extra_decor(r)) == 5000
  end

  test "which side a piece is on: by its height over the plot's ground and its type", %{
    account: account
  } do
    r = residence(account)

    assert Residence.side(r, piece(1, 0.0)) == :exterior
    assert Residence.side(r, piece(2, -300.0)) == :interior
    assert Residence.side(r, piece(3, -300.0, 6)) == :exterior
    assert Residence.side(r, piece(4, 0.0, 2)) == nil
    assert Residence.side(r, piece(5, 0.0, 3)) == nil

    {:ok, formula} = Store.get_game_formula(1099)
    assert formula.datafloat0 == -60.0
  end

  test "a crated piece goes inside while 499 are inside; 500 full; entitlement 500 raises it", %{
    account: account
  } do
    crated_decor = Map.new(1..499, &{&1, piece(&1, -300.0)}) |> Map.put(500, crated(500))
    r = residence(account, decor: crated_decor)
    inside = update(id: 500, position: {0.0, -300.0, 0.0})

    assert {:ok, _, _} = Residence.change_decor(r, inside)

    r500 = residence(account, decor: pieces(500, -300.0) |> Map.put(501, crated(501)))

    assert {:error, 22} =
             Residence.change_decor(r500, update(id: 501, position: {0.0, -300.0, 0.0}))

    assert {:ok, _, _} = Entitlements.set(%{account_id: account.id}, 26, 500)

    assert {:ok, _, _} =
             Residence.change_decor(r500, update(id: 501, position: {0.0, -300.0, 0.0}))

    r1000 = residence(account, decor: pieces(1000, -300.0) |> Map.put(1001, crated(1001)))

    assert {:error, 22} =
             Residence.change_decor(r1000, update(id: 1001, position: {0.0, -300.0, 0.0}))
  end

  test "500 inside do not stop a piece outside, and the other way round", %{account: account} do
    inside_full = residence(account, decor: pieces(500, -300.0))

    assert {:ok, _, _} =
             Residence.create_decor(
               inside_full,
               update(decor_info_id: 4, position: {0.0, 0.0, 0.0})
             )

    outside_full = residence(account, decor: pieces(500, 0.0))

    assert {:ok, _, _} =
             Residence.create_decor(
               outside_full,
               update(decor_info_id: 4, position: {0.0, -300.0, 0.0})
             )
  end

  test "the owned limit: 1000 crated refused, 500 extra accepts, 2000 refused", %{
    account: account
  } do
    info = Enum.find(Data.decor_list(), &Rules.sold?/1)
    assert info

    r1000 = residence(account, decor: pieces(1000, 0.0, 0))

    assert {:error, 45} =
             Residence.create_decor(r1000, update(decor_info_id: info.id, decor_type: 0))

    assert {:ok, _, _} = Entitlements.set(%{account_id: account.id}, 26, 500)

    assert {:ok, _, _} =
             Residence.create_decor(r1000, update(decor_info_id: info.id, decor_type: 0))

    r2000 = residence(account, decor: pieces(2000, 0.0, 0))

    assert {:error, 45} =
             Residence.create_decor(r2000, update(decor_info_id: info.id, decor_type: 0))
  end

  test "the residence owner's account decides, not another account's entitlement", %{
    account: account,
    character: character
  } do
    {:ok, other} =
      BezgelorDb.Accounts.create_account(
        "other#{System.unique_integer([:positive])}@test.com",
        "password123"
      )

    assert {:ok, _, _} = Entitlements.set(%{account_id: other.id}, 26, 500)

    r = residence(account, decor: pieces(500, -300.0) |> Map.put(501, crated(501)))
    assert Rules.extra_decor(r) == 0

    assert {:error, 22} =
             Residence.change_decor(r, update(id: 501, position: {0.0, -300.0, 0.0}))

    # The owner's account is what counts, whoever places.
    {:ok, owner_residence} = Housing.ensure_residence(character)
    {:ok, _, _} = Entitlements.set(%{account_id: account.id}, 26, 500)
    loaded = BezgelorDb.Housing.load(owner_residence.id) |> Residence.from_db()
    assert loaded.owner_account_id == account.id
    assert Rules.extra_decor(loaded) == 500
  end

  test "a home with 600 inside keeps them all: moving one works, a new one is refused", %{
    account: account
  } do
    r = residence(account, decor: pieces(600, -300.0))

    assert {:ok, _, moved} =
             Residence.change_decor(r, update(id: 1, position: {1.0, -300.0, 2.0}))

    assert moved.position == {1.0, -300.0, 2.0}

    assert {:error, 22} =
             Residence.create_decor(r, update(decor_info_id: 4, position: {3.0, -300.0, 4.0}))

    # (outside there is room: before, 500 in all was the limit)
    assert {:ok, _, _} =
             Residence.create_decor(r, update(decor_info_id: 4, position: {3.0, 0.0, 4.0}))
  end

  test "a piece moves to the other side of the house only while there is room", %{
    account: account
  } do
    outside = piece(501, 0.0)
    hook = piece(502, 0.0, 2)

    full =
      residence(account,
        decor: pieces(500, -300.0) |> Map.merge(%{501 => outside, 502 => hook})
      )

    inside = [position: {1.0, -300.0, 2.0}]

    assert {:error, 22} = Residence.change_decor(full, update([id: 501] ++ inside))
    assert {:error, 22} = Residence.change_decor(full, update([id: 502] ++ inside))
    # It moves about outside, and one of the 500 goes out.
    assert {:ok, _, _} = Residence.change_decor(full, update(id: 501, position: {5.0, 0.0, 5.0}))
    assert {:ok, room, _} = Residence.change_decor(full, update(id: 1, position: {5.0, 0.0, 5.0}))
    assert {:ok, _, _} = Residence.change_decor(room, update([id: 501] ++ inside))
  end

  test "a place that is no place is refused as such, not as a full home", %{account: account} do
    r = residence(account, decor: pieces(500, -300.0))

    assert {:error, 20} =
             Residence.create_decor(r, update(decor_info_id: 4, position: {0.0, -9.0e9, 0.0}))
  end

  test "the count of a full home of 5000 pieces is quick", %{account: account} do
    assert {:ok, _, _} = Entitlements.set(%{account_id: account.id}, 26, 2000)

    r =
      residence(account,
        decor: Map.merge(pieces(2500, -300.0), Map.new(2501..5000, &{&1, piece(&1, 0.0)}))
      )

    {us, _} =
      :timer.tc(fn ->
        for _ <- 1..20,
            do: Residence.change_decor(r, update(id: 1, position: {0.0, 0.0, 0.0}))
      end)

    assert us / 20 < 50_000, "#{us / 20} us for one piece"
  end

  test "through the database: the crate fills at 1000, after the entitlement it does not", %{
    account: account,
    character: character
  } do
    {:ok, residence} = Housing.ensure_residence(character)

    assert {:ok, 1000} = Housing.add_decor(residence.id, 4, 1000)
    assert {:error, :crate_full} = Housing.add_decor(residence.id, 4, 1)

    assert {:ok, _, _} = Entitlements.set(%{account_id: account.id}, 26, 500)
    assert {:ok, 1} = Housing.add_decor(residence.id, 4, 1)
  end
end
