defmodule BezgelorWorld.Spell.CastEndOnTransferZoneTest do
  @moduledoc """
  A player moved out of a zone (a teleport into a dungeon, an instance entry) ends its casts.

  Production report 1551: a Medic accepted a dungeon queue while casting Discharge, was
  teleported, and its cast animation kept looping. `Instance.transfer_out/2` removed the player
  and its caster without a word: the client's spell object only ends on ServerSpellFinish or
  ServerSpellInterrupted1 (or the caster's removal, which a teleport does not send), so the
  player's own client kept the cast, and the viewers in the old zone kept it too. Now the
  leaving player's casts are ended first, as a cast the caster moved out of is: the caster and
  the other players get ServerSpellInterrupted1 with CastResult CasterMovement (0x22).

  A cast that has run its last execution waits for its hits on their way (`Spell.Caster` `finishing`)
  before its ServerSpellFinish. When the caster leaves meanwhile, the cast gets its Finish as they go, once,
  whatever its cast method. Its hits then land only if the caster is back in the zone under the same unit id
  by the time they are due, and are not announced for the cast, as the client has dropped it.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorProtocol.{PacketReader, PacketWriter}
  alias BezgelorProtocol.Packets.World.ServerSpellInterrupted1
  alias BezgelorWorld.Zone.Instance

  @pos {1000.0, 10.0, 1000.0}
  @near {1004.0, 10.0, 1000.0}
  # Discharge (38201) is cast as its pulse (58832), which is what is pending while it runs.
  @discharge 38_201
  @pulse 58_832

  @moduletag timeout: 120_000

  # {name, Spell4, class, distance of the foe}: each has a hit on its way after its last execution.
  @in_flight [
    {"Decimate (multiphase)", 48_033, 5, 2.5},
    {"Razor Storm (multiphase)", 39_561, 5, 2.5},
    {"a channel", 33_005, 5, 2.5},
    {"Quick Draw's shot (a single cast)", 49_036, 7, 20.0}
  ]
  # The channel: its hits take 1 s.
  @slow_blades 33_005

  setup do
    {zone, _world_id} = start_zone(976_000)
    {:ok, zone: zone}
  end

  defp collect_all(ms) do
    deadline = System.monotonic_time(:millisecond) + ms
    collect_all_loop(deadline, [])
  end

  defp collect_all_loop(deadline, acc) do
    left = max(deadline - System.monotonic_time(:millisecond), 0)

    receive do
      {:sent, who, opcode, data} -> collect_all_loop(deadline, [{who, opcode, data} | acc])
    after
      left -> Enum.reverse(acc)
    end
  end

  defp cast_id(data), do: data |> PacketReader.new() |> PacketReader.read_uint32() |> elem(1)

  defp sent(packets, who, opcode, id),
    do: for({^who, ^opcode, data} <- packets, cast_id(data) == id, do: data)

  defp encode(struct) do
    {:ok, w} = ServerSpellInterrupted1.write(struct, PacketWriter.new())
    PacketWriter.to_binary(w)
  end

  defp pending_pulse(%{player_info: players}, guid) do
    Enum.find_value(players[guid].caster.pending, fn {id, cast} ->
      if cast.spell4.id == @pulse, do: id
    end)
  end

  defp pending_pulse(_, _guid), do: nil

  test "a player moved out of the zone mid-cast: its cast ends for itself and for the viewer",
       ctx do
    caster = enter_player(ctx.zone, 31, class: 4, position: @pos, health: 100_000)
    _viewer = enter_player(ctx.zone, 32, class: 1, position: @near, health: 100_000)
    flush_sent()

    {id, reply} =
      catch_state(
        ctx.zone,
        &pending_pulse(&1, caster),
        fn _id, state -> leave(state, {:transfer_out, caster, false}) end,
        fn -> cast(ctx.zone, caster, @discharge, caster, 1) end
      )

    assert {:ok, _entity, _spells, _spec} = reply

    packets = collect_all(500)

    ended = encode(%ServerSpellInterrupted1{server_unique_id: id, cast_result: 0x22})

    viewer =
      encode(%ServerSpellInterrupted1{
        server_unique_id: id,
        cast_result: 0x22,
        caster_unit_id: caster
      })

    assert sent(packets, 31, :server_spell_interrupted1, id) == [ended]
    assert sent(packets, 32, :server_spell_interrupted1, id) == [viewer]
  end

  for {name, spell, class, distance} <- @in_flight do
    @tag spell: spell, class: class, distance: distance
    test "#{name}: a player moved out with its last hit on its way gets the cast's Finish, once",
         ctx do
      fight = fight(ctx)

      {id, {:ok, _entity, _spells, _spec}} =
        with_hit_in_flight(fight, &leave(&1, {:transfer_out, fight.caster, false}))

      packets = collect_past(for(who <- [31, 32], do: {who, :server_spell_finish, id}), 1_500)
      assert_ended_once(packets, 31, id)
      assert_ended_once(packets, 32, id)
      assert_not_announced(packets, id)
    end
  end

  @tag spell: @slow_blades, class: 5, distance: 2.5
  test "a hit that lands after its caster came back to the zone is not announced for the ended cast",
       ctx do
    fight = fight(ctx)

    enter = enter_call()

    # Out and in again before the hit can land.
    {id, before} =
      with_hit_in_flight(fight, fn state ->
        {{:ok, _entity, _spells, _spec}, state} = leave(state, {:transfer_out, fight.caster, true})
        {:reply, :ok, state} = Instance.handle_call(enter, {self(), make_ref()}, state)
        {state.zone_creatures.creatures[fight.foe].entity.health, state}
      end)

    eventually(
      fn -> creature(ctx.zone, fight.foe).entity.health < before end,
      20_000,
      "the hit on its way never landed"
    )

    # (the first to land is an earlier pulse's; the last pulse's follows within 1 s)
    packets = collect_all(2_000)
    assert_ended_once(packets, 31, id)
    assert_ended_once(packets, 32, id)
    assert_not_announced(packets, id)
  end

  @tag spell: @slow_blades, class: 5, distance: 2.5
  test "a caster who dies with the last hit on its way: the hit is announced, then the cast finishes",
       ctx do
    fight = fight(ctx)

    {id, _} =
      with_hit_in_flight(fight, &leave(&1, {:death_admin, fight.caster, :kill}))

    assert player(ctx.zone, fight.caster).health == 0

    packets = collect_past(for(who <- [31, 32], do: {who, :server_spell_finish, id}), 1_500)

    for who <- [31, 32] do
      assert_ended_once(packets, who, id)

      assert [:server_spell_effect_result_announce | _] =
               told =
               for(
                 {^who, op, data} <- packets,
                 op in [:server_spell_effect_result_announce, :server_spell_finish],
                 cast_id(data) == id,
                 do: op
               )

      assert List.last(told) == :server_spell_finish,
             "a hit was announced after the Finish: #{inspect(told)}"
    end
  end

  @tag spell: @slow_blades, class: 5, distance: 2.5
  test "a logout with a hit on its way: the caster's unit goes for the viewer, and its casts with it",
       ctx do
    fight = fight(ctx)

    {id, {:ok, _entity}} =
      with_hit_in_flight(fight, &leave(&1, {:leave, fight.caster}))

    packets = collect_past([{32, :server_entity_destroy, nil}], 1_500)

    assert Enum.any?(packets, &match?({32, :server_entity_destroy, <<_::binary>>}, &1)),
           "the viewer kept the caster"

    assert_not_announced(packets, id, :server_entity_destroy)
  end

  @tag spell: @slow_blades, class: 5, distance: 2.5
  test "a caster who enters the zone again in place of its old unit: the viewer, who keeps the unit, has the cast ended",
       ctx do
    fight = fight(ctx)
    enter = enter_call()

    {id, :ok} = with_hit_in_flight(fight, &leave(&1, enter))
    packets = collect_past([{32, :server_spell_finish, id}], 1_500)
    assert_ended_once(packets, 32, id)
    assert_not_announced(packets, id)
  end

  defp fight(ctx) do
    {world_id, _} = ctx.zone

    caster =
      enter_player(ctx.zone, 31, class: ctx.class, level: 50, position: @pos, health: 100_000)

    _viewer = enter_player(ctx.zone, 32, class: 1, position: @near, health: 100_000)
    foe = spawn_creature(world_id, ahead(@pos, 0.0, ctx.distance), level: 50, health: 50_000_000)
    :ok = Instance.update_creature(ctx.zone, foe, &Map.put(&1, :auto_attack, false))
    # Suit Power for the Stalker, Spell Power for the Spellslinger.
    for vital <- [4, 8], do: Instance.change_vital(ctx.zone, caster, vital, 100)
    flush_sent()
    %{zone: ctx.zone, spell: ctx.spell, caster: caster, foe: foe}
  end

  # Casts the spell and runs `fun` on the zone's state, in the zone, as soon as a cast has run its last execution and
  # still waits for a hit: the hit cannot land in between. Returns the cast's id and the reply of `fun`.
  defp with_hit_in_flight(%{zone: zone, caster: guid} = fight, fun) do
    look = fn
      %{player_info: %{^guid => %{caster: %{finishing: finishing}}}} ->
        Enum.find_value(finishing, fn
          {id, %{impact_results: n}} when n > 0 -> id
          _ -> nil
        end)

      _ ->
        nil
    end

    catch_state(
      zone,
      look,
      fn _id, state -> fun.(state) end,
      fn -> cast(zone, guid, {:spell4, fight.spell}, fight.foe) end,
      "no cast ever waited for a hit after its last execution"
    )
  end

  # The caster enters again, as the zone gets it.
  defp enter_call do
    {entity, character, conn} = entrant(31, class: 5, level: 50, position: @pos, health: 100_000)
    {:enter, entity, character, conn}
  end

  defp leave(state, call) do
    {:reply, reply, state} = Instance.handle_call(call, {self(), make_ref()}, state)
    {reply, state}
  end

  # What comes until each of `marks` (`{player, opcode, cast id or nil}`) has come, however slow the machine, and in the
  # `ms` after that. Without them, what came in 30 s.
  defp collect_past(marks, ms, acc \\ [], deadline \\ System.monotonic_time(:millisecond) + 30_000)
  defp collect_past([], ms, acc, _deadline), do: Enum.reverse(acc, collect_all(ms))

  defp collect_past(marks, ms, acc, deadline) do
    receive do
      {:sent, who, opcode, data} ->
        marks = Enum.reject(marks, fn {w, op, id} -> w == who and op == opcode and (id == nil or cast_id(data) == id) end)
        collect_past(marks, ms, [{who, opcode, data} | acc], deadline)
    after
      max(deadline - System.monotonic_time(:millisecond), 0) -> Enum.reverse(acc)
    end
  end

  defp assert_ended_once(packets, who, id) do
    ends =
      for {^who, op, data} <- packets,
          op in [:server_spell_finish, :server_spell_interrupted1],
          cast_id(data) == id,
          do: op

    assert ends == [:server_spell_finish],
           "the client of player #{who} was told of the end of cast #{id}: #{inspect(ends)}"
  end

  # The client has dropped the cast with `gone` (an opcode): no hit of it is announced from there on.
  defp assert_not_announced(packets, id, gone \\ :server_spell_finish) do
    after_it =
      for({32, op, data} <- packets, do: {op, data}) |> Enum.drop_while(&(elem(&1, 0) != gone))

    announced =
      for {:server_spell_effect_result_announce, data} <- after_it, cast_id(data) == id, do: id

    assert announced == [],
           "#{length(announced)} hits were announced for cast #{id} after #{gone}, when it had ended"
  end
end
