defmodule BezgelorProtocol.RestedXpTest do
  use ExUnit.Case, async: true

  alias BezgelorProtocol.RestedXp
  alias BezgelorWorld.Quest.Experience

  # Level 3 -> 4 spans 2860 - 1710 = 1150 experience.
  test "offline time fills the pool, 5% of the level span per hour, up to 1.5 levels" do
    assert RestedXp.accrue(0, 3, 10 * 60) == 0
    assert RestedXp.accrue(0, 3, 3600) == 57
    assert RestedXp.accrue(100, 3, 2 * 3600) == 215
    assert RestedXp.accrue(0, 3, 1000 * 3600) == 1725
  end

  # XpPerLevel's row for level 51 is a placeholder (2 147 483 647 experience), not a level to reach.
  test "the last level has no rest experience, however long the character was offline" do
    day = 24 * 3600
    assert RestedXp.accrue(0, 50, day) == 0
    assert RestedXp.accrue(0, 50, 365 * day) == 0
    # what earlier logins added is dropped, also on a quick relog
    assert RestedXp.accrue(1_788_000_000, 50, day) == 0
    assert RestedXp.accrue(1_788_000_000, 50, 60) == 0

    # level 49 -> 50 spans 2 498 080
    assert RestedXp.accrue(0, 49, 3600) == 124_904
    assert RestedXp.accrue(0, 49, 1000 * 3600) == 3_747_120
  end

  test "kills and quests take their 50% bonus from the pool, no more than it holds" do
    assert %{rest_used: 12, packet: %{total_xp_gained: 36}} = Experience.grant(3, 1710, 24, 2, 100)
    assert %{rest_used: 5, packet: %{total_xp_gained: 29}} = Experience.grant(3, 1710, 24, 2, 5)
    assert %{rest_used: 0, packet: %{total_xp_gained: 24}} = Experience.grant(3, 1710, 24, 2, 0)
    # Quest experience takes it too (the wiki: rested XP "boosts experience gains on quests and kills").
    assert %{rest_used: 76, packet: %{total_xp_gained: 228}} = Experience.grant(3, 1710, 152, 3, 100)
    # Other sources (a GM grant, reason 1) never do.
    assert %{rest_used: 0} = Experience.grant(3, 1710, 152, 1, 100)
  end

  test "ModifyRestedXP adds levels' worth of rest experience, within the pool" do
    span = div(RestedXp.cap(32) * 2, 3)

    # Flask of R&R 5.0 and Primal Elixir 1.5 fill it; the debug spell's -1.5 empties it.
    assert RestedXp.modify(0, 32, 5.0) == RestedXp.cap(32)
    assert RestedXp.modify(100, 32, 1.5) == RestedXp.cap(32)
    assert RestedXp.modify(RestedXp.cap(32), 32, -1.5) == 0
    assert_in_delta RestedXp.modify(100, 32, 0.5), 100 + span * 0.5, 1

    # A pool above the cap (an earlier level's) is not cut; at the level cap nothing changes.
    assert RestedXp.modify(RestedXp.cap(32) + 7, 32, 5.0) == RestedXp.cap(32) + 7
    assert RestedXp.modify(40, 50, 5.0) == 40
  end
end
