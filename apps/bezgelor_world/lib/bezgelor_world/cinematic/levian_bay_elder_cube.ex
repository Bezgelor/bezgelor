defmodule BezgelorWorld.Cinematic.LevianBayElderCube do
  @moduledoc """
  "GC031 - Elder Cube" (Levian Bay): Artemis Zin unlocks the Elder Cube before her cambots. Played for "The Elder
  Cube" (8826, `BezgelorWorld.Scripts.LevianBayCinematics`). Retail:
  https://www.youtube.com/watch?v=9BXloggrupk&t=2019s

  No capture holds it; it is put together from the client data and that video:

    * the actors named GC031 stand at one place, the cube's holder's: the Caretaker (37845), Artemis Zin (37846), the
      cambots (37848) and the cameras' model (40877). The holder is the map's own prop 2391884, which has the scene's
      sequences; the world unit the captures bind to it (30528) plays it, so the scene's copy (37847) is not needed.
      VisualEffect 19480 plays the sequence 5664 of each, 51.467 s;
    * the cameras' model has the camera ids 7 to 15, one for each of its next nine sequences, whose lengths give the
      cuts. The video cuts there;
    * the shots 2 and 9 are a cambot's picture, in black and white: the sky 38084. The rest from the third shot on, and
      the first, have the vault's foggy one (38089). Each is ended at its cut: they have no length of their own;
    * the subtitles are the texts 578473 to 578480, at the times the video shows them. There are seven voices for the
      eight: the first (30495, 10.2 s) has the first three texts, and the last (30507, 0.8 s) has none. Their
      times are where the client's sound files are found in the video's sound, up to 0.7 s before the text. The music
      is 24611 ("Play_Cinematic_Eldercube") and the sounds are 24613, with 21853 muting the game's audio, as in
      `BezgelorWorld.Cinematic.LevianBayOnCreate`.

  Guessed: the fades.
  """
  use BezgelorWorld.Cinematic

  @origin {-2712.345, -1326.34, -5982.11}
  @holder 30_528
  @holder_prop 2_391_884
  @caretaker 37_845
  @artemis 37_846
  @cambots 37_848
  @cameras_model 40_877

  @whole_scene 19_480
  @music 24_611
  @sounds 24_613
  @mute_game_audio 21_853
  @vault_sky 38_089
  @cambot_sky 38_084

  @cameras [
    {7, 0},
    {8, 6000},
    {9, 10_867},
    {10, 20_167},
    {11, 22_834},
    {12, 28_167},
    {13, 33_134},
    {14, 35_434},
    {15, 44_367}
  ]
  @duration 51_467

  # {the sky, from, to}
  @skies [
    {@vault_sky, 0, 6000},
    {@cambot_sky, 6000, 10_867},
    {@vault_sky, 10_867, 44_367},
    {@cambot_sky, 44_367, @duration}
  ]

  # {the text, from, to}
  @lines [
    {578_473, 1100, 5400},
    {578_474, 5600, 9300},
    {578_475, 9400, 12_000},
    {578_476, 12_150, 17_850},
    {578_477, 18_150, 21_900},
    {578_478, 22_450, 26_900},
    {578_479, 27_050, 43_400},
    {578_480, 43_550, 46_950}
  ]

  # {the voice, from}: Artemis Zin's first holds the first three texts, her last has none.
  @voices [
    {30_495, 1100},
    {30_491, 11_950},
    {30_500, 17_750},
    {30_505, 21_500},
    {30_493, 26_750},
    {30_506, 42_850},
    {30_507, 48_700}
  ]

  @doc "How long the cinematic plays (ms)."
  def duration_ms, do: @duration

  @impl true
  def build(viewer) do
    rig = scene_actor(@cameras_model)

    c =
      new(id: 31, duration: @duration, flags: 0x7, cancel: 2)
      |> start_transition(transition(0, 0x1, 2, 1000, 0, 1500))
      |> end_transition(transition(@duration - 1000, 0x0, 0, 1000, 0, 1000))
      |> add_actor(actor(@holder, 0x6, nil, @origin, prop: @holder_prop), scene())
      |> add_actor(scene_actor(@caretaker), scene())
      |> add_actor(scene_actor(@artemis), scene())
      |> add_actor(scene_actor(@cambots), scene())
      |> add_actor(rig, scene())
      |> add_rig_shots(rig, @cameras)

    @lines
    |> Enum.reduce(c, fn {text, from, to}, c -> add_text(c, text, from, to) end)
    |> add_keyframes([
      visual_effect(@mute_game_audio, viewer.guid),
      visual_effect(@music, viewer.guid),
      visual_effect(@sounds, viewer.guid)
    ])
    |> add_keyframes(
      for {sky, from, to} <- @skies do
        visual_effect(sky, viewer.guid,
          delay: from,
          duration: to - from,
          remove_on_camera_end: true
        )
      end
    )
    |> add_keyframes(
      for {voice, from} <- @voices do
        visual_effect(voice, viewer.guid, delay: from)
      end
    )
  end

  defp scene_actor(creature), do: actor(creature, 0x6, :math.pi(), @origin)
  defp scene, do: [visual_effect(@whole_scene)]
end
