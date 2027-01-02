defmodule BezgelorWorld.Scripts.ChallengePassThrough do
  @moduledoc """
  The units a challenge counts by a player passing through them (`BezgelorWorld.Challenge.passed_creatures/1`),
  those of them that the world has:

    * the Larallen Lake Currents (Creature2 32094, 66 in Lake Larallen, Ellevar) of the challenge of that name
      (494): "Swim through Larallen lake currents", seven. The client shows them only while the challenge runs
      (prerequisite 11681). One gives Spell4 35760, "Swim Speed Burst - Ellevar T1E3 - Lake Challenge 494": faster
      for 1.5 s;
    * the Floating Embers (32051, 43 round the Mass Inversion Units in Auroria) of Ride the Updraft (488): "Use
      the Mass Inversion Unit and jump into the updraft to collect floating embers", eight;
    * the Flow Energy Crystals (32188, five down the waterfall of the Vein of the Flow in Ellevar, which we placed at
      the client's markers, `designed_scenery.json`) of Getting into the Flow (496): "Jump through Flow Energy
      Crystals from the top of the Vein of the Flow", four.

  The client data links none of these units to its challenge by more than its name, its label and the challenge's
  target group: no activate spell, and no row casts 35760. Designed (docs/design/designed-values.md, Challenges): a player
  who runs the challenge and is within `pass_range/0` of one (its movement between two position updates counts, so a
  fast swimmer does not skip one; so does one the player is inside as the challenge starts) has passed through it. It
  counts once a run and leaves that player's view until the run ends, so a new run finds every unit there. While the
  challenge does not run, passing does nothing and nothing is looked at (`challenges:`). Logs `[PassThrough]`.
  """
  use BezgelorWorld.Script,
    creature: [32_051, 32_094, 32_188],
    range: 3.5,
    sweep: true,
    challenges: [488, 494, 496]

  require Logger

  alias BezgelorWorld.Script.Context

  # Creature2 id => {its challenge, the spell it gives}
  @units %{32_094 => {494, 35_760}, 32_051 => {488, nil}, 32_188 => {496, nil}}
  # How often a unit out of a player's view looks whether that run still goes.
  @watch_ms 1_000

  @doc "The units, by Creature2 id: `{challenge id, Spell4 id or nil}`."
  def units, do: @units

  @doc "How close a player comes to pass through one (m, three dimensions)."
  def pass_range, do: 3.5

  # `passed`: player => the run (its `ends_at`, which no other run of theirs shares) this unit counted for.
  @impl true
  def on_load(_ctx), do: {[], %{passed: %{}}}

  @impl true
  def on_enter_range(%{guid: player}, ctx) do
    s = Context.state(ctx)

    with {challenge, spell} <- unit(ctx),
         %{ends_at: run} <- Context.challenge(ctx, player, challenge),
         false <- Map.get(s.passed, player) == run do
      Logger.debug("[PassThrough] #{player} passed through a unit of challenge #{challenge}")

      {[{:hide_from, player, :self}] ++
         burst(player, spell) ++
         [{:touch, player, :self}, {:timer, {:watch, player}, @watch_ms, player}],
       %{s | passed: Map.put(s.passed, player, run)}}
    else
      _ -> :ok
    end
  end

  @impl true
  def on_timer({:watch, player}, _data, ctx) do
    s = Context.state(ctx)
    run = Map.get(s.passed, player)

    with {challenge, _spell} <- unit(ctx),
         %{ends_at: ^run} <- Context.challenge(ctx, player, challenge) do
      [{:timer, {:watch, player}, @watch_ms, player}]
    else
      _ -> {[{:show_to, player, :self}], %{s | passed: Map.delete(s.passed, player)}}
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok

  defp unit(ctx) do
    with %{creature_id: creature_id} <- Context.owner(ctx), do: @units[creature_id]
  end

  defp burst(_player, nil), do: []
  defp burst(player, spell), do: [{:remove_aura, player, spell}, {:apply_aura, player, spell}]
end
