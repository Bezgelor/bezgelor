defmodule BezgelorWorld.Scripts.PsiDrones do
  @moduledoc """
  "Rocket Surgery" (Quest2 9062 Dominion, 9121 Exile; GitHub #1256): the drone that drops psi-positories into the Globellum
  Spawns (`BezgelorWorld.Quest.PsiDrones`), as a recording of the Exiles' quest shows it.

    * Using the Drone Remote Controller has a drone of the player's own come up over the edge of the deck.
    * Getting into it sends it up with its pilot (Drone Glide 55659, `BezgelorWorld.Zone.Mounts.flies?/1`), and the Freebot it
      is made of explains the controls.
    * A drone that touches rock is pushed down and cannot rise. One that has come too low is lost, with the client's own
      words for it.
    * The drone goes up with its Self-Destruct, or with the quest when that is given up, and its pilot is back at the
      controller. It stays after the hand-in, which is a call the pilot can take in the air.
    * While targets are left, a player without a drone finds a new one at the controller. The client offers the
      controller on the first step only and the drone on the second (Creature2 `questAnimObjectiveIndex` 0 and 1), so
      the drone has to come by itself.

  The bar's spells are `BezgelorWorld.Scripts.PsiDrones.Bar`.
  docs/design/designed-values.md, "Psi-pository drones (9062, 9121)".
  """
  use BezgelorWorld.Script, map: 1061

  alias BezgelorProtocol.Packets.World.ServerStoryPanelCustomShow
  alias BezgelorWorld.Quest.{PsiDrones, QuestLog}
  alias BezgelorWorld.Script.Context

  # The drone fades in this long after the controller's use (recording: 0.8 s).
  @comes_ms 800
  # How often a pilot is looked after: whether they still are one.
  @watch_ms 2_000
  # It is up this long after the boarding, and too low when it is less than this over the place it started from.
  @up_ms 10_000
  @low_m 40.0
  @panel_ms 5_000

  @impl true
  def on_activate(%{guid: player}, %{creature_id: creature, guid: unit}, kind, ctx)
      when kind in [:activate, :plain] do
    cond do
      quest = PsiDrones.quest_of(:controller, creature) ->
        if on_quest?(ctx, player, quest) and not piloting?(ctx, player, quest),
          do: [{:timer, {:drone_comes, player}, @comes_ms, quest}],
          else: :ok

      # The player got into the drone (`Zone.Instance` `ride_parked/3`).
      quest = PsiDrones.quest_of(:vehicle, creature) ->
        if piloting?(ctx, player, quest),
          do: [
            {:despawn, unit},
            {:talking_head, player, PsiDrones.drone(quest).briefing},
            {:timer, {:watch, player}, @watch_ms, {quest, @watch_ms}}
          ],
          else: :ok

      true ->
        :ok
    end
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  @impl true
  def on_timer({:drone_comes, player}, quest, ctx) do
    drone = PsiDrones.drone(quest)

    if waiting?(ctx, player) or piloting?(ctx, player, quest) or not on_quest?(ctx, player, quest),
      do: :ok,
      else: [
        {:spawn, drone.vehicle, drone.hover,
         tag: {:drone, player}, only_for: player, keep_height: true},
        {:set_flags, {:spawned, {:drone, player}},
         %{passive: true, stationary: true, no_loot: true}}
      ]
  end

  # (`up`: how long after the boarding)
  def on_timer({:watch, player}, {quest, up}, ctx) do
    cond do
      not piloting?(ctx, player, quest) ->
        another(ctx, player)

      up >= @up_ms and too_low?(ctx, player, quest) ->
        panel =
          ServerStoryPanelCustomShow.new(:urgent, PsiDrones.drone(quest).too_low, duration_ms: @panel_ms)

        [{:packet, player, panel}, {:dismount, player}, {:timer, {:watch, player}, 1, {quest, 0}}]

      true ->
        [{:timer, {:watch, player}, @watch_ms, {quest, up + @watch_ms}}]
    end
  end

  @impl true
  def on_add_to_map(%{guid: player}, ctx), do: another(ctx, player)

  @impl true
  def on_quest_state_change(%{guid: player}, quest, new, _old, ctx) do
    kept = [QuestLog.state(:achieved), QuestLog.state(:completed)]

    cond do
      quest not in PsiDrones.quests() -> :ok
      new == QuestLog.state(:accepted) -> :ok
      new not in kept and piloting?(ctx, player, quest) -> [{:dismount, player} | sent_away(ctx, player)]
      true -> sent_away(ctx, player)
    end
  end

  @impl true
  def on_remove_from_map(%{guid: player}, ctx), do: sent_away(ctx, player)

  defp too_low?(ctx, player, quest) do
    {_, start, _} = PsiDrones.drone(quest).hover
    match?(%{position: {_, y, _}} when y < start + @low_m, Context.player(ctx, player))
  end

  # A new drone for a player who has launched one and still has targets left.
  defp another(ctx, player) do
    quest =
      Enum.find(PsiDrones.quests(), fn quest ->
        on_quest?(ctx, player, quest) and
          match?([launched | _] when launched > 0, Context.quest_objectives(ctx, player, quest))
      end)

    if quest, do: [{:timer, {:drone_comes, player}, @comes_ms, quest}], else: :ok
  end

  # The drone nobody got into.
  defp sent_away(ctx, player) do
    [
      {:cancel_timer, {:watch, player}},
      {:cancel_timer, {:drone_comes, player}}
      | if(waiting?(ctx, player), do: [{:despawn, {:spawned, {:drone, player}}}], else: [])
    ]
  end

  defp waiting?(ctx, player), do: Context.spawned(ctx, {:drone, player}) != []

  defp on_quest?(ctx, player, quest),
    do: Context.quest_state(ctx, player, quest) == QuestLog.state(:accepted)

  defp piloting?(ctx, player, quest),
    do: Context.mounted(ctx, player) == PsiDrones.drone(quest).vehicle
