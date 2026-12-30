defmodule BezgelorWorld.Zone.VisibilityGatesRecheckTest do
  @moduledoc """
  The units a player's quest log hides, read from the zone's table of creature to units
  (`Creatures.units_by_creature/1`), are the ones a walk over every creature gives, whatever has happened to
  the units since the zone loaded. `Walk` is that walk, as `Zone.VisibilityGates` did it before the table.

  The sequences are random, from the seed in each test's name.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Store
  alias BezgelorWorld.Quest.{Info, QuestLog}
  alias BezgelorWorld.Zone.{Creatures, Instance, InstanceSupervisor, VisibilityGates}

  @moduletag timeout: 600_000
  # Galeras, with the two units whose gate is read per unit in `hidden/3`: the canister spray, and the hut flame,
  # which stands in the Northern Wilds and is added to it.
  @galeras 51
  @northern_wilds 426
  @hut_flame 16_726
  @per_unit [22_259, 16_726]
  @steps 120

  defmodule Walk do
    @moduledoc "The full walks the table replaces."
    alias BezgelorWorld.Quest.{Decontamination, Info, QuestLog}
    alias BezgelorWorld.Spell.Prerequisite
    alias BezgelorWorld.Zone.VisibilityGates

    def hidden(creatures, %{decontamination_occupants: occupants} = gates, log) do
      creatures
      |> hidden(Map.delete(gates, :decontamination_occupants), log)
      |> MapSet.union(Decontamination.hidden(occupants, log))
    end

    def hidden(creatures, gates, log) do
      {special, gates} =
        Enum.split_with(gates, fn {_id, gate} ->
          match?({kind, _, _} when kind in [:checklist_clear, :checklist_set], gate)
        end)

      out =
        for {id, gate} <- gates, not VisibilityGates.shown?(gate, log), into: MapSet.new(), do: id

      present =
        for {_, c} <- creatures,
            is_integer(c.entity.creature_id),
            into: MapSet.new(),
            do: c.entity.creature_id

      steps = for {id, gate} <- gates, step_gate?(id, gate), into: MapSet.new(), do: id

      stay =
        VisibilityGates.stand_ins(
          MapSet.difference(out, steps),
          MapSet.difference(present, out),
          log
        )

      out = MapSet.difference(out, stay)

      plain =
        for {unit, c} <- creatures,
            MapSet.member?(out, c.entity.creature_id),
            into: MapSet.new(),
            do: unit

      for {id, gate} <- special,
          {unit, %{entity: %{creature_id: ^id}} = c} <- creatures,
          bit = get_in(c, [:spawn_def, :quest_checklist_idx]),
          not bit_shown?(gate, bit, log),
          into: plain,
          do: unit
    end

    # A unit of one step (the moduledoc of VisibilityGates): it stands in for nothing. Their gates are tuples,
    # but for Spirit Guardian Bohumir (33560), whose step is a Prerequisite entry.
    defp step_gate?(33_560, _gate), do: true

    defp step_gate?(id, gate),
      do: is_tuple(gate) and elem(gate, 0) != :not and not VisibilityGates.designed?(id)

    # The sprays: shown while their own bit is clear and the quest is neither achieved nor completed. The
    # flames: shown while the quest is accepted or achieved and their own bit is set.
    defp bit_shown?({:checklist_clear, quest, index} = gate, bit, log) do
      VisibilityGates.shown?(gate, log) and
        not (match?(%{state: 1}, log.quests[quest]) and bit?(log, quest, index, bit))
    end

    defp bit_shown?({:checklist_set, quest, index}, bit, log),
      do: match?(%{state: s} when s in [1, 2], log.quests[quest]) and bit?(log, quest, index, bit)

    defp bit?(log, quest, index, bit) do
      {:ok, info} = Info.get(quest)
      QuestLog.checklist_bit?(log.quests[quest], Enum.at(info.objectives, index), index, bit)
    end

    def checklist_hidden(creatures, gates, log) do
      for {unit, c} <- creatures,
          {gate, idx} <- [gate(gates, unit, c)],
          not met?(gate, %{quests: log, checklist_idx: idx}),
          into: MapSet.new(),
          do: unit
    end

    # (a designed unit's `gone_with`: there until it is met)
    defp met?({:not, gate}, view), do: not Prerequisite.met?(gate, view)
    defp met?(gate, view), do: Prerequisite.met?(gate, view)

    defp gate(gates, unit, c) do
      case Map.get(gates, c.entity.creature_id) do
        nil -> Map.get(gates, {:unit, unit})
        gate -> {gate, idx(c)}
      end
    end

    defp idx(c) do
      case Map.get(Map.get(c, :spawn_def) || %{}, :quest_checklist_idx) || 0 do
        i when is_integer(i) and i >= 0 and i < 32 -> i
        _ -> nil
      end
    end
  end

  # -- a small Galeras: some of the gated units of the world, some others, and the hut flames --------

  defp defs do
    {:ok, defs, _designed} = Creatures.world_spawn_defs(@galeras)

    {gated, others} =
      Enum.split_with(defs, fn d ->
        id = d.creature_id

        VisibilityGates.gate(id) != nil or VisibilityGates.checklist_gate(id) != nil or
          VisibilityGates.follower_gate(id) != nil
      end)

    # (A follower's gate needs the units it follows: the checklist units are among the kept others.)
    {bits, plain} = Enum.split_with(others, &((Map.get(&1, :quest_checklist_idx) || 0) > 0))
    {per_unit, gated} = Enum.split_with(gated, &(&1.creature_id in @per_unit))

    {:ok, wilds, _designed} = Creatures.world_spawn_defs(@northern_wilds)
    flames = Enum.filter(wilds, &(&1.creature_id == @hut_flame))

    per_unit ++
      flames ++
      Enum.take_random(gated, 350) ++ Enum.take_random(bits, 150) ++ Enum.take_random(plain, 150)
  end

  # A zone start: the spawns, then the gates of what stands there.
  defp start(defs) do
    {_count, cs} = Creatures.load_spawns(Creatures.new(@galeras), spawns: defs)

    %{
      cs: cs,
      gates: VisibilityGates.index(cs),
      checks: VisibilityGates.checklist_index(cs),
      defs: defs
    }
  end

  # -- quest logs --------------------------------------------------------------------------------

  # The quests the gates read, and quests whose steps name a gated creature (the stand-ins).
  defp quests(%{gates: gates, checks: checks}) do
    read = gates |> Map.merge(checks) |> Enum.flat_map(fn {_, gate} -> quests_of(gate) end)
    gated = for {id, _} <- gates, is_integer(id), into: MapSet.new(), do: id

    named =
      for q <- Store.list(:quests),
          {:ok, info} <- [Info.get(q.id)],
          Enum.any?(info.objectives, &MapSet.member?(gated, &1.data)),
          do: q.id

    Enum.uniq(read ++ named)
  end

  defp quests_of({gate, idx}) when is_integer(gate) and (is_integer(idx) or idx == nil),
    do: quests_of(gate)

  defp quests_of({kind, gates}) when kind in [:any, :all], do: Enum.flat_map(gates, &quests_of/1)
  defp quests_of({:all_completed, quests}), do: quests
  defp quests_of({:not, gate}), do: quests_of(gate)
  defp quests_of({:quest_held, quest}), do: [quest]
  defp quests_of({:event_giver, _events, quests}), do: quests
  defp quests_of({_kind, quest, _index}), do: [quest]

  defp quests_of(id) when is_integer(id) do
    case Store.get_prerequisite(id) do
      {:ok, row} ->
        for i <- 0..2,
            type = Map.get(row, :"prerequisiteTypeId#{i}") || 0,
            type != 0,
            object = Map.get(row, :"objectId#{i}") || 0,
            quest <- [object | nested(type, object, id)],
            match?({:ok, _}, Info.get(quest)),
            do: quest

      _ ->
        []
    end
  end

  defp quests_of(_units), do: []

  # Prerequisite type 11 refers to another prerequisite.
  defp nested(11, object, id) when object != id, do: quests_of(object)
  defp nested(_type, _object, _id), do: []

  defp random_log(quests) do
    quests
    |> Enum.take_random(:rand.uniform(25))
    |> Enum.map(fn id ->
      {:ok, info} = Info.get(id)

      %{
        id: id,
        state: Enum.random([1, 1, 1, 2, 3]),
        flags: 2,
        objectives: for(o <- info.objectives, do: Enum.random(0..max(Info.max_progress(o), 1))),
        checklist:
          for(
            {_, i} <- Enum.with_index(info.objectives),
            into: %{},
            do: {i, :rand.uniform(256) - 1}
          )
      }
    end)
    |> QuestLog.new()
  end

  # -- what happens to units ----------------------------------------------------------------------

  defp change(%{cs: cs, defs: defs} = zone, n) do
    guid = cs.creatures |> Map.keys() |> Enum.sort() |> Enum.random()
    now = System.monotonic_time(:millisecond)

    case Enum.random([
           :spawn,
           :spawn,
           :remove,
           :kill,
           :corpse,
           :respawn,
           :respawn,
           :despawn,
           :faction,
           :bit,
           :other,
           :move
         ]) do
      :spawn ->
        {{:ok, _}, cs} = Creatures.spawn_dynamic(cs, Enum.random(defs))
        {:spawn, %{zone | cs: cs}}

      :remove ->
        {:remove, %{zone | cs: Creatures.remove(cs, guid)}}

      :kill ->
        {_, cs} = Creatures.damage(cs, guid, 0, 100_000_000, now)
        {:kill, %{zone | cs: cs}}

      :corpse ->
        {:corpse, %{zone | cs: Creatures.despawn_corpse(cs, guid)}}

      :respawn ->
        {:respawn, %{zone | cs: Creatures.respawn(cs, guid)}}

      :despawn ->
        {:despawn, %{zone | cs: Creatures.despawn_unit(cs, guid)}}

      :faction ->
        faction = Enum.random([166, 167, 171, 219])
        {:faction, %{zone | cs: Creatures.update(cs, guid, &put_in(&1.entity.faction, faction))}}

      # A later phase of the unit: its checklist bit, or another creature in its place.
      :bit ->
        spawn_def =
          Map.put(
            Map.get(cs.creatures[guid], :spawn_def) || %{},
            :quest_checklist_idx,
            rem(n, 34)
          )

        {:bit, %{zone | cs: Creatures.update(cs, guid, &Map.put(&1, :spawn_def, spawn_def))}}

      :other ->
        id = Enum.random(defs).creature_id
        {:other, %{zone | cs: Creatures.update(cs, guid, &put_in(&1.entity.creature_id, id))}}

      :move ->
        {x, y, z} = cs.creatures[guid].entity.position
        {:move, %{zone | cs: Creatures.forced_move(cs, guid, {x + 30.0, y, z - 12.0}, now)}}
    end
  end

  defp assert_same(%{cs: cs, gates: gates, checks: checks}, log, after_what) do
    hidden = VisibilityGates.hidden(cs, gates, log)

    walked = Walk.hidden(cs.creatures, gates, log)

    assert MapSet.equal?(hidden, walked),
           "hidden/3 after #{after_what}: #{differs(cs, gates, hidden, walked)}"

    by_bit = VisibilityGates.checklist_hidden(cs, checks, log)

    assert MapSet.equal?(by_bit, Walk.checklist_hidden(cs.creatures, checks, log)),
           "checklist_hidden/3 after #{after_what}"

    {hidden, by_bit}
  end

  # The creatures, with their gates, of the units only one of the two hides.
  defp differs(cs, gates, hidden, walked) do
    ids = fn units ->
      units
      |> Enum.map(&cs.creatures[&1].entity.creature_id)
      |> Enum.uniq()
      |> Enum.map(&{&1, gates[&1]})
    end

    inspect(
      table_only: ids.(MapSet.difference(hidden, walked)),
      walk_only: ids.(MapSet.difference(walked, hidden))
    )
  end

  for seed <- [1, 2, 3] do
    test "after any sequence of changes and restarts the answer is the full walk's (seed #{seed})" do
      :rand.seed(:exsss, {unquote(seed), 22, 9068})
      defs = defs()
      first = start(defs)
      quests = quests(first)
      assert length(quests) > 50
      for id <- @per_unit, do: assert(is_map_key(first.gates, id), "no unit #{id}")
      assert Enum.any?(first.checks, &match?({id, _} when is_integer(id), &1))

      {_zone, seen} =
        Enum.reduce(1..@steps, {first, []}, fn n, {zone, seen} ->
          # The zone stops and starts again, with the same spawns.
          {what, zone} = if rem(n, 40) == 0, do: {:restart, start(defs)}, else: change(zone, n)
          answers = for _ <- 1..3, do: assert_same(zone, random_log(quests), "step #{n}, #{what}")
          assert_same(zone, QuestLog.new(), "step #{n}, #{what}, no quests")

          if rem(n, 10) == 0,
            do:
              assert(Creatures.index_consistent?(zone.cs), "the tables after step #{n}, #{what}")

          {zone, [{what, answers} | seen]}
        end)

      # Not vacuous: every kind of change came up, and the logs gave many different answers.
      assert seen |> Enum.map(&elem(&1, 0)) |> Enum.uniq() |> length() == 11
      answers = Enum.flat_map(seen, &elem(&1, 1))
      assert answers |> Enum.map(&elem(&1, 0)) |> Enum.uniq() |> length() > 100
      assert answers |> Enum.map(&elem(&1, 1)) |> Enum.uniq() |> length() > 20
    end
  end

  # -- the zone itself -----------------------------------------------------------------------------

  # A whole continent: the first start of a run also fills the caches, longer than `start_zone/1` waits.
  defp start_galeras(instance) do
    {:ok, pid} =
      InstanceSupervisor.start_instance(@galeras, instance, %{id: @galeras, name: "Galeras"})

    on_exit(fn -> InstanceSupervisor.stop_instance(@galeras, instance) end)
    _ = GenServer.call(pid, :info, 120_000)
    {@galeras, instance}
  end

  defp creatures_now({world, instance}),
    do: :sys.get_state(GenServer.whereis(Instance.via_tuple(world, instance)), :infinity)

  test "a zone has the table once it is loaded, before any player, and again after a restart; a recheck walks nothing" do
    instance = 840_000 + System.unique_integer([:positive])
    zone = start_galeras(instance)
    state = creatures_now(zone)

    assert state.player_info == %{}
    assert map_size(state.zone_creatures.by_creature) > 1_000
    assert Creatures.index_consistent?(state.zone_creatures)

    log = QuestLog.new([%{id: 4670, state: 1, flags: 2, objectives: [1, 0, 0]}])
    cs = state.zone_creatures

    recheck = fn ->
      VisibilityGates.hidden(cs, state.visibility_gates, log)
      VisibilityGates.checklist_hidden(cs, state.checklist_gates, log)
    end

    walk = fn ->
      Walk.hidden(cs.creatures, state.visibility_gates, log)
      Walk.checklist_hidden(cs.creatures, state.checklist_gates, log)
    end

    # Work, not time: the walks read 30,000 creatures three times.
    assert reductions(recheck) * 4 < reductions(walk)

    assert_same(
      %{cs: cs, gates: state.visibility_gates, checks: state.checklist_gates},
      log,
      "the load"
    )

    :ok = InstanceSupervisor.stop_instance(@galeras, instance)
    again = creatures_now(start_galeras(instance))
    assert map_size(again.zone_creatures.by_creature) > 1_000
    assert Creatures.index_consistent?(again.zone_creatures)
  end

  # The second run's, so a table built on first use counts for neither.
  defp reductions(fun) do
    fun.()
    {_, before} = Process.info(self(), :reductions)
    fun.()
    {_, now} = Process.info(self(), :reductions)
    now - before
  end
end
