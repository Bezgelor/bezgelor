defmodule BezgelorWorld.Scripts.FadeFromBlack do
  @moduledoc """
  Fade from Black (Quest2 6880, Dominion; Ellevar, the Recombination Complex of Bio-Mech Complex AH47; GitHub #1183):
  "Inspect augmentation chambers" (12602, four Holding Cell Monitors 32827), "Activate a chamber to release pressure"
  (12603, one of them again) and "Kill the Augmented creature" (12621, TargetGroup 3828: 32981 to 32984).

  The captured spawns have eight cells in two wings: a Holding Cell (32820) with one augmented creature in it and one
  monitor 7 to 9 m in front of it. The creatures are Friendly To All (Faction2 219). Nothing tied a monitor to its
  creature: the creature never became hostile, and could be attacked in its cell without the monitor.
  The rule that keeps such a creature at peace until its step (`BezgelorWorld.Faction.kill_target?/1`) leaves these four out,
  because "Kill Augmented creatures" (12606, quest 6884) and the challenge Augmented Menaces (507) name them too, and
  it would turn every one of them in the zone at once, where the quest releases "a chamber".

  So a creature is held while it is in its cell: nothing can hurt or target it. A monitor used once "Activate a chamber"
  is done or being done releases the creature of its own cell: it turns to Faction2 218 "Hates Player" and attacks the
  player who used the monitor. It is held again when it is back in its cell, after a fight it did not finish or its
  death. The zone tells a script of a fight's end only when it saw the fight on one of its looks, so the monitor looks
  after the creature it released as well (`on_timer/3`): a player who is gone at once leaves no creature free.

  The client's own order of the monitor's activate spells: 36543 "Release Augments - RapidTap CSI" (a tapping window)
  from the second step on (prerequisite 12164); 1817 before it. A window that fails shocks the player: 66470 "Interact
  Fail Fluff", then, under it, 66471 "Interact Fail Fluff 2", under which the client casts 66469 (prerequisite 28127),
  which releases without a window. Which window gives which shock is read from the names and the prerequisites.

  Designed (docs/design/designed-values.md, "Fade from Black's augmented creatures"): the hold and its end, the faction
  218, and which creature belongs to which monitor (the nearest within 12 m).
  """
  use BezgelorWorld.Script, creature: [32_827, 32_981, 32_982, 32_983, 32_984]

  alias BezgelorWorld.Quest.Foes
  alias BezgelorWorld.Script.Context

  @quest 6880
  @accepted 1
  # The indexes of "Activate a chamber to release pressure" (12603) and "Kill the Augmented creature" (12621).
  @release_step 2
  @kill_step 3
  @monitor 32_827
  @augmented [32_981, 32_982, 32_983, 32_984]
  @friendly_to_all 219
  # A monitor stands 7 to 9 m from its own creature and 14 m or more from the next one.
  @reach 12.0
  @look_ms 5_000
  @shock 66_470
  @second_shock 66_471

  @held %{passive: true, stationary: true, invulnerable: true, untargetable: true}

  @doc """
  Is `creature_id` a Holding Cell Monitor that a player with this quest log still needs? Its use counts one step,
  "Activate a chamber", but it is the only way to the creature of the step after it: the zone does not hide it as a
  spent unit (`Zone.Instance`) while that kill is open, or a player who died or was chased off found no monitor for
  five minutes.
  """
  def monitor_needed?(@monitor, %{quests: %{@quest => %{state: @accepted, objectives: progress}}}),
      do: Enum.at(progress, @release_step, 0) > 0 and Enum.at(progress, @kill_step, 0) == 0

  def monitor_needed?(_creature_id, _quests), do: false

  @impl true
  def on_add_to_map(ctx), do: hold(ctx)

  @impl true
  def on_reset(ctx), do: hold(ctx)

  @impl true
  def on_death(_killer, ctx), do: hold(ctx)

  # The zone counts the use before its scripts hear it, so the use that completes "Inspect" finds the next step at 0
  # and releases nothing.
  @impl true
  def on_activate(%{guid: guid}, %{creature_id: @monitor} = monitor, :activate, ctx) do
    with @accepted <- Context.quest_state(ctx, guid, @quest),
         [_ | _] = progress <- Context.quest_objectives(ctx, guid, @quest),
         true <- Enum.at(progress, @release_step, 0) > 0 do
      release(ctx, monitor, guid)
    else
      _ -> :ok
    end
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  @impl true
  def on_interaction_failed(%{guid: guid}, %{creature_id: @monitor}, _spell4_id, ctx) do
    shock = if Context.has_aura?(ctx, guid, @shock), do: @second_shock, else: @shock
    [{:apply_aura, guid, shock}]
  end

  def on_interaction_failed(_player, _unit, _spell4_id, _ctx), do: :ok

  @impl true
  def on_timer(:released, creature, ctx) do
    case Context.creature(ctx, creature) do
      %{alive?: true, ai_state: :idle, faction: faction} when faction != @friendly_to_all ->
        held(creature)

      %{alive?: true, faction: faction} when faction != @friendly_to_all ->
        [{:timer, :released, @look_ms, creature}]

      _ ->
        :ok
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok

  defp release(ctx, monitor, player) do
    case held_near(ctx, monitor.position) do
      nil ->
        []

      %{guid: creature} ->
        [
          # (without any flag left it fights like every other creature: its own abilities, an end to the fight)
          {:clear_flags, creature, Map.keys(@held)},
          {:set_faction, creature, Foes.turned_faction()},
          {:engage, creature, player},
          {:timer, :released, @look_ms, creature}
        ]
    end
  end

  defp held_near(ctx, at) do
    ctx
    |> Context.creatures_in_range(at, @reach)
    |> Enum.filter(&(&1.creature_id in @augmented and &1.alive?))
    |> Enum.min_by(&Context.distance(&1.position, at), fn -> nil end)
    |> case do
      %{faction: @friendly_to_all} = held -> held
      _ -> nil
    end
  end

  defp hold(ctx) do
    if augmented?(ctx), do: held(:self), else: :ok
  end

  defp held(who), do: [{:set_faction, who, @friendly_to_all}, {:set_flags, who, @held}]

  defp augmented?(ctx), do: match?(%{creature_id: id} when id in @augmented, Context.owner(ctx))
end
