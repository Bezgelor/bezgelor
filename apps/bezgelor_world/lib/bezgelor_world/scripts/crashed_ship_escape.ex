defmodule BezgelorWorld.Scripts.CrashedShipEscape do
  @moduledoc """
  The last steps of "Blaze of Glory" aboard the crashed ships of Western Grimvault (world 1061): Exile 8099 on the
  Widowmaker, Dominion 7685 on the Fist of Azrion.

    * With the self-destruct system set, the player makes for the exit console (the second step).
      The doors are sealed: coming up to the console does the step, and the quest giver's calls about the doors and the
      empty pod follow by themselves (CommunicatorMessages 5015 and 5016, 4167 and 4168).
    * Getting into the Vacant Cryo Pod does the last step. The player is set down outside, beside the wreck, and sees
      the ship blow up from there (`BezgelorWorld.Cinematic.CrashedShipEscape`).

  Two recordings of the live game show the step done some 10 m from the pod, before the player touches the console
  (iut8KFnDgkQ at 12:49, Bfzosh-Ny0w at 11:13). Designed: the reach (15 m), and the landing on the client's points
  44886 and 34146 beside the pod's place.

  The scene can start once the server has the player in Cryomere, or `@grace_ms` after the pod was used.
  """
  # Its own objectives: by the general rule for a step done by going somewhere (type 22) the marker, which is the
  # ship's entrance, would do it outside.
  use BezgelorWorld.Script, map: 1061, objectives: [14_346, 14_629]

  alias BezgelorWorld.Cinematic.CrashedShipEscape.{FistOfAzrion, Widowmaker}
  alias BezgelorWorld.Script.Context

  @accepted 1
  @achieved 2

  # Cryomere, the zone round the wrecks.
  @outside 2751
  @grace_ms 8_000

  @ships %{
    8099 => %{escape: 14_629, landing: 44_886, scene: Widowmaker},
    7685 => %{escape: 14_346, landing: 34_146, scene: FistOfAzrion}
  }
  @quests Map.keys(@ships)
  # Those who wait at the exit, {creatures, place}: with the system set they are in their own pods, closed beside the door.
  @people %{7685 => {[38_380, 39_804], {1532.0, -1530.3, -4271.7}}}
  # "Big Fire", on the growth at the platform's edge while the self-destruct runs, for that player: seen by the Dominion's
  # exit (Bfzosh-Ny0w at 11:12), its place read from that picture; the Exiles' own row in the same place of their ship.
  @fires %{7685 => {42_017, {1520.0, -1530.3, -4285.0}}, 8099 => {50_869, {2020.0, -1530.3, -4285.0}}}

  @impl true
  def on_signal(:at_exit, {guid, quest}, ctx) when quest in @quests do
    with @accepted <- Context.quest_state(ctx, guid, quest),
         [set, escaped | _] when set >= 1 and escaped == 0 <-
           Context.quest_objectives(ctx, guid, quest) do
      [{:advance_objective, guid, @ships[quest].escape, 1}]
    else
      _ -> :ok
    end
  end

  def on_signal(_name, _data, _ctx), do: :ok

  @impl true
  def on_quest_state_change(%{guid: guid}, quest, @achieved, @accepted, ctx)
      when quest in @quests do
    {[
       # (Mounted, the player would leave the world for the move, and the scene with them.)
       {:dismount, guid},
       {:despawn, {:spawned, {:fire, guid}}},
       {:teleport, guid, {:world_location, @ships[quest].landing}},
       {:timer, {:outside, guid}, @grace_ms, guid}
     ], Map.put(leaving(ctx), guid, quest)}
  end

  # Dropped or handed in: they are there again.
  def on_quest_state_change(%{guid: guid}, quest, new, _old, ctx)
      when quest in @quests and new not in [@accepted, @achieved],
      do: [{:despawn, {:spawned, {:fire, guid}}}, {:show_to, guid, people(ctx, quest)}]

  def on_quest_state_change(_player, _quest, _new, _old, _ctx), do: :ok

  @impl true
  def on_objective_update(%{guid: guid}, quest, 0, done, ctx) when quest in @quests and done > 0,
    do: burning(guid, quest, ctx)

  def on_objective_update(_player, _quest, _index, _done, _ctx), do: :ok

  # Back in the world with the system set.
  @impl true
  def on_add_to_map(%{type: :player, guid: guid}, ctx) do
    Enum.flat_map(@quests, fn quest ->
      if Context.quest_state(ctx, guid, quest) == @accepted and
           match?([set | _] when set > 0, Context.quest_objectives(ctx, guid, quest)),
         do: burning(guid, quest, ctx),
         else: []
    end)
  end

  def on_add_to_map(_entity, _ctx), do: :ok

  @impl true
  def on_enter_zone(%{guid: guid}, @outside, ctx), do: play(guid, ctx)
  def on_enter_zone(_player, _zone, _ctx), do: :ok

  @impl true
  def on_timer({:outside, guid}, guid, ctx), do: play(guid, ctx)
  def on_timer(_name, _data, _ctx), do: :ok

  @impl true
  def on_remove_from_map(%{guid: guid}, ctx) do
    {[{:cancel_timer, {:outside, guid}}, {:despawn, {:spawned, {:fire, guid}}}], Map.delete(leaving(ctx), guid)}
  end

  defp play(guid, ctx) do
    case Map.pop(leaving(ctx), guid) do
      {nil, _} ->
        :ok

      {quest, rest} ->
        {[{:cancel_timer, {:outside, guid}}, {:cinematic, guid, @ships[quest].scene}], rest}
    end
  end

  defp burning(guid, quest, ctx) do
    {fire, at} = @fires[quest]

    [
      {:hide_from, guid, people(ctx, quest)},
      {:despawn, {:spawned, {:fire, guid}}},
      {:spawn, fire, at, %{tag: {:fire, guid}, only_for: guid, keep_height: true}}
    ]
  end

  defp people(ctx, quest) do
    case @people[quest] do
      {creatures, at} -> for u <- Context.creatures_in_range(ctx, at, 5.0), u.creature_id in creatures, do: u.guid
      nil -> []
    end
  end

  defp leaving(ctx), do: Context.state(ctx) || %{}

  defmodule ExitConsole do
    @moduledoc """
    A player comes up to a ship's exit console (Creature2 46792 the Widowmaker's, 38467 the Fist of Azrion's): told to the
    map script. How near is designed.
    """
    use BezgelorWorld.Script, creature: [46_792, 38_467], range: 15.0

    alias BezgelorWorld.Script.Context

    @quests %{46_792 => 8099, 38_467 => 7685}

    @impl true
    def on_enter_range(%{type: :player, guid: guid}, ctx),
      do: [{:signal, :map, :at_exit, {guid, @quests[Context.owner(ctx).creature_id]}}]

    def on_enter_range(_entity, _ctx), do: :ok
  end
end
