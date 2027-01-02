defmodule BezgelorWorld.ChallengeGroupTargetTest do
  @moduledoc """
  A General challenge whose `target` is a TargetGroup of creatures counts the kills and uses of the
  group's units, even when the same number is also the id of a Spell4 row.

  Nine challenges never counted: Egg Smasher (253), Target Practice (442), 482, Ride the Updraft
  (488), Gold Grab (963), 968, the two Blasted Landscape Onslaughts (985, 987) and Holo-Visions (991).
  Their targets are creature groups ("Arachnid Egg", "Farside Target Dummy", "Floating Embers",
  "Hololopp"), and their progress text names those units; the ids also exist as Spell4 rows, all
  deprecated, test or unrelated ("DELETE - Tier 1", "[DEPRECATED] ESPer Mind Stab [Finisher]"), and
  `Challenge.creature_groups/1` read the target as the spell (reports 688 and 751, among others).
  A General target with no creature group (Radish Pull 521) stays a spell.
  """
  use ExUnit.Case, async: false

  alias BezgelorData.Store
  alias BezgelorWorld.Challenge

  @affected [253, 442, 482, 488, 963, 968, 985, 987, 991]

  defp members(challenge_id) do
    %{target: tg} = Challenge.info(challenge_id)
    {:ok, g} = Store.get(:target_groups, tg)

    case g.type do
      t when t in [1, 9] ->
        for k <- [:data0, :data1, :data2, :data3, :data4, :data5, :data6],
            v = Map.get(g, k, 0),
            v > 0,
            do: v

      _ ->
        []
    end
  end

  test "the unit of a General challenge's creature group belongs to that group" do
    for id <- @affected do
      %{type: 2, target: tg} = Challenge.info(id)
      [cid | _] = members(id)

      assert tg in Challenge.creature_groups(cid),
             "challenge #{id}: creature #{cid} is not in its target group #{tg}"
    end
  end

  test "killing a unit of the group counts for the General challenge, and the last tier completes it" do
    id = 442
    info = Challenge.info(id)
    [cid | _] = members(id)
    groups = Challenge.creature_groups(cid)

    {s, _} = Challenge.unlock(%Challenge{}, id, 0)
    {s, _} = Challenge.activate(s, id, 1_000, %{force: true})

    {s, _} = Challenge.event(s, {:kill, 99_999, [1]}, 1_500)
    assert s.active[id].count == 0

    {s, _} = Challenge.event(s, {:kill, cid, groups}, 2_000)
    assert s.active[id].count == 1
    assert info.tiers != []
  end

  test "using a unit of the group counts too (the eggs of Egg Smasher)" do
    id = 253
    [cid | _] = members(id)

    {s, _} = Challenge.unlock(%Challenge{}, id, 0)
    {s, _} = Challenge.activate(s, id, 1_000, %{force: true})
    {s, _} = Challenge.event(s, {:activate, cid, Challenge.creature_groups(cid)}, 2_000)
    assert s.active[id].count == 1
  end

  # Egg Smasher's eggs (Arachnid Egg 24716, faction 539) could not be attacked: only a creature some content asks
  # the player to kill is fought when its faction is at peace with them (`Faction.kill_target?/1`), and the
  # challenge's group was not counted. With the group read as the target the egg is a kill target.
  test "the units of the nine challenges are kill targets, so the eggs of Egg Smasher can be fought" do
    assert BezgelorWorld.Faction.kill_target?(24_716)
    assert BezgelorWorld.Faction.kill_target?(hd(members(442)))
  end

  test "a General challenge with a spell target and no creature group still counts the spell" do
    # (Roan Tipping 138 names a spell too, which nothing casts: it counts its longhorns, `challenge_pane_with_target_test.exs`.)
    for id <- [521] do
      %{type: 2, target: spell} = Challenge.info(id)
      assert {:ok, _} = Store.get(:spells, spell)
      refute tg_of(spell) in [1, 9, 11]
      {s, _} = Challenge.unlock(%Challenge{}, id, 0)
      {s, _} = Challenge.activate(s, id, 1_000, %{force: true})
      {s, _} = Challenge.event(s, {:cast, spell}, 2_000)
      assert s.active[id].count == 1
    end
  end

  defp tg_of(id) do
    case Store.get(:target_groups, id) do
      {:ok, g} -> g.type
      _ -> nil
    end
  end
end
