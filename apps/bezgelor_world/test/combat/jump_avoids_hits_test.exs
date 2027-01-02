defmodule BezgelorWorld.Combat.JumpAvoidsHitsTest.Spawner do
  @moduledoc false
  use BezgelorWorld.Script

  # A map script the test signals to spawn one hostile creature at a level.
  @impl true
  def on_signal(:spawn, {creature_id, position, level}, _ctx),
    do: [{:spawn, creature_id, position, tag: :boss, level: level, faction: 691}]

  def on_signal(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.Combat.JumpAvoidsHitsTest do
  @moduledoc """
  A jump avoids what the client's rows say it avoids (Prerequisite type 86, `BezgelorWorld.Zone.Jump`), in a zone
  instance: from the client's movement packet to the ticks and the snare of Darkwitch Gurka's Afflicted Soil (44303).
  Thunderfoot's Seismic Tremor is in `test/bezgelor_world/script/skullcano_test.exs`.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.Handler.EntityCommandHandler
  alias BezgelorProtocol.PacketWriter
  alias BezgelorWorld.Script.{Encounter, Registry}
  alias BezgelorWorld.Combat.JumpAvoidsHitsTest.Spawner
  alias BezgelorWorld.Zone.Jump

  @moduletag timeout: 120_000

  @gurka 33_049
  @soil 44_303
  @snare 21
  @hp 10_000_000
  @boss_at {0.0, 0.0, 0.0}

  # The client's movement state flags: 0x2 moving, 0x40 in a jump, 0x100 on the ground.
  @take_off 0x42

  # -- the movement packet -------------------------------------------------------------------

  # SetTime + SetState, as the client sends a state that changed while the place did not.
  defp state_payload(flags) do
    PacketWriter.new()
    |> PacketWriter.write_uint32(1)
    |> PacketWriter.write_uint32(2)
    |> PacketWriter.write_bits(0, 5)
    |> PacketWriter.write_uint32(1)
    |> PacketWriter.write_bits(24, 5)
    |> PacketWriter.write_uint32(flags)
    |> PacketWriter.flush_bits()
    |> PacketWriter.to_binary()
  end

  defp connection_state({world_id, instance}, guid) do
    %{
      session_data: %{
        world_id: world_id,
        instance_id: instance,
        entity_guid: guid,
        entity: %BezgelorCore.Entity{
          guid: guid,
          type: :player,
          position: @boss_at,
          rotation: {0.0, 0.0, 0.0}
        }
      }
    }
  end

  defp info(zone, player), do: zone_state(zone).player_info[player]

  defp zone_state({zone_id, instance_id}),
    do: :sys.get_state(Instance.via_tuple(zone_id, instance_id))

  test "a packet with only a SetState starts and ends the jump in the zone" do
    zone = start_zone()
    player = enter(zone, connection())
    refute Jump.jumping?(info(zone, player)[:jump])

    {:ok, state} =
      EntityCommandHandler.handle(state_payload(@take_off), connection_state(zone, player))

    assert %{landed_at: nil} = jump = info(zone, player)[:jump]
    assert Jump.jumping?(jump, jump.since)

    {:ok, _state} = EntityCommandHandler.handle(state_payload(0x102), state)
    assert %{landed_at: at} = info(zone, player)[:jump]
    assert is_integer(at)
  end

  test "an in-world teleport ends the jump: it does not go on where the player arrives" do
    zone = start_zone()
    player = enter(zone, connection())
    Instance.player_state(zone, player, @take_off)
    assert Jump.jumping?(info(zone, player)[:jump])

    Instance.player_relocated(zone, player, {200.0, 0.0, 200.0}, {0.0, 0.0, 0.0})
    refute Jump.jumping?(info(zone, player)[:jump])

    # The next jump the client reports is one again.
    Instance.player_state(zone, player, 0x102)
    Instance.player_state(zone, player, @take_off)
    assert Jump.jumping?(info(zone, player)[:jump])
  end

  # -- a hit that lands later than its cast --------------------------------------------------

  # The hit of `boss` on `player` lands: 100 damage that asks for the ground.
  defp land({zone_id, instance_id} = zone, boss, player) do
    landed = [{:if_jumping, player, false}, {:damage, player, 100, nil}]

    send(
      GenServer.whereis(Instance.via_tuple(zone_id, instance_id)),
      {:creature_spell_impact, boss, player, landed, nil}
    )

    # (the zone has worked through it)
    _ = zone_state(zone)
  end

  test "a late hit asks for the jump when it lands: a jump in between avoids it, one that is over does not" do
    zone = start_zone(scripts: [{:map, :all, Spawner, nil}])
    player = in_soil(zone, 7_703, {0.0, 0.0, -2.0})
    Instance.scripts(zone, {:signal_maps, :spawn, {@gurka, {0.0, 0.0, 60.0}, 25}})

    boss =
      eventually(fn -> List.first(creatures_of(zone, @gurka, {0.0, 0.0, 60.0}, 5.0)) end, 3_000)

    assert boss, "no creature"
    boss = boss.entity.guid

    land(zone, boss, player)
    on_the_ground = health(zone, player)
    assert on_the_ground < @hp

    # Off the ground after the cast, still up at the hit.
    Instance.player_state(zone, player, @take_off)
    land(zone, boss, player)
    assert health(zone, player) >= on_the_ground

    # The landing, and the 125 ms it still counts.
    Instance.player_state(zone, player, 0x102)
    Process.sleep(Jump.landing_ms() + 25)
    before = health(zone, player)
    land(zone, boss, player)
    assert health(zone, player) < before
  end

  # -- Afflicted Soil --------------------------------------------------------------------------

  defp soil_spec do
    spec =
      Registry.lookup(:creature, @gurka)
      |> Enum.find_value(fn {m, s} -> if m == Encounter, do: s end)

    assert spec, "no encounter bound to #{@gurka}"

    ability = Enum.find(spec.abilities, &(&1.name == "Afflicted Soil"))

    %{
      spec
      | abilities: [
          %{ability | index: 0, first_ms: 500, every_ms: 60_000, jitter_ms: 0, phases: nil}
        ],
        auto_attack: false,
        stationary: true
    }
  end

  defp in_soil(zone, id, position) do
    player =
      enter(zone, connection(),
        id: id,
        position: position,
        health: @hp,
        luck: false,
        character: [level: 25]
      )

    :ok = Instance.update_entity(zone, player, &%{&1 | health: @hp, max_health: @hp})
    player
  end

  defp health(zone, player), do: elem(Instance.get_entity(zone, player), 1).health

  defp snared?(zone, player),
    do:
      Enum.any?(info(zone, player)[:auras] || %{}, fn {_, aura} ->
        aura.spell4_id == @soil and Map.get(aura, :cc_state) == @snare
      end)

  # How often each player's health went down in `ms`, read every 10 ms.
  defp hits(zone, players, ms) do
    last = Map.new(players, &{&1, health(zone, &1)})
    sample(zone, last, Map.new(players, &{&1, 0}), System.monotonic_time(:millisecond) + ms)
  end

  defp sample(zone, last, counts, deadline) do
    if System.monotonic_time(:millisecond) >= deadline do
      counts
    else
      Process.sleep(10)
      now = Map.new(last, fn {player, _} -> {player, health(zone, player)} end)

      counts =
        Map.new(counts, fn {player, n} ->
          {player, if(now[player] < last[player], do: n + 1, else: n)}
        end)

      sample(zone, now, counts, deadline)
    end
  end

  test "Afflicted Soil: its ticks and its snare are on who stands in it, not on who is in a jump, for 2 s at most" do
    zone =
      start_zone(
        scripts: [{:map, :all, Spawner, nil}, {:creature, [@gurka], Encounter, soil_spec()}]
      )

    # Both in the circle round her (4 m).
    standing = in_soil(zone, 7_701, {0.0, 0.0, -2.0})
    jumper = in_soil(zone, 7_702, {1.0, 0.0, -2.0})
    Instance.scripts(zone, {:signal_maps, :spawn, {@gurka, @boss_at, 25}})
    boss = eventually(fn -> List.first(creatures_of(zone, @gurka, @boss_at, 5.0)) end, 3_000)
    assert boss, "the boss did not spawn: #{inspect(script_errors(zone), limit: 3)}"
    {:ok, :damaged, _} = damage(zone, boss.entity.guid, standing, 1)

    assert eventually(
             fn -> health(zone, standing) < @hp and health(zone, jumper) < @hp end,
             6_000
           ),
           "no tick"

    # The control row of the spell, which asks the same.
    assert eventually(fn -> snared?(zone, standing) and snared?(zone, jumper) end, 2_000),
           "no snare on the ground"

    took_off = System.monotonic_time(:millisecond)
    Instance.player_state(zone, jumper, @take_off)

    # (a tick under way may still land; the snare runs out two ticks of 250 ms after the last one that put it on)
    Process.sleep(700)
    in_the_air = hits(zone, [standing, jumper], 600)
    assert in_the_air[standing] >= 2, "standing: #{in_the_air[standing]} ticks"
    assert in_the_air[jumper] == 0, "in a jump: #{in_the_air[jumper]} ticks"
    assert snared?(zone, standing)
    refute snared?(zone, jumper)

    # No landing is reported (a glide): the jump is over after 2 s all the same.
    floating = hits(zone, [jumper], 2_500)

    assert floating[jumper] >= 2,
           "after #{System.monotonic_time(:millisecond) - took_off} ms: #{floating[jumper]} ticks"
  end
end
