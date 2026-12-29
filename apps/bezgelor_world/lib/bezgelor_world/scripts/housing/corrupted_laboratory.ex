defmodule BezgelorWorld.Scripts.Housing.CorruptedLaboratory do
  @moduledoc """
  The Corrupted Laboratory (HousingPlugItem 516, a 1x2 plot plug; GitHub #1020): "Batteries Not Included" (quest 9585,
  level 50), which its Control Panel gives and takes. The quest sends the player to the Halon Ring, Blighthaven and
  the Northern Wastes for gel, back to the plot to fill three Tech Tubes and three Bio Tubes with it, and then has them
  press four Emergency Reset Controls "in the correct order". Research:
  `docs/research/2026-12-23-housing-useful-plugs.md`.

  Everything up to the last step is the general quest rules' (`Quest.ObjectiveRules`): the tubes are a checklist, each
  with its own bit, and the client's visibility prerequisites say who sees which unit (`Zone.VisibilityGates`). This
  script does the rest:

    * **The order** (QuestObjective 18411: an ActivateEntity that names no unit). The four controls stand on the ground
      and on top of the two towers; a player recorded the order as upper right, lower left, lower right, upper left
      (reference). A wrong press starts it again.
    * **The gel in the tubes.** A tube shows its material once the player has filled it: six units, each with an
      achievement without a name (5452 to 5457) as its visibility prerequisite, which filling the tube completes.
    * **The Grav Lift**, whose light shows once the quest is completed (Prerequisite 31743): it throws who has completed
      it up onto the left tower, where they get the laboratory's own spell (73300: Assault and Support Rating +50, 1 h).

  **Designed** (docs/design/designed-values.md, "The Corrupted Laboratory"): what a control answers, which gel is whose,
  what the lift does and that the spell is had there. Logs `[Script] CorruptedLaboratory`.
  """
  use BezgelorWorld.Script, map: 1229, objectives: [18_411]

  alias BezgelorWorld.Quest.QuestLog
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.Housing.PlugUnits

  @quest 9585
  @completed 3
  @reset_step 5
  @reset_objective 18_411

  # The controls, in the order they have to be pressed: "Reset Button 1" to "4".
  @controls [63_434, 63_436, 63_437, 63_443]

  @tubes [63_385, 63_384]
  # What shows in a filled tube, and the achievement it shows by: three Technoform, three Bioform.
  @gels %{
    63_696 => 5452,
    63_775 => 5453,
    63_776 => 5454,
    63_777 => 5455,
    63_778 => 5456,
    63_779 => 5457
  }

  # The quest's own lines (LocalizedText): "Status: offline." and "Status: rebooting."
  @offline 590_776
  @rebooting 590_777

  # The sky over the plot while the controls wait ("Skybox"). It asks for the step and for the laboratory's trigger
  # volume (Prerequisite 32920), which the server reads as "in a residence".
  @skybox 73_141

  @lift 63_783
  @lift_reach 1.3
  # From the lift to the left tower's top.
  @landing {-6.0, 31.2, 4.0}
  @flight %{ms: 2_200, height: 16.0}
  @phageform 73_300

  @look_ms 500
  @idle_look_ms 2_000

  @doc "The four controls, in the order they have to be pressed."
  def controls, do: @controls

  @doc "The gel units and the achievement each shows by."
  def gels, do: @gels

  @doc "Where the Grav Lift sets a player down, from the lift, and the flight there."
  def landing, do: {@landing, @flight}

  @doc "The sky over who has the controls before them."
  def skybox, do: @skybox

  @doc "The laboratory's own spell."
  def phageform, do: @phageform

  @impl true
  def on_load(_ctx), do: {[{:timer, :look, @idle_look_ms}], %{pressed: %{}, thrown: MapSet.new()}}

  @impl true
  def on_activate(%{guid: player} = view, %{creature_id: control, guid: unit}, kind, ctx)
      when control in @controls and kind in [:activate, :plain] do
    if reset_step?(ctx, player) do
      state = Context.state(ctx)
      done = Map.get(state.pressed, player, 0)

      case press(done, control) do
        :complete ->
          {[
             {:log, :info, "#{view.name} pressed the last control"},
             {:whisper, unit, player, {:text_id, @rebooting}},
             {:advance_objective, player, @reset_objective, 1}
           ], %{state | pressed: Map.delete(state.pressed, player)}}

        now ->
          line = if now > done, do: @rebooting, else: @offline

          {[
             {:log, :info, "#{view.name} pressed control #{control}: #{now} in order"},
             {:whisper, unit, player, {:text_id, line}}
           ], %{state | pressed: Map.put(state.pressed, player, now)}}
      end
    else
      :ok
    end
  end

  # A filled tube shows its gel to who filled it.
  def on_activate(%{guid: player}, %{creature_id: tube} = unit, kind, ctx)
      when tube in @tubes and kind in [:activate, :plain] do
    gel =
      @gels
      |> Map.keys()
      |> Enum.flat_map(&Context.creatures(ctx, &1))
      |> Enum.min_by(&Context.distance(&1.position, unit.position), fn -> nil end)

    if gel && Context.quest_state(ctx, player, @quest) != nil,
      do: [{:touch, player, gel.guid}, {:show_to, player, gel.guid}],
      else: :ok
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  @doc """
  How many controls are pressed in order once `control` is, with `done` before it: `:complete` with the last. A wrong
  one starts again, and the first control pressed again is the first of a new start.
  """
  @spec press(non_neg_integer(), pos_integer()) :: non_neg_integer() | :complete
  def press(done, control) do
    cond do
      Enum.at(@controls, done) == control and done + 1 == length(@controls) -> :complete
      Enum.at(@controls, done) == control -> done + 1
      control == hd(@controls) -> 1
      true -> 0
    end
  end

  @impl true
  def on_timer(:look, _data, ctx) do
    case Context.creatures(ctx, @lift) do
      # (The plug may have gone with somebody under its sky.)
      [] ->
        clear = for %{guid: player} <- Context.players(ctx), off <- clear(ctx, player), do: off

        {clear ++ [{:timer, :look, @idle_look_ms}],
         %{Context.state(ctx) | pressed: %{}, thrown: MapSet.new()}}

      lifts ->
        state = Context.state(ctx)
        {throws, thrown} = throw_up(ctx, lifts, state.thrown)

        {throws ++
           skies(ctx) ++ PlugUnits.hide_unearned(ctx, @gels) ++ [{:timer, :look, @look_ms}],
         %{state | thrown: thrown}}
    end
  end

  def on_timer({:landed, player}, _data, ctx),
    do:
      {[{:apply_aura, player, @phageform}],
       %{Context.state(ctx) | thrown: MapSet.delete(Context.state(ctx).thrown, player)}}

  def on_timer(_name, _data, _ctx), do: :ok

  @impl true
  def on_remove_from_map(%{type: :player, guid: player} = view, ctx) do
    state = Context.state(ctx)

    {if(view[:same_instance?], do: [], else: clear(ctx, player)),
     %{
       state
       | pressed: Map.delete(state.pressed, player),
         thrown: MapSet.delete(state.thrown, player)
     }}
  end

  def on_remove_from_map(_entity, _ctx), do: :ok

  defp throw_up(ctx, lifts, thrown) do
    {dx, dy, dz} = @landing

    for %{position: {x, y, z} = at} <- lifts,
        %{guid: player} <- Context.players_in_range(ctx, at, @lift_reach),
        not MapSet.member?(thrown, player),
        Context.quest_state(ctx, player, @quest) == @completed,
        reduce: {[], thrown} do
      {actions, thrown} ->
        {actions ++
           [
             {:push, player, {x + dx, y + dy, z + dz}, flight: @flight},
             {:timer, {:landed, player}, @flight.ms}
           ], MapSet.put(thrown, player)}
    end
  end

  defp clear(ctx, player), do: PlugUnits.put_away(ctx, player, [@skybox])

  # The sky is over who has the controls before them, and over nobody else.
  defp skies(ctx) do
    for %{guid: player} <- Context.players(ctx),
        waits? = reset_step?(ctx, player),
        waits? != Context.has_aura?(ctx, player, @skybox),
        do: if(waits?, do: {:apply_aura, player, @skybox}, else: {:remove_aura, player, @skybox})
  end

  defp reset_step?(ctx, player) do
    case Context.quest_log(ctx, player) do
      %QuestLog{} = log -> QuestLog.objective_active?(log, @quest, @reset_step)
      _ -> false
    end
  end
end
