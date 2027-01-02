defmodule BezgelorWorld.DayOne.RespawnWaitTest do
  @moduledoc """
  The day-one bot waits for a unit of an objective to come back when no live one is in reach
  (`BezgelorWorld.DayOne.Bot.respawn_wait/3`, `pending_respawns/2`). The overkill-gear bot killed
  the three Cartel holdouts of "The Justice Assembly" (4784, objective 6634) with its area spells
  at 66 to 69 s of the drill of cace644e, found none alive within 150 m, and gave the objective up:
  their respawn was 60 s. In the drill of f1da7fda the bot had killed two of them at 72 and 74 s;
  at 76 s, after the talk that starts the quest, the zone listed none of the three (a killed unit's
  corpse is taken out of the list, and it is back at its respawn), so the bot found no dead one in
  reach and gave up at once. A live spawn in reach that the zone does not list is waited for too.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.DayOne.Bot

  @budget 1_200_000

  test "no wait when no unit of the objective lies dead in reach" do
    assert Bot.respawn_wait(0, 0, @budget) == :none
  end

  test "a dead unit in reach is waited for, longer than its 60 s respawn" do
    assert {:wait, ms} = Bot.respawn_wait(3, 70_000, @budget)
    assert ms > 60_000
  end

  test "no wait when the budget cannot hold the wait" do
    assert Bot.respawn_wait(3, @budget - 60_000, @budget) == :none
  end

  describe "the path of drill 74756195 (fast mode, quest 4784)" do
    # The drill runs in fast mode: the objective's budget is 90 s from the start of its use loop
    # (`objective_budget/1`), and the run's deadline is 1500 s from the start of the drill. At 77.6 s
    # the talk started the quest; the killed holdouts were unlisted and their three spawns in reach,
    # so the wait is pending. The wait must be held by the run's deadline: the objective's 90 s
    # budget cannot hold a 90 s wait (that was the cause; the caller now passes the run's deadline).
    test "the objective's fast-mode budget cannot hold the wait, the run's deadline can" do
      now = 77_605
      objective_budget = now + 90_000
      run_deadline = now + 1_420_000

      assert Bot.pending_respawns(0, 3) == 3
      assert Bot.respawn_wait(3, now, objective_budget) == :none
      assert {:wait, 90_000} = Bot.respawn_wait(3, now, run_deadline)
    end

    test "no wait once the run's deadline cannot hold it" do
      now = 1_400_000
      assert Bot.respawn_wait(3, now, now + 90_000) == :none
    end
  end

  describe "pending_respawns/2" do
    test "the dead units in reach count while the zone lists the objective's units there" do
      assert Bot.pending_respawns(2, 0) == 2
    end

    test "no unit of the objective listed in reach, and a live spawn there that is not listed: waited for" do
      # Dead or unseen, the same wait: the unseen spawns are the ones the zone has despawned or not made yet.
      assert Bot.pending_respawns(0, 3) == 3
      assert {:wait, ms} = Bot.respawn_wait(Bot.pending_respawns(0, 3), 0, @budget)
      assert ms == 90_000
    end

    test "nothing dead, nothing unseen: no wait" do
      assert Bot.pending_respawns(0, 0) == 0
      assert Bot.respawn_wait(Bot.pending_respawns(0, 0), 0, @budget) == :none
    end

    test "the unseen-spawn wait is also held to the budget" do
      assert Bot.respawn_wait(Bot.pending_respawns(0, 3), @budget - 60_000, @budget) == :none
    end
  end
end
