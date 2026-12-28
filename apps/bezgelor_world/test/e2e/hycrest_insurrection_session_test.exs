defmodule BezgelorWorld.E2E.HycrestInsurrectionSessionTest do
  @moduledoc """
  A headless client plays the first branch of the Hycrest Insurrection over the wire, every packet it receives (apart from the
  creature flood) checked by the real client's parser:

    * enters with `!instance enter 1149` (an adventure: public event 418, the intro, with Vice-Marshal Dawson on the drop ship and
      Vesna at the barn);
    * the intro ends (the briefing's 20 s is skipped with the portal's stop), the adventure starts and the first vote opens (45);
    * the vote (a ClientPublicEventVote message of the zone) chooses The Science of Revenge: three scientists, then "Twitchy" Groo;
    * Groo is selected and pulled: his Shell Storm arrives as a ServerSpellStart, his phase is reported;
    * he dies: objective 1947 succeeds, the stage ends, the regroup at Sinnatus's Barn (event 445) opens, standing there closes it and the
      second vote (46) opens.
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.EntityId
  alias BezgelorDb.{Accounts, Characters, Realms}
  alias BezgelorProtocol.{PacketWriter, TcpListener}
  alias BezgelorWorld.{Instances, TestClient}
  alias BezgelorWorld.Scripts.HycrestInsurrection.Stage
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 900_000

  @northern_wilds {4150.8, -724.1, -5382.8}
  @world 1149
  @groo 23_503
  @unchecked [:server_entity_create, :server_entity_command, :server_item_add]

  setup_all do
    {:ok, _} =
      TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_hycrest_listener
      )

    on_exit(fn -> TcpListener.stop(:e2e_hycrest_listener) end)
    {:ok, port: TcpListener.get_port(:e2e_hycrest_listener)}
  end

  setup do
    Application.put_env(:bezgelor_world, :gm_commands_for_all, true)

    on_exit(fn ->
      Application.delete_env(:bezgelor_world, :gm_commands_for_all)
      for i <- Instances.list(), do: Instances.force_reset(i.key)
    end)

    :ok
  end

  defp player do
    email = "e2ehy#{System.unique_integer([:positive])}@test.com"
    {:ok, account} = Accounts.create_account(email, "password123")
    session_key = :crypto.strong_rand_bytes(16)
    {:ok, account} = Accounts.update_session_key(account, Base.encode16(session_key))

    realm =
      List.first(Realms.list_realms()) ||
        elem(Realms.create_realm(%{name: "E2E", address: "127.0.0.1", port: 24000, type: :pve}), 1)

    suffix =
      System.unique_integer([:positive]) |> Integer.to_string() |> String.to_charlist() |> Enum.map(&(&1 + 49)) |> to_string()

    {x, y, z} = @northern_wilds

    {:ok, character} =
      Characters.create_character(account.id, %{
        realm_id: realm.id,
        name: "Hyc" <> suffix,
        sex: 0,
        race: 1,
        class: 1,
        level: 15,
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
      |> TestClient.skip_oracle(@unchecked)
      |> TestClient.hello_realm(p.account.id, p.session_key, p.email)
      |> TestClient.send_packet(:client_character_list, <<>>)
      |> TestClient.expect(:server_character_list)
      |> elem(0)

    select = PacketWriter.new() |> PacketWriter.write_uint64(p.character.id) |> PacketWriter.to_binary()
    client = TestClient.send_packet(client, :client_character_select, select)
    {client, _} = TestClient.expect(client, :server_player_create, 30_000)
    client = loaded(client)
    %{client | inbox: Enum.reject(client.inbox, fn {op, _} -> op == :server_change_world end)}
  end

  defp loaded(client) do
    client = TestClient.send_packet(client, :client_entered_world, <<0::little-16>>)
    {client, _} = TestClient.expect(client, :server_player_entered_world, 60_000)
    {client, _} = TestClient.collect(client, 300)
    client
  end

  defp chat(client, text) do
    payload =
      PacketWriter.new()
      |> PacketWriter.write_bits(1, 14)
      |> PacketWriter.write_uint64(0)
      |> PacketWriter.write_wide_string(text)
      |> PacketWriter.write_bits(0, 5)
      |> PacketWriter.write_uint16(0)
      |> PacketWriter.to_binary()

    TestClient.send_packet(client, :client_chat, payload)
  end

  defp eventually(fun, tries \\ 100, ms \\ 100) do
    Enum.find_value(1..tries, fn _ ->
      case fun.() do
        result when result not in [nil, false] -> result
        _ -> Process.sleep(ms) && nil
      end
    end)
  end

  defp creatures(key, creature_id, at, range),
    do: key |> Instance.creatures_in_range(at, range, true) |> Enum.filter(&(&1.entity.creature_id == creature_id and &1.ai.state != :dead))

  defp events(key), do: Instance.scripts(key, :public_events)
  defp status(key, ev, objective), do: with(%{objective_states: s} <- events(key)[ev], do: Enum.find_value(s, &if(&1.id == objective, do: &1.status)))

  defp map_script(key), do: Enum.find(Instance.scripts(key, :list), &(&1.name == "HycrestInsurrection"))
  defp boss_script(key, guid), do: Enum.find(Instance.scripts(key, :list), &(&1.owner == guid))

  defp boss_state(key, guid) do
    {:ok, state} = Instance.scripts(key, {:state, boss_script(key, guid).id})
    state
  end

  test "enter, skip the briefing, vote The Science of Revenge, kill the scientists, pull Groo, regroup and reach the second vote", ctx do
    p = player()
    Bezgelor.Events.TestHelpers.subscribe([:instance_entered])

    client = enter(ctx.port, p)
    client = chat(client, "!instance enter #{@world}")
    {client, <<low, high, _::binary>>} = TestClient.expect(client, :server_change_world, 30_000)
    assert Bitwise.band(low + high * 256, 0x7FFF) == @world
    client = loaded(client)
    guid = EntityId.player(p.character.id)
    assert_receive {:event, :instance_entered, %{world_id: @world}}, 5_000

    [instance] = Enum.filter(Instances.list(), &(&1.world_id == @world))
    key = instance.key
    :ok = Instance.update_entity(key, guid, &%{&1 | health: 100_000_000, max_health: 100_000_000})

    # The intro: the event runs, Dawson stands on the drop ship above the barn, Vesna at the barn.
    assert eventually(fn -> events(key)[418] end), "event 418 did not start: #{inspect(Instance.scripts(key, :errors), limit: 3)}"
    assert eventually(fn -> status(key, 418, 2113) == :active end)
    barn = Stage.anchor(13_091)
    ship = {-2522.0, -824.0, -1147.0}
    assert [%{entity: %{guid: ship_guid}}] = creatures(key, 17_722, ship, 5.0), "the drop ship"
    # (the ship sets off with the group aboard and carries Dawson on its deck: he is looked for where it now is)
    on_deck? = fn ->
      case Enum.find(Instance.creatures_in_range(key, ship, 200.0, true), &(&1.entity.guid == ship_guid)) do
        %{entity: %{position: now_at}} -> creatures(key, 18_365, now_at, 25.0) != []
        nil -> false
      end
    end

    assert eventually(fn -> on_deck?.() and creatures(key, 17_778, barn, 30.0) != [] end, 450, 100), "Dawson and Vesna (after the Caretaker's 35 s welcome)"
    assert creatures(key, 36_869, barn, 30.0) != [], "the exit portal"

    # The briefing is skipped; the adventure and its first vote begin.
    Instance.activity(key, {:stop, 418, :success})
    assert eventually(fn -> events(key)[419] end, 100, 100), "the adventure did not begin"
    assert eventually(fn -> events(key)[419].vote end, 150, 100), "the first vote did not open"
    {client, _} = TestClient.collect(client, 300)

    # The vote: The Science of Revenge (option 1).
    Instance.activity(key, guid, {:vote, %{event_id: 419, vote_id: 45, team: 1, choice: 1}})
    assert eventually(fn -> events(key)[421] end), "stage 421 did not start"
    lab = Stage.anchor(40_368)
    assert eventually(fn -> length(creatures(key, 50_465, lab, 40.0)) + length(creatures(key, 50_466, lab, 40.0)) + length(creatures(key, 17_824, lab, 40.0)) == 3 end), "the scientists"
    Instance.player_moved(key, guid, {elem(lab, 0) + 6.0, elem(lab, 1), elem(lab, 2) + 6.0}, {0.0, 0.0, 0.0})

    for id <- [50_465, 50_466, 17_824], c <- creatures(key, id, lab, 40.0), do: Instance.damage_creature(key, c.entity.guid, guid, 100_000_000)
    assert eventually(fn -> status(key, 421, 202) == :succeeded end), "objective 202"

    # Groo: selected and pulled; Shell Storm is a spell start.
    groo = eventually(fn -> List.first(creatures(key, @groo, lab, 40.0)) end)
    assert groo, "Groo did not appear: #{inspect(Instance.scripts(key, :errors), limit: 3)}"
    assert Instance.get_creature(key, groo.entity.guid).entity.level == 15
    groo_guid = groo.entity.guid
    client = TestClient.send_packet(client, :client_entity_select, <<groo_guid::little-32>>)
    client = chat(client, "!script damage 5")
    assert eventually(fn -> boss_state(key, groo_guid).phase == 1 end), "no phase 1"

    [{_module, spec}] = BezgelorWorld.Script.Registry.lookup(:creature, @groo) |> Enum.take(1)
    index = Enum.find_value(spec.abilities, &if(&1.name == "Shell Storm", do: &1.index))
    Instance.scripts(key, {:trigger, boss_script(key, groo_guid).id, :on_timer, [{:ability, index}, nil]})
    {client, start} = TestClient.expect(client, :server_spell_start, 60_000)
    assert byte_size(start) > 20

    # He dies: his objective, the end of the stage, the regroup, the second vote.
    client = chat(client, "!script damage 100")
    assert eventually(fn -> status(key, 421, 1947) == :succeeded end), "objective 1947"
    assert eventually(fn -> events(key)[445] end), "the regroup"
    {client, _} = TestClient.collect(client, 300)
    rally = Stage.anchor(24_808)
    Instance.player_moved(key, guid, rally, {0.0, 0.0, 0.0})
    assert eventually(fn -> events(key)[445] == nil or events(key)[445].status != :active end, 150, 100), "the regroup did not close"
    assert eventually(fn -> map_script(key) && events(key)[419].vote end, 200, 100), "the second vote did not open"
    assert events(key)[419].vote.id == 46

    {client, _} = TestClient.collect(client, 500)
    assert map_script(key)
    TestClient.close(client)
  end
end
