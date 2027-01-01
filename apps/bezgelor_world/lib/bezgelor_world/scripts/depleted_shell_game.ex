defmodule BezgelorWorld.Scripts.DepletedShellGame do
  @moduledoc """
  "Depleted Shell Game" (Dominion 9634, Exile 9635, the Defile; GitHub #1678): the weapon part in a High-End Weapon Case
  (64877).

  Each of the first four steps asks for a part "from the High-End Weapon Case" in its area. The case's activate spell (74427) has
  an Activate and a SetBusy and names no part, and the parts (64878, 64934 to 64936) stand in no capture, so nobody could
  finish the quest. Jabbithole's users saw each part in the area of its own step alone, so an area's cases hold that
  area's part.

  Designed (docs/design/designed-values.md, "Depleted Shell Game"): the part comes out beside the case, on the side of the
  player who opened it, for that player alone and only while their step still asks for it, and it is gone after 30 s. The
  use of the part counts the step (its type is ActivateEntity), and it is gone then.
  """
  use BezgelorWorld.Script, map: 1061

  alias BezgelorWorld.Script.Context

  @quests [9634, 9635]
  @accepted 1
  @case 64_877
  # {part, the place of its step}, by the steps' order, which both quests share: WorldLocation2 47319, 47320, 47322, 47321.
  @parts [
    {64_878, {3917.1, -952.3, -4640.4}},
    {64_934, {4480.4, -982.5, -4054.4}},
    {64_935, {4762.4, -877.2, -5123.9}},
    {64_936, {5693.3, -867.4, -4195.7}}
  ]
  @part_ids Enum.map(@parts, &elem(&1, 0))

  @part_ms 30_000
  @beside 1.0

  @doc "How long a part nobody takes stays (ms)."
  def part_ms, do: @part_ms

  @doc "The step (from 0) and the part of a case at `position`: those of the nearest step's place."
  def part_at(position) do
    {{part, _place}, step} =
      @parts
      |> Enum.with_index()
      |> Enum.min_by(fn {{_part, place}, _step} -> Context.distance(position, place) end)

    {step, part}
  end

  @impl true
  def on_activate(%{guid: player}, %{creature_id: @case} = opened, :activate, ctx) do
    {step, part} = part_at(opened.position)
    tag = {:part, opened.guid, player}

    if wanted?(ctx, player, step) and Context.spawned(ctx, tag) == [],
      do: bring_out(part, tag, opened, player, ctx),
      else: :ok
  end

  # (Its count runs before this hook and may have ended the step, so the record of the use is asked.)
  def on_activate(%{guid: player}, %{creature_id: part} = unit, :activate, ctx)
      when part in @part_ids do
    if Context.quest_unit_counted?(ctx, player, unit.guid), do: [{:despawn, unit.guid}], else: :ok
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  @impl true
  def on_timer({:part, _case, _player} = tag, _data, _ctx), do: [{:despawn, {:spawned, tag}}]
  def on_timer(_name, _data, _ctx), do: :ok

  defp wanted?(ctx, player, step) do
    Enum.any?(@quests, fn quest ->
      Context.quest_state(ctx, player, quest) == @accepted and
        Enum.at(Context.quest_objectives(ctx, player, quest) || [], step, 0) == 0
    end)
  end

  defp bring_out(part, tag, opened, player, ctx) do
    others = for p <- Context.players(ctx), p.guid != player, do: p.guid
    {yaw, _, _} = opened.rotation
    at = beside(opened.position, Context.player(ctx, player))

    [
      {:spawn, part, at, %{tag: tag, yaw: yaw, keep_height: true}},
      {:timer, tag, @part_ms}
      | for(other <- others, do: {:hide_from, other, {:spawned, tag}})
    ]
  end

  defp beside({x, y, z}, %{position: {px, _, pz}}) do
    {dx, dz} = {px - x, pz - z}
    far = :math.sqrt(dx * dx + dz * dz)
    if far > 0.1, do: {x + dx / far * @beside, y, z + dz / far * @beside}, else: {x, y, z}
  end

  defp beside(position, _player), do: position
end
