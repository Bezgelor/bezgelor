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

  # A zone with a creature of the step 5 m in front of a player (who faces -Z) in `area` with the blaster's step open:
  # `{zone, guid, the creature's health}`.
  defp face_a_peep(quest, step, area) do
    zone = start_zone(scripts: [{:map, :all, Placer, nil}])
    {x, y, z} = @at
    name = Enum.find(script_list(zone), &(inspect(&1) =~ "Placer")).name
    trigger(zone, name, :on_signal, [:place, {@peep, {x, y, z - 5.0}}])
    assert eventually(fn -> creatures_of(zone, @peep, @at) != [] end, 2_000)
    [%{entity: %{max_health: health, guid: peep}}] = creatures_of(zone, @peep, @at)
    # (No lucky deflect: neither the rating's nor the base chance. And it waits: the blaster's cone (TelegraphDamage 2752)
    # starts 3 m in front of the player, and a creature that comes nearer in the 5 s of the cast stands inside of that.)
    Instance.update_creature(zone, peep, fn c ->
      Map.put(%{c | entity: Map.put(c.entity, :properties, %{33 => 0.0, 101 => 0.0})}, :script_flags, %{passive: true})
    end)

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
      enter(zone, connection(),
        id: id,
        position: @at,
        character: [level: 50, world_zone_id: area],
        health: 200_000
      )

    collect_packets(200)
    {zone, guid, health}
  end

  defp shoot(zone, guid, blaster),
    do:
      Instance.cast_objective_ability(zone, guid, %{
        spell4_id: blaster,
        target_id: 0,
        client_cast_id: 7
      })

  defp health_left(zone) do
    case creatures_of(zone, @peep, @at) do
      [%{entity: now}] -> now.health
      [] -> 0
    end
  end

  test "a shot takes half and a tenth of the health of a creature of the step as a critical hit, less its armor" do
    for {quest, step, blaster} <- @quests do
      # (4223, an area of the quest's zone 2067)
      {zone, guid, health} = face_a_peep(quest, step, 4223)
      shoot(zone, guid, blaster)

      # The cast's third phase is 5 s after its start. More than 40 %: the tenth every creature takes is not enough.
      assert eventually(fn -> health_left(zone) <= health * 0.6 end, 12_000)
    end
  end

  test "the blaster fires in Southern Grimvault only" do
    for {_quest, _step, blaster} <- @quests do
      # The zone itself, and every area with a map marker of the step.
      for area <- [2067, 2082, 4223, 4224, 2175], do: assert(Abilities.fires_in?(blaster, area))
      # The rest of Grimvault, Western Grimvault, Thayd, and ground no map knows.
      for area <- [2033, 2121, 122, nil], do: refute(Abilities.fires_in?(blaster, area))
    end

    # Another quest's ability has no such limit.
    assert Abilities.fires_in?(28_343, nil)
  end

  test "a shot in Western Grimvault is refused and hits nothing" do
    [{quest, step, blaster} | _] = @quests
    {zone, guid, health} = face_a_peep(quest, step, 2121)
    shoot(zone, guid, blaster)
    # The refusal names the press (client_cast_id 7).
    assert {:ok, 7, _} =
             :server_spell_cast_result
             |> await_packet()
             |> PacketReader.new()
             |> PacketReader.read_bits(32)

    # (the hit would land 5 s after the cast's start)
    collect_packets_for(6_000)
    assert health_left(zone) == health
  end
end
