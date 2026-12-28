defmodule BezgelorWorld.Spell.GroundReticleZoneTest do
  @moduledoc """
  Voidspring (Spell4 39134, the Spellslinger's) and Tether Mine (38860, the Stalker's) cast at a point
  through a running zone, as the client casts them (ClientMoveToCast's point, no target unit), and read
  back from the packets the client receives (ServerSpellStart and ServerSpellGo, with the rows' places).

  What the ground reticle row (TelegraphDamage telegraphDamageFlags 0x100, targetTypeFlags 1: Voidspring's
  2112, Tether Mine's 1961) decides in each, from the client's tables:

    * Voidspring: its own cast has a Proxy (26) aimed at the primary target, the field unit at the point,
      which casts the field spell 39261, and a Fluff row (17) aimed at the telegraph targets. The reticle row
      2112 (10 m) is the cast's only row that holds units, so it decides who the Go packet shows under the
      Fluff row, and nothing else. It decides no heal: the heal is the field's (39261, rows 2116 and the
      hidden 2118, both flag 8; Proxy 39264 for the units in them). On main and here that heal runs round
      the caster, not round the point (a unit 12 m off is not healed, the caster and a unit beside him
      are). `Caster.telegraphs/3` puts a flag 8 row at the point only for a type 4 spell, and 39261 is type
      8. That is not this change and is not tested here.
    * Tether Mine: a SummonTrap row (106) at the primary target, the field unit, which places the mine; the
      mine's Tether (38861) takes a unit within 5 m of it. Its telegraph rows serve a Fluff row only: 1962
      (flag 2) is at the point already on main, 1961 (the reticle) was at the caster, 10894 (flag 1, no
      reticle flag) stays at the caster. The changed row decides no hit: it is the place the Go packet gives it.
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorWorld.Test.SpellPacketDecode, as: Decode
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @character_id 4378
  @exile 167
  @voidspring 39_134
  @voidspring_row 2112
  @tether_mine 38_860
  @tether 38_861
  @tether_reticle 1961
  @tether_field_row 1962
  @tether_caster_row 10_894
  @fluff_effect 159_733
  @tether_fluff_effect 84_109

  @pos {100.0, 0.0, 100.0}
  # 12 m east of the player, inside both spells' range (25 m, 20 m) and beyond the caster's circles.
  @point {112.0, 0.0, 100.0}
  # At the player's feet, 4 m west of him: inside a circle at the player, 16 m from the point.
  @feet {96.0, 0.0, 100.0}

  setup do
    world_id = 963_000 + System.unique_integer([:positive])
    {:ok, _} = InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "Test"})
    on_exit(fn -> InstanceSupervisor.stop_instance(world_id, 1) end)
    {:ok, zone: {world_id, 1}}
  end

  defp fake_connection do
    test = self()

    spawn_link(fn ->
      loop = fn loop ->
        receive do
          {:"$gen_cast", {:send_packet, opcode, data}} -> send(test, {:sent, opcode, data})
          _other -> :ok
        end

        loop.(loop)
      end

      loop.(loop)
    end)
  end

  defp enter(zone, class) do
    player = %Entity{
      guid: EntityId.player(@character_id),
      type: :player,
      name: "Tester",
      level: 12,
      position: @pos,
      rotation: {0.0, 0.0, 0.0},
      health: 900,
      max_health: 900
    }

    character = %BezgelorDb.Schema.Character{
      id: @character_id,
      name: "Tester",
      class: class,
      race: 1,
      level: 12,
      total_xp: 20_000,
      faction_id: @exile
    }

    :ok = Instance.enter(zone, player, character, fake_connection())
    EntityId.player(@character_id)
  end

  # A creature of `faction` that starts no fight (170 hostile to the Exile player, 167 his own).
  defp spawn_unit(zone, position, faction) do
    {:ok, guid} = Instance.spawn_creature(zone, 1, position)

    :ok =
      Instance.update_creature(zone, guid, fn c ->
        entity =
          %{c.entity | health: 800, max_health: 1000, position: position}
          |> Map.put(:properties, %{33 => 0.0, 101 => 0.0, 58 => 0.0, 164 => 0.0})

        c
        |> Map.put(:entity, entity)
        |> Map.put(:spawn_def, %{faction1: faction, faction2: faction, entity_type: 0})
        |> Map.put(:script_flags, %{passive: true})
      end)

    guid
  end

  defp collect(acc \\ [], wait \\ 1_000) do
    receive do
      {:sent, op, data} -> collect([{op, data} | acc], wait)
    after
      wait -> Enum.reverse(acc)
    end
  end

  defp cast(zone, guid, spell4_id) do
    Instance.cast_spell(zone, guid, %{
      spell4_id: spell4_id,
      client_cast_id: 3,
      ground_position: @point
    })
  end

  # The ServerSpellGo of each cast of `spell4_id` in `packets` (a cast's Go has its Start's id).
  defp gos(packets, spell4_id) do
    ids =
      for {:server_spell_start, bin} <- packets,
          s = Decode.start(bin),
          s.spell4_id == spell4_id,
          do: s.server_unique_id

    for {:server_spell_go, bin} <- packets,
        go = Decode.go(bin),
        go.server_unique_id in ids,
        do: go
  end

  defp entries(go, guid), do: Enum.filter(go.targets, &(&1.unit_id == guid))

  test "Voidspring cast 12 m away: the Go packet shows the unit at the point under its Fluff row, not the unit at the thrower's feet",
       %{zone: zone} do
    guid = enter(zone, 7)
    at_point = spawn_unit(zone, {113.0, 0.0, 101.0}, @exile)
    at_feet = spawn_unit(zone, @feet, @exile)
    _ = collect()

    cast(zone, guid, @voidspring)
    packets = collect([], 1_500)

    assert [go] = gos(packets, @voidspring)

    # The reticle row (10 m) is at the point, in the packet as well as in the hit.
    assert %{position: @point} = Enum.find(go.telegraphs, &(&1.telegraph_id == @voidspring_row))

    assert [%{effects: [%{spell4_effect_id: @fluff_effect}]}] = entries(go, at_point)
    assert entries(go, at_feet) == []
  end

  test "Tether Mine cast 12 m away: its rows' places in the Go packet; a foe at the point is shown once and tethered, one at the feet is not",
       %{zone: zone} do
    guid = enter(zone, 5)
    foe = spawn_unit(zone, {113.0, 0.0, 100.0}, 170)
    at_feet = spawn_unit(zone, @feet, 170)
    _ = collect()

    cast(zone, guid, @tether_mine)
    burst = collect([], 2_500)

    assert [go] = gos(burst, @tether_mine)
    positions = Map.new(go.telegraphs, &{&1.telegraph_id, &1.position})
    assert positions[@tether_field_row] == @point
    # The changed row: at the point (on main it was under the Stalker).
    assert positions[@tether_reticle] == @point
    # A row with the caster's flag and no reticle flag stays where it was.
    assert positions[@tether_caster_row] == @pos

    # The foe at the point stands in two of the circles at the point (1961, 1962): one entry, one Fluff row.
    assert [%{effects: [%{spell4_effect_id: @tether_fluff_effect}]}] = entries(go, foe)

    # What hits is the mine at the point: it took the foe there and not the one at the thrower's feet
    # (the Go packet's caster row 10894 still holds the feet, on main as well: the Fluff row is all it carries).
    assert [tether] = gos(burst, @tether)
    assert entries(tether, foe) != []
    assert entries(tether, at_feet) == []

    foe_unit = Instance.get_creature(zone, foe)
    assert Enum.any?(Map.values(foe_unit.auras), &(&1.spell4_id == @tether))
    feet_unit = Instance.get_creature(zone, at_feet)
    refute Enum.any?(Map.values(Map.get(feet_unit, :auras, %{})), &(&1.spell4_id == @tether))
  end
end
