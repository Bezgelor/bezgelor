defmodule BezgelorWorld.E2E.ShiphandSessionTest do
  @moduledoc """
  A headless client completes a shiphand over the wire, every packet it receives (apart from the creature flood) checked by the real
  client's parser: They Came from Fragment Zero!, from the first search to Captain Hugo's last word.

    * the client enters with `!instance enter 3180` (the instance of the group finder's map, the event of the first
      anchor);
    * the GM interface (`!event advance`) and the player's position move the steps along (the same code path as the credit from
      the zone); the wings' creatures arrive as their steps begin;
    * the three Xenobyte prototypes, Project "Matron" and the Life-Overseer are killed, each through their encounter (the spell
      pipeline sends ServerSpellStart for their abilities, and the `encounter.defeated` event is emitted);
    * the client receives ServerPublicEventEnd, with a gold medal for the optional objectives done.
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.EntityId
  alias BezgelorDb.{Accounts, Characters, Realms}
  alias BezgelorProtocol.{PacketWriter, TcpListener}
  alias BezgelorWorld.{Instances, TestClient}
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 900_000

  @northern_wilds {4150.8, -724.1, -5382.8}
  @fz 3180
  @event 680
  @unchecked [:server_entity_create, :server_entity_command, :server_item_add]
  # A Cargo Crate's place on the surface (where the Jabbithole archive saw one, 0.5 m lower).
  @crate_place {9863.0, -780.5, -6031.0}

  setup_all do
    {:ok, _} =
      TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_shiphand_listener
      )

    on_exit(fn -> TcpListener.stop(:e2e_shiphand_listener) end)
    {:ok, port: TcpListener.get_port(:e2e_shiphand_listener)}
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
    email = "e2eshiphand#{System.unique_integer([:positive])}@test.com"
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
        name: "Ship" <> suffix,
        sex: 0,
        race: 1,
        class: 1,
        level: 20,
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

  defp eventually(fun, tries \\ 150, ms \\ 100) do
    Enum.find_value(1..tries, fn _ ->
      case fun.() do
        result when result not in [nil, false] -> result
        _ -> Process.sleep(ms) && nil
      end
    end)
  end

  defp wl(id) do
    {:ok, w} = BezgelorData.get_world_location(id)
    {w.position0 / 1, w.position1 / 1, w.position2 / 1}
  end

  defp objective(key, id) do
    case Instance.scripts(key, :public_events)[@event] do
      nil -> nil
      e -> Enum.find(e.objective_states, &(&1.id == id))
    end
  end

  defp status(key, id, wanted), do: eventually(fn -> match?(%{status: ^wanted}, objective(key, id)) end) || flunk("objective #{id}: #{inspect(objective(key, id))}")

  defp kill(key, guid, ids) do
    for id <- ids, c <- Instance.creatures_in_range(key, {9800.0, -780.0, -6100.0}, 3_000.0, true), c.entity.creature_id == id do
      Instance.damage_creature(key, c.entity.guid, guid, 100_000_000)
    end
  end

  test "They Came from Fragment Zero!: the whole run, five bosses through their encounters, a gold medal", ctx do
    p = player()
    test = self()
    handler = "e2e-shiphand-#{System.unique_integer([:positive])}"

    :telemetry.attach_many(
      handler,
      for(t <- ~w(defeated)a, do: [:bezgelor, :encounter, t]),
      fn event, _m, meta, _ -> send(test, {:encounter_event, List.last(event), meta}) end,
      nil
    )

    on_exit(fn -> :telemetry.detach(handler) end)

    client = enter(ctx.port, p)
    client = chat(client, "!instance enter #{@fz}")
    {client, <<low, high, _::binary>>} = TestClient.expect(client, :server_change_world, 30_000)
    assert Bitwise.band(low + high * 256, 0x7FFF) == @fz
    client = loaded(client)
    guid = EntityId.player(p.character.id)

    [instance] = Enum.filter(Instances.list(), &(&1.world_id == @fz))
    key = instance.key
    :ok = Instance.update_entity(key, guid, &%{&1 | health: 1_000_000_000, max_health: 1_000_000_000})
    assert eventually(fn -> Instance.scripts(key, :public_events)[@event] end)
    move = fn position -> Instance.player_moved(key, guid, position, {0.0, 0.0, 0.0}) end

    # The first search, the friendly Skeech, the ambush (its eight Skeech die).
    move.(wl(48_709))
    status(key, 4397, :succeeded)
    move.(wl(49_225))
    status(key, 4425, :active)
    assert eventually(fn -> length(kill(key, guid, [67_999, 68_000])) == 8 end)
    status(key, 4425, :succeeded)

    # The Incubation Complex: the three Xenobyte prototypes. Alpha is pulled with a GM hit and uses its abilities through the spell pipeline.
    status(key, 4426, :active)
    move.(wl(48_711))
    status(key, 4426, :succeeded)
    move.(wl(48_521))
    status(key, 4421, :succeeded)
    alpha = eventually(fn -> Enum.find(Instance.creatures_in_range(key, wl(49_360), 60.0, true), &(&1.entity.creature_id == 67_526)) end)
    assert alpha, "Prototype Alpha did not appear"
    client = TestClient.send_packet(client, :client_entity_select, <<alpha.entity.guid::little-32>>)
    client = chat(client, "!script damage 5")
    {client, start} = TestClient.expect(client, :server_spell_start, 90_000)
    assert byte_size(start) > 20
    kill(key, guid, [67_526, 67_527, 67_528])
    for id <- [4423, 4449, 4450], do: status(key, id, :succeeded)
    client = chat(client, "!event advance #{@event} 4424 1")
    status(key, 4424, :succeeded)
    move.(wl(48_717))
    status(key, 4427, :succeeded)

    # The Biomatics Chamber: the panels arrive before Project "Matron".
    status(key, 4429, :active)
    move.(wl(48_712))
    status(key, 4429, :succeeded)
    status(key, 4420, :active)

    matron = fn ->
      key
      |> Instance.creatures_in_range(wl(48_723), 3_000.0, true)
      |> Enum.find(&(&1.entity.creature_id == 69_088))
    end

    assert %{status: :inactive, count: 0} = objective(key, 4417)
    refute matron.(), "Project Matron is killable before objective 4417 opens"

    move.(wl(48_732))
    status(key, 4420, :succeeded)
    status(key, 4417, :active)
    assert eventually(matron), "Project Matron did not appear when objective 4417 opened"
    kill(key, guid, [69_088])
    status(key, 4417, :succeeded)
    assert %{status: :active, count: 0} = objective(key, 4432)
    client = chat(client, "!event advance #{@event} 4432 1")
    client = chat(client, "!event advance #{@event} 4635 3")
    move.(wl(48_657))
    status(key, 4418, :succeeded)

    # The Creche: the Life-Overseer, Captain Hugo.
    status(key, 4430, :active)
    move.(wl(48_713))
    status(key, 4430, :succeeded)
    move.(wl(48_680))
    status(key, 4443, :succeeded)
    kill(key, guid, [67_522])
    status(key, 4444, :succeeded)
    client = chat(client, "!event advance #{@event} 4445 1")
    move.(wl(48_682))
    status(key, 4446, :succeeded)

    # The way out, the ship; the optional objectives; the last word.
    client = chat(client, "!event advance #{@event} 4641 1")
    status(key, 4447, :active)
    move.(wl(48_683))
    status(key, 4447, :succeeded)
    client = chat(client, "!event advance #{@event} 4416 20")
    client = chat(client, "!event advance #{@event} 4431 10")
    client = chat(client, "!event advance #{@event} 4448 2")
    client = chat(client, "!event advance #{@event} 4632 30")
    client = chat(client, "!event advance #{@event} 4642 1")

    {client, end_packet} = TestClient.expect(client, :server_public_event_end, 60_000)
    assert byte_size(end_packet) > 10

    for name <- ["Prototype Alpha", "Prototype Beta", "Prototype Delta", "Project \"Matron\"", "Life-Overseer"] do
      assert_receive {:encounter_event, :defeated, %{name: ^name, world_id: @fz}}, 5_000
    end

    {client, _} = TestClient.collect(client, 500)
    TestClient.close(client)
  end

  test "They Came from Fragment Zero!: a Cargo Crate is created as a CollectableUnit, and collecting it counts", ctx do
    {client, key, guid} = into(ctx, @fz)
    assert eventually(fn -> event_state(key, @event) end)
    # the crates and their objective come when the first wing is done (phase 4, which objective 4429 begins)
    assert %{status: :inactive} = objective(key, 4431)
    # (the player waits by a crate's place: a unit that appears is shown to the players within view range)
    Instance.player_moved(key, guid, @crate_place, {0.0, 0.0, 0.0})
    client = chat(client, "!event activate #{@event} 4429")
    assert eventually(fn -> match?(%{status: :active, count: 0}, objective(key, 4431)) end), "objective 4431: #{inspect(objective(key, 4431))}"

    # A crate on the surface (they stand where the Jabbithole archive saw them): the client is told it is a
    # CollectableUnit (EntityType 8, the six bits after the guid), the only kind its Collect activation acts on
    # (WildStar64.exe 0x1403a6440).
    crate = eventually(fn -> Enum.find(Instance.creatures_in_range(key, @crate_place, 3.0), &(&1.entity.creature_id == 67_965)) end)
    assert crate, "no Cargo Crate at its place"
    crate_guid = crate.entity.guid
    {client, inbox} = TestClient.collect(client, 500)

    types =
      for {:server_entity_create, <<^crate_guid::little-32, type_byte, _::binary>>} <- inbox,
          do: Bitwise.band(type_byte, 0x3F)

    assert types != [], "the client was never told about the crate"
    assert Enum.all?(types, &(&1 == 8)), "entity types sent: #{inspect(types)}"

    # Standing at the crate, the client's activation (the 2 s activate spell 1817) collects it for the event.
    Instance.player_moved(key, guid, crate.entity.position, {0.0, 0.0, 0.0})
    client = TestClient.send_packet(client, :client_activate_unit_cast, <<1::little-32, crate_guid::little-32>>)
    assert eventually(fn -> match?(%{count: 1}, objective(key, 4431)) end), "objective 4431: #{inspect(objective(key, 4431))}"

    # Collected, the crate is gone for the player (ServerEntityDestroy), and it counts once: a second activation
    # (a client that still had it) leaves the count at 1.
    {client, inbox} = TestClient.collect(client, 1_000)
    assert Enum.any?(inbox, &match?({:server_entity_destroy, <<^crate_guid::little-32, _::binary>>}, &1)), "the crate stayed in view"
    assert crate_guid in Instance.hidden_units(key, guid)
    client = TestClient.send_packet(client, :client_activate_unit_cast, <<2::little-32, crate_guid::little-32>>)
    {client, _} = TestClient.collect(client, 2_500)
    assert %{count: 1} = objective(key, 4431)

    # Another crate counts and goes too.
    other =
      Instance.creatures_in_range(key, @crate_place, 3_000.0)
      |> Enum.find(&(&1.entity.creature_id == 67_965 and &1.entity.guid != crate_guid))

    assert other, "no second Cargo Crate"
    other_guid = other.entity.guid
    Instance.player_moved(key, guid, other.entity.position, {0.0, 0.0, 0.0})
    client = TestClient.send_packet(client, :client_activate_unit_cast, <<3::little-32, other_guid::little-32>>)
    assert eventually(fn -> match?(%{count: 2}, objective(key, 4431)) end), "objective 4431: #{inspect(objective(key, 4431))}"
    assert eventually(fn -> other_guid in Instance.hidden_units(key, guid) end)

    {client, _} = TestClient.collect(client, 300)
    TestClient.close(client)
  end

  # The client's own check of an event unit (Creature2 prerequisiteIdAnimState with a PublicEventObjectiveObject
  # condition, type 119): WildStar64.exe 0x1404a0650 passes the unit's QuestChecklistIdx (read from ServerEntityCreate
  # with a sign extension, 0x457247: 255 is -1) to the objective's 0x5f6b70, `(1 << idx) & Count` (Count at +0x18, as
  # the objective's status sets it, 0x5f2510); an index below 0 asks nothing. The Vents' 7393 is "NotEqual" on objective
  # 228 and "Active": the client offers a vent while its bit is clear and the objective runs.
  defp client_counts_unit?(idx_byte, count) do
    idx = if idx_byte >= 128, do: idx_byte - 256, else: idx_byte
    idx >= 0 and Bitwise.band(Bitwise.bsl(1, idx), count) != 0
  end

  # Infestation's vent creatures (Scuttling Shredder, Lashing Horror; normal and veteran) near `at`.
  @vent_creatures [36_505, 36_506, 69_020, 69_021]

  defp vent_attackers(key, at, range),
    do: for(c <- Instance.creatures_in_range(key, at, range), c.entity.creature_id in @vent_creatures, do: c)

  # Kills the vent creatures within 40 m of `at` (the vent's group and the three that come at a player whose contamination
  # reached the top) and waits until none is left alive there. One that is evading (it chased the player past its leash
  # when the player was moved here) takes no damage until it is home again, so each look strikes whoever still stands.
  defp clear_attackers(key, guid, at) do
    cleared =
      eventually(fn ->
        case vent_attackers(key, at, 40.0) do
          [] -> true
          alive -> Enum.each(alive, &Instance.damage_creature(key, &1.entity.guid, guid, 100_000_000)) && false
        end
      end)

    assert cleared, "the vent's attackers are still alive: #{inspect(Enum.map(vent_attackers(key, at, 40.0), &{&1.entity.guid, &1.ai.state}))}"
  end

  # Player report 1003 (1.1.2): "close a vent: the counter ticks up by 1 but the other vents disappear".
  test "Infestation: closing one vent of the Blue Sparrow leaves the other two to close", ctx do
    {client, key, guid} = into(ctx, 1232)
    assert eventually(fn -> event_state(key, 95) end)
    vents_objective = fn -> Enum.find(event_state(key, 95).objective_states, &(&1.id == 228)) end
    # (the vents come after the first few metres onto the ship, objective 1005)
    Instance.player_moved(key, guid, {0.03, -499.88, 26.0}, {0.0, 0.0, 0.0})
    assert eventually(fn -> match?(%{status: :active, count: 0}, vents_objective.()) end)

    vents =
      eventually(fn ->
        found = Enum.filter(Instance.creatures_in_range(key, {0.0, -500.0, 50.0}, 200.0), &(&1.entity.creature_id == 22_493))
        length(found) == 3 && found
      end)

    assert vents, "the three Vents (22493) are not there"
    [first | others] = Enum.map(vents, & &1.entity)

    # The vents' groups (Scripts.InfestationShip: three Lashing Horrors and Scuttling Shredders beside each vent) come with
    # the vents and attack the player standing there. A Lashing Horror's Slashing Frenzy (39866) lands an interrupting
    # crowd control, which stops the vent's activation cast (42366, CastResult 0x101) as it stops any cast, and the vent
    # does not count: whether the hit fell inside the cast was a matter of timing, so the first vent counted in some runs
    # and not in others. As a player does, the test clears a vent's attackers before it closes the vent.
    assert eventually(fn -> length(vent_attackers(key, first.position, 200.0)) >= 9 end), "the vents' groups"
    {client, _} = TestClient.collect(client, 500)

    # Each vent in turn: it counts, it goes for the player, and the vents still open stay in view.
    {client, _} =
      [first | others]
      |> Enum.with_index(1)
      |> Enum.reduce({client, []}, fn {vent, n}, {client, closed} ->
        Instance.player_moved(key, guid, vent.position, {0.0, 0.0, 0.0})
        clear_attackers(key, guid, vent.position)
        client = TestClient.send_packet(client, :client_activate_unit_cast, <<n::little-32, vent.guid::little-32>>)
        assert eventually(fn -> vents_objective.().count == n end), "vent #{n}: #{inspect(vents_objective.())}"
        {client, inbox} = TestClient.collect(client, 1_000)
        closed = [vent.guid | closed]
        open = for v <- [first | others], v.guid not in closed, do: v.guid
        hidden = Instance.hidden_units(key, guid)
        assert vent.guid in hidden, "the closed vent #{n} stayed in view"

        # What the client is sent as the objective's count: a checklist objective's bitmask of the entries done,
        # here the bits of the vents closed (their QuestChecklistIdx, PublicEvent.credit/6), not the number closed.
        count = Map.get(vents_objective.(), :entries, 0)
        assert Enum.count(0..31, &client_counts_unit?(&1, count)) == n

        for g <- open do
          refute g in hidden, "vent #{g} vanished after #{n} closed (hidden: #{inspect(hidden)})"
          refute Enum.any?(inbox, &match?({:server_entity_destroy, <<^g::little-32, _::binary>>}, &1)), "vent #{g} was destroyed for the client"

          # What the client was told of the vent: it must not read the count as this vent closed.
          [c] = for c <- Instance.creatures_in_range(key, {0.0, -500.0, 50.0}, 200.0), c.entity.guid == g, do: c
          idx = BezgelorProtocol.Packets.World.ServerEntityCreate.from_creature(c).quest_checklist_idx
          refute client_counts_unit?(idx, count), "the client shows open vent #{g} (QuestChecklistIdx #{idx}) as closed at count #{count}"
        end

        {client, closed}
      end)

    assert eventually(fn -> vents_objective.().status == :succeeded end)
    {client, _} = TestClient.collect(client, 300)
    TestClient.close(client)
  end

  # Player reports (13 accounts, 1.1.0 to 1.1.2): Freight Supervisor Lola is not inside to hand "Lost in the Ring" to or to start
  # the mission from, and the doors of the wings do not open.
  test "They Came from Fragment Zero!: Lola waits at the arrival, and the airlocks' iris doors stand open", ctx do
    {client, key, _guid} = into(ctx, @fz)
    {client, inbox} = TestClient.collect(client, 1_000)

    # Lola, instance version (71762): the receiver of the four "Lost in the Ring" quests and of the mission's own quest,
    # at their receiver location (WorldLocation2 50722), in view on arrival.
    for quest <- [9837, 9838, 9873, 9874, 10_126], do: assert(71_762 in BezgelorWorld.Quest.Relations.receivers(quest))
    lola = eventually(fn -> Enum.find(Instance.creatures_in_range(key, {9873.75, -765.95, -5848.58}, 2.0), &(&1.entity.creature_id == 71_762)) end)
    assert lola, "Freight Supervisor Lola is not at the arrival"
    lola_guid = lola.entity.guid
    assert Enum.any?(inbox, &match?({:server_entity_create, <<^lola_guid::little-32, _::binary>>}, &1)), "the client was never told about Lola"

    # The six iris doors (Creature2 65769, entity type 4), each drawn in place of its door prop (ActivePropId) and open
    # (StandState State1, 4): the client keeps a door prop shut until a door unit says open.
    expected =
      MapSet.new([
        {3742, 6_247_409},
        {3799, 6_247_409},
        {10_773, 6_247_412},
        {10_797, 6_247_412},
        {12_269, 6_247_386},
        {12_293, 6_247_386}
      ], fn {prop, placement} -> Bitwise.bor(Bitwise.bsl(prop, 32), placement) end)

    doors = for c <- Instance.creatures_in_range(key, {9900.0, -780.0, -6100.0}, 3_000.0, true), c.entity.creature_id == 65_769, do: c
    creates = Enum.map(doors, &BezgelorProtocol.Packets.World.ServerEntityCreate.from_creature/1)
    assert MapSet.new(creates, & &1.active_prop_id) == expected
    assert Enum.all?(creates, &(&1.entity_type == 4))

    for create <- creates,
        do: assert({12, 2, 4} in create.stats, "door #{create.active_prop_id} is not open: #{inspect(create.stats)}")

    TestClient.close(client)
  end

  # Into a mission by its world; returns {client, instance key, guid}.
  defp into(ctx, world) do
    p = player()
    client = enter(ctx.port, p)
    client = chat(client, "!instance enter #{world}")
    {client, <<low, high, _::binary>>} = TestClient.expect(client, :server_change_world, 30_000)
    assert Bitwise.band(low + high * 256, 0x7FFF) == world
    client = loaded(client)
    guid = EntityId.player(p.character.id)
    [instance] = Enum.filter(Instances.list(), &(&1.world_id == world))
    :ok = Instance.update_entity(instance.key, guid, &%{&1 | health: 1_000_000_000, max_health: 1_000_000_000})
    {client, instance.key, guid}
  end

  defp event_state(key, event), do: Instance.scripts(key, :public_events)[event]

  # A step that takes the group to another place: the client is sent there (a teleport inside the instance), every packet checked.
  defp teleported(client, key, event, objective, advance_by) do
    assert eventually(fn -> event_state(key, event) end)
    client = chat(client, "!event advance #{event} #{objective} #{advance_by}")
    {client, <<low, high, _::binary>>} = TestClient.expect(client, :server_change_world, 30_000)
    {low + high * 256, loaded(client)}
  end

  test "Rage Logic: the vehicle choice on the Positron takes the client down to the asteroid and begins the assault", ctx do
    {client, key, _guid} = into(ctx, 1627)
    assert eventually(fn -> event_state(key, 213) end)
    assert event_state(key, 214) == nil
    {world, client} = teleported(client, key, 213, 781, 1)
    assert Bitwise.band(world, 0x7FFF) == 1627
    assert eventually(fn -> match?(%{status: :active}, event_state(key, 214)) end)
    assert eventually(fn -> length(Instance.creatures_in_range(key, {-48.0, -725.0, -33.0}, 400.0, true)) >= 50 end), "the asteroid's Ragebots"
    {client, _} = TestClient.collect(client, 500)
    TestClient.close(client)
  end

  test "Deep Space Exploration: speaking to Captain Tyrania takes the client to the ship standing on end", ctx do
    {client, key, guid} = into(ctx, 2188)
    assert eventually(fn -> event_state(key, 447) end)
    Instance.player_moved(key, guid, wl(39_025), {0.0, 0.0, 0.0})
    assert eventually(fn -> match?(%{status: :succeeded}, Enum.find(event_state(key, 447).objective_states, &(&1.id == 1843))) end)
    {_world, client} = teleported(client, key, 447, 1844, 1)
    assert eventually(fn -> length(Instance.creatures_in_range(key, wl(39_183), 120.0, true)) >= 8 end), "life support's consoles"
    {client, _} = TestClient.collect(client, 500)
    TestClient.close(client)
  end

  test "The Gauntlet: speaking to Pilot Taboro, then the airlock, takes the client to the Proving Ground", ctx do
    {client, key, guid} = into(ctx, 2183)
    assert eventually(fn -> event_state(key, 446) end)
    client = chat(client, "!event advance 446 1821 1")
    assert eventually(fn -> match?(%{status: :active}, Enum.find(event_state(key, 446).objective_states, &(&1.id == 1818))) end)
    Instance.player_moved(key, guid, wl(38_909), {0.0, 0.0, 0.0})
    {client, _} = TestClient.expect(client, :server_change_world, 30_000)
    client = loaded(client)
    assert eventually(fn -> length(Instance.creatures_in_range(key, wl(38_910), 60.0, true)) >= 2 end), "the Bash Brothers"
    {client, _} = TestClient.collect(client, 500)
    TestClient.close(client)
  end
end
