defmodule BezgelorWorld.Scripts.Housing.Plot do
  @moduledoc """
  What the scripts of a housing plug's units ask about their plot. A unit placed by
  `BezgelorWorld.Zone.HousingPlugs`, and one its script spawns with `data/1`, carries the plot it stands on
  (`Context.spawn_data/1`: `plot`, `plug` and `area`); offsets are from the cell's centre and ground
  (`BezgelorWorld.Housing.PlugChallenges`).
  """

  alias BezgelorWorld.Housing.PlugChallenges
  alias BezgelorWorld.Script.Context

  @doc "The plot's area (`PlugChallenges.area/2`)."
  def area(ctx), do: data(ctx)[:area]

  @doc "The plot's number."
  def plot(ctx), do: data(ctx)[:plot]

  @doc "What a unit of the plot is spawned with, to hand on to the units its script spawns."
  def data(ctx), do: Context.spawn_data(ctx) || %{}

  @doc "An offset, in the zone."
  def place(ctx, offset), do: PlugChallenges.place(offset, area(ctx))

  @doc "A position in the zone, as an offset from the cell's centre and ground."
  def offset(ctx, {x, y, z}) do
    {x0, y0, z0} = place(ctx, {0.0, 0.0, 0.0})
    {x - x0, y - y0, z - z0}
  end

  @doc "Is a player on the plot?"
  def on?(ctx, %{position: position}), do: PlugChallenges.inside?(area(ctx), position)

  @doc """
  The players who run challenge `id` on this plot. One of `known` (the guids of the last look) who steps off the
  plot is still in it, for as long as the challenge gives them to come back.
  """
  def runners(ctx, id, known) do
    for p <- Context.players(ctx),
        p.guid in known or on?(ctx, p),
        Context.challenge(ctx, p.guid, id) != nil,
        do: p
  end

  @doc "The units spawned with `tag` that are alive."
  def alive(ctx, tag) do
    for guid <- Context.spawned(ctx, tag),
        %{alive?: true} = unit <- [Context.creature(ctx, guid)],
        do: unit
  end

  @doc "The actions of a unit that takes no part in a fight: `flags` beside the usual ones."
  def bystander(flags \\ %{}) do
    [
      {:set_flags, :self,
       Map.merge(%{passive: true, stationary: true, invulnerable: true}, flags)},
      {:auto_attack, :self, false}
    ]
  end
end
