defmodule BezgelorWorld.Matching.OutpostM13BarracksGateTest do
  @moduledoc """
  Outpost M-13's barracks gate on the surface, the way to the mine. Map/ShiphandAsteroidMining places
  PRP_Shiphand_Door_000.m3 as area prop 2502137 at (-332.26, -503.97, 156.84); Creature2 41224 "W1319 - Barracks
  Door (Controller Unit)" (a door, the bridge door's model) is bound to it and keeps it shut. Retail (a community
  tester): the Door Controls beside it (Creature2 41221, measured in the client at -335.29 -503.54 152.06, set 2 m higher and half a metre south-west on the wall) can be
  used once the ten datachrons (656) are in, and they open the gate. Here the Door Controls come with phase 8
  ("succeeded:656") and `Scripts.OutpostM13` opens the gate when they are used. On normal "search the mine" (1439)
  opens in the same moment; on veteran the gathering (4701) and the raiders' camp (4697, 4700) come before it, and
  they lie beyond the gate (issue #2955: the controls waited for 1439, so nothing opened the gate).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.Packets.World.ServerEntityCreate
  alias BezgelorWorld.Scripts.{Expedition, OutpostM13}

  @gate 41_224
  @prop 2_502_137
  @prop_at {-332.26, -503.97, 156.84}
  @controls 41_221
  @controls_at {-335.64, -501.54, 152.41}

  defp status(zone, objective) do
    states = (public_events(zone)[108] || %{objective_states: []}).objective_states
    Enum.find_value(states, &(&1.id == objective && &1.status))
  end

  defp m13(difficulty \\ 0) do
    start_zone(
      world_id: 1319,
      instance_id: 890_000 + System.unique_integer([:positive]),
      instance: %{kind: :expedition, owner: {:solo, 1}, difficulty: difficulty, defeated: []},
      scripts: [{:map, :all, OutpostM13, nil}, {:public_event, [108], OutpostM13.Event, nil}]
    )
  end

  defp fire(zone, hook, args) do
    %{id: id} = Enum.find(script_list(zone), &(&1.module == OutpostM13))
    Instance.scripts(zone, {:trigger, id, hook, args})
  end

  defp open?(gate), do: {12, 2, 4} in ServerEntityCreate.from_creature(gate).stats

  test "the gate stands shut on its map prop from the start" do
    zone = m13()
    assert [gate] = creatures_of(zone, @gate, @prop_at, 1.0)
    create = ServerEntityCreate.from_creature(gate)
    assert create.active_prop_id == @prop
    assert create.entity_type == 4
    refute open?(gate)
  end

  test "the Door Controls come when the ten datachrons are in (phase 8), not before" do
    definition = BezgelorWorld.PublicEvent.Definitions.get(108)
    assert %{phase: 8, on: {:succeeded, 656}} in definition.phase_on

    # (on the wall at the height it was seen in the client: kept there, not set down on the floor)
    assert [{:spawn, @controls, @controls_at, %{keep_height: true}}] =
             for(a <- Expedition.phase_actions(1319, 8), match?({:spawn, @controls, _, _}, a), do: a)

    refute Enum.any?(for(p <- 0..7, a <- Expedition.phase_actions(1319, p), do: a), &match?({:spawn, @controls, _, _}, &1))
  end

  test "every step beyond the gate comes after the Door Controls, in the order a veteran run takes them" do
    definition = BezgelorWorld.PublicEvent.Definitions.get(108)
    [{:succeeded, step}] = for %{phase: 8, on: on} <- definition.phase_on, do: on
    {before, [_ | later]} = Enum.split_while(List.flatten(definition.sequence), &(&1 != step))

    # The gathering, the raiders' camp and the mine are north of the gate (z 156.84) ...
    beyond = [4701, 4697, 4700, 1439, 256, 257]

    for id <- beyond do
      {:ok, %{worldLocation2Id: at}} = BezgelorData.Store.get_public_event_objective(id)
      {:ok, %{position2: z}} = BezgelorData.get_world_location(at)
      assert z > elem(@prop_at, 2), "objective #{id} at z #{z}"
    end

    # ... so none of them may stand before the step that brings the controls.
    assert beyond -- later == []
    assert beyond -- before == beyond
  end

  test "veteran: the Door Controls stand by the gate while the group is still to gather beyond it" do
    zone = m13(1)
    player = enter(zone, connection(), position: @controls_at, id: 7_902, health: 100_000_000)
    assert eventually(fn -> public_events(zone)[108] end, 5_000)
    assert creatures_of(zone, @controls, @controls_at, 2.0) == []

    # (each step is done through the GM interface, as in expedition_zone_test; "go to the cargo hold", 1442, by being there)
    for {id, n} <- [{1441, 1}, {1442, 0}, {253, 12}, {254, 1}, {262, 1}, {1440, 1}, {656, 10}] do
      assert eventually(fn -> status(zone, id) == :active end, 10_000),
             "#{id} is #{inspect(status(zone, id))}"

      if n == 0 do
        {:ok, hold} = BezgelorData.get_world_location(33_115)

        Instance.player_moved(
          zone,
          player,
          {hold.position0 / 1, hold.position1 / 1, hold.position2 / 1},
          {0.0, 0.0, 0.0}
        )
      else
        assert :ok = activity(zone, {:advance, 108, id, n})
      end
    end

    assert eventually(fn -> status(zone, 4701) == :active end, 10_000)
    assert status(zone, 1439) != :active

    assert eventually(
             fn -> match?([_], creatures_of(zone, @controls, @controls_at, 2.0)) end,
             5_000
           )

    assert script_errors(zone) == []
  end

  test "using the Door Controls opens the gate" do
    zone = m13()
    _player = enter(zone, connection(), position: @controls_at, id: 7_901, health: 100_000_000)
    player = %{guid: player_guid(7_901)}
    controls = %{creature_id: @controls, guid: 900_101, position: @controls_at}

    :ok = fire(zone, :on_activate, [player, controls, :activate])

    assert eventually(
             fn ->
               case creatures_of(zone, @gate, @prop_at, 1.0) do
                 [gate] -> open?(gate)
                 _ -> false
               end
             end,
             5_000
           )
  end
end
