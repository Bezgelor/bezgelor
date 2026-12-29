defmodule BezgelorData.AmbientEmotes do
  @moduledoc """
  The emotes a creature plays on its own while it is not fighting (a guard's
  salute, a vendor's wave), per Creature2 id, from
  `priv/data/creature_ambient_emotes.json`: `gap_ms`, the usual time between
  two of them, and `emotes`, `[emote_id, weight]` pairs (Emotes). A creature
  without an entry plays none. Read once.

  Those are recorded. People nobody recorded have the gestures of people like them, by our choice, from
  `priv/data/creature_gestures.json` (`tools/ambient_gestures/generate.py`). Their entry has a third key, `within`: they play
  only while they stand, and only for the players that many metres near. A recorded entry goes before one of ours.
  """

  require Logger

  @file_name "creature_ambient_emotes.json"
  @ours "creature_gestures.json"

  @type entry :: %{
          required(:gap_ms) => pos_integer(),
          required(:emotes) => [{pos_integer(), pos_integer()}],
          optional(:within) => pos_integer()
        }

  @doc "`%{gap_ms: ms, emotes: [{emote_id, weight}]}` for a Creature2 id, with `within: metres` when it is ours, or nil."
  @spec get(non_neg_integer() | nil) :: entry() | nil
  def get(creature_id) when is_integer(creature_id), do: Map.get(all(), creature_id)
  def get(_creature_id), do: nil

  @doc "Every entry, by Creature2 id."
  @spec all() :: %{non_neg_integer() => entry()}
  def all do
    case :persistent_term.get({__MODULE__, :all}, nil) do
      nil ->
        all = load()
        :persistent_term.put({__MODULE__, :all}, all)
        all

      all ->
        all
    end
  end

  defp load, do: from(read(@file_name), read(@ours))

  # The entries of the two files as they were read. A row that isn't right is left out with a line in the log.
  @doc false
  # Public for the tests.
  def from(recorded, ours) do
    rows =
      case recorded do
        {:ok, %{"creature_ambient_emotes" => %{} = rows}} -> rows
        _ -> %{}
      end

    for {id, row} <- rows,
        {creature, ""} <- [Integer.parse(id)],
        entry = entry(row, @file_name, id),
        into: ours(ours),
        do: {creature, entry}
  end

  # Ours: a few pools, and the creatures of each.
  defp ours({:ok, %{"range_m" => range, "pools" => %{} = pools, "creatures" => %{} = creatures}})
       when is_integer(range) and range > 0 do
    for {pool, ids} <- creatures,
        entry = entry(pools[pool], @ours, pool),
        id <- ids(ids, pool),
        into: %{} do
      {id, Map.put(entry, :within, range)}
    end
  end

  defp ours(_file) do
    Logger.warning(
      "[AmbientEmotes] #{@ours} can't be read: people without a recording stand still"
    )

    %{}
  end

  defp ids(ids, pool) do
    {good, bad} = ids |> List.wrap() |> Enum.split_with(&is_integer/1)

    if bad != [],
      do:
        Logger.warning(
          "[AmbientEmotes] #{@ours}: no creatures of #{inspect(pool)}: #{inspect(bad, limit: 5)}"
        )

    good
  end

  defp entry(row, file, name) do
    with nil <- entry(row) do
      Logger.warning("[AmbientEmotes] #{file}: no emotes for #{inspect(name)}")
      nil
    end
  end

  defp entry(%{"gap_ms" => gap, "emotes" => emotes})
       when is_integer(gap) and gap > 0 and is_list(emotes) do
    pairs = for [e, w] <- emotes, is_integer(e) and is_integer(w) and w > 0, do: {e, w}
    if pairs != [], do: %{gap_ms: gap, emotes: pairs}
  end

  defp entry(_row), do: nil

  defp read(name) do
    with {:ok, body} <- File.read(Path.join(:code.priv_dir(:bezgelor_data), "data/" <> name)),
         do: Jason.decode(body)
  end
end
