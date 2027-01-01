defmodule BezgelorWorld.Quest.DeathbringersSwordTest do
  @moduledoc """
  "The Deathbringer's Sword" (6424, Wilderrun, both sides; GitHub #3312): the wild Torine (Faction2 1240) attack who
  carries the sword and leave alone who has handed it in to Vesta the Tamer (28335). Recorded in 2016 and 2018: red
  names on the way, "+32000 Wilderrun - Torine Sisterhood Aggressive Rep" at the hand-in, yellow names from then on.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.Packets.World.ServerReputationUpdate
  alias BezgelorWorld.Faction
  alias BezgelorWorld.Progress.{Engine, ReputationCache, ReputationOverrides}
  alias BezgelorWorld.Quest.QuestLog
  alias BezgelorWorld.Zone.PlayerQuests

  @now ~U[2026-12-25 12:00:00Z]
  @torine 1240
  # A Torine Battlemaiden (27678) as the world has her, and the class of the player.
  @battlemaiden 27_678
  @quest 6424
  @character 8_312_001

  defp engine(faction, reputations \\ %{}) do
    Engine.new(
      1,
      "Tester",
      %{level: 39, race: 1, class: 1, faction_id: faction, active_path: 0, world_id: 22},
      %{achievements: [], titles: [], active_title: 0, reputations: reputations}
    )
  end

  defp gain(engine), do: Engine.handle(engine, {:reputation_gain, @torine, 32_000, :quest}, @now)

  for side <- [166, 167] do
    test "side #{side}: the hand-in's amount makes them Neutral, and the client is sent the 32000 it showed" do
      {engine, effects} = gain(engine(unquote(side)))
      assert engine.reputation[@torine] == 0.0
      assert {:save_reputation, @torine, 0.0} in effects
      assert {:send, %ServerReputationUpdate{faction_id: @torine, value: 32_000.0}} in effects
      # Yellow, and can still be attacked.
      assert Faction.client_disposition(unquote(side), @torine, engine.reputation) == :neutral
      player = %{type: :player, faction: unquote(side), reputation: engine.reputation}

      assert Faction.units_hostile?(player, %{
               type: :creature,
               creature_id: @battlemaiden,
               faction: @torine
             })
    end
  end

  test "who handed it in before gets it once, who has it gets nothing more" do
    {engine, effects} = Engine.handle(engine(166), {:reputation_owed, @torine, 32_000}, @now)
    assert engine.reputation[@torine] == 0.0
    assert {:save_reputation, @torine, 0.0} in effects

    assert {^engine, []} = Engine.handle(engine, {:reputation_owed, @torine, 32_000}, @now)
  end

  test "a second hand-in gives nothing more and leaves them Neutral" do
    {once, _} = Engine.handle(engine(166), {:reputation_owed, @torine, 32_000}, @now)
    {twice, []} = Engine.handle(once, {:reputation_owed, @torine, 32_000}, @now)
    assert twice.reputation[@torine] == 0.0
  end

  test "the hand-in itself publishes it as owed, not as a gain" do
    events =
      published(2, &PlayerQuests.complete(&1, @quest, 0, false, %{visible_creatures: [28_335]}))

    assert {:reputation_owed, @torine, 32_000} in events
    refute Enum.any?(events, &match?({:reputation_gain, @torine, _, _}, &1))
    assert Enum.any?(events, &match?({:reputation_gain, 920, _, :quest}, &1))
  end

  test "a zone change asks for it for who has completed the quest and has no amount with them" do
    owed = {:reputation_owed, @torine, 32_000}
    on_exit(fn -> ReputationCache.delete(@character) end)

    assert owed in published(3)
    for state <- [1, 2], do: refute(owed in published(state))

    ReputationCache.put(@character, %{@torine => 0.0})
    refute owed in published(3)
  end

  test "a reset undoes it for the client, back to Reviled" do
    {engine, _} = gain(engine(166))
    {engine, :ok, effects} = Engine.command(engine, {:reset_reputation, @torine}, @now)
    refute Map.has_key?(engine.reputation, @torine)
    assert {:send, %ServerReputationUpdate{faction_id: @torine, value: -32_000.0}} in effects
  end

  test "the standing is about the wild Torine only" do
    assert ReputationOverrides.peaceful?(%{@torine => 0.0}, @torine)
    refute ReputationOverrides.peaceful?(%{@torine => -9_000.0}, @torine)
    refute ReputationOverrides.peaceful?(%{920 => 5_000.0}, @torine)
    # 1135, the Wildfall Pell beside them
    refute ReputationOverrides.peaceful?(%{@torine => 0.0}, 1135)
    # Every faction a hand-in gives such a standing with keeps the peace.
    for {_quest, given} <- BezgelorWorld.Quest.Info.unlisted_reputations(),
        {faction, _amount} <- given,
        do: assert(ReputationOverrides.peaceful?(%{faction => 0.0}, faction))

    # (tracked by the client: no override is sent)
    assert ReputationOverrides.packets(1, %{@torine => 0.0}) == []
  end

  describe "in the world" do
    setup do
      id = 83_000 + System.unique_integer([:positive])
      on_exit(fn -> ReputationCache.delete(id) end)

      zone =
        start_zone(
          world_id: 22,
          instance_id: 883_000 + System.unique_integer([:positive]),
          scripts: []
        )

      {:ok, id: id, zone: zone}
    end

    test "a wild Torine attacks who has not handed the sword in, and leaves alone who has", %{
      id: id,
      zone: zone
    } do
      pid = zone_pid(zone)
      [torine | _] = creatures_of(zone, @battlemaiden, {2473.0, -730.0, -3439.0}, 60.0)

      ReputationCache.put(id, %{@torine => 0.0})
      guid = beside(zone, id, torine)
      refute eventually(fn -> after_player?(zone, guid) end, 5_000)
      Instance.leave(zone, guid)

      ReputationCache.put(id, %{})
      guid = beside(zone, id, torine)
      assert eventually(fn -> after_player?(zone, guid) end, 8_000)
      assert zone_pid(zone) == pid
    end
  end

  # What a change of zone in Wilderrun, or `fun`, publishes to the tracker of a character with the quest in `state`: this
  # process is their tracker.
  defp published(state, fun \\ &PlayerQuests.zone_entered(&1, 22, 1405)) do
    info = %{
      character: %{id: @character, level: 39, faction_id: 166},
      quests: QuestLog.new([%{id: @quest, state: state, flags: 2, objectives: [], reset: nil}]),
      guid: 1
    }

    {:ok, _} = Registry.register(BezgelorWorld.Progress.Registry, @character, nil)
    fun.(info)
    Registry.unregister(BezgelorWorld.Progress.Registry, @character)
    received()
  end

  defp received do
    receive do
      {:progress, event} -> [event | received()]
    after
      0 -> []
    end
  end

  defp zone_pid({world_id, instance}),
    do: GenServer.whereis(Instance.via_tuple(world_id, instance))

  defp beside(zone, id, %{entity: %{position: {x, y, z}}}) do
    enter(zone, connection(),
      id: id,
      position: {x + 3.0, y, z},
      character: [level: 36, faction_id: 166],
      health: 1_000_000
    )
  end

  # Does any wild Torine nearby fight the player?
  defp after_player?(zone, guid) do
    for id <- [@battlemaiden, 27_681, 27_682, 44_793, 61_895, 61_897],
        c <- creatures_of(zone, id, {2473.0, -730.0, -3439.0}, 120.0) do
      match?(%{ai: %{state: :combat, target_guid: ^guid}}, c)
    end
    |> Enum.any?()
  end
end
