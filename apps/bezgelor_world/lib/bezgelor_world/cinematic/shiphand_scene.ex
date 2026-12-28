defmodule BezgelorWorld.Cinematic.ShiphandScene do
  @moduledoc """
  What the arrival and departure cinematics of a Shiphand mission have in common (`OutpostM13Arrival`, `OutpostM13Departure`,
  `InfestationArrival`, `InfestationDeparture`).

  Each is a set of models (the "GC" rows of Creature2) that share one origin and one clock: the sequence "Cinematic_Misc_00"
  (7832, played by VisualEffect 45237) runs each of them through the whole cinematic, and the camera model's attachments 7, 8, 9
  and so on are its shots. The scene fades in from black and out to black, and may be skipped.

  A cinematic hides the world's units, not the props of its map, and a unit bound to a prop (ActivePropId) does not change
  that: the client's hiding only reaches a model the unit has of its own (WildStar64.exe `0x140459aa2`). What a bound unit does
  do is animate the prop. The parked ships' models have a sequence for being away, AP_State3_Idle (6670): it holds the ship
  below the ground. So a prop that would stand in the picture gets a bound actor, Creature2 34156 "Generic Unit - Cinematic
  Active Prop Controller 1", that plays it (VisualEffect 18643). When the actor goes, the client gives the prop back to the
  world's unit on it (34156 again, among the instance's spawns), and the ship stands there as before.

  An arrival may end where the group stands (`:arrive`): the viewer's copy rides the scene's "Player" model, and the world's
  units, the rest of the group among them, are shown again for the last shot. ServerCinematicActorVisibility for unit 0 is the
  whole world, for a guid that unit alone, and a unit hidden by its guid stays hidden when the world is shown
  (WildStar64.exe `0x1405cf640`, `0x140459b3e`): the viewer's own unit is, or they would stand there twice.
  """
  import BezgelorWorld.Cinematic

  alias BezgelorProtocol.Packets.World

  @whole_sequence 45_237
  @mute_game_audio 21_853
  @prop_controller 34_156
  @prop_away 18_643

  @doc """
  Builds one. `scene`:

    * `:origin`, `:duration` (ms)
    * `:actors` - Creature2 ids, the camera first
    * `:props_away` - `[{map prop, its position}]`, the props to keep out of the picture
    * `:shots` - `[{camera attachment, when it begins}]`, or `{attachment, begins, fade}` for one that comes out of black
      over `fade` ms
    * `:sound` - VisualEffect
    * `:fade` - `{in, out}` (ms)
    * `:texts` - `[{LocalizedText, from, until}]`, the subtitles
    * `:effects` - `[{VisualEffect, options}]` on the viewer
    * `:arrive` (optional) - `{Creature2 of the "Player" actor, its attachment, when the world is shown}`
  """
  def build(viewer, %{duration: duration, fade: {fade_in, fade_out}} = scene) do
    c =
      new(duration: duration, flags: 0x7, cancel: 2)
      |> start_transition(transition(0, 0x1, 2, fade_in, 0, fade_in))
      |> end_transition(transition(duration - fade_out, 0x0, 0, fade_out, 0, fade_out))

    # The models face the way a map prop without a rotation does: for a unit, a half turn.
    c =
      for creature <- scene.actors, reduce: c do
        c ->
          add_actor(c, actor(creature, 0x6, :math.pi(), scene.origin), [
            visual_effect(@whole_sequence)
          ])
      end

    c =
      for {prop, position} <- scene.props_away, reduce: c do
        c ->
          add_actor(c, actor(@prop_controller, 0x6, 0.0, position, prop: prop), [
            visual_effect(@prop_away)
          ])
      end

    c =
      for {text, from, until} <- scene.texts, reduce: c, do: (c -> add_text(c, text, from, until))

    camera = get_actor(c, hd(scene.actors))

    shots =
      for shot <- scene.shots, reduce: [] do
        shots -> shots ++ shot(camera, shot)
      end

    c
    |> arrive(viewer, scene)
    |> add_camera(shots)
    |> scale_transition(2, 1500, 0, 1500)
    |> add_keyframes(
      for({id, opts} <- scene.effects, do: visual_effect(id, viewer.guid, opts)) ++
        [visual_effect(@mute_game_audio, viewer.guid), visual_effect(scene.sound, viewer.guid)]
    )
  end

  @cut 0
  @through_black 3

  defp shot(camera, {attachment, delay}),
    do: [] |> camera_attach(camera, delay, attachment) |> camera_transition(delay, @cut)

  defp shot(camera, {attachment, delay, fade}),
    do:
      []
      |> camera_attach(camera, delay, attachment)
      |> camera_transition(delay, @through_black, 0, 0, fade)

  defp arrive(c, viewer, %{arrive: {creature, attachment, delay}} = scene) do
    c
    |> set_player_actor(get_actor(c, creature), scene.origin, attachment)
    |> add_keyframes([
      %World.ServerCinematicActorVisibility{delay: delay, unit_id: viewer.guid, hide: true},
      %World.ServerCinematicActorVisibility{delay: delay, unit_id: 0, hide: false}
    ])
  end

  defp arrive(c, _viewer, _scene), do: c
end
