defmodule BezgelorWorld.Script.WorldBossScheduleTest do
  @moduledoc """
  A restart of the server keeps the world bosses' schedule (`BezgelorWorld.Scripts.WorldBoss`,
  `BezgelorWorld.WorldBoss.Store`). A restart here is the boss's zone stopped and started again: nothing of the
  zone survives but what the store holds. What passed while the server was down is a schedule saved in the past.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Scripts.WorldBoss
  alias BezgelorWorld.WorldBoss.MemoryStore
  alias BezgelorWorld.Zone.InstanceSupervisor

  @character 7_972
  @minute 60_000
  @hour 60 * @minute
  @day 24 * @hour
  @week 7 * @day

  defp boss(slug \\ "scorchwing"),
    do: %{Map.fetch!(Registry.world_bosses(), slug) | arrival_ms: 200}

  defp name(boss), do: "WorldBoss(#{boss.slug})"

  defp world, do: 970_000 + System.unique_integer([:positive])

  defp start(world, boss, scripts \\ []),
    do: start_zone(world_id: world, scripts: [{:map, :all, WorldBoss, boss} | scripts])

  defp restart({world, instance}, boss) do
    :ok = InstanceSupervisor.stop_instance(world, instance)
    start(world, boss)
  end

  defp signal(zone, boss, signal),
    do: :ok = trigger(zone, name(boss), :on_signal, [signal, %{boss: boss.slug}])

  defp phase(zone, boss), do: script_state(zone, name(boss)).phase

  defp standing(zone, boss) do
    case creatures_of(zone, boss.creature_id, boss.position) do
      [unit] -> unit.entity
      [] -> nil
    end
  end

  # What the script last set its timer `timer` to, in ms.
  defp set_to(zone, boss, timer) do
    script = name(boss)

    zone
    |> actions()
    |> Enum.filter(&match?({^script, {:timer, ^timer, _}}, &1))
    |> List.last()
    |> elem(1)
    |> elem(2)
  end

  defp in_ms(ms), do: DateTime.add(DateTime.utc_now(), ms, :millisecond)
  defp left(at), do: DateTime.diff(at, DateTime.utc_now(), :millisecond)
  defp saved(world, boss), do: world |> MemoryStore.load(boss.slug) |> elem(1)

  defp save(world, boss, arrives_at, leaves_at),
    do: MemoryStore.save(world, boss.slug, %{arrives_at: arrives_at, leaves_at: leaves_at})

  defp defeat(zone, boss) do
    {x, y, z} = boss.position

    player =
      enter(zone, connection(),
        id: @character,
        position: {x + 6.0, y, z},
        login: false,
        health: 50_000_000,
        character: [level: 50]
      )

    {:ok, :killed, _} = damage(zone, standing(zone, boss).guid, player, 2_000_000_000)
    {:ok, _} = Instance.leave(zone, player)
  end

  # Within a normal wait of 24 to 48 hours, give or take the test's own time.
  defp assert_normal_wait(ms), do: assert(ms > @day - @minute and ms <= 2 * @day, "#{ms} ms")

  test "the first start draws one wait of 24 to 48 hours and saves it; the next starts keep it" do
    {world, boss} = {world(), boss()}
    zone = start(world, boss)
    assert_normal_wait(set_to(zone, boss, :natural_spawn))
    assert %{arrives_at: arrives_at, leaves_at: nil} = saved(world, boss)

    zone = zone |> restart(boss) |> restart(boss)
    assert saved(world, boss).arrives_at == arrives_at
    assert_in_delta set_to(zone, boss, :natural_spawn), left(arrives_at), @minute
    assert phase(zone, boss) == :idle
    assert script_errors(zone) == []
  end

  test "an arrival three hours away is still three hours away after a restart" do
    {world, boss} = {world(), boss()}
    save(world, boss, in_ms(3 * @hour), nil)
    zone = start(world, boss)
    assert_in_delta set_to(zone, boss, :natural_spawn), 3 * @hour, @minute
    assert standing(zone, boss) == nil
  end

  test "an arrival that was due while the server was down comes soon after the start, with its countdown" do
    {world, boss} = {world(), boss()}
    save(world, boss, in_ms(-5 * @hour), nil)
    zone = start(world, boss)
    assert set_to(zone, boss, :natural_spawn) <= 5 * @minute
    assert standing(zone, boss) == nil

    :ok = trigger(zone, name(boss), :on_timer, [:natural_spawn, nil])
    assert phase(zone, boss) == :arriving
    assert eventually(fn -> standing(zone, boss) end, 5_000)
    assert script_errors(zone) == []
  end

  test "a boss who is up when the server stops is up again, at full health, with the rest of the week and the event" do
    {world, boss} = {world(), boss()}
    zone = start(world, boss)
    signal(zone, boss, :spawn_now)
    assert standing(zone, boss)
    assert %{leaves_at: %DateTime{} = leaves_at} = saved(world, boss)
    assert_in_delta left(leaves_at), @week, @minute

    # two days on
    save(world, boss, in_ms(-2 * @day), in_ms(5 * @day))
    zone = restart(zone, boss)
    unit = standing(zone, boss)
    assert unit
    assert unit.health == unit.max_health
    assert phase(zone, boss) == :active
    assert_in_delta set_to(zone, boss, :week), 5 * @day, @minute
    assert public_events(zone)[boss.public_event_id].status == :active
    assert script_errors(zone) == []
  end

  test "a week that ended while the server was down: a normal wait, and nobody stands there" do
    {world, boss} = {world(), boss()}
    save(world, boss, in_ms(-8 * @day), in_ms(-1 * @day))
    zone = start(world, boss)
    assert standing(zone, boss) == nil
    assert_normal_wait(set_to(zone, boss, :natural_spawn))
    assert %{leaves_at: nil, arrives_at: arrives_at} = saved(world, boss)
    assert_normal_wait(left(arrives_at))
  end

  test "a defeated boss stays defeated through a restart and keeps the wait" do
    {world, boss} = {world(), boss()}
    zone = start(world, boss)
    signal(zone, boss, :spawn_now)
    defeat(zone, boss)
    assert phase(zone, boss) == :defeated
    assert %{arrives_at: arrives_at, leaves_at: nil} = saved(world, boss)
    assert_normal_wait(left(arrives_at))

    zone = restart(zone, boss)
    assert standing(zone, boss) == nil
    assert saved(world, boss).arrives_at == arrives_at
    assert_in_delta set_to(zone, boss, :natural_spawn), left(arrives_at), @minute
  end

  test "a boss who is sent away does not come back with a restart" do
    {world, boss} = {world(), boss()}
    zone = start(world, boss)
    signal(zone, boss, :spawn_now)
    signal(zone, boss, :despawn)
    assert %{arrives_at: arrives_at, leaves_at: nil} = saved(world, boss)

    zone = restart(zone, boss)
    assert standing(zone, boss) == nil
    assert_in_delta set_to(zone, boss, :natural_spawn), left(arrives_at), @minute
  end

  test "a lost fight does not start the week again" do
    {world, boss} = {world(), boss()}
    save(world, boss, in_ms(-6 * @day), in_ms(1 * @day))
    [{module, encounter}] = Registry.lookup(:creature, boss.creature_id)
    zone = start(world, boss, [{:creature, [boss.creature_id], module, encounter}])
    guid = standing(zone, boss).guid
    {x, y, z} = boss.position

    player =
      enter(zone, connection(),
        id: @character,
        position: {x + 6.0, y, z},
        login: false,
        health: 50_000_000,
        character: [level: 50]
      )

    {:ok, :damaged, _} = damage(zone, guid, player, 1)
    {:ok, _} = Instance.leave(zone, player)
    assert home_again(zone, guid, boss.position)
    assert phase(zone, boss) == :active
    assert_in_delta set_to(zone, boss, :week), 1 * @day, @minute
    assert_in_delta left(saved(world, boss).leaves_at), 1 * @day, @minute
  end

  test "a server that stops during the arrival's countdown: she arrives soon after the start" do
    {world, boss} = {world(), %{boss() | arrival_ms: @hour}}
    save(world, boss, in_ms(-1_000), nil)
    zone = start(world, boss)
    :ok = trigger(zone, name(boss), :on_timer, [:natural_spawn, nil])
    assert phase(zone, boss) == :arriving

    zone = restart(zone, boss)
    assert phase(zone, boss) == :idle
    assert set_to(zone, boss, :natural_spawn) <= 5 * @minute
  end

  test "two bosses of one world keep a schedule each" do
    world = world()
    [wing, gargantua] = [boss("scorchwing"), boss("gargantua")]
    save(world, wing, in_ms(2 * @hour), nil)
    save(world, gargantua, in_ms(-1 * @day), in_ms(6 * @day))
    zone = start(world, wing, [{:map, :all, WorldBoss, gargantua}])
    assert standing(zone, wing) == nil
    assert standing(zone, gargantua)
    assert_in_delta set_to(zone, wing, :natural_spawn), 2 * @hour, @minute
  end

  defmodule Unreadable do
    @moduledoc false
    @behaviour BezgelorWorld.WorldBoss.Store
    @impl true
    def load(_world_id, _boss), do: :error
    @impl true
    def save(world_id, boss, schedule), do: MemoryStore.save(world_id, boss, schedule)
  end

  test "a schedule that cannot be read: a normal wait for now, and the saved one is not overwritten" do
    {world, boss} = {world(), boss()}
    arrives_at = in_ms(3 * @hour)
    save(world, boss, arrives_at, nil)
    Application.put_env(:bezgelor_world, :world_boss_store, Unreadable)
    on_exit(fn -> Application.put_env(:bezgelor_world, :world_boss_store, MemoryStore) end)

    zone = start(world, boss)
    assert_normal_wait(set_to(zone, boss, :natural_spawn))
    assert saved(world, boss) == %{arrives_at: arrives_at, leaves_at: nil}
    assert script_errors(zone) == []
  end
end
