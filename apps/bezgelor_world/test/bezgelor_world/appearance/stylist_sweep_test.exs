defmodule BezgelorWorld.Appearance.StylistSweepTest do
  @moduledoc """
  Every option the stylist offers, for every race and sex of both factions, saved one after
  another on one character each (`BezgelorWorld.Appearance.Stylist.change/2`): each save is
  accepted, costs its CharacterCustomizationSelection price (0 for the one value the creation
  screen offers with none, the Dominion Chua man's body type 100, as the client's stylist
  screen shows it), and stores the look and the
  visuals the client table gives it (`BezgelorProtocol.CustomizationReference`, which reads the
  JSON on its own; a body part the table has no row for is left out, as the client leaves it
  out); at the end the credits spent add up. Then
  every race change of every class, in service tokens: the races the class can be are taken,
  the others refused.
  """
  use BezgelorDb.DataCase

  alias BezgelorData.Store
  alias BezgelorDb.{Characters, Inventory}
  alias BezgelorProtocol.Customization
  alias BezgelorProtocol.CustomizationReference, as: Ref
  alias BezgelorProtocol.Packets.World.ClientCharacterAppearanceChange
  alias BezgelorWorld.Appearance.Stylist

  @moduletag timeout: 300_000

  # {faction, race, sex}: every pair an enabled CharacterCreation row has.
  defp bodies do
    for row <- Store.get_all_character_creations(),
        Map.get(row, :enabled) in [true, 1],
        row.raceId != 0,
        uniq: true,
        do: {row.factionId, row.raceId, row.sex}
  end

  defp class_for(faction, race) do
    Enum.find_value(Store.get_all_character_creations(), fn row ->
      if Map.get(row, :enabled) in [true, 1] and row.factionId == faction and row.raceId == race,
        do: row.classId
    end)
  end

  # The options of a race and sex for a faction: the values the stylist offers (the creation
  # screen's list), from the client tables.
  defp options(ref, body) do
    Ref.offered(ref, body)
    |> Enum.reject(fn {_, values} -> values == [] end)
    |> Enum.sort()
  end

  defp character({faction, race, sex}, look) do
    account = create_account("sweep")

    character =
      create_character!(account.id, %{
        race: race,
        sex: sex,
        faction_id: faction,
        class: class_for(faction, race)
      })

    {labels, values} = Enum.unzip(look)

    {:ok, _} =
      character.appearance
      |> BezgelorDb.Schema.CharacterAppearance.changeset(%{
        labels: labels,
        values: values,
        bones: [],
        visuals: Customization.visuals(race, sex, faction, labels, values)
      })
      |> BezgelorDb.Repo.update()

    {account, Characters.get_character(account.id, character.id)}
  end

  defp ctx(account, character),
    do: %{
      account_id: account.id,
      character_id: character.id,
      character: character,
      at_stylist?: true
    }

  test "every option of every race and sex saves, costs its price and stores its look" do
    ref = Ref.load()

    results =
      for {_faction, race, sex} = body <- bodies() do
        opts = options(ref, body)
        base = Enum.map(opts, fn {label, [first | _]} -> {label, first} end)
        {account, character} = character(body, base)
        {:ok, _} = Inventory.modify_currency(character.id, :gold, 500_000_000)
        start_gold = Inventory.get_currency(character.id, :gold)
        labels = Enum.map(base, &elem(&1, 0))

        {saves, spent, _look, failures} =
          Enum.reduce(opts, {0, 0, Map.new(base), []}, fn {label, values}, acc ->
            Enum.reduce(values, acc, fn value, {saves, spent, look, failures} ->
              if look[label] == value do
                {saves, spent, look, failures}
              else
                new_look = Map.put(look, label, value)
                new_values = Enum.map(labels, &new_look[&1])
                current = Characters.get_character(account.id, character.id)

                request = %ClientCharacterAppearanceChange{
                  race: race,
                  sex: sex,
                  labels: labels,
                  values: new_values,
                  bones: [],
                  use_service_tokens: false
                }

                # the client's price list; a value it does not list costs 0 on its screen
                price = Ref.price(ref, label, value) || 0

                case Stylist.change(ctx(account, current), request) do
                  {_packets, [{:appearance_changed, stored}]} ->
                    table = Ref.look(Ref.index(ref, body), Enum.zip(labels, new_values))

                    failures =
                      cond do
                        stored.appearance.values != new_values ->
                          [{body, label, value, :not_stored} | failures]

                        Ref.as_map(stored.appearance.visuals) != table ->
                          [{body, label, value, :visuals_not_drawn} | failures]

                        true ->
                          failures
                      end

                    {saves + 1, spent + price, new_look, failures}

                  {[], []} ->
                    # Refused: the client's window offers every option, and the server takes it.
                    {saves, spent, look, [{body, label, value, :refused} | failures]}
                end
              end
            end)
          end)

        gold = Inventory.get_currency(character.id, :gold)

        failures =
          if start_gold - gold != spent,
            do: [{body, :gold, start_gold - gold, spent} | failures],
            else: failures

        {saves, failures}
      end

    saves = results |> Enum.map(&elem(&1, 0)) |> Enum.sum()
    failures = Enum.flat_map(results, &elem(&1, 1))

    assert failures == [],
           "#{length(failures)} of the saves failed: #{inspect(Enum.take(failures, 20), limit: :infinity)}"

    # every body; every option of the client's index (as the round-trip test's stylist pass;
    # 901 over 15 bodies with client build 16042's tables), those with no price row included
    assert Enum.sort(bodies()) == Ref.bodies(ref)
    assert saves == Ref.option_count(ref) - length(Ref.bodies(ref))
  end

  test "every race change of every class, in service tokens: allowed races taken, the others refused" do
    ref = Ref.load()
    previous = Application.get_env(:bezgelor_world, :storefront_mode)
    Application.put_env(:bezgelor_world, :storefront_mode, :free)

    on_exit(fn ->
      if previous,
        do: Application.put_env(:bezgelor_world, :storefront_mode, previous),
        else: Application.delete_env(:bezgelor_world, :storefront_mode)
    end)

    creations =
      Enum.filter(
        Store.get_all_character_creations(),
        &(Map.get(&1, :enabled) in [true, 1] and &1.raceId != 0)
      )

    allowed = MapSet.new(creations, &{&1.factionId, &1.raceId, &1.classId, &1.sex})

    failures =
      for {faction, class} <- Enum.uniq(Enum.map(creations, &{&1.factionId, &1.classId})),
          {f2, race, sex} <- bodies(),
          f2 == faction,
          # start from another race of the faction that the class can be
          from =
            Enum.find(bodies(), fn {f, r, s} ->
              f == faction and r != race and MapSet.member?(allowed, {f, r, class, s})
            end),
          from != nil,
          reduce: [] do
        failures ->
          base = Enum.map(options(ref, from), fn {l, [v | _]} -> {l, v} end)
          {account, character} = character(from, base)
          # the class under test (the stylist reads it from the character it is given)
          character = %{character | class: class}
          target = Enum.map(options(ref, {faction, race, sex}), fn {l, [v | _]} -> {l, v} end)
          {labels, values} = Enum.unzip(target)

          request = %ClientCharacterAppearanceChange{
            race: race,
            sex: sex,
            labels: labels,
            values: values,
            bones: [],
            use_service_tokens: true
          }

          expected? = MapSet.member?(allowed, {faction, race, class, sex})

          case {expected?, Stylist.change(ctx(account, character), request)} do
            {true,
             {_,
              [{:appearance_changed, %{race: ^race, sex: ^sex}}, {:return_to_character_select, _}]}} ->
              failures

            {false, {[], []}} ->
              failures

            {expected?, result} ->
              [{faction, class, race, sex, expected?, result} | failures]
          end
      end

    assert failures == [], inspect(Enum.take(failures, 10), limit: :infinity)
  end
end
