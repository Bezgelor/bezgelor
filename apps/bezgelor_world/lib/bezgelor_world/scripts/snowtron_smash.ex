defmodule BezgelorWorld.Scripts.SnowtronSmash do
  @moduledoc """
  The Snowtron Smash's Snowtron (public events 733 in Illium and 776 in Thayd; Creature2 70852 and
  70853): what a snowball thrown at it takes off it, and how its five minutes end.

  **What the client tables give** (derived): the event's three objectives and their texts ("Toss
  Snowballs at a piloted Snowtron 9000. Earn rewards for each hit before time runs out!", "Pilot a
  Snowtron 9000 and dodge snowballs. Earn more rewards the longer you remain in the Snowtron!", "The
  Snowtron Smash will begin shortly. Pilot a Snowtron, or toss snowballs at a piloted Snowtron to
  earn rewards!"), the event's own music (Spell4 83876 "[DNT] Snowtron Smash Music - Winterfest -
  Tier 1", an endless Fluff aura), and the Snowtron's own spells:

    * **Toss Snowball** (Spell4 80191, "Toss Snowball - Winterfest Public Event - Vs Snowtron"): a
      0.25 s cast, 10 m reach, 3 s cooldown, the spell a player throws
      (`BezgelorWorld.Scripts.SnowtronSnowball`);
    * the Snowtron's abilities: **Speed Boost** (80189, 7 s cooldown), **Ice Blast** (80267, a 0.5 s
      cast, 8 s cooldown), **Eject** (80188), **Shield** (80190), **Grace Period** (80289) and
      **Piloted Snowtron** (80301).

  **What retail did** (a recording of the event in Thayd of December 2015, and prerequisite 37802): players
  drove several Snowtrons, a snowball counted on a piloted one, and hits put its pilot out of the seat for the
  next player. There was no meter and no winner: the recorded run ends as "Failed", and the players are paid
  ColdCash for their hits and for their time in a Snowtron. None of that is built here.

  **Designed, to tune** (docs/design/designed-values.md, "Public events"): one Snowtron without a pilot, a meter
  and a win, all ours. So

    * a snowball thrown at the Snowtron is one hit, and it takes the one point of health the event
      counts off it (no ordinary spell of a player's does: the Snowtron is invulnerable, and a
      snowball is what the objectives ask for);
    * its health is 20, and 20 more for each player who throws: 40 for one player alone. The meter opens
      with the first thrower's share in it, and grows with the first hit of every further one
      (`share/1`): by less the later in the run it comes, so a latecomer who goes on throwing always helps.
      The members of the event don't count: they are everybody within 80 m in the middle of a capital, and
      a passer-by must not make it harder;
    * the pilot objective (4868 / 4870) is the meter under the objective: the script opens it at the
      Snowtron's health, raises it for a new thrower and takes a point off it per hit;
    * when the last hit lands the pilot objective succeeds and the event is won;
    * the throwing timer (4809 / 4869) is the five-minute countdown that does not end the event by
      itself (`no_complete`): when its 300000 ms are up the Snowtron leaves, and the event is lost;
    * while the event runs, every member hears the event's music (Spell4 83876 on them): the event's own work, the
      definition's `music`, from a member's joining to the leaving or the end.

  Its own abilities are cast on the cooldowns the client's rows give (Speed Boost on itself, Ice Blast
  at the nearest player in the ring); the Eject, the Shield, the Grace Period and the Pilot spell are
  left out, as their rows give no cadence and the tables say nothing about what they did.

  ## When the event starts

  The Winterfest's `designed_live_event_spawns.json` stands the Snowtron in the capital's ring while
  the festival is on, so `on_add_to_map` usually runs with no event running: it only makes the unit
  what it is (passive, stationary, invulnerable). Everything the event does happens in
  `on_public_event_status/2`, which the event's start and end fire for a creature script of the unit
  the event holds (`Zone.ScriptHooks.event_units/3`), whether the zone spawned the Snowtron or
  claimed the standing one. So one script instance arms the five minutes for one run, and a lost run
  never leaves its hits or its timers on the next.
  """
  use BezgelorWorld.Script, creature: [70_852, 70_853]

  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Zone.PublicEvents

  @speed_boost 80_189
  @ice_blast 80_267

  # The countdown objective's failure time, the client's row (4809 and 4869: 300000 ms).
  @departure_ms 300_000

  # Designed (docs/design/designed-values.md, "Public events"): the health of the Snowtron, and what
  # one snowball takes off it.
  @base_health 20
  @health_per_thrower 20
  @snowball_damage 1

  # The script's state with no run on.
  @resting %{event: nil, pilot: nil, max: 0, hits: 0, throwers: [], since: 0}

  # The pilot objective of each capital's event (the ResourcePool the Snowtron's health is kept in).
  @pilot %{733 => 4868, 776 => 4870}

  @doc "The creature ids of the two capitals' Snowtrons."
  def snowtrons, do: [70_852, 70_853]

  @doc "The event ids the Snowtron belongs to."
  def events, do: Map.keys(@pilot)

  @doc "The pilot objective of `event_id` (the ResourcePool the Snowtron's health is kept in)."
  def pilot_objective(event_id), do: Map.get(@pilot, event_id)

  @doc "The health a run opens with: the base and the share of its first thrower."
  def health, do: @base_health + @health_per_thrower

  @doc """
  What a further player's first hit adds to the health, `elapsed_ms` into the run: the full share at its start,
  half of it in the middle, nothing at its end.
  """
  @spec share(integer()) :: non_neg_integer()
  def share(elapsed_ms) do
    left_ms = @departure_ms |> Kernel.-(elapsed_ms) |> max(0) |> min(@departure_ms)
    round(@health_per_thrower * left_ms / @departure_ms)
  end

  @doc "The health one snowball takes off it."
  def snowball_damage, do: @snowball_damage

  @impl true
  def on_add_to_map(_ctx) do
    # The unit, whether or not an event holds it yet (the festival's standing Snowtron): it does not
    # fight and cannot be killed, only snowballed.
    [{:set_flags, :self, %{passive: true, stationary: true, invulnerable: true}}]
  end

  # The event it belongs to began: the meter opens at its health and the five minutes start.
  @impl true
  def on_public_event_status(:active, ctx) do
    case running_event(ctx) do
      nil ->
        :ok

      event ->
        max = health()
        pilot = pilot_objective(event)

        {[
           {:set_flags, :self, %{passive: true, stationary: true, invulnerable: true}},
           {:set_max_health, :self, max},
           {:public_event, :activate, event, {pilot, max}},
           {:timer, :boost, 7_000},
           {:timer, :blast, 8_000},
           {:timer, :leave, @departure_ms}
         ],
         %{
           event: event,
           pilot: pilot,
           max: max,
           hits: 0,
           throwers: [],
           since: Context.now(ctx)
         }}
    end
  end

  # The event ended, won or lost: its timers stop. A Snowtron the zone stood
  # there itself (`spawned: false`, the festival's) stays where it is for the next run; one the event
  # spawned goes.
  def on_public_event_status(result, _ctx) when result in [:success, :failure, :reset] do
    {[{:cancel_timers}], @resting}
  end

  def on_public_event_status(_status, _ctx), do: :ok

  # A snowball thrown at it (`BezgelorWorld.Scripts.SnowtronSnowball`): one point off the meter the
  # pilot objective shows, after the meter has grown by the share of a player who throws for the first
  # time in this run. The last one wins the event.
  @impl true
  def on_signal(:snowball, data, ctx) do
    case Context.state(ctx) do
      %{event: event, pilot: pilot, hits: hits} = s when is_integer(event) ->
        thrower = thrower(data)
        more = added(s, thrower, Context.now(ctx))
        max = s.max + more
        hits = hits + snowball_damage()
        left = max(max - hits, 0)

        hit =
          if(more > 0, do: [{:public_event, :raise, event, {pilot, more}}], else: []) ++
            [{:public_event, :drain, event, {pilot, snowball_damage(), thrower}}] ++
            if(left == 0,
              do: [
                {:cancel_timers},
                {:public_event, :succeed, event, pilot},
                {:public_event, :complete, event, :success}
              ],
              else: []
            )

        {hit, %{s | max: max, hits: hits, throwers: Enum.uniq([thrower | s.throwers])}}

      _ ->
        :ok
    end
  end

  def on_signal(_name, _data, _ctx), do: :ok

  # Its own abilities, on the cooldowns of their rows.
  @impl true
  def on_timer(:boost, _data, ctx) do
    if started?(ctx),
      do: [{:cast, :self, @speed_boost, :self}, {:timer, :boost, 7_000}],
      else: :ok
  end

  def on_timer(:blast, _data, ctx) do
    if started?(ctx),
      do: [{:cast, :self, @ice_blast, nearest_player(ctx)}, {:timer, :blast, 8_000}],
      else: :ok
  end

  # The five minutes ran out with it still standing: it leaves, and the event is lost.
  def on_timer(:leave, _data, ctx) do
    case Context.state(ctx) do
      %{event: event} when is_integer(event) ->
        {[{:public_event, :complete, event, :failure}], @resting}

      _ ->
        :ok
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok

  # What a hit by `thrower` adds to the meter: nothing for the run's first thrower, whose share it opened
  # with, and nothing for one who has hit before.
  defp added(%{throwers: []}, _thrower, _now), do: 0

  defp added(%{throwers: throwers, since: since}, thrower, now),
    do: if(thrower in throwers, do: 0, else: share(now - since))

  # The running Snowtron Smash of the zone (the Snowtron stands in exactly one capital's ring).
  defp running_event(ctx) do
    PublicEvents.summaries(ctx.z)
    |> Enum.find_value(fn
      {event, %{status: :active}} ->
        if Map.has_key?(@pilot, event), do: event

      _ ->
        nil
    end)
  end

  # Who threw the snowball, when the signal says: the member the hit's contribution goes to.
  defp thrower(data) when is_map(data), do: Map.get(data, :player) || Map.get(data, "player")
  defp thrower(_data), do: nil

  defp started?(ctx) do
    case Context.state(ctx) do
      %{event: event} when is_integer(event) ->
        match?(%{status: :active}, Map.get(PublicEvents.summaries(ctx.z), event))

      _ ->
        false
    end
  end

  # Ice Blast goes at whoever is nearest of those in the ring; with nobody there, it stands still.
  defp nearest_player(ctx) do
    case Context.owner(ctx) do
      %{position: at} ->
        ctx
        |> Context.players_in_range(at, 40.0)
        |> Enum.min_by(&Context.distance(&1.position, at), fn -> :self end)

      _ ->
        :self
    end
  end
end
