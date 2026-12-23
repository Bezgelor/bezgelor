defmodule BezgelorWorld.Scripts.ScentOfBlood do
  @moduledoc """
  Scent of Blood (Quest2 3167, Deradune, Bloodfire Savannah; GitHub #1436): "Follow the Scent Trail" from the Poacher
  Camp to the Coarsehair Corpse (QuestObjective 4145), on to the Pumera Corpses (9033) and to the pumera's den (18864).

  The client has the trail and the way to see it, and neither was used: Creature2 10597 "Scent Trail" ("q3167 -
  Waypoint Runner - Deradune"; the model of the trails in Sylvan Test of Spirit) has no spawn, and Spell4 7666
  "q3167 - View Scent Trail - Deradune" ("Searching for Scent Trail", 2 s) is a RavelSignal for retail's script that
  no table grants. `BezgelorWorld.Quest.Abilities` puts the spell on the tracker for the three steps
  (`@designed_guides`); a cast of it puts the runner by the player, for their eyes only, and it runs to the marker of
  the step they are on. The steps are done as before: by the corpses, and by coming to the den.

  **Designed** (docs/design/designed-values.md, "Scent of Blood's trail"): that the player casts it, the straight line,
  and how long the trail stays, all as for Sylvan Test of Spirit's Sense.
  """
  use BezgelorWorld.Script, spell: [7_666]

  alias BezgelorWorld.Script.Context

  @quest 3167
  @accepted 1
  @trail 10_597

  # The steps' markers in the client (WorldLocation2 7326, 7327 and 6907, world 22), by objective index.
  @goals [
    {1, {-5162.3, -977.5, -765.8}},
    {2, {-5055.6, -976.3, -632.5}},
    {3, {-5017.8, -980.8, -546.2}}
  ]
  # As long as Sense's trails (Spell4Effects 77273).
  @trail_ms 20_000

  @doc "Where the trail runs for `objectives` (the quest's progress by index), or nil on no trail step."
  @spec goal([non_neg_integer()] | nil) :: {float(), float(), float()} | nil
  def goal([seen | _] = objectives) when seen > 0,
    do:
      Enum.find_value(@goals, fn {index, at} -> if Enum.at(objectives, index, 0) == 0, do: at end)

  def goal(_objectives), do: nil

  @impl true
  def on_cast(player, _spell4_id, _targets, ctx) do
    with @accepted <- Context.quest_state(ctx, player, @quest),
         {_, _, _} = goal <- goal(Context.quest_objectives(ctx, player, @quest)),
         %{position: at} <- Context.player(ctx, player) do
      trail = {:trail, player}

      [
        {:despawn, {:alive, {:spawned, trail}}},
        {:spawn, @trail, at, tag: trail, only_for: player},
        {:set_flags, {:spawned, trail}, %{passive: true, invulnerable: true}},
        {:move_to, {:spawned, trail}, goal},
        {:timer, trail, @trail_ms}
      ]
    else
      _ -> :ok
    end
  end

  @impl true
  def on_timer({:trail, _player} = trail, _data, _ctx),
    do: [{:despawn, {:alive, {:spawned, trail}}}]

  def on_timer(_name, _data, _ctx), do: :ok
end
