defmodule BezgelorWorld.Scripts.SunkenTemple do
  @moduledoc """
  "The Sunken Temple" (Quest2 6794, Ellevar; GitHub #2697): "Access the Eldan Terminal to gain control of a
  Maintenance Probe" (11500), then "Route the circuitry to power the Generator" (11491), an ActivateEntity of any
  Circuit Controller (31416 or 31558, TargetGroup 3652).

  The controllers stand in the temple's circuit room (WorldZone 2562, marker WorldLocation2 26770), which is shut off
  from the main room: Artemis Zin says "This facility is split into sections, but they are quarantined" (text 285048)
  and "I need a set of hands to help me control a maintenance probe from this console. We will lead it to power a
  generator in the other room" (302328). Nothing took the player there, so they stood in the main room and found no
  controller.

  The client's tables hold what retail's server script used: a Probe Generator (47824) in the circuit room with a
  marker of its own on it (WorldLocation2 24289), Spell4 35271 "Maintenance Bot" that makes its caster look like the
  Maintenance Probe 31377, and its one button, 38190 "Destroy the probe and return to the console". So the player
  goes to the circuits as the probe and comes back.

    * **The terminal**, while 11491 is the open step: the player is moved to the Probe Generator. Not only on the
      first use: a player who came back without powering the generator uses it again.
    * **The generator powered** (11491 done): `return_ms/0` later the player is back at the console (WorldLocation2
      24391), where the transporter of the next step stands.
    * **Out of time**: after `probe_ms/0`, the step's own limit (QuestObjective maxTimeAllowedMS), the probe is lost
      and the player is back at the console.

  Nobody is left in the circuit room, which has no way out of its own. A player who is in it when they enter a zone (a
  login there) gets the step's time while 11491 is the open step, and goes back to the console `return_ms/0` later
  otherwise (the generator powered, the quest abandoned or never held). The way back is tried again every `retry_ms/0`
  until the player is out: a dead player is not moved (`BezgelorProtocol.Teleport`), and can be revived on the spot.

  **Who is in the room** is read from where they stand (`in_circuit_room?/1`), not from their WorldZone (2562): the
  server keeps a player the terminal sent in the temple's zone (402) until the client reports the room, and keeps the
  room's zone after the way back until the client reports the temple.

  **"Boon of Hydris"** (Quest2 6785, GitHub #3715), the quest that leads here, is done by the arrival: "Locate the origin
  of the relic somewhere in Lake Larallen" (11479) names no data, and the target group of its reward pane is the Rusty
  Frame (31371) round the temple's door, which nobody uses. In two recordings of the live game
  (youtube.com/watch?v=sS__6KsjlCk at 0:57.5, jI__2rhHVUw at 2:23:05) the step is done as the player comes in, together
  with the zone's name. Here it is the client's report of the temple's zone, which a login in the temple sends too: a
  player who went in before this step counted gets it there.

  **Temple Consolation Prize** (challenge 532, "Debug the Temple Consoles") has its consoles (34191) in the same room.
  It starts by itself on the way in. A player who has debugged one stays until the challenge ends, and the terminal takes
  a player whose challenge runs to the room, also with the quest already done.

  The probe's look and its button are not given: 35271 lasts while its caster is not in
  a vehicle and not mounted (Prerequisite 15591), two conditions the server has no rule for, so it would end at once.
  """
  use BezgelorWorld.Script, map: 22

  alias BezgelorWorld.Script.Context

  @quest 6794
  @boon_of_hydris 6785
  @origin_of_the_relic 11_479
  # WorldZones: the temple, its circuit room.
  @temple 402
  @circuits_zone 2562
  @circuits_index 1
  @terminal 31_372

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

  @probe_ms 120_000
  # Designed: time to see the controller light up.
  @return_ms 2_000
  # Designed: how soon a way back that did not happen is tried again.
  @retry_ms 5_000

  @doc """
  Is `creature_id` the temple's terminal? Its use counts a step (11500), but it is the way to the circuits for as
  often as a player needs it: the zone never hides it as a spent unit (`Zone.Instance`).
  """
  @spec terminal?(term()) :: boolean()
  def terminal?(creature_id), do: creature_id == @terminal

  @doc "How long a player has in the circuit room (ms)."
  def probe_ms, do: @probe_ms

  @doc "How long after the generator is powered the player goes back (ms)."
  def return_ms, do: @return_ms

  @doc "How soon a player still in the circuit room is sent back again (ms)."
  def retry_ms, do: @retry_ms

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
  def on_activate(%{guid: player}, %{creature_id: @terminal}, _kind, ctx) do
    if wanted_there?(ctx, player),
      do: [
        {:teleport, player, {:world_location, @probe_generator}},
        {:timer, {:return, player}, @probe_ms},
        {:log, :info, "[Script] The Sunken Temple: #{player} leads the probe to the circuits"}
      ],
      else: :ok
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  @impl true
  def on_objective_update(%{guid: player}, @quest, @circuits_index, progress, ctx)
      when progress >= 1,
      do: if(in_circuits?(ctx, player), do: [{:timer, {:return, player}, @return_ms}], else: :ok)

  def on_objective_update(_player, _quest, _index, _progress, _ctx), do: :ok

  @impl true
  def on_enter_zone(%{guid: player}, world_zone_id, ctx),
    do: found(player, world_zone_id, ctx) ++ circuits(player, ctx)

  # The step of "Boon of Hydris": the player is in the temple.
  defp found(player, zone, ctx) when zone in [@temple, @circuits_zone] do
    if Context.quest_state(ctx, player, @boon_of_hydris) == 1,
      do: [{:advance_objective, player, @origin_of_the_relic, 1}],
      else: []
  end

  defp found(_player, _zone, _ctx), do: []

  defp circuits(player, ctx) do
    cond do
      not in_circuits?(ctx, player) -> []
      wanted_there?(ctx, player) -> [{:timer, {:return, player}, @probe_ms}]
      true -> [{:timer, {:return, player}, @return_ms}]
    end
  end

  @impl true
  def on_timer({:return, player}, _data, ctx) do
    again = {:timer, {:return, player}, @retry_ms}

    cond do
      not in_circuits?(ctx, player) -> :ok
      debugging?(ctx, player) -> [again]
      true -> [{:teleport, player, {:world_location, @console}}, again]
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok

  # The player has something to do in the circuit room: the step, or the challenge.
  defp wanted_there?(ctx, player),
    do:
      open_step?(ctx, player, @circuits_index) or
        Context.challenge(ctx, player, @consoles_challenge) != nil

  # The challenge starts by itself on the way in, so only a console debugged says that the player does it.
  defp debugging?(ctx, player),
    do: match?(%{count: n} when n > 0, Context.challenge(ctx, player, @consoles_challenge))

  # The player's open step is the one at `index`: the steps before it done, it not.
  defp open_step?(ctx, player, index) do
    with 1 <- Context.quest_state(ctx, player, @quest),
         progress when is_list(progress) and length(progress) > index <-
           Context.quest_objectives(ctx, player, @quest) do
      Enum.all?(Enum.take(progress, index), &(&1 >= 1)) and Enum.at(progress, index) == 0
    else
      _ -> false
    end
  end

  defp in_circuits?(ctx, player) do
    case Context.player(ctx, player) do
      %{position: {_, _, _} = position} -> in_circuit_room?(position)
      _ -> false
    end
  end
end
