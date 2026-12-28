defmodule BezgelorProtocol.CustomizationTest do
  @moduledoc """
  A look holding a value its race and sex cannot wear (no CharacterCustomization
  row names it) is kept to one they can, at creation and in the character list,
  so the body keeps its face, skin and ears (BezgelorProtocol.Customization). A label the
  race, sex and faction's index does not have is not stored at creation, for any body, and is
  logged. Expected values come
  from the client tables (`BezgelorProtocol.CustomizationReference`, which reads the JSON on
  its own).
  """
  use BezgelorDb.DataCase

  import ExUnit.CaptureLog

  alias BezgelorDb.Characters
  alias BezgelorProtocol.{Customization, PacketReader, PacketWriter}
  alias BezgelorProtocol.CustomizationReference, as: Ref
  alias BezgelorProtocol.Handler.CharacterCreateHandler

  # An Exile Aurin woman (faction 167, race 4, sex 1). Live characters were created with Skin
  # Color 19 and Hair Color 115, which no row of hers names: the look sent here has, for Skin
  # Color (label 2) and Hair Color (label 4), a value no row of any race names, and the first
  # value of every other label.
  @body {167, 4, 1}
  @skin 2
  @hair 4

  setup_all do
    ref = Ref.load()
    base = Ref.base(ref, @body)
    offered = Ref.offered(ref, @body)
    bad = %{@skin => Ref.unnamed_value(ref, @skin), @hair => Ref.unnamed_value(ref, @hair)}

    {:ok,
     ref: ref,
     labels: Enum.map(base, &elem(&1, 0)),
     kept: Enum.map(base, &elem(&1, 1)),
     sent: Enum.map(base, fn {l, v} -> Map.get(bad, l, v) end),
     fixes: for({l, v} <- bad, do: {l, v, hd(offered[l])}) |> Enum.sort()}
  end

  describe "normalize/5" do
    test "values no row names become the first value the race and sex has for the label", ctx do
      {faction, race, sex} = @body
      {kept, fixes} = Customization.normalize(race, sex, faction, ctx.labels, ctx.sent)
      assert kept == ctx.kept
      assert Enum.sort(fixes) == ctx.fixes
    end

    test "a look of values the race and sex have is kept as it is", ctx do
      {faction, race, sex} = @body
      assert {ctx.kept, []} == Customization.normalize(race, sex, faction, ctx.labels, ctx.kept)
    end

    test "a label with no rows for the race and sex is kept as sent", %{ref: ref} do
      {faction, race, sex} = @body
      # a label of the body's at an offered value other than its first, from the client tables,
      # and a label the tables do not have
      {label, values} =
        ref |> Ref.offered(@body) |> Enum.sort() |> Enum.find(&(length(elem(&1, 1)) > 1))

      value = List.last(values)
      refute Map.has_key?(ref.labels, 9_999)

      assert {[value, 999], []} ==
               Customization.normalize(race, sex, faction, [label, 9_999], [value, 999])
    end

    test "what every body can pick is the client table's list, of its faction", %{ref: ref} do
      for {faction, race, sex} = body <- Ref.bodies(ref) do
        assert Customization.pickable(race, sex, faction) == Ref.offered(ref, body),
               inspect(body)
      end
    end

    test "a value only race 0's rows name is replaced by the label's first value", %{ref: ref} do
      # a Mordesh man's skin colour 4 with client build 16042's tables
      cases =
        for {_faction, race, sex} = body <- Ref.bodies(ref),
            offered = Ref.offered(ref, body),
            {label, value} <- Ref.race_zero_only(ref, race, sex),
            Map.has_key?(offered, label),
            do: {body, label, value}

      assert cases != []

      for {{faction, race, sex} = body, label, value} <- cases do
        base = Ref.base(ref, body)
        {labels, values} = Enum.unzip(base)
        sent = for {l, v} <- base, do: if(l == label, do: value, else: v)
        first = hd(Ref.offered(ref, body)[label])

        assert {values, [{label, value, first}]} ==
                 Customization.normalize(race, sex, faction, labels, sent),
               inspect({body, label, value})
      end
    end
  end

  describe "visuals/5" do
    test "the values sent leave body slots out; the kept ones draw the client table's look",
         ctx do
      {faction, race, sex} = @body
      index = Ref.index(ctx.ref, @body)
      sent = Customization.visuals(race, sex, faction, ctx.labels, ctx.sent)
      kept = Customization.visuals(race, sex, faction, ctx.labels, ctx.kept)

      assert Ref.as_map(sent) == Ref.look(index, Enum.zip(ctx.labels, ctx.sent))
      assert Ref.as_map(kept) == Ref.look(index, Enum.zip(ctx.labels, ctx.kept))
      assert Map.keys(Ref.as_map(kept)) -- Map.keys(Ref.as_map(sent)) != []
    end
  end

  describe "creation" do
    setup do
      realm = ensure_realm()
      Application.put_env(:bezgelor_realm, :realm_id, realm.id)
      {:ok, account: create_account("look")}
    end

    test "a character created with values no row names is stored with values and a full body",
         %{account: account} = ctx do
      character = create(ctx.ref, account, ctx.labels, ctx.sent)

      assert character.appearance.labels == ctx.labels
      assert character.appearance.values == ctx.kept
      assert Ref.as_map(character.appearance.visuals) == table_look(ctx, ctx.kept)
    end

    test "a character created with values the rows name keeps them", %{account: account} = ctx do
      character = create(ctx.ref, account, ctx.labels, ctx.kept)
      assert character.appearance.values == ctx.kept
      assert Ref.as_map(character.appearance.visuals) == table_look(ctx, ctx.kept)
    end

    # The client never sends a label its index does not have (BezgelorProtocol.Customization):
    # crafted ones, of no faction and of the other faction, are left out and logged.
    test "labels outside the index, of no faction and of the other faction, are not stored and are logged, for every body",
         %{ref: ref} do
      failures =
        for body <- Ref.bodies(ref),
            problem <- outside_creation_problems(ref, body),
            do: {body, problem}

      assert failures == [], inspect(failures, limit: :infinity)
    end
  end

  # One label of no faction and every label of the other faction, sent with the body's base
  # look: stored without them, with the base look's values and visuals, and one log line.
  defp outside_creation_problems(ref, body) do
    {none, other} = Ref.outside_labels(ref, body)
    base = Ref.base(ref, body)
    extra = Enum.sort([hd(none) | other])
    {labels, values} = Enum.unzip(Enum.sort(base ++ Enum.map(extra, &{&1, 1})))
    account = create_account("look")

    {character, log} = with_info_log(fn -> create(ref, account, labels, values, body) end)

    line =
      "[CharacterCreate] Account #{account.id}: labels outside the index left out: " <>
        inspect(extra)

    [
      {:other_faction_labels, other != []},
      {:labels, character.appearance.labels == Enum.map(base, &elem(&1, 0))},
      {:values, character.appearance.values == Enum.map(base, &elem(&1, 1))},
      {:visuals,
       Ref.as_map(character.appearance.visuals) == Ref.look(Ref.index(ref, body), base)},
      {:log_line_once, length(String.split(log, line)) == 2}
    ]
    |> Enum.reject(&elem(&1, 1))
    |> Enum.map(&elem(&1, 0))
  end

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

  describe "repair/1 (run by the character list, see BezgelorWorld.Handler.CharacterListHandlerTest)" do
    setup ctx do
      realm = ensure_realm()
      Application.put_env(:bezgelor_realm, :realm_id, realm.id)
      account = create_account("repair")
      {faction, race, sex} = @body

      broken_visuals = Customization.visuals(race, sex, faction, ctx.labels, ctx.sent)

      {:ok, character} =
        Characters.create_character(
          account.id,
          character_attrs(
            race: race,
            sex: sex,
            class: 7,
            faction_id: faction,
            realm_id: realm.id
          ),
          %{labels: ctx.labels, values: ctx.sent, bones: [], visuals: broken_visuals}
        )

      {:ok, account: account, character: character}
    end

    test "a stored look with values no row names is saved with the kept values and the client table's look",
         %{account: account, character: character} = ctx do
      repaired = Customization.repair(character)
      assert repaired.appearance.values == ctx.kept
      assert Ref.as_map(repaired.appearance.visuals) == table_look(ctx, ctx.kept)

      stored = Characters.get_character(account.id, character.id)
      assert stored.appearance.values == ctx.kept
      assert stored.appearance.labels == ctx.labels
      assert Ref.as_map(stored.appearance.visuals) == table_look(ctx, ctx.kept)
    end

    test "repair/1 leaves a character with a wearable look untouched",
         %{account: account} = ctx do
      {faction, race, sex} = @body

      {:ok, fine} =
        Characters.create_character(
          account.id,
          character_attrs(race: race, sex: sex, class: 7, faction_id: faction),
          %{
            labels: ctx.labels,
            values: ctx.kept,
            bones: [],
            visuals: for({s, d} <- table_look(ctx, ctx.kept), do: %{slot: s, display_id: d})
          }
        )

      assert Customization.repair(fine) == fine
    end
  end

  defp table_look(ctx, values),
    do: Ref.look(Ref.index(ctx.ref, @body), Enum.zip(ctx.labels, values))

  defp create(ref, account, labels, values, body \\ @body) do
    name =
      "Look" <>
        (System.unique_integer([:positive])
         |> Integer.to_string()
         |> String.replace(~r/\d/, &<<?a + String.to_integer(&1)>>))

    writer =
      PacketWriter.new()
      |> PacketWriter.write_uint32_bits(Ref.creation_row(ref, body)["ID"])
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
    assert result == 3, "creation refused (result #{result})"
    Characters.get_character(account.id, id)
  end
end
