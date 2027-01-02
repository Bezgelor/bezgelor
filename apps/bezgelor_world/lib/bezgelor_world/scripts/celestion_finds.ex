defmodule BezgelorWorld.Scripts.CelestionFinds do
  @moduledoc """
  Two finds of Celestion whose use awards an achievement of type 12, a scripted one that no event of the
  stream completes (`BezgelorData.AchievementTypes`). Each unit's Creature2 description names its achievement:

    * the Royal Pillows before Queen Myala Everstar (44859 "Royal Pillow - A2798 - Celestion" in Sylvan
      Glade, 54126 "Royal Pillow - A2798 - Thayd"): 2798 "Royal Respects" ("You paid respect to Queen Myala
      Everstar in Sylvan Glade or Thayd"). The activate spell, 44131, asks "Pay your respects to Queen Myala
      Everstar?" (ClientSideInteraction 790); the use counts on a yes. GitHub #3554.
    * the Mystery Slank of Grimhold (45261 "A2805 - Friendly Slank"): 2805 "Rat-Tag Duo" ("You helped a
      trapped slank in Grimhold escape"). The player pries it out of the Slank Trap (45146, spell 47304) and
      then bandages it (spell 47305), which is the last of the two and the one that awards. GitHub #3519, #4520.

  The client reads the achievements itself. It offers the trap only while 2805 is not held (the trap's
  animation prerequisite 18062), and the slank's visibility prerequisite 23257 is "2805 not held": so a
  bandaged slank leaves the view of the player who helped it.
  """
  use BezgelorWorld.Script, creature: [44_859, 54_126, 45_261]

  require Logger

  @royal_pillows [44_859, 54_126]
  @royal_respects 2798

  @slank 45_261
  @rat_tag_duo 2805

  @impl true
  def on_activate(_player, _unit, :scan, _ctx), do: :ok

  def on_activate(%{guid: player}, %{creature_id: id}, _kind, _ctx) when id in @royal_pillows do
    Logger.debug("[CelestionFinds] #{player} paid their respects")
    [{:award, player, @royal_respects}]
  end

  def on_activate(%{guid: player}, %{creature_id: @slank}, _kind, _ctx) do
    Logger.debug("[CelestionFinds] #{player} bandaged the Mystery Slank")
    [{:award, player, @rat_tag_duo}, {:hide_from, player, :self}]
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok
end
