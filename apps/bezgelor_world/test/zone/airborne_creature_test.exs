defmodule BezgelorWorld.Zone.AirborneCreatureTest do
  @moduledoc """
  A creature thrown up an arc (`Creatures.forced_move/5` with `arc:`, Tremor's knock-up) goes nowhere of its own until it is
  down: a pet does not follow its owner nor run at its target, and one whose fight ended in the air runs home from where it
  landed. (That a fighting creature does not chase: `BezgelorWorld.Spell.TremorKnockUpTest`.) The clock is the test's.
  """
  use ExUnit.Case, async: false

  alias BezgelorCore.{AI, Entity}
  alias BezgelorWorld.Zone.{CreatureCombat, Creatures, Pets}

  @owner 0x2000_0001
  # Artillerybot (Exile): the summon spell and its Creature2.
  @artillerybot_summon 42_814
  @artillerybot 59_846
  @arc %{ms: 500, height: 2.0}

  setup do
    entity = %Entity{
      guid: @owner,
      type: :player,
      position: {100.0, 0.0, 100.0},
      rotation: {0.0, 0.0, 0.0},
      level: 20
    }

    state = %{
      zone_creatures: Creatures.new(1),
      creature_casters: %{},
      entities: %{@owner => entity},
      player_info: %{@owner => %{connection: self(), character: %{faction_id: 166}, pets: %{}}}
    }

    {:ok, state: state, now: System.monotonic_time(:millisecond)}
  end

  defp with_pet(state) do
    state =
      Pets.summon(state, @owner, %{
        effect: %{dataBits00: @artillerybot, durationTime: 0},
        spell4_id: @artillerybot_summon,
        cast_root: 1
      })

    [guid] = Map.keys(state.player_info[@owner].pets)
    {state, guid}
  end

  defp with_foe(state, {x, y, z}) do
    spawn_def = %{
      creature_id: 2,
      position: [x, y, z],
      entity_type: 0,
      faction1: 281,
      faction2: 281,
      stat_overrides: [%{stat_id: 10, value: 20.0}]
    }

    {{:ok, guid}, zone_creatures} = Creatures.spawn_dynamic(state.zone_creatures, spawn_def)
    {%{state | zone_creatures: zone_creatures}, guid}
  end

  defp throw_up(state, guid, now) do
    {x, y, z} = state.zone_creatures.creatures[guid].entity.position
    landing = {x + 0.1, y, z}

    {update_in(state.zone_creatures, &Creatures.forced_move(&1, guid, landing, now, arc: @arc)),
     landing}
  end

  defp move_owner(state, position), do: put_in(state.entities[@owner].position, position)
  defp creature(state, guid), do: state.zone_creatures.creatures[guid]

  defp pets_at(state, now), do: state |> Pets.tick(now) |> elem(0)

  test "a pet in the air does not follow its owner, and does once it is down", %{
    state: state,
    now: now
  } do
    {state, pet} = with_pet(state)
    {state, landing} = throw_up(state, pet, now)

    # (15 m off it walks after its owner, 80 m off it is placed beside it)
    for far <- [115.0, 180.0] do
      state = state |> move_owner({far, 0.0, 100.0}) |> pets_at(now + 250)
      c = creature(state, pet)

      assert c[:move] == nil and c.entity.position == landing,
             "the pet left the air for its owner"

      c = state |> pets_at(now + 600) |> creature(pet)
      assert c[:move] != nil or c.entity.position != landing, "the pet stayed behind"
      refute Map.has_key?(c, :airborne_until)
    end
  end

  test "a pet in the air does not run at its target, and does once it is down", %{
    state: state,
    now: now
  } do
    {state, pet} = with_pet(state)
    {state, landing} = throw_up(state, pet, now)
    owner = state.entities[@owner].position
    target = %{guid: 7, position: {160.0, 0.0, 100.0}, hit_radius: 0.5}

    {c, casts} = CreatureCombat.pet_tick(creature(state, pet), owner, target, now + 250)
    assert casts == []

    assert c[:move] == nil and c.entity.position == landing,
           "the pet ran at its target in the air"

    {c, _casts} = CreatureCombat.pet_tick(c, owner, target, now + 600)
    assert c[:move] != nil
  end

  test "a creature whose fight ends in the air comes down before it runs home", %{
    state: state,
    now: now
  } do
    {state, foe} = with_foe(state, {100.0, 0.0, 60.0})
    home = {100.0, 0.0, 40.0}

    state =
      update_in(
        state.zone_creatures.creatures[foe],
        &(&1
          |> Map.put(:leash_position, home)
          |> Map.update!(:ai, fn ai -> AI.enter_combat(ai, @owner) end))
      )

    {state, landing} = throw_up(state, foe, now)

    # (nobody left to fight)
    {c, _} = CreatureCombat.tick(creature(state, foe), %{}, now + 100)
    assert c.ai.state == :evade
    assert c[:move] == nil, "it ran home through the air"

    {c, _} = CreatureCombat.tick(c, %{}, now + 300)

    assert {c.ai.state, c[:move], c.entity.position} == {:evade, nil, landing},
           "it went home in the air"

    {c, _} = CreatureCombat.tick(c, %{}, now + 600)
    assert %{to: ^home, arrives_at: arrives_at} = c.move
    refute Map.has_key?(c, :airborne_until)

    {c, _} = CreatureCombat.tick(c, %{}, arrives_at + 1)
    assert {c.ai.state, c.entity.position} == {:idle, home}
  end
end
