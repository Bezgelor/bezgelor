defmodule BezgelorWorld.Scripts.OsunHurdles do
  @moduledoc """
  "Osun Hurdles" (quest 6726, Auroria, the Kel Voreth Front; GitHub #1375): the player lashes Draken spears to six of the
  Field Barricades (Creature2 30861). The spears are a unit of their own, 30862 "Draken Spear Wall" (its model is the client's
  `PRP_Drakken_Spike_Barier_000`), which nothing placed: a used barricade vanished and came back bare.

  Designed (docs/design/designed-values.md, "The spears of Osun Hurdles"): the spear wall stands on the barricade's own
  spot, turned as it is, from the use on. It is its player's alone, and goes with the hand-in, with a dropped quest and with
  a player who leaves the zone. One who comes back finds it on each barricade whose use is still on record. The
  barricade stays under it (`BezgelorWorld.Zone.PlayerQuests.kept_when_used?/1`).
  """
  use BezgelorWorld.Script, map: 22

  alias BezgelorWorld.Script.Context

  @quest 6726
  @barricade 30_861
  @spears 30_862
  # Entity type Simple, as the barricades themselves are.
  @simple 10
  # Accepted and achieved.
  @held [1, 2]

  @doc "The spear wall's Creature2 id."
  def spears, do: @spears

  @impl true
  def on_activate(%{guid: guid}, %{creature_id: @barricade} = barricade, :activate, ctx),
    do: lash(ctx, guid, barricade)

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  @impl true
  def on_add_to_map(%{type: :player, guid: guid}, ctx) do
    if held?(ctx, guid),
      do: Enum.flat_map(Context.living(ctx, @barricade), &lash(ctx, guid, &1)),
      else: :ok
  end

  def on_add_to_map(_entity, _ctx), do: :ok

  @impl true
  def on_quest_state_change(%{guid: guid}, @quest, new, _old, ctx) when new not in @held,
    do: take_down(ctx, guid)

  def on_quest_state_change(_player, _quest, _new, _old, _ctx), do: :ok

  @impl true
  def on_remove_from_map(%{type: :player, guid: guid}, ctx), do: take_down(ctx, guid)
  def on_remove_from_map(_entity, _ctx), do: :ok

  # (its count runs before the hook, so a use that counted for nothing brings no spears)
  defp lash(ctx, guid, %{guid: unit, position: position, rotation: {yaw, _, _}}) do
    tag = tag(guid, unit)

    if held?(ctx, guid) and Context.quest_unit_counted?(ctx, guid, unit) and
         Context.spawned(ctx, tag) == [],
       do: [
         {:spawn, @spears, position,
          %{tag: tag, only_for: guid, yaw: yaw, entity_type: @simple, keep_height: true}}
       ],
       else: []
  end

  defp take_down(ctx, guid) do
    for %{guid: unit} <- Context.living(ctx, @barricade),
        spears <- Context.spawned(ctx, tag(guid, unit)),
        do: {:despawn, spears}
  end

  defp held?(ctx, guid), do: Context.quest_state(ctx, guid, @quest) in @held

  defp tag(guid, unit), do: {:spears, guid, unit}
end
