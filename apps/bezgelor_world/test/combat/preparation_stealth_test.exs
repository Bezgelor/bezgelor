defmodule BezgelorWorld.Combat.PreparationStealthTest do
  @moduledoc """
  Stalker Preparation (Spell4Base 32921) keeps stealth up to its in-game Tier 3 and breaks it from
  its Tier 4 upgrade on, where the channel also heals and its text reads "Breaks Stealth"
  (515003). Its tiers 1-4 (Spell4 50184, 60140-60142: T0-T3) carry
  Spell4.spellCastStealthChange 1, tiers 5-9 (60143-60147: T4-T8) carry 0, yet every tier broke
  stealth as it started, as 1 is read as "breaks" for attacks.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorWorld.Zone.PlayerAuras

  @moduletag timeout: 120_000

  @pos {1000.0, 10.0, 1000.0}
  # Stealth - Stalker - Base - Offensive - Activate (Spell4).
  @stealth 46_073
  # Stalker - Preparation - Base at in-game T0, T3, T4 and T8.
  @preparation_t0 50_184
  @preparation_t3 60_142
  @preparation_t4 60_143
  @preparation_t8 60_147

  defp stealthed?(zone, player), do: PlayerAuras.stealthed?(zone_state(zone).player_info[player])

  defp stealthed_stalker(id) do
    {zone, _world} = start_zone()
    player = enter_player(zone, id, class: 5, level: 50, position: @pos, health: 1_000_000)

    cast(zone, player, {:spell4, @stealth})
    eventually(fn -> stealthed?(zone, player) end, 3_000, "stealth never applied")
    {zone, player}
  end

  for {name, spell, id} <- [{"T0", @preparation_t0, 10}, {"T3", @preparation_t3, 11}] do
    test "Preparation at #{name} keeps stealth through its channel" do
      {zone, player} = stealthed_stalker(unquote(id))

      cast(zone, player, {:spell4, unquote(spell)}, 0, 2)

      # The channel lasts 3 s with pulses every 500 ms, then its buff proxy lands.
      Process.sleep(3_800)
      assert stealthed?(zone, player)
      # (a refused cast would keep it too)
      assert Enum.any?(zone_state(zone).player_info[player].auras, fn {_id, a} -> match?({:extra_roll, _, _}, Map.get(a, :forced_action)) end)
    end
  end

  for {name, spell, id} <- [{"T4", @preparation_t4, 12}, {"T8", @preparation_t8, 13}] do
    test "Preparation at #{name} breaks stealth" do
      {zone, player} = stealthed_stalker(unquote(id))

      cast(zone, player, {:spell4, unquote(spell)}, 0, 2)

      eventually(fn -> not stealthed?(zone, player) end, 3_000, "stealth was kept")
    end
  end
end
