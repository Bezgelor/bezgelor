defmodule BezgelorWorld.Combat.NeutralDispositionTest do
  @moduledoc """
  A neutral creature that fights a player shows as hostile to that player (player report: a neutral
  mob that fought back kept its neutral health bar).

  The client decides the nameplate and target frame colour with `Unit:GetDispositionTo`
  (WildStar64.exe 0x14045a950). Before the factions it looks up the creature's own threat map, keyed
  by the player's unit id: an entry with a non-zero value makes the creature Hostile. Two messages
  write that map, through the same function (0x14045bdc0): ServerEntityTargetUnit (0x0908, unit,
  new target, threat) and ServerEntityThreatUpdate (0x090A, unit, target, threat). A non-zero threat
  stores the value for the target; zero erases the target's entry.

  The tests replay the 0x0908 and 0x090A packets each client received into that map, in order.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorWorld.Faction
  alias BezgelorWorld.Zone.Instance

  @pos {1000.0, 10.0, 1000.0}
  # Beyond aggro range (so only the test starts a fight) and inside the leash.
  @one_pos {1025.0, 10.0, 1000.0}
  @two_pos {1000.0, 10.0, 1025.0}
  @exile 167
  # The New Player Experience's Virtual Battle Beast faction: neutral in an Exile's view.
  @neutral 1441
  @target_unit :server_entity_target_unit
  @threat_update :server_entity_threat_update

  setup do
    packet_log()
    {zone, world_id} = start_zone()
    conn1 = connection(1)
    conn2 = connection(2)
    one = enter_player(zone, 1, position: @one_pos, connection: conn1, faction: @exile)
    two = enter_player(zone, 2, position: @two_pos, connection: conn2, faction: @exile)
    creature = spawn_creature(world_id, @pos, health: 50_000, faction: @neutral)
    # A fixed unit that does not swing: no movement and no threat timeout.
    :ok =
      Instance.update_creature(zone, creature, fn c ->
        c |> Map.put(:script_flags, %{stationary: true}) |> Map.put(:auto_attack, false)
      end)

    view(creature, conn1)
    view(creature, conn2)
    zone_state(zone)
    flush_sent()
    {:ok, zone: zone, one: one, two: two, creature: creature}
  end

  # The creature's threat map as client `id` holds it after the packets it received within `ms`.
  defp client_threat(map, ms, id) do
    for {op, <<unit::little-32, target::little-32, threat::little-32>>} <- collect(ms, id),
        op in [@target_unit, @threat_update],
        reduce: map do
      acc ->
        if threat == 0,
          do: Map.delete(acc, {unit, target}),
          else: Map.put(acc, {unit, target}, threat)
    end
  end

  # The client's rule: Hostile when the creature's threat map holds the player.
  defp hostile?(map, creature, player), do: Map.get(map, {creature, player}, 0) != 0

  test "the creature is neutral in the player's view" do
    assert Faction.client_disposition(@exile, @neutral) == :neutral
  end

  test "a neutral creature fighting back shows as hostile to the player it fights", ctx do
    %{zone: zone, one: one, creature: creature} = ctx
    {:ok, :damaged, _} = Instance.damage_creature(zone, creature, one, 50)

    map = client_threat(%{}, 1_000, 1)
    assert hostile?(map, creature, one)
  end

  test "every player on its threat list sees it hostile, not only its target", ctx do
    %{zone: zone, one: one, two: two, creature: creature} = ctx
    {:ok, :damaged, _} = Instance.damage_creature(zone, creature, one, 500)
    map1 = client_threat(%{}, 1_000, 1)
    {:ok, :damaged, _} = Instance.damage_creature(zone, creature, two, 50)
    map2 = client_threat(%{}, 1_500, 2)

    assert creature(zone, creature).ai.target_guid == one
    assert hostile?(map1, creature, one)
    assert hostile?(map2, creature, two)
  end

  test "a player who drops off the threat list sees it neutral again", ctx do
    %{zone: zone, one: one, two: two, creature: creature} = ctx
    {:ok, :damaged, _} = Instance.damage_creature(zone, creature, one, 500)
    {:ok, :damaged, _} = Instance.damage_creature(zone, creature, two, 50)
    map2 = client_threat(%{}, 1_500, 2)

    :ok =
      Instance.update_creature(
        zone,
        creature,
        &put_in(&1.ai.threat_table, Map.delete(&1.ai.threat_table, two))
      )

    map2 = client_threat(map2, 1_500, 2)

    refute hostile?(map2, creature, two)
  end

  test "after it evades it is neutral again to everyone it fought", ctx do
    %{zone: zone, one: one, two: two, creature: creature} = ctx
    {:ok, :damaged, _} = Instance.damage_creature(zone, creature, one, 500)
    {:ok, :damaged, _} = Instance.damage_creature(zone, creature, two, 50)
    map1 = client_threat(%{}, 1_500, 1)

    :ok = Instance.update_creature(zone, creature, &put_in(&1.ai.threat_table, %{}))
    map1 = client_threat(map1, 1_500, 1)

    refute hostile?(map1, creature, one)
    refute hostile?(map1, creature, two)
  end

  test "a creature that dies is neutral again when it respawns", ctx do
    %{zone: zone, one: one, creature: creature} = ctx
    {:ok, :damaged, _} = Instance.damage_creature(zone, creature, one, 500)
    map1 = client_threat(%{}, 1_000, 1)
    assert hostile?(map1, creature, one)

    {:ok, :killed, _} = Instance.damage_creature(zone, creature, one, 100_000)
    map1 = client_threat(map1, 1_000, 1)

    refute hostile?(map1, creature, one)
  end

  test "a creature that gives up is neutral again to everybody it fought", ctx do
    %{zone: zone, one: one, two: two, creature: creature} = ctx
    :ok = Instance.update_creature(zone, creature, &put_in(&1, [:spawn_def, :yields_at], 25))
    {:ok, :damaged, _} = Instance.damage_creature(zone, creature, one, 500)
    {:ok, :damaged, _} = Instance.damage_creature(zone, creature, two, 400)
    map1 = client_threat(%{}, 1_000, 1)
    assert hostile?(map1, creature, one)
    assert hostile?(map1, creature, two)

    {:ok, :damaged, %{yielded: true}} = Instance.damage_creature(zone, creature, one, 100_000)
    map1 = client_threat(map1, 1_000, 1)
    refute hostile?(map1, creature, one)
    refute hostile?(map1, creature, two)
  end
end
