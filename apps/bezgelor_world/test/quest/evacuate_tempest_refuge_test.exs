defmodule BezgelorWorld.Quest.EvacuateTempestRefugeTest do
  @moduledoc """
  "Evacuate Tempest Refuge" (5207): "Shout at Tempest Refuge Citizens to warn them" (QuestObjective 7562:
  ActivateEntity, count 5, TargetGroup 7619 = the citizens 21039, 21041 and 21053, none with an activate
  spell). The step's `data` is Spell4 28755 "Q5207 - Shout Evacuation Orders - Galeras - Tract 1", whose only
  effect is a RavelSignal and which no client table grants: nothing to shout with (reports 1256, 1432, 1611,
  1948). The same shape in "Burn the Brides" (7411): QuestObjective 13777, `data` Spell4 39937 "Q7411 -
  Incinerate Corpse", TargetGroup 5720.
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorWorld.CombatCase, only: [spawn_creature: 3]

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Quest.{Abilities, MemoryStore, QuestLog, ZoneAbilities}
  alias BezgelorWorld.Scripts.EvacuateTempestRefuge

  @quest 5207
  @warn 7562
  @shout 28_755
  @citizen 21_039
  @at {5137.7, -898.9, -2357.8}
  # A captured citizen on the way to the Chronicle House (creature_spawns.json).
  @captured {5135.5, -899.0, -2357.7}

  defp log(progress),
    do: QuestLog.new([%{id: @quest, state: 1, flags: 2, objectives: progress, reset: nil}])

  defp progress(id), do: (id |> MemoryStore.dump() |> get_in([:quests, @quest]))[:objectives]

  test "the shout is the ability of the step while it is open" do
    assert ZoneAbilities.spell_for(@warn) == @shout
    assert {@shout, @warn} in Abilities.wanted(log([0]))
    refute {@shout, @warn} in Abilities.wanted(log([5]))
  end

  test "Burn the Brides: Incinerate Corpse is the ability of its step" do
    assert ZoneAbilities.spell_for(13_777) == 39_937
    assert ZoneAbilities.radius(39_937) == 10.0
  end

  test "a shout beside a citizen counts that one" do
    id = 74_800 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    MemoryStore.save_quest(id, %{id: @quest, state: 1, flags: 2, objectives: [0], reset: nil})
    {world_id, 1} = zone = start_zone()
    spawn_creature(world_id, @at, creature_id: @citizen, faction: 219)

    {x, y, z} = @at
    guid = enter(zone, connection(), id: id, position: {x + 3.0, y, z}, character: [level: 15])
    collect_packets(200)

    Instance.cast_objective_ability(zone, guid, %{
      spell4_id: @shout,
      target_id: 0,
      client_cast_id: 7
    })

    assert eventually(fn -> match?([n] when n > 0, progress(id)) end, 8_000)
  end

  # Issue 1475: the citizen was gone at once. A captured one, with the town around it.
  test "the citizen shouted at answers, runs for the Chronicle House and is gone, for this player alone" do
    id = 74_900 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    MemoryStore.save_quest(id, %{id: @quest, state: 1, flags: 2, objectives: [0], reset: nil})

    zone =
      start_zone(
        world_id: 51,
        instance_id: 864_000 + System.unique_integer([:positive]),
        scripts: [{:spell, [@shout], EvacuateTempestRefuge, nil}]
      )

    [captured] = creatures_of(zone, @citizen, @captured, 2.0)
    unit = captured.entity.guid
    {x, y, z} = @captured
    guid = enter(zone, connection(), id: id, position: {x + 2.0, y, z}, character: [level: 15])
    collect_packets(200)
    shout(zone, guid)

    # The runner stands where the citizen stood, in the citizen's looks, shown to this player only.
    assert [runner] = eventually(fn -> some(runners(zone, unit)) end, 3_000)
    assert runner.spawn_def.only_for == guid
    assert runner.entity.display_info == captured.entity.display_info
    assert distance(runner.entity.position, @captured) < 1.0
    assert_receive {:connection_message, {:hide_creature, ^unit}}, 3_000
    assert eventually(fn -> match?([n] when n > 0, progress(id)) end, 3_000)

    texts =
      for id <- EvacuateTempestRefuge.lines(), {:ok, text} = BezgelorData.get_text(id), do: text

    assert length(texts) == 4
    assert chat_text(await_packet(:server_chat, 3_000)) in texts

    # It runs toward the house.
    from = distance(@captured, EvacuateTempestRefuge.chronicle_house())

    assert eventually(
             fn ->
               case runners(zone, unit) do
                 [r] ->
                   distance(r.entity.position, EvacuateTempestRefuge.chronicle_house()) <
                     from - 8.0

                 _ ->
                   false
               end
             end,
             6_000
           )

    # A second shout beside it is for another citizen, and the runner goes.
    count = progress(id)
    shout(zone, guid)
    assert eventually(fn -> runners(zone, unit) == [] end, 9_000)
    assert [_] = creatures_of(zone, @citizen, @captured, 2.0)
    assert hd(progress(id)) >= hd(count)
    assert script_errors(zone) == []
  end

  test "the evacuated citizens are in the Chronicle House once the quest is achieved" do
    {:ok, defs, _designed} = BezgelorWorld.Zone.Creatures.world_spawn_defs(51)
    {hx, hy, hz} = EvacuateTempestRefuge.chronicle_house()
    evacuated = Enum.filter(defs, &(&1.creature_id in [21_051, 21_052]))
    assert length(evacuated) == 4

    for %{position: [x, y, z], creature_id: creature} <- evacuated do
      assert distance({x, y, z}, {hx, hy, hz}) < 30.0
      # (Prerequisite 6849: 5207 achieved or completed)
      assert BezgelorWorld.Zone.VisibilityGates.gate(creature) == 6_849
    end
  end

  # The copies of the citizen that run: the units of its kind that are for one player.
  defp runners(zone, unit) do
    zone
    |> creatures_of(@citizen, @captured, 80.0)
    |> Enum.filter(&(Map.get(&1.spawn_def, :only_for) != nil and &1.entity.guid != unit))
  end

  # ServerChat's text (`ServerChat.write/2`): channel 14 bits, chat id 64, three flags, the sender's realm 14 and
  # id 64, name and realm (wide strings), presence 3, then the text.
  defp chat_text(data) do
    r =
      Enum.reduce([14, 64, 3, 14, 64], PacketReader.new(data), fn bits, r ->
        {:ok, _, r} = PacketReader.read_bits(r, bits)
        r
      end)

    {:ok, _name, r} = PacketReader.read_wide_string(r)
    {:ok, _realm, r} = PacketReader.read_wide_string(r)
    {:ok, _presence, r} = PacketReader.read_bits(r, 3)
    {:ok, text, _} = PacketReader.read_wide_string(r)
    text
  end

  defp some([]), do: nil
  defp some(list), do: list

  defp shout(zone, guid) do
    Instance.cast_objective_ability(zone, guid, %{
      spell4_id: @shout,
      target_id: 0,
      client_cast_id: 7
    })
  end

  defp distance(a, b), do: BezgelorWorld.Script.Context.distance(a, b)
end
