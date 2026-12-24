defmodule BezgelorWorld.LiveEvents.WinterfestSnowblowerTest do
  @moduledoc """
  Snowblower Stoppage, end to end: 10034 (Dominion, Illium) and 10035 (Exile, Thayd).

  The steps as a player does them:

    1. "Equip the $(creature=70902) in Illium's Parade Grounds" (QuestObjective 19131, SucceedCSI on
       the Snowblower Power Suit 70902, whose activate spell 80397 is a ClientSideInteraction: the
       suit is put on when the interaction succeeds). The spell shows the suit's bar
       (ActionBarShortcutSet 1639 for the Dominion, 1646 for the Exile, an ActionBarSet effect in the
       vehicle bar slot) and dresses the player in the suit (a DisguiseOutfit effect, Creature2OutfitInfo
       9286: AMR_Helm_ShipHand_Bubble_Head in the head slot).
    2. "Use Static Charges to jumpstart the stalled Snowblowers" (19132, Unknown10, count 6,
       TargetGroup 12985 = the Winterfest Snowblower 70903): button 2 of that bar, Static Charge
       (Spell4 80406 for the Dominion, 83522 for the Exile), pressed at a stalled Snowblower. The
       spell sends only RavelSignals to retail's script, so the server credits the Snowblower it was
       pressed at (`Quest.ZoneAbilities`, the tenth rule of `tools/quest_zone_abilities.py`).
    3. Hand in at the Tradition Troubleshooter (70909) for 10 ColdCash (Quest2Reward 9378,
       CurrencyType 9).

  The rotation offers a daily only on the day its set draws it (`Quest.HolidayDailies`), so the
  accept is made with an offered day's context, as `QuestLog.accept/3` reads the day (`ctx.now`);
  the zone's own accept reads the wall clock, which a test cannot move. The rest of the quest runs
  in a real Illium and Thayd, with the live event's units standing where the spawn data puts them and the
  scripts the server binds (`scripts: nil`: a zone of `ScriptCase` has none otherwise, and the suit stayed on).

  The six jumpstarts are six different Snowblowers, each used from a spot on foot
  (`BezgelorWorld.SnowblowerSpots`): most of the machines hang over the street, and the suit's Jet
  Boost has not been seen in a client yet. With one place at each of the client's markers (four in Illium, two in
  Thayd) the quest stopped at 2 of 6 in Thayd, because a used Snowblower leaves the player's view and
  counts again only after its respawn period (`QuestLog.used_units`, `Zone.Creatures.life_ms/1`;
  30 s, docs/design/designed-values.md, "Snowblower Stoppage"). GitHub #3171.
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorWorld.TestHelpers, only: [stop_zone: 1]

  # A city's spawns load for longer than a test's 60 s.
  @moduletag timeout: 600_000
  @load_timeout 300_000
  # A jumpstart counts as its cast ends. Far less than the 30 s after which a used Snowblower counts
  # again, so waiting for one press cannot turn into waiting for a reuse.
  @credit_ms 3_000
  @reuse_ms 30_000

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Quest.{HolidayDailies, MemoryStore, QuestLog}
  alias BezgelorWorld.SnowblowerSpots

  @dominion 166
  @exile 167
  @illium 22
  @thayd 51

  @snowblower 70_903
  @receiver 70_909
  @cold_cash 9
  # The vehicle bar slot the suit's ActionBarSet aura shows its bar in (`effect.dataBits02` 1).
  @bar_slot 0

  # Snowblower Stoppage: the quest, its world, faction, suit and bar, and its two open steps.
  @quests %{
    10_034 => %{
      faction: @dominion,
      world: @illium,
      suit: 70_902,
      suit_spell: 80_397,
      bar: 1_639,
      charge: 80_406,
      equip: 19_131,
      jumpstart: 19_132
    },
    10_035 => %{
      faction: @exile,
      world: @thayd,
      suit: 72_523,
      suit_spell: 83_529,
      bar: 1_646,
      charge: 83_522,
      equip: 21_153,
      jumpstart: 21_154
    }
  }

  # The suit's place (WorldLocation2 50228 / 51196) and the Tradition Troubleshooter's.
  @suit_at %{
    10_034 => {-3467.82, -883.451, -966.545},
    10_035 => {3735.8, -836.456, -1630.93}
  }
  @receiver_at %{
    10_034 => {-3469.05, -884.964, -964.174},
    10_035 => {3739.52, -835.906, -1632.87}
  }

  # The suit's DisguiseOutfit: Creature2OutfitInfo 9286 is ItemDisplay 3038 in ItemSlot 3 (ArmorHead).
  @outfit_slot 3
  @outfit_display 3_038

  @day ~U[2026-12-20 12:00:00Z]

  setup do
    keys = [:live_events, :live_event_calendar_on, :live_event_overrides]
    before = for key <- keys, do: {key, Application.fetch_env(:bezgelor_world, key)}
    Application.put_env(:bezgelor_world, :live_events, ["winterfest"])
    Application.delete_env(:bezgelor_world, :live_event_calendar_on)
    Application.delete_env(:bezgelor_world, :live_event_overrides)

    # A capital that still runs from an earlier test does not hear of the event set here (`put_env` tells no
    # zone), so it would stand without the event's units: each test starts its own.
    for %{world: world} <- Map.values(@quests), do: stop_zone(world)

    on_exit(fn ->
      for {key, value} <- before do
        case value do
          {:ok, v} -> Application.put_env(:bezgelor_world, key, v)
          :error -> Application.delete_env(:bezgelor_world, key)
        end
      end
    end)

    :ok
  end

  defp quest(character_id, quest_id),
    do: get_in(MemoryStore.dump(character_id), [:quests, quest_id])

  defp objectives(character_id, quest_id),
    do: (quest(character_id, quest_id) || %{})[:objectives] || []

  defp state(character_id, quest_id), do: (quest(character_id, quest_id) || %{})[:state]

  defp cold_cash(character_id),
    do: get_in(MemoryStore.dump(character_id), [:currency, @cold_cash]) || 0

  defp offered_day(faction, quest_id) do
    Enum.find_value(0..9, fn offset ->
      day = DateTime.add(@day, offset * 86_400)
      if quest_id in HolidayDailies.offers(faction, day, QuestLog.new()), do: day
    end) || flunk("the rotation never offers #{quest_id} to faction #{faction}")
  end

  defp day_without(faction, quest_id) do
    Enum.find_value(0..9, fn offset ->
      day = DateTime.add(@day, offset * 86_400)
      if quest_id not in HolidayDailies.offers(faction, day, QuestLog.new()), do: day
    end) || flunk("the rotation always offers #{quest_id} to faction #{faction}")
  end

  defp accept_ctx(faction, day) do
    %{
      visible_creatures: MapSet.new([@receiver]),
      level: 10,
      race: 1,
      class: 1,
      faction: faction,
      meets_prerequisite: fn _ -> true end,
      now: day
    }
  end

  # The daily taken on a day the rotation offers it, which the client's ClientQuestAccept runs.
  # On a day it does not offer, the accept is refused.
  defp take_daily(character_id, quest_id) do
    %{faction: faction} = Map.fetch!(@quests, quest_id)

    assert {:error, :not_offered_today} =
             QuestLog.accept(
               QuestLog.new(),
               quest_id,
               accept_ctx(faction, day_without(faction, quest_id))
             ),
           "quest #{quest_id} was accepted on a day the rotation does not offer it"

    {:ok, log, _events} =
      QuestLog.accept(
        QuestLog.new(),
        quest_id,
        accept_ctx(faction, offered_day(faction, quest_id))
      )

    MemoryStore.save_quest(character_id, log.quests[quest_id])
    log.quests[quest_id]
  end

  # A packet of the suit's activate spell: its ServerSpellStart, then the ClientSideInteraction's
  # answer (3 started, 1 succeeded), as the client's own window answers.
  defp equip(zone, guid, quest_id) do
    %{suit: suit, suit_spell: spell} = Map.fetch!(@quests, quest_id)
    {x, y, z} = Map.fetch!(@suit_at, quest_id)

    Instance.player_moved(zone, guid, {x + 1.5, y, z}, nil)
    [unit] = creatures_of(zone, suit, {x, y, z}, 5.0)
    Instance.activate_unit(zone, guid, unit.entity.guid, :cast, 41)

    cast_id = await_cast_start(spell)
    Instance.client_side_interaction(zone, guid, cast_id, 3)
    Instance.client_side_interaction(zone, guid, cast_id, 1)
    unit.entity.guid
  end

  # The server cast id of `spell`'s ServerSpellStart, however many other packets come first.
  defp await_cast_start(spell) do
    receive do
      {:sent, :server_spell_start, data, :ok} ->
        {:ok, cast_id, r} = PacketReader.read_uint32(PacketReader.new(data))
        {:ok, spell4_id, _} = PacketReader.read_bits(r, 18)

        if spell4_id == spell, do: cast_id, else: await_cast_start(spell)

      {:sent, _op, _data, :ok} ->
        await_cast_start(spell)
    after
      5_000 -> flunk("no ServerSpellStart of Spell4 #{spell}")
    end
  end

  # One press of the suit bar's Static Charge button from `spot`. The press names the bar's SLOT (the
  # client sends the shortcut set it shows), not the ActionBarShortcutSet. The spell is cast on the
  # player, so the press names no Snowblower: the server finds it.
  defp press(zone, guid, spot, quest_id, cast_id) do
    Instance.player_moved(zone, guid, spot, nil)

    assert :cast ==
             Instance.bar_button(zone, guid, %{
               set: @bar_slot,
               index: 1,
               target: guid,
               position: nil,
               client_cast_id: cast_id
             }),
           "the suit bar's Static Charge button was not shown (bar #{bar_of(quest_id)})"
  end

  defp bar_of(quest_id), do: Map.fetch!(@quests, quest_id).bar

  # The unit id of the Snowblower at `place`.
  defp snowblower_at(zone, place) do
    assert [unit] = creatures_of(zone, @snowblower, place, 1.0),
           "no Snowblower stands at #{inspect(place)}"

    unit.entity.guid
  end

  # The zone's own record of what it keeps out of the player's view.
  defp hidden?(zone, guid, unit_id) do
    pid = BezgelorWorld.ProcessLookup.whereis(BezgelorWorld.ZoneRegistry, zone)
    info = :sys.get_state(pid, 30_000).player_info[guid]
    MapSet.member?(Map.get(info, :hidden_units, MapSet.new()), unit_id)
  end

  # Six jumpstarts, a walk from one spot on foot to the next, one press at each. A press that counts
  # nothing is not repeated, so the six are six different Snowblowers and none is waited for. Returns
  # every packet the presses sent.
  defp six_jumpstarts(zone, guid, character_id, quest_id, index) do
    %{world: world} = Map.fetch!(@quests, quest_id)

    {seen, silent} =
      world
      |> SnowblowerSpots.all()
      |> Enum.with_index()
      |> Enum.reduce_while({[], []}, fn {{unit, spot}, i}, {seen, silent} ->
        before = count(character_id, quest_id, index)

        if before >= 6 do
          {:halt, {seen, silent}}
        else
          press(zone, guid, spot, quest_id, 100 + 10 * i)

          counted? =
            eventually(fn -> count(character_id, quest_id, index) == before + 1 end, @credit_ms)

          packets = collect_packets(150)
          {:cont, {packets ++ seen, if(counted?, do: silent, else: [unit | silent])}}
        end
      end)

    assert count(character_id, quest_id, index) == 6,
           "#{count(character_id, quest_id, index)} of 6 jumpstarts after one press at every spot on foot; " <>
             "nothing counted for the places #{inspect(Enum.reverse(silent))}"

    seen
  end

  defp count(character_id, quest_id, index),
    do: Enum.at(objectives(character_id, quest_id), index)

  # Every packet of `opcodes` within `timeout`, each once: stops as soon as all have arrived.
  # (`await_packet/2` drops the ones that come before the one it waits for.)
  defp await_packets(opcodes, timeout) do
    deadline = System.monotonic_time(:millisecond) + timeout
    gather(opcodes, deadline, [])
  end

  defp gather([], _deadline, seen), do: seen

  defp gather(wanted, deadline, seen) do
    receive do
      {:sent, op, data, verdict} ->
        assert verdict == :ok, "#{op} rejected by the client: #{inspect(verdict)}"
        gather(wanted -- [op], deadline, seen ++ [{op, data}])
    after
      max(deadline - System.monotonic_time(:millisecond), 0) ->
        flunk("no #{inspect(wanted)} in time; got #{inspect(Enum.map(seen, &elem(&1, 0)))}")
    end
  end

  for quest_id <- [10_034, 10_035] do
    test "Snowblower Stoppage #{quest_id}: taken on an offered day, the suit put on, six jumpstarts, 10 ColdCash" do
      quest_id = unquote(quest_id)

      %{faction: faction, world: world, charge: charge, jumpstart: jump_o} =
        Map.fetch!(@quests, quest_id)

      character_id = 68_000_000 + System.unique_integer([:positive])
      MemoryStore.reset(character_id)
      on_exit(fn -> MemoryStore.reset(character_id) end)

      taken = take_daily(character_id, quest_id)
      assert taken.state == 1
      assert taken.objectives == [0, 0, 0], "a taken daily starts at 0 of each of its three steps"

      zone =
        start_zone(world_id: world, instance_id: 1, load_timeout: @load_timeout, scripts: nil)

      assert script(zone, "SnowblowerSuitOff"), "the zone does not run SnowblowerSuitOff"

      {rx, ry, rz} = Map.fetch!(@receiver_at, quest_id)

      guid =
        enter(zone, connection(),
          id: character_id,
          position: {rx + 2.0, ry, rz},
          character: [level: 10, faction_id: faction, race: 1]
        )

      collect_packets(200)

      # 1. The suit on: the suit's bar shows, the outfit is worn, and the step is done.
      equip(zone, guid, quest_id)

      assert eventually(fn -> Enum.at(objectives(character_id, quest_id), 0) >= 1 end, 8_000),
             "the suit credited no step: #{inspect(objectives(character_id, quest_id))}"

      %{bar: bar} = Map.fetch!(@quests, quest_id)

      # The bar and the visuals come from the same aura's effects; neither is required to arrive
      # before the other (`OutfitAuras` refreshes them after the bar).
      suit = await_packets([:server_show_action_bar, :server_entity_visual_update], 30_000)

      assert bar_shown?(payload(suit, :server_show_action_bar), bar),
             "the suit's bar #{bar} was never shown"

      assert outfit_worn?(payload(suit, :server_entity_visual_update)),
             "the suit's outfit #{@outfit_display} was never sent"

      %{suit_spell: suit_spell} = Map.fetch!(@quests, quest_id)
      assert wears?(zone, guid, suit_spell)

      # 2. Six jumpstarts with Static Charges, pressed from the suit's bar.
      index = Enum.find_index(quest_steps(quest_id), &(&1 == jump_o))
      jumps = six_jumpstarts(zone, guid, character_id, quest_id, index)

      assert Enum.at(objectives(character_id, quest_id), 1) == 6,
             "jumpstarts: #{inspect(objectives(character_id, quest_id))}"

      # Each jumpstart plays Static Charge: its cast start reaches the client.
      assert Enum.any?(jumps, fn {op, data} ->
               op == :server_spell_start and spell_start?(data, charge)
             end),
             "no ServerSpellStart of Static Charge #{charge}"

      # Achieved: ready to hand in.
      assert eventually(fn -> state(character_id, quest_id) == 2 end, 5_000),
             "the quest is not achieved: #{inspect(quest(character_id, quest_id))}"

      # The suit comes off by itself with the sixth (the retail recording; GitHub #3059), and the bar with it.
      assert eventually(fn -> not wears?(zone, guid, suit_spell) end, 2_000),
             "the suit is still on"

      # 3. Hand in at the Tradition Troubleshooter for 10 ColdCash.
      [receiver] = creatures_of(zone, @receiver, Map.fetch!(@receiver_at, quest_id), 6.0)
      Instance.entity_interact(zone, guid, receiver.entity.guid)
      Instance.player_moved(zone, guid, Map.fetch!(@receiver_at, quest_id), nil)
      Instance.quest_complete(zone, guid, quest_id, 0, false)

      assert eventually(fn -> state(character_id, quest_id) == 3 end, 5_000),
             "the quest was not handed in: #{inspect(quest(character_id, quest_id))}"

      assert eventually(fn -> cold_cash(character_id) == 10 end, 5_000),
             "the hand-in paid #{cold_cash(character_id)} ColdCash, not 10"

      assert script_errors(zone) == []
    end

    test "Snowblower Stoppage #{quest_id}: dropped with the suit on, the suit comes off" do
      quest_id = unquote(quest_id)
      %{faction: faction, suit_spell: suit_spell} = Map.fetch!(@quests, quest_id)
      character_id = 68_000_000 + System.unique_integer([:positive])
      MemoryStore.reset(character_id)
      on_exit(fn -> MemoryStore.reset(character_id) end)
      take_daily(character_id, quest_id)

      # An empty world will do: the suit is cast on the player, with no stand to take it from.
      zone = start_zone(scripts: nil)

      guid =
        enter(zone, connection(),
          id: character_id,
          character: [level: 10, faction_id: faction, race: 1]
        )

      Instance.cast_spell(zone, guid, %{
        spell4_id: suit_spell,
        target_id: guid,
        user_initiated: false
      })

      cast_id = await_cast_start(suit_spell)
      Instance.client_side_interaction(zone, guid, cast_id, 3)
      Instance.client_side_interaction(zone, guid, cast_id, 1)
      assert eventually(fn -> wears?(zone, guid, suit_spell) end, 5_000), "the suit is not on"
      assert state(character_id, quest_id) == 1

      Instance.quest_abandon(zone, guid, quest_id)

      assert eventually(fn -> not wears?(zone, guid, suit_spell) end, 2_000),
             "the suit is still on"

      refute state(character_id, quest_id) == 1
      assert script_errors(zone) == []
    end
  end

  describe "the suit without its quest" do
    alias BezgelorWorld.Scripts.SnowblowerSuitOff

    test "a dropped, failed or handed-in quest takes either suit off; reaching Achieved alone does not" do
      off = [{:remove_aura, 7, 80_397}, {:remove_aura, 7, 83_529}]

      for quest_id <- [10_034, 10_035] do
        for gone <- [nil, 3, 4, 5],
            do:
              assert(
                SnowblowerSuitOff.on_quest_state_change(%{guid: 7}, quest_id, gone, 1, %{}) == off
              )

        assert SnowblowerSuitOff.on_quest_state_change(%{guid: 7}, quest_id, 2, 1, %{}) == :ok
        assert SnowblowerSuitOff.on_quest_state_change(%{guid: 7}, quest_id, 1, nil, %{}) == :ok
      end
    end

    test "only the sixth jumpstart takes it off" do
      assert SnowblowerSuitOff.on_objective_update(%{guid: 7}, 10_034, 1, 5, %{}) == :ok
      assert SnowblowerSuitOff.on_objective_update(%{guid: 7}, 10_034, 0, 6, %{}) == :ok
      assert [_, _] = SnowblowerSuitOff.on_objective_update(%{guid: 7}, 10_034, 1, 6, %{})
    end
  end

  defp wears?(zone, guid, spell4_id) do
    pid = BezgelorWorld.ProcessLookup.whereis(BezgelorWorld.ZoneRegistry, zone)
    auras = :sys.get_state(pid).player_info[guid][:auras] || %{}
    Enum.any?(Map.values(auras), &(&1.spell4_id == spell4_id))
  end

  # The daily taken and the suit put on, in the quest's city.
  defp suited(quest_id) do
    %{faction: faction, world: world} = Map.fetch!(@quests, quest_id)
    character_id = 68_000_000 + System.unique_integer([:positive])
    MemoryStore.reset(character_id)
    on_exit(fn -> MemoryStore.reset(character_id) end)
    take_daily(character_id, quest_id)

    zone = start_zone(world_id: world, instance_id: 1, load_timeout: @load_timeout)
    guid = come_in(zone, character_id, faction, Map.fetch!(@suit_at, quest_id))
    equip(zone, guid, quest_id)

    assert eventually(fn -> count(character_id, quest_id, 0) == 1 end, 8_000)
    await_packets([:server_show_action_bar], 30_000)
    {zone, guid, character_id}
  end

  defp come_in(zone, character_id, faction, position) do
    guid =
      enter(zone, connection(),
        id: character_id,
        position: position,
        character: [level: 10, faction_id: faction, race: 1]
      )

    collect_packets(200)
    guid
  end

  test "a press with two Snowblowers in reach counts the one that is left when the nearer one is used" do
    {zone, guid, character_id} = suited(10_034)
    # From the spot under a hanging machine, the one on the ground is the nearer.
    {hanging, spot} = Enum.at(SnowblowerSpots.hanging(@illium), 3)
    {ground, _} = hd(SnowblowerSpots.on_the_ground(@illium))
    assert SnowblowerSpots.distance(spot, ground) < SnowblowerSpots.distance(spot, hanging)
    assert SnowblowerSpots.distance(spot, hanging) <= 25.0
    [near, far] = for at <- [ground, hanging], do: snowblower_at(zone, at)

    press(zone, guid, spot, 10_034, 100)

    assert eventually(fn -> count(character_id, 10_034, 1) == 1 end, @credit_ms),
           "the first press counted nothing"

    assert eventually(fn -> hidden?(zone, guid, near) end, 5_000), "the nearer one was not used"
    refute hidden?(zone, guid, far), "the first press used the farther one"

    press(zone, guid, spot, 10_034, 110)

    assert eventually(fn -> count(character_id, 10_034, 1) == 2 end, @credit_ms),
           "the second press was lost on the used Snowblower: #{inspect(objectives(character_id, 10_034))}"

    assert eventually(fn -> hidden?(zone, guid, far) end, 5_000), "the farther one was not used"
    assert script_errors(zone) == []
  end

  # What stopped the quest at 2 of 6 in Thayd: a used Snowblower counts nothing more until its 30 s are
  # over, whether the player waits or comes back in.
  test "a used Snowblower is gone and counts again after 30 seconds, for a player who came back in too" do
    {zone, guid, character_id} = suited(10_035)
    {place, spot} = Enum.at(SnowblowerSpots.on_the_ground(@thayd), 1)
    unit = snowblower_at(zone, place)

    press(zone, guid, spot, 10_035, 100)
    assert eventually(fn -> count(character_id, 10_035, 1) == 1 end, @credit_ms)
    used_at = System.monotonic_time(:millisecond)
    assert eventually(fn -> hidden?(zone, guid, unit) end, 5_000), "the used one stays in view"

    press(zone, guid, spot, 10_035, 110)
    collect_packets(1_500)
    assert count(character_id, 10_035, 1) == 1, "the used one counted again at once"

    # Out and in again. The suit is off then, so Static Charge is pressed on the quest tracker, which
    # refuses it (CastResult 0x11) while no unused Snowblower is in reach.
    Instance.leave(zone, guid)
    guid = come_in(zone, character_id, @exile, spot)
    assert count(character_id, 10_035, 1) == 1, "the progress was lost"
    tracker_press(zone, guid, 120)
    assert Enum.any?(collect_packets(1_500), &refused?/1), "the press was not refused"
    assert count(character_id, 10_035, 1) == 1, "the used one counted again after coming back in"
    assert System.monotonic_time(:millisecond) - used_at < @reuse_ms, "too slow to tell"

    Process.sleep(max(used_at + @reuse_ms + 1_000 - System.monotonic_time(:millisecond), 0))
    refute hidden?(zone, guid, unit)
    tracker_press(zone, guid, 130)

    assert eventually(fn -> count(character_id, 10_035, 1) == 2 end, @credit_ms),
           "the Snowblower did not count again after its 30 s"

    assert script_errors(zone) == []
  end

  defp tracker_press(zone, guid, cast_id) do
    Instance.cast_objective_ability(zone, guid, %{
      spell4_id: @quests[10_035].charge,
      target_id: 0,
      client_cast_id: cast_id
    })

    _ = Instance.info(zone)
  end

  # ServerSpellCastResult: the client's cast id (32 bits), the Spell4 id (18), the CastResult (9).
  defp refused?({:server_spell_cast_result, data}) do
    {:ok, _cast, r} = PacketReader.read_uint32(PacketReader.new(data))
    {:ok, spell, r} = PacketReader.read_bits(r, 18)
    {:ok, result, _} = PacketReader.read_bits(r, 9)
    {spell, result} == {@quests[10_035].charge, 0x11}
  end

  defp refused?(_), do: false

  defp payload(packets, opcode),
    do: Enum.find_value(packets, fn {op, data} -> op == opcode && data end)

  # The quest's steps in order, so a test can find the jumpstart step's index.
  defp quest_steps(quest_id) do
    %{equip: equip, jumpstart: jumpstart} = Map.fetch!(@quests, quest_id)
    [equip, jumpstart, 0]
  end

  # ServerShowActionBar: 4 bits of ShortcutSet, 14 of the ActionBarShortcutSet, then the unit.
  defp bar_shown?(data, bar) do
    {:ok, _set, r} = PacketReader.read_bits(PacketReader.new(data), 4)
    {:ok, set_id, _} = PacketReader.read_bits(r, 14)
    set_id == bar
  end

  # ServerEntityVisualUpdate: the player wears outfit 9286's head visual (slot 3, display 3038).
  defp outfit_worn?(data) do
    {:ok, _unit, r} = PacketReader.read_uint32(PacketReader.new(data))

    r =
      Enum.reduce([5, 2, 18, 17, 15], r, fn n, r ->
        {:ok, _, r} = PacketReader.read_bits(r, n)
        r
      end)

    {:ok, _, r} = PacketReader.read_uint32(r)
    {:ok, _, r} = PacketReader.read_bits(r, 1)
    {:ok, count, r} = PacketReader.read_uint32(r)

    {visuals, _} =
      Enum.map_reduce(List.duplicate(nil, count), r, fn _, r ->
        {:ok, slot, r} = PacketReader.read_bits(r, 7)
        {:ok, display, r} = PacketReader.read_bits(r, 15)
        {:ok, colour, r} = PacketReader.read_bits(r, 14)
        {:ok, _dye, r} = PacketReader.read_uint32(r)
        {{slot, display, colour}, r}
      end)

    Enum.any?(visuals, fn {slot, display, _} ->
      slot == @outfit_slot and display == @outfit_display
    end)
  end

  defp spell_start?(data, spell) do
    {:ok, _cast, r} = PacketReader.read_uint32(PacketReader.new(data))
    {:ok, spell4_id, _} = PacketReader.read_bits(r, 18)
    spell4_id == spell
  end
end
