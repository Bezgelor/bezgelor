defmodule Bezgelor.ModulesTest do
  use BezgelorDb.DataCase

  @moduletag :capture_log

  alias Bezgelor.{Hooks, Modules}
  alias Bezgelor.Hooks.{MayEquip, XpAward}

  defmodule Tripler do
    use Bezgelor.Module,
      id: :tripler,
      name: "Tripler",
      version: "0.1.0",
      hook_api: "~> 1.0",
      summary: "Triples XP; test only"

    @impl true
    def hooks, do: [filter: [xp_award: 10]]

    @impl true
    def settings, do: [factor: [type: :integer, default: 3, min: 1, max: 5]]

    @impl true
    def filter(:xp_award, %XpAward{} = a, %{settings: %{factor: f}}),
      do: %{a | amount: a.amount * f}

    @impl true
    def on_enable(_realm), do: send(:modules_test, :enabled)

    @impl true
    def on_disable(_realm), do: send(:modules_test, :disabled)

    @impl true
    def on_settings_changed(_realm, settings), do: send(:modules_test, {:settings, settings})
  end

  defmodule Broken do
    use Bezgelor.Module,
      id: :broken,
      name: "Broken",
      version: "0.1.0",
      hook_api: "~> 1.0",
      summary: "Always raises; test only"

    @impl true
    def hooks, do: [filter: [xp_award: 20]]

    @impl true
    def filter(_hook, _payload, _ctx), do: raise("always")
  end

  defmodule FromTheFuture do
    use Bezgelor.Module,
      id: :future,
      name: "Future",
      version: "9.0.0",
      hook_api: "~> 2.0",
      summary: "Needs a newer hook API; test only"

    @impl true
    def hooks, do: [filter: [xp_award: 10]]
  end

  defmodule Quiet do
    use Bezgelor.Module,
      id: :quiet,
      name: "Quiet",
      version: "0.1.0",
      hook_api: "~> 1.0",
      summary: "Has a setting and no on_settings_changed/2; test only"

    @impl true
    def hooks, do: [filter: [xp_award: 10]]

    @impl true
    def settings, do: [factor: [type: :integer, default: 3, min: 1, max: 5]]

    @impl true
    def filter(:xp_award, %XpAward{} = a, %{settings: %{factor: f}}),
      do: %{a | amount: a.amount * f}
  end

  defmodule Doorman do
    use Bezgelor.Module,
      id: :doorman,
      name: "Doorman",
      version: "0.1.0",
      hook_api: "~> 1.1",
      summary: "Refuses items above a quality; test only"

    @impl true
    def hooks, do: [check: [may_equip: 10]]

    @impl true
    def settings, do: [best: [type: :integer, default: 2, min: 1, max: 7]]

    @impl true
    def check(:may_equip, %MayEquip{quality: quality}, %{settings: %{best: best}}),
      do: if(quality > best, do: {:deny, "Too good."}, else: :ok)
  end

  defmodule BrokenDoorman do
    use Bezgelor.Module,
      id: :broken_doorman,
      name: "Broken doorman",
      version: "0.1.0",
      hook_api: "~> 1.1",
      summary: "Its check always raises; test only"

    @impl true
    def hooks, do: [check: [may_equip: 5]]

    @impl true
    def check(_hook, _payload, _ctx), do: raise("always")
  end

  defmodule Greeter do
    use Bezgelor.Module,
      id: :greeter,
      name: "Greeter",
      version: "0.1.0",
      hook_api: "~> 1.2",
      summary: "Has a chat command that greets and one that raises; test only"

    @impl true
    def hooks, do: []

    @impl true
    def commands, do: [{"greet", "Says hello."}, {"trip", "Raises."}]

    @impl true
    def command("greet", _args, caller), do: ["Hello, #{caller.name}."]
    def command("trip", _args, _caller), do: raise("always")
  end

  defmodule Listener do
    use Bezgelor.Module,
      id: :listener,
      name: "Listener",
      version: "0.1.0",
      hook_api: "~> 1.2",
      summary: "Passes on an event; test only"

    @impl true
    def hooks, do: [event: [:player_login]]

    @impl true
    def handle_event(:player_login, event, state) do
      send(:modules_test, {:heard, event.character_id})
      {:ok, state}
    end
  end

  setup do
    Process.register(self(), :modules_test)
    previous = Application.get_env(:bezgelor_modules, :modules)
    Application.put_env(:bezgelor_modules, :modules, [Tripler, Broken, FromTheFuture])
    Modules.reload()

    on_exit(fn ->
      Application.put_env(:bezgelor_modules, :modules, previous)
      Hooks.put_table(%{})
    end)
  end

  defp status(id), do: Enum.find(Modules.list(), &(&1.id == id)).status
  defp award(amount \\ 100), do: Hooks.filter(:xp_award, XpAward.new(amount, 2), %{})

  test "every module starts disabled and the game is untouched" do
    assert [:broken, :future, :tripler] = Enum.map(Modules.list(), & &1.id)
    refute Hooks.any?(:xp_award)
    assert award().amount == 100
  end

  test "enable puts the filter in the table at once, disable takes it out" do
    assert :ok = Modules.enable(:tripler)
    assert_receive :enabled
    assert status(:tripler) == :enabled
    assert Hooks.any?(:xp_award)
    assert award().amount == 300

    assert :ok = Modules.disable(:tripler)
    assert_receive :disabled
    refute Hooks.any?(:xp_award)
    assert award().amount == 100
  end

  test "enabled modules are enabled again after a reload (they are stored)" do
    :ok = Modules.enable(:tripler)
    :ok = Modules.reload()
    assert status(:tripler) == :enabled
    assert award().amount == 300
  end

  test "settings are validated, stored, applied at once and survive a reload" do
    :ok = Modules.enable(:tripler)
    assert {:error, "must be at most 5"} = Modules.put_setting(:tripler, :factor, 9)
    assert {:error, :unknown_setting} = Modules.put_setting(:tripler, :nope, 1)
    assert {:error, :unknown_module} = Modules.put_setting(:nope, :factor, 1)

    assert :ok = Modules.put_setting(:tripler, :factor, 2)
    assert_receive {:settings, %{factor: 2}}
    assert award().amount == 200

    :ok = Modules.reload()
    assert award().amount == 200
    assert Enum.find(Modules.list(), &(&1.id == :tripler)).settings == %{factor: 2}
  end

  test "changing a setting of a module without on_settings_changed/2 logs no error" do
    Application.put_env(:bezgelor_modules, :modules, [Quiet])
    :ok = Modules.reload()
    :ok = Modules.enable(:quiet)

    log =
      ExUnit.CaptureLog.capture_log(fn -> :ok = Modules.put_setting(:quiet, :factor, 2) end)

    refute log =~ "on_settings_changed"
    assert award().amount == 200
  end

  test "a module for a newer hook API is listed as failed and cannot be enabled" do
    assert {:failed, reason} = status(:future)
    assert reason =~ "hook API ~> 2.0"
    assert {:error, {:failed, _}} = Modules.enable(:future)
    refute Hooks.any?(:xp_award)
  end

  test "a module that keeps raising is switched off for that hook, the others keep working" do
    :ok = Modules.enable(:tripler)
    :ok = Modules.enable(:broken)

    for _ <- 1..10, do: assert(award().amount == 300)
    # the registry handles the cast; a call after it is ordered behind it
    Modules.list()

    broken = Enum.find(Modules.list(), &(&1.id == :broken))
    assert broken.off == [:xp_award]
    assert [{Tripler, :tripler, 10}] = Hooks.table().xp_award
    assert award().amount == 300
  end

  describe "a module with a check" do
    @item %MayEquip{character_id: 1, item_id: 447, quality: 4}

    setup do
      Application.put_env(:bezgelor_modules, :modules, [Doorman, BrokenDoorman])
      Modules.reload()
    end

    test "is asked while it is enabled, with its settings" do
      assert :ok = Hooks.check(:may_equip, @item)
      :ok = Modules.enable(:doorman)
      assert {:deny, "Too good."} = Hooks.check(:may_equip, @item)
      :ok = Modules.put_setting(:doorman, :best, 4)
      assert :ok = Hooks.check(:may_equip, @item)
      :ok = Modules.put_setting(:doorman, :best, 2)
      :ok = Modules.disable(:doorman)
      assert :ok = Hooks.check(:may_equip, @item)
      refute Hooks.check?(:may_equip)
    end

    test "that keeps raising stops nobody and is switched off for that check" do
      :ok = Modules.enable(:doorman)
      :ok = Modules.enable(:broken_doorman)
      for _ <- 1..10, do: assert({:deny, "Too good."} = Hooks.check(:may_equip, @item))
      # the registry handles the cast; a call after it is ordered behind it
      Modules.list()
      assert Enum.find(Modules.list(), &(&1.id == :broken_doorman)).off == [:may_equip]
      assert [{Doorman, :doorman, 10}] = Hooks.table()[{:check, :may_equip}]
    end
  end

  test "enabling a module that runs starts it afresh, with one event process" do
    Application.put_env(:bezgelor_modules, :modules, [Listener])
    Modules.reload()
    :ok = Modules.enable(:listener)
    first = Process.whereis(Hooks.event_server(:listener))

    assert :ok = Modules.enable(:listener)
    assert status(:listener) == :enabled
    assert Process.whereis(Hooks.event_server(:listener)) != first

    Hooks.emit(:player_login, %Hooks.PlayerLogin{character_id: 7})
    assert_receive {:heard, 7}
    refute_receive {:heard, 7}, 50
  end

  describe "a module with chat commands" do
    @caller %Bezgelor.Module.Caller{character_id: 1, name: "Example"}

    setup do
      Application.put_env(:bezgelor_modules, :modules, [Greeter])
      Modules.reload()
    end

    test "has them while it is enabled" do
      assert Hooks.command("greet", [], @caller) == :none
      :ok = Modules.enable(:greeter)
      assert Hooks.command("greet", [], @caller) == {:ok, ["Hello, Example."]}
      assert Hooks.commands() == [{"greet", "Says hello."}, {"trip", "Raises."}]
      :ok = Modules.disable(:greeter)
      refute Hooks.command?("greet")
    end

    test "that keep raising loses them until it is enabled again" do
      :ok = Modules.enable(:greeter)
      for _ <- 1..10, do: assert({:ok, [_]} = Hooks.command("trip", [], @caller))
      # the registry handles the cast; a call after it is ordered behind it
      Modules.list()
      refute Hooks.command?("trip")
      :ok = Modules.enable(:greeter)
      assert Hooks.command?("trip")
    end
  end

  test "unknown modules cannot be enabled" do
    assert {:error, :unknown_module} = Modules.enable(:nope)
  end
end
