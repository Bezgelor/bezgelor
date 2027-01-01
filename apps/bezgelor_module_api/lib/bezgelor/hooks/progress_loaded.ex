defmodule Bezgelor.Hooks.ProgressLoaded do
  @moduledoc """
  Hook `progress_loaded` (filter, cold): a character's progression has just been read from the database, as the
  character enters the world. A filter may add `grants`: achievements the character is given as completed, each
  `%{achievement_id, completed_at, title?}`. Core stores them marked as granted by an account (so the realm-first
  check ignores them), sends them with the first list, and grants the achievement's title when `title?` is true.

  `completed_ids` is what the character has completed already; a grant of one of those is dropped.
  """

  @enforce_keys [:character_id, :completed_ids]
  defstruct [:character_id, :account_id, :completed_ids, grants: []]

  @type grant :: %{
          achievement_id: non_neg_integer(),
          completed_at: DateTime.t(),
          title?: boolean()
        }

  @type t :: %__MODULE__{
          character_id: integer(),
          account_id: integer() | nil,
          completed_ids: [non_neg_integer()],
          grants: [grant()]
        }

  @doc "The bounds core enforces on a filter's result: only well-formed grants of what the character lacks, once each."
  @spec sanitize(t()) :: t()
  def sanitize(%__MODULE__{grants: grants, completed_ids: completed} = payload)
      when is_list(grants) do
    taken = MapSet.new(completed)

    {kept, _} =
      Enum.reduce(grants, {[], taken}, fn
        %{achievement_id: id, completed_at: %DateTime{}, title?: title?} = grant, {kept, seen}
        when is_integer(id) and is_boolean(title?) ->
          if MapSet.member?(seen, id),
            do: {kept, seen},
            else: {[grant | kept], MapSet.put(seen, id)}

        _other, acc ->
          acc
      end)

    %{payload | grants: Enum.reverse(kept)}
  end

  def sanitize(%__MODULE__{} = payload), do: %{payload | grants: []}
end
