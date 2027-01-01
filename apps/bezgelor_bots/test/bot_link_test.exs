defmodule BezgelorBots.BotLinkTest do
  @moduledoc "Bot Link end to end: a program on a WebSocket, and its bots in a real world."
  use BezgelorBots.Test.LinkCase

  alias BezgelorBots.{Body, Config}
  alias BezgelorDb.{Authorization, BotTokens, Bots}
  alias BezgelorProtocol.ClientMessages
  alias BezgelorWorld.BotDice
  alias BezgelorWorld.Handler.SocialHandler
  alias BezgelorWorld.Social.Presence

  @moduletag timeout: 180_000

  @warrior %{class: "warrior", faction: "exile", race: "human", path: "soldier"}

  setup :start_link_server

  describe "the door" do
    test "a token of somebody with the role opens it, and says the limits", %{port: port} do
      {_, welcome} = sign_in(port, person().token)
      assert %{"protocol" => "botlink.v1", "session" => "s-" <> _, "limits" => limits} = welcome
      assert %{"online" => 5, "owned" => 20, "intents_per_s" => 20} = limits
    end

    test "wrong, expired and revoked tokens, no role, a suspended account: all the same answer", %{
      port: port
    } do
      expired = person()
      past = DateTime.add(DateTime.utc_now(:second), -1, :day)
      BezgelorDb.Repo.update!(Ecto.Changeset.change(expired.token_row, expires_at: past))
      revoked = person()
      {:ok, _} = BotTokens.revoke(revoked.account.id, revoked.token_row.id)
      suspended = person()
      {:ok, _} = BezgelorDb.Accounts.create_suspension(suspended.account, "test", nil)

      tokens = [
        "blt_" <> String.duplicate("x", 43),
        nil,
        7,
        expired.token,
        revoked.token,
        person(nil).token,
        suspended.token
      ]

      for token <- tokens do
        {:ok, program} = Program.connect(port)
        Program.tell(program, %{op: "hello", protocol: "botlink.v1", token: token})
        {program, reason} = Program.closed(program)
        assert reason == "not_accepted"
        assert program.inbox == [%{"op" => "error", "reason" => "not_accepted"}]
      end
    end

    test "nothing works before signing in", %{port: port} do
      {:ok, program} = Program.connect(port)
      Program.tell(program, %{op: "list"})
      assert {_, "sign_in_first"} = Program.closed(program)
    end

    @tag bots: [sign_in_ms: 200]
    test "who does not sign in is sent away", %{port: port} do
      {:ok, program} = Program.connect(port)
      assert {_, "sign_in_first"} = Program.closed(program, 2_000)
    end

    @tag bots: [wrong_tokens_per_min: 3]
    test "an address with too many wrong tokens waits", %{port: port} do
      for _ <- 1..3 do
        {:ok, program} = Program.connect(port)
        Program.tell(program, %{op: "hello", protocol: "botlink.v1", token: "blt_no"})
        Program.closed(program)
      end

      assert {:error, 429} = Program.connect(port)
    end

    test "a connection from another machine needs the setting", %{port: port} do
      assert {:error, 403} = Program.connect(port, ["x-forwarded-for: 203.0.113.5"])
      Application.put_env(:bezgelor_bots, :link, %{external: true})
      on_exit(fn -> Application.delete_env(:bezgelor_bots, :link) end)
      assert {:ok, _} = Program.connect(port, ["x-forwarded-for: 203.0.113.5"])
    end

    test "ten errors in a second close it", %{port: port} do
      {program, _} = sign_in(port, person().token)
      for _ <- 1..10, do: Program.tell(program, "not json")
      {program, reason} = Program.closed(program)
      assert reason == "too_many_errors"
      assert Enum.count(program.inbox, &(&1["reason"] == "malformed")) == 9
    end

    @tag bots: [heartbeat_ms: 100, silence_ms: 400]
    test "a program that answers pings stays; a silent one goes", %{port: port} do
      {program, _} = sign_in(port, person().token)
      program = Program.listen(program, 1_000)
      assert program.closed == nil
      # Not reading: no answers either
      Process.sleep(1_000)
      assert {_, "silent"} = Program.closed(program)
    end
  end

  describe "making bots" do
    test "one list, one answer each: a bad entry does not undo the others", %{port: port} do
      owner = person()
      character!(owner.account, 12)
      {program, _} = sign_in(port, owner.token)

      {program, results} =
        create(program, [
          Map.put(@warrior, :level, 12),
          Map.put(@warrior, :level, 13),
          %{class: "necromancer", faction: "exile"},
          %{class: "esper", faction: "dominion"}
        ])

      assert [a, b, c, d] = results

      assert %{
               "ok" => true,
               "level" => 12,
               "class" => "warrior",
               "race" => "human",
               "path" => "soldier"
             } = a

      assert %{"ok" => false, "reason" => "level_above_owner", "max" => 12} = b
      assert %{"ok" => false, "reason" => "invalid", "field" => "class"} = c
      assert %{"ok" => true, "level" => 3, "faction" => "dominion"} = d

      Program.tell(program, %{op: "list", ref: 9})
      {_, %{"bots" => bots}} = Program.hear(program, "list")

      assert Enum.sort(Enum.map(bots, & &1["character"])) ==
               Enum.sort([a["character"], d["character"]])

      assert Enum.find(bots, &(&1["character"] == a["character"]))["assigned_level"] == 12
      assert Enum.all?(bots, &(&1["online"] == false))
    end

    test "the same ref again is the same answer, also on a new connection", %{port: port} do
      owner = person()
      {program, welcome} = sign_in(port, owner.token)
      {program, first} = create(program, [@warrior, @warrior])
      assert {program, ^first} = create(program, [@warrior, @warrior])
      Program.close(program)

      {program, _} = sign_in(port, owner.token, %{session: welcome["session"]})
      assert {_, ^first} = create(program, [@warrior, @warrior])
      assert Bots.count(owner.account.id, BezgelorCore.Realm.id()) == 2
    end

    @tag bots: [limits: %{owned: 2}]
    test "an owner has so many and no more; the operator's program is not held", %{port: port} do
      {program, _} = sign_in(port, person().token)
      {_, results} = create(program, List.duplicate(@warrior, 3))

      assert [%{"ok" => true}, %{"ok" => true}, %{"reason" => "limit_owned", "max" => 2}] =
               results

      {program, _} = sign_in(port, person("Bot Companions").token)
      {_, results} = create(program, List.duplicate(@warrior, 3))
      assert Enum.all?(results, & &1["ok"])
    end

    test "deleting keeps the name; another owner's bot is not there at all", %{port: port} do
      owner = person()
      {program, _} = sign_in(port, owner.token)
      {program, [%{"character" => name}]} = create(program, [@warrior])

      {other, _} = sign_in(port, person().token)
      Program.tell(other, %{op: "delete", ref: 5, bots: [name]})
      {other, deleted} = Program.hear(other, "deleted")
      assert [%{"ok" => false, "reason" => "no_such_bot"}] = deleted["results"]
      Program.tell(other, %{op: "attach", ref: 6, bots: [%{character: name}]})
      {_, queued} = Program.hear(other, "queued")
      assert %{"count" => 0, "refused" => [%{"reason" => "no_such_bot"}]} = queued

      Program.tell(program, %{op: "delete", ref: 5, bots: [name]})
      {_, deleted} = Program.hear(program, "deleted")
      assert [%{"ok" => true}] = deleted["results"]
      assert Bots.count(owner.account.id, BezgelorCore.Realm.id()) == 0
      assert BezgelorDb.BotNames.reserved?(name)
    end
  end

  describe "in the world" do
    test "a bot that changes worlds hears the id its own unit has there", %{port: port} do
      {program, _} = sign_in(port, person().token)
      {program, [%{"character" => name}]} = create(program, [@warrior])
      Program.tell(program, %{op: "attach", ref: 2, bots: [%{character: name}]})
      {program, attached} = Program.hear(program, "attached", fn _ -> true end, 60_000)
      %{"guid" => before, "pos" => [x, y, z]} = attached["self"]
      {program, ["self", ^before]} = Program.see(program, &match?(["self", _], &1))

      # (World 625: a small map without creatures.)
      session = BezgelorWorld.WorldManager.get_session_by_character(character_id(attached["bot"]))
      send(session.connection_pid, {:teleport_to, %{world_id: 625, position: {x, y, z}}})

      # (`world` and `self` come in one message.)
      {program, ["self", guid]} =
        Program.see(program, &match?(["self", now] when now != before, &1))

      Program.tell(program, %{op: "state", bot: attached["bot"], ref: 7})
      {_, %{"state" => state}} = Program.hear(program, "state")
      assert %{"guid" => ^guid, "world" => 625} = state["self"]
      refute Enum.any?(state["units"], &(&1["guid"] == guid))
    end

    test "a bot enters, sees, walks, and leaves", %{port: port} do
      {program, _} = sign_in(port, person().token)
      {program, [%{"character" => name}]} = create(program, [@warrior])
      Program.tell(program, %{op: "attach", ref: 2, bots: [%{character: name}]})
      {program, attached} = Program.hear(program, "attached", fn _ -> true end, 60_000)
      bot = attached["bot"]

      assert %{"class" => "warrior", "level" => 3, "pos" => [x, y, z], "guid" => guid} =
               attached["self"]

      assert is_integer(guid)

      # People are counted; bots apart from them
      assert BezgelorWorld.WorldManager.bot_count() >= 1

      {program, ["enter", _, unit]} =
        Program.see(program, &match?(["enter", _, %{"kind" => "creature"}], &1))

      assert %{"name" => creature, "pos" => [_, _, _]} = unit
      assert is_binary(creature)

      {program, moving} = ask(program, bot, %{intent: "move_to", pos: [x + 6.0, y, z]})
      assert %{"ok" => true, "state" => "moving", "eta_ms" => eta} = moving
      assert_in_delta eta, 857, 30
      id = moving["id"]
      {program, _} = Program.see(program, &(&1 == ["arrived", id]))

      Program.tell(program, %{op: "state", bot: bot, ref: 7})
      {program, %{"state" => state}} = Program.hear(program, "state")
      assert_in_delta hd(state["self"]["pos"]), x + 6.0, 0.01
      assert Enum.any?(state["items"])

      # Another bot saw it walk there: the server believed it and told those in view.
      {program, [%{"character" => other}]} = create(program, [@warrior], 20)
      {program, [witness]} = attach(program, [other], 21)
      {program, ["enter", _, seen]} = Program.see(program, &match?(["enter", ^guid, _], &1))
      assert %{"kind" => "player", "bot" => true, "name" => shown} = seen
      assert shown == name <> " [bot]"
      assert_in_delta hd(seen["pos"]), x + 6.0, 0.5
      {program, _} = ask(program, bot, %{intent: "move_to", pos: [x, y, z]})

      {program, _} =
        Program.hear(program, "see", fn m ->
          m["bot"] == witness and
            Enum.any?(m["ev"], &match?(["pos", ^guid, [at | _]] when abs(at - x) < 0.5, &1))
        end)

      character = character_id(bot)
      Program.tell(program, %{op: "detach", ref: 8, bots: [bot]})
      {program, %{"bot" => ^bot}} = Program.hear(program, "detached")

      # A program may delete its bot as soon as it hears `detached`: the server waits for it to be gone.
      Program.tell(program, %{op: "delete", ref: 9, bots: [name]})
      {_, deleted} = Program.hear(program, "deleted")
      assert [%{"ok" => true}] = deleted["results"]

      wait_until(fn -> BezgelorWorld.WorldManager.get_session_by_character(character) == nil end)
    end

    @tag bots: [limits: %{logins_per_s: 20, intents_per_s: 100}]
    test "a bot walks to a creature and fights it: both are hurt, and each hit says whose it was",
         %{port: port} do
      {program, _} = sign_in(port, person().token)
      {program, [%{"character" => name}]} = create(program, [@warrior])
      {program, [bot]} = attach(program, [name])
      program = Program.listen(program, 3_000)
      Program.tell(program, %{op: "state", bot: bot})

      {program,
       %{
         "state" => %{"self" => %{"pos" => from, "guid" => own}, "abilities" => abilities} = state
       }} = Program.hear(program, "state")

      foe =
        state["units"]
        |> Enum.filter(
          &(&1["kind"] == "creature" and &1["stance"] != "friendly" and &1["hp"] == 1.0)
        )
        |> Enum.min_by(&away(&1["pos"], from))

      foe_guid = foe["guid"]
      slots = abilities |> Map.keys() |> Enum.map(&String.to_integer/1)
      assert slots != []
      program = go_to(program, bot, foe_guid)
      {program, %{"ok" => true}} = ask(program, bot, %{intent: "attack", target: foe_guid})

      {program, casts} =
        Enum.reduce(1..12, {program, []}, fn i, {program, casts} ->
          slot = Enum.at(slots, rem(i, length(slots)))
          program = go_to(program, bot, foe_guid)
          {program, _} = ask(program, bot, %{intent: "face", target: foe_guid})
          {program, result} = ask(program, bot, %{intent: "cast", slot: slot, target: foe_guid})
          {Program.listen(program, 900), [result | casts]}
        end)

      assert Enum.any?(casts, & &1["ok"])
      # Every press has an answer, and a refusal its reason.
      for %{"ok" => false} = cast <- casts do
        assert cast["reason"] in ["cast_refused", "replaced", "casting", "not_in_view", "dead"],
               inspect(cast)

        if cast["reason"] == "cast_refused",
          do: assert(cast["why"] not in [nil, "other"], inspect(cast))
      end

      hits =
        for %{"op" => "see", "ev" => ev} <- program.inbox,
            ["damage", target, d] <- ev,
            d["amount"] > 0,
            do: {d["by"], target}

      # What the staff page shows of it
      :ok = BezgelorBots.Meter.sample()
      %{samples: samples} = BezgelorBots.runtime()
      assert %{online: 1, programs: 1, asked: asked, memory: memory} = List.last(samples)
      assert asked >= length(casts)
      assert memory > 10_000
      assert [%{client: "test/1", owner: owner}] = BezgelorBots.programs()
      assert [%{owner: ^owner, level: level, doing: doing}] = BezgelorBots.status().online
      assert level >= 3
      assert doing in ["fighting", "walking", "standing", "dead"]

      assert {own, foe_guid} in hits
      assert {foe_guid, own} in hits
    end

    test "a whisper its program does not answer gets the server's: this is a bot", %{port: port} do
      owner = person()
      {program, _} = sign_in(port, owner.token)
      {program, [%{"character" => name}]} = create(program, [@warrior])
      {program, [bot]} = attach(program, [name])
      human = character!(owner.account, 10)
      # The test is the person's connection.
      Presence.online(%{
        character_id: human.id,
        account_id: human.account_id,
        name: human.name,
        faction: human.faction_id,
        race: human.race,
        class: human.class,
        sex: human.sex,
        path: 0,
        level: human.level,
        world_id: 426,
        instance_id: 1,
        world_zone_id: 647,
        guid: 9_999_999,
        connection: self()
      })

      Presence.sync()

      whisper = fn text ->
        SocialHandler.Whisper.handle(ClientMessages.whisper(name, text), %{
          session_data: %{character: human, entity_guid: 9_999_999}
        })
      end

      whisper.("hello?")

      {program, ["chat", "whisper", %{"text" => "hello?", "from" => from}]} =
        Program.see(program, &match?(["chat" | _], &1))

      assert from == human.name
      assert %{from: shown, text: "I'm a bot" <> _} = whispered()
      assert shown == name <> " [bot]"

      # Spoken to, the bot may whisper back; and the server does not say it twice in an hour.
      {program, %{"ok" => true}} =
        ask(program, bot, %{intent: "whisper", to: human.name, text: "Hunting. You?"})

      assert %{text: "Hunting. You?"} = whispered()
      whisper.("still there?")
      Program.listen(program, 2_500)
      refute_received {:"$gen_cast", {:send_packet, :server_chat, _}}
      Presence.offline(human.id)
    end

    test "a program that does not read loses its connection; the bot waits for another", %{
      port: port
    } do
      owner = person()
      {program, _} = sign_in(port, owner.token)
      {program, [%{"character" => name}]} = create(program, [@warrior])
      {program, [bot]} = attach(program, [name])
      body = Body.whereis(character_id(bot))
      # A frame that has been under way for longer than a program may take
      :sys.replace_state(
        body,
        &%{&1 | in_flight: true, waiting_since: System.monotonic_time(:millisecond) - 11_000}
      )

      send(body, :check)
      assert {_, "too_slow"} = Program.closed(program)
      assert Process.alive?(body)
      {program, _} = sign_in(port, owner.token)
      assert {_, [^bot]} = attach(program, [name])
    end

    # A parked bot refuses the request before it can check the target or ability.
    @tag bots: [activity: %{throttle: false}]
    test "what cannot be done is said", %{port: port} do
      {program, _} = sign_in(port, person().token)
      {program, [%{"character" => name}]} = create(program, [@warrior])
      {program, [bot]} = attach(program, [name])

      assert %{tier: "warm"} = Body.info(Body.whereis(character_id(bot)))

      for {intent, reason} <- [
            {%{intent: "dance"}, "unknown_intent"},
            {%{intent: "target", target: 1}, "not_in_view"},
            {%{intent: "attack", target: 1}, "not_in_view"},
            {%{intent: "cast", slot: 47}, "empty_slot"},
            {%{intent: "move_to", pos: [0.0, 0.0, 9000.0]}, "too_far"},
            {%{intent: "move_to", pos: ["a", 0, 0]}, "invalid"},
            {%{intent: "turn_in", quest: 1}, "no_such_quest"},
            {%{intent: "say", text: "!c level 50"}, "invalid"},
            {%{intent: "say", channel: "nexus", text: "hello"}, "channel_off"},
            {%{intent: "whisper", to: "Somebody", text: "hello"}, "not_spoken_to"}
          ],
          reduce: program do
        program ->
          # A bot alone may ask for four things a second
          Process.sleep(260)
          {program, result} = ask(program, bot, intent)
          assert %{"ok" => false, "reason" => ^reason} = result
          program
      end
    end

    @tag bots: [limits: %{per_owner: 2, logins_per_s: 20}]
    test "a person's bots in the world are limited, over all connections", %{port: port} do
      owner = person()
      {program, _} = sign_in(port, owner.token)
      {program, made} = create(program, List.duplicate(@warrior, 3))
      [a, b, c] = Enum.map(made, & &1["character"])
      {program, [_, _]} = attach(program, [a, b])

      {second, _} = sign_in(port, owner.token)
      Program.tell(second, %{op: "attach", ref: 1, bots: [%{character: c}, %{character: a}]})
      {_, queued} = Program.hear(second, "queued")
      assert %{"count" => 0, "refused" => [limit, taken]} = queued
      assert %{"character" => ^c, "reason" => "limit_online", "max" => 2} = limit
      assert %{"character" => ^a, "reason" => "already_attached"} = taken
      Program.close(program)
    end

    # Exercise the warm bot's intent budget. A slow zone tick can otherwise park the bot
    # during login and give it a different budget. RulesTest checks load-based parking.
    @tag bots: [activity: %{throttle: false}]
    test "asking too fast is throttled, and says when to ask again", %{port: port} do
      {program, _} = sign_in(port, person().token)
      {program, [%{"character" => name}]} = create(program, [@warrior])
      {program, [bot]} = attach(program, [name])
      assert %{tier: "warm"} = Body.info(Body.whereis(character_id(bot)))
      for id <- 1..40, do: Program.tell(program, %{op: "do", bot: bot, id: id, intent: "stop"})
      {program, last} = Program.hear(program, "result", &(&1["id"] == 40))
      results = Enum.filter(program.inbox, &(&1["op"] == "result")) ++ [last]
      assert Enum.count(results, & &1["ok"]) in 4..6
      assert %{"reason" => "throttled", "retry_ms" => ms} = last
      assert ms in 1..1000
    end

    test "after a drop the bot still stands there, and is taken over without a new login", %{
      port: port
    } do
      owner = person()
      {program, _} = sign_in(port, owner.token)
      {program, [%{"character" => name}]} = create(program, [@warrior])
      {program, [bot]} = attach(program, [name])

      {program, ["enter", creature, _]} =
        Program.see(program, &match?(["enter", _, %{"kind" => "creature"}], &1))

      body = Body.whereis(character_id(bot))
      Program.close(program)
      wait_until(fn -> Body.info(body).attached == false end)

      {program, _} = sign_in(port, owner.token)
      {program, [^bot]} = attach(program, [name])
      assert Body.whereis(character_id(bot)) == body
      # The new program is told what stands around the bot.
      {program, %{"ev" => [["world", 426, [_, _, _]] | around]}} =
        Program.hear(
          program,
          "see",
          &Enum.any?(&1["ev"], fn percept -> hd(percept) == "world" end)
        )

      assert Enum.any?(around, &match?(["enter", ^creature, %{"kind" => "creature"}], &1))
      assert {_, %{"ok" => true}} = ask(program, bot, %{intent: "stop"})
    end

    test "a seed for its dice is refused where the server does not allow it", %{port: port} do
      {program, _} = sign_in(port, person().token)
      {program, [%{"character" => name}]} = create(program, [@warrior])
      {_, queued} = attach_seeded(program, name, 42)
      assert %{"count" => 0, "refused" => [refused]} = queued
      assert %{"character" => ^name, "reason" => "seed_not_allowed"} = refused
    end

    @tag bots: [allow_seed: true]
    test "a seed gives the bot dice of its own, until it logs out", %{port: port} do
      # Whatever the setting says
      assert Config.seeds?(:dev)
      refute Config.seeds?(:prod)

      owner = person()
      {program, _} = sign_in(port, owner.token)
      {program, [%{"character" => name}]} = create(program, [@warrior])

      program =
        Enum.reduce(["42", -1, 1.5, 4_294_967_296], program, fn wrong, program ->
          {program, %{"refused" => [refused]}} = attach_seeded(program, name, wrong)
          assert %{"reason" => "invalid", "field" => "seed"} = refused
          program
        end)

      {program, %{"count" => 1}} = attach_seeded(program, name, 42)
      {program, %{"bot" => bot}} = Program.hear(program, "attached", fn _ -> true end, 60_000)
      id = character_id(bot)
      assert BotDice.seed(id) == 42
      BotDice.uniform(BezgelorCore.EntityId.player(id), :loot).()
      next = :ets.lookup(BotDice, {id, :loot})

      # A program that takes the bot over with the same seed goes on with its dice.
      body = Body.whereis(id)
      Program.close(program)
      wait_until(fn -> Body.info(body).attached == false end)
      {program, _} = sign_in(port, owner.token)
      {program, %{"count" => 1}} = attach_seeded(program, name, 42)
      {program, _} = Program.hear(program, "attached", fn _ -> true end, 60_000)
      assert BotDice.seed(id) == 42
      assert :ets.lookup(BotDice, {id, :loot}) == next

      Program.tell(program, %{op: "detach", ref: 9, bots: [bot]})
      wait_until(fn -> BotDice.seed(id) == nil end)
      assert :ets.lookup(BotDice, {id, :loot}) == []
    end

    @tag bots: [grace_ms: 300]
    test "a bot nobody takes over logs out", %{port: port} do
      {program, _} = sign_in(port, person().token)
      {program, [%{"character" => name}]} = create(program, [@warrior])
      {program, [bot]} = attach(program, [name])
      Program.close(program)
      wait_until(fn -> Body.whereis(character_id(bot)) == nil end)
      assert BezgelorWorld.WorldManager.get_session_by_character(character_id(bot)) == nil
    end

    test "a revoked token, a removed role and a suspension each end it at once, without grace", %{
      port: port
    } do
      cuts = [
        fn p -> BotTokens.revoke(p.account.id, p.token_row.id) end,
        fn p ->
          Authorization.remove_role(p.account, Authorization.get_role_by_name("Bot User"))
        end,
        fn p -> BezgelorDb.Accounts.create_suspension(p.account, "test", nil) end
      ]

      for cut <- cuts do
        owner = person()
        {program, _} = sign_in(port, owner.token)
        {program, [%{"character" => name}]} = create(program, [@warrior])
        {program, [bot]} = attach(program, [name])
        cut.(owner)
        assert {_, "cut_off"} = Program.closed(program)
        wait_until(fn -> Body.whereis(character_id(bot)) == nil end)
      end
    end

    test "switching bots off sends them home and lets none in", %{port: port} do
      {program, _} = sign_in(port, person().token)
      {program, [%{"character" => name}]} = create(program, [@warrior])
      {program, [bot]} = attach(program, [name])
      :ok = BezgelorBots.switch(false)
      {program, %{"bot" => ^bot, "reason" => "bots_off"}} = Program.hear(program, "detached")
      Program.tell(program, %{op: "attach", ref: 3, bots: [%{character: name}]})
      {_, queued} = Program.hear(program, "queued", &(&1["ref"] == 3))
      assert [%{"reason" => "bots_off"}] = queued["refused"]
    end
  end

  defp attach_seeded(program, name, seed) do
    Program.tell(program, %{op: "attach", ref: 5, bots: [%{character: name, seed: seed}]})
    Program.hear(program, "queued", &(&1["ref"] == 5))
  end

  # Where the creature is now, as long as it walks about.
  defp go_to(program, bot, guid) do
    Program.tell(program, %{op: "state", bot: bot})
    {program, %{"state" => state}} = Program.hear(program, "state")
    unit = Enum.find(state["units"], &(&1["guid"] == guid))

    if unit && away(unit["pos"], state["self"]["pos"]) > 2.5 do
      [x, y, z] = unit["pos"]

      {program, %{"id" => walk} = result} =
        ask(program, bot, %{intent: "move_to", pos: [x + 1.0, y, z]})

      {program, _} =
        Program.see(
          program,
          &match?([what, ^walk | _] when what in ["arrived", "stopped"], &1),
          (result["eta_ms"] || 0) + 12_000
        )

      go_to(program, bot, guid)
    else
      program
    end
  end

  defp away([x1, _, z1], [x2, _, z2]), do: :math.sqrt((x1 - x2) ** 2 + (z1 - z2) ** 2)

  defp whispered do
    assert_receive {:"$gen_cast", {:send_packet, :server_chat, payload}}, 5_000

    BezgelorProtocol.ServerMessages.decode(
      BezgelorProtocol.Opcode.to_integer(:server_chat),
      payload
    )
  end

  defp character_id("b-" <> id), do: String.to_integer(id)

  defp wait_until(fun, tries \\ 100) do
    cond do
      fun.() -> :ok
      tries == 0 -> flunk("did not happen in time")
      true -> Process.sleep(100) && wait_until(fun, tries - 1)
    end
  end
end
