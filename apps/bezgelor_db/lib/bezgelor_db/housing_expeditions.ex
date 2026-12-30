defmodule BezgelorDb.HousingExpeditions do
  @moduledoc """
  The persistent state of the housing plots' expeditions (`BezgelorWorld.Housing.Expeditions`): the plot a
  character goes back to (`BezgelorDb.Schema.CharacterPlotReturn`), one row a character.
  """

  import Ecto.Query

  alias BezgelorDb.Repo
  alias BezgelorDb.Schema.CharacterPlotReturn

  @doc "The plot a character goes back to, or nil."
  @spec get_return(integer()) :: CharacterPlotReturn.t() | nil
  def get_return(character_id), do: Repo.get(CharacterPlotReturn, character_id)

  @doc "Store the plot a character goes back to: the residence, the place in it and the facing (insert or replace)."
  @spec put_return(integer(), %{
          residence_id: integer(),
          position: {number(), number(), number()},
          rotation: {number(), number(), number()}
        }) :: {:ok, CharacterPlotReturn.t()} | {:error, term()}
  def put_return(character_id, %{
        residence_id: residence_id,
        position: position,
        rotation: rotation
      }) do
    %CharacterPlotReturn{}
    |> CharacterPlotReturn.changeset(%{
      character_id: character_id,
      residence_id: residence_id,
      position: floats(position),
      rotation: floats(rotation)
    })
    |> Repo.insert(
      on_conflict: {:replace_all_except, [:character_id, :inserted_at]},
      conflict_target: :character_id
    )
  end

  @doc "Forget the plot a character goes back to."
  @spec clear_return(integer()) :: :ok
  def clear_return(character_id) do
    CharacterPlotReturn |> where([r], r.character_id == ^character_id) |> Repo.delete_all()
    :ok
  end

  defp floats({x, y, z}), do: [x / 1, y / 1, z / 1]
end
