defmodule BezgelorWorld.Combat.NanoSkinAgileTest do
  @moduledoc """
  GitHub #2378: Nano Skin: Agile's effect came on entering stealth in combat, and leaving stealth gave
  nothing.

  Client data. The Agile stance (Spell4 46059) has two stealth procs: trigger 217 (entered stealth)
  casts 69547 "Stealth Move Speed Buff", and trigger 218 (left stealth) casts 60777 (which removes
  69547) and 60757 "Move Speed Buff" (effect 147081: +20% movement speed for 4 s, prerequisite 903:
  the caster is in combat). Tooltip 562372: "Exiting Stealth in combat increases Movement Speed by
  20% for 4s."

  The stealth press in combat dropped the player out of combat at once: creatures lose a stealthed
  player, and with no creature engaged the player left combat about 70 ms later. That fired the
  stance's "left combat" proc (trigger 44, 63366 "On Exit Combat: Stealth - Cooldown"), and the
  attack that broke stealth started out of combat, so 60757's prerequisite failed. The creature now
  keeps a player who stealths in its fight on its threat list (GitHub #2509), so the player stays in
  combat.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorWorld.Zone.{Creatures, Instance, PlayerAuras}

  @moduletag timeout: 120_000

  @pos {1000.0, 10.0, 1000.0}
  # Nano Skin: Agile, the stealth press (Spell4Base 23164).
  @agile_stealth 38_782
  # Trigger 217's buff, and trigger 218's (prerequisite 903, in combat).
  @stealth_speed 69_547
  @exit_speed 60_757

  defp info(zone, player), do: zone_state(zone).player_info[player]

  defp aura?(zone, player, spell4_id),
    do:
      Enum.any?(
        Map.values(Map.get(info(zone, player), :auras) || %{}),
        &(&1.spell4_id == spell4_id)
      )

  defp in_combat?(zone, player), do: MapSet.member?(zone_state(zone).players_in_combat, player)

  defp engaged?(zone, player),
    do: MapSet.member?(Creatures.engaged(zone_state(zone).zone_creatures), player)

  # `fun` stays true, checked every 50 ms, for `ms`.
  defp holds_for(fun, ms) do
    deadline = System.monotonic_time(:millisecond) + ms

    Stream.repeatedly(fn ->
      ok = fun.()
      if ok and System.monotonic_time(:millisecond) < deadline, do: Process.sleep(50)
      ok
    end)
    |> Enum.reduce_while(true, fn ok, _ ->
      cond do
        not ok -> {:halt, false}
        System.monotonic_time(:millisecond) >= deadline -> {:halt, true}
        true -> {:cont, true}
      end
    end)
  end

  setup do
    packet_log(false)
    old = Application.get_env(:bezgelor_world, :innate_passives, false)
    Application.put_env(:bezgelor_world, :innate_passives, true)
    on_exit(fn -> Application.put_env(:bezgelor_world, :innate_passives, old) end)

    # The stance chosen below is saved with the player: the next test's player 10 starts without it.
    BezgelorWorld.Ability.Persistence.reset(10)
    on_exit(fn -> BezgelorWorld.Ability.Persistence.reset(10) end)

    {zone, world} = start_zone()
    player = enter_player(zone, 10, class: 5, level: 10, position: @pos, health: 1_000_000)

    eventually(
      fn -> Map.get(info(zone, player), :auras) not in [nil, %{}] end,
      5_000,
      "no passives"
    )

    # The Agile stance (the Stalker's second; Nano Skin: Lethal is the first).
    Instance.spec_request(zone, player, {:set_stance, 2})

    creature = spawn_creature(world, ahead(@pos, 0.0, 2.0), level: 10, health: 1_000_000)
    # It does not swing: its hit would break the stealth before the player's attack does (#2911).
    :ok = Instance.update_creature(zone, creature, &Map.put(&1, :auto_attack, false))
    Instance.set_target(zone, player, creature)
    Instance.default_attack(zone, player)
    eventually(fn -> in_combat?(zone, player) end, 5_000, "never entered combat")

    %{zone: zone, player: player}
  end

  test "stealthing in combat keeps the player in combat: the creature keeps them",
       %{zone: zone, player: player} do
    cast(zone, player, {:spell4, @agile_stealth}, 0, 6)

    eventually(
      fn -> PlayerAuras.stealthed?(info(zone, player)) end,
      3_000,
      "stealth never applied"
    )

    # Four creature ticks (250 ms each): before #2378 the player had left combat within one.
    assert holds_for(fn -> in_combat?(zone, player) end, 1_000)
    assert engaged?(zone, player), "the creature dropped the stealthed player"
  end

  test "leaving stealth in combat gives Agile's movement speed, and entering it does not",
       %{zone: zone, player: player} do
    cast(zone, player, {:spell4, @agile_stealth}, 0, 6)

    eventually(
      fn -> PlayerAuras.stealthed?(info(zone, player)) end,
      3_000,
      "stealth never applied"
    )

    eventually(fn -> aura?(zone, player, @stealth_speed) end, 3_000, "no stealth movement buff")
    refute aura?(zone, player, @exit_speed)

    # The attack breaks stealth.
    Instance.default_attack(zone, player)

    eventually(
      fn -> not PlayerAuras.stealthed?(info(zone, player)) end,
      3_000,
      "stealth never ended"
    )

    eventually(
      fn -> aura?(zone, player, @exit_speed) end,
      3_000,
      "no movement speed on leaving stealth"
    )

    refute aura?(zone, player, @stealth_speed)
  end
end
