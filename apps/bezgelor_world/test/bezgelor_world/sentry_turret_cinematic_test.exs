defmodule BezgelorWorld.SentryTurretCinematicTest do
  @moduledoc """
  The cinematic of "We Built This Sentry" (`BezgelorWorld.Cinematic.SentryTurret`): each side's own turret, place and
  camera, from the client's tables, and the fire that takes the Clone of Stormtalon.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorProtocol.ClientOracle
  alias BezgelorProtocol.Packets.World
  alias BezgelorWorld.Cinematic
  alias BezgelorWorld.Cinematic.SentryTurret

  @dominion %{guid: 0x2000_0043, position: {-714.0, -946.0, -3561.0}, faction: 166, race: 4}
  @exile %{guid: 0x2000_0042, position: {-714.0, -946.0, -4620.0}, faction: 167, race: 1}
  @clone 58_982
  @target 52_090

  # {viewer, turret, the WorldLocation2 rows of the clone and of the turret, camera (Spline2)}
  # (51924, the Exile turret by its name, would bring its own arrival effect 3 s later: Creature2ActionSet 2750)
  @sides [
    {@dominion, 51_923, {41_160, 41_161}, 20_111},
    {@exile, 51_923, {41_276, 41_277}, 20_025}
  ]

  defp packets(viewer), do: Cinematic.packets(SentryTurret.build(viewer), viewer)

  defp actors(frames),
    do: for(%World.ServerCinematicActorAdd{} = a <- frames, into: %{}, do: {a.creature2_id, a})

  defp effects(frames, id),
    do:
      Enum.sort(
        for %World.ServerCinematicVisualEffectAdd{unit_id: ^id} = e <- frames,
            do: {e.delay, e.visual_effect_id}
      )

  defp visibility(frames, id),
    do:
      for(
        %World.ServerCinematicActorVisibility{unit_id: ^id} = v <- frames,
        do: {v.delay, v.hide}
      )

  test "each side has its turret at its place, its clone and its camera" do
    for {viewer, turret, {clone_row, turret_row}, camera} <- @sides do
      frames = packets(viewer)
      actors = actors(frames)
      assert Enum.sort(Map.keys(actors)) == Enum.sort([turret, @clone, @target])

      assert [%{spline_id: ^camera, delay: 0}] =
               for(%World.ServerCinematicCameraSpline{} = s <- frames, do: s)

      for {creature, row} <- [{@clone, clone_row}, {turret, turret_row}] do
        %{unit_id: id, position: {x, y, z}} = actors[creature]

        assert [%{angle: angle, delay: 0}] =
                 for(%World.ServerCinematicActorAngle{unit_id: ^id} = a <- frames, do: a)

        {:ok, at} = Store.get_world_location(row)

        for {a, b} <- [{x, at.position0}, {y, at.position1}, {z, at.position2}],
            do: assert_in_delta(a, b, 0.1)

        yaw = 2 * :math.atan2(at.facing1, at.facing3)
        assert_in_delta :math.cos(angle - yaw), 1.0, 0.001
      end
    end
  end

  test "the turret is out of sight until it is brought in, its animation already running, and fires till the end" do
    for {viewer, turret, _, _} <- @sides do
      frames = packets(viewer)
      actors = actors(frames)
      # (with the birth sequence, 0x1, the client never draws it)
      assert %{unit_id: id, create_flags: 0x6, delay: 0} = actors[turret]
      assert [{0, true}, {brought_in, false}] = visibility(frames, id)

      # the model's own 21.666 s animation, and "Eldan Teleport In" of Creature2ActionSet 2750 as it is seen
      assert [{from, 34_616}, {^brought_in, 27_790}] = effects(frames, id)
      assert from < brought_in and from + 21_666 > SentryTurret.duration_ms()
    end
  end

  test "the clone dies and is gone in the beam's blast, before it has fallen; the blast stays" do
    for {viewer, _, _, _} <- @sides do
      frames = packets(viewer)
      %{@clone => clone, @target => target} = actors(frames)
      assert [{dies, 1_699}] = effects(frames, clone.unit_id)
      assert [{blast, 27_953}] = effects(frames, target.unit_id)
      assert [{gone, true}] = visibility(frames, clone.unit_id)
      assert visibility(frames, target.unit_id) == []
      # (the death lasts 3.3 s, its fall begins 2 s into it)
      assert dies < blast and blast < gone and gone <= dies + 2_100
      # (before the clone's chest, on the turret's side)
      {{cx, cy, cz}, {tx, ty, tz}} = {clone.position, target.position}

      {ux, _, uz} =
        Enum.find(Map.values(actors(frames)), &(&1.creature2_id not in [@clone, @target])).position

      assert ty > cy + 10 and (tx - cx) * (ux - cx) + (tz - cz) * (uz - cz) > 0
    end
  end

  test "both quests play it as the Turret Control Board achieves them, and not as they are handed in" do
    for quest <- [8574, 8984] do
      assert BezgelorWorld.Scripts.SentryTurret.on_quest_state_change(
               %{guid: 7},
               quest,
               2,
               1,
               nil
             ) ==
               [{:cinematic, 7, SentryTurret}]

      assert BezgelorWorld.Scripts.SentryTurret.on_quest_state_change(
               %{guid: 7},
               quest,
               3,
               2,
               nil
             ) == :ok
    end
  end

  @tag :client_oracle
  test "the client accepts every packet of it" do
    if ClientOracle.available?() do
      for {viewer, _, _, _} <- @sides, packet <- packets(viewer) do
        payload = ClientOracle.encode(packet.__struct__, packet)
        assert :ok == ClientOracle.accepts?(packet.__struct__.opcode(), payload), inspect(packet)
      end
    end
  end
end
