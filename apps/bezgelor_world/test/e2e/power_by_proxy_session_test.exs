defmodule BezgelorWorld.E2E.PowerByProxySessionTest do
  @moduledoc """
  "Power by Proxy" (9086 Exile, 9089 Dominion; issue #2436) over the wire: a character who holds the
  quest walks up to Drusera's portal in Thayd or Illium, clicks it and arrives in world 2967, whichever of its
  first steps they had reached; a relog, a death, leaving early and coming back; two group members.

  The quest states are the rows a live server keeps (`DbStore`), written as those characters have them.
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.EntityId
  alias BezgelorDb.Quests
  alias BezgelorProtocol.{PacketWriter, TcpListener}
  alias BezgelorWorld.{GroupRun, Instances, TestClient}
  alias BezgelorWorld.DayOne.Wire
  alias BezgelorWorld.Scripts.PowerByProxy.Assaults
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 900_000

  @world 2967
  @event 512
  # EntityInteraction: a talk.
  @talk 0x25
  @arrival {238.214, -934.071, 90.34}
  @rift 54_352
  # Its activate spell, a yes/no window (castMethod 5).
  @rift_spell 70_176
  # {quest, faction, city world, zone, portal, where the player starts, 25 m from the portal's marker, the marker}
  @exile {9086, 167, 51, 2957, 56_259, {3930.73, -817.66, -2663.23}, {3955.73, -817.66, -2663.23}}
  @dominion {9089, 166, 22, 2191, 56_258, {-3654.95, -851.3, -1049.35},
             {-3679.95, -851.3, -1049.35}}

  setup_all do
    {:ok, _} =
      TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_power_by_proxy_listener
      )

    on_exit(fn -> TcpListener.stop(:e2e_power_by_proxy_listener) end)
    {:ok, port: TcpListener.get_port(:e2e_power_by_proxy_listener)}
  end

  setup do
    GroupRun.db_store!()

    settings = [
      gm_commands_for_all: true,
      death_penalty: :gentle,
      death_overrides: %{countdown_ms: 1_000}
    ]

    saved = for {key, _} <- settings, do: {key, Application.fetch_env(:bezgelor_world, key)}
    for {key, value} <- settings, do: Application.put_env(:bezgelor_world, key, value)

    on_exit(fn ->
      for {key, was} <- saved do
        case was do
          {:ok, value} -> Application.put_env(:bezgelor_world, key, value)
          :error -> Application.delete_env(:bezgelor_world, key)
        end
      end

      for i <- Instances.list(), do: Instances.force_reset(i.key)
    end)
  end

  # A character of the side near its portal, with the quest open at `objectives`.
  defp holder({quest, faction, world, zone, _, at, _}, n, objectives) do
    p = GroupRun.player("Proxy", n, 1, 45, faction, at: {world, zone, at})
    {:ok, _} = Quests.save_quest_state(p.character.id, quest, :accepted, objectives, 2)
    p
  end

  defp progress(p, quest) do
    row = Quests.get_quest(p.character.id, quest)
    {row.state, for(o <- row.progress["objectives"], do: o["current"])}
  end

  # Walk to the portal and click it (ClientEntityInteract, InteractionType InstancePortal); the client loads
  # the instance.
  defp go_in(client, {_, _, world, _, portal, _, marker}) do
    client = GroupRun.move(client, marker)
    Process.sleep(500)

    unit =
      GroupRun.until(
        fn ->
          {world, 1}
          |> Instance.creatures_in_range(marker, 10.0, false)
          |> Enum.find(&(&1.entity.creature_id == portal))
        end,
        "portal #{portal} at its marker"
      )

    payload =
      PacketWriter.new()
      |> PacketWriter.write_uint32(unit.entity.guid)
      |> PacketWriter.write_bits(Instances.interaction_type(), 7)
      |> PacketWriter.to_binary()

    client = TestClient.send_packet(client, :client_entity_interact, payload)
    {client, @world} = GroupRun.change_world(client)
    {client, _} = TestClient.expect(client, :server_instance_settings)
    GroupRun.loaded(client)
  end

  # The instance the player is in, once the zone has them.
  defp inside(p) do
    GroupRun.until(
      fn ->
        _ = Instances.Manager.call(:list)
        found = Enum.find(Instances.list(), &Map.has_key?(&1.occupants, p.character.id))
        found && position(found.key, p) && found.key
      end,
      "the character in an instance"
    )
  end

  defp position(zone, p) do
    case Instance.get_entity(zone, EntityId.player(p.character.id)) do
      {:ok, %{position: position}} -> position
      _ -> nil
    end
  end

  defp near?(nil, _to), do: false

  defp near?({x, y, z}, {tx, ty, tz}),
    do: abs(x - tx) < 2 and abs(y - ty) < 3 and abs(z - tz) < 2

  defp event(zone), do: GroupRun.public_event(zone, @event)
  defp no_errors(zone), do: assert(Instance.scripts(zone, :errors) == [])

  defp stored(p, quest, state),
    do:
      GroupRun.until(
        fn -> progress(p, quest) == {:accepted, state} end,
        "#{inspect(state)} saved"
      )

  for {side, name} <- [{@exile, "Exile"}, {@dominion, "Dominion"}] do
    test "#{name}: each saved state goes on through the portal, and none is done by arriving",
         ctx do
      side = unquote(Macro.escape(side))
      quest = elem(side, 0)

      for {objectives, n} <- Enum.with_index([[0, 0, 0], [1, 0, 0], [1, 1, 0]], 1) do
        p = holder(side, n, objectives)
        client = ctx.port |> GroupRun.enter(p) |> go_in(side)
        zone = inside(p)
        assert near?(position(zone, p), @arrival)
        stored(p, quest, [1, 1, 0])

        GroupRun.until(fn -> match?(%{status: :active, members: 1}, event(zone)) end, "event 512")
        {client, _} = TestClient.collect(client, 1_000)
        assert progress(p, quest) == {:accepted, [1, 1, 0]}
        no_errors(zone)
        TestClient.close(client)
      end
    end

    test "#{name}: a relog, a death, leaving by the Escape Rift and coming back", ctx do
      side = unquote(Macro.escape(side))
      {quest, _, city, _, _, _, marker} = side
      p = holder(side, 1, [1, 0, 0])
      client = ctx.port |> GroupRun.enter(p) |> go_in(side)
      zone = inside(p)
      stored(p, quest, [1, 1, 0])

      # A relog where the player stands: the same instance, the same run of the event.
      spot = {232.0, -934.5, 84.0}
      client = GroupRun.move(client, spot)
      GroupRun.until(fn -> near?(position(zone, p), spot) end, "the walk")
      GroupRun.until(fn -> match?(%{members: 1}, event(zone)) end, "event 512")
      ran = event(zone).elapsed_ms
      TestClient.close(client)
      GroupRun.until(fn -> position(zone, p) == nil end, "the logout")
      client = GroupRun.enter(ctx.port, p)
      assert inside(p) == zone
      assert near?(position(zone, p), spot)
      GroupRun.until(fn -> match?(%{members: 1}, event(zone)) end, "the event after the relog")
      assert event(zone).elapsed_ms > ran
      assert progress(p, quest) == {:accepted, [1, 1, 0]}

      # A death: Wake at Holo-Crypt is the arrival.
      client = die_and_wake(client)
      GroupRun.until(fn -> near?(position(zone, p), @arrival) end, "the wake at the arrival")

      # Out by the rift, with its yes/no window: back at the portal in the city.
      client = use_rift(client, zone)
      {client, ^city} = GroupRun.change_world(client)
      client = GroupRun.loaded(client)
      GroupRun.until(fn -> near?(position({city, 1}, p), marker) end, "back at the portal")
      assert progress(p, quest) == {:accepted, [1, 1, 0]}

      # And in again: the instance is still there.
      client = go_in(client, side)
      assert inside(p) == zone
      assert progress(p, quest) == {:accepted, [1, 1, 0]}
      no_errors(zone)
      TestClient.close(client)
    end
  end

  test "two group members at different steps share one instance and one run", ctx do
    a = holder(@exile, 1, [0, 0, 0])
    b = holder(@exile, 2, [1, 1, 0])
    {leader, [member]} = GroupRun.logged_in_group(ctx.port, [a, b])
    leader = go_in(leader, @exile)
    zone = inside(a)
    GroupRun.until(fn -> match?(%{members: 1}, event(zone)) end, "event 512")

    member = go_in(member, @exile)
    assert inside(b) == zone
    GroupRun.until(fn -> match?(%{members: 2}, event(zone)) end, "both in the event")
    for p <- [a, b], do: stored(p, 9086, [1, 1, 0])

    # One leaves early; the other's run goes on.
    member = GroupRun.chat(member, "!instance leave")
    {member, 51} = GroupRun.change_world(member)
    member = GroupRun.loaded(member)
    GroupRun.until(fn -> match?(%{status: :active, members: 1}, event(zone)) end, "one left")
    no_errors(zone)
    Enum.each([leader, member], &TestClient.close/1)
  end

  # Part 2. The pillars over the wire: the player rides one with SetPlatform and positions relative to it, as the
  # client does, falls into the chasm and is carried back, logs out on the cliff and dies there.
  test "Drusera's power raises a pillar under the player, who rides it; a fall, a relog and a death",
       ctx do
    p = holder(@exile, 1, [1, 1, 0])
    client = ctx.port |> GroupRun.enter(p) |> go_in(@exile)
    zone = inside(p)
    GroupRun.until(fn -> match?(%{members: 1}, event(zone)) end, "event 512")

    # To Drusera at the chasm; her gift comes with the talk.
    client =
      for {id, n} <- [{2223, 1}, {2268, 1}, {2267, 1}, {2275, 1}, {2226, 3}, {2273, 5}, {2224, 1}],
          reduce: client do
        client ->
          GroupRun.until(fn -> open?(zone, id) end, "objective #{id}")
          GroupRun.chat(client, "!event advance #{@event} #{id} #{n}")
      end

    client = GroupRun.move(client, {13.5, -915.6, 172.0})
    GroupRun.until(fn -> open?(zone, 2284) end, "Drusera's step")
    drusera = near(zone, 53_461, {12.67, -915.59, 170.71})
    client = interact(client, drusera.guid, @talk)
    GroupRun.until(fn -> open?(zone, 2227) end, "the climb")

    # Onto the first pillar, and up with it: only the unit is named again, no new position.
    base = {-8.64, -915.28, 171.43}
    pillar = near(zone, 53_062, base)
    client = client |> GroupRun.move({-1.7, -915.4, 171.4}) |> ride(pillar.guid, {0.0, 0.57, 0.0})
    GroupRun.until(fn -> near?(position(zone, p), {-8.64, -914.71, 171.43}) end, "on the pillar")
    {client, _} = TestClient.collect(client, 4_000)
    client = press(client, 1)

    GroupRun.until(
      fn ->
        {:ok, {_, y, _}} = Instance.platform_to_world(zone, pillar.guid, {0.0, 0.0, 0.0})
        abs(y + 912.1) < 0.05
      end,
      "the pillar at its height"
    )

    client = ride(client, pillar.guid, {0.5, 0.57, 0.0})
    GroupRun.until(fn -> near?(position(zone, p), {-8.14, -911.53, 171.43}) end, "the ride")

    # Across, a fall, and back on the cliff.
    client = client |> step_off({-18.4, -880.33, 204.42})
    GroupRun.until(fn -> open?(zone, 2228) end, "the crossing")
    client = GroupRun.move(client, {-44.0, -960.0, 190.0})
    cliff = {-18.4, -880.33, 204.42}
    GroupRun.until(fn -> near?(position(zone, p), cliff) end, "back on the cliff")

    # A relog: the same step, the same place, the power again.
    client |> stand(cliff) |> TestClient.close()
    GroupRun.until(fn -> position(zone, p) == nil end, "the logout")
    client = GroupRun.enter(ctx.port, p)
    assert inside(p) == zone
    assert near?(position(zone, p), cliff)
    guid = EntityId.player(p.character.id)

    GroupRun.until(
      fn -> Enum.any?(Instance.spell_state(zone, guid).auras, &(&1.spell4_id == 57_756)) end,
      "the power after the relog"
    )

    # A death on the far half of the chasm's edge wakes on the cliff, where the crossing starts.
    client = GroupRun.move(client, {-19.5, -880.33, 204.42})
    client = die_and_wake(client)
    GroupRun.until(fn -> near?(position(zone, p), cliff) end, "the wake on the cliff")
    assert open?(zone, 2228)
    assert progress(p, 9086) == {:accepted, [1, 1, 0]}
    no_errors(zone)
    TestClient.close(client)
  end

  # Part 3. The village over the wire: a guardian from a shrub the client points at, a building held to its end, a relog
  # and a death there.
  test "the village: a guardian, a building, a relog, and a death that wakes in the square",
       ctx do
    p = holder(@dominion, 1, [1, 1, 0])
    client = ctx.port |> GroupRun.enter(p) |> go_in(@dominion)
    zone = inside(p)
    guid = EntityId.player(p.character.id)
    GroupRun.until(fn -> match?(%{members: 1}, event(zone)) end, "event 512")

    steps =
      [
        {2223, 1},
        {2268, 1},
        {2267, 1},
        {2275, 1},
        {2226, 3},
        {2273, 5},
        {2224, 1},
        {2284, 1},
        {2227, 1},
        {2228, 1}
      ]

    client = advance(client, zone, steps ++ [{2229, 1}, {2225, 1}, {2232, 1}])
    GroupRun.until(fn -> open?(zone, 2230) end, "the guardians")

    # A shrub, from the ground beside it.
    client = GroupRun.move(client, {-212.4, -880.62, 368.9})
    aura(zone, guid, 58_853)
    shrub = {-206.3, -880.62, 374.0}
    client = press(client, 1, shrub)
    near(zone, 53_260, shrub)
    GroupRun.until(fn -> objective(zone, 2230).count == 1 end, "the first guardian")

    # A building, from the middle of the plateau.
    client = advance(client, zone, [{2230, 1}, {2280, 2}, {2286, 1}, {2231, 1}])
    centre = {-243.09, -878.24, 343.15}
    client = GroupRun.move(client, centre)
    GroupRun.until(fn -> open?(zone, 2283) end, "the buildings")
    aura(zone, guid, 58_823)
    client = press(client, 2, {-240.04, -880.24, 375.27})
    {client, _} = TestClient.collect(client, 12_500)
    GroupRun.until(fn -> objective(zone, 2283).count == 1 end, "the first building")

    # A relog: the same place, the same step, the power.
    client |> stand(centre) |> TestClient.close()
    GroupRun.until(fn -> position(zone, p) == nil end, "the logout")
    client = GroupRun.enter(ctx.port, p)
    assert inside(p) == zone
    assert near?(position(zone, p), centre)
    aura(zone, guid, 58_823)
    assert objective(zone, 2283).count == 1

    # A death on the road wakes in the square.
    client = GroupRun.move(client, {-222.0, -880.62, 293.0})
    client = die_and_wake(client)
    GroupRun.until(fn -> near?(position(zone, p), {-243.0, -878.24, 350.0}) end, "the wake")
    assert open?(zone, 2283)
    assert progress(p, 9089) == {:accepted, [1, 1, 0]}
    no_errors(zone)
    TestClient.close(client)
  end

  # Part 4. The assaults over the wire: Drusera's blessing, a relog and a death between two of them, the last rift, which
  # takes an Exile to the quest's receiver, and the hand-in there.
  test "the assaults: the blessing, a relog, a death at a garden, the last rift and the hand-in",
       ctx do
    p = holder(@exile, 1, [1, 1, 0])
    client = ctx.port |> GroupRun.enter(p) |> go_in(@exile)
    zone = inside(p)
    guid = EntityId.player(p.character.id)
    GroupRun.until(fn -> match?(%{members: 1}, event(zone)) end, "event 512")

    steps = [
      {2223, 1},
      {2268, 1},
      {2267, 1},
      {2275, 1},
      {2226, 3},
      {2273, 5},
      {2224, 1},
      {2284, 1},
      {2227, 1},
      {2228, 1},
      {2229, 1},
      {2225, 1},
      {2232, 1},
      {2230, 2},
      {2280, 2},
      {2286, 1},
      {2231, 1},
      {2283, 3},
      {2233, 1},
      {2234, 1},
      {2235, 12},
      {2236, 1},
      {2237, 1},
      {2238, 7},
      {2239, 1},
      {2240, 1},
      {2281, 30},
      {2282, 1},
      {2241, 1},
      {2290, 1}
    ]

    client = advance(client, zone, steps)
    centre = {-243.09, -878.24, 343.15}
    client = GroupRun.move(client, centre)
    GroupRun.until(fn -> open?(zone, 2242) end, "the first preparation", 200)
    aura(zone, guid, 58_680)
    client = win(client, zone, guid, 2243)

    # A relog in the second preparation: the same place, the same step, the blessing.
    assert open?(zone, 2244)
    client |> stand(centre) |> TestClient.close()
    GroupRun.until(fn -> position(zone, p) == nil end, "the logout")
    client = GroupRun.enter(ctx.port, p)
    assert inside(p) == zone
    assert near?(position(zone, p), centre)
    aura(zone, guid, 58_680)

    # A death now wakes at the nearest garden, outside the fight.
    client = die_and_wake(client)
    garden = {-311.0, -879.69, 369.0}
    GroupRun.until(fn -> near?(position(zone, p), garden) end, "the wake at the garden")
    client = client |> win(zone, guid, 2246) |> win(zone, guid, 2288)

    # Home: beside Professor Rhoda in the Secret Ops Center, where the quest is handed in.
    GroupRun.until(fn -> open?(zone, 2247) end, "the way home", 250)
    GroupRun.until(fn -> progress(p, 9086) == {:complete, [1, 1, 1]} end, "the quest achieved")
    client = use_rift(client, zone, {-248.62, -878.23, 332.33})
    {client, 51} = GroupRun.change_world(client)
    client = client |> GroupRun.loaded() |> TestClient.clear()

    GroupRun.until(
      fn -> near?(position({51, 1}, p), {3757.754, -1108.6, -1249.9}) end,
      "in the Secret Ops Center"
    )

    no_errors(zone)
    client = TestClient.send_packet(client, :client_quest_complete, Wire.quest_complete(9086))
    {client, state} = TestClient.expect(client, :server_quest_state_change, 10_000)
    assert Wire.quest_state(state) == {9086, 3}
    TestClient.close(client)
  end

  # The steps a client sends once it stands there: without them the zone has a player who came by one great step in the
  # air still, and stores no place for them. (First it takes back the control a move of the server's took: what it sends
  # before that is ignored.)
  defp stand(client, {x, y, z}) do
    {client, _} = TestClient.collect(client, 300)
    Enum.reduce([x - 0.5, x], client, &GroupRun.move(&2, {&1, y, z}))
  end

  # Whoever comes in an assault dies, until it is won.
  defp win(client, zone, guid, objective) do
    won = fn ->
      for u <- GroupRun.alive(zone, Assaults.enemies()),
          do: Instance.damage_creature(zone, u.entity.guid, guid, 100_000_000)

      GroupRun.objective_status(zone, @event, objective) == :succeeded
    end

    GroupRun.until(won, "assault #{objective} won", 1_500)
    {client, _} = TestClient.collect(client, 100)
    client
  end

  # The GM command, for the steps a test is not about.
  defp advance(client, zone, steps) do
    for {id, n} <- steps, reduce: client do
      client ->
        GroupRun.until(fn -> open?(zone, id) end, "objective #{id}")
        GroupRun.chat(client, "!event advance #{@event} #{id} #{n}")
    end
  end

  defp aura(zone, guid, gift),
    do:
      GroupRun.until(
        fn -> Enum.any?(Instance.spell_state(zone, guid).auras, &(&1.spell4_id == gift)) end,
        "the power #{gift}"
      )

  defp objective(zone, id), do: Enum.find(event(zone).objective_states, &(&1.id == id))

  defp open?(zone, id), do: GroupRun.objective_status(zone, @event, id) == :active

  defp near(zone, creature_id, at, range \\ 5.0) do
    GroupRun.until(
      fn ->
        zone
        |> Instance.creatures_in_range(at, range, false)
        |> Enum.find(&(&1.entity.creature_id == creature_id))
      end,
      "#{creature_id} at #{inspect(at)}"
    ).entity
  end

  defp interact(client, guid, event) do
    payload =
      PacketWriter.new()
      |> PacketWriter.write_uint32(guid)
      |> PacketWriter.write_bits(event, 7)
      |> PacketWriter.to_binary()

    client = TestClient.send_packet(client, :client_entity_interact, payload)
    Process.sleep(200)
    client
  end

  # SetPlatform (1) and a SetPosition (2) relative to it; step_off/2 leaves it for a place of the world.
  defp ride(client, unit, relative), do: platform_move(client, unit, relative)
  defp step_off(client, position), do: platform_move(client, 0, position)

  defp platform_move(client, unit, position) do
    payload =
      PacketWriter.new()
      |> PacketWriter.write_uint32(1000)
      |> PacketWriter.write_uint32(2)
      |> PacketWriter.write_bits(1, 5)
      |> PacketWriter.write_uint32(unit)
      |> PacketWriter.write_bits(2, 5)
      |> PacketWriter.write_vector3(position)
      |> PacketWriter.write_bits(0, 1)
      |> PacketWriter.to_binary()

    client = TestClient.send_packet(client, :client_entity_command, payload)
    Process.sleep(100)
    client
  end

  # The one button of the floating bar (ClientGameCommand: the client's cast counter, button 0, ShortcutSet 7).
  defp press(client, count, at \\ {0.0, 0.0, 0.0}) do
    payload =
      PacketWriter.new()
      |> PacketWriter.write_uint32(count)
      |> PacketWriter.write_bits(0, 4)
      |> PacketWriter.write_bits(7, 4)
      |> PacketWriter.write_uint32(0)
      |> PacketWriter.write_vector3(at)
      |> PacketWriter.to_binary()

    TestClient.send_packet(client, :client_game_command, payload)
  end

  defp die_and_wake(client) do
    client = client |> TestClient.clear() |> GroupRun.chat("!death kill")
    {client, _} = TestClient.expect(client, :server_resurrection_show, 10_000)
    # (the countdown before the choice)
    Process.sleep(1_200)

    accept =
      PacketWriter.new()
      |> PacketWriter.write_uint32(0)
      |> PacketWriter.write_bits(0x02, 7)
      |> PacketWriter.write_bits(0, 32)
      |> PacketWriter.to_binary()

    client =
      client |> TestClient.clear() |> TestClient.send_packet(:client_resurrect_accept, accept)

    {client, @world} = GroupRun.change_world(client)
    GroupRun.loaded(client)
  end

  # Walk up to the rift and use it (ClientActivateUnitCast); its window opens with ServerSpellStart and is
  # answered as the client does, 3 when it starts and 1 for a yes (ClientSpellClientSideInteraction).
  defp use_rift(client, zone, at \\ @arrival) do
    rift = near(zone, @rift, at, 12.0)
    {x, y, z} = rift.position
    client = client |> GroupRun.move({x - 1.5, y, z - 1.5}) |> TestClient.clear()

    client =
      TestClient.send_packet(
        client,
        :client_activate_unit_cast,
        <<1::little-32, rift.guid::little-32>>
      )

    {client, cast_id} = rift_window(client)

    Enum.reduce([3, 1], client, fn response, client ->
      payload =
        PacketWriter.new()
        |> PacketWriter.write_bits(cast_id, 32)
        |> PacketWriter.write_bits(response, 3)
        |> PacketWriter.write_bits(0, 32)
        |> PacketWriter.flush_bits()
        |> PacketWriter.to_binary()

      TestClient.send_packet(client, :client_spell_client_side_interaction, payload)
    end)
  end

  # The server's cast id of the rift's spell (others' casts pass by first).
  defp rift_window(client) do
    {client, <<cast_id::little-32, spell::little-32, _::binary>>} =
      TestClient.expect(client, :server_spell_start, 10_000)

    if Bitwise.band(spell, 0x3FFFF) == @rift_spell,
      do: {client, cast_id},
      else: rift_window(client)
  end
end
