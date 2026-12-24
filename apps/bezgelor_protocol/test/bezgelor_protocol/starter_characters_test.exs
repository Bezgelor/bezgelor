defmodule BezgelorProtocol.StarterCharactersTest do
  @moduledoc """
  The ready-made characters of a disposable test world (`BezgelorProtocol.StarterCharacters`):
  every class in both factions at level 3 through the game's own creation path, once per account,
  and nothing at all anywhere else.
  """
  use BezgelorDb.DataCase

  import Ecto.Query, only: [from: 2]

  alias BezgelorCore.Zone
  alias BezgelorData.Store
  alias BezgelorDb.{Accounts, Characters, Inventory, Repo}
  alias BezgelorProtocol.Customization
  alias BezgelorProtocol.Handler.{CharacterCreateHandler, CharacterListHandler}
  alias BezgelorProtocol.Handoff.Entry
  alias BezgelorProtocol.StarterCharacters

  @exile 167
  @dominion 166
  @classes [1, 2, 3, 4, 5, 7]

  setup do
    realm = ensure_realm()
    saved = for {app, key} <- env_keys(), do: {app, key, Application.fetch_env(app, key)}

    on_exit(fn ->
      Enum.each(saved, fn
        {app, key, {:ok, value}} -> Application.put_env(app, key, value)
        {app, key, :error} -> Application.delete_env(app, key)
      end)
    end)

    Application.put_env(:bezgelor_realm, :realm_id, realm.id)
    ExUnit.CaptureIO.capture_io(fn -> BezgelorDb.Authorization.Sync.run() end)
    instance(name: "arboria", disposable: true)
    mark_database()
    {:ok, realm: realm, account: player("starter")}
  end

  defp env_keys,
    do: [
      {:bezgelor_realm, :realm_id},
      {:bezgelor_world, :instance},
      {:bezgelor_protocol, :handoff}
    ]

  defp instance(settings), do: Application.put_env(:bezgelor_world, :instance, settings)

  # The marker a test world's database carries; the sandbox rolls the comment back.
  defp mark_database do
    %{rows: [[name]]} = Repo.query!("SELECT current_database()")
    Repo.query!(~s(COMMENT ON DATABASE "#{name}" IS 'bezgelor:disposable'))
  end

  defp unmark_database do
    %{rows: [[name]]} = Repo.query!("SELECT current_database()")
    Repo.query!(~s(COMMENT ON DATABASE "#{name}" IS NULL))
  end

  # An account as it is on any server: it holds the default Player role.
  defp player(prefix) do
    account = create_account(prefix)
    role = BezgelorDb.Authorization.get_role_by_name("Player")
    _ = BezgelorDb.Authorization.assign_role(account, role)
    account
  end

  defp characters(account, realm), do: Characters.list_characters(account.id, realm.id)

  defp veteran_rows do
    for row <- Store.get_all_character_creations(),
        row.characterCreationStartEnum == 3 and row.enabled == true,
        do: row
  end

  test "arrival gives every class in both factions at level 3, three on each path", ctx do
    assert :ok = StarterCharacters.on_arrival(ctx.account.id)
    list = characters(ctx.account, ctx.realm)

    assert Enum.sort(for(c <- list, do: {c.faction_id, c.class})) ==
             Enum.sort(for(f <- [@dominion, @exile], k <- @classes, do: {f, k}))

    assert Enum.all?(list, &(&1.level == 3 and &1.total_xp == 1710))
    assert list |> Enum.frequencies_by(& &1.active_path) == %{0 => 3, 1 => 3, 2 => 3, 3 => 3}

    for faction <- [@dominion, @exile] do
      assert list
             |> Enum.filter(&(&1.faction_id == faction))
             |> Enum.map(& &1.active_path)
             |> Enum.uniq()
             |> Enum.sort() ==
               [0, 1, 2, 3]
    end
  end

  test "race and sex come from an enabled Veteran row, and so do the place and the gear", ctx do
    assert :ok = StarterCharacters.on_arrival(ctx.account.id)

    for c <- characters(ctx.account, ctx.realm) do
      row =
        Enum.find(veteran_rows(), fn r ->
          {r.raceId, r.classId, r.sex, r.factionId} == {c.race, c.class, c.sex, c.faction_id} and
            r.entitlementIdRequired == 0
        end)

      assert row, "no Veteran row for #{inspect({c.race, c.class, c.sex, c.faction_id})}"

      spawn = Zone.veteran_start(c.faction_id, c.race)
      assert {c.world_id, c.world_zone_id} == {spawn.world_id, spawn.zone_id}

      gear = for i <- Inventory.get_items(c.id, :equipped), do: i.item_id
      assert gear != []
      row_items = for {k, v} <- row, String.starts_with?(to_string(k), "itemId"), v > 0, do: v
      assert Enum.all?(gear, &(&1 in row_items))
    end
  end

  test "the look holds only values of its race and sex and fills every body slot", ctx do
    assert :ok = StarterCharacters.on_arrival(ctx.account.id)

    for c <- characters(ctx.account, ctx.realm) do
      allowed = Customization.pickable(c.race, c.sex, c.faction_id)
      pairs = Enum.zip(c.appearance.labels, c.appearance.values)

      assert Enum.all?(c.appearance.labels, &Map.has_key?(allowed, &1))
      assert length(pairs) == min(map_size(allowed), 15)
      assert length(c.appearance.labels) == length(c.appearance.values)
      assert Enum.all?(pairs, fn {label, value} -> value in allowed[label] end)
      assert c.appearance.bones == List.duplicate(0.0, bone_count(c.race, c.sex))

      first = for {label, [value | _]} <- allowed, do: {label, value}
      slots = &(&1 |> Enum.map(fn v -> v.slot end) |> MapSet.new())

      assert MapSet.subset?(
               slots.(visuals_of(c.race, c.sex, c.faction_id, first)),
               slots.(visuals_of(c.race, c.sex, c.faction_id, pairs))
             )

      assert c.appearance.visuals != []
    end
  end

  # The list message carries at most 15 pairs, and a stored look holds the bone sliders of its race and
  # sex at their middle, as one made on the creation screen with nothing moved does. The client's index
  # gives every body 6 to 8 labels (its race's own rows, of its faction), so none needs trimming; the
  # trimming (`fit`) stays as a safeguard.
  test "every row a starter can use gets at most 15 pairs, its bones and every body slot" do
    rows = veteran_rows() |> Enum.filter(&(&1.entitlementIdRequired == 0))
    assert rows != []
    assert Enum.all?(rows, &(map_size(Customization.pickable(&1.raceId, &1.sex, &1.factionId)) <= 15))

    for row <- rows, _draw <- 1..10 do
      {labels, values, bones} = StarterCharacters.appearance(row.raceId, row.sex, row.factionId)
      allowed = Customization.pickable(row.raceId, row.sex, row.factionId)
      who = inspect({row.id, row.raceId, row.sex})

      assert length(labels) == min(map_size(allowed), 15), who
      assert length(values) == length(labels), who
      assert labels == Enum.uniq(labels), who
      assert bones == List.duplicate(0.0, bone_count(row.raceId, row.sex)), who

      first = for {label, [value | _]} <- allowed, do: {label, value}
      slots = &(&1 |> Enum.map(fn v -> v.slot end) |> MapSet.new())

      assert MapSet.subset?(
               slots.(visuals_of(row.raceId, row.sex, row.factionId, first)),
               slots.(visuals_of(row.raceId, row.sex, row.factionId, Enum.zip(labels, values)))
             ),
             who
    end
  end

  test "a creation request with more than 15 pairs is refused", ctx do
    row = hd(Enum.filter(veteran_rows(), &(&1.entitlementIdRequired == 0)))

    packet = fn count ->
      %BezgelorProtocol.Packets.World.ClientCharacterCreate{
        character_creation_id: row.id,
        name: "Manypairs Here",
        path: 0,
        labels: Enum.to_list(1..count),
        values: List.duplicate(1, count),
        bones: []
      }
    end

    assert {:error, :server_error} = CharacterCreateHandler.create(ctx.account.id, packet.(16))
    assert characters(ctx.account, ctx.realm) == []
    assert {:ok, _} = CharacterCreateHandler.create(ctx.account.id, packet.(15))
  end

  # Bone sliders per race and sex on the characters players made in the client: an aggregate of the live
  # database (2026-12-08), one length for every combination.
  @bones %{{1, 0} => 48, {1, 1} => 46, {3, 0} => 48, {3, 1} => 46, {4, 0} => 46, {4, 1} => 46, {5, 0} => 46,
           {5, 1} => 46, {12, 0} => 48, {12, 1} => 41, {13, 0} => 46, {16, 0} => 46, {16, 1} => 46}
  defp bone_count(race, sex), do: Map.fetch!(@bones, {race, sex})

  test "names are two words the creation handler accepts, all different", ctx do
    assert :ok = StarterCharacters.on_arrival(ctx.account.id)
    names = for c <- characters(ctx.account, ctx.realm), do: c.name

    assert length(Enum.uniq_by(names, &String.downcase/1)) == 12
    assert Enum.all?(names, &(&1 =~ ~r/^[A-Z][a-z]{2,9} [A-Z][a-z]{2,9}$/))
  end

  test "the account's slots hold all twelve and the character list shows them", ctx do
    assert CharacterListHandler.account_slots(ctx.account.id) >= 12
    assert :ok = StarterCharacters.on_arrival(ctx.account.id)

    # The list message the client gets (the handler itself needs the world application).
    alias BezgelorProtocol.Packets.World.ServerCharacterList
    packet = ServerCharacterList.from_characters(characters(ctx.account, ctx.realm), 2, %{})
    assert length(packet.characters) == 12
    assert {:ok, _} = ServerCharacterList.write(packet, BezgelorProtocol.PacketWriter.new())
  end

  test "an account with fewer slots gets what fits and arrival still succeeds", ctx do
    account = create_account("noslots")
    # Without the Player role (and so without account.signature) the client counts two slots.
    Repo.delete_all(from(r in BezgelorDb.Schema.AccountRole, where: r.account_id == ^account.id))
    assert CharacterListHandler.account_slots(account.id) == 2
    assert :ok = StarterCharacters.on_arrival(account.id)
    assert length(characters(account, ctx.realm)) == 2
  end

  for {what, settings} <- [
        {"a normal instance (no settings)", []},
        {"an instance not marked disposable", [name: "testing"]},
        {"an instance named production", [name: "production", disposable: true]},
        {"an unnamed instance", [disposable: true]},
        {"the switch off", [name: "arboria", disposable: true, starter_characters: false]}
      ] do
    test "#{what} creates nothing", ctx do
      instance(unquote(Macro.escape(settings)))
      assert :ok = StarterCharacters.on_arrival(ctx.account.id)
      assert characters(ctx.account, ctx.realm) == []
    end
  end

  test "a database without the disposable marker creates nothing, and staff are refused", ctx do
    unmark_database()
    assert :ok = StarterCharacters.on_arrival(ctx.account.id)
    assert {:error, :not_a_test_world} = StarterCharacters.staff_create(ctx.account.id)
    assert characters(ctx.account, ctx.realm) == []
  end

  test "once per account: a second arrival adds nothing, and deleted ones stay deleted", ctx do
    assert :ok = StarterCharacters.on_arrival(ctx.account.id)
    assert :ok = StarterCharacters.on_arrival(ctx.account.id)
    list = characters(ctx.account, ctx.realm)
    assert length(list) == 12

    for c <- list, do: {:ok, _} = Characters.delete_character(ctx.account.id, c.id)
    assert :ok = StarterCharacters.on_arrival(ctx.account.id)
    assert characters(ctx.account, ctx.realm) == []

    assert {:ok, 12} = StarterCharacters.staff_create(ctx.account.id)
    assert length(characters(ctx.account, ctx.realm)) == 12
  end

  test "an account with a character here gets none; staff can add the missing ones", ctx do
    {:ok, _} =
      Characters.create_character(ctx.account.id, %{
        name: "Ownchar Here",
        sex: 0,
        race: 1,
        class: 1,
        faction_id: @exile,
        realm_id: ctx.realm.id,
        world_id: 426,
        world_zone_id: 1
      })

    assert :ok = StarterCharacters.on_arrival(ctx.account.id)
    assert length(characters(ctx.account, ctx.realm)) == 1

    assert {:ok, 11} = StarterCharacters.staff_create(ctx.account.email)
    assert {:ok, 0} = StarterCharacters.staff_create(ctx.account.id)
    list = characters(ctx.account, ctx.realm)
    assert length(Enum.uniq_by(list, &{&1.faction_id, &1.class})) == 12
  end

  test "staff creation names an unknown account" do
    assert {:error, :no_account} = StarterCharacters.staff_create("nobody@test.com")
    assert {:error, :no_account} = StarterCharacters.staff_create(987_654_321)
  end

  test "arrivals at the same moment make one set", ctx do
    1..4
    |> Enum.map(fn _ -> Task.async(fn -> StarterCharacters.on_arrival(ctx.account.id) end) end)
    |> Task.await_many(60_000)

    assert length(characters(ctx.account, ctx.realm)) == 12
  end

  test "one character failing to be created leaves the other eleven", ctx do
    counter = :counters.new(1, [])

    create = fn account_id, packet ->
      :counters.add(counter, 1, 1)

      if :counters.get(counter, 1) == 3,
        do: raise("creation broke"),
        else: CharacterCreateHandler.create(account_id, packet)
    end

    assert :ok = StarterCharacters.on_arrival(ctx.account.id, create: create)
    assert length(characters(ctx.account, ctx.realm)) == 11
  end

  test "a creation that hangs does not hold the arrival", ctx do
    create = fn _, _ -> Process.sleep(:infinity) end
    started = System.monotonic_time(:millisecond)

    assert :ok = StarterCharacters.on_arrival(ctx.account.id, create: create, timeout: 200)
    assert System.monotonic_time(:millisecond) - started < 5_000
  end

  test "crossing from live (redeem) arrives with the twelve already made", ctx do
    id = 50_000 + System.unique_integer([:positive])
    email = "crossing#{id}@test.com"

    live = fn request ->
      body = %{account: %{id: id, email: email, email_verified: true}, return_ticket: "ticket"}
      {request, Req.Response.new(status: 200, body: Jason.encode!(body))}
    end

    Application.put_env(:bezgelor_protocol, :handoff,
      secret: String.duplicate("s3cret-", 6),
      url: "http://live.invalid",
      req_options: [adapter: live]
    )

    Entry.init_tickets()

    assert {:ok, account} =
             Entry.redeem(%{email: email, session_key: :binary.copy(<<7>>, 16), account_id: id})

    assert account.id == id
    assert Accounts.get_by_email(email)
    assert length(Characters.list_characters(id, ctx.realm.id)) == 12
  end

  defp visuals_of(race, sex, faction, pairs) do
    {labels, values} = Enum.unzip(pairs)
    Customization.visuals(race, sex, faction, labels, values)
  end
end
