defmodule BezgelorWorld.Cinematic.EscapeFromICIBase do
  @moduledoc """
  "GC063 - Escape from ICI Base" (Whitevale): Agent Hawke's chopper leaves the roof of the bunker and flies over Junction
  Snowshadow while the charges of the Black Hoods go off. Played when the player boards it in "Escape from Junction
  Snowshadow" (5112; `BezgelorWorld.Scripts.JunctionSnowshadow`).

  No capture holds it; it is put together from the client data and two recordings of the live game and its beta
  (https://www.youtube.com/watch?v=cEjp957jYxA&t=1066s, 17:46 to 18:09, 2015, and
  https://www.youtube.com/watch?v=s81vlgryVcE&t=97s, 1:37 to 1:59, 2014):

    * the actors are Creature2 47823 ("GC063 - Escape from ICI Base - Attack Ship") and 47825 ("... - Explosions"). Their
      sequence "Cinematic_Misc_01" (VisualEffect 11096) lasts 22 s, as long as the scene in both recordings;
    * the camera is the one of the ship's own model (camera id 6): one shot, from the roof until the whole base is in view;
    * the scene's origin, where the actors stand, is WorldLocation2 38516, on the roof 5 m from the hatch, which no table
      names: from there the model's camera has the hatch where the recordings have it, and its way ends over the base;
    * the subtitles are the texts 578507 to 578510, at the times the first recording shows them (the second is from before
      they were made); the voice is VisualEffect 30515 ("Play_Cinematic_GC063_AvraDarkos_01");
    * the sounds are VisualEffects 28289 ("Play_gc063_Escape_FromI_Ici_Base_SoundFX") and 35902
      ("Play_gc063_Escape_from_ICI"), with 21853 muting the game's audio, as in `BezgelorWorld.Cinematic.CrimsonIsleOnCreate`.
  """
  use BezgelorWorld.Cinematic

  @ship 47_823
  @explosions 47_825
  @origin {6370.8208, -692.061, -83.7571}
  @whole_scene 11_096
  @camera 6

  @mute_game_audio 21_853
  @sounds [28_289, 35_902]
  @voice 30_515

  # It comes out of the black the script's fade has left (`{:fade, player}`), and ends in black: 1 s into it, 1.2 s of it, as
  # in the second recording.
  @duration 22_000

  @impl true
  def build(viewer) do
    scene = [visual_effect(@whole_scene)]
    ship = actor(@ship, 0x6, :math.pi(), @origin)

    new(id: 63, duration: @duration, flags: 0x7, cancel: 2)
    |> start_transition(transition(0, 0x1, 2, 1000, 1200, 400))
    |> end_transition(transition(@duration - 1_000, 0x0, 0, 1000, 0, 1000))
    |> add_actor(ship, scene)
    |> add_actor(actor(@explosions, 0x6, :math.pi(), @origin), scene)
    |> add_rig_shots(ship, [{@camera, 0}], 1_500)
    |> add_text(578_507, 3_200, 6_300)
    |> add_text(578_508, 6_400, 9_100)
    |> add_text(578_509, 9_200, 12_100)
    |> add_text(578_510, 12_200, 16_200)
    |> add_keyframes(
      for(id <- [@mute_game_audio | @sounds], do: visual_effect(id, viewer.guid)) ++
        [visual_effect(@voice, viewer.guid, delay: 3_200)]
    )
  end

  @doc "How long it lasts (ms)."
  def duration_ms, do: @duration
end
