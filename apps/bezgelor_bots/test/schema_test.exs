defmodule BezgelorBots.SchemaTest do
  @moduledoc """
  The published schema of Bot Link and what the server really builds. The messages of a whole session are held
  against it in `BezgelorBots.Test.Program`, so in every test of `BezgelorBots.BotLinkTest`.
  """
  use ExUnit.Case, async: true

  alias BezgelorBots.Test.{Program, Schema}
  alias BezgelorBots.{CastResult, Intents, View}

  @moduletag :no_client_data

  @examples Path.expand("../../../tools/botlink/schema/examples.jsonl", __DIR__)

  test "the check reads every word the schema uses" do
    for schema <- all(Schema.schema()),
        word <- Map.keys(schema),
        do: assert(word in Schema.words())
  end

  defp all(schema) do
    inner =
      Map.values(schema["properties"] || %{}) ++
        Map.values(schema["$defs"] || %{}) ++
        (schema["anyOf"] || []) ++
        (schema["prefixItems"] || []) ++
        for(key <- ["items", "not", "additionalProperties"], is_map(schema[key]), do: schema[key])

    [schema | Enum.flat_map(inner, &all/1)]
  end

  test "the published examples fit, with nothing in them the schema does not name" do
    for line <- File.stream!(@examples) do
      %{"from" => who, "message" => message} = Jason.decode!(line)
      assert {message, Schema.faults(message, who)} == {message, []}
    end
  end

  test "a program of the tests does not take a message the schema does not know" do
    ok = %{"op" => "tier", "bot" => "b-7", "tier" => "hot"}
    assert hears(ok) == [ok]

    assert_raise RuntimeError, ~r/message.tier is none of/, fn ->
      hears(%{ok | "tier" => "cold"})
    end

    assert_raise RuntimeError, ~r/message.why is a field/, fn -> hears(Map.put(ok, "why", 1)) end

    see = %{"op" => "see", "bot" => "b-7", "t" => 1, "ev" => [["weather", "rain"]]}
    assert_raise RuntimeError, ~r/message.ev\[0\]/, fn -> hears(see) end

    gone = %{"op" => "detached", "bot" => "b-7", "reason" => "bored"}
    assert_raise RuntimeError, ~r/message.reason is a word/, fn -> hears(gone) end
  end

  # As it comes over a socket.
  defp hears(message) do
    {:ok, listen} = :gen_tcp.listen(0, [:binary, active: false, ip: {127, 0, 0, 1}])
    {:ok, port} = :inet.port(listen)
    {:ok, ours} = :gen_tcp.connect(~c"127.0.0.1", port, [:binary, active: false])
    {:ok, theirs} = :gen_tcp.accept(listen)
    text = Jason.encode!(message)
    :ok = :gen_tcp.send(theirs, [<<0x81, byte_size(text)>>, text])
    program = Program.listen(%Program{socket: ours}, 200)
    for socket <- [ours, theirs, listen], do: :gen_tcp.close(socket)
    program.inbox
  end

  describe "what the view makes" do
    setup do
      view = View.new(%{id: 11, name: "Ann", class: 1, faction_id: 167, level: 3})
      {view, []} = View.apply(view, :server_player_changed, %{guid: 5})
      %{view: %{view | world: 426}}
    end

    test "percepts of every message that needs no game data", %{view: view} do
      member = %{character_id: 11, name: "Ann", level: 3}
      item = %{unit_id: 9, type: 0, item_id: 101, amount: 1, requires_roll: false}
      hit = %{damage: 4, shield: 0, killed: true}
      at = {1.0, 2.0, 3.0}

      messages = [
        server_entity_command: %{guid: 5, position: at, yaw: 0.5},
        server_player_health_update: %{unit_id: 5, health: 10},
        server_entity_stat_update_integer: %{unit_id: 5, stat: 10, value: 4},
        server_entity_death_state: %{unit_id: 5, dead: true},
        server_unit_entered_combat: %{unit_id: 5, in_combat: true},
        server_resurrection_show: %{cost: 1, wait_ms: 0, wake_here_ms: 30_000},
        server_spell_start: %{
          cast_id: 70,
          caster_id: 8,
          pressed: true,
          spell4_id: 101,
          target_id: 5,
          telegraphs: [%{telegraph_id: 1, position: at, yaw: 0.5}]
        },
        server_spell_go: %{cast_id: 70, targets: [%{unit_id: 5, hits: [hit]}]},
        # Of a cast the bot did not see: nobody is named.
        server_spell_effect_result_announce: %{cast_id: 1, targets: [%{unit_id: 5, hits: [hit]}]},
        server_spell_finish: %{cast_id: 70},
        server_combat_log: %{
          kind: :damage,
          amount: 4,
          caster_id: 8,
          target_id: 5,
          spell4_id: 101,
          killed: false
        },
        server_combat_log: %{kind: :heal, amount: 4, caster_id: 8, target_id: 5, spell4_id: 101},
        server_spell_cooldown_start: %{spell4_id: 101, ms: 8_000},
        server_action_set: %{spec: 0, abilities: %{0 => 18_309}},
        server_quest_state_change: %{quest_id: 3488, state: 1},
        server_quest_objective_update: %{quest_id: 3488, index: 0, progress: 2},
        server_loot_notify: %{owner_id: 9, items: [item]},
        server_loot_grant: %{looter_id: 5, item: item},
        server_vendor_items_updated: %{guid: 9, items: [%{index: 0, item_id: 101}]},
        server_experience_gained: %{total: 120},
        server_generic_error: %{error: 17},
        server_dialog_start: %{unit_id: 9},
        server_chat: %{self: false, channel: 6, from: "Ben", unit_id: 9, text: "hi"},
        server_group_invite_received: %{group_id: 1, from: "Ben"},
        server_group_join: %{group_id: 1, leader_id: 11, members: [member]},
        server_group_send_ready_check: %{character_id: 11},
        server_group_leave: %{}
      ]

      {view, percepts} =
        Enum.reduce(messages, {view, []}, fn {name, message}, {view, all} ->
          {view, [_ | _] = percepts} = View.apply(view, name, message)
          {view, all ++ percepts}
        end)

      fits(%{op: "see", bot: "b-11", t: 1, ev: percepts})
      fits(%{op: "state", bot: "b-11", ref: nil, state: View.state(view)})
      kinds = MapSet.new(percepts, &hd/1)

      # Units and items need their names and quests from the client's tables; `BotLinkTest` has those.
      assert Enum.sort(named_percepts() -- MapSet.to_list(kinds)) ==
               ~w(arrived enter item leave self stopped target world)
    end

    test "every refusal without a view of something", %{view: view} do
      requests = [
        %{"intent" => "loot"},
        %{"intent" => "move_to", "pos" => [900, 0, 0]},
        %{"intent" => "move_to"},
        %{"intent" => "attack", "target" => 1},
        %{"intent" => "cast", "slot" => 1},
        %{"intent" => "turn_in", "quest" => 1},
        %{"intent" => "buy", "index" => 0},
        %{"intent" => "sell", "at" => [1, 1]},
        %{"intent" => "equip", "at" => [1, 1], "slot" => 1},
        %{"intent" => "say", "text" => "/dance"},
        %{"intent" => "say", "text" => "hi", "channel" => "zone"},
        %{"intent" => "accept_invite"},
        %{"intent" => "invite", "name" => "Ben"},
        %{"intent" => "leave_group"},
        %{"intent" => "resurrect"},
        %{"intent" => "dance"}
      ]

      refused =
        for request <- requests,
            {:refuse, reason, details} <- [Intents.plan(view, request, 1)],
            do:
              fits(
                Map.merge(%{op: "result", bot: "b-11", id: 1, ok: false, reason: reason}, details)
              )

      assert length(refused) == length(requests) - 1

      for code <- 0..511 do
        why = CastResult.name(code)

        fits(%{
          op: "result",
          bot: "b-11",
          id: 1,
          ok: false,
          reason: "cast_refused",
          why: why,
          code: code
        })
      end
    end
  end

  defp named_percepts,
    do: for({"see_" <> kind, _} <- Schema.defs(), kind != "unknown", do: kind)

  # As the program gets it: through JSON.
  defp fits(message), do: message |> Jason.encode!() |> Jason.decode!() |> Schema.server!()
end
