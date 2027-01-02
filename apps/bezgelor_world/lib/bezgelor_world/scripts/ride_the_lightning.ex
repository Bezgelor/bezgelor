defmodule BezgelorWorld.Scripts.RideTheLightning do
  @moduledoc """
  The Lightning Holo-Projectors of the Harrowing Heights in Blighthaven (Creature2 60070, one in each side's camp) with the
  Lightning over the Exiles' (53765), and the challenge "Ride the Lightning" (1038: "Become the Lightning and use Thunder Call
  on hologram Lightning Rods", 6, 8 and 12).

  Using a projector (its spell 58645 holds nothing but a signal to the server) starts the challenge, unless it runs
  already, and makes the player the Lightning: Spell4 70548 "Hologram Disguise - Ch1038", whose holder has the bar of
  Thunder Call (ActionBarShortcutSet 492, `BezgelorWorld.Spell.AuraEffects`). The look goes when the challenge ends.
  What Thunder Call does is `BezgelorWorld.Scripts.ThunderCall`'s.

  Designed (docs/design/designed-values.md, "Ride the Lightning"); no recording or page shows it. Logs `[Lightning]`.
  """
  use BezgelorWorld.Script, creature: [53_765, 60_070]

  require Logger

  alias BezgelorWorld.Script.Context

  @challenge 1038
  @lightning 70_548
  @watch_ms 1_000

  @doc "The challenge's id."
  def challenge, do: @challenge

  @doc "The look of the Lightning, a Spell4."
  def lightning, do: @lightning

  @impl true
  def on_activate(%{guid: player}, _unit, :activate, ctx) do
    start =
      if Context.challenge(ctx, player, @challenge) == nil,
        do: [{:challenge, player, :offer, @challenge}],
        else: []

    start ++ [{:timer, {:become, player}, 0}]
  end

  def on_activate(_player, _unit, _kind, _ctx), do: :ok

  @impl true
  def on_timer({:become, player}, _data, ctx) do
    # The challenge has its own say (a cooldown, another of its type): then there is no look, and the game says why.
    if Context.challenge(ctx, player, @challenge) == nil or
         Context.has_aura?(ctx, player, @lightning) do
      :ok
    else
      Logger.debug("[Lightning] #{player} becomes the Lightning")
      [{:apply_aura, player, @lightning}, {:timer, {:watch, player}, @watch_ms}]
    end
  end

  def on_timer({:watch, player}, _data, ctx) do
    cond do
      Context.player(ctx, player) == nil -> :ok
      Context.challenge(ctx, player, @challenge) == nil -> [{:remove_aura, player, @lightning}]
      true -> [{:timer, {:watch, player}, @watch_ms}]
    end
  end

  def on_timer(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.Scripts.ThunderCall do
  @moduledoc """
  Thunder Call (Spell4 58634), the Lightning's ability in "Ride the Lightning" (1038, `BezgelorWorld.Scripts.RideTheLightning`):
  a circle of 5 m round the caster (TelegraphDamage 8658). It strikes a Lightning Rod (59932) in it: that counts one
  and the rod gives off Sparks (59938).

  The spell's own row for that is a proxy, 58643, that uses the unit it hits, and only with no Sparks within 10 m of the caster
  (prerequisite 30011). So a rod that sparks can't be struck, by anybody. A rod is not a foe, and an area takes foes, so
  the server's areas don't take it: this script does.

  Designed (docs/design/designed-values.md, "Ride the Lightning"): how long the Sparks last, `sparks_ms/0`.
  """
  use BezgelorWorld.Script, spell: [58_634]

  require Logger

  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.RideTheLightning

  @rod 59_932
  @sparks 59_938
  @radius 5.0
  @sparks_reach 10.0

  @doc "How long a struck rod sparks (ms)."
  def sparks_ms, do: 15_000

  @impl true
  def on_cast(player, _spell4_id, _hit, ctx) do
    with %{position: at} <- Context.player(ctx, player),
         %{} <- Context.challenge(ctx, player, RideTheLightning.challenge()),
         true <- Context.has_aura?(ctx, player, RideTheLightning.lightning()),
         false <- Enum.any?(Context.creatures_in_range(ctx, at, @sparks_reach), &sparks?/1),
         %{guid: rod, position: foot} <-
           Enum.find(Context.creatures_in_range(ctx, at, @radius), &(&1.creature_id == @rod)) do
      Logger.debug("[Lightning] #{player} strikes rod #{rod}")

      [
        {:challenge, player, {:advance, 1}, RideTheLightning.challenge()},
        {:spawn, @sparks, foot, tag: {:sparks, rod}, keep_height: true},
        {:timer, {:sparks, rod}, sparks_ms()}
      ]
    else
      _ -> :ok
    end
  end

  @impl true
  def on_timer({:sparks, rod}, _data, _ctx), do: [{:despawn, {:spawned, {:sparks, rod}}}]
  def on_timer(_name, _data, _ctx), do: :ok

  defp sparks?(%{creature_id: id}), do: id == @sparks
end
