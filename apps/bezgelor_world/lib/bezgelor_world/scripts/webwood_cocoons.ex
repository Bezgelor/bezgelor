defmodule BezgelorWorld.Scripts.WebwoodCocoons do
  @moduledoc """
  "Out For Lunch" (Quest2 6887, Dominion, Ellevar; #4450): "Rescue Radiant Soldiers from Webwood Cocoons". The step's
  text (289109) names both units: a Webwood Cocoon (32512) that a player on the quest destroys sets a Radiant Soldier
  (32771) free, who stands a moment and runs off.

  Designed (docs/design/designed-values.md, "Out For Lunch"): the times, and the run, which is that of a thawed animal
  (`BezgelorWorld.Zone.Thaw`), away from the player over the ground. A soldier without a way to run goes where they stand.
  """
  use BezgelorWorld.Script, map: 22

  alias BezgelorData.Terrain
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Zone.Thaw

  @world 22
  @quest 6887
  # QuestState Accepted and Achieved: the last of the six does the step.
  @on_quest [1, 2]
  @cocoon 32_512
  @soldier 32_771
  @comes_ms 500
  @stands_ms 2_000
  # How far over or under the ground a cocoon's place still names the ground under it (m).
  @near_ground 5.0

  @impl true
  def on_unit_death(%{type: :creature, creature_id: @cocoon, guid: cocoon}, killer, ctx)
      when is_integer(killer) do
    if Context.quest_state(ctx, killer, @quest) in @on_quest,
      do: [{:timer, {:comes, cocoon}, @comes_ms, killer}],
      else: :ok
  end

  def on_unit_death(_unit, _killer, _ctx), do: :ok

  @impl true
  def on_timer({:comes, cocoon}, player, ctx) do
    case Enum.find(Context.bodies(ctx, @cocoon), &(&1.guid == cocoon)) do
      %{position: at} ->
        who = {:soldier, cocoon}

        [
          {:spawn, @soldier, ground(at), tag: who, yaw: 0.0},
          {:set_flags, {:spawned, who}, %{passive: true, never_fights: true, invulnerable: true}},
          {:timer, {:runs, who}, @stands_ms, player}
        ]

      nil ->
        :ok
    end
  end

  def on_timer({:runs, who}, player, ctx) do
    with [soldier | _] <- Context.spawned(ctx, who),
         %{position: at} <- Context.creature(ctx, soldier),
         %{position: from} <- Context.player(ctx, player),
         [_ | _] = way <- Thaw.way(@world, at, from) do
      [
        {:move_to, soldier, List.last(way), Thaw.speed()},
        {:timer, {:gone, who}, Thaw.duration_ms(way)}
      ]
    else
      _ -> [{:despawn, {:spawned, who}}]
    end
  end

  def on_timer({:gone, who}, _data, _ctx), do: [{:despawn, {:spawned, who}}]
  def on_timer(_name, _data, _ctx), do: :ok

  defp ground({x, y, z}) do
    case Terrain.height_at(@world, x, z) do
      h when is_number(h) and abs(h - y) <= @near_ground -> {x, h, z}
      _ -> {x, y, z}
    end
  end
end
