defmodule BezgelorWorld.Quest.FarsideBountyBoardsTest do
  @moduledoc """
  The Bounty Boards of Farside's first tract (world 1421). "WANTED: Big Graw" (7734 Exile, 7735 Dominion) and
  "WANTED: Gritmaw" (7948, 8014) are offered by four boards, 37918 to 37921, one in each side's camp of the two jobs.
  Six units of Farside that offer jobs share the name "Bounty Board", and the archive of retail sightings goes by
  names, so the places of all six went to 28961, a board of the second tract: it stood in the four camps with jobs for
  the moon, and the four themselves stood beside Big Graw, on the marker of his kill step.

  Each board stands on the job board of the client's own map, bound to it (`BezgelorWorld.PropBindings`).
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
    {8014, @dominion, 38_254, 37_914}
  ]

  # The Exiles' jobs of the second tract: {job, the job it follows, objective type, its data, who takes it in}
  @moon_jobs [
    {6170, 6162, 12, 28_319, 27_404},
    {6444, nil, 2, 28_743, 28_738},
    {6446, nil, 2, 29_149, 28_738}
  ]

  describe "the places" do
    setup do
      {:ok, defs, _designed} = Creatures.world_spawn_defs(@farside)
      {:ok, defs: defs}
    end

    for {board, _side, jobs, receiver} <- @camps do
      test "board #{board} stands once, on the map's job board in the camp of its first job", %{
        defs: defs
      } do
        assert [spawn] = Enum.filter(defs, &(&1.creature_id == unquote(board)))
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

    for {job, before, type, data, receiver} <- @moon_jobs do
      test "job #{job}: an Exile takes it at a board on the moon and hands it in", ctx do
        %{id: id, zone: zone} = ctx

        if unquote(before),
          do:
            MemoryStore.save_quest(id, %{
              id: unquote(before),
              state: 3,
              flags: 0,
              objectives: [1],
              reset: nil
            })

        guid = arrive(zone, id, @exile, place(unquote(receiver)))
        assert [_board] = creatures_of(zone, 28_961, place(unquote(receiver)), 50.0)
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

  defp bounty_board?(creature_id), do: creature_id in @boards or creature_id in @tract_two_boards

  defp distance([ax, ay, az], b), do: distance({ax, ay, az}, b)
  defp distance(a, [bx, by, bz]), do: distance(a, {bx, by, bz})

  defp distance({ax, ay, az}, {bx, by, bz}),
    do: :math.sqrt((ax - bx) ** 2 + (ay - by) ** 2 + (az - bz) ** 2)
end
