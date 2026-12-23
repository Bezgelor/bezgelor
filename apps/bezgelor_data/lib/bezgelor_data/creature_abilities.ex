defmodule BezgelorData.CreatureAbilities do
  @moduledoc """
  The combat abilities of a Creature2 beyond its auto-attack: the Spell4 ids an
  unscripted creature casts in a fight (`BezgelorWorld.Zone.CreatureCombat`).

  The client tables do not say which spells a creature casts (Creature2Action has
  no cast action, and NexusForever has none either; docs/research/2026-10-10-spell-effects.md),
  so the lists are data of our own: `creature_abilities.json` in `priv/data` (or the
  extracted data directory, `BezgelorData.DataDir.resolve/1`), read once and cached.
  `tools/ground_truth/creature_abilities.py` builds it by Creature2 id and Spell4 id
  (ids only) from two sources and a rule, and each record names its `source`:

    * `ours`: spells seen cast in combat in retail packet captures by
      quanticascience (pull request #429; provenance `reference` on their account),
      for a creature no page lists;
    * `both`: captured, and a Jabbithole page lists the creature too: the list is
      the captured spells only (`jabbithole_only` names the page spells left out);
    * `jabbithole`: no capture; the ability list of the creature's archived
      Jabbithole page (collected from the retail game by Jabbithole's
      contributors; provenance `reference`);
    * `derived`: a placed group boss no source lists: the kit spells that at least half
      of the recorded creatures of its body, race, weapon and role cast, without those
      that take too much of a player's health (docs/design/designed-values.md; the
      file's `held_back` names them and is not read here);
    * `designed`: a hand-written override; `"abilities": []` turns abilities off.

  A creature with no record keeps its auto-attack only. Which of the listed spells
  it actually casts (auto-attacks, passives and hits with no warning are left out)
  is decided by the world (`BezgelorWorld.Zone.CreatureAbilityRotation`), which can
  see the Spell4 rows.
  """

  alias BezgelorData.DataDir

  require Logger

  @file_name "creature_abilities.json"
  @key {__MODULE__, :index}
  @sources %{
    "jabbithole" => :jabbithole,
    "ours" => :ours,
    "both" => :both,
    "derived" => :derived,
    "designed" => :designed
  }

  @type source :: :jabbithole | :ours | :both | :derived | :designed

  @doc "The ability Spell4 ids listed for a Creature2 id ([] when none are known)."
  @spec spell_ids(term()) :: [pos_integer()]
  def spell_ids(creature_id) when is_integer(creature_id) do
    case Map.get(index(), creature_id) do
      {_source, ids} -> ids
      nil -> []
    end
  end

  def spell_ids(_creature_id), do: []

  @doc "Where a creature's list came from (`t:source/0`), or nil."
  @spec source(term()) :: source() | nil
  def source(creature_id) do
    case Map.get(index(), creature_id) do
      {source, _ids} -> source
      nil -> nil
    end
  end

  @doc "How many creatures have a list, by source."
  @spec counts() :: %{source() => non_neg_integer()}
  def counts do
    index()
    |> Map.values()
    |> Enum.frequencies_by(fn {source, _ids} -> source end)
  end

  @doc "The cached index `%{creature_id => {source, [spell4_id]}}`, built on first use."
  @spec index() :: %{non_neg_integer() => {source(), [pos_integer()]}}
  def index do
    case :persistent_term.get(@key, nil) do
      nil ->
        index = build(DataDir.resolve(@file_name))
        :persistent_term.put(@key, index)

        Logger.info(
          "[CreatureAbilities] ability lists for #{map_size(index)} creatures " <>
            inspect(counts())
        )

        index

      index ->
        index
    end
  end

  @doc "Drops the cache (the file is read again on next use)."
  @spec reload() :: :ok
  def reload do
    :persistent_term.erase(@key)
    :ok
  end

  @doc "Replaces the cached index (tests); `reload/0` goes back to the file."
  @spec put_index(%{non_neg_integer() => {source(), [pos_integer()]}}) :: :ok
  def put_index(index) when is_map(index), do: :persistent_term.put(@key, index)

  @doc """
  Builds the index from a `creature_abilities.json` (a missing file gives `%{}`):
  `{"creatures": {"<creature2 id>": {"abilities": [spell4 ids], "source": ...}}}`.
  A record with an unknown or missing `source` counts as `designed`; an empty
  list is kept (it turns abilities off).
  """
  @spec build(String.t()) :: %{non_neg_integer() => {source(), [pos_integer()]}}
  def build(path) do
    with {:ok, %{"creatures" => creatures}} when is_map(creatures) <- read_json(path) do
      for {id, %{"abilities" => abilities} = rec} when is_list(abilities) <- creatures,
          creature_id = to_id(id),
          creature_id != nil,
          into: %{},
          do: {creature_id, {Map.get(@sources, rec["source"], :designed), spell4_ids(abilities)}}
    else
      _ -> %{}
    end
  end

  defp read_json(path) do
    with true <- File.exists?(path),
         {:ok, body} <- File.read(path),
         {:ok, doc} <- Jason.decode(body) do
      {:ok, doc}
    else
      false ->
        :missing

      error ->
        Logger.warning("[CreatureAbilities] could not read #{path}: #{inspect(error)}")
        :error
    end
  end

  defp spell4_ids(list) do
    list
    |> Enum.filter(&(is_integer(&1) and &1 > 0))
    |> Enum.uniq()
  end

  defp to_id(id) when is_integer(id) and id > 0, do: id

  defp to_id(id) when is_binary(id) do
    case Integer.parse(id) do
      {n, ""} when n > 0 -> n
      _ -> nil
    end
  end

  defp to_id(_), do: nil
end
