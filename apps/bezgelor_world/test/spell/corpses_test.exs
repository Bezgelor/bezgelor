defmodule BezgelorWorld.Spell.CorpsesTest do
  @moduledoc """
  Corpses spawned as creatures (Zone.SceneProps): they never start a fight; the ones with
  nothing to use are scene props.
  """
  use ExUnit.Case, async: true

  describe "corpses (Zone.SceneProps)" do
    alias BezgelorWorld.Zone.SceneProps

    test "a corpse a quest uses never starts a fight; a plain corpse is a prop; a live creature is unchanged" do
      # Fallen Soldier (Northern Wilds "Flavor NPC", Exile 171, attacked a Dominion player): it has
      # an activate text, so it stays usable and only stops aggroing.
      assert %{corpse: true} = SceneProps.mark(%{}, 12579)
      # Dead Falkrin was a name-guessed scan target; the archive replaced that guess (PR #2175), so it is
      # no longer a path unit and, with nothing to use, a plain corpse prop.
      assert %{scene_prop: true} = SceneProps.mark(%{}, 22369)
      # Corpses with nothing to use are props (never attackable).
      for id <- [51_322, 35_513, 31_855] do
        assert Map.get(SceneProps.mark(%{}, id), :scene_prop) ||
                 Map.get(SceneProps.mark(%{}, id), :corpse)
      end

      assert Enum.any?(
               [51_322, 35_513, 31_855],
               &match?(%{scene_prop: true}, SceneProps.mark(%{}, &1))
             )

      # Yeti Snowstalker: a creature like any other.
      assert SceneProps.mark(%{}, 51126) == %{}
    end

    test "a corpse prop is lowered onto the ground, not sent at its captured height" do
      # Dead Crash Survivor (the Landing Site's Dead Crash Victims): sent with keep_height it
      # floated about 1 m above the ground.
      marked = SceneProps.mark(%{}, 13277)
      assert marked[:scene_prop] == true
      refute Map.has_key?(marked, :keep_height)
      refute Map.has_key?(marked, :corpse)
    end

    test "the corpse rule reads the designers' descriptions" do
      assert SceneProps.row_corpse?(%{description: "[CORPSE] Rusthorn Runner - Grimvault - T1"})

      assert SceneProps.row_corpse?(%{
               description: "Fallen Soldier - Northern Wilds - Flavor NPC"
             })

      refute SceneProps.row_corpse?(%{description: "Deadly Desolate Peep - D2 - Grimvault"})
      # No label, but a corpse word: the Landing Site's Dead Crash Victims fought back when hit.
      assert SceneProps.row_corpse?(%{
               description: "Dead Crash Survivor - Northern Wilds - Human"
             })

      assert Map.get(SceneProps.mark(%{}, 50_717), :scene_prop) ||
               Map.get(SceneProps.mark(%{}, 50_717), :corpse)

      # Said only in the name players see ("Murgh Smasher Corpse").
      assert SceneProps.row_corpse?(%{
               description: "Murgh Smasher - Fodder - Unarmed",
               localizedTextIdName: 0
             }) == false

      assert Map.get(SceneProps.mark(%{}, 48_567), :scene_prop) ||
               Map.get(SceneProps.mark(%{}, 48_567), :corpse)

      refute SceneProps.row_corpse?(%{
               description: "Fallen Sigil of Pain - Invisible Unit - Dungeon"
             })
    end

    test "a unit the client draws dead (Creature2 uiFlags 0x100) is a corpse, whatever its description says" do
      # Lieutenant Jareus (25031, uiFlags 0x120): the client creates him as a corpse, and nothing in his
      # description or name says so.
      assert SceneProps.row_corpse?(%{
               description:
                 "Lieutenant Jareus - Quest Object - Q5717 - Whitevale Tract 3.2 - BB2",
               uiFlags: 0x120
             })

      refute SceneProps.row_corpse?(%{
               description:
                 "Lieutenant Jareus - Quest Object - Q5717 - Whitevale Tract 3.2 - BB2",
               uiFlags: 0x20
             })
    end

    test "a creature named for feeding on corpses is alive" do
      refute SceneProps.row_corpse?(%{description: "Scrab Corpse Feeder - Crimson Isle - Scrab - Standard 1"})
      assert SceneProps.row_corpse?(%{description: "Corpse Rider - Algoroc"})
      assert SceneProps.row_corpse?(%{description: "Scrab Corpse - Crimson Isle"})
    end
  end

  describe "the Scrab Corpse Feeders (Creature2 25029) of Bloodstone Canyon, Crimson Isle" do
    alias BezgelorData.Store
    alias BezgelorWorld.Spell.Unit
    alias BezgelorWorld.Zone.{CreatureCombat, Creatures}

    @crimson_isle 870
    @corpse_feeder 25_029
    @dominion 166

    # Issues 3888 and 4216: taken for corpses by their name, they ignored players and no hit reached them.
    test "every captured one can be hit and starts a fight with a player beside it" do
      {:ok, zone} = Store.get_creature_spawns(@crimson_isle)
      spawns = Enum.filter(zone.creature_spawns, &(&1.creature_id == @corpse_feeder))
      assert spawns != [], "no captured spawn of the Scrab Corpse Feeder"

      for spawn <- spawns do
        {1, cs} = Creatures.load_spawns(Creatures.new(@crimson_isle), spawns: [spawn])
        [c] = Map.values(cs.creatures)

        assert Unit.attackable?(Unit.from_creature(c))

        player = %{
          alive?: true,
          position: c.entity.position,
          hit_radius: 0.5,
          level: 3,
          faction: @dominion
        }

        assert CreatureCombat.aggro_target(c, %{7 => player}, c.entity.position) == 7
      end
    end
  end

  describe "Lieutenant Jareus (Creature2 25031), Outbreak Fen" do
    alias BezgelorData.Store
    alias BezgelorWorld.Zone.{CreatureCombat, Creatures}

    @world 51
    @jareus 25_031
    @exile 167

    # Issue 1531: drawn dead by the client (uiFlags 0x100), he aggroed Exile players and fought while lying there.
    test "his captured spawn is a corpse a quest uses: it never starts a fight nor gets up when hit" do
      {:ok, zone} = Store.get_creature_spawns(@world)
      spawn = Enum.find(zone.creature_spawns, &(&1.creature_id == @jareus))
      assert spawn, "no captured spawn of Lieutenant Jareus"

      {1, cs} = Creatures.load_spawns(Creatures.new(@world), spawns: [spawn])
      [c] = Map.values(cs.creatures)

      assert c.spawn_def[:corpse] == true
      refute CreatureCombat.combatant?(c)

      player = %{
        alive?: true,
        position: c.entity.position,
        hit_radius: 0.5,
        level: 29,
        faction: @exile
      }

      assert CreatureCombat.aggro_target(c, %{1 => player}, c.entity.position) == nil
    end
  end
end
