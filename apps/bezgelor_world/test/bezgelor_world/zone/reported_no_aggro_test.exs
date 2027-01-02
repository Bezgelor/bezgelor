defmodule BezgelorWorld.Zone.ReportedNoAggroTest do
  @moduledoc """
  Three creatures reported as not attacking the players who came close (reports 815, 1658 and 1797),
  spawned from the captured world data as the zone spawns them, with a player of the reporter's level and
  faction standing 3 m away (`CreatureCombat.aggro_target/3`).
  """
  use ExUnit.Case, async: false

  alias BezgelorCore.AI
  alias BezgelorData.Store
  alias BezgelorWorld.Faction
  alias BezgelorWorld.Spell.Unit
  alias BezgelorWorld.Zone.{CreatureCombat, Creatures}

  @exile 167
  @dominion 166

  # Spawn ids repeat within a world's data: the creature id picks the one.
  defp spawned(world, creature_id, spawn_id) do
    {:ok, zone} = Store.get_creature_spawns(world)

    spawn_def =
      Enum.find(zone.creature_spawns, &(&1.id == spawn_id and &1.creature_id == creature_id))

    assert spawn_def, "no captured spawn #{spawn_id} in world #{world}"
    {1, cs} = Creatures.load_spawns(Creatures.new(world), spawns: [spawn_def])
    [c] = Map.values(cs.creatures)
    c
  end

  defp players(c, faction, level, distance \\ 3.0) do
    {x, y, z} = c.entity.position

    %{
      1 => %{
        connection: self(),
        alive?: true,
        position: {x + distance, y, z},
        hit_radius: 0.5,
        level: level,
        faction: faction
      }
    }
  end

  defp aggro(c, faction, level),
    do: CreatureCombat.aggro_target(c, players(c, faction, level), c.entity.position)

  # The first cast of a fight against a player in reach (as in model_less_creatures_test).
  defp first_swing(c, faction, level) do
    c = %{c | ai: AI.enter_combat(c.ai, 1)}
    c = CreatureCombat.entered_combat(c, c.entity.position)
    {_, casts} = CreatureCombat.tick(c, players(c, faction, level, 1.0), 100_000)
    casts
  end

  defp facts(c) do
    c = CreatureCombat.with_aggro_scan(c)
    unit = Unit.from_creature(c)

    %{
      facts: Map.delete(c.aggro_scan, :key),
      combatant?: CreatureCombat.combatant?(c),
      level: unit.level,
      faction: unit.faction,
      attackable?: Unit.attackable?(unit),
      script_flags: Map.get(c, :script_flags),
      spawn_def: Map.drop(c.spawn_def, [:stat_overrides])
    }
  end

  # Owner decision, issue 1015: a guard of one side (model-less, holds a weapon, grunt rank or above)
  # attacks the other side's players on sight, never its own.
  test "Fool's Hope SatCom Tech (Wilderrun) is an Exile guard with a weapon: it attacks a Dominion player" do
    c = spawned(22, 48_921, 4271)
    assert c.entity.creature_id == 48_921
    unit = Unit.from_creature(c)
    assert Faction.disposition(unit.faction, @dominion) == :hostile
    assert Faction.disposition(unit.faction, @exile) == :friendly
    assert Unit.attackable?(unit)

    assert %{attacks?: true, holds_fire?: false, scene?: false, still?: false} = facts(c).facts
    assert aggro(c, @dominion, 31) == 1
    assert aggro(c, @exile, 31) == nil

    guid = c.entity.guid
    assert [{^guid, %{spell4_id: spell4_id, target_id: 1}}] = first_swing(c, @dominion, 31)
    assert {:ok, _} = Store.get(:spells, spell4_id)
  end

  # {world, creature, spawn, what it is}: each is hostile to the other side and stays passive.
  for {world, creature_id, spawn_id, own, what} <- [
        {51, 36_277, 3246, :exile, "XAS Digger, armed but a minion"},
        {51, 52_641, 935, :exile, "Madame Farseer, elite but unarmed"},
        {22, 40_627, 339, :dominion, "Malvolio's Receptionist, an armed civilian"}
      ] do
    test "a civilian of one side does not attack: #{what} (#{creature_id})" do
      c = spawned(unquote(world), unquote(creature_id), unquote(spawn_id))
      faction = Unit.from_creature(c).faction
      other = if unquote(own) == :exile, do: @dominion, else: @exile

      assert Faction.disposition(faction, other) == :hostile
      assert aggro(c, other, Unit.from_creature(c).level) == nil
    end
  end

  # A quest giver starts no fight whatever its attack: what the rule must not give it is the attack.
  test "Captain Floodbough (53989), armed and of prime rank but a quest giver, gets no attack" do
    c = spawned(1061, 53_989, 1686)
    assert Faction.disposition(Unit.from_creature(c).faction, @dominion) == :hostile
    refute facts(c).facts.attacks?
    assert aggro(c, @dominion, Unit.from_creature(c).level) == nil
  end

  test "a Venombite Spider (Crimson Isle) is of Spider Neutral (538), neutral towards players by its own row" do
    c = spawned(870, 24_057, 234)
    assert c.entity.creature_id == 24_057
    faction = Unit.from_creature(c).faction
    assert faction == 538
    assert Faction.disposition(faction, @dominion) == :neutral
    assert aggro(c, @dominion, 3) == nil
  end

  test "the Eldan Construct at Exo-Site N22 (level 11) attacks a player of its level, not one 5 levels above" do
    c = spawned(51, 32_684, 2717)
    assert c.entity.creature_id == 32_684
    assert Faction.disposition(Unit.from_creature(c).faction, @exile) == :hostile

    assert aggro(c, @exile, 11) == 1, "no aggro: #{inspect(facts(c))}"
    assert aggro(c, @exile, 16) == nil
  end

  # Issue 5000: the Battlesworn of Battleblood Trench (levels 20 to 22) noticed a level 23 player from 5 to 10 m.
  test "a slave master in Battleblood Trench notices a player one to three levels above it from 12 m" do
    c = spawned(22, 31_800, 4857)
    level = Unit.from_creature(c).level
    assert level in 20..22

    at = fn player_level, distance ->
      near = players(c, @dominion, player_level, distance)
      CreatureCombat.aggro_target(c, near, c.entity.position)
    end

    for above <- 0..3 do
      assert at.(level + above, 11.9) == 1, "#{above} above: #{inspect(facts(c))}"
      assert at.(level + above, 12.5) == nil
    end

    assert at.(level + 4, 11.9) == nil
  end
end
