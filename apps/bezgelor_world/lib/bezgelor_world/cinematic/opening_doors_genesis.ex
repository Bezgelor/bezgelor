defmodule BezgelorWorld.Cinematic.OpeningDoorsGenesis do
  @moduledoc """
  Entering the Genesis Chamber. World 2173's two camera splines run for
  14.967 s and 4.967 s. The second frames the enlarged cinematic Drusera
  above the platform. The beam timing and color are inferred from the footage.
  """
  use BezgelorWorld.Cinematic

  alias BezgelorCore.Telegraph
  alias BezgelorProtocol.Packets.World
  alias BezgelorWorld.Scripts.OpeningDoors.Elements

  @cut 14_967
  @duration @cut + 4967
  @charge 8000
  @arrival 12_000

  # Center the enlarged guide on spline 17630's axis at the platform height
  # from WorldLocation2 39028. Her model supplies its own hover.
  @guide_position {0.56, -766.907, 246.064}

  # Inner ring of laser mounts in the chamber's map dressing.
  @mounts [
    {33.866, -715.426, 244.330},
    {24.486, -714.707, 268.755},
    {0.209, -716.078, 278.177},
    {-23.809, -715.621, 268.802},
    {-33.816, -715.829, 244.960},
    {-27.228, -709.430, 218.121},
    {-0.530, -709.380, 206.677},
    {26.433, -709.356, 217.498}
  ]

  def duration_ms, do: @duration

  @impl true
  def build(viewer) do
    # As in Levian Bay, the stationary player copy has flags 0x7. Keep the
    # live player hidden so running onto the bridge cannot carry into the shot.
    player = actor(0, 0x7, Telegraph.angle_to(viewer.position, @guide_position), viewer.position)
    guide = actor(53_808, 0x6, nil, @guide_position, delay: @arrival)
    remove = %World.ServerCinematicActorRemove{delay: @duration - 500, unit_id: guide.unit_id}

    # The beam effect ends about 2.7 m above its target. Aim just over her head.
    {x, y, z} = @guide_position
    target = actor(53_782, 0x2, nil, {x, y + 8.5, z})

    new(duration: @duration, flags: 0x7, cancel: 2)
    |> start_transition(transition(0, 0x1, 2, 500, 0, 1000))
    |> end_transition(transition(@duration - 1000, 0x0, 0, 1000, 0, 1000))
    |> add_actor(player)
    |> add_actor(guide, [visual_effect(24_163, 0, delay: @arrival, duration: 2500)])
    |> add_keyframes(remove)
    |> add_actor(target)
    |> lights()
    |> beams(target)
    |> add_camera(spline_camera(17_287, 0, 0, 1.0) |> camera_transition(0, 0, 500, 0, 500))
    |> add_camera(spline_camera(17_630, 0, @cut, 1.0) |> camera_transition(@cut, 0, 500, 0, 500))
    |> add_keyframes(visual_effect(42_883, viewer.guid, remove_on_camera_end: true))
  end

  # The camera hides world units. Give the six charges cinematic actors
  # with the same visuals as their counterparts on the approach.
  defp lights(scene) do
    Enum.reduce(Elements.chamber_lights(), scene, fn {id, position}, scene ->
      effects =
        for effect <- BezgelorData.CreatureVisualEffects.get(id), do: visual_effect(effect)

      add_actor(scene, actor(id, 0x2, nil, position), effects)
    end)
  end

  defp beams(scene, target) do
    # Opposite mounts light up together, then four pairs converge in sequence.
    @mounts
    |> Enum.with_index()
    |> Enum.reduce(scene, fn {position, index}, scene ->
      source = actor(53_781, 0x2, nil, position)
      beam = next_id()
      fire = 9000 + rem(index, 4) * 500

      scene
      |> add_actor(source, [
        visual_effect(36_823, 0, delay: @charge, duration: fire - @charge)
      ])
      |> add_keyframes([
        %World.ServerCinematicMissileActorAdd{
          delay: fire,
          missile_actor_unit_id: beam,
          from_unit_id: source.unit_id,
          to_unit_id: target.unit_id,
          spell4_client_missile_id: 7775
        },
        %World.ServerCinematicMissileActorRemove{delay: @arrival, missile_actor_unit_id: beam}
      ])
    end)
  end
end
