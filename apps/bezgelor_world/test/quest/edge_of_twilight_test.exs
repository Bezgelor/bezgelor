defmodule BezgelorWorld.Quest.EdgeOfTwilightTest do
  @moduledoc """
  "Edge of Twilight" (Quest2 8051 of the Exiles and 7661 of the Dominion, Southern Grimvault; GitHub #3883) as recordings
  of the retail quest show it (`BezgelorWorld.Scripts.EdgeOfTwilight`): a Broken Fuselage lies on each Injured Trooper,
  it is shot to pieces, and he gets up, thanks the player and runs off.
  """
  use BezgelorWorld.ScriptCase, async: false

  # The zone can take up to a minute to load on a loaded machine, and the setup counts in the test's time.
  @moduletag timeout: 300_000

  alias BezgelorData.CreatureVisualEffects
  alias BezgelorProtocol.CreatureView
  alias BezgelorWorld.CreatureViewers
  alias BezgelorWorld.Faction
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Spell.Unit

  # Hungry Cinderskin Slitherer, one at each site.
  @chaser 48_398

  # Relentless Strikes, the Warrior's builder (Spell4Base).
  @strike 18_309

  # The VisualEffect that keeps a trooper down (its target's ModelSequence 1211), which he is created with.
  @down [9475]

  @destructible 2
  @health 20_099
  @patience 30_000

  # Both crash sites are in the one zone.
  @exile %{
    quest: 8051,
    faction: 167,
    race: 1,
    wreck: 49_047,
    trooper: 49_053,
    chased: 49_055,
    stand: 5,
    at: {820.0, -956.0, 720.0},
    lines: [444_353, 444_354, 448_188, 448_189, 448_190]
  }
  @dominion %{
    quest: 7661,
    faction: 166,
    race: 3,
    wreck: 48_362,
    trooper: 48_360,
    chased: 48_384,
    stand: 8,
    at: {2690.0, -889.0, 920.0},
    lines: [440_734, 440_735, 498_743, 498_744, 498_745]
  }
  @sides [@exile, @dominion]

  setup do
    zone =
      start_zone(
        world_id: 1061,
        instance_id: 890_000 + System.unique_integer([:positive]),
        # (as on a live server)
        scripts: nil,
        load_timeout: 240_000
      )

    {:ok, zone: zone}
  end

  test "a wreck lies on each trooper: a Destructible the player can attack", %{zone: zone} do
    for side <- @sides do
      wrecks = wrecks(zone, side)
      assert length(wrecks) == side.stand, "#{side.quest}: #{length(wrecks)} wrecks stand"
      troopers = troopers(zone, side)
      assert length(troopers) == side.stand

      for w <- wrecks do
        assert %{entity_type: @destructible, no_loot: true} = w.spawn_def
        assert {w.entity.level, w.entity.health, w.entity.max_health} == {46, @health, @health}

        player = %{type: :player, faction: side.faction, reputation: %{}}
        unit = %{type: :creature, faction: w.entity.faction, creature_id: side.wreck}
        assert Faction.units_hostile?(player, unit)

        assert Enum.count(
                 troopers,
                 &(Context.distance(&1.entity.position, w.entity.position) < 1.5)
               ) == 1
      end

      # He lies there: every client is sent the effect as it is shown him.
      assert CreatureVisualEffects.get(side.trooper) == @down
    end

    assert script_errors(zone) == []
  end

  test "a player's own ability hits a wreck", %{zone: zone} do
    for side <- @sides do
      %{entity: %{guid: wreck, position: {x, y, z}}} = wreck(zone, side)
      c = join(zone, side, 0)
      Instance.player_moved(zone, c.guid, {x, y, z + 2.0}, {0.0, 0.0, 0.0})

      # (a hit can be deflected)
      assert eventually(
               fn ->
                 Instance.cast_spell(zone, c.guid, %{
                   spell4_base_id: @strike,
                   target_id: wreck,
                   client_cast_id: 1
                 })

                 Instance.get_creature(zone, wreck).entity.health < @health
               end,
               20_000
             ),
             "#{side.quest}: no hit of an ability takes health from a wreck"
    end
  end

  test "a destroyed wreck counts one for each player who hit it, and is no fight, loot or experience",
       %{zone: zone} do
    for side <- @sides do
      c = join(zone, side, 0)
      other = join(zone, side, 0)
      idle = join(zone, side, 0)
      wreck = wreck(zone, side).entity.guid
      collect_packets(0)

      assert {:ok, :damaged, %{remaining_health: 10_099}} = damage(zone, wreck, c.guid, 10_000)
      # (a player is in combat with whatever has them on its threat list)
      assert %{state: :idle, threat_table: threat} = Instance.get_creature(zone, wreck).ai
      assert threat == %{}
      assert {:ok, :killed, _} = damage(zone, wreck, other.guid, 10_099)

      for p <- [c, other],
          do:
            assert(
              eventually(fn -> objective(p) == 1 end, 5_000),
              "#{side.quest}: #{objective(p)}"
            )

      assert objective(idle) == 0

      sent = for {op, _} <- packets_so_far(zone, c.guid), do: op
      refute :server_experience_gained in sent
      assert drops(zone, wreck) == []
    end

    assert script_errors(zone) == []
  end

  test "a destroyed wreck is taken away at once, and nobody is told that it died", %{zone: zone} do
    for side <- @sides do
      c = join(zone, side, 0)
      wreck = wreck(zone, side).entity.guid
      CreatureViewers.add(wreck, c.client)
      collect_packets(0)
      damage(zone, wreck, c.guid, @health)
      assert eventually(fn -> gone?(zone, wreck) end, 1_000), "#{side.quest}: the wreck lies on"

      # (the client hides a dead one at once, and fades out one that is only removed)
      sent = for {op, <<^wreck::little-32, _::binary>>} <- packets_so_far(zone, c.guid), do: op
      assert :server_entity_destroy in sent
      refute :server_entity_death_state in sent
    end
  end

  test "its trooper gets up, says a line, runs off and is gone; the others lie on", %{zone: zone} do
    for side <- @sides do
      c = join(zone, side, 0)
      wreck = wreck(zone, side)
      trooper = trooper_of(zone, side, wreck)
      guid = trooper.entity.guid
      others = for %{entity: %{guid: g}} <- troopers(zone, side), g != guid, do: g

      CreatureViewers.add(guid, c.client)
      # (as the client takes the effect off him)
      [up] = CreatureView.visual_effects_remove_packet(guid, side.trooper)
      collect_packets(0)

      # A hit alone frees nobody.
      damage(zone, wreck.entity.guid, c.guid, 10_000)
      refute up in packets_so_far(zone, c.guid)
      assert said(zone, guid) == []

      damage(zone, wreck.entity.guid, c.guid, @health)
      assert up in packets_so_far(zone, c.guid), "#{side.quest}: he stays down"
      assert [line] = said(zone, guid)
      assert line in side.lines

      # Off he runs, away from where the wreck lay, and is gone for everybody.
      assert eventually(fn -> away(zone, guid, wreck) > 9.0 end, 6_000),
             "#{side.quest}: #{away(zone, guid, wreck)} m"

      assert eventually(fn -> gone?(zone, guid) end, 6_000)

      for g <- others, do: assert(said(zone, g) == [] and not gone?(zone, g))
    end

    assert script_errors(zone) == []
  end

  test "the wreck and its trooper are back at the same moment, and he lies under it again", %{
    zone: zone
  } do
    for side <- @sides do
      c = join(zone, side, 0)
      wreck = wreck(zone, side)
      trooper = trooper_of(zone, side, wreck)
      guids = [wreck.entity.guid, trooper.entity.guid]
      damage(zone, wreck.entity.guid, c.guid, @health)
      assert eventually(fn -> Enum.all?(guids, &gone?(zone, &1)) end, 10_000)

      [first, second] =
        for g <- guids,
            do: Process.read_timer(state(zone).zone_creatures.creatures[g].respawn_timer)

      assert_in_delta first, second, 1_000

      for g <- guids, do: send(pid(zone), {:respawn_creature, g})
      assert eventually(fn -> not Enum.any?(guids, &gone?(zone, &1)) end, 5_000)
      assert Instance.get_creature(zone, wreck.entity.guid).entity.health == @health
      back = Instance.get_creature(zone, trooper.entity.guid)
      assert Context.distance(back.entity.position, trooper.entity.position) < 0.5

      # And it can be done again.
      damage(zone, wreck.entity.guid, c.guid, @health)
      assert eventually(fn -> objective(c) == 2 end, 5_000)

      assert [_, _] = said(zone, trooper.entity.guid)
    end

    assert script_errors(zone) == []
  end

  test "who has 9 of 18 goes on with them, and who has 17 is done with one", %{zone: zone} do
    for side <- @sides do
      first = wreck(zone, side).entity.guid
      half = join(zone, side, 9)
      damage(zone, first, half.guid, @health)
      assert eventually(fn -> objective(half) == 10 end, 5_000)
      last = join(zone, side, 17)
      damage(zone, wreck(zone, side).entity.guid, last.guid, @health)
      assert eventually(fn -> quest(last).state == 2 end, 5_000)
      assert objective(last) == 18
    end
  end

  test "the kill of the slitherer that hunts Zynell or Fraric counts one", %{zone: zone} do
    for side <- @sides do
      c = join(zone, side, 0)
      [chaser] = creatures_of(zone, @chaser, side.at, 400.0)
      assert {:ok, :killed, _} = damage(zone, chaser.entity.guid, c.guid, 10_000_000)
      assert eventually(fn -> objective(c) == 1 end, 5_000), "#{side.quest}: #{objective(c)}"
    end
  end

  test "Zynell and Fraric cannot be hurt, and no hit takes them off their way", %{zone: zone} do
    for side <- @sides do
      c = join(zone, side, 0)
      [%{entity: %{guid: guid, health: health}}] = creatures_of(zone, side.chased, side.at, 400.0)

      assert {:error, :invulnerable} = damage(zone, guid, c.guid, 10_000_000)
      Instance.creature_enter_combat(zone, guid, c.guid)
      _ = Instance.info(zone)

      chased = Instance.get_creature(zone, guid)
      assert chased.entity.health == health
      refute chased.ai.state in [:combat, :dead]
      # A telegraph of the player's laid over them does not take them.
      refute Unit.attackable?(Unit.from_creature(chased))
      assert objective(c) == 0

      # They go on along the way of the capture.
      Instance.player_moved(zone, c.guid, chased.entity.position, {0.0, 0.0, 0.0})

      assert eventually(fn -> away(zone, guid, chased) > 10.0 end, 15_000),
             "#{side.quest}: #{away(zone, guid, chased)} m"
    end

    assert script_errors(zone) == []
  end

  defp join(zone, side, done) do
    id = 86_000 + 10 * System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    MemoryStore.save_quest(id, %{
      id: side.quest,
      state: 1,
      flags: 2,
      objectives: [done],
      checklist: %{},
      reset: nil
    })

    character = [level: 46, faction_id: side.faction, race: side.race]

    client = connection()

    guid =
      enter(zone, client,
        id: id,
        position: side.at,
        character: character,
        health: 5_000_000
      )

    %{id: id, guid: guid, quest: side.quest, client: client}
  end

  defp quest(c), do: Enum.find(MemoryStore.load(c.id), &(&1.id == c.quest))
  defp objective(c), do: hd(quest(c).objectives)

  defp wrecks(zone, side), do: creatures_of(zone, side.wreck, side.at, 400.0)

  # One that stands, whole.
  defp wreck(zone, side) do
    Enum.find(wrecks(zone, side), &(&1.entity.health == @health)) ||
      flunk("#{side.quest}: no Broken Fuselage (#{side.wreck}) stands")
  end

  defp troopers(zone, side), do: creatures_of(zone, side.trooper, side.at, 400.0)

  defp trooper_of(zone, side, wreck),
    do:
      Enum.min_by(
        troopers(zone, side),
        &Context.distance(&1.entity.position, wreck.entity.position)
      )

  # The lines he has said.
  defp said(zone, guid), do: for({_, {:say, ^guid, {:line, line}}} <- actions(zone), do: line)

  defp away(zone, guid, wreck),
    do: Context.distance(Instance.get_creature(zone, guid).entity.position, wreck.entity.position)

  defp gone?(zone, guid), do: Map.get(Instance.get_creature(zone, guid), :despawned, false)

  # What lies on the ground from it (`Zone.Loot`).
  defp drops(zone, wreck),
    do:
      for(
        {_, %{owner: ^wreck, drop: drop}} <- (Map.get(state(zone), :loot) || %{drops: %{}}).drops,
        do: drop
      )

  defp state(zone), do: :sys.get_state(pid(zone), @patience)
  defp pid({world, instance}), do: GenServer.whereis(Instance.via_tuple(world, instance))
end
