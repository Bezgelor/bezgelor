defmodule BezgelorProtocol.CustomizationCoverageTest do
  @moduledoc """
  Every option and every look of every race and sex, against the client's tables
  (`BezgelorProtocol.CustomizationReference` works the expected values out from the JSON on
  its own).

    * Looks: for each body (faction, race, sex of an enabled CharacterCreation row) and each
      body slot, every combination of the offered values of the labels that slot reads, the
      other labels at their first value. `Customization.visuals/5` must give the slot the
      display the client table gives it, once, or leave it out where the table has no row.
    * Options: every value the creation screen offers is kept; a value it does not offer
      (one only race 0's rows name for the label) is replaced by the label's first value.

  Set CUSTOMIZATION_COVERAGE_OUT to a file path to have the coverage table written there.
  """
  use ExUnit.Case, async: false

  alias BezgelorProtocol.Customization
  alias BezgelorProtocol.CustomizationReference, as: Ref

  @moduletag timeout: 600_000

  # Head and body skin, eyes, hair, body type: every look of every race and sex has them.
  @body_slots [24, 25, 26, 28, 70]

  setup_all do
    {:ok, ref: Ref.load()}
  end

  test "every combination of the offered values a body slot reads looks as the client table says",
       %{ref: ref} do
    results =
      for {faction, race, sex} = body <- Ref.bodies(ref),
          index = Ref.index(ref, body),
          # every slot and label a row of the race or race 0 could draw, of either faction (the
          # look must leave out the slots only rows outside the index draw)
          all_rows = Ref.all_rows(ref, race, sex),
          labels = Ref.labels(ref, body),
          slot <- Ref.slots(all_rows),
          reads = Ref.slot_labels(all_rows, slot, labels),
          reads != [] do
        offered = Ref.offered(ref, body)
        base = Ref.base(ref, body)
        slot_rows = Enum.filter(index, &(&1["itemSlotId"] == slot))

        Enum.reduce(combinations(Enum.map(reads, &offered[&1])), {body, slot, reads, 0, 0, []}, fn
          combo, {body, slot, reads, n, holes, wrong} ->
            look = with_values(base, Enum.zip(reads, combo))
            want = slot_rows |> Ref.look(look) |> Map.get(slot)
            {ls, vs} = Enum.unzip(look)

            got =
              for v <- Customization.visuals(race, sex, faction, ls, vs),
                  (v[:slot] || v["slot"]) == slot,
                  do: v[:display_id] || v["display_id"]

            holes = if want == nil, do: holes + 1, else: holes

            if got == List.wrap(want),
              do: {body, slot, reads, n + 1, holes, wrong},
              else:
                {body, slot, reads, n + 1, holes, [{Enum.zip(reads, combo), got, want} | wrong]}
        end)
      end

    write_table(results)

    failed = Enum.filter(results, fn {_, _, _, _, _, wrong} -> wrong != [] end)

    summary =
      Enum.map(failed, fn {body, slot, reads, n, _holes, wrong} ->
        "#{inspect(body)} slot #{slot} (labels #{inspect(reads)}): #{length(wrong)} of #{n} wrong, " <>
          "e.g. #{inspect(wrong |> Enum.reverse() |> Enum.take(3))} ({look of the slot's labels, got, want})"
      end)

    total = results |> Enum.map(&elem(&1, 3)) |> Enum.sum()
    bad = failed |> Enum.map(&length(elem(&1, 5))) |> Enum.sum()

    assert failed == [],
           "#{bad} of #{total} looks wrong in #{length(failed)} body slots:\n" <>
             Enum.join(summary, "\n")

    # every look the client tables give (73,219 over 15 bodies with client build 16042's), each
    # drawn once
    assert Ref.bodies(ref) != []
    assert total == Ref.slot_look_count(ref)
  end

  test "every value the creation screen offers is kept as it is", %{ref: ref} do
    failures =
      for {faction, race, sex} = body <- Ref.bodies(ref),
          base = Ref.base(ref, body),
          {label, values} <- Ref.offered(ref, body),
          value <- values,
          look = with_values(base, [{label, value}]),
          {ls, vs} = Enum.unzip(look),
          (result = Customization.normalize(race, sex, faction, ls, vs)) != {vs, []},
          do: {body, label, value, result}

    assert failures == [], inspect(failures, limit: :infinity)
  end

  test "a value only race 0's rows name for a label the race has is replaced by the label's first value",
       %{ref: ref} do
    failures =
      for {faction, race, sex} = body <- Ref.bodies(ref),
          offered = Ref.offered(ref, body),
          base = Ref.base(ref, body),
          {label, value} <- Ref.race_zero_only(ref, race, sex),
          Map.has_key?(offered, label),
          look = with_values(base, [{label, value}]),
          {ls, vs} = Enum.unzip(look),
          kept = Enum.map(look, fn {l, v} -> if l == label, do: hd(offered[l]), else: v end),
          (result = Customization.normalize(race, sex, faction, ls, vs)) !=
            {kept, [{label, value, hd(offered[label])}]},
          uniq: true,
          do: {race, sex, label, value, result}

    assert failures == [],
           "#{length(failures)} values creation keeps that the creation screen does not offer:\n" <>
             inspect(failures, limit: :infinity)
  end

  # The proof that those values break the look: each, worn with the first value of every other
  # label but one, which goes through all of its offered values, leaves out a head or body
  # skin, the eyes, the hair or the body in some look, except the six listed here, which no
  # creation screen offers either.
  test "a value only race 0's rows name leaves a body part out, except six", %{ref: ref} do
    whole =
      for {_faction, race, sex} = body <- Ref.bodies(ref),
          index = Ref.index(ref, body),
          offered = Ref.offered(ref, body),
          base = Ref.base(ref, body),
          {label, value} <- Ref.race_zero_only(ref, race, sex),
          Map.has_key?(offered, label),
          looks =
            for(
              {other, values} <- offered,
              other != label,
              v <- values,
              do: with_values(base, [{label, value}, {other, v}])
            ),
          Enum.all?(looks, fn look ->
            drawn = Ref.look(index, look)
            Enum.all?(@body_slots, &Map.has_key?(drawn, &1))
          end),
          uniq: true,
          do: {race, sex, label, value}

    # Granok man label 13 value 6, label 14 values 3 and 4; Mechari man and Mordesh man label
    # 17 value 100; Chua man label 5 value 10: a finding on these tables.
    Ref.assert_build_16042(ref, "The list of six")

    assert Enum.sort(whole) == [
             {3, 0, 13, 6},
             {3, 0, 14, 3},
             {3, 0, 14, 4},
             {12, 0, 17, 100},
             {13, 0, 5, 10},
             {16, 0, 17, 100}
           ]
  end

  # NPC looks: with client build 16042's tables, Human skin 101 and 102 and face 100.
  test "values only disabled rows of the race and sex name stay blocked", %{ref: ref} do
    disabled_only =
      for {_faction, race, sex} = body <- Ref.bodies(ref),
          offered = Ref.offered(ref, body),
          r <- ref.rows,
          r["raceId"] == race and r["gender"] == sex,
          Bitwise.band(r["flags"], 2) == 0 or Bitwise.band(r["flags"], 1) != 0,
          {label, value} <- Ref.pairs(r),
          Map.has_key?(offered, label) and value not in offered[label],
          uniq: true,
          do: {body, label, value}

    assert disabled_only != []

    failures =
      for {{faction, race, sex} = body, label, value} <- disabled_only,
          base = Ref.base(ref, body),
          look = with_values(base, [{label, value}]),
          {ls, vs} = Enum.unzip(look),
          match?({_, []}, Customization.normalize(race, sex, faction, ls, vs)),
          do: {body, label, value}

    assert failures == []
  end

  defp with_values(look, changes) do
    Enum.map(look, fn {l, v} ->
      case List.keyfind(changes, l, 0) do
        {^l, new} -> {l, new}
        nil -> {l, v}
      end
    end)
  end

  defp combinations([]), do: [[]]

  defp combinations([values | rest]),
    do: for(v <- values, tail <- combinations(rest), do: [v | tail])

  @race_names %{
    1 => "Human",
    3 => "Granok",
    4 => "Aurin",
    5 => "Draken",
    12 => "Mechari",
    13 => "Chua",
    16 => "Mordesh"
  }

  defp write_table(results) do
    case System.get_env("CUSTOMIZATION_COVERAGE_OUT") do
      path when is_binary(path) and path != "" ->
        lines =
          for {{faction, race, sex}, slot, reads, n, holes, wrong} <- results do
            Enum.join(
              [
                Map.get(@race_names, race, race),
                if(sex == 0, do: "male", else: "female"),
                if(faction == 166, do: "Dominion", else: "Exile"),
                slot,
                Enum.join(reads, " "),
                n,
                n - length(wrong),
                holes
              ],
              "\t"
            )
          end

        File.write!(
          path,
          Enum.join(
            ["race\tsex\tfaction\tslot\tlabels\tcombinations\tpassed\tholes" | lines],
            "\n"
          ) <> "\n"
        )

      _ ->
        :ok
    end
  end
end
