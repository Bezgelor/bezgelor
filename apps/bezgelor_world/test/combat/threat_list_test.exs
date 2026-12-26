defmodule BezgelorWorld.Combat.ThreatListTest do
  @moduledoc """
  The creature threat list a client is sent (ServerEntityThreatListUpdate), in a real zone
  instance: only to the players who target the creature, when it or the creature's target changed,
  on selecting a creature in a fight, and empty once the creature evades, gives up or dies.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorWorld.Zone.Instance

  @pos {1000.0, 10.0, 1000.0}
  # Beyond aggro range (so only the test starts a fight) and inside the leash.
  @player_pos {1025.0, 10.0, 1000.0}
  @list :server_entity_threat_list_update
  # Several creature ticks (250 ms each).
  @ticks 1_000

  setup do
    packet_log()
    {zone, world_id} = start_zone()
    one = enter_player(zone, 1, position: @player_pos)
    two = enter_player(zone, 2, position: @player_pos)
    creature = spawn_creature(world_id, @pos, health: 5_000)
    # A scripted, fixed unit that does not swing: no threat timeout, no movement, and no threat
    # but what the test gives it.
    :ok =
      Instance.update_creature(zone, creature, fn c ->
        c |> Map.put(:script_flags, %{stationary: true}) |> Map.put(:auto_attack, false)
      end)

    {:ok, zone: zone, one: one, two: two, creature: creature}
  end

  # The next threat list player `id` is sent, as `{unit_id, [{unit, threat}]}`.
  defp next_list(id) do
    assert_receive {:sent, ^id, @list, data}, 3_000
    decode(data)
  end

  defp decode(<<unit::little-32, ids::binary-size(20), values::binary-size(20)>>) do
    ids = for <<id::little-32 <- ids>>, do: id
    values = for <<v::little-32 <- values>>, do: v
    {unit, ids |> Enum.zip(values) |> Enum.reject(&(&1 == {0, 0}))}
  end

  # Every threat list sent to anyone over the next few ticks, as `{player_id, list}`.
  defp lists(ms \\ @ticks) do
    deadline = System.monotonic_time(:millisecond) + ms
    drain(deadline, [])
  end

  defp drain(deadline, acc) do
    receive do
      {:sent, id, @list, data} -> drain(deadline, [{id, decode(data)} | acc])
    after
      max(deadline - System.monotonic_time(:millisecond), 0) -> Enum.reverse(acc)
    end
  end

  defp select(ctx, player, target) do
    :ok = Instance.set_target(ctx.zone, player, target)
    zone_state(ctx.zone)
  end

  defp engage(ctx), do: :ok = Instance.creature_enter_combat(ctx.zone, ctx.creature, ctx.one)

  test "only the players who target the creature are sent its list, once per change", ctx do
    %{one: one, two: two, creature: creature} = ctx
    select(ctx, one, creature)
    assert lists(300) == []

    engage(ctx)
    assert next_list(1) == {creature, [{one, 100}]}
    assert lists() == []

    {:ok, :damaged, _} = Instance.damage_creature(ctx.zone, creature, two, 50)
    assert lists() == [{1, {creature, [{one, 100}, {two, 50}]}}]

    # Deselected: nothing more.
    select(ctx, one, 0)
    {:ok, :damaged, _} = Instance.damage_creature(ctx.zone, creature, two, 10)
    assert lists() == []
  end

  test "selecting a creature in a fight sends its list at once, to that player", ctx do
    %{one: one, two: two, creature: creature} = ctx
    engage(ctx)
    {:ok, :damaged, _} = Instance.damage_creature(ctx.zone, creature, two, 150)
    # Nobody targets it.
    assert lists() == []

    select(ctx, two, creature)
    assert lists() == [{2, {creature, [{two, 150}, {one, 100}]}}]
  end

  test "a new target with the same threat is sent again", ctx do
    %{one: one, two: two, creature: creature} = ctx
    select(ctx, one, creature)
    engage(ctx)
    assert next_list(1) == {creature, [{one, 100}]}
    {:ok, :damaged, _} = Instance.damage_creature(ctx.zone, creature, two, 150)
    expected = {creature, [{two, 150}, {one, 100}]}
    assert next_list(1) == expected
    assert lists() == []

    # A script fixates it on the first player: the list is unchanged, the creature's target is not.
    until = System.monotonic_time(:millisecond) + 60_000
    :ok = Instance.update_creature(ctx.zone, creature, &Map.put(&1, :fixate, {one, until}))
    assert lists() == [{1, expected}]
  end

  test "an evading creature's list is sent empty, and the next fight's list again", ctx do
    %{one: one, creature: creature} = ctx
    select(ctx, one, creature)
    engage(ctx)
    assert next_list(1) == {creature, [{one, 100}]}

    :ok = Instance.update_creature(ctx.zone, creature, &put_in(&1.ai.threat_table, %{}))
    assert lists() == [{1, {creature, []}}]
    eventually(fn -> creature(ctx.zone, creature).ai.state == :idle end)

    engage(ctx)
    assert next_list(1) == {creature, [{one, 100}]}
  end

  test "death sends an empty list, and the same list is sent again after a respawn", ctx do
    %{one: one, creature: creature} = ctx
    select(ctx, one, creature)
    engage(ctx)
    assert next_list(1) == {creature, [{one, 100}]}

    {:ok, :killed, _} = Instance.damage_creature(ctx.zone, creature, one, 1_000_000)
    assert lists() == [{1, {creature, []}}]

    {zone_id, instance} = ctx.zone
    send(GenServer.whereis(Instance.via_tuple(zone_id, instance)), {:respawn_creature, creature})
    eventually(fn -> creature(ctx.zone, creature).ai.state == :idle end)

    engage(ctx)
    assert next_list(1) == {creature, [{one, 100}]}
  end

  test "a creature that gives up sends an empty list", ctx do
    %{one: one, creature: creature} = ctx
    :ok = Instance.update_creature(ctx.zone, creature, &put_in(&1, [:spawn_def, :yields_at], 25))
    select(ctx, one, creature)
    engage(ctx)
    assert next_list(1) == {creature, [{one, 100}]}

    {:ok, :damaged, %{yielded: true}} = Instance.damage_creature(ctx.zone, creature, one, 1_000_000)
    assert lists() == [{1, {creature, []}}]
  end
end
