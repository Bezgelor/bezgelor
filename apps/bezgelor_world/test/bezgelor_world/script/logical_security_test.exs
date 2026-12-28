defmodule BezgelorWorld.LogicalSecurityTest do
  @moduledoc """
  Logical Security (9282 Dominion, 9839 Exile; GitHub #2744): after the talk with the Caretaker nothing asked the
  security questions. `Scripts.LogicalSecurity` opens the five yes/no windows in order, and the right answers do the
  quest's last steps; a wrong one kills and asks nothing more until the player comes back.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Store
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Quest.{Info, MemoryStore, ObjectiveRules}
  alias BezgelorWorld.Scripts.LogicalSecurity

  @site {4861.476, -972.026, -4015.235}
  @away {4961.476, -972.026, -4015.235}
  @health 10_000
  @started 3
  @yes 1
  @no 0

  setup do
    MemoryStore.reset(7701)
    on_exit(fn -> MemoryStore.reset(7701) end)
    {:ok, zone: start_zone(scripts: [{:map, :all, LogicalSecurity, nil}])}
  end

  defp hold(quest, objectives),
    do:
      MemoryStore.save_quest(7701, %{
        id: quest,
        state: 1,
        flags: 0,
        objectives: objectives,
        reset: nil
      })

  defp stand(zone, position),
    do: enter(zone, connection(), position: position, character: %{level: 50}, health: @health)

  defp await_question(spell4_id) do
    {:ok, cast_id, _} =
      spell4_id |> await_spell_start(5_000) |> PacketReader.new() |> PacketReader.read_uint32()

    cast_id
  end

  defp answer(zone, player, cast_id, answer) do
    Instance.client_side_interaction(zone, player, cast_id, @started)
    Instance.client_side_interaction(zone, player, cast_id, answer)
  end

  defp started_spell(data) do
    {:ok, _cast_id, r} = PacketReader.read_uint32(PacketReader.new(data))
    {:ok, spell4_id, _} = PacketReader.read_bits(r, 18)
    spell4_id
  end

  defp saved(quest), do: get_in(MemoryStore.dump(7701), [:quests, quest])

  defp code(:yes), do: @yes
  defp code(:no), do: @no

  defp advanced(zone),
    do: for({_, {:advance_objective, _, objective, 1}} <- actions(zone), do: objective)

  defp hurt?(zone), do: Enum.any?(actions(zone), &match?({_, {:hurt, _, _, _}}, &1))

  test "the questions are the client's yes/no windows, and no step of theirs has another way" do
    for {{spell4_id, _right}, csi} <- Enum.zip(LogicalSecurity.questions(), 1130..1134) do
      {:ok, spell4} = Store.get(:spells, spell4_id)

      assert %{id: ^csi, interactionType: 4} =
               BezgelorWorld.Zone.ClientSideInteractions.row(spell4)
    end

    for quest <- [9282, 9839] do
      {:ok, info} = Info.get(quest)
      for o <- Enum.drop(info.objectives, 1), do: refute(ObjectiveRules.location_objective?(o))
    end
  end

  for {quest, steps} <- [{9282, [18_311, 17_753, 18_312]}, {9839, [18_820, 18_821, 18_822]}] do
    test "#{quest}: five right answers do the rest of the quest", %{zone: zone} do
      hold(unquote(quest), [1, 0, 0, 0])
      player = stand(zone, @site)

      for {spell4_id, right} <- LogicalSecurity.questions(),
          do: answer(zone, player, await_question(spell4_id), code(right))

      assert eventually(fn -> advanced(zone) == unquote(steps) end, 3_000), inspect(actions(zone))
      refute hurt?(zone)

      assert eventually(fn -> match?(%{state: 2}, saved(unquote(quest))) end, 3_000),
             "the quest is not achieved: #{inspect(saved(unquote(quest)))}"

      assert script_errors(zone) == []
    end
  end

  # The "pass" step takes the Caretaker who asks (57123) out of the player's view and brings the one who takes the quest
  # in (63232), so he says the line: the client is not sent the first one any more.
  @tag timeout: 180_000
  test "the player hears that access is granted, from the Caretaker they see then" do
    zone =
      start_zone(
        world_id: 1061,
        instance_id: 863_000 + System.unique_integer([:positive]),
        scripts: [{:map, :all, LogicalSecurity, nil}],
        load_timeout: 60_000
      )

    hold(9839, [1, 0, 0, 0])
    player = stand(zone, @site)
    [receiver] = creatures_of(zone, 63_232, @site, 10.0)

    for {spell4_id, right} <- LogicalSecurity.questions(),
        do: answer(zone, player, await_question(spell4_id), code(right))

    lines =
      for {:server_story_text_unit, data} <- collect_packets_for(3_000) do
        {:ok, text_id, r} = PacketReader.read_bits(PacketReader.new(data), 32)
        {:ok, _random_line, r} = PacketReader.read_bits(r, 32)
        {:ok, _actors, r} = PacketReader.read_bits(r, 8)
        {:ok, unit_id, _} = PacketReader.read_bits(r, 32)
        {text_id, unit_id}
      end

    assert {591_803, receiver.entity.guid} in lines, inspect(lines)
    assert script_errors(zone) == []
  end

  test "a wrong answer at any question kills and asks no more", %{zone: zone} do
    hold(9282, [1, 1, 0, 0])
    player = stand(zone, @site)
    [{first, :no}, {second, :no} | _] = LogicalSecurity.questions()
    answer(zone, player, await_question(first), @no)
    answer(zone, player, await_question(second), @yes)

    assert eventually(fn -> hurt?(zone) end, 3_000)

    assert eventually(
             fn -> match?({:ok, %{health: 0}}, Instance.get_entity(zone, player)) end,
             3_000
           )

    refute 17_753 in advanced(zone)
    asked = for {:server_spell_start, data} <- collect_packets_for(2_500), do: started_spell(data)
    assert Enum.filter(asked, &List.keymember?(LogicalSecurity.questions(), &1, 0)) == []
    assert script_errors(zone) == []
  end

  test "a question whose window an interruption closed is asked again, without a penalty", %{
    zone: zone
  } do
    hold(9282, [1, 1, 0, 0])
    player = stand(zone, @site)
    [{first, :no}, {second, :no} | _] = LogicalSecurity.questions()
    answer(zone, player, await_question(first), @no)
    cast_id = await_question(second)

    {world_id, instance_id} = zone

    :sys.replace_state(Instance.via_tuple(world_id, instance_id), fn state ->
      update_in(
        state.player_info[player].caster,
        &%{&1 | pending: Map.delete(&1.pending, cast_id)}
      )
    end)

    again = await_question(second)
    assert again != cast_id
    answer(zone, player, again, @no)
    await_question(elem(Enum.at(LogicalSecurity.questions(), 2), 0))
    refute hurt?(zone)
    assert script_errors(zone) == []
  end

  test "nothing is asked before the talk, or far from the Caretaker", %{zone: zone} do
    hold(9282, [0, 0, 0, 0])
    stand(zone, @site)
    Process.sleep(2_500)
    assert advanced(zone) == []
  end

  test "nothing is asked of a holder who stands elsewhere", %{zone: zone} do
    hold(9282, [1, 0, 0, 0])
    stand(zone, @away)
    Process.sleep(2_500)
    assert advanced(zone) == []
  end
end
