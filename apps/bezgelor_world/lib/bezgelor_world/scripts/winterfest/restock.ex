defmodule BezgelorWorld.Scripts.Winterfest.Restock do
  @moduledoc """
  Puts back the SuperMall's placed units that are gone. An instance's own units do not come back once killed
  (`BezgelorWorld.Zone.InstanceHooks`), and a station whose step needs them has to stock itself.
  """

  alias BezgelorData.Instances
  alias BezgelorWorld.Script.Context

  @mall 3094

  @doc """
  The spawn actions for each placed unit of the creature ids `ids` with no living unit of its own: a unit is
  known by the spot it was placed on, wherever it has walked since.
  """
  @spec missing([non_neg_integer()], Context.t()) :: [tuple()]
  def missing(ids, ctx) do
    standing =
      for id <- ids, c <- Context.creatures(ctx, id), do: {id, c.spawn_position || c.position}

    for spawn <- Instances.spawns(Instances.for_world(@mall), :normal),
        spawn.creature_id in ids,
        not Enum.any?(standing, fn {id, at} ->
          id == spawn.creature_id and Context.distance(at, spawn.position) < 0.5
        end) do
      look =
        for key <- [:entity_type, :display_info, :outfit_info, :keep_height],
            value = Map.get(spawn, key),
            do: {key, value}

      {:spawn, spawn.creature_id, spawn.position,
       [yaw: spawn.yaw, level: spawn.level, faction: spawn.faction1] ++ look}
    end
  end
end
