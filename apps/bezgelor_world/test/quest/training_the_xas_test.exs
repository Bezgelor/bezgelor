defmodule BezgelorWorld.Quest.TrainingTheXasTest do
  @moduledoc """
  GitHub #966: "Training the XAS" (4621, Galeras, XAS Forward Camp). Its second step, "Demonstrate proper weapon
  skills to the XAS Researchers" (QuestObjective 6342: ActivateEntity, data 0, count 5, TargetGroup 1624 = XAS
  Researcher 16950, 16951), could not be done: the researchers have no activate spell, gossip or prompt, so the
  client offers nothing on them (reports stood at them with the step at 0/5).

  The client's tables hold the step's tools: Spell4 26544 "Q4621 - Instruct XAS - Action Bar" is an ActionBarSet
  of ActionBarShortcutSet 131, whose three buttons are Spell4 26541 "Demonstrate Cleaning", 26542 "Demonstrate
  Loading" and 26543 "Demonstrate Aiming" (range 10 m, each a RavelSignal to retail's server script). No table
  grants 26544. The server shows bar 131 near the researchers while the step is
  open, and a demonstration at a researcher counts that researcher, once (designed,
  docs/design/designed-values.md, Quests).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.MemoryStore

  @quest 4621
  # 70 m from the nearest researcher.
  @away {5700.0, -1010.0, -2470.0}

  @cleaning 26_541
  @loading 26_542
  @aiming 26_543

  setup do
    id = 77_900 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    zone = start_zone(world_id: 51, instance_id: 862_000 + System.unique_integer([:positive]))
    {:ok, id: id, zone: zone}
  end

  test "the demonstrations bar shows near the researchers while the step is open", %{
    id: id,
    zone: zone
  } do
    guid = at_step(zone, id, [1, 0], @away)
    Instance.player_moved(zone, guid, at_researchers(), nil)
    assert {7, 131, ^guid} = bits(await_packet(:server_show_action_bar, 3_000))

    Instance.player_moved(zone, guid, @away, nil)
    assert {7, 0, 0} = bits(await_packet(:server_show_action_bar, 3_000))
  end

  test "no bar before the instructor has been spoken to", %{id: id, zone: zone} do
    _guid = at_step(zone, id, [0, 0], at_researchers())
    refute_bar()
  end

  test "a demonstration at a researcher counts that researcher once", %{id: id, zone: zone} do
    {creature_id, {x, y, z} = position} = Enum.at(researchers(), 2)
    # 1 m from this researcher; another one can stand within the demonstration's 10 m.
    guid = at_step(zone, id, [1, 0], {x + 1.0, y, z})
    researcher = unit_at(zone, creature_id, position)

    cast(zone, guid, @loading, researcher, 1)
    assert eventually(fn -> objectives(id) == [1, 1] end, 3_000), inspect(objectives(id))

    cast(zone, guid, @aiming, researcher, 2)
    Process.sleep(1_000)
    assert objectives(id) == [1, 1]
  end

  test "pressing a button of the shown bar at a researcher counts", %{id: id, zone: zone} do
    guid = at_step(zone, id, [1, 0], at_researchers())
    assert {7, 131, ^guid} = bits(await_packet(:server_show_action_bar, 3_000))
    {creature_id, position} = Enum.at(researchers(), 2)
    researcher = unit_at(zone, creature_id, position)

    # The floating bar (slot 7) shows set 131; button 0 is Demonstrate Cleaning (26541, shortcut type 6).
    assert :cast ==
             Instance.bar_button(zone, guid, %{
               set: 7,
               index: 0,
               target: researcher,
               position: nil,
               client_cast_id: 3
             })

    assert eventually(fn -> objectives(id) == [1, 1] end, 3_000), inspect(objectives(id))
  end

  test "the five researchers do the step, and the bar goes", %{id: id, zone: zone} do
    guid = at_step(zone, id, [1, 0], at_researchers())
    assert {7, 131, ^guid} = bits(await_packet(:server_show_action_bar, 3_000))

    researchers()
    |> Enum.zip([@cleaning, @loading, @aiming, @cleaning, @loading])
    |> Enum.with_index(10)
    |> Enum.each(fn {{{creature_id, {x, y, z} = position}, spell}, n} ->
      Instance.player_moved(zone, guid, {x + 1.0, y, z}, nil)
      researcher = unit_at(zone, creature_id, position)
      cast(zone, guid, spell, researcher, n)
      done = n - 9
      assert eventually(fn -> objectives(id) == [1, done] end, 3_000), inspect(objectives(id))
    end)

    Instance.player_moved(zone, guid, at_researchers(), nil)
    assert {7, 0, 0} = bits(await_packet(:server_show_action_bar, 3_000))
  end

  # GitHub #4114: the camp's other XAS Researchers have the same name on them. Near them the bar went away and a
  # demonstration counted nothing, so a player who went to them found two that counted.
  test "the other researchers of the camp count too, and the bar stays on the way to them", %{
    id: id,
    zone: zone
  } do
    {x, y, z} = other = {5657.94, -1011.01, -2481.63}
    guid = at_step(zone, id, [1, 0], {x + 1.0, y, z})
    assert {7, 131, ^guid} = bits(await_packet(:server_show_action_bar, 3_000))

    researcher = unit_at(zone, 22_025, other)
    cast(zone, guid, @cleaning, researcher, 1)
    assert eventually(fn -> objectives(id) == [1, 1] end, 3_000), inspect(objectives(id))

    cast(zone, guid, @loading, researcher, 2)
    Process.sleep(1_000)
    assert objectives(id) == [1, 1]
  end

  defp cast(zone, guid, spell4_id, target, n) do
    Instance.cast_spell(zone, guid, %{spell4_id: spell4_id, target_id: target, client_cast_id: n})
  end

  # The five researchers of the step (designed spawns, world 51).
  defp researchers do
    found =
      for s <- BezgelorWorld.DesignedSpawns.for_world(51),
          s.creature_id in [16_950, 16_951],
          s.quest_id == @quest do
        {s.creature_id, List.to_tuple(s.position)}
      end

    assert length(found) == 5
    found
  end

  # As far from a researcher as report 2544 stood, 4.3 m.
  defp at_researchers do
    {_, {x, y, z}} = Enum.at(researchers(), 2)
    {x + 4.3, y, z}
  end

  defp unit_at(zone, creature_id, position) do
    [unit | _] = creatures_of(zone, creature_id, position, 1.0)
    unit.entity.guid
  end

  defp at_step(zone, id, progress, position) do
    MemoryStore.save_quest(id, %{id: @quest, state: 1, flags: 2, objectives: progress, reset: nil})

    guid = enter(zone, connection(), id: id, position: @away, character: [level: 18])
    Instance.player_moved(zone, guid, position, nil)
    guid
  end

  defp refute_bar do
    receive do
      {:sent, :server_show_action_bar, data, _} ->
        flunk("unexpected action bar: #{inspect(bits(data))}")
    after
      500 -> :ok
    end
  end

  defp bits(bin) do
    r = BezgelorProtocol.PacketReader.new(bin)
    {:ok, set, r} = BezgelorProtocol.PacketReader.read_bits(r, 4)
    {:ok, id, r} = BezgelorProtocol.PacketReader.read_bits(r, 14)
    {:ok, unit, _} = BezgelorProtocol.PacketReader.read_bits(r, 32)
    {set, id, unit}
  end

  defp objectives(id),
    do: (id |> MemoryStore.dump() |> get_in([:quests, @quest]) || %{})[:objectives]
end
