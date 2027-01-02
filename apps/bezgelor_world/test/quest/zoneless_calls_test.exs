defmodule BezgelorWorld.Quest.ZonelessCallsTest do
  @moduledoc """
  Server-started communicator calls (CommunicatorMessages Flags & 1) with no WorldZone that deliver a
  quest. Carbine's scripts sent them on events the client tables do not hold; the server sent them
  never, so a quest only such a call makes available could not be taken: "Research, Interrupted"
  (5548, Dominion, level 15, Auroria; the start of Director Kalea's five quests) has no giver but the
  communicator-only Director Kalea 25088, and the giver of a Quest2 flag-0x400 quest offers it only
  once a call has Mentioned it ("Yeti Extermination" 4536, "The Watcher's Way" 6619 and 12 more of
  levels 1-15). Such a call now rings when the player enters the delivered quest's own WorldZone
  (`Communicator.call_zone/1`, designed).
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorWorld.Quest.{Communicator, Info, QuestLog, Relations}
  alias BezgelorWorld.Sweep.Scope
  alias BezgelorWorld.Zone.PlayerQuests

  @dominion 166
  @exile 167

  defp info(level, faction, race, quests \\ []) do
    character = %{id: 9, level: level, race: race, class: 1, faction_id: faction}
    %{character: character, quests: QuestLog.new(quests)}
  end

  defp calls(out) do
    for {:player, :server_communicator_message, data} <- out do
      {:ok, id, _} =
        BezgelorProtocol.PacketReader.read_bits(BezgelorProtocol.PacketReader.new(data), 15)

      id
    end
  end

  defp row(id), do: Enum.find(Store.list(:communicator_messages), &(&1.id == id))

  test "Research, Interrupted: Director Kalea calls a Dominion character entering Auroria's Kalea's zone" do
    assert %{questIdDelivered: 5548} = m = row(2486)
    assert Map.get(m, :worldZoneId, 0) == 0
    assert Communicator.call_zone(m) == 1228

    # Draken (5), level 15, in WorldZone 1228 of world 22.
    {info, out} = PlayerQuests.zone_entered(info(15, @dominion, 5), 22, 1228)
    assert 2486 in calls(out)

    # Once per stay; and not for a character who has the quest.
    {_info, out} = PlayerQuests.zone_entered(info, 22, 1228)
    refute 2486 in calls(out)

    {_info, out} =
      PlayerQuests.zone_entered(info(15, @dominion, 5, [%{id: 5548, state: 1}]), 22, 1228)

    refute 2486 in calls(out)
  end

  test "Yeti Extermination: the call that Mentions the flag-0x400 quest rings in its zone, for its side only" do
    {:ok, quest} = Info.get(4536)
    assert Info.needs_mention?(quest)
    zone = Info.field(quest, :worldZoneId)
    assert Communicator.call_zone(row(2083)) == zone

    # Human (1) Exile, level 7, with the quests before it done.
    {:ok, before, false} = BezgelorWorld.Quest.Chain.required(4536, nil)
    done = for id <- before, do: %{id: id, state: 3}

    {_info, out} = PlayerQuests.zone_entered(info(7, @exile, 1, done), 51, zone)
    assert 2083 in calls(out)

    # Not before them (the client's deliverability check), nor for a Dominion character.
    if before != [] do
      {_info, out} = PlayerQuests.zone_entered(info(7, @exile, 1), 51, zone)
      refute 2083 in calls(out)
    end

    {_info, out} = PlayerQuests.zone_entered(info(7, @dominion, 5, done), 51, zone)
    refute 2083 in calls(out)
  end

  # GitHub #4253: the Skittering Grotto of Algoroc runs 290 m under the Noxbane Prison Camp of Galeras, and the client names
  # the zone over it (Northwestern Galeras, 1011) for a player in there.
  test "The Warden: no call in a cave deep under the quest's zone, and the call on the ground later" do
    assert Communicator.call_zone(row(2084)) == 1011
    warden = info(14, @exile, 1)

    {warden, out} =
      PlayerQuests.zone_entered(warden, 51, 1011, %{
        unit: %{position: {4902.1, -1169.8, -3884.3}},
        now: 0
      })

    refute 2084 in calls(out)

    # The calls of the zone ring one at a time, at later entries.
    {rung, _warden} =
      Enum.flat_map_reduce(1..12, warden, fn i, warden ->
        at = %{unit: %{position: {4684.8, -881.8, -3079.8}}, now: i * 20_000}
        {warden, out} = PlayerQuests.zone_entered(warden, 51, 1011, at)
        {calls(out), warden}
      end)

    assert 2084 in rung
  end

  test "Algoroc: one call per zone entry, Yeti Extermination's first, and no call for a quest its giver offers" do
    # Round 12 (build 05c43df6): entering Algoroc rang 2220 (Deadstar Annihilation, delay 1), 2083
    # (Yeti Extermination), 2089 and 2088 at once; the delayed 2220 arrived last and was the one call
    # the Datachron showed.
    {:ok, yeti} = Info.get(4536)
    zone = Info.field(yeti, :worldZoneId)
    {:ok, deadstar} = Info.get(3780)
    refute Info.needs_mention?(deadstar)
    assert Communicator.call_zone(row(2220)) == nil
    assert Communicator.call_zone(row(2088)) == nil

    {:ok, before, false} = BezgelorWorld.Quest.Chain.required(4536, nil)
    done = for id <- before, do: %{id: id, state: 3}

    {info, out} = PlayerQuests.zone_entered(info(7, @exile, 1, done), 51, zone, %{now: 0})
    assert calls(out) == [2083]

    # None while that call plays (a zone entry 5 s later).
    {info, out} = PlayerQuests.zone_entered(info, 51, zone, %{now: 5_000})
    assert calls(out) == []

    # The others ring one at a time at later zone entries of the stay, each once.
    {rest, _info} =
      Enum.flat_map_reduce(1..6, info, fn i, info ->
        {info, out} = PlayerQuests.zone_entered(info, 51, zone, %{now: i * 20_000})
        assert length(calls(out)) <= 1
        {calls(out), info}
      end)

    refute 2083 in rest
    refute 2220 in rest
    assert rest == Enum.uniq(rest)
  end

  test "a client-started row and a test quest's row ring nowhere through this rule" do
    for m <- Store.list(:communicator_messages), Bitwise.band(Map.get(m, :flags, 0), 1) == 0 do
      assert Communicator.call_zone(m) == nil
    end

    for id <- [5318, 5319, 5320, 5321],
        do: assert(Communicator.call_zone(row(id)) == nil, "#{id}")
  end

  test "every level 1-15 quest that only a server call makes available has a call that rings" do
    Relations.warm()
    msgs = Store.list(:communicator_messages)
    server? = &(Bitwise.band(Map.get(&1, :flags, 0), 1) == 1)

    left =
      for q <- Scope.quests(),
          rows = Enum.filter(msgs, &(Map.get(&1, :questIdDelivered) == q.id)),
          rows != [],
          Enum.all?(rows, server?),
          # The quest is taken only after a call: its giver waits for one, or it has no giver standing.
          Info.needs_mention?(q.info) or not Scope.spawned_any?(Relations.givers(q.id)),
          not Enum.any?(rows, &Communicator.call_zone/1),
          do: "quest #{q.id} (#{q.title}): calls #{inspect(Enum.map(rows, & &1.id))}"

    assert left == [], "quests no call offers:\n" <> Enum.join(left, "\n")
  end
end
