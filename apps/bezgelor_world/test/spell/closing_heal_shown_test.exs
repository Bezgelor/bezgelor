defmodule BezgelorWorld.Spell.ClosingHealShownTest do
  @moduledoc """
  What the client is shown of a heal that closes its spell's heal over time: Rejuvenator's from its eighth tier (77067,
  row 200123 at 3000 ms) and the potion 35001's (row 69958, 5 s after its first tick). The number comes as the heal
  lands, on a creature as on a player, and the Go lists the row with none: its DelayTime is 0, so an amount in it is
  drawn at once.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorWorld.Group.Manager, as: Groups
  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.Instance

  @moduletag :capture_log

  @pos {1000.0, 10.0, 1000.0}
  @beside {1002.0, 10.0, 1000.0}
  @hot 77_067
  @closing_row 200_123
  @potion 35_001
  @bloom_row 69_958
  # The faction of the players of these tests (`enter_player/3`).
  @own_faction 166

  setup do
    {zone, world_id} = start_zone()
    Groups.sync()
    {:ok, zone: zone, world_id: world_id}
  end

  defp medic(zone, id),
    do: enter_player(zone, id, class: 4, level: 50, health: 1_000_000, position: @pos)

  defp injured_creature(zone, world_id) do
    guid = spawn_creature(world_id, @beside, level: 50, health: 1_000_000, faction: @own_faction)
    :ok = Instance.update_creature(zone, guid, &put_in(&1.entity.health, 1_000))
    guid
  end

  # What player `id` is sent within `ms`, each packet with the time since the call.
  defp timed(ms, id) do
    from = System.monotonic_time(:millisecond)
    timed_loop(from, from + ms, id, [])
  end

  defp timed_loop(from, deadline, id, acc) do
    receive do
      {:sent, ^id, opcode, data} ->
        at = System.monotonic_time(:millisecond) - from
        timed_loop(from, deadline, id, [{at, opcode, data} | acc])
    after
      max(deadline - System.monotonic_time(:millisecond), 0) -> Enum.reverse(acc)
    end
  end

  # `{delay_time, damage}` of `row` on `target` in each ServerSpellGo.
  defp listed(packets, row, target) do
    for {_at, :server_spell_go, data} <- packets,
        t <- SpellPacketDecode.go(data).targets,
        t.unit_id == target,
        %{spell4_effect_id: ^row} = e <- t.effects,
        do: {e.delay_time, e.damage}
  end

  # `{ms, amount}` of each announce of `row` on `target`.
  defp announced(packets, row, target) do
    for {at, :server_spell_effect_result_announce, data} <- packets,
        %{spell4_effect_id: ^row, target_id: ^target} = r <- [
          SpellPacketDecode.effect_result_announce(data)
        ],
        result <- r.results,
        do: {at, result.adjusted_damage}
  end

  test "a creature's closing heal is shown and restores its health as the heal over time ends",
       %{zone: zone, world_id: world_id} do
    medic = medic(zone, 5_101)
    creature = injured_creature(zone, world_id)
    flush_sent()

    cast(zone, medic, {:spell4, @hot}, creature)
    during = timed(2_800, 5_101)
    before = creature(zone, creature).entity.health
    after_it = timed(1_200, 5_101)

    assert listed(during, @closing_row, creature) == [{0, nil}],
           "the Go shows the closing heal's number at once"

    assert announced(during, @closing_row, creature) == []
    assert [{_at, amount}] = announced(after_it, @closing_row, creature)
    assert amount > 0
    # The last tick of the heal over time may land in the same window.
    assert creature(zone, creature).entity.health - before >= amount
  end

  test "a creature healed anew before then is shown one closing heal, the last cast's",
       %{zone: zone, world_id: world_id} do
    medic = medic(zone, 5_102)
    creature = injured_creature(zone, world_id)
    flush_sent()

    # The field casts it every 500 ms.
    first =
      Enum.flat_map(1..4, fn n ->
        cast(zone, medic, {:spell4, @hot}, creature, n)
        timed(500, 5_102)
      end)

    sent = first ++ timed(3_800, 5_102)
    assert listed(sent, @closing_row, creature) == List.duplicate({0, nil}, 4)
    assert [{_, amount}] = announced(sent, @closing_row, creature)
    assert amount > 0
  end

  test "a creature that dies before the end is shown none, and the cast ends", %{
    zone: zone,
    world_id: world_id
  } do
    medic = medic(zone, 5_103)
    creature = injured_creature(zone, world_id)
    flush_sent()

    cast(zone, medic, {:spell4, @hot}, creature)
    first = timed(500, 5_103)

    :ok =
      Instance.update_creature(
        zone,
        creature,
        &%{&1 | entity: %{&1.entity | health: 0}, ai: %{&1.ai | state: :dead}}
      )

    sent = first ++ timed(4_000, 5_103)

    assert announced(sent, @closing_row, creature) == []
    assert Enum.any?(sent, &match?({_, :server_spell_finish, _}, &1)), "the cast never ended"
  end

  for {name, spell, row, ends} <- [
        {"Rejuvenator's", @hot, @closing_row, 3_000},
        {"the potion's", @potion, @bloom_row, 6_000}
      ] do
    @spell spell
    @row row
    @ends ends
    test "a player is shown #{name} closing heal at its end only", %{zone: zone} do
      medic = medic(zone, 5_104)
      set_player_health(zone, medic, 100)
      flush_sent()

      cast(zone, medic, {:spell4, @spell}, medic)
      sent = timed(@ends + 1_000, 5_104)

      # (the potion's whole cast waits a second for its first row)
      assert [{delay, nil}] = listed(sent, @row, medic)
      assert delay <= 1_000
      assert [{at, amount}] = announced(sent, @row, medic)
      assert_in_delta at, @ends, 500
      assert amount > 0
    end
  end
end
