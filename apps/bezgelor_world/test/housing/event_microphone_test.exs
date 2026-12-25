defmodule BezgelorWorld.Housing.EventMicrophoneTest do
  @moduledoc """
  Winterfest's caroling microphone by the entrance of a residence (`BezgelorWorld.Zone.HousingMicrophone`), in the
  home's zone: who sees it, that it comes and goes with the event in a home that is loaded, that it counts the
  home once beside a microphone the owner placed, and that nothing of it is stored. The whole quest over the wire is
  in `BezgelorWorld.E2E.CarolingSessionTest`.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.TestHelpers, only: [wait_until: 2]
  import ExUnit.CaptureLog, only: [capture_log: 1]

  alias BezgelorCore.{Entity, EntityClock, EntityId}
  alias BezgelorDb.Housing, as: Db
  alias BezgelorProtocol.{CreatureView, PacketReader, PacketWriter}
  alias BezgelorProtocol.Packets.World.ServerEntityCreate
  alias BezgelorWorld.{CreatureViewers, Housing, Instances, LiveEvents}
  alias BezgelorWorld.Quest.{MemoryStore, ResidenceSteps}
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @dominion 10_459
  @exile 10_460
  @step %{@dominion => 21_151, @exile => 21_152}
  @mic 72_513
  @house 1229

  setup do
    previous = Application.fetch_env(:bezgelor_world, :live_event_overrides)
    LiveEvents.override("winterfest", :on)

    on_exit(fn ->
      case previous do
        {:ok, v} -> Application.put_env(:bezgelor_world, :live_event_overrides, v)
        :error -> Application.delete_env(:bezgelor_world, :live_event_overrides)
      end
    end)

    {_, host} = account_with_character()
    {_, guest} = account_with_character()
    {:ok, residence} = Housing.ensure_residence(host)
    {:ok, host: host, guest: guest, rid: residence.id}
  end

  test "a visitor with the step open sees it, whichever of the two quests it is", ctx do
    key = home(ctx.rid)

    for quest <- [@dominion, @exile] do
      give(ctx.guest, quest)
      guid = join(key, ctx.guest)
      unit = microphone!(key)
      refute hidden?(key, guid, unit), "quest #{quest}: the microphone is kept from the visitor"
      Instance.leave(key, guid)
    end
  end

  test "it stands on the landing pad as the owner's microphone does: same creature, same bit",
       ctx do
    key = home(ctx.rid)
    creature = Instance.get_creature(key, microphone!(key))
    assert creature.entity.creature_id == @mic
    assert creature.spawn_def.quest_checklist_idx == ResidenceSteps.bit(ctx.rid)

    {:ok, %{position: arrival}} = BezgelorProtocol.Teleport.world_location(17_419)
    {:ok, %{position: exit}} = BezgelorProtocol.Teleport.world_location(20_537)
    assert_in_delta away(creature.entity.position, arrival), 6.1, 0.2
    assert away(creature.entity.position, exit) > 8.0

    # The pad is a prop: a client told to set the unit down on the ground looks for the terrain under it.
    assert creature.spawn_def.keep_height

    # The landing pad and a placed microphone use the same display.
    assert creature.spawn_def.display_info == 27_637
  end

  test "the home looks as before to a visitor without the quest, to one who has finished the step, and to its owner",
       ctx do
    key = home(ctx.rid)
    unit = microphone!(key)

    guid = join(key, ctx.guest)
    assert hidden?(key, guid, unit), "a visitor without the quest sees the microphone"
    Instance.leave(key, guid)

    give(ctx.guest, @exile, state: 2, objectives: [6])
    guid = join(key, ctx.guest)
    assert hidden?(key, guid, unit), "a visitor who has sung in six homes sees the microphone"

    give(ctx.host, @exile)
    owner = join(key, ctx.host)
    assert hidden?(key, owner, unit), "the owner sees the microphone in their own home"
  end

  test "a home that is loaded gets it when Winterfest starts and loses it when it stops", ctx do
    LiveEvents.override("winterfest", :off)
    key = home(ctx.rid)
    assert microphone(key) == nil

    {_, other} = account_with_character()
    give(ctx.guest, @exile)
    join(key, ctx.guest, forwarder(:guest))
    other_guid = join(key, other, forwarder(:other))

    LiveEvents.override("winterfest", :on)
    wait_until(fn -> microphone(key) != nil end, 5_000)
    unit = microphone(key)

    assert_receive {:guest, :server_entity_create, <<^unit::little-32, _::bits>>}, 5_000
    assert hidden?(key, other_guid, unit)
    refute_receive {:other, :server_entity_create, <<^unit::little-32, _::bits>>}, 500
    # The connection keeps it out of the view that follows the player's moves.
    assert_received {:other, :hide_creature, ^unit}

    LiveEvents.override("winterfest", :off)
    assert_receive {:guest, :server_entity_destroy, <<^unit::little-32, _::bits>>}, 5_000
    assert microphone(key) == nil
    assert Instance.get_creature(key, unit) == nil
  end

  # The owner's microphone on the landing pad, 4.9 m from the event's, and in a room of the house, which is below the
  # plot: its decor's plot and numbers, in the residence's own axes or the house building's (`Housing.Rules.decor_axes/2`;
  # plug 295, a house, stands in world 1829's cell), and where in the world that is.
  @house_plug 295
  @owners %{
    "on the landing pad" => {0x7FFF_FFFF, {115.0, 7.1, 100.0}, {1572.0, -707.9, 1325.0}},
    "in the house" => {0, {0.0, -180.0, 10.0}, {1478.502, -895.44, 1444.227}}
  }

  for where <- Map.keys(@owners) do
    test "beside a microphone the owner placed #{where}, the home counts once, whichever is used",
         ctx do
      {plot, decor, world} = @owners[unquote(where)]
      :ok = Db.put_plot(ctx.rid, 0, %{plug_item_id: @house_plug, build_state: 4})
      {:ok, _} = Db.insert_decor(ctx.rid, [placed_microphone(plot, decor)])
      key = home(ctx.rid)

      {:ok, props} =
        GenServer.call(Instance.via_tuple(elem(key, 0), elem(key, 1)), {:housing, :props})

      [placed] = Map.values(props)
      ours = microphone!(key)
      assert ours != placed
      assert_in_delta away(place(key, placed), world), 0.0, 0.01
      assert Instance.get_creature(key, placed).spawn_def.display_info == 27_637

      for {first, second} <- [{ours, placed}, {placed, ours}] do
        give(ctx.guest, @exile)
        guid = join(key, ctx.guest, nil, place(key, first))
        refute hidden?(key, guid, placed)
        refute hidden?(key, guid, ours)

        Instance.activate_unit(key, guid, first, :cast, 1)
        wait_until(fn -> sung(ctx.guest) == [1] end, 8_000)
        wait_until(fn -> hidden?(key, guid, ours) end, 2_000)
        refute hidden?(key, guid, placed), "the owner's own microphone went from view"

        # The other one, in the same visit, and after a new entry beside it.
        Instance.activate_unit(key, guid, second, :cast, 2)
        Process.sleep(2_500)
        assert sung(ctx.guest) == [1]
        Instance.leave(key, guid)

        guid = join(key, ctx.guest, nil, place(key, second))
        assert hidden?(key, guid, ours), "the event's microphone is back after a new entry"
        Instance.activate_unit(key, guid, second, :cast, 3)
        Process.sleep(2_500)
        assert sung(ctx.guest) == [1]
        Instance.leave(key, guid)
      end

      # The owner's microphone is all the home has stored.
      assert [%{decor_info_id: 2_464}] = Db.load(ctx.rid).decor
    end
  end

  test "a visitor gets the placed unit and the owner can move it without saving the hidden size",
       ctx do
    plot = 0x7FFF_FFFF
    decor = placed_microphone(plot, {23.5, 0.29, 39.85})
    {:ok, [%{id: id}]} = Db.insert_decor(ctx.rid, [%{decor | scale: 2.0}])
    key = {world, instance} = home(ctx.rid)
    owner = forwarder(:owner)
    visitor = forwarder(:visitor)
    host = join(key, ctx.host, owner)
    give(ctx.guest, @dominion)
    join(key, ctx.guest, visitor)
    original = attached(:visitor, ctx.rid, id)
    assert attached(:owner, ctx.rid, id) == original

    # Both connections already know the old unit. Neither player moves during either edit.
    for pid <- [owner, visitor], do: CreatureViewers.add(original, pid)
    on_exit(fn -> Enum.each([owner, visitor], &CreatureViewers.remove_all/1) end)

    session = %{world_id: world, instance_id: instance, entity_guid: host}
    Housing.zone_request(session, {:edit_mode, true})

    move = %{
      residence: {1, ctx.rid},
      id: id,
      decor_type: 4,
      decor_info_id: 2464,
      hook_index: 0,
      plot_index: plot,
      parent_id: 0,
      colour_shift: 0,
      scale: 0.009999999776482582,
      position: {25.0, 0.29, 39.85},
      rotation: {0.0, 0.0, 0.0, 1.0}
    }

    Housing.zone_request(session, {:decor_update, 1, [move]})
    moved = replacement(key, ctx.rid, id, original)
    assert [%{id: ^id, scale: 2.0, x: 25.0}] = Db.load(ctx.rid).decor
    assert %{display_info: 27_637, scale: scale} = Instance.get_creature(key, moved).spawn_def
    assert_in_delta scale, 0.666, 0.000001

    Housing.zone_request(session, {:decor_update, 1, [%{move | scale: 1.0}]})
    resized = replacement(key, ctx.rid, id, moved)
    assert [%{id: ^id, scale: 1.0}] = Db.load(ctx.rid).decor

    # A new visitor without the quest sees only the placed microphone, at its new size.
    {_, late} = account_with_character()
    at = place(key, resized)
    guid = join(key, late, forwarder(:late), at)
    assert attached(:late, ctx.rid, id) == resized

    try do
      start = EntityClock.now()

      {packets, view} =
        CreatureView.enter_world(%{entity_guid: guid, instance_id: instance}, world, at)

      finish = EntityClock.now()

      microphones =
        for unit <- view.visible_creatures,
            Instance.get_creature(key, unit).entity.creature_id == @mic,
            do: unit

      assert microphones == [resized]
      creature = Instance.get_creature(key, resized)
      assert_in_delta creature.spawn_def.scale, 0.333, 0.000001

      creates =
        for {:server_entity_create, <<^resized::little-32, _::bits>> = bytes} <- packets,
            do: bytes

      assert [bytes] = creates
      assert_create(bytes, creature, start, finish)
    after
      CreatureView.clear(%{})
    end
  end

  # A fresh encoding can be a millisecond later. Check the actual movement time against
  # the entry interval, then use it to compare the entire NonPlayer create, including SetScale.
  defp assert_create(bytes, creature, start, finish) do
    packet = ServerEntityCreate.from_creature(creature)
    # Guid, type, creature id, checklist, flags, stat count. A data stat has one extra word.
    header = 32 + 6 + 18 + 8 + 8 + 5
    stats = Enum.sum(for {_, type, _} <- packet.stats, do: if(type == 2, do: 71, else: 39))
    {:ok, _, reader} = PacketReader.read_bits(PacketReader.new(bytes), header + stats)
    {:ok, time, _} = PacketReader.read_bits(reader, 32)
    assert Bitwise.band(time - start, 0xFFFF_FFFF) <= Bitwise.band(finish - start, 0xFFFF_FFFF)
    {:ok, writer} = ServerEntityCreate.write(%{packet | time: time}, PacketWriter.new())
    assert bytes == PacketWriter.to_binary(writer)
  end

  defp replacement(key, residence, decor, old) do
    # Read back the result of the edit from the zone before checking both connections.
    assert Instance.get_creature(key, old) == nil
    new = attached(:owner, residence, decor)
    assert attached(:visitor, residence, decor) == new
    refute old == new

    # The same connection forwards the destroy and create before the attachment.
    for who <- [:owner, :visitor] do
      assert_received {^who, :server_entity_destroy, <<^old::little-32, _::bits>>}
    end

    missing =
      for who <- [:owner, :visitor],
          not received_create?(who, new),
          do: who

    assert missing == [], "missing ServerEntityCreate for stationary players #{inspect(missing)}"
    new
  end

  defp received_create?(who, unit) do
    receive do
      {^who, :server_entity_create, <<^unit::little-32, _::bits>>} -> true
    after
      0 -> false
    end
  end

  defp attached(who, residence, decor) do
    assert_receive {^who, :server_housing_attach_unit_to_decor_item, data}, 2_000
    {:ok, _realm, r} = PacketReader.read_bits(PacketReader.new(data), 14)
    {:ok, ^residence, r} = PacketReader.read_bits(r, 64)
    {:ok, ^decor, r} = PacketReader.read_bits(r, 64)
    {:ok, guid, _} = PacketReader.read_bits(r, 32)
    guid
  end

  test "nothing of it is stored and it is no decor of the home", ctx do
    key = home(ctx.rid)
    assert is_integer(microphone!(key))

    assert {:ok, props} =
             GenServer.call(Instance.via_tuple(elem(key, 0), elem(key, 1)), {:housing, :props})

    assert props == %{}
    assert Db.load(ctx.rid).decor == []
  end

  test "a home whose microphone cannot be spawned says so in one line of the log, and loads",
       ctx do
    # The creature's row is out of the data while the home loads.
    creatures = :bezgelor_data_creatures
    [row] = :ets.lookup(creatures, @mic)
    on_exit(fn -> :ets.insert(creatures, row) end)
    :ets.delete(creatures, @mic)
    test = self()

    log = capture_log(fn -> send(test, {:home, home(ctx.rid)}) end)
    assert_received {:home, {world, instance} = key}

    line = "caroling microphone of residence #{ctx.rid} not spawned: :template_not_found"
    assert length(String.split(log, line)) == 2, "not one line of the log says it: #{log}"

    assert microphone(key) == nil
    assert :sys.get_state(Instance.via_tuple(world, instance)).housing.residence.id == ctx.rid
    give(ctx.guest, @exile)
    guid = join(key, ctx.guest)
    assert Map.has_key?(:sys.get_state(Instance.via_tuple(world, instance)).player_info, guid)
  end

  test "a home that shares its mark with one sung in says so, and shows no microphone", ctx do
    key = home(ctx.rid)
    bit = ResidenceSteps.bit(ctx.rid)

    give(ctx.guest, @exile,
      objectives: [1],
      checklist: %{0 => Bitwise.bsl(1, bit)},
      used_units: [
        {@step[@exile], {:residence, ctx.rid + 32, :visited}, System.system_time(:millisecond)}
      ]
    )

    guid = join(key, ctx.guest, forwarder(:guest))
    assert hidden?(key, guid, microphone!(key))
    assert Enum.any?(chat(), &(&1 =~ "shares its mark")), "the visitor is not told why"

    # One who sang in this very home needs no word.
    Instance.leave(key, guid)

    give(ctx.guest, @exile,
      objectives: [1],
      checklist: %{0 => Bitwise.bsl(1, bit)},
      used_units: [
        {@step[@exile], {:residence, ctx.rid, :visited}, System.system_time(:millisecond)}
      ]
    )

    guid = join(key, ctx.guest, forwarder(:guest))
    assert hidden?(key, guid, microphone!(key))
    refute Enum.any?(chat(), &(&1 =~ "shares its mark"))
  end

  # -- the home ------------------------------------------------------------------------------------

  defp home(rid) do
    instance_id = 500_000 + System.unique_integer([:positive])

    {:ok, _pid} =
      InstanceSupervisor.start_instance(@house, instance_id, %{
        id: @house,
        name: "Residence test",
        instance: %{owner: {:residence, rid}}
      })

    on_exit(fn ->
      InstanceSupervisor.stop_instance(@house, instance_id)
      Instances.force_reset({@house, instance_id})
    end)

    key = {@house, instance_id}
    _ = Instance.info(key)
    key
  end

  defp microphone({world, instance}),
    do: Map.get(:sys.get_state(Instance.via_tuple(world, instance)).housing, :microphone)

  defp microphone!(key), do: microphone(key) || flunk("no event microphone stands in the home")

  defp hidden?(key, guid, unit), do: MapSet.member?(Instance.hidden_units(key, guid), unit)

  defp place(key, unit), do: Instance.get_creature(key, unit).entity.position

  defp placed_microphone(plot, {x, y, z}) do
    %{
      decor_info_id: 2_464,
      decor_type: 4,
      plot_index: plot,
      scale: 1.0,
      x: x,
      y: y,
      z: z,
      qx: 0.0,
      qy: 0.0,
      qz: 0.0,
      qw: 1.0
    }
  end

  # -- the players --------------------------------------------------------------------------------

  defp give(character, quest_id, opts \\ []) do
    MemoryStore.save_quest(
      character.id,
      Map.merge(
        %{
          id: quest_id,
          state: 1,
          flags: 2,
          objectives: [0],
          reset: nil,
          used_units: [],
          checklist: %{}
        },
        Map.new(opts)
      )
    )

    # One of the two at a time.
    for other <- [@dominion, @exile],
        other != quest_id,
        do: MemoryStore.delete_quest(character.id, other)

    :ok
  end

  defp sung(character), do: MemoryStore.dump(character.id).quests[@exile].objectives

  defp join(key, character, connection \\ nil, position \\ {1573.5, -707.93, 1322.7}) do
    entity = %Entity{
      guid: EntityId.player(character.id),
      type: :player,
      name: character.name,
      level: character.level,
      position: position,
      rotation: {0.0, 0.0, 0.0},
      health: 600,
      max_health: 600
    }

    :ok = Instance.enter(key, entity, character, connection || forwarder(:nobody))
    entity.guid
  end

  # A connection that hands the test what it is sent.
  defp forwarder(tag) do
    test = self()
    spawn_link(fn -> forward(test, tag) end)
  end

  defp forward(test, tag) do
    receive do
      {:"$gen_cast", {:send_packet, opcode, data}} -> send(test, {tag, opcode, data})
      {:hide_creature, unit} -> send(test, {tag, :hide_creature, unit})
      _ -> :ok
    end

    forward(test, tag)
  end

  defp chat(lines \\ []) do
    receive do
      {:guest, :server_chat, data} -> chat([chat_text(data) | lines])
    after
      500 -> lines
    end
  end

  # The text of a system line (ServerChat's layout).
  defp chat_text(data) do
    {:ok, _channel, r} = PacketReader.read_bits(PacketReader.new(data), 14)
    {:ok, _id, r} = PacketReader.read_bits(r, 64)
    {:ok, _flags, r} = PacketReader.read_bits(r, 3)
    {:ok, _realm, r} = PacketReader.read_bits(r, 14)
    {:ok, _from, r} = PacketReader.read_bits(r, 64)
    {:ok, _name, r} = PacketReader.read_wide_string(r)
    {:ok, _from_realm, r} = PacketReader.read_wide_string(r)
    {:ok, _presence, r} = PacketReader.read_bits(r, 3)
    {:ok, text, _r} = PacketReader.read_wide_string(r)
    text
  end

  defp away({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) ** 2 + (y1 - y2) ** 2 + (z1 - z2) ** 2)
end
