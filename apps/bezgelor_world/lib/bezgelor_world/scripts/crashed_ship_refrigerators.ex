defmodule BezgelorWorld.Scripts.CrashedShipRefrigerators do
  @moduledoc """
  "Refrigerator Raiders" (Exile 8848, Dominion 8025) in the sick bays of the crashed ships: a Corrupted Fridgelet (51027,
  "Q8025") comes out of a Medical Refrigerator that is opened, and attacks.

  No recording shows it. Jabbithole's users saw most Fridgelets just in front of one of the ships' refrigerators, and no
  other step or place has a use for them: derived. That an opening brings one, how soon, and that one nobody fights goes
  after a minute, is designed
  (docs/design/designed-values.md, "Aboard the crashed ships"). One at a time for a refrigerator.
  """
  use BezgelorWorld.Script, map: 1061

  alias BezgelorWorld.Script.Context

  @accepted 1
  @fridgelet 51_027
  @refrigerators %{51_176 => 8848, 50_989 => 8025}
  @out_ms 1_000
  @again_ms 60_000
  @stays_ms 60_000
  @ahead 2.0

  @doc "The Fridgelet's Creature2 id."
  def fridgelet, do: @fridgelet

  @impl true
  def on_activate(%{guid: guid}, %{creature_id: id} = unit, kind, ctx)
      when is_map_key(@refrigerators, id) and kind in [:activate, :plain] do
    opened = opened(ctx)

    if Context.quest_state(ctx, guid, @refrigerators[id]) == @accepted and
         not MapSet.member?(opened, unit.guid) and not one_out?(ctx, unit.guid) do
      {[
         {:timer, {:out, unit.guid}, @out_ms, {guid, ahead(unit), yaw(unit)}},
         {:timer, {:again, unit.guid}, @again_ms, nil}
       ], MapSet.put(opened, unit.guid)}
    else
      :ok
    end
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  @impl true
  def on_timer({:out, unit}, {player, at, yaw}, _ctx) do
    tag = {:fridgelet, unit}

    [
      {:spawn, @fridgelet, at, %{tag: tag, yaw: yaw}},
      {:engage, {:spawned, tag}, player},
      {:timer, {:idle, unit}, @stays_ms, tag}
    ]
  end

  # (Left standing it would keep the refrigerator shut for everybody.)
  def on_timer({:idle, _unit} = name, tag, ctx) do
    living = for guid <- Context.spawned(ctx, tag), %{alive?: true} = one <- [Context.creature(ctx, guid)], do: one

    cond do
      living == [] -> :ok
      Enum.any?(living, & &1.in_combat?) -> [{:timer, name, @stays_ms, tag}]
      true -> for one <- living, do: {:despawn, one.guid}
    end
  end

  def on_timer({:again, unit}, _data, ctx), do: {[], MapSet.delete(opened(ctx), unit)}
  def on_timer(_name, _data, _ctx), do: :ok

  defp one_out?(ctx, refrigerator) do
    Enum.any?(Context.spawned(ctx, {:fridgelet, refrigerator}), &match?(%{alive?: true}, Context.creature(ctx, &1)))
  end

  defp opened(ctx), do: Context.state(ctx) || MapSet.new()

  defp ahead(%{position: {x, y, z}} = unit) do
    yaw = yaw(unit)
    {x - :math.sin(yaw) * @ahead, y, z - :math.cos(yaw) * @ahead}
  end

  defp yaw(%{rotation: {yaw, _, _}}), do: yaw
  defp yaw(%{rotation: [yaw | _]}), do: yaw
  defp yaw(_), do: 0.0
end
