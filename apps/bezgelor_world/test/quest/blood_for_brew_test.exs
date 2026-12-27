defmodule BezgelorWorld.Quest.BloodForBrewTest do
  @moduledoc """
  GitHub #3642 (player report 3994): the Secret Rock of "Blood for Brew" (7176, Dominion) and "Revenge on the Rocks"
  (7180, Exile) did its step, and no pathway appeared to Merciless Mek's lab (`BezgelorWorld.Scripts.SecretRock`).
  """
  use BezgelorWorld.ScriptCase, async: false

  defmodule Killer do
    @moduledoc false
    use BezgelorWorld.Script

    # The unit (its Creature2 id is the argument) kills whoever comes into the zone.
    @impl true
    def on_load(ctx), do: {[{:spawn, args(ctx), {0.0, 0.0, 0.0}, %{tag: :unit}}], nil}

    @impl true
    def on_add_to_map(%{type: :player, guid: guid}, _ctx), do: [{:timer, {:kill, guid}, 200}]
    def on_add_to_map(_entity, _ctx), do: :ok

    @impl true
    def on_timer({:kill, guid}, _data, ctx),
      do: [{:hurt, guid, 100_000_000, hd(BezgelorWorld.Script.Context.spawned(ctx, :unit))}]
  end

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Quest.{MemoryStore, QuestLog}
  alias BezgelorWorld.Scripts.SecretRock
  alias BezgelorWorld.Zone.{CreatureAbilityRotation, CreatureCombat, VisibilityGates}

  # (the test loads the whole of world 1061)
  @moduletag timeout: 600_000

  @rock 35_186
  @stepstone 35_183
  @mek 34_862
  @upper {1287.9, -919.3, 4266.7}
  @lower {1261.6, -946.5, 4303.3}

  defp start do
    start_zone(
      world_id: 1061,
      instance_id: 873_642_000 + System.unique_integer([:positive]),
      scripts: [
        {:map, :all, SecretRock, nil},
        {:map, :all, SecretRock.Victim, nil},
        {:creature, [@mek], SecretRock.Mek, nil}
      ],
      load_timeout: 240_000
    )
  end

  defp visit(zone, quest, faction, {x, y, z}) do
    id = 73_642_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    MemoryStore.save_quest(id, %{id: quest, state: 1, flags: 2, objectives: [0, 0], reset: nil})

    guid =
      enter(zone, connection(),
        id: id,
        position: {x + 1.0, y, z},
        health: 1_000_000,
        character: [level: 42, faction_id: faction]
      )

    {id, guid}
  end

  defp rock(zone, at) do
    assert [%{entity: %{guid: guid}}] = creatures_of(zone, @rock, at, 1.0)
    guid
  end

  defp slabs(zone), do: creatures_of(zone, @stepstone, @upper, 100.0)

  # How often the 30 s were started (a held timer's action is logged too).
  defp starts(zone), do: length(for {_, {:timer, :pathway, 30_000}} <- actions(zone), do: 1)

  defp objectives(id, quest), do: Enum.find(MemoryStore.load(id), &(&1.id == quest)).objectives

  # The next line spoken in a bubble.
  defp await_line do
    receive do
      {:sent, :server_story_text_unit, data, :ok} ->
        {:ok, text_id, _} = PacketReader.read_uint32(PacketReader.new(data))
        text_id

      {:sent, _opcode, _data, verdict} ->
        assert verdict == :ok
        await_line()
    after
      15_000 -> flunk("no line was spoken")
    end
  end

  test "a used rock brings the pathway, stays usable, and the pathway goes again" do
    zone = start()
    hold_timers(zone, script(zone, "SecretRock").id)

    for {quest, faction} <- [{7176, 166}, {7180, 167}] do
      {id, player} = visit(zone, quest, faction, @upper)
      upper = rock(zone, @upper)
      assert slabs(zone) == []
      before = starts(zone)

      Instance.activate_unit(zone, player, upper)
      assert eventually(fn -> length(slabs(zone)) == 5 end, 8_000), inspect(script_errors(zone))
      assert eventually(fn -> hd(objectives(id, quest)) == 1 end, 3_000)

      assert starts(zone) == before + 1

      for {{x, y, z}, yaw} <- SecretRock.stepstones() do
        assert [%{entity: slab, spawn_def: spawn_def}] =
                 creatures_of(zone, @stepstone, {x, y, z}, 0.1)

        assert elem(slab.rotation, 0) == yaw
        # Without it the client sets the slab down at the foot of the cliff.
        assert spawn_def.keep_height
        # A player who stands on a slab sends positions relative to it.
        assert {:ok, {_, ^y, _}} = Instance.platform_to_world(zone, slab.guid, {0.0, 0.0, 0.0})
      end

      # The rock has nothing left to count, and stays.
      collect_packets(500)
      refute MapSet.member?(Instance.hidden_units(zone, player), upper)

      # The lower one, while the pathway stands: its time starts again, and no second set comes.
      Instance.player_moved(zone, player, @lower, {0.0, 0.0, 0.0})
      collect_packets(200)
      Instance.activate_unit(zone, player, rock(zone, @lower))
      assert eventually(fn -> starts(zone) == before + 2 end, 8_000)
      collect_packets(500)
      assert length(slabs(zone)) == 5

      trigger(zone, "SecretRock", :on_timer, [:pathway, nil])
      assert eventually(fn -> slabs(zone) == [] end, 3_000)

      # The same player at the same rock again.
      Instance.player_moved(zone, player, @upper, {0.0, 0.0, 0.0})
      collect_packets(200)
      Instance.activate_unit(zone, player, upper)
      assert eventually(fn -> length(slabs(zone)) == 5 end, 8_000)
      trigger(zone, "SecretRock", :on_timer, [:pathway, nil])
      assert eventually(fn -> slabs(zone) == [] end, 3_000)
      Instance.leave(zone, player)
    end

    assert script_errors(zone) == []
  end

  test "Mek walks about his lab, and shouts as a fight starts and as he dies" do
    zone = start()
    {id, player} = visit(zone, 7176, 166, {1246.0, -945.3, 4362.0})

    assert [%{entity: %{guid: mek}, ai: ai}] =
             creatures_of(zone, @mek, {1244.0, -945.3, 4369.0}, 12.0)

    assert length(ai.patrol_waypoints) == length(SecretRock.Mek.round())

    assert {:ok, :damaged, _} = damage(zone, mek, player, 10)
    assert await_line() in SecretRock.Mek.lines().fight

    # His fight as it first reaches the player: Bad Weather is up before all else, at a time chance never gives.
    fresh = [:ability_ready, :ability_last_at, :next_attack_at, :casting_until, :move]
    c = zone |> Instance.get_creature(mek) |> Map.drop(fresh)
    {x, y, z} = c.entity.position

    near = %{
      position: {x, y, z + 3.0},
      hit_radius: 1.0,
      faction: 166,
      alive?: true,
      level: 42,
      connection: nil,
      unseen: MapSet.new()
    }

    t = System.monotonic_time(:millisecond)
    {c, _casts} = CreatureCombat.tick(c, %{player => near}, t)
    {low, _high} = CreatureAbilityRotation.timings().first_use_ms
    assert c.ability_ready[55_371] == t + low - 1
    assert Enum.all?(c.ability_ready, fn {id, at} -> id == 55_371 or at >= t + low end)

    assert {:ok, :killed, _} = damage(zone, mek, player, 100_000_000)
    assert await_line() in SecretRock.Mek.lines().death
    # (the rock is optional: the kill alone does the quest)
    assert eventually(fn -> Enum.at(objectives(id, 7176), 1) == 1 end, 3_000)
  end

  test "Mek speaks over a player he killed, and another killer does not" do
    # (34875: a Gargleblast Shooter)
    for {unit, lines} <- [{@mek, [385_668, 385_669]}, {34_875, []}] do
      zone =
        start_zone(scripts: [{:map, :all, Killer, unit}, {:map, :all, SecretRock.Victim, nil}])

      assert [%{entity: %{guid: guid}}] = creatures_of(zone, unit, {0.0, 0.0, 0.0})

      victim =
        enter(zone, connection(),
          position: {5.0, 0.0, 0.0},
          character: [level: 42, faction_id: 166]
        )

      assert_action(zone, {:hurt, ^victim, _, ^guid}, 3_000)
      Process.sleep(300)
      said = for {_, {:say, ^guid, {:line, id}}} <- actions(zone), do: id

      if lines == [],
        do: assert(said == []),
        else: assert(match?([id] when id in [385_668, 385_669], said))

      assert script_errors(zone) == []
    end
  end

  test "Marcel Vinos makes way for his copy at the hand-in, in Fort Dominus" do
    # The giver (34746) and the one who takes 7176 in (41904), 6 m apart (Creature2 prerequisiteIdVisibility 16476, 16469).
    seen = fn quests ->
      quests =
        Map.new(quests, fn {id, state, done} ->
          {id, %{id: id, state: state, flags: 0, objectives: done, reset: nil}}
        end)

      log = struct(QuestLog, quests: quests)
      for id <- [34_746, 41_904], VisibilityGates.shown?(VisibilityGates.gate(id), log), do: id
    end

    before = for id <- [7173, 7174, 7175], do: {id, 3, [1]}

    assert seen.([]) == [34_746]
    assert seen.(before) == [34_746]
    assert seen.([{7176, 1, [1, 0]} | before]) == [34_746]
    assert seen.([{7176, 2, [1, 1]} | before]) == [41_904]
    assert seen.([{7176, 3, [1, 1]} | before]) == [41_904]
  end

  test "the scripts are bound to the world and to Mek" do
    for module <- [SecretRock, SecretRock.Victim],
        do: assert(List.keymember?(BezgelorWorld.Script.Registry.lookup(:map, 1061), module, 0))

    assert List.keymember?(
             BezgelorWorld.Script.Registry.lookup(:creature, @mek),
             SecretRock.Mek,
             0
           )
  end

  test "his lines are texts of the client, and his spells are his own" do
    assert %{death: [385_667], victim: [385_668, 385_669]} = SecretRock.Mek.lines()

    for text <- SecretRock.Mek.lines() |> Map.values() |> List.flatten() do
      assert {:ok, line} = BezgelorData.get_text(text)
      assert byte_size(line) > 0
    end

    # Bad Weather comes first, as in both recordings, and waits as long as a first ability does.
    assert BezgelorData.CreatureAbilities.opens(@mek) == 55_371
    abilities = CreatureAbilityRotation.for_creature(@mek, CreatureCombat.auto_attacks(@mek))
    assert 55_371 in Enum.map(abilities, & &1.spell4_id)
    assert length(abilities) > 1

    for _ <- 1..50 do
      ready =
        abilities
        |> CreatureAbilityRotation.start(0)
        |> CreatureAbilityRotation.opening(55_371, 0)

      assert CreatureAbilityRotation.pick(abilities, ready, nil, 5.0, 3_900) == nil

      assert %{spell4_id: 55_371} =
               CreatureAbilityRotation.pick(abilities, ready, nil, 5.0, 9_000)
    end

    # A creature whose record names none keeps its times.
    assert CreatureAbilityRotation.opening(%{1 => 5_000}, nil, 0) == %{1 => 5_000}
  end
end
