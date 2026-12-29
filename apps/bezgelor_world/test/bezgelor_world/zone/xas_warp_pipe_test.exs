defmodule BezgelorWorld.Zone.XasWarpPipeTest do
  @moduledoc """
  Report 2693 (1.2.3, Rockridge Hollow, Algoroc): "XAS Warp Pipe ... does nothing".

  Creature2 37651 "xas warp pipe pond - q7618" stands in the pond the XAS cannon of "Small But Effective" (7618)
  fires the player into. Its activate spell (Spell4 40734 "q7618 - entering pipe") has an Activate effect and a
  signal for a script the client does not carry. Its twin, 37650 "xas warp pipe camp - q7618", stands in the XAS
  camp, where the quest is handed in. The pipe brings the player back there, one way: the camp pipe has no
  activate spell.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Zone.Instance

  @pond_pipe 37_651
  # WorldLocation2 29687
  @mouth 29_687

  # With the quest to do, done (achieved), and for a player who never took it.
  for {name, state, objectives} <- [
        {"on the quest", 1, [0]},
        {"with the cannon fired", 2, [1]},
        {"without the quest", nil, nil}
      ] do
    test "report 2693: the pipe in the pond brings a player #{name} back to the XAS camp" do
      id = 74_000 + System.unique_integer([:positive])
      MemoryStore.reset(id)
      on_exit(fn -> MemoryStore.reset(id) end)

      if unquote(state) do
        MemoryStore.save_quest(id, %{
          id: 7618,
          state: unquote(state),
          flags: 2,
          objectives: unquote(objectives),
          reset: nil
        })
      end

      at = {3624.5, -946.7, -3194.0}
      zone = start_zone(world_id: 51, instance_id: 850_000 + System.unique_integer([:positive]))

      guid =
        enter(zone, connection(), id: id, position: at, character: [level: 11], health: 1_000_000)

      collect_packets(200)
      assert [pipe | _] = creatures_of(zone, @pond_pipe, at, 10.0)

      Instance.activate_unit(zone, guid, pipe.entity.guid, :cast, 1)

      assert_receive {:teleport_to, location}, 8_000
      assert location.world_id == 51
      # The marker in the mouth of the camp's pipe, facing out of it.
      {:ok, mouth} = BezgelorData.Store.get_world_location(@mouth)
      {x, y, z} = location.position
      assert_in_delta x, mouth.position0, 0.1
      assert_in_delta y, mouth.position1, 0.1
      assert_in_delta z, mouth.position2, 0.1
      assert_in_delta elem(location.rotation, 0), 2 * :math.atan2(mouth.facing1, mouth.facing3), 0.01
    end
  end
end
