defmodule BezgelorWorld.E2E.SnowtronSmashSessionTest do
  @moduledoc """
  Winterfest's Snowtron Smash as a player gets it, over a real TCP session with the client's own messages, in both
  capitals (public events 733 in Illium and 776 in Thayd):

    * a player who stands in the ring when the run starts is handed Toss Snowball (Spell4 80191) on the tracker line
      "Toss Snowballs at a piloted Snowtron 9000" (ServerQuestSpellShortcut, reason 3, objective 4809 / 4869);
    * the button's press (ClientCastObjectiveAbility, no target, the point on the ground the player aimed at) takes a
      point off the Snowtron's meter, and the client is told;
    * a player who comes in while the run is on gets the button too, and their snowball counts;
    * a whole run is won that way, on the spell's own cast and cooldown: by three players, one of them late, in each
      capital, and by one player alone; each is told once that the event succeeded and is paid once, in the packets
      and in the database.

  The event's music is heard by its members alone, from their joining to their leaving or the end.

  What a win pays is the open-world events' pay (`BezgelorWorld.PublicEvent.Rewards`): the hits are the
  contribution, 10 points each, and 100 points are gold.

  Nothing here calls the spell's or the Snowtron's script: a button that never comes fails the test.
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.EntityId
  alias BezgelorDb.{Accounts, Inventory}
  alias BezgelorProtocol.{PacketReader, TcpListener}
  alias BezgelorWorld.{GroupRun, LiveEvents, TestClient, TestHelpers}
  alias BezgelorWorld.DayOne.Wire
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  # A whole run takes minutes, longer than the sandbox leaves a test its database connection.
  @moduletag timeout: 400_000, ownership_timeout: 400_000

  @toss_snowball 80_191
  # The event's music, an endless aura; and the top of Kel Voreth in Auroria (WorldZone 1363).
  @music 83_876
  @auroria 1363
  @kel_voreth {-1356.7, -800.0, -342.7}
  # ServerQuestSpellShortcut's reason for a public event objective.
  @event_objective 3
  # A throw's cast (0.25 s) and cooldown (3 s), and a little for the way.
  @throw_ms 3_400
  # The gold pay of a player of level 11: twice the experience of a normal quest (Quest2Difficulty 5), 25 x 11^1.93
  # credits, and a gear item; ExpReason 17 is a public event's. ServerPublicEventEnd's reason 1 is a success.
  @gold_xp 1_074
  @gold_credits 2_557
  @xp_reason_public_event 17
  @success 1

  @illium %{
    world: 22,
    zone: 2191,
    faction: 166,
    event: 733,
    throwing: 4809,
    pilot: 4868,
    snowtron: 70_852,
    at: {-3063.23, -908.0, -704.57}
  }
  @thayd %{
    world: 51,
    zone: 122,
    faction: 167,
    event: 776,
    throwing: 4869,
    pilot: 4870,
    snowtron: 70_853,
    at: {3741.75, -842.463257, -1951.880005}
  }

  setup_all do
    {:ok, _} =
      TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_snowtron_listener
      )

    on_exit(fn -> TcpListener.stop(:e2e_snowtron_listener) end)
    {:ok, port: TcpListener.get_port(:e2e_snowtron_listener)}
  end

  setup do
    keys = [:live_events, :live_event_calendar_on, :live_event_overrides]
    before = for key <- keys, do: {key, Application.fetch_env(:bezgelor_world, key)}

    scheduled = LiveEvents.scheduled()
    prior_mode = Map.get(LiveEvents.overrides(), "winterfest", :auto)

    # The pay goes through the quest store, which the test helper keeps in memory: here it is the server's own, so
    # that the database shows what a player really has.
    store = Application.fetch_env!(:bezgelor_world, :quest_store)
    Application.put_env(:bezgelor_world, :quest_store, BezgelorWorld.Quest.DbStore)

    on_exit(fn ->
      Application.put_env(:bezgelor_world, :quest_store, store)

      # Midnight clears the configured events too. Restore the effective schedule
      # through the zone notifications before putting its two sources back.
      :ok = LiveEvents.schedule(scheduled)
      :ok = LiveEvents.override("winterfest", prior_mode)

      for {key, value} <- before do
        case value do
          {:ok, previous} -> Application.put_env(:bezgelor_world, key, previous)
          :error -> Application.delete_env(:bezgelor_world, key)
        end
      end
    end)

    # A running capital may have lost its units while the setting was restored
    # to :on. Force a transition so that even this capital hears the start.
    :ok = LiveEvents.override("winterfest", :off)
    :ok = LiveEvents.override("winterfest", :on)
  end

  for {name, city} <- [{"Illium", @illium}, {"Thayd", @thayd}] do
    @city city
    test "#{name}: the button comes with the run, a throw lowers the meter, and a latecomer has it too",
         %{port: port} do
      city = @city
      zone = capital(city)

      {first, first_id} = enter(port, city, {4.0, 0.0, 3.0})
      {x, y, z} = city.at
      first = GroupRun.move(first, {x + 4.0, y, z + 3.0})
      guid = snowtron_guid(zone, city)
      start_run(zone, city)

      first = await_button(first, city, "the player in the ring as the run started")
      first = throw_snowball(first, 1, city)
      first = await_hits(first, city, 1, "the first player's snowball")
      assert [^first_id] = throwers(zone, city)
      assert_health_visible(first, guid, city)
      assert List.last(health_updates(first, guid)) == 39
      assert "39 hits to go!" in announcements(first)

      {second, second_id} = enter(port, city, {-4.0, 0.0, 3.0})
      second = GroupRun.move(second, {x - 4.0, y, z + 3.0})
      second = await_button(second, city, "the player who came in during the run")
      second = throw_snowball(second, 1, city)
      second = await_hits(second, city, 2, "the latecomer's snowball")
      assert Enum.sort([first_id, second_id]) == throwers(zone, city)
      {left, max} = meter(%{client: second}, city)
      assert Enum.take(health_updates(second, guid), -2) == [max, left]

      TestClient.close(first)
      TestClient.close(second)
    end
  end

  for {name, city} <- [{"Illium", @illium}, {"Thayd", @thayd}] do
    @city city
    test "#{name}: three players, one of them late, throw the meter down to zero; the event succeeds and pays each once",
         %{port: port} do
      city = @city
      zone = capital(city)

      early = for dz <- [3.0, -3.0], do: player(port, city, {4.0, 0.0, dz})
      start_run(zone, city)
      early = Enum.map(early, &with_button(&1, city, "a player in the ring as the run started"))

      # the meter opens for one player, and the second one's first hit raises it
      early = early |> throw_round(1, city) |> throw_round(2, city) |> throw_round(3, city)
      {left, max} = meter(hd(early), city)
      assert max in 56..60
      assert left == max - 6

      late = port |> player(city, {-4.0, 0.0, 3.0}) |> with_button(city, "the late player")
      players = throw_until_won(early ++ [late], 4, city)

      # the late player's share is smaller than a full one, and came on top without filling the meter again
      {0, last_max} = meter(hd(players), city)
      assert (last_max - max) in 10..19

      assert Enum.sort(for p <- players, do: p.id) == throwers(zone, city)
      Enum.each(players, &assert_paid_once(&1, city))
      Enum.each(players, &TestClient.close(&1.client))
    end
  end

  test "Thayd: one player alone wins with 40 snowballs, and is paid once", %{port: port} do
    city = @thayd
    zone = capital(city)

    alone = player(port, city, {4.0, 0.0, 3.0})
    {x, y, z} = city.at
    alone = %{alone | client: GroupRun.move(alone.client, {x + 4.0, y, z + 3.0})}
    guid = snowtron_guid(zone, city)
    start_run(zone, city)
    alone = with_button(alone, city, "the player in the ring as the run started")

    [alone] = throw_until_won([alone], 1, city)
    assert meter(alone, city) == {0, 40}
    # A win restores full health without ever sending zero or two calls on the last hit.
    assert health_updates(alone.client, guid) == Enum.to_list(40..1//-1) ++ [40]

    assert Enum.filter(announcements(alone.client), &String.contains?(&1, "hits")) == [
             "39 hits to go!",
             "30 hits to go!",
             "20 hits to go!",
             "10 hits to go!",
             "No hits left! Snowtron signing off!"
           ]

    assert_paid_once(alone, city)
    TestClient.close(alone.client)
  end

  # World 22 is the whole continent in one zone process: Illium, and Auroria far away from it.
  test "the event's music is for those who take part: a player in Auroria doesn't hear Illium's run", %{port: port} do
    city = @illium
    zone = capital(city)

    {ring, ring_id} = enter(port, city, {4.0, 0.0, 3.0})
    {far, far_id} = enter(port, %{city | zone: @auroria, at: @kel_voreth}, {0.0, 0.0, 0.0})
    start_run(zone, city)

    assert until(fn -> music?(zone, ring_id) end), "the player in the ring doesn't hear the event's music"

    refute music?(zone, far_id),
           "a player in Auroria, #{far_away(city)} m from the ring, hears the Snowtron Smash's music (Spell4 #{@music})"

    # out of the ring, back in, and the end of the run
    {x, y, z} = city.at
    Instance.player_moved(zone, EntityId.player(ring_id), {x + 200.0, y, z}, {0.0, 0.0, 0.0})
    assert until(fn -> not music?(zone, ring_id) end), "the music goes on for the player who left the ring"

    Instance.player_moved(zone, EntityId.player(ring_id), {x + 4.0, y, z}, {0.0, 0.0, 0.0})
    assert until(fn -> music?(zone, ring_id) end), "no music for the player who came in during the run"

    assert :ok = Instance.activity(zone, {:stop, city.event, :failure})
    assert until(fn -> not music?(zone, ring_id) end), "the music goes on after the run"
    refute music?(zone, far_id)

    TestClient.close(ring)
    TestClient.close(far)
  end

  # Is the event's music, an aura, on the character?
  defp music?({world, instance}, character_id) do
    %{player_info: players} = :sys.get_state(Instance.via_tuple(world, instance), 60_000)
    auras = get_in(players, [EntityId.player(character_id), :auras]) || %{}
    Enum.any?(auras, fn {_id, aura} -> aura.spell4_id == @music end)
  end

  # (a capital's state is large: asked for once a second)
  defp until(fun, tries \\ 12) do
    cond do
      fun.() ->
        true

      tries <= 1 ->
        false

      true ->
        Process.sleep(1_000)
        until(fun, tries - 1)
    end
  end

  defp far_away(%{at: {x1, _, z1}}) do
    {x2, _, z2} = @kel_voreth
    round(:math.sqrt((x1 - x2) * (x1 - x2) + (z1 - z2) * (z1 - z2)))
  end

  for {name, city} <- [{"Illium", @illium}, {"Thayd", @thayd}] do
    @city city
    test "#{name}: a snowball counts when Winterfest starts in a running capital", %{port: port} do
      city = @city
      zone = capital(city)
      :ok = LiveEvents.override("winterfest", :off)
      refute snowtron(zone, city)

      :ok = LiveEvents.override("winterfest", :on)
      assert snowtron(zone, city)
      {client, id} = enter(port, city, {4.0, 0.0, 3.0})
      {x, y, z} = city.at
      client = GroupRun.move(client, {x + 4.0, y, z + 3.0})
      start_run(zone, city)

      client =
        client
        |> await_button(city, "the player after the festival started")
        |> throw_snowball(1, city)
        |> await_hits(city, 1, "the first snowball after the festival started")

      assert meter(%{client: client}, city) == {39, 40}
      assert [^id] = throwers(zone, city)
      TestClient.close(client)
    end
  end

  test "at midnight Pacific both capitals leave a running Snowtron Smash without a medal or pay",
       %{port: port} do
    alias BezgelorWorld.LiveEvents.Calendar

    Application.put_env(:bezgelor_world, :live_events, [])
    rules = Calendar.rules()
    :ok = LiveEvents.schedule(Calendar.on(rules, ~U[2027-01-02 07:59:59Z]))
    :ok = LiveEvents.override("winterfest", :auto)
    assert LiveEvents.active?("winterfest")

    rings =
      for city <- [@illium, @thayd] do
        zone = capital(city)
        p = player(port, city, {4.0, 0.0, 3.0})
        {x, y, z} = city.at
        client = GroupRun.move(p.client, {x + 4.0, y, z + 3.0})
        start_run(zone, city)

        client =
          client
          |> await_button(city, "the player before midnight")
          |> throw_snowball(1, city)
          |> await_hits(city, 1, "the last throw before midnight")

        assert meter(%{client: client}, city) == {39, 40}
        assert throwers(zone, city) == [p.id]
        {city, zone, %{p | client: client}, BezgelorDb.Characters.get_character(p.id).total_xp}
      end

    :ok = LiveEvents.schedule(Calendar.on(rules, ~U[2027-01-02 08:00:00Z]))
    refute LiveEvents.active?("winterfest")

    for {city, zone, p, xp} <- rings do
      removed = {@toss_snowball, @event_objective, city.throwing, 0}
      # A reset sends Leave (LeftArea), with no End or result.
      left = {city.event, 3}

      client =
        p.client
        |> await(:server_quest_spell_shortcut, &(shortcut(&1) == removed), fn _ ->
          "the snowball button remained after midnight"
        end)
        |> await(:server_public_event_leave, &(event_end(&1) == left), fn _ ->
          "the event tracker was not dismissed at midnight"
        end)

      assert ends(client, city) == []
      refute music?(zone, p.id)
      refute snowtron(zone, city)
      event = Instance.scripts(zone, :public_events)[city.event]
      assert event.status != :active
      assert event.medals == %{}

      refute Enum.any?(client.inbox, fn
               {:server_experience_gained, data} ->
                 elem(experience(data), 1) == @xp_reason_public_event

               _ ->
                 false
             end)

      assert BezgelorDb.Characters.get_character(p.id).total_xp == xp
      assert Inventory.get_currency(p.id, :gold) == p.credits
      assert item_count(p.id) == p.items
      TestClient.close(client)
    end
  end

  defp player(port, city, offset) do
    {client, id} = enter(port, city, offset)

    %{
      client: client,
      id: id,
      credits: Inventory.get_currency(id, :gold),
      items: item_count(id)
    }
  end

  defp with_button(p, city, who), do: %{p | client: await_button(p.client, city, who)}

  # Everybody throws once, and the cooldown passes.
  defp throw_round(players, cast_id, city) do
    players = for p <- players, do: %{p | client: throw_snowball(p.client, cast_id, city)}
    share = div(@throw_ms, length(players))

    for p <- players do
      {client, _} = TestClient.collect(p.client, share)
      %{p | client: client}
    end
  end

  # Rounds of throws until the event tells a player it is over; every player hears it. The five minutes the event has
  # are the limit.
  defp throw_until_won(players, cast_id, city, deadline \\ now() + 290_000) do
    cond do
      Enum.any?(players, &(ends(&1.client, city) != [])) ->
        for p <- players do
          client =
            await(
              p.client,
              :server_public_event_end,
              &(event_end(&1) == {city.event, @success}),
              fn seen ->
                "player #{p.id} was not told that event #{city.event} succeeded; ends: " <>
                  inspect(Enum.map(seen, &event_end/1))
              end
            )

          %{p | client: client}
        end

      now() >= deadline ->
        flunk(
          "the event was not won in five minutes: meter #{inspect(meter(hd(players), city))} after #{cast_id - 1} rounds"
        )

      true ->
        players |> throw_round(cast_id, city) |> throw_until_won(cast_id + 1, city, deadline)
    end
  end

  # One end and one pay, in the packets and in the database, also a while after the win.
  defp assert_paid_once(p, city) do
    {client, _} = TestClient.collect(p.client, 2_000)

    assert ends(client, city) == [{city.event, @success}]

    xp =
      for {:server_experience_gained, data} <- client.inbox,
          {amount, @xp_reason_public_event} <- [experience(data)],
          do: amount

    assert xp == [@gold_xp], "player #{p.id}: event experience #{inspect(xp)}"

    assert Inventory.get_currency(p.id, :gold) - p.credits == @gold_credits
    assert item_count(p.id) - p.items == 1, "player #{p.id}: the gold medal's gear item"
  end

  defp item_count(character_id), do: length(Inventory.get_items(character_id))

  defp snowtron(zone, city) do
    Instance.creatures_in_range(zone, city.at, 3.0, true)
    |> Enum.find(&(&1.entity.creature_id == city.snowtron))
  end

  defp snowtron_guid(zone, city), do: snowtron(zone, city).entity.guid

  # Only the health-hiding UI bit changes. Thayd already adds 0x40000000 to the first word.
  defp assert_health_visible(client, guid, city) do
    {:ok, row} = BezgelorData.Store.get_creature_full(city.snowtron)
    flags = if city == @thayd, do: Bitwise.bor(row.flags, 0x40000000), else: row.flags
    ui = Bitwise.band(row.uiFlags, Bitwise.bnot(1))

    sent =
      for {:server_unit_flags, <<^guid::little-32, f::little-32, u::little-32>>} <- client.inbox,
          do: {f, u}

    assert List.last(sent) == {flags, ui}
  end

  defp health_updates(client, guid) do
    for {:server_entity_health_update, <<^guid::little-32, hp::little-32, _::binary>>} <-
          client.inbox,
        do: hp
  end

  defp announcements(client) do
    for {:server_chat, data} <- client.inbox do
      # Channel, chat id, flags, realm and sender id.
      {:ok, _, reader} = PacketReader.read_bits(PacketReader.new(data), 14 + 64 + 3 + 14 + 64)
      {:ok, _name, r} = PacketReader.read_wide_string(reader)
      {:ok, _realm, r} = PacketReader.read_wide_string(r)
      {:ok, _presence, r} = PacketReader.read_bits(r, 3)
      {:ok, text, _} = PacketReader.read_wide_string(r)
      text
    end
  end

  defp ends(client, city) do
    for {:server_public_event_end, data} <- client.inbox,
        {event, _} = told <- [event_end(data)],
        event == city.event,
        do: told
  end

  # What the client was last told of the meter: `{left, maximum}`. The last hit's zero comes with the objective's new
  # status, whose packet begins as the update's does.
  defp meter(%{client: client}, city) do
    updates =
      for {opcode, data} <- client.inbox,
          opcode in [
            :server_public_event_objective_update,
            :server_public_event_objective_status_update
          ],
          {id, left, max} <- [objective_update(data)],
          id == city.pilot,
          do: {left, max}

    List.last(updates)
  end

  # A capital already running at the start of the test stays up afterwards. A test that
  # ends mid-run must leave it free for the next event, even if an assertion failed.
  defp start_run(zone, city) do
    assert :ok = Instance.activity(zone, {:start, city.event, :gm})
    on_exit(fn -> Instance.activity(zone, {:stop, city.event, :reset}) end)
  end

  # The capital's open-world instance with its captured spawns, and the festival's Snowtron standing in it.
  defp capital(%{world: world} = city) do
    pid =
      case List.keyfind(InstanceSupervisor.list_instances_for_zone(world), 1, 0) do
        {1, pid} ->
          pid

        nil ->
          {:ok, pid} = InstanceSupervisor.start_instance(world, 1, %{id: world, name: "Capital"})
          on_exit(fn -> InstanceSupervisor.stop_instance(world, 1) end)
          pid
      end

    :sys.get_state(pid, 180_000)

    TestHelpers.wait_until(
      fn ->
        {world, 1}
        |> Instance.creatures_in_range(city.at, 3.0, true)
        |> Enum.any?(&(&1.entity.creature_id == city.snowtron))
      end,
      20_000
    )

    {world, 1}
  end

  defp enter(port, city, {dx, dy, dz}) do
    {x, y, z} = city.at

    {account, character} =
      account_with_character(
        level: 11,
        class: 1,
        faction_id: city.faction,
        world_id: city.world,
        world_zone_id: city.zone,
        location_x: x + dx,
        location_y: y + dy,
        location_z: z + dz
      )

    session_key = :crypto.strong_rand_bytes(16)
    {:ok, _} = Accounts.update_session_key(account, Base.encode16(session_key))

    {client, _} =
      port
      |> TestClient.connect()
      |> TestClient.skip_oracle([:server_entity_create, :server_entity_command])
      |> TestClient.hello_realm(account.id, session_key, account.email)
      |> TestClient.send_packet(:client_character_list, <<>>)
      |> TestClient.expect(:server_character_list)

    client = TestClient.send_packet(client, :client_character_select, <<character.id::little-64>>)
    {client, _} = TestClient.expect(client, :server_player_create, 60_000)
    client = TestClient.send_packet(client, :client_entered_world, <<city.zone::little-16>>)
    {client, _} = TestClient.expect(client, :server_player_entered_world, 60_000)

    assert {:ok, _} = Instance.get_entity({city.world, 1}, EntityId.player(character.id))
    {client, character.id}
  end

  # The press as the client sends it for a ground-aimed spell: no target, and the point under the reticle.
  defp throw_snowball(client, cast_id, city) do
    TestClient.send_packet(
      client,
      :client_cast_objective_ability,
      Wire.cast_objective_ability(cast_id, @toss_snowball, 0, city.at)
    )
  end

  defp await_button(client, city, who) do
    button = {@toss_snowball, @event_objective, city.throwing, 1}

    await(client, :server_quest_spell_shortcut, &(shortcut(&1) == button), fn seen ->
      "no Toss Snowball button on objective #{city.throwing} for #{who}; shortcuts sent: " <>
        inspect(Enum.map(seen, &shortcut/1))
    end)
  end

  defp await_hits(client, city, hits, what) do
    wanted? = fn data ->
      {id, left, max} = objective_update(data)
      id == city.pilot and max > 0 and max - left == hits
    end

    await(client, :server_public_event_objective_update, wanted?, fn seen ->
      "#{what} did not lower the meter to #{hits} below its maximum; updates of #{city.pilot} (left, maximum): " <>
        inspect(for d <- seen, {id, l, m} = objective_update(d), id == city.pilot, do: {l, m})
    end)
  end

  # Read until a packet of `opcode` matches; `message` gets the ones that did not.
  defp await(client, opcode, wanted?, message, deadline \\ now() + 12_000) do
    payloads = for {^opcode, payload} <- client.inbox, do: payload

    cond do
      Enum.any?(payloads, wanted?) ->
        client

      now() >= deadline ->
        flunk(message.(payloads))

      true ->
        {client, _} = TestClient.collect(client, 250)
        await(client, opcode, wanted?, message, deadline)
    end
  end

  defp now, do: System.monotonic_time(:millisecond)

  defp shortcut(data) do
    {:ok, spell, reader} = PacketReader.read_bits(PacketReader.new(data), 18)
    {:ok, reason, reader} = PacketReader.read_bits(reader, 3)
    {:ok, source, reader} = PacketReader.read_uint32(reader)
    {:ok, add, _} = PacketReader.read_bits(reader, 1)
    {spell, reason, source, add}
  end

  defp objective_update(data) do
    {:ok, id, reader} = PacketReader.read_bits(PacketReader.new(data), 15)
    {:ok, _status, reader} = PacketReader.read_bits(reader, 32)
    {:ok, count, reader} = PacketReader.read_bits(reader, 32)
    {:ok, dynamic_max, _} = PacketReader.read_bits(reader, 32)
    {id, count, dynamic_max}
  end

  defp event_end(data) do
    {:ok, event, reader} = PacketReader.read_bits(PacketReader.new(data), 14)
    {:ok, reason, _} = PacketReader.read_bits(reader, 32)
    {event, reason}
  end

  # ServerExperienceGained: the total, two parts of it (rest, signature), the ExpReason.
  defp experience(<<total::little-32, _parts::64, reason::little-32, _::binary>>),
    do: {total, reason}

  # The characters whose snowballs the event has credited.
  defp throwers(zone, city) do
    %{contributions: contributions} = Instance.scripts(zone, :public_events)[city.event]
    Enum.sort(for {id, points} <- contributions, points > 0, do: id)
  end
end
