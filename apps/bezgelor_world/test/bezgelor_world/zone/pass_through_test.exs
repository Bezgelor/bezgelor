defmodule BezgelorWorld.Zone.PassThroughTest do
  @moduledoc """
  bez-ie6: passing near a unit credits only the objectives whose text says to move
  through it (`ObjectiveRules.pass_through_unit?/1`). Before, every inert unit (no
  activate spell, no prompt, no auto attack) was credited by coming within 5 units of
  it: the emote targets of "The Angel's Pilgrimage" (9689, "Kneel before the Spectre of
  Despair"), the tour guides of Thayd and Illium, the escorted Calidor of "Deciphering
  the Unknown" (6878), the Simple objects of "Automated Demolition" (4771) and "Hearts
  To Grow" (6594), even bosses whose model has no auto attack. The stasis fields of
  "Stasis, Interrupted" (8855) stay credited by passing through: `StasisFieldsTest`.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.{MemoryStore, ObjectiveRules}
  alias BezgelorWorld.Zone.{Instance, PassThrough}

  describe "which units are passed through" do
    test "the objectives that say to move through their target" do
      # Stasis, Interrupted (both factions' rows), By Leaps and Bounds (short and full
      # text), the tutorial's Primal Manifestation, Protective Weaves, Out on a Whim.
      for objective_id <- [15_897, 15_898, 5076, 21_294, 21_307, 16_365, 7517],
          do: assert(ObjectiveRules.pass_through_text?(objective_id), "#{objective_id}")

      # Kneel before ... (9689), Bribe the Queue Supervisor (/makeitrain, 10640), Escort
      # Calidor as he explores (6878), Hop on Belle Walker (9898), Use ... to destroy
      # the Loftite Formation (4771), Kick Ball at Stormseeker Totem (6594), Collect
      # Bingberries using a Gravitic Destabilizer (2581: its berries are pass-through units by
      # the means rule below, not by this text).
      for objective_id <- [18_563, 21_529, 12_598, 18_895, 6603, 10_259, 3050],
          do: refute(ObjectiveRules.pass_through_text?(objective_id), "#{objective_id}")
    end

    test "only units such an objective names are pass-through units" do
      # Dominion Soldiers, Loftite Crystal, Primal Manifestation, Weave Knot, Whimfibers, and the
      # Ripe Bingberry that "Collect Bingberries using a Gravitic Destabilizer" (2581) reaches
      # (`ObjectiveRules.means_unit?/2`, issue #997).
      for creature_id <- [47_687, 47_688, 13_120, 73_500, 52_989, 20_791, 20_870, 20_875, 25_214],
          do: assert(ObjectiveRules.pass_through_unit?(creature_id), "#{creature_id}")

      # Inert units that are used otherwise: the Spectre of Despair and the Font of Shed
      # Tears (emotes, 9689), the Queue Supervisor (emote, 10640), Calidor Antevian
      # (escort, 6878), the Strange Panel (an escort's checklist, 6878), Belle Walker
      # (tour, 9898), Rogum (tour, 9087), the Loftite Formation (4771), the Stormseeker
      # Totem (6594), Laveka (a boss, 10598) and a Torine
      # Battlemaiden (killed for Primal Blades, 6952).
      for creature_id <- [
            65_411,
            65_412,
            75_922,
            32_509,
            32_742,
            69_712,
            53_147,
            17_581,
            30_742,
            65_997,
            32_523
          ] do
        assert ObjectiveRules.inert_scenery?(creature_id), "#{creature_id} is no longer inert"
        refute ObjectiveRules.pass_through_unit?(creature_id), "#{creature_id}"
      end
    end
  end

  describe "the column (Zone.PassThrough)" do
    # Player report 60: the third Primal Manifestation's spawn point and the walkway above it
    # (its direction marker, WorldLocation2 51698; the report was filed standing at -424.1).
    @spawn {508.63, -429.19, 293.9}
    @walkway -424.25

    test "the radius is the creature's hit radius and 2 m" do
      # Primal Manifestation: no model, scale 2; Loftite Crystal: model 1265 (1.0), scale 1.
      assert PassThrough.radius(73_500) == 4.0
      assert PassThrough.radius(13_120) == 3.0
      assert PassThrough.radius(52_989) == 3.5
    end

    test "running along the walkway through a manifestation counts; the old 4 and 5 unit spheres never saw it" do
      r = PassThrough.radius(73_500)
      # One update 2 m before it, the next 2 m past it, 1 m to the side, both on the walkway.
      from = {508.63 - 2.0, @walkway, 293.9 + 1.0}
      to = {508.63 + 2.0, @walkway, 293.9 + 1.0}
      assert PassThrough.crossed?(from, to, @spawn, r)

      assert BezgelorCore.AI.distance(from, @spawn) > 5.0 and
               BezgelorCore.AI.distance(to, @spawn) > 5.0
    end

    test "a jump over it counts, its highest point too" do
      r = PassThrough.radius(73_500)
      apex = {508.63, @walkway + 2.5, 293.9 + 1.0}
      assert PassThrough.crossed?(apex, apex, @spawn, r)

      assert PassThrough.crossed?(
               {505.0, @walkway + 1.0, 294.9},
               {512.0, @walkway + 1.0, 294.9},
               @spawn,
               r
             )
    end

    test "passing beside it, above or below its reach does not" do
      r = PassThrough.radius(73_500)
      # 4.5 m to the side.
      refute PassThrough.crossed?({500.0, @walkway, 298.4}, {516.0, @walkway, 298.4}, @spawn, r)
      # More than 8 m above or below the spawn point.
      refute PassThrough.crossed?({508.63, -420.0, 293.9}, {508.7, -420.0, 293.9}, @spawn, r)
      refute PassThrough.crossed?({508.63, -438.0, 293.9}, {508.7, -438.0, 293.9}, @spawn, r)
    end

    test "the day-one bot runs through a manifestation on the walkway, not at its spawn point" do
      # The quest's direction markers (WorldLocation2 51700 / 51699 / 51698) over each one.
      for {spawn, walkway} <- [
            {{464.81, -410.57, 280.38}, -405.47},
            {{482.72, -420.95, 296.0}, -416.27},
            {{508.63, -429.19, 293.9}, -424.25}
          ] do
        height =
          BezgelorWorld.DayOne.Knowledge.pass_through_height(3460, 73_500, spawn, %{id: 21_307})

        assert_in_delta height, walkway, 0.01
      end
    end

    test "a relocation across it counts only where it ends" do
      r = PassThrough.radius(73_500)
      refute PassThrough.crossed?({480.0, @walkway, 293.9}, {540.0, @walkway, 293.9}, @spawn, r)
      assert PassThrough.crossed?({480.0, @walkway, 293.9}, {509.0, @walkway, 293.9}, @spawn, r)
    end
  end

  describe "units taken by touch" do
    test "the crystal and the Golden Plushie are taken for everybody, the plushie only while credited" do
      assert PassThrough.taken_by_touch?(13_120)
      assert PassThrough.taken_by_touch?(68_341)

      refute PassThrough.taken_by_touch?(47_687),
             "a Dominion Soldier is passed through, not taken"

      refute PassThrough.gated?(13_120)
      assert PassThrough.gated?(68_341)
    end

    test "the purple crystals over Tremor Ridge are taken by touch, within 2 m" do
      assert PassThrough.taken_by_touch?(21_265)
      refute PassThrough.gated?(21_265)
      assert {:sphere, 2.0} = PassThrough.touch_trigger(21_265)
    end

    test "a Loftite Crystal gives its fragment, the other units nothing of their own" do
      assert PassThrough.gives(13_120) == 6998

      for creature_id <- [21_265, 68_341, 59_003, 47_687],
          do: assert(PassThrough.gives(creature_id) == nil)
    end

    test "the plushie's trigger is a sphere of its ring (1.0 m) and the player's own hit radius (1.0 m)" do
      assert {:sphere, 2.0} = PassThrough.touch_trigger(68_341)
      assert PassThrough.touch_only?(68_341)
      refute PassThrough.touch_only?(13_120), "the crystal is also used by its cast"
      assert PassThrough.touch_trigger(47_687) == nil
    end

    test "a unit spawned after the zone loaded is indexed, one with no touch trigger is not" do
      state = PassThrough.index_spawned(%{inert_units: []}, 7, 68_341, {1.0, 2.0, 3.0})
      assert [{{1.0, 2.0, 3.0}, {7, 68_341, {:sphere, _}}}] = state.inert_units

      assert PassThrough.index_spawned(state, 8, 47_687, {0.0, 0.0, 0.0}) == state
      assert PassThrough.index_spawned(%{}, 9, 68_341, {0.0, 0.0, 0.0}).inert_units != []
    end

    test "a unit taken is dropped from the index at once" do
      at = {1.0, 2.0, 3.0}

      state = %{
        inert_units: [{at, {1, 68_341, {:sphere, 2.0}}}, {at, {2, 68_341, {:sphere, 2.0}}}]
      }

      assert [{_, {2, _, _}}] = PassThrough.drop(state, 1).inert_units
      assert PassThrough.drop(%{}, 1).inert_units == []
    end

    test "restocking twice leaves one entry per standing unit, not one per unit ever spawned" do
      at = {1.0, 2.0, 3.0}
      alive = fn -> %{entity: %{}} end
      gone = fn -> %{entity: %{}, despawned: true} end

      # Unit 1 is taken (despawned), unit 2 stands: spawning unit 3 drops 1 and keeps 2.
      state = %{
        zone_creatures: %{creatures: %{1 => gone.(), 2 => alive.()}},
        inert_units: [{at, {2, 68_341, {:sphere, 2.0}}}, {at, {1, 68_341, {:sphere, 2.0}}}]
      }

      state = put_in(state.zone_creatures.creatures[3], alive.())
      state = PassThrough.index_spawned(state, 3, 68_341, at)
      assert Enum.map(state.inert_units, fn {_, {id, _, _}} -> id end) |> Enum.sort() == [2, 3]

      # Unit 2 leaves the zone altogether (nil), unit 3 is taken: only the new unit 4 remains.
      state =
        update_in(
          state.zone_creatures.creatures,
          &(&1 |> Map.delete(2) |> Map.put(3, gone.()) |> Map.put(4, alive.()))
        )

      state = PassThrough.index_spawned(state, 4, 68_341, at)
      assert Enum.map(state.inert_units, fn {_, {id, _, _}} -> id end) == [4]

      # Entries of other units (a quest's pass-through unit) are never pruned.
      other = {at, {99, 47_687, {2.0, 8.0}}}
      state = %{state | inert_units: [other | state.inert_units]}
      state = PassThrough.index_spawned(state, 4, 68_341, at)
      assert other in state.inert_units
    end
  end

  describe "walking past" do
    setup do
      id = 70_000 + System.unique_integer([:positive])
      MemoryStore.reset(id)
      on_exit(fn -> MemoryStore.reset(id) end)
      {:ok, id: id}
    end

    defp objectives(id, quest_id),
      do: (id |> MemoryStore.dump() |> get_in([:quests, quest_id]) || %{})[:objectives]

    defp walk_past(zone, id, far, spot) do
      guid =
        enter(zone, connection(), id: id, position: far, character: [level: 15], health: 1_000)

      collect_packets(200)
      Instance.player_moved(zone, guid, far, nil)
      Instance.player_moved(zone, guid, spot, nil)
      _ = Instance.info(zone)
      guid
    end

    # The Spectre of Despair (65411) in world 51 (creature_spawns.json).
    test "an emote target is not knelt before by walking past it", %{id: id} do
      MemoryStore.save_quest(id, %{
        id: 9689,
        state: 1,
        flags: 2,
        objectives: [0, 0, 0, 0],
        reset: nil
      })

      zone = start_zone(world_id: 51, instance_id: 800_000 + System.unique_integer([:positive]))

      walk_past(zone, id, {4140.0, -801.4, -2304.2}, {4187.5, -801.4, -2304.2})

      assert objectives(id, 9689) == [0, 0, 0, 0],
             "walking past the Spectre of Despair credited 'Kneel before'"
    end

    # Calidor Antevian (32509) in world 22.
    test "an escort is not escorted by walking past it", %{id: id} do
      MemoryStore.save_quest(id, %{
        id: 6878,
        state: 1,
        flags: 2,
        objectives: [0, 0, 0],
        reset: nil
      })

      zone = start_zone(world_id: 22, instance_id: 800_000 + System.unique_integer([:positive]))

      walk_past(zone, id, {-2880.0, -745.4, -2599.5}, {-2927.0, -745.4, -2599.5})

      assert objectives(id, 6878) == [0, 0, 0],
             "walking past Calidor credited 'Escort Calidor as he explores'"
    end
  end
end
