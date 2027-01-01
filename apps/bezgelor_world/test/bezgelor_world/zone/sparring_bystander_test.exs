defmodule BezgelorWorld.Zone.SparringBystanderTest do
  @moduledoc """
  What the staged fights (`Zone.Sparring`, off in the test configuration, GitHub #1364, player report 195) do to the players round them,
  in the Northern Wilds: the yetis attack the Crash Survivors, who cower as the captures show them; nobody loses health
  or dies; who only watches gets no experience, loot or quest credit; who stands more than 40 m away is sent nothing;
  a yeti lets a player come near, as its faction is neutral to both sides, and fights the one who hits it. In
  Whitevale's prison riot an inmate, whose faction is hostile to the Dominion, turns on a Dominion player who comes near.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorCore.AI
  alias BezgelorWorld.{CreatureViewers, Test.SpellPacketDecode}
  alias BezgelorWorld.Zone.{Creatures, Sparring}

  @moduletag timeout: 300_000

  @world 426
  @yeti 51_126
  @survivors [11_172, 11_173]
  @health 10_000

  # What a player who did something is sent.
  @earnings [
    :server_experience_gained,
    :server_loot_notify,
    :server_item_add,
    :server_quest_objective_update
  ]

  setup context do
    Application.put_env(:bezgelor_world, :sparring, Map.get(context, :sparring, true))
    on_exit(fn -> Application.put_env(:bezgelor_world, :sparring, false) end)

    zone =
      start_zone(
        world_id: Map.get(context, :world, @world),
        instance_id: 995_000 + System.unique_integer([:positive]),
        load_timeout: 60_000
      )

    {:ok, zone: zone}
  end

  defp units({world, instance}),
    do: :sys.get_state(Instance.via_tuple(world, instance), 30_000).zone_creatures

  defp unit(zone, guid), do: Map.fetch!(units(zone).creatures, guid)

  # The yetis with the survivors they were placed against.
  defp pairs(zone) do
    all = units(zone)

    for c <- Creatures.list(all),
        c.entity.creature_id == @yeti,
        partner = Map.get(c, :spar_partner),
        do: {c, Map.fetch!(all.creatures, partner)}
  end

  # A player `up` m straight above `unit`: out of everybody's reach, for a creature notices a player 15 m away at most.
  defp enter_above(zone, conn, unit, up, id, level \\ 3) do
    {x, y, z} = unit.entity.position

    enter(zone, conn,
      id: id,
      position: {x, y + up, z},
      health: @health,
      character: [faction_id: 166, level: level]
    )
  end

  defp see(conn, units), do: for(c <- units, do: CreatureViewers.add(c.entity.guid, conn))

  # The casts of `units` among the packets, as `{caster, target}`.
  defp starts(packets, units) do
    ids = for c <- units, do: c.entity.guid

    for {:server_spell_start, data} <- packets,
        %{caster_id: caster, primary_target_id: target} = SpellPacketDecode.start(data),
        caster in ids,
        do: {caster, target}
  end

  defp health(zone, player), do: Instance.get_entity(zone, player) |> elem(1) |> Map.get(:health)

  defp bar(zone, player) do
    {:ok, entity} = Instance.get_entity(zone, player)
    {entity.health, entity.max_health}
  end

  # A player's bar is the zone's own (`Zone.Instance`, when it takes a player in): full health from the character's
  # properties, which supersedes the health `enter/3` was given. That is the bar a fight must leave
  # untouched, and what a hit must take health from.
  defp full_bar(zone, player) do
    {health, max_health} = bar = bar(zone, player)
    assert health > 0, "#{inspect(player)} entered with #{health} health"
    assert health == max_health, "#{inspect(player)} entered at #{health}/#{max_health}"
    bar
  end

  @tag sparring: false
  test "off, nobody is staged", %{zone: zone} do
    refute Enum.any?(Creatures.list(units(zone)), &Map.has_key?(&1, :spar_partner))
  end

  test "the yetis attack, the survivors cower, and who watches gains and loses nothing", ctx do
    %{zone: zone} = ctx
    pairs = pairs(zone)
    assert length(pairs) >= 20
    {yeti, survivor} = hd(pairs)
    assert survivor.entity.creature_id in @survivors
    assert Sparring.cowers?(survivor.entity.creature_id)
    refute Sparring.cowers?(@yeti)

    conn = connection()
    see(conn, [yeti, survivor])
    watcher = enter_above(zone, conn, yeti, 30.0, 9_301)
    watcher_bar = full_bar(zone, watcher)

    # (what the entry itself sends)
    _ = collect_packets_for(1_000)
    packets = collect_packets_for(16_000)
    starts = starts(packets, [yeti, survivor])

    # A swing every 3 to 5 s, each the yeti's at the survivor.
    assert length(starts) in 2..6
    assert Enum.uniq(starts) == [{yeti.entity.guid, survivor.entity.guid}]

    for {opcode, _data} <- packets,
        do: refute(opcode in @earnings, "a bystander was sent #{opcode}")

    assert bar(zone, watcher) == watcher_bar

    # None of the pairs dies out: all at full health, nobody in a fight.
    for {y, s} <- pairs, c <- [unit(zone, y.entity.guid), unit(zone, s.entity.guid)] do
      assert c.entity.health == c.entity.max_health
      assert c.ai.state == :idle
      refute AI.dead?(c.ai)
    end

    assert script_errors(zone) == []
  end

  test "a player more than 40 m away is sent none of it", %{zone: zone} do
    {yeti, survivor} = hd(pairs(zone))
    near = connection()
    see(near, [yeti, survivor])
    enter_above(zone, near, yeti, 30.0, 9_302)

    test = self()

    # (its packets under another name, to tell the two apart)
    far =
      spawn_link(fn ->
        loop = fn loop ->
          receive do
            {:"$gen_cast", {:send_packet, opcode, data}} -> send(test, {:far, {opcode, data}})
            _ -> :ok
          end

          loop.(loop)
        end

        loop.(loop)
      end)

    see(far, [yeti, survivor])
    enter_above(zone, far, yeti, 45.0, 9_303)

    assert starts(collect_packets_for(10_000), [yeti, survivor]) != []
    assert starts(far_packets(), [yeti, survivor]) == []
  end

  defp far_packets do
    receive do
      {:far, packet} -> [packet | far_packets()]
    after
      0 -> []
    end
  end

  test "a yeti lets a player come near and goes on with its survivor; killed, it leaves the survivor out of it", ctx do
    %{zone: zone} = ctx
    {yeti, survivor} = hd(pairs(zone))
    {yeti_id, survivor_id} = {yeti.entity.guid, survivor.entity.guid}
    conn = connection()
    see(conn, [yeti, survivor])

    player = enter_above(zone, conn, yeti, 30.0, 9_304)
    player_bar = full_bar(zone, player)

    # Faction 1208 is neutral to both sides (Faction2Relationship 2362: level 5 towards 165, the parent of 166 and 167).
    for side <- [166, 167], do: refute(BezgelorWorld.Faction.disposition(1208, side) == :hostile)

    {x, y, z} = yeti.entity.position
    Instance.player_moved(zone, player, {x + 2.0, y, z}, {0.0, 0.0, 0.0})
    _ = collect_packets_for(500)
    near = collect_packets_for(12_000)

    assert Enum.uniq(starts(near, [yeti, survivor])) == [{yeti_id, survivor_id}]
    assert unit(zone, yeti_id).ai.state == :idle
    assert bar(zone, player) == player_bar

    damage(zone, yeti_id, player, 1_000_000)
    assert eventually(fn -> AI.dead?(unit(zone, yeti_id).ai) end, 5_000)

    left = unit(zone, survivor_id)
    assert left.ai.state == :idle
    assert left.entity.health == left.entity.max_health
    assert script_errors(zone) == []
  end

  # Whitevale's prison riot: the inmate of captured spawn 6288 and the guard of 1876 it squares off with (a second guard,
  # 1850, stands nearer and looks past it).
  @inmate 37_545
  @guard 22_602
  @inmate_spawn {1211.384, -945.0089, 169.6415}
  @guard_spawn {1207.755, -944.0055, 169.808}

  @tag world: 51
  test "in Whitevale both sides swing, and an inmate turns on a Dominion player who comes near", ctx do
    %{zone: zone} = ctx
    inmate = placed_at(zone, @inmate, @inmate_spawn)
    guard = placed_at(zone, @guard, @guard_spawn)
    {inmate_id, guard_id} = {inmate.entity.guid, guard.entity.guid}
    assert {inmate[:spar_partner], guard[:spar_partner]} == {guard_id, inmate_id}

    conn = connection()
    see(conn, [inmate, guard])
    # (of about the inmate's level, 24, to live through its fight)
    player = enter_above(zone, conn, inmate, 30.0, 9_309, 26)
    {health, _max} = full_bar(zone, player)

    # Each strikes the other, and nobody is hurt or in a fight.
    packets = watcher_packets(20_000, &(length(Enum.uniq(starts(&1, [inmate, guard]))) == 2))
    assert Enum.sort(Enum.uniq(starts(packets, [inmate, guard]))) == Enum.sort([{inmate_id, guard_id}, {guard_id, inmate_id}])

    for id <- [inmate_id, guard_id], c = unit(zone, id) do
      assert c.ai.state == :idle
      assert c.entity.health == c.entity.max_health
    end

    assert bar(zone, player) == {health, health}

    # The inmate leaves its show for the player; the guard, a friend, stays out of it.
    {x, y, z} = inmate.entity.position
    Instance.player_moved(zone, player, {x + 2.0, y, z}, {0.0, 0.0, 0.0})
    assert eventually(fn -> unit(zone, inmate_id).ai.state == :combat end, 10_000), "the inmate ignores the player"
    assert Map.keys(unit(zone, inmate_id).ai.threat_table) == [player]
    assert eventually(fn -> health(zone, player) < health end, 20_000), "it never hit the player"
    refute Map.has_key?(unit(zone, guard_id).ai.threat_table, player)

    # The guard goes on striking at the inmate while that fights the player, for show (#4935), until it is dead.
    # (An inmate that killed the player would go back to its show, so the player gets a bar that outlasts the test.)
    :ok = Instance.update_entity(zone, player, &%{&1 | health: 1_000_000, max_health: 1_000_000})
    _ = collect_packets_for(500)
    packets = watcher_packets(20_000, &(starts(&1, [guard]) != []))
    assert Enum.uniq(starts(packets, [guard])) == [{guard_id, inmate_id}], "the guard stands by as the inmate fights a player"
    fighting = unit(zone, inmate_id)
    assert fighting.ai.state == :combat
    assert Map.keys(fighting.ai.threat_table) == [player]
    assert fighting.entity.health == fighting.entity.max_health
    damage(zone, inmate_id, player, 1_000_000)
    assert eventually(fn -> AI.dead?(unit(zone, inmate_id).ai) end, 5_000)
    _ = collect_packets_for(500)
    assert starts(collect_packets_for(7_000), [guard]) == [], "the guard strikes at a dead inmate"
    assert script_errors(zone) == []
  end

  # The Landing Site's pair this test works on: the Yeti Snowstalker of captured spawn 680 and the Crash
  # Survivor of captured spawn 57, found by the places the spawn data puts them, not by a partner mark (a
  # zone loaded with sparring off has none).
  @yeti_spawn {4182.169, -706.8011, -5322.503}
  @survivor_spawn {4185.588, -706.4119, -5319.849}
  # The factions the captures give those two spawns (1208 for the yeti, 219 Friendly To All for the survivor).
  @yeti_faction 1208
  @survivor_faction 219
  # How far from the place the spawn data names a unit may stand and still be that spawn (the data keeps
  # the capture's decimals; the capture is not exact).
  @capture_precision 0.05

  test "a hit on a staged yeti starts the fighter's own fight, and the bout comes back once it leaves",
       %{zone: zone} do
    {yeti, survivor} = staged_pair(zone)
    yeti_guid = yeti.entity.guid
    survivor_guid = survivor.entity.guid

    watcher_conn = connection()
    see(watcher_conn, [yeti, survivor])
    watcher = enter_above(zone, watcher_conn, yeti, 30.0, 9_305)
    watcher_bar = full_bar(zone, watcher)
    refute in_combat?(zone, watcher), "the watcher entered the zone in combat"

    fighter_conn = tagged_connection(:fighter)
    see(fighter_conn, [yeti, survivor])
    fighter = enter_above(zone, fighter_conn, yeti, 30.0, 9_306)
    {fighter_health, _fighter_max} = full_bar(zone, fighter)

    # Before any hit, what the watcher sees is the staged bout: the yeti's swing at its own survivor, and
    # only that (the survivor cowers and never swings).
    before = watcher_packets(16_000, &(starts(&1, [yeti, survivor]) != []))

    assert Enum.uniq(starts(before, [yeti, survivor])) == [{yeti_guid, survivor_guid}],
           "the pair's staged swing before the hit: #{inspect(starts(before, [yeti, survivor]))}"

    # The fighter comes down on the yeti and hits it once, for a point.
    {x, y, z} = placement(yeti)
    Instance.player_moved(zone, fighter, {x + 2.0, y, z}, {0.0, 0.0, 0.0})
    assert {:ok, :damaged, _} = damage(zone, yeti_guid, fighter, 1)

    assert eventually(fn -> unit(zone, yeti_guid).ai.state == :combat end, 10_000),
           "the yeti is not in combat with the player who hit it"

    assert eventually(
             fn -> Map.keys(unit(zone, yeti_guid).ai.threat_table) == [fighter] end,
             10_000
           ),
           "the yeti holds threat against #{inspect(Map.keys(unit(zone, yeti_guid).ai.threat_table))}"

    assert eventually(fn -> health(zone, fighter) < fighter_health end, 20_000),
           "the yeti never hit the player back"

    assert health(zone, fighter) > 0, "the yeti killed the player"

    # The fight is the fighter's: the watcher and the survivor are left out of it.
    assert bar(zone, watcher) == watcher_bar, "the watcher's bar changed"
    refute in_combat?(zone, watcher), "the watcher was dragged into the fight"

    left = unit(zone, survivor_guid)
    assert left.ai.state == :idle
    assert left.entity.health == left.entity.max_health

    for {opcode, _data} <- before ++ collect_packets_for(500),
        do: refute(opcode in @earnings, "the watcher was sent #{opcode}")

    # The fighter leaves by the ordinary zone path: the yeti gives the fight up, and spars again with the
    # survivor it was placed against.
    assert {:ok, _left} = Instance.leave(zone, fighter)
    assert Instance.get_entity(zone, fighter) == :error

    assert eventually(fn -> unit(zone, yeti_guid).ai.state == :idle end, 30_000),
           "the yeti never went idle after the fighter left"

    assert eventually(fn -> unit(zone, yeti_guid).ai.threat_table == %{} end, 10_000),
           "the yeti still holds threat after the fighter left"

    refute AI.dead?(unit(zone, yeti_guid).ai), "the yeti died"

    after_leave =
      watcher_packets(20_000, &({yeti_guid, survivor_guid} in starts(&1, [yeti, survivor])))

    assert {yeti_guid, survivor_guid} in starts(after_leave, [yeti, survivor]),
           "the bout did not come back: #{inspect(starts(after_leave, [yeti, survivor]))}"

    again = unit(zone, yeti_guid)
    assert Map.get(again, :spar_partner) == survivor_guid
    assert Map.get(again, :spar_stance, false), "the yeti's weapons are not out again"
    assert script_errors(zone) == []
  end

  @tag sparring: false
  test "off, a hit is the only fight the yeti gets, and no bout comes back", %{zone: zone} do
    yeti = placed_at(zone, @yeti, @yeti_spawn)
    survivor = placed_at(zone, @survivors, @survivor_spawn)
    yeti_guid = yeti.entity.guid
    survivor_guid = survivor.entity.guid

    # Nothing is staged in this zone, and the two units are the captured ones: no partner mark, no faction of
    # the test's own.
    refute Enum.any?(Creatures.list(units(zone)), &Map.has_key?(&1, :spar_partner)),
           "a fighter was staged with the feature off"

    refute Map.has_key?(yeti, :spar_partner)
    assert yeti.entity.faction == @yeti_faction
    assert survivor.entity.creature_id in @survivors
    assert survivor.entity.faction == @survivor_faction
    assert survivor.ai.state == :idle

    watcher_conn = connection()
    see(watcher_conn, [yeti, survivor])
    watcher = enter_above(zone, watcher_conn, yeti, 30.0, 9_307)
    watcher_bar = full_bar(zone, watcher)
    refute in_combat?(zone, watcher), "the watcher entered the zone in combat"

    fighter_conn = tagged_connection(:fighter)
    see(fighter_conn, [yeti, survivor])
    fighter = enter_above(zone, fighter_conn, yeti, 30.0, 9_308)
    {fighter_health, _fighter_max} = full_bar(zone, fighter)

    # Out of reach of both players, the pair does not swing at all.
    quiet = watcher_packets(10_000, fn _ -> false end)

    assert starts(quiet, [yeti, survivor]) == [],
           "a staged swing with the feature off: #{inspect(starts(quiet, [yeti, survivor]))}"

    refute Map.get(unit(zone, yeti_guid), :spar_stance, false)

    {x, y, z} = placement(yeti)
    Instance.player_moved(zone, fighter, {x + 2.0, y, z}, {0.0, 0.0, 0.0})
    assert {:ok, :damaged, _} = damage(zone, yeti_guid, fighter, 1)

    assert eventually(fn -> unit(zone, yeti_guid).ai.state == :combat end, 10_000),
           "the yeti is not in combat with the player who hit it"

    assert eventually(
             fn -> Map.keys(unit(zone, yeti_guid).ai.threat_table) == [fighter] end,
             10_000
           ),
           "the yeti holds threat against #{inspect(Map.keys(unit(zone, yeti_guid).ai.threat_table))}"

    assert eventually(fn -> health(zone, fighter) < fighter_health end, 20_000),
           "the yeti never hit the player back"

    assert health(zone, fighter) > 0, "the yeti killed the player"

    assert bar(zone, watcher) == watcher_bar, "the watcher's bar changed"
    refute in_combat?(zone, watcher), "the watcher was dragged into the fight"

    left = unit(zone, survivor_guid)
    assert left.ai.state == :idle
    assert left.entity.health == left.entity.max_health

    for {opcode, _data} <- quiet ++ collect_packets_for(500),
        do: refute(opcode in @earnings, "the watcher was sent #{opcode}")

    assert {:ok, _left} = Instance.leave(zone, fighter)
    assert Instance.get_entity(zone, fighter) == :error

    assert eventually(fn -> unit(zone, yeti_guid).ai.state == :idle end, 30_000),
           "the yeti never went idle after the fighter left"

    assert eventually(fn -> unit(zone, yeti_guid).ai.threat_table == %{} end, 10_000),
           "the yeti still holds threat after the fighter left"

    # Nothing staged comes back: no swing of the yeti's at the survivor, no fighter mark.
    after_leave = collect_packets_for(10_000)

    refute Enum.any?(starts(after_leave, [yeti, survivor]), &(elem(&1, 1) == survivor_guid)),
           "a staged swing came back with the feature off: #{inspect(starts(after_leave, [yeti, survivor]))}"

    refute Map.has_key?(unit(zone, yeti_guid), :spar_partner)
    refute Map.get(unit(zone, yeti_guid), :spar_stance, false)
    assert script_errors(zone) == []
  end

  # The Landing Site pair the captured spawns place, with the pairing `Zone.Sparring.mark/1` made of it: each
  # the other's, the survivor a cowering Crash Survivor standing idle.
  defp staged_pair(zone) do
    yeti = placed_at(zone, @yeti, @yeti_spawn)
    survivor = placed_at(zone, @survivors, @survivor_spawn)

    assert yeti.entity.faction == @yeti_faction
    assert survivor.entity.faction == @survivor_faction
    assert survivor.ai.state == :idle
    assert Sparring.cowers?(survivor.entity.creature_id)

    assert Map.get(yeti, :spar_partner) == survivor.entity.guid,
           "the yeti's partner is #{inspect(Map.get(yeti, :spar_partner))}"

    assert Map.get(survivor, :spar_partner) == yeti.entity.guid,
           "the survivor's partner is #{inspect(Map.get(survivor, :spar_partner))}"

    {yeti, survivor}
  end

  # The one creature of `creature_ids` the spawn data places at `place` (within @capture_precision): the
  # captured unit, not another one of its kind.
  defp placed_at(zone, creature_ids, place) do
    ids = List.wrap(creature_ids)

    found =
      for c <- Creatures.list(units(zone)),
          c.entity.creature_id in ids,
          near?(placement(c), place),
          do: c

    assert length(found) == 1,
           "#{inspect(ids)} at #{inspect(place)}: #{length(found)} of them placed"

    hd(found)
  end

  defp placement(c), do: Map.get(c, :spawn_position) || c.entity.position

  defp near?({x1, y1, z1}, {x2, y2, z2}),
    do: Enum.max([abs(x1 - x2), abs(y1 - y2), abs(z1 - z2)]) <= @capture_precision

  # A second player's connection, its packets forwarded as `{tag, {opcode, data}}`: `connection/0` forwards
  # every player's as `{:sent, ...}`, and the watcher's must stay apart from the fighter's.
  defp tagged_connection(tag) do
    test = self()
    spawn_link(fn -> forward_packets(tag, test) end)
  end

  defp forward_packets(tag, test) do
    receive do
      {:"$gen_cast", {:send_packet, opcode, data}} -> send(test, {tag, {opcode, data}})
      _ -> :ok
    end

    forward_packets(tag, test)
  end

  # The watcher's packets (`connection/0`) within `timeout` ms, or until `done?` holds of them: the wait is
  # bounded by the deadline, and each packet is the client's parser's to accept (`collect_packets_for/1`).
  defp watcher_packets(timeout, done?) do
    deadline = System.monotonic_time(:millisecond) + timeout
    watcher_packets(done?, deadline, [])
  end

  defp watcher_packets(done?, deadline, acc) do
    acc = acc ++ collect_packets_for(500)

    if done?.(acc) or System.monotonic_time(:millisecond) >= deadline,
      do: acc,
      else: watcher_packets(done?, deadline, acc)
  end

  # Is player `player` in the zone's combat set (`Zone.Instance`, from its creatures' threat lists)?
  defp in_combat?(zone, player) do
    {world, instance} = zone
    state = :sys.get_state(Instance.via_tuple(world, instance), 30_000)
    MapSet.member?(state.players_in_combat, player)
  end
end
