defmodule BezgelorWorld.Spell.VoidSecondPressTest do
  @moduledoc """
  GitHub #1039: a second press of Void Slip ends it early. The spell is a RapidTap (Spell4Base 37920, castMethod 6) whose
  second tap is "Escape" (Spell4Thresholds 955-963: 58429), which takes off every aura of the base (SpellForceRemove 80).
  Its cooldown starts as the window closes: at the second press, or when the time is up.

  Spell Surge has no part in it: no tier of Void Slip names a surged version (Spell4 spell4IdMechanicAlternateSpell), so
  switching it on or off in the Void leaves the second press what it was.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Store
  alias BezgelorWorld.Zone.{Instance, PlayerAuras}

  @moduletag timeout: 60_000

  @id 10
  @opcode :server_plane_visibility_spell_slinger_void
  @void_slip 37_920
  @surge 47_439
  @world <<1, 1>>
  @void <<4, 4>>

  setup do
    packet_log()
    {zone, _world_id} = start_zone(949_000)

    player =
      enter_player(zone, @id,
        class: 7,
        level: 12,
        position: {1000.0, 10.0, 1000.0},
        health: 100_000
      )

    assert_receive {:sent, @id, @opcode, @world}, 2_000
    {:ok, zone: zone, player: player}
  end

  # (monotonic time is negative)
  defp cooling?(zone, player, spell4) do
    until = zone_state(zone).player_info[player].caster.cooldowns[spell4]
    until != nil and until > System.monotonic_time(:millisecond) + 20_000
  end

  for {tier, spell4} <- [{0, 58_428}, {4, 58_440}, {8, 58_444}] do
    test "tier #{tier}: the second press brings the world back at once and starts the cooldown",
         %{zone: zone, player: player} do
      press = fn -> cast(zone, player, {:spell4, unquote(spell4)}, 0) end
      press.()
      assert_receive {:sent, @id, @opcode, @void}, 1_000
      assert_receive {:sent, @id, :server_spell_threshold_start, _}, 1_000
      refute cooling?(zone, player, unquote(spell4)), "the cooldown runs while the Void lasts"
      Process.sleep(1_300)
      refute_received {:sent, @id, @opcode, _}

      press.()
      assert_receive {:sent, @id, @opcode, @world}, 300
      assert_receive {:sent, @id, :server_spell_threshold_clear, _}, 300
      assert PlayerAuras.planes(zone_state(zone).player_info[player]) == {1, 1}
      assert cooling?(zone, player, unquote(spell4)), "no cooldown after the second press"

      # A third press is refused by the cooldown, and nothing of the first is left to end later.
      press.()
      refute_receive {:sent, @id, @opcode, _}, 2_500
    end
  end

  test "no tier of Void Slip has a surged version, as Quick Draw's first has" do
    surged = &(Map.get(Store.get_spell4_aura(&1), :spell4IdMechanicAlternateSpell) || 0)
    assert surged.(43_468) == 76_002

    for tier <- 1..9 do
      {:ok, spell4} = Store.get_spell4_for_tier(@void_slip, tier)
      assert surged.(spell4.id) == 0, "tier #{tier}: #{spell4.id}"
    end
  end

  # Pressed as the action bar does, by its base, for that is what Spell Surge changes.
  for {name, first, second} <- [
        {"on for both presses", true, true},
        {"switched on in the Void", false, true},
        {"switched off in the Void", true, false}
      ] do
    test "Spell Surge #{name}: the second press ends the Void and starts the one cooldown",
         %{zone: zone, player: player} do
      surge(zone, player, unquote(first))
      cast(zone, player, @void_slip, 0)
      assert_receive {:sent, @id, @opcode, @void}, 1_000
      assert [58_428] = Map.keys(zone_state(zone).player_info[player].caster.thresholds)

      surge(zone, player, unquote(second))
      Process.sleep(1_300)
      refute_received {:sent, @id, @opcode, _}

      cast(zone, player, @void_slip, 0)
      assert_receive {:sent, @id, @opcode, @world}, 300
      assert zone_state(zone).player_info[player].caster.thresholds == %{}
      assert cooling?(zone, player, 58_428), "no cooldown after the second press"
      cast(zone, player, @void_slip, 0)
      refute_receive {:sent, @id, @opcode, _}, 2_500
    end
  end

  # Spell Surge's buff, on or off.
  defp surge({world_id, instance} = zone, player, on?) do
    pid = GenServer.whereis(Instance.via_tuple(world_id, instance))

    cond do
      on? == surged?(zone, player) -> :ok
      on? -> send(pid, {:spec_auras, player, [], [@surge]})
      true -> send(pid, {:spec_auras, player, [@surge], []})
    end

    eventually(fn -> surged?(zone, player) == on? end, 2_000, "Spell Surge is not #{on?}")
  end

  defp surged?(zone, player) do
    auras = zone_state(zone).player_info[player][:auras] || %{}
    Enum.any?(Map.values(auras), &(&1.spell4_id == @surge))
  end
end
