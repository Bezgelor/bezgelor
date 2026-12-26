defmodule BezgelorWorld.Combat.BruiserbotBlitzTest do
  @moduledoc """
  The Bruiser Bot's Blitz against its tooltip (text 281281): it interrupts the target and the foes round
  it, the bot leaps to the target, hits up to 5 foes and taunts them, and they attack the bot meanwhile.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorWorld.Spell.{DamageCalculator, Unit}
  alias BezgelorWorld.Zone.{Creatures, Instance}

  @pos {1000.0, 10.0, 1000.0}
  @bruiserbot 27_082
  @taunt 13
  @health 100_000_000
  # A Creature2 of difficulty 6 (a dungeon boss): Blade-Wind the Invoker.
  @boss 17_160

  setup do
    {zone, world_id} = start_zone()

    engineer =
      enter_player(zone, 1, class: 2, position: @pos, level: 50, health: @health, report: false)

    %{zone: zone, world_id: world_id, engineer: engineer}
  end

  defp foe(world_id, position, opts \\ []),
    do:
      spawn_creature(world_id, position, Keyword.merge([level: 50, health: 1_000_000_000], opts))

  defp summon(zone, engineer) do
    cast(zone, engineer, @bruiserbot, engineer)

    eventually(fn ->
      case Map.keys(zone_state(zone).player_info[engineer][:pets] || %{}) do
        [bot] -> bot
        _ -> nil
      end
    end)
  end

  defp blitz(zone, engineer, target) do
    Instance.set_target(zone, engineer, target)
    # The bot's button is Blitz while it is out; past the summon's 1 s cooldown.
    Process.sleep(1200)
    cast(zone, engineer, @bruiserbot, target, 2)
  end

  defp taunt(zone, guid, caster) do
    c = creature(zone, guid)

    c &&
      Enum.find(
        Map.values(Map.get(c, :auras, %{})),
        &(&1[:cc_state] == @taunt and &1.caster_guid == caster)
      )
  end

  defp target(zone, guid), do: creature(zone, guid).ai.target_guid

  defp flat({x, _, z}, {a, _, b}), do: :math.sqrt((x - a) ** 2 + (z - b) ** 2)

  test "the bot leaps to the target and taunts the foes round it, which attack the bot and then the Engineer",
       %{zone: zone, world_id: world_id, engineer: engineer} do
    at = ahead(@pos, 0.0, 15.0)
    npc = foe(world_id, at)
    near = foe(world_id, ahead(@pos, 0.0, 18.0))
    far = foe(world_id, ahead(@pos, 0.0, 24.0))
    bot = summon(zone, engineer)

    assert creature(zone, bot).entity.max_health == zone_state(zone).entities[engineer].max_health,
           "the bot does not have its owner's maximum health"

    blitz(zone, engineer, npc)

    eventually(fn -> taunt(zone, npc, bot) end, 5_000, "Blitz's target is not taunted by the bot")

    eventually(
      fn -> taunt(zone, near, bot) end,
      5_000,
      "a foe within 5 m is not taunted by the bot"
    )

    refute taunt(zone, far, bot), "a foe 9 m from the target is taunted"

    assert flat(creature(zone, bot).entity.position, at) < 3.0,
           "the bot did not leap to the target"

    eventually(
      fn -> target(zone, npc) == bot and target(zone, near) == bot end,
      5_000,
      "the taunted foes do not attack the bot"
    )

    eventually(
      fn -> creature(zone, npc).entity.health < 1_000_000_000 end,
      5_000,
      "Blitz did no damage"
    )

    eventually(
      fn -> creature(zone, bot).entity.health < creature(zone, bot).entity.max_health end,
      5_000,
      "the foes held by the bot never hurt it"
    )

    Process.sleep(4200)
    refute taunt(zone, npc, bot), "the Taunt outlasts its 4 s"

    eventually(
      fn -> target(zone, npc) == engineer end,
      5_000,
      "after the Taunt the foe does not go back to the Engineer, its highest threat"
    )

    refute Map.has_key?(creature(zone, npc).ai.threat_table, bot), "the bot is on a threat list"
  end

  test "Blitz costs the bot one leap and one hit", %{
    zone: zone,
    world_id: world_id,
    engineer: engineer
  } do
    npc = foe(world_id, ahead(@pos, 0.0, 15.0))
    bot = summon(zone, engineer)
    blitz(zone, engineer, npc)
    assert %{stacks: 1} = eventually(fn -> taunt(zone, npc, bot) end)
    # Each application is one more entry of the diminishing returns.
    assert [[_once]] = Map.values(creature(zone, npc).cc_dr),
           "one Blitz taunted the foe more than once"
  end

  test "with another foe nearer than the target, Blitz interrupts the target and the bot leaps once and to it", %{
    zone: zone,
    world_id: world_id,
    engineer: engineer
  } do
    nearer = foe(world_id, ahead(@pos, 0.0, 6.0), interrupt_armor: 1)
    npc = foe(world_id, ahead(@pos, 0.0, 15.0), interrupt_armor: 1)
    bot = summon(zone, engineer)
    blitz(zone, engineer, npc)
    eventually(fn -> taunt(zone, npc, bot) end)
    Process.sleep(300)

    assert [[_once]] = Map.values(creature(zone, npc).cc_dr),
           "one Blitz taunted the foe more than once"

    refute taunt(zone, nearer, bot), "the bot taunted a foe 9 m from the target"
    eventually(fn -> creature(zone, npc)[:interrupt_armor] == 0 end, 5_000, "the target was not interrupted")
    # (nil until something takes a point of it)
    refute creature(zone, nearer)[:interrupt_armor] == 0, "a foe 9 m from the target was interrupted"
  end

  test "pressed with no unit targeted, the bot leaps to the foe the press found", %{
    zone: zone,
    world_id: world_id,
    engineer: engineer
  } do
    npc = foe(world_id, ahead(@pos, 0.0, 15.0))
    bot = summon(zone, engineer)
    blitz(zone, engineer, 0)

    eventually(
      fn -> taunt(zone, npc, bot) end,
      5_000,
      "the foe the press found is not taunted"
    )
  end

  for selected <- [:friend, :corpse, :out_of_reach] do
    test "pressed with #{selected |> to_string() |> String.replace("_", " ")} selected, the bot leaps to the foe the press found",
         %{zone: zone, world_id: world_id, engineer: engineer} do
      at = ahead(@pos, 0.0, 15.0)
      npc = foe(world_id, at)
      other = other(unquote(selected), zone, world_id, engineer)
      bot = summon(zone, engineer)
      blitz(zone, engineer, other)

      eventually(fn -> taunt(zone, npc, bot) end, 5_000, "the foe the press found is not taunted")

      # The foe can move before the leap. Read both positions from the same zone tick.
      creatures = zone_state(zone).zone_creatures
      now = System.monotonic_time(:millisecond)
      landing = Creatures.get(creatures, bot, now).entity.position
      foe = Creatures.get(creatures, npc, now).entity.position
      assert flat(landing, foe) < 3.0, "the bot did not leap to the foe"
    end
  end

  # What an Engineer may have selected that Blitz (25 m) has nothing to do with.
  defp other(:friend, _zone, world_id, _engineer), do: foe(world_id, ahead(@pos, 0.0, -10.0), faction: 170)
  defp other(:out_of_reach, _zone, world_id, _engineer), do: foe(world_id, ahead(@pos, 0.0, 40.0))

  defp other(:corpse, zone, world_id, engineer) do
    guid = spawn_creature(world_id, ahead(@pos, 0.0, -10.0), level: 50, health: 10)
    {:ok, :killed, _} = Instance.damage_creature(zone, guid, engineer, 100)
    guid
  end

  test "a stronger enemy is hit but ignores the Taunt", %{
    zone: zone,
    world_id: world_id,
    engineer: engineer
  } do
    boss = foe(world_id, ahead(@pos, 0.0, 15.0), creature_id: @boss)
    bot = summon(zone, engineer)
    blitz(zone, engineer, boss)

    eventually(
      fn -> creature(zone, boss).entity.health < 1_000_000_000 end,
      5_000,
      "Blitz did no damage"
    )

    Process.sleep(500)
    refute taunt(zone, boss, bot), "the boss is taunted"
  end

  test "a bot that dies is gone, its foes go back to the Engineer, and it can be summoned again",
       %{zone: zone, world_id: world_id, engineer: engineer} do
    npc = foe(world_id, ahead(@pos, 0.0, 15.0))
    bot = summon(zone, engineer)

    blitz(zone, engineer, npc)
    eventually(fn -> taunt(zone, npc, bot) end)
    # Out of combat it would be whole again at the next tick.
    assert eventually(fn -> MapSet.member?(zone_state(zone).players_in_combat, engineer) end)

    # The Taunt leaves the foe about one more swing, so the bot must not deflect it (33, 101: deflect).
    :ok =
      Instance.update_creature(zone, bot, fn c ->
        %{c | entity: %{c.entity | health: 1} |> Map.put(:properties, %{33 => 0.0, 101 => 0.0})}
      end)

    eventually(fn -> creature(zone, bot) == nil end, 5_000, "the bot did not die")
    assert zone_state(zone).player_info[engineer].pets == %{}

    eventually(
      fn -> target(zone, npc) == engineer end,
      5_000,
      "its foe did not go back to the Engineer"
    )

    cast(zone, engineer, @bruiserbot, engineer, 3)

    eventually(
      fn -> map_size(zone_state(zone).player_info[engineer].pets) == 1 end,
      5_000,
      "no new bot"
    )
  end

  test "Blitz interrupts the target and the foes round it", %{
    zone: zone,
    world_id: world_id,
    engineer: engineer
  } do
    npc = foe(world_id, ahead(@pos, 0.0, 15.0), interrupt_armor: 1)
    near = foe(world_id, ahead(@pos, 0.0, 18.0), interrupt_armor: 1)
    armor = fn guid -> creature(zone, guid)[:interrupt_armor] end
    bot = summon(zone, engineer)
    blitz(zone, engineer, npc)
    eventually(fn -> taunt(zone, npc, bot) end)

    eventually(
      fn -> armor.(npc) == 0 and armor.(near) == 0 end,
      5_000,
      "Blitz took no interrupt armor"
    )
  end

  test "at the last tier the bot is immune to crowd control while it taunts",
       %{zone: {world, instance} = zone, world_id: world_id, engineer: engineer} do
    :sys.replace_state(Instance.via_tuple(world, instance), fn state ->
      update_in(state.player_info[engineer].spec, fn spec ->
        %{spec | sets: Map.update!(spec.sets, spec.active, &%{&1 | tiers: %{@bruiserbot => 9}})}
      end)
    end)

    npc = foe(world_id, ahead(@pos, 0.0, 15.0))
    bot = summon(zone, engineer)
    blitz(zone, engineer, npc)
    assert %{spell4_id: 56_374} = eventually(fn -> taunt(zone, npc, bot) end)
    unit = fn -> creature(zone, bot) |> Unit.from_creature() end

    eventually(
      fn -> MapSet.member?(unit.().effect_immunities, 4) end,
      5_000,
      "the bot takes crowd control"
    )

    eventually(
      fn -> not MapSet.member?(unit.().effect_immunities, 4) end,
      6000,
      "the immunity does not end"
    )
  end

  test "a bot hurt in a fight is whole again out of combat", %{zone: zone, engineer: engineer} do
    bot = summon(zone, engineer)
    :ok = Instance.update_creature(zone, bot, fn c -> %{c | entity: %{c.entity | health: 1}} end)

    assert eventually(fn ->
             creature(zone, bot).entity.health == creature(zone, bot).entity.max_health
           end)
  end

  test "a bot takes a tenth of area damage and all of an attack aimed at it", %{
    zone: zone,
    world_id: world_id,
    engineer: engineer
  } do
    bot = zone |> creature(summon(zone, engineer)) |> Unit.from_creature()
    npc = zone |> creature(foe(world_id, ahead(@pos, 0.0, 15.0))) |> Unit.from_creature()
    assert Unit.attackable?(bot), "nothing can hit the bot"

    hit = fn victim, flags ->
      # (The same middling roll each time; no chance succeeds.)
      effect = %{targetFlags: flags, damageType: 0, parameterType00: 7, parameterValue00: 0.5}

      {:hit, d} =
        DamageCalculator.calculate(npc, victim, effect,
          random: fn low, high -> div(low + high, 2) end
        )

      d.raw_damage && d.adjusted_damage + d.shield_absorb_amount
    end

    aimed = hit.(bot, 0x02)
    assert aimed > 1_000
    assert_in_delta hit.(bot, 0x04) / aimed, 0.1, 0.001
    assert hit.(%{bot | hurtable_pet?: false}, 0x04) == aimed, "another unit takes less area damage"
  end
end
