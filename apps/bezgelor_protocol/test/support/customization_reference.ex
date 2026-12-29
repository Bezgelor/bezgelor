defmodule BezgelorProtocol.CustomizationReference do
  @moduledoc """
  The client's character customization tables, read straight from the extracted JSON
  (CharacterCustomization, CharacterCreation), and what a look is according to them. Tests
  use this to work out the expected options and looks on their own: nothing here calls
  `BezgelorProtocol.Customization`, `BezgelorWorld.Appearance.Stylist` or `BezgelorData.Store`.

  **What a race and sex can pick** (the creation screen's and the stylist's list): the values
  that an enabled row (flags 0x2 set, 0x1 clear) with a body slot names, of the race and sex's
  own rows whose labels are of no faction or the character's (`index/2`). Race 0's rows add
  nothing. In game (2026-12-20, full client data):

    * an Aurin woman is offered 10 hair colours; her own rows have 1-10, race 0's have 1-11;
    * a Mordesh woman's 8th face is value 9 (a test character was stored with Face 9): her
      enabled face rows are 1-7 and 9; Face 8 is only in disabled rows;
    * every character the client created sent exactly its own rows' labels: Aurin man
      1,2,3,4,7,10,25; Aurin woman 1,2,3,4,7,10,16,25; Mordesh woman 1,2,3,4,7,17,25;
      Exile Human woman 2,4,7,16,22,24,25 (her
      index exactly; a Dominion Human woman's is 2,4,7,15,21,23,25).

  **What a look looks like** (the client's rule, decompiled client: BuildCustomizationIndex,
  PickCustomizationDisplays): a body slot is drawn from the enabled rows of the race and sex
  whose labels are of no faction or the character's (`index/2`) and whose labels and values
  are all in the look: the one with the most labels, then the first in the table. Race 0's
  rows never draw. A slot no row matches is left out. A label 0 means no label, whatever its
  value.

  The evidence, in game (full client data):

    * an Aurin man's ears follow his hair colour (2026-12-20): of his ear rows, the one with
      ear style and hair colour draws the ears, not the one with the ear style alone. v1.2.6
      drew the ear style alone (the first in the table): Aurin men with blonde or pink hair
      had blue-purple ears in the world, where the stylist's own preview of the same look
      showed tan ones;
    * a Mordesh man with hair style 1 and hair colour 8 (2026-12-20, a test character) has no
      scalp when drawn with race 0's row 89 for hair style 1 and hair colour 8 (display 238),
      where the creation screen showed a bald head: his own row 2516, hair style 1 alone
      (display 5370);
    * a Mordesh man stored with skin colour 4 (2026-12-21, a test character), a value only
      race 0's rows name and v1.2.6 kept, has an untextured grey head with blank eyes in the
      character list and the world, and the client's stylist shows one face and fills the
      chat with CharacterCustomization script errors: the client has no row for it.

  Without race 0, an Aurin man's face 9 has no eyes (ItemSlot 26) whatever the eye colour:
  his eye rows are each eye colour with one of his other faces. v1.2.6 drew race 0's row 189
  for eye colour 1 there, and race 0's row 554 (ItemSlot 39) for face 6 with skin colour 1;
  the client draws neither.

  NexusForever (`CustomisationInfoCollection`) is wrong for that Mordesh man: it drops a race
  0 row only when a row of the race has the very same labels and values, then draws a slot
  from the first row with a second label in the look, race 0's included, before the row
  with one; that is row 89. It also wants the value 0 after a label 0, which would leave 42
  rows, among them every Granok woman's skin and that Mordesh man's row 2516, drawing nothing.
  """

  import Bitwise

  defstruct [:rows, :creations, :labels, :prices, :row_1, :fingerprint]

  # `fingerprint/1` of client build 16042's tables (the full extraction, Spell4Casting.json of
  # 13,358 rows): the export the cases from in-game characters were taken from.
  @build_16042 108_067_911

  @doc "Read the tables."
  def load do
    dir = BezgelorData.DataDir.extracted()
    rows = read(dir, "CharacterCustomization.json", "charactercustomization")
    creations = read(dir, "CharacterCreation.json", "charactercreation")
    label_rows = read(dir, "CharacterCustomizationLabel.json", "charactercustomizationlabel")

    selection =
      read(dir, "CharacterCustomizationSelection.json", "charactercustomizationselection")

    %__MODULE__{
      rows: rows,
      creations: creations,
      labels: Map.new(label_rows, &{&1["ID"], &1["faction2Id"]}),
      # CharacterCustomizationSelection, row 1 left out as the client leaves it out
      prices:
        selection
        |> Enum.reject(&(&1["ID"] == 1))
        |> Map.new(&{{&1["characterCustomizationLabelId"], &1["value"]}, &1["cost"]}),
      row_1:
        Enum.find_value(selection, fn s ->
          if s["ID"] == 1, do: {s["characterCustomizationLabelId"], s["value"], s["cost"]}
        end),
      fingerprint: :erlang.phash2({rows, creations, label_rows, selection})
    }
  end

  @doc """
  A number for the four tables' contents. Cases taken from in-game characters (a stored look
  and what the client drew for it) hold for the export they came from: `assert_build_16042/2`
  fails with a clear message on any other.
  """
  def fingerprint(%__MODULE__{fingerprint: fingerprint}), do: fingerprint

  @doc "Fails, saying why, unless the tables are client build 16042's (`fingerprint/1`)."
  def assert_build_16042(%__MODULE__{} = ref, what) do
    if fingerprint(ref) != @build_16042 do
      raise ExUnit.AssertionError,
        message:
          "#{what} holds for client build 16042's tables (fingerprint #{@build_16042}); " <>
            "these tables are another export (fingerprint #{fingerprint(ref)}). " <>
            "Take the case again from that export's client."
    end

    :ok
  end

  @doc "The stylist's price of a label and value, or nil when it has none."
  def price(%__MODULE__{prices: prices}, label, value), do: Map.get(prices, {label, value})

  @doc "CharacterCustomizationSelection row 1, which the client leaves out: `{label, value, cost}`."
  def row_1(%__MODULE__{row_1: row_1}), do: row_1

  @doc """
  The creation screen's options of every body: the first value of every label, then each
  label at each of its other values (the round-trip test's options). The stylist sells all of
  them but the first look of each body.
  """
  def option_count(ref) do
    for body <- bodies(ref), reduce: 0 do
      n ->
        n + 1 +
          (ref |> offered(body) |> Map.values() |> Enum.map(&(length(&1) - 1)) |> Enum.sum())
    end
  end

  @doc "Every offered `{body, label, value}` with no price row (the stylist sells it at 0)."
  def unpriced(ref) do
    for body <- bodies(ref),
        {label, values} <- Enum.sort(offered(ref, body)),
        value <- values,
        price(ref, label, value) == nil,
        do: {body, label, value}
  end

  @doc """
  The number of looks the coverage test draws: for each body and each body slot a row of the
  race or race 0 draws, every combination of the offered values of the labels that slot reads.
  """
  def slot_look_count(ref) do
    for {_faction, race, sex} = body <- bodies(ref),
        all_rows = all_rows(ref, race, sex),
        labels = labels(ref, body),
        offered = offered(ref, body),
        slot <- slots(all_rows),
        reads = slot_labels(all_rows, slot, labels),
        reads != [],
        reduce: 0 do
      n -> n + (reads |> Enum.map(&length(offered[&1])) |> Enum.product())
    end
  end

  @doc """
  A value of `label` that no row of any race names: one past the highest any row names (the
  kind of value live characters were stored with, such as an Aurin woman's skin colour 19).
  """
  def unnamed_value(%__MODULE__{rows: rows}, label) do
    named = for r <- rows, {l, v} <- pairs(r), l == label, do: v
    Enum.max([0 | named]) + 1
  end

  @doc """
  Labels the body's index does not have (`index/2`), by kind: `{none, other}`, where `none`
  are labels of no faction or the body's faction (a race 0 label, say) and `other` are labels
  of the other faction. Sorted.
  """
  def outside_labels(%__MODULE__{labels: all} = ref, {faction, _race, _sex} = body) do
    own = MapSet.new(labels(ref, body))
    outside = for l <- Enum.sort(Map.keys(all)), l != 0, l not in own, do: l
    Enum.split_with(outside, &(label_faction(ref, &1) in [0, faction]))
  end

  @doc """
  Every value the creation screen does not offer the body for a label it has, that a client
  might still send: every value any row of any race names for the label, plus 100 to 102.
  `[{label, value}]`, sorted.
  """
  def not_offered(%__MODULE__{rows: rows} = ref, body) do
    offered = offered(ref, body)

    for {label, values} <- Enum.sort(offered),
        value <-
          Enum.sort(
            Enum.uniq(for(r <- rows, {l, v} <- pairs(r), l == label, do: v) ++ [100, 101, 102])
          ),
        value not in values,
        do: {label, value}
  end

  defp read(dir, file, key) do
    path = Path.join(dir, file)
    path |> File.read!() |> Jason.decode!() |> Map.fetch!(key)
  end

  @doc "Every {faction, race, sex} an enabled CharacterCreation row has."
  def bodies(%__MODULE__{creations: creations}) do
    for c <- creations, c["enabled"] in [true, 1], c["raceId"] != 0, uniq: true do
      {c["factionId"], c["raceId"], c["sex"]}
    end
    |> Enum.sort()
  end

  @doc "An enabled CharacterCreation row of the body that needs no entitlement (start 4)."
  def creation_row(%__MODULE__{creations: creations}, {faction, race, sex}) do
    Enum.find(creations, fn c ->
      c["enabled"] in [true, 1] and c["factionId"] == faction and c["raceId"] == race and
        c["sex"] == sex and c["characterCreationStartEnum"] == 4 and
        c["entitlementIdRequired"] == 0
    end)
  end

  @doc "The label and value pairs of a row (a label 0 is no label)."
  def pairs(row) do
    for {l, v} <- [
          {row["characterCustomizationLabelId00"], row["value00"]},
          {row["characterCustomizationLabelId01"], row["value01"]}
        ],
        l != 0,
        do: {l, v}
  end

  @doc "Enabled rows (flags 0x2 set, 0x1 clear) with a body slot of a race (0: every race) and sex."
  def enabled(%__MODULE__{rows: rows}, race, sex) do
    Enum.filter(rows, fn r ->
      r["raceId"] == race and r["gender"] == sex and band(r["flags"], 2) != 0 and
        band(r["flags"], 1) == 0 and r["itemSlotId"] != 0
    end)
  end

  @doc "The label's faction (CharacterCustomizationLabel faction2Id)."
  def label_faction(%__MODULE__{labels: labels}, label), do: Map.get(labels, label, 0)

  @doc "What the body can pick: `%{label => [value]}` (see the moduledoc)."
  def offered(ref, body) do
    ref
    |> index(body)
    |> Enum.flat_map(&pairs/1)
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Map.new(fn {l, vs} -> {l, vs |> Enum.uniq() |> Enum.sort()} end)
  end

  @doc "The body's labels, in the order the client sends them (ascending)."
  def labels(ref, body), do: ref |> offered(body) |> Map.keys() |> Enum.sort()

  @doc "The look of the first value of each label."
  def base(ref, body), do: for(l <- labels(ref, body), do: {l, hd(offered(ref, body)[l])})

  @doc """
  Values of a label the race and sex has rows for that only race 0's enabled rows name:
  `[{label, value}]`. The creation screen does not offer them.
  """
  def race_zero_only(ref, race, sex) do
    own =
      ref
      |> enabled(race, sex)
      |> Enum.flat_map(&pairs/1)
      |> MapSet.new()

    own_labels = MapSet.new(own, &elem(&1, 0))

    ref
    |> enabled(0, sex)
    |> Enum.flat_map(&pairs/1)
    |> Enum.uniq()
    |> Enum.filter(fn {l, _} = p -> l in own_labels and p not in own end)
    |> Enum.sort()
  end

  @doc """
  The client's index of a body (see the moduledoc): the enabled rows of its race and sex whose
  labels are all of no faction or of its faction, in table order. Looks are drawn from these.
  """
  def index(ref, {faction, race, sex}) do
    ref
    |> enabled(race, sex)
    |> Enum.filter(fn r ->
      Enum.all?(pairs(r), fn {l, _} -> label_faction(ref, l) in [0, faction] end)
    end)
  end

  @doc """
  Every enabled row of the race and sex and of race 0, whatever the faction of its labels:
  every slot and label a look could read, those the index leaves out included (a look must
  leave out the slots only those rows draw).
  """
  def all_rows(ref, race, sex), do: enabled(ref, race, sex) ++ enabled(ref, 0, sex)

  @doc "The labels a body slot's rows read, of those in `labels` (rows needing others never draw)."
  def slot_labels(rows, slot, labels) do
    rows
    |> Enum.filter(&(&1["itemSlotId"] == slot))
    |> Enum.map(&pairs/1)
    |> Enum.filter(fn ps -> Enum.all?(ps, fn {l, _} -> l in labels end) end)
    |> Enum.flat_map(fn ps -> Enum.map(ps, &elem(&1, 0)) end)
    |> Enum.uniq()
    |> Enum.sort()
  end

  @doc "Every body slot the rows have."
  def slots(rows), do: rows |> Enum.map(& &1["itemSlotId"]) |> Enum.uniq() |> Enum.sort()

  @doc "The look of `look` (`[{label, value}]`) from a body's `index/2`: `%{slot => display_id}`."
  def look(index, look) do
    sent = MapSet.new(look)

    index
    |> Enum.with_index()
    |> Enum.filter(fn {r, _} ->
      ps = pairs(r)
      ps != [] and Enum.all?(ps, &MapSet.member?(sent, &1))
    end)
    |> Enum.group_by(fn {r, _} -> r["itemSlotId"] end)
    |> Map.new(fn {slot, matched} ->
      # more labels, then the earlier row
      {r, _} = Enum.min_by(matched, fn {r, i} -> {-length(pairs(r)), i} end)

      {slot, r["itemDisplayId"]}
    end)
  end

  @doc "A visuals list (atom or string keys) as `%{slot => display_id}`."
  def as_map(visuals) do
    Map.new(visuals, fn v ->
      {v[:slot] || v["slot"], v[:display_id] || v["display_id"]}
    end)
  end
end
