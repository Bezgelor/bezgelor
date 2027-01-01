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
      not killed is gone after five minutes, or once its fight after that is over.

  The spirits a player let out go when that player leaves the zone.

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
  # How often one that fights past its time is looked at.
  @foe_again_ms 10_000
  # The vessels' respawn time: a use of the same vessel counts again after it.
  @used_ms 300_000

  # `used`: the vessels each player used, `{player, vessel}`; `last`: the players whose quest was achieved just now,
  # by a use whose spirit is still to come out; `out`: the tags of the spirits that stand here.
  @impl true
  def on_load(_ctx), do: {[], %{used: MapSet.new(), last: MapSet.new(), out: MapSet.new()}}

  @impl true
  def on_activate(%{guid: player}, %{creature_id: @vessel} = vessel, kind, ctx)
      when kind in [:activate, :plain] do
    s = state(ctx)
    quest = Context.quest_state(ctx, player, @quest)

    if counts?(quest, player, s) and not MapSet.member?(s.used, {player, vessel.guid}) do
      s = %{
        s
        | used: MapSet.put(s.used, {player, vessel.guid}),
          last: MapSet.delete(s.last, player)
      }

      kind =
        cond do
          :rand.uniform(setting(ctx, :foe_in, @foe_in)) == 1 -> :foe
          Context.companion?(ctx, player, @friend) -> :passing
          true -> :companion
        end

      s =
        if kind == :companion,
          do: s,
          else: %{s | out: MapSet.put(s.out, tag(kind, player, vessel))}

      {[
         {:timer, {:used, player, vessel.guid}, @used_ms}
         | spirit(kind, player, vessel, setting(ctx, :foe_ms, @foe_ms))
       ], s}
    else
      :ok
    end
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  # The use that achieves the quest is counted before this hears of it.
  defp counts?(@accepted, _player, _s), do: true
  defp counts?(@achieved, player, s), do: MapSet.member?(s.last, player)
  defp counts?(_state, _player, _s), do: false

  # The binding's arguments, for tests: `foe_in`, `foe_ms`, `foe_again_ms`.
  defp setting(ctx, key, default) do
    case Context.args(ctx) do
      [{_, _} | _] = args -> Keyword.get(args, key, default)
      _ -> default
    end
  end

  defp tag(kind, player, vessel), do: {kind, player, vessel.guid}

  @doc """
  What comes out of `vessel` for the player: a hostile spirit (`:foe`), one that goes along (`:companion`), or a
  friendly one while another is along (`:passing`).
  """
  @spec spirit(:foe | :companion | :passing, non_neg_integer(), map(), pos_integer()) :: [tuple()]
  def spirit(kind, player, vessel, foe_ms \\ @foe_ms)

  def spirit(:foe, player, vessel, foe_ms) do
    tag = tag(:foe, player, vessel)

    [
      {:spawn, @foe, vessel.position, tag: tag},
      {:engage, {:spawned, tag}, player},
      {:timer, {:gone, tag}, foe_ms}
    ]
  end

  def spirit(:companion, player, vessel, _foe_ms),
    do: [{:companion, player, @friend, vessel.position}]

  def spirit(:passing, player, vessel, _foe_ms) do
    tag = tag(:passing, player, vessel)

    [
      {:spawn, @friend, vessel.position, only_for: player, tag: tag},
      {:set_flags, {:spawned, tag}, %{passive: true, stationary: true, invulnerable: true}},
      {:timer, {:gone, tag}, @passing_ms}
    ]
  end

  @impl true
  def on_timer({:gone, tag}, _data, ctx) do
    # A hostile spirit does not vanish in a fight.
    if Enum.any?(
         Context.spawned(ctx, tag),
         &match?(%{in_combat?: true}, Context.creature(ctx, &1))
       ),
       do: [{:timer, {:gone, tag}, setting(ctx, :foe_again_ms, @foe_again_ms)}],
       else: go([tag], state(ctx))
  end

  def on_timer({:used, player, vessel}, _data, ctx),
    do: {[], %{state(ctx) | used: MapSet.delete(state(ctx).used, {player, vessel})}}

  def on_timer(_name, _data, _ctx), do: :ok

  defp go(tags, s),
    do:
      {for(tag <- tags, do: {:despawn, {:alive, {:spawned, tag}}}),
       %{s | out: MapSet.difference(s.out, MapSet.new(tags))}}

  # The player left the zone: their spirits go with them. (The companion goes by its own rule, and `used` stays, so
  # that a player who comes back finds no second spirit in a vessel.)
  @impl true
  def on_remove_from_map(%{type: :player, guid: player}, ctx) do
    s = state(ctx)
    tags = for {_kind, ^player, _vessel} = tag <- s.out, do: tag
    {gone, s} = go(tags, %{s | last: MapSet.delete(s.last, player)})
    {Enum.map(tags, &{:cancel_timer, {:gone, &1}}) ++ gone, s}
  end

  def on_remove_from_map(_entity, _ctx), do: :ok

  @impl true
  def on_quest_state_change(%{guid: player}, @quest, @achieved, @accepted, ctx),
    do: {[], %{state(ctx) | last: MapSet.put(state(ctx).last, player)}}

  # Handed in or dropped: the companion goes, and the vessels are the player's to use again.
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
