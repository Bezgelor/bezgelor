defmodule BezgelorWorld.Scripts.ExplorerTrailblazing do
  @moduledoc """
  The red Explorer Trailblazing flags (Creature2 47945, "PathExplorer Trailblazing - x5 Stackable
  Runspeed Travel Buff"), 1,161 of them in the captures of worlds 22, 51, 990 (the Everstar Grove)
  and 1061. They did nothing: running through one gave no buff and every player saw them.

  A walkthrough video of the Everstar Grove's Explorer missions: "only players with the Explorer path
  active can see or activate these. Running through any flag will grant a 10 second chunk called
  Explorer Trailblazing which increases run speed by 30% and mount speed by 15%. This buff can stack
  up to five times and refreshes." The buff is the flag's namesake, Spell4 46279 (two
  UnitPropertyModifier rows on the caster, 10 s), and a flag goes away for the Explorer who ran
  through it (a player who tested them on a NexusForever-based server).

  An Explorer (path 3) who comes within `trigger_range/0` of a flag casts 46279 on themselves and the
  flag leaves their view. The range is looked at every 250 ms; a run or ride through it between two looks
  counts by the flag's record in `speed_pads.json` (`Zone.SpeedPads`, `given_by_script`). `Scripts.ExplorerTrailblazingFlags` keeps the flags out of other players'
  view.

  One run through a flag gives one stack; a new run begins when the Explorer has been out of its range.

  Designed (docs/design/designed-values.md, "Explorer Trailblazing flags"): the trigger range; a
  taken flag stays out of view while the player is in the zone (not for good: nothing is stored), and a run
  back through it gives a stack like any other. Not done:
  the red arrows that point to the next flag.
  """
  use BezgelorWorld.Script, creature: [47_945], range: 4.0

  alias BezgelorWorld.Script.Context

  @buff 46_279
  @explorer 3

  @doc "How close an Explorer runs to a flag to take it (units)."
  def trigger_range, do: 4.0

  @doc "The Trailblazing buff."
  def buff, do: @buff

  @impl true
  def on_enter_range(%{path: @explorer, guid: guid, alive?: true}, ctx) do
    # "Running through any flag": one already taken, out of the Explorer's view, gives its stack on a new run too
    if Context.hidden_from?(ctx, guid, ctx.owner),
      do: [{:apply_aura, guid, @buff}],
      else: [{:apply_aura, guid, @buff}, {:hide_from, guid, :self}]
  end

  def on_enter_range(_player, _ctx), do: :ok
end
