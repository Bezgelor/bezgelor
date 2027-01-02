defmodule BezgelorWorld.Scripts.RideTheLightningTest do
  @moduledoc """
  "Ride the Lightning" (challenge 1038, Harrowing Heights in Blighthaven): it counts Thunder Calls on Lightning Rods, and
  there was no rod, the projectors did nothing and nobody had Thunder Call.

  A player uses a projector, becomes the Lightning and strikes the rods with the bar's button
  (`BezgelorWorld.Scripts.RideTheLightning`, `BezgelorWorld.Scripts.ThunderCall`).
  """
  use BezgelorWorld.ScriptCase, async: false

  @moduletag timeout: 180_000

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Scripts.ThunderCall
  alias BezgelorWorld.Zone.Instance

  @world 1061
  @challenge 1038
  @heights 2869
  @marker {987.955, -1002.216, -4904.106}
  @radius 43.643
  @projector 60_070
  @rod 59_932
  @sparks 59_938
  @lightning 70_548
  @thunder_call 58_634
  @bar 492
  # FloatingSpellBar
  @slot 7

  setup do
    zone =
      start_zone(
        scripts: nil,
        world_id: @world,
        instance_id: 985_000 + System.unique_integer([:positive])
      )

    {:ok, zone: zone}
  end

  defp rods(zone), do: creatures_of(zone, @rod, @marker, 100.0)

  # The Exiles' projector (captured) and the Dominion's.
  defp projectors(zone) do
    zone
    |> creatures_of(@projector, @marker, 100.0)
    |> Enum.sort_by(fn %{entity: %{position: {_, _, z}}} -> -z end)
  end

  # A player beside `unit`, with the challenge in the log and not running.
  defp join(zone, %{entity: %{position: {x, y, z}}}) do
    player =
      enter(zone, connection(),
        id: 85_000 + System.unique_integer([:positive]),
        position: {x + 1.5, y, z},
        character: [level: 50],
        health: 10_000_000
      )

    Instance.zone_entered(zone, player, @heights)
    assert eventually(fn -> match?(%{unlocked: true}, record(zone, player)) end, 5_000)
    # (Walking into the area may have started it.)
    stop_challenge(zone, player)
    assert eventually(fn -> count(zone, player) == nil end, 3_000)
    player
  end

  defp challenges(zone, player), do: activity(zone, {:player_challenges, player}).challenges
  defp record(zone, player), do: challenges(zone, player).records[@challenge]

  defp count(zone, player) do
    case challenges(zone, player).active[@challenge] do
      %{count: n} -> n
      _ -> nil
    end
  end

  defp stop_challenge(zone, player),
    do: activity(zone, {:challenge, player, :abandon, @challenge, 0})

  defp lightning?(zone, player) do
    auras = (Instance.spell_state(zone, player) || %{})[:auras] || []
    Enum.any?(auras, &(&1.spell4_id == @lightning))
  end

  defp become(zone, player, projector) do
    Instance.activate_unit(zone, player, projector.entity.guid, :cast, 1)
    assert eventually(fn -> lightning?(zone, player) end, 8_000), "no Lightning"
    sturdy(zone, player)
  end

  # The hostile creatures of the Heights stand among the rods, and `enter/3`'s health is cut to the
  # character's own maximum: these tests are not about living through them.
  defp sturdy(zone, player),
    do: Instance.update_entity(zone, player, &%{&1 | health: 10_000_000, max_health: 10_000_000})

  # What a strike that did not count is about: life, place, look, and the challenge.
  defp state_of(zone, player) do
    %{health: health, position: position} = zone_entity(zone, player)
    inspect(health: health, at: position, lightning: lightning?(zone, player), count: count(zone, player))
  end

  defp zone_entity({world_id, instance_id}, player),
    do: :sys.get_state(Instance.via_tuple(world_id, instance_id)).entities[player]

  defp press(zone, player) do
    Instance.bar_button(zone, player, %{
      set: @slot,
      index: 0,
      target: 0,
      position: nil,
      client_cast_id: 2
    })
  end

  defp stand_at(zone, player, %{entity: %{position: {x, y, z}}}),
    do: Instance.player_moved(zone, player, {x + 2.0, y, z}, nil)

  # Thunder Call beside `rod`, pressed again while its cooldown (2 s) refuses it, until `done?`.
  defp strike(zone, player, rod, done?) do
    stand_at(zone, player, rod)

    eventually(
      fn ->
        done?.() ||
          (
            press(zone, player)
            eventually(done?, 700)
          )
      end,
      10_000
    )
  end

  # Waits for the ServerChallengeResult `{challenge, result, data}`; others may come before it.
  defp await_result(expected) do
    r = PacketReader.new(await_packet(:server_challenge_result))
    {:ok, id, r} = PacketReader.read_bits(r, 14)
    {:ok, result, r} = PacketReader.read_bits(r, 5)
    {:ok, data, _} = PacketReader.read_bits(r, 32)
    if {id, result, data} != expected, do: await_result(expected)
  end

  # The next ServerShowActionBar of the floating slot, its set (0 hides it).
  defp shown_set do
    {:ok, slot, r} =
      PacketReader.read_bits(PacketReader.new(await_packet(:server_show_action_bar)), 4)

    {:ok, set, _} = PacketReader.read_bits(r, 14)
    if slot == @slot, do: set, else: shown_set()
  end

  test "a player becomes the Lightning, strikes twelve rods and wins gold", %{zone: zone} do
    [projector | _] = projectors(zone)
    player = join(zone, projector)
    collect_packets_for(100)

    become(zone, player, projector)
    assert shown_set() == @bar
    assert count(zone, player) == 0

    {twelve, [spare | _]} = Enum.split(rods(zone), 12)
    {last, first} = List.pop_at(twelve, -1)

    # A rod counts by Thunder Call alone.
    stand_at(zone, player, spare)
    Instance.activate_unit(zone, player, spare.entity.guid, :plain, 1)
    refute eventually(fn -> count(zone, player) != 0 end, 1_000)

    for {rod, n} <- Enum.with_index(first, 1) do
      assert strike(zone, player, rod, fn -> count(zone, player) == n end),
             "rod #{n} did not count: #{inspect(count(zone, player))}"
    end

    assert strike(zone, player, last, fn -> record(zone, player).completion_count == 1 end)
    assert count(zone, player) == nil

    # The look and its bar go with the challenge.
    assert eventually(fn -> not lightning?(zone, player) end, 5_000)
    assert shown_set() == 0
    assert press(zone, player) == :none
    assert script_errors(zone) == []
  end

  test "a rod that sparks counts nothing, and counts again later", %{zone: zone} do
    [projector | _] = projectors(zone)
    player = join(zone, projector)
    become(zone, player, projector)
    [%{entity: %{position: at}} = rod | _] = rods(zone)
    sparks = fn -> creatures_of(zone, @sparks, at, 5.0) end

    assert strike(zone, player, rod, fn -> count(zone, player) == 1 end)
    assert eventually(fn -> length(sparks.()) == 1 end, 3_000)
    collect_packets_for(100)

    # The next call goes off beside the same rod.
    assert eventually(
             fn ->
               press(zone, player)
               packets = collect_packets_for(300)
               Enum.any?(packets, fn {op, _} -> op == :server_spell_go end)
             end,
             8_000
           )

    assert count(zone, player) == 1

    assert eventually(fn -> sparks.() == [] end, ThunderCall.sparks_ms() + 5_000)

    assert strike(zone, player, rod, fn -> count(zone, player) == 2 end),
           "the rod did not count again: #{state_of(zone, player)}"

    assert script_errors(zone) == []
  end

  test "giving the challenge up ends the Lightning, and a projector brings it back", %{zone: zone} do
    [_exile, dominion] = projectors(zone)
    player = join(zone, dominion)
    become(zone, player, dominion)

    stop_challenge(zone, player)
    assert eventually(fn -> not lightning?(zone, player) end, 5_000)
    assert press(zone, player) == :none

    become(zone, player, dominion)
    assert count(zone, player) == 0
    assert script_errors(zone) == []
  end

  test "a projector ends no other challenge: the one that runs goes on", %{zone: zone} do
    [projector | _] = projectors(zone)
    player = join(zone, projector)
    # Cannonball, of the same type.
    assert :ok = activity(zone, {:challenge, player, :activate, 1032, 1})

    Instance.activate_unit(zone, player, projector.entity.guid, :cast, 1)
    # The game says why: TypeAlreadyActive, and which one runs.
    await_result({@challenge, 10, 1032})
    refute eventually(fn -> lightning?(zone, player) end, 2_000)
    assert %{1032 => _} = challenges(zone, player).active
    assert count(zone, player) == nil
    assert script_errors(zone) == []
  end

  test "sixteen rods stand spread out inside the challenge's circle", %{zone: zone} do
    spots = for %{entity: %{position: p}} <- rods(zone), do: p
    assert length(spots) == 16

    flat = fn {x1, _, z1}, {x2, _, z2} -> :math.sqrt((x1 - x2) ** 2 + (z1 - z2) ** 2) end
    for p <- spots, do: assert(flat.(p, @marker) <= @radius)
    # Farther apart than the reach of a call and of the sparks (10 m) together.
    for p <- spots, q <- spots, p != q, do: assert(flat.(p, q) > 15.0)

    assert length(projectors(zone)) == 2

    # The bar's first button is Thunder Call.
    assert {_type, @thunder_call} = BezgelorData.Store.action_bar_shortcut(@bar, 0)
  end
end
