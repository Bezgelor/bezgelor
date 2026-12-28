defmodule BezgelorWorld.LiveEvents.WinterfestShopTillYouDropUnloadTest do
  @moduledoc """
  What the Shop Till You Drop station does when its script unloads (the run has ended, or the zone
  has no more members of it): every gift picked up and still off the floor goes back to the place it
  was placed, and its pending regrowth timer is cancelled, so nothing comes back twice in a later run.
  The script's own state (the loads, the gifts off the floor) is not carried into the next run.

  This is the direct test of `on_unload/1`; the zone test of a second run in the same instance is in
  `winterfest_shop_till_you_drop_zone_test.exs`.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Scripts.Winterfest.ShopTillYouDrop, as: Station
  alias BezgelorWorld.Script.Context

  @light 68_832
  @heavy 68_834
  @light_pos {600.0, -907.62, 270.0}
  @heavy_pos {610.0, -907.62, 240.0}

  defp ctx(state), do: %Context{state: state}

  test "on_unload puts each gift still off the floor back where it was placed" do
    state = %{
      carried: %{},
      gone: %{101 => {@light, @light_pos}, 102 => {@heavy, @heavy_pos}}
    }

    actions = Station.on_unload(ctx(state))

    assert {:spawn, @light, @light_pos, []} in actions,
           "on_unload did not put the light gift back on the floor: #{inspect(actions)}"

    assert {:spawn, @heavy, @heavy_pos, []} in actions,
           "on_unload did not put the heavy gift back on the floor: #{inspect(actions)}"
  end

  test "on_unload cancels the regrowth timer of each gift it puts back" do
    state = %{carried: %{}, gone: %{101 => {@light, @light_pos}, 102 => {@heavy, @heavy_pos}}}

    actions = Station.on_unload(ctx(state))

    assert {:cancel_timer, {:regrow, 101}} in actions,
           "on_unload left the regrowth timer of gift 101 running: #{inspect(actions)}"

    assert {:cancel_timer, {:regrow, 102}} in actions,
           "on_unload left the regrowth timer of gift 102 running: #{inspect(actions)}"
  end

  test "on_unload does nothing when every gift is on the floor" do
    assert Station.on_unload(ctx(%{carried: %{}, gone: %{}})) == [],
           "on_unload acted on gifts that were never off the floor"
  end

  test "on_unload takes the pads' aura off when the station was lit: the pad is dark after the station" do
    state = %{carried: %{}, gone: %{}, lit: true}

    assert {:remove_aura, {:creature_id, 68_923}, 80_273, :any} in Station.on_unload(ctx(state)),
           "on_unload left the speed pad's aura on"
  end

  test "on_unload leaves a shopper's meter and slow alone when nothing is carried" do
    assert Station.on_unload(ctx(%{carried: %{}, gone: %{}, lit: false})) == [],
           "on_unload acted on a station that was never lit"
  end
end
