defmodule BezgelorWorld.Combat.DamageOverTimeAggroTest do
  @moduledoc """
  Damage over time starts the fight as it lands, not with its first tick: an ability that does nothing else (Pyrokinetic
  Flame, Ignite, Ruin) left the creature idle for a second.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorWorld.Spell.Auras
  alias BezgelorWorld.Zone.{Creatures, Instance}

  @pos {1000.0, 10.0, 1000.0}
  @health 1_000_000_000
  @esper 3
  @stalker 5
  @spellslinger 7

  # {ability, class, its Spell4, the Spell4 of the damage over time}
  @abilities [
    {"Pyrokinetic Flame", @esper, 36_821, 43_973},
    {"Ignite", @spellslinger, 34_756, 34_754},
    {"Ruin", @stalker, 38_841, 38_841}
  ]

  setup do
    {zone, world_id} = start_zone()
    {:ok, zone: zone, world_id: world_id}
  end

  defp enter(ctx, id, class),
    do:
      enter_player(ctx.zone, id,
        class: class,
        position: @pos,
        level: 50,
        health: 100_000_000,
        report: false
      )

  # It starts no fight by itself (passive, a script's flag).
  defp idle_creature(ctx, flags \\ %{passive: true}) do
    npc = spawn_creature(ctx.world_id, ahead(@pos, 0.0, 5.0), level: 50, health: @health)
    :ok = Instance.update_creature(ctx.zone, npc, &Map.put(&1, :script_flags, flags))
    npc
  end

  # The creature as it is when the aura is first seen on it.
  defp with_aura(ctx, npc, spell4_id) do
    eventually(
      fn ->
        c = creature(ctx.zone, npc)
        if Enum.any?(Map.get(c, :auras, %{}), fn {_, a} -> a.spell4_id == spell4_id end), do: c
      end,
      5_000,
      "#{spell4_id} did not land"
    )
  end

  for {name, class, spell4_id, dot} <- @abilities do
    test "#{name} starts the fight before its first tick", ctx do
      caster = enter(ctx, 1, unquote(class))
      npc = idle_creature(ctx)
      cast(ctx.zone, caster, {:spell4, unquote(spell4_id)}, npc)

      c = with_aura(ctx, npc, unquote(dot))
      assert c.ai.state == :combat
      assert c.ai.target_guid == caster
      assert is_map_key(c.ai.threat_table, caster)
    end
  end

  describe "the rule, on a creature's state" do
    setup ctx do
      npc = idle_creature(ctx, %{})

      {:ok,
       npc: npc,
       creatures: zone_state(ctx.zone).zone_creatures,
       now: System.monotonic_time(:millisecond)}
    end

    defp aura(extra) do
      Map.merge(
        %{
          effect_unique_id: 900_001,
          effect_id: 100_978,
          spell4_id: 43_973,
          type: 8,
          cc_state: nil,
          caster_guid: 77,
          duration: 6_000,
          periodic: %{effect: %{}, tick_ms: 1_000}
        },
        extra
      )
    end

    defp after_aura(ctx, extra, living? \\ &(&1 == 77)),
      do:
        Creatures.apply_aura(ctx.creatures, ctx.npc, aura(extra), ctx.now, living?).creatures[
          ctx.npc
        ]

    test "damage over time, and the one that heals its caster, start the fight at full health",
         ctx do
      for type <- [8, 5] do
        c = after_aura(ctx, %{type: type})
        assert {c.ai.state, c.ai.target_guid, c.entity.health} == {:combat, 77, @health}
      end
    end

    test "other lasting effects do not, nor damage of who is no living player here", ctx do
      heal = after_aura(ctx, %{type: 10, periodic: %{kind: :heal, tick_ms: 1_000}})
      buff = after_aura(ctx, %{type: 1, periodic: nil})
      other = after_aura(ctx, %{}, fn _ -> false end)

      for c <- [heal, buff, other] do
        assert map_size(c.auras) == 1
        refute c.ai.state == :combat
      end
    end

    test "nor on a creature that takes no damage", ctx do
      creatures =
        Creatures.update(
          ctx.creatures,
          ctx.npc,
          &Map.put(&1, :script_flags, %{invulnerable: true})
        )

      refute after_aura(%{ctx | creatures: creatures}, %{}).ai.state == :combat
    end

    test "in a fight who burned it joins the list below the others", ctx do
      creatures = Creatures.enter_combat(ctx.creatures, ctx.npc, 78, ctx.now)
      creatures = Creatures.update(creatures, ctx.npc, &put_in(&1.ai.threat_table[78], 500))
      c = after_aura(%{ctx | creatures: creatures}, %{})
      assert c.ai.target_guid == 78
      assert %{77 => low, 78 => 500} = c.ai.threat_table
      assert low < 500
    end
  end

  test "a creature that died before its burn ticks is not in a fight again", ctx do
    caster = enter(ctx, 1, @esper)
    npc = idle_creature(ctx)
    {:ok, :killed, _} = Instance.damage_creature(ctx.zone, npc, caster, 2 * @health)
    dead = zone_state(ctx.zone).zone_creatures
    now = System.monotonic_time(:millisecond)

    c =
      Creatures.apply_aura(dead, npc, aura(%{caster_guid: caster}), now, fn _ -> true end).creatures[
        npc
      ]

    assert c.ai.state == :dead
    assert Auras.new() == Map.get(c, :auras, %{})
  end
end
