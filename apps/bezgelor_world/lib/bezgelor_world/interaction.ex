defmodule BezgelorWorld.Interaction do
  @moduledoc """
  What a service request (bank, repair, a vendor exchange, bind) needs to know about the unit the
  player is dealing with: is it in the player's zone, what creature is it, and
  is it within reach?

  The client decides which window to open and when to close it; the server only
  trusts the units it can see itself. Reach is GameFormula 237 `datafloat0`
  (20 units, the mailbox range the mail system uses), 20 by default.
  """

  alias BezgelorData.Store
  alias BezgelorWorld.Zone.Instance, as: ZoneInstance

  @default_range 20.0

  @doc "How close a player must be to a unit to use its service."
  @spec range() :: float()
  def range do
    case Store.get_game_formula(237) do
      {:ok, %{datafloat0: range}} when range > 0 -> range
      _ -> @default_range
    end
  end

  @doc """
  The unit `unit_id` in the session's zone, as `%{creature_id, entity_type,
  position}`, or `:error` when the zone has no such unit, or it is another player's own (`only_for`: a personal station).
  """
  @spec unit(map(), non_neg_integer()) :: {:ok, map()} | :error
  def unit(session, unit_id) do
    with world_id when not is_nil(world_id) <- session[:world_id],
         %{entity: %{position: position} = entity, spawn_def: spawn_def} <-
           ZoneInstance.get_unit({world_id, session[:instance_id] || 1}, unit_id),
         true <- Map.get(spawn_def || %{}, :only_for) in [nil, session[:entity_guid]] do
      {:ok,
       %{
         creature_id: Map.get(entity, :creature_id),
         entity_type: Map.get(spawn_def || %{}, :entity_type),
         position: position
       }}
    else
      _ -> :error
    end
  catch
    :exit, _ -> :error
  end

  @doc "Is the player within reach of `position`?"
  @spec in_range?(map(), {number(), number(), number()}) :: boolean()
  def in_range?(session, position) do
    case session[:entity] do
      %{position: player} when not is_nil(player) -> within_reach?(player, position)
      _ -> false
    end
  end

  @doc "Is a player at `player` within reach of a unit at `position` (the range `in_range?/2` uses)?"
  @spec within_reach?({number(), number(), number()}, {number(), number(), number()}) :: boolean()
  def within_reach?(player, position), do: distance(player, position) < range()

  @doc "Is unit `unit_id` in the zone and within reach of the player?"
  @spec near?(map(), non_neg_integer()) :: boolean()
  def near?(session, unit_id) do
    case unit(session, unit_id) do
      {:ok, %{position: position}} -> in_range?(session, position)
      :error -> false
    end
  end

  @doc "Euclidean distance between two positions."
  @spec distance({number(), number(), number()}, {number(), number(), number()}) :: float()
  def distance({ax, ay, az}, {bx, by, bz}) do
    :math.sqrt(:math.pow(ax - bx, 2) + :math.pow(ay - by, 2) + :math.pow(az - bz, 2))
  end
end
