defmodule BezgelorWorld.Script.StormtalonRetailTest do
  use ExUnit.Case, async: true

  @moduletag :no_client_data

  alias BezgelorCore.{AI, Entity}
  alias BezgelorWorld.Script.{Context, EncounterSpec}
  alias BezgelorWorld.Scripts.StormtalonsLair.Stormtalon
  alias BezgelorWorld.Zone.Creatures

  @autos [39_579, 39_580]
  @center {60.208538, -11.479619, 257.313171}

  defp pull() do
    difficulty = 0

    args =
      EncounterSpec.parse_encounter(%{
        difficulty: if(difficulty == 0, do: "normal", else: "veteran"),
        events: false,
        auto_attack: @autos,
        tuning: %{normal: %{damage_scale: 0.08}},
        abilities: [
          %{spell4_id: 40_647, target: :random_player},
          %{spell4_id: 39_613, target: :self}
        ]
      })

    tank = %Entity{guid: 11, type: :player, position: @center, health: 100, max_health: 100}
    pet = %{tank | guid: 12, type: :creature}
    boss = %{tank | guid: 37, type: :creature, creature_id: 17_163}
    creature = %{entity: boss, ai: %AI{state: :combat, target_guid: 11, threat_table: %{11 => 1}}}

    ctx = %Context{
      args: args,
      owner: 37,
      now: -1_000,
      world_id: 382,
      zone: {382, 1},
      z: %{
        zone_data: %{instance: %{difficulty: difficulty}},
        zone_creatures: %Creatures{creatures: %{37 => creature}},
        entities: %{11 => tank, 12 => pet},
        player_info: %{11 => %{}}
      }
    }

    {_, s} = Stormtalon.on_load(ctx)
    {_, s} = Stormtalon.on_enter_combat(11, %{ctx | state: s})
    %{ctx | state: s}
  end

  test "Normal Charge adds to client damage and ignores stale simulator tuning" do
    ctx = pull()

    ctx =
      Enum.reduce(1..5, ctx, fn n, ctx ->
        {[{:set_damage_scale, :self, scale} | casts], s} =
          Stormtalon.on_spell_hit(39_613, [37], ctx)

        assert_in_delta scale, 1 + 0.05 * n, 1.0e-9
        assert casts == if(n == 5, do: [{:cast, :self, 39_825, 11}], else: [])
        %{ctx | state: s}
      end)

    assert {[{:set_damage_scale, :self, 1.0}], %{stacks: 0}} =
             Stormtalon.on_cast_completed(39_825, [], ctx)

    {actions, s} = Stormtalon.on_evade(ctx)
    assert {:set_damage_scale, :self, 1.0} in actions
    assert s.stacks == 0
  end
end
