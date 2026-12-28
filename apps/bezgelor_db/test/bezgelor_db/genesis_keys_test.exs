defmodule BezgelorDb.GenesisKeysTest do
  @moduledoc """
  The exchange of the first Genesis Keys (42222, 42223) for the later one: an Exile's becomes 83766, a
  Dominion character's 83765, on the same row.
  """
  use BezgelorDb.DataCase

  import ExUnit.CaptureIO

  alias BezgelorDb.{GenesisKeys, Release, Repo, WriteBehind}
  alias BezgelorDb.Schema.InventoryItem

  @exile 167
  @dominion 166

  # Race 1 is playable on both sides (Exile Human, Cassian).
  defp owner(side, level \\ 50) do
    {_, character} = account_with_character(%{faction_id: side, level: level})
    character
  end

  defp item!(character, item_id, attrs \\ %{}) do
    %InventoryItem{}
    |> InventoryItem.changeset(
      Map.merge(
        %{character_id: character.id, item_id: item_id, container_type: :bag, slot: 3},
        attrs
      )
    )
    |> Repo.insert!()
  end

  defp row(item), do: Repo.get!(InventoryItem, item.id)

  defp rest(item),
    do: item |> Map.from_struct() |> Map.drop([:item_id, :updated_at, :__meta__, :character])

  setup do
    exile = owner(@exile)
    dominion = owner(@dominion)

    %{
      exile: exile,
      dominion: dominion,
      bag: item!(exile, 42_223, %{bag_index: 71, slot: 0, bound: true, durability: 40}),
      bank: item!(exile, 42_223, %{container_type: :bank, bag_index: 12, slot: 0}),
      other_side: item!(dominion, 42_222)
    }
  end

  test "each key becomes the later key of its owner's side; nothing else of the row changes", c do
    before = for i <- [c.bag, c.bank, c.other_side], do: rest(row(i))
    assert {:ok, changes} = GenesisKeys.swap()

    assert [83_766, 83_766, 83_765] = for(i <- [c.bag, c.bank, c.other_side], do: row(i).item_id)
    assert before == for(i <- [c.bag, c.bank, c.other_side], do: rest(row(i)))

    assert [
             {42_223, 83_766, {:bag, 71, 0}},
             {42_223, 83_766, {:bank, 12, 0}},
             {42_222, 83_765, {:bag, 0, 3}}
           ] = for(change <- changes, do: {change.from, change.to, change.place})
  end

  test "the owner's side decides, not the key's: a Dominion character with the Exile key", c do
    odd = item!(c.dominion, 42_223, %{slot: 4})
    assert {:ok, _} = GenesisKeys.swap()
    assert row(odd).item_id == 83_765
  end

  test "other items, and later keys, stay as they are", c do
    others =
      for {id, slot} <- [{83_765, 5}, {83_766, 6}, {44_535, 7}, {42_221, 8}],
          do: item!(c.exile, id, %{slot: slot})

    before = Enum.map(others, &row/1)
    assert {:ok, changes} = GenesisKeys.swap()
    assert length(changes) == 3
    assert before == Enum.map(others, &row/1)
  end

  test "a second run changes nothing", c do
    assert {:ok, [_, _, _]} = GenesisKeys.swap()
    before = for i <- [c.bag, c.bank, c.other_side], do: row(i)
    assert {:ok, []} = GenesisKeys.swap()
    assert before == for(i <- [c.bag, c.bank, c.other_side], do: row(i))
  end

  test "a key with steps done is left alone and reported", c do
    worked_on = item!(c.exile, 42_223, %{slot: 9, imbuement_progress: 2})
    assert %{changes: [_, _, _], left: [{id, :steps_done}]} = GenesisKeys.plan()
    assert id == worked_on.id
    assert {:ok, [_, _, _]} = GenesisKeys.swap()
    assert row(worked_on).item_id == 42_223
  end

  test "a key whose owner is below the later key's level is left alone and reported" do
    young = item!(owner(@exile, 49), 42_223)
    assert %{left: [{id, :below_level_50}]} = GenesisKeys.plan()
    assert id == young.id
    assert {:ok, [_, _, _]} = GenesisKeys.swap()
    assert row(young).item_id == 42_223
  end

  test "undo leaves alone, and names, a key with steps done since", c do
    {:ok, changes} = GenesisKeys.swap()
    Repo.update!(Ecto.Changeset.change(row(c.bag), imbuement_progress: 1))
    rows = for x <- changes, do: {x.id, x.from, x.to}
    out = capture_io(fn -> assert :ok = Release.undo_genesis_keys(rows) end)
    assert out =~ "item row #{c.bag.id}: left alone"
    assert row(c.bag).item_id == 83_766
    assert row(c.bank).item_id == 42_223
  end

  test "undo puts the first keys back, and leaves alone a row that changed since", c do
    {:ok, changes} = GenesisKeys.swap()
    Repo.delete!(row(c.bank))
    assert {:ok, [_, _]} = GenesisKeys.undo(for(x <- changes, do: {x.id, x.from, x.to}))
    assert row(c.bag).item_id == 42_223
    assert row(c.other_side).item_id == 42_222
    assert {:ok, []} = GenesisKeys.undo(changes)
  end

  test "an online owner's bags are read again", c do
    WriteBehind.open_session(c.exile.id)
    on_exit(fn -> WriteBehind.close_session(c.exile.id) end)

    ids = fn ->
      c.exile.id |> BezgelorDb.Inventory.get_items() |> Enum.map(& &1.item_id) |> Enum.uniq()
    end

    assert ids.() == [42_223]
    {:ok, _} = GenesisKeys.swap()
    assert ids.() == [83_766]
  end

  test "the release command: a dry run by default, then the exchange with its undo line; no names",
       c do
    dry = capture_io(fn -> assert :ok = Release.swap_genesis_keys() end)
    assert dry =~ "item row #{c.bag.id}: 42223 -> 83766 (bag 71/0)"
    assert dry =~ "3 Genesis Key(s) would change"
    refute dry =~ "undo"
    assert row(c.bag).item_id == 42_223

    run = capture_io(fn -> assert :ok = Release.swap_genesis_keys(:run) end)
    assert row(c.bag).item_id == 83_766
    refute run =~ c.exile.name

    # The line as it is printed is a whole shell command.
    [_, undo] = Regex.run(~r/^bezgelor-release eval '([^']*)'$/m, run)
    capture_io(fn -> assert {:ok, []} = Code.eval_string(undo) end)
    assert row(c.bag).item_id == 42_223
    assert row(c.other_side).item_id == 42_222
  end
end
