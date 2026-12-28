defmodule BezgelorWorld.Spell.RepairBotTest do
  @moduledoc """
  GitHub #2522: the Repair Bot's attack did not restore its owner's shield. Its summon's tooltip
  (Spell4 42810): "deals ... damage to 1 foe and restores ... shield to you every 3s"; the shield
  is its "Auto Heal" (70622, a HealShields row). The auto attack's own proxy of it (row 179678) finds
  nobody to heal, so each of the bot's swings casts it at the owner (`Zone.Pets.pet_owner_heal/1`).
  """
  use BezgelorDb.DataCase
  import BezgelorWorld.CombatCase

  alias BezgelorWorld.Zone.{Instance, Pets}

  @pos {1000.0, 10.0, 1000.0}
  @repair_bot 42_810
  @artillerybot 42_814

  test "only the Repair Bot's swing heals its owner" do
    assert Pets.pet_owner_heal(@repair_bot) == 70_622
    assert Pets.pet_owner_heal(@artillerybot) == nil
  end

  test "the Repair Bot's attack restores its owner's shield" do
    {zone, world_id} = start_zone()

    player =
      enter_player(zone, 1, position: @pos, health: 100_000, class: 2, level: 50, report: false)

    foe = spawn_creature(world_id, ahead(@pos, 0.0, 6.0), health: 1_000_000, level: 50)

    cast(zone, player, {:spell4, @repair_bot}, player, 1)

    assert eventually(
             fn -> Map.get(zone_state(zone).player_info[player], :pets, %{}) != %{} end,
             3_000
           )

    # A 1,000 shield down to 100, its own regeneration held off.
    {world, instance} = zone

    :sys.replace_state(Instance.via_tuple(world, instance), fn state ->
      state
      |> update_in(
        [:player_info, player, :properties],
        &Map.merge(&1, %{41 => 1_000.0, 175 => 0.0})
      )
      |> put_in([:player_info, player, :shield], 100)
      |> put_in(
        [:player_info, player, :shield_hit_at],
        System.monotonic_time(:millisecond) + 100_000
      )
    end)

    Instance.set_target(zone, player, foe)

    assert eventually(fn -> creature(zone, foe).entity.health < 1_000_000 end, 5_000)
    assert eventually(fn -> zone_state(zone).player_info[player].shield > 100 end, 5_000)
  end
end
