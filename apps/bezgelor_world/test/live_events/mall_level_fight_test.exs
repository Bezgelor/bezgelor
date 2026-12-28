defmodule BezgelorWorld.LiveEvents.MallHyperMeasureTest.Steps do
  @moduledoc false
  # Succeeds a step the test names, as the Ferris Wheel station's own test does: the station's 20
  # captures carry a 4 s cooldown each and are played in `winterfest_ferris_wheel_station_test.exs`.
  use BezgelorWorld.Script

  @impl true
  def on_signal(:succeed, {event, objective}, _ctx),
    do: [{:public_event, :succeed, event, objective}]

  def on_signal(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.LiveEvents.MallHyperMeasureTest do
  @moduledoc """
  The SuperMall's run played from the greeter to the exit in a real zone instance, by one player on
  their own: the greeting at the greeter's marker, the two finished stations in the order the run
  drew them (the Bargain Basement, forty Golden Plushies collected one by one; the Ferris Wheel
  Heights, the gather at its marker), the Main Event (gather in the showroom, the four
  Proto-Turrets, the two Hyper-Bots, the Proto-Probe) and leaving. The run pays 45 ColdCash once,
  when the Main Event is won (25 and 10 for each station), and a second run in the same zone
  instance, with the turrets killed in the first, pays again and can be finished.

  Nothing in a run is done by a script operation instead of play: every unit is used or killed as a
  player does (`Instance.activate_unit/4`, `Instance.damage_creature/4`) and every gather is a move.
  What the test does not play is the bobbleheads, the four minutes (a run in time and without the
  optional objectives is what is finished here) and the Ferris Wheel's twenty captures: the station's
  gather is a walk to its marker, and its capture step is named to the zone like the steps of the
  station's own test, which plays the captures and the nests.
  """
  use BezgelorWorld.ScriptCase, async: false

  @moduletag timeout: 600_000
  alias BezgelorWorld.EncounterSim.Kit

  import BezgelorWorld.ShiphandHelpers, only: [move: 3]

  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Zone.Instance

  @mall 3094
  @event 679
  @cold_cash 9

  @greeter 4388
  @greeter_marker 49_197
  @entry 47_085
  @showroom 49_113
  @ferris_gather 4567
  @ferris_marker 49_035
  @ferris_captures 4566
  @bargain_gather 4609
  @bargain_marker 49_199
  @plushies 4485
  @plushie 68_341
  @showroom_gather 4578
  @main 4577
  @turret 72_396
  @bots [68_469, 68_472]
  @probe 68_468

  # The matrix's gear: the quest kit, and a shield of the player's level (quest tier; the real 50's is
  # 52810). LV_SHIELD=0 runs the same cells without one (the player who owns none).
  @shield_items %{10 => 51_668, 15 => 12_691, 25 => 12_681, 35 => 12_703, 50 => 52_810}

  defp matrix_gear(class, level) do
    gear = Kit.gear(class, level, :quest)

    if System.get_env("LV_SHIELD") == "0",
      do: gear,
      else: gear ++ [%{item_id: @shield_items[level], slot: 15}]
  end

  defp zone do
    start_zone(
      world_id: @mall,
      instance_id: 4_302,
      scripts: [
        {:map, [@mall], BezgelorWorld.Scripts.ProtostarWinterfestMapScript, nil},
        {:map, [@mall], BezgelorWorld.Scripts.Winterfest.FerrisWheel, nil},
        {:map, [@mall], BezgelorWorld.LiveEvents.MallHyperMeasureTest.Steps, nil}
      ],
      instance: %{kind: :expedition, difficulty: 0, defeated: []}
    )
  end

  defp wl(id) do
    {:ok, w} = BezgelorData.get_world_location(id)
    {w.position0 / 1, w.position1 / 1, w.position2 / 1}
  end

  defp running(zone) do
    zone
    |> activity(:public_events)
    |> Map.get(:running)
    |> Enum.find(&(&1.id == @event))
  end

  defp objective(zone, id) do
    case running(zone) do
      nil -> nil
      e -> Enum.find(e.objective_states, &(&1.id == id))
    end
  end

  defp status(zone, id), do: (objective(zone, id) || %{})[:status]

  defp cold_cash(id), do: get_in(MemoryStore.dump(id), [:currency, @cold_cash]) || 0

  # Wait for an objective to be in `status`, with what the run looked like when it was not.
  defp await_status(zone, id, status, ms \\ 8_000) do
    eventually(fn -> status(zone, id) == status end, ms) ||
      flunk(
        "objective #{id} is #{inspect(status(zone, id))}, not #{status}: #{inspect(running(zone))}"
      )
  end

  # The living units of a creature in the zone, with where they stand.
  defp alive(zone, creature) do
    zone
    |> creatures_of(creature, {0.0, 0.0, 0.0}, 100_000.0)
    |> Enum.filter(&(&1.ai.state != :dead and (&1.entity.health || 0) > 0))
  end

  # A player's kill: the damage of a player, with credit.
  defp kill(zone, player, unit), do: damage(zone, unit.entity.guid, player, 100_000_000)

  # Plays the Main Event's units as a player meets them: the turrets stand, the bots come when the
  # turrets are down, the probe when the bots are.
  defp clear_stage(zone, player, creatures, stage, count) do
    units =
      eventually(
        fn ->
          found = Enum.flat_map(creatures, &alive(zone, &1))
          length(found) >= count and found
        end,
        8_000
      ) ||
        flunk(
          "stage #{stage}: #{count} of #{inspect(creatures)} never stood: #{inspect(running(zone))}"
        )

    # Only the stage's own count of units is killed: a unit beyond it would be a second copy.
    assert length(units) == count,
           "stage #{stage}: #{length(units)} units stand, the stage counts #{count}"

    for unit <- units, do: kill(zone, player, unit)

    # (the last stage ends the run, which is then no longer a running one: its caller looks at that)
    if stage != 5062, do: await_status(zone, stage, :succeeded)
  end

  # The run from the entry to the Main Event's last kill, as one player plays it.
  defp play_run(zone, player, others \\ []) do
    play_until_showroom(zone, player, others)
    play_main_event(zone, player, others)
  end

  # A gather counts the members standing in its area: all of the group go to the marker.
  defp gather(zone, players, position), do: for(p <- players, do: move(zone, p, position))

  # The greeting and the stations in their drawn order, then up to the showroom's gather (not yet done).
  defp play_until_showroom(zone, player, others \\ []) do
    move(zone, player, wl(@entry))
    await_status(zone, @greeter, :active)

    # The greeting: the greeter's marker.
    gather(zone, [player | others], wl(@greeter_marker))
    await_status(zone, @greeter, :succeeded)

    # The stations, each when the run comes to it: the drawn order is the run's sequence.
    stations =
      for [first | _] <- drawn_sequence(zone),
          first in [@bargain_gather, @ferris_gather],
          do: first

    assert Enum.sort(stations) == [@ferris_gather, @bargain_gather], "drawn: #{inspect(stations)}"

    for station <- stations do
      case station do
        @bargain_gather -> play_bargain(zone, player, others)
        @ferris_gather -> play_ferris(zone, player, others)
      end
    end

    await_status(zone, @showroom_gather, :active)
  end

  defp drawn_sequence(zone), do: running(zone).run.sequence

  # The Bargain Basement: the gather in front of the store, then forty plushies, each used where
  # it stands. A plushie shies away from a shopper, so the player goes to each one in turn.
  defp play_bargain(zone, player, others) do
    await_status(zone, @bargain_gather, :active)
    gather(zone, [player | others], wl(@bargain_marker))
    await_status(zone, @bargain_gather, :succeeded)
    await_status(zone, @plushies, :active)

    plushies = alive(zone, @plushie)
    assert length(plushies) >= 40, "only #{length(plushies)} Golden Plushies stand in the store"

    for unit <- Enum.take(plushies, 40) do
      move(zone, player, unit.entity.position)
      Instance.activate_unit(zone, player, unit.entity.guid, :plain)
    end

    await_status(zone, @plushies, :succeeded, 15_000)

    assert status(zone, 4608) == :succeeded,
           "the four minutes were not met: #{inspect(running(zone))}"
  end

  # The Ferris Wheel Heights: the gather at its marker opens the station's objectives; the capture
  # step is named to the zone (see the module's note).
  defp play_ferris(zone, player, others) do
    await_status(zone, @ferris_gather, :active)
    gather(zone, [player | others], wl(@ferris_marker))
    await_status(zone, @ferris_gather, :succeeded)
    await_status(zone, @ferris_captures, :active)

    assert :ok = trigger(zone, "Steps", :on_signal, [:succeed, {@event, @ferris_captures}])
    await_status(zone, @ferris_captures, :succeeded)
  end

  # The showroom's gather, then the stages one after the other, to the probe's death.
  defp play_main_event(zone, player, others \\ []) do
    gather(zone, [player | others], wl(@showroom))
    await_status(zone, @showroom_gather, :succeeded)
    await_status(zone, @main, :active)

    clear_stage(zone, player, [@turret], 5060, 4)
    clear_stage(zone, player, @bots, 5061, 2)
    clear_stage(zone, player, [@probe], 5062, 1)

    assert eventually(fn -> running(zone) == nil end, 8_000) ||
             flunk("the Main Event's last kill did not end the run: #{inspect(running(zone))}")
  end

  # Another player of the test, with a store of their own.
  defp another_player(zone, n) do
    id = 975_900_000 + n * 1_000_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    {id, enter(zone, connection(), id: id, position: wl(@entry), character: [level: 20])}
  end

  # One of several players leaves: the run goes on for the rest.
  defp leave_only(zone, player) do
    assert {:ok, _entity, _spell_state} = Instance.transfer_out(zone, player)
    _ = Instance.info(zone)
    assert running(zone) != nil, "the run ended with one player still in the mall"
  end

  defp leave(zone, player) do
    assert {:ok, _entity, _spell_state} = Instance.transfer_out(zone, player)
    _ = Instance.info(zone)

    assert eventually(fn -> running(zone) == nil end, 5_000) ||
             flunk("the run outlived its player")
  end

  # The mall is off unless a test opens it, and this test plays a run drawn from the Bargain Basement
  # and the Ferris Wheel Heights alone (the two stations `play_until_showroom/3` knows).
  setup do
    BezgelorWorld.SuperMallOpen.open()
    original = BezgelorWorld.OpenStation.only([@bargain_gather, @ferris_gather])
    on_exit(fn -> BezgelorWorld.OpenStation.restore(original) end)
    :ok
  end

  setup do
    id = 975_900_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    {:ok, id: id}
  end

  defp snapshot(zone, player, ids \\ @bots) do
    {:ok, e} = Instance.get_entity(zone, player)
    bots = for b <- ids, u <- alive(zone, b), do: {b, u}
    {e, bots}
  end

  defp fight(zone, player, class, kit, t0, last_hp, tick, log, ids \\ @bots, limit \\ 150_000) do
    {e, bots} = snapshot(zone, player, ids)
    now = System.monotonic_time(:millisecond) - t0

    cond do
      (e.health || 0) <= 0 ->
        {:died, now, log}

      bots == [] ->
        {:won, now, log}

      now > limit ->
        {:timeout, now, log}

      true ->
        {_b, target} = Enum.min_by(bots, fn {_b, u} -> u.entity.health end)
        tpos = target.entity.position

        if class in [1, 5] do
          {x, y, z} = tpos
          move(zone, player, {x - 2.0, y, z})
        end

        ready = ready_ability(kit)
        base = Enum.at(ready, rem(tick, length(ready)))
        {:ok, %{position: from}} = Instance.get_entity(zone, player)

        # A ranged class comes back into the range of the ability it presses when its own leaps or a
        # fight took it out of it (the Warrior and the Stalker walk up to the unit above).
        from = if class in [1, 5], do: from, else: approach(zone, player, kit, base, from, tpos)
        yaw = BezgelorCore.Telegraph.angle_to(from, tpos)
        Instance.player_moved(zone, player, from, {yaw, 0.0, 0.0})
        Instance.set_target(zone, player, target.entity.guid)

        Instance.cast_spell(zone, player, %{
          spell4_base_id: base,
          target_id: target.entity.guid,
          client_cast_id: tick + 1
        })

        Process.sleep(400)
        drain_cast_packets()

        # Diagnostics: the target, its distance from the player, the units' health and distances, and
        # the presses this tick the server refused (CastResult codes).
        if System.get_env("LV_TRACE") == "1" and rem(tick, 10) == 0 do
          dist = fn {ax, ay, az}, {bx, by, bz} ->
            :math.sqrt((ax - bx) ** 2 + (ay - by) ** 2 + (az - bz) ** 2)
          end

          IO.puts(
            "TURRET tick=#{tick} base=#{base} target=#{target.entity.guid} dist=#{round(dist.(from, tpos))} target_hp=#{target.entity.health} " <>
              "units=#{inspect(for {_b, u} <- bots, do: {u.entity.guid, u.entity.health, round(dist.(from, u.entity.position))})} " <>
              "refused=#{inspect(Enum.map(Process.get(:rejected, []), &elem(&1, 1)))}"
          )
        end

        log =
          if rem(tick, 5) == 0 do
            [
              {now, e.health,
               Enum.map(bots, fn {b, u} -> {b, u.entity.health, u.entity.max_health} end)}
              | log
            ]
          else
            log
          end

        fight(zone, player, class, kit, t0, last_hp, tick + 1, log, ids, limit)
    end
  end

  # Walks to half the ability's range from the target when it is farther than four fifths of it (the
  # ability's own `max_range`, 5 m when it has none); returns where the player stands.
  defp approach(zone, player, kit, base, from, tpos) do
    range =
      case BezgelorData.Store.get(:spells, kit.spell4[base]) do
        {:ok, %{max_range: r}} when is_number(r) and r > 0 -> r / 1
        _ -> 5.0
      end

    {fx, fy, fz} = from
    {tx, ty, tz} = tpos
    dist = :math.sqrt((fx - tx) ** 2 + (fy - ty) ** 2 + (fz - tz) ** 2)

    if dist > range * 0.8 do
      f = range * 0.5 / dist
      to = {tx + (fx - tx) * f, ty + (fy - ty) * f, tz + (fz - tz) * f}
      move(zone, player, to)
      to
    else
      from
    end
  end

  # What the packets of the fight say, tallied per stage in the process dictionary: the player's
  # own casts that started (ServerSpellStart of the player) and the damage they did, the casts the
  # server refused (ServerSpellCastResult, with its CastResult code), and the damage the player took
  # from the units' casts, split by whether the cast drew a telegraph (a circle the player can leave
  # while it is cast) or not. Damage is what a ServerSpellGo carries; a damage over time that
  # arrives in later packets is not in it.
  alias BezgelorWorld.Test.SpellPacketDecode, as: Decode

  defp tally(key, n), do: Process.put(key, Process.get(key, 0) + n)

  defp drain_cast_packets do
    receive do
      {:sent, :server_spell_start, data, _} ->
        s = Decode.start(data)

        Process.put(
          :lv_starts,
          Map.put(
            Process.get(:lv_starts, %{}),
            s.server_unique_id,
            {s.spell4_id, s.caster_id, s.telegraphs != []}
          )
        )

        if s.caster_id == Process.get(:lv_player) do
          tally(:casts_go, 1)

          Process.put(
            :lv_pressed,
            Map.update(Process.get(:lv_pressed, %{}), s.spell4_id, 1, &(&1 + 1))
          )
        end

        drain_cast_packets()

      {:sent, :server_spell_go, data, _} ->
        g = Decode.go(data)
        me = Process.get(:lv_player)

        case Map.get(Process.get(:lv_starts, %{}), g.server_unique_id) do
          {_spell4, ^me, _} ->
            dealt =
              for t <- g.targets,
                  t.unit_id != me,
                  e <- t.effects,
                  e.damage != nil,
                  do: e.damage.adjusted

            tally(:lv_dealt, Enum.sum(dealt))

          {spell4, _caster, tele?} ->
            taken =
              for t <- g.targets,
                  t.unit_id == me,
                  e <- t.effects,
                  e.damage != nil,
                  do: e.damage.adjusted

            key = if tele?, do: :lv_taken_circle, else: :lv_taken_plain
            tally(key, Enum.sum(taken))

            if taken != [] do
              Process.put(
                :lv_hurt_by,
                Map.update(
                  Process.get(:lv_hurt_by, %{}),
                  {spell4, tele?},
                  Enum.sum(taken),
                  &(&1 + Enum.sum(taken))
                )
              )
            end

          nil ->
            :ok
        end

        drain_cast_packets()

      {:sent, :server_spell_cast_result, data, _} ->
        r = BezgelorProtocol.PacketReader.new(data)
        {:ok, _, r} = BezgelorProtocol.PacketReader.read_uint32(r)
        {:ok, spell4, r} = BezgelorProtocol.PacketReader.read_bits(r, 18)
        {:ok, code, _} = BezgelorProtocol.PacketReader.read_bits(r, 9)
        counts = Process.get(:casts_result, %{})
        Process.put(:casts_result, Map.update(counts, code, 1, &(&1 + 1)))
        Process.put(:rejected, [{spell4, code} | Process.get(:rejected, [])])
        drain_cast_packets()

      {:sent, _, _, _} ->
        drain_cast_packets()
    after
      0 -> :ok
    end
  end

  defp reset_tally do
    for k <- [:casts_go, :lv_dealt, :lv_taken_circle, :lv_taken_plain], do: Process.put(k, 0)
    for k <- [:casts_result, :lv_pressed, :lv_hurt_by], do: Process.put(k, %{})
  end

  # A press a player would not make: an ability the server refused for its cooldown (15), caster
  # prerequisite (151) or charges (182) is not pressed again for `@refuse_ms` (a cooldown bar's
  # pause); the rotation presses the next ready ability instead. A press during a cast (13) waits
  # the cast out.
  @refused [15, 151, 182]
  @refuse_ms 1_500
  defp ready_ability(kit) do
    spell4_to_base = Map.new(kit.spell4, fn {b, s} -> {s, b} end)
    now = System.monotonic_time(:millisecond)

    for {s4, code} <- Process.get(:rejected, []),
        code in @refused,
        b = spell4_to_base[s4],
        b != nil do
      Process.put(:blocked, Map.put(Process.get(:blocked, %{}), b, now + @refuse_ms))
    end

    Process.put(:rejected, [])
    abilities = if kit.damage == [], do: kit.all, else: kit.damage
    blocked = Process.get(:blocked, %{})
    # (the pause is off: the rotation presses in turn, as before the refusal rule)
    ready =
      if System.get_env("LV_PAUSE") == "1",
        do: Enum.reject(abilities, &(Map.get(blocked, &1, 0) > now)),
        else: abilities

    if ready == [], do: abilities, else: ready
  end

  for {class, tier} <- [{1, :quest}, {7, :quest}, {1, :dungeon}] do
    @class class
    @tier tier
    @tag skip: "not part of the level matrix"
    test "measure: level 50 class #{class} #{tier} gear alone against both Hyper-Bots", %{id: id} do
      zone = zone()
      gear = Kit.gear(@class, 50, @tier)
      kit = Kit.abilities(@class, 50)

      player =
        enter(zone, connection(),
          id: id,
          position: wl(@entry),
          health: 1,
          character: [level: 50, class: @class, equipped: gear]
        )

      {e0, _} = snapshot(zone, player)

      IO.puts(
        "MEASURE class=#{@class} tier=#{@tier} gear_items=#{length(gear)} player_health=#{e0.health}/#{e0.max_health}"
      )

      play_until_showroom(zone, player)
      gather(zone, [player], wl(@showroom))
      await_status(zone, @showroom_gather, :succeeded)
      await_status(zone, @main, :active)

      turrets = Enum.flat_map([@turret], &alive(zone, &1))
      for u <- turrets, do: kill(zone, player, u)
      await_status(zone, 5060, :succeeded)

      bots =
        eventually(
          fn ->
            found = Enum.flat_map(@bots, &alive(zone, &1))
            length(found) == 2 and found
          end,
          8_000
        )

      IO.puts(
        "MEASURE bots=" <>
          inspect(
            for u <- bots,
                do: {u.entity.creature_id, u.entity.health, u.entity.max_health, u.entity.level}
          )
      )

      {e1, _} = snapshot(zone, player)
      IO.puts("MEASURE before the fight player_health=#{e1.health}/#{e1.max_health}")

      {outcome, ms, log} =
        fight(zone, player, @class, kit, System.monotonic_time(:millisecond), nil, 0, [])

      {e2, bots2} = snapshot(zone, player)

      IO.puts(
        "MEASURE RESULT class=#{@class} tier=#{@tier} outcome=#{outcome} after_ms=#{ms} player_health_end=#{e2.health}/#{e2.max_health} bots_left=#{inspect(for {b, u} <- bots2, do: {b, u.entity.health})}"
      )

      for {t, hp, bs} <- Enum.reverse(log),
          do: IO.puts("MEASURE t=#{t} player=#{hp} bots=#{inspect(bs)}")
    end
  end

  @tag skip: "not part of the level matrix"
  test "measure: the attack each Hyper-Bot swings" do
    alias BezgelorWorld.Zone.CreatureCombat
    alias BezgelorData.Store

    for {creature, display} <- [{68_469, 23_475}, {68_472, 23_476}] do
      attacks = CreatureCombat.auto_attacks(creature, display)

      IO.puts(
        "MEASURE attack creature=#{creature} display=#{display} auto_attacks=#{inspect(attacks)}"
      )

      for spell <- attacks do
        seq = Store.spell_sequence(spell, display)
        IO.puts("MEASURE   spell=#{spell} sequence=#{inspect(seq)}")
      end
    end
  end

  for {class, level} <- [
        {2, 10},
        {3, 10},
        {5, 10},
        {2, 50},
        {3, 50},
        {5, 50},
        {1, 50},
        {7, 50},
        {4, 50},
        {1, 10},
        {7, 10},
        {4, 10},
        {1, 15},
        {7, 15},
        {4, 15},
        {1, 25},
        {7, 25},
        {4, 25},
        {1, 35},
        {7, 35},
        {4, 35}
      ] do
    @lclass class
    @level level
    # A measurement: runs only with LV_RUN=1, for the levels in LV_LEVELS (all when unset).
    @tag skip:
           System.get_env("LV_RUN") != "1" or
             not (System.get_env("LV_LEVELS") in [nil, ""] or
                    Integer.to_string(level) in String.split(
                      System.get_env("LV_LEVELS") || "",
                      ","
                    )) or
             not (System.get_env("LV_CLASSES") in [nil, ""] or
                    Integer.to_string(class) in String.split(
                      System.get_env("LV_CLASSES") || "",
                      ","
                    ))
    test "levels: level #{level} class #{class} quest gear alone through the Main Event", %{
      id: id
    } do
      variant = :b
      zone = zone()
      gear = matrix_gear(@lclass, @level)
      kit = Kit.abilities(@lclass, @level)

      player =
        enter(zone, connection(),
          id: id,
          position: wl(@entry),
          health: 1,
          character: [level: @level, class: @lclass, equipped: gear]
        )

      {e0, _} = snapshot(zone, player)

      IO.puts(
        "LEVELS v=#{variant} class=#{@lclass} level=#{@level} gear_items=#{length(gear)} health=#{e0.health}/#{e0.max_health} combat_level=#{inspect(Map.get(e0, :combat_level))}"
      )

      play_until_showroom(zone, player)
      gather(zone, [player], wl(@showroom))
      await_status(zone, @showroom_gather, :succeeded)
      await_status(zone, @main, :active)
      Process.put(:lv_player, player)
      Process.delete(:lv_starts)
      reset_tally()

      stages = [{5060, [@turret], 4}, {5061, @bots, 2}, {5062, [@probe], 1}]

      Enum.reduce_while(stages, :ok, fn {stage, ids, count}, _ ->
        found =
          eventually(
            fn ->
              units = Enum.flat_map(ids, &alive(zone, &1))
              length(units) >= count and units
            end,
            8_000
          )

        {out, ms, _log} =
          fight(
            zone,
            player,
            @lclass,
            kit,
            System.monotonic_time(:millisecond),
            nil,
            0,
            [],
            ids,
            if(stage == 5060, do: 300_000, else: 90_000)
          )

        {e, left} = snapshot(zone, player, ids)

        casts = Process.get(:casts_go, 0)
        dealt = Process.get(:lv_dealt, 0)

        IO.puts(
          "CASTS class=#{@lclass} level=#{@level} stage=#{stage} own_casts=#{casts} dealt=#{Process.get(:lv_dealt, 0)} " <>
            "refused=#{inspect(Process.get(:casts_result, %{}), charlists: :as_lists)} " <>
            "pressed=#{inspect(Process.get(:lv_pressed, %{}), charlists: :as_lists)} " <>
            "taken_circle=#{Process.get(:lv_taken_circle, 0)} taken_untelegraphed=#{Process.get(:lv_taken_plain, 0)} " <>
            "hurt_by=#{inspect(Process.get(:lv_hurt_by, %{}), charlists: :as_lists)}"
        )

        reset_tally()

        # The stage's target hit points at its start (max health of the units standing), and the
        # damage per second the player's kills of them took (targets / time to kill).
        targets_max = Enum.sum(for u <- found || [], do: u.entity.max_health || 0)
        dps = if ms > 0, do: round(targets_max * 1000 / ms), else: 0

        IO.puts(
          "LEVELS RESULT v=#{variant} class=#{@lclass} level=#{@level} stage=#{stage} outcome=#{out} after_ms=#{ms} health_end=#{e.health}/#{e.max_health} max_health=#{e.max_health} targets_max=#{targets_max} dps_on_targets=#{dps} left=#{inspect(for {_, u} <- left, do: u.entity.health)}"
        )

        # A kit that presses nothing, or whose presses do no damage, measures nothing.
        assert casts > 0,
               "class #{@lclass} level #{@level} stage #{stage}: no cast of the kit started"

        assert dealt > 0,
               "class #{@lclass} level #{@level} stage #{stage}: the kit's casts dealt no damage"

        # the turret stage only costs time (the turrets never hurt the player), so a slow
        # player's turrets are finished by the harness and the later stages are still fought
        slow_turrets = out == :timeout and stage == 5060

        if slow_turrets do
          for {_, u} <- left, do: kill(zone, player, u)
          Process.sleep(1_500)
        end

        if out == :won or slow_turrets, do: {:cont, :ok}, else: {:halt, out}
      end)
    end
  end

  @tag skip: System.get_env("LV_RUN") != "1"
  test "side: kill experience and the entry state of a level 10 player in the mall", %{id: id} do
    alias BezgelorWorld.KillExperience

    for level <- [10, 15, 25, 35], cid <- [72_396, 68_469, 68_472, 68_468] do
      same = KillExperience.for_kill(cid, level, level)
      boosted = KillExperience.for_kill(cid, 50, level)
      at50 = KillExperience.for_kill(cid, 50, 50)

      IO.puts(
        "SIDE xp player=#{level} unit=#{cid} real_level_kill(50)=#{boosted} same_level_kill=#{same} level50_player=#{at50}"
      )
    end

    zone = zone()
    gear = Kit.gear(1, 10, :quest)

    player =
      enter(zone, connection(),
        id: id,
        position: wl(@entry),
        health: 1,
        character: [level: 10, class: 1, equipped: gear]
      )

    {e0, _} = snapshot(zone, player)

    own =
      BezgelorWorld.Spell.PlayerProperties.for_character(
        %{level: 10, class: 1, equipped: gear},
        gear,
        10
      )
      |> BezgelorWorld.Spell.PlayerProperties.max_health()

    IO.puts(
      "SIDE entry max_health=#{e0.max_health} level10_own_max_health=#{own} combat_level=#{inspect(Map.get(e0, :combat_level))} level=#{inspect(e0.level)}"
    )
  end
end
