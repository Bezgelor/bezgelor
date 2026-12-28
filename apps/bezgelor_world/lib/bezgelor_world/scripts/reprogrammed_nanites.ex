defmodule BezgelorWorld.Scripts.ReprogrammedNanites do
  @moduledoc """
  The Reprogrammed Nanites of "Nanite Negation" (Quest2 5395, Whitevale; GitHub #3726): what Spell4 29724 does to the
  Truthbound Convert it is cast at.

  A recording of the live game (https://www.youtube.com/watch?v=cnv2cPwj3ow&t=231): as the 3 s cast ends the
  neutral convert turns on the player, and the other converts of its group within half a second, before the player has hit
  one (3:57 and 5:04). They shout as a fight starts (Creature2ActionText, which the client says by itself). It has its whole health, stays in view and dies as any other. The use alone counts: a convert
  of the same group that was killed without the nanites did not (`BezgelorWorld.Quest.ObjectiveRules`).

  The spell's own rows on its target are a RavelSignal and a ThreatModification.
  """
  use BezgelorWorld.Script, spell: 29_724

  alias BezgelorWorld.Script.Context

  # TargetGroup 2373.
  @converts [22_456, 23_656, 23_657]

  # The 51 captured converts stand in 17 groups of three: the longest group is 16.2 m from end to end, and no convert is
  # closer than 27.2 m to one of another group. (The convert has run up to 3 m when its group is looked for.)
  @group_m 22.0
  # The others turned red 0.25 to 0.5 s after the first.
  @joins_ms 300

  @impl true
  def on_cast(player, _spell4_id, targets, ctx) do
    case Enum.find(targets, &convert?(ctx, &1)) do
      nil -> :ok
      unit -> [{:use_unit, player, unit}, {:engage, unit, player}, {:timer, {:join, unit}, @joins_ms, player}]
    end
  end

  # (those who fight already are left as they are, and nobody attacks a player who is dead or gone)
  @impl true
  def on_timer({:join, unit}, player, ctx) do
    case Context.creature(ctx, unit) do
      %{position: position} -> [{:engage, group(ctx, position), [player]}]
      _ -> :ok
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok

  @doc "How far from the convert the others of its group are looked for, in metres."
  @spec group_range() :: float()
  def group_range, do: @group_m

  defp group(ctx, position) do
    for %{creature_id: id, alive?: true, guid: guid} <- Context.creatures_in_range(ctx, position, @group_m),
        id in @converts,
        do: guid
  end

  defp convert?(ctx, unit) do
    case Context.creature(ctx, unit) do
      %{creature_id: id, alive?: true} -> id in @converts
      _ -> false
    end
  end
end
