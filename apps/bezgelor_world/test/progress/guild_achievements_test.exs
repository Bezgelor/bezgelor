defmodule BezgelorWorld.Progress.GuildAchievementsTest do
  @moduledoc """
  What a member does counts for the guild's own achievements: from the event, through the member's
  tracker, to the guild (`BezgelorWorld.Guild.Manager`) and its rows in the client's table (#5006).
  """
  use ExUnit.Case, async: false

  import BezgelorWorld.MailFixtures, only: [player: 2]

  alias BezgelorWorld.Guild.Manager
  alias BezgelorWorld.Progress
  alias BezgelorWorld.Progress.{Feed, MemoryStore}
  alias BezgelorWorld.SocialCase

  @moduletag :database

  @item 14_838
  # Torine Huntress, of a faction only the guild's "Torine Tamers" (4110 to 4112) counts
  @huntress 32_488

  @standard %{
    background: %{id: 4, ramps: [0, 0, 0]},
    foreground: %{id: 5, ramps: [0, 0, 0]},
    scan_lines: %{id: 6, ramps: [0, 0, 0]}
  }

  setup do
    SocialCase.start_db()
    Manager.reload()
    on_exit(fn -> Manager.reload() end)

    [leader, member, loner] = for name <- ["Alpha", "Beta", "Gamma"], do: online(name)

    Manager.register(leader.id, %{
      type: 1,
      name: "Tank Commanders",
      master_title: "Boss",
      council_title: "Officer",
      member_title: "Grunt",
      standard: @standard,
      alternate_cost: false,
      fee: 100_000
    })

    Manager.sync()
    [gid] = Manager.guild_ids(leader.id)

    Manager.operation(leader.id, %{
      guild: {1, gid},
      rank: 0,
      data: 0,
      text: member.name,
      operation: :member_invite,
      operation_number: 0
    })

    Manager.invite_response(member.id, true)
    Manager.sync()
    assert Manager.guild_ids(member.id) == [gid]
    assert Manager.guild_ids(loner.id) == []

    {:ok, gid: gid, leader: leader, member: member, loner: loner}
  end

  # A player in the world: a connection, known to the guilds, with a tracker.
  defp online(prefix) do
    %{character: character} = player(prefix, faction_id: 166, level: 20, credits: 500_000)
    id = character.id
    pid = SocialCase.login(character, id)
    Manager.login(character, pid)
    MemoryStore.reset(id)
    {:ok, _} = Progress.start_tracker(pid, character)
    # (what a tracker counts at its start is done)
    {:ok, _} = Progress.state(id)

    on_exit(fn ->
      Progress.stop(id)
      MemoryStore.reset(id)
    end)

    %{id: id, name: character.name}
  end

  # Publish `[{character_id, event}]` and wait until the trackers and the guild have handled them.
  defp happen(events) do
    for {id, event} <- events, do: Progress.publish(id, event)
    for {id, _} <- events, do: {:ok, _} = Progress.state(id)
    Manager.sync()
  end

  defp kill(ids) do
    Feed.translate(:combat_kill, %{
      character_id: hd(ids),
      participant_character_ids: ids,
      creature_id: @huntress,
      faction: 961,
      world_id: 51,
      world_zone_id: 13
    })
  end

  defp challenge(id),
    do: Feed.translate(:challenge_completed, %{character_id: id, challenge_id: 77, tiers: 1})

  defp counters(gid),
    do: Map.new(Manager.state().guilds[gid].achievements, fn {id, row} -> {id, row.data0} end)

  # The counters `events` moved, and by how much.
  defp moved(gid, events) do
    before = counters(gid)
    happen(events)

    for {id, count} <- counters(gid),
        count != Map.get(before, id, 0),
        into: %{},
        do: {id, count - Map.get(before, id, 0)}
  end

  test "a member's salvage, craft, kill and challenge count for the guild", %{
    gid: gid,
    leader: leader,
    member: member
  } do
    SocialCase.packets(leader.id)

    # Salvage Operation, One Man's Trash
    assert moved(gid, [{member.id, {:salvage, @item, 1}}]) == %{
             2949 => 1,
             4188 => 1,
             4189 => 1,
             4190 => 1
           }

    # Every member is told
    assert SocialCase.received?(leader.id, :server_achievement_update)

    # Rousing the War Machine
    assert moved(gid, [{member.id, {:craft, @item, 2}}]) == %{2950 => 2}
    # Taming Nexus, Torine Tamers
    assert moved(gid, kill([member.id])) == %{2969 => 1, 4110 => 1, 4111 => 1, 4112 => 1}
    # Challenge Completionist
    assert moved(gid, challenge(member.id)) == %{4194 => 1, 4195 => 1, 4196 => 1}

    # All of it is saved
    counted = counters(gid)
    Manager.reload()
    assert counters(gid) == counted
  end

  test "what a player without a guild does counts for none", %{gid: gid, loner: loner} do
    deeds =
      [{loner.id, {:salvage, @item, 1}}, {loner.id, {:craft, @item, 1}}] ++
        kill([loner.id]) ++ challenge(loner.id)

    assert moved(gid, deeds) == %{}
  end

  test "a kill counts once for each member who gets credit for it", %{
    gid: gid,
    leader: leader,
    member: member,
    loner: loner
  } do
    assert %{2969 => 2, 4110 => 2} = moved(gid, kill([leader.id, member.id, loner.id]))
  end

  test "the guild process hears only of what a guild achievement counts", %{
    member: member,
    loner: loner
  } do
    manager = Process.whereis(Manager)
    :sys.suspend(manager)

    try do
      for event <- [
            {:level, 21},
            {:zone_entered, [100], 1},
            {:item_acquired, @item},
            {:tradeskill_tiers, %{}}
          ],
          do: Manager.member_event(member.id, event)

      Manager.member_event(loner.id, {:salvage, @item, 1})
      assert member_events(manager) == 0

      Manager.member_event(member.id, {:salvage, @item, 1})
      assert member_events(manager) == 1
    after
      :sys.resume(manager)
    end

    Manager.sync()
  end

  defp member_events(pid) do
    {:messages, messages} = Process.info(pid, :messages)
    Enum.count(messages, &match?({:"$gen_cast", event} when elem(event, 0) == :member_event, &1))
  end
end
