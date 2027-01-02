defmodule BezgelorWorld.E2E.TesterReplicationSessionTest do
  @moduledoc """
  The Setup sections of the tester replication steps, typed as the client types them (`/c ...` is a
  ClientCheat) by a headless client through the real world listener. Each test runs the commands of
  one script in order and checks the reply lines the script promises; the steps that need the real
  client's window (clicking, dragging) are the packets the client sends for them.

    * the bag swap (script c): a small and a large bag, `item fill` and the three outcomes;
    * the full-bags refusal of an accept (script a): "A Freebot Puzzle" (3915);
    * the prerequisite refusal of an accept (script b): "Mining Opportunity" (5284);
    * the item supplied on accept (script f): "Up, Up, and Away" (3769), railgun 6938;
    * the setups of the Support Training: Tanking teleporters (script d), both factions.
  """
  use BezgelorDb.DataCase

  alias BezgelorDb.{Accounts, Characters, Realms}
  alias BezgelorDb.Inventory, as: Stored
  alias BezgelorDb.Quests
  alias BezgelorProtocol.{PacketReader, PacketWriter, TcpListener}
  alias BezgelorWorld.DayOne.Wire
  alias BezgelorWorld.TestClient
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 400_000

  @unchecked [:server_entity_create, :server_entity_command, :server_item_add]
  # What the creatures around the player send while a test listens for a reply: their ambient emotes
  # (ServerEmote), the stand state they go back to when an emote ends (ServerEntityStandState, PR #1977) and their moves
  # (ServerEntityCommand). They are not part of any reply checked here.
  @ambient [:server_emote, :server_entity_stand_state, :server_entity_command]

  # Gallow, Algoroc (world 51): a quiet start for characters that teleport to a giver.
  @gallow {4203.1, -1044.3, -4006.7}

  @small_bag 12_046
  @large_bag 29_207
  @filler 81_889
  # The Loftite Railgun, the item "Up, Up, and Away" (3769) supplies on accept.
  @railgun 6938

  setup_all do
    # The first setup command can otherwise spend its reply window building
    # quest and zone indexes while the character enters the world.
    BezgelorWorld.StartUp.run()
    BezgelorWorld.Quest.Info.warm()
    BezgelorWorld.Warmup.run()

    {:ok, _} =
      TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_tester_replication_listener
      )

    on_exit(fn -> TcpListener.stop(:e2e_tester_replication_listener) end)
    {:ok, port: TcpListener.get_port(:e2e_tester_replication_listener)}
  end

  setup do
    previous = Application.get_env(:bezgelor_world, :gm_commands_for_all)
    Application.put_env(:bezgelor_world, :gm_commands_for_all, true)

    previous_store = Application.fetch_env(:bezgelor_world, :quest_store)
    Application.put_env(:bezgelor_world, :quest_store, BezgelorWorld.Quest.DbStore)

    on_exit(fn ->
      if previous == nil,
        do: Application.delete_env(:bezgelor_world, :gm_commands_for_all),
        else: Application.put_env(:bezgelor_world, :gm_commands_for_all, previous)

      case previous_store do
        {:ok, v} -> Application.put_env(:bezgelor_world, :quest_store, v)
        :error -> Application.delete_env(:bezgelor_world, :quest_store)
      end
    end)

    :ok
  end

  # -- a headless client -------------------------------------------------------------------

  defp player(opts) do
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

    suffix =
      System.unique_integer([:positive])
      |> Integer.to_string()
      |> String.to_charlist()
      |> Enum.map(&(&1 + 49))
      |> to_string()

    {x, y, z} = Keyword.get(opts, :position, @gallow)

    {:ok, character} =
      Characters.create_character(account.id, %{
        realm_id: realm.id,
        name: "Retest" <> suffix,
        sex: 0,
        race: Keyword.get(opts, :race, 1),
        class: Keyword.get(opts, :class, 1),
        level: Keyword.get(opts, :level, 3),
        faction_id: Keyword.get(opts, :faction_id, 167),
        world_id: Keyword.get(opts, :world_id, 51),
        world_zone_id: Keyword.get(opts, :world_zone_id, 23),
        location_x: x,
        location_y: y,
        location_z: z
      })

    %{account: account, email: email, session_key: session_key, character: character}
  end

  # Entering the world. A connection the server drops while the zone of the previous test is still
  # winding down is made again once (seen in 2 of 6 runs, on the first entry into a world).
  defp enter(port, p, tries \\ 2) do
    enter_once(port, p)
  rescue
    error in ExUnit.AssertionError ->
      if tries > 1 do
        Process.sleep(1_500)
        enter(port, p, tries - 1)
      else
        reraise error, __STACKTRACE__
      end
  end

  defp enter_once(port, p) do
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
    loaded(client)
  end

  defp loaded(client) do
    client = TestClient.send_packet(client, :client_entered_world, <<0::little-16>>)
    {client, _} = TestClient.expect(client, :server_player_entered_world, 60_000)
    {client, _} = TestClient.collect(client, 500)
    TestClient.clear(client)
  end

  # The system lines in `packets`, as text (ServerChat layout).
  defp chat_lines(packets) do
    for {:server_chat, payload} <- packets do
      {:ok, _channel, r} = PacketReader.read_bits(PacketReader.new(payload), 14)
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
  end

  # `/c <text>` as the stock client sends it: ClientCheat, one wide string. A teleport that changes
  # the world is followed by the client's own answer (it loads and enters the new world).
  # Returns {client, lines, packets}.
  defp slash(client, text, wait_ms \\ 1_500) do
    payload =
      PacketWriter.new() |> PacketWriter.write_wide_string(text) |> PacketWriter.to_binary()

    client = TestClient.send_packet(client, :client_cheat, payload)
    {client, packets} = collect_chat(client, wait_ms)

    {client, packets} =
      if Enum.any?(packets, &match?({:server_change_world, _}, &1)) do
        client = loaded(client)
        {client, packets}
      else
        {client, packets}
      end

    {TestClient.clear(client), chat_lines(packets), packets}
  end

  # Everything the server sent until a chat line has come and the reply has settled, or `max_ms`
  # have passed (a busy machine answers a command late, and a reply of no lines waits it out).
  defp collect_chat(client, max_ms) do
    deadline = System.monotonic_time(:millisecond) + max_ms
    collect_until_chat(client, deadline)
  end

  # The time the client itself takes to check what came (a teleport brings hundreds of packets) is not the server's:
  # the deadline moves by it, or the reply lies unread behind them when it has passed.
  defp collect_until_chat(client, deadline) do
    started = System.monotonic_time(:millisecond)
    {client, packets} = TestClient.collect(client, 300)
    deadline = deadline + max(0, System.monotonic_time(:millisecond) - started - 300)

    cond do
      Enum.any?(packets, &match?({:server_chat, _}, &1)) -> TestClient.collect(client, 400)
      System.monotonic_time(:millisecond) >= deadline -> {client, packets}
      true -> collect_until_chat(client, deadline)
    end
  end

  defp ops(packets), do: Enum.map(packets, &elem(&1, 0))

  # The reply's packets, without the world's ambient traffic (`@ambient`).
  defp reply_ops(packets), do: Enum.reject(ops(packets), &(&1 in @ambient))

  defp distance({ax, ay, az}, {bx, by, bz}),
    do: :math.sqrt(:math.pow(ax - bx, 2) + :math.pow(ay - by, 2) + :math.pow(az - bz, 2))

  defp now, do: rem(System.monotonic_time(:millisecond), 0xFFFFFFFF)

  defp show(label, lines), do: IO.puts("RETEST #{label}: " <> inspect(lines, limit: :infinity))

  defp bag(character), do: Stored.get_items(character.id, :bag)
  defp count(character, id), do: Enum.count(bag(character), &(&1.item_id == id))
  defp capacity(character), do: Stored.capacity(character.id, :bag)
  defp free(character), do: capacity(character) - length(bag(character))
  defp slot_of(character, id), do: Enum.find(bag(character), &(&1.item_id == id)).slot

  defp move(client, from, to, wait_ms \\ 800) do
    client = TestClient.send_packet(client, :client_item_move, Wire.item_move(from, to))
    {client, packets} = TestClient.collect(client, wait_ms)
    {TestClient.clear(client), packets}
  end

  defp accept(client, quest_id, wait_ms \\ 1_500) do
    client = TestClient.send_packet(client, :client_quest_accept, Wire.quest_accept(quest_id))
    {client, packets} = collect_chat(client, wait_ms)
    {TestClient.clear(client), chat_lines(packets), packets}
  end

  # -- (c) the bag swap ----------------------------------------------------------------------

  test "bag swap: a smaller bag onto a bigger equipped one fits, does not fit, and swaps back", %{
    port: port
  } do
    p = player(position: {4150.8, -724.1, -5382.8}, world_id: 426, world_zone_id: 647)
    c = p.character
    client = enter(port, p)

    # Setup 1: both bags in the bags, then the large one into the first bag slot.
    {client, lines, _} = slash(client, "item add #{@large_bag}")
    assert lines == ["Added item #{@large_bag} x1."]
    {client, lines, _} = slash(client, "item add #{@small_bag}")
    assert lines == ["Added item #{@small_bag} x1."]
    assert capacity(c) == 16

    {client, packets} = move(client, {1, slot_of(c, @large_bag)}, {0, 17})
    refute :server_item_error in ops(packets)
    assert capacity(c) == 16 + 7

    # Setup 2: 3 bag slots left free (the small bag is one of the full ones).
    {client, lines, _} = slash(client, "item fill 3")
    assert lines == [filled(19, 3)]
    assert free(c) == 3

    # Outcome 2, does not fit: 7 - 3 = 4 slots would have to be free.
    {client, packets} = move(client, {1, slot_of(c, @small_bag)}, {0, 17})
    assert :server_item_error in ops(packets)
    assert capacity(c) == 16 + 7
    assert count(c, @small_bag) == 1

    # Outcome 1, fits: clear the filler, fill again leaving 4 free, put one item in the last
    # slot of the large bag (it has to move when the bag shrinks), swap.
    {client, lines, _} = slash(client, "item clear-filler")
    assert lines == ["Removed 19 Failed Craft (item 81889). Free bag slots: 22."]
    {client, lines, _} = slash(client, "item fill 4")
    assert lines == [filled(18, 4)]
    assert free(c) == 4
    last = capacity(c) - 1
    low = bag(c) |> Enum.find(&(&1.item_id == @filler)) |> Map.fetch!(:slot)
    {client, _packets} = move(client, {1, low}, {1, last})
    assert Enum.any?(bag(c), &(&1.slot == last))

    items_before = length(bag(c))
    {client, packets} = move(client, {1, slot_of(c, @small_bag)}, {0, 17}, 1_200)
    refute :server_item_error in ops(packets)
    assert capacity(c) == 16 + 3
    assert length(bag(c)) == items_before
    assert Enum.all?(bag(c), &(&1.slot < capacity(c)))
    assert count(c, @large_bag) == 1

    # Outcome 3, swap back.
    {client, packets} = move(client, {1, slot_of(c, @large_bag)}, {0, 17}, 1_200)
    refute :server_item_error in ops(packets)
    assert capacity(c) == 16 + 7
    assert count(c, @small_bag) == 1
    TestClient.close(client)
  end

  # -- (a) a full-bags refusal ---------------------------------------------------------------

  test "refusal with full bags: 3915 'A Freebot Puzzle'", %{port: port} do
    p = player([])
    c = p.character
    client = enter(port, p)

    {client, lines, _} = slash(client, "quest setup 3915 reset level 10 go", 2_500)

    assert lines == [
             "You have no trace of 'A Freebot Puzzle' (quest 3915) to reset.",
             "Raising your level to 10 (it is never lowered).",
             "To Helix's Head (Algoroc, Gallow Fields), who gives 'A Freebot Puzzle'"
           ]

    {client, lines, _} = slash(client, "item fill")
    assert lines == [filled(16, 0)]
    assert free(c) == 0

    {client, lines, packets} = accept(client, 3915)

    assert lines == [
             "Your bags are full. Free a slot for each item the quest gives, then try again."
           ]

    assert reply_ops(packets) == [:server_generic_error, :server_chat]
    refute Quests.has_completed?(c.id, 3915)
    assert Quests.get_quest(c.id, 3915) == nil

    # A click after three seconds says it again, and a second one right behind it says nothing. (Both are sent before
    # anything is read: how long the client takes over what came is not part of the three seconds.)
    Process.sleep(3_200)
    client = TestClient.send_packet(client, :client_quest_accept, Wire.quest_accept(3915))
    {client, lines, _} = accept(client, 3915)

    assert lines == [
             "Your bags are full. Free a slot for each item the quest gives, then try again."
           ]

    # Room made: the accept goes through and the quest's items are in the bags.
    {client, lines, _} = slash(client, "item clear-filler")
    assert lines == ["Removed 16 Failed Craft (item 81889). Free bag slots: 16."]
    {client, lines, _} = accept(client, 3915)
    assert lines == []
    assert Quests.get_quest(c.id, 3915)
    assert bag(c) != []
    TestClient.close(client)
  end

  # -- (b) a prerequisite refusal ------------------------------------------------------------

  # The centre of Pikefall Expedition's (49) area, the kill objectives' WorldLocation2 16309: a player here is in
  # the event while it runs, and still sees "Loftite" Pike, 126 m away and outside the area.
  @pikefall_camp {2864.3, -969.1, -3863.2}
  @pikefall 49

  defp pikefall_member?(character_id) do
    %{running: running} = Instance.activity({51, 1}, :public_events)

    Enum.any?(running, fn e ->
      e.id == @pikefall and Enum.any?(e.members_list, &(&1.character_id == character_id))
    end)
  end

  defp wait_until_pikefall_member(character_id, member?, tries \\ 100) do
    cond do
      pikefall_member?(character_id) == member? -> true
      tries == 0 -> false
      true -> Process.sleep(100) && wait_until_pikefall_member(character_id, member?, tries - 1)
    end
  end

  test "refusal for a prerequisite: 5284 inside Pikefall, accepted at its giver", %{port: port} do
    p = player(position: @pikefall_camp)
    c = p.character
    client = enter(port, p)

    # Pikefall starts only from a GM command since PR #1982 (a client crash on joining it), no longer by the player's
    # coming near.
    _ = BezgelorWorld.Portal.start_public_event(51, 1, @pikefall)
    on_exit(fn -> BezgelorWorld.Portal.stop_public_event(51, 1, @pikefall, :reset) end)
    assert wait_until_pikefall_member(c.id, true), "not in Pikefall Expedition at its camp"

    {client, lines, _} = slash(client, "quest setup 5284 reset level 8")

    assert lines == [
             "You have no trace of 'Mining Opportunity' (quest 5284) to reset.",
             "Raising your level to 8 (it is never lowered)."
           ]

    {client, lines, _packets} = accept(client, 5284)
    assert lines == ["You cannot take this quest yet: not while a certain event is running."]

    # The same words from /c why, which is how a tester sees what is left to do.
    {client, lines, _} = slash(client, "why quest 5284")

    assert lines == [
             "You do not have 'Mining Opportunity', and you cannot take it yet because:",
             "- not while a certain event is running",
             "Where to go: \"Loftite\" Pike (Algoroc, Demonclaw Pass), who gives the quest.",
             "Type /c bug to report a problem with it."
           ]

    # The quest has no prerequisite quest: its one prerequisite is a public event (49, Pikefall
    # Expedition, in Algoroc).
    {:ok, info} = BezgelorWorld.Quest.Info.get(5284)
    assert info.prerequisite_quests == []
    assert BezgelorWorld.Quest.Info.field(info, :prerequisiteId) == 7127
    assert Quests.get_quest(c.id, 5284) == nil

    # At "Loftite" Pike the player is out of the event and the giver's accept goes through (the event's area
    # was centred on Pike, so a player there was always a member and always refused).
    {client, lines, _} = slash(client, "quest setup 5284 go", 2_500)

    assert lines == [
             "To \"Loftite\" Pike (Algoroc, Demonclaw Pass), who gives 'Mining Opportunity'"
           ]

    assert wait_until_pikefall_member(c.id, false),
           "still in Pikefall Expedition at \"Loftite\" Pike"

    {client, lines, _packets} = accept(client, 5284)
    assert lines == []
    assert Quests.get_quest(c.id, 5284)
    TestClient.close(client)
  end

  test "refusal for a missing quest: 4541 after 4609 handed in and then reset", %{port: port} do
    p = player(level: 5)
    c = p.character
    client = enter(port, p)

    {client, lines, _} = slash(client, "quest add 4609")
    show("b2 add", lines)
    {client, lines, _} = slash(client, "quest complete 4609")
    show("b2 complete", lines)
    {client, lines, _} = slash(client, "quest finish 4609")
    show("b2 finish", lines)
    assert Quests.has_completed?(c.id, 4609)
    {client, lines, _} = slash(client, "quest reset 4609")
    show("b2 reset", lines)
    refute Quests.has_completed?(c.id, 4609)

    {client, lines, _} = slash(client, "quest setup 4541 reset level go", 2_500)
    show("b2 setup", lines)
    {client, lines, _packets} = accept(client, 4541)
    show("b2 accept", lines)

    assert lines == [
             "You cannot take this quest yet: finish 'The Loftite Hunt Begins' first."
           ]

    TestClient.close(client)
  end

  # -- (f) the item supplied on accept, given once the bags have room --------------------------

  test "supplied item: 3769 with full bags, then room made, brings the railgun", %{port: port} do
    p = player([])
    c = p.character
    client = enter(port, p)

    {client, lines, _} = slash(client, "item fill")
    assert lines == [filled(16, 0)]
    assert free(c) == 0

    {client, lines, _} = slash(client, "quest setup 3769 reset level 8 add go", 2_500)

    assert lines == [
             "You have no trace of 'Up, Up, and Away' (quest 3769) to reset.",
             "Raising your level to 8 (it is never lowered).",
             "Gave you 'Up, Up, and Away' (quest 3769).",
             "To Mercenary Grimdred (Algoroc, Tremor Ridge), who gives 'Up, Up, and Away'"
           ]

    assert Quests.get_quest(c.id, 3769)
    assert count(c, @railgun) == 0

    {client, lines, _} = slash(client, "item clear-filler", 2_500)
    assert lines == ["Removed 16 Failed Craft (item 81889). Free bag slots: 16."]
    assert wait_until_count(c, @railgun, 1)
    TestClient.close(client)
  end

  test "supplied item: 3769 with full bags, room made by deleting one item", %{port: port} do
    p = player([])
    c = p.character
    client = enter(port, p)

    {client, _lines, _} = slash(client, "item fill")
    {client, _lines, _} = slash(client, "quest setup 3769 reset level 8 add", 2_000)
    assert count(c, @railgun) == 0

    # The player deletes the item in the first slot (ClientItemDelete).
    client = TestClient.send_packet(client, :client_item_delete, Wire.item_delete({1, 0}))
    assert wait_until_count(c, @railgun, 1)
    assert free(c) == 0
    TestClient.close(client)
  end

  # -- (d) Support Training: Tanking, both factions --------------------------------------------

  test "Exile Tanking: 10070 set up, accepted from M.A.C., the Tremor Ridge teleporter takes the player in",
       %{port: port} do
    p = player(class: 1)
    client = enter(port, p)
    {client, lines, _} = slash(client, "quest setup 10070 reset level 10 go", 2_500)

    assert lines == [
             "You have no trace of 'Support Training: Tanking' (quest 10070) to reset.",
             "Raising your level to 10 (it is never lowered).",
             "To M.A.C. (Algoroc, Tremor Ridge), who gives 'Support Training: Tanking'"
           ]

    guid = BezgelorCore.EntityId.player(p.character.id)
    {:ok, entity} = Instance.get_entity({51, 1}, guid)
    pad = {3727.801, -1022.485, -4638.762}
    assert distance(entity.position, pad) < 12

    # M.A.C. gives the quest in view of the teleporters; stepping onto the Tanking one (71124)
    # takes the player into the room (WorldZone 4819) and credits the first step.
    client = TestClient.send_packet(client, :client_zone_change, Wire.zone_change(0, 13))
    client = TestClient.send_packet(client, :client_quest_accept, Wire.quest_accept(10_070))
    {client, state} = TestClient.expect(client, :server_quest_state_change)
    assert Wire.quest_state(state) == {10_070, 1}
    client = TestClient.clear(client)
    client = TestClient.send_packet(client, :client_entity_command, Wire.move(now(), pad))
    {client, <<low, high, _::binary>>} = TestClient.expect(client, :server_change_world, 30_000)
    assert Bitwise.band(low + high * 256, 0x7FFF) == 3406
    client = TestClient.send_packet(client, :client_entered_world, <<0::little-16>>)
    {client, _} = TestClient.expect(client, :server_player_entered_world, 60_000)
    client = TestClient.send_packet(client, :client_zone_change, Wire.zone_change(13, 4819))
    {client, update} = TestClient.expect(client, :server_quest_objective_update, 10_000)
    assert Wire.objective_update(update) == {10_070, 0, 1}
    TestClient.close(client)
  end

  test "Dominion Tanking: 10037 set up beside the Deradune teleporter", %{port: port} do
    d =
      player(
        class: 1,
        faction_id: 166,
        world_id: 22,
        world_zone_id: 484,
        position: {-5634.71, -982.09, -867.04}
      )

    client = enter(port, d)
    {client, lines, _} = slash(client, "quest setup 10037 reset level 10 go", 2_500)

    assert lines == [
             "You have no trace of 'Support Training: Tanking' (quest 10037) to reset.",
             "Raising your level to 10 (it is never lowered).",
             "To M.A.C. (Deradune, Bloodfire Village), who gives 'Support Training: Tanking'"
           ]

    {:ok, entity} = Instance.get_entity({22, 1}, BezgelorCore.EntityId.player(d.character.id))
    assert distance(entity.position, {-5629.34, -982.01, -870.08}) < 12
    TestClient.close(client)
  end

  # -- (e) the confrontation of 6591 ----------------------------------------------------------

  test "setup of 'The Face of Justice' (6591), a Dominion character", %{port: port} do
    p =
      player(
        faction_id: 166,
        world_id: 22,
        world_zone_id: 484,
        position: {-5634.71, -982.09, -867.04},
        level: 3
      )

    client = enter(port, p)
    {client, lines, _} = slash(client, "quest setup 6591 reset level 10 add go", 3_000)

    assert lines == [
             "You have no trace of 'The Face of Justice' (quest 6591) to reset.",
             "Raising your level to 10 (it is never lowered).",
             "Gave you 'The Face of Justice' (quest 6591). Skipped: finish 'The Cruel and the Credulous' first.",
             "To Toric Antevian (Ellevar, Lightreach Mission), who gives 'The Face of Justice'"
           ]

    {client, lines, _} = slash(client, "tp next", 3_000)

    assert lines == [
             "To Ellevar for 'The Face of Justice': Find Pyrius Octavian in the Larallen Highlands"
           ]

    {client, lines, _} = slash(client, "tp npc 30256", 3_000)
    assert lines == ["To Pyrius Octavian (Ellevar, Lightreach Mission)"]
    TestClient.close(client)
  end

  # -- helpers ---------------------------------------------------------------------------------

  defp filled(count, free),
    do:
      "Filled #{count} bag slots with Failed Craft (item 81889). Free bag slots: #{free}. " <>
        "/c item clear-filler takes them out again."

  defp wait_until_count(character, item_id, count, tries \\ 50) do
    cond do
      count(character, item_id) == count -> true
      tries == 0 -> false
      true -> Process.sleep(100) && wait_until_count(character, item_id, count, tries - 1)
    end
  end
end
