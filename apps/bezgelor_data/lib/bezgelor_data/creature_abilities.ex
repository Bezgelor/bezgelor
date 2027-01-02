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
      the captured spells (`jabbithole_only` names the page spells left out). For some creatures of the open world
      it also holds one or two abilities with a telegraph that only the page lists, named in `from_page` (then the
      record's provenance is `derived`);
    * `jabbithole`: no capture; the ability list of the creature's archived
      Jabbithole page (collected from the retail game by Jabbithole's
      contributors; provenance `reference`, or `derived` where `unwarned` names a spell);
    * `derived`: a placed group boss no source lists: the kit spells that at least half
      of the recorded creatures of its body, race, weapon and role cast, without those
      that take too much of a player's health (docs/design/designed-values.md; the
      file's `held_back` names them and is not read here);
    * `designed`: a hand-written override; `"abilities": []` turns abilities off.

  A record can name in `unwarned` those of its `abilities` that a recording of the retail game shows it, or for an
  archived page's list another creature, cast although something of them lands with the telegraph: the world, which
  leaves such spells out, casts these.

  A record can name in `opens` the one of its `abilities` that recordings show it cast first in a fight: it comes up
  before the others.

  A record can give in `pauses` the least time in ms from one cast of an ability to its next, by Spell4 id, where
  recordings show a longer one than the general pace.

  A second file, `creature_ability_kits.json` (`tools/ground_truth/creature_ability_kits.py`),
  lists hostile creatures of the open world the first one does not have:

    * `page`: the ability list of its archived Jabbithole page, of the zones the first file
      does not cover, or of its `datacube` record in the public copy of that archive
      (provenance `reference`);
    * `kit`: spells the client names after its body or weapon and its role, which others of
      its race, weapon and role are known to cast (provenance `derived`).

  A creature with no record in either keeps its auto-attack only. Which of the listed spells
  it actually casts (auto-attacks, passives and hits with no warning are left out)
  is decided by the world (`BezgelorWorld.Zone.CreatureAbilityRotation`), which can
  see the Spell4 rows.
  """

  alias BezgelorData.DataDir

  require Logger

  @file_name "creature_abilities.json"
  @kits_file_name "creature_ability_kits.json"
  @key {__MODULE__, :index}
  @unwarned_key {__MODULE__, :unwarned}
  @opens_key {__MODULE__, :opens}
  @pauses_key {__MODULE__, :pauses}
  @sources %{
    "jabbithole" => :jabbithole,
    "ours" => :ours,
    "both" => :both,
    "derived" => :derived,
    "designed" => :designed,
    "page" => :page,
    "kit" => :kit
  }

  @type source :: :jabbithole | :ours | :both | :derived | :designed | :page | :kit

  @doc "The ability Spell4 ids listed for a Creature2 id ([] when none are known)."
  @spec spell_ids(term()) :: [pos_integer()]
  def spell_ids(creature_id) when is_integer(creature_id) do
    case Map.get(index(), creature_id) do
      {_source, ids} -> ids
      nil -> []
    end
  end

  def spell_ids(_creature_id), do: []

  @doc "The listed abilities a creature casts although something of them lands as their telegraph appears (a record's `unwarned`)."
  @spec unwarned(term()) :: [pos_integer()]
  def unwarned(creature_id), do: Map.get(cached(@unwarned_key), creature_id, [])

  @doc "The listed ability a creature casts first in a fight (a record's `opens`), or nil."
  @spec opens(term()) :: pos_integer() | nil
  def opens(creature_id), do: Map.get(cached(@opens_key), creature_id)

  @doc "The least time in ms from one cast to the next that a creature's record gives (`pauses`), by Spell4 id."
  @spec pauses(term()) :: %{pos_integer() => pos_integer()}
  def pauses(creature_id), do: Map.get(cached(@pauses_key), creature_id, %{})

  defp cached(key) do
    with nil <- :persistent_term.get(key, nil) do
      loaded = load()
      Enum.each([@unwarned_key, @opens_key, @pauses_key], &:persistent_term.put(&1, loaded[&1]))
      loaded[key]
    end
  end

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
        loaded = load()
        index = loaded[@key]
        Enum.each(loaded, fn {key, value} -> :persistent_term.put(key, value) end)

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
    :persistent_term.erase(@unwarned_key)
    :persistent_term.erase(@opens_key)
    :persistent_term.erase(@pauses_key)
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
  def build(path), do: path |> read_creatures() |> abilities()

  # The indexes by their cache key, from one read of the files. A record of the first file goes before one of the kits.
  defp load do
    creatures = read_creatures(DataDir.resolve(@file_name))
    kits = DataDir.resolve(@kits_file_name) |> read_creatures() |> abilities()

    unwarned =
      for {id, %{"unwarned" => [_ | _] = spells}} <- creatures, into: %{}, do: {to_id(id), spell4_ids(spells)}

    opens = for {id, %{"opens" => spell}} when is_integer(spell) <- creatures, into: %{}, do: {to_id(id), spell}

    pauses =
      for {id, %{"pauses" => pauses}} when is_map(pauses) <- creatures, into: %{} do
        {to_id(id), for({spell, ms} <- pauses, is_integer(ms), into: %{}, do: {to_id(spell), ms})}
      end

    %{
      @key => Map.merge(kits, abilities(creatures)),
      @unwarned_key => unwarned,
      @opens_key => opens,
      @pauses_key => pauses
    }
  end

  defp read_creatures(path) do
    case read_json(path) do
      {:ok, %{"creatures" => creatures}} when is_map(creatures) -> creatures
      _ -> %{}
    end
  end

  defp abilities(creatures) do
    for {id, %{"abilities" => abilities} = rec} when is_list(abilities) <- creatures,
        creature_id = to_id(id),
        creature_id != nil,
        into: %{},
        do: {creature_id, {Map.get(@sources, rec["source"], :designed), spell4_ids(abilities)}}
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
