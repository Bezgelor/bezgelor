defmodule BezgelorWorld.Combat.UnitAwareTest do
  @moduledoc """
  Who the client is told has noticed the player at its first hit (ServerUnitAware): a creature a hit puts in combat, not a
  thing that never fights. The client then draws a unit's effects for having noticed somebody in place of those it appeared
  with, and a unit whose model is invisible and whose looks are such an effect is gone: the Kel Ulgar War Drums of "Noise
  Pollution" (7901, GitHub #1541), which stay drawn until they break in a recording of the retail quest
  (https://www.youtube.com/watch?v=TCXTdQXSVxU&t=5911).
  """
  use BezgelorDb.DataCase, async: false

  import BezgelorWorld.CombatCase

  alias BezgelorWorld.Zone.{CreatureCombat, Creatures, Instance}

  # What can be hit and is an effect on an invisible model (Creature2DisplayInfo 28700, 26879, 21529), and the world it
  # stands in.
  @effects [
    {"Kel Ulgar War Drum", 37_926, 22},
    {"Vitara's Bloom", 32_881, 51},
    {"Poison Gas Cloud, Everstar Grove", 46_094, 990},
    {"Eldan Security Beam Projector", 32_601, 1061},
    {"Eldan Security Beam Projector, Deradune", 33_816, 22},
    {"Eldan Security Beam, Ellevar", 35_753, 22},
    {"Eldan Security Beam, Everstar Grove", 36_197, 990},
    {"Eldan Security Beam, Auroria", 38_653, 22}
  ]

  setup do
    {zone, world_id} = start_zone()
    pid = GenServer.whereis(Instance.via_tuple(world_id, 1))
    {:ok, zone: zone, world_id: world_id, pid: pid, viewer: connection(:viewer)}
  end

  # The first place of creature `id` in `world`, as the zone of that world has it, and a player beside it.
  defp place(c, id, world, n) do
    {:ok, defs, _designed} = Creatures.world_spawn_defs(world)
    %{position: [x, y, z]} = spawn_def = Enum.find(defs, &(&1[:creature_id] == id))
    send(c.pid, {:harvest_respawn, spawn_def})

    [%{entity: %{guid: unit}}] =
      c.zone
      |> Instance.creatures_in_range({x, y, z}, 1.0)
      |> Enum.filter(&(&1.entity.creature_id == id))

    view(unit, c.viewer)
    guid = 80_000 + 10 * System.unique_integer([:positive]) + n

    {unit,
     enter_player(c.zone, guid, level: 50, position: ahead({x, y, z}, 0.0, -2.0), luck: false)}
  end

  # Is the client told that `unit` noticed somebody, before it is told whose `unit` is?
  defp noticed?(unit, seen \\ false) do
    receive do
      {:sent, :viewer, :server_unit_tag_owner, <<^unit::little-32, _::binary>>} ->
        seen

      {:sent, :viewer, :server_unit_aware, <<^unit::little-32, _::binary>>} ->
        noticed?(unit, true)
    after
      5_000 -> flunk("#{unit} was hit and has no tag owner")
    end
  end

  test "a hit does not take down what is only an effect: the war drum, the bloom, the gas cloud, the beams",
       c do
    gone =
      for {{name, id, world}, n} <- Enum.with_index(@effects),
          {unit, player} = place(c, id, world, n),
          {:ok, :damaged, _} = Instance.damage_creature(c.zone, unit, player, 1),
          noticed?(unit),
          do: name

    assert gone == []
  end

  test "a creature that attacks on sight notices who hits it", c do
    player = enter_player(c.zone, 1, level: 50, position: {1000.0, 10.0, 1000.0})
    mob = spawn_creature(c.world_id, {1000.0, 10.0, 1002.0}, health: 100_000)
    view(mob, c.viewer)
    assert {:ok, :damaged, _} = Instance.damage_creature(c.zone, mob, player, 1)
    assert noticed?(mob)
  end

  # The Eldan Probebot of Algoroc: at peace until it is hit, and with an effect of its own for noticing somebody.
  test "so does one that leaves the player alone until it is hit", c do
    {unit, player} = place(c, 37_648, 51, 0)
    zone = zone_state(c.zone)
    peaceful = zone.zone_creatures.creatures[unit]
    assert CreatureCombat.aggro_target(peaceful, zone.players, peaceful.entity.position) == nil

    assert {:ok, :damaged, _} = Instance.damage_creature(c.zone, unit, player, 1)
    assert noticed?(unit)
    assert creature(c.zone, unit).ai.state == :combat
  end
end
