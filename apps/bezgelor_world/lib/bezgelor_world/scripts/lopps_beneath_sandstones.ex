defmodule BezgelorWorld.Scripts.LoppsBeneathSandstones do
  @moduledoc """
  "Rocks Fall, Everyone Dies" (quest 7143, Farshade Vale in Malgrave): the lopps crushed beneath the
  Sandstones. The step is "Recover [Lopp remains] from beneath [Sandstone]" (QuestObjective 13184, eight
  of VirtualItem 314), and its TargetGroup 8898 holds the stone and what lies under it:

    * the Sandstone (Creature2 34714; eighteen captured spawns in world 1061), nothing to press, a thing
      to destroy: "Destroy sandstones, find poor crushed Lopp bodies" (the giver's text);
    * two Dead Lopps (35204 and 35205, CreationType 8, a collectable), whose activation (Spell4 1817)
      reads "Recovering Lopp Body".

  Nothing put a body under a stone. Destroying one now uncovers a Dead Lopp where it stood, and
  recovering that body is the step's progress; the stone itself no longer counts
  (`BezgelorWorld.Quest.ObjectiveRules.covers?/2`). The body lies there for everybody, once for each
  player, until the stone itself is back (`BezgelorWorld.Zone.Respawn`: 45 to 75 s).

  Designed (docs/design/designed-values.md, Quests, "Rocks Fall, Everyone Dies"): that every stone
  hides one lopp, which of the two it is, the way it lies and how long.
  """
  use BezgelorWorld.Script, creature: [34_714]

  alias BezgelorWorld.Script.Context

  @lopps {35_204, 35_205}
  # How often a broken stone looks whether it is back.
  @look_ms 1_000

  @doc "The Dead Lopps, Creature2 ids."
  def lopps, do: Tuple.to_list(@lopps)

  @doc "The Dead Lopp beneath the stone `guid`: always the same one for a stone."
  def lopp(guid), do: elem(@lopps, :erlang.phash2(guid, 2))

  @impl true
  def on_death(_killer, ctx) do
    [
      {:despawn, {:spawned, :lopp}},
      {:spawn, lopp(ctx.owner), :self,
       %{tag: :lopp, yaw: :erlang.phash2({:yaw, ctx.owner}, 628) / 100}},
      # Something to recover, not to fight.
      {:set_flags, {:spawned, :lopp}, %{passive: true, invulnerable: true}},
      {:timer, :covered, @look_ms}
    ]
  end

  @impl true
  def on_timer(:covered, _data, ctx) do
    case Context.owner(ctx) do
      %{alive?: false} -> [{:timer, :covered, @look_ms}]
      _ -> [{:despawn, {:spawned, :lopp}}]
    end
  end
end
