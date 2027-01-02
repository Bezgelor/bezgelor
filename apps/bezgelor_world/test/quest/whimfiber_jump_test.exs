defmodule BezgelorWorld.Quest.WhimfiberJumpTest do
  @moduledoc """
  GitHub #1231 (report 1634), "Out on a Whim" (5183, Galeras): the Flying Whimfibers a player jumps through gave no
  jump boost, and most of them fly 5 to 15 m above the ground.

  The quest's own boost is Spell4 28651 "Q5183 - Jump boost" (JumpHeight x3, MoveSpeedMultiplier x1.4,
  SlowFallMultiplier x2 for 15 s). Each fiber (Creature2 20791, 20870, 20875; TargetGroup 7618 of QuestObjective
  7517) is an on-foot speed pad of it, with the column it is collected in as its trigger
  (docs/design/designed-values.md, "Speed pads").
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.{MemoryStore, QuestLog}
  alias BezgelorWorld.Zone.{PassThrough, SpeedPads}

  # Galeras is in world 51 (Alizar): its zone loads thousands of spawns.
  @moduletag timeout: 240_000

  @world 51
  @quest 5183
  @fibers [20_791, 20_870, 20_875]
  # Two fibers near the East Gate, where report 1634 was made.
  @first {4393.805, -819.4652, -2179.904}
  @second {4416.674, -820.3246, -2184.416}
  @boost 28_651
  # UnitProperty2 JumpHeight; a player's base is 2.5.
  @jump_height 129

  setup do
    id = 76_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    {:ok, id: id}
  end

  test "each Whimfiber is an on-foot pad of the quest's jump boost, where it is collected" do
    for creature <- @fibers do
      assert %{spell4_id: @boost, on_foot: true} = SpeedPads.record(creature)
      assert SpeedPads.radius(creature) == PassThrough.radius(creature)
      assert SpeedPads.height(creature) == PassThrough.height()
    end

    # Every other pad keeps its sphere.
    assert SpeedPads.height(13_120) == nil
  end

  describe "in Galeras" do
    setup do
      {:ok,
       zone:
         start_zone(world_id: @world, instance_id: 850_000 + System.unique_integer([:positive]))}
    end

    test "a Whimfiber that counts gives the boost, and the next one renews it", %{
      id: id,
      zone: zone
    } do
      accept(id)
      {x, y, z} = fiber(zone, @first)
      # Under it, near the edge of its reach: it counts there, 7 m below.
      guid = enter_at(zone, id, {x - 6.0, y - 7.0, z})
      Instance.player_moved(zone, guid, {x + 6.0, y - 7.0, z}, nil)

      assert eventually(fn -> count(id) == 1 end, 5_000), "the fiber did not count"

      assert eventually(fn -> has?(zone, guid) end, 4_000),
             "no jump boost: #{inspect(auras(zone, guid))}"

      assert_in_delta property_values(collect_packets(300))[@jump_height], 2.5 * 3.0, 0.01

      # The next one is taken with the boost on: it does not add up.
      {x, y, z} = fiber(zone, @second)
      Instance.player_moved(zone, guid, {x - 6.0, y, z}, nil)
      Instance.player_moved(zone, guid, {x + 6.0, y, z}, nil)
      assert eventually(fn -> count(id) == 2 end, 5_000), "the second fiber did not count"
      # (one aura for each of the spell's three effects)
      effects = for a <- auras(zone, guid), a.spell4_id == @boost, do: a.effect_id
      assert Enum.sort(effects) == [49_446, 49_448, 49_450]
      value = property_values(collect_packets(300))[@jump_height] || 7.5
      assert_in_delta value, 2.5 * 3.0, 0.01
    end

    test "who has completed the quest gets it too, and again from the same fiber", %{
      id: id,
      zone: zone
    } do
      save(id, QuestLog.state(:completed), [8, 0, 0, 0])
      {x, y, z} = fiber(zone, @first)
      guid = enter_at(zone, id, {x - 6.0, y, z})
      Instance.player_moved(zone, guid, {x + 6.0, y, z}, nil)

      assert eventually(fn -> has?(zone, guid) end, 4_000),
             "no jump boost after the quest: #{inspect(auras(zone, guid))}"

      # It wears off after its 15 s, and the same fiber gives it again.
      assert eventually(fn -> not has?(zone, guid) end, 20_000), "the boost did not end"
      Instance.player_moved(zone, guid, {x - 6.0, y, z}, nil)
      assert eventually(fn -> has?(zone, guid) end, 4_000), "the same fiber gave it only once"
      assert count(id) == 8
    end

    test "beside a Whimfiber, out of its reach, there is no boost", %{id: id, zone: zone} do
      accept(id)
      {x, y, z} = fiber(zone, @first)
      guid = enter_at(zone, id, {x - 6.0, y, z + 4.0})
      Instance.player_moved(zone, guid, {x + 6.0, y, z + 4.0}, nil)
      # (the zone has handled the move once it answers)
      _ = Instance.info(zone)
      refute has?(zone, guid)
      assert count(id) == 0

      # The same player gets it when the way leads through.
      Instance.player_moved(zone, guid, {x, y, z}, nil)
      assert eventually(fn -> has?(zone, guid) end, 4_000)
    end
  end

  # -- helpers --------------------------------------------------------------------------------

  defp fiber(zone, at) do
    assert [%{entity: %{position: position, creature_id: creature}} | _] =
             zone |> Instance.creatures_in_range(at, 1.0, true) |> Enum.filter(&fiber?/1)

    assert creature in @fibers
    position
  end

  defp fiber?(%{entity: %{creature_id: creature}}), do: creature in @fibers

  defp enter_at(zone, id, position),
    do: enter(zone, connection(), id: id, position: position, character: [level: 15])

  defp accept(id), do: save(id, QuestLog.state(:accepted), [0, 0, 0, 0])

  defp save(id, state, objectives),
    do:
      MemoryStore.save_quest(id, %{
        id: @quest,
        state: state,
        flags: 2,
        objectives: objectives,
        reset: nil
      })

  defp count(id) do
    case Enum.find(MemoryStore.load(id), &(&1.id == @quest)) do
      %{objectives: [n | _]} -> n
      _ -> nil
    end
  end

  defp auras(zone, guid), do: Instance.spell_state(zone, guid)[:auras] || []
  defp has?(zone, guid), do: Enum.any?(auras(zone, guid), &(&1.spell4_id == @boost))

  # The last value sent for each property: unit uint32, count 8 bits, then property 8 bits,
  # base float32, value float32. (The boost changes three: each goes out in its own packet.)
  defp property_values(packets) do
    for {:server_entity_properties_update,
         <<_unit::little-32, 1, property, _base::little-float-32, value::little-float-32,
           _::binary>>} <- packets,
        into: %{},
        do: {property, value}
  end
end
