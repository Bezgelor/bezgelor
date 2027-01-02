defmodule BezgelorWorld.E2E.NpeSessionTest do
  @moduledoc """
  A new character plays the New Player Experience over the wire
  (`BezgelorWorld.TestClient`, every packet checked by the real client's
  parser): created Novice with ClientCharacterCreate, it wakes in the cryo
  bay of its own tutorial instance (world 3460) to the awakening cinematic,
  the server starts and completes the quests nobody gives, the projectors
  move it from sub-zone to sub-zone (ServerChangeWorld, entered again), it
  fights, explores the skyplot, activates circuits, jumps through the
  manifestations, destroys the construct, wakes in the docking bay, answers
  the Departures Terminal's yes/no (ClientSpellClientSideInteraction) and
  lands in Northern Wilds, where Scout Frostfield takes Bon Voyage and offers
  "Welcome to Northern Wilds".

  Every creature a quest objective needs dead is killed with the player's own
  cast (ClientCastSpell, the Warrior's builder): the real damage path, with its
  faction and target checks. Each target is first set in front of the player
  with its health lowered, so a hit or two is enough. The Sim-Turrets are
  immune until interrupted: each is kicked mid-charge (the Warrior's Kick, from
  its own action bar) and struck down in its Moment of Opportunity. A Dominion
  Novice plays the opening and The Face of the Enemy in the Dominion lane the
  same way.
  """
  use ExUnit.Case, async: false

  alias BezgelorDb.{Accounts, Characters, Realms, Repo}
  alias BezgelorProtocol.{AbilityPackets, PacketReader, PacketWriter, TcpListener}
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.TestClient
  alias BezgelorWorld.Zone.Instance

  @moduletag :database
  @moduletag timeout: 900_000

  # CharacterCreation 467: Exile Human Warrior, Novice (PreTutorial); 487: Dominion
  # Cassian (Human) Warrior, Novice.
  @novice_exile_warrior 467
  @novice_dominion_warrior 487
  # The Warrior's level 1 builder, Relentless Strikes (Spell4Base), and interrupt, Kick.
  @warrior_builder 18_309
  @warrior_kick 38_017
  # The Sim-Turrets' Moment of Opportunity (Spell4 85472).
  @turret_moo 85_472

  setup_all do
    {:ok, _} =
      TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_npe_listener
      )

    on_exit(fn -> TcpListener.stop(:e2e_npe_listener) end)
    {:ok, port: TcpListener.get_port(:e2e_npe_listener)}
  end

  setup do
    :ok = Ecto.Adapters.SQL.Sandbox.checkout(Repo)
    Ecto.Adapters.SQL.Sandbox.mode(Repo, {:shared, self()})

    email = "npe#{System.unique_integer([:positive])}@test.com"
    {:ok, account} = Accounts.create_account(email, "password123")
    session_key = :crypto.strong_rand_bytes(16)
    {:ok, account} = Accounts.update_session_key(account, Base.encode16(session_key))

    realm =
      List.first(Realms.list_realms()) ||
        elem(
          Realms.create_realm(%{name: "E2E", address: "127.0.0.1", port: 24000, type: :pve}),
          1
        )

    Application.put_env(:bezgelor_realm, :realm_id, realm.id)
    {:ok, account: account, email: email, session_key: session_key}
  end

  # -- packets -------------------------------------------------------------------------

  defp create_character(client, name, creation) do
    payload =
      PacketWriter.new()
      |> PacketWriter.write_uint32_bits(creation)
      |> PacketWriter.write_wide_string(name)
      |> PacketWriter.write_bits(0, 3)
      |> PacketWriter.write_uint32_bits(0)
      |> PacketWriter.write_uint32_bits(0)
      |> PacketWriter.flush_bits()
      |> PacketWriter.to_binary()

    client = TestClient.send_packet(client, :client_character_create, payload)
    {client, reply} = TestClient.expect(client, :server_character_create)
    {:ok, id, r} = PacketReader.read_uint64(PacketReader.new(reply))
    {:ok, world, r} = PacketReader.read_uint32(r)
    {:ok, 3, _} = PacketReader.read_bits(r, 6)
    {client, id, world}
  end

  defp move(client, {x, y, z}) do
    payload =
      PacketWriter.new()
      |> PacketWriter.write_uint32(1000)
      |> PacketWriter.write_uint32(1)
      |> PacketWriter.write_bits(2, 5)
      |> PacketWriter.write_vector3({x, y, z})
      |> PacketWriter.write_bits(0, 1)
      |> PacketWriter.to_binary()

    client = TestClient.send_packet(client, :client_entity_command, payload)
    Process.sleep(60)
    client
  end

  defp activate(client, unit),
    do:
      TestClient.send_packet(
        client,
        :client_activate_unit_cast,
        <<1::little-32, unit::little-32>>
      )

  # Use a unit and stand still until its activate spell is cast, as a player
  # watching the cast bar does: a unit whose activate spell has a cast time
  # (the projectors, the sim-mines) credits when the cast succeeds, and moving
  # before then cancels it. Waits for the start of this player's cast of the
  # unit's activate spell (Creature2 spell4IdActivate) - ServerSpellConfirmCast
  # of the client's own spell object (the press's cast id 1), or ServerSpellStart
  # for a ClientSideInteraction - and that cast's ServerSpellGo; the player's
  # other casts and the zone's share the inbox. A hit on the player's health ends the cast
  # too: whoever fights the player is struck down first, and a cast that a newcomer's hit
  # ended is begun again.
  defp press(client, zone, player, used, tries \\ 5) do
    %{entity: %{guid: unit, creature_id: creature_id}} = used
    client = beat_off(client, zone, player)
    {:ok, creature} = BezgelorData.Store.get_creature_full(creature_id)

    spell =
      Enum.find(for(i <- 0..3, do: Map.get(creature, :"spell4IdActivate0#{i}") || 0), &(&1 > 0))

    client = %{
      client
      | inbox:
          Enum.reject(client.inbox, fn {op, _} ->
            op in [
              :server_spell_start,
              :server_spell_confirm_cast,
              :server_spell_go,
              :server_spell_interrupted1
            ]
          end)
    }

    client = activate(client, unit)

    {client, cast_id} =
      own_start(client, player, spell, System.monotonic_time(:millisecond) + 30_000)

    case own_end(client, cast_id, System.monotonic_time(:millisecond) + 30_000) do
      {client, :server_spell_interrupted1} when tries > 1 ->
        press(client, zone, player, used, tries - 1)

      {client, ended} ->
        assert ended == :server_spell_go
        client
    end
  end

  # The Sim-Turrets are left out: they die in their Moment of Opportunity only.
  @turrets [73_494, 74_862]

  defp beat_off(client, zone, guid, rounds \\ 10) do
    {:ok, me} = Instance.get_entity(zone, guid)

    fighters =
      for c <- Instance.creatures_in_range(zone, me.position, 60.0),
          c.ai.target_guid == guid and c.ai.state == :combat,
          c.entity.health > 0 and c.entity.creature_id not in @turrets,
          do: c.entity.guid

    if fighters == [] or rounds == 0 do
      client
    else
      fighters
      |> Enum.reduce(client, &strike_down(&2, zone, guid, &1))
      |> beat_off(zone, guid, rounds - 1)
    end
  end

  defp own_start(client, player, spell, deadline) do
    case Enum.split_while(client.inbox, &(own_cast_id(&1, player, spell) == nil)) do
      {before, [packet | rest]} ->
        {%{client | inbox: before ++ rest}, own_cast_id(packet, player, spell)}

      {_, []} ->
        if System.monotonic_time(:millisecond) > deadline,
          do: flunk("no start of #{spell}; got #{inspect(Enum.map(client.inbox, &elem(&1, 0)))}")

        {client, _} = TestClient.collect(client, 100)
        own_start(client, player, spell, deadline)
    end
  end

  # The server cast id of the player's activation cast, from its ServerSpellConfirmCast (the
  # client cast id 1 `activate/2` sends) or its ServerSpellStart; nil for any other packet.
  defp own_cast_id({:server_spell_confirm_cast, data}, _player, _spell) do
    r = PacketReader.new(data)
    {:ok, client_cast_id, r} = PacketReader.read_uint32(r)
    {:ok, cast_id, _} = PacketReader.read_uint32(r)
    if client_cast_id == 1, do: cast_id
  end

  defp own_cast_id({:server_spell_start, data}, player, spell) do
    r = PacketReader.new(data)
    {:ok, cast_id, r} = PacketReader.read_uint32(r)
    {:ok, spell4_id, r} = PacketReader.read_bits(r, 18)
    {:ok, _root_and_parent, r} = PacketReader.read_bits(r, 36)
    {:ok, caster, _} = PacketReader.read_uint32(r)
    if caster == player and spell4_id == spell, do: cast_id
  end

  defp own_cast_id(_packet, _player, _spell), do: nil

  # How the cast ended: its ServerSpellGo, or the ServerSpellInterrupted of a cast that was broken off.
  defp own_end(client, cast_id, deadline) do
    case Enum.split_while(client.inbox, &(not ends?(&1, cast_id))) do
      {before, [{opcode, _} | rest]} ->
        {%{client | inbox: before ++ rest}, opcode}

      {_, []} ->
        if System.monotonic_time(:millisecond) > deadline,
          do:
            flunk(
              "no end of cast #{cast_id}; got #{inspect(Enum.map(client.inbox, &elem(&1, 0)))}"
            )

        {client, _} = TestClient.collect(client, 100)
        own_end(client, cast_id, deadline)
    end
  end

  defp ends?({opcode, <<id::little-32, _::bits>>}, cast_id)
       when opcode in [:server_spell_go, :server_spell_interrupted1],
       do: id == cast_id

  defp ends?(_packet, _cast_id), do: false

  defp talk(client, unit) do
    payload =
      PacketWriter.new()
      |> PacketWriter.write_uint32(unit)
      |> PacketWriter.write_bits(37, 7)
      |> PacketWriter.to_binary()

    TestClient.send_packet(client, :client_entity_interact, payload)
  end

  defp accept(client, quest_id) do
    payload =
      PacketWriter.new()
      |> PacketWriter.write_bits(300, 9)
      |> PacketWriter.write_uint32(0)
      |> PacketWriter.write_bits(quest_id, 15)
      |> PacketWriter.to_binary()

    TestClient.send_packet(client, :client_quest_accept, payload)
  end

  defp complete(client, quest_id) do
    payload =
      PacketWriter.new()
      |> PacketWriter.write_bits(quest_id, 15)
      |> PacketWriter.write_bits(0, 15)
      |> PacketWriter.write_bits(0, 1)
      |> PacketWriter.to_binary()

    TestClient.send_packet(client, :client_quest_complete, payload)
  end

  defp csi_answer(client, cast_id, response) do
    payload =
      PacketWriter.new()
      |> PacketWriter.write_bits(cast_id, 32)
      |> PacketWriter.write_bits(response, 3)
      |> PacketWriter.write_bits(20_651, 32)
      |> PacketWriter.flush_bits()
      |> PacketWriter.to_binary()

    TestClient.send_packet(client, :client_spell_client_side_interaction, payload)
  end

  # ServerQuestStateChange: QuestId 15 bits, State u32.
  defp quest_state(data) do
    {:ok, quest, r} = PacketReader.read_bits(PacketReader.new(data), 15)
    {:ok, state, _} = PacketReader.read_uint32(r)
    {quest, state}
  end

  # Wait for quest `quest_id` to reach `state` (other state changes on the way are skipped).
  defp await_quest(client, quest_id, state, timeout \\ 30_000) do
    deadline = System.monotonic_time(:millisecond) + timeout

    Stream.repeatedly(fn -> nil end)
    |> Enum.reduce_while(client, fn _, client ->
      left = deadline - System.monotonic_time(:millisecond)
      if left <= 0, do: flunk("quest #{quest_id} never reached state #{state}")
      {client, data} = TestClient.expect(client, :server_quest_state_change, left)

      if quest_state(data) == {quest_id, state}, do: {:halt, client}, else: {:cont, client}
    end)
  end

  # Wait until each quest in `wanted` (quest => acceptable states) has reached one of its
  # states, in whatever order the changes arrive.
  defp await_quests(client, wanted, timeout \\ 30_000) do
    deadline = System.monotonic_time(:millisecond) + timeout

    Stream.repeatedly(fn -> nil end)
    |> Enum.reduce_while({client, wanted}, fn _, {client, left_to_see} ->
      if left_to_see == %{}, do: throw({:done, client})
      left = deadline - System.monotonic_time(:millisecond)
      if left <= 0, do: flunk("quests never reached their states: #{inspect(left_to_see)}")
      {client, data} = TestClient.expect(client, :server_quest_state_change, left)
      {quest, state} = quest_state(data)

      if state in Map.get(left_to_see, quest, []),
        do: {:cont, {client, Map.delete(left_to_see, quest)}},
        else: {:cont, {client, left_to_see}}
    end)
  catch
    {:done, client} -> client
  end

  # A projector or terminal moved the player: the client loads and enters again.
  defp follow_teleport(client, zone_id) do
    {client, _} = TestClient.expect(client, :server_change_world, 30_000)
    client = TestClient.send_packet(client, :client_entered_world, <<zone_id::little-16>>)
    {client, _} = TestClient.expect(client, :server_player_entered_world, 120_000)
    client
  end

  defp safe_entity(zone, guid) do
    Instance.get_entity(zone, guid)
  catch
    :exit, _ -> :error
  end

  defp eventually(fun, n \\ 100) do
    cond do
      fun.() -> true
      n == 0 -> false
      true -> Process.sleep(50) && eventually(fun, n - 1)
    end
  end

  defp zone_key(character_id) do
    Enum.find_value(BezgelorWorld.Instances.list(), fn
      %{world_id: 3460, owner: {:solo, ^character_id}, key: key} -> key
      _ -> nil
    end)
  end

  defp unit(zone, creature_id, near, range \\ 30.0) do
    case Instance.creatures_in_range(zone, near, range, true)
         |> Enum.filter(&(&1.entity.creature_id == creature_id)) do
      [c | _] -> c
      [] -> flunk("no creature #{creature_id} near #{inspect(near)}")
    end
  end

  # Kill `n` creatures `creature_id` near `near`, each with the player's casts.
  defp kill_near(client, zone, guid, creature_id, near, n) do
    targets =
      Instance.creatures_in_range(zone, near, 200.0, true)
      |> Enum.filter(&(&1.entity.creature_id == creature_id and &1.entity.health > 0))
      |> Enum.take(n)

    assert length(targets) == n,
           "#{length(targets)} of #{n} creatures #{creature_id} near #{inspect(near)}"

    Enum.reduce(targets, client, fn c, client ->
      client = move(client, c.entity.position)
      strike_down(client, zone, guid, c.entity.guid)
    end)
  end

  # The target, 2 units in front of the player (Telegraph's facing), a fresh AI
  # anchored there (no leash back to where it fought before), at most 1 health.
  defp place(zone, guid, target) do
    {:ok, me} = Instance.get_entity(zone, guid)
    {yaw, _, _} = me.rotation
    front = BezgelorCore.Telegraph.point_for_telegraph(me.position, yaw + :math.pi() / 2, 2.0)

    Instance.update_creature(zone, target, fn c ->
      %{
        c
        | entity: %{c.entity | position: front, health: min(c.entity.health, 1)},
          ai: BezgelorCore.AI.new(front, wander_enabled: false)
      }
      |> Map.put(:spawn_position, front)
      |> Map.delete(:leash_position)
      # and no move under way: a creature's position is its move's (`CreatureCombat.current_position/2`),
      # so the next tick would put it back at the end of the last one, metres away
      |> Map.delete(:move)
    end)
  end

  # The player selects the target and casts the builder until it dies; the
  # target is set in front of it before each cast (it moves while it fights).
  # The lane's other sims join in, so the level 1 player is kept standing.
  defp strike_down(client, zone, guid, target) do
    client = TestClient.send_packet(client, :client_entity_select, <<target::little-32>>)
    index = builder_index(guid)

    dead? = fn ->
      case Instance.get_creature(zone, target) do
        %{entity: %{health: h}} -> h <= 0
        _ -> true
      end
    end

    {client, killed} =
      Enum.reduce_while(1..10, {client, false}, fn _, {client, _} ->
        :ok = Instance.update_entity(zone, guid, &%{&1 | health: 100_000, max_health: 100_000})
        place(zone, guid, target)

        client =
          TestClient.send_packet(
            client,
            :client_cast_spell,
            cast_packet(System.unique_integer([:positive]), index, target)
          )

        if eventually(dead?, 30), do: {:halt, {client, true}}, else: {:cont, {client, false}}
      end)

    c = Instance.get_creature(zone, target)
    assert killed, "ten casts did not kill #{c.entity.creature_id} (health #{c.entity.health})"
    client
  end

  defp builder_index(guid), do: ability_index(guid, @warrior_builder)

  defp ability_index(guid, base) do
    ^guid = BezgelorCore.EntityId.player(Process.get(:npe_character_id))
    character = Characters.get_character(Process.get(:npe_character_id))
    index = Enum.find_index(AbilityPackets.abilities(character), &(&1 == base))
    assert index, "Spell4Base #{base} is not in the Warrior's ability list"
    index
  end

  # The Sim-Turrets ("Interrupt the Sim-Turret ... then destroy it"): Turret Immune
  # until an interrupt lands while it charges. The player stands in front of each (they
  # don't move: moving one would reset its AI, and a reset gives Turret Immune back),
  # selects it and presses Kick while it charges (Kick has a 20 s cooldown: pressed until
  # it is ready), then strikes it down in its Moment of Opportunity.
  defp interrupt_and_destroy(client, zone, guid, creature_id, near, n) do
    targets =
      Instance.creatures_in_range(zone, near, 200.0, true)
      |> Enum.filter(&(&1.entity.creature_id == creature_id and &1.entity.health > 0))
      |> Enum.take(n)

    assert length(targets) == n, "#{length(targets)} of #{n} turrets #{creature_id} near #{inspect(near)}"
    kick = ability_index(guid, @warrior_kick)
    builder = builder_index(guid)

    Enum.reduce(targets, client, fn c, client ->
      t = c.entity.guid
      client = face(client, zone, guid, c.entity.position, 2.5)
      client = TestClient.send_packet(client, :client_entity_select, <<t::little-32>>)

      {client, opened} =
        Enum.reduce_while(1..80, {client, false}, fn _, {client, _} ->
          :ok = Instance.update_entity(zone, guid, &%{&1 | health: 100_000, max_health: 100_000})
          tc = Instance.get_creature(zone, t)

          client =
            if is_integer(tc[:casting_until]) and tc.casting_until > System.monotonic_time(:millisecond),
              do: TestClient.send_packet(client, :client_cast_spell, cast_packet(System.unique_integer([:positive]), kick, t)),
              else: client

          Process.sleep(500)

          if @turret_moo in BezgelorWorld.Spell.Unit.from_creature(Instance.get_creature(zone, t)).auras,
            do: {:halt, {client, true}},
            else: {:cont, {client, false}}
        end)

      assert opened, "turret #{t} was never interrupted"

      dead? = fn ->
        case Instance.get_creature(zone, t) do
          %{entity: %{health: h}} -> h <= 0
          _ -> true
        end
      end

      {client, killed} =
        Enum.reduce_while(1..10, {client, false}, fn _, {client, _} ->
          :ok = Instance.update_creature(zone, t, fn tc -> %{tc | entity: %{tc.entity | health: min(tc.entity.health, 1)}} end)
          client = face(client, zone, guid, c.entity.position, 2.0)
          client = TestClient.send_packet(client, :client_cast_spell, cast_packet(System.unique_integer([:positive]), builder, t))
          if eventually(dead?, 30), do: {:halt, {client, true}}, else: {:cont, {client, false}}
        end)

      assert killed, "turret #{t} was not destroyed in its Moment of Opportunity"
      client
    end)
  end

  # Walk to `d` units from `target` (along +x) and face it.
  defp face(client, zone, guid, {x, y, z} = target, d) do
    me = {x + d, y, z}
    client = move(client, me)
    Instance.player_moved(zone, guid, me, {BezgelorCore.Telegraph.angle_to(me, target), 0.0, 0.0})
    _ = Instance.info(zone)
    client
  end

  # ClientCastSpell: client cast id, bag index, target, button pressed.
  defp cast_packet(n, bag_index, target) do
    PacketWriter.new()
    |> PacketWriter.write_uint32(n)
    |> PacketWriter.write_uint16(bag_index)
    |> PacketWriter.write_uint32(target)
    |> PacketWriter.write_bits(1, 1)
    |> PacketWriter.to_binary()
  end

  # Connect, create a Novice (`creation`) and wake in the tutorial instance; the
  # first quest arrives from the server. `navigate` are the two Navigating Nexus quests.
  defp wake(ctx, name, creation, {navigate_1, _} = navigate) do
    client =
      ctx.port
      |> TestClient.connect()
      |> TestClient.hello_realm(ctx.account.id, ctx.session_key, ctx.email)
      |> TestClient.send_packet(:client_character_list, <<>>)
      |> TestClient.expect(:server_character_list)
      |> elem(0)
      # Creature creates and their movement are other tests' subject (and many here).
      |> TestClient.skip_oracle([:server_entity_create, :server_entity_command])

    {client, character_id, 3460} = create_character(client, name, creation)
    character = Characters.get_character(ctx.account.id, character_id)
    assert character.level == 1
    # (for builder_index/1)
    Process.put(:npe_character_id, character_id)

    select =
      PacketWriter.new() |> PacketWriter.write_uint64(character_id) |> PacketWriter.to_binary()

    client = TestClient.send_packet(client, :client_character_select, select)
    {client, _} = TestClient.expect(client, :server_player_create, 30_000)
    # The login's own ServerChangeWorld: taken here, so a later teleport's is the one followed.
    {client, _} = TestClient.expect(client, :server_change_world, 30_000)
    client = TestClient.send_packet(client, :client_entered_world, <<6009::little-16>>)
    {client, _} = TestClient.expect(client, :server_player_entered_world, 120_000)

    # Its own tutorial instance; the awakening cinematic; the first quest from the server.
    zone = zone_key(character_id)
    assert zone, "no tutorial instance"
    guid = BezgelorCore.EntityId.player(character_id)
    {client, notify} = TestClient.expect(client, :server_cinematic_notify, 30_000)
    assert <<_::16, _::16, 50_000::little-32, _::binary>> = notify
    client = await_quest(client, navigate_1, 1)
    {client, _} = TestClient.expect(client, :server_tutorial)
    client = TestClient.send_packet(client, :client_cinematic_state, <<3, 0>>)
    client = navigate(client, zone, guid, navigate, creation == @novice_exile_warrior)
    # The way into the combat simulation is a world change: the player's unit has another id there.
    {client, zone, BezgelorCore.EntityId.player(character_id)}
  end

  # Navigating Nexus: the three circles (the server completes it and starts part
  # two), the jump, the Hoverboard and Combat Projectors, the teleport to the
  # combat simulation.
  defp navigate(client, zone, guid, {navigate_1, navigate_2}, cinematic?) do
    client =
      Enum.reduce(
        [{32.6, -854.6, -544.8}, {54.1, -854.6, -540.2}, {48.8, -851.7, -519.4}],
        client,
        &move(&2, &1)
      )

    client = await_quest(client, navigate_1, 3)
    client = await_quest(client, navigate_2, 1)

    client = move(client, {57.4, -847.1, -504.7})
    client = press(client, zone, guid, unit(zone, 73_419, {55.9, -848.9, -501.2}))
    client = move(client, {48.0, -830.3, 156.5})
    client = activate(client, unit(zone, 73_735, {48.0, -830.3, 156.5}).entity.guid)
    client = await_quest(client, navigate_2, 3)
    follow_combat_teleport(client, 5967, cinematic?)
  end

  # The teleport to the combat simulation. The Exile's Combat Projector cinematic
  # (ServerCinematicNotify ... ServerCinematicComplete) belongs to the arrival: it must reach the client after
  # ServerPlayerEnteredWorld (during the loading screen the client drops it and shows
  # the wrong place), and only once. The Dominion lane plays none.
  defp follow_combat_teleport(client, zone_id, cinematic?) do
    notify? = fn {op, _} -> op == :server_cinematic_complete end
    # (what the awakening cinematic left in the inbox is not this teleport's)
    before = Enum.count(client.inbox, notify?)
    {client, _} = TestClient.expect(client, :server_change_world, 30_000)
    client = TestClient.send_packet(client, :client_entered_world, <<zone_id::little-16>>)
    # Wait for ServerPlayerEnteredWorld and what follows it, without taking either out of the inbox.
    client =
      Enum.reduce_while(1..60, client, fn _, client ->
        {client, inbox} = TestClient.collect(client, 500)
        if Enum.any?(inbox, fn {op, _} -> op == :server_player_entered_world end), do: {:halt, client}, else: {:cont, client}
      end)

    {client, _} = TestClient.collect(client, 1_500)
    ops = Enum.map(client.inbox, &elem(&1, 0))
    entered = Enum.find_index(ops, &(&1 == :server_player_entered_world))
    assert entered, "no ServerPlayerEnteredWorld: #{inspect(ops)}"

    {pre, post} = Enum.split(client.inbox, entered)
    assert Enum.count(pre, notify?) == before, "the cinematic was sent before ClientEnteredWorld"
    assert Enum.count(post, notify?) == if(cinematic?, do: 1, else: 0)
    {client, _} = TestClient.expect(client, :server_player_entered_world, 30_000)
    client
  end

  # -- the runs ------------------------------------------------------------------------

  test "Dominion Novice: the opening and The Face of the Enemy, every kill by the player's casts",
       ctx do
    {client, zone, guid} = wake(ctx, "Novicedom", @novice_dominion_warrior, {10_521, 10_532})

    # Artemis Zin gives The Face of the Enemy (10524) in the Dominion lane. Accepting it
    # from her is The Simulation's objective (21358, SucceedCSI on 74861). The client
    # can't talk to her then (Quest.ClientActivation; report 32), so nothing is sent:
    # walking up to her does it.
    client = await_quest(client, 10_533, 1)
    artemis = {142.5, -849.5, 544.8}
    _ = unit(zone, 74_861, artemis)
    client = move(client, artemis)
    client = await_quests(client, %{10_524 => [1], 10_533 => [2, 3]})

    # Virtual Defense Daguns (1442), the mines, the Sim-Turrets (219), the Elite Exiles (171).
    client = kill_near(client, zone, guid, 73_465, {37.9, -875.5, 289.1}, 5)

    client =
      Enum.reduce(
        [
          {73_463, {73.0, -872.1, 357.6}},
          {73_667, {53.5, -872.1, 374.5}},
          {73_668, {43.1, -872.1, 395.2}}
        ],
        client,
        fn {id, at}, client ->
          client = move(client, at)
          press(client, zone, guid, unit(zone, id, at, 10.0))
        end
      )

    client = interrupt_and_destroy(client, zone, guid, 74_862, {97.5, -864.2, 427.4}, 2)

    assert eventually(fn ->
             Instance.creatures_in_range(zone, {147.0, -855.0, 500.0}, 80.0, true)
             |> Enum.any?(&(&1.entity.creature_id == 73_473))
           end)

    client = kill_near(client, zone, guid, 73_473, {147.0, -855.0, 500.0}, 3)
    client = await_quest(client, 10_524, 3)
    TestClient.close(client)
  end

  # Player report 60: a Dominion Medic jumped through the Primal Manifestations of
  # "Deconstruct the Construct" (10523) and none counted. The client sends nothing for
  # it, only its movement; the manifestations' spawn points lie 4.7 to 5.1 m below the
  # walkway the quest's direction markers mark (WorldLocation2 51700, 51699, 51698), so a
  # player running and jumping along it never came within the old 4 and 5 unit spheres
  # of them (BezgelorWorld.Zone.PassThrough).
  @manifestations [
    # {spawn point (NF capture), walkway height (the direction marker above it)}
    {{464.81, -410.57, 280.38}, -405.47},
    {{482.72, -420.95, 296.00}, -416.27},
    {{508.63, -429.19, 293.90}, -424.25}
  ]
  # Spell4 85708 / 86888 / 86889, "Primal Power obj0/1/2 - Jump Buff".
  @primal_power [85_708, 86_888, 86_889]

  test "Dominion: Deconstruct the Construct - jumping through the manifestations, the platform, the construct, the Cryo Projector",
       ctx do
    {client, zone, guid} = enter_solitude(ctx, "Jumpdom")
    client = accept(client, 10_523)
    client = await_quest(client, 10_523, 1)
    client = TestClient.clear(client)

    # Run along the walkway from one manifestation to the next and jump through each:
    # ClientEntityCommand position updates 0.875 m apart (7 m/s at the client's 125 ms),
    # passing 1 m beside its centre, with a 2.5 m jump from 3 m before it to 3 m past it.
    {client, _from} =
      Enum.reduce(@manifestations, {client, {600.0, -405.47, 284.0}}, fn {{x, _, z} = spot, walkway}, {client, from} ->
        client = jump_through(client, from, spot, walkway)
        {client, {x, walkway, z}}
      end)

    client = await_objective(client, 10_523, 0, 3)

    # Each pass gave its Primal Power buff, in order (the player's cast of it on itself).
    {client, _} = TestClient.collect(client, 500)

    buffs =
      for {:server_spell_start, data} <- client.inbox,
          {:ok, _cast, r} = PacketReader.read_uint32(PacketReader.new(data)),
          {:ok, spell4_id, _} = PacketReader.read_bits(r, 18),
          spell4_id in @primal_power,
          do: spell4_id

    assert buffs == @primal_power

    # Jump up to the platform (21308): the construct appears; destroy it (21310); the
    # Cryo Projector ends the simulation (21311) in the Dominion docking bay.
    client = move(client, {473.0, -393.2, 255.8})
    client = await_objective(client, 10_523, 2, 1)
    client = kill_near(client, zone, guid, 73_499, {429.3, -388.9, 253.8}, 1)
    client = move(client, {389.0, -383.6, 251.6})
    client = activate(client, unit(zone, 73_745, {389.0, -383.7, 251.6}).entity.guid)
    client = follow_teleport(client, 5999)
    client = await_quest(client, 10_523, 2)
    # The receiver's place (WorldLocation2 52906): turned in.
    client = move(client, {-3669.2, -438.0, -4352.7})
    client = complete(client, 10_523)
    client = await_quest(client, 10_523, 3)
    TestClient.close(client)
  end

  # Movement updates from `from` through the manifestation at `spot` (its spawn point) and
  # 6 m past it, on the walkway at height `walkway`, jumping over the middle 6 m.
  defp jump_through(client, {fx, _, fz}, {x, _, z}, walkway) do
    length = :math.sqrt((x - fx) * (x - fx) + (z - fz) * (z - fz))
    {dx, dz} = {(x - fx) / length, (z - fz) / length}
    # 1 m to the side of the centre.
    {sx, sz} = {x - dz, z + dx}
    # A single step to 8 m before it (the run there is not this test's subject).
    client = move(client, {sx - 8 * dx, walkway, sz - 8 * dz})

    Enum.reduce(-8..6, client, fn i, client ->
      s = i * 0.875
      height = if abs(s) <= 3.0, do: 2.5 * (1 - s * s / 9), else: 0.0
      move(client, {sx + s * dx, walkway + height, sz + s * dz})
    end)
  end

  # A Dominion Warrior in the Solitude of Secrets with the chain done up to Servicing
  # Circuitry (10522): Deconstruct the Construct is next.
  defp enter_solitude(ctx, name) do
    {:ok, character} =
      Characters.create_character(ctx.account.id, %{
        realm_id: Application.get_env(:bezgelor_realm, :realm_id),
        name: name <> for(_ <- 1..6, into: "", do: <<Enum.random(?a..?z)>>),
        sex: 0,
        race: 1,
        class: 1,
        level: 2,
        faction_id: 166,
        world_id: 3460,
        world_zone_id: 5968,
        location_x: 611.1,
        location_y: -399.6,
        location_z: 283.2
      })

    # (Tests keep quests in the in-memory store.)
    MemoryStore.reset(character.id)

    for quest_id <- [10_521, 10_532, 10_533, 10_524, 10_526, 10_541, 10_522],
        do: MemoryStore.save_quest(character.id, %{id: quest_id, state: 3, flags: 0, objectives: [], reset: nil})

    Process.put(:npe_character_id, character.id)

    client =
      ctx.port
      |> TestClient.connect()
      |> TestClient.hello_realm(ctx.account.id, ctx.session_key, ctx.email)
      |> TestClient.send_packet(:client_character_list, <<>>)
      |> TestClient.expect(:server_character_list)
      |> elem(0)
      |> TestClient.skip_oracle([:server_entity_create, :server_entity_command])

    select = PacketWriter.new() |> PacketWriter.write_uint64(character.id) |> PacketWriter.to_binary()
    client = TestClient.send_packet(client, :client_character_select, select)
    {client, _} = TestClient.expect(client, :server_player_create, 30_000)
    {client, _} = TestClient.expect(client, :server_change_world, 30_000)
    client = TestClient.send_packet(client, :client_entered_world, <<5968::little-16>>)
    {client, _} = TestClient.expect(client, :server_player_entered_world, 120_000)

    zone = zone_key(character.id)
    assert zone, "no tutorial instance"
    {client, zone, BezgelorCore.EntityId.player(character.id)}
  end

  # Wait for the client to be told objective `index` of `quest_id` reached `count`
  # (ServerQuestObjectiveUpdate: QuestId 15 bits, index u32, progress u32; a checklist
  # objective's progress is a mask, one bit per unit, the client counts its bits).
  defp await_objective(client, quest_id, index, count, timeout \\ 10_000) do
    deadline = System.monotonic_time(:millisecond) + timeout
    progress = objective_progress(client, quest_id, index)

    cond do
      progress != nil and popcount(progress) >= count ->
        assert popcount(progress) == count
        client

      System.monotonic_time(:millisecond) > deadline ->
        flunk("quest #{quest_id} objective #{index}: #{inspect(progress && popcount(progress))}, expected #{count}")

      true ->
        {client, _} = TestClient.collect(client, 100)
        await_objective(client, quest_id, index, count, deadline - System.monotonic_time(:millisecond))
    end
  end

  defp objective_progress(client, quest_id, index) do
    for {:server_quest_objective_update, data} <- client.inbox,
        {:ok, ^quest_id, r} <- [PacketReader.read_bits(PacketReader.new(data), 15)],
        {:ok, ^index, r} <- [PacketReader.read_uint32(r)],
        {:ok, progress, _} <- [PacketReader.read_uint32(r)],
        reduce: nil,
        do: (_ -> progress)
  end

  defp popcount(0), do: 0
  defp popcount(n), do: Bitwise.band(n, 1) + popcount(Bitwise.bsr(n, 1))

  test "Novice: the combat cinematic is not replayed on a relog", ctx do
    {client, _zone, _guid} = wake(ctx, "Novicerl", @novice_exile_warrior, {10_513, 10_527})
    character_id = Process.get(:npe_character_id)
    TestClient.close(client)
    Process.sleep(500)

    client =
      ctx.port
      |> TestClient.connect()
      |> TestClient.hello_realm(ctx.account.id, ctx.session_key, ctx.email)
      |> TestClient.send_packet(:client_character_list, <<>>)
      |> TestClient.expect(:server_character_list)
      |> elem(0)
      |> TestClient.skip_oracle([:server_entity_create, :server_entity_command])

    select = PacketWriter.new() |> PacketWriter.write_uint64(character_id) |> PacketWriter.to_binary()
    client = TestClient.send_packet(client, :client_character_select, select)
    {client, _} = TestClient.expect(client, :server_player_create, 30_000)
    {client, _} = TestClient.expect(client, :server_change_world, 30_000)
    client = TestClient.send_packet(client, :client_entered_world, <<5967::little-16>>)
    {client, _} = TestClient.expect(client, :server_player_entered_world, 120_000)
    {client, inbox} = TestClient.collect(client, 2_000)
    refute Enum.any?(inbox, fn {op, _} -> op == :server_cinematic_notify end)
    TestClient.close(client)
  end

  test "Novice: created, the whole New Player Experience, landed in Northern Wilds", ctx do
    {client, zone, guid} = wake(ctx, "Novicea", @novice_exile_warrior, {10_513, 10_527})

    # The combat simulation, entered on the Exile lane's valley floor in view of Dorian and
    # the Virtual Battle Beasts, clear of them (owner reports: landed among them and killed
    # at once; landed on the ridge, seeing the Dominion lane, bez-0wb3).
    assert {:ok, %{position: {-173.1, -879.5, 263.1}}} = Instance.get_entity(zone, guid)
    client = await_quest(client, 10_529, 1)
    dorian = {-167.5, -847.9, 625.6}
    # As for Artemis: the client can't talk to Dorian at this step; coming up to him does it.
    _ = unit(zone, 73_491, dorian)
    client = move(client, dorian)
    client = await_quest(client, 10_518, 1)
    client = kill_near(client, zone, guid, 73_464, {-131.1, -875.2, 333.3}, 5)

    client =
      Enum.reduce(
        [
          {73_463, {-70.4, -868.6, 383.6}},
          {73_667, {-87.9, -868.7, 414.0}},
          {73_668, {-119.4, -868.8, 425.0}}
        ],
        client,
        fn {id, at}, client ->
          client = move(client, at)
          press(client, zone, guid, unit(zone, id, at, 10.0))
        end
      )

    client = interrupt_and_destroy(client, zone, guid, 73_494, {-110.0, -864.7, 485.0}, 2)
    client = kill_near(client, zone, guid, 73_492, {-130.0, -860.0, 560.0}, 3)
    client = await_quest(client, 10_518, 3)

    # A Claim to Stake: to the skyplot.
    client = move(client, dorian)
    client = accept(client, 10_525)
    client = await_quest(client, 10_525, 1)
    client = activate(client, unit(zone, 73_741, {-176.4, -848.0, 626.1}).entity.guid)
    client = follow_teleport(client, 5969)

    client =
      Enum.reduce([{73_422, 2}, {73_662, 2}, {73_663, 1}, {73_664, 1}], client, fn {id, n},
                                                                                   client ->
        Instance.creatures_in_range(zone, {1290.0, -494.0, 200.0}, 300.0, true)
        |> Enum.filter(&(&1.entity.creature_id == id))
        |> Enum.take(n)
        |> Enum.reduce(client, fn c, client ->
          client |> move(c.entity.position) |> talk(c.entity.guid)
        end)
      end)

    client = move(client, {1357.6, -493.6, 166.5})
    client = await_quest(client, 10_525, 2)
    client = complete(client, 10_525)
    client = await_quest(client, 10_525, 3)

    # Lots in Store!: to the Solitude of Secrets.
    client = accept(client, 10_540)
    client = await_quest(client, 10_540, 1)
    client = move(client, {1373.3, -494.3, 149.9})
    client = activate(client, unit(zone, 73_743, {1373.3, -494.3, 149.9}).entity.guid)
    client = follow_teleport(client, 5968)
    client = await_quest(client, 10_540, 2)
    client = move(client, {611.1, -399.6, 283.2})
    client = complete(client, 10_540)
    client = await_quest(client, 10_540, 3)

    # Servicing Circuitry.
    client = accept(client, 10_519)
    client = await_quest(client, 10_519, 1)

    client =
      Enum.reduce(
        [
          {73_498, {577.8, -426.0, 234.0}},
          {74_745, {539.5, -426.0, 262.7}},
          {74_746, {513.2, -426.0, 257.4}}
        ],
        client,
        fn {id, at}, client ->
          client = move(client, at)
          press(client, zone, guid, unit(zone, id, at, 10.0))
        end
      )

    client = await_quest(client, 10_519, 2)
    client = move(client, {611.1, -399.6, 283.2})
    client = complete(client, 10_519)
    client = await_quest(client, 10_519, 3)

    # Deconstruct the Construct: the manifestations (jumped through along the walkway, as
    # the Dominion test does), the platform, the construct, the Cryo Projector.
    client = accept(client, 10_520)
    client = await_quest(client, 10_520, 1)

    {client, _} =
      Enum.reduce(@manifestations, {client, {600.0, -405.47, 284.0}}, fn {{x, _, z} = spot, walkway}, {client, from} ->
        {jump_through(client, from, spot, walkway), {x, walkway, z}}
      end)

    client = move(client, {508.6, -424.2, 294.1})
    client = move(client, {473.0, -393.2, 255.8})
    Process.sleep(500)
    client = kill_near(client, zone, guid, 73_499, {429.3, -388.9, 253.8}, 1)
    client = move(client, {389.0, -383.6, 251.6})
    client = activate(client, unit(zone, 73_745, {389.0, -383.7, 251.6}).entity.guid)
    client = follow_teleport(client, 5998)
    client = await_quest(client, 10_520, 2)
    client = move(client, {-4316.0, -446.8, -4100.3})
    client = complete(client, 10_520)
    client = await_quest(client, 10_520, 3)
    # (Experience: 655 + 1055 = level 3. Tests keep quests and experience in the
    # in-memory store while a teleport reloads the character from the database,
    # so the total isn't checked here; the database store keeps it.)

    # Bon Voyage: the briefing, then the Northern Wilds terminal (yes/no) and the drop to Nexus.
    client = accept(client, 10_528)
    client = await_quest(client, 10_528, 1)
    client = move(client, {-4300.0, -446.8, -4106.2})
    client = talk(client, unit(zone, 73_604, {-4300.0, -446.8, -4106.2}).entity.guid)
    client = move(client, {-4152.1, -449.6, -4187.1})
    # The terminal's cast is the one started after the activation (the inbox still
    # holds the starts of earlier casts; their ids are server-wide, so answering an
    # older one answers nothing).
    client =
      client
      |> TestClient.clear()
      |> activate(unit(zone, 73_606, {-4152.1, -449.6, -4187.1}).entity.guid)

    {client, start} = TestClient.expect(client, :server_spell_start)
    {:ok, cast_id, _} = PacketReader.read_uint32(PacketReader.new(start))
    # The yes/no window starts when it opens (3), then the player's yes (1).
    client = client |> TestClient.clear() |> csi_answer(cast_id, 3) |> csi_answer(cast_id, 1)
    client = follow_teleport(client, 0)

    # Northern Wilds: Scout Frostfield takes Bon Voyage.
    assert eventually(fn -> match?({:ok, _}, safe_entity({426, 1}, guid)) end)
    {:ok, entity} = safe_entity({426, 1}, guid)
    assert_in_delta elem(entity.position, 0), 4110.7, 2.0
    client = move(client, {4098.2, -666.0, -5165.1})
    client = complete(client, 10_528)
    client = await_quest(client, 10_528, 3)
    TestClient.close(client)
  end
end
