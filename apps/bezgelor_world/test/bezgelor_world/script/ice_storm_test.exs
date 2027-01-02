defmodule BezgelorWorld.Script.IceStormTest do
  @moduledoc """
  Ice Storm (Spell4 44449) as the Siege of Tempest Refuge throws it: a unit on a player's spot that casts it at itself. It
  strikes six times, 1 to 6 s after its cast began, and the unit must stay for all of them.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Store
  alias BezgelorWorld.Script.{EncounterSpec, Registry}
  alias BezgelorWorld.Spell.CastMethod
  alias BezgelorWorld.Test.SpellPacketDecode

  defmodule Spawner do
    @moduledoc false
    use BezgelorWorld.Script

    @impl true
    def on_signal(:spawn, {creature_id, position}, _ctx),
      do: [{:spawn, creature_id, position, tag: :boss, level: 50, faction: 691}]

    def on_signal(_name, _data, _ctx), do: :ok
  end

  @ice_storm 44_449
  @thrower 56_572
  @spot {12.0, 0.0, 0.0}
  @health 100_000_000

  for {creature_id, name, difficulty} <- [
        {21_555, "Elementalist Frostleaf", 0},
        {51_588, "Elementalist Frostleaf (veteran)", 1},
        {22_174, "Bloodshaman Vakaza", 0}
      ] do
    test "#{name} (#{creature_id}): it strikes six times who stays in the circle, then its unit goes" do
      creature_id = unquote(creature_id)
      zone = fight(creature_id, unquote(difficulty))
      player = enter(zone, connection(), position: @spot, luck: false)
      :ok = Instance.update_entity(zone, player, &%{&1 | health: @health, max_health: @health})
      Instance.scripts(zone, {:signal_maps, :spawn, {creature_id, {0.0, 0.0, 0.0}}})

      boss =
        eventually(
          fn ->
            Enum.find_value(
              creatures_of(zone, creature_id, {0.0, 0.0, 0.0}, 5.0),
              & &1.entity.guid
            )
          end,
          3_000
        )

      # (in the fight: a player on nobody's threat list is not aimed at)
      {:ok, :damaged, _} = damage(zone, boss, player, 1)

      start = await_spell_start(@ice_storm, 6_000)
      assert [_] = creatures_of(zone, @thrower, @spot, 1.0)
      Process.sleep(6_400)
      # (all the zone had sent by then, however far the test's connection was behind)
      packets = [{:server_spell_start, start} | packets_so_far(zone, player)]

      hits =
        for {_unit, ^player, @ice_storm, amount} <- SpellPacketDecode.go_hits(packets),
            amount > 0,
            do: amount

      assert length(hits) == 6,
             "#{length(hits)} hits of 6: #{inspect(hits)}, errors #{inspect(script_errors(zone), limit: 3)}"

      assert eventually(fn -> creatures_of(zone, @thrower, @spot, 1.0) == [] end, 2_000),
             "its unit is still there"
    end
  end

  test "the client draws its circle until the last hit" do
    {:ok, spell4} = Store.get(:spells, @ice_storm)
    steps = for step <- CastMethod.schedule(spell4, 0).steps, do: step.at
    assert steps == [1_000, 2_000, 3_000, 4_000, 5_000, 6_000]

    # No end time and drawn by the time since the cast began (no 0x2000): for the cast's whole length.
    assert [%{telegraphTimeStartMs: 0, telegraphTimeEndMs: 0} = circle] =
             Store.get_spell4_telegraphs(@ice_storm)

    assert Bitwise.band(circle.telegraphDamageFlags, 0x2000) == 0
    assert CastMethod.duration(spell4) == List.last(steps)
  end

  # The boss's own entry of the document, cut down to Ice Storm.
  defp fight(creature_id, difficulty) do
    {module, args} =
      Registry.lookup(:creature, creature_id)
      |> Enum.find(fn {_, a} -> is_map(a) and Map.has_key?(a, :abilities) end)

    spec = EncounterSpec.for_run(args, if(difficulty == 1, do: "veteran", else: "normal"))
    assert [ability] = Enum.filter(spec.abilities, &(&1.spell4_id == @ice_storm))
    ability = %{ability | index: 0, first_ms: 1_000, every_ms: 60_000, jitter_ms: 0}

    start_zone(
      instance: %{kind: :adventure, owner: nil, difficulty: difficulty, defeated: []},
      scripts: [
        {:map, :all, Spawner, nil},
        {:creature, [creature_id], module,
         %{spec | abilities: [ability], auto_attack: false, stationary: true}}
      ]
    )
  end
end
