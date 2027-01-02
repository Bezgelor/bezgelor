defmodule BezgelorWorld.Scripts.KelVorethUpdraftTest do
  @moduledoc """
  "Ride the Updraft" (challenge 488, Fires of Kel Voreth in Auroria): the Floating Embers it counts hang 15 to 62 m up, and
  nothing lifted a player there. A player uses a Mass Inversion Unit, goes into the steam, is lifted, and collects
  the embers (`BezgelorWorld.Scripts.KelVorethUpdraft`, `BezgelorWorld.Scripts.ChallengePassThrough`).
  """
  use BezgelorWorld.ScriptCase, async: false

  @moduletag timeout: 180_000

  alias BezgelorWorld.CreatureViewers
  alias BezgelorWorld.Zone.Instance

  @world 22
  @challenge 488
  @unit 32_242
  @steam 32_245
  @ember 32_051
  @lift 35_688
  @low_gravity 35_712
  @fires {-1473.0, -800.0, -209.0}

  setup do
    zone =
      start_zone(
        scripts: nil,
        world_id: @world,
        instance_id: 985_000 + System.unique_integer([:positive]),
        load_timeout: 60_000
      )

    {:ok, zone: zone, steams: creatures_of(zone, @steam, @fires, 400.0)}
  end

  # A player beside the Mass Inversion Unit next to `steam`, with the challenge in the log. The client has the steam, as one
  # that walks up to it does: what a creature casts goes only to those that have it.
  defp join(zone, steam) do
    unit =
      zone
      |> creatures_of(@unit, steam.entity.position, 25.0)
      |> Enum.min_by(&distance(&1.entity.position, steam.entity.position))

    {x, y, z} = unit.entity.position

    conn = connection()
    CreatureViewers.add(steam.entity.guid, conn)
    on_exit(fn -> CreatureViewers.remove(steam.entity.guid, conn) end)

    player =
      enter(zone, conn,
        id: 85_000 + System.unique_integer([:positive]),
        position: {x + 1.0, y, z},
        character: [level: 25],
        health: 1_000_000
      )

    assert activity(zone, {:challenge, player, :unlock, @challenge, 1}) == :ok
    {player, unit}
  end

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) ** 2 + (y1 - y2) ** 2 + (z1 - z2) ** 2)

  defp invert(zone, player, unit) do
    Instance.activate_unit(zone, player, unit.entity.guid)
    assert eventually(fn -> low_gravity?(zone, player) end, 6_000), "no low gravity"
  end

  defp low_gravity?({world, instance}, player) do
    info = :sys.get_state(Instance.via_tuple(world, instance), 30_000).player_info[player]
    Enum.any?(info[:auras] || %{}, fn {_, aura} -> aura[:spell4_id] == @low_gravity end)
  end

  defp go(zone, player, position), do: Instance.player_moved(zone, player, position, nil)

  defp aside({x, y, z}), do: {x + 12.0, y, z}

  defp challenges(zone, player), do: activity(zone, {:player_challenges, player}).challenges

  defp count(zone, player) do
    case challenges(zone, player).active[@challenge] do
      %{count: n} -> n
      _ -> nil
    end
  end

  defp lifts(zone),
    do: Enum.count(actions(zone), &match?({"KelVorethUpdraft", {:cast, :self, @lift, _}}, &1))

  test "a player inverts their mass, is lifted by the steam and collects embers up to gold", %{
    zone: zone,
    steams: [steam | _]
  } do
    {player, unit} = join(zone, steam)
    invert(zone, player, unit)
    # (Activated from the log, unless using the unit started it.)
    if count(zone, player) == nil,
      do: assert(activity(zone, {:challenge, player, :activate, @challenge, 1}) == :ok)

    go(zone, player, aside(steam.entity.position))
    collect_packets_for(100)
    go(zone, player, steam.entity.position)
    await_spell_start([@lift], 5_000)

    # Gold is twenty: more than hang over one column, so the way goes on to the next ones.
    embers = creatures_of(zone, @ember, @fires, 400.0)
    assert length(embers) >= 20
    {last, first} = embers |> Enum.take(20) |> List.pop_at(-1)

    for {ember, n} <- Enum.with_index(first, 1) do
      go(zone, player, ember.entity.position)
      assert eventually(fn -> count(zone, player) == n end, 3_000), "ember #{n} did not count"
    end

    go(zone, player, last.entity.position)

    assert eventually(
             fn -> challenges(zone, player).records[@challenge].completion_count == 1 end,
             5_000
           )

    assert script_errors(zone) == []
  end

  test "the steam lifts again and again, but nobody without the low gravity", %{
    zone: zone,
    steams: steams
  } do
    assert length(steams) == 7
    steam = hd(steams)
    at = steam.entity.position
    {player, unit} = join(zone, steam)

    go(zone, player, aside(at))
    go(zone, player, at)
    collect_packets_for(1_000)
    assert lifts(zone) == 0

    go(zone, player, aside(at))
    go(zone, player, unit.entity.position)
    collect_packets_for(1_000)
    invert(zone, player, unit)

    for n <- 1..2 do
      go(zone, player, aside(at))
      collect_packets_for(1_000)
      go(zone, player, at)
      assert eventually(fn -> lifts(zone) == n end, 5_000), "lift #{n} did not come"
    end

    assert script_errors(zone) == []
  end
end
