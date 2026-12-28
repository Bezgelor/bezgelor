defmodule BezgelorWorld.Spell.CastExecutedTest do
  @moduledoc """
  A cast counts once for the procs that count casts (`Spell.Procs` triggers 4 and 6), whatever its pulses
  and phases. `{:spell_success, ...}` comes with each execution: the Warrior's Menacing Strike (61053) has
  three phases (SpellPhase, at 0, 300 and 533 ms), so its 30% chance to reset Rive (row 230417) was rolled
  three times a press, about 66%; the Medic's Discharge (58832) has three pulses, so a tier 4 Annihilation
  lost 3 s of its cooldown for one Discharge, where the tooltip says "Each cast of Discharge, Collider, and
  Atomize" and 1 s.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorProtocol.Packets.World.ClientRequestActionSetChanges
  alias BezgelorWorld.Spell.{Caster, PlayerProperties}
  alias BezgelorWorld.Zone.Instance

  @menacing_strike 61_053
  @discharge_rank 58_832

  describe "the caster" do
    defp fighter(class) do
      %{
        guid: 0x2000_0001,
        type: :player,
        entity_type: 20,
        position: {100.0, 0.0, 100.0},
        rotation: {0.0, 0.0, 0.0},
        hit_radius: 1.0,
        faction: 166,
        level: 50,
        health: 10_000,
        max_health: 10_000,
        shield: 0,
        max_shield: 0,
        properties: PlayerProperties.base(class, 50),
        alive?: true,
        class: class,
        vitals: %{15 => 1_000.0},
        abilities: [],
        action_set: [],
        auras: []
      }
    end

    defp world do
      %{
        units_near: fn _position, _radius -> [] end,
        unit: fn _guid -> nil end,
        random: fn _low, high -> high end,
        effect_id: fn -> System.unique_integer([:positive]) end
      }
    end

    defp run(_caster, [], _unit), do: []

    defp run(caster, [{:schedule, delay, id} = action | rest], unit) do
      {caster, more} = Caster.execute(caster, id, unit, delay, world())
      [action | run(caster, rest ++ more, unit)]
    end

    defp run(caster, [action | rest], unit), do: [action | run(caster, rest, unit)]

    for {name, spell, class} <- [
          {"Menacing Strike's three phases", @menacing_strike, 1},
          {"Discharge's three pulses", @discharge_rank, 4}
        ] do
      test "#{name} are one cast" do
        spell = unquote(spell)
        unit = fighter(unquote(class))

        {caster, actions} =
          Caster.cast(Caster.new(), %{spell4_id: spell, user_initiated: false}, unit, 0)

        actions = run(caster, actions, unit)

        assert length(for {:spell_success, ^spell, _} <- actions, do: :ok) == 3
        assert length(for {:cast_executed, ^spell} <- actions, do: :ok) == 1
      end
    end
  end

  describe "in a zone" do
    @pos {1000.0, 10.0, 1000.0}
    @medic_start 52_081
    @discharge 38_201
    @annihilation 27_080
    @annihilation_t4 60_022

    setup do
      Application.put_env(:bezgelor_world, :ability_store, :memory)
      Application.put_env(:bezgelor_world, :innate_passives, true)
      on_exit(fn -> Application.put_env(:bezgelor_world, :innate_passives, false) end)
      {zone, world_id} = start_zone()
      {:ok, zone: zone, world_id: world_id}
    end

    defp caster_of(zone, player), do: zone_state(zone).player_info[player].caster

    test "one Discharge takes one second off a tier 4 Annihilation's cooldown", %{
      zone: zone,
      world_id: world_id
    } do
      BezgelorWorld.Ability.Persistence.reset(2_687)
      player = enter_player(zone, 2_687, class: 4, level: 50, position: @pos, health: 1_000_000)
      creature = spawn_creature(world_id, ahead(@pos, 0.0, 4.0), health: 50_000_000, level: 50)

      eventually(fn ->
        zone_state(zone).player_info[player]
        |> Map.get(:auras, %{})
        |> Map.values()
        |> Enum.any?(&(&1.spell4_id == @medic_start))
      end)

      Instance.spec_request(
        zone,
        player,
        {:changes,
         %ClientRequestActionSetChanges{
           actions: [@annihilation, @discharge],
           action_set_index: 0,
           action_tiers: [],
           amps: []
         }}
      )

      ready_at = System.monotonic_time(:millisecond) + 60_000
      {world, instance} = zone

      :sys.replace_state(Instance.via_tuple(world, instance), fn state ->
        spec = state.player_info[player].spec
        state = put_in(state.player_info[player].spec.sets[spec.active].tiers[@annihilation], 5)
        put_in(state.player_info[player].caster.cooldowns[@annihilation_t4], ready_at)
      end)

      Instance.set_target(zone, player, creature)
      cast(zone, player, @discharge, creature, 1)

      eventually(fn -> caster_of(zone, player).cooldowns[@annihilation_t4] != ready_at end)
      eventually(fn -> map_size(caster_of(zone, player).pending) == 0 end)

      assert caster_of(zone, player).cooldowns[@annihilation_t4] == ready_at - 1_000
    end
  end
end
