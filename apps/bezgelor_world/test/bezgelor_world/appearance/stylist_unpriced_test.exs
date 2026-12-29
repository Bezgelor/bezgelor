defmodule BezgelorWorld.Appearance.StylistUnpricedTest do
  @moduledoc """
  A value the creation screen offers with no CharacterCustomizationSelection row is sold at
  the stylist at 0, as the client's stylist screen prices it (an unlisted value shows 0;
  checked in game). Client build 16042's tables have one: the Dominion Chua man's body type
  (label 25) value 100. Every other offered value keeps its row's price, and a value the
  creation screen does not offer is still refused, for every body. Answers come from the
  client tables (`BezgelorProtocol.CustomizationReference`, which reads the JSON on its own):
  the values, prices and bodies are worked out from whatever export is installed.
  """
  use BezgelorDb.DataCase

  alias BezgelorDb.{Characters, Inventory, Repo}
  alias BezgelorDb.Schema.CharacterAppearance
  alias BezgelorProtocol.CustomizationReference, as: Ref
  alias BezgelorProtocol.Packets.World.ClientCharacterAppearanceChange
  alias BezgelorWorld.Appearance.Stylist

  @moduletag timeout: 600_000

  setup_all do
    {:ok, ref: Ref.load()}
  end

  defp character(ref, {faction, race, sex} = body, look) do
    account = create_account("unpriced")
    row = Ref.creation_row(ref, body)

    character =
      create_character!(account.id, %{
        race: race,
        sex: sex,
        faction_id: faction,
        class: row["classId"]
      })

    {labels, values} = Enum.unzip(look)

    {:ok, _} =
      character.appearance
      |> CharacterAppearance.changeset(%{
        labels: labels,
        values: values,
        bones: [],
        visuals: as_visuals(Ref.look(Ref.index(ref, body), look))
      })
      |> Repo.update()

    {:ok, _} = Inventory.modify_currency(character.id, :gold, 900_000_000)
    {account, Characters.get_character(account.id, character.id)}
  end

  defp as_visuals(look), do: for({s, d} <- look, do: %{slot: s, display_id: d})

  defp request({_faction, race, sex}, look) do
    {labels, values} = Enum.unzip(look)

    %ClientCharacterAppearanceChange{
      race: race,
      sex: sex,
      labels: labels,
      values: values,
      bones: [],
      use_service_tokens: false
    }
  end

  defp with_values(look, changes),
    do: Enum.map(look, fn {l, v} -> {l, Map.get(changes, l, v)} end)

  defp gold(character_id) do
    {:ok, currency} = Inventory.modify_currency(character_id, :gold, 0)
    currency.gold
  end

  # Save `look` at the stylist; returns {stored appearance, credits paid} or :refused.
  defp save(ref, body, account, character_id, look) do
    current = Characters.get_character(account.id, character_id)
    before = gold(character_id)

    ctx = %{
      account_id: account.id,
      character_id: character_id,
      character: current,
      at_stylist?: true
    }

    case Stylist.change(ctx, request(body, look)) do
      {_packets, [{:appearance_changed, stored}]} ->
        assert Ref.as_map(stored.appearance.visuals) == Ref.look(Ref.index(ref, body), look)
        {stored.appearance, before - gold(character_id)}

      {[], []} ->
        :refused
    end
  end

  # The first offered value with no price row (Chua body type 100 with client build 16042's
  # tables), for the tests that sell one.
  defp unpriced!(ref) do
    case Ref.unpriced(ref) do
      [first | _] ->
        first

      [] ->
        flunk(
          "these client tables have no offered value without a price row, so there is nothing " <>
            "for this test to sell at 0"
        )
    end
  end

  # Another label of the body at a value of its own with a price row above 0: `{label, value}`.
  defp priced_change(ref, body, base, not_label) do
    Enum.find_value(Enum.sort(Ref.offered(ref, body)), fn {label, values} ->
      label != not_label &&
        Enum.find_value(values, fn v ->
          price = Ref.price(ref, label, v)
          if v != Map.new(base)[label] and is_integer(price) and price > 0, do: {label, v}
        end)
    end) || flunk("#{inspect(body)} has no other label with a priced value")
  end

  test "the tables' offered values with no price row are the ones the stylist sells at 0 (Chua body type 100 in build 16042)",
       %{ref: ref} do
    unpriced = Ref.unpriced(ref)
    assert unpriced == Enum.uniq(unpriced)

    for {body, label, value} <- unpriced do
      base = Ref.base(ref, body)

      if Map.new(base)[label] != value do
        {_account, character} = character(ref, body, base)

        assert Stylist.price(character, request(body, with_values(base, %{label => value}))) ==
                 {:ok, {:credits, 0}}
      end
    end
  end

  test "across every body, every offered value costs its price row, and only those with none cost 0",
       %{ref: ref} do
    results =
      for body <- Ref.bodies(ref) do
        base = Ref.base(ref, body)
        {_account, character} = character(ref, body, base)

        for {label, values} <- Ref.offered(ref, body),
            value <- values,
            value != Map.new(base)[label] do
          look = with_values(base, %{label => value})

          {body, label, value, Ref.price(ref, label, value),
           Stylist.price(character, request(body, look))}
        end
      end
      |> List.flatten()

    # the price the client lists, where it lists one
    wrong =
      for {body, label, value, price, got} <- results,
          price != nil,
          got != {:ok, {:credits, price}},
          do: {body, label, value, price, got}

    assert wrong == []

    # the pairs it lists none for, at 0
    unpriced_options =
      for {body, label, value} <- Ref.unpriced(ref),
          Map.new(Ref.base(ref, body))[label] != value,
          do: {body, label, value, {:ok, {:credits, 0}}}

    assert for({body, label, value, nil, got} <- results, do: {body, label, value, got}) ==
             unpriced_options
  end

  test "the client leaves price row 1 out: a value it prices again is sold at the other row's price",
       %{ref: ref} do
    # with build 16042's tables: label 23 value 2, row 1 at 1,000 and row 195 at 250,000
    {label, value, _row_1_cost} = Ref.row_1(ref)
    price = Ref.price(ref, label, value)
    assert price != nil, "no other row prices label #{label} value #{value}"

    body =
      Enum.find(Ref.bodies(ref), fn body ->
        value in Map.get(Ref.offered(ref, body), label, []) and
          Map.new(Ref.base(ref, body))[label] != value
      end) || flunk("no body is offered label #{label} value #{value}")

    {_account, character} = character(ref, body, Ref.base(ref, body))
    look = with_values(Ref.base(ref, body), %{label => value})
    assert Stylist.price(character, request(body, look)) == {:ok, {:credits, price}}
  end

  test "a value with no price row and another change is accepted and charges only the other's price",
       %{ref: ref} do
    {body, label, value} = unpriced!(ref)
    base = Ref.base(ref, body)
    {other, other_value} = priced_change(ref, body, base, label)
    {account, character} = character(ref, body, base)

    look = with_values(base, %{label => value, other => other_value})
    assert {stored, paid} = save(ref, body, account, character.id, look)
    assert paid == Ref.price(ref, other, other_value)
    assert Enum.zip(stored.labels, stored.values) == look
  end

  test "a character saved with a value with no price row changes another label, then that label to another value and back",
       %{ref: ref} do
    {body, label, value} = unpriced!(ref)
    base = Ref.base(ref, body)
    {other, other_value} = priced_change(ref, body, base, label)
    with_unpriced = with_values(base, %{label => value})
    {account, character} = character(ref, body, with_unpriced)

    changed = with_values(with_unpriced, %{other => other_value})
    assert {_, paid} = save(ref, body, account, character.id, changed)
    assert paid == Ref.price(ref, other, other_value)

    another = Enum.find(Ref.offered(ref, body)[label], &(&1 != value))
    moved = with_values(changed, %{label => another})
    assert {_, paid} = save(ref, body, account, character.id, moved)
    assert paid == (Ref.price(ref, label, another) || 0)

    back = with_values(moved, %{label => value})
    assert {stored, 0} = save(ref, body, account, character.id, back)
    assert Enum.zip(stored.labels, stored.values) == back
  end

  # Every value any row of any race names for a label the body has, plus 100 to 102, that the
  # creation screen does not offer the body: refused with nothing stored or paid, priced or not
  # (the stylist sim's 698 off-menu values with build 16042's tables).
  test "for every body, every value the creation screen does not offer is refused, priced or not",
       %{ref: ref} do
    failures =
      for body <- Ref.bodies(ref),
          not_offered = Ref.not_offered(ref, body),
          base = Ref.base(ref, body),
          {account, character} = character(ref, body, base),
          before = gold(character.id),
          problem <-
            for(
              {label, value} <- not_offered,
              look = with_values(base, %{label => value}),
              save(ref, body, account, character.id, look) != :refused,
              do: {:taken, label, value, Ref.price(ref, label, value)}
            ) ++
              (
                stored = Characters.get_character(account.id, character.id).appearance

                cond do
                  Enum.zip(stored.labels, stored.values) != base -> [{:stored, stored.values}]
                  gold(character.id) != before -> [{:paid, before - gold(character.id)}]
                  not_offered == [] -> [:nothing_to_send]
                  true -> []
                end
              ),
          do: {body, problem}

    assert failures == [], inspect(failures, limit: :infinity)
  end
end
