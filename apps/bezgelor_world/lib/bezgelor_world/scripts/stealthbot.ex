defmodule BezgelorWorld.Scripts.Stealthbot do
  @moduledoc """
  The Stealthbot of "Bot's Eye View" (Quest2 5393, Whitevale, Dominion; GitHub #1377): the Stealthbot Controller
  (23022) in Camp Virtue puts the player in a bot they steer by remote control (`BezgelorWorld.Quest.RemoteProbes`),
  with ActionBarShortcutSet 189. The RavelSignal rows of its spells are retail's quest script.

    * **Bio-Scan** (29509, "Scan a Truthbound cult member", 5 m, 3 s) counts one of "Use the Stealthbot to bio-scan
      Truthbound Converts" (7985) and marks the unit with "Recently Scanned" (29809) for its 60 s, in which it counts
      no second time. Kills count too, as before.
    * **Stun Gun** (30412, "Stun a Truthbound Sentinel", 30 m, 10 s) is all in its own row: a Stun of 5 s.
    * **Self-Destruct** (29693, "Relinquish command of your Stealthbot"): 5 s later, the delay of the rows of
      "Stealthbot Self-Destruct" (30238), the connection ends and the player is back beside the controller.
    * The cultists leave the bot alone (`Zone.Mounts.aggro_immune?/1`), but a Truthbound Sentinel within the 20 m of
      "Detect Stealthbot" (30339, each second) attacks it, unless it is stunned.

  What the client says and what is ours: docs/design/designed-values.md, "Stealthbot (5393)".
  """
  use BezgelorWorld.Script, spell: [29_499, 29_509, 29_693]

  alias BezgelorWorld.Quest.{QuestLog, Relations, RemoteProbes}
  alias BezgelorWorld.Script.Context

  @quest 5393
  @scan_step 7985
  @connect 29_499
  @bio_scan 29_509
  @self_destruct 29_693
  @destroyed 30_238
  @scanned 29_809
  @sentinel 23_519
  # TargetGroup 2365: the cultists of the scan step.
  @cultists 2365
  # 30339: its range and its pulse.
  @detect_range 20.0
  @watch_ms 1_000
  # The delay of 30238's rows.
  @destruct_ms 5_000

  @impl true
  def on_cast(player, @connect, _hit, _ctx), do: [{:timer, {:watch, player}, @watch_ms}]

  def on_cast(player, @bio_scan, hit, ctx) do
    with ride when is_integer(ride) <- ride(ctx, player),
         true <- Context.quest_state(ctx, player, @quest) == QuestLog.state(:accepted),
         unit when is_integer(unit) <- Enum.find(hit, &scannable?(ctx, &1)) do
      [{:advance_objective, player, @scan_step, 1}, {:apply_aura, unit, @scanned}]
    else
      _ -> :ok
    end
  end

  def on_cast(player, @self_destruct, _hit, ctx) do
    case ride(ctx, player) do
      nil -> :ok
      ride -> [{:visual, player, @destroyed}, {:timer, {:destruct, player}, @destruct_ms, ride}]
    end
  end

  @impl true
  def on_timer({:watch, player}, _data, ctx) do
    with ride when is_integer(ride) <- ride(ctx, player),
         %{position: at, alive?: true} <- Context.player(ctx, player) do
      Enum.map(watchers(ctx, at), &{:engage, &1, player}) ++ [{:timer, {:watch, player}, @watch_ms}]
    else
      _ -> :ok
    end
  end

  # Of the bot it was pressed in: a pilot who has left it since, or has another one, stays.
  def on_timer({:destruct, player}, ride, ctx),
    do: if(ride(ctx, player) == ride, do: [{:dismount, player}], else: :ok)

  defp ride(ctx, player), do: Context.mount_guid(ctx, player, RemoteProbes.for_quest(@quest))

  defp watchers(ctx, at) do
    for %{creature_id: @sentinel, alive?: true, guid: guid} <- Context.creatures_in_range(ctx, at, @detect_range),
        Context.held(ctx, guid) != :incapacitated,
        do: guid
  end

  defp scannable?(ctx, unit) do
    case Context.creature(ctx, unit) do
      %{alive?: true, creature_id: id} -> @cultists in Relations.target_groups(id) and Context.stacks(ctx, unit, @scanned) == 0
      _ -> false
    end
  end
end
