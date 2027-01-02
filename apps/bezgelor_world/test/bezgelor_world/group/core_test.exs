defmodule BezgelorWorld.Group.CoreTest do
  # Not async: the mixed-faction cases set application config.
  use ExUnit.Case, async: false
  @moduletag :no_client_data

  alias BezgelorWorld.Group.Core

  alias BezgelorProtocol.Packets.World.{
    ServerEntityFaction,
    ServerEntityGroupAssociation,
    ServerGroupActionResult,
    ServerGroupInviteReceived,
    ServerGroupInviteResult,
    ServerGroupJoin,
    ServerGroupLeave,
    ServerGroupMarkUnit,
    ServerGroupMemberAdd,
    ServerGroupMemberFlagsChanged,
    ServerGroupMemberStatUpdate,
    ServerGroupMentor,
    ServerGroupPositionUpdate,
    ServerGroupPromote,
    ServerGroupReferral,
    ServerGroupRemove,
    ServerGroupRequestJoinResult,
    ServerGroupUpdatePlayerRealm
  }

  @a 1
  @b 2
  @c 3
  @d 4

  defp info(name, opts) do
    Map.merge(
      %{
        name: name,
        faction: 167,
        race: 1,
        class: 1,
        sex: 0,
        level: 3,
        path: 0,
        guid: 1000 + String.length(name),
        connection: self(),
        world_id: 426,
        world_zone_id: 647,
        instance_id: 1,
        position: {0.0, 0.0, 0.0},
        health: 600,
        health_max: 600
      },
      Map.new(opts)
    )
  end

  defp online(state, cid, name, opts \\ []) do
    {state, _} = Core.player_online(state, cid, info(name, opts))
    state
  end

  defp world(players \\ [{@a, "Alice"}, {@b, "Bob"}, {@c, "Cara"}]) do
    Enum.reduce(players, Core.new(), fn {cid, name}, s -> online(s, cid, name) end)
  end

  defp sent(out, cid, module), do: for({:send, ^cid, %^module{} = p} <- out, do: p)

  # The role bits (Tank 0x20, Healer 0x40, DPS 0x80) of each member of a group.
  defp role_flags(state, group_id) do
    for {cid, m} <- state.groups[group_id].members, into: %{},
        do: {cid, Bitwise.band(m.flags, 0xE0)}
  end

  defp group_of_two do
    {s, _} = Core.invite(world(), @a, "bob", 0)
    {s, _} = Core.invite_response(s, @b, Core.group_of(s, @a), true)
    s
  end

  test "inviting creates the group, the invitee gets the invite and the inviter the result" do
    {s, out} = Core.invite(world(), @a, "Bob", 0)
    group_id = Core.group_of(s, @a)
    assert group_id

    assert [%ServerGroupJoin{group: %{members: [%{identity: {1, @a}, flags: 0x2006}]}}] =
             sent(out, @a, ServerGroupJoin)

    assert [
             %ServerGroupInviteReceived{
               group_id: ^group_id,
               leader_index: 0,
               inviter_index: 0,
               members: [%{name: "Alice"}]
             }
           ] =
             sent(out, @b, ServerGroupInviteReceived)

    assert [%ServerGroupInviteResult{name: "Bob", result: 0}] =
             sent(out, @a, ServerGroupInviteResult)

    assert Core.group_of(s, @b) == nil
  end

  test "accepting joins: the joiner gets the group, the others the new member" do
    {s, _} = Core.invite(world(), @a, "Bob", 0)
    group_id = Core.group_of(s, @a)
    {s, out} = Core.invite_response(s, @b, group_id, true)

    assert Core.group_of(s, @b) == group_id
    assert Core.member_ids(s, group_id) == [@a, @b]

    assert [
             %ServerGroupJoin{
               target: {1, @b},
               group: %{members: [_, %{identity: {1, @b}, index: 2}], leader: {1, @a}}
             }
           ] =
             sent(out, @b, ServerGroupJoin)

    assert [%ServerGroupMemberStatUpdate{target: {1, @a}}] =
             sent(out, @b, ServerGroupMemberStatUpdate)

    assert [%ServerGroupMemberAdd{member: %{identity: {1, @b}}}] =
             sent(out, @a, ServerGroupMemberAdd)

    assert [%ServerGroupMemberStatUpdate{target: {1, @b}}] =
             sent(out, @a, ServerGroupMemberStatUpdate)

    assert [%ServerGroupInviteResult{name: "Bob", result: 2}] =
             sent(out, @a, ServerGroupInviteResult)

    assert Enum.any?(
             out,
             &match?({:zone, {426, 1}, %ServerEntityGroupAssociation{group_id: ^group_id}}, &1)
           )
  end

  test "a new group rolls only for green and up: grey and white go in turn (bez-uooz, #1167)" do
    s = group_of_two()
    group = s.groups[Core.group_of(s, @a)]
    settings = Map.take(group, [:loot_rule, :loot_rule_threshold, :loot_threshold])
    assert settings == %{loot_rule: 1, loot_rule_threshold: 2, loot_threshold: 3}

    # ItemQuality: 1 Inferior (grey), 2 Average (white), 3 Good (green), 4 Excellent, 5 Superb.
    assert BezgelorWorld.Loot.Rules.rule_for(1, settings) == :round_robin
    assert BezgelorWorld.Loot.Rules.rule_for(2, settings) == :round_robin
    assert BezgelorWorld.Loot.Rules.rule_for(3, settings) == :need_before_greed
    assert BezgelorWorld.Loot.Rules.rule_for(5, settings) == :need_before_greed
  end

  test "every way to a group starts with the same loot rules, and the client is told them (#1167)" do
    rules = fn packet ->
      Map.take(packet.group, [:loot_rule, :loot_rule_threshold, :loot_threshold, :harvest_rule])
    end

    default = %{loot_rule: 1, loot_rule_threshold: 2, loot_threshold: 3, harvest_rule: 1}

    # An invite, and its acceptance.
    {s, out} = Core.invite(world(), @a, "Bob", 0)
    group_id = Core.group_of(s, @a)
    assert [join] = sent(out, @a, ServerGroupJoin)
    assert rules.(join) == default
    {s, out} = Core.invite_response(s, @b, group_id, true)
    assert [join] = sent(out, @b, ServerGroupJoin)
    assert rules.(join) == default

    # A relog, and a conversion to a raid, which keeps the group's rules.
    {s, _} = Core.player_offline(s, @b)
    {s, out} = Core.player_online(s, @b, info("Bob", connection: spawn(fn -> :ok end)))
    assert [join] = sent(out, @b, ServerGroupJoin)
    assert rules.(join) == default

    {s, _} =
      Core.set_flags(s, @a, group_id, Bitwise.bor(s.groups[group_id].flags, Core.flag(:raid)))

    assert Bitwise.band(s.groups[group_id].flags, Core.flag(:raid)) != 0
    assert s.groups[group_id].loot_rule == 1

    # A request to join a player who has no group.
    {_s, out} = Core.request_join(world(), @a, "Bob", 0)
    assert [join] = sent(out, @a, ServerGroupJoin)
    assert rules.(join) == default

    # The group finder.
    {_s, _group_id, out} = Core.form_group(world(), [@a, @b, @c], @a)

    for cid <- [@a, @b, @c] do
      assert [join] = sent(out, cid, ServerGroupJoin)
      assert rules.(join) == default
    end

    assert %{loot_rule: 1, loot_rule_threshold: 2, loot_threshold: 3, harvest_rule: 1} =
             %BezgelorProtocol.Packets.World.ServerGroupLootRulesChange{}
  end

  test "the leader's loot rules replace the defaults and reach the members; others are refused" do
    s = group_of_two()
    group_id = Core.group_of(s, @a)
    rules = %{loot_rule: 2, loot_rule_threshold: 3, loot_threshold: 4, harvest_rule: 0}

    {s, out} = Core.set_loot_rules(s, @a, group_id, rules)
    group = s.groups[group_id]
    assert Map.take(group, Map.keys(rules)) == rules
    assert BezgelorWorld.Loot.Rules.rule_for(1, group) == :need_before_greed
    assert BezgelorWorld.Loot.Rules.rule_for(4, group) == :master

    assert [%{loot_rule: 2, loot_rule_threshold: 3, loot_threshold: 4, harvest_rule: 0}] =
             for(
               {:send, @b, %BezgelorProtocol.Packets.World.ServerGroupLootRulesChange{} = p} <-
                 out,
               do: p
             )

    {s2, _} = Core.set_loot_rules(s, @b, group_id, %{rules | loot_rule: 0})
    assert s2.groups[group_id].loot_rule == 2
  end

  test "a chosen Free For All stays: one leaves, one joins, a relog, a raid (#1167)" do
    s = group_of_two()
    group_id = Core.group_of(s, @a)
    chosen = %{loot_rule: 0, loot_rule_threshold: 2, loot_threshold: 3, harvest_rule: 1}
    {s, _} = Core.set_loot_rules(s, @a, group_id, chosen)

    {s, _} = Core.invite(s, @a, "Cara", 0)
    {s, out} = Core.invite_response(s, @c, group_id, true)
    assert [%ServerGroupJoin{group: %{loot_rule: 0}}] = sent(out, @c, ServerGroupJoin)

    {s, _} = Core.leave(s, @b, group_id, false)
    {s, _} = Core.player_offline(s, @c)
    {s, out} = Core.player_online(s, @c, info("Cara", connection: spawn(fn -> :ok end)))
    assert [%ServerGroupJoin{group: %{loot_rule: 0}}] = sent(out, @c, ServerGroupJoin)

    flags = Bitwise.bor(s.groups[group_id].flags, Core.flag(:raid))
    {s, _} = Core.set_flags(s, @a, group_id, flags)
    assert Map.take(s.groups[group_id], Map.keys(chosen)) == chosen
  end

  test "declining tells the inviter and disbands the one-member group" do
    {s, _} = Core.invite(world(), @a, "Bob", 0)
    group_id = Core.group_of(s, @a)
    {s, out} = Core.invite_response(s, @b, group_id, false)

    assert [%ServerGroupInviteResult{result: 1}] = sent(out, @a, ServerGroupInviteResult)
    assert [%ServerGroupLeave{reason: 4}] = sent(out, @a, ServerGroupLeave)
    assert Core.group_of(s, @a) == nil
  end

  test "a player of the other faction can be invited" do
    s = online(world(), @d, "Dom", faction: 166)
    {_s, out} = Core.invite(s, @a, "Dom", 0)

    assert [%ServerGroupInviteReceived{}] = sent(out, @d, ServerGroupInviteReceived)
  end

  describe "members of both factions" do
    # Alice (Exile, guid 1005) and Dom (Dominion, guid 1003) in one zone instance.
    defp mixed_pair(dom_opts \\ []) do
      s = online(world(), @d, "Dom", [faction: 166] ++ dom_opts)
      {s, _} = Core.invite(s, @a, "Dom", 0)
      Core.invite_response(s, @d, Core.group_of(s, @a), true)
    end

    test "a player of the other faction can be invited" do
      s = online(world(), @d, "Dom", faction: 166)
      {s, out} = Core.invite(s, @a, "Dom", 0)

      assert [%ServerGroupInviteResult{result: 0}] = sent(out, @a, ServerGroupInviteResult)
      assert [%ServerGroupInviteReceived{}] = sent(out, @d, ServerGroupInviteReceived)

      {s, _} = Core.invite_response(s, @d, Core.group_of(s, @a), true)
      assert Core.group_of(s, @d) == Core.group_of(s, @a)
    end

    test "on joining, each one's client is told the other is of its own faction" do
      {_s, out} = mixed_pair()

      assert [%ServerEntityFaction{unit_id: 1003, faction: 167}] =
               sent(out, @a, ServerEntityFaction)

      assert [%ServerEntityFaction{unit_id: 1005, faction: 166}] =
               sent(out, @d, ServerEntityFaction)
    end

    test "members of one faction are told nothing" do
      {s, out} = Core.invite(world(), @a, "bob", 0)
      {_s, out2} = Core.invite_response(s, @b, Core.group_of(s, @a), true)

      assert for({:send, _, %ServerEntityFaction{}} = p <- out ++ out2, do: p) == []
    end

    test "not while they are in different zone instances; again when one arrives" do
      {s, out} = mixed_pair(world_id: 51)
      assert sent(out, @a, ServerEntityFaction) == []
      assert sent(out, @d, ServerEntityFaction) == []

      # Dom changes world on the same connection: the zone has just created each for the other.
      {_s, out} = Core.player_online(s, @d, info("Dom", faction: 166))

      assert [%ServerEntityFaction{unit_id: 1003, faction: 167}] =
               sent(out, @a, ServerEntityFaction)

      assert [%ServerEntityFaction{unit_id: 1005, faction: 166}] =
               sent(out, @d, ServerEntityFaction)
    end

    test "leaving gives everyone their own factions back" do
      {s, _} = mixed_pair()
      {s, _} = Core.invite(s, @a, "Cara", 0)
      {s, _} = Core.invite_response(s, @c, Core.group_of(s, @a), true)
      {_s, out} = Core.leave(s, @d, Core.group_of(s, @d), false)

      assert [%ServerEntityFaction{unit_id: 1003, faction: 166}] =
               sent(out, @a, ServerEntityFaction)

      assert [%ServerEntityFaction{unit_id: 1003, faction: 166}] =
               sent(out, @c, ServerEntityFaction)

      assert [
               %ServerEntityFaction{unit_id: 1005, faction: 167},
               %ServerEntityFaction{unit_id: 1004, faction: 167}
             ] =
               sent(out, @d, ServerEntityFaction)
    end

    test "so does disbanding" do
      {s, _} = mixed_pair()
      {_s, out} = Core.leave(s, @a, Core.group_of(s, @a), true)

      assert [%ServerEntityFaction{unit_id: 1003, faction: 166}] =
               sent(out, @a, ServerEntityFaction)

      assert [%ServerEntityFaction{unit_id: 1005, faction: 167}] =
               sent(out, @d, ServerEntityFaction)
    end
  end

  test "invite errors" do
    s = online(world(), @d, "Dom", faction: 166)

    assert [%ServerGroupInviteResult{result: 5}] =
             s |> Core.invite(@a, "Nobody", 0) |> elem(1) |> sent(@a, ServerGroupInviteResult)

    assert [%ServerGroupInviteResult{result: 15}] =
             s |> Core.invite(@a, "Alice", 0) |> elem(1) |> sent(@a, ServerGroupInviteResult)

    {s2, _} = Core.invite(s, @a, "Bob", 0)

    assert [%ServerGroupInviteResult{result: 7}] =
             s2 |> Core.invite(@c, "Bob", 0) |> elem(1) |> sent(@c, ServerGroupInviteResult)

    s3 = group_of_two()

    assert [%ServerGroupInviteResult{result: 6}] =
             s3 |> Core.invite(@c, "Bob", 0) |> elem(1) |> sent(@c, ServerGroupInviteResult)
  end

  test "a member without invite rights refers the player to the leader" do
    s = online(group_of_two(), @d, "Dom")
    group_id = Core.group_of(s, @a)
    {s, out} = Core.invite(s, @b, "Dom", 0)

    assert [%ServerGroupReferral{name: "Dom"}] = sent(out, @a, ServerGroupReferral)

    assert [%ServerGroupRequestJoinResult{result: 20, is_join: false}] =
             sent(out, @b, ServerGroupRequestJoinResult)

    {s, out} = Core.request_join_response(s, @a, group_id, true)
    assert Core.group_of(s, @d) == group_id
    assert [%ServerGroupJoin{}] = sent(out, @d, ServerGroupJoin)
  end

  test "leaving a two-member group disbands it" do
    s = group_of_two()
    group_id = Core.group_of(s, @a)
    {s, out} = Core.leave(s, @b, group_id, false)

    assert [%ServerGroupLeave{reason: 4}] = sent(out, @a, ServerGroupLeave)
    assert [%ServerGroupLeave{reason: 4}] = sent(out, @b, ServerGroupLeave)
    assert [%ServerGroupActionResult{result: 1}] = sent(out, @b, ServerGroupActionResult)
    assert Core.group_of(s, @a) == nil and Core.group_of(s, @b) == nil
  end

  defp group_of_three do
    s = group_of_two()
    group_id = Core.group_of(s, @a)
    {s, _} = Core.invite(s, @a, "Cara", 0)
    {s, _} = Core.invite_response(s, @c, group_id, true)
    {s, group_id}
  end

  test "the leader leaving promotes the next member; the others see it leave" do
    {s, group_id} = group_of_three()
    {s, out} = Core.leave(s, @a, group_id, false)

    assert [%ServerGroupPromote{leader: {1, @b}, leader_index: 2}] =
             sent(out, @c, ServerGroupPromote)

    assert Enum.any?(
             sent(out, @c, ServerGroupMemberFlagsChanged),
             &(&1.target == {1, @b} and &1.flags == 0x2006)
           )

    assert [%ServerGroupLeave{reason: 3}] = sent(out, @a, ServerGroupLeave)
    assert [%ServerGroupRemove{target: {1, @a}, reason: 3}] = sent(out, @c, ServerGroupRemove)
    assert Core.member_ids(s, group_id) == [@b, @c]
    assert s.groups[group_id].leader == @b
  end

  test "kick needs CanKick; promote needs the leader" do
    {s, group_id} = group_of_three()

    {s, out} = Core.kick(s, @b, group_id, @c)
    assert [%ServerGroupActionResult{result: 6}] = sent(out, @b, ServerGroupActionResult)

    {s, out} = Core.promote(s, @b, group_id, @c)
    assert [%ServerGroupActionResult{result: 8}] = sent(out, @b, ServerGroupActionResult)

    {s, out} = Core.kick(s, @a, group_id, @c)
    assert [%ServerGroupActionResult{result: 5}] = sent(out, @a, ServerGroupActionResult)
    assert [%ServerGroupLeave{reason: 1}] = sent(out, @c, ServerGroupLeave)
    assert Core.member_ids(s, group_id) == [@a, @b]

    {s, out} = Core.promote(s, @a, group_id, @b)
    assert [%ServerGroupActionResult{result: 7}] = sent(out, @a, ServerGroupActionResult)
    assert [%ServerGroupPromote{leader: {1, @b}}] = sent(out, @a, ServerGroupPromote)
    assert s.groups[group_id].leader == @b
  end

  test "disband is for the leader" do
    {s, group_id} = group_of_three()
    {s, out} = Core.leave(s, @b, group_id, true)
    assert [%ServerGroupActionResult{result: 4}] = sent(out, @b, ServerGroupActionResult)

    {s, out} = Core.leave(s, @a, group_id, true)
    assert [%ServerGroupActionResult{result: 3}] = sent(out, @a, ServerGroupActionResult)

    for cid <- [@a, @b, @c],
        do: assert([%ServerGroupLeave{reason: 4}] = sent(out, cid, ServerGroupLeave))

    assert s.groups == %{}
  end

  test "logging out keeps the member, flagged Disconnected; logging in sends the group again" do
    s = group_of_two()
    group_id = Core.group_of(s, @a)
    {s, out} = Core.player_offline(s, @b)

    assert [%ServerGroupMemberFlagsChanged{target: {1, @b}, flags: flags}] =
             sent(out, @a, ServerGroupMemberFlagsChanged)

    assert Bitwise.band(flags, 0x8) != 0
    assert Core.group_of(s, @b) == group_id

    {_s, out} = Core.player_online(s, @b, info("Bob", connection: spawn(fn -> :ok end)))
    assert [%ServerGroupJoin{group: %{members: members}}] = sent(out, @b, ServerGroupJoin)
    assert Enum.all?(members, &(Bitwise.band(&1.flags, 0x8) == 0))

    assert [%ServerGroupMemberFlagsChanged{target: {1, @b}}] =
             sent(out, @a, ServerGroupMemberFlagsChanged)
  end

  test "a world change on the same connection updates the member's realm" do
    s = group_of_two()
    {_s, out} = Core.player_online(s, @b, info("Bob", world_id: 22, world_zone_id: 9))

    assert [%ServerGroupUpdatePlayerRealm{target: {1, @b}, world_id: 22, world_zone_id: 9}] =
             sent(out, @a, ServerGroupUpdatePlayerRealm)

    assert sent(out, @b, ServerGroupJoin) == []
  end

  # The zone reports what the group already has of the member: nothing changed.
  defp report_unchanged(state, cid) do
    {state, []} = Core.report(state, cid, state.players[cid])
    state
  end

  # A member the others last heard of at 218 of 600 health.
  defp hurt(state, cid) do
    {state, _} = Core.report(state, cid, %{state.players[cid] | health: 218})
    {state, out} = Core.flush(state)

    {state,
     for({:send, to, %ServerGroupMemberStatUpdate{character: %{health: 218}}} <- out, do: to)}
  end

  test "what a member brings into another zone goes to the others at the next flush, once" do
    {s, [@a]} = hurt(group_of_two(), @b)

    {s, _} =
      Core.player_online(
        s,
        @b,
        info("Bob", world_id: 22, world_zone_id: 9, position: {7.0, 8.0, 9.0})
      )

    {s, out} = s |> report_unchanged(@b) |> Core.flush()

    assert [%{target: {1, @b}, character: %{health: 600, health_max: 600}}] =
             sent(out, @a, ServerGroupMemberStatUpdate)

    assert sent(out, @b, ServerGroupMemberStatUpdate) == []

    # Its place too: the map draws a member from these alone.
    assert [
             %{
               world_id: 22,
               updates: [%{identity: {1, @b}, position: {7.0, 8.0, 9.0}, world_zone_id: 9}]
             }
           ] =
             sent(out, @a, ServerGroupPositionUpdate)

    assert {_, []} = s |> report_unchanged(@b) |> Core.flush()
  end

  test "a change not yet sent when the member leaves the zone is not lost" do
    {s, _} = Core.flush(group_of_two())
    {s, _} = Core.report(s, @b, %{s.players[@b] | health: 218, position: {1.0, 2.0, 3.0}})

    {s, _} =
      Core.player_online(
        s,
        @b,
        info("Bob", health: 218, position: {1.0, 2.0, 3.0}, instance_id: 2)
      )

    {_, out} = s |> report_unchanged(@b) |> Core.flush()
    assert [%{character: %{health: 218}}] = sent(out, @a, ServerGroupMemberStatUpdate)
    assert [%{updates: [%{position: {1.0, 2.0, 3.0}}]}] = sent(out, @a, ServerGroupPositionUpdate)
  end

  test "a raid enters an instance: every member hears every other's stats, once" do
    s = group_of_two()
    group_id = Core.group_of(s, @a)
    {s, _} = Core.add_to_group(s, group_id, @c)
    {s, _} = Core.set_flags(s, @a, group_id, Core.flag(:raid))
    assert Bitwise.band(s.groups[group_id].flags, Core.flag(:raid)) != 0

    s = for cid <- [@a, @b, @c], reduce: s, do: (s -> s |> hurt(cid) |> elem(0))

    s =
      for {cid, name} <- [{@a, "Alice"}, {@b, "Bob"}, {@c, "Cara"}], reduce: s do
        s ->
          {s, _} = Core.player_online(s, cid, info(name, world_id: 1333, instance_id: 5))
          report_unchanged(s, cid)
      end

    {_, out} = Core.flush(s)

    for to <- [@a, @b, @c] do
      heard =
        for p <- sent(out, to, ServerGroupMemberStatUpdate),
            do: {elem(p.target, 1), p.character.health}

      assert Enum.sort(heard) == for(cid <- [@a, @b, @c], cid != to, do: {cid, 600})
      assert [%{world_id: 1333, updates: [_, _, _]}] = sent(out, to, ServerGroupPositionUpdate)
    end
  end

  test "a member who logs in again: the others are sent its stats, not the member alone" do
    {s, [@a]} = hurt(group_of_two(), @b)
    {s, _} = Core.player_offline(s, @b)
    {s, out} = Core.player_online(s, @b, info("Bob", connection: spawn(fn -> :ok end)))
    assert [%{target: {1, @a}}] = sent(out, @b, ServerGroupMemberStatUpdate)

    {_, out} = s |> report_unchanged(@b) |> Core.flush()

    assert [%{target: {1, @b}, character: %{health: 600}}] =
             sent(out, @a, ServerGroupMemberStatUpdate)
  end

  test "a player who joins is announced with its stats, and the next flush does not repeat them" do
    {s, _} = Core.invite(world(), @a, "Bob", 0)
    {s, out} = Core.invite_response(s, @b, Core.group_of(s, @a), true)
    assert [%{target: {1, @b}}] = sent(out, @a, ServerGroupMemberStatUpdate)

    {_, out} = Core.flush(s)
    assert [%{updates: [_, _]}] = sent(out, @a, ServerGroupPositionUpdate)
    assert sent(out, @a, ServerGroupMemberStatUpdate) == []
  end

  test "a reported race and sex (a stylist's change) update the record and send nothing" do
    s = group_of_two()
    {s, _} = Core.flush(s)
    {s, []} = Core.flush(s)
    p = s.players[@b]

    {s, []} =
      Core.report(s, @b, %{
        race: 3,
        sex: 1,
        level: p[:level],
        health: p[:health],
        health_max: p[:health_max],
        position: p[:position],
        world_id: p[:world_id],
        world_zone_id: p[:world_zone_id]
      })

    assert {s.players[@b].race, s.players[@b].sex} == {3, 1}
    assert {_s, []} = Core.flush(s)
  end

  test "reported changes go out at the next flush" do
    s = group_of_two()
    # Joining sends everyone's position once.
    {s, out} = Core.flush(s)

    assert [%ServerGroupPositionUpdate{updates: [_, _]}] =
             sent(out, @b, ServerGroupPositionUpdate)

    {s, []} = Core.flush(s)

    {s, _} =
      Core.report(s, @b, %{
        level: 3,
        health: 500,
        health_max: 600,
        position: {1.0, 2.0, 3.0},
        world_id: 426
      })

    {s, out} = Core.flush(s)

    assert [%ServerGroupMemberStatUpdate{target: {1, @b}, character: %{health: 500}}] =
             sent(out, @a, ServerGroupMemberStatUpdate)

    assert sent(out, @b, ServerGroupMemberStatUpdate) == []

    assert [
             %ServerGroupPositionUpdate{
               world_id: 426,
               updates: [%{identity: {1, @b}, position: {1.0, 2.0, 3.0}}]
             }
           ] =
             sent(out, @a, ServerGroupPositionUpdate)

    assert {_, []} = Core.flush(s)
  end

  test "a new path goes to the whole group once, in every zone and to the member itself" do
    s = group_of_two()
    {s, _} = Core.add_to_group(s, Core.group_of(s, @a), @c)
    {s, _} = Core.player_online(s, @c, info("Cara", world_id: 22, world_zone_id: 9))
    {s, _} = Core.flush(s)
    assert {s, []} = Core.flush(s)

    {s, []} = Core.report(s, @b, %{s.players[@b] | path: 2})
    {s, out} = Core.flush(s)

    for to <- [@a, @b, @c] do
      assert [%{target: {1, @b}, character: %{path: 2, level: 3, health: 600}}] =
               sent(out, to, ServerGroupMemberStatUpdate)
    end

    assert {s, []} = s |> report_unchanged(@b) |> Core.flush()

    # What changes next is for the others alone again.
    {s, []} = Core.report(s, @b, %{s.players[@b] | health: 218})
    {_, out} = Core.flush(s)
    assert [%{character: %{path: 2}}] = sent(out, @a, ServerGroupMemberStatUpdate)
    assert sent(out, @b, ServerGroupMemberStatUpdate) == []
  end

  test "a path changed right before the member leaves the zone reaches its own window too" do
    {s, _} = Core.flush(group_of_two())
    {s, _} = Core.player_online(s, @b, info("Bob", path: 3, world_id: 22))
    {s, out} = s |> report_unchanged(@b) |> Core.flush()

    for to <- [@a, @b] do
      assert [%{target: {1, @b}, character: %{path: 3}}] =
               sent(out, to, ServerGroupMemberStatUpdate)
    end

    assert {_, []} = s |> report_unchanged(@b) |> Core.flush()
  end

  test "a member's shield goes out with its health, and a change of the shield alone counts" do
    s = group_of_two()
    p = Map.merge(s.players[@b], %{shield: 150, shield_max: 400})
    snapshot = Map.take(p, [:level, :health, :health_max, :shield, :shield_max, :position, :world_id, :world_zone_id])

    {s, _} = Core.report(s, @b, snapshot)
    {s, out} = Core.flush(s)

    assert [%ServerGroupMemberStatUpdate{target: {1, @b}, character: %{health: 600, shield: 150, shield_max: 400}}] =
             sent(out, @a, ServerGroupMemberStatUpdate)

    {s, _} = Core.report(s, @b, snapshot)
    assert {s, []} = Core.flush(s)

    {s, _} = Core.report(s, @b, %{snapshot | shield: 0})
    {s, out} = Core.flush(s)
    assert [%{character: %{shield: 0, shield_max: 400}}] = sent(out, @a, ServerGroupMemberStatUpdate)

    # a member who joins later is given the others' shields with the group
    {s, _} = Core.report(s, @b, snapshot)
    {s, _} = Core.invite(s, @a, "Cara", 0)
    {_s, out} = Core.invite_response(s, @c, Core.group_of(s, @a), true)
    assert [%ServerGroupJoin{group: %{members: members}}] = sent(out, @c, ServerGroupJoin)

    assert %{character: %{shield: 150, shield_max: 400}} = Enum.find(members, &(&1.identity == {1, @b}))
  end

  test "invites expire after 30 s; the lone inviter's group disbands" do
    {s, _} = Core.invite(world(), @a, "Bob", 0)
    {s, []} = Core.expire(s, 29_000)
    {s, out} = Core.expire(s, 30_000)

    assert [%ServerGroupInviteResult{result: 8, name: "Bob"}] =
             sent(out, @a, ServerGroupInviteResult)

    assert [%ServerGroupInviteResult{result: 10, name: "Alice"}] =
             sent(out, @b, ServerGroupInviteResult)

    assert [%ServerGroupLeave{reason: 4}] = sent(out, @a, ServerGroupLeave)
    assert s.groups == %{}
  end

  test "party chat reaches the other members" do
    s = group_of_two()
    {_s, out} = Core.party_chat(s, @a, "Alice", 1005, "hello")

    assert [
             %BezgelorProtocol.Packets.World.Chat.ServerChat{
               channel_type: 7,
               from_name: "Alice",
               text: "hello"
             }
           ] =
             sent(out, @b, BezgelorProtocol.Packets.World.Chat.ServerChat)

    assert sent(out, @a, BezgelorProtocol.Packets.World.Chat.ServerChat) == []
    assert {_, []} = Core.party_chat(world(), @a, "Alice", 1005, "alone")

    quest = %{type: 5, start: 0, stop: 3, model: {:quest_id, 77}}
    {_s, out} = Core.party_chat(s, @a, "Alice", 1005, "[Q]", [quest])

    assert [%{text: "[Q]", formats: [^quest]}] =
             sent(out, @b, BezgelorProtocol.Packets.World.Chat.ServerChat)
  end

  describe "zone map pings" do
    alias BezgelorProtocol.Packets.World.ServerZoneMapPing

    test "go to the other members in the pinger's world, with the pinger's identity" do
      {s, _} = Core.invite(group_of_two(), @a, "Cara", 0)
      {s, _} = Core.invite_response(s, @c, Core.group_of(s, @a), true)
      # Cara is elsewhere.
      s = online(s, @c, "Cara", world_id: 870)

      {_s, out} = Core.map_ping(s, @a, {10.5, -2.0, 300.25})

      assert [%ServerZoneMapPing{pinger: {_, @a}, position: {10.5, -2.0, 300.25}}] =
               sent(out, @b, ServerZoneMapPing)

      # The pinger's client shows its own ping; Cara's could not place it.
      assert sent(out, @a, ServerZoneMapPing) == []
      assert sent(out, @c, ServerZoneMapPing) == []
    end

    test "outside a group nothing is sent" do
      assert {_, []} = Core.map_ping(world(), @a, {1.0, 2.0, 3.0})
    end

    test "nor to a member who is offline" do
      s = group_of_two()
      {s, _} = Core.player_offline(s, @b)
      assert {_, []} = Core.map_ping(s, @a, {1.0, 2.0, 3.0})
    end
  end

  describe "groups formed by the group finder" do
    test "solo players are put in one new group led by the first; it is not an open-world group" do
      s = world([{@a, "Alice"}, {@b, "Bob"}, {@c, "Cara"}, {@d, "Dave"}])
      {s, group_id, out} = Core.form_group(s, [@a, @b, @c], @a)

      assert Core.member_ids(s, group_id) == [@a, @b, @c]
      assert s.groups[group_id].leader == @a
      assert Bitwise.band(s.groups[group_id].flags, Core.flag(:open_world)) == 0
      assert Core.group_of(s, @d) == nil
      for cid <- [@a, @b, @c], do: assert([_] = sent(out, cid, ServerGroupJoin))
    end

    test "a party that queued together keeps its group and the others join it" do
      s = group_of_two()
      group_id = Core.group_of(s, @a)
      s = online(s, @c, "Cara")
      {s, formed, _out} = Core.form_group(s, [@a, @b, @c], @a)
      assert formed == group_id
      assert Core.member_ids(s, group_id) == [@a, @b, @c]
    end

    test "a player in a bigger group leaves it for the match's group; the group keeps its other members" do
      s = group_of_two()
      old = Core.group_of(s, @a)
      s = s |> online(@c, "Cara") |> online(@d, "Dave")
      # Dave and Cara are matched with Alice, who is in a group with Bob, who is not in the match.
      {s, formed, out} = Core.form_group(s, [@a, @c, @d], @c)
      refute formed == old
      assert Core.member_ids(s, formed) |> Enum.sort() == [@a, @c, @d]
      assert Core.group_of(s, @b) == nil or Core.group_of(s, @b) == old
      assert [_] = sent(out, @a, ServerGroupLeave) |> Enum.take(1)
    end

    test "a replacement is added to the group; one who is in another group leaves it first" do
      s = group_of_two()
      group_id = Core.group_of(s, @a)
      s = online(s, @c, "Cara")
      {s, out} = Core.add_to_group(s, group_id, @c)
      assert Core.member_ids(s, group_id) == [@a, @b, @c]
      assert [%ServerGroupJoin{}] = sent(out, @c, ServerGroupJoin)
      assert {_, []} = Core.add_to_group(s, group_id, @c)
      assert {_, []} = Core.add_to_group(s, 999, @c)
    end

    test "the finder's roles become the members' role flags and everyone hears them" do
      s = world([{@a, "Alice"}, {@b, "Bob"}, {@c, "Cara"}])
      {s, group_id, out} = Core.form_group(s, [@a, @b, @c], @a, %{@a => 1, @b => 2, @c => 4})

      assert role_flags(s, group_id) == %{@a => 0x20, @b => 0x40, @c => 0x80}

      # Each of the three hears the flags of all three members.
      for cid <- [@a, @b, @c] do
        assert [_, _, _] = sent(out, cid, ServerGroupMemberFlagsChanged)
      end
    end

    test "without roles (shiphands, PvP, no finder role) no role flag is set" do
      s = world([{@a, "Alice"}, {@b, "Bob"}])
      {s, group_id, out} = Core.form_group(s, [@a, @b], @a)
      assert role_flags(s, group_id) == %{@a => 0, @b => 0}
      assert sent(out, @a, ServerGroupMemberFlagsChanged) == []

      {s, group_id, _} = Core.form_group(world([{@a, "Alice"}]), [@a], @a, %{@a => 0})
      assert role_flags(s, group_id) == %{@a => 0}
    end

    test "roles of a party that queued together are set on the existing group" do
      s = group_of_two()
      group_id = Core.group_of(s, @a)
      s = online(s, @c, "Cara")
      {s, ^group_id, _} = Core.form_group(s, [@a, @b, @c], @a, %{@a => 1, @b => 4, @c => 2})
      assert role_flags(s, group_id) == %{@a => 0x20, @b => 0x80, @c => 0x40}
    end

    test "a replacement gets the role the finder gave it" do
      s = world([{@a, "Alice"}, {@b, "Bob"}, {@c, "Cara"}, {@d, "Dave"}])
      {s, group_id, _} = Core.form_group(s, [@a, @b, @c], @a, %{@a => 1, @b => 2, @c => 4})
      {s, _} = Core.leave(s, @c, group_id, false)
      {s, out} = Core.add_to_group(s, group_id, @d, 4)

      assert role_flags(s, group_id) == %{@a => 0x20, @b => 0x40, @d => 0x80}
      assert [_ | _] = sent(out, @a, ServerGroupMemberFlagsChanged)
    end

    test "a member can change the role by hand afterwards (Tank to DPS)" do
      s = world([{@a, "Alice"}, {@b, "Bob"}])
      {s, group_id, _} = Core.form_group(s, [@a, @b], @a, %{@a => 1, @b => 2})

      # The client toggles the bits: tank off, DPS on.
      {s, _} = Core.set_role(s, @a, group_id, @a, 0x20)
      {s, _} = Core.set_role(s, @a, group_id, @a, 0x80)
      assert role_flags(s, group_id) == %{@a => 0x80, @b => 0x40}
    end

    test "group_info_of tells the finder who is in a group and who leads" do
      s = group_of_two()
      info = Core.group_info_of(s, @b)
      assert info.leader == @a
      assert Enum.map(info.members, & &1.cid) == [@a, @b]
      assert Enum.all?(info.members, & &1.online)
      assert Core.group_info_of(s, @c) == nil
    end
  end

  # Alice (30) and Bob (10) in a group.
  defp mentoring_group do
    s =
      Core.new()
      |> online(@a, "Alice", level: 30)
      |> online(@b, "Bob", level: 10)
      |> online(@c, "Cara", level: 40)

    {s, _} = Core.invite(s, @a, "bob", 0)
    {s, _} = Core.invite_response(s, @b, Core.group_of(s, @a), true)
    s
  end

  describe "mentoring" do
    test "a member mentors a lower-level one: the group hears it and the mentor is scaled" do
      s = mentoring_group()
      group_id = Core.group_of(s, @a)
      {s, out} = Core.mentor(s, @a, group_id, @b)

      for cid <- [@a, @b] do
        assert [%ServerGroupMentor{mentor: {_, @a}, mentee: {_, @b}, cancel: false}] =
                 sent(out, cid, ServerGroupMentor)
      end

      assert {:mentor_level, @a, 10} in out

      # A member who joins later sees it in the mentor's GroupCharacter.
      {_s, out} = Core.player_online(s, @a, info("Alice", level: 30, guid: 77, world_id: 51))
      assert {:mentor_level, @a, 10} in out
    end

    test "only a lower-level, other member of the group can be mentored" do
      s = mentoring_group()
      group_id = Core.group_of(s, @a)

      {_s, out} = Core.mentor(s, @b, group_id, @a)
      assert [%ServerGroupActionResult{result: 17}] = sent(out, @b, ServerGroupActionResult)

      {_s, out} = Core.mentor(s, @a, group_id, @a)
      assert [%ServerGroupActionResult{result: 19}] = sent(out, @a, ServerGroupActionResult)

      {_s, out} = Core.mentor(s, @a, group_id, @c)
      assert [%ServerGroupActionResult{result: 17}] = sent(out, @a, ServerGroupActionResult)
      refute Enum.any?(out, &match?({:mentor_level, _, _}, &1))
    end

    test "either side cancels it, and leaving the group ends it" do
      s = mentoring_group()
      group_id = Core.group_of(s, @a)
      {s, _} = Core.mentor(s, @a, group_id, @b)

      {s2, out} = Core.cancel_mentoring(s, @b, group_id)
      assert [%ServerGroupMentor{cancel: true}] = sent(out, @a, ServerGroupMentor)
      assert {:mentor_level, @a, nil} in out
      {_s, out} = Core.cancel_mentoring(s2, @a, group_id)
      assert out == []

      {_s, out} = Core.leave(s, @b, group_id, false)
      assert {:mentor_level, @a, nil} in out
    end

    test "the mentee logging out ends it" do
      s = mentoring_group()
      group_id = Core.group_of(s, @a)
      {s, _} = Core.mentor(s, @a, group_id, @b)
      {_s, out} = Core.player_offline(s, @b)
      assert {:mentor_level, @a, nil} in out
    end
  end

  describe "a member's unit has another id in the next world" do
    test "the target marker it carries follows it, and both members are told" do
      s = group_of_two()
      {s, _} = Core.mark(s, @a, 3, 2001)
      {s, _} = Core.player_online(s, @b, info("Bob", guid: 2001))
      {s, out} = Core.player_online(s, @b, info("Bob", guid: 2002, world_id: 51))

      group_id = Core.group_of(s, @a)
      assert s.groups[group_id].markers == %{3 => 2002}

      for cid <- [@a, @b] do
        assert [%{group_id: ^group_id, marker: 3, unit_id: 2002}] = sent(out, cid, ServerGroupMarkUnit)
      end
    end

    test "it follows as well when the member comes back on another connection" do
      s = group_of_two()
      {s, _} = Core.player_online(s, @b, info("Bob", guid: 2001))
      {s, _} = Core.mark(s, @a, 3, 2001)
      {s, _} = Core.player_offline(s, @b)
      other = spawn_link(fn -> Process.sleep(:infinity) end)
      {s, out} = Core.player_online(s, @b, info("Bob", guid: 2002, connection: other))

      assert s.groups[Core.group_of(s, @a)].markers == %{3 => 2002}
      assert [%{marker: 3, unit_id: 2002}] = sent(out, @a, ServerGroupMarkUnit)
      # Their own client learns the markers from ServerGroupJoin.
      assert sent(out, @b, ServerGroupMarkUnit) == []
      assert [%{group: %{markers: [{3, 2002}]}}] = sent(out, @b, ServerGroupJoin)
    end

    test "without a marker on them, or on another unit, nothing is sent" do
      s = group_of_two()
      {s, _} = Core.mark(s, @a, 3, 9999)
      {s, _} = Core.player_online(s, @b, info("Bob", guid: 2001))
      {s, out} = Core.player_online(s, @b, info("Bob", guid: 2002, world_id: 51))
      assert s.groups[Core.group_of(s, @a)].markers == %{3 => 9999}
      assert sent(out, @a, ServerGroupMarkUnit) == []
    end
  end
end
