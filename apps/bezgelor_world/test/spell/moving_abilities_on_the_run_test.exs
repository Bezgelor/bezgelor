defmodule BezgelorWorld.Spell.MovingAbilitiesOnTheRunTest do
  @moduledoc """
  The other abilities that move their caster and strike an area take the same foes pressed on the run as pressed
  standing still (the sweep of GitHub #1230, Gate: `gate_while_moving_test.exs`). The player's client is played as it
  reports itself: a step of its own just after the press, then places along the flight, then the landing.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorWorld.Test.SpellPacketDecode

  @moduletag timeout: 180_000

  @pos {1000.0, 10.0, 1000.0}
  @quarter :math.pi() / 2
  @step 1.2

  # name, class, Spell4Base, where the foes stand along the facing, the flight in metres and ms, how long to watch
  @abilities [
    {"Leap", 1, 18_359, [-4.0, 10.0, 19.0, 23.0], 20.0, 500, 1_100, [19.0, 23.0]},
    {"Bum Rush", 1, 38_445, [-6.0, 3.0, 8.0, 13.0], 15.0, 333, 1_100, [3.0, 8.0, 13.0]},
    {"Pounce", 5, 26_865, [15.0], 13.5, 250, 900, [15.0]},
    {"Urgent Withdrawal", 2, 20_492, [-8.0, 4.0, 12.0], -8.0, 500, 900, [4.0, 12.0]}
  ]

  setup do
    packet_log()
    {zone, world_id} = start_zone()
    {:ok, zone: zone, world_id: world_id}
  end

  for {name, class, base, foes, flight, ms, watch, expected} <- @abilities,
      {walk, side} <- [
        standing: nil,
        forward: 0.0,
        left: @quarter,
        right: -@quarter,
        back: 2 * @quarter
      ] do
    test "#{name}, #{walk}", ctx do
      side = unquote(side)

      guid =
        enter_player(ctx.zone, 1, class: unquote(class), level: 50, position: @pos, luck: false)

      foes =
        for d <- unquote(foes),
            do:
              {d,
               spawn_creature(ctx.world_id, ahead(@pos, 0.0, d), level: 50, health: 50_000_000)}

      if side, do: move(ctx.zone, guid, ahead(@pos, side, -@step))
      if side, do: move(ctx.zone, guid, @pos)

      flush_sent()
      cast(ctx.zone, guid, unquote(base))
      # (the first cast of a run loads tables and can take seconds)
      assert_receive {:sent, 1, :server_spell_go, first}, 30_000
      from = if side, do: ahead(@pos, side, @step), else: @pos
      if side, do: move(ctx.zone, guid, from)

      for part <- [0.5, 1.0] do
        Process.sleep(div(unquote(ms), 2))
        move(ctx.zone, guid, ahead(from, 0.0, unquote(flight) * part))
      end

      Process.sleep(unquote(watch - ms))
      assert struck(foes, first) == unquote(expected)
    end
  end

  # The foes a ServerSpellGo of the abilities' casts names as its targets (Bum Rush and Pounce do no damage at Tier 0).
  defp struck(foes, first) do
    named =
      for {:server_spell_go, data} <- [{:server_spell_go, first} | collect(50)],
          id <- SpellPacketDecode.go(data).target_ids,
          uniq: true,
          do: id

    for {d, guid} <- foes, guid in named, do: d
  end
end
