defmodule BezgelorWorld.Quest.StepUnits do
  @moduledoc """
  Which creatures of a set a quest step names, each asked once.

  `Zone.VisibilityGates.stand_ins/3` wants to know, at every change of a quest log, which of the creatures the log hides
  are units of one of its open steps, and whether a creature that is shown serves the step too. The answer for one step
  and one creature (`names?/2`) depends on nothing of the player, the time or the live events, so a process that asks
  (a zone) keeps the answers in its own memory:

    * the creatures it has been asked about (`note/2`), in the order they came;
    * with each step how many of them it was asked about, and which of those it names: a short list.

  A step new to the zone is asked about each creature once, a creature new to the zone is asked about with each step the
  next time that step comes up. The hidden and the shown creatures are kept apart (`t:kind/0`): the shown ones, which
  are nearly the whole world, are asked only about a step that names a hidden one, and only until one of them serves it.

  What is kept can grow to the steps of the quests players bring and the creatures of the world, and goes with the zone.

  ## What an answer depends on, and when it is dropped

    * the client's tables and our data files (`BezgelorData.Store`): dropped when they are loaded again, and nothing is
      kept while they are being loaded (`BezgelorData.Derived.generation/0`);
    * the steps scripts do themselves (`Script.Registry.owned_objectives/0`): dropped when a reload of the scripts
      (`/c script reload`, the portal) changes them;
    * the code of the rules and the tables they build once: dropped when another build is loaded into the running
      server (`BezgelorCore.Build.id/0`), or one of the modules of the rules alone (`@rules`);
    * the settings of `ObjectiveRules.switched?/1`: a step they switch is asked every time, nothing of it is kept.
  """

  alias BezgelorCore.Build
  alias BezgelorData.{Derived, QuestHoldouts}
  alias BezgelorWorld.Escorts

  alias BezgelorWorld.Quest.{
    KillClusters,
    ObjectiveRules,
    Relations,
    ResidenceSteps,
    ZoneAbilities
  }

  alias BezgelorWorld.Script.Registry

  @type kind :: :hidden | :shown

  # The modules `names?/2` reads its answer from.
  @rules [
    __MODULE__,
    ObjectiveRules,
    Relations,
    KillClusters,
    ResidenceSteps,
    ZoneAbilities,
    Escorts,
    QuestHoldouts
  ]

  @doc "Does `objective` name `creature_id` (`ObjectiveRules.matches?/3`), as a kill, a use or a talk?"
  @spec names?(map(), non_neg_integer()) :: boolean()
  def names?(objective, creature_id) do
    groups = Relations.target_groups(creature_id)

    Enum.any?(
      [:kill, :activate, :interact],
      &ObjectiveRules.matches?(objective, {&1, creature_id}, groups)
    )
  end

  @doc "The creatures `ids` are ones to ask about: before `named/2` (`:hidden`) or `served?/2` (`:shown`) with the same `ids`."
  @spec note(kind(), MapSet.t(non_neg_integer())) :: :ok
  def note(kind, ids) do
    %{known: known, order: order} = kept = fresh(kind)

    case Enum.reject(ids, &is_map_key(known, &1)) do
      [] ->
        :ok

      new ->
        {known, order} =
          Enum.reduce(new, {known, order}, fn id, {known, order} ->
            {Map.put(known, id, true), Map.put(order, map_size(order), id)}
          end)

        Process.put(key(kind), %{kept | known: known, order: order})
        :ok
    end
  end

  @doc "The creatures of `ids` (noted as `:hidden`) that `objective` names."
  @spec named(map(), MapSet.t(non_neg_integer())) :: [non_neg_integer()]
  def named(objective, ids) do
    if ObjectiveRules.switched?(Map.get(objective, :id)) do
      Enum.filter(ids, &names?(objective, &1))
    else
      # (`false`: no creature ends the asking, every one is asked)
      {named, _} = ask(:hidden, objective, fn _id -> false end)
      Enum.filter(named, &MapSet.member?(ids, &1))
    end
  end

  @doc "Does `objective` name a creature of `ids` (noted as `:shown`)?"
  @spec served?(map(), MapSet.t(non_neg_integer())) :: boolean()
  def served?(objective, ids) do
    if ObjectiveRules.switched?(Map.get(objective, :id)),
      do: Enum.any?(ids, &names?(objective, &1)),
      else: :shown |> ask(objective, &MapSet.member?(ids, &1)) |> elem(1)
  end

  # The creatures the step is known to name, and whether one of them is what is looked for (`found?`). The creatures it
  # was not asked about yet are asked in order, until one is. (The step itself is the key, not its id: kept is the
  # answer of `names?/2` for this very row.)
  defp ask(kind, objective, found?) do
    %{order: order, steps: steps} = kept = kept(kind)
    {asked, named} = Map.get(steps, objective, {0, []})

    cond do
      Enum.any?(named, found?) ->
        {named, true}

      asked == map_size(order) and is_map_key(steps, objective) ->
        {named, false}

      true ->
        {asked, named, found} = ask_on(objective, order, asked, named, found?)
        Process.put(key(kind), %{kept | steps: Map.put(steps, objective, {asked, named})})
        {named, found}
    end
  end

  defp ask_on(objective, order, asked, named, found?) do
    case order do
      %{^asked => id} ->
        cond do
          not names?(objective, id) -> ask_on(objective, order, asked + 1, named, found?)
          found?.(id) -> {asked + 1, [id | named], true}
          true -> ask_on(objective, order, asked + 1, [id | named], found?)
        end

      _ ->
        {asked, named, false}
    end
  end

  defp kept(kind), do: Process.get(key(kind)) || fresh(kind)

  # What is kept, or nothing yet: also when an answer may have changed since (the moduledoc).
  defp fresh(kind) do
    made_from = made_from()

    case Process.get(key(kind)) do
      %{made_from: ^made_from} = kept when made_from != nil ->
        kept

      _ ->
        kept = %{made_from: made_from, known: %{}, order: %{}, steps: %{}}
        Process.put(key(kind), kept)
        kept
    end
  end

  # `nil` while the data is being loaded.
  defp made_from do
    with load when load != nil <- Derived.generation(),
         do:
           {load, Build.id(), Registry.owned_objectives(),
            Enum.map(@rules, & &1.module_info(:md5))}
  end

  defp key(kind), do: {__MODULE__, kind}
end
