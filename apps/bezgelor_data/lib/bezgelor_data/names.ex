defmodule BezgelorData.Names do
  @moduledoc """
  The one way to name a thing by its id.

  The data files committed to this repository carry ids, not the client's text
  (the maintainers' data map, "client text in committed files"): a creature id,
  an item id, a zone id, and for records whose name has no table id a
  `*_text_id`. The text itself is in the extracted `texts.json`; this module
  looks it up and falls back to a neutral placeholder when it is absent.

  `name/2` reads the id's own table to find its text id (`Creature2`'s
  `localizedTextIdName`, `Item2`'s, `WorldZone`'s, ...), so a caller needs to
  know only the kind and the id. `text/1` resolves a text id a record already
  holds, and `resolve/1` resolves a record's stored name reference (see
  `resolve/1`). Neither raises: without the extracted client data every call
  returns a placeholder such as `"creature 12345"`.

  Readers that once showed a name copied into a data file call `name/2` when
  they load that file (or when they show it), so the file and the display agree
  whether or not the client data is present.
  """

  alias BezgelorData.Store

  @type kind ::
          :creature
          | :item
          | :zone
          | :world
          | :path_mission
          | :affiliation
          | :housing_plug
          | :spell
          | :quest

  # kind -> {Store table, the row field holding its name text id}.
  @sources %{
    creature: {:creatures, :name_text_id},
    item: {:items, :name_text_id},
    zone: {:zones, :name_text_id},
    world: {:worlds, :localizedTextIdName},
    path_mission: {:path_missions, :localizedTextIdName},
    affiliation: {:creature_affiliations, :localizedTextIdTitle},
    housing_plug: {:housing_plug_items, :localizedTextIdName},
    spell: {:spell4_bases, :localizedTextIdName},
    quest: {:quests, :localizedTextIdTitle}
  }

  @doc """
  The English name of `id` of `kind`, or a placeholder (`"creature 12345"`)
  when the client data does not have it.
  """
  @spec name(kind(), non_neg_integer() | nil) :: String.t()
  def name(kind, id)

  def name(_kind, nil), do: ""
  def name(_kind, id) when not is_integer(id), do: ""

  def name(kind, id) do
    case text_id(kind, id) do
      nil -> placeholder(kind, id)
      text_id -> text(text_id) || placeholder(kind, id)
    end
  end

  @doc """
  The text `text_id` names, or nil when the text table has no entry (including
  when the extracted client data is absent).

  The client's plural markup (`Battery{p:Batteries}`) is removed: it is markup,
  not part of the name.
  """
  @spec text(non_neg_integer() | nil) :: String.t() | nil
  def text(nil), do: nil
  def text(0), do: nil

  def text(text_id) when is_integer(text_id) do
    case BezgelorData.get_text(text_id) do
      {:ok, value} when is_binary(value) and value != "" -> strip_markup(value)
      _ -> nil
    end
  rescue
    _ -> nil
  end

  def text(_text_id), do: nil

  # The client's in-line markup: `{p:plural}` (the key's case varies), `{s:...}`; six creature names end theirs with
  # a parenthesis ("Snowswept Yeti{p:Snowswept Yeti)").
  defp strip_markup(value), do: Regex.replace(~r/\{[pPsS]:(?:[^}]*\}|[^})]*\)$)/, value, "")

  @doc """
  The name a record holds: its `text_id` when it has one, else `fallback` (an
  own label), else nil.
  """
  @spec text_or(non_neg_integer() | nil, String.t() | nil) :: String.t() | nil
  def text_or(text_id, fallback) do
    case text(text_id) do
      nil -> fallback
      value -> value
    end
  end

  @doc """
  A stored name reference as text.

  A data file that names something stores one of:

    * `{"text_id": N}` - the client's text `N`;
    * `{"text_id": N, "note_text_id": M}` - a client name with a client
      annotation, shown as `"name (annotation)"`;
    * `{"text_id": N, "note": "..."}` - a client name with our own annotation;
    * `{"name": "...", "note_text_id": M}` - our own name (the client has no
      text for it) with a client annotation;
    * a plain string - our own text (a slug, a rule label, a citation).

  A reference whose text is missing (no client data) resolves to `nil`, so the
  caller can fall back to its own label; a plain string is returned as it is.
  """
  @spec resolve(term()) :: String.t() | nil
  def resolve(nil), do: nil
  def resolve(value) when is_binary(value), do: value

  def resolve(%{} = ref) do
    case part(ref["text_id"], ref["name"]) do
      nil ->
        nil

      name ->
        case note(ref) do
          nil -> name
          note -> "#{name} (#{note})"
        end
    end
  end

  def resolve(_value), do: nil

  defp part(text_id, _own) when is_integer(text_id), do: text(text_id)
  defp part(_text_id, own) when is_binary(own), do: own
  defp part(_text_id, _own), do: nil

  defp note(%{"note_text_id" => note_id}), do: text(note_id)
  defp note(%{"note" => note}) when is_binary(note), do: note
  defp note(_ref), do: nil

  @doc "The text id a row of `kind` names itself with, or nil."
  @spec text_id(kind(), non_neg_integer()) :: non_neg_integer() | nil
  def text_id(kind, id) when is_integer(id) do
    case Map.fetch(@sources, kind) do
      {:ok, {table, field}} ->
        case Store.get(table, id) do
          {:ok, row} -> Map.get(row, field)
          _ -> nil
        end

      :error ->
        nil
    end
  rescue
    _ -> nil
  end

  def text_id(_kind, _id), do: nil

  @doc "The kinds `name/2` knows (the data files use these)."
  @spec kinds() :: [kind()]
  def kinds, do: @sources |> Map.keys() |> Enum.sort()

  defp placeholder(kind, id), do: "#{kind} #{id}"
end
