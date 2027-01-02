defmodule BezgelorWorld.Zone.SandstormsTest do
  @moduledoc """
  The Sandstorms of southern Malgrave (Creature2 44545; GitHub #3736, #4053) stood there and did nothing: no circle, no
  damage, no throw. Each carries the client's "Sandstorm - Knockback & Damage - Aura 1" (Spell4 63813).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorCore.{AI, Entity, EntityId}
  alias BezgelorData.{StandingAuras, Store}
  alias BezgelorProtocol.CreatureView
  alias BezgelorWorld.CombatCase
  alias BezgelorWorld.Zone.Hazards

  @sandstorm 44_545
  @aura 63_813
  @friendly_to_all 219
  @forced_move 3
  @damage 8
  @falling_damage 134

  defp row(type), do: Enum.find(Store.get_spell4_effects(@aura), &(&1.effectType == type))

  test "the aura has an 8 m circle, throws, spares the fall and hurts at the landing" do
    assert [%{param00: 8.0}] = Store.get_spell4_telegraphs(@aura)
    assert %{dataBits00: 4, dataBits03: 2_500, targetFlags: 4} = row(@forced_move)
    assert %{delayTime: 2_500, targetFlags: 4} = row(@damage)
    assert %{dataBits00: @falling_damage, durationTime: 3_000} = row(11)
  end

  test "who sees a Sandstorm is shown its circle with it, which is never finished" do
    guid = EntityId.build(:creature, 900_001)

    storm = %Entity{
      guid: guid,
      type: :creature,
      creature_id: @sandstorm,
      position: {1.0, 2.0, 3.0},
      rotation: {0.0, 0.0, 0.0}
    }

    packets = CreatureView.standing_aura_packets(%{entity: storm})

    assert Enum.map(packets, &elem(&1, 0)) == [
             :server_spell_finish,
             :server_spell_start,
             :server_spell_go
           ]
  end

  test "it takes who comes into its circle once, and again when they come back" do
    guid = EntityId.build(:creature, 900_001)
    player = EntityId.player(92)
    at = {1_000.0, 10.0, 1_000.0}

    storm = %{
      entity: %Entity{
        guid: guid,
        type: :creature,
        creature_id: @sandstorm,
        position: at,
        health: 100,
        max_health: 100
      },
      ai: AI.new(at, wander_enabled: false)
    }

    near = fn m ->
      %{
        player => %{
          position: {1_000.0 + m, 10.0, 1_000.0},
          alive?: true,
          hit_radius: 1.0,
          faction: 167
        }
      }
    end

    # (7 m and the player's own 1 m: whoever sets it off stands in the 8 m circle)
    assert {^storm, []} = Hazards.cast(storm, near.(8.1), 0)

    assert {caught, [{^guid, %{spell4_id: @aura, target_id: ^guid}}]} =
             Hazards.cast(storm, near.(7.9), 0)

    assert StandingAuras.get(@sandstorm) == @aura

    assert {caught, []} = Hazards.cast(caught, near.(3.0), 5_000)
    assert {free, []} = Hazards.cast(caught, near.(37.0), 6_000)
    assert {_, [{^guid, %{spell4_id: @aura}}]} = Hazards.cast(free, near.(5.0), 7_000)
  end

  test "in a zone: it throws a player who stands in it, who is hurt once, 2.5 s later" do
    {world, 1} = zone = start_zone(scripts: [])
    conn = connection()
    player = enter(zone, conn, health: 20_000, luck: false)
    collect_packets(300)
    full = health(zone, player)

    # (out of its reach until the player's client sees it, or the throw could come before)
    spot = {25.0, 0.0, 0.0}

    storm =
      CombatCase.spawn_creature(world, spot,
        creature_id: @sandstorm,
        faction: @friendly_to_all,
        level: 41
      )

    CombatCase.view(storm, conn)
    cast = StandingAuras.cast_id(storm)
    CombatCase.move(zone, player, {20.0, 0.0, 0.0})

    assert eventually(fn -> is_map_key(player_info(zone, player), :fall_thrown) end, 5_000),
           "not thrown"

    thrown = System.monotonic_time(:millisecond)

    # Its entry stays on the player: taken off at once, it would end the throw and the safe fall at the client.
    packets = collect_packets_for(1_000)
    assert health(zone, player) == full, "hurt before the landing"
    of_cast = for {op, <<^cast::little-32, _::bits>>} <- packets, do: op
    assert :server_spell_go in of_cast
    refute :server_spell_buff_remove in of_cast

    assert eventually(fn -> health(zone, player) < full end, 4_000), "no damage"
    assert System.monotonic_time(:millisecond) - thrown > 1_500
    left = health(zone, player)

    # (nobody moves the player of a test, who stands in the circle still: it does not take them again)
    collect_packets_for(3_500)
    assert health(zone, player) >= left
    assert script_errors(zone) == []
  end

  defp health(zone, guid) do
    {:ok, %Entity{health: health}} = Instance.get_entity(zone, guid)
    health
  end

  defp player_info({world, instance}, guid),
    do: GenServer.call(Instance.via_tuple(world, instance), :get_state).player_info[guid]
end
