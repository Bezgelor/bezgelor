defmodule BezgelorWorld.E2E.EvilFromTheEtherGroupSessionTest do
  @moduledoc """
  Evil from the Ether (expedition, world 3404, finder map 107, type 8) with five headless clients
  (level 22: Warrior, Medic, Esper, Stalker, Spellslinger): they group up, queue as a party, pass the
  role check and the ready check, are taken into the group's instance and play public event 781 from
  Captain Weir's first talk to the last:

    * the group walks to the airlock, the power plant, the crew quarters, the teleport controls
      (ClientEntityCommand), is taken into the Medical Bay, to the upper deck and back by the phase scripts;
    * the rooms' creatures appear as their phase begins; the Katja Zarkhov fight is the creature's
      death by damage (she is killed, not fought), the drive schematics drop where she stood;
    * the controls, the crates, the portals' organisms and the schematics are the real steps: the leader walks up and
      uses each unit over the wire (Captain Weir's two talks and the seven crew logs too), and the creatures are
      killed (issues 1575, 2560, 2594): nothing is advanced by hand;
    * one member dies on the upper deck and wakes there, with the group, not on Captain Weir's ship;
    * the event ends in success with all three bonus objectives (gold): every client gets
      ServerPublicEventEnd, ServerExperienceGained and MatchFinished; five medals; no lockout.

  The level gate: a level 21 character queueing for map 107 gets the finder's Level result (the game
  type admits 22 and up). The run by command is the same walk (`!instance enter 3404`).
  """
  use BezgelorDb.DataCase

  alias BezgelorProtocol.PacketWriter
  alias BezgelorWorld.{GroupRun, Instances, TestClient}
  alias BezgelorWorld.Zone.Instance

  import GroupRun, only: [move: 2, until: 2]

  @moduletag timeout: 900_000

  # InteractionType TalkTo (ClientEntityInteract)
  @talk 0x25

  @world 3404
  @map 107
  @event 781

  setup_all do
    {:ok, _} =
      BezgelorProtocol.TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_efte_group_listener
      )

    on_exit(fn -> BezgelorProtocol.TcpListener.stop(:e2e_efte_group_listener) end)
    {:ok, port: BezgelorProtocol.TcpListener.get_port(:e2e_efte_group_listener)}
  end

  setup do
    Application.put_env(:bezgelor_world, :gm_commands_for_all, true)

    on_exit(fn ->
      Application.delete_env(:bezgelor_world, :gm_commands_for_all)
      :sys.replace_state(BezgelorWorld.Matching.Manager, fn s -> %{s | core: BezgelorWorld.Matching.Core.new()} end)
      for i <- Instances.list(), do: Instances.force_reset(i.key)
    end)

    {:ok, players: GroupRun.players("Ether", 22)}
  end

  defp wl(id) do
    {:ok, w} = BezgelorData.get_world_location(id)
    {w.position0 / 1, w.position1 / 1, w.position2 / 1}
  end

  defp status(zone, id, wanted),
    do:
      until(
        fn -> GroupRun.objective_status(zone, @event, id) == wanted end,
        "objective #{id} #{wanted}: #{inspect(GroupRun.objective_status(zone, @event, id))}"
      )

  defp count(zone, id), do: length(GroupRun.alive(zone, id))

  # The real step: the creatures are killed by damage, as a player's hits would (the kill path, its credit).
  defp kill(zone, killer, id) do
    for c <- GroupRun.alive(zone, id), do: Instance.damage_creature(zone, c.entity.guid, killer, 100_000_000)
  end

  # Katja hangs over the bridge, where she was placed, tied by a beam (Spell4 81640) to the large portal behind her.
  defp assert_katja_floats([leader | others], zone) do
    wait_count(zone, 71_832, 1)
    [katja] = GroupRun.alive(zone, 71_832)
    [portal] = GroupRun.alive(zone, 71_134)
    {_x, y, _z} = katja.entity.position
    assert_in_delta y, -830.04, 0.01
    {leader, _} = leader |> TestClient.clear() |> TestClient.collect(2_500)

    beams =
      for {:server_spell_start, data} <- leader.inbox,
          size = bit_size(data),
          <<bits::little-size(size)>> = data,
          field = fn at, width -> bits |> Bitwise.bsr(at) |> Bitwise.band(Bitwise.bsl(1, width) - 1) end,
          field.(32, 18) == 81_640 and field.(86, 32) == katja.entity.guid,
          do: field.(134, 32)

    assert portal.entity.guid in beams, "Katja's beam to her portal is sent: #{inspect(beams)}"
    [leader | others]
  end

  # The real step: the leader walks up to each standing unit of `id` and uses it once (ClientActivateUnitCast), and the
  # event's `objective` counts it before the next (a use is a cast, the generators' takes 8 s). A use that does not count
  # fails with what the server answered. The repaired door control and the generators open a small game on the client
  # (castMethod 5): it is started and won.
  defp click([leader | others], zone, id, objective) do
    units = GroupRun.alive(zone, id)
    assert units != [], "a unit of #{id} to use"

    leader =
      for {c, n} <- Enum.with_index(units, 1), reduce: leader do
        leader ->
          before = progress(zone, objective)
          leader = leader |> move(c.entity.position) |> TestClient.clear()
          leader = TestClient.send_packet(leader, :client_activate_unit_cast, <<n::little-32, c.entity.guid::little-32>>)
          leader = play_game(leader, fn -> progress(zone, objective) > before end)
          counted? = Enum.any?(1..150, fn _ -> progress(zone, objective) > before || (Process.sleep(100) && false) end)
          {leader, answers} = TestClient.collect(leader, 200)

          casts =
            for {op, data} <- answers, op in [:server_spell_cast_result, :server_spell_start] do
              {op, binary_part(data, 0, min(byte_size(data), 12))}
            end

          counted? ||
            flunk("""
            objective #{objective} does not count unit #{n} of #{id}: #{inspect(progress(zone, objective))}
            cast results: #{inspect(casts, limit: 40)}
            packets: #{inspect(Enum.frequencies_by(answers, &elem(&1, 0)), limit: :infinity)}
            """)

          leader
      end

    [leader | others]
  end

  # The use's ServerSpellStart (the server's cast id u32, Spell4 18 bits): a spell that opens a game is answered as the
  # client does, 3 when it starts and 1 when it is won (ClientSpellClientSideInteraction).
  defp play_game(client, done?, rounds \\ 25, answered \\ []) do
    {client, packets} = TestClient.collect(client, 1_000)

    starts =
      for {:server_spell_start, <<cast_id::little-32, spell::little-32, _::binary>>} <- packets,
          cast_id not in answered,
          {:ok, spell4} = BezgelorData.Store.get(:spells, Bitwise.band(spell, 0x3FFFF)),
          BezgelorWorld.Spell.CastMethod.of(spell4) == 5,
          do: cast_id

    client = Enum.reduce(starts, client, fn cast_id, c -> c |> answer(cast_id, 3) |> answer(cast_id, 1) end)

    if rounds <= 1 or done?.(),
      do: client,
      else: play_game(client, done?, rounds - 1, starts ++ answered)
  end

  defp answer(client, cast_id, response) do
    payload =
      PacketWriter.new()
      |> PacketWriter.write_bits(cast_id, 32)
      |> PacketWriter.write_bits(response, 3)
      |> PacketWriter.write_bits(0, 32)
      |> PacketWriter.flush_bits()
      |> PacketWriter.to_binary()

    TestClient.send_packet(client, :client_spell_client_side_interaction, payload)
  end

  # How far an objective is: {done?, count}.
  defp progress(zone, id) do
    o = Enum.find(GroupRun.public_event(zone, @event).objective_states, &(&1.id == id))
    {if(o.status == :succeeded, do: 1, else: 0), o.count}
  end

  # The real step: the leader walks up to a unit and talks to it (ClientEntityInteract, as the client's Talk does).
  defp talk([leader | others], zone, id) do
    [c | _] = GroupRun.alive(zone, id)
    leader = move(leader, c.entity.position)
    leader = TestClient.send_packet(leader, :client_entity_interact, interact(c.entity.guid, @talk))
    {leader, _} = TestClient.collect(leader, 1_000)
    [leader | others]
  end

  defp interact(guid, type),
    do: PacketWriter.new() |> PacketWriter.write_uint32(guid) |> PacketWriter.write_bits(type, 7) |> PacketWriter.to_binary()

  # A member dies and wakes at the Holo-Crypt: the client is sent to the place, and loads there.
  defp die_and_wake([leader, member | others], zone, character, place) do
    member = member |> TestClient.clear() |> GroupRun.chat("!death kill")
    {member, _} = TestClient.expect(member, :server_resurrection_show, 10_000)
    # (the countdown before the choice)
    Process.sleep(1_200)

    accept =
      PacketWriter.new()
      |> PacketWriter.write_uint32(0)
      |> PacketWriter.write_bits(0x02, 7)
      |> PacketWriter.write_bits(0, 32)
      |> PacketWriter.to_binary()

    member = member |> TestClient.clear() |> TestClient.send_packet(:client_resurrect_accept, accept)
    {member, @world} = GroupRun.change_world(member)
    {member, _} = TestClient.expect(member, :server_instance_settings)
    member = GroupRun.loaded(member)
    {x, y, z} = wl(place)

    until(
      fn ->
        case Instance.get_entity(zone, BezgelorCore.EntityId.player(character.id)) do
          {:ok, %{position: {px, _, pz}}} -> abs(px - x) < 2 and abs(pz - z) < 2
          _ -> false
        end
      end,
      "the member wakes at #{inspect({x, y, z})}"
    )

    [leader, member | others]
  end

  defp wait_count(zone, id, n),
    do: until(fn -> count(zone, id) == n end, "#{n} of creature #{id}, have #{count(zone, id)}")

  # Everyone to a place (a walk, over the wire).
  defp gather(clients, place), do: Enum.map(clients, &move(&1, wl(place)))

  # The ship's crew is hostile; the group stands through it (health raised), the ones that are not the
  # creature being waited for are put down so the walk is not interrupted.
  @hostile [71_025, 71_040, 71_042, 71_066, 71_068, 71_074, 71_466, 71_467, 71_468, 71_469]
  defp pacify(zone, killer) do
    for c <- GroupRun.alive(zone, @hostile),
        do: Instance.damage_creature(zone, c.entity.guid, killer, 100_000_000)
  end

  # A change of world gives the player's unit its other id.
  defp same_player(guid), do: guid |> BezgelorCore.EntityId.character_id() |> BezgelorCore.EntityId.player()

  defp play(zone, clients, killer, second) do
    pacify(zone, killer)

    for id <- [4944, 4947, 4942],
        do: assert(GroupRun.objective_status(zone, @event, id) == :active)

    # Captain Weir -> the airlock (phase 1); the group gathers there.
    clients = talk(clients, zone, 70_999)
    status(zone, 4908, :active)
    wait_count(zone, 71_003, 1)
    clients = gather(clients, 50_278)
    status(zone, 4908, :succeeded)

    # Phase 2: the server takes the group from the airlock into the Shade's Medical Bay (issue 1575), through
    # ChangeWorld into the same instance, as for the upper deck.
    clients =
      for c <- clients do
        {c, @world} = GroupRun.change_world(c)
        {c, _} = TestClient.expect(c, :server_instance_settings)
        GroupRun.loaded(c)
      end

    killer = same_player(killer)

    until(
      fn -> GroupRun.public_event(zone, @event).members == 5 end,
      "the five in the event in the Medical Bay"
    )

    # The decontamination bay, the crates, the repaired control, the medbay.
    wait_count(zone, 71_283, 1)
    clients = click(clients, zone, 71_283, 4937)
    status(zone, 4937, :succeeded)
    wait_count(zone, 71_322, 3)
    clients = click(clients, zone, 71_322, 4956)
    status(zone, 4956, :succeeded)
    status(zone, 4957, :active)
    wait_count(zone, 71_323, 1)
    clients = click(clients, zone, 71_323, 4957)
    status(zone, 4957, :succeeded)
    wait_count(zone, 71_371, 1)
    pacify(zone, killer)
    clients = click(clients, zone, 71_371, 4938)
    status(zone, 4938, :succeeded)
    wait_count(zone, 71_287, 1)
    kill(zone, killer, 71_287)
    status(zone, 4939, :succeeded)

    # The corridor of lasers; the power plant.
    wait_count(zone, 71_311, 22)
    clients = gather(clients, 50_631)
    status(zone, 4940, :succeeded)
    wait_count(zone, 71_374, 1)
    pacify(zone, killer)
    clients = clients |> click(zone, 71_374, 4941) |> click(zone, 71_375, 4941)
    status(zone, 4941, :succeeded)

    # The crew quarters, the organism, the waves, the teleport controls.
    status(zone, 4974, :active)
    clients = gather(clients, 50_622)
    status(zone, 4974, :succeeded)
    wait_count(zone, 71_621, 1)
    kill(zone, killer, 71_621)
    status(zone, 4975, :succeeded)
    # (retail's order, the tracker of two recordings: restore the teleporter, find it, the organisms that come out of it)
    wait_count(zone, 71_631, 1)
    clients = click(clients, zone, 71_631, 4978)
    status(zone, 4978, :succeeded)
    status(zone, 4976, :active)
    clients = gather(clients, 50_623)
    status(zone, 4976, :succeeded)
    wait_count(zone, 71_628, 2)
    kill(zone, killer, 71_628)
    status(zone, 4977, :succeeded)
    clients = gather(clients, 50_632)
    status(zone, 4979, :succeeded)

    # Phase 16: the server takes the group up to the upper deck: each client is sent through ChangeWorld
    # (into the same instance) and loads there again.
    clients =
      for c <- clients do
        {c, @world} = GroupRun.change_world(c)
        {c, _} = TestClient.expect(c, :server_instance_settings)
        GroupRun.loaded(c)
      end

    killer = same_player(killer)

    until(
      fn -> GroupRun.public_event(zone, @event).members == 5 end,
      "the five in the event on the upper deck"
    )

    # The second member dies there: the Holo-Crypt is the upper deck's start, not Captain Weir's ship.
    pacify(zone, killer)
    clients = die_and_wake(clients, zone, second, 50_343)

    until(
      fn -> GroupRun.public_event(zone, @event).members == 5 end,
      "the one who died in the event again"
    )

    pacify(zone, killer)
    clients = gather(clients, 50_348)
    status(zone, 4920, :succeeded)

    # The bridge access hall, the bridge, the drive, Katja.
    # The hall's portal: its three Tethered Organisms are tied to it; killing them destroys it (#2560).
    wait_count(zone, 71_132, 1)
    wait_count(zone, 71_133, 3)
    kill(zone, killer, 71_133)
    status(zone, 4921, :succeeded)
    assert count(zone, 71_132) == 0
    status(zone, 4922, :active)
    clients = gather(clients, 50_349)
    status(zone, 4922, :succeeded)
    # The bridge: three portals with four organisms each; the bar counts the portals destroyed.
    wait_count(zone, 71_221, 3)
    wait_count(zone, 71_133, 12)
    clients = assert_katja_floats(clients, zone)
    kill(zone, killer, 71_133)
    status(zone, 4923, :succeeded)
    assert count(zone, 71_221) == 0
    wait_count(zone, 71_228, 1)
    clients = click(clients, zone, 71_228, 4924)
    status(zone, 4924, :succeeded)
    wait_count(zone, 71_037, 1)
    until(fn -> count(zone, 71_832) == 0 end, "one Katja: the floating one is gone when she comes down to fight")
    [katja] = GroupRun.alive(zone, 71_037)
    Instance.damage_creature(zone, katja.entity.guid, killer, 100_000_000)
    status(zone, 4925, :succeeded)
    wait_count(zone, 71_821, 1)

    # The seven crew logs, all still lying where they were. (Before the schematics: with those the escape begins, and its
    # portals hit who stands still.)
    wait_count(zone, 71_234, 7)
    clients = click(clients, zone, 71_234, 4947)
    clients = click(clients, zone, 71_821, 5013)
    status(zone, 5013, :succeeded)

    # The escape: standing at the teleporter completes 4927; back to Weir's ship; all the crew logs; the last talk.
    status(zone, 4927, :active)
    clients = gather(clients, 50_343)
    status(zone, 4927, :succeeded)

    clients =
      for c <- clients do
        {c, @world} = GroupRun.change_world(c)
        {c, _} = TestClient.expect(c, :server_instance_settings)
        GroupRun.loaded(c)
      end

    # (the five are members of the event again before the last objectives: a member still loading would miss the end)
    until(
      fn -> GroupRun.public_event(zone, @event).members == 5 end,
      "the five in the event again"
    )

    status(zone, 4948, :active)
    talk(clients, zone, 70_999)
  end

  defp run(ctx, enter) do
    {leader, members} = GroupRun.logged_in_group(ctx.port, ctx.players)
    clients = enter.([leader | members])
    zone = GroupRun.instance_zone(@world, ctx.players, @event)
    killer = BezgelorCore.EntityId.player(hd(ctx.players).character.id)
    {zone, play(zone, clients, killer, Enum.at(ctx.players, 1).character)}
  end

  defp assert_gold(zone) do
    assert %{status: :success} = GroupRun.public_event(zone, @event)

    assert %{4944 => :succeeded, 4942 => :succeeded, 4947 => :succeeded} =
             GroupRun.public_event(zone, @event).bonus

    assert Enum.all?(Map.values(GroupRun.public_event(zone, @event).medals), &(&1 == 3)),
           "gold for all five"
  end

  test "a group of five of mixed classes queues for Evil from the Ether as a party, is matched into it and plays it to the end",
       ctx do
    {zone, clients} = run(ctx, &GroupRun.enter_by_finder(&1, ctx.players, 8, @map, @world))
    clients = GroupRun.assert_paid(zone, @event, clients, ctx.players, finder: true)
    assert_gold(zone)

    clients = GroupRun.leave_by_finder(clients)
    Enum.each(clients, &TestClient.close/1)
  end

  test "five clients group up, enter Evil from the Ether by command and play it to the end",
       ctx do
    {zone, clients} = run(ctx, &GroupRun.enter_by_command(&1, @world))
    clients = GroupRun.assert_paid(zone, @event, clients, ctx.players)
    assert_gold(zone)

    clients = GroupRun.leave_by_command(clients)
    Enum.each(clients, &TestClient.close/1)
  end

  test "a level 21 character is refused the finder's Evil from the Ether (the expedition is for 22 and up)",
       ctx do
    low = GroupRun.player("Lowefte", 9, 1, 21)
    client = GroupRun.enter(ctx.port, low)
    {client, result} = GroupRun.queue_result(client, 8, @map)
    assert result == BezgelorWorld.Matching.Result.code(:level)

    assert BezgelorWorld.Matching.Core.queued_types(
             BezgelorWorld.Matching.Manager.state(),
             low.character.id
           ) == []

    TestClient.close(client)
  end
end
