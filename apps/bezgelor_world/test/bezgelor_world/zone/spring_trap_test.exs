defmodule BezgelorWorld.Zone.SpringTrapTest do
  @moduledoc """
  A trap that lies in the ground and springs up poses over its cycle (`Zone.SpringTrap`), with the
  poses and times of the Ruins of Kel Voreth's Bone Cages: Default_Ready (Emotes row 157) is the trap
  in the ground, Default_Birth (emote 276) springs it up, Default_Stand (150) stands, and the spring
  takes 1.2 s.

  The values are asserted as literals on both sides: a pose worked out from the module's own
  accessors would follow whatever they say.
  """
  use ExUnit.Case, async: true
  @moduletag :no_client_data

  alias BezgelorWorld.Zone.SpringTrap

  describe "the poses and times" do
    test "a trap in the ground holds Emotes row 157 in StandState 7" do
      assert SpringTrap.buried() == {7, 157}
    end

    test "the spring plays Emotes row 276 in StandState 7" do
      assert SpringTrap.spring() == {7, 276}
    end

    test "a trap that has sprung stands in StandState 3 with no emote" do
      assert SpringTrap.up() == {3, 0}
    end

    test "the spring takes 1.2 s" do
      assert SpringTrap.spring_ms() == 1_200
    end

    test "a spent trap rests 25 s before it is ready again" do
      assert SpringTrap.rest_ms() == 25_000
    end
  end

  describe "the pose at an elapsed time" do
    test "the spring begins as soon as the trap is sprung" do
      assert SpringTrap.pose(0) == {7, 276}
    end

    test "the spring still plays at its last millisecond" do
      assert SpringTrap.pose(1_199) == {7, 276}
    end

    test "the trap stands once the spring has played" do
      assert SpringTrap.pose(1_200) == {3, 0}
    end

    test "it still stands at the last millisecond of its rest" do
      assert SpringTrap.pose(24_999) == {3, 0}
    end

    test "it is in the ground when the rest is over" do
      assert SpringTrap.pose(25_000) == {7, 157}
    end

    test "it is in the ground at any time after that" do
      assert SpringTrap.pose(25_001) == {7, 157}
      assert SpringTrap.pose(60_000) == {7, 157}
      assert SpringTrap.pose(3_600_000) == {7, 157}
    end
  end
end
