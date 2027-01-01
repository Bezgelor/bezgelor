defmodule BezgelorWorld.Cinematic.ExoLabElderCube do
  @moduledoc """
  "GC086 - Elder Cube Activation" (Cinematic 86, Exo-Lab XC42 in Malgrave): Artemis Zin lets the Elder Cube into her, and the
  cube makes Kevo its guard. Played to a player who catches up with the two in the cube room, in "A Race Against Time" (7376)
  and "No Time to Lose" (7377, `BezgelorWorld.Scripts.ExoLabXc42`).

  No capture holds it. It is put together from the client data and two recordings of the live servers, both of Exiles:
  https://www.youtube.com/watch?v=J6nSoJ-Dwog&t=8323s (the picture) and https://www.youtube.com/watch?v=6KmzJS9uvn4&t=4299s
  (the sound).

  From the client data:

    * the actors are the creatures named for it: Artemis (56502), Kevo (56506), the augmented Kevo (60368), the cube with its
      ring (56507), the cambots (56508), the effects (56503) and the cameras' model (56505). VisualEffect 19480 plays the
      sequence 5664 of each, 54.333 s, and the models' own movement brings them in and takes them out: at 47.1 s, out of the
      picture, one Kevo sinks into the floor and the other comes out of it. There are two of the augmented one. 60369 wears
      the plain one's outfit (10302); the recordings show that of 60368 (9478), the cube's green parts on him, although the
      client's description calls this one "Old Augmented Kevo";
    * the cameras' model has the cameras 7 to 23, one for each of its sequences 5645 to 5661, whose starts are the cuts. The
      recordings cut there, to 0.1 s;
    * the texts are 580729 to 580735, the same for both factions; the sounds bear the scene's name (SoundEvent, GC086).

  From the recordings: when each line shows (to 0.1 s), the fades (1.5 s out of black and into it), the 1.2 s of black before
  the first picture, and where each sound begins: the client's own files, found in the second recording's sound to 0.01 s.
  The music, the effects and Kevo's track run from the first frame. Four more of Artemis' (30456, 30461, 30462, 30463) are
  in no place of it, so they are not played.

  The models are there from the start of the black and begin to move at its end. A client needs up to 0.9 s to have them
  ready, and one that is told to begin at once shows them that much behind the cuts.

  A copy of the player stands behind Kevo in every shot that shows the floor, an Aurin in either recording and at the same
  place. It is measured in two shots through the client's own cameras, which put Kevo and Artemis where the picture has them; the
  two agree to 0.1 m.

  Derived: the origin is WorldLocation2 45773, unrotated: it puts the scene's ring over the stage of the room, and Kevo's and
  Artemis' feet on the floor.
  """
  use BezgelorWorld.Cinematic

  alias BezgelorCore.Telegraph

  @origin {17.440002, 0.919922, -7.419983}
  @player {23.3, -0.08, -19.0}
  @ring {17.2, 15.9, -54.0}

  @cameras_model 56_505
  @models [56_502, 56_506, 60_368, 56_507, 56_508, 56_503]
  @whole_scene 19_480
  @cameras [
    {7, 0},
    {8, 3_867},
    {9, 9_533},
    {10, 12_233},
    {11, 14_200},
    {12, 15_700},
    {13, 17_700},
    {14, 20_100},
    {15, 21_700},
    {16, 25_033},
    {17, 31_967},
    {18, 33_367},
    {19, 35_700},
    {20, 39_533},
    {21, 42_200},
    {22, 46_833},
    {23, 48_867}
  ]
  # The length of the models' sequence, and the black before it. Every other time here is from the first picture.
  @sequence 54_333
  @lead_ms 1_200
  @duration @lead_ms + @sequence
  @fade_ms 1_500

  # {the text, from, to}
  @lines [
    {580_729, 5_100, 8_000},
    {580_730, 9_100, 13_000},
    {580_731, 13_800, 16_000},
    {580_732, 19_000, 23_000},
    {580_733, 25_900, 30_000},
    {580_734, 30_700, 35_000},
    {580_735, 41_000, 43_900}
  ]

  @music 35_908
  @effects 35_609
  @kevos_track 30_648
  @mute_game_audio 21_853
  # {the voice, from}: Artemis' two, then the cube's four.
  @voices [
    {30_458, 5_010},
    {30_459, 8_400},
    {35_610, 18_840},
    {35_611, 25_000},
    {35_612, 29_800},
    {35_613, 41_000}
  ]

  @doc "How long it plays, ms, from the black before its first picture."
  def duration_ms, do: @duration

  @impl true
  def build(viewer) do
    rig = model(@cameras_model)

    c =
      new(id: 86, duration: @duration, flags: 0x7, cancel: 2)
      |> start_transition(transition(0, 0x1, 2, @fade_ms, 0, @fade_ms))
      |> end_transition(transition(@duration - @fade_ms, 0x0, 0, @fade_ms, 0, @fade_ms))

    c = Enum.reduce(@models, c, &add_actor(&2, model(&1), scene()))

    c =
      c
      |> add_actor(rig, scene())
      # (creature 0 is a copy of the player)
      |> add_actor(actor(0, 0x7, Telegraph.angle_to(@player, @ring), @player))
      |> add_camera(shots(rig))

    @lines
    |> Enum.reduce(c, fn {text, from, to}, c ->
      add_text(c, text, @lead_ms + from, @lead_ms + to)
    end)
    |> add_keyframes([visual_effect(@mute_game_audio, viewer.guid)])
    |> add_keyframes(
      for {sound, from} <- [{@music, 0}, {@effects, 0}, {@kevos_track, 0} | @voices],
          do: visual_effect(sound, viewer.guid, delay: @lead_ms + from)
    )
  end

  # The first shot comes out of its own black, the others are cut hard.
  defp shots(rig) do
    [{first, 0} | cuts] = @cameras
    opening = actor_camera(rig, first, 0, true, 2, 0, @lead_ms, @fade_ms)

    Enum.reduce(cuts, opening, fn {id, at}, camera ->
      camera
      |> camera_attach(rig, @lead_ms + at, id)
      |> camera_transition(@lead_ms + at, 0, 0, 0, 0)
    end)
  end

  defp model(creature), do: actor(creature, 0x6, :math.pi(), @origin)
  defp scene, do: [visual_effect(@whole_scene, 0, delay: @lead_ms)]
end
