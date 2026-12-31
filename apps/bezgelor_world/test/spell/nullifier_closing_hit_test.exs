defmodule BezgelorWorld.Spell.NullifierClosingHitTest do
  @moduledoc """
  The Medic's Nullifier from its fourth tier strikes once more as it runs out (#2911).

  Client data: the tier 4 Affliction 77103 has a Damage row over time (200391: every 1 s for 2 s)
  and an instant Damage row with a delayTime of 2000 ms (200452). The tooltip (574042) says
  "Deal an additional $(eff=200452.input0pct) technology damage when Nullifier expires". The hit was
  dealt as each Affliction landed. The field applies the Affliction again every second, so only the
  last one runs out.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Sight
  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.{Creatures, Instance, InstanceSupervisor}

  @moduletag :capture_log

  @pos {1000.0, 10.0, 1000.0}
  @health 1_000_000

  @nullifier_t4 70_761
  @affliction_t0 77_099
  @affliction_t4 77_103
  @closing_row 200_452

  # The Affliction of tiers 4 to 8 and its closing row.
  @closing_rows %{
    77_103 => 200_452,
    77_104 => 200_469,
    77_105 => 200_470,
    77_106 => 200_471,
    77_107 => 200_472
  }

  # A quest weapon whose closing Damage row (15 s) flies with the spell's missile (flags 0x1).
  @weed_killer 41_664
  @weed_killer_row 113_945
  # A plant of the weapon's TargetGroup (5010): the client aims it at no other unit.
  @weed 38_537

  # The row's delay, less a margin for the timers' and the test's own rounding.
  @closes_after 1_900

  # A test world with no spawns, and its map (World.assetPath).
  @ridge_world 8
  @ridge_map "smorettestworld"
  # Spell4CastResult 166, "Your target must be within line of sight".
  @caster_needs_los 0xA6

  setup do
    {zone, world_id} = start_zone()
    {:ok, zone: zone, world_id: world_id}
  end

  defp medic(zone, id, position \\ @pos),
    do: enter_player(zone, id, class: 4, level: 50, health: @health, position: position)

  defp foe(world_id, side \\ 0.0, opts \\ []) do
    {x, y, z} = ahead(@pos, 0.0, 8.0)
    spawn_creature(world_id, {x + side, y, z}, [level: 50, health: @health] ++ opts)
  end

  # What player `id` was sent within `ms`, each packet with its time of arrival.
  defp timed(ms, id), do: timed_loop(System.monotonic_time(:millisecond) + ms, id, [])

  defp timed_loop(deadline, id, acc) do
    receive do
      {:sent, ^id, opcode, data} ->
        timed_loop(deadline, id, [{System.monotonic_time(:millisecond), opcode, data} | acc])
    after
      max(deadline - System.monotonic_time(:millisecond), 0) -> Enum.reverse(acc)
    end
  end

  # The casts whose ServerSpellGo lists `row`: `{at, cast id, unit}`.
  defp launches(packets, row) do
    for {at, :server_spell_go, data} <- packets,
        go = SpellPacketDecode.go(data),
        target <- go.targets,
        effect <- target.effects,
        effect.spell4_effect_id == row,
        do: {at, go.server_unique_id, target.unit_id}
  end

  # The hits of `row` the client is shown, with the cast or announced at their impact:
  # `{at, cast id, unit, damage}`.
  defp hits(packets, row) do
    Enum.flat_map(packets, fn
      {at, :server_spell_go, data} ->
        go = SpellPacketDecode.go(data)

        for target <- go.targets,
            %{spell4_effect_id: ^row, damage: %{adjusted: damage}} <- target.effects,
            do: {at, go.server_unique_id, target.unit_id, damage}

      {at, :server_spell_effect_result_announce, data} ->
        case SpellPacketDecode.effect_result_announce(data) do
          %{spell4_effect_id: ^row} = hit ->
            for result <- hit.results,
                do: {at, hit.server_unique_id, hit.target_id, result.adjusted_damage}

          _ ->
            []
        end

      _ ->
        []
    end)
  end

  defp health(zone, guid), do: creature(zone, guid).entity.health

  defp affliction(zone, foe, medic) do
    auras = Creatures.auras(zone_state(zone).zone_creatures, foe)
    Enum.find(Map.values(auras), &(&1.spell4_id == @affliction_t4 and &1.caster_guid == medic))
  end

  test "one Affliction deals its extra hit as it runs out, not as it lands",
       %{zone: zone, world_id: world_id} do
    medic = medic(zone, 4501)
    foe = foe(world_id)
    flush_sent()

    cast(zone, medic, {:spell4, @affliction_t4}, foe)
    eventually(fn -> affliction(zone, foe, medic) end, 1_000, "no Affliction on the foe")

    # The Affliction's own first tick comes as it lands (`Spell.TickTimes`), and is all that hurts the foe then.
    early = timed(600, 4501)
    assert health(zone, foe) < @health, "the Affliction did not tick as it landed"
    assert hits(early, @closing_row) == []

    packets = early ++ timed(2_500, 4501)
    assert [{launched, cast_id, ^foe}] = launches(packets, @closing_row)
    assert [{landed, ^cast_id, ^foe, damage}] = hits(packets, @closing_row)
    assert landed - launched >= @closes_after, "it landed #{landed - launched} ms after the cast"
    assert damage > 0
    assert_consistent(zone)
  end

  test "the extra hit waits at each tier that has it", %{zone: zone, world_id: world_id} do
    medic = medic(zone, 4501)

    foes =
      for {{affliction, row}, n} <- Enum.with_index(@closing_rows),
          do: {affliction, row, foe(world_id, n * 2.0)}

    flush_sent()

    for {affliction, _row, foe} <- foes, do: cast(zone, medic, {:spell4, affliction}, foe)
    packets = timed(3_500, 4501)

    for {affliction, row, foe} <- foes do
      assert [{launched, cast_id, ^foe}] = launches(packets, row), "#{affliction} was not cast"

      assert [{landed, ^cast_id, ^foe, _}] = hits(packets, row),
             "#{affliction} did not close once"

      assert landed - launched >= @closes_after,
             "#{affliction} closed after #{landed - launched} ms"
    end
  end

  test "Nullifier's field renews the Affliction, and only the last one closes",
       %{zone: zone, world_id: world_id} do
    medic = medic(zone, 4501)
    foe = foe(world_id)
    flush_sent()

    cast(zone, medic, {:spell4, @nullifier_t4}, foe)
    packets = timed(11_000, 4501)

    launches = launches(packets, @closing_row)
    assert length(launches) >= 3, "the field applied #{length(launches)} Afflictions"
    {launched, last, ^foe} = List.last(launches)

    assert [{landed, ^last, ^foe, _damage}] = hits(packets, @closing_row)
    assert landed - launched >= @closes_after
    assert_consistent(zone)
  end

  test "another Medic's renewal takes over the extra hit", %{zone: zone, world_id: world_id} do
    first = medic(zone, 4501)
    second = medic(zone, 4502, {1002.0, 10.0, 1000.0})
    foe = foe(world_id)
    flush_sent()

    cast(zone, first, {:spell4, @affliction_t4}, foe)
    eventually(fn -> affliction(zone, foe, first) end, 1_000, "no first Affliction")
    cast(zone, second, {:spell4, @affliction_t4}, foe)
    latest = eventually(fn -> affliction(zone, foe, second) end, 1_000, "no second Affliction")

    # Both Medics are sent every cast near them.
    packets = timed(3_500, 4501)
    assert [{_, cast_id, ^foe, _}] = hits(packets, @closing_row)
    assert cast_id == latest.cast_id
  end

  test "below tier 4 there are only the ticks", %{zone: zone, world_id: world_id} do
    medic = medic(zone, 4501)
    foe = foe(world_id)
    flush_sent()

    cast(zone, medic, {:spell4, @affliction_t0}, foe)
    packets = timed(3_500, 4501)

    for {_, row} <- @closing_rows, do: assert(hits(packets, row) == [])
    assert health(zone, foe) < @health, "the Affliction did not tick"
    assert Map.get(zone_state(zone), :closing_rows, %{}) == %{}
  end

  test "a row that flies with its spell's missile keeps the missile's time",
       %{zone: zone, world_id: world_id} do
    player = medic(zone, 4501)
    foe = foe(world_id, 0.0, creature_id: @weed)
    flush_sent()

    Instance.cast_spell(zone, player, %{
      spell4_id: @weed_killer,
      target_id: foe,
      client_cast_id: 1
    })

    packets = timed(3_000, 4501)

    assert [{_, _, ^foe, _}] = hits(packets, @weed_killer_row)
  end

  describe "across a ridge" do
    setup do
      dir = Path.join(System.tmp_dir!(), "nullifier_ridge_#{System.unique_integer([:positive])}")
      previous = Application.get_env(:bezgelor_data, :terrain_dir)
      Application.put_env(:bezgelor_data, :terrain_dir, dir)
      write_ridge(dir)

      on_exit(fn ->
        if previous,
          do: Application.put_env(:bezgelor_data, :terrain_dir, previous),
          else: Application.delete_env(:bezgelor_data, :terrain_dir)

        File.rm_rf!(dir)
      end)

      {:ok, _} =
        InstanceSupervisor.start_instance(@ridge_world, 1, %{id: @ridge_world, name: "Ridge"})

      on_exit(fn -> InstanceSupervisor.stop_instance(@ridge_world, 1) end)
      {:ok, zone: {@ridge_world, 1}}
    end

    test "the extra hit of an Affliction already on the foe needs no line of sight",
         %{zone: zone} do
      medic = medic(zone, 4501, {82.0, -100.0, 50.0})
      foe = spawn_creature(@ridge_world, {90.0, -100.0, 50.0}, level: 50, health: @health)
      # The Affliction hurts it as it lands: it would run after the Medic, over the ridge, before the hit is due.
      :ok = Instance.update_creature(zone, foe, &Map.put(&1, :script_flags, %{stationary: true}))
      flush_sent()

      cast(zone, medic, {:spell4, @affliction_t4}, foe)
      eventually(fn -> affliction(zone, foe, medic) end, 1_000, "no Affliction on the foe")
      move(zone, medic, {112.0, -100.0, 50.0})

      # Shortly before the hit is due, the ridge is between them.
      early = timed(1_600, 4501)
      assert hits(early, @closing_row) == []
      refute in_sight?(zone, medic, foe), "the ridge does not cover the line"

      packets = early ++ timed(1_500, 4501)
      refute @caster_needs_los in cast_results(packets), "the Medic was told of a line of sight"
      assert [{_, _, ^foe, damage}] = hits(packets, @closing_row), "the extra hit was lost"
      assert damage > 0
    end

    test "the Affliction itself still needs it", %{zone: zone} do
      medic = medic(zone, 4501, {98.0, -100.0, 50.0})
      foe = spawn_creature(@ridge_world, {106.0, -100.0, 50.0}, level: 50, health: @health)
      flush_sent()
      refute in_sight?(zone, medic, foe), "the ridge does not cover the line"

      cast(zone, medic, {:spell4, @affliction_t4}, foe)
      packets = timed(3_000, 4501)

      assert @caster_needs_los in cast_results(packets)
      assert hits(packets, @closing_row) == []
      assert health(zone, foe) == @health
    end
  end

  defp in_sight?(zone, medic, foe) do
    {:ok, %{position: from}} = Instance.get_entity(zone, medic)
    Sight.clear?(@ridge_world, from, creature(zone, foe).entity.position)
  end

  # The CastResults of the ServerSpellCastResults among `packets`.
  defp cast_results(packets) do
    for {_at, :server_spell_cast_result, data} <- packets do
      reader = PacketReader.new(data)
      {:ok, _client_id, reader} = PacketReader.read_uint32(reader)
      {:ok, _spell4_id, reader} = PacketReader.read_bits(reader, 18)
      {:ok, result, _reader} = PacketReader.read_bits(reader, 9)
      result
    end
  end

  # Grid (64, 64), x and z 0..512: ground at -100 and a 6 m ridge along x = 100..104 (the layout
  # of BezgelorData.Terrain, as Combat.SightAtImpactTest).
  defp write_ridge(dir) do
    File.mkdir_p!(dir)
    grid_at = 8 + 128 * 128 * 4
    cells_at = grid_at + 256 * 4

    grid_index =
      for i <- 0..(128 * 128 - 1),
          into: <<>>,
          do: <<if(i == 64 * 128 + 64, do: grid_at, else: 0)::little-32>>

    cell_index = for i <- 0..255, into: <<>>, do: <<cells_at + i * 17 * 17 * 2::little-32>>

    cells =
      for _cz <- 0..15, cx <- 0..15, _vz <- 0..16, vx <- 0..16, into: <<>> do
        height = if (cx * 32 + vx * 2) in 100..104, do: -94, else: -100
        <<(height + 2048) * 8::little-16>>
      end

    File.write!(
      Path.join(dir, @ridge_map <> ".bzt"),
      ["BZTR", <<1::little-32>>, grid_index, cell_index, cells]
    )
  end
end
