defmodule BezgelorWorld.E2E.GroupSessionTest do
  @moduledoc """
  Groups end to end with two headless clients (two accounts) in Northern
  Wilds: invite, accept, member stats and positions, shared kill credit,
  leave. Every packet either client receives is checked by the real client's
  parser.
  """
  use BezgelorDb.DataCase

  alias BezgelorDb.{Accounts, Characters, Realms, Repo}
  alias BezgelorProtocol.{PacketReader, PacketWriter, TcpListener}
  alias BezgelorWorld.{GroupRun, TestClient}

  @moduletag timeout: 400_000

  @position {4150.8, -724.1, -5382.8}
  @yetis [11945, 11948, 51126]
  @unchecked [:server_entity_create, :server_entity_command, :server_item_add]

  setup_all do
    {:ok, _} =
      TcpListener.start_link(
        # An ephemeral port: parallel test runs on one machine never collide.
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_group_listener
      )

    on_exit(fn -> TcpListener.stop(:e2e_group_listener) end)
    {:ok, port: TcpListener.get_port(:e2e_group_listener)}
  end

  setup do
    {:ok, alpha: player("Alpha"), beta: player("Beta", {4155.0, -724.1, -5382.8})}
  end

  defp player(prefix, {x, y, z} \\ @position) do
    email = "e2e#{System.unique_integer([:positive])}@test.com"
    {:ok, account} = Accounts.create_account(email, "password123")
    session_key = :crypto.strong_rand_bytes(16)
    {:ok, account} = Accounts.update_session_key(account, Base.encode16(session_key))

    realm =
      List.first(Realms.list_realms()) ||
        elem(
          Realms.create_realm(%{name: "E2E", address: "127.0.0.1", port: 24000, type: :pve}),
          1
        )

    # Letters only (character names), unique per run.
    suffix =
      System.unique_integer([:positive])
      |> Integer.to_string()
      |> String.to_charlist()
      |> Enum.map(&(&1 + 49))
      |> to_string()

    {:ok, character} =
      Characters.create_character(account.id, %{
        realm_id: realm.id,
        name: prefix <> suffix,
        sex: 0,
        race: 1,
        class: 1,
        level: 3,
        faction_id: 167,
        world_id: 426,
        world_zone_id: 647,
        location_x: x,
        location_y: y,
        location_z: z
      })

    %{account: account, email: email, session_key: session_key, character: character}
  end

  defp enter(port, p) do
    client =
      port
      |> TestClient.connect()
      # Creatures (hundreds, and their movement) are checked by ClientSessionTest;
      # two clients can't oracle-check them all in time.
      |> TestClient.skip_oracle(@unchecked)
      |> TestClient.hello_realm(p.account.id, p.session_key, p.email)
      |> TestClient.send_packet(:client_character_list, <<>>)
      |> TestClient.expect(:server_character_list)
      |> elem(0)

    select =
      PacketWriter.new() |> PacketWriter.write_uint64(p.character.id) |> PacketWriter.to_binary()

    client = TestClient.send_packet(client, :client_character_select, select)
    {client, _} = TestClient.expect(client, :server_player_create, 30_000)
    client = TestClient.send_packet(client, :client_entered_world, <<647::little-16>>)
    # Every packet goes through the client's parser: entering a zone takes a while.
    {client, _} = TestClient.expect(client, :server_player_entered_world, 60_000)
    {client, _} = TestClient.collect(client, 500)
    TestClient.clear(client)
  end

  defp invite(client, name) do
    payload =
      PacketWriter.new()
      |> PacketWriter.write_wide_string(name)
      |> PacketWriter.write_wide_string("")
      |> PacketWriter.to_binary()

    TestClient.send_packet(client, :client_group_invite, payload)
  end

  defp group_id(<<id::little-64, _::bits>>), do: id

  test "two players group up, see each other's stats, share a kill and leave", ctx do
    a = enter(ctx.port, ctx.alpha)
    b = enter(ctx.port, ctx.beta)
    alpha_id = ctx.alpha.character.id
    beta_id = ctx.beta.character.id

    # Alpha invites Beta: Alpha's group exists at once (just Alpha), Beta is asked.
    a = invite(a, ctx.beta.character.name)
    {a, _join} = TestClient.expect(a, :server_group_join)
    {a, _result} = TestClient.expect(a, :server_group_invite_result)
    {b, received} = TestClient.expect(b, :server_group_invite_received)
    group = group_id(received)
    assert BezgelorWorld.Group.Manager.group_id(alpha_id) == group

    # Beta accepts (ClientGroupInviteResponse: group id, accept bit, u32).
    response =
      PacketWriter.new()
      |> PacketWriter.write_uint64(group)
      |> PacketWriter.write_bits(1, 1)
      |> PacketWriter.write_uint32(0)
      |> PacketWriter.to_binary()

    b = TestClient.send_packet(b, :client_group_invite_response, response)
    {b, _} = TestClient.expect(b, :server_group_join)
    {b, _} = TestClient.expect(b, :server_group_member_stat_update)
    {a, _} = TestClient.expect(a, :server_group_member_add)
    {a, _} = TestClient.expect(a, :server_group_member_stat_update)
    {a, _} = TestClient.expect(a, :server_group_invite_result)
    {a, _} = TestClient.expect(a, :server_entity_group_association)
    assert BezgelorWorld.Group.Manager.members(beta_id) == [alpha_id, beta_id]

    # Party chat (ClientChat channel 7): Beta hears Alpha.
    party =
      PacketWriter.new()
      |> PacketWriter.write_bits(7, 14)
      |> PacketWriter.write_uint64(0)
      |> PacketWriter.write_wide_string("hello group")
      |> PacketWriter.write_bits(0, 5)
      |> PacketWriter.write_uint16(0)
      |> PacketWriter.to_binary()

    a = TestClient.send_packet(a, :client_chat, party)
    {a, _} = TestClient.expect(a, :server_chat_accept)
    {b, _} = TestClient.expect(b, :server_chat)

    # Positions go out each second; Beta's health change reaches Alpha.
    {a, _} = TestClient.expect(a, :server_group_position_update, 5_000)
    beta_guid = BezgelorCore.EntityId.player(beta_id)
    :ok = BezgelorWorld.Zone.Instance.update_entity({426, 1}, beta_guid, &%{&1 | health: 123})
    a = TestClient.clear(a)
    {a, stats} = TestClient.expect(a, :server_group_member_stat_update, 5_000)
    assert <<^group::little-64, _::bits>> = stats

    # Alpha kills a yeti: Beta, grouped and close by, gets experience too.
    alpha_guid = BezgelorCore.EntityId.player(alpha_id)

    yeti =
      BezgelorWorld.CreatureManager.get_creatures_in_range(426, @position, 90.0)
      |> Enum.find(&(&1.entity.creature_id in @yetis and &1.entity.health > 0))

    assert yeti, "no yeti near the test position"
    b = TestClient.clear(b)

    {:ok, :killed, _} =
      BezgelorWorld.CreatureManager.damage_creature(426, yeti.entity.guid, alpha_guid, 1_000_000)

    {b, _} = TestClient.expect(b, :server_experience_gained)

    # Alpha takes Reporting for Duty from Commander Durek (in sight) and shares
    # it: Beta is offered it and accepts.
    accept =
      PacketWriter.new()
      |> PacketWriter.write_bits(300, 9)
      |> PacketWriter.write_uint32(0)
      |> PacketWriter.write_bits(3480, 15)
      |> PacketWriter.to_binary()

    a = TestClient.send_packet(a, :client_quest_accept, accept)
    {a, _} = TestClient.expect(a, :server_quest_state_change)

    a =
      TestClient.send_packet(
        a,
        :client_quest_share,
        PacketWriter.new() |> PacketWriter.write_bits(3480, 15) |> PacketWriter.to_binary()
      )

    {b, shared} = TestClient.expect(b, :server_quest_shared)
    assert <<^alpha_guid::little-32, _::bits>> = shared

    # The real client's accept, captured 2026-12-06: QuestId 0, Result 1.
    share_result = <<0x00, 0x80>>

    b = TestClient.send_packet(b, :client_quest_share_result, share_result)
    {b, _} = TestClient.expect(b, :server_quest_state_change)

    # Beta leaves: a group of two disbands; both are told.
    leave =
      PacketWriter.new()
      |> PacketWriter.write_uint64(group)
      |> PacketWriter.write_bits(0, 1)
      |> PacketWriter.to_binary()

    b = TestClient.send_packet(b, :client_group_leave, leave)
    {b, _} = TestClient.expect(b, :server_group_leave)
    {b, _} = TestClient.expect(b, :server_group_action_result)
    {a, _} = TestClient.expect(a, :server_group_leave)
    BezgelorWorld.Group.Manager.sync()
    assert BezgelorWorld.Group.Manager.group_id(alpha_id) == nil

    TestClient.close(a)
    TestClient.close(b)
  end

  # Alpha invites Beta and Beta accepts; returns the clients and the group id.
  defp group_up(a, b, ctx) do
    a = invite(a, ctx.beta.character.name)
    {a, _} = TestClient.expect(a, :server_group_join)
    {b, received} = TestClient.expect(b, :server_group_invite_received)
    group = group_id(received)

    response =
      PacketWriter.new()
      |> PacketWriter.write_uint64(group)
      |> PacketWriter.write_bits(1, 1)
      |> PacketWriter.write_uint32(0)
      |> PacketWriter.to_binary()

    b = TestClient.send_packet(b, :client_group_invite_response, response)
    {b, _} = TestClient.expect(b, :server_group_join)
    {a, _} = TestClient.expect(a, :server_group_member_add)
    {a, b, group}
  end

  # A server setting for the length of a test.
  defp put_setting(key, value) do
    old = Application.fetch_env(:bezgelor_world, key)
    Application.put_env(:bezgelor_world, key, value)

    on_exit(fn ->
      case old do
        {:ok, old} -> Application.put_env(:bezgelor_world, key, old)
        :error -> Application.delete_env(:bezgelor_world, key)
      end
    end)
  end

  # The server moves the client with the full world change, and the client loads.
  defp load_world(client) do
    {client, world} = GroupRun.change_world(client)
    {client, _} = TestClient.expect(client, :server_instance_settings)
    {GroupRun.loaded(client), world}
  end

  # The health bar of a ServerGroupMemberStatUpdate, from its health and maximum (packed floats
  # of 16 bits). Before them: group id 64, identity 14 + 64, levels 7 + 7, 17, member id 16, 5 x (16 + 8).
  defp health_bar(payload) do
    r = PacketReader.new(payload)
    {:ok, _, r} = PacketReader.read_bits(r, 64 + 14 + 64 + 7 + 7 + 17 + 16 + 5 * 24)
    {:ok, health, r} = PacketReader.read_bits(r, 16)
    {:ok, max, _} = PacketReader.read_bits(r, 16)

    cond do
      health == 0 -> :dead
      health == max -> :full
      true -> :hurt
    end
  end

  # Wait until the client is told that the other member's bar is `bar` (:dead, :hurt or :full).
  defp told(client, bar, ms \\ 4_000),
    do: told(client, bar, System.monotonic_time(:millisecond) + ms, [])

  defp told(client, bar, deadline, before) do
    left = max(deadline - System.monotonic_time(:millisecond), 0)
    {client, packets} = TestClient.collect(%{client | inbox: []}, min(left, 100))
    heard = before ++ for {:server_group_member_stat_update, p} <- packets, do: health_bar(p)

    cond do
      bar in heard ->
        client

      left == 0 ->
        flunk("the other member was not told that the bar is #{bar}, only: #{inspect(heard)}")

      true ->
        told(client, bar, deadline, heard)
    end
  end

  test "a member hurt in one world and whole in the next: the other's bar follows", ctx do
    put_setting(:gm_commands_for_all, true)
    a = enter(ctx.port, ctx.alpha)
    b = enter(ctx.port, ctx.beta)
    {a, b, _group} = group_up(a, b, ctx)
    # (a unit gets another id in each world)
    beta = fn -> BezgelorCore.EntityId.player(ctx.beta.character.id) end

    :ok = BezgelorWorld.Zone.Instance.update_entity({426, 1}, beta.(), &%{&1 | health: 23})
    a = told(a, :hurt)

    # Thayd. Beta arrives with full health and stands still.
    b = b |> TestClient.clear() |> GroupRun.chat("!tele coordinates 4260 -809 -2207 51")
    {b, 51} = load_world(b)

    assert {:ok, %{health: health, max_health: health}} =
             BezgelorWorld.Zone.Instance.get_entity({51, 1}, beta.())

    a = told(a, :full)

    TestClient.close(a)
    TestClient.close(b)
  end

  test "a member dies and wakes at the Holo-Crypt: the other's bar follows", ctx do
    put_setting(:gm_commands_for_all, true)
    put_setting(:death_overrides, %{countdown_ms: 0})
    a = enter(ctx.port, ctx.alpha)
    b = enter(ctx.port, ctx.beta)
    {a, b, _group} = group_up(a, b, ctx)

    b = GroupRun.chat(b, "!death kill")
    a = told(a, :dead)
    {b, _} = TestClient.expect(b, :server_resurrection_show, 10_000)

    # ClientResurrectAccept: unit 32, type 7 (2, the Holo-Crypt), 32.
    wake =
      PacketWriter.new()
      |> PacketWriter.write_uint32(0)
      |> PacketWriter.write_bits(2, 7)
      |> PacketWriter.write_bits(0, 32)
      |> PacketWriter.to_binary()

    b = b |> TestClient.clear() |> TestClient.send_packet(:client_resurrect_accept, wake)
    {b, 426} = load_world(b)
    a = told(a, :full)

    TestClient.close(a)
    TestClient.close(b)
  end

  # The LootItems of a ServerLootNotify (see ClientSessionTest).
  defp loot_items(data) do
    r = PacketReader.new(data)
    {:ok, _owner, r} = PacketReader.read_bits(r, 32 + 32 + 1)
    {:ok, count, r} = PacketReader.read_bits(r, 32)

    {items, _} =
      Enum.map_reduce(1..count//1, r, fn _, r ->
        {:ok, id, r} = PacketReader.read_bits(r, 32)
        {:ok, type, r} = PacketReader.read_bits(r, 32)
        {:ok, item_id, r} = PacketReader.read_bits(r, 32)
        {:ok, _amount, r} = PacketReader.read_bits(r, 32)
        {:ok, can_loot, r} = PacketReader.read_bits(r, 1)
        {:ok, requires_roll, r} = PacketReader.read_bits(r, 1)
        {:ok, _, r} = PacketReader.read_bits(r, 2 + 32 + 64 + 32 + 32)
        {:ok, masters, r} = PacketReader.read_bits(r, 32)
        r = if masters > 0, do: elem(PacketReader.read_bits(r, 78 * masters), 2), else: r
        {%{id: id, type: type, item_id: item_id, can_loot: can_loot == 1, requires_roll: requires_roll == 1}, r}
      end)

    items
  end

  test "two players roll need and greed on a green, over the wire", ctx do
    # Every standard kill drops one green and credits (rates are config).
    Application.put_env(:bezgelor_world, :loot, %{
      decor: 0.0,
      tiers: %{standard: %{junk: 0.0, material: 0.0, sign: 0.0, gear: [{3, 1.0}], gear_rolls: 1}}
    })

    on_exit(fn -> Application.delete_env(:bezgelor_world, :loot) end)

    a = enter(ctx.port, ctx.alpha)
    b = enter(ctx.port, ctx.beta)
    {a, b, group} = group_up(a, b, ctx)

    # Alpha (leader) sets the rules: free for all below green, need before greed from green.
    rules =
      PacketWriter.new()
      |> PacketWriter.write_uint64(group)
      |> PacketWriter.write_bits(0, 3)
      |> PacketWriter.write_bits(2, 3)
      |> PacketWriter.write_bits(3, 4)
      |> PacketWriter.write_bits(0, 2)
      |> PacketWriter.to_binary()

    a = TestClient.send_packet(a, :client_group_loot_rules_change, rules)
    {b, _} = TestClient.expect(b, :server_group_loot_rules_change)
    BezgelorWorld.Group.Manager.sync()

    alpha_guid = BezgelorCore.EntityId.player(ctx.alpha.character.id)

    yeti =
      BezgelorWorld.CreatureManager.get_creatures_in_range(426, @position, 90.0)
      |> Enum.find(&(&1.entity.creature_id in @yetis and &1.entity.health > 0))

    assert yeti, "no yeti near the test position"
    a = TestClient.clear(a)
    b = TestClient.clear(b)
    {:ok, :killed, _} = BezgelorWorld.CreatureManager.damage_creature(426, yeti.entity.guid, alpha_guid, 1_000_000)

    {a, notify_a} = TestClient.expect(a, :server_loot_notify)
    {b, notify_b} = TestClient.expect(b, :server_loot_notify)
    [green] = Enum.filter(loot_items(notify_a), & &1.requires_roll)
    assert [%{requires_roll: true}] = Enum.filter(loot_items(notify_b), &(&1.id == green.id))
    # The credits are free for all: both may take them.
    assert Enum.all?(loot_items(notify_b) -- [green], & &1.can_loot)

    roll = fn client, action ->
      payload =
        PacketWriter.new()
        |> PacketWriter.write_uint32(yeti.entity.guid)
        |> PacketWriter.write_uint32(green.id)
        |> PacketWriter.write_bits(action, 2)
        |> PacketWriter.to_binary()

      TestClient.send_packet(client, :client_loot_roll_action, payload)
    end

    # Beta greeds, Alpha needs: everyone hears both choices, then Alpha wins.
    b = roll.(b, 1)
    {a, _} = TestClient.expect(a, :server_loot_roll)
    {b, _} = TestClient.expect(b, :server_loot_roll)
    a = roll.(a, 0)
    {a, winner} = TestClient.expect(a, :server_loot_winner)
    {b, _} = TestClient.expect(b, :server_loot_winner)
    # LootUnitId, then the winner's RealmId 14 / Id 64 / Value 32 (need = roll + 100).
    <<loot_id::little-32, _::bits>> = winner
    assert loot_id == green.id
    {b, _} = TestClient.expect(b, :server_loot_grant)
    {a, _} = TestClient.expect(a, :server_loot_grant)

    assert Enum.any?(BezgelorDb.Inventory.get_items(ctx.alpha.character.id, :bag), &(&1.item_id == green.item_id))
    refute Enum.any?(BezgelorDb.Inventory.get_items(ctx.beta.character.id, :bag), &(&1.item_id == green.item_id))

    TestClient.close(a)
    TestClient.close(b)
  end
end
