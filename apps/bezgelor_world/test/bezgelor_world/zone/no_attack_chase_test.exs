defmodule BezgelorWorld.Zone.NoAttackChaseTest do
  @moduledoc """
  A creature that has nothing to hit with (no swing, no ability, no script) does not chase the
  player who hits it: it stands where it was.

  Reports 913 and 1238 (and the cluster of 545, 569, 921, 925, 1067, 1073, 1207): a unit that
  "did not attack me back, just followed me", target dummies that "move toward players as if
  attacking them when hit". The units those reports name were made passive or given an attack in
  1.1.4 (e24668cbb). The rule that let them follow is still there for the units of one side
  (townspeople, janitors, shoppers: friendly to their own side's players, hostile to the other's),
  which get no attack against the other side and stay passive by the owner's decision of
  2026-12-05: hit by a player of the other side, such a unit ran after them and never swung.
  Captured spawns on 1.1.5 that do this: 2,049 (1,023 Creature2 ids), every one a unit of one side.
  """
  use ExUnit.Case, async: false

  alias BezgelorCore.{AI, Entity}
  alias BezgelorData.Store
  alias BezgelorProtocol.Packets.World.ServerEntityCreate
  alias BezgelorWorld.Faction
  alias BezgelorWorld.Zone.CreatureCombat

  @exile 167
  @dominion 166
  @ellevar 22
  @celestion 51
  @player 10

  # The captured spawn of `creature_id` in `world_id`, as a creature that a player of `faction`
  # has just hit from `distance` m away (in combat with them, on its threat list).
  defp hit_from(world_id, creature_id, faction, distance) do
    {:ok, %{creature_spawns: spawns}} = Store.get_creature_spawns(world_id)
    spawn = Enum.find(spawns, &(&1.creature_id == creature_id))
    assert spawn, "no captured spawn of #{creature_id} in world #{world_id}"

    creature = %{
      entity: %Entity{
        guid: 1,
        type: :creature,
        creature_id: creature_id,
        display_info: spawn.display_info,
        faction: spawn.faction1,
        level: 11,
        position: {0.0, 0.0, 0.0},
        health: 1000,
        max_health: 1000
      },
      ai: AI.new({0.0, 0.0, 0.0}, wander_enabled: false),
      spawn_def: %{faction1: spawn.faction1, faction2: spawn.faction2, entity_type: spawn.entity_type}
    }

    creature = %{creature | ai: AI.enter_combat(creature.ai, @player)}
    {CreatureCombat.entered_combat(creature, {0.0, 0.0, 0.0}), player(faction, distance)}
  end

  defp player(faction, distance),
    do: %{
      @player => %{
        position: {distance, 0.0, 0.0},
        hit_radius: 1.0,
        faction: faction,
        level: 11,
        alive?: true,
        connection: nil
      }
    }

  defp moves?(creature, players) do
    {creature, _casts} = CreatureCombat.tick(creature, players, 100_000)
    Map.get(creature, :move) != nil
  end

  # Woodhaven Dweller (Celestion, Exile side) hit by a Dominion player; Illium Janitor 07
  # (Illium, Dominion side; the most spawned of the 1,023) hit by an Exile player.
  for {world, creature_id, name, own, other} <- [
        {@celestion, 31_138, "Woodhaven Dweller", @exile, @dominion},
        {@ellevar, 53_872, "Illium Janitor", @dominion, @exile}
      ] do
    test "the #{name} (#{creature_id}), of one side, does not run after a player of the other side who hits it" do
      {creature, players} = hit_from(unquote(world), unquote(creature_id), unquote(other), 10.0)

      assert Faction.disposition(creature.spawn_def.faction1, unquote(own)) == :friendly
      assert Faction.disposition(creature.spawn_def.faction1, unquote(other)) == :hostile
      refute Faction.kill_target?(unquote(creature_id))

      refute moves?(creature, players)
    end
  end

  test "the one-side unit stays in the fight while it is being hit, and gives up when the hits stop" do
    {creature, players} = hit_from(@celestion, 31_138, @dominion, 10.0)

    # Hit every 2 s for 20 s: it keeps the player, standing.
    creature =
      Enum.reduce(0..10, creature, fn i, c ->
        now = 100_000 + i * 2_000
        {c, _} = CreatureCombat.tick(CreatureCombat.touch(c, @player, now), players, now)
        assert c.ai.state == :combat
        assert Map.get(c, :move) == nil
        c
      end)

    # No hit for the threat timeout: it leaves the fight (it is where it started, so it has no
    # way back to run).
    {creature, _} =
      CreatureCombat.tick(creature, players, 120_000 + CreatureCombat.threat_timeout_ms() + 1)

    assert creature.ai.state in [:evade, :idle]
    assert creature.ai.threat_table == %{}
  end

  # Controls: units that can hit still chase.
  test "a hostile creature with no model info (Tideborn Shellback 30149) still runs after the player who hits it" do
    {creature, players} = hit_from(@ellevar, 30_149, @dominion, 10.0)
    assert moves?(creature, players)
  end

  test "a unit of one side that content asks to kill (31361) still runs after the player who hits it" do
    {creature, players} = hit_from(@ellevar, 31_361, @dominion, 10.0)
    assert Faction.kill_target?(31_361)
    assert moves?(creature, players)
  end

  # Review 1 (docs: blast radius): the rule is for units of one side only. A summoned unit (Biting Wind 51021,
  # Magnetized Cell 56210, Electromagnetic Spark 56273: summons with no swing and no ability of their own, on a
  # hostile summoner's faction 340) keeps 1.1.5's behaviour: whether retail moved them toward players is not known.
  # (Designed spawn 42440, also listed by the review, is not reachable: see its test.)
  defp unit(creature_id, display_info, faction, spawn_extra) do
    creature = %{
      entity: %Entity{
        guid: 1,
        type: :creature,
        creature_id: creature_id,
        display_info: display_info,
        faction: faction,
        level: 11,
        position: {0.0, 0.0, 0.0},
        health: 1000,
        max_health: 1000
      },
      ai: AI.new({0.0, 0.0, 0.0}, wander_enabled: false),
      spawn_def: Map.merge(%{faction1: faction, faction2: faction, entity_type: 0}, spawn_extra)
    }

    creature = %{creature | ai: AI.enter_combat(creature.ai, @player)}
    CreatureCombat.entered_combat(creature, {0.0, 0.0, 0.0})
  end

  for {creature_id, name} <- [{51_021, "Biting Wind"}, {56_210, "Magnetized Cell"}, {56_273, "Electromagnetic Spark"}] do
    test "a summoned #{name} (#{creature_id}) with no attack still moves toward the player who hits it, as on 1.1.5" do
      summon = unit(unquote(creature_id), nil, 340, %{summon: 999_999})
      assert Faction.disposition(340, @exile) != :friendly
      assert Faction.disposition(340, @dominion) != :friendly
      assert moves?(summon, player(@dominion, 10.0))
    end
  end

  # Review 1 counted designed spawn 42440 (faction 0) as hostile to both. Faction 0 is sent as Friendly To All
  # (219), so no player can start a fight with it and the rule never meets it.
  test "designed spawn 42440 (faction 0) is shown friendly to both factions: no player fights it" do
    unit = unit(42_440, 22_431, 0, %{entity_type: 10})
    assert ServerEntityCreate.creature_factions(unit) == {219, 219}
    assert Faction.disposition(219, @exile) == :friendly
    assert Faction.disposition(219, @dominion) == :friendly
  end

  # The abilities half of the rule.
  describe "with creature abilities" do
    defp casts_spell?(creature, players) do
      Enum.reduce_while(0..40, creature, fn i, c ->
        {c, casts} = CreatureCombat.tick(c, players, 100_000 + i * 1_000)
        if Enum.any?(casts, fn {_, r} -> is_integer(Map.get(r, :spell4_id)) end), do: {:halt, :cast}, else: {:cont, c}
      end) == :cast
    end

    test "a creature with a swing (Tideborn Shellback 30149) runs after the player who hits it and attacks" do
      {creature, far} = hit_from(@ellevar, 30_149, @dominion, 10.0)
      assert moves?(creature, far)
      {creature, near} = hit_from(@ellevar, 30_149, @dominion, 1.0)
      assert casts_spell?(creature, near)
    end

    # Levian Bay (world 1387): an injured soldier of the Dominion side, fodder rank, with one listed ability.
    test "a unit of one side with no swing but listed abilities (Levian Expedition Soldier 47432) runs after the player and casts" do
      {creature, far} = hit_from(1387, 47_432, @exile, 10.0)
      assert creature.profile.attacks == []
      assert creature.profile.abilities != []
      assert moves?(creature, far)
      {creature, near} = hit_from(1387, 47_432, @exile, 1.0)
      assert casts_spell?(creature, near)
    end

    # An armed unit of one side of grunt rank or above with no service role is a guard: it swings at
    # the other side's players (Zone.CreatureCombat.guard_of_one_side?/2, PR 2168, issue 1015). It had
    # no swing before, which this test used to pin with Skydrop Specialist (Grimvault).
    test "an armed guard of one side with listed abilities (Skydrop Specialist 38510) swings and casts" do
      # (the shared rifle attack: a Plasma Rifle in its hands, 25 m)
      {creature, far} = hit_from(1061, 38_510, @exile, 40.0)
      assert creature.profile.attacks == [2_764]
      assert creature.profile.abilities != []
      assert moves?(creature, far)
      # (it comes as near as its shortest-ranged ability needs, 15 m)
      assert creature.profile.abilities |> Enum.map(& &1.range) |> Enum.reject(&(&1 == 0)) |> Enum.min() == 15.0
      {creature, in_range} = hit_from(1061, 38_510, @exile, 14.0)
      refute moves?(creature, in_range), "it walked up to shoot"
      {creature, near} = hit_from(1061, 38_510, @exile, 1.0)
      assert casts_spell?(creature, near)
    end

    # Celestion: an unarmed quest giver of the Exile side. Others of his race and role are known to cast
    # his kit (`creature_ability_kits.json`), but a kit only comes on top of a swing, which he does not have.
    test "a unit of one side with no swing and only a kit's abilities (Weaponsmaster Vortik 32711) stands" do
      assert BezgelorData.CreatureAbilities.source(32_711) == :kit
      {creature, far} = hit_from(@celestion, 32_711, @dominion, 10.0)
      assert creature.profile.attacks == []
      assert creature.profile.abilities == []
      refute moves?(creature, far)
    end

    test "a unit of one side with nothing to hit with (Woodhaven Dweller 31138) stands" do
      {creature, far} = hit_from(@celestion, 31_138, @dominion, 10.0)
      assert creature.profile.abilities == []
      refute moves?(creature, far)
    end
  end

  test "a scripted unit with no attack of its own is left to its script: it still runs after its target" do
    {creature, players} = hit_from(@celestion, 31_138, @dominion, 10.0)
    creature = Map.put(creature, :script_flags, %{})
    assert moves?(creature, players)
  end
end
