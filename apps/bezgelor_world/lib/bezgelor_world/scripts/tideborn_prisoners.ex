defmodule BezgelorWorld.Scripts.TidebornPrisoners do
  @moduledoc """
  "Rescue at Tideborn Station" (Quest2 6681, Dominion, Ellevar; #4455): each of the eleven Ikthian Stasis Generators
  (30741) holds the Tideborn Prisoner (31630) who lies 1.7 to 3.5 m from it. As a player on the quest shuts one down, the
  effect the prisoner is created with (`BezgelorData.CreatureVisualEffects`) ends, and the prisoner runs off and is gone.

  Designed (docs/design/designed-values.md, "Research Station Tideborn"): the run is that of a thawed animal
  (`BezgelorWorld.Zone.Thaw`), away from the player over the ground. The prisoner is back after the respawn time of its
  spawn, as the generator is for the player who used it. One without a way to run goes at once.
  """
  use BezgelorWorld.Script, map: 22

  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Zone.Thaw

  @world 22
  @quest 6681
  # QuestState Accepted and Achieved: the last of the six does the step.
  @on_quest [1, 2]
  @generator 30_741
  @prisoner 31_630
  @reach 5.0

  # The state: the prisoners on their way.
  @impl true
  def on_load(_ctx), do: {[], MapSet.new()}

  @impl true
  def on_activate(
        %{guid: player},
        %{creature_id: @generator, position: {_, _, _} = at},
        kind,
        ctx
      )
      when kind in [:activate, :plain] do
    with true <- Context.quest_state(ctx, player, @quest) in @on_quest,
         %{} = prisoner <- held_by(ctx, at),
         %{position: from} <- Context.player(ctx, player) do
      {[{:creation_effects_end, prisoner.guid} | runs_off(prisoner, from)],
       MapSet.put(Context.state(ctx), prisoner.guid)}
    else
      _ -> :ok
    end
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  @impl true
  def on_timer({:gone, prisoner}, _data, ctx),
    do: {[{:leave, prisoner}], MapSet.delete(Context.state(ctx), prisoner)}

  def on_timer(_name, _data, _ctx), do: :ok

  defp held_by(ctx, generator_at) do
    ctx
    |> Context.creatures_in_range(generator_at, @reach)
    |> Enum.filter(&(&1.creature_id == @prisoner and &1.alive?))
    |> Enum.reject(&MapSet.member?(Context.state(ctx), &1.guid))
    |> Enum.min_by(&Context.distance(&1.position, generator_at), fn -> nil end)
  end

  defp runs_off(%{guid: prisoner, position: at}, from) do
    case Thaw.way(@world, at, from) do
      [_ | _] = way ->
        [
          {:set_flags, prisoner, %{passive: true}},
          {:move_to, prisoner, List.last(way), Thaw.speed()},
          {:timer, {:gone, prisoner}, Thaw.duration_ms(way)}
        ]

      _ ->
        [{:timer, {:gone, prisoner}, 100}]
    end
  end
end
