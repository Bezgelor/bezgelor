defmodule BezgelorWorld.LiveEvents.MallLevelCapTest do
  @moduledoc """
  The cap on a boosted player's maximum health and assault / support ratings (properties 7, 35,
  36): the level and gear part of its stats never exceeds one real level 50 reference kit for its
  class (`BezgelorWorld.LevelScaling.boost_cap/2`), and never drops below the player's own
  unboosted value. Buffs and shields are applied after this and are not capped.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.EncounterSim.Kit
  alias BezgelorWorld.Spell.PlayerProperties

  @classes [1, 2, 3, 4, 5, 7]
  @capped [7, 35, 36]

  defp boosted(class, level) do
    gear = Kit.gear(class, level, :quest)
    PlayerProperties.for_character(%{level: level, class: class, equipped: gear}, gear, 50)
  end

  test "a boosted level 10 player is at most the real 50 reference in health and ratings, per class" do
    for class <- @classes, property <- @capped do
      cap = BezgelorWorld.LevelScaling.boost_cap(class, property)
      value = Map.get(boosted(class, 10), property, 0.0)

      assert is_number(cap), "no cap for class #{class}, property #{property}"

      assert value <= cap + 1.0e-6,
             "class #{class} level 10 property #{property} is #{value}, above the reference #{cap}"
    end
  end

  test "the cap never lowers a boosted player below its own unboosted value" do
    for class <- @classes, property <- @capped do
      gear = Kit.gear(class, 45, :quest)
      own = PlayerProperties.for_character(%{level: 45, class: class, equipped: gear}, gear, 45)

      boosted =
        PlayerProperties.for_character(%{level: 45, class: class, equipped: gear}, gear, 50)

      assert Map.get(boosted, property, 0.0) >= Map.get(own, property, 0.0) - 1.0e-6,
             "class #{class} property #{property}: boosted below its own unboosted value"
    end
  end

  test "the rating caps are those of the level 50 reference kit" do
    for class <- @classes, property <- [35, 36] do
      gear = Kit.gear(class, 50, :quest)
      real = PlayerProperties.for_character(%{level: 50, class: class, equipped: gear}, gear, 50)

      assert_in_delta Map.get(real, property), BezgelorWorld.LevelScaling.boost_cap(class, property), 0.01,
                      "class #{class} property #{property}"
    end
  end

  test "a real level 50 player is not capped" do
    gear = Kit.gear(3, 50, :quest)
    real = PlayerProperties.for_character(%{level: 50, class: 3, equipped: gear}, gear, 50)
    assert Map.get(real, 7) >= BezgelorWorld.LevelScaling.boost_cap(3, 7)
  end
end
