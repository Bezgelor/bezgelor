defmodule BezgelorWorld.Spell.LaidFieldPulsesTest do
  @moduledoc """
  The fields a Medic lays pulse as they land, every 0.5 s, and once more as they end: Field Probes' two 21 times in their 10 s,
  Restrictor's 9 times in the 4 s of its first tier. Retail logs: docs/design/designed-values.md, "A Medic's laid field ticks
  as it ends". Here in a real zone, whose timers run a little late each time; on a clock of its own in
  `FieldProbesBeaconTest` and `RestrictorFieldTest`.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorWorld.Test.SpellPacketDecode, as: Decode
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 120_000

  @medic 17_711
  @ally 17_712
  @here {1000.0, 10.0, 1000.0}
  # 3 m ahead of the Medic, who faces yaw 0.
  @inside {1000.0, 10.0, 997.0}
  # {press, field, what it casts at the one inside, who that is, pulses, ms}
  @fields [
    {"Field Probes' field for allies", 41_398, 41_404, 77_068, :ally, 21, 10_000},
    {"Field Probes' field for foes", 41_398, 55_046, 77_085, :foe, 21, 10_000},
    {"Restrictor", 38_279, 38_287, 77_118, :foe, 9, 4_000}
  ]

  for {name, press, field, cast, inside, pulses, ms} <- @fields do
    test "#{name}: #{pulses} pulses in #{ms} ms, each sent to the client, the last before the field's Finish" do
      {zone, world} = start_zone()
      medic = enter_player(zone, @medic, class: 4, level: 50, position: @here, report: false)
      ally = enter_player(zone, @ally, level: 50, position: @inside)
      foe = spawn_creature(world, @inside, level: 50, health: 50_000_000)
      held = %{ally: ally, foe: foe}[unquote(inside)]

      hold = fn ->
        Instance.update_creature(zone, foe, fn c ->
          c
          |> Map.merge(%{auto_attack: false})
          |> Map.delete(:move)
          |> put_in([:entity, Access.key(:position)], @inside)
        end)
      end

      hold.()
      flush_sent()
      cast(zone, medic, {:spell4, unquote(press)}, medic)
      sent = timed(unquote(ms) + 1_500, hold)

      starts = for {at, :server_spell_start, bin} <- sent, do: {at, Decode.start(bin)}

      assert [{laid, %{server_unique_id: id}}] =
               Enum.filter(starts, fn {_, s} -> s.spell4_id == unquote(field) end)

      times =
        for {at, s} <- starts,
            s.spell4_id == unquote(cast),
            s.primary_target_id == held,
            do: at - laid

      assert length(times) == unquote(pulses),
             "pulses at #{inspect(times, charlists: :as_lists, limit: :infinity)}"

      assert_in_delta List.last(times), unquote(ms), 150

      assert [over] =
               for(
                 {at, :server_spell_finish, <<^id::little-32, _::binary>>} <- sent,
                 do: at - laid
               )

      assert over >= List.last(times), "the field was over for the client before its last pulse"
      assert_in_delta over, unquote(ms), 250
    end
  end

  # What the ally's client is sent in the next `ms`, each with the time it came.
  defp timed(ms, hold) do
    hold_until(System.monotonic_time(:millisecond) + ms, hold, [])
  end

  defp hold_until(deadline, hold, acc) do
    now = System.monotonic_time(:millisecond)

    receive do
      {:sent, @ally, opcode, data} -> hold_until(deadline, hold, [{now, opcode, data} | acc])
    after
      20 ->
        hold.()
        if now < deadline, do: hold_until(deadline, hold, acc), else: Enum.reverse(acc)
    end
  end
end
