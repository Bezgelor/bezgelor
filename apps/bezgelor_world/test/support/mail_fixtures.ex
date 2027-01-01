defmodule BezgelorWorld.MailFixtures do
  @moduledoc """
  Database fixtures for the mail tests: players with credits, items in their
  bags, a mail context, and a fake online connection (the test process).
  """

  alias BezgelorDb.{Accounts, Characters, Realms}
  alias BezgelorDb.Inventory, as: DbInventory
  alias BezgelorWorld.WorldManager

  @doc "A player (account and character) with 100 000 credits."
  def player(prefix, opts \\ []) do
    {:ok, account} =
      Accounts.create_account("mail#{System.unique_integer([:positive])}@test.com", "password123")

    character(account, prefix, opts)
  end

  @doc "Another character, with 100 000 credits, on the account of player `p`."
  def alt(p, prefix, opts \\ []), do: character(p.account, prefix, opts)

  defp character(account, prefix, opts) do
    realm =
      List.first(Realms.list_realms()) ||
        elem(
          Realms.create_realm(%{name: "MailW", address: "127.0.0.1", port: 24000, type: :pve}),
          1
        )

    # Letters only (character names), unique per run.
    suffix =
      System.unique_integer([:positive])
      |> Integer.to_string()
      |> String.to_charlist()
      |> Enum.map(&(&1 + 49))
      |> to_string()

    {:ok, character} =
      Characters.create_character(account.id, %{
        realm_id: realm.id,
        name: prefix <> suffix,
        sex: 0,
        race: 1,
        class: 1,
        level: Keyword.get(opts, :level, 3),
        faction_id: Keyword.get(opts, :faction_id, 167),
        world_id: 426,
        world_zone_id: 647
      })

    {:ok, _} =
      DbInventory.modify_currency(character.id, :gold, Keyword.get(opts, :credits, 100_000))

    %{account: account, character: character}
  end

  @doc "A `BezgelorWorld.Mail` context; the player stands at a mailbox unless `in_range` is false."
  def ctx(p, in_range \\ true) do
    %{
      character_id: p.character.id,
      character_name: p.character.name,
      at_mailbox?: fn unit -> in_range and unit != 0 end,
      near_mailbox?: fn -> in_range end
    }
  end

  @doc "Put an item in the player's bags."
  def give(p, item_id, quantity, max_stack \\ 1) do
    {:ok, [item]} =
      DbInventory.add_item(p.character.id, item_id, quantity, %{max_stack: max_stack})

    item
  end

  @doc """
  Crafted armour in the player's bags (Item2 81698: bound only when worn, four rune slots) with a circuit, a rune in
  its first slot, two imbuements done and its crafter's mark: `crafted_state/0`.
  """
  def give_crafted(p) do
    p |> give(81_698, 1) |> Ecto.Changeset.change(crafted_state()) |> BezgelorDb.Repo.update!()
  end

  def crafted_state do
    %{
      circuit: %{
        "props" => [34, 32, 33, 0, 0],
        "groups" => [4, 1, 1, 0, 0],
        "charges" => [1, 0, 0, 0, 0],
        "mults" => [1.0625, 1.0, 1.0],
        "apsp" => 0,
        "apsp_max" => 1,
        "core" => 82_657,
        "level" => 76,
        "maker" => "Somebody"
      },
      runes: %{"slots" => [4, 2, 1, 6], "installed" => [78_240, 0, 0, 0]},
      imbuement_progress: 2,
      # a character that is gone: nothing ties an item to the one who made it
      crafted_by: 900_000_001
    }
  end

  def credits(p), do: DbInventory.get_currency(p.character.id, :gold)
  def bag_items(p), do: DbInventory.get_items(p.character.id, :bag)

  @doc "Register the calling (test) process as the player's connection; unregistered on exit."
  def online(p) do
    :ok = WorldManager.register_session(p.account.id, p.character.id, p.character.name, self())
    ExUnit.Callbacks.on_exit(fn -> WorldManager.unregister_session(p.account.id) end)
  end
end
