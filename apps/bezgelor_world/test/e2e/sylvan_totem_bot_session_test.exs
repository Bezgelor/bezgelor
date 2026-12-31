defmodule BezgelorWorld.E2E.SylvanTotemBotSessionTest do
  @moduledoc """
  The day-one bot (`BezgelorWorld.DayOne.Bot`, revision 16) plays "Sylvan Test of Spirit" (7023, Exile, Celestion) from the
  talk with Consort Yaenna to the hand-in by Datachron: taking the quest makes it the Spirit Vind, and it digs at the
  three Dig Spots with the second button of the vind's bar, as a client does (`BezgelorWorld.Scripts.SylvanTestOfSpirit`).
  """
  use ExUnit.Case, async: false
  import BezgelorDb.DataCase, only: [ensure_realm: 0]

  alias BezgelorDb.{Accounts, Characters, Repo}
  alias BezgelorProtocol.TcpListener
  alias BezgelorWorld.DayOne.Bot
  alias BezgelorWorld.Quest.DbStore

  @moduletag :database
  @moduletag timeout: 300_000

  @quest 7023
  # "Trials of a Matria", which comes before it.
  @before 7357
  @exile 167
  @yaenna 33_221
  @yaenna_at {2671.258, -923.844, -2436.083}

  setup_all do
    {:ok, _} =
      TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_sylvan_totem_bot_listener
      )

    on_exit(fn -> TcpListener.stop(:e2e_sylvan_totem_bot_listener) end)
    {:ok, port: TcpListener.get_port(:e2e_sylvan_totem_bot_listener)}
  end

  setup do
    owner =
      Ecto.Adapters.SQL.Sandbox.start_owner!(Repo, shared: true, ownership_timeout: :infinity)

    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(owner) end)

    saved =
      for key <- [:quest_store, :ability_store, :innate_passives],
          do: {key, Application.fetch_env(:bezgelor_world, key)}

    # As a live server (and the day-one test): quests and abilities in the database, class passives.
    Application.put_env(:bezgelor_world, :quest_store, DbStore)
    Application.put_env(:bezgelor_world, :ability_store, :db)
    Application.put_env(:bezgelor_world, :innate_passives, true)

    realm = ensure_realm()
    saved_realm = Application.fetch_env(:bezgelor_realm, :realm_id)
    Application.put_env(:bezgelor_realm, :realm_id, realm.id)

    on_exit(fn ->
      case saved_realm do
        {:ok, v} -> Application.put_env(:bezgelor_realm, :realm_id, v)
        :error -> Application.delete_env(:bezgelor_realm, :realm_id)
      end

      for {key, value} <- saved do
        case value do
          {:ok, v} -> Application.put_env(:bezgelor_world, key, v)
          :error -> Application.delete_env(:bezgelor_world, key)
        end
      end
    end)

    :ok
  end

  defp exile(port, class, class_name) do
    email = "totem#{System.unique_integer([:positive])}@test.com"
    {:ok, account} = Accounts.create_account(email, "password123")
    key = :crypto.strong_rand_bytes(16)
    {:ok, account} = Accounts.update_session_key(account, Base.encode16(key))
    {creation, race} = creation(class)

    config = %{
      port: port,
      account: account,
      email: email,
      session_key: key,
      creation_id: creation,
      class: class,
      class_name: class_name,
      race: race,
      race_name: "any",
      faction: @exile,
      faction_name: "Exile",
      start: 3,
      path: 0,
      mode: :strict,
      target_level: 50,
      time_budget_s: 300,
      worlds: [51],
      oracle: false,
      bot: :v2,
      name: "To" <> Integer.to_string(rem(System.unique_integer([:positive]), 10_000_000_000))
    }

    Bot.sweep_new(config) |> Bot.sweep_connect()
  end

  # A Veteran CharacterCreation row of the class for the Exiles.
  defp creation(class) do
    BezgelorData.Store.list(:character_creations)
    |> Enum.filter(fn r ->
      g = &(Map.get(r, &1) || Map.get(r, String.to_atom(to_string(&1))))

      g.(:classId) == class and g.(:factionId) == @exile and
        g.(:characterCreationStartEnum) == 3 and
        g.(:sex) == 0 and g.(:enabled) != false
    end)
    |> Enum.map(&{Map.get(&1, :id) || Map.get(&1, :ID), Map.get(&1, :raceId)})
    |> Enum.min()
  end

  test "the bot is the vind, digs three times and hands the quest in", ctx do
    s = exile(ctx.port, 7, "spellslinger")
    at_yaenna(s.character_id)
    s = s |> Bot.sweep_enter() |> Bot.sweep_accept(@quest, @yaenna, @yaenna_at)

    assert %{state: 1, objectives: [1, 0, 0, 0, 0, 0]} = Bot.sweep_quest_log(s).quests[@quest],
           inspect(s.report.blockers)

    s = Bot.sweep_work_on(s, @quest)
    notes = inspect({Enum.take(s.report.notes, -12), s.report.blockers})

    assert %{state: 2, objectives: [1, 1, 1, 1, 1, 1]} = Bot.sweep_quest_log(s).quests[@quest],
           notes

    s = Bot.sweep_turn_in(s, @quest)
    Bot.sweep_close(s)
    assert %{state: 3} = Bot.sweep_quest_log(s).quests[@quest]
  end

  defp at_yaenna(character_id) do
    :ok =
      DbStore.complete_quest(character_id, %{
        id: @before,
        state: 3,
        flags: 0,
        objectives: [1, 1],
        reset: nil
      })

    {x, y, z} = @yaenna_at
    character = Characters.get_character(character_id)
    {:ok, character} = character |> Ecto.Changeset.change(level: 9) |> Repo.update()

    {:ok, _} =
      Characters.update_position(character, %{
        world_id: 51,
        world_zone_id: 300,
        location_x: x - 3.0,
        location_y: y,
        location_z: z - 2.0
      })
  end
end
