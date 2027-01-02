defmodule BezgelorWorld.Quest.SabotagedTanksTest do
  @moduledoc """
  The countdown on a sabotaged tank of "Heavy Armor" (5583, #4137), `Scripts.SabotagedTanks`, hook by hook;
  `heavy_armor_test.exs` plays it in the zone.
  """
  use ExUnit.Case, async: true

  alias BezgelorCore.{AI, Entity}

  alias BezgelorProtocol.Packets.World.{
    ServerStoryPanelCustomShow,
    ServerStoryPanelHide,
    ServerUnitInUse
  }

  alias BezgelorWorld.CreatureViewers
  alias BezgelorWorld.Script.{Context, Registry}
  alias BezgelorWorld.Scripts.SabotagedTanks
  alias BezgelorWorld.Zone.Creatures

  @sabotage 35_719
  @tank 0x4000_0001

  test "a server binds the script to the tanks' activate spell" do
    assert SabotagedTanks in for(
             {module, _args} <- Registry.lookup(:spell, @sabotage),
             do: module
           )
  end

  test "each panel closes the one before it" do
    assert {[
              {:packet, 1, %ServerStoryPanelHide{}},
              {:packet, 1, %ServerStoryPanelCustomShow{text_id: 106_576, duration_ms: 1_000}},
              {:timer, {:count, @tank, 106_578}, 1_000, 1},
              {:timer, {:count, @tank, 106_579}, 2_000, 1}
            ], %{@tank => 13_000}} = use_tank(1, %{}, 10_000) |> without_free()

    assert [
             {:packet, 1, %ServerStoryPanelHide{}},
             {:packet, 1, %ServerStoryPanelCustomShow{text_id: 106_578}}
           ] =
             SabotagedTanks.on_timer({:count, @tank, 106_578}, 1, ctx(%{}, 11_000))
  end

  test "a charged tank starts no second countdown; one whose charge went off does" do
    {_, state} = use_tank(1, %{}, 10_000)
    assert {[], ^state} = use_tank(1, state, 12_999)
    assert {[], ^state} = use_tank(2, state, 11_000)
    assert {[_ | _], %{@tank => 16_000}} = use_tank(2, state, 13_000)
  end

  test "a destroyed tank starts none and ends the one that runs" do
    assert {[], %{}} = SabotagedTanks.on_cast(1, @sabotage, [@tank], ctx(%{}, 0, 0))
    assert SabotagedTanks.on_timer({:count, @tank, 106_578}, 1, ctx(%{}, 0, 0)) == :ok
  end

  test "a cast that hit no tank starts none" do
    assert {[], %{}} = SabotagedTanks.on_cast(1, @sabotage, [], ctx(%{}, 0))
  end

  test "those who have the tank before them, and no others, are told that it is in use and that it is free" do
    # (each player's connection, a process of its own; 1 and 2 were sent the tank, 3 was not)
    [one, two, _three] =
      connections = for _ <- 1..3, do: spawn_link(fn -> Process.sleep(:infinity) end)

    for conn <- [one, two], do: CreatureViewers.add(@tank, conn)
    on_exit(fn -> for conn <- [one, two], do: CreatureViewers.remove(@tank, conn) end)
    ctx = ctx(%{}, 10_000, 916, connections)

    assert {actions, _} = SabotagedTanks.on_cast(1, @sabotage, [@tank], ctx)
    assert in_use(actions) == [{1, true}, {2, true}]
    assert in_use(SabotagedTanks.on_timer({:free, @tank}, 1, ctx)) == [{1, false}, {2, false}]
  end

  test "a tank is free again after 5 s, a destroyed one is left alone" do
    assert {actions, _} = use_tank(1, %{}, 10_000)
    assert {:timer, {:free, @tank}, 5_000, 1} in actions
    assert SabotagedTanks.on_timer({:free, @tank}, 1, ctx(%{}, 0, 0)) == :ok
  end

  defp in_use(actions),
    do:
      Enum.sort(
        for {:packet, player, %ServerUnitInUse{unit_id: @tank, in_use: in_use?}} <- actions,
            do: {player, in_use?}
      )

  defp without_free({actions, state}),
    do: {Enum.reject(actions, &match?({:timer, {:free, _}, _, _}, &1)), state}

  defp use_tank(player, state, now),
    do: SabotagedTanks.on_cast(player, @sabotage, [@tank], ctx(state, now))

  # A script context in which unit @tank is a Hellfire Tank with `health`.
  defp ctx(state, now, health \\ 916, connections \\ []) do
    at = {0.0, 0.0, 0.0}

    tank = %{
      entity: %Entity{
        guid: @tank,
        type: :creature,
        creature_id: 24_255,
        position: at,
        rotation: at,
        level: 6,
        health: health,
        max_health: 916
      },
      spawn_def: %{},
      ai: AI.new(at)
    }

    players = Enum.with_index(connections, 1)

    zone = %{
      player_info: Map.new(players, fn {conn, guid} -> {guid, %{connection: conn}} end),
      entities:
        Map.new(players, fn {_, guid} ->
          {guid,
           %Entity{
             guid: guid,
             type: :player,
             position: at,
             rotation: at,
             health: 1,
             max_health: 1
           }}
        end),
      zone_id: 870,
      instance_id: 1,
      zone_creatures: %{Creatures.new(870) | creatures: %{@tank => tank}}
    }

    Context.new(zone, {:spell, @sabotage, SabotagedTanks}, nil, state, nil, %{}, now)
  end
end
