defmodule BezgelorWorld.Cinematic.CrimsonIsleOnCreate do
  @moduledoc """
  "GC011 - Chua Arrival" (Crimson Isle): the drill that brings the player to Mondo's Beachhead lands in the sand.
  Played by the Crimson Isle map script to a player without "Mind the Mines, Scrap the Scrab" (5593).

  Mondo's voice-over (visual effect 30484) and the four subtitles are NexusForever's `CrimsonIsleOnCreate`. NF had
  neither the drill nor a camera for it ("Need parse of Crimson Isle cinematic") and named 72364 as its Spline2:
  that is a Creature2 id, the client has no such spline, so the scene had no picture.

  From the client data (no capture or retail video of it was found):

    * the drill is the map's own prop 1622093 (the model Cine_CrimsonIsle_ChuaArrival), so the actor is bound to it:
      a drill of its own (Creature2 33420) stands beside the prop as a second one. The actor is 34156, "Generic Unit -
      Cinematic Active Prop Controller 1", the unit the captures bind to that prop in the world;
    * the model's sequence "Cinematic_Misc_01" is the whole scene, 20.5 s, played by VisualEffect 11096, and its next
      three sequences are its shots, cut at 7.667 s and 13.333 s;
    * the Spline2 cameras 9859 (7.6 s), 9860 (5.6 s) and 9861 (7.133 s) are those three shots. The first node of
      each is the same point, the scene's origin: where the drill stands;
    * the music is VisualEffect 19968 (its sound event is "Play_Crimson_Isle_Chua_Drill_Intro_Cinematic") and the
      sounds are 22516 ("Play_ChuaArrival_Cinematic_FX_Mix"). As in the captured Levian Bay arrival they play on the
      player from the start, with 21853 muting the game's audio.

  The last shot turns until it looks at the spot the server sets the player down on, so the player's own character,
  hidden with every unit when a cinematic starts, is shown from that cut on.

  Guessed: the white-out over the last second.
  """
  use BezgelorWorld.Cinematic

  alias BezgelorProtocol.Packets.World

  @vo_mondo 30_484
  @music 19_968
  @sounds 22_516
  @mute_game_audio 21_853
  @controller 34_156
  @drill_prop 1_622_093
  @whole_scene 11_096
  @origin {-8246.13, -994.4707, -235.95557}

  @shots [{9859, 0}, {9860, 7667}, {9861, 13_333}]
  @last_shot 13_333
  # The scene's 20.5 s and half a second of white.
  @duration 21_000

  @impl true
  def build(viewer) do
    new(id: 35, duration: @duration, flags: 0x7, cancel: 2)
    |> start_transition(transition(0, 0x1 + 0x4, 1, 1500, 0, 1500))
    |> end_transition(transition(@duration - 1000, 0x0, 0, 1000, 0, 1000))
    |> add_actor(actor(@controller, 0x6, nil, @origin, prop: @drill_prop), [
      visual_effect(@whole_scene)
    ])
    |> add_text(578_443, 1000, 2500)
    |> add_text(578_444, 2600, 8000)
    |> add_text(578_445, 8100, 12_600)
    |> add_text(578_446, 12_700, 16_500)
    |> add_spline_shots(@shots)
    |> scale_transition(2, 1500, 0, 1500)
    |> add_keyframes([
      visual_effect(@mute_game_audio, viewer.guid),
      visual_effect(@music, viewer.guid),
      visual_effect(@sounds, viewer.guid),
      visual_effect(@vo_mondo, viewer.guid, delay: 950),
      %World.ServerCinematicActorVisibility{
        delay: @last_shot,
        unit_id: viewer.guid,
        hide: false
      }
    ])
  end
end
