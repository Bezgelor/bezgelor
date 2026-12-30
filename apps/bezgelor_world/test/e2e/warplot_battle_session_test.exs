defmodule BezgelorWorld.E2E.WarplotBattleSessionTest do
  @moduledoc """
  A warplot battle end to end with two headless clients (every packet they receive is checked by the real client's
  parser, where there is one). Each is the leader of a warparty with a warplot of its own. A GM starts the battle with
  `!warplot battle fast <name>`: both are loaded into one instance of the map (1610), Red and Blue, with a copy of the
  two warplots. The commands a tester has do the rest, so what is tested here is the battle in the real zone: the
  buildings, the guards, the nodes, the upgrades, the repairs, the bosses, the generators, the end and its War Coins.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.TestHelpers, only: [wait_until: 1, wait_until: 2]
  import BezgelorWorld.Test.WarplotHome, only: [warparty: 2]

  alias BezgelorCore.EntityId
  alias BezgelorDb.{Accounts, Characters, Housing}
  alias BezgelorDb.Warplots, as: Db
  alias BezgelorProtocol.{PacketWriter, TcpListener}
  alias BezgelorWorld.{Instances, TestClient, Warplots}
  alias BezgelorWorld.Matching.Manager
  alias BezgelorWorld.Warplots.{Battle, Tokens}
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 600_000

  @position {4150.8, -724.1, -5382.8}
  @world 1610
  @unchecked [:server_entity_create, :server_entity_command, :server_item_add]
  @script BezgelorWorld.Scripts.WarplotBattle

  # A Silo's plot 3 and the Boss Summoner's 8, on the north side and the south; plot indexes and plugs of a real warplot.
  @red_plugs %{1 => 338, 3 => 333, 7 => 329, 8 => 408}

  setup_all do
    {:ok, _} =
      TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_warplot_listener
      )

    on_exit(fn -> TcpListener.stop(:e2e_warplot_listener) end)
    {:ok, port: TcpListener.get_port(:e2e_warplot_listener)}
  end

  setup do
    Application.put_env(:bezgelor_world, :gm_commands_for_all, true)
    Application.put_env(:bezgelor_world, :pvp_prep_ms, 600)
    Application.put_env(:bezgelor_world, :pvp_wave_ms, 700)
    Application.put_env(:bezgelor_world, :warplot_battle, %{capture_ms: 400, recapture_ms: 400})
    :ok = BezgelorWorld.Guild.Manager.reload()

    on_exit(fn ->
      for k <- [:gm_commands_for_all, :pvp_prep_ms, :pvp_wave_ms, :warplot_battle],
          do: Application.delete_env(:bezgelor_world, k)

      :sys.replace_state(Manager, fn s -> %{s | core: BezgelorWorld.Matching.Core.new()} end)
      for i <- Instances.list(), do: Instances.force_reset(i.key)
    end)

    {:ok, players: for({n, i} <- Enum.with_index(["Alpha", "Beta"]), do: player(n, i))}
  end

  defp player(prefix, i) do
    email = "e2e#{System.unique_integer([:positive])}@test.com"
    {:ok, account} = Accounts.create_account(email, "password123")
    session_key = :crypto.strong_rand_bytes(16)
    {:ok, account} = Accounts.update_session_key(account, Base.encode16(session_key))

    suffix =
      System.unique_integer([:positive])
      |> Integer.to_charlist()
      |> Enum.map(&(&1 + 49))
      |> to_string()

    {x, y, z} = @position

    {:ok, character} =
      Characters.create_character(account.id, %{
        realm_id: ensure_realm().id,
        name: prefix <> suffix,
        sex: 0,
        race: 1,
        class: 1,
        level: 50,
        faction_id: 167,
        world_id: 426,
        world_zone_id: 647,
        location_x: x + i * 4.0,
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

    select =
      PacketWriter.new() |> PacketWriter.write_uint64(p.character.id) |> PacketWriter.to_binary()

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

  defp change_world(client) do
    {client, <<low, high, _::binary>>} = TestClient.expect(client, :server_change_world, 30_000)
    {client, Bitwise.band(low + high * 256, 0x7FFF)}
  end

  # A warparty of the player's, whose warplot has `plugs` (`%{plot index => HousingPlugItem}`).
  defp warplot(p, name, plugs) do
    guild = warparty(p.character, name)
    {:ok, residence} = Warplots.ensure(guild)

    for {index, plug} <- plugs do
      :ok = Housing.put_plot(residence.id, index, %{plug_item_id: plug, build_state: 4})
    end

    guild
  end

  defp script(key) do
    %{id: id} = Instance.scripts(key, :list) |> Enum.find(&(&1.module == @script))
    {:ok, state} = Instance.scripts(key, {:state, id})
    state
  end

  defp battle(key), do: script(key).battle

  defp zone(key),
    do: :sys.get_state(GenServer.whereis(Instance.via_tuple(elem(key, 0), elem(key, 1))))

  # The units of the battle by tag: `%{tag => entity}`, the living ones.
  defp units(key) do
    z = zone(key)
    %{key: script} = Instance.scripts(key, :list) |> Enum.find(&(&1.module == @script))
    spawned = BezgelorWorld.Zone.Scripts.get(z.scripts, script).spawned

    for {tag, guids} <- spawned,
        guid <- guids,
        %{entity: e, ai: ai} <- [Instance.get_creature(key, guid)],
        into: %{},
        do: {tag, Map.put(e, :ai, ai)}
  end

  # The battle, once both have loaded it and it is being fought.
  defp start_battle(ctx) do
    [pa, pb] = ctx.players
    a = enter(ctx.port, pa)
    b = enter(ctx.port, pb)

    a = chat(a, "!warplot battle fast #{pb.character.name}")
    {a, <<joined::little-16>>} = TestClient.expect(a, :server_matching_match_joined, 30_000)
    assert Bitwise.band(joined, 0x3FFF) == 1, "MatchingGameMap 1"
    {b, _} = TestClient.expect(b, :server_matching_match_joined, 30_000)

    {a, @world} = change_world(a)
    {b, @world} = change_world(b)
    a = loaded(a)
    b = loaded(b)

    [%{key: key}] = Enum.filter(Instances.list(), &(&1.world_id == @world))
    wait_until(fn -> match?(%Battle{phase: :fight}, battle(key)) end, 30_000)
    {a, b, key}
  end

  test "two warparties fight over their warplots: nodes, plugs, a boss, the generators, and the War Coins",
       ctx do
    [pa, pb] = ctx.players
    red = warplot(pa, "Iron Red", @red_plugs)
    blue = warplot(pb, "Iron Blue", %{})
    before = {coins(red), coins(blue)}
    {a, b, key} = start_battle(ctx)

    # The two warplots came before the world was shown: without its residences the client stays on the loading screen.
    assert :server_housing_residences in Enum.map(a.inbox, &elem(&1, 0))
    # The battle window: the four plugs of its side, and the bar.
    {a, <<_::64, 4, 1, _::binary>>} = TestClient.expect(a, :server_war_plot_plug_state, 10_000)
    {a, _} = TestClient.expect(a, :server_action_bar_set_dynamic, 10_000)

    # Red plays with its own plugs, Blue (nothing built) with the default ones.
    s = script(key)
    assert Map.new(s.battle.sides[0].plots, fn {i, p} -> {i, p.plug} end) == @red_plugs
    assert s.sides[1].default?
    assert %{guild_id: g} = s.sides[1]
    assert g == blue.id

    units = units(key)
    assert %{faction: 391} = units[{:structure, 0, 3}]
    assert %{faction: 392} = units[{:structure, 1, 3}]

    # A node, by hand: 400 ms here instead of 15 s.
    a = chat(a, "!warplot node 3")
    wait_until(fn -> battle(key).nodes[3].owner == 0 end, 10_000)
    wait_until(fn -> Battle.paks(battle(key), 0) > 0 end, 10_000)
    # One node held: the other team's generators take the first Destabilizing Force, its own none.
    wait_until(fn -> destabilized(key, 1) != %{} end, 10_000)
    Process.sleep(300)
    assert destabilized(key, 1) == %{north: [70_269], south: [70_269]}
    assert destabilized(key, 0) == %{}

    # A death costs its team Energy (the drain is the same for both, so what is left between them is the death).
    gap = fn -> Battle.energy(battle(key), 0) - Battle.energy(battle(key), 1) end
    assert gap.() == 0
    b = chat(b, "!death kill")
    wait_until(fn -> gap.() == Battle.death_cost(battle(key), 1) end, 10_000)

    # The next wave brings the dead back through a loading screen; the battle window and the bar are there again.
    # (What Beta had not read yet, the bar of the start among it, comes before the loading screen.)
    {b, @world} = change_world(b)
    b = b |> TestClient.clear() |> loaded()
    {b, _} = TestClient.expect(b, :server_war_plot_plug_state, 10_000)
    {b, _} = TestClient.expect(b, :server_action_bar_set_dynamic, 10_000)

    # An upgrade is paid with Nano-Paks.
    a = chat(a, "!warplot paks 5000")
    wait_until(fn -> Battle.paks(battle(key), 0) >= 5000 end)
    a = chat(a, "!warplot upgrade 3")
    wait_until(fn -> Battle.plot(battle(key), 0, 3).tier == 2 end)
    assert Battle.paks(battle(key), 0) < 5000

    # Blue destroys Red's plug; Red repairs it.
    energy = Battle.energy(battle(key), 0)
    b = chat(b, "!warplot hit 3")
    wait_until(fn -> not Battle.plot(battle(key), 0, 3).working? end)
    assert Battle.energy(battle(key), 0) <= energy - 2500
    a = chat(a, "!warplot repair 3")
    wait_until(fn -> Battle.plot(battle(key), 0, 3).working? end)
    assert Battle.plot(battle(key), 0, 3).tier == 2, "an upgrade outlives the plug's destruction"

    # A boss of a token from the bank: the client's own message.
    :ok = BezgelorWorld.Guild.Bank.admin(red.id, {:give, 0, 20_857, 1}, "test")
    assert Tokens.held(red.id) == [{20_857, 1}]

    cast =
      PacketWriter.new()
      |> PacketWriter.write_bits(BezgelorCore.Realm.id(), 14)
      |> PacketWriter.write_uint64(red.id)
      |> PacketWriter.write_bits(20_857, 18)
      |> PacketWriter.write_bits(77, 32)
      |> PacketWriter.to_binary()

    a = TestClient.send_packet(a, :client_cast_guild_boss_token, cast)
    wait_until(fn -> battle(key).sides[0].boss != nil end, 15_000)
    wait_until(fn -> Tokens.held(red.id) == [] end)
    assert %{} = units(key)[{:boss, 0}]

    # The generators open when the plugs of their side are down, and both of them are the battle.
    a = chat(a, "!warplot hit north")
    {a, _} = TestClient.collect(a, 300)

    refute battle(key).sides[1].generators.north.destroyed?,
           "it is shut while the plugs of its side stand"

    a = Enum.reduce(Map.keys(battle(key).sides[1].plots), a, &chat(&2, "!warplot hit #{&1}"))

    wait_until(
      fn -> Enum.all?(battle(key).sides[1].plots, fn {_, p} -> not p.working? end) end,
      10_000
    )

    destroyed = battle(key).sides[0].plugs_destroyed
    assert destroyed == map_size(battle(key).sides[1].plots)
    a = a |> chat("!warplot hit north") |> chat("!warplot hit south")

    {a, <<w, _::binary>>} = TestClient.expect(a, :server_matching_match_pvp_finished, 30_000)
    assert Bitwise.band(w, 3) == 0, "Red won"
    {b, _} = TestClient.expect(b, :server_matching_match_pvp_finished, 30_000)
    assert battle(key).winner == 0

    # 180 for the battle, 60 for the victory, 12 for each plug destroyed.
    {a, _} = TestClient.expect(a, :server_war_party_match_results, 30_000)
    {b, _} = TestClient.expect(b, :server_war_party_match_results, 30_000)

    assert {coins(red) - elem(before, 0), coins(blue) - elem(before, 1)} ==
             {240 + 12 * destroyed, 180 + 12}

    # The warplot at home is as it was.
    assert %{plug_item_id: 333} =
             Enum.find(Housing.load(Db.get_by_guild(red.id).id).plots, &(&1.index == 3))

    Enum.each([a, b], &TestClient.close/1)
  end

  test "guards know their enemies, and the bar's spells repair, upgrade and strike", ctx do
    # (Plot 2: a Warbot Factory, whose bots stand guard.)
    warplot(hd(ctx.players), "Iron Red", Map.put(@red_plugs, 2, 336))
    {a, b, key} = start_battle(ctx)
    [ga, gb] = for p <- ctx.players, do: EntityId.player(p.character.id)

    # The building stands on the ground its plug has on that plot, and its guards at the places measured around it.
    %{position: {x, _, z}, socket_id: socket} = BezgelorData.Warplots.battle().sides[0].plots[2]
    ground = BezgelorData.Warplots.battle_ground(336, socket)
    assert units(key)[{:structure, 0, 2}].position == {x, ground.floor, z}
    {dx, y, dz} = Enum.at(ground.posts, div(3 * 14, 9))
    assert units(key)[{:guard, {0, 2, :stationed, 3}}].position == {x + dx, y, z + dz}

    # Who stands in Red's warplot: a player of Blue is attacked, one of Red is not.
    guards = fn -> for {{:guard, {0, _, _, _}}, e} <- units(key), do: e end
    [guard | _] = guards.()
    assert Enum.all?(guards.(), &(&1.faction == 391))
    Instance.player_moved(key, ga, guard.position, {0.0, 0.0, 0.0})
    Instance.player_moved(key, gb, guard.position, {0.0, 0.0, 0.0})
    wait_until(fn -> Enum.any?(guards.(), &(&1.ai.target_guid == gb)) end, 10_000)
    refute Enum.any?(guards.(), &(&1.ai.target_guid == ga))

    # Blue's player goes away; Red's plug on plot 3 is destroyed, and repaired with the bar's own spell.
    Instance.player_moved(key, gb, {-60.0, -940.0, 2544.0}, {0.0, 0.0, 0.0})
    :ok = Instance.warplot_request(key, ga, {:paks, 5_000})
    :ok = Instance.warplot_request(key, gb, {:strike, 3, 100})
    wait_until(fn -> not Battle.plot(battle(key), 0, 3).working? end)
    structure = units(key)[{:structure, 0, 3}]
    Instance.player_moved(key, ga, structure.position, {0.0, 0.0, 0.0})
    paks = Battle.paks(battle(key), 0)
    cast(key, ga, 43_715, structure.guid)
    wait_until(fn -> Battle.plot(battle(key), 0, 3).working? end, 20_000)
    assert Battle.paks(battle(key), 0) in (paks - 60)..(paks - 1)//1

    # The upgrade.
    cast(key, ga, 43_718, structure.guid)
    wait_until(fn -> Battle.plot(battle(key), 0, 3).tier == 2 end, 10_000)

    # The Orbital Laser of plot 7, where Blue's player stands: it hurts the other team only (its tooltip, text 510158).
    laser = Enum.find(Battle.abilities(battle(key), 0), &(&1.index == 7))
    {:ok, foe} = Instance.get_entity(key, gb)
    Instance.player_moved(key, ga, foe.position, {0.0, 0.0, 0.0})
    cast(key, ga, laser.spell4_id, gb)
    wait_until(fn -> health(key, gb) < foe.health end, 10_000)
    assert health(key, ga) > 0, "its own team is spared"

    {:ok, score} = Instance.warplot_request(key, ga, :score)
    assert score =~ "Red (you)" and score =~ "3 silo tier 2"
    Enum.each([a, b], &TestClient.close/1)
  end

  defp health(key, guid) do
    {:ok, %{health: health}} = Instance.get_entity(key, guid)
    health
  end

  defp cast(key, guid, spell4_id, target) do
    Instance.set_target(key, guid, target)

    Instance.cast_spell(key, guid, %{
      spell4_id: spell4_id,
      tier: 1,
      target_id: target,
      client_cast_id: System.unique_integer([:positive])
    })
  end

  # The debuffs of the held nodes on a team's generators, by sector (each is three effects, one per kind of damage).
  defp destabilized(key, team) do
    for {{:generator, ^team, sector}, %{guid: guid}} <- units(key),
        auras = Map.values(Map.get(Instance.get_creature(key, guid), :auras, %{})),
        [_ | _] = held <- [
          for(%{spell4_id: id} when id in 70_269..70_273 <- auras, uniq: true, do: id)
        ],
        into: %{},
        do: {sector, held}
  end

  defp coins(guild), do: Db.war_coins(guild.id)
end
