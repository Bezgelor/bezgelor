defmodule BezgelorWorld.Zone.DailyQuestUnitsTest do
  @moduledoc """
  Quests whose units stood in no world, or offered the player nothing, done in the zone that the world's
  own spawns fill:

    * "Terror in the Sky" (Exile 9686 in Thayd, Dominion 9687 in Illium, level 15 Shade's Eve dailies;
      GitHub #1194): eight Will o' Whims (65430, 65425) to gather. They have no activate spell or prompt,
      so a client sends nothing for one: coming up to it gathers it, and it goes from the player's view.
    * "Assemble Your Crew" (Dominion 9323, Exile 9318, level 50 dailies of The Defile; GitHub #1210): the
      soldiers of the player's side to rescue (Spell4 1817 on them) and those of the other to kill.
    * "Tourist Trap" (9056, Blighthaven; GitHub #1199): an ActivateTargetGroupChecklist of the five Tourist
      Traps (52632) on the couple's route, Simple units with nothing to press. Coming up to each checks it.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Store
  alias BezgelorWorld.Quest.MemoryStore

  @exile 167
  @dominion 166
  @accepted 1
  @achieved 2

  setup do
    id = 74_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    {:ok, id: id}
  end

  describe "Terror in the Sky" do
    test "the Exile quest: eight Will o' Whims float in the Arborian Gardens and are gathered", %{
      id: id
    } do
      gather_whims(id, 9686, 51, 65_430, [47_585, 47_586, 47_587], @exile)
    end

    test "the Dominion quest: eight Will o' Whims float on Legion's Way and are gathered", %{
      id: id
    } do
      zone = gather_whims(id, 9687, 22, 65_425, [47_185, 47_186, 47_187, 47_188], @dominion)

      # Sergeant Akida gives the quest and takes it in: one of him, beside the place of the Winterfest gate,
      # whose base covers the quest's receiver location 47588 (designed_live_event_plugs.json, socket 2293).
      assert [akida] = creatures_of(zone, 65_409, location(47_588), 40.0)
      assert distance(akida.entity.position, {-3490.5, -884.964, -956.0}) <= 0.5

      # Effigy Engineer Barnard, who takes 9737, stands on the paving beside the leg of the large silo that the
      # decoration puts over his marker 47820 (1.9 m over the paving), not on its foot.
      assert [barnard] = creatures_of(zone, 66_258, location(47_820), 10.0)
      assert distance(barnard.entity.position, {-3490.586, -885.0, -1004.006}) <= 0.05
    end
  end

  describe "Assemble Your Crew" do
    test "a Dominion player rescues the Striketeam and kills the Crisis Crew", %{id: id} do
      assemble_crew(id, 9323, @dominion, 56_976..56_981, [56_969 | Enum.to_list(56_971..56_975)])
    end

    test "an Exile player rescues the Crisis Crew and kills the Striketeam", %{id: id} do
      assemble_crew(id, 9318, @exile, [56_969 | Enum.to_list(56_971..56_975)], 56_976..56_981)
    end
  end

  describe "Tourist Trap" do
    test "coming up to each of the five Tourist Traps checks it, and the fifth finishes the step",
         %{id: id} do
      save(id, 9056, [0])
      zone = start_zone(world_id: 1061, instance_id: 830_000 + System.unique_integer([:positive]))
      start = location(41_472)

      traps =
        zone
        |> creatures_of(52_632, start, 700.0)
        |> Enum.sort_by(&distance(&1.entity.position, start))

      assert length(traps) == 5

      guid =
        enter(zone, connection(), id: id, position: beside(start, 40.0), character: [level: 50])

      walk(zone, guid, beside(start, 40.0), beside(start, 10.0))
      assert objectives(id, 9056) == [0], "10 m from the first trap counted"

      for {trap, n} <- Enum.with_index(traps, 1) do
        walk(zone, guid, beside(trap.entity.position, 15.0), beside(trap.entity.position, 2.0))
        # Standing at a trap that is checked checks nothing more.
        walk(zone, guid, beside(trap.entity.position, 2.0), beside(trap.entity.position, 1.0))
        # (kept as a count; the client is sent the mask of the traps' bits)
        assert objectives(id, 9056) == [n], "trap #{n}"
        assert state(id, 9056) == if(n == 5, do: @achieved, else: @accepted)
      end
    end
  end

  # Comes up to the eight whims on the quest's markers, one by one.
  defp gather_whims(id, quest, world, whim, markers, faction) do
    save(id, quest, [0])
    zone = start_zone(world_id: world, instance_id: 830_000 + System.unique_integer([:positive]))

    whims =
      markers
      |> Enum.flat_map(&creatures_of(zone, whim, location(&1), 30.0))
      |> Enum.uniq_by(& &1.entity.guid)

    assert length(whims) >= 8,
           "#{length(whims)} Will o' Whims stand on the markers of quest #{quest}"

    from = beside(hd(whims).entity.position, 30.0)

    guid =
      enter(zone, connection(),
        id: id,
        position: from,
        character: [level: 15, faction_id: faction]
      )

    collect_packets(200)
    assert objectives(id, quest) == [0]

    for {%{entity: %{guid: unit, position: at}}, n} <- whims |> Enum.take(8) |> Enum.with_index(1) do
      walk(zone, guid, beside(at, 9.0), beside(at, 2.0))
      assert state(id, quest) == if(n == 8, do: @achieved, else: @accepted), "after whim #{n}"
      assert_receive {:connection_message, {:hide_creature, ^unit}}, 2_000
    end

    zone
  end

  defp assemble_crew(id, quest, faction, friends, foes) do
    # Rescue 4, then 6 more, and kill 8 (counted in thousandths). At least six of each side stand at once and
    # come back after a minute, so four rescues and a part of the kills are done already: six of the weaker side do 42%.
    save(id, quest, [0, 4, 600])
    zone = start_zone(world_id: 1061, instance_id: 830_000 + System.unique_integer([:positive]))
    centre = location(44_022)

    friends = Enum.flat_map(friends, &creatures_of(zone, &1, centre, 400.0))
    foes = Enum.flat_map(foes, &creatures_of(zone, &1, centre, 400.0))
    assert length(friends) >= 6, "#{length(friends)} soldiers to rescue"
    assert length(foes) >= 6, "#{length(foes)} soldiers to kill"

    guid =
      enter(zone, connection(),
        id: id,
        position: beside(hd(friends).entity.position, 2.0),
        health: 1_000_000,
        character: [level: 50, faction_id: faction]
      )

    for {%{entity: %{guid: unit, position: at}}, n} <-
          friends |> Enum.take(6) |> Enum.with_index(1) do
      Instance.player_moved(zone, guid, beside(at, 2.0), nil)
      Instance.activate_unit(zone, guid, unit)

      assert eventually(fn -> rescued(id, quest) == 4 + n end, 8_000),
             "rescue #{n}: #{inspect(objectives(id, quest))}"
    end

    for %{entity: %{guid: unit, position: at, health: health}} <- Enum.take(foes, 6) do
      Instance.player_moved(zone, guid, beside(at, 2.0), nil)
      assert {:ok, :killed, _} = damage(zone, unit, guid, health * 10)
    end

    assert eventually(fn -> state(id, quest) == @achieved end, 5_000),
           "the quest is not done: #{inspect(objectives(id, quest))}"
  end

  defp rescued(id, quest), do: objectives(id, quest) |> Enum.take(2) |> Enum.sum()

  defp save(id, quest, objectives),
    do:
      MemoryStore.save_quest(id, %{
        id: quest,
        state: @accepted,
        flags: 2,
        objectives: objectives,
        reset: nil
      })

  defp saved(id, quest), do: id |> MemoryStore.dump() |> get_in([:quests, quest]) || %{}
  defp objectives(id, quest), do: saved(id, quest)[:objectives]
  defp state(id, quest), do: saved(id, quest)[:state]

  defp location(id) do
    {:ok, w} = Store.get_world_location(id)
    {w.position0, w.position1, w.position2}
  end

  defp beside({x, y, z}, metres), do: {x + metres, y, z}

  # A client's position updates, under a metre apart.
  defp walk(zone, guid, {fx, fy, fz} = from, {tx, ty, tz} = to) do
    steps = max(1, ceil(distance(from, to) / 0.875))

    for i <- 0..steps do
      t = i / steps

      Instance.player_moved(
        zone,
        guid,
        {fx + t * (tx - fx), fy + t * (ty - fy), fz + t * (tz - fz)},
        nil
      )
    end

    _ = Instance.info(zone)
    :ok
  end

  defp distance({x1, _, z1}, {x2, _, z2}), do: :math.sqrt((x1 - x2) ** 2 + (z1 - z2) ** 2)
end
