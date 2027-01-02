defmodule BezgelorWorld.Zone.ActivityHooks do
  @moduledoc """
  The zone's one-line hooks for the open-world activities: public events
  (`BezgelorWorld.Zone.PublicEvents`) and challenges
  (`BezgelorWorld.Zone.PlayerChallenges`). Each takes the zone state (and the
  zone's `effect` function) and returns it; `call/3` serves the portal, GM
  commands and tests.

  The activity tick (`:activity_tick`, once a second) drives both.
  """

  alias BezgelorWorld.Zone.{PlayerChallenges, PublicEvents}

  @doc "The zone loaded (before its scripts): event definitions, the first tick."
  def zone_loaded(state) do
    schedule()
    PublicEvents.zone_loaded(state)
  end

  @doc "`:activity_tick`."
  def tick(state, effect) do
    schedule()

    state
    |> PublicEvents.tick(effect)
    |> PlayerChallenges.tick(effect)
  end

  @doc "`{:challenge_clock, guid, at}`: a challenge's clock ends."
  def challenge_clock(state, guid, at, effect), do: PlayerChallenges.clock(state, guid, at, effect)

  defp schedule, do: Process.send_after(self(), :activity_tick, PublicEvents.tick_ms())

  @doc "A player entered the zone."
  def entered(state, guid, effect), do: PlayerChallenges.entered(state, guid, effect)

  @doc "A player is leaving the zone (`reason` as the zone's drop reason)."
  def removed(state, guid, reason, effect) do
    state
    |> PublicEvents.player_removed(guid, reason, effect)
    |> PlayerChallenges.removed(guid)
  end

  @doc "ClientZoneChange."
  def zone_entered(state, guid, world_zone_id, effect) do
    state
    |> PublicEvents.zone_entered(guid, world_zone_id)
    |> PlayerChallenges.zone_entered(guid, world_zone_id, effect)
  end

  @doc "A creature died, credited to `guids` (killer first)."
  def killed(state, guids, creature, effect) do
    state
    |> PublicEvents.creature_killed(guids, creature, effect)
    |> PlayerChallenges.killed(guids, creature, effect)
  end

  @doc "A creature died and nobody killed it (a script's kill, damage without a source): no kill counts."
  def lost(state, creature, effect), do: PublicEvents.creature_lost(state, creature, effect)

  @doc "A creature took damage from `attacker`."
  def damaged(state, target, attacker, amount, effect) when is_integer(attacker) and amount > 0,
    do: PublicEvents.creature_damaged(state, attacker, target, amount, effect)

  def damaged(state, _target, _attacker, _amount, _effect), do: state

  @doc "`healer` healed or shielded `target`, whom a creature fights."
  def healed(state, healer, target), do: PublicEvents.fighter_healed(state, healer, target)

  @doc """
  A player activated (`:activate`) or interacted with (`:interact`) unit `unit_id`. What the
  unit already counted for for this player is in `except` (`crediting/4`): public event
  objective ids and `{:challenge, id}`; those are not advanced again. `:not_offered` among them: the client
  does not offer the unit to this player, so it starts no challenge.
  """
  def used(state, guid, kind, unit_id, effect, except \\ []) do
    case state.zone_creatures.creatures[unit_id] do
      %{entity: %{creature_id: cid}} = creature when is_integer(cid) ->
        objectives = for id <- except, is_integer(id), do: id
        challenges = for {:challenge, id} <- except, do: id
        challenges = if :not_offered in except, do: [:not_offered | challenges], else: challenges
        # A unit given its own checklist entry (an instance document's `quest_checklist_idx`, 0 to 31) marks that
        # entry of the checklist objectives it counts for (`PublicEvent.credit/6`).
        entry =
          case get_in(creature, [:spawn_def, :quest_checklist_idx]) do
            bit when is_integer(bit) and bit in 0..31 -> bit
            _ -> nil
          end

        state = PublicEvents.creature_used(state, guid, kind, cid, effect, objectives, entry)

        if kind == :activate,
          do: PlayerChallenges.activated(state, guid, cid, effect, challenges),
          else: state

      _ ->
        state
    end
  end

  @doc """
  What using (`:activate`, `:interact`) a unit of `creature_id` would advance for player
  `guid`: the running public event objectives (their ids) and, for an activation, the
  player's running challenges (`{:challenge, id}`), as `used/6` takes them in `except`.
  """
  def crediting(state, guid, kind, creature_id) do
    objectives = PublicEvents.crediting(state, kind, creature_id)

    if kind == :activate,
      do: objectives ++ for(id <- PlayerChallenges.crediting(state, guid, creature_id), do: {:challenge, id}),
      else: objectives
  end

  @doc "A player lost health from a hit."
  def player_damaged(state, guid, :falling, effect),
    do: PlayerChallenges.fall_damaged(state, guid, effect)

  def player_damaged(state, _guid, _attacker, _effect), do: state

  @doc "A player died."
  def died(state, guid), do: PublicEvents.player_died(state, guid)

  @doc "A player's spell executed, on the units it hit `hit_guids`."
  def cast(state, guid, spell4_id, hit_guids, effect) do
    state
    |> PlayerChallenges.cast(guid, spell4_id, hit_guids, effect)
    |> PublicEvents.spell_cast(guid, spell4_id, hit_guids, effect)
  end

  @doc "A client message: `{:vote, msg}`, `{:scoreboard, msg}`, `{:challenge, msg}`."
  def request(state, guid, {:vote, msg}, effect), do: PublicEvents.vote(state, guid, msg, effect)
  def request(state, guid, {:scoreboard, msg}, _effect), do: PublicEvents.scoreboard(state, guid, msg)
  def request(state, guid, {:challenge, msg}, effect), do: PlayerChallenges.choice(state, guid, msg, effect)
  def request(state, _guid, _request, _effect), do: state

  @doc """
  Portal, GM and tests: `:public_events`, `{:start, id, by}`, `{:stop, id,
  how}`, `{:advance, id, objective_id, n}`, `{:activate, id, objective_id}`,
  `:challenges`, `{:challenge, guid, op, id, n}`, `{:player_challenges, guid}`.
  Returns `{reply, state}`.
  """
  def call(state, :public_events, _effect), do: {PublicEvents.list(state), state}

  def call(state, {:start, id, by}, effect) do
    {state, reply} = PublicEvents.start(state, id, by, effect)
    {reply, state}
  end

  def call(state, {:stop, id, how}, effect) do
    {state, reply} = PublicEvents.stop(state, id, how, effect)
    {reply, state}
  end

  def call(state, {:advance, id, objective_id, n}, effect) do
    {state, reply} = PublicEvents.advance(state, id, objective_id, n, effect)
    {reply, state}
  end

  def call(state, {:activate, id, objective_id}, effect) do
    {state, reply} = PublicEvents.activate(state, id, objective_id, effect)
    {reply, state}
  end

  def call(state, :challenges, _effect), do: {PlayerChallenges.list(state), state}

  def call(state, {:challenge, guid, op, id, n}, effect) do
    {state, reply} = PlayerChallenges.gm(state, guid, op, id, n, effect)
    {reply, state}
  end

  def call(state, {:player_challenges, guid}, _effect), do: {PlayerChallenges.get(state, guid), state}

  def call(state, _request, _effect), do: {{:error, :unknown_request}, state}
end
