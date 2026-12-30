defmodule BezgelorWorld.Scripts.EverstarFlitterfly do
  @moduledoc """
  The Everstar Flitterflies of the Everstar Grove (Creature2 28977, "CH410 - Everstar Butterfly -
  Everstar Grove - Challenge NPC"; 129 captured spawns in world 990, a median of 2 m over the
  ground): the challenge NPCs of Flitterfly Chaser (challenge 410). A player catches one by running
  or jumping through it.

  A catch (a walkthrough video of the challenge, and the client tables):
    * gives "Float Like a Flitterfly", Spell4 50157 ("Everstar Grove - CH410 - Butterfly Buff", +30%
      movement speed for 20 s); a new catch replaces the buff instead of adding to it;
    * counts for Flitterfly Chaser and starts it when it is unlocked and not running (`{:touch,
      ...}`, `BezgelorWorld.Challenge.touch_creatures/1`; its tier is 6, ChallengeTier 929);
    * is one step of achievement 3505 "Flitter Flyin'" (six catches), with or
      without the challenge (`Progress.ScriptedAwards.for_touch/1`);
    * takes the flitterfly out of that player's view.

  The client data links none of the catch to the creature (no activate spell, no activation flag).
  Designed (docs/design/designed-values.md, "Flitterfly Chaser"): a catch is coming within
  `catch_range/0` (3.5 m, a jump, in three dimensions: they float), and the flitterfly comes back for
  that player after `back_ms/0` (5 minutes), the challenge's own time. They make short flights round the
  spots they were captured at (`Zone.CreatureWander`, our choice), and one is caught where it is just then.
  Logs `[Flitterfly]`.
  """
  use BezgelorWorld.Script, creature: [28_977], range: 3.5

  require Logger

  alias BezgelorWorld.Script.Context

  @buff 50_157
  @back_ms 300_000

  @doc "How close a player comes to catch a flitterfly (m, three dimensions)."
  def catch_range, do: 3.5

  @doc "How long a caught flitterfly stays out of its catcher's view (ms)."
  def back_ms, do: @back_ms

  @doc "The buff a catch gives: Spell4 50157."
  def buff, do: @buff

  @impl true
  def on_load(_ctx), do: {[], %{caught: MapSet.new()}}

  @impl true
  def on_enter_range(%{guid: player} = p, ctx) do
    s = Context.state(ctx)

    if MapSet.member?(s.caught, player) or not Map.get(p, :alive?, true) do
      :ok
    else
      Logger.debug("[Flitterfly] #{player} caught a flitterfly")

      {[
         {:hide_from, player, :self},
         {:remove_aura, player, @buff},
         {:apply_aura, player, @buff},
         {:touch, player, :self},
         {:timer, {:back, player}, @back_ms, player}
       ], %{s | caught: MapSet.put(s.caught, player)}}
    end
  end

  @impl true
  def on_timer({:back, player}, _data, ctx) do
    s = Context.state(ctx)
    {[{:show_to, player, :self}], %{s | caught: MapSet.delete(s.caught, player)}}
  end

  def on_timer(_name, _data, _ctx), do: :ok
end
