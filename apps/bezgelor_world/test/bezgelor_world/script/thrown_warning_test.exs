defmodule BezgelorWorld.Script.ThrownWarningTest.Spawner do
  @moduledoc false
  use BezgelorWorld.Script

  @impl true
  def on_signal(:throw, {spell, at}, _ctx), do: [{:spawn, 56_572, at, tag: :hazard, faction: 691, level: 28}, {:cast, {:spawned, :hazard}, spell, {:spawned, :hazard}}]
  def on_signal(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.Script.ThrownWarningTest do
  @moduledoc """
  The Warbots' Missile Swarm and Exterminate and the Steelfin Typhoon's Skuttling Barrage, thrown from a unit on a player:
  the document names the spell that shows the circle, not the one its Proxy row casts, which hits at once. So a player
  has 1.5 s to walk out of it.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Store
  alias BezgelorWorld.Script.ThrownWarningTest.Spawner

  # {thrown, the spell its Proxy row casts, which carries the damage}
  @thrown [{38_589, 38_625}, {38_726, 38_727}, {38_572, 38_573}, {41_824, 41_827}]
  @proxy 0x1A
  @health 10_000_000

  test "no document throws the inner spell, and none of the four is held as a thrown one" do
    files = Path.wildcard(Application.app_dir(:bezgelor_data, "priv/data/instances/*.json"))
    named = for f <- files, [_, id] <- Regex.scan(~r/"spell4_id": (\d+)/, File.read!(f)), into: MapSet.new(), do: String.to_integer(id)

    for {outer, inner} <- @thrown do
      assert outer in named, "#{outer} is thrown by nobody"
      refute inner in named, "#{inner} is thrown without its circle"
      assert Enum.any?(Store.get_spell4_effects(outer), &(&1.effectType == @proxy and &1.dataBits00 == inner)), "#{outer} does not cast #{inner}"
    end
  end

  for {outer, _} <- @thrown do
    test "#{outer} hurts who stays in its circle, and not before 1.4 s" do
      zone = start_zone(scripts: [{:map, :all, Spawner, nil}])
      player = enter(zone, connection(), position: {0.0, 0.0, 0.0}, health: @health, luck: false)
      health = fn -> :sys.get_state(GenServer.whereis(Instance.via_tuple(elem(zone, 0), elem(zone, 1)))).entities[player].health end
      full = health.()
      thrown_at = System.monotonic_time(:millisecond)
      :ok = trigger(zone, "Spawner", :on_signal, [:throw, {unquote(outer), {0.0, 0.0, 0.0}}])
      hurt_at = eventually(fn -> health.() < full && System.monotonic_time(:millisecond) end, 4_000)
      assert hurt_at - thrown_at >= 1_400
    end
  end
end
