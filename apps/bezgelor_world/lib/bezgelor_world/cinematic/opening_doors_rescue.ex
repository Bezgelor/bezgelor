defmodule BezgelorWorld.Cinematic.OpeningDoorsRescue do
  @moduledoc """
  Drusera's rescue in Core Control after the blast knocks the player back
  from the exit. The player remains on the floor through the fade to black.

  The low camera and positions are estimates from the recording and the flat
  floor at the foot of the ramp in STR_Exolab_010.sector_interior_middle.
  SoundEvent 61487 names DC048 without establishing a Cinematic table ID.
  """
  use BezgelorWorld.Cinematic

  alias BezgelorCore.Telegraph
  alias BezgelorProtocol.Packets.World

  @duration 20_000
  @arrival 3000
  @channel_start 17_000
  @channel 2000
  @player {0.0, -152.117, -222.0}
  @drusera {-0.55, -152.117, -216.8}

  def landing, do: @player
  def duration_ms, do: @duration

  @impl true
  def build(viewer) do
    player = actor(0, 0x7, Telegraph.angle_to(@player, @drusera), @player)
    healer = actor(56_894, 0x6, nil, @drusera, delay: @arrival)
    beam_id = next_id()

    new(duration: @duration, flags: 0x7, cancel: 2)
    |> start_transition(transition(0, 0x1, 2, 500, 0, 1000))
    |> end_transition(transition(@duration - 1000, 0x0, 0, 1000, 0, 1000))
    |> add_actor(player, [
      # State_Dead from 63654 and the healing wisps from 62956.
      visual_effect(32_109, 0, remove_on_camera_end: true),
      visual_effect(31_497, 0, delay: @channel_start, duration: @channel)
    ])
    |> add_actor(healer, [
      visual_effect(24_163, 0, delay: @arrival, duration: 2500),
      visual_effect(23_532, 0, delay: @channel_start, duration: @channel),
      visual_effect(24_180, 0, delay: @channel_start, duration: @channel)
    ])
    |> fires()
    # The first two subtitles carry SoundEvents 50713 and 50714. The
    # remaining subtitles continue the second recording.
    |> add_text(618_143, 3500, 9200)
    |> add_text(618_147, 9400, 11_350)
    |> add_text(618_148, 11_400, 15_000)
    |> add_text(618_149, 15_050, @channel_start)
    |> add_camera(shot())
    |> add_keyframes([
      visual_effect(42_841, viewer.guid, remove_on_camera_end: true),
      # A delayed actor can only turn once it exists.
      %World.ServerCinematicActorAngle{
        delay: @arrival,
        unit_id: healer.unit_id,
        angle: Telegraph.angle_to(@drusera, @player)
      },
      %World.ServerCinematicMissileActorAdd{
        delay: @channel_start,
        missile_actor_unit_id: beam_id,
        from_unit_id: healer.unit_id,
        to_unit_id: player.unit_id,
        spell4_client_missile_id: 8_091
      },
      %World.ServerCinematicMissileActorRemove{
        delay: @channel_start + @channel,
        missile_actor_unit_id: beam_id
      }
    ])
  end

  defp fires(scene) do
    # Fire Hazard decals behind the actors on the Core Control floor, some 30 m from the camera: measured with this
    # camera on both recordings (E7QR8vuJqHA 20:05, LovOx8tUx18 14:14). The fourth, on the left, is one of the lab's.
    places = [{22.0, -152.117, -203.0}, {14.4, -152.117, -199.7}, {1.5, -152.117, -194.0}]

    Enum.reduce(places, scene, fn at, scene ->
      add_actor(scene, actor(48_922, 0x2, nil, at), [
        visual_effect(24_127, 0, remove_on_camera_end: true)
      ])
    end)
  end

  defp shot do
    [
      %World.ServerCinematicCameraPosVel{delay: 0, position: {-4.3, -151.55, -224.45}},
      %World.ServerCinematicCameraPosVel{delay: 0, position: {0.0, -149.82, -219.0}, target: true}
    ]
    |> camera_transition(0, 0, 500, 0, 500)
  end
end
