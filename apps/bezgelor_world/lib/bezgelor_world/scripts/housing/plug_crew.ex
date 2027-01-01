defmodule BezgelorWorld.Scripts.Housing.PlugCrew do
  @moduledoc """
  The people of a plug whom the residence's owner sends away and calls back: what the Lopp Treasure Paradise and Snow
  Man's Land share (`BezgelorWorld.Scripts.Housing.{LoppTreasureParadise, SnowMansLand}`).

  The plug always stands the unit that asks whether to send them away, its `anchor`
  (`BezgelorWorld.Housing.Plugs.prop_units/2`). The one that asks whether to call them back is there while they are away.
  The residence keeps the answer for its plot, also while the plug is away.
  """

  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.Housing.PlugUnits

  # Who answers is this near to the anchor, or to the one that calls back beside it (m).
  @reach 20.0

  @typedoc "One of them: a Creature2, its place in the cell, its yaw, and the `{stand state, emote}` it holds, if any."
  @type member ::
          {pos_integer(), {number(), number(), number()}, number(),
           {pos_integer(), pos_integer()} | nil}

  @typedoc """
  A plug's people: the plug, the Creature2 and the kind of its anchor, the name their answer is kept by, and where each
  is. The one that calls them back stands near the anchor: a residence can have two of the plug, and an answer is for the
  anchor nearest to its player.
  """
  @type t :: %{
          plug: pos_integer(),
          anchor: pos_integer(),
          kind: atom(),
          key: String.t(),
          places: %{term() => member()}
        }

  @doc "The plug's anchors in the zone, one for each plot that has the plug."
  @spec anchors(Context.t(), t()) :: [map()]
  def anchors(ctx, crew), do: Context.creatures(ctx, crew.anchor)

  @doc """
  Bring and take away until those of `members` (a function of the anchor) are at each anchor and nobody else is; what
  stood at one of the anchors `before` that is gone with its plug goes too. An anchor's member has the script's tag
  `{the anchor's unit id, who}`.
  """
  @spec look(Context.t(), t(), [pos_integer()], (map() -> [term()])) :: [tuple()]
  def look(ctx, crew, before, members) do
    anchors = anchors(ctx, crew)

    gone =
      for anchor <- before -- Enum.map(anchors, & &1.guid),
          who <- Map.keys(crew.places),
          action <- PlugUnits.despawn(ctx, {anchor, who}),
          do: action

    gone ++ Enum.flat_map(anchors, &populate(ctx, crew, &1, members.(&1)))
  end

  defp populate(ctx, crew, %{guid: guid} = anchor, members) do
    Enum.flat_map(crew.places, fn {who, member} ->
      here? = Context.spawned(ctx, {guid, who}) != []

      cond do
        who in members and not here? -> bring(crew, anchor, who, member)
        who not in members and here? -> PlugUnits.despawn(ctx, {guid, who})
        true -> []
      end
    end)
  end

  defp bring(crew, %{guid: guid} = anchor, who, {creature_id, offset, yaw, pose}) do
    unit = {:spawned, {guid, who}}

    [
      {:spawn, creature_id, PlugUnits.place(anchor, crew.plug, crew.kind, offset),
       tag: {guid, who}, yaw: yaw, keep_height: true, socket_id: anchor.socket_id},
      {:set_flags, unit, %{passive: true, stationary: true, invulnerable: true}}
    ] ++ for({stand, emote} <- List.wrap(pose), do: {:stand_state, unit, stand, emote, :held})
  end

  @doc "Were the anchor's people sent away?"
  @spec away?(Context.t(), t(), map()) :: boolean()
  def away?(ctx, crew, anchor), do: Context.kept(ctx, key(crew, anchor)) == [1]

  @doc """
  What `player`'s yes does to the question that sends them away (`true`) or calls them back (`false`): the people of the
  plug whose question it is go or come, if the player is one of `who` in the residence.
  """
  @spec answered(Context.t(), t(), pos_integer(), boolean(), [atom()]) :: [tuple()]
  def answered(ctx, crew, player, away?, who) do
    with true <- Context.residence_relation(ctx, player) in who,
         %{position: at} <- Context.player(ctx, player),
         %{} = anchor <- PlugUnits.nearest(ctx, crew.anchor, at, @reach) do
      [
        {:log, :info, "#{player} sent the #{crew.key} of plot #{anchor.plot} away: #{away?}"},
        {:residence_keeps, key(crew, anchor), if(away?, do: [1])}
      ]
    else
      _ -> []
    end
  end

  defp key(crew, %{plot: plot}), do: "#{plot}:#{crew.key}"
end
