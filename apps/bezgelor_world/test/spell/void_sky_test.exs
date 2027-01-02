defmodule BezgelorWorld.Spell.VoidSkyTest do
  @moduledoc """
  GitHub #1039: in Void Slip's Void the world looked as always. The client changes the sky itself
  (ClientEvent 137 and 183, "SpellSlinger Void Plane Sky") while ServerPlaneVisibility (0x0172)
  says the player sees plane 4, and nothing sent it. It keeps the planes until the next message,
  so every way out of the Void has to tell it: the time runs out, the aura is taken
  off early, the player dies, changes world or logs out and in.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorWorld.Zone.{Instance, PlayerAuras}

  @moduletag timeout: 60_000

  @pos {1000.0, 10.0, 1000.0}
  @id 10
  @spellslinger 7
  # Void Slip, tier 1 (3.5 s).
  @void_slip 58_428
  @opcode :server_plane_visibility_spell_slinger_void
  @world <<1, 1>>
  @void <<4, 4>>

  setup do
    packet_log()
    {zone, world_id} = start_zone(943_000)
    {:ok, zone: zone, world_id: world_id}
  end

  defp slinger(zone, opts \\ []),
    do:
      enter_player(
        zone,
        @id,
        [class: @spellslinger, level: 12, position: @pos, health: 100_000] ++ opts
      )

  # In the Void, with its client told so.
  defp in_the_void(zone, opts \\ []) do
    player = slinger(zone, opts)
    assert_receive {:sent, @id, @opcode, @world}, 2_000
    cast(zone, player, {:spell4, @void_slip}, 0)
    assert_receive {:sent, @id, @opcode, @void}, 3_000
    player
  end

  defp void_aura(zone, player) do
    # (a player who has had no aura since entering has no `:auras` yet)
    zone_state(zone).player_info[player]
    |> Map.get(:auras, %{})
    |> Map.values()
    |> Enum.find(&Map.has_key?(&1, :planes))
  end

  test "the client hears of the Void once, and of its end when the time runs out", %{zone: zone} do
    player = in_the_void(zone)
    refute_received {:sent, @id, @opcode, _}
    assert PlayerAuras.planes(zone_state(zone).player_info[player]) == {4, 4}

    assert_receive {:sent, @id, @opcode, @world}, 6_000
    assert void_aura(zone, player) == nil
    refute_receive {:sent, @id, @opcode, _}, 500
  end

  test "only the player itself is told", %{zone: zone} do
    other = 11
    enter_player(zone, other, position: ahead(@pos, 0.0, 5.0))
    assert_receive {:sent, ^other, @opcode, @world}, 2_000
    in_the_void(zone)
    refute_receive {:sent, ^other, @opcode, _}, 500
  end

  # The second press casts 58429 "Void Slip - Escape" (Spell4Thresholds 955), a SpellForceRemove of Spell4Base 37920. A
  # press is refused while the first one's global cooldown lasts, 1 s.
  test "a second press ends it, and does not start another", %{zone: zone} do
    player = in_the_void(zone)
    started = System.monotonic_time(:millisecond)

    eventually(
      fn ->
        cast(zone, player, {:spell4, @void_slip}, 0, 2)
        void_aura(zone, player) == nil
      end,
      2_500,
      "the second press did not end the Void"
    )

    assert System.monotonic_time(:millisecond) - started < 3_000, "its time ran out"
    assert_receive {:sent, @id, @opcode, @world}, 500
    cast(zone, player, {:spell4, @void_slip}, 0, 3)
    refute_receive {:sent, @id, @opcode, _}, 500
  end

  # The client refuses a right-click on this buff (Spell4Base 37920, spellClass 37, not dispellable).
  test "taken off before its time, it ends", %{zone: zone} do
    player = in_the_void(zone)
    info = zone_state(zone).player_info[player]

    {_info, packets, _changes} =
      PlayerAuras.remove(info, player, &Map.has_key?(&1, :planes), :cancelled)

    assert {:to_player, @opcode, @world} in packets

    assert {:ok, _count} = Instance.clear_auras(zone, player)
    assert_receive {:sent, @id, @opcode, @world}, 1_500
    assert void_aura(zone, player) == nil
  end

  test "death ends it", %{zone: zone} do
    player = in_the_void(zone)
    assert {:ok, :killed} = Instance.death_admin(zone, player, :kill)
    assert_receive {:sent, @id, @opcode, @world}, 1_500
  end

  test "a change of world ends it", %{zone: zone} do
    conn = connection(@id)
    player = in_the_void(zone, connection: conn)
    assert {:ok, _entity, _spell_state} = Instance.transfer_out(zone, player)

    {next, _world_id} = start_zone(944_000)
    slinger(next, connection: conn)
    assert_receive {:sent, @id, @opcode, @world}, 1_500
  end

  test "a logout ends it: the client is told when the player is back", %{zone: zone} do
    player = in_the_void(zone)
    assert {:ok, _entity} = Instance.leave(zone, player)

    slinger(zone)
    assert_receive {:sent, @id, @opcode, @world}, 1_500
    assert void_aura(zone, player) == nil
  end

  # A creature and a player in the Void share no plane (BezgelorWorld.Planes, #1039): neither reaches the other, so a
  # creature put into a fight with the player there gives it up. (Until then it went on, as with any AggroImmune.)
  test "a creature does not take on a player who is in the Void", ctx do
    player = in_the_void(ctx.zone)
    creature = spawn_creature(ctx.world_id, ahead(@pos, 0.0, 5.0), health: 1_000_000, level: 12)
    Instance.creature_enter_combat(ctx.zone, creature, player)

    eventually(
      fn -> not Map.has_key?(creature(ctx.zone, creature).ai.threat_table, player) end,
      1_500
    )

    assert void_aura(ctx.zone, player)
  end
end
