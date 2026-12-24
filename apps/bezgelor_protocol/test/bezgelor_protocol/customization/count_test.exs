defmodule BezgelorProtocol.Customization.CountTest do
  @moduledoc """
  The count of stored looks the character list would change
  (`BezgelorProtocol.Customization.Count`, `mix bezgelor.looks.count`), on made-up characters:
  it reads the export the task documents, names the looks and slots that change, writes
  nothing, and says what the character list then does. Expected looks come from the client
  tables (`BezgelorProtocol.CustomizationReference`, which reads the JSON on its own).
  """
  use BezgelorDb.DataCase

  alias BezgelorDb.{Characters, Repo}
  alias BezgelorDb.Schema.CharacterAppearance
  alias BezgelorProtocol.Customization
  alias BezgelorProtocol.Customization.Count
  alias BezgelorProtocol.CustomizationReference, as: Ref

  # The query of `Mix.Tasks.Bezgelor.Looks.Count`.
  @export """
  SELECT json_build_object('character_id', c.id, 'race', c.race,
    'sex', c.sex, 'faction_id', c.faction_id, 'labels', a.labels, 'values', a.values,
    'visuals', a.visuals) FROM characters c
    JOIN character_appearances a ON a.character_id = c.id
    WHERE c.deleted_at IS NULL ORDER BY c.id
  """

  @aurin_man {167, 4, 0}
  @ears 27
  @skin_label 2

  setup_all do
    {:ok, ref: Ref.load()}
  end

  setup do
    {:ok, account: create_account("looks"), realm: ensure_realm()}
  end

  defp store(ctx, {faction, race, sex} = body, pairs, look) do
    {labels, values} = Enum.unzip(pairs)

    {:ok, character} =
      Characters.create_character(
        ctx.account.id,
        character_attrs(
          race: race,
          sex: sex,
          class: Ref.creation_row(ctx.ref, body)["classId"],
          faction_id: faction,
          realm_id: ctx.realm.id
        ),
        %{
          labels: labels,
          values: values,
          bones: [],
          visuals: for({slot, display} <- look, do: %{slot: slot, display_id: display})
        }
      )

    character
  end

  defp drawn(ctx, body, pairs), do: Ref.look(Ref.index(ctx.ref, body), pairs)

  # The export's lines, as psql -At prints them.
  defp export do
    for [row] <- Repo.query!(@export).rows,
        do: if(is_binary(row), do: row, else: Jason.encode!(row))
  end

  defp stored, do: Map.new(Repo.all(CharacterAppearance), &{&1.character_id, &1})

  test "the documented query is the one tested here" do
    {:docs_v1, _, _, _, %{"en" => doc}, _, _} = Code.fetch_docs(Mix.Tasks.Bezgelor.Looks.Count)
    squeeze = &(&1 |> String.split() |> Enum.join(" "))
    assert squeeze.(doc) =~ squeeze.(@export)
  end

  test "counts by body, slot and value, lists old and new, writes nothing, and the character list does just that",
       ctx do
    base = Ref.base(ctx.ref, @aurin_man)
    look = drawn(ctx, @aurin_man, base)

    fine = store(ctx, @aurin_man, base, look)
    ears = store(ctx, @aurin_man, base, Map.put(look, @ears, 1))
    faceless = store(ctx, @aurin_man, base, Map.delete(look, 25))

    bad = Ref.unnamed_value(ctx.ref, @skin_label)
    kept = Map.new(base)[@skin_label]
    bad_pairs = for {l, v} <- base, do: {l, if(l == @skin_label, do: bad, else: v)}
    value = store(ctx, @aurin_man, bad_pairs, drawn(ctx, @aurin_man, bad_pairs))

    # a slot no row of the body draws
    extra = store(ctx, @aurin_man, base, Map.put(look, 99, 7))
    no_labels = store(ctx, @aurin_man, [], look)

    before = stored()
    count = export() |> Count.parse() |> Count.count()
    assert stored() == before

    changed = Map.new(count.changed, fn {look, changes} -> {look.id, changes} end)

    assert Enum.sort(Map.keys(changed)) ==
             Enum.sort([ears.id, faceless.id, value.id, extra.id])

    assert count.looks == 6
    assert count.kept == 1
    assert count.no_labels == 1
    assert count.no_rows == 0
    assert count.bodies == %{{4, 0, 167} => 6}

    assert changed[ears.id].fixes == []
    assert changed[ears.id].redrawn == [{@ears, 1, look[@ears]}]
    assert changed[faceless.id].redrawn == [{25, nil, look[25]}]
    assert changed[value.id].fixes == [{@skin_label, bad, kept}]
    assert changed[extra.id].redrawn == [{99, 7, nil}]

    report = Count.render(count)
    assert report =~ "Stored looks read: 6\n  would change: 4\n"
    assert report =~ "with a value replaced: 1\n"
    assert report =~ "drawn otherwise, values kept: 3\n"
    assert report =~ "with a slot that is drawn now and would be empty: 1\n"
    assert report =~ "Aurin male Exile: 4 / 6"
    assert report =~ "ears (27): 1 (1 / 0 / 0)"
    assert report =~ "#{@skin_label}: #{bad} -> #{kept}, 1"
    assert report =~ "  #{ears.id} Aurin male Exile: ears (27): 1 -> #{look[@ears]}"
    assert report =~ "label #{@skin_label}: #{bad} -> #{kept}"

    # The character list saves what was counted, and nothing else; a second list saves nothing.
    ctx.account.id |> Characters.list_characters() |> Customization.repair_all()
    now = stored()

    for {id, changes} <- changed do
      assert now[id].values == changes.values
      assert Ref.as_map(now[id].visuals) == Ref.as_map(changes.visuals)
    end

    for id <- [fine.id, no_labels.id], do: assert(now[id] == before[id])

    assert %{changed: [], kept: 5} = export() |> Count.parse() |> Count.count()
  end

  test "a look the client draws from its own list is never counted, for every body", ctx do
    looks =
      for {{faction, race, sex} = body, i} <- Enum.with_index(Ref.bodies(ctx.ref)) do
        base = Ref.base(ctx.ref, body)
        {labels, values} = Enum.unzip(base)

        %{
          id: i,
          race: race,
          sex: sex,
          faction_id: faction,
          appearance: %{
            labels: labels,
            values: values,
            visuals: for({s, d} <- drawn(ctx, body, base), do: %{"slot" => s, "display_id" => d})
          }
        }
      end

    count = Count.count(looks)
    assert looks != []
    assert count.changed == []
    assert count.kept == length(looks)
  end

  test "a body without rows is counted as left alone" do
    line =
      ~s({"character_id":1,"race":99,"sex":0,"faction_id":167,"labels":[1],"values":[1],) <>
        ~s("visuals":[{"slot":24,"display_id":5}]})

    count = [line] |> Count.parse() |> Count.count()
    assert %{looks: 1, no_rows: 1, changed: []} = count
  end

  test "a line that is no stored look stops the count" do
    good =
      ~s({"character_id":1,"race":4,"sex":0,"faction_id":167,"labels":null,"values":null,"visuals":null})

    assert [%{id: 1, appearance: %{labels: []}}] = Count.parse([good, "\n"])

    assert_raise ArgumentError, "line 2 is not a stored look", fn ->
      Count.parse([good, String.slice(good, 0, 40)])
    end
  end
end
