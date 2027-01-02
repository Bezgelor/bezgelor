defmodule BezgelorWorld.SkeechSlayerChallengeTest do
  @moduledoc """
  Skeech Slayer (challenge 103, Combat, Northern Wilds): "Kill the Skeech". It starts with a qualifying kill in the
  Skeech village (area zone 604, the surface, "Coldburrow Cavern" on the minimap). Its `target` is TargetGroup 8851, the
  groups 2309 and 8852, both type 9: read as creatures they are a weapon rack, a rock door and Shockwing Stormers, so no
  Skeech started it or counted (issue #3825: "killing Skeech outside the cave gives no progress").

  The client's TargetGroup 1850 holds 2309 beside 1848 and 1849, two creature lists it names "NW_Skeech_Challenge_Full":
  those Skeech count. The Dagun Tracker of the village counts as well: in the retail recording of 2014-08-23
  (https://www.youtube.com/watch?v=5_p0uddEc20) its kill takes the challenge from 14 to 17 %, and in one of 2018-11-21
  (https://www.youtube.com/watch?v=8erG0E3TwxI&t=2091) it wears the challenge's icon beside the Skeech.
  """
  use ExUnit.Case, async: false

  alias BezgelorWorld.Challenge

  @skeech_slayer 103
  # The village on the surface, and the cave of the same name beside it (both lie in 597, neither in the other).
  @village 604
  @cave 609
  @diviner 11_907
  @scratcher 11_910
  @shaman 11_912
  @tracker 12_518
  @xenobite 15_728

  defp kill(cid), do: {:kill, cid, Challenge.creature_groups(cid)}
  defp unlocked, do: Challenge.unlock(%Challenge{}, @skeech_slayer, 0) |> elem(0)

  test "the challenge is a Combat challenge of group 8851 in the Skeech village" do
    info = Challenge.info(@skeech_slayer)
    assert info.type == 0
    assert info.target == 8851
    assert info.restriction_zone == @village
  end

  for {name, cid} <- [
        {"Diviner", @diviner},
        {"Scratcher", @scratcher},
        {"Shaman", @shaman},
        {"Dagun Tracker", @tracker}
      ] do
    test "the kill of a #{name} (#{cid}) in the village starts it and counts" do
      ctx = %{zones: [@village]}

      {s, _} = Challenge.event(unlocked(), kill(unquote(cid)), 1_000, ctx)
      assert Challenge.active?(s, @skeech_slayer), "a kill of #{unquote(cid)} started nothing"
      assert s.active[@skeech_slayer].count == 1

      {s, _} = Challenge.event(s, kill(unquote(cid)), 2_000, ctx)
      assert s.active[@skeech_slayer].count == 2
    end
  end

  test "a Xenobite neither starts nor counts it" do
    {s, _} = Challenge.event(unlocked(), kill(@xenobite), 1_000, %{zones: [@village]})
    refute Challenge.active?(s, @skeech_slayer)

    {s, _} = Challenge.event(s, kill(@diviner), 2_000, %{zones: [@village]})
    assert Challenge.active?(s, @skeech_slayer), "a Diviner's kill started nothing"
    {s, _} = Challenge.event(s, kill(@xenobite), 3_000, %{zones: [@village]})
    assert s.active[@skeech_slayer].count == 1
  end

  # The cave is not the village: retail warned and failed the cave's own challenge (107, area 609) at the mouth the other
  # way about, 10 s after the player stepped out into 604 (https://www.youtube.com/watch?v=kAkm4K3cchQ&t=319, 2014-06-05).
  test "a kill in the cave does not start it" do
    {s, _} = Challenge.event(unlocked(), kill(@shaman), 1_000, %{zones: [@cave, 597]})
    refute Challenge.active?(s, @skeech_slayer)
  end
end
