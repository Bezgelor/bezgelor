defmodule BezgelorData.NamesTest do
  @moduledoc """
  `BezgelorData.Names`: the one way a committed data file names a thing by its id
  (`name/2`), by a text id a record holds (`text/1`) or by a stored name reference
  (`resolve/1`). Without the extracted client data a call gives a neutral
  placeholder, never a crash.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Names

  test "a creature, item and zone name resolve from the id through its table" do
    # Amylee Silverstand, a vendor; an item of the world-drop gear pool; Northern Wilds.
    assert Names.name(:creature, 312) == "Amylee Silverstand"
    assert Names.name(:item, 50_770) == "Warrior's Electrolite Cuirass"
    assert Names.name(:zone, 35) == "Northern Wilds"
  end

  test "an unknown id, nil and a non-integer give a placeholder or an empty string" do
    assert Names.name(:creature, 99_999_999) == "creature 99999999"
    assert Names.name(:item, nil) == ""
    assert Names.name(:item, "50") == ""
  end

  test "a text id resolves to its string, with the client's plural markup removed" do
    assert Names.text(2929) == "Amylee Silverstand"
    # "Poisoned Oxian{p:Poisoned Oxian}" in the client's texts.json
    assert Names.text(264_627) == "Poisoned Oxian"
    # "Snowswept Yeti{p:Snowswept Yeti)": the client's own slip
    assert Names.text(232_943) == "Snowswept Yeti"

    assert Names.text(nil) == nil
    assert Names.text(0) == nil
    assert Names.text(99_999_999) == nil
  end

  test "a stored name reference resolves a text id, its note, and our own string" do
    assert Names.resolve(%{"text_id" => 159_872}) == "Arsenax Severus"

    assert Names.resolve(%{"text_id" => 159_872, "note_text_id" => 432_825}) ==
             "Arsenax Severus (Priority Target)"

    assert Names.resolve(%{"text_id" => 159_872, "note" => "our own note"}) ==
             "Arsenax Severus (our own note)"

    assert Names.resolve(%{"name" => "Grimvoid marauders", "note_text_id" => 577_307}) ==
             "Grimvoid marauders (H.M.S. Phineas)"

    # A plain string is our own label; nil stays nil; a reference with no text has no name.
    assert Names.resolve("the fight as a whole") == "the fight as a whole"
    assert Names.resolve(nil) == nil
    assert Names.resolve(%{"text_id" => 99_999_999}) == nil
  end

  test "text_or prefers the text and falls back to our own label" do
    assert Names.text_or(159_872, "fallback") == "Arsenax Severus"
    assert Names.text_or(nil, "fallback") == "fallback"
    assert Names.text_or(99_999_999, "fallback") == "fallback"
  end

  test "the kinds the data files use are known" do
    assert Enum.sort(Names.kinds()) ==
             Enum.sort([
               :affiliation,
               :creature,
               :housing_plug,
               :item,
               :path_mission,
               :quest,
               :spell,
               :world,
               :zone
             ])
  end
end
