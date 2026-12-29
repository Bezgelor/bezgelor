defmodule BezgelorWorld.Quest.FarsideBountyBoardsTest do
  @moduledoc """
  The Bounty Boards of Farside's first tract (world 1421). "WANTED: Big Graw" (7734 Exile, 7735 Dominion) and
  "WANTED: Gritmaw" (7948, 8014) are offered by four boards, 37918 to 37921, one in each side's camp of the two jobs.
  Six units of Farside that offer jobs share the name "Bounty Board", and the archive of retail sightings goes by
  names, so the places of all six went to 28961, a board of the second tract: it stood in the four camps with jobs for
  the moon, and the four themselves stood beside Big Graw, on the marker of his kill step.

  Each board stands on the job board of the client's own map, bound to it (`BezgelorWorld.PropBindings`).

  The second tract, the moon, has a board for each side: 28961 the Exiles' (6170, 6444, 6446) and 29129 the Dominion's
  (6502, 6445, 6447). The Dominion's stood beside Deathclaw, on the marker of his kill step, and the Exiles' in the three
  Dominion camps.

  The first tract's two hub camps had 28961 too. The client's Settler missions 2324 and 2325 name them for the jobs of the
  first tract, so 37918 and 37919 stand there a second time.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Store
  alias BezgelorWorld.Quest.{MemoryStore, Relations}
  alias BezgelorWorld.Zone.Creatures

  @farside 1421
  @exile 167
  @dominion 166
  @tract_two_boards [28_961, 29_129]
  @boards [37_918, 37_919, 37_920, 37_921]

  # {board, its side's players, the jobs it offers, the unit in its camp who takes one of them in}
  @camps [
    {37_918, @exile, [7734, 7948], 37_893},
    {37_919, @dominion, [7735, 8014], 37_895},
    {37_920, @exile, [7948, 7734], 37_913},
    {37_921, @dominion, [8014, 7735], 37_914}
  ]

  # {job, side, its target, who takes it in}
  @jobs [
    {7734, @exile, 38_118, 37_893},
    {7735, @dominion, 38_118, 37_895},
    {7948, @exile, 38_254, 37_913},
    {8014, @dominion, 38_254, 37_914},
    {6445, @dominion, 28_743, 28_785},
    {6447, @dominion, 29_149, 28_785}
  ]

  # The second tract's boards: {board, its side's players, the camps of its side it stands in}
  @moon_camps [
    {28_961, @exile,
     [{3495.0, -740.5, -5532.0}, {4344.0, -714.5, -5710.0}, {4632.0, -604.5, -6965.0}]},
    {29_129, @dominion,
     [{3571.0, -739.5, -5390.0}, {4071.0, -722.5, -5224.0}, {4740.0, -598.5, -7187.0}]}
  ]

  # The first tract's hubs: {the board that stands there a second time, its side's players, its jobs, the place}
  @hubs [
    {37_918, @exile, [7734, 7948], {2960.0, -715.5, -1064.0}},
    {37_919, @dominion, [7735, 8014], {2976.0, -715.5, -2050.0}}
  ]

  # Its jobs: {job, side, the job it follows, objective type, its data, who takes it in, that one's place}
  @moon_jobs [
    {6170, @exile, 6162, 12, 28_319, 27_404, {3491.0, -739.5, -5504.0}},
    {6444, @exile, nil, 2, 28_743, 28_738, {3458.0, -738.5, -5520.0}},
    {6446, @exile, nil, 2, 29_149, 28_738, {3458.0, -738.5, -5520.0}},
    {6502, @dominion, 6494, 12, 29_427, 27_957, {3568.6, -737.9, -5403.9}},
    {6445, @dominion, nil, 2, 28_743, 28_785, {3586.0, -737.5, -5372.0}},
    {6447, @dominion, nil, 2, 29_149, 28_785, {3586.0, -737.5, -5372.0}}
  ]

  describe "the places" do
    setup do
      {:ok, defs, _designed} = Creatures.world_spawn_defs(@farside)
      {:ok, defs: defs}
    end

    for {board, _side, camps} <- @moon_camps do
      test "the moon's board #{board} stands in its side's camps there and nowhere else", %{
        defs: defs
      } do
        spots =
          for %{creature_id: unquote(board), position: [x, _y, z] = at} <- defs do
            assert Enum.any?(unquote(Macro.escape(camps)), &(distance(at, &1) < 2.0)), "#{x} #{z}"
          end

        assert length(spots) == unquote(length(camps))
      end
    end

    for {board, _side, _jobs, hub} <- @hubs do
      test "hub #{inspect(hub)} has one board, #{board}", %{defs: defs} do
        hub = unquote(Macro.escape(hub))

        assert [unquote(board)] ==
                 for(
                   d <- defs,
                   bounty_board?(d.creature_id),
                   distance(d.position, hub) < 100.0,
                   do: d.creature_id
                 )
      end
    end

    for {board, _side, jobs, receiver} <- @camps do
      test "board #{board} stands once, on the map's job board in the camp of its first job", %{
        defs: defs
      } do
        assert [spawn] = Enum.filter(defs, &(&1.creature_id == unquote(board) and not hub?(&1)))
        assert (spawn[:active_prop_id] || 0) > 0

        {:ok, quest} = Store.get_quest(hd(unquote(jobs)))
        {:ok, hand_in} = Store.get_world_location(Map.get(quest, :WorldLocation2IdReceiver))

        assert distance(spawn.position, {hand_in.position0, hand_in.position1, hand_in.position2}) <
                 40.0

        assert [taker] = Enum.filter(defs, &(&1.creature_id == unquote(receiver)))
        assert distance(spawn.position, taker.position) < 40.0

        # One board in the camp, not this one and one of the second tract.
        assert [unquote(board)] ==
                 for(
                   d <- defs,
                   bounty_board?(d.creature_id),
                   distance(d.position, spawn.position) < 100.0,
                   do: d.creature_id
                 )
      end
    end

    test "no Bounty Board stands near Big Graw or Gritmaw", %{defs: defs} do
      boards = Enum.filter(defs, &bounty_board?(&1.creature_id))

      assert Enum.sort(@boards) ==
               boards
               |> Enum.reject(&hub?/1)
               |> Enum.map(& &1.creature_id)
               |> Enum.filter(&(&1 in @boards))
               |> Enum.sort()

      for target <- [38_118, 38_254], t <- defs, t.creature_id == target, b <- boards do
        assert distance(t.position, b.position) > 30.0, "#{b.creature_id} beside #{target}"
      end
    end
  end

  describe "the jobs" do
    setup do
      id = 78_300 + System.unique_integer([:positive])
      MemoryStore.reset(id)
      on_exit(fn -> MemoryStore.reset(id) end)

      zone =
        start_zone(world_id: @farside, instance_id: 868_000 + System.unique_integer([:positive]))

      {:ok, id: id, zone: zone}
    end

    for {board, side, jobs, _receiver} <- @camps do
      test "a player of side #{side} takes both jobs at board #{board}", %{id: id, zone: zone} do
        guid = arrive(zone, id, unquote(side), place(unquote(board)))

        assert [%{entity: %{guid: unit}}] =
                 creatures_of(zone, unquote(board), place(unquote(board)), 1.0)

        refute MapSet.member?(Instance.hidden_units(zone, guid), unit)

        # ("WANTED: Gritmaw" is a task, which is accepted with no giver near: that the board offers it is asked here.)
        for job <- unquote(jobs), do: assert(unquote(board) in Relations.givers(job))
        for job <- unquote(jobs), do: Instance.quest_accept(zone, guid, job)

        assert eventually(fn -> Enum.all?(unquote(jobs), &(state(id, &1) == 1)) end, 5_000),
               inspect(MemoryStore.dump(id))
      end
    end

    for {board, side, jobs, hub} <- @hubs,
        {^board, ^side, _jobs, receiver} <- @camps,
        big_graw = hd(jobs) do
      test "a player of side #{side} takes both jobs at the hub's board #{board}, and once: the camp's gives none again",
           %{id: id, zone: zone} do
        hub = unquote(Macro.escape(hub))
        [camp] = for(at <- places(unquote(board)), distance(at, hub) > 100.0, do: at)
        guid = arrive(zone, id, unquote(side), hub)
        assert [%{entity: %{guid: unit}}] = creatures_of(zone, unquote(board), hub, 2.0)
        refute MapSet.member?(Instance.hidden_units(zone, guid), unit)

        for job <- unquote(jobs), do: Instance.quest_accept(zone, guid, job)

        assert eventually(fn -> Enum.all?(unquote(jobs), &(state(id, &1) == 1)) end, 5_000),
               inspect(MemoryStore.dump(id))

        # The kill, then the camp's own copy: it does not start the job again.
        Instance.quest_objective(zone, guid, 2, 38_118)

        assert eventually(fn -> state(id, unquote(big_graw)) == 2 end, 5_000),
               inspect(MemoryStore.dump(id))

        Instance.player_moved(zone, guid, camp, nil)
        for job <- unquote(jobs), do: Instance.quest_accept(zone, guid, job)
        _ = Instance.info(zone)
        assert state(id, unquote(big_graw)) == 2
        assert Enum.sort(Map.keys(MemoryStore.dump(id).quests)) == Enum.sort(unquote(jobs))

        # Handed in at the camp, by the unit who takes it in; the board does not offer it again.
        Instance.player_moved(zone, guid, place(unquote(receiver)), nil)
        Instance.quest_complete(zone, guid, unquote(big_graw), 0, false)

        assert eventually(fn -> state(id, unquote(big_graw)) == 3 end, 5_000),
               inspect(MemoryStore.dump(id))

        Instance.quest_accept(zone, guid, unquote(big_graw))
        _ = Instance.info(zone)
        assert state(id, unquote(big_graw)) == 3
      end
    end

    test "beside Big Graw nobody offers his job", %{id: id, zone: zone} do
      {:ok, marker} = Store.get_world_location(30_992)
      guid = arrive(zone, id, @exile, {marker.position0, marker.position1, marker.position2})
      Instance.quest_accept(zone, guid, 7734)
      _ = Instance.info(zone)
      assert state(id, 7734) == nil
    end

    for {job, side, target, receiver} <- @jobs do
      test "job #{job}, held from before: the kill counts and #{receiver} takes it in", ctx do
        %{id: id, zone: zone} = ctx

        MemoryStore.save_quest(id, %{
          id: unquote(job),
          state: 1,
          flags: 2,
          objectives: [0],
          reset: nil
        })

        guid = arrive(zone, id, unquote(side), place(unquote(target)))

        assert [%{entity: %{guid: unit}} | _] =
                 creatures_of(zone, unquote(target), place(unquote(target)), 60.0)

        damage(zone, unit, guid, 1_000_000_000)

        assert eventually(fn -> state(id, unquote(job)) == 2 end, 5_000),
               inspect(MemoryStore.dump(id))

        Instance.player_moved(zone, guid, place(unquote(receiver)), nil)
        Instance.quest_complete(zone, guid, unquote(job), 0, false)

        assert eventually(fn -> state(id, unquote(job)) == 3 end, 5_000),
               inspect(MemoryStore.dump(id))

        assert script_errors(zone) == []
      end
    end

    for {board, side, camps} <- @moon_camps, camp <- camps do
      test "a player of side #{side} takes the kill jobs of board #{board} at #{inspect(camp)}",
           %{id: id, zone: zone} do
        camp = unquote(Macro.escape(camp))
        guid = arrive(zone, id, unquote(side), camp)
        assert [%{entity: %{guid: unit}}] = creatures_of(zone, unquote(board), camp, 2.0)
        refute MapSet.member?(Instance.hidden_units(zone, guid), unit)

        jobs = for {job, unquote(side), nil, 2, _data, _receiver, _at} <- @moon_jobs, do: job
        assert length(jobs) == 2

        for job <- jobs do
          assert unquote(board) in Relations.givers(job)
          Instance.quest_accept(zone, guid, job)
        end

        assert eventually(fn -> Enum.all?(jobs, &(state(id, &1) == 1)) end, 5_000),
               inspect(MemoryStore.dump(id))
      end
    end

    for {job, side, before, type, data, receiver, at} <- @moon_jobs do
      test "job #{job}: a player of side #{side} takes it at a board on the moon and hands it in",
           ctx do
        %{id: id, zone: zone} = ctx
        at = unquote(Macro.escape(at))

        if unquote(before),
          do:
            MemoryStore.save_quest(id, %{
              id: unquote(before),
              state: 3,
              flags: 0,
              objectives: [1],
              reset: nil
            })

        guid = arrive(zone, id, unquote(side), at)
        board = if unquote(side) == @exile, do: 28_961, else: 29_129
        assert board in Relations.givers(unquote(job))
        assert [_board] = creatures_of(zone, board, at, 50.0)
        assert [_receiver] = creatures_of(zone, unquote(receiver), at, 5.0)
        Instance.quest_accept(zone, guid, unquote(job))

        assert eventually(fn -> state(id, unquote(job)) == 1 end, 5_000),
               inspect(MemoryStore.dump(id))

        {:ok, quest} = Store.get_quest(unquote(job))
        ids = Enum.reject([quest.objective0, quest.objective01], &(&1 in [nil, 0]))

        steps =
          for step_id <- ids do
            {:ok, step} = Store.get_quest_objective(step_id)
            step
          end

        assert {hd(steps).type, hd(steps).data} == {unquote(type), unquote(data)}

        for step <- steps,
            _ <- 1..step.count,
            do: Instance.quest_objective(zone, guid, step.type, step.data)

        assert eventually(fn -> state(id, unquote(job)) == 2 end, 5_000),
               inspect(MemoryStore.dump(id))

        Instance.quest_complete(zone, guid, unquote(job), 0, false)

        assert eventually(fn -> state(id, unquote(job)) == 3 end, 5_000),
               inspect(MemoryStore.dump(id))
      end
    end
  end

  # (Health enough for the group bosses who turn on the player.)
  defp arrive(zone, id, side, at) do
    guid =
      enter(zone, connection(),
        id: id,
        position: at,
        health: 1_000_000_000,
        character: [level: 34, class: 1, faction_id: side]
      )

    _ = Instance.info(zone)
    guid
  end

  defp state(id, quest), do: get_in(MemoryStore.dump(id), [:quests, quest, :state])

  # Where the world stands the first unit of `creature_id`.
  defp place(creature_id) do
    {:ok, defs, _designed} = Creatures.world_spawn_defs(@farside)

    defs
    |> Enum.find(&(&1.creature_id == creature_id))
    |> Map.fetch!(:position)
    |> List.to_tuple()
  end

  # Every place where the world stands `creature_id`.
  defp places(creature_id) do
    {:ok, defs, _designed} = Creatures.world_spawn_defs(@farside)
    for d <- defs, d.creature_id == creature_id, do: List.to_tuple(d.position)
  end

  defp hub?(spawn),
    do: Enum.any?(@hubs, fn {_board, _side, _jobs, at} -> distance(spawn.position, at) < 5.0 end)

  defp bounty_board?(creature_id), do: creature_id in @boards or creature_id in @tract_two_boards

  defp distance([ax, ay, az], b), do: distance({ax, ay, az}, b)
  defp distance(a, [bx, by, bz]), do: distance(a, {bx, by, bz})

  defp distance({ax, ay, az}, {bx, by, bz}),
    do: :math.sqrt((ax - bx) ** 2 + (ay - by) ** 2 + (az - bz) ** 2)
end
