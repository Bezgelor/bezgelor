defmodule BezgelorWorld.Scripts.RavagerDrum do
  @moduledoc """
  "Defeating the Ravager" (4732, Whimflower Grove in Galeras, GitHub #1376): the Vishal Thun Ritual Drum calls the
  Ravager.

  The quest says "You must now sound the Vishal Thun ritual drum to summon the Ravager and defeat it!", and its one step
  (6537) "Beat the Vishal Thun Ritual Drum to summon and kill the Ravager near Whimflower Grove". The drum (17341,
  captured) is used with 63703 "Q4732 - Dream Beat - CSI", a minigame of the client; nothing in the tables says what it
  brings. The Ravager (17355) stood at the step's marker for everybody (`designed_spawns.json`), called or not.

  Designed (docs/design/designed-values.md, Quests): a player on the step who beats the drum brings the Ravager to the
  step's marker, 3 m from the drum, and it attacks them. There is one at a time: while it lives, another player on the
  step can join in, and the drum sets an idle one on whoever beats it. As soon as it is dead the drum calls the next one.
  It goes when it is out of combat and no player on the step is within 60 m, so a lost fight can be begun again.
  """
  use BezgelorWorld.Script, map: 51

  alias BezgelorWorld.Script.Context

  @quest 4732
  @step 6537
  @drum 17_341
  @ravager 17_355
  # WorldLocation2 12811, the marker of objective 6537.
  @place {6080.103, -898.4005, -2237.839}
  @leave_radius 60.0
  @check_ms 5_000

  @doc "The unit that calls `creature_id`, or nil: it stands nowhere until somebody on the step uses that unit."
  @spec caller(non_neg_integer()) :: non_neg_integer() | nil
  def caller(@ravager), do: @drum
  def caller(_creature_id), do: nil

  @doc "What step `objective_id` counts that stands nowhere until it is called: the lists of a step's units name placed ones only."
  @spec called_for(non_neg_integer()) :: [non_neg_integer()]
  def called_for(@step), do: [@ravager]
  def called_for(_objective_id), do: []

  @impl true
  def on_activate(%{guid: player}, %{creature_id: @drum}, kind, ctx)
      when kind in [:activate, :plain] do
    cond do
      not on_step?(ctx, player) ->
        :ok

      ravager(ctx) != nil ->
        [{:engage, {:alive, {:spawned, :ravager}}, player}]

      true ->
        [
          {:spawn, @ravager, @place, %{tag: :ravager}},
          {:engage, {:alive, {:spawned, :ravager}}, player},
          {:timer, :check, @check_ms}
        ]
    end
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  @impl true
  def on_timer(:check, _data, ctx) do
    case ravager(ctx) do
      nil ->
        :ok

      %{in_combat?: fighting?} ->
        if fighting? or wanted?(ctx),
          do: [{:timer, :check, @check_ms}],
          else: [{:despawn, {:alive, {:spawned, :ravager}}}]
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok

  defp ravager(ctx) do
    ctx
    |> Context.spawned(:ravager)
    |> Enum.map(&Context.creature(ctx, &1))
    |> Enum.find(&match?(%{alive?: true}, &1))
  end

  defp wanted?(ctx) do
    ctx
    |> Context.players_in_range(@place, @leave_radius)
    |> Enum.any?(&on_step?(ctx, &1.guid))
  end

  defp on_step?(ctx, player) do
    Context.quest_state(ctx, player, @quest) == 1 and
      Context.quest_objectives(ctx, player, @quest) == [0]
  end
end
