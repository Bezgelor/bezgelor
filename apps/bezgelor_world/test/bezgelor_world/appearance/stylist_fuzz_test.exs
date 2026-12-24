defmodule BezgelorWorld.Appearance.StylistFuzzTest do
  @moduledoc """
  ClientCharacterAppearanceChange with arbitrary bytes through the real handler
  (`BezgelorWorld.Handler.StylistHandler`), for a player in the world: it never raises,
  answers as a handler does, and changes nothing that a refused save would.
  """
  use BezgelorDb.DataCase
  use ExUnitProperties

  alias BezgelorDb.{Characters, Inventory}
  alias BezgelorWorld.Handler.StylistHandler

  property "any payload is handled without a crash and changes nothing unless it is a valid save" do
    {account, character} = account_with_character()
    {:ok, _} = Inventory.modify_currency(character.id, :gold, 1_000_000)
    gold = Inventory.get_currency(character.id, :gold)
    before = Characters.get_character(account.id, character.id).appearance

    state = %{
      session_data: %{
        account_id: account.id,
        character_id: character.id,
        character: character,
        in_world: true
      }
    }

    check all(payload <- binary(min_length: 0, max_length: 600), max_runs: 300) do
      result = StylistHandler.handle(payload, state)
      assert match?({:ok, _}, result) or match?({:reply_multi_world_encrypted, _, _}, result)
    end

    # Not at a stylist (no unit recorded): nothing was stored or paid, whatever was sent.
    assert Inventory.get_currency(character.id, :gold) == gold
    assert Characters.get_character(account.id, character.id).appearance.values == before.values
  end

  property "random well-formed looks at a stylist: never a crash; accepted ones are whole and cost their price" do
    {account, character} = account_with_character()

    {:ok, _} =
      character.appearance
      |> BezgelorDb.Schema.CharacterAppearance.changeset(%{
        labels: [2, 3, 4, 7, 22, 24, 25],
        values: [1, 1, 1, 1, 1, 1, 1]
      })
      |> BezgelorDb.Repo.update()

    {:ok, _} = Inventory.modify_currency(character.id, :gold, 900_000_000)
    labels_pool = [1, 2, 3, 4, 5, 7, 10, 13, 14, 16, 17, 20, 21, 22, 23, 24, 25, 26, 27]

    base = [{2, 1}, {3, 1}, {4, 1}, {7, 1}, {22, 1}, {24, 1}, {25, 1}]
    offered = BezgelorProtocol.Customization.pickable(1, 0, 167)

    # Half the cases: random labels; half: the character's own look with a few values changed,
    # to an offered value or to any small number.
    random_look =
      bind(uniq_list_of(member_of(labels_pool), max_length: 12, max_tries: 100), fn labels ->
        map(list_of(integer(0..40), length: length(labels)), &{labels, &1})
      end)

    mutated_look =
      map(
        list_of(
          tuple(
            {member_of(Enum.map(base, &elem(&1, 0))),
             one_of([integer(0..40), constant(:offered)]), integer(0..1000)}
          ),
          max_length: 3
        ),
        fn changes ->
          look =
            Enum.reduce(changes, Map.new(base), fn
              {label, :offered, pick}, acc ->
                list = Map.get(offered, label, [1])
                Map.put(acc, label, Enum.at(list, rem(pick, length(list))))

              {label, value, _}, acc ->
                Map.put(acc, label, value)
            end)

          Enum.unzip(Enum.sort(look))
        end
      )

    check all(
            race <- one_of([constant(1), member_of([1, 3, 4, 5, 13, 16, 2, 0])]),
            sex <- one_of([constant(0), member_of([0, 1, 2])]),
            {labels, values} <- one_of([random_look, mutated_look]),
            bones <-
              one_of([
                constant([]),
                list_of(float(min: -1.5, max: 1.5), max_length: 48),
                list_of(float(min: -12.0, max: 12.0), max_length: 70)
              ]),
            tokens <- boolean(),
            max_runs: 400
          ) do
      current = Characters.get_character(account.id, character.id)
      gold = Inventory.get_currency(character.id, :gold)

      request = %BezgelorProtocol.Packets.World.ClientCharacterAppearanceChange{
        race: race,
        sex: sex,
        labels: labels,
        values: values,
        bones: bones,
        use_service_tokens: tokens
      }

      priced = BezgelorWorld.Appearance.Stylist.price(current, request)

      ctx = %{
        account_id: account.id,
        character_id: character.id,
        character: current,
        at_stylist?: true
      }

      case BezgelorWorld.Appearance.Stylist.change(ctx, request) do
        {_packets, [{:appearance_changed, stored} | relog]} ->
          assert {:ok, {kind, cost}} = priced
          # A new race or sex, and only that, sends the player back to character select.
          new_body? = {stored.race, stored.sex} != {current.race, current.sex}

          assert relog ==
                   if(new_body?,
                     do: [
                       {:return_to_character_select, BezgelorWorld.Appearance.Stylist.relog_ms()}
                     ],
                     else: []
                   )

          worn = MapSet.new(stored.appearance.visuals, &(&1[:slot] || &1["slot"]))
          assert Enum.all?([24, 25, 26, 28, 70], &MapSet.member?(worn, &1))

          if kind == :credits,
            do: assert(Inventory.get_currency(character.id, :gold) == gold - cost)

        {[], []} ->
          assert Inventory.get_currency(character.id, :gold) == gold
      end
    end
  end
end
