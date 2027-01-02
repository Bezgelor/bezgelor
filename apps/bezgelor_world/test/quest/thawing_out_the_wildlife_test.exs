defmodule BezgelorWorld.Quest.ThawingOutTheWildlifeTest do
  @moduledoc """
  "Thawing Out the Wildlife" (Quest2 5061, Whitevale; GitHub #1236): "Use the Aurin Frost Melter to thaw
  frozen animals" (QuestObjective 7231, ActivateEntity with no `data`, TargetGroup 4127 = Warm-Weather
  Jabbit 19950, Pumera 19968, Girrok 19969 and Razortail 19970, count 7). Nothing gave the player the
  melter: Spell4 28356 "Aurin Frost Melter Q5061 Q5062 - ..." (tooltip "Aurin magic that melts the ice in
  mere seconds.", a 4 s cast, 10 m, one RavelSignal) is granted by no table, and its Spell4Base cast group
  (TargetGroup 2023) is the same four creatures. `tools/quest_zone_abilities.py`'s seventh rule makes it the
  objective's ability. The same rule links "Shock the Plumclaw Prowlers" (A Shocking Solution 5924,
  QuestObjective 8920) to Spell4 31756 "Q5924 - Shock Collar".

  What a thawed animal does is in a recording of the live game (https://www.youtube.com/watch?v=t2PDOLE3u0E&t=1130):
  seven thaws, three animals dead of it, two that attack and two that run, each with a line of the client's own
  (`BezgelorWorld.Scripts.FrostMelter`). The ice, and what the run is, are in `frozen_animals_test.exs`.
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorWorld.CombatCase, only: [spawn_creature: 3, view: 2]

  alias BezgelorCore.TimeScale
  alias BezgelorData.{AmbientEmotes, IdleWander}
  alias BezgelorProtocol.{ClientOracle, StandingSpells}
  alias BezgelorProtocol.Packets.World.ServerEntityCreate
  alias BezgelorWorld.Quest.{Abilities, MemoryStore, QuestLog, ZoneAbilities}
  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Scripts.FrostMelter

  @quest 5061
  @thaw 7231
  @melter 28_356
  @jabbit 19_950
  @razortail 19_970
  # LocalizedText: "The sudden thawing process kills the animal.", "The animal, confused and disoriented, attacks you.",
  # "Terrified by the thawing process, the animal runs for its life."
  @dies 175_184
  @attacks 175_185
  @runs 175_186
  @friendly 219
  # A Warm-Weather Jabbit's spawn in Whitespring Fields (NexusForever spawn 546, world 51).
  @at {4800.405, -916.5729, 248.5747}

  defp log(progress),
    do: QuestLog.new([%{id: @quest, state: 1, flags: 2, objectives: progress, reset: nil}])

  defp progress(id), do: (id |> MemoryStore.dump() |> get_in([:quests, @quest]))[:objectives]

  test "the frost melter is the ability of the step while it is open" do
    assert ZoneAbilities.spell_for(@thaw) == @melter
    assert ZoneAbilities.radius(@melter) == 10.0
    assert {@melter, @thaw} in Abilities.wanted(log([0]))
    refute {@melter, @thaw} in Abilities.wanted(log([7]))
  end

  test "the shock collar is the ability of A Shocking Solution's step" do
    assert ZoneAbilities.spell_for(8920) == 31_756
    assert ZoneAbilities.radius(31_756) == 16.0
  end

  test "a melter cast at a frozen jabbit thaws it: the step counts" do
    id = 74_900 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    MemoryStore.save_quest(id, %{id: @quest, state: 1, flags: 2, objectives: [0], reset: nil})
    {world_id, 1} = zone = start_zone()
    jabbit = spawn_creature(world_id, @at, creature_id: @jabbit, faction: 219)

    {x, y, z} = @at
    guid = enter(zone, connection(), id: id, position: {x + 3.0, y, z}, character: [level: 24])
    collect_packets(200)

    Instance.cast_objective_ability(zone, guid, %{
      spell4_id: @melter,
      target_id: jabbit,
      client_cast_id: 7
    })

    assert eventually(fn -> progress(id) == [1] end, 8_000)
  end

  describe "an animal the thaw kills" do
    # (a body stays 30 s: 3 s here)
    setup ctx do
      before = TimeScale.factor()
      TimeScale.put_factor!(10)
      on_exit(fn -> TimeScale.put_factor!(before) end)
      thawed(:dies, Map.get(ctx, :zone_opts, []))
    end

    # (on Whitevale's ground, where one that runs could; in an instance of its own: the first one is what every
    # player's session in Whitevale uses, and one that still runs keeps the scripts it was started with)
    @tag zone_opts: [world_id: 51, instance_id: 5_061_001, load_timeout: 120_000]
    test "is dead for the player who thawed it, with its line and no experience, and its body goes later",
         ctx do
      seen = of_unit(ctx.packets ++ collect(:one, 2_300), ctx.unit)

      assert Keyword.keys(seen) == [
               :server_spell_buff_remove,
               :server_entity_health_update,
               :server_entity_death_state
             ]

      assert <<_::32, 0::little-32, _::binary>> = seen[:server_entity_health_update]
      # (the unit, dead: 1 bit)
      assert <<_::32, _::7, 1::1, _::binary>> = seen[:server_entity_death_state]
      assert panels(ctx.packets) == [@dies]
      refute Keyword.has_key?(ctx.packets, :server_experience_gained)

      await(:one, :server_entity_destroy, ctx.unit, 3_000)

      assert eventually(
               fn -> MapSet.member?(Instance.hidden_units(ctx.zone, ctx.first), ctx.unit) end,
               1_000
             )

      assert progress(ctx.id) == [1]
    end

    test "stands in its ice as before for another player", ctx do
      assert of_unit(collect(:two, 4_000), ctx.unit) == []
      c = creature(ctx)
      assert {c.ai.state, c.entity.health} == {:idle, 5_000}
      assert frozen?(c)
      refute MapSet.member?(Instance.hidden_units(ctx.zone, ctx.second), ctx.unit)
    end

    test "is not there again when the player walks off and back before its body goes", ctx do
      unit = ctx.unit
      assert_received {:kept_out, :one, ^unit}
      {x, y, z} = @at
      Instance.player_moved(ctx.zone, ctx.first, {x + 300.0, y, z}, nil)

      assert eventually(
               fn -> MapSet.member?(Instance.hidden_units(ctx.zone, ctx.first), ctx.unit) end,
               5_000
             )
    end
  end

  describe "an animal that attacks" do
    setup do: thawed(:attacks)

    test "loses its ice for everybody, turns hostile and fights the player, who alone has the line",
         ctx do
      assert eventually(fn -> creature(ctx).ai.state == :combat end, 3_000)
      assert Map.has_key?(creature(ctx).ai.threat_table, ctx.first)
      refute frozen?(creature(ctx))
      theirs = collect(:two, 500)

      for packets <- [ctx.packets ++ collect(:one, 100), theirs] do
        assert packets
               |> of_unit(ctx.unit)
               |> Keyword.take([:server_spell_buff_remove, :server_entity_faction])
               |> Keyword.keys() ==
                 [:server_spell_buff_remove, :server_entity_faction]
      end

      assert {panels(ctx.packets), panels(theirs)} == {[@attacks], []}
      refute MapSet.member?(Instance.hidden_units(ctx.zone, ctx.first), ctx.unit)
      assert progress(ctx.id) == [1]
    end

    test "gives experience when it is killed, and is back in its ice after its time", ctx do
      assert eventually(fn -> creature(ctx).ai.state == :combat end, 3_000)
      damage(ctx.zone, ctx.unit, ctx.first, 1_000_000)
      await(:one, :server_experience_gained, nil, 3_000)
      assert eventually(fn -> creature(ctx).ai.state == :dead end, 2_000)
      back(ctx)
      assert progress(ctx.id) == [1], "the kill is no second thaw"
    end

    test "leaves once its fight is over and it lives, to come back in its ice", ctx do
      assert eventually(fn -> creature(ctx).ai.state == :combat end, 3_000)
      # (the players are gone: as near as they were it would attack again)
      {x, y, z} = @at

      for guid <- [ctx.first, ctx.second],
          do: Instance.player_moved(ctx.zone, guid, {x + 300.0, y, z}, nil)

      Instance.update_creature(ctx.zone, ctx.unit, &put_in(&1.ai.threat_table, %{}))
      assert eventually(fn -> creature(ctx).ai.state == :dead end, 12_000)
      back(ctx)
    end
  end

  test "an animal that attacks is in view again of a player for whom it was gone" do
    zone = start_zone(scripts: [melter(:runs)])
    unit = animal(zone)
    {_, first} = join(zone, unit, :one)
    melt(zone, first, unit)
    await(:one, :server_entity_destroy, unit, 9_000)

    # (another player's thaw has the other outcome)
    outcome(zone, :attacks)
    {_, second} = join(zone, unit, :two)
    melt(zone, second, unit)
    assert <<_::binary>> = await(:one, :server_entity_create, unit, 6_000)
    refute MapSet.member?(Instance.hidden_units(zone, first), unit)
    await(:one, :server_entity_faction, unit, 2_000)
  end

  test "an animal that attacks is alive again for a player before whom its body lies" do
    zone = start_zone(scripts: [melter(:dies)])
    unit = animal(zone)
    {_, first} = join(zone, unit, :one)
    {_, second} = join(zone, unit, :two)
    melt(zone, first, unit)
    await(:one, :server_entity_death_state, unit, 6_000)

    outcome(zone, :attacks)
    melt(zone, second, unit)
    await(:one, :server_entity_destroy, unit, 6_000)
    await(:one, :server_entity_create, unit, 1_000)
    await(:one, :server_entity_faction, unit, 2_000)
  end

  test "an animal that runs does what it does without the script, and says so" do
    zone = start_zone(world_id: 51, instance_id: 5_061_002, load_timeout: 120_000, scripts: [melter(:runs)])
    unit = animal(zone)
    {id, first} = join(zone, unit, :one)
    {_, _second} = join(zone, unit, :two)
    melt(zone, first, unit)
    await(:one, :server_spell_buff_remove, unit, 6_000)
    await(:one, :server_entity_command, unit, 1_000)
    await(:one, :server_entity_destroy, unit, 4_000)
    assert_received {:panel, :one, @runs}
    assert progress(id) == [1]
    assert of_unit(collect(:two, 200), unit) == []
    assert frozen?(Instance.get_creature(zone, unit))
  end

  test "two players' casts at an animal that attacks count for both, and it is thawed once" do
    zone = start_zone(scripts: [melter(:attacks)])
    unit = animal(zone)
    {one, first} = join(zone, unit, :one)
    {two, second} = join(zone, unit, :two)
    melt(zone, first, unit)
    melt(zone, second, unit)
    {mine, theirs} = {collect(:one, 6_000), collect(:two, 100)}
    assert {progress(one), progress(two)} == {[1], [1]}
    assert Enum.sort(panels(mine) ++ panels(theirs)) == [@attacks]
  end

  test "a cast whose step is gone before it ends thaws nothing" do
    zone = start_zone(scripts: [melter(:attacks)])
    unit = animal(zone)
    {_, guid} = join(zone, unit, :one)
    melt(zone, guid, unit)
    Instance.quest_abandon(zone, guid, @quest)
    packets = collect(:one, 6_000)
    assert {panels(packets), of_unit(packets, unit)} == {[], []}
    assert frozen?(Instance.get_creature(zone, unit))
  end

  test "the three outcomes are equally likely unless the binding names one" do
    counts = Enum.frequencies(for _ <- 1..600, do: FrostMelter.outcome(nil))
    assert counts |> Map.keys() |> Enum.sort() == [:attacks, :dies, :runs]
    # (200 each; 5 standard deviations are 58)
    for {outcome, n} <- counts, do: assert(n in 130..270, "#{outcome}: #{n}")
    assert FrostMelter.outcome(%{outcome: :runs}) == :runs
    assert {FrostMelter, nil} in Registry.lookup(:spell, @melter)
  end

  test "the frozen animals neither walk nor gesture in their ice" do
    {:ok, zone} = BezgelorData.Store.get_creature_spawns(51)

    spawns =
      for s <- zone.creature_spawns,
          StandingSpells.of(s.creature_id),
          do: {s.creature_id, s.position}

    assert spawns |> Enum.map(&elem(&1, 0)) |> Enum.uniq() |> length() == 8

    for {creature, {x, y, z}} <- spawns do
      refute IdleWander.get(51, creature, {x, y, z}), "#{creature} walks at #{x} #{y} #{z}"
      assert AmbientEmotes.get(creature) in [nil, []], "#{creature} gestures"
    end
  end

  defp melter(outcome), do: {:spell, [@melter], FrostMelter, %{outcome: outcome}}

  # What the next thaw in the zone comes to.
  defp outcome(zone, outcome) do
    :sys.replace_state(pid(zone), fn state ->
      update_in(state.scripts.instances, fn instances ->
        Map.new(instances, fn
          {{:spell, @melter, _} = key, script} -> {key, %{script | args: %{outcome: outcome}}}
          other -> other
        end)
      end)
    end)
  end

  # Two players at a frozen Razortail, and what the first was sent until 0.2 s after the thaw counted.
  defp thawed(outcome, opts \\ []) do
    zone = start_zone([scripts: [melter(outcome)]] ++ opts)
    unit = animal(zone)
    {id, first} = join(zone, unit, :one)
    {_, second} = join(zone, unit, :two)
    melt(zone, first, unit)
    assert eventually(fn -> progress(id) == [1] end, 8_000)

    {:ok,
     zone: zone, unit: unit, id: id, first: first, second: second, packets: collect(:one, 200)}
  end

  defp animal({world_id, instance_id} = zone) do
    unit =
      spawn_creature(world_id, @at,
        instance_id: instance_id,
        creature_id: @razortail,
        faction: @friendly,
        level: 23,
        health: 5_000
      )

    # (as their spawns have it)
    Instance.update_creature(zone, unit, &put_in(&1.spawn_def[:respawn_time_ms], 300_000))
    unit
  end

  defp join(zone, unit, name) do
    id = 74_900 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    MemoryStore.save_quest(id, %{id: @quest, state: 1, flags: 2, objectives: [0], reset: nil})
    connection = named(name)
    {x, y, z} = @at
    guid = enter(zone, connection, id: id, position: {x + 3.0, y, z}, character: [level: 24])
    view(unit, connection)
    collect(name, 200)
    {id, guid}
  end

  defp melt(zone, guid, unit),
    do:
      Instance.cast_objective_ability(zone, guid, %{
        spell4_id: @melter,
        target_id: unit,
        client_cast_id: 7
      })

  # It comes back as it was: friendly, in its ice, at its place.
  defp back(%{zone: zone, unit: unit} = ctx) do
    send(pid(zone), {:respawn_creature, unit})
    assert eventually(fn -> creature(ctx).ai.state != :dead end, 2_000)
    c = creature(ctx)
    assert {c.entity.position, c.spawn_def.faction1} == {@at, @friendly}
    refute Map.has_key?(c, :turned_from)
    assert frozen?(c)
  end

  defp creature(%{zone: zone, unit: unit}), do: Instance.get_creature(zone, unit)

  # Would somebody who comes to see it now be sent it in its ice?
  defp frozen?(%{entity: %{guid: guid, creature_id: creature}} = c),
    do:
      ServerEntityCreate.from_creature(c).spell_inits ==
        StandingSpells.spell_inits(creature, guid)

  # A connection that says whose each packet is, with the oracle's verdict.
  defp named(name) do
    test = self()
    spawn_link(fn -> relay(test, name) end)
  end

  defp relay(test, name) do
    receive do
      {:"$gen_cast", {:send_packet, op, data}} ->
        verdict = if ClientOracle.available?(), do: ClientOracle.accepts?(op, data), else: :ok
        send(test, {:to, name, op, data, verdict})

      # (not to be sent again once out of range)
      {:hide_creature_later, unit} ->
        send(test, {:kept_out, name, unit})

      _ ->
        :ok
    end

    relay(test, name)
  end

  # What the player is sent in `ms`.
  defp collect(name, ms), do: collect_until(name, System.monotonic_time(:millisecond) + ms)

  defp collect_until(name, deadline) do
    receive do
      {:to, ^name, op, data, verdict} ->
        assert verdict == :ok, "#{op} rejected by the client: #{inspect(verdict)}"
        [{op, data} | collect_until(name, deadline)]
    after
      max(deadline - System.monotonic_time(:millisecond), 0) -> []
    end
  end

  # The next `opcode` for the player, about `unit` unless that is nil; a panel on the way is kept as `{:panel, name, text}`.
  defp await(name, opcode, unit, timeout),
    do: await_until(name, opcode, unit, timeout, System.monotonic_time(:millisecond) + timeout)

  defp await_until(name, opcode, unit, timeout, deadline) do
    receive do
      {:to, ^name, op, data, verdict} ->
        assert verdict == :ok, "#{op} rejected by the client: #{inspect(verdict)}"
        for text <- panels([{op, data}]), do: send(self(), {:panel, name, text})

        if op == opcode and (unit == nil or about?(op, data, unit)),
          do: data,
          else: await_until(name, opcode, unit, timeout, deadline)
    after
      max(deadline - System.monotonic_time(:millisecond), 0) ->
        flunk("no #{opcode} for #{name} within #{timeout} ms")
    end
  end

  # Of the packets those about the unit that change what it is to the player.
  @about [
    :server_spell_buff_remove,
    :server_entity_health_update,
    :server_entity_death_state,
    :server_entity_faction,
    :server_entity_command,
    :server_entity_create,
    :server_entity_destroy
  ]
  defp of_unit(packets, unit),
    do: for({op, data} <- packets, op in @about, about?(op, data, unit), do: {op, data})

  defp about?(:server_spell_buff_remove, <<cast::little-32, _::binary>>, unit),
    do: cast == StandingSpells.cast_id(unit)

  defp about?(_op, <<guid::little-32, _::binary>>, unit), do: guid == unit

  # The LocalizedText ids of the story panels shown (the message's first uint32).
  defp panels(packets),
    do:
      for({:server_story_panel_custom_show, <<text::little-32, _::binary>>} <- packets, do: text)

  defp pid({world_id, instance_id}),
    do: GenServer.whereis(Instance.via_tuple(world_id, instance_id))
end
