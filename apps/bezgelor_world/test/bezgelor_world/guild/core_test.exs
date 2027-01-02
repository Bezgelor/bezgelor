defmodule BezgelorWorld.Guild.CoreTest do
  @moduledoc """
  The guild rules as pure state transitions: registering, invitations, leaving,
  kicking, ranks and their permissions, promotion and demotion, leadership,
  the guild's properties, perks and influence, elections, presence. Each
  refusal is a result for the requester and an unchanged state.
  """
  use ExUnit.Case, async: true

  import Bitwise
  import BezgelorWorld.GuildFixtures

  alias BezgelorProtocol.Packets.World.Guild.Messages, as: P
  alias BezgelorProtocol.PacketWriter
  alias BezgelorWorld.Guild.{Core, Permissions, Types}

  # Characters: 1 leader, 2 council, 3 member of guild 7; 4, 5 outsiders; 6 other faction.
  defp setup_state(opts \\ []) do
    chars = Map.put(chars(), 6, %{name: "Char6", sex: 0, class: 1, path: 0, level: 20, faction: 167, last_online: nil})
    state(Keyword.merge([chars: chars], opts))
  end

  defp target(cid, faction \\ 166), do: %{character_id: cid, name: "Char#{cid}", faction: faction}

  # Members 1..n of one guild: 1 the leader, the rest at the lowest rank. Ids from 1000 up
  # stand in for characters the core has no facts about (the size checks need none).
  defp members(n),
    do:
      Map.new(
        Enum.concat(1..min(n, 40), 1000..(1000 + n - 41)//1),
        &{&1, if(&1 == 1, do: 0, else: 9)}
      )

  defp refused?(effects, cid, result), do: result in results(sent(effects, cid))

  describe "registering" do
    @req %{
      type: 1,
      name: "New Guild",
      master_title: "Boss",
      council_title: "Officer",
      member_title: "Grunt",
      standard: %{
        background: %{id: 4, ramps: [0, 0, 0]},
        foreground: %{id: 5, ramps: [0, 0, 0]},
        scan_lines: %{id: 6, ramps: [0, 0, 0]}
      }
    }

    test "a valid request passes" do
      assert :ok = Core.check_register(setup_state(), 4, @req)
    end

    test "a player may be in one guild but five circles" do
      state = setup_state()
      assert {:error, :at_max_guild_count, _} = Core.check_register(state, 1, @req)

      circle = %{@req | type: 2, name: "Circle"}
      assert :ok = Core.check_register(state, 1, circle)

      state =
        Enum.reduce(10..14, state, fn id, st ->
          Core.add_guild(st, guild(id, type: 2, name: "Circle #{id}", members: %{4 => 0}))
        end)

      assert {:error, :at_max_circle_count, _} = Core.check_register(state, 4, circle)
    end

    test "war parties, arena teams and communities have their own limits" do
      assert Types.at_max_result(3) == :max_war_party_count
      assert Types.at_max_result(5) == :max_arena_team_count
      assert Types.at_max_result(7) == :at_max_community_count
    end

    test "names are checked and unique per type, case-insensitively" do
      state = setup_state()
      assert {:error, :invalid_guild_name, _} = Core.check_register(state, 4, %{@req | name: "x"})
      assert {:error, :invalid_guild_name, _} = Core.check_register(state, 4, %{@req | name: "Bad  Name"})
      assert {:error, :invalid_guild_name, _} = Core.check_register(state, 4, %{@req | name: String.duplicate("a", 31)})
      assert {:error, :guild_name_unavailable, _} = Core.check_register(state, 4, %{@req | name: "tank commanders"})
      # the same name as a circle is fine
      assert :ok = Core.check_register(state, 4, %{@req | type: 2, name: "tank commanders"})
    end

    test "rank titles and the holomark are checked" do
      state = setup_state()
      assert {:error, :invalid_rank_name, _} = Core.check_register(state, 4, %{@req | master_title: ""})
      assert {:error, :invalid_rank_name, _} = Core.check_register(state, 4, %{@req | member_title: String.duplicate("m", 17)})

      bad = put_in(@req.standard.background.id, 999_999)
      assert {:error, :invalid_standard, _} = Core.check_register(state, 4, bad)

      # a foreground part in the background slot
      wrong_slot = put_in(@req.standard.background.id, 5)
      assert {:error, :invalid_standard, _} = Core.check_register(state, 4, wrong_slot)
    end

    test "a created guild tells the founder and makes it the nameplate" do
      guild = guild(9, name: "Fresh", members: %{4 => 0})
      {state, effects} = Core.created(Core.put_chars(Core.new(), chars()), guild, chars(), now())

      assert :you_created in results(sent(effects, 4))
      assert [%P.Join{nameplate: true}] = Enum.filter(sent(effects, 4), &match?(%P.Join{}, &1))
      assert Enum.any?(sent(effects, 4), &match?(%P.Roster{}, &1))
      assert {:persist, {:affiliation, 4, 9}} in effects
      assert {:nameplate, 4} in effects
      assert state.affiliation[4] == 9
      assert {:progress, 4, {:guild_joined, 1}} in effects
    end
  end

  describe "invitations" do
    test "the invitee gets the invite, the inviter is told it was sent" do
      {state, effects} = Core.invite(setup_state(), 2, 7, target(4), false, now())

      assert [%P.Invite{inviter: "Char2", guild_name: "Tank Commanders", type: 1}] =
               Enum.filter(sent(effects, 4), &match?(%P.Invite{}, &1))

      assert :invite_sent in results(sent(effects, 2))
      assert state.invites[4].guild_id == 7
    end

    test "a rank without Invite is refused" do
      {state, effects} = Core.invite(setup_state(), 3, 7, target(4), false, now())
      assert refused?(effects, 3, :rank_lacks_sufficient_permissions)
      assert state.invites == %{}
    end

    test "an unknown player, a member, a full guild, a pending invite" do
      s = setup_state()
      {_, e} = Core.invite(s, 2, 7, nil, false, now())
      assert refused?(e, 2, :unknown_character)

      {_, e} = Core.invite(s, 2, 7, target(3), false, now())
      assert refused?(e, 2, :already_a_member)

      {s2, _} = Core.invite(s, 2, 7, target(4), false, now())
      {_, e} = Core.invite(s2, 1, 7, target(4), false, now())
      assert refused?(e, 1, :character_already_has_a_guild_invite)

      full =
        Core.new()
        |> Core.put_chars(chars(50))
        |> Core.add_guild(guild(7, members: members(Types.max_members(1))))

      {_, e} = Core.invite(full, 1, 7, target(45), false, now())
      assert refused?(e, 1, :cannot_invite_guild_full)
      # "Can't invite $1n. The $2n has too many members.": the first is the packet's name
      assert [%P.Result{target_name: "Char45"}] = sent(e, 1)
    end

    # The other faction is refused only with the switch off (GuildCrossFactionOffTest).
    test "a guild crosses factions: a player of the other faction is invited and joins" do
      {s, e} = Core.invite(setup_state(), 2, 7, target(6, 167), false, now())
      refute refused?(e, 2, :privilege_restricted)
      assert :invite_sent in results(sent(e, 2))
      assert Enum.any?(sent(e, 6), &match?(%P.Invite{type: 1}, &1))

      {s, e} = Core.respond_invite(s, 6, true, now())
      assert :you_joined in results(sent(e, 6))
      assert Map.has_key?(guild_in(s).members, 6)
    end

    # Arena teams and communities are locked the same way (Types.faction_locked?/1, tested there).
    test "a war party stays to one faction" do
      s =
        Core.new()
        |> Core.put_chars(chars())
        |> Core.add_guild(guild(7, type: 3, name: "Pvp", members: %{1 => 0}))

      {_, e} = Core.invite(s, 1, 7, target(5), false, now())
      assert :invite_sent in results(sent(e, 1))

      {s, e} = Core.invite(s, 1, 7, target(6, 167), false, now())
      assert refused?(e, 1, :privilege_restricted)
      assert s.invites == %{}
    end

    test "circles cross factions" do
      s = Core.new() |> Core.put_chars(chars()) |> Core.add_guild(guild(7, type: 2, name: "Social", members: %{1 => 0}))
      {s, e} = Core.invite(s, 1, 7, target(6, 167), false, now())
      assert Enum.any?(sent(e, 6), &match?(%P.Invite{type: 2}, &1))
      assert s.invites[6]
    end

    test "a player who is at their limit can't be invited" do
      s = setup_state()
      {_, e} = Core.invite(s, 2, 7, target(3), false, now())
      assert refused?(e, 2, :already_a_member)

      other = Core.add_guild(s, guild(8, name: "Other", members: %{4 => 0}))
      {_, e} = Core.invite(other, 2, 7, target(4), false, now())
      assert refused?(e, 2, :character_cannot_join_more_guilds)
    end

    test "an ignored inviter is told it was sent, the invitee never hears" do
      {state, effects} = Core.invite(setup_state(), 2, 7, target(4), true, now())
      assert :invite_sent in results(sent(effects, 2))
      assert sent(effects, 4) == []
      assert state.invites == %{}
    end

    test "accepting joins at the lowest rank and tells everyone" do
      s = setup_state()
      {s, _} = Core.invite(s, 2, 7, target(4), false, now())
      {s, effects} = Core.respond_invite(s, 4, true, now())

      assert guild_in(s).members[4].rank == 9
      assert 7 in Core.guild_ids(s, 4)
      # Each member reads once that they joined, not the inviter alone; the one who joined reads their own line.
      for member <- [1, 2, 3] do
        assert [%P.Result{target_name: "Char4"}] =
                 for(
                   %P.Result{} = r <- sent(effects, member),
                   :invite_accepted in results([r]),
                   do: r
                 )
      end

      assert :you_joined in results(sent(effects, 4))
      refute :invite_accepted in results(sent(effects, 4))
      refute :invite_accepted in results(broadcast(effects))
      assert Enum.any?(broadcast(effects), &match?(%P.MemberChange{}, &1))
      assert {:member, 7, 4, %{rank: 9}} = Enum.find(ops(effects), &match?({:member, _, 4, _}, &1))
      assert [%{type: 3, character_id: 4}] = events(effects)
      assert s.affiliation[4] == 7
      assert s.invites == %{}
    end

    test "an inviter who left the guild since is told too" do
      {s, _} = Core.invite(setup_state(), 2, 7, target(4), false, now())
      {s, _} = Core.quit(s, 2, 7, now())
      {_, effects} = Core.respond_invite(s, 4, true, now())
      assert :invite_accepted in results(sent(effects, 2))
      assert :invite_accepted in results(sent(effects, 3))
    end

    test "declining tells the inviter and joins nothing" do
      s = setup_state()
      {s, _} = Core.invite(s, 2, 7, target(4), false, now())
      {s, effects} = Core.respond_invite(s, 4, false, now())

      assert :invite_declined in results(sent(effects, 2))
      refute Map.has_key?(guild_in(s).members, 4)
      assert s.invites == %{}
    end

    test "an answer with no invite, and an answer after it expired" do
      {_, e} = Core.respond_invite(setup_state(), 4, true, now())
      assert refused?(e, 4, :no_pending_invites)

      {s, _} = Core.invite(setup_state(), 2, 7, target(4), false, now())
      late = DateTime.add(now(), Core.invite_seconds() + 1, :second)
      {s, e} = Core.respond_invite(s, 4, true, late)
      assert refused?(e, 4, :pending_invite_expired)
      refute Map.has_key?(guild_in(s).members, 4)
    end

    test "expiry drops invites and tells the invitee" do
      {s, _} = Core.invite(setup_state(), 2, 7, target(4), false, now())
      {s, e} = Core.expire_invites(s, now())
      assert s.invites != %{}
      assert e == []

      {s, e} = Core.expire_invites(s, DateTime.add(now(), Core.invite_seconds(), :second))
      assert s.invites == %{}
      assert refused?(e, 4, :pending_invite_expired)
    end

    test "the guild filling up while the invite waited" do
      s =
        Core.new()
        |> Core.put_chars(chars(50))
        |> Core.add_guild(guild(7, members: members(Types.max_members(1) - 1)))

      {s, _} = Core.invite(s, 1, 7, target(45), false, now())
      s = put_in(s.guilds[7].members[46], %{rank: 9, note: "", plot: -1, recruitment: 0, joined_at: now(), withdraw: nil})
      {_, e} = Core.respond_invite(s, 45, true, now())
      assert refused?(e, 45, :cannot_invite_guild_full)
      assert [%P.Result{target_name: "Char45"}] = sent(e, 45)
    end

    test "a guild of 41 is not full: a 42nd member is invited and joins" do
      s =
        Core.new() |> Core.put_chars(chars(50)) |> Core.add_guild(guild(7, members: members(41)))

      {s, e} = Core.invite(s, 1, 7, target(45), false, now())
      assert :invite_sent in results(sent(e, 1))
      refute refused?(e, 1, :cannot_invite_guild_full)

      {s, e} = Core.respond_invite(s, 45, true, now())
      assert :you_joined in results(sent(e, 45))
      assert map_size(guild_in(s).members) == 42

      assert %P.MemberChange{member_count: 42} =
               Enum.find(broadcast(e), &match?(%P.MemberChange{}, &1))
    end

    test "a guild fills up to 500 members and no further" do
      assert Types.max_members(1) == 500

      s =
        Core.new()
        |> Core.put_chars(chars(50))
        |> Core.add_guild(guild(7, members: members(499)))

      {s, e} = Core.invite(s, 1, 7, target(45), false, now())
      assert :invite_sent in results(sent(e, 1))

      {s, e} = Core.respond_invite(s, 45, true, now())
      assert :you_joined in results(sent(e, 45))
      assert map_size(guild_in(s).members) == 500

      assert %P.MemberChange{member_count: 500} =
               Enum.find(broadcast(e), &match?(%P.MemberChange{}, &1))

      {s, e} = Core.invite(s, 1, 7, target(46), false, now())
      assert refused?(e, 1, :cannot_invite_guild_full)
      assert s.invites == %{}
      assert map_size(guild_in(s).members) == 500
    end

    test "a circle takes a 21st member and fills up to 500" do
      for before <- [20, 499] do
        s =
          Core.new()
          |> Core.put_chars(chars(50))
          |> Core.add_guild(guild(7, type: 2, name: "Social", members: members(before)))

        {s, e} = Core.invite(s, 1, 7, target(45), false, now())
        assert :invite_sent in results(sent(e, 1))

        {s, e} = Core.respond_invite(s, 45, true, now())
        assert :you_joined in results(sent(e, 45))
        assert map_size(guild_in(s).members) == before + 1

        if before == 499 do
          {s, e} = Core.invite(s, 1, 7, target(46), false, now())
          assert refused?(e, 1, :cannot_invite_guild_full)
          assert s.invites == %{}
        end
      end
    end

    # The client silently drops a roster over about 89,700 bytes (in game: 89,680 bytes
    # showed, 89,754 did not). Encoded here as the server sends it.
    for {type, name} <- [{1, "guild"}, {2, "circle"}] do
      test "a full #{name}'s roster fits the client's limit with the longest names and notes" do
        roster_fits(unquote(type))
      end
    end

    defp roster_fits(type) do
      full = Types.max_members(type)

      name = fn id ->
        "Longestnamesix" <> for(k <- 9..0//-1, into: "", do: <<?a + rem(div(id, 26 ** k), 26)>>)
      end

      chars =
        Map.new(
          1..full,
          &{&1,
           %{
             name: name.(&1),
             sex: 0,
             class: 1,
             path: 0,
             level: 50,
             faction: 166,
             last_online: nil
           }}
        )

      g = guild(7, type: type, members: Map.new(1..full, &{&1, if(&1 == 1, do: 0, else: 9)}))

      g = %{
        g
        | members:
            Map.new(g.members, fn {cid, m} -> {cid, %{m | note: String.duplicate("n", 32)}} end)
      }

      s = Core.new() |> Core.put_chars(chars) |> Core.add_guild(g)

      assert Enum.all?(Map.values(chars), &(String.length(&1.name) == 24))
      roster = Core.roster(s, guild_in(s), now())
      assert length(roster.members) == full
      {:ok, writer} = P.Roster.write(roster, PacketWriter.new())
      bytes = byte_size(PacketWriter.to_binary(writer))
      assert bytes < 89_600, "a #{full}-member roster is #{bytes} bytes"
    end

    test "other guild types keep their sizes" do
      for {type, size} <- [{3, 30}, {7, 20}] do
        s =
          Core.new()
          |> Core.put_chars(chars(50))
          |> Core.add_guild(guild(7, type: type, name: "Social", members: members(size)))

        {_, e} = Core.invite(s, 1, 7, target(45), false, now())
        assert refused?(e, 1, :cannot_invite_guild_full)
      end
    end
  end

  describe "leaving and kicking" do
    test "a member quits: gone, told, the others told" do
      {s, e} = Core.quit(setup_state(), 3, 7, now())

      refute Map.has_key?(guild_in(s).members, 3)
      assert Core.guild_ids(s, 3) == []
      assert :you_quit in results(sent(e, 3))
      assert Enum.any?(sent(e, 3), &match?(%P.Remove{id: 7}, &1))
      assert Enum.any?(broadcast(e), &match?(%P.MemberRemove{member: {1, 3}}, &1))
      assert :member_quit in results(broadcast(e))
      assert {:delete_member, 7, 3} in ops(e)
      assert [%{type: 4, character_id: 3}] = events(e)
    end

    test "the leader can't leave" do
      {s, e} = Core.quit(setup_state(), 1, 7, now())
      assert refused?(e, 1, :guildmaster_cannot_leave_guild)
      assert Map.has_key?(guild_in(s).members, 1)
    end

    test "a non-member can't quit" do
      {_, e} = Core.quit(setup_state(), 4, 7, now())
      assert refused?(e, 4, :not_in_that_guild)
    end

    test "kicking needs the permission and a lower rank" do
      s = setup_state()
      {s1, e} = Core.kick(s, 2, 7, "Char3", now())
      refute Map.has_key?(guild_in(s1).members, 3)
      assert :kicked_you in results(sent(e, 3))
      assert :kicked_member in results(broadcast(e))

      {_, e} = Core.kick(s, 3, 7, "Char2", now())
      assert refused?(e, 3, :rank_lacks_sufficient_permissions)

      {_, e} = Core.kick(s, 2, 7, "Char1", now())
      assert refused?(e, 2, :cannot_kick_higher_or_equal_ranked_member)

      {_, e} = Core.kick(s, 1, 7, "Nobody", now())
      assert refused?(e, 1, :character_not_in_your_guild)
    end

    test "a peer can't be kicked" do
      s = put_in(setup_state().guilds[7].members[3].rank, 1)
      {_, e} = Core.kick(s, 2, 7, "Char3", now())
      assert refused?(e, 2, :cannot_kick_higher_or_equal_ranked_member)
    end

    test "the nameplate falls back to another guild, or goes" do
      s =
        setup_state()
        |> Core.add_guild(guild(8, type: 2, name: "Circle", members: %{3 => 9}))
        |> Core.put_affiliation(3, 7)

      {s, e} = Core.quit(s, 3, 7, now())
      assert s.affiliation[3] == 8
      assert {:affiliation, 3, 8} in ops(e)
      assert {:nameplate, 3} in e

      {s, e} = Core.quit(s, 3, 8, now())
      refute Map.has_key?(s.affiliation, 3)
      assert {:nameplate, 3} in e
    end
  end

  describe "disbanding" do
    test "only the leader, and every member is told" do
      s = setup_state()
      {_, e} = Core.disband(s, 2, 7, now())
      assert refused?(e, 2, :rank_lacks_sufficient_permissions)

      {s2, e} = Core.disband(s, 1, 7, now())
      assert s2.guilds == %{}
      assert Core.guild_ids(s2, 3) == []
      for cid <- [1, 2, 3], do: assert(:guild_disbanded in results(sent(e, cid)))
      for cid <- [1, 2, 3], do: assert(Enum.any?(sent(e, cid), &match?(%P.Remove{id: 7}, &1)))
      assert {:disband, 7} in ops(e)
      assert Enum.any?(e, &match?({:disbanded, %{id: 7}}, &1))
      # the name is free again
      assert :ok = Core.check_register(s2, 4, %{type: 1, name: "Tank Commanders", master_title: "A", council_title: "B", member_title: "C", standard: %{background: %{id: 4, ramps: [0, 0, 0]}, foreground: %{id: 5, ramps: [0, 0, 0]}, scan_lines: %{id: 6, ramps: [0, 0, 0]}}})
    end
  end

  describe "promotion and demotion" do
    test "promote moves a member up one existing rank" do
      s = put_in(setup_state().guilds[7].members[3].rank, 9)
      s = Core.rank_add(s, 1, 7, 5, "Veteran", 0x800) |> elem(0)

      {s, e} = Core.promote(s, 2, 7, "Char3", now())
      assert guild_in(s).members[3].rank == 5
      assert :promoted_member in results(broadcast(e))
      assert [%{type: 5, character_id: 3, item_id: 9, amount: 5}] = events(e)

      {s, _} = Core.promote(s, 2, 7, "Char3", now())
      assert guild_in(s).members[3].rank == 1
    end

    test "promotion never makes a second leader" do
      s = setup_state()
      {s1, e} = Core.promote(s, 1, 7, "Char2", now())
      assert refused?(e, 1, :cannot_promote)
      assert guild_in(s1).members[2].rank == 1
    end

    test "you can't promote your own rank or above, or without the permission" do
      s = setup_state()
      {_, e} = Core.promote(s, 2, 7, "Char1", now())
      assert refused?(e, 2, :cannot_promote)
      {_, e} = Core.promote(s, 3, 7, "Char3", now())
      assert refused?(e, 3, :rank_lacks_sufficient_permissions)
    end

    test "demote moves a member down; the lowest can't go lower" do
      s = setup_state()
      {s1, e} = Core.demote(s, 1, 7, "Char2", now())
      assert guild_in(s1).members[2].rank == 9
      assert :demoted_member in results(broadcast(e))

      {_, e} = Core.demote(s, 1, 7, "Char3", now())
      assert refused?(e, 1, :cannot_demote_lowest_rank)
      {_, e} = Core.demote(s, 2, 7, "Char1", now())
      assert refused?(e, 2, :cannot_demote)
    end
  end

  describe "leadership" do
    test "make leader swaps the leader and the council rank" do
      {s, e} = Core.make_leader(setup_state(), 1, 7, "Char2", now())
      g = guild_in(s)
      assert g.leader_id == 2
      assert g.members[2].rank == 0
      assert g.members[1].rank == 1
      assert :promoted_to_guild_master in results(broadcast(e))
      assert {:guild, 7, %{leader_id: 2}} in Enum.map(ops(e), fn {:guild, id, a} -> {:guild, id, a}; other -> other end)
    end

    test "only the leader, and not oneself" do
      s = setup_state()
      {_, e} = Core.make_leader(s, 2, 7, "Char3", now())
      assert refused?(e, 2, :rank_lacks_sufficient_permissions)
      {_, e} = Core.make_leader(s, 1, 7, "Char1", now())
      assert refused?(e, 1, :member_already_guild_master)
      {_, e} = Core.make_leader(s, 1, 7, "Nobody", now())
      assert refused?(e, 1, :character_not_in_your_guild)
    end

    test "a game master can hand over to anyone" do
      s = setup_state()
      {s, _} = Core.transfer_leadership(s, guild_in(s), 3, "admin", now())
      assert guild_in(s).leader_id == 3
      assert guild_in(s).members[3].rank == 0
      assert guild_in(s).members[1].rank == 1
    end
  end

  describe "ranks" do
    test "add: the next index, a new name, nothing permitted that the type lacks" do
      s = setup_state()
      {s1, e} = Core.rank_add(s, 1, 7, 3, "Scouts", 0xFFFFFFFF)

      rank = guild_in(s1).ranks[3]
      assert rank.name == "Scouts"
      # circles' officer chat, bit 0 and others a guild lacks are not there; all a guild has are
      assert rank.permissions == (Permissions.allowed(1) &&& 0xFFFFFFFE)
      assert :rank_created in results(broadcast(e))
      assert Enum.any?(broadcast(e), &match?(%P.RankChange{}, &1))

      {_, e} = Core.rank_add(s1, 1, 7, 3, "Other", 0)
      assert refused?(e, 1, :invalid_rank)
      {_, e} = Core.rank_add(s, 1, 7, 4, "scouts ", 0)
      assert refused?(e, 1, :invalid_rank_name)
      {s2, _} = Core.rank_add(s, 1, 7, 4, "Scouts", 0)
      {_, e} = Core.rank_add(s2, 1, 7, 5, "SCOUTS", 0)
      assert refused?(e, 1, :duplicate_rank_name)
      {_, e} = Core.rank_add(s, 1, 7, 10, "Too far", 0)
      assert refused?(e, 1, :invalid_rank)
      {_, e} = Core.rank_add(s, 2, 7, 4, "Council made", 0)
      assert refused?(e, 2, :rank_lacks_sufficient_permissions)
    end

    test "delete: only empty ranks between 2 and 8 below your own" do
      s = setup_state()
      {s, _} = Core.rank_add(s, 1, 7, 4, "Scouts", 0)

      {_, e} = Core.rank_delete(s, 1, 7, 9)
      assert refused?(e, 1, :cannot_delete_default_ranks)
      {_, e} = Core.rank_delete(s, 1, 7, 1)
      assert refused?(e, 1, :cannot_delete_default_ranks)
      {_, e} = Core.rank_delete(s, 1, 7, 6)
      assert refused?(e, 1, :invalid_rank)

      s_members = put_in(s.guilds[7].members[3].rank, 4)
      {_, e} = Core.rank_delete(s_members, 1, 7, 4)
      assert refused?(e, 1, :can_only_delete_empty_ranks)

      {s2, e} = Core.rank_delete(s, 1, 7, 4)
      refute Map.has_key?(guild_in(s2).ranks, 4)
      assert :rank_deleted in results(broadcast(e))
      assert {:delete_rank, 7, 4} in ops(e)
    end

    test "rename and permissions only touch ranks below yours, but the leader renames their own" do
      s = setup_state()
      {s1, e} = Core.rank_rename(s, 1, 7, 9, "Recruit")
      assert guild_in(s1).ranks[9].name == "Recruit"
      assert :rank_renamed in results(broadcast(e))

      {s0, e} = Core.rank_rename(s, 1, 7, 0, "Boss")
      assert guild_in(s0).ranks[0].name == "Boss"
      assert :rank_renamed in results(broadcast(e))
      assert {:rank, 7, 0, %{name: "Boss"}} in ops(e)

      renamer = put_in(s.guilds[7].ranks[1].permissions, Permissions.bit(:rename_rank))
      {_, e} = Core.rank_rename(renamer, 2, 7, 0, "Boss")
      assert refused?(e, 2, :can_only_modify_lower_ranks)
      {_, e} = Core.rank_rename(renamer, 2, 7, 1, "Officers")
      assert refused?(e, 2, :can_only_modify_lower_ranks)
      {s9, _} = Core.rank_rename(renamer, 2, 7, 9, "Recruit")
      assert guild_in(s9).ranks[9].name == "Recruit"

      {_, e} = Core.rank_rename(s, 2, 7, 9, "Recruit")
      assert refused?(e, 2, :rank_lacks_rank_rename_permission)

      {s2, e} = Core.rank_permissions(s, 1, 7, 1, Permissions.bit(:invite) ||| Permissions.bit(:kick) ||| 1)
      assert guild_in(s2).ranks[1].permissions == (Permissions.bit(:invite) ||| Permissions.bit(:kick))
      assert :rank_modified in results(broadcast(e))

      {_, e} = Core.rank_permissions(s, 1, 7, 0, 0)
      assert refused?(e, 1, :can_only_modify_lower_ranks)
      {_, e} = Core.rank_permissions(s, 2, 7, 9, 0)
      assert refused?(e, 2, :rank_lacks_sufficient_permissions)
    end

    test "a circle's rank can't have officer chat" do
      s = Core.new() |> Core.put_chars(chars()) |> Core.add_guild(guild(7, type: 2, name: "Circle", members: %{1 => 0, 2 => 9}))
      {s, _} = Core.rank_permissions(s, 1, 7, 9, 0xFFFFFFFF)
      mask = guild_in(s).ranks[9].permissions
      refute Permissions.has?(mask, :officer_chat)
      assert Permissions.has?(mask, :invite)
    end

    test "bank bits and limits are for lower ranks of a guild with a bank" do
      s = setup_state()
      bits = Permissions.put_tab(0, 0, %{limit_id: 3, visible: true, deposit: true})
      {s1, e} = Core.rank_bank_permissions(s, 1, 7, 9, bits)
      assert Permissions.tab(guild_in(s1).ranks[9].bank_permissions, 0) == %{visible: true, deposit: true, authenticator: false, limit_id: 3}
      assert :rank_modified in results(broadcast(e))

      {s2, _} = Core.rank_limit(s1, 1, 7, 9, :money_limit, 5000)
      assert guild_in(s2).ranks[9].money_limit == 5000
      {s3, _} = Core.rank_limit(s2, 1, 7, 9, :repair_limit, -1)
      assert guild_in(s3).ranks[9].repair_limit == -1

      {_, e} = Core.rank_limit(s, 2, 7, 9, :money_limit, 1)
      assert refused?(e, 2, :rank_lacks_sufficient_permissions)
      {_, e} = Core.rank_limit(s, 1, 7, 0, :money_limit, 1)
      assert refused?(e, 1, :can_only_modify_lower_ranks)

      circle = Core.new() |> Core.put_chars(chars()) |> Core.add_guild(guild(7, type: 2, name: "Circle", members: %{1 => 0, 2 => 9}))
      {_, e} = Core.rank_bank_permissions(circle, 1, 7, 9, bits)
      assert refused?(e, 1, :no_bank)
    end
  end

  describe "the guild's properties" do
    test "message of the day needs the permission and valid text" do
      s = setup_state()
      {s1, e} = Core.motd(s, 1, 7, "Raid at 8", now())
      assert guild_in(s1).motd == "Raid at 8"
      assert Enum.any?(broadcast(e), &match?(%P.Motd{text: "Raid at 8"}, &1))
      assert [%{type: 6, character_id: 1}] = events(e)

      {_, e} = Core.motd(s, 3, 7, "x", now())
      assert refused?(e, 3, :rank_lacks_sufficient_permissions)
      {_, e} = Core.motd(s, 1, 7, String.duplicate("m", 201), now())
      assert refused?(e, 1, :invalid_message_of_the_day)
    end

    test "info is the leader's" do
      s = setup_state()
      {s1, _} = Core.info(s, 1, 7, "We tank")
      assert guild_in(s1).info == "We tank"
      {_, e} = Core.info(s, 2, 7, "x")
      assert refused?(e, 2, :rank_lacks_sufficient_permissions)
      {_, e} = Core.info(s, 1, 7, String.duplicate("i", 401))
      assert refused?(e, 1, :invalid_guild_info)
    end

    test "the leader sets taxes and recruiting, and only those" do
      s = setup_state(flags: 8)
      {s1, e} = Core.set_flags(s, 1, 7, 0xFFFFFFFF)
      assert guild_in(s1).flags == (8 ||| 3)
      assert Enum.any?(broadcast(e), &match?(%P.Flags{flags: 11}, &1))
      {s2, _} = Core.set_flags(s1, 1, 7, 1)
      assert guild_in(s2).flags == (8 ||| 1)
      {_, e} = Core.set_flags(s, 2, 7, 1)
      assert refused?(e, 2, :rank_lacks_sufficient_permissions)
    end

    test "a member's note is their own" do
      {s, e} = Core.edit_note(setup_state(), 3, 7, "tank", now())
      assert guild_in(s).members[3].note == "tank"
      assert Enum.any?(broadcast(e), &match?(%P.MemberChange{member: %{note: "tank"}}, &1))
      {_, e} = Core.edit_note(setup_state(), 3, 7, String.duplicate("n", 33), now())
      assert refused?(e, 3, :invalid_member_note)
    end

    test "a forced rename lets the leader pick a new name once" do
      s = setup_state()
      {_, e} = Core.rename(s, 1, 7, "Fresh Name")
      assert refused?(e, 1, :rename_not_available)

      {flagged, _} = Core.force_rename(s, guild_in(s), "admin")
      {s1, e} = Core.rename(flagged, 1, 7, "Fresh Name")
      g = guild_in(s1)
      assert g.name == "Fresh Name"
      assert g.flags == 0
      assert Enum.any?(broadcast(e), &match?(%P.Rename{name: "Fresh Name"}, &1))
      assert {:nameplates, 7} in e
      assert s1.names[{1, "fresh name"}] == 7
      refute Map.has_key?(s1.names, {1, "tank commanders"})

      {_, e} = Core.rename(flagged, 2, 7, "Fresh Name")
      assert refused?(e, 2, :rank_lacks_sufficient_permissions)
      {_, e} = Core.rename(flagged, 1, 7, "x")
      assert refused?(e, 1, :invalid_guild_name)
    end

    test "bank tabs are renamed only when they exist" do
      s = setup_state(perks: %{36 => nil, 3 => nil})
      {s1, e} = Core.rename_bank_tab(s, 1, 7, 1, "Gear")
      assert Enum.at(guild_in(s1).bank_tab_names, 1) == "Gear"
      assert Enum.any?(broadcast(e), &match?(%P.BankTabRename{}, &1))

      {_, e} = Core.rename_bank_tab(s, 1, 7, 2, "Nope")
      assert refused?(e, 1, :not_a_bank_tab)
      {_, e} = Core.rename_bank_tab(s, 1, 7, 0, String.duplicate("t", 21))
      assert refused?(e, 1, :invalid_bank_tab_name)
      {_, e} = Core.rename_bank_tab(s, 3, 7, 0, "Gear")
      assert refused?(e, 3, :rank_lacks_sufficient_permissions)
    end

    test "the holomark costs influence" do
      s = setup_state(influence: 150)
      new = %{background: %{id: 7, ramps: [0, 0, 0]}, foreground: %{id: 25, ramps: [0, 0, 0]}, scan_lines: %{id: 6, ramps: [0, 0, 0]}}

      {s1, e} = Core.set_standard(s, 1, 7, new, now())
      assert guild_in(s1).standard == %{background: 7, foreground: 25, scan_lines: 6}
      assert guild_in(s1).influence == 50
      assert {:spend_influence, 7, 100} in ops(e)
      assert :standard_changed in results(broadcast(e))

      {_, e} = Core.set_standard(setup_state(influence: 50), 1, 7, new, now())
      assert refused?(e, 1, :insufficient_influence)
      {_, e} = Core.set_standard(s, 3, 7, new, now())
      assert refused?(e, 3, :rank_lacks_sufficient_permissions)
      {_, e} = Core.set_standard(s, 1, 7, put_in(new.background.id, 999_999), now())
      assert refused?(e, 1, :invalid_standard)
    end

    test "choosing the nameplate guild" do
      s = setup_state() |> Core.add_guild(guild(8, type: 2, name: "Circle", members: %{3 => 9}))
      s = Core.put_affiliation(s, 3, 7)
      {s1, e} = Core.set_affiliation(s, 3, 8)
      assert s1.affiliation[3] == 8
      assert {:nameplate, 3} in e
      {s2, e} = Core.set_affiliation(s1, 3, 8)
      assert s2 == s1
      assert e == []
      {_, e} = Core.set_affiliation(s, 4, 8)
      assert refused?(e, 4, :not_in_that_guild)
    end
  end

  describe "perks and influence" do
    test "buying a perk spends influence and unlocks it" do
      s = setup_state(influence: 150_000)
      {s1, e} = Core.purchase_perk(s, 1, 7, 36, [], now())

      assert guild_in(s1).perks == %{36 => nil}
      assert guild_in(s1).influence == 50_000
      assert Enum.any?(broadcast(e), &match?(%P.PerkUnlocked{perk: 36}, &1))
      assert Enum.any?(broadcast(e), &match?(%P.BankTabCount{count: 1}, &1))
      assert {:spend_influence, 7, 100_000} in ops(e)
      assert [%{type: 1, character_id: 36}] = events(e)
    end

    test "prerequisites, cost, rank and duplicates are checked" do
      s = setup_state(influence: 150_000)
      {_, e} = Core.purchase_perk(s, 1, 7, 3, [], now())
      assert refused?(e, 1, :requires_perk_purchase)
      {_, e} = Core.purchase_perk(setup_state(influence: 99_999), 1, 7, 36, [], now())
      assert refused?(e, 1, :insufficient_influence)
      {_, e} = Core.purchase_perk(s, 3, 7, 36, [], now())
      assert refused?(e, 3, :rank_lacks_sufficient_permissions)
      {_, e} = Core.purchase_perk(s, 1, 7, 99_999, [], now())
      assert refused?(e, 1, :perk_does_not_exist)

      {s2, _} = Core.purchase_perk(s, 1, 7, 36, [], now())
      {_, e} = Core.purchase_perk(s2, 1, 7, 36, [], now())
      assert refused?(e, 1, :perk_is_already_unlocked)

      # Flask of Experience (16) needs achievement 2948
      rich = setup_state(influence: 2_000_000)
      {_, e} = Core.purchase_perk(rich, 1, 7, 16, [], now())
      assert refused?(e, 1, :requires_achievement)
      {s3, _} = Core.purchase_perk(rich, 1, 7, 16, [2948], now())
      assert Map.has_key?(guild_in(s3).perks, 16)
    end

    test "a circle has no perks" do
      s = Core.new() |> Core.put_chars(chars()) |> Core.add_guild(guild(7, type: 2, name: "Circle", members: %{1 => 0}, influence: 1_000_000))
      {_, e} = Core.purchase_perk(s, 1, 7, 36, [], now())
      assert refused?(e, 1, :not_a_guild)
    end

    test "activation costs influence, lasts a day and ends" do
      s = setup_state(influence: 500_000, perks: %{10 => nil})
      {s1, e} = Core.activate_perk(s, 1, 7, 10, now())
      until = DateTime.add(now(), 86_400, :second)

      assert guild_in(s1).perks[10] == until
      assert guild_in(s1).influence == 350_000
      assert Enum.any?(broadcast(e), &match?(%P.PerkActivated{perk: 10, days: 1.0}, &1))

      {_, e} = Core.activate_perk(s1, 1, 7, 10, DateTime.add(now(), 60, :second))
      assert refused?(e, 1, :perk_is_already_active)

      {s2, e} = Core.expire_perks(s1, DateTime.add(until, 1, :second))
      assert guild_in(s2).perks[10] == nil
      assert Enum.any?(broadcast(e), &match?(%P.PerkDeactivated{perk: 10}, &1))
      assert {:perk, 7, 10, %{active_until: nil}} in ops(e)

      # a perk without an activation cost, one that isn't unlocked
      s5 = setup_state(influence: 500_000, perks: %{36 => nil})
      {_, e} = Core.activate_perk(s5, 1, 7, 36, now())
      assert refused?(e, 1, :perk_not_activateable)
      {_, e} = Core.activate_perk(setup_state(influence: 500_000), 1, 7, 10, now())
      assert refused?(e, 1, :requires_perk_purchase)
      {_, e} = Core.activate_perk(setup_state(influence: 10, perks: %{10 => nil}), 1, 7, 10, now())
      assert refused?(e, 1, :insufficient_influence)
    end

    test "earned influence stops at the day's allowance, which a new day renews" do
      s = setup_state(influence: 0)
      {s1, e} = Core.add_influence(s, 7, 1000, now())
      assert guild_in(s1).influence == 1000
      assert [%P.InfluenceAndMoney{influence: 1000, bonus_influence: 199_000}] = for(%P.InfluenceAndMoney{} = p <- broadcast(e), do: p)

      {s2, _} = Core.add_influence(s1, 7, 2_000_000, now())
      assert guild_in(s2).influence == 200_000
      # nothing more today: nothing saved, nothing sent
      assert {^s2, []} = Core.add_influence(s2, 7, 1000, now())

      # midnight changes nothing: the day ends at the server's daily reset, the quests' (10:00 UTC)
      reset = BezgelorWorld.Quest.QuestLog.next_reset(1, now())
      assert reset == ~U[2026-10-14 10:00:00Z]
      assert {^s2, []} = Core.add_influence(s2, 7, 1000, ~U[2026-10-14 00:00:00Z])
      assert {^s2, []} = Core.add_influence(s2, 7, 1000, DateTime.add(reset, -1, :microsecond))
      {s3, e} = Core.add_influence(s2, 7, 1000, reset)
      assert guild_in(s3).influence == 201_000
      assert {:data, 7, %{bonus_influence: 199_000, bonus_day: ~D[2026-10-14]}} in ops(e)
    end

    test "the client is shown the whole allowance again from the reset on, not from midnight" do
      {s, _} = Core.add_influence(setup_state(influence: 0), 7, 1000, now())

      for {at, left} <- [{~U[2026-10-14 09:59:59Z], 199_000}, {~U[2026-10-14 10:00:00Z], 200_000}] do
        {_, e} = Core.login(s, 1, at)
        assert [%P.Init{guilds: [%{bonus_influence: ^left}]}] = for(%P.Init{} = p <- sent(e, 1), do: p)
      end
    end

    test "earned influence stops at the cap, and a guild at the cap earns none" do
      almost = setup_state(influence: Types.influence_cap() - 10)
      {s1, e} = Core.add_influence(almost, 7, 1000, now())
      assert guild_in(s1).influence == 2_500_000
      assert {:add_influence, 7, 10, 2_500_000} in ops(e)
      assert {^s1, []} = Core.add_influence(s1, 7, 1000, now())

      # a circle earns nothing
      circle = Core.new() |> Core.put_chars(chars()) |> Core.add_guild(guild(7, type: 2, members: %{1 => 0}))
      assert {^circle, []} = Core.add_influence(circle, 7, 1000, now())
    end

    test "the client is shown the day's whole allowance until something is earned" do
      s = setup_state(influence: 0)
      {_, e} = Core.login(s, 1, now())
      assert [%P.Init{guilds: [%{bonus_influence: 200_000}]}] = for(%P.Init{} = p <- sent(e, 1), do: p)
    end

    test "a game master can set influence within 0 and the cap" do
      s = setup_state(influence: 100)
      {s1, _} = Core.admin_influence(s, guild_in(s), -500, "gm", now())
      assert guild_in(s1).influence == 0
      {s2, _} = Core.admin_influence(s, guild_in(s), 10_000_000, "gm", now())
      assert guild_in(s2).influence == Types.influence_cap()
    end
  end

  describe "guild achievements" do
    # Achievement 3972, "Guild: Band of Bandit Bashers": 2500 kills of target group 7806.
    # Achievement 2970, "Guild: The Quest for Greatness": 10000 quests by members.
    test "a member's kill counts for the guild, and the guild is told" do
      {s, e} = Core.member_probes(setup_state(), 7, [{:kill_group, 7806, 0, 1}], now())
      assert %{data0: 1, completed_at: nil} = guild_in(s).achievements[3972]
      # the tiers of the achievement (3972-3974) all count the same kills
      ops = for {:persist, {:achievement, _, id, %{data0: 1}}} <- e, do: id
      assert 3972 in ops
      assert [%BezgelorProtocol.Packets.World.ServerAchievementUpdate{achievements: entries}] = broadcast(e)
      # but the client is told the current one only (#2170)
      assert [3972] == for(%{achievement_id: id} <- entries, id in 3972..3974, do: id)
      assert events(e) == []
    end

    test "completing it is news in the event log" do
      s = setup_state(achievements: %{3972 => %{data0: 2499, data1: 0, completed_at: nil}})
      {s, e} = Core.member_probes(s, 7, [{:kill_group, 7806, 0, 1}], now())

      assert %{data0: 2500, completed_at: %DateTime{}} = guild_in(s).achievements[3972]
      assert [%{type: 0, character_id: 3972}] = events(e)

      # a completed achievement does not move again
      {s2, e2} = Core.member_probes(s, 7, [{:kill_group, 7806, 0, 1}], now())
      assert guild_in(s2).achievements[3972] == guild_in(s).achievements[3972]
      # nor is it sent again: the client would add its points twice (#2211)
      refute 3972 in for(%{achievements: entries} <- broadcast(e2), entry <- entries, do: entry.achievement_id)
    end

    test "quests by any member advance the quest achievement" do
      {s, _} = Core.member_probes(setup_state(), 7, [{:quest_any, 0, 0, 1}], now())
      assert guild_in(s).achievements[2970].data0 == 1
    end

    test "earned influence counts towards the influence achievements" do
      {s, _} = Core.add_influence(setup_state(), 7, 1000, now())
      # "The Influential" (2,500,000)
      assert guild_in(s).achievements[2955].data0 == 1000
    end

    # A guild of both factions earns the faction achievements of its leader's faction,
    # whoever made the kill. Achievement 4093 "Guild: Exile Nemesis" (kills of target
    # group 7916) needs a Dominion (166) guild, 4090 "Guild: Dominion Nemesis" (group 26)
    # an Exile (167) one (BaseFaction, prerequisite type 250).
    test "a guild of both factions earns its leader's faction achievements" do
      s = setup_state(members: %{1 => 0, 2 => 1, 3 => 9, 6 => 9})
      kills = [{:kill_group, 7916, 0, 1}, {:kill_group, 26, 0, 1}]

      # Dominion leader: the Exile member's kills count for Exile Nemesis only.
      {s, _} = Core.member_probes(s, 7, kills, now())
      assert guild_in(s).achievements[4093].data0 == 1
      refute Map.has_key?(guild_in(s).achievements, 4090)

      # The Exile member becomes leader: Dominion Nemesis counts from then on, Exile
      # Nemesis stops.
      {s, _} = Core.make_leader(s, 1, 7, "Char6", now())
      assert guild_in(s).leader_id == 6
      {s, _} = Core.member_probes(s, 7, kills, now())
      assert guild_in(s).achievements[4090].data0 == 1
      assert guild_in(s).achievements[4093].data0 == 1
    end

    test "a circle has none" do
      s = Core.new() |> Core.put_chars(chars()) |> Core.add_guild(guild(7, type: 2, members: %{1 => 0}))
      assert {^s, []} = Core.member_probes(s, 7, [{:kill_group, 7806, 0, 1}], now())
    end

    # An update announces each completed achievement in it as just earned, so a guild's completed
    # ones were granted again at every login (#2724). The list does not.
    test "login sends the guild's achievements to the member as the list, not as news" do
      alias BezgelorProtocol.Packets.World.{ServerAchievementList, ServerAchievementUpdate}

      done = %{data0: 2500, data1: 0, completed_at: now()}
      s = setup_state(achievements: %{3972 => done, 2970 => %{data0: 5, data1: 0, completed_at: nil}})

      {s, first} = Core.login(s, 3, now())
      {_, second} = Core.login(s, 3, now())

      for e <- [first, second] do
        assert [%ServerAchievementList{achievements: entries}] =
                 Enum.filter(sent(e, 3), &is_struct(&1, ServerAchievementList))

        assert [2970, 3972] == entries |> Enum.map(& &1.achievement_id) |> Enum.sort()
        refute Enum.any?(sent(e, 3) ++ broadcast(e), &is_struct(&1, ServerAchievementUpdate))
      end
    end

    test "joining counts as the personal achievement for that guild type" do
      alias BezgelorWorld.Progress.Engine
      assert Engine.probes({:guild_joined, 1}) == [{:guild_joined, 1, 0, 1}]
      assert BezgelorData.AchievementIndex.lookup(:guild_joined, 1) |> Enum.map(& &1.def.id) == [4883]
      assert BezgelorData.AchievementIndex.lookup(:guild_joined, 2) |> Enum.map(& &1.def.id) == [4884]
    end
  end

  describe "bank changes seen by the guild" do
    test "money and a member's withdrawals are cached and announced" do
      s = setup_state()
      w = %{day: ~D[2026-10-13], money: 5, tabs: [1], repair: 2}
      {s1, e} = Core.bank_changed(s, 7, %{money: 1234, member: {3, w}}, now())

      assert guild_in(s1).money == 1234
      assert guild_in(s1).members[3].withdraw == w
      assert Enum.any?(broadcast(e), &match?(%P.InfluenceAndMoney{money: 1234}, &1))
      assert Enum.any?(sent(e, 3), &match?(%P.BankWithdraw{withdraw: %{money: 5, repair: 2}}, &1))
    end
  end

  describe "recruitment" do
    test "the description, minimum level, classification and class demands" do
      s = setup_state()
      {s1, e} = Core.recruitment(s, 1, 7, :description, "Join us")
      assert guild_in(s1).recruit_description == "Join us"
      assert Enum.any?(broadcast(e), &match?(%P.RecruitmentGuildDescription{text: "Join us"}, &1))

      {s2, _} = Core.recruitment(s1, 1, 7, :min_level, 20)
      assert guild_in(s2).recruit_min_level == 20
      {s3, _} = Core.recruitment(s2, 1, 7, :classification, 2)
      assert guild_in(s3).classification == 2
      {s4, e} = Core.recruitment(s3, 1, 7, :demand, {1, 0, 3})
      assert Core.demand_map(guild_in(s4).recruit_demands)[{1, :assault}] == 3
      assert Enum.any?(broadcast(e), &match?(%P.RecruitmentGuildDemands{}, &1))
      # class 6 doesn't exist
      {s5, _} = Core.recruitment(s4, 1, 7, :demand, {6, 0, 1})
      assert s5 == s4

      {_, e} = Core.recruitment(s, 3, 7, :description, "x")
      assert refused?(e, 3, :rank_lacks_sufficient_permissions)
    end

    test "a member sets their own availability" do
      {s, e} = Core.availability(setup_state(), 3, 7, 1)
      assert guild_in(s).members[3].recruitment == 4
      assert Enum.any?(sent(e, 3), &match?(%P.RecruitmentAvailability{availability: 4}, &1))
    end
  end

  describe "elections" do
    test "nominate, vote, and a majority of the voters makes the leader" do
      # 1 leader (no vote), 2, 3, 4 hold Vote through a custom rank
      members = %{1 => 0, 2 => 2, 3 => 2, 4 => 2}
      s = Core.new() |> Core.put_chars(chars()) |> Core.add_guild(guild(7, members: members))
      s = put_in(s.guilds[7].ranks[2], %{name: "Elder", permissions: Permissions.bit(:vote) ||| Permissions.bit(:member_chat), bank_permissions: 0, money_limit: 0, repair_limit: 0})
      # the leader holds Vote too (all permissions): voters are 1, 2, 3, 4 -> 3 needed

      {s, e} = Core.nominate_or_vote(s, 2, 7, "Char3", now())
      assert :vote_started in results(broadcast(e))
      assert guild_in(s).election.candidate == 3
      assert guild_in(s).leader_id == 1

      {_, e} = Core.nominate_or_vote(s, 2, 7, "Char3", now())
      assert refused?(e, 2, :already_cast_a_vote)
      {_, e} = Core.nominate_or_vote(s, 4, 7, "Char4", now())
      assert refused?(e, 4, :vote_already_in_progress)

      {s, e} = Core.nominate_or_vote(s, 4, 7, "Char3", now())
      assert :voted in results(sent(e, 4))
      assert guild_in(s).leader_id == 1

      {s, e} = Core.nominate_or_vote(s, 1, 7, "Char3", now())
      assert guild_in(s).leader_id == 3
      assert guild_in(s).members[3].rank == 0
      assert :vote_passed in results(broadcast(e))
      assert guild_in(s).election == nil
    end

    test "a vote open too long lapses, and another can't start right after one" do
      members = %{1 => 0, 2 => 1, 3 => 9, 4 => 1}
      s = Core.new() |> Core.put_chars(chars()) |> Core.add_guild(guild(7, members: members))
      {s, _} = Core.nominate_or_vote(s, 2, 7, "Char3", now())
      assert guild_in(s).election

      later = DateTime.add(now(), 86_401, :second)
      {_, e} = Core.nominate_or_vote(s, 4, 7, "Char4", later)
      # the old election lapsed; a new one may start
      assert :vote_started in results(broadcast(e))

      # after a passed vote the cooldown holds
      s = put_in(s.guilds[7].last_vote_at, now())
      s = put_in(s.guilds[7].election, nil)
      {_, e} = Core.nominate_or_vote(s, 2, 7, "Char3", DateTime.add(now(), 3600, :second))
      assert refused?(e, 2, :vote_too_recent_to_have_another)
    end

    test "only ranks with Vote take part; the leader can't be the candidate" do
      s = setup_state()
      {_, e} = Core.nominate_or_vote(s, 3, 7, "Char2", now())
      assert refused?(e, 3, :rank_lacks_sufficient_permissions)
      {_, e} = Core.nominate_or_vote(s, 2, 7, "Char1", now())
      assert refused?(e, 2, :member_already_guild_master)
    end
  end

  describe "presence" do
    test "login sends the guild init to the player and tells the guild" do
      {s, e} = Core.login(setup_state(), 3, now())

      assert MapSet.member?(s.online, 3)
      assert [%P.Init{nameplate_index: 0, guilds: [%{id: 7}], selves: [%{identity: {1, 3}, rank: 9}]}] =
               Enum.filter(sent(e, 3), &match?(%P.Init{}, &1))

      assert Enum.any?(broadcast(e), &match?(%P.MemberChange{member: %{last_logout_days: +0.0}}, &1))
      assert :member_online in results(broadcast(e))
    end

    test "someone with no guild gets an empty init and nobody is told" do
      {_, e} = Core.login(setup_state(), 4, now())
      assert e == [{:send, 4, %P.Init{nameplate_index: 0, guilds: [], selves: [], withdraw: []}}]
    end

    test "logout shows the member offline" do
      {s, _} = Core.login(setup_state(), 3, now())
      {s, e} = Core.logout(s, 3, now())

      refute MapSet.member?(s.online, 3)
      assert Enum.any?(broadcast(e), &match?(%P.MemberChange{member: %{last_logout_days: d}} when d > 0, &1))
      assert :member_offline in results(broadcast(e))
    end

    test "a level up is told to the guilds" do
      {s, e} = Core.char_updated(setup_state(), 3, %{level: 25}, now())
      assert s.chars[3].level == 25
      assert Enum.any?(broadcast(e), &match?(%P.MemberChange{member: %{level: 25}}, &1))
    end

    test "the roster lists the leader first" do
      s = setup_state()
      roster = Core.roster(s, guild_in(s), now())
      assert Enum.map(roster.members, & &1.rank) == [0, 1, 9]
      assert roster.done
    end
  end

end
