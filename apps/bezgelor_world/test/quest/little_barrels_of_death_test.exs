defmodule BezgelorWorld.Quest.LittleBarrelsOfDeathTest do
  @moduledoc """
  "Little Barrels of Death" (5265): in the live game the barrel that gives the quest counts at the accept
  (`Quest.GiverCounts`), and a barrel's puddle shows the "Poison" meter (`Scripts.PoisonBarrels`).
  """
  use BezgelorDb.DataCase, async: false

  import BezgelorWorld.CombatCase, only: [spawn_creature: 3, view: 2]

  import BezgelorWorld.ScriptCase,
    only: [
      start_zone: 0,
      start_zone: 1,
      connection: 0,
      enter: 3,
      collect_packets: 1,
      eventually: 2,
      hold_timers: 3,
      script_list: 1,
      script_errors: 1
    ]

  alias BezgelorProtocol.Packets.World.{ServerCombatLog, ServerHazardAction, ServerHazardList}
  alias BezgelorWorld.Quest.{GiverCounts, MemoryStore}
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.PoisonBarrels
  alias BezgelorWorld.Zone.Instance

  @quest 5265
  @barrel 21_627
  @at {5180.0, -865.0, -3424.0}
  @beside_a_barrel {5180.2, -865.0, -3422.6}

  describe "the accept" do
    test "counts the barrel beside the player, and only that one" do
      {zone, character, player, near} = at_the_barrels()
      :ok = Instance.quest_accept(zone, player, @quest)
      assert eventually(fn -> quest(character) end, 10_000)
      # (The quest is saved once as it is accepted and once more as the barrel counts: the call waits for both.)
      _ = Instance.info(zone)
      assert %{state: 1, objectives: [1]} = quest(character)

      # Used again it counts nothing: the quest needs three more. (The call waits for the use to be done.)
      Instance.credit_activation(zone, player, near)
      _ = Instance.info(zone)
      assert %{objectives: [1]} = quest(character)
    end

    test "a second accept, beside another barrel, counts nothing more" do
      {zone, character, player, _near} = at_the_barrels()
      :ok = Instance.quest_accept(zone, player, @quest)
      assert eventually(fn -> quest(character) end, 10_000)

      {x, y, z} = @at
      :ok = Instance.player_moved(zone, player, {x + 39.0, y, z}, nil)
      :ok = Instance.quest_accept(zone, player, @quest)
      _ = Instance.info(zone)
      assert %{objectives: [1]} = quest(character)
    end

    test "with no barrel within 8 m the quest starts at nothing" do
      {zone, character, player, _near} = at_the_barrels(20.0)
      :ok = Instance.quest_accept(zone, player, @quest)
      assert eventually(fn -> quest(character) end, 10_000)
      _ = Instance.info(zone)
      assert %{state: 1, objectives: [0]} = quest(character)
    end

    test "is a list of proven quests: Release the Hounds starts at nothing" do
      assert GiverCounts.counts?(@quest)
      refute GiverCounts.counts?(4948)
    end
  end

  describe "the puddle's meter" do
    test "the script is bound to the barrel, 5 m round it" do
      assert {PoisonBarrels, nil} in BezgelorWorld.Script.Registry.lookup(:creature, @barrel)
      assert PoisonBarrels.__script__().range == 5.0
    end

    test "comes at 0 and rises by one of its 20 every half second; its spells come at 1 % and 60 %" do
      {actions, meters} = PoisonBarrels.on_enter_range(%{guid: 1}, ctx(%{}))
      assert {:timer, :pulse, 500} in actions
      assert meter(actions) == [{0.0, 20.0}]
      assert ServerHazardAction.enable() in codes(actions)

      {actions, meters} = PoisonBarrels.on_timer(:pulse, nil, ctx(meters))
      assert meter(actions) == [{1.0, 20.0}]
      assert {:apply_aura, 1, 29_021} in actions

      {actions, _} = PoisonBarrels.on_timer(:pulse, nil, ctx(meters))
      assert meter(actions) == [{2.0, 20.0}]
      refute Enum.any?(actions, &match?({:apply_aura, _, _}, &1))

      # 55 % to 60 %.
      {actions, %{1 => 12.0}} = PoisonBarrels.on_timer(:pulse, nil, ctx(%{1 => 11.0}))
      assert {:remove_aura, 1, 29_021} in actions
      assert {:apply_aura, 1, 29_022} in actions
      assert [{2, 29_022}] = thresholds(actions)
      refute Enum.any?(actions, &match?({:hurt, _, _, _}, &1))
    end

    test "a full meter hurts every half second: 425 after spread and magic mitigation, with its line in the combat log" do
      assert PoisonBarrels.damage(29_025) == 425

      for value <- [19.0, 20.0] do
        {actions, %{1 => 20.0}} = PoisonBarrels.on_timer(:pulse, nil, ctx(%{1 => value}))
        assert [hurt] = for({:hurt, 1, n, nil} <- actions, do: n)
        assert hurt in 404..434

        assert [{raw, ^hurt, 29_025}] =
                 for(
                   {:packet, 1, %ServerCombatLog{entry: {:damage, d}}} <- actions,
                   do: {d.raw_damage, d.mitigated_damage, d.cast_data.spell4_id}
                 )

        assert raw == hurt
        assert {:apply_aura, 1, 29_025} in actions
        assert {:timer, :pulse, 500} in actions
      end

      # The line says when it kills (the players of `ctx/1` have 1 health).
      for {health, killed} <- [{1, true}, {1_000, false}] do
        context = put_in(ctx(%{1 => 20.0}).z.entities[1].health, health)
        {actions, _} = PoisonBarrels.on_timer(:pulse, nil, context)

        assert [%{killed: ^killed} = line] =
                 for({:packet, 1, %ServerCombatLog{entry: {:damage, d}}} <- actions, do: d)

        assert line.overkill == max(line.mitigated_damage - health, 0)
      end

      # Half of it for a player with 50 % magic mitigation (UnitProperty2 146).
      resistant =
        put_in(ctx(%{1 => 20.0}).z.player_info[1], %{
          properties: %{28 => 0.0, 42 => 0.0, 146 => 0.5}
        })

      {actions, _} = PoisonBarrels.on_timer(:pulse, nil, resistant)
      assert [hurt] = for({:hurt, 1, n, nil} <- actions, do: n)
      assert hurt in 202..217
    end

    test "all of it goes as the player walks out" do
      {actions, left} = PoisonBarrels.on_exit_range(%{guid: 1}, ctx(%{1 => 14.0}))
      assert left == %{}
      assert {:remove_aura, 1, 29_022} in actions
      assert ServerHazardAction.remove() in codes(actions)
    end

    test "a second player starts no second timer, and the timer ends with the last one" do
      {actions, %{1 => 5.0, 2 => +0.0}} =
        PoisonBarrels.on_enter_range(%{guid: 2}, ctx(%{1 => 5.0}))

      refute Enum.any?(actions, &match?({:timer, _, _}, &1))
      assert PoisonBarrels.on_timer(:pulse, nil, ctx(%{})) == {[], %{}}
      # Player 9 left the world while standing here.
      assert PoisonBarrels.on_timer(:pulse, nil, ctx(%{9 => 5.0})) == {[], %{}}
    end

    test "a player back elsewhere on the map before the next pulse leaves the puddle behind" do
      context = ctx(%{1 => 20.0, 2 => 1.0}, [2])
      assert Context.player(context, 1)
      assert {actions, %{2 => 2.0} = meters} = PoisonBarrels.on_timer(:pulse, nil, context)
      refute Map.has_key?(meters, 1)
      refute Enum.any?(actions, &match?({:hurt, 1, _, _}, &1))
    end

    test "in the zone: the spells land on the player who stands there, and go as they walk out" do
      zone =
        start_zone(
          world_id: 51,
          instance_id: 907_000 + System.unique_integer([:positive]),
          scripts: [{:creature, [@barrel], PoisonBarrels, nil}]
        )

      barrels = for %{name: "PoisonBarrels", id: id} <- script_list(zone), do: id
      assert length(barrels) == 9
      # The pulses are fired by hand.
      Enum.each(barrels, &hold_timers(zone, &1, 500))

      player =
        enter(zone, connection(),
          id: System.unique_integer([:positive]),
          position: @beside_a_barrel,
          health: 100_000,
          character: [class: 3, level: 18, faction_id: 167]
        )

      meter = fn id ->
        with {:ok, %{^player => value}} <- Instance.scripts(zone, {:state, id}),
             do: value,
             else: (_ -> nil)
      end

      assert eventually(fn -> Enum.any?(barrels, meter) end, 10_000)
      barrel = Enum.find(barrels, meter)
      pulse = fn -> Instance.scripts(zone, {:trigger, barrel, :on_timer, [:pulse, nil]}) end

      pulse.()
      assert eventually(fn -> poison(zone, player) == [29_021] end, 5_000)
      for _ <- 2..12, do: pulse.()
      assert eventually(fn -> poison(zone, player) == [29_022] end, 5_000)
      # A full meter: 29025, and 40375 by that spell's Proxy.
      for _ <- 13..20, do: pulse.()
      assert eventually(fn -> 40_375 in poison(zone, player) end, 5_000)
      assert 29_022 in poison(zone, player)

      {x, y, z} = @beside_a_barrel
      :ok = Instance.player_moved(zone, player, {x, y, z + 12.0}, nil)
      assert eventually(fn -> meter.(barrel) == nil end, 10_000)
      # (The last hit's own spells run out by themselves, after 1 s and 8 s.)
      assert eventually(fn -> poison(zone, player) -- [29_025, 40_375] == [] end, 5_000)
      assert script_errors(zone) == []
    end
  end

  defp poison(zone, player) do
    for %{spell4_id: spell} <- Instance.spell_state(zone, player).auras,
        spell in [29_021, 29_022, 29_025, 40_375],
        uniq: true,
        do: spell
  end

  defp quest(character), do: MemoryStore.dump(character).quests[@quest]

  # An Exile of level 18 with one barrel `near` metres off and another 40 m off.
  defp at_the_barrels(near \\ 2.0) do
    character = System.unique_integer([:positive])
    MemoryStore.reset(character)
    on_exit(fn -> MemoryStore.reset(character) end)
    {world, 1} = zone = start_zone()
    {x, y, z} = @at
    near = spawn_creature(world, {x + near, y, z}, creature_id: @barrel, faction: 219, level: 1)
    far = spawn_creature(world, {x + 40.0, y, z}, creature_id: @barrel, faction: 219, level: 1)
    conn = connection()

    player =
      enter(zone, conn,
        id: character,
        position: @at,
        character: [class: 3, level: 18, faction_id: 167]
      )

    for barrel <- [near, far], do: view(barrel, conn)
    collect_packets(100)
    {zone, character, player, near}
  end

  # A script context with players 1 and 2 in the world.
  defp ctx(state, nearby \\ [1, 2]) do
    entity = fn guid ->
      %BezgelorCore.Entity{guid: guid, type: :player, name: "P", position: @at, health: 1}
    end

    key = {:creature, 7, PoisonBarrels}

    zone = %{
      zone_id: 51,
      instance_id: 1,
      scripts: %{instances: %{key => %{in_range: MapSet.new(nearby)}}},
      entities: %{1 => entity.(1), 2 => entity.(2)},
      player_info: %{1 => %{}, 2 => %{}}
    }

    Context.new(zone, key, 7, state, nil, %{}, 0)
  end

  defp meter(actions),
    do: for({:packet, _, %ServerHazardList{hazards: [h]}} <- actions, do: {h.meter, h.max})

  defp thresholds(actions) do
    for {:packet, _, %ServerHazardList{hazards: [h]}} <- actions,
        do: {h.current_threshold, h.proc_spell4_id}
  end

  defp codes(actions),
    do: for({:packet, _, %ServerHazardAction{action: code}} <- actions, do: code)
end
