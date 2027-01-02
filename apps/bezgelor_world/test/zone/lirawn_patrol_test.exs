defmodule BezgelorWorld.Zone.LirawnPatrolTest do
  @moduledoc """
  Lirawn the Lifewalker (Creature2 32755) patrols Celestion's Lifeglade Hills along
  Spline2 16993 in mode 8, a closed loop of about 300 m. A report found the server
  placing it 143 m from a player who stood beside the loop's start, where the player
  could neither interact with it nor use abilities on it.
  """
  use ExUnit.Case, async: true

  alias BezgelorCore.Spline
  alias BezgelorData.Store
  alias BezgelorWorld.Zone.Creatures

  @world 51
  @lirawn 32_755

  test "Lirawn patrols the client's own table spline, mode 8" do
    assert {:ok, %{creature_spawns: spawns}} = Store.get_creature_spawns(@world)
    lirawn = for %{creature_id: @lirawn} = spawn <- spawns, do: spawn
    assert [_] = lirawn

    assert {1, creatures} = Creatures.load_spawns(Creatures.new(@world), spawns: lirawn)
    assert [creature] = Creatures.list(creatures)

    # NexusForever's entity_spline gives Spline2 16993 in mode 8 (ping-pong). The spawn
    # enrichment in the Store maps mode 8 to :cyclic waypoints, so the server walks its
    # own loop instead of the table spline the capture names.
    assert %Spline{spline_id: 16_993, mode: 8} = creature.ai.patrol_spline
  end
end
