defmodule BezgelorWorld.Quest.ExoLabElderCubeTest do
  @moduledoc """
  What the scene of the cube in Exo-Lab XC42 holds (`BezgelorWorld.Cinematic.ExoLabElderCube`, Cinematic 86): the rig, its
  cuts, the lines and the sounds. When it plays, and for whom, is `BezgelorWorld.Quest.ExoLabXc42SceneTest`.

  The times are those of https://www.youtube.com/watch?v=J6nSoJ-Dwog&t=8323s (picture) and
  https://www.youtube.com/watch?v=6KmzJS9uvn4&t=4299s (sound).
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorProtocol.ClientOracle
  alias BezgelorProtocol.Packets.World
  alias BezgelorWorld.Cinematic
  alias BezgelorWorld.Cinematic.ExoLabElderCube

  @exile %{guid: 0x2000_0042, position: {16.4, -0.08, 1.8}, faction: 167, race: 4}
  @dominion %{guid: 0x2000_0043, position: {16.4, -0.08, 1.8}, faction: 166, race: 12}
  # WorldLocation2: the scene's origin, and the ring the player faces.
  @origin 45_773
  @cameras_model 56_505
  @whole_scene 19_480
  # The black before the first picture, ms: from there on the times of the recordings, and of the models' sequences.
  @lead 1_200
  @scene 54_333
  # The sequences 5645 to 5661 of the cameras' model (ModelSequence), one for each of its cameras: their starts, ms.
  @cuts [
    0,
    3_867,
    9_533,
    12_233,
    14_200,
    15_700,
    17_700,
    20_100,
    21_700,
    25_033,
    31_967,
    33_367,
    35_700,
    39_533,
    42_200,
    46_833,
    48_867
  ]

  setup do
    %{packets: packets(@exile)}
  end

  test "the client's Cinematic row 86: a black, then as long as its models play" do
    [notify | _] = packets = packets(@exile)
    whole = @lead + @scene
    assert %{cinematic_id: 86, flags: 7, cancel_mode: 2, delay: ^whole} = notify
    assert ExoLabElderCube.duration_ms() == whole
    for %{delay: delay} <- packets, do: assert(delay in 0..whole)
  end

  # A client needs up to 0.9 s to have a model ready, and its sequence begins no sooner than that. Told to begin with the
  # scene, they were 0.3 to 0.8 s behind its cuts.
  test "seven models at one place, there in the black, and moving from the first picture on", %{
    packets: packets
  } do
    models = for a <- actors(packets), a.creature2_id != 0, do: a
    {:ok, at} = Store.get_world_location(@origin)

    # (60369, "Augmented Kevo", is not used: he wears the plain Kevo's outfit, and the recordings show the cube's on him)
    assert models |> Enum.map(& &1.creature2_id) |> Enum.sort() ==
             [56_502, 56_503, 56_505, 56_506, 56_507, 56_508, 60_368]

    for model <- models do
      assert model.delay == 0
      assert model.position == {at.position0, at.position1, at.position2}
      assert [%{visual_effect_id: @whole_scene, delay: @lead}] = effects(packets, model.unit_id)
    end
  end

  test "out of black and into it again, as long as in the recordings", %{packets: packets} do
    assert [%{duration_start: 1_500, duration_end: 1_500, end_transition: 2}, last] =
             for(%World.ServerCinematicCamera{} = c <- packets, do: c)

    assert last.delay == @lead + @scene - 1_500

    # The first shot comes in out of its own black (2), the others with a cut (0).
    assert [{0, 2, 0, @lead, 1_500} | cuts] =
             for(
               %World.ServerCinematicCameraTransition{} = t <- packets,
               do: {t.delay, t.type, t.duration_start, t.duration_mid, t.duration_end}
             )

    assert cuts == for(at <- tl(@cuts), do: {@lead + at, 0, 0, 0, 0})
  end

  test "a copy of the player stands behind Kevo and looks at the cube", %{packets: packets} do
    assert [%{unit_id: copy, position: {x, y, z}}] =
             for(a <- actors(packets), a.creature2_id == 0, do: a)

    # Measured in two shots of the recording, to 0.1 m, by the client's own cameras.
    assert_in_delta x, 23.3, 0.15
    assert_in_delta y, -0.08, 0.01
    assert_in_delta z, -19.0, 0.15

    assert [angle] =
             for(
               %World.ServerCinematicActorAngle{unit_id: ^copy, angle: angle} <- packets,
               do: angle
             )

    # To the ring at (17.2, -54): north, and a little west (0 is north, and left is positive).
    assert_in_delta angle, :math.atan2(6.1, 35.0), 0.02
  end

  test "seventeen shots, cut where the model's sequences begin", %{packets: packets} do
    [%{unit_id: rig}] = for a <- actors(packets), a.creature2_id == @cameras_model, do: a
    shots = for %World.ServerCinematicCameraAttach{} = shot <- packets, do: shot
    assert Enum.all?(shots, &(&1.parent_unit_id == rig))
    assert Enum.map(shots, & &1.attach_id) == Enum.to_list(7..23)
    assert Enum.map(shots, & &1.delay) == [0 | for(at <- tl(@cuts), do: @lead + at)]
  end

  test "the lines, one at a time, and the sounds", %{packets: packets} do
    texts =
      for %World.ServerCinematicText{delay: at, localized_text_id: id} <- packets, do: {id, at}

    shown =
      texts
      |> Enum.chunk_every(2)
      |> Enum.map(fn [{id, from}, {0, to}] when id > 0 and to > from -> {id, from, to} end)

    # Measured in both recordings by the picture, which agree to 0.05 s.
    lines = [
      {580_729, 5_100, 8_000},
      {580_730, 9_100, 13_000},
      {580_731, 13_830, 16_000},
      {580_732, 19_020, 23_000},
      {580_733, 25_920, 30_000},
      {580_734, 30_710, 35_000},
      {580_735, 41_000, 43_900}
    ]

    assert length(shown) == length(lines)

    for {{id, from, to}, {line, first, last}} <- Enum.zip(shown, lines) do
      assert id == line
      assert_in_delta from, @lead + first, 50
      assert_in_delta to, @lead + last, 50
    end

    heard = Map.new(effects(packets, @exile.guid), &{&1.visual_effect_id, &1.delay})

    # The music, the effects and Kevo's own track, with "Little Miss! No...!" in it, run from the first picture. (21853
    # mutes the game's own sound.)
    assert %{21_853 => 0, 35_908 => @lead, 35_609 => @lead, 30_648 => @lead} = heard

    # Artemis' two and the cube's four, where the client's own files lie in the sound of the recording.
    for {voice, at} <- [
          {30_458, 5_010},
          {30_459, 8_405},
          {35_610, 18_837},
          {35_611, 25_002},
          {35_612, 29_802},
          {35_613, 41_002}
        ],
        do: assert_in_delta(heard[voice], @lead + at, 50)

    # Four more of hers are in the client and in no recording.
    assert map_size(heard) == 10
  end

  test "the client takes every packet, for both sides alike" do
    kinds = fn viewer -> viewer |> packets() |> Enum.map(& &1.__struct__) end
    assert kinds.(@exile) == kinds.(@dominion)

    if ClientOracle.available?() do
      for packet <- packets(@exile) do
        payload = ClientOracle.encode(packet.__struct__, packet)
        assert :ok == ClientOracle.accepts?(packet.__struct__.opcode(), payload), inspect(packet)
      end
    end
  end

  defp packets(viewer), do: Cinematic.packets(ExoLabElderCube.build(viewer), viewer)
  defp actors(packets), do: for(%World.ServerCinematicActorAdd{} = a <- packets, do: a)

  defp effects(packets, unit),
    do: for(%World.ServerCinematicVisualEffectAdd{unit_id: ^unit} = e <- packets, do: e)
end
