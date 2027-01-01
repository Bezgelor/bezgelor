defmodule Bezgelor.Modules.EventsTest do
  use BezgelorDb.DataCase

  @moduletag :capture_log

  alias Bezgelor.{Hooks, Modules}
  alias Bezgelor.Hooks.AchievementCompleted

  defmodule Listener do
    use Bezgelor.Module,
      id: :listener,
      name: "Listener",
      version: "0.1.0",
      hook_api: "~> 1.0",
      summary: "Counts achievements; test only"

    @impl true
    def hooks, do: [event: [:achievement_completed]]

    @impl true
    def handle_event(:achievement_completed, %{achievement_id: 13}, _state), do: raise("bad one")

    def handle_event(:achievement_completed, event, state) do
      send(:events_test, {:got, event, Bezgelor.Hooks.settings(:listener)})
      {:ok, Map.update(state, :seen, 1, &(&1 + 1))}
    end

    @impl true
    def settings, do: [greeting: [type: :string, default: "hi"]]
  end

  defmodule Migrating do
    use Bezgelor.Module,
      id: :migrating,
      name: "Migrating",
      version: "0.1.0",
      hook_api: "~> 1.0",
      summary: "Owns a table in its own schema; test only"

    @impl true
    def hooks, do: [filter: []]

    @impl true
    def migrations_path, do: Path.expand("support/migrations", __DIR__)
  end

  setup do
    Process.register(self(), :events_test)
    previous = Application.get_env(:bezgelor_modules, :modules)
    Application.put_env(:bezgelor_modules, :modules, [Listener, Migrating])
    Modules.reload()

    on_exit(fn ->
      Application.put_env(:bezgelor_modules, :modules, previous)
      Hooks.put_table(%{})
    end)
  end

  defp event(id), do: %AchievementCompleted{character_id: 1, account_id: 2, achievement_id: id}

  defp tables(schema) do
    %{rows: rows} =
      BezgelorDb.Repo.query!(
        "select table_name from information_schema.tables where table_schema = $1",
        [schema]
      )

    rows |> List.flatten() |> Enum.sort()
  end

  test "an enabled module receives the event in its own process, with its settings" do
    refute Hooks.event?(:achievement_completed)
    :ok = Modules.enable(:listener)
    assert Hooks.event?(:achievement_completed)

    Hooks.emit(:achievement_completed, event(7))
    assert_receive {:got, %AchievementCompleted{achievement_id: 7}, %{greeting: "hi"}}
  end

  test "a disabled module is not called" do
    :ok = Modules.enable(:listener)
    :ok = Modules.disable(:listener)
    refute Hooks.event?(:achievement_completed)
    Hooks.emit(:achievement_completed, event(7))
    refute_receive {:got, _, _}, 50
  end

  test "a handler that raises does not stop the module, and ten errors a minute switch the hook off" do
    :ok = Modules.enable(:listener)

    for _ <- 1..10, do: Hooks.emit(:achievement_completed, event(13))
    Hooks.emit(:achievement_completed, event(7))
    assert_receive {:got, %{achievement_id: 7}, _}

    # the registry handles the cast; a call after it is ordered behind it
    Modules.list()
    assert Enum.find(Modules.list(), &(&1.id == :listener)).off == [:achievement_completed]
    refute Hooks.event?(:achievement_completed)
  end

  test "enabling creates the module's tables in its own schema, once" do
    assert tables("mod_migrating") == []
    :ok = Modules.enable(:migrating)
    assert tables("mod_migrating") == ["schema_migrations", "things"]

    :ok = Modules.disable(:migrating)
    assert :ok = Modules.enable(:migrating)
    assert tables("mod_migrating") == ["schema_migrations", "things"]
  end
end
