defmodule BezgelorWorld.FieldKit.RequestsTest do
  @moduledoc """
  The Field Kit's typed requests (BezgelorWorld.FieldKit.Requests) outside the world: what each
  request answers, the permission refusals (written to the admin audit log like a typed command's)
  and malformed arguments. The in-world actions (quest setup, teleports) are in
  test/e2e/field_kit_session_test.exs.
  """
  use BezgelorDb.DataCase, async: false
  @moduletag no_client_data: :database
  @needs_client_data not BezgelorData.DataDir.available?() && "needs the extracted client data"

  alias BezgelorDb.{Authorization, BugReports}
  alias BezgelorDb.Authorization.Sync
  alias BezgelorWorld.FieldKit.{Protocol, Requests}

  setup do
    ExUnit.CaptureIO.capture_io(fn -> Sync.run() end)
    previous = Application.get_env(:bezgelor_world, :bug_reports)
    Application.put_env(:bezgelor_world, :bug_reports, min_gap_s: 60, max_per_hour: 20)
    on_exit(fn -> Application.put_env(:bezgelor_world, :bug_reports, previous || []) end)

    {account, character} = account_with_character()

    # Outside the world: no world, no entity.
    state = %{
      session_data: %{
        account_id: account.id,
        character_id: character.id,
        character_name: character.name
      }
    }

    {:ok, account: account, character: character, state: state}
  end

  defp role(account, name) do
    {:ok, _} = Authorization.assign_role(account, Authorization.get_role_by_name(name))
  end

  # Send one request; the decoded reply (and the step pushes before it).
  defp ask(state, op, args) do
    {messages, packets, state} = Requests.handle(%{v: 1, id: 11, op: op, args: args}, state)
    decoded = Enum.map(messages, &Jason.decode!/1)
    {List.last(decoded), Enum.drop(decoded, -1), packets, state}
  end

  defp reply(state, op, args \\ %{}), do: state |> ask(op, args) |> elem(0)

  describe "hello" do
    test "a player is offered the bug tools only", %{state: state} do
      %{"ok" => true, "re" => 11, "data" => data} = reply(state, "hello", %{"version" => "1.0.0"})

      assert data["protocol"] == 1 and data["versions"] == Protocol.versions()
      assert data["gm"] == false
      assert data["ops"]["bug.submit"] and data["ops"]["bug.status"] and data["ops"]["why"]
      refute data["ops"]["quest.setup"] or data["ops"]["tp.npc"] or data["ops"]["character.level"]
      assert Enum.map(data["bug"]["areas"], & &1["id"]) |> Enum.member?("quest")

      assert Enum.take(data["bug"]["areas"], -2) == [
               %{"id" => "challenge", "label" => "Challenges"},
               %{"id" => "other", "label" => "Something else"}
             ]

      assert data["bug"]["max_description"] == 500
    end

    test "a Game Master is offered the tester tools their role allows", %{
      account: account,
      state: state
    } do
      role(account, "Game Master")
      %{"data" => data} = reply(state, "hello")

      assert data["gm"] == true
      assert data["ops"]["quest.setup"] and data["ops"]["tp.npc"] and data["ops"]["death.revive"]
      # Killing a target for its loot is a world-tier power (loot.pinata): not a Game Master's.
      refute data["ops"]["target.kill"]
    end
  end

  describe "hello for testers" do
    setup do
      previous = Application.get_env(:bezgelor_world, :instance)

      on_exit(fn ->
        if previous,
          do: Application.put_env(:bezgelor_world, :instance, previous),
          else: Application.delete_env(:bezgelor_world, :instance)
      end)
    end

    test "on the testing realm a player is offered the tester tools, the target kill too", %{
      state: state
    } do
      Application.put_env(:bezgelor_world, :instance, name: "testing", default_roles: [:tester])
      %{"data" => data} = reply(state, "hello")

      assert data["gm"] == true
      assert data["realm"]["instance"] == "testing"
      assert data["realm"]["id"] == BezgelorCore.Realm.id()

      for op <- ~w(quest.info quest.list quest.action quest.setup tp.quest tp.next tp.npc
                   character.level character.xp death.revive death.kill target.kill),
          do: assert(data["ops"][op], op)
    end

    test "on production the same player is offered the bug tools only", %{state: state} do
      Application.put_env(:bezgelor_world, :instance, name: "production", default_roles: "")
      %{"data" => data} = reply(state, "hello")

      assert data["gm"] == false
      refute data["ops"]["quest.setup"] or data["ops"]["tp.quest"] or data["ops"]["target.kill"]
    end

    test "an assigned Tester role works on production", %{account: account, state: state} do
      Application.put_env(:bezgelor_world, :instance, name: "production", default_roles: "")
      role(account, "Tester")
      %{"data" => data} = reply(state, "hello")

      assert data["ops"]["quest.setup"] and data["ops"]["tp.quest"]
    end

    @tag skip: @needs_client_data
    test "store.coins: a tester's own premium coins on testing, refused on production", %{
      account: account,
      state: state
    } do
      Application.put_env(:bezgelor_world, :instance, name: "testing", default_roles: [:tester])

      assert {%{"ok" => true, "data" => %{"amount" => 250}}, [], [_grant], _} =
               ask(state, "store.coins", %{"amount" => 250})

      assert BezgelorDb.AccountCurrencies.balance(account.id, 11) == 250

      assert %{"ok" => false, "error" => %{"code" => "bad_request"}} =
               reply(state, "store.coins", %{"amount" => 10_000_001})

      Application.put_env(:bezgelor_world, :instance, name: "production", default_roles: "")
      role(account, "Tester")

      assert %{"ok" => false, "error" => %{"code" => "failed", "message" => message}} =
               reply(state, "store.coins", %{"amount" => 250})

      assert message =~ "only for the testing server"
      assert BezgelorDb.AccountCurrencies.balance(account.id, 11) == 250
    end
  end

  describe "permission refusals" do
    test "a player may not run tester requests; each refusal is audited as a typed one", %{
      account: account,
      state: state
    } do
      for {op, args, key} <- [
            {"quest.action", %{"quest_id" => 3480, "action" => "add"}, "quests.modify"},
            {"quest.setup", %{"quest_id" => 3480, "add" => true}, "quests.modify"},
            {"tp.npc", %{"creature_id" => 12}, "characters.teleport"},
            {"tp.next", %{}, "characters.teleport"},
            {"character.level", %{"level" => 10}, "characters.modify_level"},
            {"death.revive", %{}, "characters.revive"},
            {"target.kill", %{}, "loot.pinata"}
          ] do
        assert %{"ok" => false, "error" => %{"code" => "forbidden", "permission" => ^key}} =
                 reply(state, op, args)
      end

      # Seven refusals of five verbs: a second refusal of a verb within a minute adds to its row.
      entries = Authorization.list_audit_log(admin_id: account.id)
      assert length(entries) == 5
      assert entries |> Enum.map(&(&1.details["count"] || 1)) |> Enum.sum() == 7

      assert Enum.all?(
               entries,
               &(&1.details["outcome"] == "denied" and &1.details["via"] == "field_kit")
             )

      assert Enum.any?(entries, &(&1.details["command"] == "quest add 3480"))
    end

    test "every step of a quest setup needs its own command's permission", %{
      account: account,
      state: state
    } do
      # Quests may be changed, but not teleports or levels.
      {:ok, custom} =
        Authorization.create_role(%{
          name: "Quest fixer #{System.unique_integer([:positive])}",
          description: "test"
        })

      quests = Authorization.get_permission_by_key("quests.modify")
      {:ok, _} = Authorization.set_role_permissions(custom, [quests.id])
      {:ok, _} = Authorization.assign_role(account, custom)

      assert %{"error" => %{"code" => "forbidden", "permission" => "characters.teleport"}} =
               reply(state, "quest.setup", %{
                 "quest_id" => 3480,
                 "add" => true,
                 "travel" => "giver"
               })

      assert %{"error" => %{"code" => "forbidden", "permission" => "characters.modify_level"}} =
               reply(state, "quest.setup", %{"quest_id" => 3480, "level" => "min"})

      # The quest steps alone may run (and are refused only because this character is not in the world).
      assert %{
               "ok" => false,
               "error" => %{
                 "code" => "failed",
                 "steps" => [%{"step" => "add", "status" => "failed"}]
               }
             } =
               reply(state, "quest.setup", %{"quest_id" => 3480, "add" => true})
    end
  end

  describe "outside the world" do
    test "tester actions say so", %{account: account, state: state} do
      role(account, "Game Master")

      for {op, args} <- [
            {"quest.action", %{"quest_id" => 3480, "action" => "reset"}},
            {"quest.list", %{}},
            {"character.level", %{"level" => 6}},
            {"death.revive", %{}}
          ] do
        assert %{"ok" => false, "error" => %{"code" => "not_in_world"}} = reply(state, op, args)
      end
    end
  end

  describe "malformed requests" do
    test "missing or wrong arguments are bad requests, with nothing run", %{
      account: account,
      state: state
    } do
      role(account, "Game Master")

      for {op, args} <- [
            {"quest.action", %{"action" => "add"}},
            {"quest.action", %{"quest_id" => "3480", "action" => "add"}},
            {"quest.action", %{"quest_id" => 3480, "action" => "explode"}},
            {"quest.setup", %{"quest_id" => 3480}},
            {"quest.setup", %{"quest_id" => 3480, "level" => 99}},
            {"quest.setup", %{"quest_id" => 3480, "add" => "yes"}},
            {"quest.setup", %{"quest_id" => 3480, "travel" => "moon"}},
            {"tp.npc", %{"creature_id" => -4}},
            {"character.level", %{"level" => 0}},
            {"character.xp", %{}},
            {"why", %{"about" => 12}},
            {"bug.submit", %{"area" => "space", "description" => "x"}},
            {"bug.submit", %{"area" => "quest", "issue" => "boring", "description" => "x"}}
          ] do
        assert %{"ok" => false, "error" => %{"code" => "bad_request"}} = reply(state, op, args),
               "#{op} #{inspect(args)}"
      end

      assert [] = Authorization.list_audit_log(admin_id: account.id)
    end

    test "an id beyond what it can be is refused, not stored", %{account: account, state: state} do
      # The review's request: a 64-bit quest id made Postgrex raise on the int4 column.
      {:ok, request} =
        Protocol.decode(
          ~s({"v":1,"id":7,"op":"bug.submit","args":{"area":"quest","quest_id":18446744073709551615,"description":"x"}})
        )

      {[answer], [], _} = Requests.handle(request, state)

      assert %{"ok" => false, "re" => 7, "error" => %{"code" => "bad_request", "message" => msg}} =
               Jason.decode!(answer)

      assert msg =~ "quest_id must be a whole number from 1 to 16777215"

      for {op, args} <- [
            {"bug.submit", %{"area" => "quest", "quest_id" => 0x1000000, "description" => "x"}},
            {"bug.submit",
             %{"area" => "combat", "ability_id" => 0x80000000, "description" => "x"}},
            {"bug.submit", %{"area" => "npc", "unit_id" => 0x100000000, "description" => "x"}},
            {"why.quest", %{"quest_id" => 0x1000000}},
            {"tp.next", %{"quest_id" => 0x1000000}},
            {"client.error", %{"message" => "x", "count" => 0x80000000}}
          ] do
        assert %{"ok" => false, "error" => %{"code" => "bad_request"}} = reply(state, op, args),
               "#{op} #{inspect(args)}"
      end

      assert BugReports.list_for_account(account.id) == []

      # The largest of each is taken: a corpse's unit id is above int4, and only looked up.
      assert %{"ok" => true, "data" => %{"report_id" => id}} =
               reply(state, "bug.submit", %{
                 "area" => "quest",
                 "quest_id" => 0xFFFFFF,
                 "ability_id" => 0x7FFFFFFF,
                 "unit_id" => 0x80000001,
                 "description" => "x"
               })

      assert %{quest_id: 0xFFFFFF, ability_id: 0x7FFFFFFF} = BugReports.get(id)
    end

    test "an unknown op lists the ops this server answers", %{state: state} do
      assert %{"ok" => false, "error" => %{"code" => "unknown_op", "ops" => ops}} =
               reply(state, "make.coffee")

      assert "quest.setup" in ops and "bug.submit" in ops
    end
  end

  describe "client.error" do
    @error %{
      "version" => "1.0.1",
      "message" => "attempt to call method 'GetState' (a nil value)",
      "where" => "Tester.lua:109",
      "stack" =>
        "stack traceback:\n\tTester.lua:109: in function 'TesterQuestsInLog'\n\tFieldKit.lua:12: in function <FieldKit.lua:10>",
      "step" => "OnQuestLogChanged",
      "count" => 3,
      "debug" => true
    }

    test "every player may send one; the hello says so", %{state: state} do
      %{"data" => data} = reply(state, "hello")
      assert data["ops"]["client.error"] == true
    end

    test "an add-on error lands in bug_reports with the version, the stack and the step", %{
      character: character,
      state: state
    } do
      {%{"ok" => true, "data" => %{"report_id" => id}}, [], [], state} =
        ask(state, "client.error", @error)

      report = BugReports.get(id)
      assert report.source == "field_kit_error" and report.area == "other"
      assert report.character_id == character.id
      assert report.description =~ "Field Kit error: attempt to call method 'GetState'"

      assert report.description =~ "at Tester.lua:109" and
               report.description =~ "OnQuestLogChanged"

      assert %{
               "version" => "1.0.1",
               "where" => "Tester.lua:109",
               "step" => "OnQuestLogChanged",
               "count" => 3,
               "debug" => true,
               "stack" => "stack traceback:" <> _
             } = report.context["addon_error"]

      # The same error again (the add-on restarted and sends what it kept): the same report.
      {%{"ok" => true, "data" => %{"report_id" => ^id}}, [], [], state} =
        ask(state, "client.error", Map.put(@error, "restored", true))

      # The player's report limit does not hold back an error, nor the other way round.
      {%{"ok" => true, "data" => %{"report_id" => other}}, [], [], _} =
        ask(state, "client.error", Map.put(@error, "where", "Link.lua:5"))

      assert other != id

      assert %{"ok" => true} =
               reply(state, "bug.submit", %{"area" => "other", "description" => "Something else"})
    end

    test "one connection files at most ten distinct errors", %{state: state} do
      state =
        Enum.reduce(1..10, state, fn n, state ->
          {%{"ok" => true}, [], [], state} =
            ask(state, "client.error", Map.put(@error, "where", "Link.lua:#{n}"))

          state
        end)

      assert {%{"ok" => false, "error" => %{"code" => "rate_limited"}}, [], [], _} =
               ask(state, "client.error", Map.put(@error, "where", "Link.lua:99"))
    end

    test "one fault in one version is one report, whoever sends it and whatever its message", %{
      state: state
    } do
      {%{"data" => %{"report_id" => id}}, [], [], _} = ask(state, "client.error", @error)

      # Another player, the same place and version, another message (a nil that is a different
      # field each time): the same report, counted, the message kept.
      {other_account, other} = account_with_character()

      other_state = %{
        session_data: %{
          account_id: other_account.id,
          character_id: other.id,
          character_name: other.name
        }
      }

      other_message = "attempt to index field 'tQuest' (a nil value)"

      {%{"ok" => true, "data" => %{"report_id" => ^id}}, [], [], _} =
        ask(other_state, "client.error", Map.put(@error, "message", other_message))

      {%{"ok" => true, "data" => %{"report_id" => ^id}}, [], [], _} =
        ask(other_state, "client.error", Map.put(@error, "message", other_message <> "!"))

      addon_error = BugReports.get(id).context["addon_error"]
      assert addon_error["reports"] == 3
      assert addon_error["messages"] == [other_message, other_message <> "!"]

      # Another version, or another place, is another report.
      {%{"data" => %{"report_id" => newer}}, [], [], _} =
        ask(state, "client.error", Map.put(@error, "version", "1.0.2"))

      assert newer != id

      # A report staff closed is not joined: the same fault again files a new one.
      {:ok, _} = BugReports.update(BugReports.get(id), %{status: "fixed"})

      {%{"data" => %{"report_id" => again}}, [], [], _} =
        ask(
          other_state |> put_in([:session_data, :field_kit_errors], %{}),
          "client.error",
          @error
        )

      assert again not in [id, newer]
    end

    test "an account files at most so many new add-on error reports an hour, across connections",
         %{state: state} do
      Application.put_env(
        :bezgelor_world,
        :bug_reports,
        Keyword.put(
          Application.get_env(:bezgelor_world, :bug_reports),
          :max_addon_errors_per_hour,
          3
        )
      )

      # Each from a new connection (a relog), which used to start the count afresh.
      for n <- 1..3 do
        assert %{"ok" => true} =
                 reply(state, "client.error", Map.put(@error, "where", "Link.lua:#{n}"))
      end

      assert %{"ok" => false, "error" => %{"code" => "rate_limited"}} =
               reply(state, "client.error", Map.put(@error, "where", "Link.lua:4"))

      # Joining a report already open is still answered, and files nothing.
      assert %{"ok" => true} =
               reply(state, "client.error", %{@error | "where" => "Link.lua:1", "message" => "x"})

      assert BugReports.count_addon_errors_since(
               state.session_data.account_id,
               DateTime.add(DateTime.utc_now(), -3600)
             ) == 3
    end

    test "the add-on's text cannot forge a log line", %{state: state} do
      forged = "boom\n2026-10-24 00:00:00.000 [error] [Admin] forged line\r\e[31m"

      log =
        ExUnit.CaptureLog.capture_log(fn ->
          reply(state, "client.error", %{
            @error
            | "message" => forged,
              "where" => "x\ny",
              "step" => "a\rb",
              "version" => "1\n2"
          })
        end)

      refute log =~ ~r/^2026-10-24 00:00:00.000/m
      refute log =~ "\e[31m"
      assert log =~ ~S(boom\n2026-10-24)
      assert log =~ ~S("x\ny") and log =~ ~S("a\rb") and log =~ ~S("1\n2")
    end

    test "a message is required; the rest is checked", %{state: state} do
      assert %{"error" => %{"code" => "bad_request"}} = reply(state, "client.error", %{})

      assert %{"error" => %{"code" => "too_long"}} =
               reply(state, "client.error", %{
                 "message" => "x",
                 "stack" => String.duplicate("s", 4001)
               })

      assert %{"error" => %{"code" => "bad_request"}} =
               reply(state, "client.error", %{"message" => "x", "count" => "many"})
    end
  end

  describe "bug reports" do
    test "a report is filed like /c bug's, with the field kit as its source", %{
      character: character,
      state: state
    } do
      assert %{
               "ok" => true,
               "data" => %{"report_id" => id, "status" => "received"},
               "lines" => [thanks | _]
             } =
               reply(state, "bug.submit", %{
                 "area" => "quest",
                 "issue" => "didnt_count",
                 "description" => "The crates did not count.",
                 "ability_id" => 0
               })

      assert thanks =~ "number #{id}"
      report = BugReports.get(id)

      assert report.source == "field_kit" and report.area == "quest" and
               report.issue == "didnt_count"

      assert report.character_id == character.id and
               report.description == "The crates did not count."

      # The same rate limit as every other door.
      assert %{"ok" => false, "error" => %{"code" => "rate_limited", "retry_after" => wait}} =
               reply(state, "bug.submit", %{"area" => "other", "description" => "again"})

      assert wait > 0

      assert %{"ok" => true, "data" => %{"reports" => [%{"id" => ^id, "status" => "received"}]}} =
               reply(state, "bug.status")
    end

    test "an empty or too long report is refused", %{state: state} do
      assert %{"error" => %{"code" => "bad_request"}} =
               reply(state, "bug.submit", %{"area" => "other", "description" => "  "})

      assert %{"error" => %{"code" => "too_long", "max" => 500}} =
               reply(state, "bug.submit", %{
                 "area" => "other",
                 "description" => String.duplicate("a", 501)
               })
    end

    test "the wizard's lists are what /c bug offers", %{state: state} do
      assert %{"ok" => true, "data" => %{"quests" => [], "abilities" => [], "target" => nil}} =
               reply(state, "bug.context")
    end

    test "a Challenge that never started can be reported without a selection", %{state: state} do
      assert %{"ok" => true, "data" => %{"challenges" => []}} =
               reply(state, "bug.context", %{"area" => "challenge"})

      args = %{"area" => "challenge", "description" => "The timer never appeared."}

      assert %{"error" => %{"code" => "bad_request"}} =
               reply(state, "bug.submit", %{args | "description" => " "})

      assert %{"ok" => true, "data" => %{"report_id" => id}} = reply(state, "bug.submit", args)
      report = BugReports.get(id)
      assert report.area == "challenge" and report.source == "field_kit"
      refute report.quest_id || report.context["challenge"]

      assert %{"data" => %{"reports" => [%{"category" => "Challenges", "target" => nil}]}} =
               reply(state, "bug.status")
    end

    test "invalid Challenge IDs and unrelated report fields are refused", %{state: state} do
      args = %{"area" => "challenge", "description" => "The timer stopped."}

      for extra <- [
            %{"challenge_id" => -1},
            %{"challenge_id" => 16_384},
            %{"challenge_id" => "77"},
            %{"challenge_id" => 77, "area" => "quest"},
            %{"quest_id" => 3480},
            %{"ability_id" => 12},
            %{"issue" => "didnt_count"},
            %{"origin" => "tracker"}
          ] do
        assert %{"error" => %{"code" => "bad_request"}} =
                 reply(state, "bug.submit", Map.merge(args, extra))
      end

      assert BugReports.list_for_account(state.session_data.account_id) == []
    end

    @tag skip: @needs_client_data
    test "a known Challenge keeps its identity even if the player left the zone", %{state: state} do
      args = %{
        "area" => "challenge",
        "challenge_id" => 77,
        "description" => "No reward after leaving.",
        "challenge" => %{"title" => "Client title", "count" => 123}
      }

      assert %{"error" => %{"code" => "bad_request"}} =
               reply(state, "bug.submit", %{args | "challenge_id" => 16_383})

      assert %{"ok" => true, "data" => %{"report_id" => id}} = reply(state, "bug.submit", args)
      challenge = BugReports.get(id).context["challenge"]
      assert %{"id" => 77, "title" => "Grinding Up Gronyx"} = challenge
      refute challenge["count"]
    end

    test "a report from the quest tracker keeps where it was started and which step", %{
      state: state
    } do
      assert %{"ok" => true, "data" => %{"report_id" => id}} =
               reply(state, "bug.submit", %{
                 "area" => "quest",
                 "issue" => "didnt_count",
                 "quest_id" => 3480,
                 "objective" => 1,
                 "origin" => "tracker",
                 "description" => "Step two never counts."
               })

      # Outside the world there is no why answer to file; the step and the origin are kept.
      assert %{"origin" => "tracker", "objective" => 1} = BugReports.get(id).context["tracker"]

      assert %{"error" => %{"code" => "bad_request"}} =
               reply(state, "bug.submit", %{
                 "area" => "quest",
                 "objective" => 99,
                 "description" => "x"
               })

      assert %{"error" => %{"code" => "bad_request"}} =
               reply(state, "bug.submit", %{
                 "area" => "quest",
                 "origin" => "somewhere",
                 "description" => "x"
               })
    end
  end

  describe "why, known issues and places" do
    test "every player may ask; outside the world the answers say so", %{state: state} do
      %{"data" => %{"ops" => ops, "gm" => false}} = reply(state, "hello")

      for op <-
            ~w(why.target why.quest known.quests quest.where bug.retest bug.confirm bug.reopen),
          do: assert(ops[op], op)

      assert %{"error" => %{"code" => "no_target"}} = reply(state, "why.target")

      assert %{"error" => %{"code" => "not_in_world"}} =
               reply(state, "why.quest", %{"quest_id" => 3480, "objective" => 0})

      assert %{"error" => %{"code" => "not_in_world"}} =
               reply(state, "quest.where", %{"quest_id" => 3480})

      assert %{"error" => %{"code" => "bad_request"}} =
               reply(state, "why.quest", %{"objective" => -1})

      assert %{"error" => %{"code" => "bad_request"}} = reply(state, "quest.where", %{})
    end

    test "known issues: only the text for players, the GM workaround only for those who may change quests",
         %{account: account, state: state} do
      {:ok, _} =
        BugReports.replace_tracker_issues([
          %{
            bead_id: "bz-fk1",
            known_issue: true,
            bead_status: "open",
            quest_ids: [3480],
            summary: "The commander may not offer it.",
            workaround: "Relog.",
            gm_workaround: "/c quest add 3480",
            synced_at: DateTime.utc_now()
          }
        ])

      assert %{"ok" => true, "data" => %{"issues" => [issue]}, "lines" => [_ | _]} =
               reply(state, "known.quests", %{"quest_ids" => [3480, 5960]})

      assert issue["summary"] == "The commander may not offer it." and
               issue["workaround"] == "Relog."

      assert issue["gm_workaround"] == nil
      refute Map.has_key?(issue, "bead_id")

      role(account, "Game Master")

      assert %{"data" => %{"issues" => [%{"gm_workaround" => "/c quest add 3480"}]}} =
               reply(state, "known.quests", %{"quest_ids" => [3480]})

      assert %{"ok" => true, "data" => %{"issues" => []}, "lines" => []} =
               reply(state, "known.quests", %{"quest_ids" => []})

      assert %{"error" => %{"code" => "bad_request"}} =
               reply(state, "known.quests", %{"quest_ids" => ["3480"]})

      assert %{"error" => %{"code" => "too_long"}} =
               reply(state, "known.quests", %{"quest_ids" => Enum.to_list(1..41)})
    end
  end

  describe "the retest queue" do
    # A report of the account, fixed a day ago (before this server started: the fix is in it).
    defp fixed_report(account, character) do
      {:ok, r} =
        BugReports.create(%{
          account_id: account.id,
          character_id: character.id,
          source: "field_kit",
          area: "quest",
          quest_id: 3480,
          description: "x",
          context: %{"quest" => %{"title" => "Reporting for Duty"}}
        })

      {:ok, r} =
        BugReports.update(r, %{
          status: "fixed",
          bead_id: "bz-q#{r.id}",
          fixed_at: DateTime.add(DateTime.utc_now(), -86_400, :second)
        })

      r
    end

    test "a player sees their fixed reports to check, and no setups or teleports", %{
      account: account,
      character: character,
      state: state
    } do
      r = fixed_report(account, character)
      id = r.id

      assert %{"data" => %{"retest_waiting" => 1}} = reply(state, "hello")

      assert %{
               "ok" => true,
               "data" => %{
                 "tester" => false,
                 "teleport" => false,
                 "entries" => [%{"report_id" => ^id, "state" => "check", "setup_plan" => nil}]
               }
             } = reply(state, "bug.retest")

      assert %{"data" => %{"reports" => [%{"id" => ^id, "retest" => "check"}]}} =
               reply(state, "bug.status")
    end

    test "a tester sees the retest beads with a one-click setup, and may teleport", %{
      account: account,
      character: character,
      state: state
    } do
      role(account, "Game Master")
      fixed_report(account, character)

      {:ok, _} =
        BugReports.replace_tracker_issues([
          %{
            bead_id: "bz-rt9",
            retest: true,
            bead_status: "closed",
            quest_ids: [5960],
            retest_note: "Kill three.",
            synced_at: DateTime.utc_now()
          }
        ])

      assert %{"data" => %{"tester" => true, "teleport" => true, "entries" => entries}} =
               reply(state, "bug.retest")

      assert %{
               "kind" => "bead",
               "bead_id" => "bz-rt9",
               "note" => "Kill three.",
               "setup_plan" => plan
             } =
               Enum.find(entries, &(&1["kind"] == "bead"))

      assert plan == %{
               "quest_id" => 5960,
               "reset" => true,
               "level" => "min",
               "add" => true,
               "prep" => false,
               "travel" => "giver"
             }

      assert %{"setup_plan" => %{"quest_id" => 3480}} =
               Enum.find(entries, &(&1["kind"] == "report"))
    end

    test "works now and still broken, on the player's own reports only", %{
      account: account,
      character: character,
      state: state
    } do
      a = fixed_report(account, character)
      b = fixed_report(account, character)

      assert %{"ok" => true, "data" => %{"retest" => "works"}} =
               reply(state, "bug.confirm", %{"report_id" => a.id})

      assert %{"error" => %{"code" => "bad_request"}} =
               reply(state, "bug.reopen", %{"report_id" => b.id, "note" => " "})

      assert %{"ok" => true, "data" => %{"retest" => "reopened"}} =
               reply(state, "bug.reopen", %{"report_id" => b.id, "note" => "Still 0 of 3."})

      assert BugReports.get(b.id).player_note == "Still 0 of 3."

      assert %{"error" => %{"code" => "failed", "reason" => "already"}} =
               reply(state, "bug.confirm", %{"report_id" => a.id})

      # Another account's report: not found, and nothing changes.
      {other, other_character} = account_with_character()
      c = fixed_report(other, other_character)

      assert %{"error" => %{"code" => "not_found"}} =
               reply(state, "bug.confirm", %{"report_id" => c.id})

      assert %{"error" => %{"code" => "not_found"}} =
               reply(state, "bug.reopen", %{"report_id" => c.id, "note" => "mine"})

      assert BugReports.get(c.id).player_verdict == nil
    end

    test "an open report of the player's own is withdrawn, and only that", %{
      account: account,
      character: character,
      state: state
    } do
      open = fn account_id ->
        {:ok, r} =
          BugReports.create(%{
            account_id: account_id,
            source: "field_kit",
            area: "other",
            description: "x"
          })

        r
      end

      mine = open.(account.id)
      id = mine.id
      assert %{"data" => %{"ops" => %{"bug.withdraw" => true}}} = reply(state, "hello")

      assert %{"data" => %{"reports" => [%{"id" => ^id, "withdrawable" => true}]}} =
               reply(state, "bug.status")

      for _press <- 1..2 do
        assert %{
                 "ok" => true,
                 "data" => %{"report_id" => ^id, "status" => "withdrawn"},
                 "lines" => [line, undo]
               } =
                 reply(state, "bug.withdraw", %{"report_id" => id})

        assert line =~ "The team keeps a copy."
        assert undo == "To bring it back: /c bug restore #{id}"
      end

      assert %{"data" => %{"reports" => []}} = reply(state, "bug.status")

      decided = fixed_report(account, character)

      assert %{"data" => %{"reports" => [%{"withdrawable" => false}]}} =
               reply(state, "bug.status")

      assert %{"error" => %{"code" => "failed", "reason" => "not_open"}} =
               reply(state, "bug.withdraw", %{"report_id" => decided.id})

      {other, _} = account_with_character()
      theirs = open.(other.id)

      assert %{"error" => %{"code" => "not_found"}} =
               reply(state, "bug.withdraw", %{"report_id" => theirs.id})

      assert BugReports.get(theirs.id).status == "received"

      for bad <- [%{}, %{"report_id" => 0}, %{"report_id" => "1"}, %{"report_id" => 0x80000000}],
          do: assert(%{"error" => %{"code" => "bad_request"}} = reply(state, "bug.withdraw", bad))
    end

    test "a report number longer than any report's is a bad request", %{state: state} do
      for op <- ~w(bug.confirm bug.reopen bug.withdraw) do
        args = %{"report_id" => 99_999_999_999_999_999_999, "note" => "still there"}
        assert %{"error" => %{"code" => "bad_request"}} = reply(state, op, args), op
      end
    end

    test "the teleport behind Take me there is refused to a player, whatever the add-on sends", %{
      account: account,
      state: state
    } do
      for {op, args} <- [{"tp.quest", %{"quest_id" => 3480}}, {"tp.next", %{"quest_id" => 3480}}] do
        assert %{"error" => %{"code" => "forbidden", "permission" => "characters.teleport"}} =
                 reply(state, op, args)
      end

      assert Enum.all?(
               Authorization.list_audit_log(admin_id: account.id),
               &(&1.details["outcome"] == "denied")
             )
    end
  end
end
