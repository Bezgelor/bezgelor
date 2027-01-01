defmodule BezgelorWorld.Zone.WakeHereSaveTest do
  @moduledoc """
  Wake Here (the Holo-Crypt dialog) is paid beside the zone (`BezgelorWorld.Zone.DeathHooks`,
  `BezgelorWorld.Zone.PendingSaves`): nobody else waits for the database, and the player pays once, with real commits
  (`BezgelorWorld.RealCommits`).
  """
  use BezgelorWorld.ScriptCase, async: false

  import ExUnit.CaptureLog

  alias BezgelorDb.{AccountCurrencies, Characters, Repo, WriteBehind}
  alias BezgelorWorld.{Death, RealCommits}
  alias BezgelorWorld.Account.Currencies

  @moduletag :database

  @slow 400
  # A zone that waits for nobody answers at once; a busy machine is given half the save.
  @not_held div(@slow, 2)

  setup do
    settings = Application.get_env(:bezgelor_db, :write_behind, [])

    :ok =
      RealCommits.setup(
        ability_store: :db,
        death_penalty: :gentle,
        death_overrides: %{countdown_ms: 0}
      )

    Application.put_env(
      :bezgelor_db,
      :write_behind,
      Keyword.merge(settings, base_backoff_ms: 20, max_backoff_ms: 50)
    )

    on_exit(fn -> Application.put_env(:bezgelor_db, :write_behind, settings) end)
    :ok
  end

  # A dead player of level 10 with `gold`, and what Wake Here costs them.
  defp dead(opts \\ []) do
    zone = start_zone()
    Ecto.Adapters.SQL.Sandbox.checkin(Repo)
    c = RealCommits.player(level: 10, gold: Keyword.get(opts, :gold, 1_000))
    guid = enter_world(zone, c, Keyword.get(opts, :ready_at))
    {:ok, :killed} = Instance.death_admin(zone, guid, :kill)
    await_packet(:server_resurrection_show)
    collect_packets(100)
    {zone, guid, c, Death.wake_here_cost(10)}
  end

  defp enter_world(zone, c, ready_at) do
    conn = connection()
    WriteBehind.open_session(c.id, conn)

    enter(zone, conn,
      id: c.id,
      character: [
        account_id: c.account_id,
        level: 10,
        class: c.class,
        race: c.race,
        faction_id: 167,
        wake_here_ready_at: ready_at
      ]
    )
  end

  defp gold(c) do
    %{rows: [[gold]]} =
      Repo.query!("SELECT gold FROM character_currencies WHERE character_id = $1", [c.id])

    gold
  end

  defp ready_at(c), do: Characters.get_character(c.id).wake_here_ready_at

  defp wake(zone, guid, option \\ :wake_here),
    do: Instance.resurrect(zone, guid, Death.flag(option))

  defp waited(zone), do: :timer.tc(fn -> Instance.info(zone) end) |> elem(0) |> div(1000)

  defp dead?(zone, guid) do
    {:ok, status} = Instance.death_admin(zone, guid, :status)
    status.dead?
  end

  # Without asking the zone about the player: that answer waits for the save.
  defp ghost?({zone_id, instance_id}, guid),
    do:
      :sys.get_state(GenServer.whereis(Instance.via_tuple(zone_id, instance_id))).player_info[
        guid
      ].ghost != nil

  defp listen(event) do
    test = self()

    :telemetry.attach(
      "death",
      [:bezgelor, :death, event],
      fn _, _, meta, _ -> send(test, {event, meta}) end,
      nil
    )

    on_exit(fn -> :telemetry.detach("death") end)
  end

  for ms <- [400, 2_000] do
    test "a payment stored in #{ms} ms holds nobody else up, and the player wakes once it is stored" do
      {zone, guid, c, cost} = dead()
      assert cost > 0
      RealCommits.slow("character_currencies", unquote(ms))
      wake(zone, guid)
      assert waited(zone) < @not_held
      assert ghost?(zone, guid)
      assert gold(c) == 1_000
      refute dead?(zone, guid)
      assert gold(c) == 1_000 - cost
      assert ready_at(c) != nil
    end
  end

  test "exactly the price is enough, one copper less is not, and is told so" do
    cost = Death.wake_here_cost(10)
    {zone, guid, c, ^cost} = dead(gold: cost)
    wake(zone, guid)
    refute dead?(zone, guid)
    assert gold(c) == 0

    {zone, guid, c, ^cost} = dead(gold: cost - 1)
    listen(:refused)
    capture_log(fn -> wake(zone, guid) end)
    # Not "try again five times": it is known at once, and the dialog opens again.
    assert_receive {:refused, %{reason: :insufficient_credits}}, 1_000
    await_packet(:server_resurrection_show)
    assert dead?(zone, guid)
    assert gold(c) == cost - 1
    assert ready_at(c) == nil
  end

  test "stored, but the answer is lost: paid once, and the player wakes" do
    {zone, guid, c, cost} = dead()
    RealCommits.lost_answers()

    capture_log(fn ->
      RealCommits.lose_answer("character_currencies")
      wake(zone, guid)
      refute dead?(zone, guid)
    end)

    assert RealCommits.answer_lost?()
    assert gold(c) == 1_000 - cost
  end

  test "refused every time: nothing is taken, no cooldown starts, the dialog opens again and the next press works" do
    {zone, guid, c, cost} = dead()
    # The cooldown is the last thing stored: the money before it goes back.
    RealCommits.refuse("characters")

    capture_log(fn ->
      wake(zone, guid)
      await_packet(:server_resurrection_show, 5_000)
    end)

    assert dead?(zone, guid)
    assert gold(c) == 1_000
    assert ready_at(c) == nil

    RealCommits.slow("characters", 0)
    wake(zone, guid)
    refute dead?(zone, guid)
    assert gold(c) == 1_000 - cost
  end

  test "a double press pays once" do
    {zone, guid, c, cost} = dead()
    RealCommits.slow("character_currencies", @slow)
    wake(zone, guid)
    wake(zone, guid)
    refute dead?(zone, guid)
    WriteBehind.flush(c.id)
    assert gold(c) == 1_000 - cost
  end

  test "the auto-release waits for the payment, and finds the player awake" do
    {zone = {zone_id, instance_id}, guid, c, cost} = dead()
    pid = GenServer.whereis(Instance.via_tuple(zone_id, instance_id))
    token = :sys.get_state(pid).death[guid].token
    listen(:resurrected)
    RealCommits.slow("character_currencies", @slow)
    wake(zone, guid)
    send(pid, {:death, {:force, guid, token}})
    wake(zone, guid, :holocrypt)
    refute dead?(zone, guid)
    assert_received {:resurrected, %{method: :wake_here}}
    refute_received {:resurrected, _}
    assert gold(c) == 1_000 - cost
  end

  test "the player leaves while it is stored: it is paid, and the zone goes on" do
    {zone, guid, c, cost} = dead()
    RealCommits.slow("character_currencies", @slow)
    wake(zone, guid)
    assert {:ok, _} = Instance.leave(zone, guid)
    assert gold(c) == 1_000 - cost
    assert waited(zone) < @not_held
  end

  test "loot money that is queued before the press is there to pay with" do
    {zone, guid, c, cost} = dead()
    RealCommits.slow("character_currencies", @slow)
    # Loot money queued before the press is there to pay with.
    {:ok, _} = BezgelorDb.Inventory.add_currency_behind(c.id, :gold, 50)
    wake(zone, guid)
    assert waited(zone) < @not_held
    refute dead?(zone, guid)
    assert gold(c) == 1_050 - cost
  end

  describe "with a service token, while Wake Here cools down" do
    defp cooling, do: DateTime.add(DateTime.utc_now(), 600, :second)

    test "it is paid once, and holds nobody up" do
      {zone, guid, c, _cost} = dead(ready_at: cooling())
      price = Death.token_cost()
      token = Currencies.service_token()
      {:ok, _, _} = Currencies.grant(c.account_id, token, 3 * price, "test")
      RealCommits.slow("account_currencies", @slow)
      wake(zone, guid, :wake_here_token)
      assert waited(zone) < @not_held
      wake(zone, guid, :wake_here_token)
      refute dead?(zone, guid)
      assert AccountCurrencies.balance(c.account_id, token) == 2 * price
      assert gold(c) == 1_000
    end

    test "without one the dialog opens again" do
      {zone, guid, c, _cost} = dead(ready_at: cooling())
      capture_log(fn -> wake(zone, guid, :wake_here_token) end)
      await_packet(:server_resurrection_show)
      assert dead?(zone, guid)
      assert AccountCurrencies.balance(c.account_id, Currencies.service_token()) == 0
    end
  end
end
