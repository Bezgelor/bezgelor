defmodule BezgelorWorld.Scripts.BurgaskaNests do
  @moduledoc """
  The eggs of "Swapping Troubles" (7003, Exile, Celestion's Tanglemore Den; GitHub #1438) in the Burgaska Nests (33159)
  they are placed in.

  No row of the client's names what a nest gets: retail's server put it there. Two recordings show it
  (https://www.youtube.com/watch?v=OQq_W1XLLJA&t=1317 and https://www.youtube.com/watch?v=Zpf3yie7-DY&t=802): with the
  count a Burgaska Egg (33168, "Q7003 - Burgaska Egg") is in the nest, its yellow light the unit's own (Creature2ActionSet
  2363). It breaks open 6.1 s and 6.0 s after the count (two eggs), and a Burgaska Baby comes out of the shell (32991, "out of
  egg", whose action set 2820 begins with its birth, 5.5 s). The baby is still there 15 s later, when the camera leaves it.
  One recording has the quest handed in as the fifth egg breaks: its baby comes all the same.

  Designed (docs/design/designed-values.md, "Swapping Troubles"): whose they are, how long the baby stays, which way it
  looks. The recordings show one player alone. Here each player has the egg and the baby to themselves, as each has the
  nest's red glow (its AnimState condition reads the player's own checklist bit). They go with the player and with a
  quest that is dropped. A nest used in an earlier stay is empty: the recordings do not show one.
  """
  use BezgelorWorld.Script, map: 51

  alias BezgelorWorld.Script.Context

  @quest 7003
  @nest 33_159
  @egg 33_168
  @baby 32_991
  # QuestState: accepted, achieved, completed.
  @kept [1, 2, 3]

  @hatch_ms 6_000
  # The recording's shell is gone 1.5 s after the egg began to break.
  @shell_ms 1_600
  @baby_ms 35_000

  # A part of the scene: it starts no fight, walks nowhere, and no spell takes it. The egg can still break.
  @still %{passive: true, stationary: true, untargetable: true}
  @inert Map.put(@still, :invulnerable, true)

  @impl true
  def on_activate(
        %{guid: player},
        %{creature_id: @nest, guid: nest, position: at},
        :activate,
        ctx
      ) do
    key = {player, nest}

    if Context.quest_unit_counted?(ctx, player, nest) and spawned(ctx, key) == [] do
      {unit({:egg, key}, @egg, at, @still) ++ [{:timer, {:hatch, key}, @hatch_ms, at}],
       Map.update(nests(ctx), player, [nest], &Enum.uniq([nest | &1]))}
    else
      :ok
    end
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  @impl true
  def on_timer({:hatch, key}, at, _ctx) do
    [{:kill, {:spawned, {:egg, key}}}, {:timer, {:shell, key}, @shell_ms}] ++
      unit({:baby, key}, @baby, at, @inert) ++ [{:timer, {:leave, key}, @baby_ms}]
  end

  def on_timer({:shell, key}, _data, _ctx), do: [{:despawn, {:spawned, {:egg, key}}}]

  def on_timer({:leave, key}, _data, _ctx), do: [{:despawn, {:spawned, {:baby, key}}}]
  def on_timer(_name, _data, _ctx), do: :ok

  @impl true
  def on_quest_state_change(%{guid: player}, @quest, new, _old, ctx) when new not in @kept,
    do: clear(ctx, player)

  def on_quest_state_change(_player, _quest, _new, _old, _ctx), do: :ok

  @impl true
  def on_remove_from_map(%{type: :player, guid: player}, ctx), do: clear(ctx, player)
  def on_remove_from_map(_entity, _ctx), do: :ok

  defp unit(tag, creature, at, flags),
    do: [
      {:spawn, creature, at, %{tag: tag, only_for: elem(elem(tag, 1), 0), credit: false}},
      {:set_flags, {:spawned, tag}, flags}
    ]

  defp clear(ctx, player) do
    {used, nests} = Map.pop(nests(ctx), player, [])

    {for(
       nest <- used,
       key = {player, nest},
       action <-
         [{:despawn, {:spawned, {:egg, key}}}, {:despawn, {:spawned, {:baby, key}}}] ++
           for(step <- [:hatch, :shell, :leave], do: {:cancel_timer, {step, key}}),
       do: action
     ), nests}
  end

  defp spawned(ctx, key),
    do: Context.spawned(ctx, {:egg, key}) ++ Context.spawned(ctx, {:baby, key})

  # The nests each player has used in this stay.
  defp nests(ctx), do: Context.state(ctx) || %{}
end
