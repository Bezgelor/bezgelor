defmodule BezgelorWorld.Progress.Titles do
  @moduledoc """
  A character's titles (pure; NexusForever `TitleManager` and `Title`).

  The state is `%{titles: %{title_id => %{time_remaining, revoked}}, active: title_id}`.
  Every function returns the new state and the change to carry out
  (packets and rows are `BezgelorWorld.Progress.Tracker`'s job).

  A title is a CharacterTitle.tbl entry. One with `lifeTimeSeconds` expires:
  its `time_remaining` counts down while the player is online (as in
  NexusForever; the client counts down on its own from the same value) and
  the title is revoked at 0. Revoking keeps the row (revoked: true): the title
  can be granted again, and the client shows it as lost.
  """

  alias BezgelorData.Store

  @type title :: %{time_remaining: non_neg_integer(), revoked: boolean()}
  @type t :: %{titles: %{non_neg_integer() => title()}, active: non_neg_integer()}

  @type change ::
          {:added, non_neg_integer()}
          | {:restored, non_neg_integer()}
          | {:already_owned, non_neg_integer()}
          | {:revoked, non_neg_integer()}
          | {:active, non_neg_integer()}

  @doc "A state from stored rows (`%{title_id, time_remaining, revoked}`) and the stored active title."
  @spec new([map()], non_neg_integer()) :: t()
  def new(rows, active) do
    titles = Map.new(rows, &{&1.title_id, %{time_remaining: &1.time_remaining, revoked: &1.revoked}})
    ensure_active_owned(%{titles: titles, active: active || 0})
  end

  @doc "Is `title_id` a CharacterTitle?"
  @spec exists?(non_neg_integer()) :: boolean()
  def exists?(title_id), do: match?({:ok, _}, Store.get_character_title(title_id))

  @doc """
  Grant a title (`TitleManager.AddTitle`). A revoked title is restored; one
  already owned changes nothing (the client is told "already earned").
  """
  @spec add(t(), non_neg_integer()) :: {t(), change()} | {t(), {:error, :unknown_title}}
  def add(state, title_id) do
    case Store.get_character_title(title_id) do
      :error ->
        {state, {:error, :unknown_title}}

      {:ok, entry} ->
        case Map.get(state.titles, title_id) do
          nil ->
            title = %{time_remaining: Map.get(entry, :lifeTimeSeconds, 0), revoked: false}
            {put_in(state.titles[title_id], title), {:added, title_id}}

          %{revoked: true} = title ->
            title = %{title | revoked: false, time_remaining: Map.get(entry, :lifeTimeSeconds, 0)}
            {put_in(state.titles[title_id], title), {:restored, title_id}}

          _owned ->
            {state, {:already_owned, title_id}}
        end
    end
  end

  @doc """
  Revoke a title (`TitleManager.RevokeTitle`); the active title is cleared if
  it was this one. Returns the changes (the revocation, then the cleared
  active title).
  """
  @spec revoke(t(), non_neg_integer()) :: {t(), [change()]} | {t(), {:error, :not_owned}}
  def revoke(state, title_id) do
    case Map.get(state.titles, title_id) do
      %{revoked: false} = title ->
        state = put_in(state.titles[title_id], %{title | revoked: true})
        {state, cleared} = clear_active_if_lost(state)
        {state, [{:revoked, title_id} | cleared]}

      _ ->
        {state, {:error, :not_owned}}
    end
  end

  @doc """
  Choose the active title (`TitleManager.ActiveTitleId` setter): 0 clears it;
  any other must be owned and not revoked. Choosing the title already active
  is a no-op, as in NexusForever. Returns `:ok`, `:unchanged` or `{:error, reason}`.
  """
  @spec set_active(t(), non_neg_integer()) :: {t(), :ok | :unchanged | {:error, :not_owned}}
  def set_active(%{active: title_id} = state, title_id), do: {state, :unchanged}

  def set_active(state, 0), do: {%{state | active: 0}, :ok}

  def set_active(state, title_id) do
    if owned?(state, title_id),
      do: {%{state | active: title_id}, :ok},
      else: {state, {:error, :not_owned}}
  end

  @doc "Does the character own the title (and not as revoked)?"
  @spec owned?(t(), non_neg_integer()) :: boolean()
  def owned?(state, title_id), do: match?(%{revoked: false}, Map.get(state.titles, title_id))

  @doc "Has the character ever had the title? A revoked one keeps its record."
  @spec recorded?(t(), non_neg_integer()) :: boolean()
  def recorded?(state, title_id), do: Map.has_key?(state.titles, title_id)

  @doc "Ids of the titles owned (not revoked), sorted."
  @spec owned_ids(t()) :: [non_neg_integer()]
  def owned_ids(state) do
    for({id, %{revoked: false}} <- state.titles, do: id) |> Enum.sort()
  end

  @doc "Number of titles owned (achievement type 56 counts these)."
  @spec owned_count(t()) :: non_neg_integer()
  def owned_count(state), do: length(owned_ids(state))

  @doc "Rows for the database, one per title: `%{title_id, time_remaining, revoked}`."
  @spec rows(t()) :: [map()]
  def rows(state) do
    for {id, t} <- Enum.sort(state.titles), do: Map.put(t, :title_id, id)
  end

  @doc "Do any owned titles expire?"
  @spec timed?(t()) :: boolean()
  def timed?(state), do: Enum.any?(state.titles, fn {_, t} -> not t.revoked and t.time_remaining > 0 end)

  @doc """
  `seconds` of play time pass: timed titles count down and the ones that reach
  0 are revoked (`TitleManager.Update`). Returns the changes in revocation order.
  """
  @spec tick(t(), non_neg_integer()) :: {t(), [change()]}
  def tick(state, seconds) do
    expiring =
      for {id, %{revoked: false, time_remaining: left}} <- state.titles, left > 0, do: {id, left}

    Enum.reduce(Enum.sort(expiring), {state, []}, fn {id, left}, {state, changes} ->
      if left <= seconds do
        {state, more} = revoke_expired(state, id)
        {state, changes ++ more}
      else
        {put_in(state.titles[id].time_remaining, left - seconds), changes}
      end
    end)
  end

  defp revoke_expired(state, id) do
    case revoke(state, id) do
      {state, changes} when is_list(changes) -> {put_in(state.titles[id].time_remaining, 0), changes}
      {state, _} -> {state, []}
    end
  end

  defp ensure_active_owned(%{active: 0} = state), do: state
  defp ensure_active_owned(state), do: elem(clear_active_if_lost(state), 0)

  defp clear_active_if_lost(%{active: 0} = state), do: {state, []}

  defp clear_active_if_lost(%{active: active} = state) do
    if owned?(state, active), do: {state, []}, else: {%{state | active: 0}, [{:active, 0}]}
  end
end
