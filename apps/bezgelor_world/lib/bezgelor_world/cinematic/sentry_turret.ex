defmodule BezgelorWorld.Cinematic.SentryTurret do
  @moduledoc """
  The Eldan sentry turret of Western Grimvault comes in and fires at the Clone of Stormtalon: played as the Turret
  Control Board is used in "We Built This Sentry" (8574, Dominion, and 8984, Exile;
  `BezgelorWorld.Scripts.SentryTurret`).

  A recording of the released game shows it (BezScemy, WildStar F2P PVE - Medic Gameplay Walkthrough Part 26 -
  Western Grimvault Questing (2017), https://www.youtube.com/watch?v=Bfzosh-Ny0w&t=900, 15:01 to 15:19, the Dominion
  one). Its times are read from there (docs/design/designed-values.md); the turret's animation begins
  at 1.25 s, so that its beam comes when the recorded one does. From the client's tables:

    * the camera: Spline2 20111 (8984: 20025), 9.97 s, the path of the recording's camera, which then stands still;
    * the clone: Creature2 58982 "Clone of Stormtalon - Cinematic Spawn - Grimvault T2E1", at WorldLocation2 41160
      (41276), the row before the turret's, which no table names either: projected into the camera's picture it is where
      the recording shows the clone, which the captured "Clone of Stormtalon - Prop" (58981) 21 m (23 m) from it is not;
    * its end: it folds its wings before it, rears up and cries out, which is the model's death (animation 165, by
      VisualEffect 1699), and is gone in the blast of the beam before it has fallen. The blast is VisualEffect 27953, 10
      times its model's size, which no table ties to the scene: the one that looks as the recorded one does. It is on
      Creature2 52090 "Turret Beam Target Unit - Turret Firing - DOM - Designer Cinematic", a unit without a model;
    * the turret: Creature2 51923 "Cinematic - Eldan Sentry Turret", at WorldLocation2 41161 (41277), which no table
      names: the turret's place worked out from seven frames of the recording lies over it. The Exile one, 51924 "EX", is
      not used: it looks the same, but its own Creature2ActionSet (2750) plays the arrival below 3 s after it is shown, a
      second white flash;
    * its fire: the model's own animation 5645 "Cinematic_Misc_01", 21.666 s, which VisualEffect 34616 plays for as long:
      the level gun, the glow as it charges and the green beam to the end, as recorded. No table ties the effect to the
      scene; an actor that is only created as it comes in would begin the animation there, so the turret is there from
      the start, out of sight;
    * how it comes in, white and with a streak from above: VisualEffect 27790, "Eldan Teleport In" of the
      Creature2ActionSet 2750 "Q8574 Q8984 - Giant Turret FX".

  The Exile one is on no recording: the same times with its own camera and places. The client's Cinematic row is
  not known (0).
  """
  use BezgelorWorld.Cinematic

  @exile 167
  @turret 51_923
  @clone 58_982
  @target 52_090
  @teleport_in 27_790
  @fire 34_616
  @death 1_699
  @blast 27_953
  @mute_game_audio 21_853

  # ms after the cinematic is sent
  @fire_from 1_250
  @turret_in 5_000
  @clone_dies 11_300
  @blast_at 13_000
  @clone_gone 13_200
  @duration 18_300

  # Where the beam meets the clone: this far over its feet and before them (m).
  @blast_up 16.0
  @blast_ahead 12.0

  @impl true
  def build(viewer) do
    set = set(viewer.faction)
    # (0x6: with the birth sequence, 0x1, the client never draws it)
    turret = actor(@turret, 0x6, set.turret_yaw, set.turret_at)
    clone = actor(@clone, 0x6, set.clone_yaw, set.clone_at)
    # (the blast outlasts the clone, and an effect goes with the actor it is on)
    target = actor(@target, 0x6, nil, before(set.clone_at, set.clone_yaw))

    new(id: 0, duration: @duration, flags: 0x7, cancel: 2)
    |> start_transition(transition(0, 0x1, 2, 750, 0, 1500))
    |> end_transition(transition(@duration - 1000, 0x0, 0, 1000, 0, 1000))
    |> add_actor(clone, [visual_effect(@death, 0, delay: @clone_dies)])
    |> add_actor(target, [visual_effect(@blast, 0, delay: @blast_at)])
    |> add_actor(turret, [
      visual_effect(@fire, 0, delay: @fire_from),
      visual_effect(@teleport_in, 0, delay: @turret_in)
    ])
    |> actor_visibility(turret, 0, true)
    |> actor_visibility(turret, @turret_in, false)
    |> actor_visibility(clone, @clone_gone, true)
    |> add_camera(spline_camera(set.camera, 0, 0, 1.0) |> camera_transition(0, 0, 1500, 0, 1500))
    |> add_keyframes([visual_effect(@mute_game_audio, viewer.guid)])
  end

  @doc "How long it lasts (ms)."
  def duration_ms, do: @duration

  @doc "What a side sees: the turret's place, the clone's place and the camera."
  def set(@exile),
    do: %{
      turret_at: {-672.7, -873.0, -4701.9},
      turret_yaw: -2.88,
      clone_at: {-552.0, -693.6, -4383.0},
      clone_yaw: 0.438,
      camera: 20_025
    }

  def set(_dominion),
    do: %{
      turret_at: {-673.7, -873.0, -3488.3},
      turret_yaw: -0.4,
      clone_at: {-577.5, -695.2, -3815.6},
      clone_yaw: 2.882,
      camera: 20_111
    }

  defp before({x, y, z}, yaw),
    do: {x - :math.sin(yaw) * @blast_ahead, y + @blast_up, z - :math.cos(yaw) * @blast_ahead}
end
