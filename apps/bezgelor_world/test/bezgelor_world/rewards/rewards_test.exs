defmodule BezgelorWorld.Rewards.RewardsTest do
  @moduledoc """
  Reward tracks (rules and claims over the database), the daily login reward and the
  2-Step Verification reward.
  """
  use BezgelorDb.DataCase

  alias BezgelorDb.{AccountItems, Authorization, DailyLogins, Repo, RewardTracks, Titles, TwoFactor, WriteBehind}
  alias BezgelorDb.Entitlements, as: EntitlementsDb
  alias BezgelorDb.Inventory, as: StoredInventory
  alias BezgelorDb.Schema.InventoryItem
  alias BezgelorProtocol.Packets.World
  alias BezgelorWorld.{Inventory, Progress}
  alias BezgelorWorld.Account.{Currencies, EntitlementEffects, TwoStepReward}
  alias BezgelorWorld.Rewards.{DailyLogin, TrackRules, Tracks}

  @loyalty 8

  describe "track rules" do
    test "the eight Cosmic Rewards tiers chain by parent and take their last cost in points" do
      tiers = TrackRules.loyalty_tiers()
      assert Enum.map(tiers, & &1.track_id) == [9, 10, 11, 12, 13, 14, 38, 39]
      assert hd(tiers) == %{track_id: 9, max: 4_000, offset: 0}
      assert Enum.at(tiers, 1) == %{track_id: 10, max: 5_000, offset: 4_000}
      assert Enum.at(tiers, 2).offset == 9_000
    end

    test "Cosmic Reward Points fill the tiers in order and the last takes the overflow" do
      assert %{9 => 0, 10 => 0} = TrackRules.loyalty_progress(0)
      assert TrackRules.loyalty_active(0) == 9

      progress = TrackRules.loyalty_progress(4_500)
      assert progress[9] == 4_000 and progress[10] == 500
      assert TrackRules.loyalty_active(4_500) == 10

      huge = TrackRules.loyalty_progress(10_000_000)
      assert huge[9] == 4_000 and huge[39] > 600_000
      assert TrackRules.loyalty_active(10_000_000) == 39
    end

    test "rewards are unlocked by the costs reached" do
      assert TrackRules.unlocked_mask([800, 1600, 2400], 1_700) == 0b011
      assert TrackRules.unlocked_mask([800, 1600, 2400], 0) == 0
    end

    test "a row's cost index is its point flag's bit" do
      track = TrackRules.get(9)
      assert track.costs == [800, 1600, 2400, 3200, 3200, 4000]
      assert track.rows |> Map.keys() |> Enum.sort() == [0, 1, 2, 3, 4, 5]
      assert %{index: 5, choices: [%{type: 1, id: 104, count: 1}]} = TrackRules.row(279)
    end

    test "a challenge track offers one row per cost, chosen stably per character" do
      track = TrackRules.get(17)
      rows = TrackRules.select_rows(track, 1)
      assert length(rows) == 4
      assert Enum.map(rows, & &1.index) == [0, 1, 2, 3]
      assert rows == TrackRules.select_rows(track, 1)
    end

    test "class variants: only the rows whose prerequisite is met" do
      track = TrackRules.get(5)
      warrior = fn id -> id == 3 end
      rows = TrackRules.select_rows(track, 1, warrior)
      assert rows != []
      assert Enum.all?(rows, &(&1.prerequisite_id in [0, 3]))
      assert Enum.any?(rows, &(&1.prerequisite_id == 3))
    end
  end

  describe "claiming" do
    setup do
      {account, character} = account_with_character()
      ctx = %{account_id: account.id, character_id: character.id, character: character}
      {:ok, ctx: ctx, account: account, character: character}
    end

    test "Cosmic Reward Points unlock a tier's rewards and a claim puts the account item in the inventory", %{ctx: ctx} do
      {:ok, _, _} = Currencies.grant(ctx.account_id, @loyalty, 800, "gm")

      # reward row 276 (cost index 0 of tier 1): account item 103
      {packets, _} = Tracks.claim(ctx, 276, 0)

      assert Enum.any?(packets, &match?(%World.ServerAccountItemAdd{item: %{account_item_id: 103}}, &1))
      assert Enum.any?(packets, &match?(%World.ServerRewardTrackUpdate{track_id: 9, points: 800, claimed: 1, unlocked: 1}, &1))
      assert [%{account_item_id: 103}] = AccountItems.list(ctx.account_id)
      assert %{claimed: 1} = RewardTracks.get(ctx.account_id, nil, 9)
    end

    test "a reward can be claimed once", %{ctx: ctx} do
      {:ok, _, _} = Currencies.grant(ctx.account_id, @loyalty, 800, "gm")
      {_, _} = Tracks.claim(ctx, 276, 0)
      {packets, _} = Tracks.claim(ctx, 276, 0)

      assert packets == []
      assert length(AccountItems.list(ctx.account_id)) == 1
    end

    test "a reward needs its cost in points", %{ctx: ctx} do
      {:ok, _, _} = Currencies.grant(ctx.account_id, @loyalty, 799, "gm")
      {packets, _} = Tracks.claim(ctx, 276, 0)

      assert [%World.ServerRewardTrackUpdate{claimed: 0}] = packets
      assert AccountItems.list(ctx.account_id) == []
    end

    test "a choice that doesn't exist and an unknown row are refused", %{ctx: ctx} do
      {:ok, _, _} = Currencies.grant(ctx.account_id, @loyalty, 800, "gm")
      assert {[], _} = Tracks.claim(ctx, 999_999, 0)
      {packets, _} = Tracks.claim(ctx, 276, 5)
      assert packets == []
      assert RewardTracks.get(ctx.account_id, nil, 9) == nil
    end

    test "a track of the next tier is claimable once the tier before is full", %{ctx: ctx} do
      {:ok, _, _} = Currencies.grant(ctx.account_id, @loyalty, 4_000 + 1_000, "gm")
      # tier 2 (track 10): cost index 0 needs 1,000 points of the tier; row 282
      {packets, _} = Tracks.claim(ctx, 282, 0)
      assert Enum.any?(packets, &match?(%World.ServerAccountItemAdd{item: %{account_item_id: 168}}, &1))
    end

    test "points on a challenge track and a claim of an item reward", %{ctx: ctx, character: character} do
      assert {:ok, [%World.ServerRewardTrackUpdate{track_id: 17, points: 300, unlocked: 1}]} =
               Tracks.add_points(ctx, 17, 300, :challenge)

      row = ctx |> Map.put(:character_id, character.id) |> then(fn _ -> hd(TrackRules.select_rows(TrackRules.get(17), character.id)) end)
      {packets, effects} = Tracks.claim(ctx, row.id, 0)

      assert :items_changed in effects
      assert Enum.any?(packets, &match?(%World.ServerItemAdd{}, &1))
      assert %{claimed: 1} = RewardTracks.get(ctx.account_id, character.id, 17)
    end

    test "choosing a track makes it the only active one of its type", %{ctx: ctx} do
      {_, _} = Tracks.choose(ctx, 17)
      {packets, _} = Tracks.choose(ctx, 18)

      assert Enum.sort(Enum.map(packets, &{&1.track_id, &1.active})) == [{17, false}, {18, true}]
      assert %{active: true} = RewardTracks.get(ctx.account_id, ctx.character_id, 18)
      assert %{active: false} = RewardTracks.get(ctx.account_id, ctx.character_id, 17)
    end

    test "the login packet lists the Cosmic tiers (one active) and the challenge tracks", %{ctx: ctx} do
      %World.ServerRewardTracksReload{tracks: tracks} = Tracks.login_packet(ctx)
      ids = Enum.map(tracks, & &1.track_id)

      assert Enum.all?([9, 10, 11, 12, 13, 14, 38, 39, 17, 18], &(&1 in ids))
      assert Enum.count(tracks, &(&1.track_id in [9, 10, 11, 12, 13, 14, 38, 39] and &1.active)) == 1
      assert %{reward_ids: [276, _, _, _, _, _]} = Enum.find(tracks, &(&1.track_id == 9))
    end

    # Report 780: the Contracts window indexes RewardTrackLib.GetActiveRewardTrackByType(type)
    # for ContractPvP (0) and ContractPvE (1) without a nil check.
    test "the login packet has both contract tracks, active, with no progress", %{ctx: ctx} do
      %World.ServerRewardTracksReload{tracks: tracks} = Tracks.login_packet(ctx)
      by_id = Map.new(tracks, &{&1.track_id, &1})

      assert %{type: 0} = TrackRules.get(4)
      assert %{type: 1} = TrackRules.get(5)
      assert %{active: true, points: 0, claimed: 0} = by_id[4]
      assert %{active: true, points: 0, claimed: 0} = by_id[5]
      # Challenge tracks are not made active by it.
      refute by_id[17].active
    end

    test "points given to a contract track keep it active", %{ctx: ctx} do
      %{points: 250} = RewardTracks.add_points(ctx.account_id, ctx.character_id, 5, 250)
      %World.ServerRewardTracksReload{tracks: tracks} = Tracks.login_packet(ctx)

      assert %{active: true, points: 250} = Enum.find(tracks, &(&1.track_id == 5))
    end

    test "a purchase's points are told to the client as track updates", %{ctx: ctx} do
      packets = Tracks.loyalty_changed(ctx.account_id, 3_900, 4_100, ctx)
      by_id = Map.new(packets, &{&1.track_id, &1})

      assert %{points: 4_000, active: false} = by_id[9]
      assert %{points: 100, active: true} = by_id[10]
    end

    test "challenge completion adds 100 points per tier to the named track", %{ctx: ctx, character: character} do
      :ok = Tracks.challenge_completed(character.id, 17, 1, 2)

      eventually(fn -> RewardTracks.get(ctx.account_id, character.id, 17) end, &match?(%{points: 200}, &1))
    end

    test "a Signature account gets a quarter more points for a medal", %{ctx: ctx, character: character} do
      ExUnit.CaptureIO.capture_io(fn -> Authorization.Sync.run() end)
      player = Authorization.get_role_by_name("Player")
      {:ok, _} = Authorization.assign_role(BezgelorDb.Accounts.get_by_id(ctx.account_id), player)

      :ok = Tracks.challenge_completed(character.id, 17, 1, 1)

      eventually(fn -> RewardTracks.get(ctx.account_id, character.id, 17) end, &match?(%{points: 125}, &1))
    end
  end

  # GitHub #3868. Track 17 has a reward at 300, 600, 900 and 1,200 points.
  describe "a challenge track starts over" do
    @challenge_track 17
    @arcterra 36

    setup do
      {account, character} = account_with_character()
      ctx = %{account_id: account.id, character_id: character.id, character: character}
      rows = TrackRules.select_rows(TrackRules.get(@challenge_track), character.id)
      assert Enum.map(rows, & &1.index) == [0, 1, 2, 3]
      {:ok, ctx: ctx, rows: rows}
    end

    defp progress(ctx) do
      %{points: points, claimed: claimed} =
        RewardTracks.get(ctx.account_id, ctx.character_id, @challenge_track)

      {points, claimed}
    end

    # What the client is told last of the track.
    defp told(packets) do
      %{points: points, claimed: claimed, unlocked: unlocked} =
        packets
        |> Enum.filter(&match?(%World.ServerRewardTrackUpdate{track_id: @challenge_track}, &1))
        |> List.last()

      {points, claimed, unlocked}
    end

    defp held(ctx),
      do:
        ctx.character_id
        |> StoredInventory.get_items(:bag)
        |> Enum.map(& &1.quantity)
        |> Enum.sum()

    test "with the last reward, at 0 and with nothing carried over, and can be filled again", %{
      ctx: ctx,
      rows: rows
    } do
      {:ok, _} = Tracks.add_points(ctx, @challenge_track, 1_550, :challenge)

      for row <- Enum.take(rows, 3), do: Tracks.claim(ctx, row.id, 0)
      assert progress(ctx) == {1_550, 0b0111}
      before = held(ctx)

      {packets, effects} = Tracks.claim(ctx, List.last(rows).id, 0)
      assert :items_changed in effects
      assert held(ctx) > before
      assert told(packets) == {0, 0, 0}
      assert progress(ctx) == {0, 0}

      # The second time round.
      {:ok, packets} = Tracks.add_points(ctx, @challenge_track, 300, :challenge)
      assert told(packets) == {300, 0, 1}
      {packets, _} = Tracks.claim(ctx, hd(rows).id, 0)
      assert told(packets) == {300, 1, 1}
    end

    test "only when every reward is claimed, whichever is the last", %{
      ctx: ctx,
      rows: [first | _] = rows
    } do
      {:ok, _} = Tracks.add_points(ctx, @challenge_track, 1_200, :challenge)

      {packets, _} = Tracks.claim(ctx, List.last(rows).id, 0)
      assert told(packets) == {1_200, 0b1000, 0b1111}
      for row <- Enum.slice(rows, 1..2), do: Tracks.claim(ctx, row.id, 0)
      assert progress(ctx) == {1_200, 0b1110}

      {packets, _} = Tracks.claim(ctx, first.id, 0)
      assert told(packets) == {0, 0, 0}
      assert progress(ctx) == {0, 0}
    end

    test "once: the press that comes after it gives nothing", %{ctx: ctx, rows: rows} do
      {:ok, _} = Tracks.add_points(ctx, @challenge_track, 1_200, :challenge)
      for row <- rows, do: Tracks.claim(ctx, row.id, 0)
      assert progress(ctx) == {0, 0}
      held = held(ctx)

      {packets, []} = Tracks.claim(ctx, List.last(rows).id, 0)
      assert told(packets) == {0, 0, 0}
      assert held(ctx) == held

      # One that had been let through before the track started over: the write itself asks for the points.
      assert RewardTracks.claim(ctx.account_id, ctx.character_id, @challenge_track, 3, 1_200) ==
               {:error, :already_claimed}

      assert RewardTracks.start_over(ctx.account_id, ctx.character_id, @challenge_track, 0b1111) ==
               :unfinished

      assert progress(ctx) == {0, 0}
    end

    test "not by the write itself while a reward is still to be claimed", %{ctx: ctx, rows: rows} do
      {:ok, _} = Tracks.add_points(ctx, @challenge_track, 1_200, :challenge)
      for row <- Enum.take(rows, 3), do: Tracks.claim(ctx, row.id, 0)

      assert RewardTracks.start_over(ctx.account_id, ctx.character_id, @challenge_track, 0b1111) ==
               :unfinished

      assert progress(ctx) == {1_200, 0b0111}
    end

    test "once for two presses at the same time, and the reward is given once", %{
      ctx: ctx,
      rows: rows
    } do
      {:ok, _} = Tracks.add_points(ctx, @challenge_track, 1_200, :challenge)
      for row <- Enum.take(rows, 3), do: Tracks.claim(ctx, row.id, 0)
      last = List.last(rows).id

      results =
        1..2
        |> Enum.map(fn _ -> Task.async(fn -> Tracks.claim(ctx, last, 0) end) end)
        |> Task.await_many(30_000)

      assert Enum.count(results, fn {_packets, effects} -> effects == [:items_changed] end) == 1
      assert progress(ctx) == {0, 0}
    end

    test "not when the bags have no room for the last reward", %{ctx: ctx, rows: rows} do
      {:ok, _} = Tracks.add_points(ctx, @challenge_track, 1_200, :challenge)
      for row <- Enum.take(rows, 3), do: Tracks.claim(ctx, row.id, 0)

      {:ok, _} =
        ctx.character_id |> Inventory.load() |> fill_bags() |> Inventory.commit(reason: :gm)

      {packets, []} = Tracks.claim(ctx, List.last(rows).id, 0)
      assert told(packets) == {1_200, 0b0111, 0b1111}
      assert progress(ctx) == {1_200, 0b0111}
    end

    test "as the character enters the world, when it was finished before", %{ctx: ctx} do
      {:ok, _} = Tracks.add_points(ctx, @challenge_track, 2_500, :challenge)

      for index <- 0..3,
          do:
            {:ok, _} =
              RewardTracks.claim(ctx.account_id, ctx.character_id, @challenge_track, index)

      {:ok, _} = Tracks.add_points(ctx, 18, 1_200, :challenge)

      for index <- 0..2,
          do: {:ok, _} = RewardTracks.claim(ctx.account_id, ctx.character_id, 18, index)

      %{tracks: tracks} = Tracks.login_packet(ctx)

      assert %{points: 0, claimed: 0, unlocked: 0} =
               Enum.find(tracks, &(&1.track_id == @challenge_track))

      assert progress(ctx) == {0, 0}

      # One with a reward still to claim is left alone.
      assert %{points: 1_200, claimed: 0b0111, unlocked: 0b1111} =
               Enum.find(tracks, &(&1.track_id == 18))
    end

    # "You completed the Arcterra Reward Track one time", five times (achievements 6095, 6096). No tracker runs here,
    # as while a character enters the world: the count is in what is stored.
    test "and that counts for the achievements of Arcterra's track", %{ctx: ctx} do
      assert finished_count(ctx) == {0, []}

      # One that was finished before counts when it starts over.
      {:ok, _} = Tracks.add_points(ctx, @arcterra, 1_200, :challenge)
      claim_stored(ctx, 0..3)
      %{tracks: tracks} = Tracks.login_packet(ctx)

      assert %{points: 0, claimed: 0, reward_ids: [_, _, _, last]} =
               Enum.find(tracks, &(&1.track_id == @arcterra))

      assert finished_count(ctx) == {1, [6_095]}
      Tracks.login_packet(ctx)
      assert finished_count(ctx) == {1, [6_095]}

      for times <- 2..5 do
        {:ok, _} = Tracks.add_points(ctx, @arcterra, 1_200, :challenge)
        claim_stored(ctx, 0..2)
        assert {_, [:items_changed]} = Tracks.claim(ctx, last, 0)
        assert {^times, _} = finished_count(ctx)
      end

      assert finished_count(ctx) == {5, [6_095, 6_096]}
    end

    test "and that counts with the character in the world, also while its tracker ends", %{
      ctx: ctx
    } do
      {:ok, tracker} = Progress.start_tracker(self(), ctx.character)
      on_exit(fn -> Progress.stop(ctx.character_id) end)

      {:ok, _} = Tracks.add_points(ctx, @arcterra, 1_200, :challenge)
      claim_stored(ctx, 0..3)
      Tracks.login_packet(ctx)
      assert finished_count(ctx) == {1, [6_095]}

      # The connection leaves first, and the count comes behind it: the tracker ends without it.
      me = self()
      :sys.suspend(tracker)
      leaves = Task.async(fn -> Progress.stop(ctx.character_id, me) end)
      waiting(tracker, 1)

      counts =
        Task.async(fn -> Progress.count(ctx.character_id, {:reward_track_finished, 4, 3_335}) end)

      waiting(tracker, 2)
      :sys.resume(tracker)
      assert Task.await_many([leaves, counts], 30_000) == [:ok, :ok]

      assert Progress.whereis(ctx.character_id) == nil
      assert {2, _} = finished_count(ctx)
    end

    # Until `count` calls wait at a suspended process.
    defp waiting(pid, count) do
      case Process.info(pid, :message_queue_len) do
        {:message_queue_len, n} when n >= count ->
          :ok

        _ ->
          Process.sleep(5)
          waiting(pid, count)
      end
    end

    defp claim_stored(ctx, indexes) do
      for index <- indexes,
          do: {:ok, _} = RewardTracks.claim(ctx.account_id, ctx.character_id, @arcterra, index)
    end

    # The count towards "five times", and which of Arcterra's three are completed.
    defp finished_count(ctx) do
      {:ok, %{achievements: achievements}} = Progress.state(ctx.character_id)
      row = Map.get(achievements.rows, 6_096, %{data0: 0})
      done = Progress.Achievements.completed_ids(achievements)
      {row.data0, Enum.filter(done, &(&1 in 6_095..6_097))}
    end

    test "and a contract track and a Cosmic tier do not", %{ctx: ctx} do
      {:ok, _, _} = Currencies.grant(ctx.account_id, @loyalty, 4_000, "gm")
      for index <- 0..5, do: {:ok, _} = RewardTracks.claim(ctx.account_id, nil, 9, index)
      {:ok, _} = Tracks.add_points(ctx, 5, 10_000, :gm)
      for index <- 0..9, do: RewardTracks.claim(ctx.account_id, ctx.character_id, 5, index)
      %{claimed: contract} = RewardTracks.get(ctx.account_id, ctx.character_id, 5)

      %{tracks: tracks} = Tracks.login_packet(ctx)
      assert %{claimed: 0b111111, points: 4_000} = Enum.find(tracks, &(&1.track_id == 9))
      assert %{claimed: ^contract, points: 10_000} = Enum.find(tracks, &(&1.track_id == 5))
    end
  end

  describe "the daily login" do
    setup do
      {account, character} = account_with_character()
      {:ok, ctx: %{account_id: account.id, character_id: character.id}, account: account}
    end

    test "the table has the 365 rewards, the milestones among them" do
      assert map_size(DailyLogin.rewards()) == 365
      assert DailyLogin.reward(1) == %{account_item_id: 180, tier: 0}
      assert DailyLogin.reward(10).tier == 1
    end

    test "a world entry counts the day once", %{ctx: ctx} do
      day = ~D[2026-10-12]
      assert %World.ServerDailyLoginUpdate{login_days_total: 1, streak_days: 1, claimed_days: 0} =
               DailyLogin.world_entry(ctx.account_id, ctx.character_id, day)

      assert %World.ServerDailyLoginUpdate{login_days_total: 1, claimed_days: 0} =
               DailyLogin.world_entry(ctx.account_id, ctx.character_id, day)

      assert %World.ServerDailyLoginUpdate{login_days_total: 2, streak_days: 2, claimed_days: 0} =
               DailyLogin.world_entry(ctx.account_id, ctx.character_id, Date.add(day, 1))

      # a day missed: the total goes on, the streak starts again
      assert %World.ServerDailyLoginUpdate{login_days_total: 3, streak_days: 1} =
               DailyLogin.world_entry(ctx.account_id, ctx.character_id, Date.add(day, 5))
    end

    # What the client counts as waiting from an update (0x1403e0840 over DailyLoginReward rows):
    # the days after the claimed ones, up to the days logged in. Its Claim button sends nothing
    # when this is 0 (0x1400070f0), so it must equal what the server would hand over.
    defp client_waiting(%World.ServerDailyLoginUpdate{claimed_days: claimed, login_days_total: total}) do
      Enum.count((claimed + 1)..total//1, &DailyLogin.reward/1)
    end

    test "the update lets the client see the waiting days, so its Claim button sends the request", %{ctx: ctx} do
      day = ~D[2026-10-12]

      first = DailyLogin.world_entry(ctx.account_id, ctx.character_id, day)
      assert client_waiting(first) == 1

      for d <- 1..2, do: DailyLogin.world_entry(ctx.account_id, ctx.character_id, Date.add(day, d))
      before = DailyLogin.packet(ctx.account_id)
      assert client_waiting(before) == 3
      assert client_waiting(before) == DailyLogin.available(DailyLogins.get(ctx.account_id))

      {packets, _} = DailyLogin.claim(ctx)
      assert [after_claim] = Enum.filter(packets, &match?(%World.ServerDailyLoginUpdate{}, &1))
      assert client_waiting(after_claim) == 0

      next = DailyLogin.world_entry(ctx.account_id, ctx.character_id, Date.add(day, 3))
      assert %World.ServerDailyLoginUpdate{login_days_total: 4, claimed_days: 3} = next
      assert client_waiting(next) == 1
    end

    # Days 1 to 3 are AccountItems 180, 612 and 607: one item each (Item2 83615, 84949, 84958),
    # flags 1, not multi-redeem. Day 10 is AccountItem 187 (Item2 53695), flags 3: multi-redeem.
    defp bag_item_ids(character_id), do: character_id |> StoredInventory.get_items(:bag) |> Enum.map(& &1.item_id)

    test "a claim puts every waiting day's reward in the claiming character's bags, once", %{ctx: ctx} do
      for d <- 0..2, do: DailyLogin.world_entry(ctx.account_id, ctx.character_id, Date.add(~D[2026-10-12], d))

      {packets, effects} = DailyLogin.claim(ctx)

      assert Enum.count(packets, &match?(%World.ServerItemAdd{}, &1)) == 3
      refute Enum.any?(packets, &match?(%World.ServerAccountItemAdd{}, &1))
      assert Enum.any?(packets, &match?(%World.ServerDailyLoginUpdate{login_days_total: 3, claimed_days: 3}, &1))
      assert Enum.any?(packets, &match?(%World.ServerAccountOperationResult{operation: 16, result: 0}, &1))
      assert :items_changed in effects
      assert Enum.sort(bag_item_ids(ctx.character_id)) == [83_615, 84_949, 84_958]
      assert AccountItems.list(ctx.account_id) == []

      {again, _} = DailyLogin.claim(ctx)
      assert Enum.any?(again, &match?(%World.ServerAccountOperationResult{operation: 16, result: 1}, &1))
      assert length(bag_item_ids(ctx.character_id)) == 3
    end

    test "many days claimed at once: a reward that comes again joins its new stack", %{ctx: ctx} do
      DailyLogins.set(ctx.account_id, %{total_days: 60, claimed_through: 0, last_login_on: Date.utc_today()})

      {packets, _} = DailyLogin.claim(ctx)
      for %module{} = packet <- packets, do: {:ok, _} = module.write(packet, BezgelorProtocol.PacketWriter.new())

      told = for %World.ServerItemAdd{} = p <- packets, do: {p.guid, p.item_id, p.stack_count}
      stored = for row <- StoredInventory.get_items(ctx.character_id, :bag), do: {row.id, row.item_id, row.quantity}
      assert Enum.sort(told) == Enum.sort(stored)
      assert Enum.any?(told, fn {_guid, _item, count} -> count > 1 end)
    end

    test "a multi-redeem milestone stays in the account inventory for any character to take", %{ctx: ctx} do
      DailyLogins.set(ctx.account_id, %{total_days: 10, claimed_through: 9, last_login_on: Date.utc_today()})

      {packets, _} = DailyLogin.claim(ctx)

      assert Enum.count(packets, &match?(%World.ServerAccountItemAdd{}, &1)) == 1
      assert Enum.map(AccountItems.list(ctx.account_id), & &1.account_item_id) == [187]
      refute 53_695 in bag_item_ids(ctx.character_id)
    end

    test "a reward that does not fit the bags waits in the account inventory instead of being lost", %{ctx: ctx} do
      full = fill_bags(Inventory.load(ctx.character_id))
      {:ok, _} = Inventory.commit(full)
      before = bag_item_ids(ctx.character_id)
      DailyLogins.set(ctx.account_id, %{total_days: 3, claimed_through: 0, last_login_on: Date.utc_today()})

      {packets, _} = DailyLogin.claim(ctx)

      assert Enum.count(packets, &match?(%World.ServerAccountItemAdd{}, &1)) == 3
      assert Enum.any?(packets, &match?(%World.ServerAccountOperationResult{operation: 16, result: 0}, &1))
      assert Enum.map(AccountItems.list(ctx.account_id), & &1.account_item_id) == [180, 612, 607]
      assert bag_item_ids(ctx.character_id) == before
    end

    test "without a character the rewards go to the account inventory", %{ctx: ctx} do
      DailyLogins.set(ctx.account_id, %{total_days: 2, claimed_through: 0, last_login_on: Date.utc_today()})

      {_packets, _} = DailyLogin.claim(%{ctx | character_id: nil})

      assert Enum.map(AccountItems.list(ctx.account_id), & &1.account_item_id) == [180, 612]
    end

    @tag :capture_log
    test "rewards the bags can't store leave every day waiting, and a second claim gives them", %{ctx: ctx} do
      waiting(ctx, 7, 0)
      refuse_writes!("inventory_items", "character_id", ctx.character_id)
      watch_claims()

      assert {packets, []} = DailyLogin.claim(ctx)
      assert_refused(packets, 7, 0)
      assert bag_item_ids(ctx.character_id) == []
      assert AccountItems.list(ctx.account_id) == []
      refute_received {[:bezgelor | _], _}

      # Once the database stores again.
      Repo.query!("DROP TRIGGER test_refuse_write ON inventory_items")
      assert {packets, [:items_changed]} = DailyLogin.claim(ctx)
      assert %World.ServerAccountOperationResult{operation: 16, result: 0} = List.last(packets)
      assert length(bag_item_ids(ctx.character_id)) == 7

      # The gains and the claim go on the event stream once.
      for _ <- 1..7, do: assert_received({[:bezgelor, :item, :acquired], %{source: :account_item, amount: 1}})
      assert_received {[:bezgelor, :reward, :daily_claimed], %{from_day: 1, to_day: 7}}
      refute_received {[:bezgelor | _], _}
    end

    @tag :capture_log
    test "a milestone the account inventory can't store keeps the days before it waiting too", %{ctx: ctx} do
      # Days 8 and 9 go to the bags, day 10 to the account inventory.
      waiting(ctx, 10, 7)
      refuse_writes!("account_items", "account_id", ctx.account_id)

      assert {packets, []} = DailyLogin.claim(ctx)
      assert_refused(packets, 10, 7)
      assert bag_item_ids(ctx.character_id) == []
      assert AccountItems.list(ctx.account_id) == []
    end

    test "a bag slot another writer filled meanwhile: the reward goes to the next one", %{ctx: ctx} do
      cid = ctx.character_id
      WriteBehind.open_session(cid)
      on_exit(fn -> WriteBehind.close_session(cid) end)
      # The server holds the bags as empty.
      assert Inventory.items(Inventory.load(cid)) == []
      Repo.insert!(%InventoryItem{character_id: cid, item_id: 1131, slot: 0})
      waiting(ctx, 1, 0)

      assert {_packets, [:items_changed]} = DailyLogin.claim(ctx)
      assert Enum.sort(for i <- StoredInventory.get_items(cid), do: {i.slot, i.item_id}) == [{0, 1131}, {1, 83_615}]
      assert AccountItems.list(ctx.account_id) == []
    end

    defp waiting(ctx, total, claimed) do
      DailyLogins.set(ctx.account_id, %{total_days: total, claimed_through: claimed, last_login_on: Date.utc_today()})
    end

    # The client hears that the days still wait, then GenericFail.
    defp assert_refused(packets, total, claimed) do
      assert [
               %World.ServerDailyLoginUpdate{login_days_total: ^total, claimed_days: ^claimed},
               %World.ServerAccountOperationResult{operation: 16, result: 1}
             ] = packets
    end

    # Every insert and update of `table` for this `id` fails in the database.
    defp refuse_writes!(table, column, id) do
      Repo.query!("""
      CREATE OR REPLACE FUNCTION test_refuse_write() RETURNS trigger AS $$
      BEGIN RAISE EXCEPTION 'refused by the test'; END $$ LANGUAGE plpgsql
      """)

      Repo.query!("""
      CREATE TRIGGER test_refuse_write BEFORE INSERT OR UPDATE ON #{table}
      FOR EACH ROW WHEN (NEW.#{column} = #{id}) EXECUTE FUNCTION test_refuse_write()
      """)
    end

    # The items gained and the days claimed, as `{event, metadata}` messages.
    defp watch_claims do
      test = self()
      name = "daily-claims-#{System.unique_integer([:positive])}"
      events = Enum.map([:item_acquired, :reward_daily_claimed], &Bezgelor.Events.Taxonomy.telemetry_event/1)

      # `[:bezgelor, :reward, :daily_claimed]` is also a counter of its own, without the days.
      forward = fn event, _, meta, _ -> if meta != %{}, do: send(test, {event, meta}) end
      :telemetry.attach_many(name, events, forward, nil)
      on_exit(fn -> :telemetry.detach(name) end)
    end

    # The Failed Craft filler (Item2 81889, one per slot) until no slot is free.
    defp fill_bags(model) do
      case Inventory.create(model, 81_889, 1) do
        {:ok, model} -> fill_bags(model)
        {:error, :item_inventory_full} -> model
      end
    end

    test "nothing is given past day 365", %{ctx: ctx} do
      DailyLogins.set(ctx.account_id, %{total_days: 400, claimed_through: 364, last_login_on: Date.utc_today()})
      {packets, _} = DailyLogin.claim(ctx)
      assert Enum.count(packets, &match?(%World.ServerAccountItemAdd{}, &1)) == 1
      assert DailyLogin.available(DailyLogins.get(ctx.account_id)) == 0
    end

    test "the next reward is at midnight UTC" do
      assert DailyLogin.ms_until_reset(~U[2026-10-12 23:00:00Z]) == 3_600_000
    end
  end

  describe "the 2-Step Verification reward (#119)" do
    setup do
      {account, character} = account_with_character()
      {:ok, account: account, character: character}
    end

    defp enable_2fa(account) do
      {:ok, account} = TwoFactor.enable(account, :crypto.strong_rand_bytes(20), ["hash"])
      account
    end

    test "with 2FA the character gets entitlement 9 and the title; without, it loses them", %{account: account, character: character} do
      assert :unchanged = TwoStepReward.sync(character)
      assert EntitlementsDb.list_character(character.id)[9] in [nil, 0]

      enable_2fa(account)
      assert :granted = TwoStepReward.sync(character)
      assert EntitlementsDb.list_character(character.id)[9] == 1
      assert %{revoked: false} = Enum.find(Titles.list(character.id), &(&1.title_id == 294))

      # idempotent
      assert :unchanged = TwoStepReward.sync(character)

      {:ok, _} = TwoFactor.disable(BezgelorDb.Repo.get!(BezgelorDb.Schema.Account, account.id))
      assert :revoked = TwoStepReward.sync(character)
      assert EntitlementsDb.list_character(character.id)[9] == 0
      assert %{revoked: true} = Enum.find(Titles.list(character.id), &(&1.title_id == 294))
    end

    test "the active title goes when the reward is revoked", %{account: account, character: character} do
      enable_2fa(account)
      TwoStepReward.sync(character)
      Titles.set_active(character.id, 294)

      {:ok, _} = TwoFactor.disable(BezgelorDb.Repo.get!(BezgelorDb.Schema.Account, account.id))
      TwoStepReward.sync(character)
      assert Titles.active(character.id) == 0
    end

    test "the entitlement names the buff, which gives 5 percent XP" do
      assert {:ok, %{spell4IdPersistentBuff: 70_391, characterTitleId: 294}} = BezgelorData.Store.get_entitlement(9)
      assert_in_delta EntitlementEffects.xp_bonus([70_391]), 0.05, 0.0001
      assert EntitlementEffects.xp_bonus([]) == 0.0
      assert EntitlementEffects.apply_xp(100, 0.05) == 105
      assert EntitlementEffects.apply_xp(100, 0.0) == 100
      assert EntitlementEffects.apply_xp(3, 0.05) == 3
    end

    test "the buff spells follow the entitlements held", %{account: account, character: character} do
      assert EntitlementEffects.persistent_spells(character.id, account.id) == []
      enable_2fa(account)
      TwoStepReward.sync(character)
      assert EntitlementEffects.persistent_spells(character.id, account.id) == [70_391]
    end
  end

  defp eventually(fun, check, tries \\ 50) do
    result = fun.()

    cond do
      check.(result) -> assert check.(result)
      tries == 0 -> flunk("condition not met: #{inspect(result)}")
      true ->
        Process.sleep(40)
        eventually(fun, check, tries - 1)
    end
  end

end
