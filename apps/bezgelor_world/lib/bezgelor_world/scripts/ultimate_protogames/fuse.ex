defmodule BezgelorWorld.Scripts.UltimateProtogames.Fuse do
  @moduledoc """
  A creature with a short fuse: it casts one spell on itself `after_ms` after it appears and is gone `gone_ms` later
  (`extra.fuse` of its block in `ultimate-protogames.json`): the Squirg Bomber's Squirg Burst (72114), the Explosive
  Splorg's Explode (72357), the Team Evil Special Teams' Self-Destruct (72781). Killing it first stops the fuse.

  `fuse.notify` lists creatures that are told when it dies (`:squirgling_down`, with its unit id): Bubbles' Ink Shield
  ends when the last of his squirglings is down. `fuse.tells` lists those who hear whom its spells hit (`:spell_hit`): Hut-Hut,
  about the Force Fumble (72772) of the Special Teams.
  """
  use BezgelorWorld.Scripts.UltimateProtogames.Boss

  alias BezgelorWorld.Script.Encounter
  alias BezgelorWorld.Scripts.UltimateProtogames.Boss

  @impl true
  def on_load(ctx) do
    Encounter.chain(Boss.on_load(ctx), ctx, fn ctx ->
      {[{:timer, :fuse, fuse(ctx)["after_ms"] || 4_000}], state(ctx)}
    end)
  end

  @impl true
  def on_timer(:fuse, _data, ctx) do
    case owner(ctx) do
      %{alive?: true} -> [{:cast, :self, fuse(ctx)["spell"], :self}, {:timer, :gone, fuse(ctx)["gone_ms"] || 1_500}]
      _ -> :ok
    end
  end

  def on_timer(:gone, _data, _ctx), do: [{:despawn, :self}]
  def on_timer(name, data, ctx), do: Boss.on_timer(name, data, ctx)

  @impl true
  def on_death(killer, ctx) do
    Encounter.chain(Boss.on_death(killer, ctx), ctx, fn ctx ->
      {for(id <- fuse(ctx)["notify"] || [], do: {:signal, {:creature_id, id}, :squirgling_down, %{guid: ctx.owner}}), state(ctx)}
    end)
  end

  @impl true
  def on_spell_hit(spell4_id, hit, ctx),
    do: for(id <- fuse(ctx)["tells"] || [], do: {:signal, {:creature_id, id}, :spell_hit, %{spell: spell4_id, hit: hit}})

  defp fuse(ctx), do: Map.get(args(ctx).extra || %{}, "fuse", %{})
end
