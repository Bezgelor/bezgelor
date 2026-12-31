defmodule BezgelorWorld.Spell.AftershockTest do
  @moduledoc """
  Tremor (Spell4Base 21806) at Tier 8: "Aftershock", a hit every second for 3 s, less each time (text 517496; GitHub
  #4238). The hit 49949 casts 78233, 78234 and 78235 at each foe it took, after 1, 2 and 3 s, and the foe shows Tremor's
  debuff until the last (retail logs). The same rule gives Concentrated Blade's foe its debuff until the blade hits, and
  Ignite's until its last hit.

  The times in the Go are half of it: the client also takes the icon away on a message (`icon/3`), and a player tested
  one that went after 1 s with the right times in the Go. So these tests follow every message about the icon, as a client
  that has the foes (`CreatureViewers`): a creature's own messages go to nobody else.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorWorld.CreatureViewers
  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.Instance

  @tremor 21_806
  @hit_t8 49_949
  @hit_t0 38_998
  @aftershocks [78_233, 78_234, 78_235]

  setup do
    {zone, world_id} = start_zone()

    foes =
      for x <- [999.0, 1001.0],
          do: spawn_creature(world_id, {x, 10.0, 997.0}, health: 50_000_000, level: 1)

    client = connection(7)
    for foe <- foes, do: CreatureViewers.add(foe, client)
    on_exit(fn -> CreatureViewers.remove_all(client) end)

    {:ok, zone: zone, foes: foes, client: client}
  end

  defp warrior({world_id, instance} = zone, client, rank) do
    player =
      enter_player(zone, 7,
        level: 50,
        luck: false,
        health: 5_000_000,
        position: {1000.0, 10.0, 1000.0},
        connection: client
      )

    spec = %{
      active: 0,
      innate: 0,
      unlocked_specs: [0],
      unlocked_amps: [],
      bonus_power: 0,
      bonus_tier_points: 0,
      last_switch_at: nil,
      sets: %{0 => %{slots: %{}, tiers: %{@tremor => rank}, amps: [], shortcuts: %{}}}
    }

    :sys.replace_state(Instance.via_tuple(world_id, instance), fn state ->
      state
      |> put_in([Access.key(:player_info), player, :spec], spec)
      |> put_in([Access.key(:player_info), player, :vitals, 6], 1000.0)
    end)

    player
  end

  # What one press and what it sets off sent: {ms after the press, what}, with what
  # {:go, spell4_id, decoded}, {:single, cast, unit}, {:remove, cast, units} or {:finish, cast}.
  defp press(zone, player, spell, foe, ms \\ 4_500) do
    flush_sent()
    t0 = System.monotonic_time(:millisecond)
    cast(zone, player, spell, foe)
    listen(t0, t0 + ms, %{}, [])
  end

  defp listen(t0, until, casts, seen) do
    now = System.monotonic_time(:millisecond)
    note = fn what -> listen(t0, until, casts, [{now - t0, what} | seen]) end

    receive do
      {:sent, _, :server_spell_start, data} ->
        start = SpellPacketDecode.start(data)
        listen(t0, until, Map.put(casts, start.server_unique_id, start.spell4_id), seen)

      {:sent, _, :server_spell_go, data} ->
        go = SpellPacketDecode.go(data)
        note.({:go, casts[go.server_unique_id], go})

      {:sent, _, :server_spell_buff_remove_single, <<cast::little-32, unit::little-32>>} ->
        note.({:single, cast, unit})

      {:sent, _, :server_spell_buff_remove, <<cast::little-32, _count::little-32, units::binary>>} ->
        note.({:remove, cast, for(<<unit::little-32 <- units>>, do: unit)})

      {:sent, _, :server_spell_finish, <<cast::little-32>>} ->
        note.({:finish, cast})

      {:sent, _, _, _} ->
        listen(t0, until, casts, seen)
    after
      max(until - now, 0) -> Enum.reverse(seen)
    end
  end

  # The client's icon of the spell on the unit: {shown at, gone at, what took it away}. It makes one from the Go's
  # target (0x140717990), whose time is the longest of the entries' (0x140718120), and no timer takes it down: an
  # entry's own only ends that entry (0x1405d6b30). It goes when ServerSpellBuffRemoveSingle takes its last stack
  # (0x1403ee349, one for a Go), with ServerSpellBuffRemove for the unit (0x1405a5aa0), or with the cast's
  # ServerSpellFinish (0x14053e1b0).
  defp icon(sent, spell4_id, unit) do
    [{shown_at, cast}] =
      for {at, {:go, ^spell4_id, go}} <- sent,
          unit in go.target_ids,
          do: {at, go.server_unique_id}

    {gone_at, what} =
      Enum.find_value(sent, {nil, nil}, fn
        {at, {:single, ^cast, ^unit}} -> {at, :buff_remove_single}
        {at, {:remove, ^cast, units}} -> if unit in units, do: {at, :buff_remove}
        {at, {:finish, ^cast}} -> {at, :finish}
        _ -> nil
      end)

    {shown_at, gone_at, what}
  end

  # The icon stays for `ms`, up to the tick that lands the last hit.
  defp assert_icon(sent, spell4_id, unit, ms) do
    assert {shown_at, gone_at, what} = icon(sent, spell4_id, unit)
    assert gone_at, "the icon of #{spell4_id} never left the foe"
    stood = gone_at - shown_at

    assert stood >= ms - 350 and stood <= ms + 700,
           "the icon of #{spell4_id} left the foe after #{stood} ms (#{what}), not #{ms}"
  end

  defp gos(sent), do: for({at, {:go, id, go}} <- sent, do: {at, id, go})

  # How long the client shows the spell on the unit: the longest time of its entries.
  defp shown_ms(gos, spell4_id, unit) do
    [go] = for {_, ^spell4_id, go} <- gos, do: go
    [target] = Enum.filter(go.targets, &(&1.unit_id == unit))
    target.effects |> Enum.map(& &1.time_remaining) |> Enum.max(fn -> 0 end)
  end

  test "Aftershock hits every foe after 1, 2 and 3 s, and each shows the debuff for 3 s", %{
    zone: z,
    foes: foes,
    client: client
  } do
    player = warrior(z, client, 9)
    sent = press(z, player, @tremor, hd(foes))
    gos = gos(sent)
    [hit_at] = for {at, @hit_t8, _} <- gos, do: at

    for foe <- foes do
      assert shown_ms(gos, @hit_t8, foe) == 3_000
      assert_icon(sent, @hit_t8, foe, 3_000)

      hits =
        for {at, id, go} <- gos,
            id in @aftershocks,
            %{unit_id: ^foe, effects: [%{damage: %{}} = e]} <- go.targets do
          {id, at - hit_at, {e.damage.adjusted, e.damage.combat_result}}
        end

      assert [{78_233, a, x}, {78_234, b, y}, {78_235, c, w}] = hits
      assert_in_delta a, 1_000, 200
      assert_in_delta b, 2_000, 200
      assert_in_delta c, 3_000, 200

      # (a critical hit, which its combat result tells, may be more than the hit before it)
      for {{more, result}, {less, result}} <- [{x, y}, {y, w}, {x, w}], do: assert(more > less)
      assert Enum.all?([x, y, w], fn {damage, _} -> damage > 0 end)
    end
  end

  test "without Aftershock the foe shows no such debuff", %{
    zone: z,
    foes: [foe | _],
    client: client
  } do
    player = warrior(z, client, 1)
    gos = z |> press(player, @tremor, foe) |> gos()
    assert shown_ms(gos, @hit_t0, foe) <= 500
    assert Enum.all?(gos, fn {_, id, _} -> id not in @aftershocks end)
  end

  for {name, class, base, spell4_id, ms} <- [
        {"Concentrated Blade", 3, 28_756, 44_641, 3_000},
        {"Ignite", 7, 20_718, 34_754, 8_000}
      ] do
    test "#{name} shows its debuff for #{ms} ms, until its delayed hit", %{
      zone: z,
      foes: [foe | _],
      client: client
    } do
      player =
        enter_player(z, 7,
          class: unquote(class),
          level: 50,
          luck: false,
          health: 5_000_000,
          position: {1000.0, 10.0, 1000.0},
          connection: client
        )

      sent = press(z, player, unquote(base), foe, unquote(ms) + 2_500)
      assert shown_ms(gos(sent), unquote(spell4_id), foe) == unquote(ms)
      assert_icon(sent, unquote(spell4_id), foe, unquote(ms))
    end
  end

  # Their wait is the stun's own, and the row has dataBits02 = 1.
  for {name, spell4_id, row} <- [
        {"Tier 8 Grapple", 49_514, 191_776},
        {"Tier 8 Magnetic Lockdown", 60_510, 202_164}
      ] do
    test "#{name}'s closing row is not listed on the foe", %{
      zone: z,
      foes: [foe | _],
      client: client
    } do
      player = warrior(z, client, 1)
      gos = z |> press(player, {:spell4, unquote(spell4_id)}, foe) |> gos()
      [go] = for {_, unquote(spell4_id), go} <- gos, do: go
      assert [target] = Enum.filter(go.targets, &(&1.unit_id == foe))
      rows = Enum.map(target.effects, & &1.spell4_effect_id)
      refute unquote(row) in rows, "the foe is shown a debuff for the wait of row #{unquote(row)}"
    end
  end
end
