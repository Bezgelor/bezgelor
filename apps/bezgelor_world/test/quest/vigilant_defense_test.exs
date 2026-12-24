defmodule BezgelorWorld.Quest.VigilantDefenseTest do
  @moduledoc """
  "A Vigilant Defense" (6648, Ellevar, Dominion, #2764): lighting the Rescue Flare starts five waves of dagun who go for
  the injured defenders it brings in. Its last step was done by walking to its marker, with no enemy. From a recording of
  the released game (Ghost Ravenstorm, https://www.youtube.com/watch?v=jI__2rhHVUw&t=16728).
  """
  use BezgelorWorld.ScriptCase, async: false

  @moduletag timeout: 480_000

  alias BezgelorData.QuestHoldouts
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Spell.CastMethod

  @quest 6648
  @step 10_318
  @event 293
  @ellevar 22
  @flare 35_857
  @vacuna 31_660
  @prowler 31_690
  @hunter 31_691
  @packleader 31_930
  @defenders [35_859, 35_860, 35_861, 35_862]
  # (the step's marker, WorldLocation2 23563)
  @marker {-2191.2, -734.71, -3229.42}
  @success 9
  @patience 30_000

  setup do
    id = 97_000 + 10 * System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    # (the map scripts of the world as production binds them)
    scripts =
      for({module, args} <- Registry.lookup(:map, @ellevar), do: {:map, :all, module, args}) ++
        for {module, args} <- Registry.lookup(:creature, @vacuna),
            do: {:creature, [@vacuna], module, args}

    # (an instance of its own; the world's spawns take a loaded machine more than the default wait)
    zone =
      start_zone(
        world_id: @ellevar,
        instance_id: 860_000 + System.unique_integer([:positive]),
        scripts: scripts,
        load_timeout: 240_000
      )

    {:ok, id: id, zone: zone}
  end

  test "nothing starts before the flare is lit; then the injured and five waves come, the marker does not do the step, and the last death does",
       %{id: id, zone: zone} do
    guid = ready(zone, id, [1, 0, 0])
    Instance.player_moved(zone, guid, @marker, nil)
    Process.sleep(2_500)
    assert objectives(id) == [1, 0, 0]
    refute_received {:sent, :server_path_soldier_holdout_status, _, _}
    # ("[Holdout Buff] Vigor", in the player's buffs on the recording)
    assert plan().vigor?

    since = System.system_time(:millisecond)
    light(zone, guid)

    # (it burns for 8 s, then goes out; the script also puts it out once as the zone loads)
    burns = fn ->
      for %{action: {:keep_stand_state, {:creature_id, 35_857}, look}, at: at} <-
            Enum.reverse(Instance.scripts(zone, :log)),
          at >= since,
          do: {look, at}
    end

    assert eventually(fn -> length(burns.()) == 2 end, @patience)
    assert [{10, lit}, {0, out}] = burns.()
    # (later on a loaded machine, never sooner)
    assert out - lit >= 7_900

    # (off the marker and on it again, with the step the one to do: the marker used to do it)
    {x, y, z} = @marker
    Instance.player_moved(zone, guid, {x + 20.0, y, z}, nil)
    Instance.player_moved(zone, guid, @marker, nil)

    for {wave, expected} <- [
          {0, %{@prowler => 2}},
          {1, %{@prowler => 2}},
          {2, %{@prowler => 1, @hunter => 1}},
          {3, %{@prowler => 1, @hunter => 1}},
          {4, %{@packleader => 1}}
        ] do
      assert next_wave() == {@event, wave}
      units = attackers(zone, expected |> Map.values() |> Enum.sum())
      assert Enum.frequencies_by(units, & &1.entity.creature_id) == expected
      assert objectives(id) == [1, 1, 0]

      if wave == 0,
        do: assert(Enum.sort(for d <- defenders(zone), do: d.entity.creature_id) == @defenders)

      for c <- units, do: damage(zone, c.entity.guid, guid, 100_000_000)
    end

    assert ending() == {@event, @success}
    assert eventually(fn -> objectives(id) == [1, 1, 1] end, @patience), inspect(objectives(id))
    assert_action(zone, {:say, {:creature_id, _}, {:line, 324_678}}, @patience)

    # (they run off to the west, and the run is over then)
    {_, _, _} = to = plan().defend_leave.to
    assert_action(zone, {:move_to, _, ^to, _}, @patience)
    assert eventually(fn -> defenders(zone) == [] end, @patience)
    assert script_errors(zone) == []
  end

  test "Vacuna says her two lines as she is talked to, and none once the flare is lit", %{
    id: id,
    zone: zone
  } do
    guid = ready(zone, id, [0, 0, 0])
    [vacuna] = creatures_of(zone, @vacuna, @marker, 60.0)
    unit = vacuna.entity.guid
    Instance.player_moved(zone, guid, vacuna.entity.position, nil)
    Instance.entity_interact(zone, guid, unit)
    assert_action(zone, {:say, ^unit, {:text_id, 324_682}}, @patience)
    assert_action(zone, {:timer, :still_out_there, 6_000, ^unit}, @patience)
    assert_action(zone, {:say, ^unit, {:text_id, 324_688}}, @patience)
    assert eventually(fn -> objectives(id) == [1, 0, 0] end, @patience)

    light(zone, guid)
    assert eventually(fn -> objectives(id) == [1, 1, 0] end, @patience)
    Instance.entity_interact(zone, guid, unit)
    Process.sleep(500)
    says = for {_, {:say, ^unit, _} = say} <- actions(zone), do: say
    assert length(says) == 2
  end

  test "the chua, who has the longest way, is at the place the recording has it, and kneels", %{
    id: id,
    zone: zone
  } do
    guid = ready(zone, id, [1, 0, 0])
    light(zone, guid)
    %{defend: creatures, defend_at: places, defend_arrive: %{from: from, pose: pose}} = plan()

    ways = for {a, b} <- Enum.zip(from, places), do: distance(a, b)
    assert Enum.at(creatures, Enum.find_index(ways, &(&1 == Enum.max(ways)))) == 35_861

    assert eventually(
             fn ->
               kneeling =
                 for d <- defenders(zone),
                     Enum.any?(Map.get(d, :auras, %{}), fn {_, a} -> a.spell4_id == pose end),
                     do: d

               length(kneeling) == 4 and kneeling
             end,
             @patience
           )

    for d <- defenders(zone) do
      i = Enum.find_index(creatures, &(&1 == d.entity.creature_id))
      assert distance(d.entity.position, Enum.at(places, i)) < 0.5
    end

    # (nobody stops the first wave: it goes for them, not for the player at the flare, and swings from beside them)
    swing = fn ->
      Enum.find_value(actions(zone), fn
        {"PathHoldout", {:cast, attacker, _, target}} -> {attacker, target}
        _ -> nil
      end)
    end

    assert {attacker, target} = eventually(swing, @patience)
    assert %{entity: %{position: at}} = Enum.find(defenders(zone), &(&1.entity.guid == target))

    assert %{entity: %{position: from}} =
             Enum.find(attackers(zone, 2), &(&1.entity.guid == attacker))

    assert distance(from, at) < 4.0
  end

  test "they come in hurt, the fourth wave opens with the cone and the Packleader with the strip" do
    %{defend: creatures, defend_health: health, defend_attacked: attacked, waves: waves} = plan()

    assert Enum.zip(creatures, health) == [
             {35_862, 0.71},
             {35_859, 0.76},
             {35_861, 0.77},
             {35_860, 0.71}
           ]

    for %{creature_id: creature, spell: spell, shares: shares} = opener <- attacked.spells do
      assert spell == if(creature == @packleader, do: 34_565, else: 34_564)
      {:ok, spell4} = BezgelorData.get_spell(spell)
      steps = CastMethod.schedule(spell4, spell4.cast_time).steps
      assert length(shares) <= length(steps)

      # (each comes in a wave it opens in)
      come =
        for {%{spawns: spawns}, i} <- Enum.with_index(waves, 1), {^creature, _} <- spawns, do: i

      assert Enum.any?(come, &(opener.waves == nil or &1 in opener.waves))
      if creature != @packleader, do: assert(opener.waves in [[2], [4]])
    end

    # (one of the second wave's opens with the cone, which hurts nobody)
    assert [%{shares: shares, of_wave: 1}] = Enum.filter(attacked.spells, &(&1.waves == [2]))
    assert Enum.all?(shares, &(&1 == 0))
  end

  defp plan, do: QuestHoldouts.get(@step)

  defp ready(zone, id, progress) do
    MemoryStore.save_quest(id, %{
      id: @quest,
      state: 1,
      flags: 2,
      objectives: progress,
      checklist: %{},
      reset: nil
    })

    guid =
      enter(zone, connection(),
        id: id,
        position: @marker,
        character: [level: 14, race: 5, faction_id: 166],
        health: 5_000_000
      )

    :ok = BezgelorWorld.GodMode.set(guid, true)
    on_exit(fn -> BezgelorWorld.GodMode.set(guid, false) end)
    guid
  end

  defp light(zone, guid) do
    [flare] = creatures_of(zone, @flare, @marker, 10.0)
    Instance.activate_unit(zone, guid, flare.entity.guid)
    assert eventually(fn -> script(zone, "PathHoldout") end, @patience)
  end

  # The wave's living attackers, once all are there (not the dagun who live there: those respawn).
  defp attackers(zone, count) do
    here = fn ->
      for creature <- [@prowler, @hunter, @packleader],
          c <- creatures_of(zone, creature, @marker, 100.0),
          c.entity.health > 0,
          c.spawn_def[:respawn_time_ms] in [0, nil],
          do: c
    end

    assert eventually(fn -> length(here.()) == count end, @patience),
           "#{length(here.())} of #{count}"

    here.()
  end

  defp defenders(zone),
    do:
      for(
        id <- @defenders,
        c <- creatures_of(zone, id, @marker, 100.0),
        c.entity.health > 0,
        do: c
      )

  defp objectives(id),
    do: Enum.find_value(MemoryStore.load(id), &(&1.id == @quest && &1.objectives))

  defp next_wave do
    r = PacketReader.new(await_packet(:server_path_soldier_hold_out_next_wave, 60_000))
    {:ok, event, r} = PacketReader.read_bits(r, 14)
    {:ok, wave, _} = PacketReader.read_bits(r, 32)
    {event, wave}
  end

  defp ending do
    r = PacketReader.new(await_packet(:server_path_soldier_holdout_end, @patience))
    {:ok, event, r} = PacketReader.read_bits(r, 14)
    {:ok, reason, _} = PacketReader.read_bits(r, 32)
    {event, reason}
  end

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) ** 2 + (y1 - y2) ** 2 + (z1 - z2) ** 2)
end
