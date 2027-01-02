defmodule BezgelorWorld.Scripts.SpiritsToTend do
  @moduledoc """
  "Spirits To Tend" (Quest2 6593, Ellevar, Stormseeker Village; GitHub #1362): the spirit a Primal Water Vessel
  (Creature2 30493, 16 captured) holds comes out when the vessel is used. The use itself, its credit and the
  vessel's going are the general rules'.

  The giver asks to "summon the spirits from the primal water vessels and befriend them", and the quest's text adds:
  "There is a chance they might attack, so be careful." The client has a creature for each, with no spawn and no
  spell that summons it:

    * 47696 "Young Hydroguard - Q6593 Friendly Companion", on a faction friendly to the Dominion: it goes along with
      the player and attacks what fights them (`BezgelorWorld.Zone.Pets.companion/4`), until the quest is handed in or
      dropped, it falls, or the player dies or leaves the zone. One is along at a time: the next friendly spirit
      stands by its vessel for a moment and is gone.
    * 30533 "Stormseeker Hydroguard - Q6593", on a hostile faction: it attacks the player who let it out. One that is
      not killed is gone after five minutes.

  **Designed** (docs/design/designed-values.md, Quests): that one use in three lets out a hostile one, and both times.
  """
  use BezgelorWorld.Script, map: [22]

  alias BezgelorWorld.Script.Context

  @quest 6593
  @accepted 1
  @achieved 2
  @vessel 30_493
  @friend 47_696
  @foe 30_533

  # One vessel in so many holds a hostile spirit.
  @foe_in 3
  # A friendly spirit with one along already, and a hostile one nobody killed.
  @passing_ms 6_000
  @foe_ms 300_000
  # The vessels' respawn time: a use of the same vessel counts again after it.
  @used_ms 300_000

  # `used`: the vessels each player used, `{player, vessel}`; `last`: the players whose last vessel (its use had
  # already achieved the quest) let its spirit out.
  @impl true
  def on_load(_ctx), do: {[], %{used: MapSet.new(), last: MapSet.new()}}

  @impl true
  def on_activate(%{guid: player}, %{creature_id: @vessel} = vessel, kind, ctx)
      when kind in [:activate, :plain] do
    s = state(ctx)
    quest = Context.quest_state(ctx, player, @quest)

    if counts?(quest, player, s) and not MapSet.member?(s.used, {player, vessel.guid}) do
      s = %{s | used: MapSet.put(s.used, {player, vessel.guid})}
      s = if quest == @achieved, do: %{s | last: MapSet.put(s.last, player)}, else: s

      kind =
        cond do
          :rand.uniform(@foe_in) == 1 -> :foe
          Context.companion?(ctx, player, @friend) -> :passing
          true -> :companion
        end

      {[{:timer, {:used, player, vessel.guid}, @used_ms} | spirit(kind, player, vessel)], s}
    else
      :ok
    end
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  # The use that achieves the quest is counted before this hears of it.
  defp counts?(@accepted, _player, _s), do: true
  defp counts?(@achieved, player, s), do: not MapSet.member?(s.last, player)
  defp counts?(_state, _player, _s), do: false

  @doc """
  What comes out of `vessel` for the player: a hostile spirit (`:foe`), one that goes along (`:companion`), or a
  friendly one while another is along (`:passing`).
  """
  @spec spirit(:foe | :companion | :passing, non_neg_integer(), map()) :: [tuple()]
  def spirit(:foe, player, vessel) do
    tag = {:foe, player, vessel.guid}

    [
      {:spawn, @foe, vessel.position, tag: tag},
      {:engage, {:spawned, tag}, player},
      {:timer, {:gone, tag}, @foe_ms}
    ]
  end

  def spirit(:companion, player, vessel), do: [{:companion, player, @friend, vessel.position}]

  def spirit(:passing, player, vessel) do
    tag = {:friend, player, vessel.guid}

    [
      {:spawn, @friend, vessel.position, only_for: player, tag: tag},
      {:set_flags, {:spawned, tag}, %{passive: true, stationary: true, invulnerable: true}},
      {:timer, {:gone, tag}, @passing_ms}
    ]
  end

  @impl true
  def on_timer({:gone, tag}, _data, _ctx), do: [{:despawn, {:alive, {:spawned, tag}}}]

  def on_timer({:used, player, vessel}, _data, ctx),
    do: {[], %{state(ctx) | used: MapSet.delete(state(ctx).used, {player, vessel})}}

  def on_timer(_name, _data, _ctx), do: :ok

  # Handed in or dropped: the companion goes, and the vessels are the player's to use again.
  @impl true
  def on_quest_state_change(%{guid: player}, @quest, new, _old, ctx)
      when new not in [@accepted, @achieved] do
    {mine, used} = Enum.split_with(state(ctx).used, &(elem(&1, 0) == player))

    {[
       {:dismiss_companion, player, @friend}
       | for({_player, vessel} <- mine, do: {:cancel_timer, {:used, player, vessel}})
     ], %{state(ctx) | used: MapSet.new(used), last: MapSet.delete(state(ctx).last, player)}}
  end

  def on_quest_state_change(_player, _quest, _new, _old, _ctx), do: :ok
end
