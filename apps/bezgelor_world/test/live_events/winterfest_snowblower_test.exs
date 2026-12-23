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
  in a real Illium and Thayd, with the live event's units standing where the spawn data puts them.

  Fewer places than jumpstarts: the client marks four places in Illium and two in Thayd for the six
  jumpstarts, so a Snowblower comes back for the player after its spawn's respawn period
  (`QuestLog.used_units`, `Zone.Instance.life_ms/1`); the spawn data gives them 30 s each
  (docs/design/designed-values.md, "Snowblower Stoppage").
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorWorld.TestHelpers, only: [stop_zone: 1]

  # A city's spawns load for longer than a test's 60 s once the respawn periods are waited out.
  @moduletag timeout: 600_000
  @load_timeout 300_000
  # Six jumpstarts with 30 s of reuse take about two periods; the deadline is shorter than the
  # server's 5 minute default for a used unit, so a Snowblower without its own period fails here.
  @jumpstart_deadline_ms 180_000

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.LiveEvents
  alias BezgelorWorld.Quest.{HolidayDailies, MemoryStore, QuestLog}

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

  # One press of the suit bar's Static Charge button at a stalled Snowblower. The press names the
  # bar's SLOT (the client sends the shortcut set it shows), not the ActionBarShortcutSet.
  defp jumpstart(zone, guid, unit, quest_id, cast_id) do
    {x, y, z} = unit.entity.position
    Instance.player_moved(zone, guid, {x + 1.5, y, z}, nil)

    assert :cast ==
             Instance.bar_button(zone, guid, %{
               set: @bar_slot,
               index: 1,
               target: unit.entity.guid,
               position: nil,
               client_cast_id: cast_id
             }),
           "the suit bar's Static Charge button was not shown (bar #{bar_of(quest_id)})"
  end

  defp bar_of(quest_id), do: Map.fetch!(@quests, quest_id).bar

  # The Snowblowers standing in the world, nearest first from the first place the spawn data puts
  # one (the client marks three more in Illium and one more in Thayd).
  defp snowblowers(zone, world) do
    placed = Enum.filter(LiveEvents.spawn_defs(world), &(&1.creature_id == @snowblower))
    [first | _] = placed
    {x, y, z} = first.position |> Enum.map(&(&1 / 1)) |> List.to_tuple()

    units =
      zone
      |> Instance.creatures_in_range({x, y, z}, 2_000.0, true)
      |> Enum.filter(&(&1.entity.creature_id == @snowblower))

    assert length(units) == length(placed),
           "world #{world} places #{length(placed)} Snowblowers and the zone has #{length(units)}"

    assert length(placed) < 6, "the test needs fewer places than jumpstarts to prove the reuse"
    units
  end

  # Six jumpstarts from four places (Illium) or two (Thayd): each Snowblower in turn, and one again
  # once its reuse period has run (the spawn's `respawn_time_ms`, `QuestLog.used_units`). Returns
  # every packet the presses sent.
  defp six_jumpstarts(zone, guid, character_id, quest_id, index, timeout) do
    %{world: world} = Map.fetch!(@quests, quest_id)
    units = snowblowers(zone, world)
    deadline = System.monotonic_time(:millisecond) + timeout
    jumpstart_rounds(zone, guid, character_id, quest_id, units, index, deadline, 100, [])
  end

  defp jumpstart_rounds(zone, guid, character_id, quest_id, units, index, deadline, cast_id, seen) do
    {cast_id, seen} =
      Enum.reduce_while(units, {cast_id, seen}, fn unit, {cast_id, seen} ->
        if count(character_id, quest_id, index) >= 6 do
          {:halt, {cast_id, seen}}
        else
          jumpstart(zone, guid, unit, quest_id, cast_id)
          ps = collect_packets(150)
          {:cont, {cast_id + 10, ps ++ seen}}
        end
      end)

    cond do
      count(character_id, quest_id, index) >= 6 ->
        seen

      System.monotonic_time(:millisecond) > deadline ->
        flunk("six jumpstarts not reached: #{inspect(objectives(character_id, quest_id))}")

      true ->
        Process.sleep(1_000)

        jumpstart_rounds(
          zone,
          guid,
          character_id,
          quest_id,
          units,
          index,
          deadline,
          cast_id,
          seen
        )
    end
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

      zone = start_zone(world_id: world, instance_id: 1, load_timeout: @load_timeout)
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

      # 2. Six jumpstarts with Static Charges, pressed from the suit's bar.
      index = Enum.find_index(quest_steps(quest_id), &(&1 == jump_o))
      jumps = six_jumpstarts(zone, guid, character_id, quest_id, index, @jumpstart_deadline_ms)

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
  end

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
