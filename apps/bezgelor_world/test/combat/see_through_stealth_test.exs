defmodule BezgelorWorld.Combat.SeeThroughStealthTest do
  @moduledoc """
  GitHub #2265: a creature whose own properties in the client's tables have "Can See Through Stealth" (UnitProperty2
  109) notices a stealthed player who comes near, as it notices any other. Every other creature does not.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorWorld.CreatureProperties
  alias BezgelorWorld.Zone.{Creatures, PlayerAuras}

  @moduletag timeout: 120_000

  @see_through_stealth 109
  @pos {1000.0, 10.0, 1000.0}
  # The Stalker's innate stealth with Nano Skin: Lethal.
  @stealth 46_073
  # Frontier Guardhound: property 109 is 1. A Snowstalker has no property of its own.
  @guardhound 35_422
  @snowstalker 11_441

  setup do
    packet_log(false)
    {zone, world} = start_zone()
    %{zone: zone, world: world}
  end

  defp stealthed?(zone, guid), do: PlayerAuras.stealthed?(zone_state(zone).player_info[guid])
  defp engaged?(zone, guid), do: MapSet.member?(Creatures.engaged(zone_state(zone).zone_creatures), guid)

  # A Stalker who goes into stealth 40 m from the creature, out of its notice, and then walks up to it.
  defp sneak_up(zone, id) do
    player = enter_player(zone, id, class: 5, level: 10, position: ahead(@pos, 0.0, 40.0), health: 1_000_000)
    cast(zone, player, {:spell4, @stealth})
    eventually(fn -> stealthed?(zone, player) end, 3_000, "the Stalker did not enter stealth")
    refute engaged?(zone, player)
    move(zone, player, ahead(@pos, 0.0, 5.0))
    player
  end

  test "a creature that sees through stealth attacks a stealthed player who comes near", %{zone: zone, world: world} do
    assert CreatureProperties.own_value(@guardhound, @see_through_stealth) == 1.0
    spawn_creature(world, @pos, creature_id: @guardhound, level: 10, health: 1_000_000)
    player = sneak_up(zone, 2_265)
    eventually(fn -> engaged?(zone, player) end, 5_000, "the Guardhound did not notice the stealthed player")
  end

  test "any other creature does not, and notices a player who is not in stealth", %{zone: zone, world: world} do
    assert CreatureProperties.own_value(@snowstalker, @see_through_stealth) == nil
    spawn_creature(world, @pos, creature_id: @snowstalker, level: 10, health: 1_000_000)
    player = sneak_up(zone, 2_266)
    # Creatures look for players once a second.
    Process.sleep(3_000)
    assert stealthed?(zone, player)
    refute engaged?(zone, player), "the Snowstalker noticed a stealthed player"

    seen = enter_player(zone, 2_267, level: 10, position: ahead(@pos, 0.0, 5.0), health: 1_000_000)
    eventually(fn -> engaged?(zone, seen) end, 5_000, "the Snowstalker noticed nobody")
  end
end
