defmodule BezgelorWorld.Combat.EngineerGroundFieldsTest do
  @moduledoc """
  Two Engineer areas that lie on the ground where the target stood: Unsteady Miasma (GitHub #2413: it went off at the
  player) and the Artillerybot's Barrage (it followed the target). The spells that do the damage (Miasma's 41491,
  Spell4Base 25687; Barrage's 34589 and 35548, 20559 and 21229) have Spell4TargetMechanics 19 (targetType 8) and name
  an invisible unit for field spells in creature2IdPositionalAoe (39854 and 16623): it stands at that point.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.Instance

  @pos {1000.0, 10.0, 1000.0}
  @miasma 41_484
  @miasma_field 41_491
  @miasma_unit 39_854
  @volatility 6
  @artillerybot 27_002
  @barrage_unit 16_623
  @health 1_000_000_000

  setup do
    {zone, world_id} = start_zone()
    engineer = enter_player(zone, 1, class: 2, position: @pos, level: 50, health: 100_000_000)
    %{zone: zone, world_id: world_id, engineer: engineer}
  end

  # The foes stand where they are put, so that only the distances decide who is hit.
  defp foe(world_id, position) do
    guid = spawn_creature(world_id, position, level: 50, health: @health)
    :ok = Instance.update_creature({world_id, 1}, guid, &Map.put(&1, :script_flags, %{stationary: true}))
    guid
  end

  defp ahead(distance), do: ahead(@pos, 0.0, distance)
  defp lost(zone, guid), do: @health - creature(zone, guid).entity.health

  defp field_units(zone, creature_id) do
    for {_, %{entity: %{creature_id: ^creature_id} = entity, spawn_def: %{field_unit: _}}} <-
          zone_state(zone).zone_creatures.creatures,
        do: entity
  end

  defp apart({x1, _, z1}, {x2, _, z2}), do: :math.sqrt((x1 - x2) ** 2 + (z1 - z2) ** 2)

  # The first ServerSpellStart of `spell4_id` the player is sent.
  defp start_of(spell4_id) do
    receive do
      {:sent, 1, :server_spell_start, data} ->
        case SpellPacketDecode.start(data) do
          %{spell4_id: ^spell4_id} = start -> start
          _ -> start_of(spell4_id)
        end
    after
      3_000 -> flunk("no start of #{spell4_id} was sent")
    end
  end

  for distance <- [4.0, 15.0] do
    test "Unsteady Miasma lies round the foe it hit #{distance} m away, not round the player", ctx do
      %{zone: zone, world_id: world_id, engineer: engineer} = ctx
      target = foe(world_id, ahead(unquote(distance)))
      behind_target = foe(world_id, ahead(unquote(distance) + 5.0))
      behind_player = foe(world_id, ahead(-4.0))

      # Its cost.
      Instance.change_vital(zone, engineer, @volatility, 100)
      cast(zone, engineer, {:spell4, @miasma}, target)
      start = start_of(@miasma_field)

      assert apart(start.field_position, ahead(unquote(distance))) < 0.1,
             "the client was told the field lies #{apart(start.field_position, @pos)} m from the player"

      assert [%{guid: unit}] = field_units(zone, @miasma_unit)
      assert start.primary_target_id == unit

      eventually(fn -> lost(zone, target) > 0 end)
      eventually(fn -> lost(zone, behind_target) > 0 end)
      assert lost(zone, behind_player) == 0, "Miasma hit a foe behind the player"

      eventually(fn -> field_units(zone, @miasma_unit) == [] end, 8_000)
    end
  end

  test "the Artillerybot's Barrage stays where its target stood when the target moves away", ctx do
    %{zone: zone, world_id: world_id, engineer: engineer} = ctx
    target = foe(world_id, ahead(20.0))
    beside = foe(world_id, ahead(25.0))
    cast(zone, engineer, @artillerybot, engineer)
    eventually(fn -> map_size(zone_state(zone).player_info[engineer][:pets] || %{}) == 1 end)
    # The button is Barrage while the bot is out; past the summon's 1 s cooldown.
    Process.sleep(1_200)

    Instance.set_target(zone, engineer, target)
    cast(zone, engineer, @artillerybot, target, 2)
    eventually(fn -> lost(zone, beside) > 0 end)

    assert [%{position: at}] = field_units(zone, @barrage_unit)
    assert apart(at, ahead(20.0)) < 0.1

    # 30 m to the side: out of the area, and `far` beside its new place.
    {x, y, z} = ahead(20.0)
    away = {x + 30.0, y, z}
    far = foe(world_id, {x + 33.0, y, z})
    :ok = Instance.update_creature(zone, target, &put_in(&1, [:entity, Access.key(:position)], away))
    before = lost(zone, beside)

    eventually(fn -> field_units(zone, @barrage_unit) == [] end, 8_000)
    assert lost(zone, beside) > before, "the area left its place with the target"
    assert lost(zone, far) == 0, "the area followed the target"
  end
end
