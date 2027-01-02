defmodule BezgelorWorld.E2E.CreatureHitTimingSessionTest do
  @moduledoc """
  When a creature hits a player, the player's client hears its new health when the blow
  connects (owner report 57: "taking damage but it's reflected on my health after a second or
  two").

  A headless client over the real protocol stands next to a yeti that attacks it. The client
  shows a melee hit's number, and makes its combat log line, when the swing reaches its Hit
  animation event (0x1405d77a0 sets the delay, 0x140563a00 and 0x140563930 hold the line and the
  number for it), so the server holds the hit until then (`BezgelorWorld.Spell.HitTiming`: the
  yeti's Default_Attack_L2R reaches its Hit 533 ms in). For every swing the test times, where the
  client reads them off the socket:

    * ServerSpellGo names the target at launch, with the damage amounts left for impact;
    * one ServerSpellEffectResultAnnounce and the ServerPlayerHealthUpdate arrive together
      (within 50 ms), at the swing's Hit time;
    * the result precedes ServerSpellFinish and supplies the hit's combat log entry.

  (Measured 2026-10-21, before the fix: the health update 0-3 ms after the combat log, both in
  one burst with ServerSpellStart, ServerSpellGo and ServerSpellFinish, so the bar dropped at the
  start of the swing and the number came 533 ms later. See docs/research/2026-10-22-hit-timing.md.
  The server used to send a ServerCombatLog entry with the health update too, which the client
  logged a second time, without the spell.)
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.EntityId
  alias BezgelorDb.{Accounts, Characters, Realms}
  alias BezgelorProtocol.{PacketReader, PacketWriter, TcpListener}
  alias BezgelorWorld.{CreatureManager, TestClient}
  alias BezgelorWorld.Spell.HitTiming
  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.Instance

  import BezgelorWorld.TestHelpers, only: [creatures_only_swing: 1]

  @moduletag timeout: 300_000

  # Northern Wilds (world 426), near the yetis.
  @position {4150.8, -724.1, -5382.8}
  @yetis [11945, 11948, 51126]
  @zone {426, 1}
  # The health update may trail its result by no more than this (ms).
  @together_ms 50
  # How far a hit may come from its Hit time, either side (ms): the zone's timer and the socket.
  @slack_ms 100

  setup_all do
    {:ok, _} =
      TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_hit_timing_listener
      )

    on_exit(fn -> TcpListener.stop(:e2e_hit_timing_listener) end)
    {:ok, port: TcpListener.get_port(:e2e_hit_timing_listener)}
  end

  setup do
    # A yeti's ability (11945's Spell4 55635) hits in phases, each with a Go of its own, some on nobody. This module
    # is about the swings.
    creatures_only_swing(@zone)

    email = "hit#{System.unique_integer([:positive])}@test.com"
    {:ok, account} = Accounts.create_account(email, "password123")
    session_key = :crypto.strong_rand_bytes(16)
    {:ok, account} = Accounts.update_session_key(account, Base.encode16(session_key))

    realm =
      List.first(Realms.list_realms()) ||
        elem(
          Realms.create_realm(%{name: "E2E", address: "127.0.0.1", port: 24000, type: :pve}),
          1
        )

    {x, y, z} = @position

    {:ok, character} =
      Characters.create_character(account.id, %{
        realm_id: realm.id,
        name: "Struck#{System.unique_integer([:positive])}",
        sex: 0,
        race: 1,
        class: 4,
        level: 6,
        faction_id: 167,
        world_id: 426,
        world_zone_id: 647,
        location_x: x,
        location_y: y,
        location_z: z
      })

    {:ok, account: account, email: email, session_key: session_key, character: character}
  end

  test "the health and the announced result come together when the swing connects", ctx do
    client = enter_world(ctx)
    guid = EntityId.player(ctx.character.id)
    yeti = yeti_in_front(guid, 3.0)
    :ok = Instance.creature_enter_combat(@zone, yeti.guid, guid)

    # The oracle is not run on these packets: its checks would hold up the socket reads
    # the times are taken from (every opcode here is oracle-checked by other tests).
    client = %{TestClient.timestamps(client) | oracle?: false}
    {client, packets} = TestClient.collect(client, 9_000)
    {_client, arrivals} = TestClient.take_arrivals(client)
    TestClient.close(client)

    assert length(packets) == length(arrivals)

    timeline =
      Enum.zip_with(packets, arrivals, fn {name, data}, {name, at} -> {name, data, at} end)

    hits = swings(timeline, yeti.guid, guid)

    assert length(hits) >= 2,
           "too few hits to measure: #{inspect(Enum.map(arrivals, &elem(&1, 0)) |> Enum.frequencies())}"

    for %{spell4: spell4, go: go, targets: targets, results: results, logs: logs, health: health} <-
          hits do
      expected =
        HitTiming.animation_ms(%{id: spell4}, %{type: :creature, display_info: yeti.display_info})

      assert expected > 0, "spell #{spell4}: no Hit time for the yeti's model"
      assert [%{effects: [_ | _] = effects}] = targets
      assert Enum.all?(effects, &is_nil(&1.damage)), "spell #{spell4}: Go contains damage"
      assert [{result, damage}] = results, "spell #{spell4}: expected one result before Finish"
      assert damage.adjusted_damage + damage.absorbed_amount + damage.shield_absorb_amount > 0
      assert logs == [], "spell #{spell4}: duplicate primary damage log"
      assert abs(health - result) <= @together_ms, "health #{health - result} ms off its result"

      assert abs(health - go - expected) <= @slack_ms,
             "spell #{spell4}: health #{health - go} ms after the Go, the swing's Hit is at #{expected} ms"
    end
  end

  # Each swing's Go, its matching result and the player's next health update. The
  # result must reach the client before Finish removes the cast.
  defp swings(timeline, yeti, player) do
    timeline
    |> Enum.with_index()
    |> Enum.flat_map(fn
      {{:server_spell_start, data, _at}, i} ->
        case start_of(data) do
          {cast_id, spell4, ^yeti} ->
            # Up to the yeti's next swing: a swing that missed or was dodged has no health update.
            rest =
              timeline
              |> Enum.drop(i + 1)
              |> Enum.take_while(fn
                {:server_spell_start, next, _} -> not match?({_, _, ^yeti}, start_of(next))
                _ -> true
              end)

            after_go =
              Enum.drop_while(rest, fn packet ->
                not match?({:server_spell_go, <<^cast_id::little-32, _::binary>>, _}, packet)
              end)

            before_finish =
              Enum.take_while(after_go, fn packet ->
                not match?({:server_spell_finish, <<^cast_id::little-32, _::binary>>, _}, packet)
              end)

            with [{_, go_data, go} | _] <- after_go,
                 {_, _, health} <-
                   Enum.find(after_go, &match?({:server_player_health_update, _, _}, &1)) do
              targets = Enum.filter(SpellPacketDecode.go(go_data).targets, &(&1.unit_id == player))
              results = Enum.flat_map(before_finish, &result_for(&1, cast_id, player))
              logs = for {:server_combat_log, <<_::2, 3::6, _::binary>>, _} = log <- after_go, do: log

              [%{spell4: spell4, go: go, targets: targets, results: results, logs: logs, health: health}]
            else
              _ -> []
            end

          _ ->
            []
        end

      _ ->
        []
    end)
  end

  defp result_for({:server_spell_effect_result_announce, data, at}, cast_id, player) do
    case SpellPacketDecode.effect_result_announce(data) do
      %{server_unique_id: ^cast_id, target_id: ^player, results: results} ->
        Enum.map(results, &{at, &1})

      _ ->
        []
    end
  end

  defp result_for(_packet, _cast_id, _player), do: []

  # ServerSpellStart: cast id, Spell4 (18 bits), root and parent (18 bits each), caster.
  defp start_of(data) do
    r = PacketReader.new(data)
    {:ok, id, r} = PacketReader.read_uint32(r)
    {:ok, spell4, r} = PacketReader.read_bits(r, 18)
    {:ok, _root, r} = PacketReader.read_bits(r, 18)
    {:ok, _parent, r} = PacketReader.read_bits(r, 18)
    {:ok, caster, _} = PacketReader.read_uint32(r)
    {id, spell4, caster}
  end

  defp enter_world(ctx) do
    client =
      ctx.port
      |> TestClient.connect()
      |> TestClient.skip_oracle([:server_entity_command])
      |> TestClient.hello_realm(ctx.account.id, ctx.session_key, ctx.email)
      |> TestClient.send_packet(:client_character_list, <<>>)
      |> TestClient.expect(:server_character_list)
      |> elem(0)

    select =
      PacketWriter.new()
      |> PacketWriter.write_uint64(ctx.character.id)
      |> PacketWriter.to_binary()

    client = TestClient.send_packet(client, :client_character_select, select)
    {client, _} = TestClient.expect(client, :server_player_create, 120_000)
    client = TestClient.send_packet(client, :client_entered_world, <<647::little-16>>)
    {client, _} = TestClient.expect(client, :server_player_entered_world, 180_000)
    {client, _} = TestClient.collect(client, 500)
    TestClient.clear(client)
  end

  # A live yeti moved `distance` in front of the player, standing still, with health to spare.
  defp yeti_in_front(player, distance) do
    {:ok, entity} = Instance.get_entity(@zone, player)
    {x, y, z} = entity.position

    yaw =
      case entity.rotation do
        {yaw, _, _} when is_number(yaw) -> yaw
        _ -> 0.0
      end

    front = {x - :math.sin(yaw) * distance, y, z - :math.cos(yaw) * distance}

    yeti =
      CreatureManager.get_creatures_in_range(426, @position, 200.0)
      |> Enum.find(&(&1.entity.creature_id in @yetis and &1.entity.health > 0))

    assert yeti, "no live yeti near the test position"

    :ok =
      Instance.update_creature(@zone, yeti.entity.guid, fn c ->
        %{
          c
          | entity: %{c.entity | position: front, health: 1_000_000, max_health: 1_000_000},
            ai: BezgelorCore.AI.new(front, wander_enabled: false)
        }
      end)

    yeti.entity
  end
end
