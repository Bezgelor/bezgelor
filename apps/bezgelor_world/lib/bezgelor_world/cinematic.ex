defmodule BezgelorWorld.Cinematic do
  @moduledoc """
  Scripted cinematics: a port of NexusForever's `CinematicBase` and its
  keyframe classes (`Actor`, `Camera`, `Transition`, `VisualEffect`,
  `ActorVisibility`, `FlagsKeyframe`), as pure data and one function that turns
  a cinematic into its packets.

  A cinematic is a module with `use BezgelorWorld.Cinematic` and a
  `build/1` callback that takes the viewer (`t:viewer/0`) and returns a
  `%BezgelorWorld.Cinematic{}` made with the builder functions below. Play it
  with the script action `{:cinematic, player, Module}` (see
  `BezgelorWorld.Script.Actions`); the zone queues cinematics per player as NF's
  `CinematicManager` does and plays the next one when the client reports the
  current one ended (ClientCinematicState Ended).

  `packets/2` follows NF `CinematicBase.StartPlayback`: ServerCinematicNotify
  (flags, cancel mode, duration, id), the start transition, the actors (each
  ServerCinematicActorAdd, ActorAngle, its visual effects and extra packets),
  the player actor with ServerCinematicStart / ActorVisibility (hide, unless `hide_units: false`) /
  ServerCinematic022B / TransitionPosition, the subtitles, the cameras, then the
  cinematic's own `play_extra` packets (NF's overridden `Play`: the scale
  transition and the keyframes), the end transition, a closing
  ServerCinematicNotify carrying only the duration, and ServerCinematicComplete.

  Unit ids of actors and visual effects come from one counter starting at
  0x40000000, as NF's `GlobalCinematicManager` (the client tells cinematic
  actors from world units by that range).

  **No scene hides a creature of the world by its unit id** (a test goes through every scene). Our creatures' ids lie in the range the
  client keeps for cinematic actors, so its handler of ServerCinematicActorVisibility (WildStar64.exe 0x1405cf640) writes
  the mark on the unit itself (+0x214), and only another such frame takes it off (or the unit being created anew). A
  viewer who skips the scene never gets the later frame, and the creature stays unseen: Drusera in the Genesis Chamber
  (#2706). A creature that has to be out of the picture is the script's to hide, for that player:
  `{:hide_from, player, unit}`, and `{:show_to, player, unit}` in `on_cinematic_end/3`, which hears of a skip too
  (`hide_units`, unit 0, does not take the creatures out of every scene's picture).
  (A player hidden by its id is marked with the running scene, 0x1405cf7dc, and is seen again when it is over.)

  NF deviation: an actor's own keyframes (`Actor.AddVisibility`) are sent after
  its initial packets; NF collects them and never sends them.
  """

  alias BezgelorProtocol.Packets.World

  # CinematicFlags / CancelType / CameraAddFlags / ScaleTransitionType / EntityCreateFlag (NF)
  @doc false
  def flags,
    do: %{
      end_immediate: 0x1,
      unknown2: 0x2,
      notify_server: 0x4,
      cancel_end_transition: 1,
      cancel_end_immediate: 2,
      white_out: 0x0,
      add_camera: 0x1,
      notify_cancel_next_camera: 0x4,
      notify_cancel_current_camera: 0x8,
      start_minimized: 2,
      start_maximized: 3,
      use_default_birth_sequence: 0x01,
      immediate: 0x02,
      has_interaction_prereq: 0x04,
      unknown08: 0x08
    }

  @typedoc """
  Who watches: `guid`, `position`, `faction` (Faction2 id; 166 Dominion, 167
  Exile), `race`, and `visible_creature` (a Creature2 id -> the unit id of such a
  creature the player can see, or nil).
  """
  @type viewer :: %{
          required(:guid) => non_neg_integer(),
          required(:position) => {float(), float(), float()},
          optional(:faction) => non_neg_integer(),
          optional(:race) => non_neg_integer(),
          optional(:visible_creature) => (non_neg_integer() -> non_neg_integer() | nil)
        }

  defstruct cinematic_id: 0,
            duration: 0,
            initial_flags: 0,
            initial_cancel_mode: 0,
            hide_units: true,
            actors: [],
            player_actor: nil,
            texts: [],
            cameras: [],
            keyframes: [],
            scale_transition: nil,
            start_transition: nil,
            end_transition: nil

  @type t :: %__MODULE__{}

  @callback build(viewer()) :: t()
  @doc "Short name, for logs and the portal."
  @callback name() :: String.t()

  defmacro __using__(_opts) do
    quote do
      @behaviour BezgelorWorld.Cinematic
      import BezgelorWorld.Cinematic, except: [packets: 2]
      alias BezgelorWorld.Cinematic

      @impl true
      def name, do: __MODULE__ |> Module.split() |> List.last()

      defoverridable name: 0
    end
  end

  # -- unit ids ----------------------------------------------------------------------

  @first_id 0x4000_0000

  @doc "The next cinematic unit / visual effect id (0x40000000 upward, wrapping below 0x80000000)."
  @spec next_id() :: non_neg_integer()
  def next_id do
    counter =
      case :persistent_term.get({__MODULE__, :ids}, nil) do
        nil ->
          ref = :atomics.new(1, signed: false)
          :persistent_term.put({__MODULE__, :ids}, ref)
          :persistent_term.get({__MODULE__, :ids})

        ref ->
          ref
      end

    @first_id + rem(:atomics.add_get(counter, 1, 1) - 1, 0x4000_0000)
  end

  # -- builders (NF CinematicBase / Actor / Camera / Transition / VisualEffect) -------

  @doc """
  A new cinematic (NF `Setup`'s CinematicId, Duration, InitialFlags, InitialCancelMode). `hide_units: false` leaves the
  world's units and players in view, which are hidden otherwise.
  """
  def new(opts) do
    struct!(__MODULE__,
      cinematic_id: Keyword.get(opts, :id, 0),
      duration: Keyword.fetch!(opts, :duration),
      initial_flags: Keyword.get(opts, :flags, 0),
      initial_cancel_mode: Keyword.get(opts, :cancel, 0),
      hide_units: Keyword.get(opts, :hide_units, true)
    )
  end

  @doc """
  NF `Transition` (ServerCinematicCamera): `delay`, CameraAddFlags `flags`,
  `end_transition`, and the start/mid/end durations.
  """
  def transition(delay, flags, end_transition, start \\ 0, mid \\ 0, end_ \\ 0),
    do: %World.ServerCinematicCamera{
      delay: delay,
      flags: flags,
      end_transition: end_transition,
      duration_start: start,
      duration_mid: mid,
      duration_end: end_
    }

  def start_transition(c, t), do: %{c | start_transition: t}
  def end_transition(c, t), do: %{c | end_transition: t}

  @doc "NF's ServerCinematicTransitionDurationSet (ServerCinematicScaleTransition), sent in `Play`."
  def scale_transition(c, type, start, mid, end_),
    do: %{
      c
      | scale_transition: %World.ServerCinematicScaleTransition{
          type: type,
          duration_start: start,
          duration_mid: mid,
          duration_end: end_
        }
    }

  @doc """
  NF `Actor`: a cinematic-only unit of `creature_id` (0 for a copy of the
  player) with EntityCreateFlags, an optional angle (nil sends no
  ServerCinematicActorAngle) and a position. Options: `:delay`, `:lod_bias`
  (10), `:mode` (ModeType, 3 Free), `:prop`, `:socket`.
  """
  def actor(creature_id, create_flags, angle, position, opts \\ []) do
    %{
      unit_id: next_id(),
      creature_id: creature_id,
      create_flags: create_flags,
      angle: angle,
      position: position,
      delay: Keyword.get(opts, :delay, 0),
      lod_bias: Keyword.get(opts, :lod_bias, 10),
      mode: Keyword.get(opts, :mode, 3),
      prop: Keyword.get(opts, :prop, 0),
      socket: Keyword.get(opts, :socket, 0),
      visuals: [],
      extra: [],
      keyframes: []
    }
  end

  @doc "NF `AddActor(actor, initialVisuals)`: the visual effects play on the actor."
  def add_actor(c, actor, visuals \\ []) do
    actor = %{actor | visuals: Enum.map(visuals, &%{&1 | unit_id: actor.unit_id})}
    %{c | actors: c.actors ++ [actor]}
  end

  @doc "The actor added for `creature_id` (NF `GetActor`)."
  def get_actor(c, creature_id), do: Enum.find(c.actors, &(&1.creature_id == creature_id))

  @doc "NF `Actor.AddVisibility`: show or hide `actor` at `delay`."
  def actor_visibility(c, actor, delay, hide) do
    frame = %World.ServerCinematicActorVisibility{
      delay: delay,
      unit_id: actor.unit_id,
      hide: hide
    }

    update_actor(c, actor.unit_id, fn a -> %{a | keyframes: a.keyframes ++ [frame]} end)
  end

  defp update_actor(c, unit_id, fun),
    do: %{
      c
      | actors: Enum.map(c.actors, fn a -> if a.unit_id == unit_id, do: fun.(a), else: a end)
    }

  @doc """
  NF `SetAsPlayerActor`: the player appears as a copy (creature 0) at
  `position`, riding `platform` (an added actor) at `attachment_id`.
  """
  def set_player_actor(c, platform, position, attachment_id) do
    # UseDefaultBirthSequence | Immediate | HasInteractionPrereq
    player = actor(0, 0x07, 0.0, position, lod_bias: 0)

    platform_add = %World.ServerCinematicPlatformAdd{
      delay: 0,
      actor_unit_id: player.unit_id,
      platform_unit_id: platform.unit_id,
      attachment_id: attachment_id
    }

    %{c | player_actor: %{player | extra: [platform_add]}}
  end

  @doc """
  NF `VisualEffect`: `visual_effect_id` on `unit_id` (0 until an actor takes
  it), with `:position`, `:delay`, `:duration` (adds a VisualEffectEnd) and
  `:remove_on_camera_end`.
  """
  def visual_effect(visual_effect_id, unit_id \\ 0, opts \\ []) do
    %{
      kind: :visual_effect,
      id: next_id(),
      visual_effect_id: visual_effect_id,
      unit_id: unit_id,
      position: Keyword.get(opts, :position, {0.0, 0.0, 0.0}),
      delay: Keyword.get(opts, :delay, 0),
      duration: Keyword.get(opts, :duration, 0),
      remove_on_camera_end: Keyword.get(opts, :remove_on_camera_end, false)
    }
  end

  @doc "NF `FlagsKeyframe` (ServerCinematicFlags)."
  def flags_keyframe(delay, flags), do: %{kind: :flags, delay: delay, flags: flags}

  @doc "Keyframes sent at the end of `Play` (visual effects on the player, flags, ...)."
  def add_keyframes(c, frames), do: %{c | keyframes: c.keyframes ++ List.wrap(frames)}

  @doc "NF `AddText`: subtitle `text_id` from `start` until `end` (a 0 text clears it)."
  def add_text(c, text_id, start, end_),
    do: %{c | texts: c.texts ++ [{start, text_id}, {end_, 0}]}

  @doc """
  NF `Camera(spline, splineMode, delay, speed, target, useRotation)`: a camera
  following a Spline2 spline.
  """
  def spline_camera(spline_id, spline_mode, delay, speed, opts \\ []) do
    [
      %World.ServerCinematicCameraSpline{
        delay: delay,
        spline_id: spline_id,
        spline_mode: spline_mode,
        speed: speed / 1,
        target: Keyword.get(opts, :target, false),
        use_rotation: Keyword.get(opts, :use_rotation, true)
      }
    ]
  end

  @doc """
  NF `Camera(actor, attachId, attachType, useRotation, transitionType, start, mid, end)`:
  a camera attached to an actor, with its first transition.
  """
  def actor_camera(
        actor,
        attach_id,
        attach_type,
        use_rotation,
        transition_type,
        start \\ 1500,
        mid \\ 0,
        end_ \\ 1500
      ) do
    [
      camera_attach_frame(actor, 0, attach_id, attach_type, use_rotation),
      camera_transition_frame(0, transition_type, start, mid, end_)
    ]
  end

  @doc "NF `Camera.AddAttach` (needs the camera's actor)."
  def camera_attach(camera, actor, delay, attach_id, attach_type \\ 0, use_rotation \\ true),
    do: camera ++ [camera_attach_frame(actor, delay, attach_id, attach_type, use_rotation)]

  @doc "NF `Camera.AddTransition`."
  def camera_transition(camera, delay, type, start \\ 1500, mid \\ 0, end_ \\ 1500),
    do: camera ++ [camera_transition_frame(delay, type, start, mid, end_)]

  def add_camera(c, camera), do: %{c | cameras: c.cameras ++ [camera]}

  @doc """
  The shots of an older cinematic, `[{spline2_id, at_ms}]`: a Spline2 camera each, cut hard from one to the next.

  Models of that age have no cameras of their own. Their shots are baked into Spline2 rows of a hundred nodes and more:
  the first node is the scene's origin (where its actors stand), and the last one's `frameTime` is the length of
  the shot, the same as the model's sequence for it.
  """
  def add_spline_shots(c, shots) do
    Enum.reduce(shots, c, fn {spline, at}, c ->
      fade = if at == 0, do: 1500, else: 0
      add_camera(c, spline_camera(spline, 0, at, 1.0) |> camera_transition(at, 0, fade, 0, fade))
    end)
  end

  @doc """
  The shots of a newer cinematic, `[{camera_id, at_ms}]` (the first at 0): one camera on `rig`, an added actor whose
  model has a camera for each shot, cut hard from one to the next. The first comes in with a cut, or out of black in
  `fade_in_ms` (for a scene that a black screen comes before, `{:fade, player}`).
  """
  def add_rig_shots(c, rig, [{first, 0} | cuts], fade_in_ms \\ 0) do
    opening = actor_camera(rig, first, 0, true, 0)
    opening = if fade_in_ms > 0, do: camera_transition(opening, 0, 2, 0, 0, fade_in_ms), else: opening

    camera =
      Enum.reduce(cuts, opening, fn {id, at}, camera ->
        camera |> camera_attach(rig, at, id) |> camera_transition(at, 0, 0, 0, 0)
      end)

    add_camera(c, camera)
  end

  defp camera_attach_frame(actor, delay, attach_id, attach_type, use_rotation),
    do: %World.ServerCinematicCameraAttach{
      attach_type: attach_type,
      attach_id: attach_id,
      delay: delay,
      parent_unit_id: actor.unit_id,
      use_rotation: use_rotation
    }

  defp camera_transition_frame(delay, type, start, mid, end_),
    do: %World.ServerCinematicCameraTransition{
      delay: delay,
      type: type,
      duration_start: start,
      duration_mid: mid,
      duration_end: end_
    }

  # -- playback ----------------------------------------------------------------------

  @doc "The packets (structs, in send order) that play cinematic `c` for `viewer`."
  @spec packets(t(), viewer()) :: [struct()]
  def packets(%__MODULE__{} = c, viewer) do
    [
      %World.ServerCinematicNotify{
        flags: c.initial_flags,
        cancel_mode: c.initial_cancel_mode,
        delay: c.duration,
        cinematic_id: c.cinematic_id
      }
    ] ++
      List.wrap(c.start_transition) ++
      Enum.flat_map(c.actors, &actor_packets/1) ++
      player_actor_packets(c, viewer) ++
      Enum.map(c.texts, fn {delay, text} ->
        %World.ServerCinematicText{delay: delay, localized_text_id: text}
      end) ++
      List.flatten(c.cameras) ++
      List.wrap(c.scale_transition) ++
      Enum.flat_map(c.keyframes, &keyframe_packets/1) ++
      List.wrap(c.end_transition) ++
      [%World.ServerCinematicNotify{delay: c.duration}, %World.ServerCinematicComplete{}]
  end

  defp actor_packets(a) do
    add = %World.ServerCinematicActorAdd{
      delay: a.delay,
      create_flags: a.create_flags,
      texture_lod_bias: a.lod_bias,
      unit_id: a.unit_id,
      creature2_id: a.creature_id,
      movement_mode: a.mode,
      position: a.position,
      active_prop_id: a.prop,
      world_socket_id: a.socket
    }

    angle =
      if a.angle != nil,
        do: [%World.ServerCinematicActorAngle{delay: 0, unit_id: a.unit_id, angle: a.angle / 1}],
        else: []

    [add | angle] ++ Enum.flat_map(a.visuals, &keyframe_packets/1) ++ a.extra ++ a.keyframes
  end

  # NF SendPlayerActor
  defp player_actor_packets(c, viewer) do
    own = if c.player_actor, do: actor_packets(c.player_actor), else: []

    hide =
      if c.hide_units,
        do: [%World.ServerCinematicActorVisibility{delay: 0, unit_id: 0, hide: true}],
        else: []

    common = [%World.ServerCinematicStart{delay: 0, show: true, animate: false} | hide]

    tail =
      if c.player_actor,
        do: [
          %World.ServerCinematic022B{},
          %World.ServerCinematicTransitionPosition{delay: 0, position: viewer.position}
        ],
        else: []

    own ++ common ++ tail
  end

  defp keyframe_packets(%{kind: :visual_effect} = v) do
    add = %World.ServerCinematicVisualEffectAdd{
      delay: v.delay,
      unit_id: v.unit_id,
      visual_effect_unique_id: v.id,
      visual_effect_id: v.visual_effect_id,
      position: v.position,
      remove_on_camera_end: v.remove_on_camera_end
    }

    if v.duration > 0,
      do: [
        add,
        %World.ServerCinematicVisualEffectEnd{
          delay: v.delay + v.duration,
          visual_effect_unique_id: v.id
        }
      ],
      else: [add]
  end

  defp keyframe_packets(%{kind: :flags} = f),
    do: [%World.ServerCinematicFlags{delay: f.delay, flags: f.flags}]

  defp keyframe_packets(%_{} = packet), do: [packet]
end
