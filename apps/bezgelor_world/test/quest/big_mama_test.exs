defmodule BezgelorWorld.Quest.BigMamaTest.Placer do
  @moduledoc false
  use BezgelorWorld.Script, map: 0

  @impl true
  def on_signal(:place, {creature, position}, _ctx), do: [{:spawn, creature, position, []}]
  def on_signal(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.Quest.BigMamaTest do
  @moduledoc """
  "I Shall Call Her..." (Quest2 7668, 8058; GitHub #4060), Southern Grimvault: the "Big Mama" Blaster (Spell4 41085, 41925) is
  on the tracker for the step that asks for it, once its parts and its ammunition are collected.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.PacketReader
  alias BezgelorProtocol.Packets.World.ServerQuestSpellShortcut
  alias BezgelorWorld.Quest.{Abilities, Info, MemoryStore, QuestLog}
  alias BezgelorWorld.Quest.BigMamaTest.Placer

  # {quest, the step with the blaster, the blaster}
  @quests [{7668, 14_232, 41_085}, {8058, 14_583, 41_925}]
  # A creature of the step's TargetGroup 12709.
  @peep 37_962
  @at {4650.0, -939.0, -700.0}

  # The progress of `quest` with the steps before the blaster's done, and `shots` in that one.
  defp objectives(quest, step, shots) do
    {:ok, info} = Info.get(quest)
    assert List.last(info.objectives).id == step
    done = info.objectives |> Enum.drop(-1) |> Enum.map(&Info.max_progress/1)
    done ++ [shots]
  end

  defp log(quest, state, objectives),
    do: QuestLog.new([%{id: quest, state: state, flags: 2, objectives: objectives, reset: nil}])

  defp shortcuts(log) do
    for {:player, :server_quest_spell_shortcut, data} <-
          Abilities.packets(MapSet.new(), Abilities.wanted(log)) do
      {:ok, spell, reader} = PacketReader.read_bits(PacketReader.new(data), 18)
      {:ok, reason, reader} = PacketReader.read_bits(reader, 3)
      {:ok, source, _reader} = PacketReader.read_bits(reader, 32)
      {spell, reason, source}
    end
  end

  test "the blaster's button comes with the last step and goes when it is done" do
    for {quest, step, blaster} <- @quests do
      open = objectives(quest, step, 0)
      button = [{blaster, ServerQuestSpellShortcut.reason_objective(), step}]
      assert shortcuts(log(quest, 1, open)) == button
      assert Abilities.allowed?(log(quest, 1, open), blaster)

      # The ammunition, the step before, is not all there.
      refute Abilities.allowed?(log(quest, 1, List.replace_at(open, -2, 0)), blaster)

      {:ok, info} = Info.get(quest)
      full = objectives(quest, step, Info.max_progress(List.last(info.objectives)))
      refute Abilities.allowed?(log(quest, 2, full), blaster)
    end
  end

  test "a shot takes more than half of the health of a creature of the step" do
    for {quest, step, blaster} <- @quests do
      zone = start_zone(scripts: [{:map, :all, Placer, nil}])
      {x, y, z} = @at
      name = Enum.find(script_list(zone), &(inspect(&1) =~ "Placer")).name
      trigger(zone, name, :on_signal, [:place, {@peep, {x + 5.0, y, z}}])
      assert eventually(fn -> creatures_of(zone, @peep, @at) != [] end, 2_000)
      [%{entity: before}] = creatures_of(zone, @peep, @at)

      id = 74_800 + System.unique_integer([:positive])
      MemoryStore.reset(id)
      on_exit(fn -> MemoryStore.reset(id) end)

      MemoryStore.save_quest(id, %{
        id: quest,
        state: 1,
        flags: 2,
        objectives: objectives(quest, step, 0),
        reset: nil
      })

      guid =
        enter(zone, connection(), id: id, position: @at, character: [level: 50], health: 200_000)

      collect_packets(200)

      Instance.cast_objective_ability(zone, guid, %{
        spell4_id: blaster,
        target_id: 0,
        client_cast_id: 7
      })

      # The cast's third phase is 5 s after its start.
      assert eventually(
               fn ->
                 case creatures_of(zone, @peep, @at) do
                   [%{entity: now}] -> now.health <= before.max_health / 2
                   [] -> true
                 end
               end,
               12_000
             )
    end
  end
end
