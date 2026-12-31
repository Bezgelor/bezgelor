defmodule BezgelorWorld.Spell.CreatureRecordedPositionsTest do
  @moduledoc """
  The InitialPositions of a creature's cast. The client places a ground-locked telegraph (telegraphDamageFlags 0x1000)
  and some effect models at the entry of the unit they belong to, by TargetFlags: 0x1 the caster, 0x2 the primary
  target. Each ServerSpellGo overwrites them.

  So a cast at another unit names both, and a spell with a ground-locked telegraph names them, in every Go, where they
  were as the cast began. Fire Storm (34074) named the creature alone, as both, and moved with it from phase to phase.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorCore.Telegraph
  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{Caster, CastMethod}
  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.Instance

  @fire_storm 34_074
  @rings 51_563
  # Creature spells of several executions with a ground-locked telegraph, whose effect is on the target ...
  @on_target [
    34_074,
    35_647,
    35_648,
    35_649,
    34_085,
    34_098,
    35_617,
    35_618,
    35_624,
    34_585,
    35_461,
    35_543,
    35_550,
    35_564,
    36_159,
    36_173,
    36_339,
    39_259,
    43_873,
    47_741,
    74_481,
    48_399,
    58_546,
    63_415,
    65_999,
    66_000,
    66_001,
    66_002,
    66_045,
    66_046,
    66_047,
    66_048,
    69_214,
    75_921,
    75_924,
    78_674
  ]
  # ... or on the caster.
  @on_caster [
    34_009,
    35_505,
    35_535,
    35_601,
    35_304,
    35_459,
    35_815,
    35_818,
    35_819,
    38_416,
    38_417,
    38_418,
    42_070,
    44_435,
    44_726,
    45_093,
    51_563,
    63_120,
    56_926,
    57_743,
    65_982,
    65_983,
    65_985,
    65_986,
    66_208,
    69_833,
    70_400,
    75_121,
    75_922,
    76_038,
    79_187
  ]
  @target_type_self 2

  @caster 0x4000_0001
  @victim 0x2000_0001
  @at {100.0, 0.0, 100.0}
  @yaw 0.5
  @victim_at {110.0, 0.0, 100.0}
  @victim_yaw 2.0

  defp unit(guid, type, position, yaw) do
    %{
      guid: guid,
      type: type,
      entity_type: if(type == :player, do: 20, else: 0),
      position: position,
      rotation: {yaw, 0.0, 0.0},
      hit_radius: 1.0,
      faction: if(type == :player, do: 166, else: 171),
      level: 50,
      health: 500_000,
      max_health: 500_000,
      shield: 0,
      max_shield: 0,
      properties: %{},
      alive?: true,
      vitals: %{}
    }
  end

  # Both units after `n` executions, each further on and turned.
  defp caster_unit(n),
    do: unit(@caster, :creature, {100.0 - 3.0 * n, 0.0, 100.0 + 2.0 * n}, @yaw + 0.1 * n)

  defp victim(n), do: unit(@victim, :player, {110.0 + 6.0 * n, 0.0, 100.0}, @victim_yaw + 0.2 * n)

  defp world(units) do
    %{
      units_near: fn _position, _radius -> units end,
      unit: fn guid -> Enum.find(units, &(&1.guid == guid)) end,
      random: fn
        95, 103 -> 100
        1, 10_000 -> 9_999
        lo, _hi -> lo
      end
    }
  end

  defp aimed(spell4_id),
    do: %{
      spell4_id: spell4_id,
      target_id: @victim,
      target_position: @victim_at,
      target_yaw: @victim_yaw,
      user_initiated: false
    }

  # The start of a cast and `{go, hurt}` of each execution, while caster and victim move. `others` stand still.
  defp run(request, others \\ []) do
    {caster, actions} = Caster.cast(Caster.new(), request, caster_unit(0), 0)
    [start] = for {_, :server_spell_start, bin} <- actions, do: SpellPacketDecode.start(bin)
    [id] = for {:schedule, _, id} <- actions, do: id
    {:ok, spell4} = Store.get(:spells, request.spell4_id)

    {gos, _} =
      CastMethod.schedule(spell4, spell4.cast_time).steps
      |> Enum.with_index(1)
      |> Enum.map_reduce(caster, fn {step, n}, caster ->
        {caster, actions} =
          Caster.execute(caster, id, caster_unit(n), step.at, world([victim(n) | others]))

        [go] =
          for {_, :server_spell_go, bin} <- actions,
              go = SpellPacketDecode.go(bin),
              go.server_unique_id == start.server_unique_id,
              do: go

        {{go, for({:damage, guid, _, _} <- actions, uniq: true, do: guid)}, caster}
      end)

    {start, gos}
  end

  defp entry(unit_id, flags, position, yaw),
    do: %{unit_id: unit_id, flags: flags, position: position, yaw: yaw}

  test "Fire Storm names the creature as caster and the player as target, where they were, in every phase" do
    {start, gos} = run(aimed(@fire_storm))

    assert start.initial_positions == [
             entry(@caster, 1, @at, @yaw),
             entry(@victim, 2, @victim_at, @victim_yaw)
           ]

    assert length(gos) == 7
    for {go, _} <- gos, do: assert(go.initial_positions == start.initial_positions)

    assert [_, _] = start.telegraphs

    for %{attached_unit_id: unit, position: at} <- start.telegraphs,
        do: assert({unit, at} == {@victim, @victim_at})

    for {go, _} <- gos,
        t <- go.telegraphs,
        do: assert({t.attached_unit_id, t.position} == {@victim, @victim_at})
  end

  test "Fire Storm hits who stands where its target stood as it began, not its target who left" do
    stays = unit(0x2000_0002, :player, @victim_at, 0.0)
    {_start, gos} = run(aimed(@fire_storm), [stays])
    hurt = gos |> Enum.flat_map(&elem(&1, 1)) |> Enum.uniq()
    assert hurt == [stays.guid]
  end

  test "every listed spell keeps what its start named in each Go, both units where the cast was at another" do
    for id <- @on_target ++ @on_caster do
      {start, gos} = run(aimed(id))
      {:ok, spell4} = Store.get(:spells, id)

      expected =
        if Store.spell4_target_type(spell4) == @target_type_self,
          do: [entry(@caster, 3, @at, @yaw)],
          else: [entry(@caster, 1, @at, @yaw), entry(@victim, 2, @victim_at, @victim_yaw)]

      assert start.initial_positions == expected, "#{id}: #{inspect(start.initial_positions)}"

      for {go, _} <- gos,
          do: assert(go.initial_positions == expected, "#{id}: #{inspect(go.initial_positions)}")
    end
  end

  test "each telegraph is named with the unit whose entry the client looks it up by" do
    for id <- @on_target ++ @on_caster do
      {start, _gos} = run(aimed(id))

      for t <- start.telegraphs do
        row = Enum.find(Store.get_spell4_telegraphs(id), &(&1.id == t.telegraph_id))
        wanted = if row.targetTypeFlags == 0, do: 2, else: row.targetTypeFlags

        if Bitwise.band(row.targetTypeFlags, 8) == 0 and Bitwise.band(wanted, 3) != 0 do
          named =
            for p <- start.initial_positions, Bitwise.band(p.flags, wanted) != 0, do: p.unit_id

          assert t.attached_unit_id in named,
                 "#{id}, row #{row.id}: #{t.attached_unit_id} not in #{inspect(named)}"
        end
      end
    end
  end

  test "a row with no target flag of a ground-locked spell lies at the target too (Conjure Twister)" do
    assert [%{targetTypeFlags: 0, telegraphDamageFlags: 0x1000}] =
             Store.get_spell4_telegraphs(34_098)

    {start, _} = run(aimed(34_098))
    assert [%{attached_unit_id: @victim, position: @victim_at}] = start.telegraphs
  end

  test "Suppression Wave's rings stay on the creature's place as it moves" do
    {start, gos} = run(%{spell4_id: @rings, target_id: @caster, user_initiated: false})
    assert start.initial_positions == [entry(@caster, 3, @at, @yaw)]
    assert length(gos) > 3
    for {go, _} <- gos, do: assert(go.initial_positions == start.initial_positions)
    for {go, _} <- gos, t <- go.telegraphs, do: assert(t.position == @at)
  end

  test "a spell with no ground-locked telegraph names its units where they are at each Go" do
    # Burrowed Blitz, a Multiphase spell cast at a unit.
    assert Enum.all?(
             Store.get_spell4_telegraphs(36_841),
             &(Bitwise.band(&1.telegraphDamageFlags, 0x5000) == 0)
           )

    {_start, gos} = run(aimed(36_841))
    assert length(gos) > 1

    for {{go, _}, n} <- Enum.with_index(gos, 1) do
      assert [
               %{unit_id: @caster, flags: 1, position: at},
               %{unit_id: @victim, flags: 2, position: target_at}
             ] =
               go.initial_positions

      for {{x, _, z}, {ex, _, ez}} <- [
            {at, caster_unit(n).position},
            {target_at, victim(n).position}
          ] do
        assert_in_delta x, ex, 0.01
        assert_in_delta z, ez, 0.01
      end
    end
  end

  test "in a zone, a creature's plain attack names the player it is cast at and lays its circles there" do
    {zone, world_id} = start_zone()
    start = {1000.0, 10.0, 1000.0}
    id = 56_291_303
    player = enter_player(zone, id, level: 50, position: start, health: 50_000_000, yaw: 1.0)
    guard = spawn_creature(world_id, ahead(start, 0.0, 3.0), level: 50, health: 50_000_000)
    view(guard, zone_state(zone).player_info[player].connection)
    :ok = Instance.update_creature(zone, guard, &Map.put(&1, :attack_override, @fire_storm))
    Instance.creature_enter_combat(zone, guard, player)

    casts = fn packets ->
      for {:server_spell_start, bin} <- packets,
          s = SpellPacketDecode.start(bin),
          s.spell4_id == @fire_storm,
          do: s
    end

    packets = collect(4_000, id)
    assert [cast | _] = casts.(packets), "the creature did not cast"

    assert [%{unit_id: ^guard, flags: 1}, %{unit_id: ^player, flags: 2, position: at}] =
             cast.initial_positions

    assert Telegraph.distance(at, start) < 0.1
    for t <- cast.telegraphs, do: assert({t.attached_unit_id, t.position} == {player, at})
  end
end
