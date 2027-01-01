defmodule BezgelorWorld.Zone.HoldsFireTest do
  @moduledoc """
  Units that should not attack the players passing them (reports 609 and 628), with the client's
  own tables and the captured spawns: a designed stand-in for a kill target (Captain Thokov in the
  Tremor Ridge settlement) and the other side's quest NPCs where both factions share a place (Krag
  Studrok and Huntress Kezzia in Whitevale) hold their fire until hit, and so does a unit of one side that the
  client lets nobody aim a cast at (the Exile Captives of "Due Process", GitHub #4525)
  (`Zone.CreatureCombat.holds_fire?/1`). Corpses are `Zone.SceneProps`' (test/spell/corpses_test.exs).
  """
  use ExUnit.Case, async: false

  alias BezgelorData.Store
  alias BezgelorWorld.{DesignedSpawns, Faction, HoloCrypt, Teleporters}
  alias BezgelorWorld.Spell.Unit
  alias BezgelorWorld.Zone.{CreatureCombat, Creatures}

  @algoroc_world 51
  @exile 167
  @dominion 166

  # Captain Thokov, "Finish Him!" (3770): placed by a guess in Algoroc, where the Skull's Eye is boarded
  # (designed_spawns.json).
  @thokov 13_147
  # Krag Studrok (Exile quest giver of 5529) and Huntress Kezzia (Dominion, 5716), Whitevale.
  @krag 24_654
  @kezzia 25_026
  # The corrupted Pell of "Misery Loves Company" (9015) in the Nursery of Blighthaven.
  @nursery_world 1061
  @misery_loves_company 9015

  defp spawned(world, spawn_def) do
    {1, cs} = Creatures.load_spawns(Creatures.new(world), spawns: [spawn_def])
    [c] = Map.values(cs.creatures)
    c
  end

  defp captured(world, creature_id) do
    {:ok, zone} = Store.get_creature_spawns(world)
    Enum.find(zone.creature_spawns, &(&1.creature_id == creature_id))
  end

  defp player(c, faction) do
    {x, y, z} = c.entity.position

    %{
      alive?: true,
      position: {x + 3.0, y, z},
      hit_radius: 0.5,
      level: Map.get(c.entity, :level) || 10,
      faction: faction
    }
  end

  defp aggro(c, faction),
    do: CreatureCombat.aggro_target(c, %{1 => player(c, faction)}, c.entity.position)

  describe "a designed stand-in for a kill target" do
    test "Captain Thokov holds his fire, yet can be fought" do
      thokov = Enum.find(DesignedSpawns.for_world(@algoroc_world), &(&1.creature_id == @thokov))
      assert thokov, "no designed spawn of Captain Thokov"
      assert thokov.stand_in

      c = spawned(@algoroc_world, thokov)
      assert CreatureCombat.holds_fire?(c)
      assert aggro(c, @exile) == nil

      # Still a kill target the player can hit.
      unit = Unit.from_creature(c)
      assert Unit.attackable?(unit)
      assert Faction.units_hostile?(%{type: :player, faction: @exile}, unit)

      # Without the flag the same unit aggroes: the flag is what holds it.
      plain = spawned(@algoroc_world, %{thokov | stand_in: false})
      assert aggro(plain, @exile) == 1
    end

    test "only guessed kill placements are stand-ins" do
      spawns = DesignedSpawns.all() |> Map.values() |> List.flatten()
      stand_ins = Enum.filter(spawns, & &1.stand_in)

      # 22 since the instance-boss rule: Wrathbone (67944), a guessed kill placement beside the
      # Protogames Recruiter, is no longer placed (fix/protogames-stray-boss). 21 since no unit an
      # instance spawns is guessed into the open world: Boss Xagg (16707) left Camp Dustdevil. 19 since
      # Tideborn Cortex Prime (30896) stands on its marker in the Tideborn tower's quest map (Knock Knock)
      # and the Diluvian Cortex (31000) on its QuestDirection's location (Advanced Science). 6 since the kill
      # targets of the Sim Core quests, of Stormwing's and of the Dominion's Hologram and Datacube quests stand where
      # their QuestDirection sends the player (13 placements guessed around the quest giver are no longer guesses).
      assert length(stand_ins) == 6
      assert Enum.all?(stand_ins, &(&1.label =~ "has no marker"))

      for {world, spawns} <- DesignedSpawns.all(), %{stand_in: true} = stand_in <- spawns do
        c = spawned(world, stand_in)
        assert CreatureCombat.holds_fire?(c), "#{stand_in.creature_id} attacks on sight"
        for faction <- [@exile, @dominion], do: assert(aggro(c, faction) == nil)
      end
    end
  end

  # In two rooms of the Nursery only the number of the Pell is our count: they are guesses, but on their own ground.
  describe "the corrupted Pell of the Nursery" do
    setup do
      pell =
        Enum.filter(
          DesignedSpawns.for_world(@nursery_world),
          &(&1.quest_id == @misery_loves_company)
        )

      %{
        pell: pell,
        counted: Enum.filter(pell, &(&1.label =~ "how many stand in this room is our count"))
      }
    end

    test "all attack on sight", %{pell: pell, counted: counted} do
      assert {length(pell), length(counted)} == {57, 13}

      for spawn_def <- pell, faction <- [@exile, @dominion] do
        c = spawned(@nursery_world, spawn_def)

        refute CreatureCombat.holds_fire?(c),
               "#{spawn_def.creature_id} at #{inspect(c.entity.position)} holds its fire"

        assert aggro(c, faction) == 1
      end
    end

    test "none of the counted ones attacks who arrives by a teleporter or wakes at the Holo-Crypt",
         %{counted: counted} do
      pads =
        for %{to: %{world_id: @nursery_world, position: place}} <-
              Teleporters.for_world(@nursery_world),
            do: place

      # The pad into the Nursery (WorldLocation2 41222) and the one into the Transfusion Chamber, where eight of them stand.
      for {x, z} <- [{2454.9, -6596.1}, {2471.6, -7441.8}],
          do:
            assert(Enum.any?(pads, fn {px, _, pz} -> abs(px - x) < 1.0 and abs(pz - z) < 1.0 end))

      for spawn_def <- counted, faction <- [@exile, @dominion] do
        c = spawned(@nursery_world, spawn_def)
        died = %{world_id: @nursery_world, position: c.entity.position, faction_id: faction}
        assert {:ok, crypt, _} = HoloCrypt.open_world(died)

        for place <- [crypt.position | pads] do
          arrived = %{player(c, faction) | position: place}

          assert CreatureCombat.aggro_target(c, %{1 => arrived}, c.entity.position) == nil,
                 "#{spawn_def.creature_id} at #{inspect(c.entity.position)} attacks who arrives at #{inspect(place)}"
        end
      end
    end
  end

  describe "the other side's quest NPCs in a shared place" do
    test "Krag Studrok does not attack a Dominion player, nor Huntress Kezzia an Exile" do
      krag = spawned(@algoroc_world, captured(@algoroc_world, @krag))
      kezzia = spawned(@algoroc_world, captured(@algoroc_world, @kezzia))

      # Each is hostile to the other faction by the tables...
      assert Faction.disposition(Unit.from_creature(krag).faction, @dominion) == :hostile
      assert Faction.disposition(Unit.from_creature(kezzia).faction, @exile) == :hostile

      # ...and holds its fire.
      assert CreatureCombat.holds_fire?(krag)
      assert aggro(krag, @dominion) == nil
      assert aggro(kezzia, @exile) == nil

      # A script (script flags) keeps the plain rules: then each attacks on sight, as reported.
      assert aggro(Map.put(krag, :script_flags, %{}), @dominion) == 1
      assert aggro(Map.put(kezzia, :script_flags, %{}), @exile) == 1
    end
  end

  # "Due Process" (5386, Dominion): "Apply Shock Collars to Prisoners" in Deadrock Prison, Whitevale.
  describe "a unit of one side that no cast can be aimed at" do
    @captives [22_581, 22_875, 22_877, 23_377]

    test "the Exile Captives do not attack the Dominion player who comes with the collars" do
      captives = Enum.filter(DesignedSpawns.for_world(@algoroc_world), &(&1.creature_id in @captives))
      assert captives |> Enum.map(& &1.creature_id) |> Enum.uniq() |> Enum.sort() == @captives

      for spawn_def <- captives do
        c = spawned(@algoroc_world, spawn_def)
        assert Faction.disposition(Unit.from_creature(c).faction, @dominion) == :hostile
        assert CreatureCombat.holds_fire?(c), "#{spawn_def.creature_id} attacks on sight"
        assert aggro(c, @dominion) == nil

        # It has an attack: with the plain rules it would use it.
        assert aggro(Map.put(c, :script_flags, %{}), @dominion) == 1
      end
    end

    # The Fool's Hope SatCom Tech (Wilderrun) and a cactoid of Deradune: a guard without the flag, and a hazard of no side.
    test "an enemy soldier and a hazard keep the plain rules" do
      for {world, creature_id} <- [{22, 48_921}, {22, 23_155}] do
        c = spawned(world, captured(world, creature_id))
        refute CreatureCombat.holds_fire?(c), "#{creature_id} holds its fire"
      end
    end
  end
end
