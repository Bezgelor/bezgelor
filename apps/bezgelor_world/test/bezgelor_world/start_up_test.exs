defmodule BezgelorWorld.StartUpTest do
  # The tables every zone reads are built once, before the zones, and a table that fails never keeps
  # the zones from starting. Injected functions only: no tables, no database, no zones.
  use ExUnit.Case, async: true
  @moduletag :no_client_data

  import ExUnit.CaptureLog

  alias BezgelorWorld.StartUp

  defp recorder do
    {:ok, agent} = Agent.start_link(fn -> [] end)
    agent
  end

  defp note(agent, what), do: Agent.update(agent, &[what | &1])
  defp seen(agent), do: agent |> Agent.get(& &1) |> Enum.reverse()

  describe "run/3" do
    test "builds the tables in the order given and starts the zones after the last one" do
      log = recorder()

      results =
        StartUp.run(
          [
            {:one, fn -> note(log, :one) end},
            {:two, fn -> note(log, :two) end},
            {:three, fn -> note(log, :three) end}
          ],
          fn -> note(log, :zones) end
        )

      assert seen(log) == [:one, :two, :three, :zones]
      assert results == [one: :ok, two: :ok, three: :ok]
    end

    test "a table that raises is logged, the others are built and the zones start" do
      log = recorder()

      out =
        capture_log(fn ->
          results =
            StartUp.run(
              [
                {:one, fn -> note(log, :one) end},
                {:broken, fn -> raise "no such table" end},
                {:three, fn -> note(log, :three) end}
              ],
              fn -> note(log, :zones) end
            )

          send(self(), {:results, results})
        end)

      assert_received {:results, results}
      assert seen(log) == [:one, :three, :zones]
      assert [one: :ok, broken: {:failed, {:raised, "no such table"}}, three: :ok] = results
      assert out =~ "broken failed"
    end

    test "a table that exits or throws is logged, the zones still start" do
      log = recorder()

      capture_log(fn ->
        results =
          StartUp.run(
            [
              {:exits, fn -> exit(:ets_gone) end},
              {:throws, fn -> throw(:oops) end},
              {:last, fn -> note(log, :last) end}
            ],
            fn -> note(log, :zones) end
          )

        send(self(), {:results, results})
      end)

      assert_received {:results, results}

      assert [exits: {:failed, {:exit, :ets_gone}}, throws: {:failed, {:throw, :oops}}, last: :ok] =
               results

      assert seen(log) == [:last, :zones]
    end

    test "a table that hangs is stopped at the limit and the zones start" do
      log = recorder()

      out =
        capture_log(fn ->
          results =
            StartUp.run(
              [
                {:hangs, fn -> Process.sleep(:infinity) end},
                {:after_hang, fn -> note(log, :after_hang) end}
              ],
              fn -> note(log, :zones) end,
              limit_ms: 50
            )

          send(self(), {:results, results})
        end)

      assert_received {:results, results}
      assert results == [hangs: {:failed, :timeout}, after_hang: :ok]
      assert seen(log) == [:after_hang, :zones]
      assert out =~ "hangs ran past 50 ms"
    end

    test "every table failing still starts the zones" do
      log = recorder()

      capture_log(fn ->
        StartUp.run(
          [{:a, fn -> raise "a" end}, {:b, fn -> exit(:b) end}],
          fn -> note(log, :zones) end
        )
      end)

      assert seen(log) == [:zones]
    end

    test "without a zones function it builds the tables and starts nothing" do
      log = recorder()
      assert StartUp.run([{:one, fn -> note(log, :one) end}], nil) == [one: :ok]
      assert seen(log) == [:one]
    end

    test "the tables are built in processes of their own, not in the caller" do
      log = recorder()
      StartUp.run([{:one, fn -> note(log, self()) end}], nil)
      assert [pid] = seen(log)
      refute pid == self()
    end
  end

  describe "tables/1" do
    test "without the warm-up setting only the tables a zone cannot do without in time" do
      assert Enum.map(StartUp.tables(false), &elem(&1, 0)) ==
               [:quest_relations, :pass_through_units, :challenge, :step_forms, :tag_auras, :scan_steps]
    end

    test "with it the objective and faction tables, the live events' quests and the datacubes follow, in that order" do
      assert Enum.map(StartUp.tables(true), &elem(&1, 0)) ==
               [
                 :quest_relations,
                 :pass_through_units,
                 :challenge,
                 :step_forms,
                 :tag_auras,
                 :scan_steps,
                 :objective_rules,
                 :faction,
                 :live_event_quests,
                 :datacubes
               ]
    end

    test "every table is a function of no arguments" do
      for {_name, fun} <- StartUp.tables(true), do: assert(is_function(fun, 0))
    end
  end
end
