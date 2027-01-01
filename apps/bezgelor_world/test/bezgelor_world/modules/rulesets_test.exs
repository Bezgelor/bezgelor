defmodule BezgelorWorld.Modules.RulesetsTest do
  @moduledoc """
  The rulesets (apps/bezgelor_mod_rulesets) enabled through the registry, in a real zone: a player types `/c ruleset`,
  kills and dies. What each rule says is tested in the module's own app.
  """
  use BezgelorDb.DataCase

  @moduletag :capture_log

  import BezgelorWorld.CombatCase
  import BezgelorWorld.TestHelpers, only: [wait_until: 2]

  alias Bezgelor.Modules
  alias BezgelorMod.Rulesets.{Runs, Store}
  alias BezgelorProtocol.Packets.World.Chat.ServerChat
  alias BezgelorProtocol.PacketWriter
  alias BezgelorWorld.Handler.ClientChatHandler
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Zone.Instance

  @pos {1000.0, 10.0, 1000.0}

  setup do
    on_exit(fn -> Bezgelor.Hooks.put_table(%{}) end)
    :ok = Modules.reload()
    {zone, world_id} = start_zone()
    {account, character} = account_with_character()
    me = character.id
    on_exit(fn -> MemoryStore.reset(me) end)
    guid = enter_player(zone, me, position: @pos, health: 1_000, luck: false)

    session = %{
      account_id: account.id,
      character_id: me,
      character_name: character.name,
      character: character,
      entity_guid: guid,
      world_id: world_id,
      instance_id: 1,
      in_world: true
    }

    {:ok, zone: zone, world_id: world_id, me: me, guid: guid, state: %{session_data: session}}
  end

  defp offer(ruleset) do
    :ok = Modules.enable(:rulesets)
    :ok = Modules.put_setting(:rulesets, :"offer_#{ruleset}", true)
  end

  defp type(line, %{state: state}) do
    {packets, _state} = ClientChatHandler.command(line, state)
    packets
  end

  defp line(text) do
    {:ok, writer} = ServerChat.write(ServerChat.system(text), PacketWriter.new())
    {:server_chat, PacketWriter.to_binary(writer)}
  end

  # The experience a creature gives when the player, who is level 3, kills it.
  defp kill(ctx, level \\ 3) do
    total = fn -> zone_state(ctx.zone).player_info[ctx.guid].character[:total_xp] || 0 end
    before = total.()
    creature = spawn_creature(ctx.world_id, ahead(@pos, 0.0, 3.0), health: 50, level: level)
    {:ok, :killed, _} = Instance.damage_creature(ctx.zone, creature, ctx.guid, 1_000)
    total.() - before
  end

  test "a server without the module, or that offers nothing, is as before", ctx do
    assert type("ruleset", ctx) == [line("Unknown command: ruleset")]
    plain = kill(ctx)

    :ok = Modules.enable(:rulesets)
    assert line("This server offers no rulesets to new characters.") in type("ruleset", ctx)
    type("ruleset slow confirm", ctx)
    assert Store.active(ctx.me) == []
    assert kill(ctx) == plain
  end

  test "Slow & Steady, taken on in the chat, halves the next kill", ctx do
    plain = kill(ctx)
    assert plain > 1
    offer("slow_and_steady")

    assert line("You have taken on Slow & Steady. Its rules apply from now on.") in type(
             "ruleset slow confirm",
             ctx
           )

    assert kill(ctx) == round(plain * 0.5)

    :ok = Modules.disable(:rulesets)
    assert kill(ctx) == plain
  end

  test "a Trial of Heroism pays for a creature three levels above, and for none below that",
       ctx do
    offer("trial_of_heroism")
    type("ruleset trial confirm", ctx)
    assert kill(ctx, 5) == 0
    assert kill(ctx, 6) > 0
  end

  test "a fellowship's kill pays only with the other member near and alive", ctx do
    offer("together_forever")
    {_account, friend} = account_with_character()
    on_exit(fn -> MemoryStore.reset(friend.id) end)
    type("ruleset together confirm", ctx)
    type("fellowship invite #{friend.name}", ctx)
    assert {:ok, [_]} = Store.accept(friend.id, 1, %{together_forever: %{}})

    assert kill(ctx) == 0
    guid = enter_player(ctx.zone, friend.id, position: ahead(@pos, 0.0, 20.0), health: 1_000)
    assert kill(ctx) > 0
    assert {:ok, :killed} = Instance.death_admin(ctx.zone, guid, :kill)
    assert kill(ctx) == 0
  end

  test "a Hardcore character killed by a creature has fallen, and plays on", ctx do
    offer("hardcore")
    type("ruleset hardcore confirm", ctx)
    assert Store.active(ctx.me) == [:hardcore]

    creature = spawn_creature(ctx.world_id, ahead(@pos, 0.0, 3.0), health: 1_000_000, level: 15)
    set_player_health(ctx.zone, ctx.guid, 1)
    Instance.creature_enter_combat(ctx.zone, creature, ctx.guid)

    wait_until(fn -> Runs.get(ctx.me, :hardcore).state == "fallen" end, 10_000)
    assert %{ended_level: 3, data: %{"cause" => "creature"}} = Runs.get(ctx.me, :hardcore)
    assert Store.active(ctx.me) == []
    # In its zone as anybody who died.
    assert %{character: %{level: 3}} = zone_state(ctx.zone).player_info[ctx.guid]
  end

  test "a Game Master's kill does not end it", ctx do
    offer("hardcore")
    type("ruleset hardcore confirm", ctx)
    assert {:ok, :killed} = Instance.death_admin(ctx.zone, ctx.guid, :kill)
    # The death has gone through the module's own process.
    zone_state(ctx.zone)
    :sys.get_state(Bezgelor.Hooks.event_server(:rulesets))
    assert Runs.get(ctx.me, :hardcore).state == "active"
  end
end
