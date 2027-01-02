defmodule BezgelorWorld.Quest.TrooperRoweCopiesTest do
  @moduledoc """
  Trooper Rowe of Galeras (issue 1626) is three creatures in the client: at the watchtower (18435), at the staging point
  (21780), and at the Focus of Air (21844). The client's own conditions allow the first and the last at the same time: with
  "Striking Morale" (4805) done before the three "Advance Recon" quests (5167 to 5169). Only the last one is placed, so
  nobody sees him twice; whoever places another of them has to keep it so.
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorWorld.StepCopies

  alias BezgelorWorld.Quest.Relations

  @galeras 51
  @focus_of_air 21_844
  @rowes [18_435, 21_780, @focus_of_air]
  @before_the_tower 4791
  @striking_morale 4805
  @confront_audax 4806
  @recon [5167, 5168, 5169]

  test "at every state of his quests a player sees at most one Trooper Rowe, and exactly one from Striking Morale on" do
    assert [_] = places(@galeras, @focus_of_air)
    assert Relations.givers(@confront_audax) == [@focus_of_air]
    assert @focus_of_air in Relations.receivers(@striking_morale)

    placed = for rowe <- @rowes, _place <- places(@galeras, rowe), do: rowe

    for log <- logs([@before_the_tower, @striking_morale, @confront_audax | @recon]) do
      seen = seen(placed, log)
      assert length(seen) <= 1, "#{inspect(seen)} with #{inspect(log)}"

      if List.keyfind(log, @striking_morale, 0) in [{@striking_morale, 2}, {@striking_morale, 3}] do
        assert length(seen) == 1, "nobody with #{inspect(log)}"
        assert lost([@confront_audax], log, seen) == [], "nobody gives it with #{inspect(log)}"
      end
    end
  end

  test "Striking Morale done before the three Advance Recon quests, and after them: he stands once" do
    recon = for quest <- @recon, do: {quest, 3}

    for log <- [[], tl(recon), recon], state <- [2, 3] do
      log = [{@before_the_tower, 3}, {@striking_morale, state} | log]
      assert seen([@focus_of_air], log) == [@focus_of_air]

      assert Enum.count(@rowes, &(places(@galeras, &1) != [] and seen([&1], log) != [])) == 1,
             "with #{inspect(log)}"
    end
  end
end
