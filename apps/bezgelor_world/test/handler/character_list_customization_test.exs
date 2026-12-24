defmodule BezgelorWorld.Handler.CharacterListCustomizationTest do
  @moduledoc """
  The character list repairs a stored look before it is sent
  (BezgelorProtocol.Customization.repair/1), so the list and the world show the body the
  client draws for it: a value its race and sex cannot pick is replaced, and visuals that
  are not those its values draw (a body slot missing from an older bug) are drawn again
  from the values and saved. Only the body visuals the rule draws are stored there; gear is
  sent apart, from the inventory. A look stored as its values draw is not written. A stored
  label the index does not have is left as it is, for every body. Expected looks come from
  the client tables (`BezgelorProtocol.CustomizationReference`, which reads the JSON on its
  own).
  """
  use BezgelorDb.DataCase

  import Ecto.Query
  import ExUnit.CaptureLog

  alias BezgelorDb.{Characters, Repo}
  alias BezgelorDb.Schema.CharacterAppearance
  alias BezgelorProtocol.CustomizationReference, as: Ref
  alias BezgelorProtocol.Handler.CharacterListHandler

  # An Exile Aurin woman (faction 167, race 4, sex 1). Live characters were created with Skin
  # Color 19 and Hair Color 115, which no row of hers names, so the face (ItemSlot 24), the
  # skin (25) and the ears (27) were left out of their bodies. Here: a value no row of any race
  # names for Skin Color (label 2) and Hair Color (label 4), the first value of every other
  # label.
  @body {167, 4, 1}

  setup_all do
    ref = Ref.load()
    base = Ref.base(ref, @body)
    bad = %{2 => Ref.unnamed_value(ref, 2), 4 => Ref.unnamed_value(ref, 4)}

    {:ok,
     ref: ref,
     labels: Enum.map(base, &elem(&1, 0)),
     kept: Enum.map(base, &elem(&1, 1)),
     sent: Enum.map(base, fn {l, v} -> Map.get(bad, l, v) end)}
  end

  test "the list and the saved row carry the kept values and the client table's look", ctx do
    realm = ensure_realm()
    Application.put_env(:bezgelor_realm, :realm_id, realm.id)
    account = create_account("look")

    sent_look = table_look(ctx, ctx.labels, ctx.sent)
    character = aurin_woman(account, realm, ctx.labels, ctx.sent, as_visuals(sent_look))

    assert {:reply_multi_world_encrypted, packets, _state} =
             CharacterListHandler.handle(<<>>, %{session_data: %{account_id: account.id}})

    assert {:server_character_list, _bytes} = List.keyfind(packets, :server_character_list, 0)

    stored = Characters.get_character(account.id, character.id)
    assert stored.appearance.values == ctx.kept

    want = table_look(ctx, ctx.labels, ctx.kept)
    assert Ref.as_map(stored.appearance.visuals) == want
    assert Map.keys(want) -- Map.keys(sent_look) != []
  end

  defp aurin_woman(account, realm, labels, values, visuals) do
    {faction, race, sex} = @body

    {:ok, character} =
      Characters.create_character(
        account.id,
        character_attrs(race: race, sex: sex, class: 7, faction_id: faction, realm_id: realm.id),
        %{labels: labels, values: values, bones: [], visuals: visuals}
      )

    character
  end

  # The list for the account, with the repair's :info lines captured (the test config logs
  # :warning and up; the level is put back after).
  defp list(account) do
    level = Logger.level()
    Logger.configure(level: :info)
    on_exit(fn -> Logger.configure(level: level) end)

    capture_log([level: :info], fn ->
      assert {:reply_multi_world_encrypted, packets, _state} =
               CharacterListHandler.handle(<<>>, %{session_data: %{account_id: account.id}})

      assert {:server_character_list, _bytes} = List.keyfind(packets, :server_character_list, 0)
    end)
  end

  # The look the client table gives the body's values, `%{slot => display_id}`.
  defp table_look(ctx, labels, values),
    do: Ref.look(Ref.index(ctx.ref, @body), Enum.zip(labels, values))

  defp as_visuals(look), do: for({slot, display} <- look, do: %{slot: slot, display_id: display})

  test "a look of values its race and sex can pick, stored without a body slot, is drawn again from its values, saved and logged",
       ctx do
    realm = ensure_realm()
    Application.put_env(:bezgelor_realm, :realm_id, realm.id)
    account = create_account("look")

    drawn = table_look(ctx, ctx.labels, ctx.kept)
    skin = Map.fetch!(drawn, 25)

    character =
      aurin_woman(account, realm, ctx.labels, ctx.kept, as_visuals(Map.delete(drawn, 25)))

    log = list(account)

    stored = Characters.get_character(account.id, character.id)
    assert stored.appearance.values == ctx.kept
    assert Ref.as_map(stored.appearance.visuals) == drawn

    assert log =~
             "[Customization] Character #{character.id}: look redrawn (slot, stored, drawn): [{25, nil, #{skin}}]"

    refute log =~ "values no row names replaced"
  end

  test "a look stored as its values draw is not written, and nothing is logged", ctx do
    realm = ensure_realm()
    Application.put_env(:bezgelor_realm, :realm_id, realm.id)
    account = create_account("look")

    drawn = table_look(ctx, ctx.labels, ctx.kept)
    character = aurin_woman(account, realm, ctx.labels, ctx.kept, as_visuals(drawn))

    # an updated_at no save leaves as it is
    long_ago = ~U[2020-01-01 00:00:00Z]

    {1, _} =
      Repo.update_all(
        from(a in CharacterAppearance, where: a.id == ^character.appearance.id),
        set: [updated_at: long_ago]
      )

    log = list(account)

    stored = Characters.get_character(account.id, character.id)
    assert stored.appearance.updated_at == long_ago
    assert stored.appearance.values == ctx.kept
    assert Ref.as_map(stored.appearance.visuals) == drawn
    refute log =~ "[Customization]"
  end

  # v1.2.6's starter characters were stored with race 0's and the other faction's labels as
  # well, which the client's index does not have: the list leaves them as they are (no row
  # draws from them).
  test "stored labels outside the index, of no faction and of the other faction, are left as they are and draw nothing, for every body",
       ctx do
    realm = ensure_realm()
    Application.put_env(:bezgelor_realm, :realm_id, realm.id)

    failures =
      for body <- Ref.bodies(ctx.ref),
          problem <- stored_outside_problems(ctx.ref, realm, body),
          do: {body, problem}

    assert failures == [], inspect(failures, limit: :infinity)
  end

  # A character of the body stored with its base look plus one label of no faction and one of
  # the other faction (value 1), and the visuals the base look draws: after a character list,
  # stored as it was and nothing logged.
  defp stored_outside_problems(ref, realm, {faction, race, sex} = body) do
    {none, other} = Ref.outside_labels(ref, body)
    base = Ref.base(ref, body)
    {labels, values} = Enum.unzip(Enum.sort([{hd(none), 1}, {hd(other), 1} | base]))
    drawn = Ref.look(Ref.index(ref, body), base)
    account = create_account("look")

    {:ok, character} =
      Characters.create_character(
        account.id,
        character_attrs(
          race: race,
          sex: sex,
          class: Ref.creation_row(ref, body)["classId"],
          faction_id: faction,
          realm_id: realm.id
        ),
        %{labels: labels, values: values, bones: [], visuals: as_visuals(drawn)}
      )

    log = list(account)
    stored = Characters.get_character(account.id, character.id)

    [
      {:labels, stored.appearance.labels == labels},
      {:values, stored.appearance.values == values},
      {:visuals, Ref.as_map(stored.appearance.visuals) == drawn},
      {:nothing_logged, not (log =~ "[Customization]")}
    ]
    |> Enum.reject(&elem(&1, 1))
    |> Enum.map(&elem(&1, 0))
  end
end
