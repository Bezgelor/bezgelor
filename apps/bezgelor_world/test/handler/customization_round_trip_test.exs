defmodule BezgelorWorld.Handler.CustomizationRoundTripTest do
  @moduledoc """
  Every option the creation screen offers, for every race and sex of both factions, comes
  through creation (`CharacterCreateHandler`), the character list's repair
  (`CharacterListHandler`) and the stylist (`BezgelorWorld.Appearance.Stylist.change/2`)
  with its values unchanged and the look the client table gives it
  (`BezgelorProtocol.CustomizationReference`, which reads the JSON on its own).

  An option is the first value of every label with one label changed to one of its values.
  The stylist sells every option: the one value the creation screen offers with no price row
  (CharacterCustomizationSelection), the Dominion Chua man's body type 100, at 0, as the
  client's stylist screen shows it.
  """
  use BezgelorDb.DataCase

  import ExUnit.CaptureLog

  alias BezgelorDb.{Characters, Inventory}
  alias BezgelorProtocol.{PacketReader, PacketWriter}
  alias BezgelorProtocol.CustomizationReference, as: Ref
  alias BezgelorProtocol.Handler.{CharacterCreateHandler, CharacterListHandler}
  alias BezgelorProtocol.Packets.World.ClientCharacterAppearanceChange
  alias BezgelorWorld.Appearance.Stylist

  @moduletag timeout: 1_800_000

  setup do
    realm = ensure_realm()
    Application.put_env(:bezgelor_realm, :realm_id, realm.id)
    {:ok, ref: Ref.load()}
  end

  # The first value of every label, then each label at each of its other values.
  defp options(ref, body) do
    base = Ref.base(ref, body)

    changed =
      for {label, values} <- Enum.sort(Ref.offered(ref, body)),
          value <- values,
          {^label, first} = List.keyfind(base, label, 0),
          value != first,
          do: {{label, value}, with_value(base, label, value)}

    [{:first_values, base} | changed]
  end

  defp with_value(look, label, value),
    do: Enum.map(look, fn {l, v} -> if l == label, do: {l, value}, else: {l, v} end)

  defp drawn(ref, body, look), do: Ref.look(Ref.index(ref, body), look)

  # Values and look of a stored character against the option: [] or [problem].
  defp check(ref, body, look, appearance, step) do
    {_labels, values} = Enum.unzip(look)
    visuals = appearance.visuals || []
    got = Ref.as_map(visuals)
    want = drawn(ref, body, look)

    cond do
      appearance.values != values -> [{step, :values, appearance.values}]
      length(visuals) != map_size(got) -> [{step, :slot_twice, visuals}]
      got != want -> [{step, :look, diff(got, want)}]
      true -> []
    end
  end

  defp diff(got, want) do
    for slot <- Enum.uniq(Map.keys(got) ++ Map.keys(want)),
        Map.get(got, slot) != Map.get(want, slot),
        do: {slot, :got, Map.get(got, slot), :want, Map.get(want, slot)}
  end

  test "every option comes through creation and the character list unchanged, with the client table's look",
       %{ref: ref} do
    results =
      for body <- Ref.bodies(ref), {option, look} <- options(ref, body) do
        account = create_account("rt")
        character = create(account, Ref.creation_row(ref, body), look)

        problems =
          case character do
            {:refused, result} ->
              [{:creation, :refused, result}]

            character ->
              created = check(ref, body, look, character.appearance, :creation)

              {:reply_multi_world_encrypted, _packets, _state} =
                CharacterListHandler.handle(<<>>, %{session_data: %{account_id: account.id}})

              listed = Characters.get_character(account.id, character.id)
              created ++ check(ref, body, look, listed.appearance, :character_list)
          end

        {body, option, problems}
      end

    failures =
      for {body, option, problems} <- results, problems != [], do: {body, option, problems}

    assert failures == [],
           "#{length(failures)} of #{length(results)} options changed:\n" <>
             Enum.map_join(failures, "\n", &inspect(&1, limit: :infinity))

    # every option of every body (916 over 15 bodies with client build 16042's tables)
    assert length(results) == Ref.option_count(ref)
  end

  test "every option the stylist sells comes through it unchanged, with the client table's look",
       %{ref: ref} do
    results =
      for {faction, race, sex} = body <- Ref.bodies(ref) do
        base = Ref.base(ref, body)
        row = Ref.creation_row(ref, body)
        account = create_account("rts")

        character =
          create_character!(account.id, %{
            race: race,
            sex: sex,
            faction_id: faction,
            class: row["classId"]
          })

        {labels, values} = Enum.unzip(base)

        {:ok, _} =
          character.appearance
          |> BezgelorDb.Schema.CharacterAppearance.changeset(%{
            labels: labels,
            values: values,
            bones: [],
            visuals: for({s, d} <- drawn(ref, body, base), do: %{slot: s, display_id: d})
          })
          |> BezgelorDb.Repo.update()

        {:ok, _} = Inventory.modify_currency(character.id, :gold, 900_000_000)

        for {option, look} <- tl(options(ref, body)) do
          current = Characters.get_character(account.id, character.id)
          {labels, values} = Enum.unzip(look)

          request = %ClientCharacterAppearanceChange{
            race: race,
            sex: sex,
            labels: labels,
            values: values,
            bones: [],
            use_service_tokens: false
          }

          ctx = %{
            account_id: account.id,
            character_id: character.id,
            character: current,
            at_stylist?: true
          }

          problems =
            case Stylist.change(ctx, request) do
              {_packets, [{:appearance_changed, stored}]} ->
                check(ref, body, look, stored.appearance, :stylist)

              {[], []} ->
                [{:stylist, :refused, Stylist.price(current, request)}]
            end

          {body, option, problems}
        end
      end
      |> List.flatten()

    failures =
      for {body, option, problems} <- results, problems != [], do: {body, option, problems}

    assert failures == [],
           "#{length(failures)} of #{length(results)} stylist options changed:\n" <>
             Enum.map_join(failures, "\n", &inspect(&1, limit: :infinity))

    # every option of every body but its first look (901 with client build 16042's tables), the
    # ones with no price row included (Chua body type 100 there)
    assert length(results) == Ref.option_count(ref) - length(Ref.bodies(ref))
  end

  # The client never sends a label its index does not have (BezgelorProtocol.Customization):
  # creation and the stylist leave a crafted one out, unless it is the other faction's, which
  # the stylist refuses as before.
  test "labels outside the index are not stored, at creation or at the stylist, for every body",
       %{ref: ref} do
    failures =
      for body <- Ref.bodies(ref),
          {none, other} = Ref.outside_labels(ref, body),
          base = Ref.base(ref, body),
          extra = Enum.take(none, 15 - length(base)),
          problem <- outside_label_problems(ref, body, base, extra, other),
          do: {body, problem}

    assert failures == [], inspect(failures, limit: :infinity)
  end

  defp outside_label_problems(ref, {faction, race, sex} = body, base, extra, other) do
    sent = Enum.sort(base ++ Enum.map(extra, &{&1, 1}))
    account = create_account("rto")

    created =
      case create(account, Ref.creation_row(ref, body), sent) do
        {:refused, result} ->
          [{:creation, :refused, result}]

        character ->
          check(ref, body, base, character.appearance, :creation) ++
            if(character.appearance.labels == Enum.map(base, &elem(&1, 0)),
              do: [],
              else: [{:creation, :labels, character.appearance.labels}]
            )
      end

    character = stylist_character(ref, body, base)

    {label, values} =
      ref |> Ref.offered(body) |> Enum.sort() |> Enum.find(&(length(elem(&1, 1)) > 1))

    look = with_value(base, label, Enum.at(values, 1))

    {result, log} =
      with_info_log(fn ->
        stylist_save(
          account_of(character),
          character,
          race,
          sex,
          Enum.sort(look ++ Enum.map(extra, &{&1, 1}))
        )
      end)

    # the left-out labels, logged once (`extra` is in label order, as sent)
    line = "[Stylist] labels outside the index left out: #{inspect(extra)}"
    logged = if length(String.split(log, line)) == 2, do: [], else: [{:stylist, :log_line}]

    saved =
      case result do
        {:ok, stored, paid} ->
          want_paid = Ref.price(ref, label, Enum.at(values, 1)) || 0

          check(ref, body, look, stored.appearance, :stylist) ++
            if(stored.appearance.labels == Enum.map(look, &elem(&1, 0)),
              do: [],
              else: [{:stylist, :labels, stored.appearance.labels}]
            ) ++
            if(paid == want_paid, do: [], else: [{:stylist, :paid, paid, want_paid}]) ++
            logged

        :refused ->
          [{:stylist, :refused}]
      end

    refused =
      for o <- other,
          current = Characters.get_character(account_of(character).id, character.id),
          {labels, values} = Enum.unzip(Enum.sort([{o, 1} | look])),
          Stylist.price(current, %ClientCharacterAppearanceChange{
            race: race,
            sex: sex,
            labels: labels,
            values: values,
            bones: [],
            use_service_tokens: false
          }) != {:error, {:label_of_other_faction, o}},
          do: {:stylist, :other_faction_label_taken, o, faction}

    created ++ saved ++ refused
  end

  # v1.2.6's starter characters were stored with race 0's and the other faction's labels as
  # well. The client sends the labels of its index only: the stylist takes that look and
  # stores it without the others.
  test "a character stored with labels outside its index saves at the stylist with the client's labels, for every body",
       %{ref: ref} do
    failures =
      for body <- Ref.bodies(ref),
          {[outside | _], _other} = Ref.outside_labels(ref, body),
          base = Ref.base(ref, body),
          stored_look = Enum.sort([{outside, 1} | base]),
          character = stylist_character(ref, body, stored_look),
          {label, values} =
            ref |> Ref.offered(body) |> Enum.sort() |> Enum.find(&(length(elem(&1, 1)) > 1)),
          look = with_value(base, label, Enum.at(values, 1)),
          {_faction, race, sex} = body,
          problem <-
            (case stylist_save(account_of(character), character, race, sex, look) do
               {:ok, stored, _paid} ->
                 check(ref, body, look, stored.appearance, :stylist) ++
                   if(stored.appearance.labels == Enum.map(look, &elem(&1, 0)),
                     do: [],
                     else: [{:labels, stored.appearance.labels}]
                   )

               :refused ->
                 [{:refused, Stylist.price(character, request(race, sex, look))}]
             end),
          do: {body, problem}

    assert failures == [], inspect(failures, limit: :infinity)
  end

  defp request(race, sex, look) do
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

  # A character of the body stored with `look` (and the visuals the table gives the body's own
  # labels of it), with gold to spend.
  defp stylist_character(ref, {faction, race, sex} = body, look) do
    account = create_account("rts")

    character =
      create_character!(account.id, %{
        race: race,
        sex: sex,
        faction_id: faction,
        class: Ref.creation_row(ref, body)["classId"]
      })

    {labels, values} = Enum.unzip(look)

    {:ok, _} =
      character.appearance
      |> BezgelorDb.Schema.CharacterAppearance.changeset(%{
        labels: labels,
        values: values,
        bones: [],
        visuals: for({s, d} <- drawn(ref, body, look), do: %{slot: s, display_id: d})
      })
      |> BezgelorDb.Repo.update()

    {:ok, _} = Inventory.modify_currency(character.id, :gold, 900_000_000)
    Characters.get_character(account.id, character.id)
  end

  defp account_of(character), do: %{id: character.account_id}

  # `fun`'s result and its :info lines (the test config logs :warning and up; the level is put
  # back after).
  defp with_info_log(fun) do
    level = Logger.level()
    Logger.configure(level: :info)

    try do
      with_log([level: :info], fun)
    after
      Logger.configure(level: level)
    end
  end

  # Save `look` at the stylist: {:ok, stored character, credits paid} or :refused.
  defp stylist_save(account, character, race, sex, look) do
    current = Characters.get_character(account.id, character.id)
    before = Inventory.get_currency(character.id, :gold)

    ctx = %{
      account_id: account.id,
      character_id: character.id,
      character: current,
      at_stylist?: true
    }

    case Stylist.change(ctx, request(race, sex, look)) do
      {_packets, [{:appearance_changed, stored}]} ->
        {:ok, stored, before - Inventory.get_currency(character.id, :gold)}

      {[], []} ->
        :refused
    end
  end

  # Three Aurin men made on 2026-12-20 on v1.2.6 (test characters): labels and values as
  # stored. v1.2.6 stored their ears (ItemSlot 27) from
  # the row of the ear style alone; the client draws them from the row of the ear style and
  # hair colour.
  @aurin_man {167, 4, 0}
  @aurin_labels [1, 2, 3, 4, 7, 10, 25]
  @stored [[9, 6, 12, 3, 11, 7, 10], [5, 3, 8, 8, 9, 2, 80], [9, 5, 11, 3, 10, 4, 90]]

  test "Aurin men stored with v1.2.6's ears get the client table's at the next character list, values kept",
       %{ref: ref} do
    Ref.assert_build_16042(ref, "These stored Aurin men")

    for values <- @stored do
      look = Enum.zip(@aurin_labels, values)
      want = drawn(ref, @aurin_man, look)
      ear_style = values |> Enum.at(Enum.find_index(@aurin_labels, &(&1 == 10)))

      [plain_ears] =
        for r <- Ref.enabled(ref, 4, 0), Ref.pairs(r) == [{10, ear_style}], do: r["itemDisplayId"]

      assert plain_ears != want[27], "this look's ears were right on v1.2.6, so it proves nothing"
      old = Map.put(want, 27, plain_ears)

      account = create_account("old")

      {:ok, character} =
        Characters.create_character(
          account.id,
          character_attrs(race: 4, sex: 0, class: 7, faction_id: 167),
          %{
            labels: @aurin_labels,
            values: values,
            bones: [],
            visuals: for({s, d} <- old, do: %{slot: s, display_id: d})
          }
        )

      {:reply_multi_world_encrypted, _packets, _state} =
        CharacterListHandler.handle(<<>>, %{session_data: %{account_id: account.id}})

      stored = Characters.get_character(account.id, character.id)
      assert stored.appearance.values == values
      assert Ref.as_map(stored.appearance.visuals) == want
    end
  end

  # Two Mordesh men made on 2026-12-20 on the first version of this fix (test characters),
  # hair style 1 and hair colour 8: labels and values as stored.
  # That version drew their scalp (ItemSlot 28) from race 0's row for hair style 1 and hair
  # colour 8, and in game the top of the head was hollow; the creation screen shows their own
  # row for hair style 1 alone.
  @mordesh_man {167, 16, 0}
  @mordesh_labels [1, 2, 3, 4, 7, 17, 25]
  @mordesh_stored [[4, 1, 1, 8, 3, 5, 90], [5, 2, 1, 8, 3, 2, 1]]

  test "Mordesh men stored with race 0's scalp get their own at the next character list, values kept",
       %{ref: ref} do
    Ref.assert_build_16042(ref, "These stored Mordesh men")

    [own_scalp] =
      for r <- Ref.enabled(ref, 16, 0),
          r["itemSlotId"] == 28,
          Ref.pairs(r) == [{3, 1}],
          do: r["itemDisplayId"]

    [shared_scalp] =
      for r <- Ref.enabled(ref, 0, 0),
          r["itemSlotId"] == 28,
          Ref.pairs(r) == [{3, 1}, {4, 8}],
          do: r["itemDisplayId"]

    for values <- @mordesh_stored do
      want = drawn(ref, @mordesh_man, Enum.zip(@mordesh_labels, values))
      assert want[28] == own_scalp
      old = Map.put(want, 28, shared_scalp)

      account = create_account("old")

      {:ok, character} =
        Characters.create_character(
          account.id,
          character_attrs(race: 16, sex: 0, class: 1, faction_id: 167),
          %{
            labels: @mordesh_labels,
            values: values,
            bones: [],
            visuals: for({s, d} <- old, do: %{slot: s, display_id: d})
          }
        )

      {:reply_multi_world_encrypted, _packets, _state} =
        CharacterListHandler.handle(<<>>, %{session_data: %{account_id: account.id}})

      stored = Characters.get_character(account.id, character.id)
      assert stored.appearance.values == values
      assert Ref.as_map(stored.appearance.visuals) == want
    end
  end

  # A Mordesh man (a test character) stored with skin colour 4, a value only race 0's rows
  # name: v1.2.6 kept it and drew no head or face skin (ItemSlot 24 and 25), and in game on
  # 2026-12-21 he had an untextured grey head with blank eyes. The client has no row for it.
  @mordesh_skin_4 [5, 4, 1, 9, 3, 4, 70]

  test "a Mordesh man stored with skin colour 4 gets skin colour 1 and a whole look at the next character list",
       %{ref: ref} do
    Ref.assert_build_16042(ref, "This stored Mordesh man")
    old = drawn(ref, @mordesh_man, Enum.zip(@mordesh_labels, @mordesh_skin_4))
    refute Map.has_key?(old, 24) or Map.has_key?(old, 25)

    kept = List.replace_at(@mordesh_skin_4, 1, 1)
    want = drawn(ref, @mordesh_man, Enum.zip(@mordesh_labels, kept))
    assert Map.has_key?(want, 24) and Map.has_key?(want, 25)

    account = create_account("old")

    {:ok, character} =
      Characters.create_character(
        account.id,
        character_attrs(race: 16, sex: 0, class: 2, faction_id: 167),
        %{
          labels: @mordesh_labels,
          values: @mordesh_skin_4,
          bones: [],
          visuals: for({s, d} <- old, do: %{slot: s, display_id: d})
        }
      )

    {:reply_multi_world_encrypted, _packets, _state} =
      CharacterListHandler.handle(<<>>, %{session_data: %{account_id: account.id}})

    stored = Characters.get_character(account.id, character.id)
    assert stored.appearance.values == kept
    assert Ref.as_map(stored.appearance.visuals) == want
  end

  # The client offers an Aurin man face 9 (his own rows name it) and has no eye rows (ItemSlot
  # 26) for it: its stylist lets the player commit the look, and the server saves what the
  # client drew, without eyes, rather than refuse it.
  test "the stylist saves an Aurin man's face 9 without eyes, as the client draws it", %{ref: ref} do
    Ref.assert_build_16042(ref, "The Aurin man's face 9 seen in game")
    {faction, race, sex} = body = @aurin_man
    base = Ref.base(ref, body)
    look = with_value(base, 1, 9)
    want = drawn(ref, body, look)
    refute Map.has_key?(want, 26)
    assert Ref.price(ref, 1, 9) != nil

    account = create_account("rts")

    character =
      create_character!(account.id, %{race: race, sex: sex, faction_id: faction, class: 2})

    {labels, values} = Enum.unzip(base)

    {:ok, _} =
      character.appearance
      |> BezgelorDb.Schema.CharacterAppearance.changeset(%{
        labels: labels,
        values: values,
        bones: [],
        visuals: for({s, d} <- drawn(ref, body, base), do: %{slot: s, display_id: d})
      })
      |> BezgelorDb.Repo.update()

    {:ok, _} = Inventory.modify_currency(character.id, :gold, 900_000_000)
    current = Characters.get_character(account.id, character.id)
    {labels, values} = Enum.unzip(look)

    request = %ClientCharacterAppearanceChange{
      race: race,
      sex: sex,
      labels: labels,
      values: values,
      bones: [],
      use_service_tokens: false
    }

    ctx = %{
      account_id: account.id,
      character_id: character.id,
      character: current,
      at_stylist?: true
    }

    assert {_packets, [{:appearance_changed, stored}]} = Stylist.change(ctx, request)
    assert stored.appearance.values == values
    assert Ref.as_map(stored.appearance.visuals) == want
  end

  defp create(account, row, look) do
    {labels, values} = Enum.unzip(look)

    name =
      "Rt" <>
        (System.unique_integer([:positive])
         |> Integer.to_string()
         |> String.replace(~r/\d/, &<<?a + String.to_integer(&1)>>))

    writer =
      PacketWriter.new()
      |> PacketWriter.write_uint32_bits(row["ID"])
      |> PacketWriter.write_wide_string(name)
      |> PacketWriter.write_bits(1, 3)
      |> PacketWriter.write_uint32_bits(length(labels))

    writer = Enum.reduce(labels, writer, &PacketWriter.write_uint32_bits(&2, &1))
    writer = Enum.reduce(values, writer, &PacketWriter.write_uint32_bits(&2, &1))

    payload =
      writer
      |> PacketWriter.write_uint32_bits(0)
      |> PacketWriter.flush_bits()
      |> PacketWriter.to_binary()

    {:reply_world_encrypted, :server_character_create, reply, _state} =
      CharacterCreateHandler.handle(payload, %{session_data: %{account_id: account.id}})

    {:ok, id, r} = PacketReader.read_uint64(PacketReader.new(reply))
    {:ok, _world, r} = PacketReader.read_uint32(r)
    {:ok, result, _} = PacketReader.read_bits(r, 6)

    if result == 3, do: Characters.get_character(account.id, id), else: {:refused, result}
  end
end
