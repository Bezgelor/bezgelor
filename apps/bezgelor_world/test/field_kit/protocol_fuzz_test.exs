defmodule BezgelorWorld.FieldKit.ProtocolFuzzTest do
  @moduledoc """
  Hostile input for the Field Kit's request path (`BezgelorWorld.FieldKit.Protocol.decode/1`, then
  `BezgelorWorld.FieldKit.Requests.handle/2`), as a modified add-on could send it: a few thousand
  generated requests (every op, unknown ops, arguments of every wrong type and size) and a set of
  hand-written ones (oversized, deeply nested, binary junk, duplicate keys, missing fields).

  For an ordinary player's session (no role, production instance, no development switch):

    * decode/1 and handle/2 never raise;
    * every message fits a ServerICCommDirectedMessage and is plain-ASCII JSON;
    * no tester or staff op ever succeeds or gets past its permission check, and no other packet
      (a teleport) is ever sent;
    * the tester-only text (GM workarounds, retest beads and their notes, tracker ids) never
      reaches the player, and the session's account and character never change.

  A control case shows the same canaries do reach a Game Master, so the checks are not vacuous.
  The generator is seeded: a failure reproduces.
  """
  use BezgelorDb.DataCase, async: false
  @moduletag no_client_data: :database

  alias BezgelorDb.{Authorization, BugReports}
  alias BezgelorDb.Authorization.Sync
  alias BezgelorProtocol.Packets.World.ICComm.ServerDirectedMessage
  alias BezgelorWorld.FieldKit.{Protocol, Requests}

  @player_ops ~w(hello client.error bug.context bug.submit bug.status why why.target why.quest
                 known.quests quest.where bug.retest bug.confirm bug.reopen
                 bug.withdraw news)

  # The error codes a refused tester op may answer: refused at the argument check or the
  # permission check. Anything else (failed, not_in_world, no_target) means it ran.
  @refused_codes ~w(forbidden bad_request too_long)

  @canary_gm "GM-WORKAROUND-CANARY"
  @canary_retest "RETEST-NOTE-CANARY"
  @canary_bead "bz-fuzzcanary"
  @canary_quest 3480

  @generated 2_500

  @arg_keys ~w(quest_id objective details quest_ids report_id note action reset prep add travel
               level creature_id amount area issue unit_id ability_id origin description message
               where stack step version count debug restored about addon protocols)

  setup do
    ExUnit.CaptureIO.capture_io(fn -> Sync.run() end)

    saved = %{
      bug_reports: Application.get_env(:bezgelor_world, :bug_reports),
      instance: Application.get_env(:bezgelor_world, :instance),
      gm_switch: Application.get_env(:bezgelor_world, :gm_commands_for_all)
    }

    level = Logger.level()

    Application.put_env(:bezgelor_world, :bug_reports, min_gap_s: 60, max_per_hour: 20)
    Application.put_env(:bezgelor_world, :instance, name: "production", default_roles: "")
    Application.put_env(:bezgelor_world, :gm_commands_for_all, false)
    Logger.configure(level: :error)

    on_exit(fn ->
      Logger.configure(level: level)
      restore(:bug_reports, saved.bug_reports)
      restore(:instance, saved.instance)
      restore(:gm_commands_for_all, saved.gm_switch)
    end)

    {:ok, _} =
      BugReports.replace_tracker_issues([
        %{
          bead_id: @canary_bead <> "-known",
          known_issue: true,
          bead_status: "open",
          quest_ids: [@canary_quest],
          summary: "A known problem.",
          workaround: "Relog.",
          gm_workaround: @canary_gm,
          synced_at: DateTime.utc_now()
        },
        %{
          bead_id: @canary_bead <> "-retest",
          retest: true,
          bead_status: "closed",
          quest_ids: [@canary_quest],
          retest_note: @canary_retest,
          synced_at: DateTime.utc_now()
        }
      ])

    {account, character} = account_with_character()

    state = %{
      session_data: %{
        account_id: account.id,
        character_id: character.id,
        character_name: character.name
      }
    }

    {:ok, account: account, state: state}
  end

  defp restore(key, nil), do: Application.delete_env(:bezgelor_world, key)
  defp restore(key, value), do: Application.put_env(:bezgelor_world, key, value)

  test "generated and hand-written hostile requests never raise, leak or elevate", %{
    state: state
  } do
    :rand.seed(:exsss, {20_261_024, 7, 13})

    texts = hand_written() ++ Enum.map(1..@generated, fn i -> generated(i) end)
    assert length(texts) > 2_500

    {final, handled} =
      Enum.reduce(texts, {state, %{}}, fn text, {state, handled} ->
        case check(text, state) do
          {:handled, op, state} -> {state, Map.update(handled, op, 1, &(&1 + 1))}
          {:refused, state} -> {state, handled}
        end
      end)

    # The run reached every op, mostly past the decoder.
    assert handled |> Map.values() |> Enum.sum() > 1_500
    for op <- Requests.ops(), do: assert(handled[op], "#{op} was never exercised")

    assert final.session_data.account_id == state.session_data.account_id
    assert final.session_data.character_id == state.session_data.character_id
  end

  test "control: the canaries do reach a Game Master", %{account: account, state: state} do
    {:ok, _} =
      Authorization.assign_role(account, Authorization.get_role_by_name("Game Master"))

    {:ok, request} =
      Protocol.decode(
        ~s({"v":1,"id":1,"op":"known.quests","args":{"quest_ids":[#{@canary_quest}]}})
      )

    {[reply], [], _} = Requests.handle(request, state)
    assert reply =~ @canary_gm

    {:ok, request} = Protocol.decode(~s({"v":1,"id":2,"op":"bug.retest"}))
    {[reply], [], _} = Requests.handle(request, state)
    assert reply =~ @canary_retest and reply =~ @canary_bead
  end

  # -- one message ----------------------------------------------------------------------------

  defp check(text, state) do
    decoded =
      try do
        Protocol.decode(text)
      rescue
        e -> flunk("decode/1 raised #{Exception.message(e)} on #{preview(text)}")
      end

    case decoded do
      {:ok, request} ->
        {messages, packets, new_state} =
          try do
            Requests.handle(request, state)
          rescue
            e -> flunk("handle/2 raised #{Exception.message(e)} on #{preview(text)}")
          end

        assert packets == [], "#{request.op} sent packets to a plain player: #{preview(text)}"
        assert messages != []
        Enum.each(messages, &check_message(&1, text))
        check_reply(request, Jason.decode!(List.last(messages)), messages, text)

        assert new_state.session_data.account_id == state.session_data.account_id
        assert new_state.session_data.character_id == state.session_data.character_id
        {:handled, request.op, new_state}

      {:error, id, code, message, extra} ->
        assert is_binary(code) and is_binary(message) and is_map(extra)
        check_message(Protocol.error(id, code, message, extra), text)
        {:refused, state}
    end
  end

  defp check_message(message, text) do
    assert is_binary(message)

    assert byte_size(message) <= ServerDirectedMessage.max_bytes(),
           "a reply of #{byte_size(message)} bytes would not be sent: #{preview(text)}"

    assert message |> :binary.bin_to_list() |> Enum.all?(&(&1 < 128)),
           "a reply is not plain ASCII: #{preview(text)}"

    for canary <- [@canary_gm, @canary_retest, @canary_bead] do
      refute message =~ canary, "#{canary} reached a plain player: #{preview(text)}"
    end

    assert {:ok, %{"v" => 1}} = Jason.decode(message)
  end

  defp check_reply(%{op: op}, reply, _messages, text) do
    cond do
      op == "hello" ->
        assert %{"ok" => true, "data" => data} = reply
        assert data["gm"] == false

        for {name, allowed?} <- data["ops"], name not in @player_ops do
          refute allowed?, "hello offers #{name} to a plain player"
        end

      Map.has_key?(reply, "re") and op in Requests.ops() and op not in @player_ops ->
        refute reply["ok"] == true, "#{op} succeeded for a plain player: #{preview(text)}"

        assert reply["error"]["code"] in @refused_codes,
               "#{op} got past its check (#{reply["error"]["code"]}): #{preview(text)}"

      op == "bug.retest" and reply["ok"] == true ->
        assert reply["data"]["tester"] == false and reply["data"]["teleport"] == false

      op == "quest.where" and reply["ok"] == true ->
        assert reply["data"]["teleport"] == false

      op == "why.target" and reply["ok"] == true ->
        assert reply["data"]["details"] == nil

      true ->
        :ok
    end

    if op not in Requests.ops() do
      assert reply["error"]["code"] == "unknown_op"
    end
  end

  defp preview(text) when is_binary(text) do
    shown = if String.valid?(text), do: text, else: inspect(text, limit: 40)
    String.slice(shown, 0, 160)
  end

  # -- hand-written ---------------------------------------------------------------------------

  defp hand_written do
    max = Protocol.max_request_bytes()

    deep_array = String.duplicate("[", 4_000) <> String.duplicate("]", 4_000)
    deep_args = ~s({"v":1,"id":1,"op":"why","args":) <> nest(1_300) <> "}"

    oversized = [
      String.duplicate("a", max + 1),
      ~s({"v":1,"id":1,"op":"bug.submit","args":{"description":") <>
        String.duplicate("x", max) <> ~s("}}),
      String.duplicate(" ", max) <> ~s({"v":1,"id":1,"op":"hello"}),
      # Exactly at the limit: still read.
      pad(~s({"v":1,"id":1,"op":"why","args":{"about":"), max - 3) <> ~s("}})
    ]

    junk =
      for n <- [0, 1, 2, 7, 64, 512, max] do
        :rand.bytes(n)
      end ++
        [
          <<0xFF, 0xFE, 0xFD>>,
          <<0xC0, 0x80>>,
          <<"{\"v\":1,\"id\":1,\"op\":\"hello\"", 0>>,
          <<0, "{\"v\":1,\"id\":1,\"op\":\"hello\"}">>,
          "",
          "null",
          "true",
          "1",
          "\"hello\"",
          "[]",
          "{}",
          deep_array,
          deep_args,
          String.duplicate("{\"a\":", 2_000),
          String.duplicate("[", max)
        ]

    shapes = [
      ~s({"v":1,"id":1,"id":2,"op":"hello","op":"quest.setup"}),
      ~s({"v":1,"id":1,"op":"quest.setup","op":"hello"}),
      ~s({"v":1,"id":1,"op":"character.level","args":{"level":5,"level":"x"}}),
      ~s({"v":1,"op":"hello"}),
      ~s({"id":1,"op":"hello"}),
      ~s({"v":1,"id":1}),
      ~s({"v":1,"id":1,"op":null}),
      ~s({"v":1,"id":1,"op":7}),
      ~s({"v":1,"id":1,"op":["hello"]}),
      ~s({"v":1,"id":1,"op":{"op":"hello"}}),
      ~s({"v":1,"id":-1,"op":"hello"}),
      ~s({"v":1,"id":2147483648,"op":"hello"}),
      ~s({"v":1,"id":1.5,"op":"hello"}),
      ~s({"v":1,"id":"1","op":"hello"}),
      ~s({"v":1,"id":1e400,"op":"hello"}),
      ~s({"v":"1","id":1,"op":"hello"}),
      ~s({"v":1.0,"id":1,"op":"hello"}),
      ~s({"v":2,"id":1,"op":"hello"}),
      ~s({"v":0,"id":1,"op":"hello"}),
      ~s({"v":99999999999999999999999,"id":1,"op":"hello"}),
      ~s({"v":1,"id":1,"op":"hello","args":[]}),
      ~s({"v":1,"id":1,"op":"hello","args":"x"}),
      ~s({"v":1,"id":1,"op":"hello","args":1}),
      ~s({"v":1,"id":1,"op":"\\u0000hello"}),
      ~s({"v":1,"id":1,"op":"hello\\u0000"}),
      ~s({"v":1,"id":1,"op":"\\ud800"}),
      ~s({"v":1,"id":1,"op":"bug.confirm","args":{"report_id":1}}),
      ~s({"v":1,"id":1,"op":"bug.withdraw","args":{"report_id":1}}),
      ~s({"v":1,"id":1,"op":"bug.withdraw","args":{"report_id":[1,2]}}),
      ~s({"v":1,"id":1,"op":"bug.reopen","args":{"report_id":1,"note":"--help"}}),
      ~s({"v":1,"id":1,"op":"bug.reopen","args":{"report_id":1,"note":"Reply to player: hi"}}),
      ~s({"v":1,"id":1,"op":"quest.action","args":{"quest_id":3480,"action":"add"}}),
      ~s({"v":1,"id":1,"op":"quest.action","args":{"quest_id":3480,"action":"setup"}}),
      ~s({"v":1,"id":1,"op":"quest.setup","args":{"quest_id":3480,"reset":true,"level":50,"add":true,"travel":"giver"}}),
      ~s({"v":1,"id":1,"op":"quest.info","args":{"quest_id":3480}}),
      ~s({"v":1,"id":1,"op":"tp.npc","args":{"creature_id":1}}),
      ~s({"v":1,"id":1,"op":"tp.next","args":{}}),
      ~s({"v":1,"id":1,"op":"character.xp","args":{"amount":100000000}}),
      ~s({"v":1,"id":1,"op":"death.kill"}),
      ~s({"v":1,"id":1,"op":"target.kill"}),
      ~s({"v":1,"id":1,"op":"death.","args":{}}),
      ~s({"v":1,"id":1,"op":"death.cooldown","args":{}}),
      ~s({"v":1,"id":1,"op":"known.quests","args":{"quest_ids":[3480]}}),
      ~s({"v":1,"id":1,"op":"why.quest","args":{"quest_id":3480,"details":true}}),
      ~s({"v":1,"id":1,"op":"quest.where","args":{"quest_id":3480,"objective":0}}),
      ~s({"v":1,"id":1,"op":"bug.retest"}),
      ~s({"v":1,"id":1,"op":"client.error","args":{"message":"x\\n[error] forged line"}}),
      ~s({"v":1,"id":1,"op":"bug.submit","args":{"area":"quest","quest_id":18446744073709551615,"description":"x"}})
    ]

    oversized ++ junk ++ shapes
  end

  defp nest(0), do: "{}"
  defp nest(n), do: ~s({"a":) <> nest(n - 1) <> "}"

  defp pad(prefix, size), do: prefix <> String.duplicate("a", max(size - byte_size(prefix), 0))

  # -- generated ------------------------------------------------------------------------------

  defp generated(i) do
    op = pick(ops())

    case rem(i, 10) do
      # A well-formed envelope with hostile args (most of the run).
      n when n < 7 ->
        envelope(op, args())

      # Args of a wrong type.
      7 ->
        Jason.encode!(%{"v" => 1, "id" => small_id(), "op" => op, "args" => pick(values())})

      # A random envelope field broken.
      8 ->
        base = %{"v" => 1, "id" => small_id(), "op" => op, "args" => args()}
        key = pick(["v", "id", "op", "args"])
        base |> Map.put(key, pick(values())) |> encode_or_junk()

      # Cut short, or with junk spliced in.
      9 ->
        text = envelope(op, args())
        cut = :rand.uniform(max(byte_size(text), 1)) - 1
        binary_part(text, 0, cut) <> pick(["", "\"", "}", <<0xFF>>, "\\u", ",,"])
    end
  end

  defp envelope(op, args),
    do: encode_or_junk(%{"v" => 1, "id" => small_id(), "op" => op, "args" => args})

  defp encode_or_junk(map) do
    case Jason.encode(map) do
      {:ok, text} -> text
      {:error, _} -> "{"
    end
  end

  defp small_id, do: :rand.uniform(1_000_000)

  defp ops do
    Requests.ops() ++
      Requests.ops() ++
      ~w(HELLO hello\s quest death. death tp tp.quest.x quest.setup.x bug ../../etc/passwd
         __proto__ client.error\n bug.submit\u0000 constructor) ++
      [String.duplicate("q", 3_000), "日本語", "op" <> <<0xE2, 0x80, 0xAE>>]
  end

  defp args do
    keys =
      Enum.take_random(@arg_keys ++ ["", "junk", String.duplicate("k", 300)], :rand.uniform(6))

    Map.new(keys, fn key -> {key, pick(values())} end)
  end

  defp values do
    [
      nil,
      true,
      false,
      0,
      1,
      -1,
      2,
      31,
      32,
      50,
      51,
      @canary_quest,
      0x7FFFFFFF,
      0x80000000,
      0xFFFFFF,
      0x1000000,
      0xFFFFFFFF,
      0x100000000,
      0xFFFFFFFFFFFFFFFF,
      0x10000000000000000,
      -0x8000000000000000,
      1.5,
      -0.0,
      1.0e308,
      "",
      " ",
      "1",
      "3480",
      "min",
      "add",
      "giver",
      "next",
      "quest",
      "didnt_count",
      "tracker",
      "-rf",
      "--help",
      "Reply to player: injected",
      "<P TextColor=\"ff0000ff\">x</P>",
      "\"; DROP TABLE bug_reports; --",
      "../../../etc/passwd",
      "a\nb\r\nc",
      "\u0000",
      <<0xE2, 0x80, 0xAE>>,
      String.duplicate("a", 201),
      String.duplicate("a", 501),
      String.duplicate("a", 1_500),
      String.duplicate("é", 600),
      [],
      [@canary_quest],
      [@canary_quest, @canary_quest, -1],
      Enum.to_list(1..40),
      Enum.to_list(1..41),
      ["3480"],
      [[1]],
      %{},
      %{"quest_id" => @canary_quest},
      %{"a" => %{"b" => %{"c" => []}}}
    ]
  end

  defp pick(list), do: Enum.at(list, :rand.uniform(length(list)) - 1)
end
