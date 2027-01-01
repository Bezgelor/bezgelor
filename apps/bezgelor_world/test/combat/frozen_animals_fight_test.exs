defmodule BezgelorWorld.Combat.FrozenAnimalsFightTest do
  @moduledoc """
  The frozen animals of Whitevale ("Thawing Out the Wildlife" 5061, "Finding Frozen Fuzzies" 5367) in their ice: a
  Warm-Weather Girrok (Creature2 19969) fought back when a player attacked it (GitHub #4903). In a recording of the live
  game (https://www.youtube.com/watch?v=t2PDOLE3u0E&t=1130) an animal turns hostile only after it is thawed. So in its ice
  it takes no damage and starts no fight (`CreatureCombat.in_ice?/1`), and once it is thawed it does both.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorProtocol.StandingSpells
  alias BezgelorWorld.Zone.{CreatureCombat, Creatures, Instance}

  @pos {1000.0, 10.0, 1000.0}
  # The Medic's Discharge (Spell4Base 38201): a channelled cone, three pulses.
  @discharge 38_201
  @yeti 51_126
  @girrok 19_969
  @frozen [19_950, 19_968, 19_969, 19_970, 22_764, 22_765, 22_766, 22_767]

  @moduletag timeout: 120_000

  setup do
    packet_log()
    {zone, world_id} = start_zone()

    medic =
      enter_player(zone, 1, class: 4, level: 24, position: @pos, health: 100_000, faction: 167)

    girrok = unit(world_id, 0.0, @girrok, 219)
    {:ok, zone: zone, world_id: world_id, medic: medic, girrok: girrok}
  end

  defp unit(world_id, yaw, creature_id, faction) do
    spawn_creature(world_id, ahead(@pos, yaw, 3.0),
      creature_id: creature_id,
      level: 23,
      health: 1_000_000,
      faction: faction
    )
  end

  test "an attacked girrok stays in its ice: no damage, no fight", ctx do
    # (a foe beside it in the same cone: the spell did land)
    yeti = unit(ctx.world_id, 0.1, @yeti, 1208)
    cast(ctx.zone, ctx.medic, @discharge, ctx.girrok)
    eventually(fn -> creature(ctx.zone, yeti).entity.health < 1_000_000 end, 6_000)
    # The channel's last pulse is 1.25 s in.
    Process.sleep(2_000)
    Instance.creature_enter_combat(ctx.zone, ctx.girrok, ctx.medic)

    assert {:error, :invulnerable} =
             Instance.damage_creature(ctx.zone, ctx.girrok, ctx.medic, 100)

    c = creature(ctx.zone, ctx.girrok)
    assert c.entity.health == 1_000_000
    assert c.ai.threat_table == %{}
    refute c.ai.state == :combat
  end

  test "a thawed girrok is hurt and fights back", ctx do
    :ok = Instance.update_creature(ctx.zone, ctx.girrok, &Map.put(&1, :thawed, true))
    cast(ctx.zone, ctx.medic, @discharge, ctx.girrok)
    eventually(fn -> creature(ctx.zone, ctx.girrok).entity.health < 1_000_000 end, 6_000)
    eventually(fn -> creature(ctx.zone, ctx.girrok).ai.state == :combat end, 3_000)
  end

  test "each of the eight frozen animals is in its ice until it is thawed, and no other creature is" do
    for id <- @frozen do
      assert StandingSpells.frozen?(id)
      c = %{entity: %{creature_id: id}, ai: %{state: :idle}}
      assert CreatureCombat.in_ice?(c), "#{id}"
      assert Creatures.refusal(c) == :invulnerable
      assert Creatures.refusal(Map.put(c, :thawed, true)) == nil
    end

    refute StandingSpells.frozen?(@yeti)
    refute CreatureCombat.in_ice?(%{entity: %{creature_id: @yeti}})
  end
end
