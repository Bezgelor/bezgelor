defmodule BezgelorWorld.Scripts.OpeningDoors.Scenes do
  @moduledoc """
  Core Control and the mainframe as two recordings of the live game show them (LovOx8tUx18, 2016, 0:20 to 5:00;
  the chat of E7QR8vuJqHA, 2014, 5:24 to 9:56): who says what and when, counted from the talk, the console or the
  death that starts a scene. Texts are LocalizedText ids; `:datachron` lines are the communicator's.

  A scene ends the one before it: a player who is quicker than the talk gets the next step's lines, not both.
  """

  @scenes %{
    # She gives her name as the Mysterious Apparition (Creature2 50421), and is Drusera, whom the player can talk to, 5.5 s
    # later.
    intro: [
      {300, :unnamed},
      {2_500, {:say, :apparition, 441_243}},
      {8_000, :named}
    ],
    meeting: [
      {1, {:say, :guide, 441_244}},
      {9_000, {:say, :guide, 441_245}},
      {14_500, {:place, :console}},
      {18_000, {:say, :guide, 441_246}}
    ],
    core: [
      {1_500, {:say, :avatar, 441_247}},
      {7_000, {:say, :avatar, 441_248}},
      {14_000, {:datachron, :guide, [441_249, 441_250]}}
    ],
    security: [
      {500, {:say, {:creature_id, 48_303}, 443_922}},
      {1_500, {:say, :guide, 441_252}},
      {4_000, {:walk, :personnel}}
    ],
    personnel: [
      {1_500, {:say, {:creature_id, 48_302}, 456_006}},
      {6_000, {:say, {:creature_id, 48_302}, 443_923}},
      {6_000, :looks},
      {6_400, {:say, :guide, 441_254}},
      {10_000, {:datachron, :avatar, [441_255]}},
      # (he names the Construct as it comes)
      {19_000, {:datachron, :avatar, [441_256]}}
    ],
    sleep: [
      {1, {:say, :guide, 441_257}},
      {1_500, {:say, :avatar, 441_259}},
      {3_000, {:say, :guide, 441_267}},
      {7_500, {:say, :guide, 441_268}}
    ],
    # The cube is read already, as on every visit after the first: she speaks of what comes after it.
    late_sleep: [
      {1, {:say, :guide, 441_257}},
      {1_500, {:say, :avatar, 441_259}},
      {3_000, {:say, :guide, 441_267}},
      {7_500, {:say, :guide, 532_278}}
    ],
    # It counts in the moment she begins.
    cube_in_sleep: [
      {1_500, {:say, :avatar, 441_259}},
      {3_000, {:say, :guide, 441_267}},
      {7_500, {:say, :guide, 532_278}}
    ],
    cube: [{1_000, {:say, :guide, 532_278}}],
    briefing: [
      {500, {:say, :guide, 532_302}},
      {6_500, {:say, :guide, 532_304}},
      {10_000, :dismiss}
    ],
    mainframe: [
      {500, {:say, {:panel, 48_305}, 469_964, 440_413}},
      {500, {:place, :mainframe}},
      {4_500, {:say, :guide, 441_269}},
      {10_000, {:say, :guide, 441_270}},
      {16_000, :dismiss}
    ],
    earth_fire: [
      {1, :dismiss},
      {1, {:say, {:panel, 48_306}, 442_794, 440_414}},
      {2_000, {:calls, [6601, 6602]}}
    ],
    water_air: [
      {1, :dismiss},
      {1, {:say, {:panel, 48_307}, 442_795, 440_415}},
      {3_000, {:say, {:panel, 48_307}, 442_796, 440_415}},
      {6_000, {:calls, [6604, 6605]}}
    ]
  }

  @doc "Start `scene` for the player. It takes the place of another one: a player has one scene, and one timer for it."
  def play(guid, scene), do: next(guid, 0, Map.fetch!(@scenes, scene))

  @doc "What is left of a scene once it has come to `at` (ms from its start)."
  def next(_guid, _at, []), do: []

  def next(guid, at, [{ms, _step} | _] = steps),
    do: [{:timer, {:scene, guid}, max(ms - at, 1), steps}]

  def stop(guid), do: [{:cancel_timer, {:scene, guid}}]
end
