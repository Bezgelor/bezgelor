defmodule BezgelorData.Loot do
  @moduledoc """
  The generated loot tables (`priv/data/loot/*.json`, written by
  `tools/loot/generate_loot_tables.py` from the client tables, `imbuements.json` apart): creature
  model families and their junk, survivalist material tiers, runecrafting
  signs, the open-world gear pool (Item2.itemSourceId 77), the loot pinata
  creatures (LootPinataInfo) and the Settler hub resource drops the archived
  Jabbithole pages record (PathSettlerHub item2IdResource00-02).

  `imbuements.json` has a generator of its own (`tools/loot/imbuement_drops.py`): the items that carry an imbuement,
  which the client gives no source. Those many creatures dropped join the gear pool; those of a rare or world boss are
  that boss's own list (`boss_items/1`). `tools/loot/veteran_imbuements.py` adds which creature of a veteran instance is
  recorded with which of them (`veteran_pieces/1`).

  Rates are not here: they are config (`BezgelorWorld.Loot.Config`), except
  the path resource drops, whose chance is the archived page's recorded share
  (count / of) and is committed with its citation.

  Loaded once into `:persistent_term` on first use (read-mostly, shared by
  every zone process); `reload/0` re-reads the files.
  """

  require Logger

  @key {__MODULE__, :tables}
  @files ~w(families materials gear pinata path meta imbuements)

  @type item :: %{
          optional(atom()) => term(),
          id: pos_integer(),
          q: pos_integer(),
          pl: non_neg_integer()
        }

  # -- families -------------------------------------------------------------------

  @doc "The family key of a Creature2ModelInfo (`\"yeti\"`, `\"humanoid\"`), or nil (objects)."
  @spec family_for_model(non_neg_integer() | nil) :: String.t() | nil
  def family_for_model(nil), do: nil
  def family_for_model(model_id), do: Map.get(tables().models, model_id)

  @doc "A family: `%{display, body, junk}`, or nil."
  @spec family(String.t() | nil) :: map() | nil
  def family(nil), do: nil
  def family(key), do: Map.get(tables().families, key)

  @doc "All families, keyed by family key."
  @spec families() :: %{String.t() => map()}
  def families, do: tables().families

  @doc "Grey junk not named after any family, for a body type (`\"beast\"`, `\"humanoid\"`...)."
  @spec generic_junk(String.t()) :: [item()]
  def generic_junk(body), do: Map.get(tables().generic_junk, body, [])

  # -- materials ------------------------------------------------------------------

  @doc "Survivalist material tiers of a kind (`\"leather\"`, `\"pelt\"`, `\"bone\"`, `\"meat\"`, ...)."
  @spec material_tiers(String.t()) :: [item()]
  def material_tiers(kind), do: Map.get(tables().materials.tiers, kind, [])

  @doc "The material kinds a body type yields (`\"beast\"` -> leather, pelt, bone, meat)."
  @spec body_materials(String.t()) :: [String.t()]
  def body_materials(body), do: Map.get(tables().materials.body_materials, body, [])

  @doc "Meats named after a family (`\"girok\"` -> Girrok Chuck ...)."
  @spec family_meat(String.t()) :: [item()]
  def family_meat(key), do: Map.get(tables().materials.family_meat, key, [])

  @doc "Runecrafting elemental signs."
  @spec signs() :: [item()]
  def signs, do: tables().materials.signs

  # -- gear ------------------------------------------------------------------------

  @doc """
  World-drop gear of `quality` whose required level is within `min..max`.
  Each item: `%{id, q, pl, rl, family, category, type, prof, class, name}`
  (`prof`: the ItemProficiency bit a class needs).
  """
  @spec gear(pos_integer(), integer(), integer()) :: [map()]
  def gear(quality, min, max) do
    by_level = Map.get(tables().gear.by_quality, quality, %{})
    Enum.flat_map(max(min, 0)..max(max, 0)//1, &Map.get(by_level, &1, []))
  end

  @doc "A class's item proficiency mask (Class.startingItemProficiencies), 0 when unknown."
  @spec class_proficiency(non_neg_integer() | nil) :: non_neg_integer()
  def class_proficiency(nil), do: 0
  def class_proficiency(class_id), do: Map.get(tables().gear.class_proficiency, class_id, 0)

  @doc """
  The ItemProficiency bit a kind of gear asks for (Item2FamilyId and Item2CategoryId), read from the gear pool, whose
  items carry it; nil for a kind the pool has nothing of.
  """
  @spec category_proficiency(non_neg_integer(), non_neg_integer()) :: non_neg_integer() | nil
  def category_proficiency(family, category),
    do: Map.get(tables().gear.category_proficiency, {family, category})

  @typedoc "Who a gear roll is for: a class id, or `{class id, faction id}`; a class alone asks nothing of the faction."
  @type looter :: non_neg_integer() | {non_neg_integer(), non_neg_integer()} | nil

  @doc """
  Can a looter use a gear item: no proficiency needed, or one its class has; and no faction asked for (`faction`,
  Item2.faction2IdRequired, a field only the items of `imbuements.json` have), or its own.
  """
  @spec usable_by?(map(), looter()) :: boolean()
  def usable_by?(%{faction: required}, {_class, faction}) when required not in [0, faction], do: false
  def usable_by?(item, {class, _faction}), do: usable_by?(item, class)
  def usable_by?(%{prof: 0}, _class), do: true
  def usable_by?(%{prof: prof}, class), do: Bitwise.band(prof, class_proficiency(class)) != 0
  def usable_by?(_item, _class), do: true

  @doc """
  The gear a rare or world boss drops from a list of its own, by Creature2 id: gear items with `n`, how often the archive
  recorded the item from it (its weight in the list). Empty for every other creature.
  """
  @spec boss_items(non_neg_integer() | nil) :: [map()]
  def boss_items(creature_id), do: Map.get(tables().boss_items, creature_id, [])

  @doc """
  The items of the gear pool above an ordinary creature's item level that Jabbithole's archived page of a veteran
  instance's creature names, by its Creature2 id. Empty for every other creature.
  """
  @spec veteran_pieces(non_neg_integer() | nil) :: [non_neg_integer()]
  def veteran_pieces(creature_id), do: Map.get(tables().veteran_pieces, creature_id, [])

  @doc "The rare and world bosses with a list of their own (`boss_items/1`) that has `item_id`."
  @spec bosses_with(non_neg_integer()) :: [non_neg_integer()]
  def bosses_with(item_id),
    do: for({creature_id, items} <- tables().boss_items, Enum.any?(items, &(&1.id == item_id)), do: creature_id) |> Enum.sort()

  @doc "A gear item by id, of the world pool or of a boss's own list, or nil."
  @spec gear_item(non_neg_integer()) :: map() | nil
  def gear_item(id), do: Map.get(tables().gear.by_id, id)

  # -- pinatas ---------------------------------------------------------------------

  @doc """
  The Creature2 a dropped item shows as (LootPinataInfo, most specific match
  first: item, type, category, family; else the generic white item pinata).
  `item` is `%{id, type_id, category_id, family_id}` (as `BezgelorData` items).
  """
  @spec pinata_creature(map()) :: non_neg_integer()
  def pinata_creature(item) do
    p = tables().pinata

    Map.get(p.by_item, item[:id]) || Map.get(p.by_type, item[:type_id]) ||
      Map.get(p.by_category, item[:category_id]) || Map.get(p.by_family, item[:family_id]) ||
      p.default
  end

  @doc """
  The money pinata for an amount of credits (copper): platinum from 100 gold,
  gold from 1 gold (10 000 copper), silver from 1 silver (100), else copper.
  """
  @spec cash_pinata_creature(non_neg_integer()) :: non_neg_integer()
  def cash_pinata_creature(amount) do
    cash = tables().pinata.cash

    cond do
      amount >= 1_000_000 -> cash["platinum"]
      amount >= 10_000 -> cash["gold"]
      amount >= 100 -> cash["silver"]
      true -> cash["copper"]
    end || tables().pinata.default
  end

  @doc "The LootPinataInfo rows (for the portal)."
  @spec pinata_rows() :: [map()]
  def pinata_rows, do: tables().pinata.rows

  # -- path resources ------------------------------------------------------------------

  @doc """
  The Settler hub resource items every hub names (`PathSettlerHub`
  item2IdResource00-02): item id -> `%{item_id, column, hubs, category, family,
  quality, provenance, basis, sources}`. `sources` are the Creature2 ids the
  archived Jabbithole pages show dropping it.
  """
  @spec path_resource_items() :: %{non_neg_integer() => map()}
  def path_resource_items, do: tables().path.items

  @doc "The path resource item row of an Item2 id, or nil."
  @spec path_resource_item(non_neg_integer()) :: map() | nil
  def path_resource_item(item_id), do: Map.get(tables().path.items, item_id)

  @doc """
  The path resource drops of a Creature2 id: `[%{item_id, count, of, chance,
  category, family, quality, provenance, basis}]`, `chance` the archived page's
  recorded share (count / of). Empty when no archived page lists one for the
  creature.
  """
  @spec path_resource_drops(non_neg_integer() | nil) :: [map()]
  def path_resource_drops(nil), do: []
  def path_resource_drops(creature_id), do: Map.get(tables().path.by_creature, creature_id, [])

  @doc "The path resource items no archived page lists as a drop (the archive has no source for them)."
  @spec path_resources_unplaced() :: [non_neg_integer()]
  def path_resources_unplaced, do: tables().path.unplaced

  @doc "The generator's meta (version, source checksums, counts)."
  @spec meta() :: map()
  def meta, do: tables().meta

  # -- loading -----------------------------------------------------------------------

  @doc "Re-read the loot files."
  @spec reload() :: :ok
  def reload do
    :persistent_term.put(@key, load())
    :ok
  end

  defp tables do
    case :persistent_term.get(@key, nil) do
      nil ->
        tables = load()
        :persistent_term.put(@key, tables)
        tables

      tables ->
        tables
    end
  end

  defp load do
    dir = Application.app_dir(:bezgelor_data, "priv/data/loot")

    raw =
      Map.new(@files, fn name ->
        path = Path.join(dir, name <> ".json")

        data =
          case File.read(path) do
            {:ok, binary} ->
              Jason.decode!(binary)

            {:error, reason} ->
              Logger.warning("[Loot] #{path} not loaded: #{inspect(reason)}")
              %{}
          end

        {name, data}
      end)

    families = raw["families"]
    materials = raw["materials"]
    gear = raw["gear"]
    pinata = raw["pinata"]

    imbuements = raw["imbuements"]

    boss_items =
      Map.new(Map.get(imbuements, "bosses", %{}), fn {creature, %{"items" => items}} ->
        {String.to_integer(creature), Enum.map(items, &named(atomize(&1)))}
      end)

    gear_items = Enum.map(Map.get(gear, "items", []) ++ Map.get(imbuements, "world", []), &named(atomize(&1)))

    veteran_pieces =
      Map.new(Map.get(imbuements, "veteran", %{}), fn {creature, items} -> {String.to_integer(creature), items} end)

    %{
      veteran_pieces: veteran_pieces,
      models:
        Map.new(Map.get(families, "models", %{}), fn {k, v} -> {String.to_integer(k), v} end),
      families:
        Map.new(Map.get(families, "families", %{}), fn {k, f} ->
          {k,
           %{
             display: f["display"],
             body: f["body"],
             junk: Enum.map(f["junk"], &named(atomize(&1)))
           }}
        end),
      generic_junk:
        Map.new(Map.get(families, "generic_junk", %{}), fn {k, v} ->
          {k, Enum.map(v, &named(atomize(&1)))}
        end),
      materials: %{
        tiers:
          Map.new(Map.get(materials, "tiers", %{}), fn {k, v} ->
            {k, Enum.map(v, &named(atomize(&1)))}
          end),
        family_meat:
          Map.new(Map.get(materials, "family_meat", %{}), fn {k, v} ->
            {k, Enum.map(v, &named(atomize(&1)))}
          end),
        signs: Enum.map(Map.get(materials, "signs", []), &named(atomize(&1))),
        body_materials: Map.get(materials, "body_materials", %{})
      },
      gear: %{
        class_proficiency:
          Map.new(Map.get(gear, "class_proficiency", %{}), fn {k, v} ->
            {String.to_integer(k), v}
          end),
        category_proficiency:
          Map.new(Map.get(gear, "items", []), &{{&1["family"], &1["category"]}, &1["prof"]}),
        by_quality:
          gear_items
          |> Enum.group_by(& &1.q)
          |> Map.new(fn {q, items} -> {q, Enum.group_by(items, & &1.rl)} end),
        by_id: Map.merge(Map.new(for {_, l} <- boss_items, i <- l, do: {i.id, i}), Map.new(gear_items, &{&1.id, &1}))
      },
      boss_items: boss_items,
      pinata: pinata_index(pinata),
      path: path_index(raw["path"]),
      meta: Map.get(raw, "meta", %{})
    }
  end

  defp path_index(path) do
    items =
      Map.new(Map.get(path, "items", %{}), fn {k, v} ->
        {String.to_integer(k), atomize(v)}
      end)

    by_creature =
      Map.new(Map.get(path, "creatures", %{}), fn {k, rows} ->
        {String.to_integer(k), Enum.map(rows, &atomize/1)}
      end)

    %{
      items: items,
      by_creature: by_creature,
      unplaced: Map.get(path, "unplaced", [])
    }
  end

  defp pinata_index(pinata) do
    rows = Enum.map(Map.get(pinata, "rows", []), &atomize/1)

    # The lowest row id wins where several rows share a key.
    index = fn field ->
      rows
      |> Enum.filter(&(Map.get(&1, field, 0) > 0 and only?(&1, field)))
      |> Enum.sort_by(& &1.id, :desc)
      |> Map.new(&{Map.fetch!(&1, field), &1.creature_id})
    end

    %{
      rows: rows,
      by_item: index.(:item_id),
      by_type: index.(:type),
      by_category: index.(:category),
      by_family: index.(:family),
      cash: Map.get(pinata, "cash", %{}),
      default: Map.get(pinata, "default", 0)
    }
  end

  # A row keyed by `field` alone, or by `field` plus coarser keys (a type row
  # that also names its category and family still matches on the type).
  defp only?(row, :item_id), do: row.item_id > 0
  defp only?(row, :type), do: row.item_id == 0
  defp only?(row, :category), do: row.item_id == 0 and row.type == 0
  defp only?(row, :family), do: row.item_id == 0 and row.type == 0 and row.category == 0

  defp atomize(map) when is_map(map), do: Map.new(map, fn {k, v} -> {String.to_atom(k), v} end)

  # The committed tables carry the item id; its name comes from the client's
  # text at load (BezgelorData.Names). The id is enough when the text is absent.
  defp named(%{id: id} = item), do: Map.put(item, :name, BezgelorData.Names.name(:item, id))
end
