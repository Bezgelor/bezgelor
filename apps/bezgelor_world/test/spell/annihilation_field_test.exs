defmodule BezgelorWorld.Spell.AnnihilationFieldTest do
  @moduledoc """
  Annihilation's channeled field (Spell4Base 25820, 3 s, a pulse every 500 ms) stands where the Medic cast it.

  Its two rows (TelegraphDamage 8928 and 8929) have telegraphDamageFlags 0x4000 and targetTypeFlags 0x8: the client
  draws them only at a TelegraphPositions entry for that row and unit 0 (WildStar64.exe 0x140547091). So the
  ServerSpellStart names both, and every ServerSpellGo names the caster where the cast began, however they walk.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorCore.Telegraph
  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{Caster, CastMethod, PlayerProperties}
  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.Instance

  @press 42_892
  @tiers [41_624, 60_033, 60_036, 60_037, 60_038, 60_068, 60_069, 60_070, 60_071]
  @field 41_624
  # Spell4 25537: a Channeled cast (3 s cast, 5 s channel) whose telegraph is on the caster.
  @caster_channel 25_537

  @pos {-3691.06, -910.99, -6220.0}
  @yaw :math.pi() / 2

  defp medic do
    %{
      guid: 0x2000_0001,
      type: :player,
      entity_type: 20,
      position: @pos,
      rotation: {@yaw, 0.0, 0.0},
      hit_radius: 1.0,
      faction: 166,
      level: 50,
      health: 5_000,
      max_health: 5_000,
      shield: 0,
      max_shield: 0,
      properties: PlayerProperties.base(4, 50) |> Map.put(35, 100.0) |> Map.put(36, 100.0),
      alive?: true,
      class: 4,
      vitals: %{},
      abilities: [],
      action_set: [],
      auras: []
    }
  end

  defp foe(n, position) do
    %{
      guid: 0x4000_0000 + n,
      type: :creature,
      entity_type: 0,
      position: position,
      rotation: {0.0, 0.0, 0.0},
      hit_radius: 1.0,
      faction: 171,
      level: 50,
      health: 50_000,
      max_health: 50_000,
      shield: 0,
      max_shield: 0,
      properties: %{},
      alive?: true,
      vitals: %{}
    }
  end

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

  # The caster after `n` pulses: 5 m further along +X each, and turning.
  defp walked(unit, n) do
    {x, y, z} = unit.position
    %{unit | position: {x + 5.0 * n, y, z}, rotation: {@yaw - 0.3 * n, 0.0, 0.0}}
  end

  # The channel's start and, for each pulse, its Go and the guids it damaged; the caster walks and turns.
  defp channel(spell4_id, foes) do
    unit = medic()

    {caster, actions} =
      Caster.cast(Caster.new(), %{spell4_id: spell4_id, user_initiated: false}, unit, 0)

    [start] = for {_, :server_spell_start, bin} <- actions, do: SpellPacketDecode.start(bin)
    [id] = for {:schedule, _, id} <- actions, do: id
    {:ok, spell4} = Store.get(:spells, spell4_id)

    {pulses, _} =
      CastMethod.schedule(spell4, spell4.cast_time).steps
      |> Enum.with_index()
      |> Enum.map_reduce(caster, fn {step, n}, caster ->
        {caster, actions} = Caster.execute(caster, id, walked(unit, n), step.at, world(foes))

        [go] =
          for {_, :server_spell_go, bin} <- actions,
              go = SpellPacketDecode.go(bin),
              go.server_unique_id == start.server_unique_id,
              do: go

        {{go, for({:damage, guid, _, _} <- actions, uniq: true, do: guid)}, caster}
      end)

    {start, pulses}
  end

  defp assert_near({x, y, z}, {ex, ey, ez}) do
    assert_in_delta x, ex, 0.01
    assert_in_delta y, ey, 0.01
    assert_in_delta z, ez, 0.01
  end

  test "the data: every tier is a channel of two field rows drawn at sent positions" do
    for tier <- @tiers do
      rows = Store.get_spell4_telegraphs(tier)

      assert Enum.sort(for r <- rows, do: {r.id, r.telegraphDamageFlags, r.targetTypeFlags}) ==
               [{8928, 0x4200, 8}, {8929, 0x4200, 8}]
    end
  end

  test "every tier's start names both rows, for unit 0, with their offsets" do
    for tier <- @tiers do
      {start, _pulses} = channel(tier, [])

      assert [%{telegraph_id: 8928} = left, %{telegraph_id: 8929} = right] =
               Enum.sort_by(start.telegraphs, & &1.telegraph_id)

      assert {left.attached_unit_id, right.attached_unit_id} == {0, 0}
      assert_near(left.position, {-3692.06, -910.99, -6216.5})
      assert_near(right.position, {-3692.06, -910.99, -6223.5})
      for t <- [left, right], do: assert_in_delta(t.yaw, @yaw, 0.001)
    end
  end

  test "every pulse names the Medic where the cast began, while they walk and turn" do
    for tier <- @tiers do
      {_start, pulses} = channel(tier, [])
      assert length(pulses) == 7

      for {go, _hurt} <- pulses do
        assert [%{unit_id: 0x2000_0001, position: position, yaw: yaw}] = go.initial_positions
        assert_near(position, @pos)
        assert_in_delta yaw, @yaw, 0.001
      end
    end
  end

  test "the field hits who stands where it was cast, not who stands where the Medic walked to" do
    # Yaw pi/2 faces -X.
    {x, y, z} = @pos
    there = foe(1, {x - 6.0, y, z})
    # Ahead of the Medic at the last pulse, out of the field.
    unit = walked(medic(), 6)
    {yaw, _, _} = unit.rotation
    here = foe(2, Telegraph.point_for_telegraph(unit.position, yaw + :math.pi() / 2, 6.0))

    {_start, pulses} = channel(@field, [there, here])
    assert Enum.map(pulses, &elem(&1, 1)) == List.duplicate([there.guid], 7)
  end

  test "a channel whose telegraph is on the caster still names them where they are, and no telegraph" do
    {start, pulses} = channel(@caster_channel, [])
    assert start.telegraphs == []

    for {{go, _hurt}, n} <- Enum.with_index(pulses) do
      assert [%{position: position}] = go.initial_positions
      assert_near(position, walked(medic(), n).position)
      assert go.telegraphs == []
    end
  end

  test "in a zone, the pressed ability's field stays and keeps hitting after the Medic walks off" do
    {zone, world_id} = start_zone()
    start = {1000.0, 10.0, 1000.0}
    away = {1000.0, 10.0, 1040.0}
    id = 56_291_202
    medic = enter_player(zone, id, class: 4, level: 50, position: start)
    there = spawn_creature(world_id, ahead(start, 0.0, 5.0), level: 50, health: 50_000_000)
    here = spawn_creature(world_id, ahead(away, 0.0, 5.0), level: 50, health: 50_000_000)

    # A foe that is hit would run after the Medic, out of the field.
    for foe <- [there, here],
        do:
          Instance.update_creature(
            zone,
            foe,
            &Map.put(&1, :script_flags, %{stationary: true, passive: true})
          )

    for foe <- [there, here], do: view(foe, zone_state(zone).player_info[medic].connection)

    Instance.change_vital(zone, medic, 6, 4)
    cast(zone, medic, {:spell4, @press}, there)
    before = collect(600, id)
    move(zone, medic, away)
    packets = before ++ collect(3_400, id)

    assert [field] =
             for(
               {:server_spell_start, bin} <- packets,
               s = SpellPacketDecode.start(bin),
               s.spell4_id == @field,
               do: s
             )

    gos =
      for {:server_spell_go, bin} <- packets,
          go = SpellPacketDecode.go(bin),
          go.server_unique_id == field.server_unique_id,
          do: go

    assert length(field.telegraphs) == 2
    assert length(gos) == 7
    assert Enum.uniq(for go <- gos, p <- go.initial_positions, do: p.position) == [start]

    hits =
      for {^medic, foe, @field, _} <-
            SpellPacketDecode.go_hits(packets) ++ SpellPacketDecode.announced_hits(packets),
          do: foe

    assert length(hits) >= 6 and Enum.uniq(hits) == [there], inspect(hits)
  end
end
