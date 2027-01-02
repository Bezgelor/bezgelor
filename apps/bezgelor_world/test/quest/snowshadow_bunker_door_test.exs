defmodule BezgelorWorld.Quest.SnowshadowBunkerDoorTest do
  @moduledoc """
  The bunker of Junction Snowshadow (Whitevale) lets in everyone who has ever held "Striking at the Snake" (5111), and its
  front door leads out again, whatever they have done of the story: the back door is a step of "Escape from Junction
  Snowshadow" (5112; `junction_snowshadow_test.exs`).
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorWorld.ClientGate, only: [assert_offered: 3]

  alias BezgelorWorld.Quest.MemoryStore

  @moduletag timeout: 180_000

  @exile 167

  # 20623 on WorldLocation2 15359, before the bunker, leads to 15360 in it; 20624 on the bunker's exit marker 20730 leads
  # back to 15359.
  @way_in {20_623, {5967.4, -953.0, -236.5}}
  @way_out {20_624, {6367.2, -891.0, -187.4}}
  @inside {6366.0, -891.0, -181.2}

  setup do
    id = 79_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    {:ok, id: id}
  end

  for {name, quests} <- [
        {"with Striking at the Snake just taken", [{5111, 1, [0, 0]}]},
        {"with Venin dead and the call for the next quest left alone", [{5111, 3, [1, 1]}]},
        {"after the ride", [{5111, 3, [1, 1]}, {5112, 1, [1, 1, 1, 0, 0]}]},
        {"after the story", [{5111, 3, [1, 1]}, {5112, 3, [1, 1, 1, 1, 1]}]}
      ] do
    test "the front door leads in and out again #{name}", %{id: id} do
      for {quest_id, state, objectives} <- unquote(Macro.escape(quests)) do
        MemoryStore.save_quest(id, %{
          id: quest_id,
          state: state,
          flags: 0,
          objectives: objectives,
          reset: nil
        })
      end

      zone = start_zone(world_id: 51, instance_id: 890_000 + System.unique_integer([:positive]))
      guid = join(zone, id, aside(elem(@way_in, 1), 2.0))

      # Twice: a door used once, and counted by the quest's step, still opens.
      for _ <- 1..2 do
        use_at(zone, guid, @way_in)
        assert_receive {:teleport_to, %{world_id: 51, position: inside}}, 8_000
        assert distance(inside, @inside) < 1.0
        # The way out is in sight of the arrival, and not under the player's feet.
        assert distance(inside, elem(@way_out, 1)) > 3.0
        assert distance(inside, elem(@way_out, 1)) < 10.0

        Instance.player_moved(zone, guid, inside, nil)
        use_at(zone, guid, @way_out)
        assert_receive {:teleport_to, %{world_id: 51, position: outside}}, 8_000
        assert distance(outside, elem(@way_in, 1)) < 1.0
        Instance.player_moved(zone, guid, outside, nil)
      end

      assert script_errors(zone) == []
    end
  end

  defp join(zone, id, at) do
    guid =
      enter(zone, connection(),
        id: id,
        position: at,
        character: [level: 23, faction_id: @exile],
        health: 1_000_000
      )

    collect_packets(300)
    guid
  end

  defp use_at(zone, guid, {creature_id, at}) do
    Instance.player_moved(zone, guid, aside(at, -3.0), nil)
    assert [unit] = creatures_of(zone, creature_id, at, 1.0)
    refute MapSet.member?(Instance.hidden_units(zone, guid), unit.entity.guid)
    press(zone, guid, unit)
  end

  # ClientActivateUnitCast of a unit the client offers, with yes to an interaction window.
  defp press(zone, guid, unit) do
    assert_offered(zone, guid, unit)
    collect_packets(50)
    Instance.activate_unit(zone, guid, unit.entity.guid, :cast, 1)

    receive do
      {:sent, :server_spell_start, <<cast_id::little-32, _::binary>>, _} ->
        Instance.client_side_interaction(zone, guid, cast_id, 3)
        Instance.client_side_interaction(zone, guid, cast_id, 1)

      {:sent, :server_spell_confirm_cast, _, _} ->
        :ok
    after
      3_000 -> flunk("using #{unit.entity.creature_id} cast nothing")
    end
  end

  defp aside({x, y, z}, metres), do: {x + metres, y, z}

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) ** 2 + (y1 - y2) ** 2 + (z1 - z2) ** 2)
end
