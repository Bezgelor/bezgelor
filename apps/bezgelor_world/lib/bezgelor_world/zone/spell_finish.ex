defmodule BezgelorWorld.Zone.SpellFinish do
  @moduledoc """
  ServerSpellFinish for single casts (#392), the zone's side of
  `BezgelorWorld.Spell.Caster.finish_due/4`: when a cast's `{:schedule_finish, ...}` timer
  fires, the zone tells the caster which of the units the cast put auras on still hold one
  of them (`auras_left/3`), and the caster answers with the Finish or a later timer.

  The client keeps every spell object until a packet ends it (no timeout), and a Finish
  also ends the buffs the cast's ServerSpellGo listed, so it waits for the cast's auras:
  `Spell.Auras` keys an application by `{caster_guid, cast_id}` (`cast_key`).

  Logged at debug (`[Cast]`); `[:bezgelor, :spell, :finish]` telemetry counts the Finishes
  sent and the casts still waiting for an aura.
  """

  require Logger

  alias BezgelorWorld.Spell.Caster
  alias BezgelorWorld.Zone.Creatures

  @doc """
  Run `Caster.finish_due/4` for cast `cast_id` of the unit `guid` (a player's or a
  creature's caster) against the zone's auras.
  """
  @spec due(map(), Caster.t(), non_neg_integer(), pos_integer()) :: {Caster.t(), [Caster.action()]}
  def due(state, caster, guid, cast_id) do
    now = System.monotonic_time(:millisecond)
    {caster, actions} = Caster.finish_due(caster, cast_id, &auras_left(state, &1, {guid, cast_id}), now)

    sent? = Enum.any?(actions, &(match?({:to_all, :server_spell_finish, _}, &1) or match?({:late_finish, _}, &1)))
    outcome = if sent?, do: :sent, else: :waiting

    # Only its auras hold it back now (`leave/3`).
    caster =
      if match?([{:schedule_finish, _, _}], actions),
        do: put_in(caster.finishing[cast_id][:aura_wait], true),
        else: caster

    if actions != [] do
      Logger.debug("[Cast] #{guid} cast #{cast_id} finish #{outcome}")
      :telemetry.execute([:bezgelor, :spell, :finish], %{count: 1}, %{outcome: outcome})
    end

    {caster, actions}
  end

  @doc """
  None of the traps that cast `cast_id` of the player `guid` placed waits any more (`Zone.Traps.waiting_casts/1`): its Finish,
  which takes their circles off the ground, waits no longer for what the spell put on the player for the traps' time.
  """
  @spec traps_gone(map(), Caster.t(), non_neg_integer(), pos_integer()) :: {Caster.t(), [Caster.action()]}
  def traps_gone(state, caster, guid, cast_id) do
    left = &auras_left(state, List.delete(&1, guid), {guid, cast_id})
    Caster.finish_due(caster, cast_id, left, System.monotonic_time(:millisecond))
  end

  @doc """
  The creature `guid` is due to leave (DespawnUnit): finish its casts whose own effects are over and of which only
  other creatures still hold an aura. Such an aura runs on without the cast, so it need not keep its caster in the
  world; a player's (its buff ends on the client with the Finish) and one on the unit itself still do. One on the unit
  itself that has no end does not: it is over when the unit leaves (a Timber Raven a scan made Friendly To All, GitHub
  #4435).
  """
  @spec leave(map(), Caster.t(), non_neg_integer()) :: {Caster.t(), [Caster.action()]}
  def leave(state, caster, guid) do
    now = System.monotonic_time(:millisecond)

    for {cast_id, %{aura_wait: true, aura_targets: targets}} <- Caster.finishing(caster),
        players = Enum.filter(targets, &is_map_key(state.player_info, &1)),
        auras_left(state, players, {guid, cast_id}) == :none,
        guid not in targets or not timed_left?(state, guid, {guid, cast_id}),
        reduce: {caster, []} do
      {caster, actions} ->
        {caster, finished} = Caster.finish_due(caster, cast_id, fn _targets -> :none end, now)
        {caster, actions ++ finished}
    end
  end

  defp timed_left?(state, guid, cast_key),
    do:
      Enum.any?(auras_of(state, guid), fn {_, aura} ->
        aura[:cast_key] == cast_key and aura[:expires_at] != nil
      end)

  @doc """
  Do any of `guids` (players or creatures of the zone) still hold an aura of the cast
  `cast_key` (`{caster_guid, cast_id}`)? `:none`, `{:until, ms}` (the latest expiry,
  monotonic ms) or `:indefinite` when one lasts until removed.
  """
  @spec auras_left(map(), [non_neg_integer()], {non_neg_integer(), pos_integer()}) ::
          :none | {:until, integer()} | :indefinite
  def auras_left(state, guids, cast_key) do
    guids
    |> Enum.flat_map(fn guid -> state |> auras_of(guid) |> Map.values() end)
    |> Enum.filter(&(Map.get(&1, :cast_key) == cast_key))
    |> Enum.reduce(:none, fn
      _aura, :indefinite -> :indefinite
      %{expires_at: nil}, _acc -> :indefinite
      %{expires_at: at}, :none when is_integer(at) -> {:until, at}
      %{expires_at: at}, {:until, latest} when is_integer(at) -> {:until, max(at, latest)}
      _aura, acc -> acc
    end)
  end

  defp auras_of(state, guid) do
    case Map.get(state.player_info, guid) do
      %{} = info -> Map.get(info, :auras) || %{}
      nil -> Creatures.auras(state.zone_creatures, guid)
    end
  end
end
