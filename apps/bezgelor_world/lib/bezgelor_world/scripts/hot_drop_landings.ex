defmodule BezgelorWorld.Scripts.HotDropLandings do
  @moduledoc """
  "Set down flares to call in Skydrop Specialists" (Hot Drop Soldiers 7663, Dominion, objective 14025) and "Set down
  flares to call in Dropdown Destroyers" (Hot Drop Troopers 8053, Exile, objective 14570), Grimvault (GitHub #1160,
  reports 889, 2583, 2625): a used Drop Spot counted, and nobody came down.

  What the client tables give:

    * the landing zones: the five places of each step's QuestDirection (351, 405), where the Drop Spots (Creature2 38196,
      40231) stand and the capture has a ring of Signal Landing Flares (58543) round each;
    * the pods: 38428 "Hot Drop Pod - Q7663" and 40371 "- Q8053"; the soldiers: 40892 "Skydrop Specialist - Q7663" and
      40890 "Dropdown Destroyer - Q8053", none of them in the capture;
    * the landing: Spell4 40828 "Drop Pod - Q7663": a 5 s cast with a 20 m circle round the pod, then 40% of the maximum
      health as damage and a 2 s knockdown for who stands in it, and a second row of four times the maximum health
      for the creatures of TargetGroup 4732 alone (the Holdout Fodder that comes out of the breach). There is no such
      spell for 8053, so its pod casts the same one;
    * how long the pod stays: its twin for show, 42709 "Drop Pod - Flavor", takes its caster away (DespawnUnit)
      8.75 s after the landing.

  Designed (docs/design/designed-values.md, "Hot Drop landings"): the soldier appears before the pod as it lands, one to
  a pod, keeps the landing zone for `soldier_ms/0` and goes; a use that counts for its player calls the pod, and one pod at a
  time comes down on a spot; the blast strikes the creatures of TargetGroup 4732 that are in the circle as the pod lands and
  no one else, so a pod does not strike its own side. It spares the players too, though the row strikes them: the pod is of
  faction 219, Beloved to both sides, and whether a client draws its circle as a warning, or at all, has not been seen. The pod's StandStates (State0 on the way down, Stand once open) are those of the Landing
  Site's pods (`BezgelorWorld.Scripts.LandingSiteDropPods`).
  Logs `[HotDrop]`.
  """
  use BezgelorWorld.Script, map: [1061]

  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.BossKit

  # Drop Spot => its quest, pod and soldier.
  @drops %{
    38_196 => %{quest: 7_663, pod: 38_428, soldier: 40_892},
    40_231 => %{quest: 8_053, pod: 40_371, soldier: 40_890}
  }

  @landing 40_828
  # TargetGroup 4732: the creatures the landing's second damage row is for.
  @fodder [38_297, 38_295]

  @state0 3
  @stand 0

  # The landing's cast time, and the flavor pod's DespawnUnit delay.
  @cast_ms 5_000
  @pod_stays_ms 8_750

  # Designed: a beat between the pod's creation and its cast, so that the clients near have the unit the cast names;
  # where the soldier stands before the pod; how long the soldier stays.
  @beat_ms 250
  @step_out 4.0
  @soldier_ms 60_000

  # "Set down flares" is the second objective of both quests. A use's own credit comes in the same step as the use, so a
  # credit older than this belongs to an earlier one (the next use of a spot takes its 2 s cast).
  @flares_step 1
  @same_use_ms 1_000

  # The tags of a landing's units, one of each a landing. A `hazard_` tag is forgotten once its unit is gone
  # (`Zone.ScriptHooks` `prune_spawned/1`); any other would stay in the script's state for good.
  defp pod(n), do: {:hazard_pod, n}
  defp soldier(n), do: {:hazard_soldier, n}

  @doc "Drop Spot => the quest, pod and soldier of its landing."
  def drops, do: @drops

  @doc "The pod's landing spell (Spell4)."
  def landing, do: @landing

  @doc "How long a soldier keeps the landing zone (ms)."
  def soldier_ms, do: @soldier_ms

  @doc "How long the pod stays once it is down (ms)."
  def pod_stays_ms, do: @pod_stays_ms

  @impl true
  def on_load(_ctx), do: {[], %{landings: 0, busy: MapSet.new(), counted: nil}}

  # A use that counts moves the step first, then `on_activate/4` hears it. (Whether the spot is out of the player's view
  # does not tell: by then it is, by this very use.)
  @impl true
  def on_objective_update(player, quest, @flares_step, count, ctx)
      when quest in [7_663, 8_053] and count > 0 do
    {[], %{Context.state(ctx) | counted: {player.guid, quest, Context.now(ctx)}}}
  end

  def on_objective_update(_player, _quest, _index, _count, _ctx), do: :ok

  @impl true
  def on_activate(player, %{creature_id: spot} = unit, :activate, ctx)
      when is_map_key(@drops, spot) do
    drop = @drops[spot]
    state = Context.state(ctx)

    if counted?(state, player.guid, drop.quest, Context.now(ctx)) and
         not MapSet.member?(state.busy, unit.guid) do
      n = state.landings + 1
      landing = %{n: n, spot: unit.guid, at: unit.position, soldier: drop.soldier}

      {[
         {:spawn, drop.pod, unit.position, %{tag: pod(n), stand_state: @state0}},
         {:set_flags, {:spawned, pod(n)},
          %{passive: true, invulnerable: true, stationary: true, untargetable: true}},
         {:timer, {:fall, n}, @beat_ms, landing},
         {:log, :info,
          "[HotDrop] a pod of quest #{drop.quest} comes down on Drop Spot #{unit.guid}"}
       ], %{state | landings: n, busy: MapSet.put(state.busy, unit.guid), counted: nil}}
    else
      :ok
    end
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  @impl true
  def on_timer({:fall, n}, landing, _ctx) do
    pod = {:spawned, pod(n)}

    [
      {:cast, pod, @landing, pod, strikes: @fodder},
      {:timer, {:open, n}, @cast_ms, landing}
    ]
  end

  def on_timer({:open, n}, %{at: {x, y, z}} = landing, _ctx) do
    # The pod comes at yaw 0, whichever way its Drop Spot is turned, and faces along -z.
    front = {x, y, z - @step_out}

    [
      {:keep_stand_state, {:spawned, pod(n)}, @stand},
      {:spawn, landing.soldier, front,
       %{tag: soldier(n), yaw: BossKit.yaw_toward(landing.at, front)}},
      {:timer, {:pod_gone, n}, @pod_stays_ms, landing},
      {:timer, {:soldier_gone, n}, @soldier_ms, landing}
    ]
  end

  def on_timer({:pod_gone, n}, landing, ctx) do
    state = Context.state(ctx)

    {[{:despawn, {:spawned, pod(n)}}], %{state | busy: MapSet.delete(state.busy, landing.spot)}}
  end

  def on_timer({:soldier_gone, n}, _landing, _ctx), do: [{:despawn, {:spawned, soldier(n)}}]
  def on_timer(_name, _data, _ctx), do: :ok

  # Did this very use move the player's step?
  defp counted?(%{counted: {player, quest, at}}, player, quest, now), do: now - at < @same_use_ms
  defp counted?(_state, _player, _quest, _now), do: false
end
