defmodule BezgelorWorld.Script.HycrestWakeTest do
  @moduledoc """
  Where a player of the Hycrest Insurrection wakes: by the abandoned barn (WorldLocation2 13091), on the ground. The
  instance's start is the hold of the drop ship, which flies off 10 s after the group arrives: its place is then 100 m up
  in the air. Where the server has the world's terrain file, the fall from there takes all the health
  (`Zone.FallDamage`); without the file no fall is counted.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.{HoloCrypt, Stuck}
  alias BezgelorWorld.Scripts.HycrestInsurrection.Stage

  @world 1149
  # By the train of "All Aboard" (WorldLocation2 13143's checkpoint).
  @far {-2300.0, -924.0, -1420.0}

  defp at_the_barn?({x, y, z}) do
    {bx, by, bz} = Stage.anchor(13_091)
    abs(y - by) < 3.0 and :math.sqrt((x - bx) ** 2 + (z - bz) ** 2) < 15.0
  end

  test "a player who dies wakes at the barn, not where the drop ship was parked" do
    {:ok, location, _label} = HoloCrypt.instance(%{world_id: @world, position: @far}, fn _objective -> false end)

    assert location.world_id == @world
    assert at_the_barn?(location.position), "woke at #{inspect(location.position)}"
  end

  test "a stuck player is set down at the barn too" do
    {:ok, location, :instance_start, _label} = Stuck.destination(%{world_id: @world, position: @far, faction_id: 167, bind: nil})

    assert at_the_barn?(location.position), "set down at #{inspect(location.position)}"
  end
end
