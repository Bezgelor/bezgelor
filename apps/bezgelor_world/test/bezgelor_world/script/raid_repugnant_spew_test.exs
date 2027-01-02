defmodule BezgelorWorld.Script.RaidRepugnantSpewTest do
  @moduledoc """
  Repugnant Spew of Experiment X-89 (Genetic Archives) takes who stands in it, and not who the Strain Bomb throws.
  """
  use BezgelorWorld.ScriptCase, async: false
  import BezgelorWorld.RaidAttackCase

  alias BezgelorWorld.Spell.Prerequisite

  describe "Repugnant Spew (Experiment X-89, Genetic Archives)" do
    @x89 49_198
    @spew 47_351
    # Its hit and the sickness it leaves (47332).
    @spew_rows [111_177, 111_185]
    @throw 47_286

    test "both its rows take a player, and neither the one the Strain Bomb throws" do
      for row <- @spew_rows do
        assert lands?(row, creature(@x89), target(%{})), "row #{row} takes nobody"
        refute lands?(row, creature(@x89), target(%{auras: [@throw]})), "row #{row} takes the thrown one"
      end
    end

    test "it hits who stands in the stream at each pulse; the throw is on a player who is thrown" do
      at = {0.0, 0.0, 30.0}
      {zone, x89, player, args} = fight(@x89, at: at)
      yaw = BezgelorCore.Telegraph.angle_to({0.0, 0.0, 0.0}, at)
      :ok = Instance.update_creature(zone, x89, &put_in(&1.entity.rotation, {yaw, 0.0, 0.0}))
      use_ability(zone, x89, args, @spew)
      hits = losses(zone, player, 9_000)
      assert length(hits) >= 8, "the stream hits: #{inspect(hits)}"

      seen = fn -> Enum.find(Instance.spell_world(zone_state(zone)).units_near.(at, 500.0), &(&1.guid == player)) end
      assert Prerequisite.met?(30_022, seen.(), nil)
      Instance.scripts(zone, {:signal_maps, :cast, {x89, @throw, player}})
      assert eventually(fn -> @throw in seen.().auras end, 3_000), "the throw is not on the player"
      refute Prerequisite.met?(30_022, seen.(), nil)
      heal(zone, player)
      assert script_errors(zone) == []
    end
  end
end
