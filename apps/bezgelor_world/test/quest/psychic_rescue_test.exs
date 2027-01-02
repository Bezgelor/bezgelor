defmodule BezgelorWorld.Quest.PsychicRescueTest do
  @moduledoc """
  "Psychic Rescue in Progress" (Quest2 9063 Dominion, 9122 Exile; Blighthaven, world 1061; GitHub #4073): each side frees nine
  captives of its own in the Mind of the Globellum with Focused Totality of Willpower, and may kill nine of the other's.

  Player report 4455: the Dominion's captives could be killed by the Dominion player who had come to free them, and there was
  nothing to free them with.
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorWorld.CombatCase, only: [view: 2]

  alias BezgelorProtocol.Packets.World.ServerEntityCreate
  alias BezgelorProtocol.StandingSpells
  alias BezgelorWorld.Faction
  alias BezgelorWorld.Quest.{Abilities, MemoryStore, QuestLog, ZoneAbilities}
  alias BezgelorWorld.Scripts.PsychicRescue

  @moduletag timeout: 300_000

  @dominion Enum.to_list(52_906..52_911)
  @exiles Enum.to_list(52_900..52_905)
  @sides %{
    9063 => %{faction: 166, spell: 56_427, free: 16_356, own: @dominion, other: @exiles},
    9122 => %{faction: 167, spell: 60_935, free: 16_479, own: @exiles, other: @dominion}
  }
  @middle {2530.0, -1280.0, -5850.0}
  @portal 52_961

  setup_all do
    BezgelorWorld.Quest.Relations.warm()
    :ok
  end

  defp zone,
    do:
      start_zone(
        world_id: 1061,
        instance_id: 840_000 + System.unique_integer([:positive]),
        scripts: scripts(),
        load_timeout: 240_000
      )

  # As the registry binds them, so that a wrong id in a script shows here.
  defp scripts do
    alias BezgelorWorld.Script.Registry

    spells =
      for id <- [56_427, 60_935],
          {PsychicRescue, args} <- Registry.lookup(:spell, id),
          do: {:spell, [id], PsychicRescue, args}

    captives =
      for id <- @dominion ++ @exiles,
          {PsychicRescue.Captive, args} <- Registry.lookup(:creature, id),
          do: {:creature, [id], PsychicRescue.Captive, args}

    assert length(spells) == 2 and length(captives) == 12
    spells ++ captives
  end

  defp state(zone),
    do: :sys.get_state(GenServer.whereis(Instance.via_tuple(elem(zone, 0), elem(zone, 1))))

  defp steps(id, quest), do: get_in(MemoryStore.dump(id), [:quests, quest, :objectives])

  # A player of the quest's side 5 m before `at`, looking at it (yaw 0 looks along -z).
  defp player(zone, quest, objectives, {x, y, z}, opts \\ []) do
    id = 78_000 + System.unique_integer([:positive])
    on_exit(fn -> MemoryStore.reset(id) end)

    if quest,
      do:
        MemoryStore.save_quest(id, %{
          id: quest,
          state: opts[:state] || 1,
          flags: 2,
          objectives: objectives,
          reset: nil
        })

    conn = connection()

    guid =
      enter(zone, conn,
        id: id,
        position: {x, y, z + 5.0},
        health: 100_000,
        character: [
          level: 50,
          class: 5,
          faction_id: opts[:faction] || @sides[quest].faction,
          world_zone_id: 2890
        ]
      )

    {id, guid, conn}
  end

  # A captive of one of `kinds` with no other of them within 14 m.
  defp captive(zone, kinds) do
    all = Enum.flat_map(@dominion ++ @exiles, &creatures_of(zone, &1, @middle, 400.0))

    alone =
      Enum.find(all, fn %{entity: e} ->
        e.creature_id in kinds and
          Enum.all?(
            all,
            &(&1.entity.guid == e.guid or distance(&1.entity.position, e.position) > 14.0)
          )
      end)

    assert alone, "no captive of #{inspect(kinds)} stands alone"
    {alone.entity.guid, alone.entity.position}
  end

  defp distance({a, b, c}, {x, y, z}), do: :math.sqrt((a - x) ** 2 + (b - y) ** 2 + (c - z) ** 2)

  defp focus(zone, guid, quest, target \\ 0),
    do:
      Instance.cast_objective_ability(zone, guid, %{
        spell4_id: @sides[quest].spell,
        target_id: target,
        client_cast_id: System.unique_integer([:positive])
      })

  defp thanks(zone, unit),
    do: for({_, {:say, ^unit, {:text_id, text}}} <- actions(zone), do: text)

  test "the ability is the button of the rescue step on the tracker, from the accept on, and in a log begun before it" do
    for {quest, side} <- @sides,
        objectives <- [[0, 0, 0, 0, 0], [1, 1, 0, 0, 0], [1, 1, 8, 9, 0]] do
      log = QuestLog.new([%{id: quest, state: 1, objectives: objectives}])
      assert MapSet.member?(Abilities.wanted(log), {side.spell, side.free})
      done = QuestLog.new([%{id: quest, state: 1, objectives: [1, 1, 9, 0, 0]}])
      refute MapSet.member?(Abilities.wanted(done), {side.spell, side.free})
    end

    assert ZoneAbilities.anywhere?(56_427) and ZoneAbilities.anywhere?(60_935)
  end

  test "each captive's thanks are texts of the client's" do
    for {creature, texts} <- PsychicRescue.thanks() do
      assert creature in (@dominion ++ @exiles)
      assert texts != [] and Enum.all?(texts, &(BezgelorData.Names.text(&1) not in [nil, ""]))
    end
  end

  test "a captive is its own side's friend, whatever the other side's quest asks" do
    for {quest, side} <- @sides, creature <- side.own ++ side.other do
      captive = %{
        type: :creature,
        creature_id: creature,
        faction: if(creature in @dominion, do: 1250, else: 1251)
      }

      player = %{type: :player, guid: 1, faction: side.faction, reputation: %{}}
      pet = %{type: :creature, guid: 2, owner_guid: 1, faction: side.faction, reputation: %{}}
      fights? = creature in side.other

      assert Faction.units_hostile?(player, captive) == fights?,
             "#{quest}: player against #{creature}"

      assert Faction.units_hostile?(pet, captive) == fights?, "#{quest}: pet against #{creature}"
    end
  end

  test "enough captives of each side stand in the Mind for two players at once" do
    {:ok, zone} = BezgelorData.Store.get_creature_spawns(1061)

    for kinds <- [@dominion, @exiles] do
      places = for s <- zone.creature_spawns, s.creature_id in kinds, do: place(s.position)
      assert length(places) >= 18
      # (in the cave under the Hollow Trail)
      assert Enum.all?(places, fn {_x, y, z} -> y < -1200.0 and z < -5600.0 and z > -6050.0 end)
    end
  end

  defp place([x, y, z]), do: {x, y, z}
  defp place({x, y, z}), do: {x, y, z}

  for quest <- [9063, 9122] do
    test "#{quest}: the ability frees a captive of the player's own: counted, thankful, gone after ten seconds" do
      zone = zone()
      quest = unquote(quest)
      {unit, at} = captive(zone, @sides[quest].own)
      {id, guid, conn} = player(zone, quest, [1, 1, 0, 0, 0], at)
      view(unit, conn)

      [creature] =
        Enum.filter(
          creatures_of(zone, creature_id(zone, unit), at, 1.0),
          &(&1.entity.guid == unit)
        )

      assert [%{spell4_id: 70_359}] = ServerEntityCreate.from_creature(creature).spell_inits

      pressed = System.monotonic_time(:millisecond)
      focus(zone, guid, quest)
      await_spell_start(@sides[quest].spell)
      assert eventually(fn -> steps(id, quest) == [1, 1, 1, 0, 0] end, 4_000)

      # The bondage goes for who sees it, and for who comes now.
      cast = StandingSpells.cast_id(unit)

      assert_receive {:sent, :server_spell_buff_remove, <<^cast::little-32, _::binary>>, :ok},
                     1_000

      freed = state(zone).zone_creatures.creatures[unit]
      assert ServerEntityCreate.from_creature(freed).spell_inits == []

      assert eventually(fn -> thanks(zone, unit) != [] end, 3_000)
      assert [text] = thanks(zone, unit)
      assert text in PsychicRescue.thanks()[creature.entity.creature_id]

      # Still there for the one who freed it, then gone for everybody.
      refute MapSet.member?(Instance.hidden_units(zone, guid), unit)

      assert Enum.any?(
               creatures_of(zone, creature.entity.creature_id, at, 1.0),
               &(&1.entity.guid == unit)
             )

      assert eventually(
               fn ->
                 not Enum.any?(
                   creatures_of(zone, creature.entity.creature_id, at, 1.0),
                   &(&1.entity.guid == unit)
                 )
               end,
               12_000
             )

      assert System.monotonic_time(:millisecond) - pressed >= 10_000
      assert script_errors(zone) == []

      # And back in its bondage.
      send(GenServer.whereis(Instance.via_tuple(elem(zone, 0), elem(zone, 1))), {:respawn_creature, unit})

      assert eventually(
               fn ->
                 back = state(zone).zone_creatures.creatures[unit]

                 back.ai.state != :dead and
                   match?([%{spell4_id: 70_359}], ServerEntityCreate.from_creature(back).spell_inits)
               end,
               5_000
             )
    end
  end

  test "a captive counts once for each player, also for two who free it together, and thanks once" do
    zone = zone()
    {unit, {x, y, z} = at} = captive(zone, @dominion)
    {one, first, _} = player(zone, 9063, [1, 1, 0, 0, 0], at)
    {two, second, _} = player(zone, 9063, [1, 1, 3, 0, 0], {x, y, z - 1.0})
    focus(zone, first, 9063)
    focus(zone, second, 9063)

    assert eventually(
             fn ->
               steps(one, 9063) == [1, 1, 1, 0, 0] and steps(two, 9063) == [1, 1, 4, 0, 0]
             end,
             5_000
           )

    # (the ability is ready again after 5 s)
    Process.sleep(5_200)
    collect_packets(50)
    focus(zone, first, 9063)
    await_spell_start(56_427)
    Process.sleep(2_500)
    assert steps(one, 9063) == [1, 1, 1, 0, 0]
    assert length(thanks(zone, unit)) == 1
  end

  test "the ability leaves the other side's captives and hurts nobody" do
    zone = zone()
    {unit, at} = captive(zone, @exiles)
    {id, guid, _} = player(zone, 9063, [1, 1, 0, 0, 0], at)
    focus(zone, guid, 9063, unit)
    await_spell_start(56_427)
    Process.sleep(2_500)
    assert steps(id, 9063) == [1, 1, 0, 0, 0]

    assert %{entity: %{health: health, max_health: health}, ai: %{state: :idle}} =
             state(zone).zone_creatures.creatures[unit]

    assert thanks(zone, unit) == []
  end

  test "a selected captive still in bondage neither thanks nor reserves a later rescue" do
    zone = zone()
    {unit, at} = captive(zone, @exiles)
    {_id, guid, _} = player(zone, 9063, [1, 1, 0, 0, 0], at)
    key = {:spell, 56_427, PsychicRescue}
    ctx = BezgelorWorld.Script.Context.new(state(zone), key, nil, %{}, nil, %{}, 0)

    assert %{alive?: true, thawed?: false} = BezgelorWorld.Script.Context.creature(ctx, unit)
    assert {[], empty} = PsychicRescue.on_cast(guid, 56_427, [unit], ctx)
    assert empty == %{}
  end

  test "the ninth says nothing, for the Globellum speaks" do
    zone = zone()
    {unit, at} = captive(zone, @exiles)
    {id, guid, _} = player(zone, 9122, [1, 1, 8, 0, 0], at)
    focus(zone, guid, 9122)
    assert eventually(fn -> steps(id, 9122) == [1, 1, 9, 0, 0] end, 4_000)
    Process.sleep(2_200)
    assert thanks(zone, unit) == []
  end

  test "one of the other side falls without fighting back, counts and leaves nothing" do
    zone = zone()
    {unit, at} = captive(zone, @exiles)
    {id, guid, _} = player(zone, 9063, [1, 1, 0, 0, 0], at)
    damage(zone, unit, guid, 1)
    Process.sleep(500)
    assert %{ai: %{state: :idle}} = state(zone).zone_creatures.creatures[unit]
    assert %{script_flags: %{no_loot: true}} = state(zone).zone_creatures.creatures[unit]
    damage(zone, unit, guid, 1_000_000)
    assert eventually(fn -> steps(id, 9063) == [1, 1, 0, 1, 0] end, 3_000)
  end

  describe "the portal in the camp" do
    # {quest, faction, where it stands}
    @camps [{9063, 166, 41_667}, {9122, 167, 42_126}]

    defp marker(id) do
      {:ok, l} = BezgelorData.Store.get_world_location(id)
      {l.position0 / 1, l.position1 / 1, l.position2 / 1}
    end

    defp portal(zone, marker) do
      assert [%{entity: %{guid: guid}}] = creatures_of(zone, @portal, marker(marker), 2.0)
      guid
    end

    test "it is there for who has opened it, and stays after the hand-in" do
      zone = zone()

      for {quest, faction, marker} <- @camps do
        unit = portal(zone, marker)

        for {objectives, state, there?} <- [
              {[0, 0, 0, 0, 0], 1, false},
              {[1, 0, 0, 0, 0], 1, true},
              {[1, 1, 0, 0, 0], 1, true},
              {[1, 1, 9, 9, 1], 2, true},
              {[1, 1, 9, 9, 1], 3, true}
            ] do
          {_id, guid, _} = player(zone, quest, objectives, marker(marker), state: state)

          assert MapSet.member?(gated(zone, guid), unit) != there?,
                 "#{quest} #{inspect(objectives)} #{state}"
        end

        {_id, guid, _} = player(zone, nil, nil, marker(marker), faction: faction)
        assert MapSet.member?(gated(zone, guid), unit)
      end
    end

    test "those in the Mind are there for everybody" do
      zone = zone()
      {_id, guid, _} = player(zone, nil, nil, marker(42_113), faction: 167)

      for marker <- [41_631, 42_113, 42_117],
          do: refute(MapSet.member?(gated(zone, guid), portal(zone, marker)))
    end

    defp gated(zone, guid), do: state(zone).player_info[guid].gated_units
  end

  defp creature_id(zone, unit), do: state(zone).zone_creatures.creatures[unit].entity.creature_id
end
