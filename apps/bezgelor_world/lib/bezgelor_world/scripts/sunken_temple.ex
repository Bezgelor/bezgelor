defmodule BezgelorWorld.Scripts.SunkenTemple do
  @moduledoc """
  "The Sunken Temple" (Quest2 6794, Ellevar; GitHub #2697, #2699): "Access the Eldan Terminal to gain control of a
  Maintenance Probe" (11500), then "Route the circuitry to power the Generator" (11491) within two minutes, in the
  circuit room (WorldZone 2562), which is shut off from the main room.

  As two recordings of the live game show it (youtube.com/watch?v=jI__2rhHVUw at 2:23:30 to 2:29:00, sS__6KsjlCk at 1:13
  to 2:52), with the client's own rows for each part:

    * **The terminal** takes the player to the Probe Generator (47824, WorldLocation2 24289) as the probe: Spell4 35271
      gives them the look of the Maintenance Probe (31377) and a bar of one button, 38190 "Destroy Probe". It takes whom
      the client offers it to (its `prerequisiteIdAnimState` 33467): a player whose quest is Accepted, and
      one whose quest is Achieved or Completed while challenge 532 is not on cooldown. Nobody whose quest has failed: the
      look is refused to them too.
    * **The circuit** is the hidden step 11509: nine pieces, each lit for good once repaired
      (`Quest.TempleCircuit`). The ninth powers the generator: 11491 is done, and `return_ms/0` later
      the player is back at the console (WorldLocation2 24391) as themselves.
    * **Hazards** destroy the probe: the Infesting Snoglugs and the leaking pipe (`Scripts.SunkenTempleHazards`) and the
      wrong controllers (31557). The player is back at the console, with a warning (text 437747), and the pieces stay as
      they are. The button does the same without the warning (`Scripts.SunkenTempleButton`). A hazard takes a player who
      is no probe back too, without the warning (jI__2rhHVUw at 2:26:36; the condition of its effects, 19484, does not
      ask for the look).
    * **The clock** of 11491 (`clock_ms/0`, its maxTimeAllowedMS) starts with the step and runs on over all tries. When it
      is out the quest fails, and has to be taken from Artemis Zin again. The player is themselves then, and stays in the
      room, also when it runs out in the fade on the way in (2:25:47): what is left to do there is the challenge.

  Nobody is left in the circuit room: a timer takes a player who is there without the probe back to the console, one whose
  quest has failed after `stay_ms/0`, and not while the challenge runs. It is tried again every `retry_ms/0` (a dead
  player is moved once they are alive again).

  **Who is in the room** is read from where they stand (`in_circuit_room?/1`), not from their WorldZone (2562): the
  server keeps a player the terminal sent in the temple's zone (402) until the client reports the room, and keeps the
  room's zone after the way back until the client reports the temple.

  **Temple Consolation Prize** (challenge 532, "Debug the Temple Consoles") has its consoles (34191) in the same room.
  The first use of one starts it at 0, and the next ones count (jI__2rhHVUw at 2:24:27 and 2:26:12, sS__6KsjlCk at 1:25);
  it does not start on the way in, although its row has a start place around the whole room.

  Designed (docs/design/designed-values.md, "The Water Temple's circuits"): that a login in the circuit room with the step open
  starts the clock when none runs for the player (elsewhere the terminal does), `stay_ms/0`, `retry_ms/0` and `@arrive_ms`.
  """
  use BezgelorWorld.Script, map: 22, objectives: [11_491]

  alias BezgelorProtocol.Packets.World.ServerStoryPanelCustomShow
  alias BezgelorProtocol.Teleport
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Spell.Prerequisite
  alias BezgelorWorld.Zone.PlayerChallenges

  @quest 6794
  @power_the_generator 11_491
  @terminal_index 0
  @pieces_index 4
  @pieces 9
  @accepted 1
  @botched 4
  @look_states [1, 2, 3]
  @terminal 31_372
  # Its prerequisiteIdAnimState: the quest Accepted, Achieved or Completed (29387), and challenge 532 not on cooldown or the
  # quest Accepted (33466).
  @terminal_offered 33_467
  @temple_console 34_191
  @wrong_controller 31_557
  @probe 35_271
  # "Bad Controller", the wrong controller's own spell: crowd control state 12 (Disable) on its caster for 2 s. The hazards
  # strike only who is not under it (19484), so it is what a hit of theirs leaves on the player.
  @hit 35_256
  # From a hit (the sparks, the action bar grey) to the first dimming, for a probe and for oneself (jI__2rhHVUw at 2:24:02.8,
  # 2:26:35.6 and 2:27:49.5: 0.65, 0.8 and 0.6 s by the brightness of the frames).
  @hit_ms 700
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
  # In the recording 2.1 to 2.3 s pass from the first dimming to the first light, 1.1 to 1.3 s of them black (four fades, by the
  # brightness of the frames). The client needs 0.95 s to be black, there as here, and about 1.2 s from the landing to the
  # first light. The player lands in the black: sooner, the other place was seen before it.
  @fade_ms 1_000
  # The last repair to the black on the way back (jI__2rhHVUw at 2:28:50).
  @return_ms 2_000
  # Designed: how long a player whose quest has failed may stay without the challenge running. In the recording he walked
  # about for 25 s before he started it, and nothing took him back.
  @stay_ms 60_000
  # Designed: how soon a way back that did not happen is tried again.
  @retry_ms 5_000
  # Designed: a player sent to the console stands in the room, and in a snoglug's reach, until their connection has moved them.
  @arrive_ms 1_000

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

  @doc "How long a player whose quest has failed stays in the circuit room without the challenge running (ms)."
  def stay_ms, do: @stay_ms

  @doc "How soon a player still in the circuit room is sent back again (ms)."
  def retry_ms, do: @retry_ms

  @doc "The spell a hit of a hazard or a wrong controller leaves on a player."
  def hit_spell, do: @hit

  @doc "How long after such a hit the way back begins (ms)."
  def hit_ms, do: @hit_ms

  @doc "The spell that makes a player the Maintenance Probe."
  def probe_spell, do: @probe

  @doc """
  What another script does when a hazard or the button destroys the probe of `player`. In the circuit room this script hears of
  it and sends them back to the console as themselves, with the warning when a hazard did it to a probe. A hazard does so to
  a player who is no probe, too. The button is on the probe's bar only. Its spell does not take the look away, so that is
  done here, also elsewhere, where it moves nobody.
  """
  @spec destroyed(Context.t(), non_neg_integer(), :hazard | :button) :: [tuple()]
  def destroyed(ctx, player, by) do
    probe? = Context.has_aura?(ctx, player, @probe)

    cond do
      in_circuits?(ctx, player) and (probe? or by == :hazard) ->
        [{:signal, :map, :probe_destroyed, {player, by}}]

      probe? and by == :button ->
        [{:remove_aura, player, @probe}]

      true ->
        []
    end
  end

  # The way between the console and the room, as recorded (2:28:52 to 2:28:55): the screen fades to black, the player is the
  # probe or themselves again and stands at the other place, and the light comes back. No loading picture. A repair under way
  # ends with the probe.
  defp travel(ctx, state, player, marker) do
    if may_travel?(ctx, state, player),
      do:
        {if(marker == @console, do: [{:stop_casting, player}], else: []) ++
           fade(player, marker, false),
         %{state | travelling: MapSet.put(state.travelling, player)}},
      else: {[], state}
  end

  # A hazard or a wrong controller: the player stands disabled in the sparks for `@hit_ms`, then the way back begins. (The use
  # of a wrong controller may have cast its spell already.) The state ends by itself, in the black after the landing.
  defp struck(ctx, state, player, warn?) do
    if may_travel?(ctx, state, player),
      do:
        {[{:stop_casting, player}] ++
           if(Context.has_aura?(ctx, player, @hit),
             do: [],
             else: [{:player_cast, player, @hit, player}]
           ) ++
           [{:timer, {:struck, player}, @hit_ms, warn?}],
         %{state | travelling: MapSet.put(state.travelling, player)}},
      else: {[], state}
  end

  defp may_travel?(ctx, state, player),
    do:
      alive?(ctx, player) and not MapSet.member?(state.travelling, player) and
        not MapSet.member?(state.arriving, player)

  defp fade(player, marker, warn?),
    do: [{:fade, player}, {:timer, {:land, player}, @fade_ms, {marker, warn?}}]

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
  def on_load(_ctx),
    do: {[], %{clocks: MapSet.new(), travelling: MapSet.new(), arriving: MapSet.new()}}

  @impl true
  def on_activate(%{guid: player}, %{creature_id: @terminal}, _kind, ctx) do
    if offered?(ctx, player) do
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
    if in_circuits?(ctx, player),
      do: struck(ctx, Context.state(ctx), player, Context.has_aura?(ctx, player, @probe)),
      else: :ok
  end

  # The use that starts the challenge: it is not counted, as the zone counts a use before it tells the scripts. (The use
  # that completed the challenge has put it on cooldown by now.)
  def on_activate(%{guid: player}, %{creature_id: @temple_console}, kind, ctx)
      when kind in [:activate, :plain] do
    if challenge_running?(ctx, player) or @consoles_challenge in on_cooldown(ctx, player),
      do: :ok,
      else: [{:challenge, player, :start, @consoles_challenge}]
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  @impl true
  def on_signal(:probe_destroyed, {player, :hazard}, ctx),
    do: struck(ctx, Context.state(ctx), player, Context.has_aura?(ctx, player, @probe))

  def on_signal(:probe_destroyed, {player, :button}, ctx),
    do: travel(ctx, Context.state(ctx), player, @console)

  def on_signal(_name, _data, _ctx), do: :ok

  # Who leaves the map in the black would keep it there.
  @impl true
  def on_remove_from_map(%{type: :player, guid: player}, ctx) do
    state = Map.update!(Context.state(ctx), :arriving, &MapSet.delete(&1, player))

    if MapSet.member?(state.travelling, player),
      do:
        {[
           {:cancel_timer, {:struck, player}},
           {:cancel_timer, {:land, player}},
           {:fade_end, player}
         ], %{state | travelling: MapSet.delete(state.travelling, player)}},
      else: {[], state}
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
  def on_quest_state_change(%{guid: player}, @quest, new, _old, ctx) do
    probe? = Context.has_aura?(ctx, player, @probe)
    here? = in_circuits?(ctx, player)
    back = {:timer, {:return, player}, stray_ms(new)}

    stray =
      cond do
        # The look goes with the quest (29387, the condition of its effects), failed or given up. (A probe who is not here has
        # just landed, and the zone has them at the console until their connection has moved them, or has just left the room by
        # a recall: {:watch, _} takes the look off within `retry_ms/0`.)
        new not in @look_states and (here? or probe?) -> [{:remove_aura, player, @probe}, back]
        # Taken again in the room: the first step is outside.
        here? and not probe? -> [back]
        true -> []
      end

    {[{:cancel_timer, {:clock, player}} | stray], forget_clock(ctx, player)}
  end

  def on_quest_state_change(_player, _quest, _new, _old, _ctx), do: :ok

  @impl true
  def on_enter_zone(%{guid: player}, _world_zone_id, ctx) do
    circuits? = in_circuits?(ctx, player)

    {clock, state} =
      if circuits? and open_step?(ctx, player),
        do: start_clock(ctx, player),
        else: {[], Context.state(ctx)}

    stray? = circuits? and not Context.has_aura?(ctx, player, @probe)

    {clock ++
       if(stray?,
         do: [{:timer, {:return, player}, stray_ms(Context.quest_state(ctx, player, @quest))}],
         else: []
       ), state}
  end

  @impl true
  def on_timer({:clock, player}, _data, ctx) do
    failed =
      if open_step?(ctx, player),
        do: [{:fail_quest, player, @quest}],
        else: []

    {failed, forget_clock(ctx, player)}
  end

  def on_timer({:return, player}, _data, ctx) do
    again = {:timer, {:return, player}, @retry_ms}

    cond do
      not in_circuits?(ctx, player) ->
        :ok

      challenge_running?(ctx, player) ->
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
      # (Their way back is due already.)
      not look?(ctx, player) -> :ok
      true -> on_timer({:return, player}, nil, ctx)
    end
  end

  # (Who died meanwhile is not moved: the landing sees to it.)
  def on_timer({:struck, player}, warn?, _ctx), do: fade(player, @console, warn?)

  # Who died in the fade stays where they lie. A repair or a use of the terminal begun in the black ends here (before the
  # look, which is a cast itself).
  def on_timer({:land, player}, {marker, warn?}, ctx) do
    look =
      cond do
        marker == @console ->
          [{:remove_aura, player, @probe}]

        # The clock ran out in the fade: the look is not to be had any more.
        not look?(ctx, player) ->
          [{:timer, {:return, player}, stray_ms(Context.quest_state(ctx, player, @quest))}]

        true ->
          [{:apply_aura, player, @probe}, {:timer, {:watch, player}, @retry_ms}]
      end

    state = Map.update!(Context.state(ctx), :travelling, &MapSet.delete(&1, player))

    if alive?(ctx, player) do
      {arrive, state} = if marker == @console, do: arriving(state, player), else: {[], state}

      {[{:stop_casting, player}] ++
         look ++
         [{:teleport, player, place(marker)}, {:fade_end, player}] ++
         arrive ++ if(warn?, do: [warning(player)], else: []), state}
    else
      {[{:fade_end, player}], state}
    end
  end

  def on_timer({:arrived, player}, _data, ctx),
    do: {[], Map.update!(Context.state(ctx), :arriving, &MapSet.delete(&1, player))}

  def on_timer(_name, _data, _ctx), do: :ok

  defp arriving(state, player),
    do:
      {[{:timer, {:arrived, player}, @arrive_ms}],
       %{state | arriving: MapSet.put(state.arriving, player)}}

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

  # Does the client offer the terminal to the player?
  defp offered?(ctx, player),
    do:
      Prerequisite.met?(@terminal_offered, %{
        quests: Context.quest_log(ctx, player),
        challenges_on_cooldown: on_cooldown(ctx, player)
      }) == true

  defp on_cooldown(ctx, player),
    do: ctx.z |> PlayerChallenges.unit_view(player) |> Map.get(:challenges_on_cooldown, [])

  defp challenge_running?(ctx, player),
    do: Context.challenge(ctx, player, @consoles_challenge) != nil

  # Can the player have the probe's look?
  defp look?(ctx, player), do: Context.quest_state(ctx, player, @quest) in @look_states

  # How long a player in the room who is no probe may stay.
  defp stray_ms(@botched), do: @stay_ms
  defp stray_ms(_state), do: @return_ms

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
