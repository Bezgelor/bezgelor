defmodule BezgelorWorld.Script.GankerSwingTest.Spawner do
  @moduledoc false
  use BezgelorWorld.Script

  @impl true
  def on_signal(:spawn, {creature_id, position, level}, _ctx),
    do: [{:spawn, creature_id, position, tag: :boss, level: level, faction: 691}]

  def on_signal(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.Script.GankerSwingTest do
  @moduledoc """
  The Ganker Stalkers of War of the Wilds (Umbra 25714, Shadovin 25735) in a real zone, with nothing but their swing,
  Quick Slash (45174): a cone drawn from 1.5 to 6 m at its bare size, which strikes 133, 433 and 766 ms after it begins.
  A cone takes nobody past where it is drawn. A ganker that stops at its reach (6.25 m, half of each body counted) never
  hits a player who stands still, so it has to come nearer; who steps out of the cone in time is not hit.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Script.{Context, Encounter, Registry}
  alias BezgelorWorld.Script.GankerSwingTest.Spawner
  alias BezgelorWorld.Test.SpellPacketDecode

  @swing 45_174
  @drawn_to 6.0
  # The last of its strikes, and a moment for the zone to take it.
  @over 1_000
  @health 10_000_000

  for {name, id} <- [Umbra: 25_714, Shadovin: 25_735] do
    test "#{name} runs up to a player who stands still and hits them" do
      {zone, player, ganker} = pulled(unquote(id))
      assert eventually(fn -> health(zone, player) < @health end, 10_000), "never hit, from #{gap(zone, ganker, player)} m off"
      assert gap(zone, ganker, player) < @drawn_to

      # Each swing hits, not only one on the way in.
      for n <- 1..3 do
        # (the health once the strikes of the swing before are over, and before this one begins: read after its beginning,
        # a test that wakes late would take the swing's own hits for it)
        Process.sleep(@over)
        before = health(zone, player)
        swing(ganker)
        assert eventually(fn -> health(zone, player) < before end, @over), "swing #{n} missed, from #{gap(zone, ganker, player)} m off"
      end

      assert script_errors(zone) == []
    end

    test "#{name} does not hit a player who steps out of the cone as the swing begins" do
      {zone, player, ganker} = pulled(unquote(id))

      for n <- 1..3 do
        swing(ganker)
        Instance.player_moved(zone, player, away(zone, ganker, player, 14.0), {0.0, 0.0, 0.0})
        # (a call after the move: what is lost from here on is lost outside)
        before = health(zone, player)
        refute eventually(fn -> health(zone, player) < before end, @over), "swing #{n} hit, from #{gap(zone, ganker, player)} m off"
      end

      assert script_errors(zone) == []
    end
  end

  defp pulled(creature_id) do
    spec = Registry.lookup(:creature, creature_id) |> Enum.find_value(fn {_module, spec} -> if match?(%{auto_attack: _}, spec), do: spec end)
    assert spec.auto_attack == [@swing]
    zone = start_zone(scripts: [{:map, :all, Spawner, nil}, {:creature, [creature_id], Encounter, %{spec | abilities: []}}])
    player = enter(zone, connection(), position: {0.0, 0.0, -20.0}, luck: false, character: [level: 25])
    :ok = Instance.update_entity(zone, player, &%{&1 | health: @health, max_health: @health})
    Instance.scripts(zone, {:signal_maps, :spawn, {creature_id, {0.0, 0.0, 0.0}, 25}})
    creature = eventually(fn -> List.first(creatures_of(zone, creature_id, {0.0, 0.0, 0.0}, 5.0)) end, 3_000)
    assert creature, "it did not spawn: #{inspect(script_errors(zone), limit: 3)}"
    ganker = creature.entity.guid
    :ok = join_fight(zone, ganker, player)
    {zone, player, ganker}
  end

  # Waits for the ganker's next swing to begin (one that began before does not count).
  defp swing(ganker) do
    forget_packets()
    await_swing(ganker, System.monotonic_time(:millisecond) + 10_000)
  end

  defp await_swing(ganker, deadline) do
    receive do
      {:sent, :server_spell_start, data, _verdict} ->
        if match?(%{spell4_id: @swing, caster_id: ^ganker}, SpellPacketDecode.start(data)), do: :ok, else: await_swing(ganker, deadline)
    after
      max(deadline - System.monotonic_time(:millisecond), 0) -> flunk("it did not swing")
    end
  end

  defp forget_packets do
    receive do
      {:sent, _, _, _} -> forget_packets()
    after
      0 -> :ok
    end
  end

  defp away(zone, ganker, player, metres) do
    {x, y, z} = Instance.get_creature(zone, ganker).entity.position
    {px, _, pz} = player_position(zone, player)
    d = max(:math.sqrt((px - x) ** 2 + (pz - z) ** 2), 0.01)
    {x + (px - x) / d * metres, y, z + (pz - z) / d * metres}
  end

  defp gap(zone, ganker, player),
    do: Context.distance(Instance.get_creature(zone, ganker).entity.position, player_position(zone, player))

  defp player_position(zone, guid) do
    {:ok, entity} = Instance.get_entity(zone, guid)
    entity.position
  end

  defp health(zone, guid) do
    {:ok, entity} = Instance.get_entity(zone, guid)
    entity.health
  end
end
