defmodule BezgelorWorld.Zone.ChallengeDiaryPagesTest do
  @moduledoc """
  "Diary Detritus Deliverance" (1000, #1019): Explorer Diary Pages (53514) on Walker's Bluff in Thayd, 8, 15 and
  20 of them in 3 minutes. The capture has one page, so only one could be collected. Sixteen more stand where a
  retail recording of the whole run shows them picked up; a page comes back a minute after its use, so the 17
  pages are enough for the 20 of the last tier, as in the recording (its last pages are second visits).
  """
  use BezgelorWorld.ScriptCase, async: false

  @moduletag timeout: 300_000

  alias BezgelorWorld.{Challenge, DesignedSpawns}

  @challenge 1000
  @page 53_514
  @walkers_bluff 2549
  # The captured page.
  @captured {4266.007, -713.469, -1663.341}

  defp challenges(zone, guid), do: activity(zone, {:player_challenges, guid}).challenges

  defp count(zone, guid) do
    case challenges(zone, guid).active do
      %{@challenge => %{count: n}} -> n
      _ -> :none
    end
  end

  defp completed(zone, guid) do
    case challenges(zone, guid).records do
      %{@challenge => %{completion_count: n}} -> n
      _ -> 0
    end
  end

  # Walks to a page and picks it up (its own two second cast).
  defp pick_up(zone, guid, page) do
    Instance.player_moved(zone, guid, page.entity.position, nil)
    Instance.activate_unit(zone, guid, page.entity.guid, :cast)
  end

  test "the pages of Walker's Bluff are enough for all three tiers" do
    on_exit(fn -> BezgelorCore.TimeScale.put_factor!(1) end)

    # A page is back after 6 s here, not 60 s: the first ones are back when the last has been used.
    BezgelorCore.TimeScale.put_factor!(10)

    zone = start_zone(world_id: 51, instance_id: 519_000 + System.unique_integer([:positive]))
    # The captured page last: its own period is another one, so it is not visited twice.
    pages =
      zone
      |> creatures_of(@page, @captured, 300.0)
      |> Enum.sort_by(&(not &1.spawn_def[:designed]))

    assert [8, 15, 20] = Challenge.info(@challenge).tiers

    assert length(pages) == 17,
           "#{length(pages)} diary pages on Walker's Bluff: not enough for the tiers 8, 15 and 20"

    guid =
      enter(zone, connection(), position: @captured, character: [level: 15], health: 50_000)

    Instance.zone_entered(zone, guid, @walkers_bluff)
    _ = Instance.info(zone)

    for {page, n} <- Enum.with_index(pages, 1) do
      pick_up(zone, guid, page)
      assert eventually(fn -> count(zone, guid) == n end, 8_000), "page #{n} did not count"
    end

    for {page, n} <- Enum.with_index(Enum.take(pages, 2), 18) do
      pick_up(zone, guid, page)
      assert eventually(fn -> count(zone, guid) == n end, 8_000), "page #{n} did not count"
    end

    assert completed(zone, guid) == 0
    pick_up(zone, guid, Enum.at(pages, 2))
    assert eventually(fn -> completed(zone, guid) == 1 end, 8_000), "20 pages did not complete it"
  end

  test "a designed page comes back within a minute and none stands on another" do
    pages = Enum.filter(DesignedSpawns.for_world(51), &(&1.creature_id == @page))
    assert length(pages) == 16

    for page <- pages, do: assert(page.respawn_time_ms in 1..60_000)

    places = [Tuple.to_list(@captured) | Enum.map(pages, & &1.position)]

    for {[x1, _, z1], i} <- Enum.with_index(places),
        {[x2, _, z2], j} <- Enum.with_index(places),
        i < j do
      assert :math.sqrt((x1 - x2) ** 2 + (z1 - z2) ** 2) > 5.0
    end
  end
end
