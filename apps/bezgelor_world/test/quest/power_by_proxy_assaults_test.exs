defmodule BezgelorWorld.Quest.PowerByProxyAssaultsTest do
  @moduledoc """
  "Power by Proxy" (9086, 9089; issue #2436), part 4: the darkening skies, the three assaults, Drusera's farewell, the rift
  home and the hand-in, in the real world 2967 on the real data.

  The first test goes from Drusera's call to the next chapter's. Between the arrival and the darkening skies it advances the
  event's steps; the glade's and the village's own tests walk through those by the player's actions, up to the step where this
  one goes on.
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorWorld.PowerByProxyHelpers

  alias BezgelorData.{CreatureAbilities, Store}
  alias BezgelorWorld.{HoloCrypt, ObjectiveTeleports}
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Scripts.PowerByProxy.{Assaults, Gardens}
  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.PortalPads

  @moduletag timeout: 900_000

  # The event's objectives.
  @dark_skies 2289
  @prepare_1 2242
  @assault_1 2243
  @prepare_2 2244
  @assault_2 2246
  @prepare_3 2287
  @assault_3 2288
  @listen 2245
  @return 2247

  @elder 53_764
  @murderguard 54_350
  @drusera_of_the_square 53_784
  @invader 53_159
  @crawler 53_160
  @mauler 53_164
  @corruptor 53_168
  @blessing 58_680
  @rift 54_352
  @centre {-243.09, -878.24, 343.15}
  # WorldLocation2 45364.
  @ground {-242.91, -878.23, 342.97}
  @arrival {238.2, -934.07, 90.34}
  # QuestState Accepted, Achieved, Completed.
  @accepted 1
  @achieved 2
  @completed 3

  # -- what the tests read and do ------------------------------------------------------------------------

  defp state(zone), do: script_state(zone, "PowerByProxy")
  defp came(zone), do: state(zone).assaults.came

  # Come in on the plateau with the event at `objective`.
  defp square(id, objective, opts \\ []) do
    zone = proxy_zone()
    opts = Keyword.merge([at: @centre, health: 50_000_000], opts)
    guid = come_in(zone, id, opts)
    skip_to(zone, objective)
    {zone, guid}
  end

  # The living enemies.
  defp enemies(zone), do: Enum.flat_map(Assaults.enemies(), &standing(zone, &1))

  defp kill(zone, guid, units),
    do: for(u <- units, do: damage(zone, u.entity.guid, guid, 100_000_000))

  # Whoever comes dies, until `objective` is done. The messages heard on the way (the zone keeps its last hundred
  # actions only).
  defp win(zone, guid, objective, heard \\ [], rounds \\ 0) do
    heard = Enum.uniq(heard ++ messages(zone))

    cond do
      step(zone, objective).status == :succeeded ->
        heard

      rounds > 1_000 ->
        flunk("#{objective} is not won: #{inspect(state(zone).assaults)}")

      true ->
        kill(zone, guid, enemies(zone))
        Process.sleep(150)
        win(zone, guid, objective, heard, rounds + 1)
    end
  end

  defp assert_heard(zone, heard, id, timeout),
    do: assert(id in heard or eventually(fn -> id in messages(zone) end, timeout), "no #{id}")

  defp quest(id, quest), do: Enum.find(MemoryStore.load(id), &(&1.id == quest))

  # Has the player been shown the dark sky since they came in?
  defp dark?(zone, guid), do: MapSet.member?(state(zone).assaults.under, guid)

  # The unit `caster` starts one of `spells` within `timeout` ms (its plain swings come between them).
  defp await_cast(caster, spells, timeout, heard \\ []) do
    now = System.monotonic_time(:millisecond)
    left = max(timeout, 1)
    start = SpellPacketDecode.start(await_packet(:server_spell_start, left))
    left = left - (System.monotonic_time(:millisecond) - now)

    cond do
      start.caster_id != caster -> await_cast(caster, spells, left, heard)
      start.spell4_id in spells -> start.spell4_id
      left > 0 -> await_cast(caster, spells, left, [start.spell4_id | heard])
      true -> flunk("none of #{inspect(spells)}, but #{inspect(Enum.uniq(heard))}")
    end
  end

  defp entries, do: for({_, a} <- Assaults.assaults(), entry <- a.line_up, do: entry)

  # -- from the call to the hand-in ------------------------------------------------------------------------

  # {quest, the chapter before, the chapter after, faction, city, portal, marker, the receiver, their place}
  @sides [
    {9086, 9084, 9088, 167, 51, 56_259, 40_023, {3757.754, -1108.519, -1251.891}},
    {9089, 9085, 9090, 166, 22, 56_258, 40_027, {-3251.0, -1026.0, -1827.0}}
  ]

  for {quest, before, next, faction, world, portal, marker, receiver} <- @sides do
    test "quest #{quest}: Drusera's call, her portal, the assaults, the rift home, the hand-in; her next call waits" do
      {quest, next, portal} = {unquote(quest), unquote(next), unquote(portal)}
      marker = place(unquote(marker))
      [id] = characters(1)
      done = %{id: unquote(before), state: @completed, flags: 0, objectives: [], reset: nil}
      MemoryStore.save_quest(id, done)

      city =
        start_zone(
          world_id: unquote(world),
          instance_id: 840_000 + System.unique_integer([:positive]),
          load_timeout: 120_000
        )

      in_the_city = fn at ->
        enter(city, connection(),
          id: id,
          position: at,
          character: [level: 45, faction_id: unquote(faction)],
          health: 1_000_000
        )
      end

      # The quest comes by a call, wherever the player is; then the portal.
      {x, y, z} = marker
      guid = in_the_city.({x + 25.0, y, z})
      Instance.quest_accept(city, guid, quest)
      assert eventually(fn -> progress(id, quest) == [0, 0, 0] end, 5_000)
      go(city, guid, marker)
      assert eventually(fn -> progress(id, quest) == [1, 0, 0] end, 5_000)
      gate = unit(city, portal, marker, 15.0)
      Instance.activate_unit(city, guid, gate.guid, :plain)
      gate_guid = gate.guid
      assert_receive {:connection_message, {:use_portal, ^gate_guid}}, 5_000
      {:ok, _} = Instance.leave(city, guid)

      zone = proxy_zone()
      guid = come_in(zone, id, quest: quest)
      assert eventually(fn -> progress(id, quest) == [1, 1, 0] end, 5_000)
      skip_to(zone, @dark_skies)
      go(zone, guid, @centre)

      # The sky turns, and the Elder: he stands there, and does nothing yet.
      sky = Assaults.dark_sky()
      assert_action(zone, {:visual_effect, ^guid, ^sky})
      assert [%{entity: %{position: his_place}}] = standing(zone, @elder)
      assert eventually(fn -> standing(zone, @murderguard) != [] end, 8_000)
      assert standing(zone, @elder) == []
      assert_open(zone, [@prepare_1], 10_000)
      assert [%{entity: %{position: his}}] = standing(zone, @murderguard)
      assert distance(his, his_place) < 0.5

      # Drusera's last gift, a bar of three powers, and she is gone.
      assert eventually(fn -> 519_144 in said(zone) end, 4_000)
      await_power(zone, guid, @blessing)

      {cx, cy, cz} = @centre
      ahead = {cx, cy, cz - 12.0}

      for {at, index} <- [{nil, 0}, {ahead, 1}, {nil, 2}] do
        pressed = fn -> press(zone, guid, at, index) == :cast end
        assert eventually(pressed, 5_000), "button #{index}"
        Process.sleep(2_000)
      end

      assert eventually(fn -> standing(zone, @drusera_of_the_square) == [] end, 8_000)

      # The first assault: done when the last enemy is, the Elder among them.
      assert_open(zone, [@assault_1], 15_000)
      heard = win(zone, guid, @assault_1)
      assert came(zone) == 18
      # (the second preparation's own, a second into it)
      assert_heard(zone, [], 6893, 3_000)
      for m <- [6903, 6904, 6905], do: assert_heard(zone, heard, m, 26_000)
      assert has_power?(zone, guid, @blessing)

      # The second, and the third.
      assert_open(zone, [@assault_2], 25_000)
      heard = win(zone, guid, @assault_2)
      assert came(zone) == 18 + 28
      assert_heard(zone, [], 6895, 3_000)
      assert_heard(zone, heard, 6894, 6_000)
      assert_open(zone, [@assault_3], 25_000)
      heard = win(zone, guid, @assault_3)
      assert came(zone) == 18 + 28 + 20
      assert_heard(zone, heard, 6896, 6_000)

      # Nobody of the village is left; Drusera calls, and the blessing is over.
      assert_open(zone, [@listen])
      villagers = Map.keys(Assaults.corrupted())
      gone = fn -> Enum.all?(villagers, &(standing(zone, &1) == [])) end
      assert eventually(gone, 5_000)
      assert eventually(fn -> 6690 in messages(zone) end, 3_000)
      await_no_power(zone, guid, @blessing)
      assert progress(id, quest) == [1, 1, 0]
      assert eventually(fn -> 6691 in messages(zone) end, 13_000)

      # The rift, and the quest is done.
      assert_open(zone, [@return], 6_000)
      rift = unit(zone, @rift, Assaults.rift_place(), 3.0)
      assert eventually(fn -> progress(id, quest) == [1, 1, 1] end, 3_000)
      assert quest(id, quest).state == @achieved
      assert eventually(fn -> 6692 in messages(zone) end, 7_000)
      go(zone, guid, rift.position)
      use_rift(zone, guid, rift.guid)
      assert eventually(fn -> event(zone).status == :success end, 5_000)
      home = way_home(quest, rift.guid)
      assert script_errors(zone) == []
      {:ok, _} = Instance.leave(zone, guid)

      # The hand-in. The chapter after is not built, so its call is refused (`Quest.UnservedDailies`).
      {x, y, z} = receiver = unquote(Macro.escape(receiver))
      if home, do: assert(distance(home, receiver) < 5.0)
      guid = in_the_city.(home || {x + 2.0, y, z})
      collect_packets_for(1_000)
      Instance.quest_complete(city, guid, quest, 0, false)
      assert eventually(fn -> quest(id, quest).state == @completed end, 5_000)
      Instance.quest_accept(city, guid, next)
      collect_packets_for(1_000)
      refute match?(%{state: @accepted}, quest(id, next))
    end
  end

  # An Exile who is done arrives before the receiver; the Dominion's rift leads back to where they came in.
  defp way_home(9086, _rift) do
    assert_receive {:teleport_to, to}, 5_000
    assert %{world_id: 51, world_zone: 4368} = to
    refute_received {:connection_message, {:use_portal, _}}
    to.position
  end

  defp way_home(9089, rift) do
    assert_receive {:connection_message, {:use_portal, ^rift}}, 5_000
    refute_received {:teleport_to, _}
    nil
  end

  # -- the line-ups ------------------------------------------------------------------------------------------

  test "each line-up is in order, of the client's units, on the ground they fight for" do
    assert Enum.sort(Map.keys(Assaults.assaults())) == [1, 2, 3]

    for {n, a} <- Assaults.assaults() do
      times = for {ms, _, _} <- a.line_up, do: ms
      assert times == Enum.sort(times), "assault #{n}"
      assert hd(times) >= -a.prepare_ms

      # (the client's own time to prepare)
      {:ok, row} = Store.get_public_event_objective(a.prepare)
      assert row.failureTimeMs == a.prepare_ms
    end

    assert length(entries()) == 17 + 28 + 20
    for {_, _, level} <- entries(), do: assert(level in 36..40)

    # The one with the boss of the third assault only.
    assert [1, 2] ==
             for(
               {n, a} <- Enum.sort(Assaults.assaults()),
               not Enum.any?(a.line_up, &match?({_, {@mauler, _}, _}, &1)),
               do: n
             )

    for {_, who, _} <- entries() do
      case who do
        {strain, side} ->
          assert strain in [@invader, @crawler, @mauler, @corruptor]
          assert Map.has_key?(Assaults.sides(), side)

        villager ->
          assert Map.has_key?(Assaults.corrupted(), villager)
          refute villager == @elder
      end
    end

    for {side, places} <- Assaults.sides(), {{x, _, z} = at, way} <- places do
      {gx, _, gz} = @ground
      assert distance({x, 0.0, z}, {gx, 0.0, gz}) < 72.1, "#{side}: #{inspect(at)}"
      assert distance(List.last(way), @centre) < 20.0

      for {{_, ay, _} = a, {_, by, _} = b} <- Enum.zip([at | way], way) do
        assert abs(ay - by) <= distance(a, b) * 0.75, "#{side}: #{inspect(a)} to #{inspect(b)}"
      end
    end
  end

  test "whoever has a list of abilities has spells of the client's in it" do
    listed =
      for id <- Assaults.enemies(), CreatureAbilities.spell_ids(id) not in [nil, []], do: id

    assert Enum.sort(Assaults.enemies() -- listed) == [53_157, @invader]

    for id <- listed,
        spell <- CreatureAbilities.spell_ids(id),
        do: assert(Store.get_spell4_effects(spell) != [], "#{id}: #{spell} does nothing")
  end

  # -- the fight ---------------------------------------------------------------------------------------------

  test "the first assault fills up to eighteen, goes for the player, and waits for the Elder's end" do
    [id] = characters(1)
    {zone, guid} = square(id, @dark_skies)
    assert_open(zone, [@prepare_1], 12_000)
    # (some are there before the preparation is over)
    assert_open(zone, [@assault_1], 14_000)
    assert came(zone) in 1..5

    assert eventually(fn -> length(enemies(zone)) == 18 end, 45_000),
           "came: #{came(zone)}, alive: #{length(enemies(zone))}"

    assert length(standing(zone, @invader) ++ standing(zone, @crawler)) == 8

    # Everybody but the Elder fights the player.
    fighting = fn ->
      for(u <- enemies(zone), u.ai.state == :idle, do: u.entity.creature_id) == [@murderguard]
    end

    assert eventually(fighting, 20_000),
           inspect(
             for u <- enemies(zone), do: {u.entity.creature_id, u.ai.state, u.entity.position}
           )

    # No clock ends it.
    [elder] = standing(zone, @murderguard)
    kill(zone, guid, enemies(zone) -- [elder])
    collect_packets_for(3_000)
    assert_open(zone, [@assault_1])
    assert [%{ai: %{state: :idle}}] = standing(zone, @murderguard)
    damage(zone, elder.entity.guid, guid, 10)
    awake = fn -> match?([%{ai: %{state: s}}] when s != :idle, standing(zone, @murderguard)) end
    assert eventually(awake, 3_000)

    # Awake, he casts what he has a list of.
    await_cast(elder.entity.guid, CreatureAbilities.spell_ids(@murderguard), 20_000)
    kill(zone, guid, [elder])
    assert_open(zone, [@prepare_2])
    assert script_errors(zone) == []
  end

  test "the second assault's last six come from the rim once nobody else is left" do
    [id] = characters(1)
    {zone, guid} = square(id, @prepare_2)
    assert eventually(fn -> step(zone, @prepare_2).status == :succeeded end, 25_000)
    before = came(zone)
    assert eventually(fn -> length(state(zone).assaults.to_come) == 6 end, 45_000)
    assert before < came(zone)
    kill(zone, guid, enemies(zone))

    # (some may still be under the beam)
    late = fn ->
      kill(
        zone,
        guid,
        for(id <- Map.values(Assaults.corrupted()), u <- standing(zone, id), do: u)
      )

      state(zone).assaults.to_come == []
    end

    assert eventually(late, 10_000)
    assert_open(zone, [@assault_2])
    six = standing(zone, @invader) ++ standing(zone, @crawler)
    assert length(six) == 6
    for u <- six, do: assert(distance(u.entity.position, @centre) > 25.0)
    kill(zone, guid, six)
    assert_open(zone, [@prepare_3])
    assert script_errors(zone) == []
  end

  test "with no player on the village's ground the enemies wait, and go for who comes" do
    [id] = characters(1)
    {zone, guid} = square(id, @assault_1, at: @arrival)
    assert eventually(fn -> length(enemies(zone)) >= 6 end, 30_000)
    collect_packets_for(3_000)
    for u <- enemies(zone), do: assert(u.ai.state == :idle)
    go(zone, guid, @centre)
    assert eventually(fn -> Enum.any?(enemies(zone), &(&1.ai.state != :idle)) end, 8_000)
    assert script_errors(zone) == []
  end

  test "nobody harms the villagers before their time, and they fight nobody" do
    [id] = characters(1)
    {zone, guid} = square(id, @dark_skies)
    assert eventually(fn -> standing(zone, 53_264) != [] end, 3_000)
    [unit | _] = standing(zone, 53_264)
    damage(zone, unit.entity.guid, guid, 100_000_000)
    assert Enum.any?(standing(zone, 53_264), &(&1.entity.guid == unit.entity.guid))
    assert script_errors(zone) == []
  end

  # -- dying, leaving, coming back, a group ------------------------------------------------------------------

  test "from the darkening skies on a death wakes at the nearest garden, outside the fight" do
    [id] = characters(1)
    {zone, _guid} = square(id, @prepare_1)
    done? = &(step(zone, &1).status == :succeeded)

    for died <- [
          @centre,
          {-200.0, -880.6, 370.0},
          {-290.0, -880.4, 370.0},
          {-245.0, -880.6, 300.0}
        ] do
      assert {:ok, %{position: at}, _} =
               HoloCrypt.instance(%{world_id: 2967, position: died}, done?)

      assert distance(at, @ground) > 72.1, "#{inspect(died)} wakes at #{inspect(at)}"
      assert Enum.any?(Gardens.gardens(), fn {_, g} -> distance(at, g.middle) < 32.0 end)
    end
  end

  test "a relog in an assault, and everybody gone from one: the fight goes on, with the sky and the blessing" do
    [a, b] = characters(2)
    {zone, first} = square(a, @assault_1)
    second = come_in(zone, b, at: @centre, health: 50_000_000)
    for g <- [first, second], do: await_power(zone, g, @blessing)
    assert eventually(fn -> dark?(zone, first) and dark?(zone, second) end, 3_000)

    {:ok, _} = Instance.leave(zone, first)
    refute dark?(zone, first)
    first = come_in(zone, a, at: @centre, health: 50_000_000)
    await_power(zone, first, @blessing)
    assert eventually(fn -> dark?(zone, first) end, 3_000)

    # Both out, and one in again: the same assault, and nobody comes twice.
    for g <- [first, second], do: {:ok, _} = Instance.leave(zone, g)
    before = came(zone)
    collect_packets_for(1_500)
    assert came(zone) == before
    first = come_in(zone, a, at: @centre, health: 50_000_000)
    assert_open(zone, [@assault_1])
    await_power(zone, first, @blessing)
    win(zone, first, @assault_1)
    assert came(zone) == 18
    assert_open(zone, [@prepare_2])
    assert script_errors(zone) == []
  end

  test "while nobody is in the instance an assault's clock stands still" do
    [id] = characters(1)
    {zone, guid} = square(id, @assault_1)
    assert eventually(fn -> is_integer(state(zone).assaults.began) end, 3_000)
    {:ok, _} = Instance.leave(zone, guid)
    %{began: began, looked: looked, came: came} = state(zone).assaults
    collect_packets_for(8_000)
    come_in(zone, id, at: @arrival)
    assert eventually(fn -> state(zone).assaults.looked > looked end, 3_000)
    %{began: later, came: now} = state(zone).assaults
    assert later - began >= 7_000
    # (in half a second of the assault two at the most are due)
    assert now - came <= 2
    assert script_errors(zone) == []
  end

  test "both members' quests are done at the end, and that of one who comes after it" do
    [a, b, c, d] = characters(4)
    {zone, first} = square(a, @assault_3)
    # A companion of the other faction, far behind.
    come_in(zone, b, quest: 9089)
    win(zone, first, @assault_3)
    assert_open(zone, [@listen])
    assert progress(a, 9086) == [1, 1, 0]
    assert_open(zone, [@return], 16_000)

    for {id, quest} <- [{a, 9086}, {b, 9089}] do
      assert eventually(fn -> progress(id, quest) == [1, 1, 1] end, 3_000)
      assert quest(id, quest).state == @achieved
    end

    # One who left during the fight and comes back now.
    come_in(zone, c)
    assert eventually(fn -> progress(c, 9086) == [1, 1, 1] end, 3_000)
    assert_open(zone, [@return])

    # The first goes home; the run is over and is not begun again for the next.
    rift = unit(zone, @rift, Assaults.rift_place(), 3.0)
    go(zone, first, rift.position)
    use_rift(zone, first, rift.guid)
    assert eventually(fn -> event(zone).status == :success end, 5_000)
    come_in(zone, d)
    assert eventually(fn -> progress(d, 9086) == [1, 1, 1] end, 3_000)
    collect_packets_for(1_500)
    assert event(zone).status == :success
    assert standing(zone, @rift) != []
    assert script_errors(zone) == []
  end

  test "the rift at the arrival leads a player who leaves early back to where they came in" do
    [id] = characters(1)
    {zone, guid} = square(id, @assault_1, at: @arrival)
    [%{entity: rift}] = creatures_of(zone, @rift, @arrival, 12.0)
    go(zone, guid, rift.position)
    use_rift(zone, guid, rift.guid)
    unit = rift.guid
    assert_receive {:connection_message, {:use_portal, ^unit}}, 3_000
    refute_received {:teleport_to, _}
    assert_open(zone, [@assault_1])
    assert step(zone, @return).status == :inactive
    assert progress(id, 9086) == [1, 1, 0]
    assert script_errors(zone) == []
  end

  test "the rift is the way to the receiver only while the Exile quest waits for its hand-in" do
    log = &%{quests: %{&1 => %{state: &2, objectives: [1, 1, 1]}}}
    assert ObjectiveTeleports.exit_unit(@rift, log.(9086, @accepted)) == nil
    assert %{to: %{world_id: 51}} = ObjectiveTeleports.exit_unit(@rift, log.(9086, @achieved))
    assert ObjectiveTeleports.exit_unit(@rift, log.(9086, @completed)) == nil
    assert ObjectiveTeleports.exit_unit(@rift, log.(9089, @achieved)) == nil
    assert ObjectiveTeleports.exit_unit(@rift, nil) == nil
    refute PortalPads.walk_in?(@rift)
    refute PortalPads.walk_in_quest_door?(@rift)
  end
end
