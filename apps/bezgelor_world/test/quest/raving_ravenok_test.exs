defmodule BezgelorWorld.Quest.RavingRavenokTest do
  @moduledoc """
  "Raving Ravenok" (Quest2 6597, Ellevar; GitHub #2260): "Catch Escaped Ravenok using Splorg Bait at
  Mistymurk Shore and return them to Dio at Mistymurk Camp" (QuestObjective 12876) was done by killing
  five of them, as nothing gave the player the bait.

  The client tables have the step: Spell4 36683 "Throw Splorg Bait - Q6597 Obj0" (1 s, 30 m, cast group
  TargetGroup 4305 = the Escaped Ravenok 33483), its cast prerequisite 12422 (fewer than 5 stacks of
  Spell4 37625 "Slowed - Q6597", "You're slowed by the trailing Ravenok!") and WorldLocation2 25807, the
  place in the camp the objective's text names. `BezgelorWorld.Scripts.RavingRavenok` runs it.

  The shore is not quiet: hostile slimers and snoglugs walk about there (#1291) and notice a player at 12 m, and the
  client's own condition for the bait (Spell4Conditions 14) refuses it in combat. `setup` holds these two kinds at
  their places so that the other tests are about the catch alone; "in a fight the bait is refused" is about the fight.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Quest.{Abilities, MemoryStore, QuestLog, ZoneAbilities}
  alias BezgelorWorld.Scripts.RavingRavenok
  alias BezgelorWorld.Spell.{Auras, Caster}

  @quest 6597
  @catch_step 12_876
  @bait_spell 36_683
  @slowed 37_625
  @ravenok 33_483
  # The hostile neighbors that walk about on the shore: Murkshore Snoglug and Mistymurk Slimer.
  @snoglug 46_054
  @slimer 61_511
  # CastResult: the caster's cast prerequisite (12422) is not met; the server asks it after the cooldown (0x0F).
  @prerequisite_caster 0x97
  # CastResult: the caster is in combat, which the bait's own condition (Spell4Conditions) does not allow.
  @in_combat 0x3B
  # The bait's 4 s cooldown starts when its 1 s cast goes off, inside `throw_bait/3`.
  @cooldown_ms 4_200
  @dominion 166
  # WorldLocation2 25805 "Mistymurk Shore" (110 m) and 25807 in the camp; no Escaped Ravenok spawns
  # within 80 m of the camp.
  @shore {-2501.0, -797.0, -3079.1}
  @camp {-2477.0, -763.8, -2944.1}

  setup do
    id = 76_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    MemoryStore.save_quest(id, log_row([0, 0]))

    zone =
      start_zone(
        world_id: 22,
        instance_id: 866_000 + System.unique_integer([:positive]),
        scripts: [
          {:map, :all, RavingRavenok, nil},
          {:spell, [@bait_spell], RavingRavenok.Bait, nil}
        ]
      )

    # The hostile neighbors stay at their places here (see the moduledoc).
    later = System.monotonic_time(:millisecond) + 600_000

    for walker <- walkers(zone),
        do: Instance.update_creature(zone, walker.entity.guid, &Map.put(&1, :wander_at, later))

    guid =
      enter(zone, connection(),
        id: id,
        position: @shore,
        character: [level: 9, faction_id: @dominion, race: 5]
      )

    {:ok, id: id, zone: zone, guid: guid}
  end

  test "Throw Splorg Bait is the catch's ability on the tracker while it is open" do
    assert ZoneAbilities.spell_for(@catch_step) == @bait_spell
    assert ZoneAbilities.radius(@bait_spell) == 30.0
    assert {@bait_spell, @catch_step} in Abilities.wanted(QuestLog.new([log_row([3, 0])]))
    refute Abilities.allowed?(QuestLog.new([log_row([5, 0])]), @bait_spell)
  end

  test "killing an Escaped Ravenok does not catch it", %{id: id, zone: zone, guid: guid} do
    [ravenok | _] = wild(zone, guid)
    damage(zone, ravenok.entity.guid, guid, 1_000_000)
    assert eventually(fn -> ravenok.entity.guid not in alive(zone) end, 3_000)
    Process.sleep(500)
    assert objectives(id) == [0, 0]
  end

  test "two are caught, trail the player, and count when brought to the camp", %{
    id: id,
    zone: zone,
    guid: guid
  } do
    [a, b | _] = wild(zone, guid)
    throw_bait(zone, guid, a)
    assert caught?(zone, guid, a)
    assert eventually(fn -> slowed(zone, guid) == 1 end, 2_000), "one stack of Slowed"
    assert objectives(id) == [0, 0], "the catch alone counts nothing"

    assert bait_ready?(zone, guid)
    throw_bait(zone, guid, b)
    assert caught?(zone, guid, b)
    assert eventually(fn -> slowed(zone, guid) == 2 end, 2_000), "a stack for each ravenok"

    Process.sleep(3_500)
    Instance.player_moved(zone, guid, @camp, nil)
    assert eventually(fn -> objectives(id) == [2, 0] end, 3_000), inspect(objectives(id))
    assert eventually(fn -> slowed(zone, guid) == 0 end, 2_000)
    assert eventually(fn -> trailing(zone) == [] end, 2_000)

    # The shore's own two are in the player's view again.
    assert hidden(zone, guid) == MapSet.new()
  end

  test "the trailing ravenok follows the player", %{zone: zone, guid: guid} do
    [a | _] = wild(zone, guid)
    throw_bait(zone, guid, a)
    assert caught?(zone, guid, a)

    {x, y, z} = a.entity.position
    to = {x + 20.0, y, z}
    Instance.player_moved(zone, guid, to, nil)

    assert eventually(
             fn ->
               Enum.any?(trailing(zone), &(distance(&1.entity.position, to) < 8.0))
             end,
             12_000
           )
  end

  test "a sixth is not caught while five trail", %{zone: zone, guid: guid} do
    six = zone |> wild(guid) |> Enum.take(6)
    assert length(six) == 6

    {five, [sixth]} = Enum.split(six, 5)

    for ravenok <- five do
      throw_bait(zone, guid, ravenok)
      assert caught?(zone, guid, ravenok)
      assert bait_ready?(zone, guid)
    end

    # Turned away by the five stacks, not by the cooldown.
    collect_packets_for(100)
    throw_bait(zone, guid, sixth)
    assert [@prerequisite_caster] = bait_results(collect_packets_for(200))
    Process.sleep(@cooldown_ms)

    assert length(trailing(zone)) == 5
    assert slowed(zone, guid) == 5
    refute sixth.entity.guid in hidden(zone, guid)

    # The hostile neighbors were held all the while: none has walked, none has a walk due.
    soon = System.monotonic_time(:millisecond) + 300_000
    assert walkers(zone) != []

    assert [] =
             for(
               c <- walkers(zone),
               c.wander_at < soon or distance(c.entity.position, c.spawn_position) > 0.5,
               do: {c.entity.creature_id, c.spawn_position, c.entity.position}
             )
  end

  test "in a fight the bait is refused and nothing is lost; after it the same throw works", %{
    id: id,
    zone: zone,
    guid: guid
  } do
    [a, _b, c | _] = wild(zone, guid)
    throw_bait(zone, guid, a)
    assert caught?(zone, guid, a)
    assert eventually(fn -> slowed(zone, guid) == 1 end, 2_000)
    assert bait_ready?(zone, guid)

    # The slimer beside the third ravenok attacks; the player throws from there.
    slimer =
      zone
      |> creatures_of(@slimer, @shore, 200.0)
      |> Enum.min_by(&distance(&1.entity.position, c.entity.position))

    {x, y, z} = slimer.entity.position
    Instance.player_moved(zone, guid, {x - 3.0, y, z}, nil)
    assert eventually(fn -> fighting?(zone, guid) end, 5_000)

    collect_packets_for(100)
    cast_bait(zone, guid, c)
    assert [@in_combat] = bait_results(collect_packets_for(1_300))
    refute c.entity.guid in hidden(zone, guid)
    assert length(trailing(zone)) == 1
    assert slowed(zone, guid) == 1
    assert objectives(id) == [0, 0]

    damage(zone, slimer.entity.guid, guid, 1_000_000)
    assert eventually(fn -> not fighting?(zone, guid) end, 10_000)
    cast_bait(zone, guid, c)
    assert caught?(zone, guid, c)
    assert eventually(fn -> slowed(zone, guid) == 2 end, 2_000)
    assert length(trailing(zone)) == 2
  end

  test "abandoning the quest lets the trailing ravenok go", %{zone: zone, guid: guid} do
    [a | _] = wild(zone, guid)
    throw_bait(zone, guid, a)
    assert caught?(zone, guid, a)

    Instance.quest_abandon(zone, guid, @quest)
    assert eventually(fn -> trailing(zone) == [] end, 3_000)
    assert eventually(fn -> slowed(zone, guid) == 0 end, 2_000)
    refute a.entity.guid in hidden(zone, guid)
  end

  defp log_row(progress),
    do: %{id: @quest, state: 1, flags: 2, objectives: progress, reset: nil}

  defp objectives(id),
    do: (id |> MemoryStore.dump() |> get_in([:quests, @quest]) || %{})[:objectives]

  # The shore's own Escaped Ravenok the player sees, nearest the shore's middle first.
  defp wild(zone, guid) do
    hidden = hidden(zone, guid)
    copies = MapSet.new(trailing(zone), & &1.entity.guid)

    zone
    |> creatures_of(@ravenok, @shore, 200.0)
    |> Enum.reject(&(&1.entity.guid in hidden or &1.entity.guid in copies))
    |> Enum.sort_by(&distance(&1.entity.position, @shore))
  end

  # The copies that trail a player: units for one player alone.
  defp trailing(zone) do
    for c <- state(zone).zone_creatures.creatures |> Map.values(),
        c.entity.creature_id == @ravenok,
        get_in(c, [:spawn_def, :only_for]) != nil,
        do: c
  end

  defp alive(zone),
    do:
      for(
        c <- creatures_of(zone, @ravenok, @shore, 200.0),
        c.ai.state != :dead,
        do: c.entity.guid
      )

  # The press at a ravenok from 3 m away, and its 1 s cast.
  defp throw_bait(zone, guid, ravenok) do
    {x, y, z} = ravenok.entity.position
    Instance.player_moved(zone, guid, {x - 3.0, y, z}, nil)
    cast_bait(zone, guid, ravenok)
    Process.sleep(1_300)
    _ = Instance.info(zone)
  end

  defp cast_bait(zone, guid, ravenok) do
    Instance.cast_objective_ability(zone, guid, %{
      spell4_id: @bait_spell,
      target_id: ravenok.entity.guid,
      client_cast_id: System.unique_integer([:positive])
    })
  end

  defp fighting?(zone, guid), do: guid in state(zone).players_in_combat

  defp walkers(zone),
    do: Enum.flat_map([@snoglug, @slimer], &creatures_of(zone, &1, @shore, 500.0))

  # The CastResults the player got for the bait.
  defp bait_results(packets) do
    for {:server_spell_cast_result, data} <- packets,
        {:ok, _cast_id, r} = PacketReader.read_uint32(PacketReader.new(data)),
        {:ok, @bait_spell, r} <- [PacketReader.read_bits(r, 18)],
        {:ok, result, _r} = PacketReader.read_bits(r, 9),
        do: result
  end

  # The bait can be thrown again: its cooldown as the zone holds it, which starts late when the zone was late with
  # the press.
  defp bait_ready?(zone, guid) do
    eventually(
      fn ->
        now = System.monotonic_time(:millisecond)
        caster = state(zone).player_info[guid].caster
        not is_map_key(Caster.remaining_cooldowns(caster, now), @bait_spell)
      end,
      6_000
    )
  end

  defp caught?(zone, guid, ravenok),
    do: eventually(fn -> ravenok.entity.guid in hidden(zone, guid) end, 3_000)

  defp hidden(zone, guid),
    do: Map.get(state(zone).player_info[guid], :script_hidden) || MapSet.new()

  defp slowed(zone, guid) do
    (Map.get(state(zone).player_info[guid], :auras) || %{})
    |> Auras.stack_counts()
    |> Map.get(@slowed, 0)
  end

  defp state({world, instance}), do: :sys.get_state(Instance.via_tuple(world, instance))

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) ** 2 + (y1 - y2) ** 2 + (z1 - z2) ** 2)
end
