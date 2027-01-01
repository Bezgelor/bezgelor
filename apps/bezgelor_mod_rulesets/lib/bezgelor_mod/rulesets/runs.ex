defmodule BezgelorMod.Rulesets.Runs do
  @moduledoc """
  The module's tables: runs, the rewards earned, the steps toward a milestone, and who may be listed. Runs are changed
  only by `BezgelorMod.Rulesets.Store`, one at a time.
  """

  import Ecto.Query

  alias BezgelorDb.Repo
  alias BezgelorMod.Rulesets.{Run, Ruleset}

  @prefix "mod_rulesets"

  # -- Runs --------------------------------------------------------------------------------------------

  @doc "Every active run of the realm."
  @spec active(integer()) :: [Run.t()]
  def active(realm_id),
    do: Repo.all(from(r in Run, where: r.realm_id == ^realm_id and r.state == "active"))

  @doc "All runs of a character, whatever became of them, oldest first."
  @spec of(integer()) :: [Run.t()]
  def of(character_id),
    do: Repo.all(from(r in Run, where: r.character_id == ^character_id, order_by: r.id))

  @spec get(integer(), Ruleset.id()) :: Run.t() | nil
  def get(character_id, ruleset),
    do: Repo.get_by(Run, character_id: character_id, ruleset: Atom.to_string(ruleset))

  @doc "Start a run. A character that has had the ruleset before, however it ended, cannot have it again."
  @spec start(integer(), integer(), Ruleset.id(), pos_integer(), map()) ::
          {:ok, Run.t()} | {:error, :had_it}
  def start(realm_id, character_id, ruleset, level, data \\ %{}) do
    row = %{
      realm_id: realm_id,
      character_id: character_id,
      ruleset: Atom.to_string(ruleset),
      state: "active",
      joined_at: now(),
      joined_level: level,
      data: data
    }

    case Repo.insert_all(Run, [row],
           on_conflict: :nothing,
           conflict_target: [:character_id, :ruleset]
         ) do
      {1, _} -> {:ok, get(character_id, ruleset)}
      {0, _} -> {:error, :had_it}
    end
  end

  @doc "Do all of `fun` or nothing: `{:ok, result}`, or `{:error, reason}` when it throws `{:undo, reason}`."
  @spec together((-> result)) :: {:ok, result} | {:error, term()} when result: term()
  def together(fun) do
    Repo.transaction(fn ->
      try do
        fun.()
      catch
        {:undo, reason} -> Repo.rollback(reason)
      end
    end)
  end

  @doc "End an active run in `state`; `{:error, :not_active}` when it has ended already."
  @spec finish(Run.t(), String.t(), pos_integer() | nil, map()) ::
          {:ok, Run.t()} | {:error, :not_active}
  def finish(%Run{} = run, state, level, data \\ %{})
      when state in ["finished", "fallen", "left"] do
    change(run, "active",
      state: state,
      ended_at: now(),
      ended_level: level,
      leave_at: nil,
      data: Map.merge(run.data, data)
    )
  end

  @doc "Give a fallen run back, with who did it in its data."
  @spec restore(Run.t(), String.t()) :: {:ok, Run.t()} | {:error, :not_active}
  def restore(%Run{} = run, by) do
    change(run, "fallen",
      state: "active",
      ended_at: nil,
      ended_level: nil,
      data: %{
        "fell" => run.data,
        "restored_by" => by,
        "restored_at" => DateTime.to_iso8601(now())
      }
    )
  end

  @doc "Note when a run is left; nil takes it back."
  @spec leave_at(Run.t(), DateTime.t() | nil) :: {:ok, Run.t()} | {:error, :not_active}
  def leave_at(%Run{} = run, at),
    do: change(run, "active", leave_at: at && DateTime.truncate(at, :second))

  # Only a run still in the state the caller saw is changed.
  defp change(run, state, fields) do
    query = from(r in Run, where: r.id == ^run.id and r.state == ^state)

    case Repo.update_all(query, set: fields) do
      {1, _} -> {:ok, struct!(run, fields)}
      {0, _} -> {:error, :not_active}
    end
  end

  # -- Rewards -----------------------------------------------------------------------------------------

  @doc "Note that a run has earned `key`, and what it gives. The first time stays: a key is earned once."
  @spec earn(integer(), String.t(), String.t()) :: :ok
  def earn(run_id, key, gives) do
    Repo.insert_all(
      "rewards",
      [%{run_id: run_id, key: key, gives: gives, status: "pending", earned_at: now()}],
      prefix: @prefix,
      on_conflict: :nothing,
      conflict_target: [:run_id, :key]
    )

    :ok
  end

  @doc "The rewards of these runs that have been earned and not given yet."
  @spec pending([integer()]) :: [%{run_id: integer(), key: String.t(), gives: String.t()}]
  def pending([]), do: []

  def pending(run_ids) do
    from(w in "rewards",
      prefix: ^@prefix,
      where: w.run_id in ^run_ids and w.status == "pending",
      order_by: [w.earned_at, w.run_id, w.key],
      select: %{run_id: w.run_id, key: w.key, gives: w.gives}
    )
    |> Repo.all()
  end

  @spec granted(integer(), String.t()) :: :ok
  def granted(run_id, key) do
    from(w in "rewards", prefix: ^@prefix, where: w.run_id == ^run_id and w.key == ^key)
    |> Repo.update_all(set: [status: "granted", granted_at: now()])

    :ok
  end

  # -- Steps -------------------------------------------------------------------------------------------

  @doc "Count `ref` (a quest, a zone, a faction) toward a milestone, once, and say how many there are now."
  @spec step(integer(), String.t(), integer()) :: non_neg_integer()
  def step(run_id, milestone, ref) do
    Repo.insert_all("steps", [%{run_id: run_id, milestone: milestone, ref: ref}],
      prefix: @prefix,
      on_conflict: :nothing,
      conflict_target: [:run_id, :milestone, :ref]
    )

    Map.get(steps(run_id), milestone, 0)
  end

  @doc "How many steps a run has toward each milestone."
  @spec steps(integer()) :: %{String.t() => pos_integer()}
  def steps(run_id) do
    from(s in "steps",
      prefix: ^@prefix,
      where: s.run_id == ^run_id,
      group_by: s.milestone,
      select: {s.milestone, count(s.ref)}
    )
    |> Repo.all()
    |> Map.new()
  end

  @doc "All steps of each of these runs together, by run id."
  @spec step_totals([integer()]) :: %{integer() => pos_integer()}
  def step_totals([]), do: %{}

  def step_totals(run_ids) do
    from(s in "steps",
      prefix: ^@prefix,
      where: s.run_id in ^run_ids,
      group_by: s.run_id,
      select: {s.run_id, count(s.ref)}
    )
    |> Repo.all()
    |> Map.new()
  end

  # -- Who is listed -----------------------------------------------------------------------------------

  @spec list(integer(), boolean()) :: :ok
  def list(character_id, true) do
    Repo.insert_all("listed", [%{character_id: character_id}],
      prefix: @prefix,
      on_conflict: :nothing,
      conflict_target: [:character_id]
    )

    :ok
  end

  def list(character_id, false) do
    Repo.delete_all(from(l in "listed", prefix: ^@prefix, where: l.character_id == ^character_id))
    :ok
  end

  @spec listed?(integer()) :: boolean()
  def listed?(character_id),
    do:
      Repo.exists?(from(l in "listed", prefix: ^@prefix, where: l.character_id == ^character_id))

  @doc "The runs of a ruleset whose players said they may be listed; those who left it are not."
  @spec listed(integer(), Ruleset.id()) :: [Run.t()]
  def listed(realm_id, ruleset) do
    Repo.all(
      from(r in Run,
        join: l in "listed",
        prefix: ^@prefix,
        on: l.character_id == r.character_id,
        where:
          r.realm_id == ^realm_id and r.ruleset == ^Atom.to_string(ruleset) and r.state != "left"
      )
    )
  end

  defp now, do: DateTime.utc_now(:second)
end
