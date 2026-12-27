defmodule BezgelorWorld.Quest.BotsCantSwimTest do
  @moduledoc """
  "Bots Can't Swim" (4528, Algoroc, Coldwater Gulch; GitHub #3466, player report 3830): the Tanks of Compressed Air (17014)
  give air in a circle (`BezgelorWorld.Zone.AirCircles`), the Protostar Minebots (16649) leave the lake once their
  protocol is started (`BezgelorWorld.Scripts.BotsCantSwim`). Two recordings of the live game show both:
  https://www.youtube.com/watch?v=VULJ704FuK4&t=1475 and https://www.youtube.com/watch?v=46Jcn6LOS1M&t=3950.
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorWorld.CombatCase, only: [move: 3, spawn_creature: 3, view: 2]

  alias BezgelorData.{StandingAuras, Store}
  alias BezgelorProtocol.{CreatureView, PacketReader, ServerMessages}
  alias BezgelorWorld.Quest.{MemoryStore, QuestLog}
  alias BezgelorWorld.Scripts.BotsCantSwim
  alias BezgelorWorld.Zone.{AirCircles, Creatures, Instance}

  @quest 4528
  @tank 17_014
  @bot 16_649
  @aura 80_551
  @panel_text 687_765
  @line 151_868
  @protocol 51_755
  @spot {3172.361, -876.838, -4922.796}

  setup do
    character = System.unique_integer([:positive])
    MemoryStore.reset(character)
    on_exit(fn -> MemoryStore.reset(character) end)
    accept(character)

    %{character: character, zone: start_zone(scripts: [{:map, :all, BotsCantSwim, nil}])}
  end

  describe "the air tanks" do
    test "the data: the tank's aura is Breathable Air Bubbles, a 5 m circle that takes the whole decay off" do
      assert AirCircles.units() == [@tank]
      assert StandingAuras.get(@tank) == @aura
      assert [%{param00: 5.0}] = Store.get_spell4_telegraphs(@aura)

      assert Enum.any?(
               Store.get_spell4_effects(@aura),
               &(&1.effectType == 11 and &1.dataBits00 == 125)
             )

      assert BezgelorData.Names.text(@panel_text) ==
               "Swimming near the bubbles allows you to replenish your breath."
    end

    test "who comes to see a tank is shown its circle, which is never finished", ctx do
      tank = tank(ctx)
      [creature] = Instance.creatures_in_range(ctx.zone, @spot, 5.0, true)
      packets = creature |> Creatures.view_state() |> CreatureView.packets_for()

      assert %{spell4_id: @aura, caster_id: ^tank} =
               ServerMessages.decode(:server_spell_start, packets[:server_spell_start])

      assert List.last(packets) |> elem(0) == :server_spell_go
    end

    test "a swimmer who comes in gets the buff and the panel once, breathes, and loses the buff outside",
         ctx do
      tank = tank(ctx)
      cast = StandingAuras.cast_id(tank)
      player = swimmer(ctx, tank, 12.0)
      breath(ctx, player, 30.0)
      assert info(ctx, player)[:auras] in [nil, %{}]

      step(ctx, player, 3.0)
      assert eventually(fn -> held(ctx, player) == [cast] end, 3_000)
      packets = collect_packets_for(3_200)

      gos =
        for {:server_spell_go, <<^cast::little-32, _::bits>> = go} <- packets,
            do: ServerMessages.decode(:server_spell_go, go)

      assert [%{targets: targets}] = gos
      assert Enum.any?(targets, &(&1.unit_id == player))
      assert [panel] = Keyword.get_values(packets, :server_story_panel_custom_show)
      assert {:ok, @panel_text, _} = panel |> PacketReader.new() |> PacketReader.read_uint32()
      refute Keyword.has_key?(packets, :server_spell_buff_remove)
      assert eventually(fn -> info(ctx, player).breath >= 55.0 end, 5_000)

      step(ctx, player, 12.0)
      assert eventually(fn -> held(ctx, player) == [] end, 3_000)
      assert_receive {:sent, :server_spell_buff_remove, <<^cast::little-32, _::bits>>, _}, 2_000

      # In again: the panel again.
      step(ctx, player, 3.0)
      assert_receive {:sent, :server_story_panel_custom_show, _, _}, 3_000
    end

    test "two swimmers each have their own; the one who stays keeps it as the other goes", ctx do
      tank = tank(ctx)
      cast = StandingAuras.cast_id(tank)
      one = swimmer(ctx, tank, 3.0)
      assert eventually(fn -> held(ctx, one) == [cast] end, 3_000)
      two = swimmer(%{ctx | character: System.unique_integer([:positive])}, tank, 4.0)
      assert eventually(fn -> held(ctx, two) == [cast] end, 3_000)
      step(ctx, two, 14.0)
      assert eventually(fn -> held(ctx, two) == [] end, 3_000)
      assert held(ctx, one) == [cast]
    end

    test "who is seen just outside the cast's reach is not taken for one inside, and has it further in",
         ctx do
      tank = tank(ctx)
      player = swimmer(ctx, tank, 12.0)
      step(ctx, player, 5.7)
      refute Keyword.has_key?(collect_packets_for(600), :server_story_panel_custom_show)
      step(ctx, player, 3.0)
      assert eventually(fn -> held(ctx, player) == [StandingAuras.cast_id(tank)] end, 3_000)
    end

    test "a buff that was taken off comes back while the swimmer stays, without the panel", ctx do
      tank = tank(ctx)
      cast = StandingAuras.cast_id(tank)
      player = swimmer(ctx, tank, 3.0)
      assert eventually(fn -> held(ctx, player) == [cast] end, 3_000)
      collect_packets(200)
      Instance.clear_auras(ctx.zone, player)
      assert eventually(fn -> held(ctx, player) == [cast] end, 3_000)
      assert_receive {:sent, :server_spell_go, <<^cast::little-32, _::bits>>, _}, 3_000
      refute Keyword.has_key?(collect_packets(200), :server_story_panel_custom_show)
    end

    test "nobody gets it out of the water, far over the tank, or from a tank that is gone", ctx do
      tank = tank(ctx)
      cast = StandingAuras.cast_id(tank)
      player = swimmer(ctx, tank, 3.0)
      assert eventually(fn -> held(ctx, player) == [cast] end, 3_000)

      Instance.player_mode(ctx.zone, player, 0)
      assert eventually(fn -> held(ctx, player) == [] end, 3_000)
      Instance.player_mode(ctx.zone, player, 1)
      assert eventually(fn -> held(ctx, player) == [cast] end, 3_000)

      {x, y, z} = @spot
      move(ctx.zone, player, {x, y + 9.0, z})
      assert eventually(fn -> held(ctx, player) == [] end, 3_000)
      step(ctx, player, 3.0)
      assert eventually(fn -> held(ctx, player) == [cast] end, 3_000)

      :ok = Instance.update_creature(ctx.zone, tank, &%{&1 | ai: %{&1.ai | state: :dead}})
      assert eventually(fn -> held(ctx, player) == [] end, 3_000)
    end
  end

  describe "the minebots" do
    test "a started protocol counts; the bot says its line, spins, climbs away and is gone for everybody",
         ctx do
      bot = bot(ctx)
      player = swimmer(ctx, bot, 2.0)
      Instance.activate_unit(ctx.zone, player, bot, :cast, 1)

      assert eventually(fn -> objectives(ctx) == [1] end, 8_000)
      started = System.monotonic_time(:millisecond)

      assert_receive {:sent, op, chat, _}
                     when op in [:server_chat, :server_chat_npc] and byte_size(chat) > 40,
                     2_000

      # Its prompt goes at once, for everybody.
      assert_receive {:sent, :server_unit_in_use, <<^bot::little-32, 1>>, _}, 2_000

      # It answers nobody while it is leaving: not the player who started it, nor another one.
      collect_packets(100)
      Instance.activate_unit(ctx.zone, player, bot, :cast, 2)
      refute_receive {:sent, :server_spell_start, _, _}, 500
      other = swimmer(%{ctx | character: other_character()}, bot, 2.0)
      collect_packets(100)
      Instance.activate_unit(ctx.zone, other, bot, :cast, 3)
      refute_receive {:sent, :server_spell_start, _, _}, 500

      {_, floor, _} = @spot
      packets = collect_packets_for(max(started + 4_500 - System.monotonic_time(:millisecond), 0))
      assert_in_delta height(ctx, bot), floor, 0.1
      # (it stays before the player who used it)
      refute destroyed?(packets, bot)
      assert eventually(fn -> (height(ctx, bot) || floor) > floor + 10.0 end, 4_000)
      assert eventually(fn -> height(ctx, bot) == nil end, 5_000)
      assert (System.monotonic_time(:millisecond) - started) in 7_500..10_500
      assert destroyed?(collect_packets(300), bot)

      # Back later as a new one: a respawn, not a removal.
      assert %{respawn_timer: timer} = state(ctx).zone_creatures.creatures[bot]
      assert is_reference(timer)
      {world, 1} = ctx.zone
      send(GenServer.whereis(Instance.via_tuple(world, 1)), {:respawn_creature, bot})
      assert eventually(fn -> height(ctx, bot) != nil end, 2_000)
      assert_in_delta height(ctx, bot), floor, 0.1
      # (no script holds the new one: `CreatureView` tells those who see a held one)
      refute state(ctx).zone_creatures.creatures[bot][:still]
      assert script_errors(ctx.zone) == []
    end

    test "the line and the cast are the client's", _ctx do
      assert BezgelorData.Names.text(@line) == "Anti-submersion protocols initiated."
      assert {:ok, %{cast_time: 3_000}} = Store.get(:spells, @protocol)
      assert BotsCantSwim.bot() == @bot
    end
  end

  defp accept(character),
    do:
      MemoryStore.save_quest(character, %{
        id: @quest,
        state: QuestLog.state(:accepted),
        flags: 2,
        objectives: [0],
        reset: nil
      })

  defp other_character do
    character = System.unique_integer([:positive])
    accept(character)
    on_exit(fn -> MemoryStore.reset(character) end)
    character
  end

  defp tank(%{zone: {world, 1}}),
    do:
      spawn_creature(world, @spot,
        creature_id: @tank,
        faction: 219,
        level: 4,
        health: 100,
        entity_type: 10
      )

  defp bot(%{zone: {world, 1}}),
    do: spawn_creature(world, @spot, creature_id: @bot, faction: 255, level: 7, health: 942)

  # An Exile of level 7 who swims, `metres` from the unit at the spot.
  defp swimmer(ctx, unit, metres) do
    {x, y, z} = @spot
    conn = connection()
    character = [class: 1, level: 7, faction_id: 167]

    player =
      enter(ctx.zone, conn, id: ctx.character, position: {x + metres, y, z}, character: character)

    view(unit, conn)
    Instance.player_mode(ctx.zone, player, 1)
    collect_packets(100)
    player
  end

  defp step(ctx, player, metres) do
    {x, y, z} = @spot
    move(ctx.zone, player, {x + metres, y, z})
  end

  defp breath(%{zone: {world, 1}}, player, breath) do
    :sys.replace_state(
      Instance.via_tuple(world, 1),
      &put_in(&1.player_info[player][:breath], breath)
    )
  end

  defp state(%{zone: {world, 1}}), do: :sys.get_state(Instance.via_tuple(world, 1))
  defp info(ctx, player), do: state(ctx).player_info[player]

  # The casts whose Breathable Air Bubbles the player has.
  defp held(ctx, player),
    do: for({_, %{spell4_id: @aura, cast_id: cast}} <- info(ctx, player)[:auras] || %{}, do: cast)

  defp height(ctx, unit) do
    {x, y, z} = @spot

    Instance.creatures_in_range(ctx.zone, {x, y + 15.0, z}, 40.0)
    |> Enum.find_value(fn %{entity: e} -> if e.guid == unit, do: elem(e.position, 1) end)
  end

  defp destroyed?(packets, unit) do
    Enum.any?(packets, fn
      {:server_entity_destroy, <<^unit::little-32, _::binary>>} -> true
      _ -> false
    end)
  end

  defp objectives(ctx), do: MemoryStore.dump(ctx.character).quests[@quest].objectives
end
