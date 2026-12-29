defmodule BezgelorWorld.Scripts.ReleaseTheHounds do
  @moduledoc """
  "Release the Hounds" (Quest2 4948, Algoroc; GitHub #1323): what opening a Deadstar Dagun Cage does, as a recording of
  the retail quest shows it ([Menelamdir, WildStar Part 6, 2018](https://www.youtube.com/watch?v=T9pAQAlpZ3Q&t=240);
  docs/design/designed-values.md, Quests). The use itself and its credit are the general rules'.

    * **The cage** (Creature2 18899, 15 captured) swings its flap up and stays open: StandState State0, then State1,
      between which its model plays the swing. The player is no longer offered it (ServerUnitInUse): the recording's
      open cage has no highlight and no prompt. All of it is sent to the player alone, so it is shut, with its dagun
      in it, for everybody else.
    * **The text** 312164, "The captured dagun seems to look at you with gratitude ...", in the story panel for 5 s.
    * **The dagun** (17500, captured inside each cage) goes from the player's view, and the quest's follower, 34942
      "Q4948 Follower - Captured Dagun", comes out to them, goes along and attacks what fights them
      (`BezgelorWorld.Zone.Pets.companion/4`), until the quest is handed in or dropped, it falls, or the player dies or
      leaves the zone. The recording has one along at a time: the dagun of a cage opened while another is there runs
      past and is gone in 2 s.

  A cage shuts again for the player, with its dagun back, after its spawn's placeholder respawn time (300 s), when the
  use of it counts again; dropping the quest shuts the player's cages at once. A player who leaves the view of a cage
  they opened finds it shut, empty and not usable until then: the cage is an object of the map too (its spawn's
  `active_prop_id`), which the client draws while it has no unit for it.
  """
  use BezgelorWorld.Script, map: [51]

  alias BezgelorProtocol.Packets.World.{
    ServerEntityStandState,
    ServerStoryPanelCustomShow,
    ServerUnitInUse
  }

  alias BezgelorWorld.Script.Context

  @quest 4948
  # QuestState: accepted, and achieved (the last cage's use is counted before this hears of it).
  @on_quest [1, 2]
  @cage 18_899
  @caged 17_500
  @follower 34_942
  @gratitude 312_164
  @panel_ms 5_000

  # The cages' respawn time, the spawn importer's placeholder.
  @open_ms 300_000

  # The dagun captured in a cage stands within 1.3 m of the cage's own position.
  @inside 3.0
  # A dagun that runs off: past the player and on, for 2 s (recording 5:27.0 to 5:29).
  @run_off_ms 2_000
  @run_off_past 7.0
  @run_speed 6.0

  # `open`: the cages each player opened, `%{{player, cage} => the dagun inside, or nil}`.
  @impl true
  def on_load(_ctx), do: {[], %{open: %{}}}

  @impl true
  def on_activate(%{guid: player}, %{creature_id: @cage, guid: cage} = unit, kind, ctx)
      when kind in [:activate, :plain] do
    s = state(ctx)

    if Context.quest_state(ctx, player, @quest) in @on_quest and
         not is_map_key(s.open, {player, cage}) do
      dagun = dagun_in(ctx, unit)

      actions =
        stand(player, cage, true) ++
          [
            {:keep_used, player, cage},
            {:packet, player,
             ServerStoryPanelCustomShow.new(:default, @gratitude, duration_ms: @panel_ms)},
            {:timer, {:shut, player, cage}, @open_ms}
          ] ++ release(ctx, player, dagun)

      {actions, put_in(s.open[{player, cage}], dagun && dagun.guid)}
    else
      :ok
    end
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  @impl true
  def on_timer({:shut, player, cage}, _data, ctx), do: shut(state(ctx), [{player, cage}])

  def on_timer({:ran_off, tag}, _data, _ctx), do: [{:despawn, {:spawned, tag}}]
  def on_timer(_name, _data, _ctx), do: :ok

  # Handed in, or dropped (nil): the dagun goes. Dropped, the cages are the player's to open again too.
  @impl true
  def on_quest_state_change(%{guid: player}, @quest, new, _old, ctx) when new not in @on_quest do
    {actions, s} =
      if new == nil, do: shut(state(ctx), cages_of(ctx, player)), else: {[], state(ctx)}

    {[{:dismiss_companion, player, @follower} | actions], s}
  end

  def on_quest_state_change(_player, _quest, _new, _old, _ctx), do: :ok

  # A player back in the zone within the time of a cage they opened: their quest still counts it as used, so the
  # cage and its dagun stay out of their view until it shuts. Quest gone meanwhile: the cages are theirs again.
  @impl true
  def on_add_to_map(%{type: :player, guid: player}, ctx) do
    cages = cages_of(ctx, player)

    if Context.quest_state(ctx, player, @quest) in @on_quest do
      for {_player, cage} = key <- cages,
          unit <- [cage, state(ctx).open[key]],
          unit != nil,
          do: {:hide_from, player, unit}
    else
      {for({p, cage} <- cages, do: {:cancel_timer, {:shut, p, cage}}),
       %{open: Map.drop(state(ctx).open, cages)}}
    end
  end

  def on_add_to_map(_entity, _ctx), do: :ok

  # -- helpers -------------------------------------------------------------------------------------

  defp cages_of(ctx, player),
    do: for({{^player, _cage} = key, _dagun} <- state(ctx).open, do: key)

  defp shut(s, cages) do
    actions =
      for {player, cage} = key <- cages, is_map_key(s.open, key) do
        dagun = s.open[key]

        stand(player, cage, false) ++
          [{:cancel_timer, {:shut, player, cage}}, {:show_to, player, cage}] ++
          if(dagun, do: [{:show_to, player, dagun}], else: [])
      end

    {List.flatten(actions), %{s | open: Map.drop(s.open, cages)}}
  end

  # The cage open or shut to the player, and theirs to use or not. The client plays the flap's swing only between
  # State0 and State1 (0x14046e720), and the cage is spawned in Stand, so State0 goes first.
  defp stand(player, cage, open?) do
    shut = ServerEntityStandState.state0()
    states = if open?, do: [shut, ServerEntityStandState.state1()], else: [shut]

    for(
      s <- states,
      do: {:packet, player, %ServerEntityStandState{unit_id: cage, stand_state: s}}
    ) ++
      [{:packet, player, %ServerUnitInUse{unit_id: cage, in_use: open?}}]
  end

  defp dagun_in(ctx, %{position: at}) do
    ctx
    |> Context.creatures_in_range(at, @inside)
    |> Enum.find(&(&1.creature_id == @caged))
  end

  defp release(_ctx, _player, nil), do: []

  defp release(ctx, player, dagun) do
    out =
      if Context.companion?(ctx, player, @follower),
        do: run_off(ctx, player, dagun),
        else: go_along(player, dagun)

    [{:hide_from, player, dagun.guid} | out]
  end

  defp go_along(player, dagun), do: [{:companion, player, @follower, dagun.position}]

  defp run_off(ctx, player, dagun) do
    tag = {:ran_off, player, dagun.guid}
    %{position: to} = Context.player(ctx, player)

    [
      {:spawn, @follower, dagun.position, only_for: player, tag: tag},
      {:move_to, {:spawned, tag}, past(dagun.position, to), @run_speed},
      {:timer, {:ran_off, tag}, @run_off_ms}
    ]
  end

  # The point `@run_off_past` beyond `to`, on the line from `from`.
  defp past({fx, _, fz} = from, {x, y, z} = to) do
    k = @run_off_past / max(Context.distance(from, to), 1.0)
    {x + (x - fx) * k, y, z + (z - fz) * k}
  end
end
