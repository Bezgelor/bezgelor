defmodule BezgelorWorld.Spell.PrivateAllyTest do
  @moduledoc """
  A called Flank Tank is friendly to its side, but only its caller sees it.
  A nearby player's ally spell should leave its place for a visible ally.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorProtocol.CreatureView
  alias BezgelorWorld.CreatureProperties
  alias BezgelorWorld.Quest.FlankTanks
  alias BezgelorWorld.Spell.{AoeTargets, Caster, SupportEffects}
  alias BezgelorWorld.Zone.{Instance, Pets}

  @pos {1_000.0, 10.0, 1_000.0}
  @obstruct_t4 55_132
  @armor 76_767
  @field_probes 41_398
  @friendly_field 41_404
  @beacon 77_068
  @artillerybot_t3 56_251

  # The Dominion tank before boarding (Scripts.FlankTanks.on_timer/3). As in
  # ScriptHooks.spawn, take its faction from Creature2.
  defp tank({world, _} = zone, owner) do
    id = FlankTanks.tank(7664).vehicle
    at = ahead(@pos, 0.0, -0.5)
    guid = spawn_creature(world, at, creature_id: id, faction: CreatureProperties.faction(id))

    :ok =
      Instance.update_creature(zone, guid, fn c ->
        c
        |> put_in([:spawn_def, :only_for], owner)
        |> Map.put(:script_flags, %{passive: true, stationary: true, no_loot: true})
      end)

    guid
  end

  defp auras(zone, guid) do
    state = zone_state(zone)
    unit = state.player_info[guid] || state.zone_creatures.creatures[guid]
    for {_, aura} <- Map.get(unit, :auras, %{}), do: aura.spell4_id
  end

  test "Obstruct Vision gives armor to all four allies past another player's closer tank" do
    {zone, world} = start_zone()
    engineer = enter_player(zone, 55_301, class: 2, level: 50, position: @pos)

    allies =
      for n <- 1..4 do
        enter_player(zone, 55_310 + n, class: 4, level: 50, position: ahead(@pos, 0.0, -2.0 * n))
      end

    tank = tank(zone, List.last(allies))
    foe = spawn_creature(world, ahead(@pos, 0.0, 5.0), level: 50, health: 10_000_000)
    cast(zone, engineer, {:spell4, @obstruct_t4}, foe)

    eventually(fn -> @armor in auras(zone, hd(allies)) end)
    eventually(fn -> zone_state(zone).player_info[engineer].caster.pending == %{} end)
    for guid <- [engineer | allies], do: assert(@armor in auras(zone, guid))
    refute @armor in auras(zone, tank)
  end

  test "Field Probes gives Beacon to the caller without putting its friendly field on the tank" do
    {zone, world} = start_zone()
    medic = enter_player(zone, 55_301, class: 4, level: 50, position: @pos)
    owner = enter_player(zone, 55_302, level: 50, position: ahead(@pos, 0.0, 2.0))
    tank = tank(zone, owner)
    foe = spawn_creature(world, ahead(@pos, 0.0, 3.0), level: 50, health: 50_000_000)
    cast(zone, medic, {:spell4, @field_probes}, foe)

    eventually(fn -> @beacon in auras(zone, owner) end)
    refute @friendly_field in auras(zone, tank)
    refute @beacon in auras(zone, tank)
  end

  test "both area searches keep the caller's tank and another Engineer's ordinary bot" do
    {zone, _} = start_zone()
    owner = enter_player(zone, 55_301, class: 2, level: 50, position: @pos)
    other = enter_player(zone, 55_302, class: 2, level: 50, position: @pos)
    tank = tank(zone, owner)
    cast(zone, other, {:spell4, @artillerybot_t3})
    bot = eventually(fn -> Pets.pet_of(zone_state(zone), other, @artillerybot_t3) end)

    assert CreatureView.shown_to?(creature(zone, tank), owner)
    refute CreatureView.shown_to?(creature(zone, tank), other)
    assert CreatureView.shown_to?(creature(zone, bot), owner)

    world = Instance.spell_world(zone_state(zone))
    {:ok, spell} = BezgelorData.Store.get(:spells, 70_543)
    cast = %{ground_position: @pos, spell4: spell}

    for search <- [world, Map.delete(world, :units_near_where)], caster <- [owner, other] do
      targets = AoeTargets.select(cast, search.unit.(caster), search, &Caster.damageable?/2)
      guids = Enum.map(targets, & &1.guid)
      assert bot in guids
      if caster == owner, do: assert(tank in guids), else: refute(tank in guids)
    end

    # The rule of the heals itself, which both searches above ask only after their own.
    assert SupportEffects.healable?(world.unit.(tank), world.unit.(owner))
    refute SupportEffects.healable?(world.unit.(tank), world.unit.(other))
  end

  test "an area for foes takes a private foe for his player alone" do
    {zone, world} = start_zone()
    owner = enter_player(zone, 55_301, class: 2, level: 50, position: @pos)
    other = enter_player(zone, 55_302, class: 2, level: 50, position: @pos)
    foe = spawn_creature(world, ahead(@pos, 0.0, 1.0), level: 50, health: 10_000_000)
    :ok = Instance.update_creature(zone, foe, &put_in(&1, [:spawn_def, :only_for], owner))

    search = Instance.spell_world(zone_state(zone))
    {:ok, spell} = BezgelorData.Store.get(:spells, 70_543)
    cast = %{ground_position: @pos, spell4: spell}

    # (what the rule of the search leaves, whomever the spell would then choose)
    taken = fn caster ->
      search =
        Map.update!(search, :units_near_where, fn near ->
          fn at, r, keep? ->
            found = near.(at, r, keep?)
            send(self(), {:found, Enum.map(found, & &1.guid)})
            found
          end
        end)

      AoeTargets.select(cast, search.unit.(caster), search, &Caster.damageable?/2)
      assert_receive {:found, guids}
      guids
    end

    assert foe in taken.(owner)
    refute foe in taken.(other)
  end
end
