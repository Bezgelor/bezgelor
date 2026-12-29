defmodule BezgelorWorld.Spell.LastStandZoneTest do
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorProtocol.{PacketReader, PacketWriter}
  alias BezgelorProtocol.Packets.World.{ClientCommitAmpSpec, ServerCombatLog}
  alias BezgelorWorld.Ability.Persistence
  alias BezgelorWorld.AmpWire
  alias BezgelorWorld.Zone.Instance

  @stalker_id 77_383
  @amp 822
  @last_stand 41_079
  @heal 41_080
  @marker 43_435

  setup do
    {zone, _} = start_zone()
    :ok = Persistence.reset(@stalker_id)
    on_exit(fn -> Persistence.reset(@stalker_id) end)
    guid = enter_player(zone, @stalker_id, class: 5, level: 50, health: 100_000)
    {:ok, zone: zone, guid: guid}
  end

  test "Last Stand's aura follows the active AMP set", %{zone: zone, guid: guid} do
    refute aura(zone, guid, @last_stand)
    allocate(zone, guid)

    Instance.spec_request(zone, guid, {:set_spec, 1})

    eventually(fn ->
      info(zone, guid).spec.active == 1 and is_nil(aura(zone, guid, @last_stand))
    end)

    lethal_hit(zone, guid)
    assert {:ok, %{dead?: true}} = Instance.death_admin(zone, guid, :status)
  end

  test "the allocated death save heals the Stalker and the marker blocks the next save", %{
    zone: zone,
    guid: guid
  } do
    allocate(zone, guid)
    lethal_hit(zone, guid)

    assert player(zone, guid).health == 1
    assert {:ok, %{dead?: false}} = Instance.death_admin(zone, guid, :status)
    log = death_save_log(guid)
    assert_receive {:sent, @stalker_id, :server_combat_log, ^log}, 1_000

    held_until = info(zone, guid).death_held_until
    lethal_hit(zone, guid)
    assert player(zone, guid).health == 1
    assert info(zone, guid).death_held_until == held_until

    assert %{effect_id: 91_947, periodic: %{kind: :heal, tick_ms: 500}} =
             eventually(
               fn -> aura(zone, guid, @heal) end,
               2_000,
               "Last Stand heal aura did not land"
             )

    assert_receive {:sent, @stalker_id, :server_combat_log, payload}, 2_000
    assert last_stand_heal?(payload, guid)
    assert player(zone, guid).health > 1

    assert %{effect_id: 99_320, duration: 120_000} =
             eventually(fn -> aura(zone, guid, @marker) end)

    eventually(fn -> System.monotonic_time(:millisecond) >= held_until end)
    assert aura(zone, guid, @last_stand)

    lethal_hit(zone, guid)
    assert {:ok, %{dead?: true}} = Instance.death_admin(zone, guid, :status)
  end

  for spell <- [52_577, 53_455] do
    test "unstuck #{spell} kills without triggering Last Stand", %{zone: zone, guid: guid} do
      allocate(zone, guid)

      Instance.cast_spell(zone, guid, %{
        spell4_id: unquote(spell),
        tier: 1,
        target_id: 0,
        client_cast_id: 1
      })

      assert_receive {:sent, @stalker_id, :server_resurrection_show, _}, 20_000
      assert {:ok, %{dead?: true}} = Instance.death_admin(zone, guid, :status)
      log = death_save_log(guid)
      refute_received {:sent, @stalker_id, :server_combat_log, ^log}
      refute aura(zone, guid, @marker)
    end
  end

  test "Last Stand saves again after the marker expires", %{zone: zone, guid: guid} do
    allocate(zone, guid)
    lethal_hit(zone, guid)

    held_until = info(zone, guid).death_held_until
    marker = eventually(fn -> aura(zone, guid, @marker) end)

    # Let normal zone expiry remove the marker without waiting two minutes.
    {world, instance} = zone

    :sys.replace_state(Instance.via_tuple(world, instance), fn state ->
      put_in(
        state.player_info[guid].auras[marker.effect_unique_id].expires_at,
        System.monotonic_time(:millisecond)
      )
    end)

    eventually(fn ->
      is_nil(aura(zone, guid, @marker)) and System.monotonic_time(:millisecond) >= held_until
    end)

    lethal_hit(zone, guid)
    assert player(zone, guid).health == 1
    assert info(zone, guid).death_held_until > held_until
    assert {:ok, %{dead?: false}} = Instance.death_admin(zone, guid, :status)
  end

  defp allocate(zone, guid) do
    assert [_ | _] = amps = AmpWire.cheapest_set(5, [@amp])
    Instance.spec_request(zone, guid, {:commit_amps, %ClientCommitAmpSpec{amps: amps}})

    assert %{effect_id: 91_939, delay_death: %{mode: 0, spell4_id: @heal, hold_ms: 3_000}} =
             eventually(fn -> aura(zone, guid, @last_stand) end)

    assert @amp in info(zone, guid).spec.sets[0].amps
  end

  defp lethal_hit(zone, guid),
    do: assert({:ok, :killed} = Instance.death_admin(zone, guid, :kill))

  defp info(zone, guid), do: zone_state(zone).player_info[guid]

  defp aura(zone, guid, spell4) do
    zone
    |> info(guid)
    |> Map.get(:auras, %{})
    |> Map.values()
    |> Enum.find(&(&1.spell4_id == spell4))
  end

  defp death_save_log(guid) do
    {:ok, writer} =
      ServerCombatLog.write(
        %ServerCombatLog{
          entry:
            {:delay_death,
             %{
               cast_data: %{
                 caster_id: guid,
                 target_id: 0,
                 spell4_id: @last_stand,
                 combat_result: 8
               }
             }}
        },
        PacketWriter.new()
      )

    PacketWriter.to_binary(writer)
  end

  defp last_stand_heal?(payload, guid) do
    with {:ok, 12, reader} <- PacketReader.read_bits(PacketReader.new(payload), 6),
         {:ok, amount, reader} when amount > 0 <- PacketReader.read_uint32(reader),
         {:ok, _, reader} <- PacketReader.read_uint32(reader),
         {:ok, _, reader} <- PacketReader.read_uint32(reader),
         {:ok, 10, reader} <- PacketReader.read_bits(reader, 8),
         {:ok, ^guid, reader} <- PacketReader.read_uint32(reader),
         {:ok, ^guid, reader} <- PacketReader.read_uint32(reader),
         {:ok, @heal, _reader} <- PacketReader.read_bits(reader, 18) do
      true
    else
      _ -> false
    end
  end
end
