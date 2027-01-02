defmodule BezgelorWorld.PublicEventTest do
  @moduledoc "The pure public event logic on the real templates (client tables)."
  use ExUnit.Case, async: true

  alias BezgelorData.PublicEvents, as: Data
  alias BezgelorProtocol.Packets.World
  alias BezgelorWorld.PublicEvent
  alias BezgelorWorld.PublicEvent.Definitions

  @player %{guid: 0x2000_0001, character_id: 1, name: "Tester", class: 1, path: 0, level: 3}
  @other %{guid: 0x2000_0002, character_id: 2, name: "Other", class: 2, path: 1, level: 3}

  defp definition(id), do: Definitions.get(id)

  defp packets(out, type), do: for({kind, _, %^type{} = p} <- Enum.filter(out, &(tuple_size(&1) == 3)), kind == :send, do: p) ++ for({:members, %^type{} = p} <- out, do: p)

  defp transitions(out), do: for({:transition, t} <- out, do: t)

  describe "templates" do
    test "Dominion Ultrabot (154): one initial kill objective that completes the event" do
      t = Data.template(154)
      assert t.world_id == 426
      assert [%{id: 371, type: :kill_event_objective_unit, initial?: true, count: 1, flags: 0x11}] = t.objectives
      assert t.teams == [1]
    end

    test "The Last Resistance (142): three objectives, one initial" do
      t = Data.template(142)
      assert Enum.map(t.objectives, & &1.id) |> Enum.sort() == [308, 773, 774]
      assert Enum.filter(t.objectives, & &1.initial?) |> Enum.map(& &1.id) == [773]
    end

    test "every starting-zone event with a definition has a template in its world" do
      for {id, d} <- Definitions.all() do
        assert %{world_id: w} = Data.template(id), "event #{id}"
        # (the expeditions: 3404 Evil from the Ether, 1319 Outpost M-13; the battlegrounds 797 Walatiki Temple and 3449 Halls of the Bloodsworn; the arena 1535 the Slaughterdome; the world bosses Scorchwing and Gargantua 1061, Mechathorn 1421, Sulak 1068 and Renhakul 3335 (King Plush is in Eastern, Zoetic in Western); the adventures 1323 Crimelords of Whitevale, 1149 the Hycrest Insurrection, 1181 the Malgrave Trail, 1233 the Siege of Tempest Refuge and 1393 War of the Wilds; the dungeons 382 Stormtalon's Lair and 1336 Ruins of Kel Voreth and 1263 Skullcano and 1271 Sanctuary of the Swordmaiden; the raids 1462 Genetic Archives and 1333 Datascape; 3173 Protogames Academy and 2980 Ultimate Protogames)
        # (and the adventure 3176 the Bay of Betrayal; the shiphands 3180 Fragment Zero, 1232 Infestation, 1627 Rage Logic, 2149 Space Madness, 2188 Deep Space Exploration and 2183 the Gauntlet; 2997 the Crimson Badlands map, where Aggregor the Dust Eater's generated event is; 3094 the SuperMall, entered by the Winterfest teleporters)
        # (and 1229, the residences: the Dueling Pit of the plug of that name)
        # (and 2189, Exo-Lab X39: The Strain, the event of Straining to be Heard)
        # (and 2967, Drusera's quest map of Power by Proxy: 512 Revelations of Power)
        assert w in [22, 51, 382, 426, 797, 870, 990, 1061, 1068, 1149, 1181, 1229, 1232, 1233, 1263, 1271, 1319, 1323, 1333, 1336, 1387, 1393, 1421, 1462, 1535, 1627, 2149, 2183, 2188, 2189, 2967, 2980, 2997, 3032, 3040, 3094, 3173, 3176, 3180, 3335, 3404, 3449], "event #{id} in world #{w}"
        assert d.start.kind in [:proximity, :timer, :zone, :script]
      end
    end
  end

  describe "a boss event (154)" do
    setup do
      {event, out} = PublicEvent.new(Data.template(154), definition(154), 1_000)
      {:ok, event: event, out: out}
    end

    test "starts with its initial objective active", %{event: e, out: out} do
      assert e.objectives[371].status == :active
      assert {:started} in transitions(out)
      assert {:objective, 371, :active, 0} in transitions(out)
    end

    test "a member gets ServerPublicEventStart with the objective and the unit markers", %{event: e} do
      {e, _} = PublicEvent.add_unit(e, 0x1000_0001, 371, %{creature_id: 12_526, health: 5000, max_health: 5000})
      {e, out} = PublicEvent.join(e, @player, 2_000)
      assert [{:send, guid, %World.ServerPublicEventStart{event_id: 154, team: 1} = start} | markers] = out
      assert guid == @player.guid
      assert [%{id: 371, status: %{status: :active}}] = start.objectives
      assert start.reward_type == 1
      assert start.reward_thresholds == [25, 50, 100]

      assert [{:send, _, %World.ServerPublicEventUnitAdd{unit_id: 0x1000_0001, operations: [{154, 0}, {371, 2}]}}] =
               markers

      assert PublicEvent.member?(e, @player.guid)
      # Joining twice does nothing.
      assert {_, []} = PublicEvent.join(e, @player, 2_100)
    end

    test "killing the unit succeeds the objective and ends the event with rewards by contribution", %{event: e} do
      {e, _} = PublicEvent.add_unit(e, 0x1000_0001, 371, %{creature_id: 12_526, health: 5000, max_health: 5000})
      {e, _} = PublicEvent.join(e, @player, 2_000)
      {e, _} = PublicEvent.join(e, @other, 2_000)
      e = PublicEvent.damaged(e, @player.guid, 0x1000_0001, 4_000, {1_000, 5_000})
      e = PublicEvent.damaged(e, @other.guid, 0x1000_0001, 500, {500, 5_000})
      {e, out} = PublicEvent.unit_killed(e, 0x1000_0001, 12_526, [], @player.guid, 9_000)

      assert e.status == :success
      assert {:objective, 371, :succeeded, 1} in transitions(out)
      assert {:finished, :success} in transitions(out)

      ends = packets(out, World.ServerPublicEventEnd)
      assert length(ends) == 2
      assert Enum.all?(ends, &(&1.reason == 1 and &1.elapsed_ms == 8_000))
      assert [mine] = for({:send, g, %World.ServerPublicEventEnd{} = p} <- out, g == @player.guid, do: p)
      assert mine.personal_stats.kills == 1
      assert mine.personal_stats.damage == 4_000
      assert length(mine.participants) == 2

      # 80% of the health (80 points) + the objective (10) + the kill (10) = gold;
      # 10% (10 points) = no medal.
      assert {:reward, _, 1, 3, 100} = Enum.find(out, &match?({:reward, _, 1, _, _}, &1))
      assert {:reward, _, 2, 0, 10} = Enum.find(out, &match?({:reward, _, 2, _, _}, &1))
      assert mine.reward_tier == 3
    end

    test "a script names who is rewarded: a member it leaves out gets nothing, one who has left all the same",
         %{event: e} do
      {e, _} = PublicEvent.join(e, @player, 2_000)
      {e, _} = PublicEvent.join(e, @other, 2_000)
      {e, _} = PublicEvent.leave(e, @player.guid, :left_area)
      {e, []} = PublicEvent.reward_only(e, %{1 => @player.guid})
      e = %{e | thresholds: [0, 50, 100]}
      {won, out} = PublicEvent.finish(e, :success, 3_000)

      assert for({:reward, _, _, _, _} = r <- out, do: r) == [{:reward, @player.guid, 1, 1, 0}]
      assert [%{reward_tier: 0}] = packets(out, World.ServerPublicEventEnd)
      assert PublicEvent.summary(won, 3_000).medals == %{1 => 1, 2 => 0}

      {_lost, out} = PublicEvent.finish(e, :failure, 3_000)
      assert for({:reward, _, _, _, _} = r <- out, do: r) == []
    end

    test "a member who leaves gets ServerPublicEventLeave (LeftArea) and no End", %{event: e} do
      {e, _} = PublicEvent.join(e, @player, 2_000)
      {e, out} = PublicEvent.leave(e, @player.guid, :left_area)
      assert [{:send, _, %World.ServerPublicEventLeave{event_id: 154, reason: 3}}] = out
      {_e, out} = PublicEvent.finish(e, :success, 3_000)
      assert packets(out, World.ServerPublicEventEnd) == []
    end

    test "a health bar objective reports the unit's health" do
      # Crushing Waves (437): Exterminate with type flag 2 (health bar).
      {e, _} = PublicEvent.new(Data.template(437), definition(437), 0)
      {e, _} = PublicEvent.add_unit(e, 77, 1709, %{creature_id: 37_108, health: 10_000, max_health: 10_000, spawned: true})
      {e, _} = PublicEvent.join(e, @player, 10)
      e = PublicEvent.damaged(e, @player.guid, 77, 2_500, {7_500, 10_000})
      {_e, out} = PublicEvent.tick(e, 1_000)
      [%World.ServerPublicEventObjectiveUpdate{objective: o}] = packets(out, World.ServerPublicEventObjectiveUpdate)
      assert o.id == 1709
      assert %{count: 7_500, dynamic_max: 10_000} = o.status
    end
  end

  describe "a sequenced event (142)" do
    test "773 -> 774 -> 308 by the definition; spawns per objective; failure on a timer" do
      {e, out} = PublicEvent.new(Data.template(142), definition(142), 0)
      assert [{:spawn, 773, %{creature_id: 31_895, count: 5}}] = for(s = {:spawn, _, _} <- out, do: s)
      assert e.objectives[774].status == :inactive

      contractors = for g <- 1..5, do: g

      e =
        Enum.reduce(contractors, e, fn g, e ->
          {e, _} = PublicEvent.add_unit(e, g, 773, %{creature_id: 31_895, spawned: true})
          e
        end)

      {e, out} =
        Enum.reduce(contractors, {e, []}, fn g, {e, out} ->
          {e, more} = PublicEvent.unit_killed(e, g, 31_895, [], nil, 1_000)
          {e, out ++ more}
        end)

      assert e.objectives[773].status == :succeeded
      assert e.objectives[774].status == :active
      # Eight in all: four now, and four when two of these are down (last_resistance_mercs_test.exs).
      mercs = for {:spawn, 774, %{creature_id: 31_864, count: n}} <- out, do: n
      assert Enum.sum(mercs) == 4 and length(mercs) == length(for({:spawn, _, _} = s <- out, do: s))
      assert Enum.sum(for(%{creature_id: 31_864, count: n} <- definition(142).objective_spawns[774], do: n)) == 8

      # 774 has 120 s; it runs out.
      {e, out} = PublicEvent.tick(e, 1_000 + 120_000)
      assert e.objectives[774].status == :failed
      assert e.status == :failure
      assert {:finished, :failure} in transitions(out)
    end

    # The vm1 retest (2026-11-30): the HUD read 594/594, then 481/481 (a Contractor's and a Merc's health) where
    # the steps are "kill 5" and "kill 8"; the objective has no health-bar type flag, so it counts kills.
    test "the counter of 773 and 774 counts kills, not a unit's health" do
      {e, _} = PublicEvent.new(Data.template(142), definition(142), 0)
      {e, _} = PublicEvent.join(e, @player, 0)

      e =
        Enum.reduce(1..5, e, fn g, e ->
          {e, _} = PublicEvent.add_unit(e, g, 773, %{creature_id: 31_895, health: 594, max_health: 594, spawned: true})
          e
        end)

      assert e.objectives[773].health == nil
      {e, out} = PublicEvent.tick(e, 1_000)
      status = objective_status(out, 773)
      assert status.count == 0
      assert status.dynamic_max in [0, 5]

      {e, out} = PublicEvent.unit_killed(e, 1, 31_895, [], @player.guid, 2_000)
      {_e, out2} = PublicEvent.tick(e, 2_500)
      assert objective_status(out ++ out2, 773).count == 1
    end

    test "a Warbot killed before its step is replaced when the step starts; one still standing is not" do
      killed_early = win_through_mercs(true)
      assert [{:spawn, 308, %{creature_id: 31_792, count: 1, if_missing: true}}] = killed_early.spawns_308

      # The replacement is the unit of 308: killing it wins the event.
      {e, _} = PublicEvent.add_unit(killed_early.event, 90, 308, %{creature_id: 31_792, spawned: true})
      {e, _} = PublicEvent.unit_killed(e, 90, 31_792, [], nil, 4_000)
      assert e.objectives[308].status == :succeeded
      assert e.status == :success

      standing = win_through_mercs(false)
      assert standing.spawns_308 == []
    end

    test "the rings stay clear of the raised structure and the Warbot has its captured offset" do
      d = definition(142)
      {ax, _, az} = d.anchor
      # Creatures 38727 and 24482 stand on the deck south-west of the anchor (captured spawns of world 870);
      # the vm1 retest lost units in that sector.
      for {sx, sz} <- [{-7_980.2, -1_361.0}, {-7_992.1, -1_362.8}],
          id <- [773, 774],
          %{radius: r, offset: {ox, _, oz}} <- d.objective_spawns[id] do
        center_distance = :math.sqrt(:math.pow(ax + ox - sx, 2) + :math.pow(az + oz - sz, 2))
        assert center_distance - r >= 20.0, "ring of #{id} reaches within 20 m of (#{sx}, #{sz})"
      end

      %{offset: {wx, _, wz}} = hd(d.objective_spawns[308])
      # (the captured Warbot, creature 31792, stands at -7958.7, -941.2, -1340.3)
      assert_in_delta ax + wx, -7_958.7, 0.2
      assert_in_delta az + wz, -1_340.3, 0.2
    end
  end

  # Contractors, then Mercs, die in time; the static Warbot died at 500 ms or still stands.
  defp win_through_mercs(warbot_killed_early?) do
    {e, _} = PublicEvent.new(Data.template(142), definition(142), 0)
    {e, _} = PublicEvent.add_unit(e, 99, 308, %{creature_id: 31_792, spawned: false})

    {e, _} =
      if warbot_killed_early?,
        do: PublicEvent.unit_killed(e, 99, 31_792, [], nil, 500),
        else: {e, []}

    e = Enum.reduce(1..5, e, fn g, e -> elem(PublicEvent.add_unit(e, g, 773, %{creature_id: 31_895, spawned: true}), 0) end)
    {e, _} = Enum.reduce(1..5, {e, []}, fn g, {e, o} -> {e2, more} = PublicEvent.unit_killed(e, g, 31_895, [], nil, 1_000); {e2, o ++ more} end)
    e = Enum.reduce(11..18, e, fn g, e -> elem(PublicEvent.add_unit(e, g, 774, %{creature_id: 31_864, spawned: true}), 0) end)

    {e, out} =
      Enum.reduce(11..18, {e, []}, fn g, {e, o} ->
        {e2, more} = PublicEvent.unit_killed(e, g, 31_864, [], nil, 2_000)
        {e2, o ++ more}
      end)

    assert e.objectives[774].status == :succeeded
    assert e.objectives[308].status == :active
    %{event: e, spawns_308: for(s = {:spawn, 308, _} <- out, do: s)}
  end

  defp objective_status(out, id) do
    updates = packets(out, World.ServerPublicEventObjectiveUpdate)
    [o | _] = for %{objective: %{id: ^id} = o} <- Enum.reverse(updates), do: o
    o.status
  end

  describe "timed wins and bonus objectives" do
    test "Marauders (147): the 30 s TimedWin succeeds when its time runs out and 319 activates" do
      {e, _} = PublicEvent.new(Data.template(147), definition(147), 0)
      assert e.objectives[320].status == :active
      {e, _} = PublicEvent.tick(e, 29_000)
      assert e.objectives[320].status == :active
      {e, out} = PublicEvent.tick(e, 30_000)
      assert e.objectives[320].status == :succeeded
      assert e.objectives[319].status == :active
      spawns = for {:spawn, objective, spec} <- out, do: {objective, spec.count}
      assert Enum.all?(spawns, fn {objective, _} -> objective == 319 end)
      assert Enum.sum(for {_, count} <- spawns, do: count) == 8
    end

    test "Pikefall (49): the 10-minute bonus succeeds with the event; a Canimid counts 5" do
      {e, _} = PublicEvent.new(Data.template(49), definition(49), 0)
      assert e.objectives[60].status == :active
      {e, _} = PublicEvent.unit_killed(e, 99, 21_809, [], nil, 1_000)
      assert e.objectives[60].count == 5
      {e, out} = PublicEvent.finish(e, :success, 200_000)
      assert e.objectives[214].status == :succeeded
      assert {:objective, 214, :succeeded, 0} in transitions(out)
    end
  end

  describe "weighted kills" do
    test "Outpost M-13 (108): in the hive (256, 30) a Hive Pod counts 3 (10 %), a Hive Infector 5 (17 %), an Infected Miner 1" do
      {e, _} = PublicEvent.new(Data.template(108), definition(108), 0)
      # (the hive opens late in the run: opened here directly)
      e = %{e | objectives: Map.update!(e.objectives, 256, &%{&1 | status: :active})}

      {e, _} = PublicEvent.unit_killed(e, 1, 23_514, [], nil, 1_000)
      assert e.objectives[256].count == 3
      {e, _} = PublicEvent.unit_killed(e, 2, 23_536, [], nil, 2_000)
      assert e.objectives[256].count == 8
      {e, _} = PublicEvent.unit_killed(e, 3, 23_500, [], nil, 3_000)
      assert e.objectives[256].count == 9
      # (the veteran rows count the same)
      {e, _} = PublicEvent.unit_killed(e, 4, 69_080, [], nil, 4_000)
      assert e.objectives[256].count == 14
    end
  end

  describe "activation credit" do
    test "Bloodfire Blood Ritual (96): activating a Draken Pike (TargetGroup 2328) counts" do
      {e, _} = PublicEvent.new(Data.template(96), definition(96), 0)
      {e, _} = PublicEvent.join(e, @player, 0)
      {e, _} = PublicEvent.credit(e, @player.guid, {:activate, 9_993, [2_328]}, 10)
      assert e.objectives[232].count == 1
      assert PublicEvent.contribution(e, 1) == 10
      # Something else doesn't.
      {e, _} = PublicEvent.credit(e, @player.guid, {:activate, 1, [5]}, 10)
      assert e.objectives[232].count == 1
    end
  end

  describe "votes (NF PublicEventVote)" do
    test "tallies, all voted ends it with the most chosen option" do
      {e, _} = PublicEvent.new(Data.template(154), definition(154), 0)
      {e, _} = PublicEvent.join(e, @player, 0)
      {e, _} = PublicEvent.join(e, @other, 0)
      vote = %{id: 3, options: [0, 1], duration_ms: 30_000}
      {e, out} = PublicEvent.start_vote(e, vote, 0, 0)
      assert [{:members, %World.ServerPublicEventDetailedVoteInitiate{vote_id: 3, can_vote: true}}] = out
      {e, out} = PublicEvent.vote(e, @player.guid, 3, 1, 100)
      assert [{:members, %World.ServerPublicEventVoteTally{choice: 1}}] = out
      # A late joiner's view counts the vote.
      assert %{tallies: [{1, 1}]} = PublicEvent.vote_packet(e, @other.guid, 200)
      # An invalid choice is ignored.
      assert {_, []} = PublicEvent.vote(e, @other.guid, 3, 4, 150)
      {e, out} = PublicEvent.vote(e, @other.guid, 3, 1, 200)
      assert {:vote_finished, 3, 1} in out
      assert e.vote == nil
    end

    test "nobody votes: the default wins when the time is up" do
      {e, _} = PublicEvent.new(Data.template(154), definition(154), 0)
      {e, _} = PublicEvent.join(e, @player, 0)
      {e, _} = PublicEvent.start_vote(e, %{id: 3, options: [0, 1], duration_ms: 30_000}, 1, 0)
      assert {_, []} = PublicEvent.vote_tick(e, 29_999)
      {_e, out} = PublicEvent.vote_tick(e, 30_000)
      assert [{:members, %World.ServerPublicEventVoteEnd{winner: 1}}, {:vote_finished, 3, 1}] = out
    end

    # The client takes a vote's window down on ServerPublicEventVoteEnd alone (#4401).
    defp open_vote do
      {e, _} = PublicEvent.new(Data.template(154), definition(154), 0)
      {e, _} = PublicEvent.join(e, @player, 0)
      {e, _} = PublicEvent.join(e, @other, 0)
      {e, _} = PublicEvent.start_vote(e, %{id: 3, options: [0, 1], duration_ms: 30_000}, 1, 0)
      e
    end

    test "a member who leaves has the open vote closed first, with none of its options; the others go on voting" do
      {e, out} = PublicEvent.leave(open_vote(), @player.guid, :left_area)

      sent = for {:send, guid, packet} <- out, do: {guid, packet}
      closed = Enum.find_index(sent, &match?({_, %World.ServerPublicEventVoteEnd{}}, &1))
      left = Enum.find_index(sent, &match?({_, %World.ServerPublicEventLeave{}}, &1))
      assert closed < left

      assert {guid, %{event_id: 154, vote_id: 3, winner: winner}} = Enum.at(sent, closed)
      assert guid == @player.guid
      refute winner in [0, 1]
      refute Enum.any?(out, &match?({:members, _}, &1))

      assert %{vote: %{id: 3}} = e
      {_e, out} = PublicEvent.vote(e, @other.guid, 3, 1, 200)
      assert {:vote_finished, 3, 1} in out
    end

    test "one who chose, left and came back with another guid has no second vote, and the first one counts" do
      {e, _} = PublicEvent.vote(open_vote(), @player.guid, 3, 0, 100)
      {e, out} = PublicEvent.leave(e, @player.guid, :logout)
      assert %{vote: %{id: 3}} = e
      refute Enum.any?(out, &match?({:vote_finished, _, _}, &1))

      back = %{@player | guid: 0x2000_0009}
      {e, _} = PublicEvent.join(e, back, 200)
      assert %{can_vote: false, tallies: [{0, 1}]} = PublicEvent.vote_packet(e, back.guid, 250)
      assert {^e, []} = PublicEvent.vote(e, back.guid, 3, 1, 300)

      # The other has not chosen yet, so the vote goes on until they do.
      assert %{can_vote: true} = PublicEvent.vote_packet(e, @other.guid, 300)
      {e, out} = PublicEvent.vote(e, @other.guid, 3, 0, 400)
      assert {:vote_finished, 3, 0} in out
      assert e.vote == nil
    end

    test "a choice of one who left does not stand for one who is there and has not chosen" do
      third = %{@other | guid: 0x2000_0003, character_id: 3}
      {e, _} = PublicEvent.join(open_vote(), third, 0)
      {e, _} = PublicEvent.vote(e, @player.guid, 3, 0, 100)
      {e, _} = PublicEvent.leave(e, @player.guid, :left_area)

      {e, out} = PublicEvent.vote(e, @other.guid, 3, 1, 200)
      refute Enum.any?(out, &match?({:vote_finished, _, _}, &1))
      {_e, out} = PublicEvent.vote(e, third.guid, 3, 1, 300)
      assert {:vote_finished, 3, 1} in out
    end

    # What follows a vote can move the event's players, and the leaver is still among them while they leave.
    test "the last one the vote waited for leaves: it ends for the others a moment later, not while they leave" do
      {e, _} = PublicEvent.vote(open_vote(), @other.guid, 3, 0, 100)
      {e, out} = PublicEvent.leave(e, @player.guid, :left_area)
      assert %{vote: %{id: 3}} = e
      refute Enum.any?(out, &match?({:vote_finished, _, _}, &1))

      {e, out} = PublicEvent.vote_tick(e, 1_000)
      assert e.vote == nil

      assert [
               {:members, %World.ServerPublicEventVoteEnd{vote_id: 3, winner: 0}},
               {:vote_finished, 3, 0}
             ] = out
    end

    test "the vote goes on while somebody who is there has not chosen" do
      {e, _} = PublicEvent.vote(open_vote(), @other.guid, 3, 0, 100)
      assert {^e, []} = PublicEvent.vote_tick(e, 1_000)
    end

    test "everybody leaves: the vote stays open until its time is up" do
      {e, _} = PublicEvent.leave(open_vote(), @player.guid, :left_area)
      {e, out} = PublicEvent.leave(e, @other.guid, :left_area)
      refute Enum.any?(out, &match?({:vote_finished, _, _}, &1))
      assert {^e, []} = PublicEvent.vote_tick(e, 1_000)
      {_e, out} = PublicEvent.vote_tick(e, 30_000)
      assert {:vote_finished, 3, 1} in out
    end

    test "nothing is closed for a member who leaves when no vote is open" do
      {e, _} = PublicEvent.new(Data.template(154), definition(154), 0)
      {e, _} = PublicEvent.join(e, @player, 0)
      {_e, out} = PublicEvent.leave(e, @player.guid, :left_area)
      assert [] == for({_, _, %World.ServerPublicEventVoteEnd{} = p} <- out, do: p)
    end

    test "an event that ends during a vote closes it for everybody, and nothing is chosen" do
      {e, out} = PublicEvent.finish(open_vote(), :failure, 100)

      assert [{:members, %{vote_id: 3, winner: winner}}] =
               for({_, %World.ServerPublicEventVoteEnd{}} = c <- out, do: c)

      refute winner in [0, 1]
      assert e.vote == nil
      refute Enum.any?(out, &match?({:vote_finished, _, _}, &1))
    end

    test "an event stopped without a result closes the vote for each member" do
      # (one of the two has chosen: the stop decides nothing, then or later)
      {e, _} = PublicEvent.vote(open_vote(), @other.guid, 3, 0, 50)
      {e, out} = PublicEvent.reset(e, 100)
      closed = for {:send, guid, %World.ServerPublicEventVoteEnd{}} <- out, do: guid
      assert Enum.sort(closed) == [@player.guid, @other.guid]
      refute Enum.any?(out, &match?({:vote_finished, _, _}, &1))
      assert {_e, []} = PublicEvent.vote_tick(e, 30_000)
    end
  end

  describe "Halls of the Bloodsworn (877 and its sub event 876)" do
    test "the templates: the team points are victory pools of 1000, the rounds capture points owned by a team" do
      t = Data.template(877)
      assert t.world_id == 3449 and t.teams == [6, 7]
      assert %{type: :victory_pool, count: 1000, team: 6} = Enum.find(t.objectives, &(&1.id == 5170))
      assert %{type: :victory_pool, count: 1000, team: 7} = Enum.find(t.objectives, &(&1.id == 5171))
      assert Enum.map(Enum.filter(t.objectives, &(&1.type == :script_without_max)), & &1.id) |> Enum.sort() == [5162, 5163, 5164, 5172]

      sub = Data.template(876)
      assert sub.type == 11 and sub.parent == 877
      assert Enum.filter(sub.objectives, &(&1.type == :capture_point)) |> Enum.map(& &1.id) |> Enum.sort() == [5173, 5174, 5203]
      assert %{type: :timed_win, count: 60_000, failure_ms: 60_000, initial?: true} = Enum.find(sub.objectives, &(&1.id == 5157))
      assert %{count: 30_000, failure_ms: 20_000} = Enum.find(sub.objectives, &(&1.id == 5159))
    end

    test "set_count sets the victory points, up and down, and stays active at the pool" do
      {e, _} = PublicEvent.new(Data.template(877), definition(877), 0)
      assert e.objectives[5170].status == :active

      {e, []} = PublicEvent.set_count(e, 5170, 400, 10)
      assert e.objectives[5170].count == 400 and e.objectives[5170].ratio == 0.4
      assert MapSet.member?(e.dirty, 5170)

      {e, []} = PublicEvent.set_count(e, 5170, 1_000, 20)
      assert e.objectives[5170].status == :active and e.objectives[5170].count == 1_000

      {e, []} = PublicEvent.set_count(e, 5170, 0, 30)
      assert e.objectives[5170].count == 0

      # the next tick sends the changes as an objective update
      {_e, out} = PublicEvent.tick(e, 1_000)
      assert [%World.ServerPublicEventObjectiveUpdate{objective: %{id: 5170}}] = packets(out, World.ServerPublicEventObjectiveUpdate)
    end

    test "set_count and set_owner do nothing to an objective that is not active or an event that is over" do
      {e, _} = PublicEvent.new(Data.template(877), definition(877), 0)
      assert {^e, []} = PublicEvent.set_count(e, 5161, 5, 0)
      assert {^e, []} = PublicEvent.set_owner(e, 5161, 6, 0)
      {done, _} = PublicEvent.finish(e, :success, 5)
      assert {^done, []} = PublicEvent.set_count(done, 5170, 5, 6)
    end

    test "a round's winner is the owning team of its objective, sent as capture point status data (type 2)" do
      {e, _} = PublicEvent.new(Data.template(876), definition(876), 0)
      assert e.objectives[5173].status == :active

      view = PublicEvent.objective_view(e, e.objectives[5173], 0)
      assert %{data_type: 2, team: 0} = view.status

      {e, []} = PublicEvent.set_owner(e, 5173, 7, 10)
      assert %{data_type: 2, team: 7} = PublicEvent.objective_view(e, e.objectives[5173], 10).status
      # the other rounds are not owned
      assert %{data_type: 2, team: 0} = PublicEvent.objective_view(e, e.objectives[5174], 10).status
      assert PublicEvent.summary(e, 10).objective_states |> Enum.find(&(&1.id == 5173)) |> Map.fetch!(:owner) == 7

      # and the packet the client reads
      {_e, out} = PublicEvent.tick(e, 1_000)
      assert [%{objective: %{id: 5173, status: %{data_type: 2, team: 7}}}] = packets(out, World.ServerPublicEventObjectiveUpdate)
    end

    test "the preparation timer succeeds after its 60 seconds; the event does not end with it" do
      {e, _} = PublicEvent.new(Data.template(876), definition(876), 0)
      {e, _} = PublicEvent.tick(e, 59_000)
      assert e.objectives[5157].status == :active
      {e, _} = PublicEvent.tick(e, 60_000)
      assert e.objectives[5157].status == :succeeded
      assert e.status == :active
    end
  end

  describe "tiers and synthetic events" do
    test "medal tiers by contribution" do
      {e, _} = PublicEvent.new(Data.template(154), definition(154), 0)
      assert Enum.map([0, 24, 25, 49, 50, 99, 100, 500], &PublicEvent.tier(e, &1)) == [0, 0, 1, 1, 2, 2, 3, 3]
    end

    test "a script's event the client doesn't have: objectives made on demand, no packets" do
      {e, _} = PublicEvent.new(PublicEvent.synthetic_template(999), %{}, 0)
      {e, _} = PublicEvent.advance(e, 1, 2, 10)
      assert e.objectives[1].count == 2
      {e, _} = PublicEvent.set_phase(e, 3)
      {e, out} = PublicEvent.finish(e, :success, 20)
      assert e.status == :success and e.phase == 3
      assert {:finished, :success} in transitions(out)
    end
  end

  # The client's GetCount (WildStar64.exe 1.7.8.16042, objective vtable +0x98 at 0x1405F76F0)
  # returns the number of set bits of the status count for types 4 and 18 only. The registry
  # (semantics/public_event_objectives.json, types 4 and 18) cites it.
  describe "checklist objectives (types 4 and 18)" do
    defp popcount(n), do: n |> Integer.digits(2) |> Enum.sum()

    defp sent_counts(template_id, objective_id) do
      {e, _} = PublicEvent.new(Data.template(template_id), definition(template_id), 0)
      {e, _} = PublicEvent.activate(e, objective_id, 0)

      {_e, counts} =
        Enum.reduce(1..5, {e, []}, fn step, {e, acc} ->
          {e, _} = PublicEvent.advance(e, objective_id, 1, step * 10)
          {e, out} = PublicEvent.tick(e, step * 10 + 1)
          [%{objective: %{status: %{count: count}}}] = packets(out, World.ServerPublicEventObjectiveUpdate)
          {e, acc ++ [count]}
        end)

      counts
    end

    test "ActivateTargetGroupChecklist (461, Kel Voreth forges, 6 needed) sends a bitmask of the entries done" do
      counts = sent_counts(161, 461)
      assert Enum.map(counts, &popcount/1) == [1, 2, 3, 4, 5]
      assert counts == [0b1, 0b11, 0b111, 0b1111, 0b11111]
    end

    # Infestation (95) objective 228: three Vents (22493, TargetGroup 2324), each with its own entry (QuestChecklistIdx 0 to 2,
    # the instance document): the client draws a vent closed when its bit is set, so the bits are the vents used.
    test "units with their own entries mark those bits, once each for the group" do
      vent = {:activate, 22_493, [2_324]}
      {e, _} = PublicEvent.new(Data.template(95), definition(95), 0)
      {e, _} = PublicEvent.activate(e, 228, 0)

      sent = fn e, at ->
        {e, out} = PublicEvent.tick(e, at)
        [count] = for %{objective: %{id: 228, status: %{count: count}}} <- packets(out, World.ServerPublicEventObjectiveUpdate), do: count
        {e, count}
      end

      {e, _} = PublicEvent.credit(e, 0x1000_0001, vent, 10, [], 2)
      {e, count} = sent.(e, 11)
      assert count == 0b100
      assert e.objectives[228].count == 1

      # another player at the same vent: it is closed, nothing more
      {e, _} = PublicEvent.credit(e, 0x1000_0002, vent, 20, [], 2)
      assert e.objectives[228].count == 1

      {e, _} = PublicEvent.credit(e, 0x1000_0002, vent, 30, [], 0)
      {e, count} = sent.(e, 31)
      assert count == 0b101

      # a unit with no entry of its own (or a script's advance) takes the lowest free bit: the count stays right
      {e, _} = PublicEvent.advance(e, 228, 1, 40)
      assert e.objectives[228].status == :succeeded
      assert e.objectives[228].count == 3
    end

    test "TalkToChecklist (1968, 6 needed) does the same" do
      assert Enum.map(sent_counts(447, 1968), &popcount/1) == [1, 2, 3, 4, 5]
    end

    test "other objective types send the plain count" do
      # 5173: a CapturePoint objective; set_count sends the number itself
      {e, _} = PublicEvent.new(Data.template(877), definition(877), 0)
      {e, []} = PublicEvent.set_count(e, 5170, 400, 10)
      {_e, out} = PublicEvent.tick(e, 1_000)
      assert [%{objective: %{id: 5170, status: %{count: 400}}}] = packets(out, World.ServerPublicEventObjectiveUpdate)
    end

    test "the mask is the entries done, at most 32 bits" do
      assert PublicEvent.checklist_mask(0) == 0
      assert PublicEvent.checklist_mask(1) == 1
      assert PublicEvent.checklist_mask(32) == 0xFFFF_FFFF
      assert PublicEvent.checklist_mask(40) == 0xFFFF_FFFF
    end
  end

  describe "Fragment Zero (680): fallback credit for Project Matron" do
    # The normal spawn now waits for 4417. A kill reported early is still kept so the event cannot lose that credit.
    test "a kill before the objective opens counts when it opens" do
      {e, _} = PublicEvent.new(Data.template(680), definition(680), 1_000)
      assert e.objectives[4417].status == :inactive

      {e, _} = PublicEvent.unit_killed(e, 0x1000_0100, 69_088, [12_255], nil, 5_000)
      assert e.objectives[4417].status == :inactive

      {e, _out} = PublicEvent.activate(e, 4417, 6_000)
      assert e.objectives[4417].status == :succeeded
    end
  end

  describe "an objective's spawn that would stand on a unit the zone already has (#2358)" do
    @panel 22_115
    @quest_panel_at {5036.505, -1229.096, -4218.751}
    @spawn %{creature_id: @panel, count: 1, radius: 0.0, aggro: false, offset: {0.0, 0.0, 0.0}}
    @where {5036.5, -1229.1, -4218.8}

    test "a unit of the creature within the radius is the spawn's unit" do
      assert PublicEvent.twin([{0x1000_0001, @panel, @quest_panel_at}], @spawn, @where) ==
               0x1000_0001
    end

    test "a unit of another creature, or further away, is not" do
      assert PublicEvent.twin([{0x1000_0001, 21_009, @where}], @spawn, @where) == nil

      far = {elem(@where, 0) + PublicEvent.twin_radius() + 0.1, -1229.1, -4218.8}
      assert PublicEvent.twin([{0x1000_0001, @panel, far}], @spawn, @where) == nil
    end

    test "no unit standing there: the event spawns its own" do
      assert PublicEvent.twin([], @spawn, @where) == nil
    end
  end
end
