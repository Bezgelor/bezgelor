defmodule BezgelorWorld.Scripts.EmberwoodExtinguisher do
  @moduledoc """
  What the Fire Extinguisher of "SWAT: Emberwood Extinguisher" (path mission 1711, Celestion; GitHub #4909) does to the
  burning plants it douses.

  The extinguisher (Spell4 34673) casts 34716 at each plant in its cone. Its rows take a fire off the plant and send a
  RavelSignal to retail's script. Two spells tagged with the mission are cast by no row: 85541 "Calmed Ashthorn" and 85548
  "Calmed Tangleroot". Each gives the plant its unburnt look, the name Calmed Ashthorn or Calmed Tangleroot and a friendly
  faction, and takes it away after 4 s. So the plant casts the one of its kind on itself as it is doused, once.

  A plant that fights the one who douses it lets go of them first and is calmed when it is back at its place. One that
  somebody else fights stays as it is: it counts, and the kill is left to them.

  That the signal does this is derived from those rows. A recording of the beta (https://www.youtube.com/watch?v=xxmGd8y-ACY)
  shows the count and no change of the plant. Who counts is `BezgelorWorld.Path.SwatTools`. Chosen values:
  docs/design/designed-values.md, "The doused plants of Emberwood".
  """
  use BezgelorWorld.Script, spell: 34_716

  alias BezgelorWorld.Script.Context

  # Frenzied Ashthorn and Scorched Ashthorn; Scorched Tangleroot (TargetGroup 3562)
  @calmed %{30_416 => 85_541, 30_417 => 85_541, 30_437 => 85_548}
  # The DespawnUnit row's delay
  @gone_ms 4_000
  # How often a plant on its way home is looked at, and for how long at most
  @look_ms 250
  @looks 60

  @impl true
  def on_load(_ctx), do: {[], %{}}

  @impl true
  def on_cast(player, _spell4_id, targets, ctx) do
    doused =
      for unit <- Enum.uniq(targets),
          not is_map_key(running(ctx), unit),
          %{creature_id: id, alive?: true} <- [Context.creature(ctx, unit)],
          is_map_key(@calmed, id),
          Enum.all?(Context.threat(ctx, unit), fn {who, _} -> who == player end),
          do: unit

    {Enum.flat_map(doused, &douse(ctx, &1, @looks)),
     Enum.reduce(doused, running(ctx), &Map.put(&2, &1, true))}
  end

  @impl true
  def on_timer({:home, unit}, looks, ctx) do
    case Context.creature(ctx, unit) do
      %{alive?: true} when looks > 0 -> {douse(ctx, unit, looks), running(ctx)}
      _ -> {[], Map.delete(running(ctx), unit)}
    end
  end

  def on_timer({:gone, unit}, _data, ctx), do: {[{:leave, unit}], Map.delete(running(ctx), unit)}

  def on_timer(_name, _data, _ctx), do: :ok

  # (an evading unit takes no aura, and the start of its way home takes off those it has)
  defp douse(ctx, unit, looks) do
    case Context.creature(ctx, unit) do
      %{in_combat?: true} -> [{:evade, unit}, {:timer, {:home, unit}, @look_ms, looks - 1}]
      %{ai_state: :evade} -> [{:timer, {:home, unit}, @look_ms, looks - 1}]
      %{creature_id: id} -> [{:apply_aura, unit, @calmed[id]}, {:timer, {:gone, unit}, @gone_ms}]
    end
  end

  defp running(ctx), do: Context.state(ctx) || %{}
end
