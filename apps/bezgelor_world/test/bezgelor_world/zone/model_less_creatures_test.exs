defmodule BezgelorWorld.Zone.ModelLessCreaturesTest do
  @moduledoc """
  Creatures whose Creature2 row names no model info (creature2ModelInfoId 0) fight with the
  attack of the model their appearance draws, and the units on the designed passive list stay
  still.

  Reports 1325 and 1326: the Tideborn Shellback (30149) and Tideborn Researcher (30156) of
  Ellevar are hostile and did not aggro. Others like them followed a player who hit them
  without ever swinging. Reports 569, 921, 925, 1073, 1207, 1067 and 1238: the "dead" scouts
  of Everstar Grove, the Barkblight Eggs and the target dummies got up and moved.

  Reads the extracted `creature_display_attacks.json`: on data extracted before
  `transform_creature_display_attacks` these fail until the tables are extracted again.
  """
  use ExUnit.Case, async: true

  alias BezgelorCore.{AI, Entity}
  alias BezgelorData.Store
  alias BezgelorWorld.Faction
  alias BezgelorWorld.Zone.{CreatureCombat, SceneProps}

  @exile 167
  @dominion 166
  @ellevar 22
  @celestion 51
  @galeras 51
  @grimvault 1061
  @everstar 990
  @player 10

  # The captured spawn of `creature_id` in `world_id`, as an idle creature's state.
  defp captured(world_id, creature_id, spawn_extra \\ %{}) do
    {:ok, %{creature_spawns: spawns}} = Store.get_creature_spawns(world_id)
    spawn = Enum.find(spawns, &(&1.creature_id == creature_id))
    assert spawn, "no captured spawn of #{creature_id} in world #{world_id}"

    %{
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
      spawn_def:
        Map.merge(
          %{faction1: spawn.faction1, faction2: spawn.faction2, entity_type: 0},
          spawn_extra
        )
    }
  end

  defp player(faction, distance \\ 3.0),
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

  defp aggro(creature, faction),
    do: CreatureCombat.aggro_target(creature, player(faction), {0.0, 0.0, 0.0})

  defp model_info(creature_id) do
    {:ok, %{model_info_id: id}} = Store.get(:creatures, creature_id)
    id
  end

  # The first cast of a fight against a player in reach.
  defp first_swing(creature, faction) do
    now = 100_000

    creature = %{creature | ai: AI.enter_combat(creature.ai, @player)}
    creature = CreatureCombat.entered_combat(creature, {0.0, 0.0, 0.0})
    {_, casts} = CreatureCombat.tick(creature, player(faction, 1.0), now)
    casts
  end

  for {creature_id, name} <- [
        {30_149, "Tideborn Shellback"},
        {30_156, "Tideborn Researcher"},
        {30_143, "Bleakwing Charger"}
      ] do
    test "the #{name} (#{creature_id}, no model info) aggroes and swings" do
      creature = captured(@ellevar, unquote(creature_id))
      assert model_info(unquote(creature_id)) == 0
      assert Faction.disposition(creature.spawn_def.faction1, @dominion) == :hostile

      assert CreatureCombat.combatant?(creature)
      assert aggro(creature, @dominion) == @player

      attack = Store.get_display_auto_attack(creature.entity.display_info)
      assert is_integer(attack) and attack > 0
      assert [{1, %{spell4_id: spell4_id, target_id: @player}}] = first_swing(creature, @dominion)
      assert {:ok, _} = Store.get(:spells, spell4_id)
    end
  end

  test "a spawn without a display takes the first of its display group" do
    creature = captured(@ellevar, 30_149)
    creature = put_in(creature.entity.display_info, 0)
    assert aggro(creature, @dominion) == @player
  end

  test "a unit friendly to both player factions gets no attack from its appearance" do
    creature = captured(@ellevar, 30_149, %{faction1: 219, faction2: 219})
    refute Faction.kill_target?(0)

    # 30149 is a kill target, so stand in a creature no content asks to kill.
    creature = put_in(creature.entity.creature_id, 28_541)
    assert model_info(28_541) == 0
    refute Faction.kill_target?(28_541)
    assert first_swing(creature, @dominion) == []
  end

  for {creature_id, what} <- [
        {29_903, "dead Firestorm Scout"},
        {46_163, "bee-stung Firestorm Scout"},
        {30_172, "dawngrazer corpse"},
        {28_317, "Barkblight Egg"},
        {30_006, "target dummy"}
      ] do
    test "the #{what} (#{creature_id}) neither aggroes nor fights back" do
      creature = captured(@everstar, unquote(creature_id))

      assert SceneProps.passive?(unquote(creature_id))
      refute CreatureCombat.combatant?(creature)
      assert aggro(creature, @exile) == nil
      assert aggro(creature, @dominion) == nil
    end
  end

  # GitHub #4513: hit by an area ability beside hostile creatures, a wounded roan got up and fought.
  test "a Wounded Galehorn Steer of Galeras lies still when it is hit" do
    steer = captured(@galeras, 35_850)
    # It has a fighting model, and is fair game to both factions.
    assert model_info(35_850) != 0
    refute CreatureCombat.combatant?(steer)
    assert aggro(steer, @exile) == nil
    assert aggro(steer, @dominion) == nil
  end

  # Owner decision, 2026-12-05: townsfolk stay passive. A unit of one side is friendly to its
  # own side's players and hostile only to the other's.
  for {world, creature_id, name, own, other} <- [
        {:celestion, 31_138, "Woodhaven Dweller", :exile, :dominion},
        {:celestion, 31_212, "Wounded Aurin", :exile, :dominion},
        {:grimvault, 58_937, "Caged Cassian", :dominion, :exile}
      ] do
    test "the #{name} (#{creature_id}), of one side, gets no attack against the other" do
      worlds = %{celestion: @celestion, grimvault: @grimvault}
      factions = %{exile: @exile, dominion: @dominion}
      creature = captured(worlds[unquote(world)], unquote(creature_id))
      other = factions[unquote(other)]

      assert model_info(unquote(creature_id)) == 0
      assert Faction.disposition(creature.spawn_def.faction1, factions[unquote(own)]) == :friendly
      assert Faction.disposition(creature.spawn_def.faction1, other) == :hostile
      refute Faction.kill_target?(unquote(creature_id))
      assert Store.get_display_auto_attack(creature.entity.display_info) > 0

      assert aggro(creature, other) == nil
      assert first_swing(creature, other) == []
    end
  end

  # Quest 6778 asks Dominion players to kill them; their faction is friendly to the Exiles.
  test "a unit of one side that content asks to kill keeps its attack (31361)" do
    creature = captured(@ellevar, 31_361)
    assert model_info(31_361) == 0
    assert Faction.disposition(creature.spawn_def.faction1, @exile) == :friendly
    assert Faction.kill_target?(31_361)

    assert aggro(creature, @dominion) == @player
    assert [{1, %{target_id: @player}}] = first_swing(creature, @dominion)
  end

  # The Moodie Fear Fetish (31530, Fear Fetish Mojo's summon) is drawn as an object and casts
  # in its summoner's fight.
  test "a summoned unit drawn as an object still joins its summoner's fight" do
    {:ok, row} = Store.get(:creatures, 31_530)
    assert row.model_info_id == 0
    display = Store.display_info_for_group(row.display_group_id)
    assert Store.get_display_auto_attack(display) == 0

    fetish = %{
      entity: %Entity{
        guid: 1,
        type: :creature,
        creature_id: 31_530,
        display_info: display,
        faction: 219,
        level: 11,
        position: {0.0, 0.0, 0.0},
        health: 1000,
        max_health: 1000
      },
      ai: AI.new({0.0, 0.0, 0.0}, wander_enabled: false),
      spawn_def: %{summon: @player}
    }

    assert CreatureCombat.combatant?(fetish)
    refute CreatureCombat.combatant?(%{fetish | spawn_def: %{}})
  end

  test "a corpse a quest uses does not get up when hit" do
    creature = captured(@ellevar, 30_149, %{corpse: true})
    refute CreatureCombat.combatant?(creature)
  end

  test "a script's unit on the passive list fights as its script says" do
    creature = Map.put(captured(@everstar, 29_903), :script_flags, %{})
    assert CreatureCombat.combatant?(creature)
  end

  test "every unit on the passive list is a creature of the client tables" do
    assert SceneProps.passive_ids() != []

    assert Enum.reject(SceneProps.passive_ids(), &match?({:ok, _}, Store.get(:creatures, &1))) ==
             []
  end
end
