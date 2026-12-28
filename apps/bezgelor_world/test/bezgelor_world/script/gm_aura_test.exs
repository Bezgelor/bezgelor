defmodule BezgelorWorld.Script.GmAuraTest do
  @moduledoc """
  `/c script aura [off] <spell id>`: a spell's aura on the typing player, as a script's `aura` / `unaura` puts it
  on, and off again. A word that is no spell id gets the aura usage line.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Script.Commands

  # A plain buff: movement speed, jump height and gravity for 10 s
  @spell 24_881
  @at {4157.45, -744.21, -5536.05}

  defp on?(zone, player),
    do: Enum.any?(Instance.spell_state(zone, player)[:auras] || [], &(&1.spell4_id == @spell))

  test "puts the aura on the player and takes it off" do
    zone = start_zone()
    player = enter(zone, connection(), position: @at, id: 9_116)
    refute on?(zone, player)

    assert Commands.run(["aura", "#{@spell}"], zone, player) =~ "on you"
    assert eventually(fn -> on?(zone, player) end, 3_000), "the aura did not arrive"

    assert Commands.run(["aura", "off", "#{@spell}"], zone, player) =~ "taken off"
    assert eventually(fn -> not on?(zone, player) end, 3_000)
  end

  test "a word that is no spell id answers with the usage" do
    zone = start_zone()
    player = enter(zone, connection(), position: @at, id: 9_117)
    assert Commands.run(["aura", "soon"], zone, player) =~ "Usage: /c script aura"
  end
end
