defmodule BezgelorProtocol.Customization do
  @moduledoc """
  A character's look (customization label and value pairs, ClientCharacterCreate): what
  a body can pick (`pickable/3`) and what a look looks like (`visuals/5`). Creation, the
  character list, starter characters and the stylist all use these two, through one
  `index/3` per race, sex and faction built once for the request (`pickable/1`,
  `visuals/3`, `normalize/3`, `index_labels/3`; `repair_all/1` builds one per body of the
  list).

  **The index** (the client's, decompiled client: BuildCustomizationIndex,
  PickCustomizationDisplays, SetLookLabel): the CharacterCustomization rows of the race and
  sex that are enabled (flag 0x2 Enabled set, 0x1 Disabled clear) and draw a body slot
  (ItemSlot), and whose labels are all of no faction or of the character's faction
  (CharacterCustomizationLabel faction2Id: Human faces 21 and 22, hair 23 and 24, and the
  like). Race 0's rows are not in it: the client never draws or offers them for a race. A
  label 0 in a row means no label, whatever its value. (The 8 rows with flags 6, the race
  rows, draw no body slot; the label-free rows are all disabled.)

  **What a body can pick** (`pickable/3`): for each label of the index, the values its rows
  name. This is the creation screen's list: in game an Aurin woman is offered 10 hair colours
  (her rows' 1-10, not race 0's 1-11), and a Mordesh woman's 8th face is value 9 (her face 8
  rows are disabled). Values only disabled rows name are never offered (Human skin 101 and
  102, face 100: NPC looks), nor values only race 0's rows name (a Mordesh man's skin
  colour 4).

  **What a look looks like** (`visuals/5`): for each body slot, of the index's rows whose
  labels and values are all in the look, the one with the most labels, then the first in
  the table. A slot no row matches is left out, as the client leaves it out (an Aurin man's
  face 9 has no eye rows, ItemSlot 26, whatever the eye colour). In game (2026-12-20):

    * an Aurin man's ears (ItemSlot 27) have a row for the ear style alone and one for each
      ear style and hair colour: the client draws the second, matching the hair;
    * a Mordesh man with hair style 1 and hair colour 8 has no scalp when drawn with race 0's
      row for that pair (display 238), which has more labels than his own; the creation
      screen shows his own hair style 1 row (display 5370), a bald head.

  **Kept to the list (designed):** a value outside the body's list is replaced by the lowest
  value the list holds for that label (the first option of the creation screen's list), at
  creation and, for characters stored before, when the character list is built. The bones are
  never changed.

  **Only the index's labels are stored** (`index_labels/3`): the client never sends a label
  its index does not have, as far as traced. Its look starts as the first value of every
  label of the index (0x140030e30), and `SetLookLabel` (0x1400310b0) returns without storing
  a label the index lacks, one of the other faction, or a value the label does not list; its
  three callers (that reset, a loop at 0x140031b59 and a tail call at 0x14002ed1c) all go
  through those checks. Not traced: other writers of the look's label map, and the copy of
  the look into the creation and stylist messages. Creation leaves such a label out, and so
  does the stylist (`BezgelorWorld.Appearance.Stylist`, which still refuses one of the other
  faction). A character stored with one before (v1.2.6's starter characters had race 0's and
  the other faction's labels) keeps it
  until its next stylist save: the character list leaves it as it is (`normalize/3` keeps a
  label the index does not have as sent), and no row draws from it.

  Clients do send values outside the list: on 2026-12-03 the live realm held 24 characters
  of every race with one, for example Skin Color 19 where an Aurin woman has 1 to 10, Hair
  Color 115 or 182 where she has 1 to 10, Body Type 101 to 110. The creation screen accepts
  appearance codes typed or pasted in (`SetBySliderCodes`); how such a code reaches values
  outside the table is not traced. A value no row names leaves its slots out: players saw a
  black, faceless character with no ears, and a bald one. A Mordesh man stored with skin
  colour 4 (a value only race 0's rows name, which v1.2.6 kept) has, in game on 2026-12-21,
  an untextured grey head with blank eyes in the character list and the world, and the
  client's stylist shows one face and fills the chat with CharacterCustomization script
  errors. NexusForever refuses the creation (`CustomisationManager.Validate`, CreateFailed);
  the player then has no way to tell which option is wrong.

  **Redrawn (designed):** the character list also redraws a stored look whose visuals differ
  from what `visuals/5` gives its values (characters stored before a fix to the drawing, such
  as v1.2.6's Aurin men's ears), and saves it.

  **No rows, no judgement (designed):** a body without a single row in its index is one the
  client tables say nothing about, as when CharacterCustomization is missing or still loading.
  Its look is stored as sent at creation, and the character list leaves it as it is.
  """

  import Bitwise

  alias BezgelorData.Store
  alias BezgelorDb.Characters

  require Logger

  @typedoc "A replaced value: `{label, sent, kept}`."
  @type fix :: {non_neg_integer(), non_neg_integer(), non_neg_integer()}

  @typedoc """
  What a stored look becomes (`changes/2`): the values and visuals saved, the values replaced
  and the slots drawn otherwise, `{slot, stored, drawn}` (nil where a side has none).
  """
  @type changes :: %{
          values: [non_neg_integer()],
          visuals: [map()],
          fixes: [fix()],
          redrawn: [{term(), term(), term()}]
        }

  # CharacterCustomization flags (the client's): 0x1 Disabled, 0x2 Enabled, 0x4 Race.
  @disabled 0x1
  @enabled 0x2

  @typedoc """
  A race, sex and faction's index (`index/3`): its rows as `{slot, display, label count,
  pairs}` in table order, and what it can pick. Built for one request (a character list, a
  creation, a stylist save) and passed to `pickable/1`, `visuals/3` and `normalize/3`; never
  kept beyond it.
  """
  @opaque index :: %{
            rows: [
              {non_neg_integer(), non_neg_integer(), pos_integer(),
               [{non_neg_integer(), non_neg_integer()}]}
            ],
            pickable: %{non_neg_integer() => [non_neg_integer()]}
          }

  @doc """
  The index of a race, sex and faction (see the moduledoc), for `pickable/1`, `visuals/3`
  and `normalize/3`. Build it once per request and pass it on.
  """
  @spec index(non_neg_integer(), non_neg_integer(), non_neg_integer()) :: index()
  def index(race, sex, faction) do
    raw = for row <- Store.customization_rows(race, sex), do: {row, pairs(row)}

    # Each label's faction looked up once, not once per row that names it.
    factions =
      for({_row, pairs} <- raw, {label, _value} <- pairs, uniq: true, do: label)
      |> Map.new(&{&1, Store.customization_label_faction(&1)})

    rows =
      for {row, pairs} <- raw,
          flags = Map.get(row, :flags, 0),
          band(flags, @enabled) != 0 and band(flags, @disabled) == 0,
          Map.get(row, :itemSlotId, 0) != 0,
          Enum.all?(pairs, fn {label, _} -> Map.fetch!(factions, label) in [0, faction] end),
          do: {row.itemSlotId, row.itemDisplayId, length(pairs), pairs}

    %{rows: rows, pickable: values_by_label(rows)}
  end

  @doc """
  What a race, sex and faction can pick, by label: `%{label => [value]}`, sorted (see the
  moduledoc). A label the index does not have is absent.
  """
  @spec pickable(non_neg_integer(), non_neg_integer(), non_neg_integer()) :: %{
          non_neg_integer() => [non_neg_integer()]
        }
  def pickable(race, sex, faction), do: pickable(index(race, sex, faction))

  @doc "`pickable/3` from an index built with `index/3`."
  @spec pickable(index()) :: %{non_neg_integer() => [non_neg_integer()]}
  def pickable(%{pickable: pickable}), do: pickable

  @doc """
  The body visuals of a race, sex and faction's look (see the moduledoc):
  `[%{slot: item_slot, display_id: id}]`, one per slot.
  """
  @spec visuals(
          non_neg_integer(),
          non_neg_integer(),
          non_neg_integer(),
          [non_neg_integer()],
          [non_neg_integer()]
        ) :: [map()]
  def visuals(race, sex, faction, labels, values),
    do: visuals(index(race, sex, faction), labels, values)

  @doc "`visuals/5` from an index built with `index/3`."
  @spec visuals(index(), [non_neg_integer()], [non_neg_integer()]) :: [map()]
  def visuals(%{rows: rows}, labels, values) do
    look = Map.new(Enum.zip(labels, values))

    # {slot => {label count, display}} and the slots in the order their first row came; on an
    # equal count the earlier row stays.
    {drawn, order} =
      Enum.reduce(rows, {%{}, []}, fn {slot, display, count, pairs}, {drawn, order} = acc ->
        if pairs != [] and
             Enum.all?(pairs, fn {label, value} -> Map.get(look, label) == value end) do
          case Map.fetch(drawn, slot) do
            {:ok, {best, _display}} when best >= count ->
              acc

            {:ok, _} ->
              {Map.put(drawn, slot, {count, display}), order}

            :error ->
              {Map.put(drawn, slot, {count, display}), [slot | order]}
          end
        else
          acc
        end
      end)

    order
    |> Enum.reverse()
    |> Enum.map(fn slot -> %{slot: slot, display_id: elem(drawn[slot], 1)} end)
  end

  @doc """
  The values to keep for `labels`/`values` of a race, sex and faction, and the replacements
  made. Values and labels stay in the order given.
  """
  @spec normalize(
          non_neg_integer(),
          non_neg_integer(),
          non_neg_integer(),
          [non_neg_integer()],
          [non_neg_integer()]
        ) :: {[non_neg_integer()], [fix()]}
  def normalize(race, sex, faction, labels, values) when is_list(labels) and is_list(values),
    do: normalize(index(race, sex, faction), labels, values)

  @doc "`normalize/5` from an index built with `index/3`."
  @spec normalize(index(), [non_neg_integer()], [non_neg_integer()]) ::
          {[non_neg_integer()], [fix()]}
  def normalize(%{pickable: allowed}, labels, values)
      when is_list(labels) and is_list(values) do
    {kept, fixes} =
      labels
      |> Enum.zip(values)
      |> Enum.map_reduce([], fn {label, value}, fixes ->
        case Map.get(allowed, label) do
          [first | _] = list ->
            if value in list, do: {value, fixes}, else: {first, [{label, value, first} | fixes]}

          _ ->
            {value, fixes}
        end
      end)

    # Values without a label (a longer list than the labels) are kept as they are.
    {kept ++ Enum.drop(values, length(labels)), Enum.reverse(fixes)}
  end

  @doc """
  The pairs of `labels`/`values` whose label the index has, and the labels left out:
  `{labels, values, left_out}`, in the order given (see the moduledoc). The lists must be as
  long as each other. An index without rows leaves nothing out.
  """
  @spec index_labels(index(), [non_neg_integer()], [non_neg_integer()]) ::
          {[non_neg_integer()], [non_neg_integer()], [non_neg_integer()]}
  def index_labels(%{rows: []}, labels, values)
      when is_list(labels) and is_list(values) and length(labels) == length(values),
      do: {labels, values, []}

  def index_labels(%{pickable: pickable}, labels, values)
      when is_list(labels) and is_list(values) and length(labels) == length(values) do
    {kept, left_out} =
      labels
      |> Enum.zip(values)
      |> Enum.split_with(fn {label, _value} -> Map.has_key?(pickable, label) end)

    {kept_labels, kept_values} = Enum.unzip(kept)
    {kept_labels, kept_values, Enum.map(left_out, &elem(&1, 0))}
  end

  @doc """
  A stored character whose look holds a value its body cannot pick, or whose stored visuals
  are not those `visuals/5` gives its look, gets the kept values and their visuals, saved;
  any other character, one with no labels, and one whose body has no rows in the client
  tables, is returned as it is. A failed save is logged and the character returned unchanged.
  """
  @spec repair(map()) :: map()
  def repair(character), do: hd(repair_all([character]))

  @doc """
  `repair/1` for each of `characters` (the character list), building each race, sex and
  faction's index once for the list.
  """
  @spec repair_all([map()]) :: [map()]
  def repair_all(characters) when is_list(characters) do
    {repaired, _indexes} =
      Enum.map_reduce(characters, %{}, fn
        %{
          race: race,
          sex: sex,
          faction_id: faction,
          appearance: %{labels: [_ | _], values: values}
        } = character,
        indexes
        when is_list(values) and is_integer(faction) ->
          key = {race, sex, faction}
          index = Map.get_lazy(indexes, key, fn -> index(race, sex, faction) end)
          {repair(character, index), Map.put(indexes, key, index)}

        character, indexes ->
          {character, indexes}
      end)

    repaired
  end

  @doc """
  What `repair/1` would save for a stored look, or `:keep` when it leaves the look alone.
  Reads only; `mix bezgelor.looks.count` counts with it.
  """
  @spec changes(map(), index()) :: :keep | changes()
  # Without rows every slot would come out empty and the stored look would be wiped.
  def changes(_appearance, %{rows: []}), do: :keep

  def changes(%{labels: [_ | _] = labels, values: values} = appearance, index)
      when is_list(values) do
    {kept, fixes} = normalize(index, labels, values)
    visuals = visuals(index, labels, kept)
    redrawn = redrawn(appearance.visuals, visuals)

    if fixes == [] and redrawn == [],
      do: :keep,
      else: %{values: kept, visuals: visuals, fixes: fixes, redrawn: redrawn}
  end

  def changes(_appearance, _index), do: :keep

  defp repair(%{appearance: appearance} = character, index) do
    case changes(appearance, index) do
      :keep -> character
      changes -> save(character, changes)
    end
  end

  defp save(%{appearance: appearance} = character, %{fixes: fixes, redrawn: redrawn} = changes) do
    case Characters.update_customization(appearance, Map.take(changes, [:values, :visuals])) do
      {:ok, updated} ->
        if fixes != [] do
          Logger.info(
            "[Customization] Character #{character.id}: values no row names replaced " <>
              "(label, sent, kept): #{inspect(fixes)}"
          )
        end

        if redrawn != [] do
          Logger.info(
            "[Customization] Character #{character.id}: look redrawn " <>
              "(slot, stored, drawn): #{inspect(redrawn)}"
          )
        end

        %{character | appearance: updated}

      {:error, reason} ->
        Logger.warning(
          "[Customization] Character #{character.id}: repair not saved (#{inspect(reason)})"
        )

        character
    end
  end

  # The slots whose stored display differs from the drawn one: [{slot, stored, drawn}]
  # (nil where a side has none), by slot. A slot stored twice counts as differing.
  defp redrawn(stored, drawn) do
    stored =
      Enum.map(stored || [], &{&1[:slot] || &1["slot"], &1[:display_id] || &1["display_id"]})

    drawn = Enum.map(drawn, &{&1.slot, &1.display_id})

    if Enum.sort(stored) == Enum.sort(drawn) do
      []
    else
      old = Map.new(stored)
      new = Map.new(drawn)

      for slot <- Enum.sort(Enum.uniq(Map.keys(old) ++ Map.keys(new))),
          length(for({^slot, _} <- stored, do: 1)) > 1 or Map.get(old, slot) != Map.get(new, slot),
          do: {slot, Map.get(old, slot), Map.get(new, slot)}
    end
  end

  # A row's label and value pairs; a label 0 is no label.
  defp pairs(row) do
    for {label, value} <- [
          {row.characterCustomizationLabelId00, row.value00},
          {row.characterCustomizationLabelId01, row.value01}
        ],
        label != 0,
        do: {label, value}
  end

  defp values_by_label(rows) do
    rows
    |> Enum.flat_map(fn {_slot, _display, _count, pairs} -> pairs end)
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Map.new(fn {label, values} -> {label, values |> Enum.uniq() |> Enum.sort()} end)
  end
end