end

defmodule BezgelorWorld.Scripts.PsiDrones.Bar do
  @moduledoc """
  The bar of the drone (ActionBarShortcutSet 469). **Deploy Psi-Pository** (55368) counts the target it is dropped at some
  seconds after the press, and the Exiles' Freebot has a line for each of the eight. **Self-Destruct** (55703) sets the
  drone on fire, which its Freebot does not like, and its DespawnUnit row takes the drone away 5.6 s later.
  Speed Boost (57291) is its row's: the zone tells the client of the drone's speed. docs/design/designed-values.md, "Psi-pository drones (9062, 9121)".
  """
  use BezgelorWorld.Script, spell: [55_368, 55_703]

  alias BezgelorWorld.Quest.PsiDrones
  alias BezgelorWorld.Script.Context

  @deploy 55_368
  @destruct 55_703
  # Recording: the target goes and counts 2.4 s after the press.
  @lands_ms 2_400
  # Spell4Effects 132922 (DespawnUnit).
  @gone_ms 5_600
  # The line for a pilot who takes their time comes this long after the one before it.
  @waits_ms 5_000

  @impl true
  def on_cast(player, @deploy, hit, ctx) do
    with quest when quest != nil <- piloting(ctx, player),
         unit when unit != nil <- Enum.find(hit, &target?(ctx, &1)) do
      [{:cancel_timer, {:waits, player}}, {:timer, {:lands, player, unit}, @lands_ms, quest}]
    else
      _ -> :ok
    end
  end

  def on_cast(player, @destruct, _hit, ctx) do
    case piloting(ctx, player) do
      nil ->
        :ok

      quest ->
        [
          {:talking_head, player, {:random, PsiDrones.drone(quest).burning}},
          {:timer, {:gone, player}, @gone_ms, Context.mount_guid(ctx, player)}
        ]
    end
  end

  @impl true
  def on_timer({:lands, player, unit}, quest, ctx),
    do: [
      {:use_unit, player, unit},
      # Whether it counted is seen once the use is through.
      {:timer, {:counted, player}, 1, {quest, dropped(ctx, player, quest)}}
    ]

  def on_timer({:counted, player}, {quest, before}, ctx) do
    drone = PsiDrones.drone(quest)
    now = dropped(ctx, player, quest)

    with true <- now > before,
         text when text != nil <- drone.drops[now] do
      waits =
        case drone.waiting do
          {^now, line} -> [{:timer, {:waits, player}, @waits_ms, {quest, now, line}}]
          _ -> []
        end

      [says(player, drone, text) | waits]
    else
      _ -> :ok
    end
  end

  def on_timer({:waits, player}, {quest, count, line}, ctx) do
    if piloting(ctx, player) == quest and dropped(ctx, player, quest) == count,
      do: [says(player, PsiDrones.drone(quest), line)],
      else: :ok
  end

  # (that very drone: its pilot may have left it and be in the next)
  def on_timer({:gone, player}, drone, ctx),
    do: if(Context.mount_guid(ctx, player) == drone, do: [{:dismount, player}], else: :ok)

  defp says(player, drone, text),
    do: {:talking_head, player, {:text, text, drone.freebot, %{background: 1}}}

  defp dropped(ctx, player, quest) do
    case Context.quest_objectives(ctx, player, quest) do
      [_launched, dropped | _] -> dropped
      _ -> 0
    end
  end

  defp target?(ctx, unit),
    do: Map.get(Context.creature(ctx, unit) || %{}, :creature_id) == PsiDrones.target()

  defp piloting(ctx, player), do: PsiDrones.quest_of(:vehicle, Context.mounted(ctx, player))
end
