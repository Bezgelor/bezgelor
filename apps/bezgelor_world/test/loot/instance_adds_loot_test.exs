defmodule BezgelorWorld.Loot.InstanceAddsLootTest do
  @moduledoc """
  An instance's boss loot is its bosses'. Wrathbone's Flamelings (Creature2 67977, the swarm of Protogames
  Academy's last boss on normal) carry Creature2Difficulty 12, Prime for a group of five, the same row as
  Wrathbone (67944), and no model, so the loot profile made each of them a group boss: every Flameling of every
  swarm dropped a boss's guaranteed gear (PR 820's known problem: "Wrathbone's adds each drop his loot. A group
  can kill the adds, wipe and repeat"). Through a real zone of world 3173 and the database.
  """
  use ExUnit.Case, async: false

  import BezgelorWorld.MailFixtures, only: [player: 2]

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorWorld.Loot.{DropLog, Settings}
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @moduletag :database

  @world 3173
  @wrathbone 67_944
  @flameling 67_977
  # Gromka's Fire Totem: instance trash (`role: "trash"`) without `"loot": "none"`, and Group Prime like the
  # Flameling, so the loot profile takes it to group trash the same way.
  @fire_totem 67_609
  @position {-15_808.7, -900.04, -29_596.8}

  setup do
    BezgelorDb.DataCase.checkout_sandbox(%{async: false})
    Settings.reset()
    DropLog.clear()

    # A group boss drops one blue for sure; group trash drops nothing (so any item is boss loot).
    nothing = %{junk: 0.0, material: 0.0, sign: 0.0, gear: [], gear_rolls: 0}

    # (and no housing decor, which a boss has besides: `loot/decor_finds_test.exs`)
    Application.put_env(:bezgelor_world, :loot, %{
      decor: 0.0,
      tiers: %{
        group_boss: Map.merge(nothing, %{gear_guaranteed: 1, gear_weights: [{4, 1}]}),
        group_elite: nothing,
        group_trash: nothing
      }
    })

    instance_id = 970_000 + System.unique_integer([:positive])
    {:ok, pid} = InstanceSupervisor.start_instance(@world, instance_id, %{id: @world, name: "Protogames Academy"})

    on_exit(fn ->
      Application.delete_env(:bezgelor_world, :loot)
      Settings.reset()
      InstanceSupervisor.stop_instance(@world, instance_id)
    end)

    {:ok, zone: {@world, instance_id}, pid: pid}
  end

  defp spawn_creature(zone, creature_id, spawn_def \\ []) do
    {:ok, guid} = Instance.spawn_creature(zone, 1, @position)

    :ok =
      Instance.update_creature(zone, guid, fn c ->
        entity =
          %{c.entity | creature_id: creature_id, health: 30, max_health: 30, level: 10, faction: 1322}
          |> Map.put(:properties, %{33 => 0.0, 101 => 0.0, 58 => 0.0, 164 => 0.0})

        c
        |> Map.put(:entity, entity)
        |> Map.put(:spawn_def, Map.merge(%{faction1: 1322, faction2: 1322, entity_type: 0}, Map.new(spawn_def)))
      end)

    guid
  end

  defp join(zone, p) do
    c = p.character
    test = self()
    conn = spawn_link(fn -> Stream.repeatedly(fn -> receive do: (m -> send(test, {:sent, m})) end) |> Stream.run() end)

    entity = %Entity{
      guid: EntityId.player(c.id),
      type: :player,
      name: c.name,
      level: 10,
      position: @position,
      rotation: {0.0, 0.0, 0.0},
      health: 600,
      max_health: 600
    }

    character = %{
      id: c.id,
      name: c.name,
      class: c.class,
      race: 1,
      level: 10,
      total_xp: 0,
      faction_id: 167,
      active_path: 0,
      world_id: @world,
      world_zone_id: 0,
      title: 0
    }

    :ok = Instance.enter(zone, entity, character, conn)
    entity.guid
  end

  defp drops(pid, creature_guid), do: Instance.loot_list(pid).drops |> Enum.filter(&(&1.owner == creature_guid))

  defp items(pid, creature_guid),
    do: Instance.loot_list(pid).drops |> Enum.filter(&(&1.drop.kind == :item and &1.owner == creature_guid))

  test "a Flameling of Wrathbone's swarm drops no boss loot; Wrathbone does", ctx do
    me = join(ctx.zone, player("Swarmed", level: 10))

    flameling = spawn_creature(ctx.zone, @flameling)
    {:ok, :killed, _} = Instance.damage_creature(ctx.zone, flameling, me, 100)
    assert items(ctx.pid, flameling) == [], "a Flameling dropped boss loot: #{inspect(items(ctx.pid, flameling))}"

    # nothing at all, not even junk or money (retail: a tester, 2026-12-09; the data's "loot": "none")
    assert Instance.loot_list(ctx.pid).drops |> Enum.filter(&(&1.owner == flameling)) == []

    boss = spawn_creature(ctx.zone, @wrathbone)
    {:ok, :killed, _} = Instance.damage_creature(ctx.zone, boss, me, 100)
    assert [%{drop: %{quality: 4}}] = items(ctx.pid, boss)
  end

  # An add (a creature another unit summoned or a creature script spawned: its spawn def's `summon` or `add_of`) goes
  # with its summoner and drops nothing at all; a boss the instance names drops even when a script brought it out.
  test "a summoned add drops nothing, not even trash loot; a summoned boss still drops", ctx do
    # (housing decor and FABkits as often as they can be: every kill that gives loot has some)
    trash = %{junk: 1.0, material: 0.0, sign: 0.0, gear: [], gear_rolls: 0, gear_guaranteed: 1, gear_weights: [{2, 1}]}
    boss_tier = Map.merge(trash, %{junk: 0.0, gear_weights: [{4, 1}]})
    Application.put_env(:bezgelor_world, :loot, %{decor: 1.0e4, tiers: %{group_boss: boss_tier, group_trash: trash}})
    decor = fn guid -> Enum.filter(items(ctx.pid, guid), &(&1.drop.source in [:decor, :fabkit])) end

    me = join(ctx.zone, player("Summoned", level: 10))

    # (Fire Totems, not Flamelings, whose `"loot": "none"` makes them drop nothing anywhere, summoned or not)
    loose = spawn_creature(ctx.zone, @fire_totem)
    {:ok, :killed, _} = Instance.damage_creature(ctx.zone, loose, me, 100)
    assert drops(ctx.pid, loose) != [], "a Fire Totem with no summoner drops as trash"
    assert decor.(loose) != [], "a Fire Totem with no summoner gives decor"

    summoner = spawn_creature(ctx.zone, @wrathbone)
    add = spawn_creature(ctx.zone, @fire_totem, summon: summoner)
    {:ok, :killed, _} = Instance.damage_creature(ctx.zone, add, me, 100)
    assert drops(ctx.pid, add) == [], "a summoned Fire Totem dropped: #{inspect(drops(ctx.pid, add))}"

    script_add = spawn_creature(ctx.zone, @fire_totem, add_of: summoner)
    {:ok, :killed, _} = Instance.damage_creature(ctx.zone, script_add, me, 100)
    assert drops(ctx.pid, script_add) == [], "a script's Fire Totem dropped: #{inspect(drops(ctx.pid, script_add))}"

    boss = spawn_creature(ctx.zone, @wrathbone, summon: summoner)
    {:ok, :killed, _} = Instance.damage_creature(ctx.zone, boss, me, 100)
    assert [%{drop: %{quality: 4}}] = items(ctx.pid, boss) -- decor.(boss)
    assert decor.(boss) != []
  end

  # Did the kill send the player experience? (`:sys.get_state`: the zone has sent all of the kill's packets.)
  defp experience?(ctx, guid, me) do
    flush()
    {:ok, :killed, _} = Instance.damage_creature(ctx.zone, guid, me, 100)
    :sys.get_state(ctx.pid)
    Enum.any?(sent(300), &match?({:"$gen_cast", {:send_packet, :server_experience_gained, _}}, &1))
  end

  defp sent(wait) do
    receive do
      {:sent, message} -> [message | sent(wait)]
    after
      wait -> []
    end
  end

  defp flush, do: sent(0)

  test "a boss's add gives no experience; the boss, a loose creature and another creature's add do", ctx do
    me = join(ctx.zone, player("Taught", level: 10))
    boss = spawn_creature(ctx.zone, @wrathbone)
    totem = spawn_creature(ctx.zone, @fire_totem)

    refute experience?(ctx, spawn_creature(ctx.zone, @fire_totem, summon: boss), me), "a boss's summon"
    refute experience?(ctx, spawn_creature(ctx.zone, @fire_totem, add_of: boss), me), "a boss's script's spawn"

    assert experience?(ctx, spawn_creature(ctx.zone, @fire_totem), me), "nobody's"
    assert experience?(ctx, spawn_creature(ctx.zone, @fire_totem, add_of: totem), me), "of a creature that is no boss"
    assert experience?(ctx, spawn_creature(ctx.zone, @fire_totem, add_of: 1), me), "its summoner is gone"
    assert experience?(ctx, spawn_creature(ctx.zone, @wrathbone, summon: boss), me), "a boss that a boss brought"
    assert experience?(ctx, boss, me), "the boss"
  end

  # A fight that brings a fixed number of adds says how many (`experience: n`): so many of a kind pay in one run,
  # whichever boss of theirs is up, and however often the fight begins again.
  test "of a boss's adds with a number, the first so many of their kind give experience in a run", ctx do
    me = join(ctx.zone, player("Counted", level: 10))
    boss = spawn_creature(ctx.zone, @wrathbone)
    add = fn owner -> spawn_creature(ctx.zone, @fire_totem, add_of: owner, experience: 2) end

    assert experience?(ctx, add.(boss), me), "the first"
    assert experience?(ctx, add.(boss), me), "the second"
    refute experience?(ctx, add.(boss), me), "the third"
    # (the boss is gone, or another stands there: still the same run)
    refute experience?(ctx, add.(1), me), "one whose summoner is gone"
    refute experience?(ctx, spawn_creature(ctx.zone, @fire_totem, add_of: boss), me), "an add without a number"
    assert experience?(ctx, spawn_creature(ctx.zone, @fire_totem), me), "nobody's"
    assert experience?(ctx, boss, me), "the boss"
  end

  # The kill asks where it happens: with nothing allowed for ordinary creatures, the boss still gives his piece, and
  # with nothing allowed for a dungeon's bosses, the others still do.
  test "the item level a kill can give is its boss's or an ordinary creature's", ctx do
    one = %{junk: 0.0, material: 0.0, sign: 0.0, gear: [], gear_rolls: 0, gear_guaranteed: 1, gear_weights: [{4, 1}]}
    me = join(ctx.zone, player("Capped", level: 10))

    pieces = fn caps ->
      Application.put_env(:bezgelor_world, :loot, %{decor: 0.0, tiers: %{group_boss: one, group_trash: one}, item_level_caps: caps})

      for creature <- [@wrathbone, @fire_totem] do
        guid = spawn_creature(ctx.zone, creature)
        {:ok, :killed, _} = Instance.damage_creature(ctx.zone, guid, me, 100)
        length(items(ctx.pid, guid))
      end
    end

    assert pieces.(%{}) == [1, 1]
    assert pieces.(%{world: 0}) == [1, 0]
    assert pieces.(%{dungeon_boss: 0}) == [0, 1]
  end

  # (the zone's own Prime level: a run entered at one has no limit)
  test "a kill in a run at a Prime level is not capped" do
    one = %{junk: 0.0, material: 0.0, sign: 0.0, gear: [], gear_rolls: 0, gear_guaranteed: 1, gear_weights: [{4, 1}]}
    Application.put_env(:bezgelor_world, :loot, %{decor: 0.0, tiers: %{group_boss: one, group_trash: one}, item_level_caps: %{world: 0}})

    for {prime_level, count} <- [{0, 0}, {1, 1}] do
      id = 980_000 + System.unique_integer([:positive])
      run = %{kind: :dungeon, difficulty: 1, prime_level: prime_level}
      {:ok, pid} = InstanceSupervisor.start_instance(@world, id, %{id: @world, name: "Protogames Academy", instance: run})
      on_exit(fn -> InstanceSupervisor.stop_instance(@world, id) end)

      me = join({@world, id}, player("Primed", level: 10))
      totem = spawn_creature({@world, id}, @fire_totem)
      {:ok, :killed, _} = Instance.damage_creature({@world, id}, totem, me, 100)
      assert length(items(pid, totem)) == count
    end
  end
end
