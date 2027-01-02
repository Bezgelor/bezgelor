defmodule BezgelorWorld.Scripts.PrimalEnergyCores do
  @moduledoc """
  What the primal energy cores of Farside do to who jumps through them: the second step of six quests, Geo-, Bio- and
  Hydro-Analysis (7918, 7920, 7921, Exile) and Terra-, Vita- and Aqua-Injection (7993, 7995, 7996, Dominion).

  As the step is done the player casts the core's spell on themselves: Earth's Defense (41305), Tissue Regeneration (41306)
  or Aggression Release (41308). Their descriptions in the client's table name the quests ("q7918 / 7993 - earth analysis
  node side effects"), and nothing in the tables casts them: a script of the live servers did. Recordings show the icon
  coming with the step, its clock (10, 10 and 5 minutes), the flare and the action bar going dark for the global cooldown
  (https://www.youtube.com/watch?v=swK4CKh8wYY&t=1864s; docs/design/designed-values.md, "Primal energy cores").

  Each spell has four higher tiers (43413 to 43416 for Earth's Defense). One recording shows a second cast two seconds after
  the first, with the player still in the core; what made it, and its tier, are not known, so the spell is cast once,
  at its first tier. Where the step is done is `designed_quest_areas.json`.
  """
  use BezgelorWorld.Script, quest: [7918, 7920, 7921, 7993, 7995, 7996]

  @earths_defense 41_305
  @tissue_regeneration 41_306
  @aggression_release 41_308

  # The step through the core, by its place in each quest.
  @core_step 1
  @side_effects %{
    7918 => @earths_defense,
    7993 => @earths_defense,
    7920 => @tissue_regeneration,
    7995 => @tissue_regeneration,
    7921 => @aggression_release,
    7996 => @aggression_release
  }

  @doc "The spell of the core of each quest."
  @spec side_effects() :: %{pos_integer() => pos_integer()}
  def side_effects, do: @side_effects

  @impl true
  # (pressed: the client starts the global cooldown with it, as in the recordings)
  def on_objective_update(%{guid: guid}, quest, @core_step, progress, _ctx) when progress >= 1,
    do: [{:player_cast, guid, Map.fetch!(@side_effects, quest), guid, pressed: true}]

  def on_objective_update(_player, _quest, _index, _progress, _ctx), do: :ok
end
