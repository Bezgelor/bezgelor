defmodule BezgelorDb.WorldBosses do
  @moduledoc """
  The world bosses' arrival times (`BezgelorDb.Schema.WorldBossSchedule`), written by the zone when a
  boss arrives, is defeated or leaves, and read when the zone starts.
  """

  alias BezgelorDb.Repo
  alias BezgelorDb.Schema.WorldBossSchedule

  @doc "The saved schedule of a boss in a world, or nil."
  @spec get_schedule(integer(), String.t()) :: WorldBossSchedule.t() | nil
  def get_schedule(world_id, boss), do: Repo.get_by(WorldBossSchedule, world_id: world_id, boss: boss)

  @doc "Save when a boss arrives (or arrived), and until when he stays: nil while he is away."
  @spec put_schedule(integer(), String.t(), DateTime.t(), DateTime.t() | nil) ::
          {:ok, WorldBossSchedule.t()} | {:error, Ecto.Changeset.t()}
  def put_schedule(world_id, boss, arrives_at, leaves_at) do
    %WorldBossSchedule{}
    |> WorldBossSchedule.changeset(%{
      world_id: world_id,
      boss: boss,
      arrives_at: arrives_at,
      leaves_at: leaves_at
    })
    |> Repo.insert(
      on_conflict: {:replace, [:arrives_at, :leaves_at, :updated_at]},
      conflict_target: [:world_id, :boss],
      returning: true
    )
  end
end
