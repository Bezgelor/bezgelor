defmodule BezgelorWorld.Zone.GroupExperienceTest do
  @moduledoc """
  A kill gives a group member no experience when somebody of their group ten or more levels above them fought along
  (`BezgelorWorld.Zone.GroupExperience`), through a real zone instance.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase, only: [spawn_creature: 3]

  import BezgelorWorld.ScriptCase,
    only: [connection: 1, enter: 3, eventually: 2, script_errors: 1]

  alias BezgelorCore.AI
  alias BezgelorData.Store
  alias BezgelorDb.Repo
  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.Chat.ServerChat
  alias BezgelorWorld.Group.{Core, Manager}
  alias BezgelorWorld.KillExperience
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Zone.{CreatureCombat, GroupExperience, Instance}
  alias Ecto.Adapters.SQL.Sandbox

  # A Challenger (Creature2Difficulty 4), and quest 4893's "kill 6" of its own.
  @wanted 18_376
  @quest 4_893
  # Regenerative Pulse (Spellslinger, Spell4Base): a direct heal on the most injured player it reaches.
  @pulse 23_959
  # Stormtalon's Lair, whose normal run scales its players to level 20.
  @dungeon 382
  @at {100.0, 10.0, 100.0}

  # (see `BezgelorWorld.Zone.GroupRenownTest`: all of them on one database connection)
  defp open_zone(opts \\ []) do
    zone = BezgelorWorld.ScriptCase.start_zone(opts)
    Sandbox.checkin(Repo)
    zone
  end

  defp player(zone, prefix, level, character \\ []) do
    account = create_account(prefix)

    row =
      create_character!(account.id, %{level: level, class: 1, world_id: 426, world_zone_id: 647})

    MemoryStore.save_quest(row.id, %{id: @quest, state: 1, flags: 0, objectives: [0], reset: nil})
    on_exit(fn -> MemoryStore.reset(row.id) end)
    {:ok, %{minXpForLevel: total}} = Store.get_xp_per_level(level)
    test = self()
    conn = connection(spawn_link(fn -> chat_only(test, prefix) end))

    guid =
      enter(zone, conn,
        id: row.id,
        position: @at,
        character:
          [level: level, total_xp: total, account_id: account.id, name: row.name] ++ character
      )

    %{id: row.id, name: row.name, level: level, guid: guid, conn: conn}
  end

  # Passes on the system lines of the chat, and swallows the rest.
  defp chat_only(test, prefix) do
    receive do
      {:sent, op, data, verdict} ->
        if {op, data} == {ServerChat.opcode(), told()}, do: send(test, {:told, prefix, verdict})

      _ ->
        :ok
    end

    chat_only(test, prefix)
  end

  defp told do
    {:ok, writer} =
      ServerChat.write(ServerChat.system(GroupExperience.message()), PacketWriter.new())

    PacketWriter.to_binary(writer)
  end

  defp group!({world_id, instance_id}, [leader | rest] = members) do
    for m <- members do
      Manager.player_online(m.id, %{
        name: m.name,
        faction: 167,
        race: 1,
        class: 1,
        sex: 0,
        level: m.level,
        path: 0,
        guid: m.guid,
        connection: m.conn,
        world_id: world_id,
        world_zone_id: 0,
        instance_id: instance_id,
        position: @at,
        health: 1_000,
        health_max: 1_000
      })
    end

    Manager.sync()

    for m <- rest do
      Manager.request(:invite, [leader.id, m.name, System.monotonic_time(:millisecond)])
      Manager.sync()
      Manager.request(:invite_response, [m.id, Manager.group_id(leader.id), true])
      Manager.sync()
    end

    on_exit(fn ->
      Manager.request(:leave, [leader.id, Manager.group_id(leader.id) || 0, true])
      Manager.sync()
      for m <- members, do: Manager.player_offline(m.id)
    end)

    assert Enum.sort(Manager.members(leader.id)) == Enum.sort(Enum.map(members, & &1.id))
    Manager.group_id(leader.id)
  end

  defp creature(zone, level),
    do: spawn_creature(elem(zone, 0), @at, creature_id: @wanted, health: 1_000, level: level)

  # Each of `attackers` hits once, the last of them kills. Gives what `watched` earned with it.
  defp earned(zone, attackers, watched, level, creature \\ nil) do
    creature = creature || creature(zone, level)
    before = total(zone, watched)
    {hitters, [killer]} = Enum.split(attackers, -1)
    for p <- hitters, do: {:ok, :damaged, _} = Instance.damage_creature(zone, creature, p.guid, 1)
    {:ok, :killed, _} = Instance.damage_creature(zone, creature, killer.guid, 10_000)
    total(zone, watched) - before
  end

  defp total(zone, p), do: zone_state(zone).player_info[p.guid].character.total_xp

  defp zone_state({world_id, instance_id}),
    do: :sys.get_state(Instance.via_tuple(world_id, instance_id))

  defp full(level), do: KillExperience.for_kill(@wanted, level, level, 426)

  test "ten levels above: nothing; nine: all of it" do
    assert GroupExperience.gap() == 10
    zone = open_zone()
    low = player(zone, "gapLow", 20)
    nine = player(zone, "gapNine", 29)
    group!(zone, [low, nine])
    assert full(20) > 0
    assert earned(zone, [nine, low], low, 20) == full(20)
    assert earned(zone, [low, nine], low, 20) == full(20)

    zone = open_zone()
    low = player(zone, "gapLowB", 20)
    ten = player(zone, "gapTen", 30)
    group!(zone, [low, ten])
    # Whoever of the two struck the last blow.
    assert earned(zone, [ten, low], low, 20) == 0
    assert earned(zone, [low, ten], low, 20) == 0
    assert earned(zone, [ten], low, 20) == 0
    # The higher one's experience is as before.
    assert earned(zone, [low, ten], ten, 30) == full(30)
    assert script_errors(zone) == []
  end

  test "the one who gets nothing is told so, once for each group" do
    zone = open_zone()
    low = player(zone, "gapTold", 20)
    high = player(zone, "gapToldHigh", 50)
    group!(zone, [low, high])
    assert earned(zone, [low], low, 20) == full(20)
    refute_receive {:told, _, _}, 300

    assert earned(zone, [high, low], low, 20) == 0
    assert_receive {:told, "gapTold", :ok}, 2_000
    assert earned(zone, [high, low], low, 20) == 0
    refute_receive {:told, _, _}, 300

    # Another group.
    Manager.request(:leave, [high.id, Manager.group_id(high.id), false])
    Manager.sync()
    third = player(zone, "gapToldThird", 50)
    group!(zone, [low, third])
    assert earned(zone, [third, low], low, 20) == 0
    assert_receive {:told, "gapTold", :ok}, 2_000
    refute_receive {:told, _, _}, 300
  end

  test "a kill that is worth nothing at the player's level says nothing" do
    zone = open_zone()
    low = player(zone, "gapGrey", 30)
    high = player(zone, "gapGreyHigh", 50)
    group!(zone, [low, high])
    assert KillExperience.for_kill(@wanted, 1, 30, 426) == 0
    assert earned(zone, [high, low], low, 1) == 0
    refute_receive {:told, _, _}, 300
  end

  test "the kill still counts for the quest" do
    zone = open_zone()
    low = player(zone, "gapQuest", 20)
    high = player(zone, "gapQuestHigh", 50)
    group!(zone, [low, high])
    assert earned(zone, [low, high], low, 20) == 0

    assert eventually(
             fn ->
               match?(
                 [n | _] when n > 0,
                 get_in(MemoryStore.dump(low.id), [:quests, @quest, :objectives])
               )
             end,
             2_000
           )
  end

  test "standing beside is no part in the fight; having its attention is" do
    zone = open_zone()
    low = player(zone, "gapBeside", 20)
    high = player(zone, "gapBesideHigh", 50)
    group!(zone, [low, high])
    assert earned(zone, [low], low, 20) == full(20)

    drawn = creature(zone, 20)

    :ok =
      Instance.update_creature(zone, drawn, fn c ->
        %{c | ai: AI.enter_combat(c.ai, high.guid)}
      end)

    assert earned(zone, [low], low, 20, drawn) == 0
  end

  test "healing the one who fights is a part in the fight" do
    zone = open_zone()
    low = player(zone, "gapHealed", 20)
    high = player(zone, "gapHealer", 50, class: 7)
    group!(zone, [low, high])
    creature = creature(zone, 20)

    # Loading the spec sets a player's maximum health, so the test's own comes after it.
    assert eventually(
             fn -> Enum.all?([low, high], &zone_state(zone).player_info[&1.guid][:spec]) end,
             5_000
           )

    for {p, health} <- [{low, 500_000}, {high, 1_000_000}] do
      :ok =
        Instance.update_entity(
          zone,
          p.guid,
          &(%{&1 | health: health, max_health: 1_000_000}
            |> Map.put(:properties, %{35 => 2_000.0, 36 => 2_000.0}))
        )
    end

    {:ok, :damaged, _} = Instance.damage_creature(zone, creature, low.guid, 1)

    # From behind the hitter, facing them.
    {x, y, z} = @at
    Instance.player_moved(zone, high.guid, {x, y, z + 4.0}, {0.0, 0.0, 0.0})
    {:ok, %{id: pulse}} = Store.get_spell4_for_tier(@pulse, 1)

    Instance.cast_spell(zone, high.guid, %{
      spell4_id: pulse,
      target_id: low.guid,
      user_initiated: false
    })

    assert eventually(
             fn ->
               CreatureCombat.took_part?(
                 zone_state(zone).zone_creatures.creatures[creature],
                 high.guid
               )
             end,
             5_000
           )

    assert earned(zone, [low], low, 20, creature) == 0
  end

  test "a mentor counts at the level they mentor at" do
    zone = open_zone()
    low = player(zone, "gapMentee", 20)
    high = player(zone, "gapMentor", 50)
    group!(zone, [low, high])
    Instance.set_mentor_level(zone, high.guid, 20)
    assert earned(zone, [low, high], low, 20) == full(20)

    Instance.set_mentor_level(zone, high.guid, nil)
    assert earned(zone, [low, high], low, 20) == 0
  end

  test "a run that scales its players: all of it" do
    assert earned_in_a_run(true, "gapRally") == KillExperience.for_kill(@wanted, 20, 18, @dungeon)
  end

  test "a run that does not scale them: nothing" do
    assert earned_in_a_run(false, "gapPlain") == 0
  end

  test "a player raised to the world's level earns nothing from kills there, and is not told of the group" do
    instance = %{kind: :expedition, difficulty: 0, defeated: []}
    # (the SuperMall)
    zone = open_zone(world_id: 3094, instance: instance)
    low = player(zone, "gapBoost", 20)
    high = player(zone, "gapBoostHigh", 50)
    group!(zone, [low, high])
    assert zone_state(zone).player_info[low.guid].boost
    assert earned(zone, [high, low], low, 20) == 0
    refute_receive {:told, _, _}, 500
  end

  defp earned_in_a_run(rally, prefix) do
    instance = %{kind: :dungeon, owner: nil, difficulty: 0, defeated: [], rally: rally}
    zone = open_zone(world_id: @dungeon, instance: instance)
    low = player(zone, prefix, 18)
    high = player(zone, prefix <> "High", 50)
    group!(zone, [low, high])
    earned(zone, [high, low], low, 20)
  end

  test "one of the group is enough, for each member whom they are ten levels above" do
    zone = open_zone()
    low = player(zone, "gapThreeLow", 20)
    middle = player(zone, "gapThreeMid", 41)
    high = player(zone, "gapThreeHigh", 50)
    group!(zone, [low, middle, high])
    assert earned(zone, [low, high, middle], middle, 41) == full(41)
    assert earned(zone, [middle, high, low], low, 20) == 0
  end

  test "a raid group: the same rule" do
    zone = open_zone()
    low = player(zone, "gapRaidLow", 20)
    high = player(zone, "gapRaidHigh", 50)
    group_id = group!(zone, [low, high])
    Manager.request(:set_flags, [low.id, group_id, Core.flag(:raid)])
    Manager.sync()
    assert Manager.raid?(group_id)
    assert earned(zone, [high, low], low, 20) == 0
  end

  test "somebody outside the group changes nothing" do
    zone = open_zone()
    low = player(zone, "gapAlone", 20)
    high = player(zone, "gapStranger", 50)
    assert earned(zone, [high, low], low, 20) == full(20)
  end
end
