defmodule BezgelorWorld.Zone.WaterspoutLaunchZoneTest do
  @moduledoc """
  A player on foot who crosses the Big Waterspout 34306 (Celestion, Godsbreath Terrace) is launched:
  the spout's launch spell 82854 (an existing pad jump) is cast on the rider, its self-target kind 11
  row lifts the rider, and the launch is the activation of the spout for the quest log, so Surf's Way
  Up 7028's step 13659 ("Use the Big Waterspout to get to the floating islands") is credited. Behaviour
  in a real zone instance (GitHub #951).

  The test waits for events, not for quiet: a player's movement interrupts a pending cast, so a second
  crossing is only sent once the first cast has been seen, and the launch row is awaited by its message.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.{MemoryStore, QuestLog}
  alias BezgelorWorld.Spell.{Caster, SupportEffects}
  alias BezgelorWorld.Zone.Instance

  @quest 7028
  @launch 82_854
  @spout 34_306
  @before {2476.0, -798.6892, -3243.636}
  @after_spout {2494.0, -798.6892, -3243.636}
  # 0.8 m from the spawn point: inside the 5 m circle, and not crossed by anyone walking.
  @inside {2485.5, -798.6892, -3243.0}
  @facing {0.0, 0.0, 0.0}
  @wait 10_000

  test "an on-foot player who crosses the Big Waterspout is launched, and the step is credited once" do
    id = character()
    save_step(id)
    {zone, guid, via} = arrive(id, @before)
    trace_spells(via)

    Instance.player_moved(zone, guid, @after_spout, @facing)
    assert await_cast(via, 1) == 1
    assert eventually(fn -> step_count(id) == 1 end, 3_000)

    # A crossing while the spout's pad is on cooldown casts nothing and counts nothing. The cooldown is
    # set here, not waited out, so the check does not depend on the wall clock. (The move also
    # interrupts the first jump, if it has not landed yet, so only the next launch's row is awaited.)
    cooldown_on(via, guid, 60_000)
    Instance.player_moved(zone, guid, @before, @facing)
    assert casts_since_last(via) == []
    assert step_count(id) == 1

    # Once the cooldown has ended, the rider is launched again; the step stays at one.
    cooldown_on(via, guid, 0)
    Instance.player_moved(zone, guid, @after_spout, @facing)
    assert await_cast(via, 1) == 1
    assert {guid, @launch} in await_lift(guid)
    assert step_count(id) == 1
  end

  test "a player without Surf's Way Up is launched and gets no quest change" do
    id = character()
    {zone, guid, via} = arrive(id, @before)
    trace_spells(via)

    Instance.player_moved(zone, guid, @after_spout, @facing)
    assert await_cast(via, 1) == 1
    launched = await_lift(guid)
    assert {guid, @launch} in launched
    assert Map.get(MemoryStore.dump(id), :quests, %{})[@quest] == nil
  end

  test "a second player inside the circle is neither lifted nor credited by the rider's launch" do
    rider_id = character()
    other_id = character()
    save_step(rider_id)
    save_step(other_id)

    {zone, guid, via} = arrive(rider_id, @before)
    enter(zone, connection(), id: other_id, position: @inside, character: [level: 12], health: 10_000)
    trace_spells(via)

    Instance.player_moved(zone, guid, @after_spout, @facing)
    assert await_cast(via, 1) == 1
    launched = await_lift(guid)

    assert {guid, @launch} in launched
    assert Enum.all?(launched ++ lifts(3_000), fn {unit, _spell} -> unit == guid end)
    assert eventually(fn -> step_count(rider_id) == 1 end, 3_000)
    assert step_count(other_id) == 0
  end

  # -- helpers ----------------------------------------------------------------------

  defp character do
    id = 73_000 + System.unique_integer([:positive])
    on_exit(fn -> MemoryStore.reset(id) end)
    id
  end

  defp save_step(id) do
    MemoryStore.save_quest(id, %{
      id: @quest,
      state: QuestLog.state(:accepted),
      flags: 0,
      objectives: [0, 0, 0, 0, 0],
      checklist: %{},
      reset: nil
    })
  end

  # A zone with the Celestion spouts, and the player on foot at `position`. The spout's pad must be
  # indexed before the player moves.
  defp arrive(id, position, opts \\ []) do
    zone = start_zone(world_id: 51, instance_id: 900_000 + System.unique_integer([:positive]))
    guid =
      enter(zone, connection(),
        id: id,
        position: position,
        character: [level: 12],
        health: 10_000,
        luck: false
      )
    via = Instance.via_tuple(elem(zone, 0), elem(zone, 1))

    # With the switch off the spout's record is not indexed at all.
    if Keyword.get(opts, :pad, true) do
      assert eventually(
               fn -> Enum.any?(:sys.get_state(via).speed_pads, &(&1.creature_id == @spout)) end,
               @wait
             )
    end

    {zone, guid, via}
  end

  # Watch the zone's calls of `Caster.cast/5` (the pad's spell) and of
  # `SupportEffects.apply/9` (the rows each cast lists).
  defp trace_spells(via) do
    # A trace pattern on a module not yet loaded matches nothing (the code is loaded on its first call).
    # In a fresh VM the first test to run would then see no SupportEffects.apply rows at all.
    {:module, _} = Code.ensure_loaded(Caster)
    {:module, _} = Code.ensure_loaded(SupportEffects)
    pid = GenServer.whereis(via)
    # Keep the spell id without copying the zone's world into the trace.
    casts = [{[:_, %{spell4_id: :"$1"}, :_, :_, :_], [], [{:message, :"$1"}]}]
    :erlang.trace_pattern({Caster, :cast, 5}, casts, [])
    :erlang.trace_pattern({SupportEffects, :apply, 9}, [{:_, [], [{:return_trace}]}], [])
    :erlang.trace(pid, true, [:call, :arity])

    on_exit(fn ->
      :erlang.trace_pattern({Caster, :cast, 5}, false, [])
      :erlang.trace_pattern({SupportEffects, :apply, 9}, false, [])
    end)

    :ok
  end

  # Waits until the zone has run a cast of the launch spell `n` times.
  defp await_cast(via, n) do
    eventually(
      fn ->
        _ = :sys.get_state(via)
        count = Enum.count(casts_since_last(via), &(&1 == @launch))
        if count >= n, do: count, else: false
      end,
      @wait
    ) || 0
  end

  # The spell ids of the zone's casts since the last call: `:sys.get_state` is a sync point, so a cast
  # the zone made before it answered is already in the mailbox.
  defp casts_since_last(via) do
    _ = :sys.get_state(via)
    drain_casts([])
  end

  defp drain_casts(acc) do
    receive do
      {:trace, _pid, :call, {Caster, :cast, 5}, spell} ->
        drain_casts([spell | acc])
    after
      0 -> Enum.reverse(acc)
    end
  end

  # Sets the spout pad's re-trigger cooldown of the rider to end `ms` from now (0: it has ended already).
  # A monotonic time is not zero-based (on the BEAM it is negative here), so "ended" is a time just past.
  defp cooldown_on(via, guid, ms) do
    :sys.replace_state(via, fn state ->
      # The Big Waterspout whose circle the rider crosses: the one at the spawn point (x 2485.019).
      pad =
        Enum.find(state.speed_pads, fn p ->
          p.creature_id == @spout and elem(p.position, 0) == 2485.019
        end)

      now = System.monotonic_time(:millisecond)
      until = if ms == 0, do: now - 1, else: now + ms
      put_in(state.player_info[guid][:speed_pads], %{pad.guid => until})
    end)
  end

  # The rows the zone listed for the rider's launch: waits for the first row of `guid`'s launch, and
  # returns the rows seen up to it, as `{unit_guid, spell4_id}`.
  defp await_lift(guid) do
    receive do
      {:trace, _pid, :return_from, {SupportEffects, :apply, 9}, {targets, _actions, _proxies}} ->
        found = lift_rows(targets)

        if Enum.any?(found, fn {unit, _} -> unit == guid end),
          do: found,
          else: found ++ await_lift(guid)
    after
      30_000 -> []
    end
  end

  # The kind 11 (trampoline) rows the zone listed within `ms` of quiet, as `{unit_guid, spell4_id}`.
  defp lifts(ms) do
    receive do
      {:trace, _pid, :return_from, {SupportEffects, :apply, 9}, {targets, _actions, _proxies}} ->
        lift_rows(targets) ++ lifts(ms)
    after
      ms -> []
    end
  end

  defp lift_rows(targets) do
    for %{unit: %{guid: guid}, effects: effects} <- targets,
        %{entry: %{dataBits00: 11, spellId: spell}} <- effects,
        do: {guid, spell}
  end

  defp step_count(id) do
    case MemoryStore.dump(id) |> Map.get(:quests, %{}) |> Map.get(@quest) do
      %{objectives: [count | _]} -> count
      _ -> nil
    end
  end
end
