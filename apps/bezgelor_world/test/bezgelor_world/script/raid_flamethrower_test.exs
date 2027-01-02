defmodule BezgelorWorld.Script.RaidFlamethrowerTest do
  @moduledoc """
  Star-Eater's Flamethrower (Redmoon Terror) burns where its red lay, whatever comes due meanwhile.
  """
  use BezgelorWorld.ScriptCase, async: false
  import BezgelorWorld.RaidAttackCase

  @sturdy BezgelorWorld.RaidAttackCase.sturdy()

  describe "Flamethrower (Star-Eater, Redmoon Terror)" do
    @star_eater 72_758
    @flame 85_544
    @shred 85_445

    test "a Shred that comes due in the flame waits for its end, and who stepped aside is not burned" do
      {zone, him, player, args} = fight(@star_eater, at: {0.0, 0.0, 12.0})
      casts = fn -> for {_, action} <- actions(zone), elem(action, 0) == :cast, do: elem(action, 2) end
      use_ability(zone, him, args, @flame)
      assert eventually(fn -> @flame in casts.() end, 1_000)
      begun = System.monotonic_time(:millisecond)
      Instance.player_moved(zone, player, {12.0, 0.0, 0.0}, {0.0, 0.0, 0.0})
      heal(zone, player)
      # (the way the red lies: at where the player stood)
      red = BezgelorCore.Telegraph.angle_to({0.0, 0.0, 0.0}, {0.0, 0.0, 12.0})
      # (his bar is 2 s, the flame lasts from then until 5 s)
      Process.sleep(max(0, begun + 2_100 - System.monotonic_time(:millisecond)))
      use_ability(zone, him, args, @shred)

      seen =
        Stream.repeatedly(fn ->
          Process.sleep(100)
          {elem(Instance.get_creature(zone, him).entity.rotation, 0), @sturdy - health(zone, player), @shred in casts.()}
        end)
        |> Enum.take_while(fn _ -> System.monotonic_time(:millisecond) < begun + 5_000 end)

      assert length(seen) > 10

      for {yaw, lost, shred?} <- seen do
        assert_in_delta yaw, red, 0.01, "he turned in the flame"
        assert lost == 0, "burned beside the cone: #{lost}"
        refute shred?, "Shred was cast in the flame"
      end

      assert eventually(fn -> @shred in casts.() end, 3_000), "Shred never came"
      assert script_errors(zone) == []
    end

    test "who stays in the cone is burned" do
      {zone, him, player, args} = fight(@star_eater, at: {0.0, 0.0, 12.0})
      use_ability(zone, him, args, @flame)
      assert length(losses(zone, player, 5_500)) >= 3
    end
  end
end
