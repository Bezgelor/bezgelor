defmodule BezgelorData.AchievementIndex do
  @moduledoc """
  Achievements indexed by what advances them, so an event finds its
  achievements without scanning all 4,943 (`persistent_term`: read-mostly,
  built once when the game data loads).

  Only player achievements (not `AchievementFlags.Guild`) whose type is
  implemented (`BezgelorData.AchievementTypes`) are indexed, but for those
  retail withdrew (`AchievementTypes.retired?/1`). An index entry is

      %{def: definition, row: checklist_row | nil}

  where `definition` is

      %{id, type_id, kind, style, alt, object_id, object_id_alt, value, points,
        title_id, prerequisite_ids, checklist: [row]}

  and a checklist `row` is `%{bit, object_id, object_id_alt, prerequisite_ids}`.
  Keys are `{kind, object_id}`, or `{kind, :any}` for counters that match
  every event of their kind. Checklist rows with no object id (script-driven)
  are not indexed; the achievement can then never complete, as in NexusForever.
  """

  require Logger

  alias BezgelorData.{AchievementTypes, Store}

  @key {__MODULE__, :index}
  @defs_key {__MODULE__, :defs}
  @guild_key {__MODULE__, :guild_index}
  @guild_defs_key {__MODULE__, :guild_defs}
  @checklists_key {__MODULE__, :checklists}
  @realm_firsts_key {__MODULE__, :realm_firsts}

  @type definition :: map()
  @type entry :: %{def: definition(), row: map() | nil}

  @doc "Build the index from the loaded achievement tables."
  @spec build_index() :: :ok
  def build_index do
    checklists =
      Store.list(:achievement_checklists)
      |> Enum.group_by(& &1.achievementId)

    defs =
      for a <- Store.list(:achievements),
          band(a.flags, AchievementTypes.guild_flag()) == 0,
          not AchievementTypes.retired?(a.id),
          type = AchievementTypes.info(a.achievementTypeId),
          do: definition(a, type, Map.get(checklists, a.id, []))

    index =
      Enum.reduce(defs, %{}, fn definition, acc ->
        definition
        |> entries()
        |> Enum.reduce(acc, fn {key, entry}, acc ->
          Map.update(acc, key, [entry], &[entry | &1])
        end)
      end)
      |> Map.new(fn {key, entries} -> {key, Enum.reverse(entries)} end)

    :persistent_term.put(@checklists_key, checklists)
    :persistent_term.put(@key, index)
    :persistent_term.put(@defs_key, Map.new(defs, &{&1.id, &1}))
    Logger.debug("[Achievements] indexed #{length(defs)} achievements under #{map_size(index)} keys")
    build_guild_index(checklists)
    :persistent_term.put(@realm_firsts_key, build_realm_firsts())
    :ok
  end

  # A "Realm First" (type 116) names in `objectId` the achievement whose first completion on the realm it is for.
  defp build_realm_firsts do
    for a <- Store.list(:achievements), a.achievementTypeId == 116, a.objectId != 0, reduce: %{} do
      acc -> Map.update(acc, a.objectId, [a.id], &Enum.sort([a.id | &1]))
    end
  end

  # The guild achievements members' events advance (`AchievementTypes.guild_info/1`).
  defp build_guild_index(checklists) do
    defs =
      for a <- Store.list(:achievements),
          band(a.flags, AchievementTypes.guild_flag()) != 0,
          type = AchievementTypes.guild_info(a.achievementTypeId),
          do: definition(a, type, Map.get(checklists, a.id, []))

    index =
      Enum.reduce(defs, %{}, fn definition, acc ->
        definition
        |> entries()
        |> Enum.reduce(acc, fn {key, entry}, acc -> Map.update(acc, key, [entry], &[entry | &1]) end)
      end)
      |> Map.new(fn {key, entries} -> {key, Enum.reverse(entries)} end)

    :persistent_term.put(@guild_key, index)
    :persistent_term.put(@guild_defs_key, Map.new(defs, &{&1.id, &1}))
    :ok
  end

  @doc "The definition of an implemented guild achievement."
  @spec guild_definition(non_neg_integer()) :: definition() | nil
  def guild_definition(achievement_id), do: Map.get(:persistent_term.get(@guild_defs_key, %{}), achievement_id)

  @doc "Entries a member's event advances for the guild (`lookup/2` over the guild achievements)."
  @spec guild_lookup(atom(), non_neg_integer()) :: [entry()]
  def guild_lookup(kind, object_id) do
    index = :persistent_term.get(@guild_key, %{})
    Map.get(index, {kind, object_id}, []) ++ Map.get(index, {kind, :any}, [])
  end

  @doc "Number of implemented guild achievements."
  @spec guild_count() :: non_neg_integer()
  def guild_count, do: map_size(:persistent_term.get(@guild_defs_key, %{}))

  @doc """
  Entries that an event of `kind` about `object_id` can advance: those indexed
  under the exact object plus the counters that match any object.
  """
  @spec lookup(atom(), non_neg_integer()) :: [entry()]
  def lookup(kind, object_id) do
    index = index()
    Map.get(index, {kind, object_id}, []) ++ Map.get(index, {kind, :any}, [])
  end

  @doc """
  The object ids achievements of `kind` are keyed by (the objective
  prerequisites the salvage achievements count items for, say).
  """
  @spec object_ids(atom()) :: [non_neg_integer()]
  def object_ids(kind) do
    for {{^kind, id}, _} <- index(), is_integer(id), do: id
  end

  @doc "The definition of an indexed (implemented, player) achievement."
  @spec definition(non_neg_integer()) :: definition() | nil
  def definition(achievement_id), do: Map.get(defs(), achievement_id)

  @doc "The \"Realm First\" achievements (type 116) for the first completion of `achievement_id` on the realm."
  @spec realm_firsts(non_neg_integer()) :: [non_neg_integer()]
  def realm_firsts(achievement_id), do: Map.get(:persistent_term.get(@realm_firsts_key, %{}), achievement_id, [])

  @doc "Number of indexed achievements."
  @spec count() :: non_neg_integer()
  def count, do: map_size(defs())

  @doc "All indexed definitions."
  @spec all() :: [definition()]
  def all, do: Map.values(defs())

  @doc "Definition of any player achievement row, whether or not its type is implemented (admin grants)."
  @spec definition_for_row(map()) :: definition()
  def definition_for_row(a) do
    type = AchievementTypes.info(a.achievementTypeId) || %{kind: nil, style: nil, zero: :skip, alt: :equal}
    definition(a, type, checklist_rows(a.id))
  end

  defp index, do: :persistent_term.get(@key, %{})
  defp defs, do: :persistent_term.get(@defs_key, %{})

  # The rows by achievement, kept by `build_index/0`.
  defp checklist_rows(achievement_id),
    do: Map.get(:persistent_term.get(@checklists_key, %{}), achievement_id, [])

  defp definition(a, type, checklist) do
    {kind, object_id} = object(a, type)

    %{
      id: a.id,
      type_id: a.achievementTypeId,
      kind: kind,
      style: if(checklist != [] and type.style not in [:reach, :total, :checklist_count], do: :checklist, else: type.style),
      alt: type.alt,
      zero: type.zero,
      told: Map.get(type, :told),
      object_id: object_id,
      object_id_alt: a.objectIdAlt,
      value: a.value,
      points: AchievementTypes.points_for_enum(a.achievementPointEnum),
      title_id: a.characterTitleId,
      flags: a.flags,
      prerequisite_ids: prerequisites([a.prerequisiteId, a.prerequisiteIdServer]),
      checklist:
        checklist
        |> Enum.map(fn c ->
          %{
            bit: c.bit,
            object_id: c.objectId,
            object_id_alt: c.objectIdAlt,
            prerequisite_ids: prerequisites([c.prerequisiteId, c.prerequisiteIdAlt])
          }
        end)
        |> Enum.sort_by(& &1.bit)
    }
  end

  # The event an achievement listens for and what it is matched against (`AchievementTypes`)
  defp object(%{prerequisiteIdObjective: id}, %{kind: kind, object: :objective_prerequisite}),
    do: {kind, id}

  defp object(%{objectId: 0, prerequisiteIdObjective: id}, %{without_object: kind})
       when id not in [0, nil],
       do: {kind, id}

  defp object(a, %{kind: kind}), do: {kind, a.objectId}

  defp prerequisites(ids), do: ids |> Enum.reject(&(&1 in [0, nil])) |> Enum.uniq()

  # {key, entry} pairs for one definition
  defp entries(%{style: style, kind: kind, checklist: rows} = definition) when style in [:checklist, :checklist_count] do
    for row <- rows, row.object_id != 0 or row.object_id_alt != 0 do
      key = if row.object_id == 0, do: {kind, :any}, else: {kind, row.object_id}
      {key, %{def: definition, row: row}}
    end
  end

  defp entries(%{kind: kind, zero: zero, object_id: object_id} = definition) do
    key =
      cond do
        object_id != 0 -> {kind, object_id}
        zero == :any -> {kind, :any}
        zero == :exact -> {kind, 0}
        true -> nil
      end

    if key, do: [{key, %{def: definition, row: nil}}], else: []
  end

  defp band(a, b), do: Bitwise.band(a, b)
end
