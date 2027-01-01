defmodule BezgelorWorld.Progress.AccountGrants do
  @moduledoc """
  Hook `progress_loaded` at its call site: the achievements a server module gives a character as its progression
  loads (account-wide achievements, `modules/`). The module's filter sees what the character has completed and
  returns grants; core turns each into a completed row at the time the module gave, saves it marked as an account
  grant (so the realm-first check ignores it) and returns the rows to start the tracker from, so the first
  achievement list the client gets already has them.

  Grants set no title, point reward or announcement of their own: the one completion was counted where it
  happened. A grant that asks for the achievement's title (`title?`) has it granted by the tracker. With no module
  on the hook this is one `:persistent_term` read.
  """

  alias Bezgelor.Hooks
  alias Bezgelor.Hooks.ProgressLoaded
  alias BezgelorWorld.Progress.{Achievements, Store}

  # BezgelorData title ids granted by Achievement.tbl are 14-bit (Engine)
  @max_title 0x3FFF

  @doc """
  The loaded progression with the module's grants in it, and the ids of the titles to grant.
  `character` carries `:id` and `:account_id`.
  """
  @spec apply(Store.loaded(), map()) :: {Store.loaded(), [non_neg_integer()]}
  def apply(loaded, character) do
    if Hooks.any?(:progress_loaded) do
      state = Achievements.new(loaded.achievements)

      payload = %ProgressLoaded{
        character_id: character.id,
        account_id: Map.get(character, :account_id),
        completed_ids: Achievements.completed_ids(state)
      }

      %ProgressLoaded{grants: grants} =
        Hooks.filter(:progress_loaded, payload, %{realm_id: BezgelorCore.Realm.id()})

      grant(loaded, state, grants, character.id)
    else
      {loaded, []}
    end
  end

  defp grant(loaded, _state, [], _character_id), do: {loaded, []}

  defp grant(loaded, state, grants, character_id) do
    {_state, given, titles} =
      Enum.reduce(grants, {state, [], []}, fn grant, {state, given, titles} ->
        case Achievements.grant(state, grant.achievement_id, grant.completed_at) do
          {_, {:error, _reason}} ->
            {state, given, titles}

          {state, %{id: id, row: row, def: definition}} ->
            {state, [{id, row} | given], titles ++ title(grant, definition)}
        end
      end)

    rows =
      for {id, row} <- Enum.reverse(given),
          do: %{
            achievement_id: id,
            data0: row.data0,
            data1: row.data1,
            date_completed: row.completed_at
          }

    Store.impl().save_account_grants(character_id, rows)

    kept = Map.new(loaded.achievements, &{&1.achievement_id, &1})
    merged = Enum.reduce(rows, kept, &Map.put(&2, &1.achievement_id, &1))
    {%{loaded | achievements: merged |> Enum.sort() |> Enum.map(&elem(&1, 1))}, titles}
  end

  defp title(%{title?: true}, %{title_id: id})
       when is_integer(id) and id > 0 and id <= @max_title, do: [id]

  defp title(_grant, _definition), do: []
end
