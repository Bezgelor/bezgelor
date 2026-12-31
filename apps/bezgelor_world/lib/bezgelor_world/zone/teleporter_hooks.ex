defmodule BezgelorWorld.Zone.TeleporterHooks do
  @moduledoc """
  The zone's side of the Eldan Teleporters (`BezgelorWorld.Teleporters`): a player's movement
  is checked against the pads of the zone's world, and a player who steps into one is carried
  to its other end by its connection (the same message a spell's Teleport effect sends, so the
  teleport is the ordinary one: `BezgelorProtocol.Teleport`, packets, saved destination,
  events).

  The carry plays the Eldan Teleporter's own effects, through the zone's spell path (the
  cast a speed pad makes, `cast` below): stepping on the pad casts "Exo-Lab - Teleport Out -
  Fluff Spell" (Spell4 29073: the pad's green skin and beam on the player, Spell4Visual group
  4185, models `Art\\FX\\Model\\Props\\Teleporter_Eldan\\Teleporter_Eldan_SkinFX_GRN` and
  `..._GeoEmit_GRN`, sound 41025, and the player held in place: MoveSpeedMultiplier and
  MountSpeedMultiplier to 0 for 1650 ms), the teleport follows `Teleporters.carry_delay_ms/0`
  later, and the arrival casts "Exo-Lab - Teleport In - Fluff Spell" (Spell4 29569: the
  re-entry effect, group 4358, `Teleporter_Eldan_ReEntry_GRN`, sound 41024, 4333 ms). The
  client's own scripted teleport spells use the pair the same way: "Return to Entrance?"
  (Spell4 43116, Grimvault) proxies 29073 and teleports 500 ms later; the Datascape's Fire Room
  teleports (75962, 75963) proxy 29073 and 29569 around their Teleport effect. A record with `"plain": true` plays
  neither: two recordings of the live game show none on a player who swims through the Water Temple's door.

  A move costs a lookup of the world's pads (none in most worlds) and, in a world with pads,
  a distance check per pad. The per-player state (`:teleporters` in `player_info`) is the set
  of pads the player may not fire yet (see `Teleporters.step/3`); it goes with the player's
  entry, so a player arriving by teleport starts disarmed in the pad it arrives on (the Water
  Temple's portal excepted, `at_the_door/3`). A player
  on its way (`:teleporter_carry`) gets the arrival effect when it lands.

  Logs `[Teleporter]` (info when a player is carried); telemetry
  `[:bezgelor, :teleporter, :use]` with the pad's `id`, `rule` and `provenance`.
  """

  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.{OpeningDoors, WaterTempleDoor}
  alias BezgelorWorld.Spell.Prerequisite
  alias BezgelorWorld.{Stuck, Teleporters}
  alias BezgelorWorld.Zone.{PlayerQuests, ScriptHooks, Scripts}

  require Logger

  @typedoc "Casts a spell on the player: `(state, spell4_id) -> state` (the zone's cast path)."
  @type cast :: (map(), non_neg_integer() -> map())

  # How long after the pad fires the arrival effect is still the pad's (a refused teleport
  # leaves the mark behind; another teleport later must not play it).
  @carry_window_ms 15_000

  @water_temple_in "water-temple:in"

  @doc "Player `guid` moved to `position`: carry it through a pad it stepped into."
  @spec moved(map(), non_neg_integer(), {float(), float(), float()}, cast()) :: map()
  def moved(state, guid, position, cast \\ fn state, _spell -> state end) do
    if quiet?(state, guid, position),
      do: state,
      else: step(state, guid, position, cast)
  end

  # A step with no pad near (`Teleporters.any_within?/4`, within the near-miss margin) by a player
  # disarmed for none and near none: it fires nothing, logs nothing, and the sets `step/4` would store
  # are the empty ones the player has. Most steps of a walk in the open world.
  defp quiet?(state, guid, position) do
    with %{teleporters: %MapSet{} = disarmed, teleporter_near: %MapSet{} = near} <-
           state.player_info[guid],
         0 <- MapSet.size(disarmed),
         0 <- MapSet.size(near) do
      not Teleporters.any_within?(state.zone_id, position, Teleporters.near_margin())
    else
      _ -> false
    end
  end

  defp step(state, guid, position, cast) do
    with [_ | _] = pads <- Teleporters.live(state.zone_id),
         %{} = info <- state.player_info[guid] do
      prior = Map.get(info, :teleporters)
      {fired, disarmed} = Teleporters.step(pads, position, prior)
      disarmed = at_the_door(state, prior, disarmed)

      info =
        info |> Map.put(:teleporters, disarmed) |> note_near(guid, pads, position, fired, state)

      state = put_in(state.player_info[guid], info)

      cond do
        fired == nil ->
          state

        available?(state, guid, fired) ->
          use_pad(state, guid, info, fired, cast)

        true ->
          # (Only for a pad the client draws switched off: the Water Temple's shut door is asked again at every step.)
          if Map.get(fired, :closed_by),
            do: Logger.info("[Teleporter] #{player_name(info, guid)} steps onto #{fired.id} (#{fired.name}), which is off for them")

          state
      end
    else
      _ -> state
    end
  end

  @doc """
  A step that fires a pad is a move of the server's: no fall counts for the grace that follows
  (`Zone.FallDamage.exempt/3`). Called before the step's fall is judged, because the pad's carry
  arrives a moment after the step and the client reports its landing in between: the Squirg Cave's
  pit is a 45 m drop whose landing is the pad, and it took most of the player's health or killed.
  """
  @spec fall_exempt(map(), non_neg_integer(), tuple()) :: map()
  def fall_exempt(state, guid, position) do
    # A pad fires only for a player inside its sphere: with none about the step, nothing can.
    with true <- Teleporters.any_within?(state.zone_id, position, 0.0),
         [_ | _] = pads <- Teleporters.live(state.zone_id),
         %{} = info <- state.player_info[guid],
         {%{} = fired, _} <- Teleporters.step(pads, position, Map.get(info, :teleporters)),
         true <- available?(state, guid, fired) do
      BezgelorWorld.Zone.FallDamage.exempt(state, guid)
    else
      _ -> state
    end
  end

  # Where /c stuck and the Holo-Crypt put a player of Exo-Lab Prime who is past its entrance:
  #   * during the escape, the lab end of the chamber's pad: the instance's start is the rescue's trigger;
  #   * in the Genesis Chamber, its own pad, with a run or without one: the water under the platform and the
  #     bridge has no way out, and the entrance is the whole lab away from the step the player was at
  #     (#2700, #2707). The chamber is a floor of its own, 600 m below the lab.
  def escape_checkpoint(%{zone_id: 2173} = state, guid) do
    with %{to: %{position: {_, lab, _}}} = out <-
           Teleporters.get("exo-lab-prime-genesis-chamber:out"),
         %{to: %{position: {_, chamber, _}}} = into <-
           Teleporters.get("exo-lab-prime-genesis-chamber:in") do
      cond do
        OpeningDoors.escaping?(lab_run(state, guid)) ->
          {:ok, Teleporters.destination(out), "Primal Lab"}

        height(state, guid) < (lab + chamber) / 2 ->
          {:ok, Teleporters.destination(into), "the Genesis Chamber"}

        true ->
          nil
      end
    else
      _ -> nil
    end
  end

  def escape_checkpoint(state, _guid) do
    if script = checkpoint_script(state), do: earned(state, script)
  end

  # Only the running map script for this world may own its group's progress.
  # Creature scripts, personal quest state and scripts bound to another world cannot opt in.
  defp checkpoint_script(state) do
    scripts = ScriptHooks.scripts(state)

    Enum.find_value(Scripts.bindings(scripts, :map, state.zone_id), fn {module, _args} ->
      with %{state: %{} = run} = script <- Scripts.get(scripts, {:map, module, nil}),
           true <- !script[:disabled] and function_exported?(module, :checkpoint, 1),
           true <- state.zone_id in module.__script__().ids,
           true <- BezgelorWorld.Instances.Rules.kind(state.zone_id) in [:dungeon, :raid] do
        {module, run}
      else
        _ -> nil
      end
    end)
  end

  defp earned(%{zone_id: world}, {module, run}) do
    case module.checkpoint(run) do
      {:ok, %{world_id: ^world, position: {_, _, _}} = location, label} ->
        {:ok, Map.delete(location, :instance), label}

      _ ->
        nil
    end
  end

  @doc """
  Resolve at release. A map's optional checkpoint(run) owns progression: nil means the
  entrance, even if a side objective or a kill out of order would suggest another point.
  The connection must still be in this run when it processes the teleport.
  """
  def recovery_checkpoint(%{zone_id: 2173} = state, guid), do: escape_checkpoint(state, guid)

  def recovery_checkpoint(state, _guid) do
    if script = checkpoint_script(state) do
      with {:ok, location, label} <- earned(state, script) || entrance(state.zone_id) do
        {:ok, Map.put(location, :recovery_instance_id, state.instance_id), label}
      end
    end
  end

  defp entrance(world) do
    if location = Stuck.instance_start(%{world_id: world}),
      do: {:ok, location, "the start of this place"}
  end

  @doc """
  The checkpoint of `/c stuck`: `escape_checkpoint/2`, but for a player beside the Genesis Chamber's pad the
  instance's own start, since a checkpoint the player already stands at sends them out of the instance.
  """
  def stuck_checkpoint(%{zone_id: 2173} = state, guid) do
    with {:ok, %{position: pad}, _} = checkpoint <- escape_checkpoint(state, guid) do
      escaping? = OpeningDoors.escaping?(lab_run(state, guid))
      at = state.entities[guid].position

      if escaping? or Context.distance(at, pad) > Stuck.instance_exit_radius(),
        do: checkpoint
    end
  end

  # Without earned progress, keep the ordinary entrance/exit handling.
  def stuck_checkpoint(state, guid) do
    with {:ok, location, label} <- escape_checkpoint(state, guid) do
      {:ok, Map.put(location, :recovery_instance_id, state.instance_id), label}
    end
  end

  defp height(state, guid) do
    case state.entities[guid] do
      %{position: {_, y, _}} -> y
      _ -> 0.0
    end
  end

  defp lab_run(state, guid) do
    case Scripts.get(ScriptHooks.scripts(state), {:map, OpeningDoors, nil}) do
      %{state: runs} when is_map(runs) -> runs[guid]
      _ -> nil
    end
  end

  # Only the inbound pads are gated. Leave the return trip and the legacy
  # location fallback available even when no event data is installed.
  defp available?(state, guid, %{id: "exo-lab-prime-genesis-chamber:in"}) do
    OpeningDoors.chamber_open?(lab_run(state, guid))
  end

  # The portal behind the Water Temple's door on the lake bed.
  defp available?(state, _guid, %{id: @water_temple_in}), do: WaterTempleDoor.open?(state)

  # A pad the client draws switched off for this player (`closed_by`, the prerequisite of that look) carries nobody.
  defp available?(state, guid, %{closed_by: prerequisite}) when is_integer(prerequisite) do
    player = PlayerQuests.prerequisite_unit(state.player_info[guid], %{})
    not Prerequisite.met?(prerequisite, player)
  end

  defp available?(_state, _guid, _pad), do: true

  # A player who waited at the shut door, or logged in at it (`prior` nil), goes through with a move once it is open, without
  # backing off first: the way out lands outside that portal.
  defp at_the_door(state, prior, disarmed) do
    if MapSet.member?(disarmed, @water_temple_in) and
         (prior == nil or not WaterTempleDoor.open?(state)),
       do: MapSet.delete(disarmed, @water_temple_in),
       else: disarmed
  end

  # A debug line when a player comes near a pad without stepping into its trigger (within a few units of it,
  # sideways): its distance, the trigger's radius, and where the player and the trigger are, once each time the
  # player comes near (`:teleporter_near`, the pads it is near now). A client test that goes nowhere can then be
  # placed from the log (round 11, case B6: no line said where the player stood).
  defp note_near(info, _guid, _pads, _position, fired, _state) when fired != nil,
    do: Map.delete(info, :teleporter_near)

  defp note_near(info, guid, pads, position, nil, state) do
    near = Teleporters.near(pads, position)
    seen = Map.get(info, :teleporter_near, MapSet.new())

    for {t, d} <- near, not MapSet.member?(seen, t.id) do
      Logger.debug(
        "[Teleporter] #{guid} near #{t.id} at #{Float.round(d, 2)} m sideways " <>
          "(radius #{Map.get(t, :radius) || Teleporters.radius()}) in world #{state.zone_id}: " <>
          "player at #{point(position)}, trigger at #{point(t.position)}"
      )
    end

    Map.put(info, :teleporter_near, MapSet.new(near, fn {t, _} -> t.id end))
  end

  defp point({x, y, z}),
    do: "(#{Float.round(x / 1, 1)}, #{Float.round(y / 1, 1)}, #{Float.round(z / 1, 1)})"

  @doc """
  Player `guid` was carried within the zone (an in-world teleport): it arrives as at a
  world entry, so the next move disarms the pads it stands in instead of firing them (a pit,
  `band`, fires; the Water Temple's portal stays armed, `at_the_door/3`).
  """
  @spec arrived(map(), non_neg_integer()) :: map()
  def arrived(state, guid) do
    case state.player_info[guid] do
      %{} = info -> put_in(state.player_info[guid], Map.delete(info, :teleporters))
      _ -> state
    end
  end

  @doc """
  Player `guid` landed after an in-world teleport (at its new position): if a pad carried
  it, the pad's arrival effect plays on it (`Teleporters.arrive_spell/0`).
  """
  @spec landed(map(), non_neg_integer(), cast()) :: map()
  def landed(state, guid, cast) do
    case state.player_info[guid] do
      %{teleporter_carry: {pad_id, until}} = info ->
        state = put_in(state.player_info[guid], Map.delete(info, :teleporter_carry))

        if System.monotonic_time(:millisecond) <= until do
          Logger.debug("[Teleporter] #{guid} arrives through #{pad_id}")
          cast.(state, Teleporters.arrive_spell())
        else
          state
        end

      _ ->
        state
    end
  end

  # The pad's effect on the player, and the mark for the one on arriving (`landed/3`).
  defp depart(state, guid, pad, cast) do
    until = System.monotonic_time(:millisecond) + @carry_window_ms

    state = put_in(state.player_info[guid][:teleporter_carry], {pad.id, until})
    cast.(state, Teleporters.depart_spell())
  end

  defp player_name(info, guid), do: Map.get(info.character || %{}, :name) || guid

  defp use_pad(state, guid, info, pad, cast) do
    case info do
      %{connection: connection} when is_pid(connection) ->
        Logger.info(
          "[Teleporter] #{player_name(info, guid)} steps onto #{pad.id} (#{pad.name}) in world #{state.zone_id}",
          teleporter: pad.id,
          character_id: Map.get(info.character || %{}, :id)
        )

        :telemetry.execute(
          [:bezgelor, :teleporter, :use],
          %{count: 1},
          %{id: pad.id, rule: pad.rule, provenance: pad.provenance, world_id: state.zone_id}
        )

        state = if Map.get(pad, :plain), do: state, else: depart(state, guid, pad, cast)

        # An instance exit goes to the place the player entered from (`Instances.exit_instance/2`, the same
        # call as the exit portal and `/c leave`); any other pad carries the player to its fixed destination.
        message =
          if Teleporters.instance_exit?(pad),
            do: {:run, self(), make_ref(), &BezgelorWorld.Instances.exit_instance(&1, :exit_pad)},
            else: {:teleport_to, pad_trip(pad, info)}

        Process.send_after(connection, message, Teleporters.carry_delay_ms())

        state

      _ ->
        state
    end
  end

  # A rider on its own mount rides on where the pad leads (`Teleport.in_world?/2`).
  defp pad_trip(pad, info) do
    location = Map.put(Teleporters.destination(pad), :source, :teleporter)

    if BezgelorWorld.Zone.Mounts.own?(info[:mount]),
      do: Map.put(location, :keep_mount, true),
      else: location
  end
end
