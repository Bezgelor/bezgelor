defmodule BezgelorWorld.Scripts.SunkenTemple do
  @moduledoc """
  "The Sunken Temple" (Quest2 6794, Ellevar; GitHub #2697, #2699): "Access the Eldan Terminal to gain control of a
  Maintenance Probe" (11500), then "Route the circuitry to power the Generator" (11491) within two minutes, in the
  circuit room (WorldZone 2562), which is shut off from the main room.

  As two recordings of the live game show it (youtube.com/watch?v=jI__2rhHVUw at 2:23:30 to 2:29:00, sS__6KsjlCk at 1:13
  to 2:52), with the client's own rows for each part:

    * **The terminal** takes the player to the Probe Generator (47824, WorldLocation2 24289) as the probe: Spell4 35271
      gives them the look of the Maintenance Probe (31377) and a bar of one button, 38190 "Destroy Probe".
    * **The circuit** is the hidden step 11509: nine pieces, each lit for good once repaired
      (`Quest.TempleCircuit`). The ninth powers the generator: 11491 is done, and `return_ms/0` later
      the player is back at the console (WorldLocation2 24391) as themselves.
    * **Hazards** destroy the probe: the Infesting Snoglugs and the leaking pipe (`Scripts.SunkenTempleHazards`) and the
      wrong controllers (31557). The player is back at the console, with a warning (text 437747), and the pieces stay as
      they are. The button does the same without the warning (`Scripts.SunkenTempleButton`).
    * **The clock** of 11491 (`clock_ms/0`, its maxTimeAllowedMS) starts with the step and runs on over all tries. When it
      is out the quest fails, and has to be taken from Artemis Zin again.

  Nobody is left in the circuit room, which has no way out of its own: a player who is there without the probe is back at
  the console `return_ms/0` later, tried again every `retry_ms/0` (a dead player is moved once they are alive again).

  **Who is in the room** is read from where they stand (`in_circuit_room?/1`), not from their WorldZone (2562): the
  server keeps a player the terminal sent in the temple's zone (402) until the client reports the room, and keeps the
  room's zone after the way back until the client reports the temple.

  **Temple Consolation Prize** (challenge 532, "Debug the Temple Consoles") has its consoles (34191) in the same room.
  It starts by itself on the way in. The timed way back waits while a player who has debugged one runs the challenge, and
  the terminal takes a player whose challenge runs to the room, also with the quest already done.

  Designed (docs/design/designed-values.md, "The Water Temple's circuits"): that a login in the circuit room with the step open
  starts the clock when none runs for the player (elsewhere the terminal does), and `retry_ms/0`.
  """
  use BezgelorWorld.Script, map: 22, objectives: [11_491]

  alias BezgelorProtocol.Packets.World.ServerStoryPanelCustomShow
  alias BezgelorProtocol.Teleport
  alias BezgelorWorld.Script.Context

  @quest 6794
  @power_the_generator 11_491
  @terminal_index 0
  @pieces_index 4
  @pieces 9
  @accepted 1
  @terminal 31_372
  @wrong_controller 31_557
  @probe 35_271
  # "Avoid hazards that may destroy the Maintenancebot!"
  @warning 437_747
  # From the black of the way back to its end in the recording (jI__2rhHVUw at 2:24:04 to 2:24:09).
  @warning_ms 5_000

  # WorldLocation2: on the Probe Generator; the console the step's text links.
  @probe_generator 24_289
  @console 24_391
  # The circuit room (WorldZone 2562) as boxes {x, z}, and its height: with the two doorways below they hold all of
  # its floor in the client's collision mesh and none of the main room's or of the hall's behind the second door.
  @circuit_room [
    {{-2480.0, -2442.0}, {-2900.0, -2890.0}},
    {{-2500.0, -2440.0}, {-2890.0, -2877.0}},
    {{-2537.0, -2445.0}, {-2877.0, -2857.0}},
    {{-2537.0, -2431.0}, {-2857.0, -2782.0}}
  ]
  # Its two doorways, each up to its shut door: a box, a point of the door and the door's normal into the room {x, z}.
  @circuit_doorways [
    {{-2523.0, -2499.0}, {-2890.0, -2877.0}, {-2508.03, -2883.55}, {0.242, 0.970}},
    {{-2445.0, -2432.0}, {-2880.0, -2855.0}, {-2438.34, -2870.85}, {-0.970, 0.242}}
  ]
  @circuit_room_height {-870.0, -840.0}
  # "Temple Consolation Prize".
  @consoles_challenge 532

  @clock_ms 120_000
  # In the recording 1.9 s pass from the first dimming to the first light, 1.1 s of them black. The client needs 0.8 s to be
  # black, and 1.3 s from the end of the black to the first light (measured in the client), so the black is ended as the
  # player lands.
  @fade_ms 700
  # The last repair to the black on the way back (jI__2rhHVUw at 2:28:50).
  @return_ms 2_000
  # Designed: how soon a way back that did not happen is tried again.
  @retry_ms 5_000

  @doc """
  Is `creature_id` the temple's terminal? Its use counts a step (11500), but it is the way to the circuits for as
  often as a player needs it: the zone never hides it as a spent unit (`Zone.Instance`).
  """
  @spec terminal?(term()) :: boolean()
  def terminal?(creature_id), do: creature_id == @terminal

  @doc "How long a player has for the circuit, over all tries (ms)."
  def clock_ms, do: @clock_ms

  @doc "How long after the generator is powered the player goes back (ms)."
  def return_ms, do: @return_ms

  @doc "How soon a player still in the circuit room is sent back again (ms)."
  def retry_ms, do: @retry_ms

  @doc "The spell that makes a player the Maintenance Probe."
  def probe_spell, do: @probe

  @doc """
  What another script (a hazard's, the button's) does when the probe of `player` is destroyed. In the circuit room this script
  hears of it and sends them back to the console as themselves, with the warning when a hazard did it. No actions for a
  player a hazard touches who is no probe. The button is on the probe's bar only. Its spell does not take the look away, so
  that is done here, also elsewhere, where it moves nobody.
  """
  @spec destroyed(Context.t(), non_neg_integer(), :hazard | :button) :: [tuple()]
  def destroyed(ctx, player, by) do
    cond do
      not Context.has_aura?(ctx, player, @probe) ->
        []

      by == :hazard or in_circuits?(ctx, player) ->
        [{:signal, :map, :probe_destroyed, {player, by}}]

      true ->
        [{:remove_aura, player, @probe}]
    end
  end

  # The way between the console and the room, as recorded (2:28:52 to 2:28:55): the screen fades to black, the player is the
  # probe or themselves again and stands at the other place, and the light comes back. No loading picture. A repair under way
  # ends with the probe.
  defp travel(ctx, state, player, marker, warn? \\ false) do
    if not alive?(ctx, player) or MapSet.member?(state.travelling, player),
      do: {[], state},
      else:
        {if(marker == @console, do: [{:stop_casting, player}], else: []) ++
           [{:fade, player}, {:timer, {:land, player}, @fade_ms, {marker, warn?}}],
         %{state | travelling: MapSet.put(state.travelling, player)}}
  end

  defp place(marker) do
    {:ok, location} = Teleport.world_location(marker)
    Map.merge(location, %{loading_screen: false, turn_camera: true})
  end

  defp warning(player),
    do:
      {:packet, player,
       ServerStoryPanelCustomShow.new(:default, @warning, duration_ms: @warning_ms)}

  @doc "Does `position` lie in the circuit room?"
  @spec in_circuit_room?({number(), number(), number()}) :: boolean()
  def in_circuit_room?({x, y, z}) do
    within?(y, @circuit_room_height) and
      (Enum.any?(@circuit_room, fn {xs, zs} -> within?(x, xs) and within?(z, zs) end) or
         Enum.any?(@circuit_doorways, &in_doorway?(&1, x, z)))
  end

  defp in_doorway?({xs, zs, {door_x, door_z}, {nx, nz}}, x, z),
    do: within?(x, xs) and within?(z, zs) and (x - door_x) * nx + (z - door_z) * nz > 0

  defp within?(n, {low, high}), do: n >= low and n <= high

  @impl true
  def on_load(_ctx), do: {[], %{clocks: MapSet.new(), travelling: MapSet.new()}}

  @impl true
  def on_activate(%{guid: player}, %{creature_id: @terminal}, _kind, ctx) do
    if wanted_there?(ctx, player) do
      {clock, state} =
        if open_step?(ctx, player), do: start_clock(ctx, player), else: {[], Context.state(ctx)}

      {way, state} = travel(ctx, state, player, @probe_generator)

      {[
         # (A way back of an earlier visit that is still to be tried again would throw the probe out.)
         {:cancel_timer, {:return, player}},
         {:log, :info, "[Script] The Sunken Temple: #{player} leads the probe to the circuits"}
       ] ++ way ++ clock, state}
    else
      :ok
    end
  end

  def on_activate(%{guid: player}, %{creature_id: @wrong_controller}, :activate, ctx) do
    if Context.has_aura?(ctx, player, @probe),
      do: travel(ctx, Context.state(ctx), player, @console, true),
      else: :ok
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  @impl true
  def on_signal(:probe_destroyed, {player, by}, ctx),
    do: travel(ctx, Context.state(ctx), player, @console, by == :hazard)

  def on_signal(_name, _data, _ctx), do: :ok

  # Who leaves the map in the black would keep it there.
  @impl true
  def on_remove_from_map(%{type: :player, guid: player}, ctx) do
    state = Context.state(ctx)

    if MapSet.member?(state.travelling, player),
      do:
        {[{:cancel_timer, {:land, player}}, {:fade_end, player}],
         %{state | travelling: MapSet.delete(state.travelling, player)}},
      else: :ok
  end

  def on_remove_from_map(_unit, _ctx), do: :ok

  @impl true
  def on_objective_update(%{guid: player}, @quest, @terminal_index, progress, ctx)
      when progress >= 1,
      do: start_clock(ctx, player)

  def on_objective_update(%{guid: player}, @quest, @pieces_index, progress, ctx)
      when progress >= @pieces do
    {[
       {:advance_objective, player, @power_the_generator, 1},
       {:cancel_timer, {:clock, player}},
       {:timer, {:return, player}, @return_ms}
     ], forget_clock(ctx, player)}
  end

  def on_objective_update(_player, _quest, _index, _progress, _ctx), do: :ok

  @impl true
  def on_quest_state_change(%{guid: player}, @quest, _new, _old, ctx),
    do: {[{:cancel_timer, {:clock, player}}], forget_clock(ctx, player)}

  def on_quest_state_change(_player, _quest, _new, _old, _ctx), do: :ok

  @impl true
  def on_enter_zone(%{guid: player}, _world_zone_id, ctx) do
    circuits? = in_circuits?(ctx, player)

    {clock, state} =
      if circuits? and open_step?(ctx, player),
        do: start_clock(ctx, player),
        else: {[], Context.state(ctx)}

    stray? = circuits? and not Context.has_aura?(ctx, player, @probe)
    {clock ++ if(stray?, do: [{:timer, {:return, player}, @return_ms}], else: []), state}
  end

  @impl true
  def on_timer({:clock, player}, _data, ctx) do
    failed =
      if open_step?(ctx, player),
        do: [
          {:fail_quest, player, @quest},
          {:remove_aura, player, @probe},
          {:timer, {:return, player}, @return_ms}
        ],
        else: []

    {failed, forget_clock(ctx, player)}
  end

  def on_timer({:return, player}, _data, ctx) do
    again = {:timer, {:return, player}, @retry_ms}

    cond do
      not in_circuits?(ctx, player) ->
        :ok

      debugging?(ctx, player) ->
        [again]

      true ->
        {way, state} = travel(ctx, Context.state(ctx), player, @console)
        {way ++ [again], state}
    end
  end

  # Whoever loses the look in the room (on a mount) is a stray there, too; the look does not go elsewhere (a recall).
  def on_timer({:watch, player}, _data, ctx) do
    cond do
      not in_circuits?(ctx, player) -> [{:remove_aura, player, @probe}]
      Context.has_aura?(ctx, player, @probe) -> [{:timer, {:watch, player}, @retry_ms}]
      true -> on_timer({:return, player}, nil, ctx)
    end
  end

  # Who died in the fade stays where they lie. A repair or a use of the terminal begun in the black ends here (before the
  # look, which is a cast itself).
  def on_timer({:land, player}, {marker, warn?}, ctx) do
    look =
      if marker == @probe_generator,
        do: [{:apply_aura, player, @probe}, {:timer, {:watch, player}, @retry_ms}],
        else: [{:remove_aura, player, @probe}]

    way =
      if alive?(ctx, player),
        do: [{:stop_casting, player}] ++ look ++ [{:teleport, player, place(marker)}],
        else: []

    {way ++ [{:fade_end, player}] ++ if(warn? and way != [], do: [warning(player)], else: []),
     Map.update!(Context.state(ctx), :travelling, &MapSet.delete(&1, player))}
  end

  def on_timer(_name, _data, _ctx), do: :ok

  defp start_clock(ctx, player) do
    state = Context.state(ctx)

    if MapSet.member?(state.clocks, player),
      do: {[], state},
      else:
        {[{:timer, {:clock, player}, @clock_ms}],
         %{state | clocks: MapSet.put(state.clocks, player)}}
  end

  defp forget_clock(ctx, player),
    do: Map.update!(Context.state(ctx), :clocks, &MapSet.delete(&1, player))

  # The player has something to do in the circuit room: the step, or the challenge.
  defp wanted_there?(ctx, player),
    do: open_step?(ctx, player) or Context.challenge(ctx, player, @consoles_challenge) != nil

  # The challenge starts by itself on the way in, so only a console debugged says that the player does it.
  defp debugging?(ctx, player),
    do: match?(%{count: n} when n > 0, Context.challenge(ctx, player, @consoles_challenge))

  # The terminal is used and the generator not powered yet.
  defp open_step?(ctx, player) do
    Context.quest_state(ctx, player, @quest) == @accepted and
      match?(
        [used, 0 | _] when used >= 1,
        Context.quest_objectives(ctx, player, @quest)
      )
  end

  defp alive?(ctx, player), do: match?(%{alive?: true}, Context.player(ctx, player))

  defp in_circuits?(ctx, player) do
    case Context.player(ctx, player) do
      %{position: {_, _, _} = position} -> in_circuit_room?(position)
      _ -> false
    end
  end
end
