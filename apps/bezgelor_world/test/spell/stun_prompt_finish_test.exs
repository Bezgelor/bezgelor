defmodule BezgelorWorld.Spell.StunPromptFinishTest do
  @moduledoc """
  A multiphase cast that stuns a player keeps its ServerSpellFinish until the stun is over
  (`BezgelorWorld.Spell.Caster`, `BezgelorWorld.Zone.SpellFinish`): a Finish makes the client drop the
  cast's target entries, and the prompt that names the key to break out with goes with them.

  Stun Spore (57627, the stemdragons' ability) stuns in its second phase and has a third one after it. What
  the tests expect of it (when the stun lands, when the last phase runs, how long the stun lasts) is read from the
  client's SpellPhase and Spell4Effects tables, as is the choice of the spells that must not wait.
  """
  use BezgelorWorld.ScriptCase, async: false

  import Bitwise

  alias BezgelorCore.{EntityId, HotLoad}
  alias BezgelorData.Store
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Spell.{CastMethod, Caster}
  alias BezgelorWorld.Zone.{Creatures, Duels, SpellFinish}

  defmodule CastsAtPlayer do
    @moduledoc false
    use BezgelorWorld.Script

    @impl true
    def on_signal(:spawn, {id, at}, _ctx), do: [{:spawn, id, at, tag: :caster}]
    def on_signal(:cast, {spell, target}, _ctx), do: [{:cast, :self, spell, target}]
    def on_signal(_name, _data, _ctx), do: :ok
  end

  @stun_spore 57_627
  # Stunning Pounce (the pumeras'): a shorter stun.
  @stunning_pounce 46_087
  # Exanite Vortex (Trogun): telegraphed, so its caster holds its facing for it.
  @exanite_vortex 59_219
  # A level 3 Yeti: any creature will do, the script has it cast.
  @caster 11_441
  @stun 0
  @knockdown 8
  @cc_state_set 4
  @all_phases 0xFFFF_FFFF

  # "Self CC Immunity - Test Spell": its caster takes no crowd control for 8 s.
  @cc_immunity 26_436
  # Shatter Impairment, the Engineer's CC break.
  @cc_break 42_803
  # An Ekose's fist: a single cast that does damage.
  @single_hit 386

  @player_unit EntityId.player(7_801)
  @player_caster EntityId.player(7_802)
  @creature_unit 0x4000_0001
  @creature_target 0x4000_0002
  @primary_target 0x2

  # -- What the client's tables say ---------------------------------------------------

  # When each phase of a multiphase spell runs, in ms after its cast began (orderIndex => ms).
  defp phase_times(spell4_id) do
    {times, _} =
      spell4_id
      |> Store.get_spell_phases()
      |> Enum.sort_by(&Map.get(&1, :orderIndex, 0))
      |> Enum.map_reduce(0, fn row, at ->
        at = at + Map.get(row, :phaseDelay, 0)
        {{Map.get(row, :orderIndex, 0), at}, at}
      end)

    Map.new(times)
  end

  # (a column that is 0 can be missing from an extracted row)
  defp stun_rows(spell4_id),
    do:
      for(
        %{effectType: @cc_state_set} = row <- Store.get_spell4_effects(spell4_id),
        Map.get(row, :dataBits00, 0) == @stun,
        do: row
      )

  # {when the stun lands, when the last phase runs, how long the stun lasts}
  defp stun_times(spell4_id) do
    times = phase_times(spell4_id)
    [row] = stun_rows(spell4_id)

    phases =
      for {i, _} <- times,
          row.phaseFlags == @all_phases or band(row.phaseFlags, 1 <<< i) != 0,
          do: i

    {times[Enum.min(phases)] + Map.get(row, :delayTime, 0), times |> Map.values() |> Enum.max(),
     row.durationTime}
  end

  defp multiphase?(spell4),
    do:
      CastMethod.of(spell4) == CastMethod.multiphase() and Store.get_spell_phases(spell4.id) != []

  # -- In a zone ------------------------------------------------------------------------

  # A connection that notes when each packet came.
  defp timed_connection do
    test = self()
    spawn_link(fn -> forward(test) end)
  end

  defp forward(test) do
    receive do
      {:"$gen_cast", {:send_packet, opcode, data}} -> send(test, {:packet, now(), opcode, data})
      _ -> :ok
    end

    forward(test)
  end

  defp now, do: System.monotonic_time(:millisecond)

  defp zone_with_caster(character \\ []) do
    zone =
      start_zone(
        scripts: [{:map, :all, CastsAtPlayer, nil}, {:creature, [@caster], CastsAtPlayer, nil}]
      )

    # (health enough for every hit; `luck: false`: no deflect, which would take the stun with it)
    player =
      enter(zone, timed_connection(),
        position: {0.0, 0.0, 0.0},
        health: 10_000_000,
        luck: false,
        character: character
      )

    :ok = trigger(zone, "CastsAtPlayer", :on_signal, [:spawn, {@caster, {5.0, 0.0, 5.0}}])
    [creature | _] = eventually(fn -> creatures_of(zone, @caster, {5.0, 0.0, 5.0}) end, 2_000)
    guid = creature.entity.guid
    assert eventually(fn -> script_of(zone, guid) end, 1_000)
    {zone, player, guid}
  end

  # Another creature that casts, `at` a place of its own.
  defp another_caster(zone, at) do
    :ok = trigger(zone, "CastsAtPlayer", :on_signal, [:spawn, {@caster, at}])
    [creature | _] = eventually(fn -> creatures_of(zone, @caster, at, 1.0) end, 2_000)
    assert eventually(fn -> script_of(zone, creature.entity.guid) end, 1_000)
    creature.entity.guid
  end

  # The player casts `spell` on itself, stunned or not.
  defp cast_on_self(zone, player, spell),
    do:
      Instance.cast_spell(zone, player, %{
        spell4_id: spell,
        target_id: player,
        user_initiated: false
      })

  defp auras(zone, player),
    do: Map.values(Map.get(zone_state(zone).player_info[player], :auras) || %{})

  defp stunned?(zone, player),
    do: Enum.any?(auras(zone, player), &(Map.get(&1, :cc_state) == @stun))

  defp immune?(zone, player),
    do: Enum.any?(auras(zone, player), &(Map.get(&1, :effect_immunity) == @cc_state_set))

  defp script_of(zone, guid), do: Enum.find(script_list(zone), &(&1.owner == guid))

  defp cast_at(zone, creature, spell, target),
    do:
      Instance.scripts(
        zone,
        {:trigger, script_of(zone, creature).id, :on_signal, [:cast, {spell, target}]}
      )

  # Every packet up to and with the first that `fun` picks (`{packets, that one}`), or those of `timeout` ms.
  defp packets_until(fun, timeout, acc \\ []) do
    started = now()

    receive do
      {:packet, at, opcode, data} ->
        packet = {at, opcode, data}

        if fun.(packet),
          do: {Enum.reverse([packet | acc]), packet},
          else: packets_until(fun, max(timeout - (now() - started), 0), [packet | acc])
    after
      timeout -> {Enum.reverse(acc), nil}
    end
  end

  defp zone_state({world_id, instance}),
    do: GenServer.call(Instance.via_tuple(world_id, instance), :get_state, 10_000)

  defp creature_of(zone, guid), do: Instance.get_creature(zone, guid)

  # The casts of `creature` whose Finish is still to come.
  defp waiting(zone, creature), do: Caster.finishing(zone_state(zone).creature_casters[creature])

  # The cast ids whose stuns were taken off, in the packets' order (unit id, state, cast id).
  defp removed_casts(packets) do
    for {_, :server_entity_cc_state_remove, data} <- packets do
      {:ok, _unit, reader} = PacketReader.read_uint32(PacketReader.new(data))
      {:ok, _state, reader} = PacketReader.read_bits(reader, 5)
      {:ok, cast_id, _} = PacketReader.read_uint32(reader)
      cast_id
    end
  end

  defp first_uint32(data), do: data |> PacketReader.new() |> PacketReader.read_uint32() |> elem(1)

  defp cast_id_of(packets, spell4_id) do
    Enum.find_value(packets, fn
      {_, :server_spell_start, data} ->
        {:ok, id, reader} = PacketReader.read_uint32(PacketReader.new(data))
        {:ok, spell, _} = PacketReader.read_bits(reader, 18)
        spell == spell4_id and id

      _ ->
        nil
    end)
  end

  defp finish?({_, :server_spell_finish, data}, id), do: first_uint32(data) == id
  defp finish?(_packet, _id), do: false

  defp opcode?({_, opcode, _}, wanted), do: opcode == wanted

  defp destroyed?({_, :server_entity_destroy, data}, guid), do: first_uint32(data) == guid
  defp destroyed?(_packet, _guid), do: false

  # The creature is due to leave, as after a DespawnUnit effect.
  defp despawn({world_id, instance} = zone, creature) do
    incarnation = Map.get(creature_of(zone, creature), :incarnation, 0)

    send(
      GenServer.whereis(Instance.via_tuple(world_id, instance)),
      {:despawn_unit, creature, incarnation}
    )
  end

  # The player holds the key the prompt names, for as long as the stun could last.
  defp hold_key(zone, player, direction, duration) do
    for _ <- 1..div(duration, 250) do
      Instance.stun_keys(zone, player, 0, direction)
      Process.sleep(250)
    end
  end

  # The cast has gone off and the player is stunned: `{cast id, when the stun began}`.
  defp stunned(spell4_id) do
    {packets, set} = packets_until(&opcode?(&1, :server_entity_cc_state_set), 5_000)
    assert set, "no stun"
    id = cast_id_of(packets, spell4_id)
    assert id, "no ServerSpellStart of #{spell4_id}"
    refute Enum.any?(packets, &finish?(&1, id))
    {id, elem(set, 0)}
  end

  # ... and its last phase has run.
  defp cast_over(spell4_id) do
    {lands, last_phase, _} = stun_times(spell4_id)
    {id, began} = stunned(spell4_id)
    Process.sleep(last_phase - lands + 100)
    {id, began}
  end

  describe "a stun on a player in a zone" do
    test "its Finish comes after the stun, not with the last phase" do
      {lands, last_phase, duration} = stun_times(@stun_spore)
      assert last_phase - lands < duration, "the stun outlasts the cast"

      {zone, player, creature} = zone_with_caster()
      cast_at(zone, creature, @stun_spore, player)
      {id, began} = stunned(@stun_spore)

      {before, finish} = packets_until(&finish?(&1, id), duration + 3_000)
      assert finish, "no ServerSpellFinish"
      after_ms = elem(finish, 0) - began

      assert after_ms >= duration - 50,
             "ServerSpellFinish #{after_ms} ms into a stun of #{duration} ms (the last phase runs #{last_phase - lands} ms into it)"

      assert after_ms < duration + 1_000

      assert Enum.any?(before, &opcode?(&1, :server_entity_cc_state_remove)),
             "the stun's own removal goes first"

      {_, again} = packets_until(&finish?(&1, id), 500)
      refute again, "one Finish"
    end

    test "a player who breaks out early is free at once, and the Finish still comes, once" do
      {_, _, duration} = stun_times(@stun_spore)
      {zone, player, creature} = zone_with_caster()
      cast_at(zone, creature, @stun_spore, player)
      {id, began} = stunned(@stun_spore)

      # The player holds the key of the prompt.
      direction = zone_state(zone).player_info[player].stun_breakout.direction

      hold_key(zone, player, direction, duration)

      {packets, finish} = packets_until(&finish?(&1, id), 3_000)
      assert {freed, _, _} = Enum.find(packets, &opcode?(&1, :server_entity_cc_state_remove))

      assert freed - began < duration - 500,
             "free #{freed - began} ms into a stun of #{duration} ms"

      assert finish, "no ServerSpellFinish"
      assert elem(finish, 0) >= freed
      {_, again} = packets_until(&finish?(&1, id), 500)
      refute again
    end

    test "cast again during the stun: each cast is ended after its own stun has gone, the first long before the second" do
      {_, _, duration} = stun_times(@stun_spore)
      {zone, player, creature} = zone_with_caster()
      cast_at(zone, creature, @stun_spore, player)
      {first, _} = stunned(@stun_spore)
      Process.sleep(1_000)
      cast_at(zone, creature, @stun_spore, player)

      {before_first, first_finish} = packets_until(&finish?(&1, first), duration + 3_000)
      assert first_finish
      assert first in removed_casts(before_first)
      assert second = cast_id_of(before_first, @stun_spore)
      {between, second_finish} = packets_until(&finish?(&1, second), 2 * duration)
      assert second_finish
      assert second in removed_casts(before_first ++ between)
      refute second in removed_casts(before_first), "the second stun outlasts the first cast"
    end

    test "a creature that dies or a player who leaves meanwhile keeps no cast waiting" do
      {_, _, duration} = stun_times(@stunning_pounce)

      # The creature dies: the player's stun runs on, and so does the wait for it.
      {zone, player, creature} = zone_with_caster()
      cast_at(zone, creature, @stunning_pounce, player)
      {id, began} = cast_over(@stunning_pounce)
      damage(zone, creature, player, 100_000_000)
      {_, finish} = packets_until(&finish?(&1, id), duration + 3_000)
      assert finish, "no ServerSpellFinish after the caster's death"
      assert elem(finish, 0) - began >= duration - 50
      assert waiting(zone, creature) == %{}

      # The stunned player leaves the zone: nothing is left to wait for.
      {zone, player, creature} = zone_with_caster()
      cast_at(zone, creature, @stunning_pounce, player)
      {_id, _began} = cast_over(@stunning_pounce)
      assert map_size(waiting(zone, creature)) == 1
      Instance.leave(zone, player)
      assert eventually(fn -> waiting(zone, creature) == %{} end, duration + 1_000)
    end

    test "a player who dies stunned: the cast ends when the stun would have, and the zone goes on" do
      {_, _, duration} = stun_times(@stunning_pounce)
      {zone, player, creature} = zone_with_caster()
      cast_at(zone, creature, @stunning_pounce, player)
      {id, _began} = cast_over(@stunning_pounce)
      {:ok, _} = Instance.death_admin(zone, player, :kill)
      {_, finish} = packets_until(&finish?(&1, id), duration + 1_000)
      assert finish
      assert waiting(zone, creature) == %{}
    end

    test "a creature due to despawn stays until the cast has ended, as after a single cast" do
      {zone, player, creature} = zone_with_caster()
      cast_at(zone, creature, @stunning_pounce, player)
      {id, _began} = cast_over(@stunning_pounce)
      despawn(zone, creature)
      {packets, finish} = packets_until(&finish?(&1, id), 5_000)
      assert finish, "the client drops the cast, and the prompt, with a caster that leaves"

      refute Enum.any?(packets, &destroyed?(&1, creature))
      {_, gone} = packets_until(&destroyed?(&1, creature), 1_000)
      assert gone
    end

    test "a creature due to despawn between two phases of the cast stays for the stun as well" do
      {lands, last_phase, duration} = stun_times(@stun_spore)
      assert last_phase - lands > 200
      {zone, player, creature} = zone_with_caster()
      cast_at(zone, creature, @stun_spore, player)
      {id, began} = stunned(@stun_spore)
      assert waiting(zone, creature) == %{}, "its last phase is still to come"
      despawn(zone, creature)

      {packets, finish} = packets_until(&finish?(&1, id), duration + 1_000)
      assert finish, "the creature left in the middle of its cast"
      assert elem(finish, 0) - began >= duration - 50
      refute Enum.any?(packets, &destroyed?(&1, creature))
      assert {_, {_, _, _}} = packets_until(&destroyed?(&1, creature), 1_000)
    end

    test "a creature due to despawn goes as soon as its player has broken out, its cast ended first" do
      {_, _, duration} = stun_times(@stun_spore)
      {zone, player, creature} = zone_with_caster()
      cast_at(zone, creature, @stun_spore, player)
      {id, began} = cast_over(@stun_spore)
      direction = zone_state(zone).player_info[player].stun_breakout.direction
      despawn(zone, creature)

      # Still there while the player is stunned ...
      {_, early} = packets_until(&(finish?(&1, id) or destroyed?(&1, creature)), 500)
      refute early
      hold_key(zone, player, direction, duration)

      # ... and gone with the stun, well before it would have run out.
      {packets, gone} = packets_until(&destroyed?(&1, creature), duration)
      assert gone, "the creature stays for a stun that is over"
      assert elem(gone, 0) - began < duration - 500
      assert {freed, _, _} = Enum.find(packets, &opcode?(&1, :server_entity_cc_state_remove))
      assert [{ended, _, _}] = Enum.filter(packets, &finish?(&1, id))
      assert ended >= freed
      assert ended <= elem(gone, 0)
    end

    test "a zone that crashes during the stun leaves nothing behind: the next one stuns and ends a cast as usual" do
      {_, _, duration} = stun_times(@stunning_pounce)
      {{world_id, instance} = zone, player, creature} = zone_with_caster()
      cast_at(zone, creature, @stunning_pounce, player)
      {_id, _began} = cast_over(@stunning_pounce)
      assert map_size(waiting(zone, creature)) == 1

      pid = GenServer.whereis(Instance.via_tuple(world_id, instance))
      ref = Process.monitor(pid)
      Process.exit(pid, :kill)
      assert_receive {:DOWN, ^ref, :process, ^pid, :killed}, 2_000

      {zone, player, creature} = zone_with_caster()
      assert Map.get(zone_state(zone).creature_casters, creature) in [nil, Caster.new()]
      cast_at(zone, creature, @stunning_pounce, player)
      {id, began} = stunned(@stunning_pounce)
      {_, finish} = packets_until(&finish?(&1, id), duration + 3_000)
      assert finish
      assert elem(finish, 0) - began >= duration - 50
      assert waiting(zone, creature) == %{}
    end

    test "a whole fight: stunned to the end, stunned and broken out, then the creature leaves" do
      {_, _, duration} = stun_times(@stun_spore)
      {zone, player, creature} = zone_with_caster()

      # Sat out.
      cast_at(zone, creature, @stun_spore, player)
      {first, began} = stunned(@stun_spore)
      {sat_out, finish} = packets_until(&finish?(&1, first), duration + 3_000)
      assert elem(finish, 0) - began >= duration - 50
      assert removed_casts(sat_out) == [first]
      assert waiting(zone, creature) == %{}

      # Broken out of.
      cast_at(zone, creature, @stun_spore, player)
      {second, _} = cast_over(@stun_spore)

      hold_key(
        zone,
        player,
        zone_state(zone).player_info[player].stun_breakout.direction,
        duration
      )

      {broken_out, finish} = packets_until(&finish?(&1, second), duration + 3_000)
      assert finish
      assert removed_casts(broken_out) == [second]
      assert waiting(zone, creature) == %{}

      # Nothing holds the creature back now, and neither cast is ended twice.
      despawn(zone, creature)
      {packets, gone} = packets_until(&destroyed?(&1, creature), 1_000)
      assert gone
      refute Enum.any?(packets, &(finish?(&1, first) or finish?(&1, second)))
    end

    test "the caster turns to its target again when the cast is over, not when the stun is" do
      {_lands, last_phase, _duration} = stun_times(@exanite_vortex)
      {zone, player, creature} = zone_with_caster()
      # (in a fight: only a creature with a target turns)
      damage(zone, creature, player, 1)
      cast_at(zone, creature, @exanite_vortex, player)
      holds? = fn -> is_map_key(creature_of(zone, creature), :facing_held) end
      assert eventually(holds?, last_phase), "a telegraphed cast holds the caster's facing"
      {_id, _began} = cast_over(@exanite_vortex)

      # 250 ms after the last phase, at the next tick; a cast that waits for an aura holds it for longer.
      assert eventually(fn -> not holds?.() end, 1_000), "the caster still holds its facing"
      assert map_size(waiting(zone, creature)) == 1, "while the Finish waits"
    end
  end

  describe "a stunned player who goes away" do
    test "logs out, loses the connection or changes zone: nothing waits for them, and the creature may leave" do
      {_, _, duration} = stun_times(@stun_spore)

      for {how, go} <- [
            logout: fn zone, player, _conn -> Instance.leave(zone, player) end,
            connection_lost: fn _zone, _player, conn ->
              Process.unlink(conn)
              Process.exit(conn, :kill)
            end,
            zone_change: fn zone, player, _conn ->
              {:ok, _, _, _} = Instance.transfer_out(zone, player, :with_spec)
            end
          ] do
        {zone, player, creature} = zone_with_caster()
        conn = zone_state(zone).player_info[player].connection
        cast_at(zone, creature, @stun_spore, player)
        {_id, began} = cast_over(@stun_spore)
        assert map_size(waiting(zone, creature)) == 1
        go.(zone, player, conn)
        gone? = fn -> not is_map_key(zone_state(zone).player_info, player) end
        assert eventually(gone?, 1_000), "#{how}: the player is still there"

        despawn(zone, creature)

        left? = fn ->
          creature_of(zone, creature) in [nil, :error] or
            creature_of(zone, creature).ai.state == :dead
        end

        assert eventually(left?, 1_000),
               "#{how}: the creature waits for a player who is not there"

        assert now() - began < duration, "#{how}: it left before the stun would have ended"
        assert script_errors(zone) == []
      end
    end

    test "comes back in the middle of the old stun: the next stun has a cast of its own, ended in its own time" do
      {_, _, duration} = stun_times(@stun_spore)
      {zone, player, creature} = zone_with_caster()
      cast_at(zone, creature, @stun_spore, player)
      {first, _} = cast_over(@stun_spore)
      Instance.leave(zone, player)

      ^player =
        enter(zone, timed_connection(),
          position: {0.0, 0.0, 0.0},
          health: 10_000_000,
          luck: false
        )

      refute stunned?(zone, player)
      cast_at(zone, creature, @stun_spore, player)
      {second, began} = stunned(@stun_spore)
      assert second != first

      {_, finish} = packets_until(&finish?(&1, second), duration + 3_000)
      assert finish
      assert elem(finish, 0) - began >= duration - 50
      assert waiting(zone, creature) == %{}
    end
  end

  test "a player taken far off in the same zone: the cast is cleared when the stun ends, and the stun ends" do
    {_, _, duration} = stun_times(@stun_spore)
    {zone, player, creature} = zone_with_caster()
    cast_at(zone, creature, @stun_spore, player)
    {_id, _began} = cast_over(@stun_spore)
    Instance.player_moved(zone, player, {900.0, 0.0, 900.0}, nil)
    assert stunned?(zone, player)
    assert map_size(waiting(zone, creature)) == 1
    assert eventually(fn -> waiting(zone, creature) == %{} end, duration + 1_000)
    refute stunned?(zone, player)
    assert script_errors(zone) == []
  end

  describe "the creature that stunned" do
    test "gives up the fight when its player dies: the cast is ended all the same" do
      {_, _, duration} = stun_times(@stun_spore)
      {zone, player, creature} = zone_with_caster()
      damage(zone, creature, player, 1)
      cast_at(zone, creature, @stun_spore, player)
      {id, _} = cast_over(@stun_spore)
      assert creature_of(zone, creature).ai.state == :combat
      {:ok, _} = Instance.death_admin(zone, player, :kill)

      assert eventually(fn -> creature_of(zone, creature).ai.state != :combat end, 3_000),
             "it fights on"

      {_, finish} = packets_until(&finish?(&1, id), duration + 1_000)
      assert finish
      assert waiting(zone, creature) == %{}
    end

    test "is killed between two phases: its cast stops at once, as any cast does, and the stun ends in its own time" do
      {_, _, duration} = stun_times(@stun_spore)
      {zone, player, creature} = zone_with_caster()
      cast_at(zone, creature, @stun_spore, player)
      {id, began} = stunned(@stun_spore)
      damage(zone, creature, player, 100_000_000)

      {_, stopped} = packets_until(&opcode?(&1, :server_spell_interrupted1), 1_000)
      assert stopped
      assert waiting(zone, creature) == %{}

      {packets, free} =
        packets_until(&opcode?(&1, :server_entity_cc_state_remove), duration + 1_000)

      assert free
      assert elem(free, 0) - began >= duration - 50
      refute Enum.any?(packets, &finish?(&1, id)), "a stopped cast has no Finish"
    end

    test "starts its next cast while the first still waits: neither ends the other" do
      {_, _, duration} = stun_times(@stun_spore)
      {zone, player, creature} = zone_with_caster()
      cast_at(zone, creature, @stun_spore, player)
      {first, began} = cast_over(@stun_spore)
      # (its own attack, a single cast)
      cast_at(zone, creature, @single_hit, player)

      {_, other} =
        packets_until(&(opcode?(&1, :server_spell_finish) and not finish?(&1, first)), 3_000)

      assert other, "the other cast did not end"
      assert elem(other, 0) - began < duration
      assert Map.keys(waiting(zone, creature)) == [first]
      {_, finish} = packets_until(&finish?(&1, first), duration + 1_000)
      assert elem(finish, 0) - began >= duration - 50
    end

    test "is due to leave under a stun longer than the 5 s it waits: it goes after those, and the stun runs on" do
      long =
        for id <- all_multiphase_stuns(),
            {lands, last, duration} <- stun_ends(id),
            lands + duration - last > 5_500,
            %{} = r <- [run(id, @player_unit)],
            stun_landings(r.all, @player_unit) != [],
            do: {lands + duration - last, id}

      assert [{over, spell} | _] = Enum.sort(long), "no such spell in these tables"

      {zone, player, creature} = zone_with_caster()
      cast_at(zone, creature, spell, player)
      {_id, _} = stunned(spell)
      assert eventually(fn -> map_size(waiting(zone, creature)) == 1 end, 10_000)
      due = now()
      despawn(zone, creature)
      {_, gone} = packets_until(&destroyed?(&1, creature), 6_500)
      assert gone, "the creature stays past its 5 s"
      assert elem(gone, 0) - due >= 4_900
      assert stunned?(zone, player)
      assert eventually(fn -> not stunned?(zone, player) end, over), "the stun does not end"
      assert script_errors(zone) == []
    end
  end

  test "a player's multiphase stun on the opponent of a duel ends with the stun as well" do
    {_, _, duration} = stun_times(@stun_spore)
    {{world_id, instance} = zone, player, _creature} = zone_with_caster()

    # (the second player's packets go nowhere, so each packet is seen once)
    silent = spawn_link(fn -> Process.sleep(:infinity) end)
    opponent = enter(zone, silent, id: 7_803, position: {3.0, 0.0, 3.0}, health: 10_000_000)
    Instance.set_target(zone, opponent, player)
    Instance.duel(zone, opponent, :initiate)
    Instance.duel(zone, player, :accept)
    duel = eventually(fn -> Duels.duel_of(zone_state(zone).duels, opponent) end, 2_000)

    send(
      GenServer.whereis(Instance.via_tuple(world_id, instance)),
      {:duel_timer, duel.id, :countdown}
    )

    assert eventually(
             fn -> zone_state(zone).player_info[player][:duel_opponent] == opponent end,
             2_000
           )

    Instance.cast_spell(zone, opponent, %{
      spell4_id: @stun_spore,
      target_id: player,
      user_initiated: false
    })

    {id, began} = stunned(@stun_spore)
    {_, finish} = packets_until(&finish?(&1, id), duration + 3_000)
    assert finish
    assert elem(finish, 0) - began >= duration - 50
    assert Caster.finishing(zone_state(zone).player_info[opponent].caster) == %{}
  end

  describe "more than one stun" do
    test "of two creatures: each cast is ended after its own stun, not the other's" do
      {_, _, duration} = stun_times(@stun_spore)
      {zone, player, one} = zone_with_caster()
      two = another_caster(zone, {-5.0, 0.0, 5.0})
      cast_at(zone, one, @stun_spore, player)
      {first, began_first} = stunned(@stun_spore)
      Process.sleep(1_500)
      cast_at(zone, two, @stun_spore, player)
      {second, began_second} = stunned(@stun_spore)

      {_, first_finish} = packets_until(&finish?(&1, first), duration)
      assert first_finish
      assert (elem(first_finish, 0) - began_first) in (duration - 50)..(duration + 1_000)
      assert Map.keys(waiting(zone, two)) == [second]
      assert stunned?(zone, player)

      {_, second_finish} = packets_until(&finish?(&1, second), duration)
      assert second_finish
      assert (elem(second_finish, 0) - began_second) in (duration - 50)..(duration + 1_000)
    end

    test "breaking out of the newer one brings back the older one's prompt, whose cast is still open" do
      {_, _, duration} = stun_times(@stun_spore)
      {_, _, short} = stun_times(@stunning_pounce)
      assert short + 1_500 < duration
      {zone, player, one} = zone_with_caster()
      two = another_caster(zone, {-5.0, 0.0, 5.0})
      cast_at(zone, one, @stun_spore, player)
      {first, began} = cast_over(@stun_spore)
      cast_at(zone, two, @stunning_pounce, player)
      {second, _} = stunned(@stunning_pounce)
      older = Enum.find(auras(zone, player), &(&1.cast_key == {one, first}))
      newer = Enum.find(auras(zone, player), &(&1.cast_key == {two, second}))
      assert zone_state(zone).player_info[player].stun_breakout.id == newer.effect_unique_id

      hold = fn ->
        case zone_state(zone).player_info[player][:stun_breakout] do
          %{id: id, direction: direction} when id == newer.effect_unique_id ->
            Instance.stun_keys(zone, player, 0, direction)
            false

          other ->
            other
        end
      end

      assert %{id: id} = eventually(hold, short), "the newer stun was not broken"
      assert id == older.effect_unique_id, "the prompt goes on with the older stun"

      # The prompt of the older stun runs on its effect, which its cast's Finish would have dropped.
      assert Map.keys(waiting(zone, one)) == [first]
      {before, finish} = packets_until(&finish?(&1, first), duration + 1_000)
      assert finish
      assert elem(finish, 0) - began >= duration - 50
      assert Enum.any?(before, &opcode?(&1, :server_cc_state_stun_direction))
    end
  end

  test "eight creatures stun three players again and again, some of whom break out: every cast ends once, none waits" do
    {_, _, duration} = stun_times(@stun_spore)
    {zone, player, first} = zone_with_caster()
    others = for i <- 1..7, do: another_caster(zone, {5.0, 0.0, 5.0 + 3.0 * i})

    # (they see what the first sees; their packets go nowhere)
    silent = spawn_link(fn -> Process.sleep(:infinity) end)

    players = [
      player
      | for(
          id <- [7_803, 7_804],
          do:
            enter(zone, silent,
              id: id,
              position: {0.0, 0.0, 2.0},
              health: 10_000_000,
              luck: false
            )
        )
    ]

    # (the hits of so many would kill them, and a death ends every stun)
    for p <- players, do: BezgelorWorld.GodMode.set(p, true)
    on_exit(fn -> for p <- players, do: BezgelorWorld.GodMode.set(p, false) end)

    flush = fn -> elem(packets_until(fn _ -> false end, 0), 0) end

    seen =
      for round <- 1..4, reduce: [] do
        seen ->
          for {creature, i} <- Enum.with_index([first | others]) do
            cast_at(zone, creature, @stun_spore, Enum.at(players, rem(i + round, 3)))
            Process.sleep(60)
          end

          # One player a round holds the right key.
          breaker = Enum.at(players, rem(round, 3))

          for _ <- 1..8 do
            case zone_state(zone).player_info[breaker][:stun_breakout] do
              %{direction: direction} -> Instance.stun_keys(zone, breaker, 0, direction)
              _ -> :ok
            end

            Process.sleep(250)
          end

          seen ++ flush.()
      end

    all_done? = fn -> Enum.all?([first | others], &(waiting(zone, &1) == %{})) end
    assert eventually(all_done?, 2 * duration + 5_000), "a cast still waits"
    Process.sleep(200)
    packets = seen ++ flush.()

    casts =
      for {_, :server_spell_start, data} <- packets,
          {:ok, id, reader} = PacketReader.read_uint32(PacketReader.new(data)),
          {:ok, @stun_spore, _} <- [PacketReader.read_bits(reader, 18)],
          uniq: true,
          do: id

    assert length(casts) == 32
    finishes = for {_, :server_spell_finish, data} <- packets, do: first_uint32(data)
    for id <- casts, do: assert(Enum.count(finishes, &(&1 == id)) == 1, "cast #{id}")
    refute Enum.any?(players, &stunned?(zone, &1))
    assert script_errors(zone) == []
  end

  describe "a stun that is taken off, or never lands" do
    test "a CC break frees the player: the creature may leave at once, its cast ended first" do
      {_, _, duration} = stun_times(@stun_spore)
      {zone, player, creature} = zone_with_caster(class: 2, level: 50)
      cast_at(zone, creature, @stun_spore, player)
      {id, began} = cast_over(@stun_spore)
      assert stunned?(zone, player)
      cast_on_self(zone, player, @cc_break)
      assert eventually(fn -> not stunned?(zone, player) end, 1_000), "the CC break did nothing"
      despawn(zone, creature)
      {packets, gone} = packets_until(&destroyed?(&1, creature), 1_000)
      assert gone
      assert elem(gone, 0) - began < duration
      assert [_] = Enum.filter(packets, &finish?(&1, id))
    end

    test "a player immune to crowd control holds nothing: the cast ends with its last phase" do
      {lands, last_phase, _} = stun_times(@stun_spore)
      {zone, player, creature} = zone_with_caster()
      cast_on_self(zone, player, @cc_immunity)
      assert eventually(fn -> immune?(zone, player) end, 1_000)
      cast_at(zone, creature, @stun_spore, player)
      {packets, finish} = packets_until(&opcode?(&1, :server_spell_finish), last_phase + 2_000)
      id = cast_id_of(packets, @stun_spore)
      assert id

      {_, finish} =
        if finish?(finish, id), do: {[], finish}, else: packets_until(&finish?(&1, id), 2_000)

      assert finish
      refute stunned?(zone, player)
      {start, _, _} = Enum.find(packets, &opcode?(&1, :server_spell_start))
      assert elem(finish, 0) - start < last_phase + lands + 1_000
      assert waiting(zone, creature) == %{}
    end

    test "immunity that comes in the middle of a stun does not end its cast before the stun" do
      {_, _, duration} = stun_times(@stun_spore)
      {zone, player, creature} = zone_with_caster()
      cast_at(zone, creature, @stun_spore, player)
      {id, _} = cast_over(@stun_spore)
      cast_on_self(zone, player, @cc_immunity)
      assert eventually(fn -> immune?(zone, player) end, 1_000)
      {packets, finish} = packets_until(&finish?(&1, id), duration + 1_000)
      assert finish
      assert Enum.any?(packets, &opcode?(&1, :server_entity_cc_state_remove))
      refute stunned?(zone, player)
    end
  end

  defp load_variant(module) do
    source = to_string(module.module_info(:compile)[:source])

    variant =
      String.replace(
        File.read!(source),
        ~r/\nend\s*\z/,
        "\n  @doc false\n  def __hot_load_variant__, do: true\nend\n"
      )

    Code.compile_string(variant, source)
    assert function_exported?(module, :__hot_load_variant__, 0)
  end

  describe "a hot load in the middle of a stun" do
    setup do
      previous = Code.get_compiler_option(:ignore_module_conflict)
      Code.put_compiler_option(:ignore_module_conflict, true)
      on_exit(fn -> Code.put_compiler_option(:ignore_module_conflict, previous) end)
    end

    @tag timeout: 600_000
    test "keeps the wait: the Finish comes after the stun, once" do
      # The zone runs a version that differs; the built one is loaded over it.
      modules = [Caster, SpellFinish]
      built = Enum.map(modules, &{&1, to_string(:code.which(&1))})
      Enum.each(modules, &load_variant/1)
      {_, _, duration} = stun_times(@stun_spore)
      {zone, player, creature} = zone_with_caster()
      cast_at(zone, creature, @stun_spore, player)
      {id, began} = cast_over(@stun_spore)

      assert {:ok, report} = HotLoad.apply(built, purge_wait_ms: 30_000)
      assert Enum.sort(report.loaded) == Enum.sort(modules)
      refute function_exported?(Caster, :__hot_load_variant__, 0)
      assert now() - began < duration, "loaded after the stun"
      assert map_size(waiting(zone, creature)) == 1
      {_, finish} = packets_until(&finish?(&1, id), duration + 1_000)
      assert finish
      assert elem(finish, 0) - began >= duration - 50
      {_, again} = packets_until(&finish?(&1, id), 500)
      refute again
      assert waiting(zone, creature) == %{}
    end
  end

  # -- The caster alone -------------------------------------------------------------------

  # The multiphase spells of the tables with a crowd-control row aimed at the primary target that runs out by itself,
  # as `{spell4 id, [its states]}`.
  defp crowd_control_spells do
    for {id, rows} <- timed_cc_rows(),
        {:ok, spell4} <- [Store.get(:spells, id)],
        multiphase?(spell4),
        do: {id, rows}
  end

  defp multiphase_stuns,
    do: for({id, states} <- crowd_control_spells(), @stun in states, do: id)

  # Whatever it aims its stun at: the longest ones are aimed at whoever stands in an area.
  defp all_multiphase_stuns,
    do:
      for(
        %{id: id} = spell4 <- Store.list(:spells),
        stun_rows(id) != [],
        multiphase?(spell4),
        do: id
      )

  # As `stun_times/1`, for each stun of a spell that may have several.
  defp stun_ends(spell4_id) do
    times = phase_times(spell4_id)

    for row <- stun_rows(spell4_id),
        {i, at} <- times,
        Map.get(row, :durationTime, 0) > 0,
        row.phaseFlags == @all_phases or band(row.phaseFlags, 1 <<< i) != 0,
        do:
          {at + Map.get(row, :delayTime, 0), times |> Map.values() |> Enum.max(),
           row.durationTime}
  end

  defp timed_cc_rows do
    for %{id: id} <- Store.list(:spells),
        states =
          for(
            %{effectType: @cc_state_set} = row <- Store.get_spell4_effects(id),
            Map.get(row, :targetFlags) == @primary_target and Map.get(row, :durationTime, 0) > 0,
            do: Map.get(row, :dataBits00, 0)
          ),
        states != [],
        do: {id, Enum.uniq(states)}
  end

  # A cast of `spell4_id` by a creature at `target`, execution by execution: `%{caster, id, now, last, all}` (the
  # caster after the last execution, the cast id, when that was, its actions and those of every execution with their
  # time), or nil when the spell did not start on its own (a prerequisite, a target it cannot take).
  # `by`: the unit that casts, `beside`: others who stand with the target.
  defp run(spell4_id, target, by \\ @creature_unit, beside \\ []) do
    # (two players only hit each other in a duel)
    duel = if EntityId.player?(by), do: %{duel_opponent: by}, else: %{}
    units = for guid <- [target | beside], do: Map.merge(unit(guid, {2.0, 0.0, 0.0}), duel)
    effect_ids = :counters.new(1, [])

    world = %{
      units_near: fn _position, _radius -> units end,
      unit: fn guid -> Enum.find(units, &(&1.guid == guid)) end,
      random: fn _low, high -> high end,
      effect_id: fn ->
        :counters.add(effect_ids, 1, 1)
        :counters.get(effect_ids, 1)
      end
    }

    caster =
      if(duel == %{},
        do: unit(by, {0.0, 0.0, 0.0}),
        else: Map.put(unit(by, {0.0, 0.0, 0.0}), :duel_opponent, target)
      )

    {state, actions} =
      Caster.cast(Caster.new(), %{spell4_id: spell4_id, target_id: target}, caster, 0, world)

    case List.keyfind(actions, :schedule, 0) do
      {:schedule, delay, id} -> execute(state, id, caster, world, delay, [])
      nil -> nil
    end
  end

  # (a spell it casts on the way is scheduled in the same actions, under an id of its own)
  defp execute(state, id, caster, world, now, all) do
    {state, actions} = Caster.execute(state, id, caster, now, world)
    all = all ++ Enum.map(actions, &{now, &1})

    case Enum.find(actions, &match?({:schedule, _, ^id}, &1)) do
      {:schedule, delay, _} -> execute(state, id, caster, world, now + delay, all)
      nil -> %{caster: state, id: id, now: now, last: actions, all: all}
    end
  end

  defp unit(guid, position) do
    player? = EntityId.player?(guid)

    %{
      guid: guid,
      type: if(player?, do: :player, else: :creature),
      entity_type: if(player?, do: 20, else: 0),
      position: position,
      rotation: {0.0, 0.0, 0.0},
      hit_radius: 1.0,
      faction: if(guid == @creature_unit, do: 171, else: 166),
      level: 50,
      health: 100_000,
      max_health: 100_000,
      shield: 0,
      max_shield: 0,
      # (no deflect)
      properties: %{33 => 0.0, 101 => 0.0},
      alive?: true,
      vitals: %{}
    }
  end

  # When each stun on `guid` lands.
  defp stun_landings(all, guid) do
    Enum.flat_map(all, fn
      {t, {:apply_aura, ^guid, %{cc_state: @stun}}} -> [t]
      {t, {:impact, ms, _, [{:apply_aura, ^guid, %{cc_state: @stun}} | _], _}} -> [t + ms]
      _ -> []
    end)
  end

  defp finishes(actions, id), do: Enum.count(actions, &finish_action?(&1, id))
  defp finish_action?({:to_all, :server_spell_finish, data}, id), do: first_uint32(data) == id
  defp finish_action?(_action, _id), do: false

  defp waits?(action, id), do: match?({:schedule_finish, _, ^id}, action)

  describe "every multiphase cast of the tables that stuns its target" do
    setup do
      {:ok, spells: for({id, states} <- crowd_control_spells(), @stun in states, do: id)}
    end

    test "keeps its Finish while a player is stunned by it", %{spells: spells} do
      ran =
        for id <- spells,
            %{} = r <- [run(id, @player_unit)],
            stun_landings(r.all, @player_unit) != [],
            do: {id, r}

      assert @stun_spore in Enum.map(ran, &elem(&1, 0))

      for {spell, r} <- ran do
        assert finishes(Enum.map(r.all, &elem(&1, 1)), r.id) == 0,
               "#{spell} finished with its last phase"

        assert {:schedule_finish, hold, _} = Enum.find(r.last, &waits?(&1, r.id)),
               "#{spell} neither finished nor waits"

        assert {:cast_settled} in r.last
        # A stun still on its way is waited for; one that has landed is looked at right away.
        assert r.now + hold >= Enum.max(stun_landings(r.all, @player_unit))

        t = r.now + hold

        assert {caster, [{:schedule_finish, again, _}]} =
                 Caster.finish_due(r.caster, r.id, fn [@player_unit] -> {:until, t + 900} end, t)

        assert again >= 900

        assert {caster, [finish]} =
                 Caster.finish_due(caster, r.id, fn [@player_unit] -> :none end, t + again)

        assert finish_action?(finish, r.id)
        refute is_map_key(Caster.finishing(caster), r.id)
        assert {^caster, []} = Caster.finish_due(caster, r.id, fn _ -> :none end, t + again)
      end
    end

    test "finishes with its last phase when it stunned a creature, which has no prompt", %{
      spells: spells
    } do
      ran =
        for id <- spells,
            %{} = r <- [run(id, @creature_target)],
            stun_landings(r.all, @creature_target) != [],
            do: {id, r}

      assert @stun_spore in Enum.map(ran, &elem(&1, 0))

      for {spell, r} <- ran do
        assert finishes(r.last, r.id) == 1, "#{spell} did not finish with its last phase"
        refute Enum.any?(r.last, &waits?(&1, r.id))
        refute is_map_key(Caster.finishing(r.caster), r.id)
      end
    end
  end

  test "a cast that stuns a player and a creature beside them, a pet say, waits for the player alone" do
    ran =
      for id <- all_multiphase_stuns(),
          %{} = r <- [run(id, @player_unit, @creature_unit, [@creature_target])],
          stun_landings(r.all, @player_unit) != [],
          stun_landings(r.all, @creature_target) != [],
          do: {id, r}

    assert ran != [], "no cast stunned both"

    for {spell, r} <- ran do
      assert %{stunned: true, aura_targets: [@player_unit]} = Caster.finishing(r.caster)[r.id],
             "#{spell}"

      # The creature's stun lasts: it holds nothing once the player is free.
      stun = %{cast_key: {@creature_unit, r.id}, cc_state: @stun, expires_at: now() + 60_000}

      zone = %{
        player_info: %{@player_unit => %{auras: %{}}},
        zone_creatures: %Creatures{creatures: %{@creature_target => %{auras: %{1 => stun}}}}
      }

      assert {left, [finish]} = SpellFinish.due(zone, r.caster, @creature_unit, r.id)
      assert finish_action?(finish, r.id)
      refute is_map_key(Caster.finishing(left), r.id)
    end
  end

  test "a player's own multiphase cast waits for the player it stunned, as a creature's does" do
    ran =
      for id <- multiphase_stuns(),
          %{} = r <- [run(id, @player_unit, @player_caster)],
          stun_landings(r.all, @player_unit) != [],
          do: r

    assert ran != []

    for r <- ran do
      assert finishes(r.last, r.id) == 0
      assert Enum.any?(r.last, &waits?(&1, r.id))
      # (a creature's action: only a creature holds its facing for a cast)
      refute {:cast_settled} in r.last
    end
  end

  test "code that does not know `stunned`, after a rollback on a running server, still ends the cast after the stun" do
    %{caster: caster, id: id, now: now} = run(@stun_spore, @player_unit)
    {_, rolled_back} = pop_in(caster.finishing[id][:stunned])
    later = now + 4_000
    left = fn [@player_unit] -> {:until, later} end
    assert {waits, [{:schedule_finish, _, ^id}]} = Caster.finish_due(rolled_back, id, left, now)
    assert {done, [finish]} = Caster.finish_due(waits, id, fn [@player_unit] -> :none end, later)
    assert finish_action?(finish, id)
    assert Caster.finishing(done) == %{}
  end

  test "an interrupt stops the cast under way, not the wait of the one before it" do
    %{caster: waiting, id: id, now: now} = run(@stun_spore, @player_unit)
    by = unit(@creature_unit, {0.0, 0.0, 0.0})
    target = unit(@player_unit, {2.0, 0.0, 0.0})

    world = %{
      units_near: fn _position, _radius -> [target] end,
      unit: fn guid -> if guid == @player_unit, do: target end,
      random: fn _low, high -> high end,
      effect_id: fn -> 1_000 end
    }

    request = %{spell4_id: @stun_spore, target_id: @player_unit}
    {both, _} = Caster.cast(waiting, request, by, now + 60_000, world)
    assert Caster.casting?(both), "the next cast has begun"

    {interrupted, _} = Caster.interrupt(both, 0x06, by, now + 60_100)
    {controlled, _, stopped} = Caster.interrupt_under_way(both, 0x06, @creature_unit)
    assert map_size(stopped) == 1

    for caster <- [interrupted, controlled] do
      refute Caster.casting?(caster)
      assert Map.keys(Caster.finishing(caster)) == [id]

      assert {done, [finish]} =
               Caster.finish_due(caster, id, fn [@player_unit] -> :none end, now + 60_200)

      assert finish_action?(finish, id)
      assert Caster.finishing(done) == %{}
    end
  end

  test "a multiphase cast with any other crowd control finishes with its last phase, as before" do
    ran =
      for {id, states} <- crowd_control_spells(),
          @stun not in states,
          stun_rows(id) == [],
          %{} = r <- [run(id, @player_unit)],
          Enum.any?(r.all, &match?({_, {:apply_aura, @player_unit, %{cc_state: _}}}, &1)),
          do: {id, r}

    assert ran != []

    for {spell, r} <- ran,
        do: assert(finishes(r.last, r.id) == 1, "#{spell} did not finish with its last phase")
  end

  test "only the stun of the cast is waited for: not its other auras, nor another cast's stun" do
    %{caster: caster, id: id} = run(@stun_spore, @player_unit)
    later = System.monotonic_time(:millisecond) + 60_000

    state = fn auras ->
      auras =
        for {{cast_id, cc}, i} <- Enum.with_index(auras),
            into: %{},
            do: {i, %{cast_key: {@creature_unit, cast_id}, cc_state: cc, expires_at: later}}

      %{player_info: %{@player_unit => %{auras: auras}}}
    end

    others = [{id, nil}, {id, @knockdown}, {id + 1, @stun}]

    assert {_, [wait]} =
             SpellFinish.due(state.([{id, @stun} | others]), caster, @creature_unit, id)

    assert waits?(wait, id)
    assert {_, [finish]} = SpellFinish.due(state.(others), caster, @creature_unit, id)
    assert finish_action?(finish, id)
  end

  describe "SpellFinish.leave/3, for a creature due to leave" do
    # A multiphase cast that stunned `players`, looked at once while they all were; `held` are its stuns that last.
    defp leaving(players, held) do
      later = System.monotonic_time(:millisecond) + 60_000
      id = 7
      stun = %{cast_key: {@creature_unit, id}, cc_state: @stun, expires_at: later}
      # (an aura of the same cast that is no stun, and another cast's stun: neither counts)
      others = %{2 => %{stun | cc_state: nil}, 3 => %{stun | cast_key: {@creature_unit, id + 1}}}

      zone = fn stunned ->
        info =
          for p <- players,
              do: {p, %{auras: if(p in stunned, do: Map.put(others, 1, stun), else: others)}}

        %{
          player_info: Map.new(info),
          zone_creatures: %Creatures{creatures: %{@creature_unit => %{}}}
        }
      end

      entry = %{
        due: false,
        held: false,
        children: 0,
        parent: nil,
        stunned: true,
        aura_targets: players
      }

      {caster, [_wait]} =
        SpellFinish.due(
          zone.(players),
          %{Caster.new() | finishing: %{id => entry}},
          @creature_unit,
          id
        )

      {caster, SpellFinish.leave(zone.(held), caster, @creature_unit), id}
    end

    test "one, some or all of its players stunned keep the cast; none ends it, and nothing of it is left" do
      players = for i <- 1..20, do: EntityId.player(7_800 + i)

      for of <- [Enum.take(players, 1), players],
          held <- Enum.uniq([Enum.take(of, 1), Enum.take(of, -3), of]) do
        {caster, left, _id} = leaving(of, held)
        assert left == {caster, []}, "#{length(held)} of #{length(of)} still stunned"
      end

      for of <- [Enum.take(players, 1), players] do
        {_caster, {left, [finish]}, id} = leaving(of, [])
        assert finish_action?(finish, id)
        assert Caster.finishing(left) == %{}
      end
    end

    test "a caster with no cast waiting is left as it is" do
      caster = Caster.new()
      assert SpellFinish.leave(%{player_info: %{}}, caster, @creature_unit) == {caster, []}
    end

    test "a cast that waits for a player's stun and one that only a creature's aura holds are told apart" do
      # The first is the multiphase cast's, the second a Land Mine's kind (`SpellFinishLeaveTest`).
      later = System.monotonic_time(:millisecond) + 60_000
      stun = &%{cast_key: {@creature_unit, &1}, cc_state: @stun, expires_at: later}

      zone = %{
        player_info: %{@player_unit => %{auras: %{1 => stun.(7)}}},
        zone_creatures: %Creatures{
          creatures: %{@creature_unit => %{}, @creature_target => %{auras: %{1 => stun.(8)}}}
        }
      }

      entry = %{due: false, held: false, children: 0, parent: nil}

      caster = %{
        Caster.new()
        | finishing: %{
            7 => Map.merge(entry, %{stunned: true, aura_targets: [@player_unit]}),
            8 => Map.put(entry, :aura_targets, [@creature_target])
          }
      }

      {caster, _} = SpellFinish.due(zone, caster, @creature_unit, 7)
      {caster, _} = SpellFinish.due(zone, caster, @creature_unit, 8)
      assert {left, [finish]} = SpellFinish.leave(zone, caster, @creature_unit)
      assert finish_action?(finish, 8)
      assert Map.keys(Caster.finishing(left)) == [7]
    end
  end
end
