defmodule BezgelorWorld.Cinematic.CrimsonIsleEldanAnnihilator do
  @moduledoc """
  "GC009 - Eldan Annihilator" (Crimson Isle): the transport ship leaves the island while the Eldan weapon destroys
  it. Played when the player launches the ship for "Last Resistance" (5594), before the ship sets them down in
  Deradune (`BezgelorWorld.Scripts.CrimsonIsleCinematics`). Retail:
  https://www.youtube.com/watch?v=4UHJH34Y1OU&t=2594s

  No capture holds it; it is put together from the client data and that video:

    * five actors named GC009 stand at one place, the one the captures give the first two in the world: the weapon
      (33901, bound to the map prop 1570958 as there), the ship (33913), and the effects (50986), the impacts (58357)
      and the crowd's rig (58358). VisualEffect 11096 plays the sequence "Cinematic_Misc_01" of each, 25.167 s;
    * the rig 58358 has the cameras 7 to 10 (camera ids of its model), one for each of its next four sequences: the
      cuts at 7.033 s, 11.5 s and 16.633 s;
    * the rig's attachments 21 to 24 and 68 to 72 are nine places that run with it. The "GC009 - Crowd - Human Male
      Military" (34024) are the soldiers seen running in the third shot, one on each;
    * the subtitles are the texts 578436 to 578438, at the times the video shows them. The voice of all three is the
      sound event 44638, which the client plays with the first text by itself (WildStar64.exe 0x1405cecb0); VisualEffect
      30481 has the same event and would play it a second time (GitHub #3752). The music is 23578 ("Play_GC009_Eldan_Annihilator_Music") and the sounds are 23140, with
      21853 muting the game's audio, as in `BezgelorWorld.Cinematic.CrimsonIsleOnCreate`;
    * the weapon's cables are the map prop 2509135, which has the same sequences; 34156, "Generic Unit - Cinematic
      Active Prop Controller 1", plays them;
    * the weapon fires from its eyes three times, at the times the video shows. No model of the scene has the beams.
      The client's red "Destroyer_Laser" is made for eyes at the attachments 63 and 64, which this weapon has: the
      beams are the Spell4ClientMissiles 3444 and 3445 (2.2 s, from 63 and from 64), the fire at the eyes the
      VisualEffects 12184 and 12182 (2 s; particles only, no beam).

  A beam needs a unit to end at. The client has the paths of both ends: the Spline2 rows 10161 and 10162 start at
  the scene's origin and last 25.133 s, as the scene. Each lies in front of one eye through the three salvos (63 and
  64, in that order) and stands still between them, and their jumps at 16.789 s and 24.032 s give the second and
  third salvo's start. An actor without a model (53781, as in `BezgelorWorld.Cinematic.OpeningDoorsGenesis`) runs
  along each, timed by the nodes (speed -1).

  Guessed: that those two beams are the ones retail used, which attachment holds which soldier, their running
  animation (VisualEffect 45854, the sequence "Default_Run"), and the fades.
  """
  use BezgelorWorld.Cinematic

  alias BezgelorProtocol.Packets.World

  @origin {-7856.595, -941.2163, -1357.637}
  @weapon 33_901
  @weapon_prop 1_570_958
  @ship 33_913
  @effects 50_986
  @impacts 58_357
  @rig 58_358
  @soldier 34_024

  @whole_scene 11_096
  @run 45_854
  @music 23_578
  @sounds 23_140
  @mute_game_audio 21_853
  @cables_controller 34_156
  @cables_prop 2_509_135
  @eye_fire [12_184, 12_182]
  @beam_end 53_781
  @beam_ms 2200
  # {the beam, the path of its end}
  @beams [{3444, 10_161}, {3445, 10_162}]
  @salvos [11_300, 16_789, 24_032]

  @cameras [{7, 0}, {8, 7033}, {9, 11_500}, {10, 16_633}]
  @crowd [21, 22, 23, 24, 68, 69, 70, 71, 72]
  @duration 25_167

  @doc "How long the scene is (ms)."
  def duration_ms, do: @duration

  @impl true
  def build(viewer) do
    weapon = actor(@weapon, 0x6, nil, @origin, prop: @weapon_prop)
    rig = scene_actor(@rig)

    new(id: 9, duration: @duration, flags: 0x7, cancel: 2)
    |> start_transition(transition(0, 0x1, 2, 1000, 0, 1500))
    |> end_transition(transition(@duration - 1000, 0x0, 0, 1000, 0, 1000))
    |> add_actor(weapon, scene() ++ eye_fire())
    |> add_beams(weapon)
    |> add_actor(actor(@cables_controller, 0x6, nil, @origin, prop: @cables_prop), scene())
    |> add_actor(scene_actor(@ship), scene())
    |> add_actor(scene_actor(@effects), scene())
    |> add_actor(scene_actor(@impacts), scene())
    |> add_actor(rig, scene())
    |> add_crowd(rig)
    |> add_text(578_436, 9400, 15_450)
    |> add_text(578_437, 15_700, 18_350)
    |> add_text(578_438, 18_400, 25_000)
    |> add_rig_shots(rig, @cameras)
    |> add_keyframes([
      visual_effect(@mute_game_audio, viewer.guid),
      visual_effect(@music, viewer.guid),
      visual_effect(@sounds, viewer.guid)
    ])
  end

  defp scene_actor(creature), do: actor(creature, 0x6, :math.pi(), @origin)
  defp scene, do: [visual_effect(@whole_scene)]

  defp eye_fire do
    for at <- @salvos, effect <- @eye_fire, do: visual_effect(effect, 0, delay: at)
  end

  defp add_beams(c, weapon) do
    Enum.reduce(@beams, c, fn {missile, path}, c ->
      beam_end = actor(@beam_end, 0x2, nil, @origin)

      run = %World.ServerCinematicActorSpline{
        delay: 0,
        unit_id: beam_end.unit_id,
        spline_id: path,
        spline_speed: -1.0,
        spline_mode: 0,
        use_rotation: false
      }

      c
      |> add_actor(%{beam_end | extra: [run]})
      |> add_keyframes(Enum.flat_map(@salvos, &beam(&1, missile, weapon, beam_end)))
    end)
  end

  defp beam(at, missile, weapon, beam_end) do
    id = next_id()

    [
      %World.ServerCinematicMissileActorAdd{
        delay: at,
        missile_actor_unit_id: id,
        from_unit_id: weapon.unit_id,
        to_unit_id: beam_end.unit_id,
        spell4_client_missile_id: missile
      },
      %World.ServerCinematicMissileActorRemove{
        delay: min(at + @beam_ms, @duration),
        missile_actor_unit_id: id
      }
    ]
  end

  defp add_crowd(c, rig) do
    Enum.reduce(@crowd, c, fn attachment, c ->
      soldier = actor(@soldier, 0x6, 0.0, @origin)

      ride = %World.ServerCinematicPlatformAdd{
        delay: 0,
        actor_unit_id: soldier.unit_id,
        platform_unit_id: rig.unit_id,
        attachment_id: attachment
      }

      add_actor(c, %{soldier | extra: [ride]}, [visual_effect(@run)])
    end)
  end
end
