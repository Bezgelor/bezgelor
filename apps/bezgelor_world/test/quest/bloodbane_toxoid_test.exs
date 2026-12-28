defmodule BezgelorWorld.Quest.BloodbaneToxoidTest do
  use BezgelorDb.DataCase

  import BezgelorWorld.ScriptCase, only: [enter: 3, start_zone: 0]

  alias BezgelorWorld.CreatureViewers
  alias BezgelorWorld.Quest.{MemoryStore, QuestLog}
  alias BezgelorWorld.Test.SpellPacketDecode, as: Decode
  alias BezgelorWorld.Zone.Instance

  @quest 6624
  @toxoid 34_435
  @draken 31_820

  test "the Toxoid credits the injection without hiding the Draken before the poison kills it" do
    id = 970_000 + System.unique_integer([:positive])
    zone = start_zone()
    on_exit(fn -> MemoryStore.reset(id) end)

    MemoryStore.save_quest(id, %{
      id: @quest,
      state: QuestLog.state(:accepted),
      objectives: [5, 0]
    })

    player = enter(zone, self(), id: id, character: [level: 8])
    {:ok, target} = Instance.spawn_creature(zone, 1, {3.0, 0.0, 0.0})

    :ok =
      Instance.update_creature(zone, target, fn creature ->
        # Use the Draken's level (Creature2 31820) for armor, not the generic spawn's.
        # Against 1,000 HP all eight ticks are needed even at the highest roll.
        entity = %{
          creature.entity
          | creature_id: @draken,
            level: 8,
            health: 1_000,
            max_health: 1_000
        }

        entity = Map.put(entity, :properties, %{33 => 0.0, 101 => 0.0, 58 => 0.0, 164 => 0.0})

        creature
        |> Map.put(:entity, entity)
        |> Map.put(:spawn_def, %{faction1: 1249, faction2: 1249, entity_type: 0})
      end)

    CreatureViewers.add(target, self())

    Instance.cast_objective_ability(zone, player, %{
      spell4_id: @toxoid,
      target_id: target,
      client_cast_id: 1
    })

    assert_receive {:"$gen_cast", {:send_packet, :server_spell_go, go}}, 3_000
    assert [%{unit_id: ^target, effects: [%{spell4_effect_id: 68_061}]}] = Decode.go(go).targets
    assert_receive {:"$gen_cast", {:send_packet, :server_quest_objective_update, _}}, 1_000
    _ = Instance.info(zone)
    assert %{objectives: [5, 1]} = Enum.find(MemoryStore.load(id), &(&1.id == @quest))

    refute_received {:"$gen_cast",
                     {:send_packet, :server_entity_destroy, <<^target::little-32, _::bits>>}}

    assert self() in CreatureViewers.viewers(target)

    # A real death, not just a per-player removal. The poison runs through the ordinary damage path.
    assert_receive {:"$gen_cast",
                    {:send_packet, :server_entity_death_state, <<^target::little-32, _::bits>>}},
                   7_000

    assert %{objectives: [5, 1]} = Enum.find(MemoryStore.load(id), &(&1.id == @quest))
  end
end
