defmodule BezgelorData.ProvenanceTest do
  use ExUnit.Case, async: true

  alias BezgelorData.Provenance

  # docs/design/provenance.md: every record of a generated data file carries
  # `provenance` (reference | derived | guess) and, for reference and guess, a
  # `basis`. Raw client-table extracts are excluded (priv/provenance.json,
  # "excluded"); any new JSON file under priv/data must be classified there.

  test "every generated data file is classified and every record carries a valid provenance" do
    assert Provenance.problems() == []
  end

  test "records exist for every class" do
    counts = Provenance.counts()
    assert counts["guess"] > 0 and counts["derived"] > 0 and counts["reference"] > 0
  end

  # The page is regenerated once for each batch of merged pull requests: see BezgelorData.PageChecks.
  @tag skip: BezgelorData.PageChecks.skip_reason()
  test "the committed delta document states the same totals" do
    doc = Path.expand("../../../docs/community/wildstar-delta.md", __DIR__)
    counts = Provenance.counts()

    if File.exists?(doc) do
      expected =
        "<!-- provenance-counts: reference=#{counts["reference"]} derived=#{counts["derived"]} guess=#{counts["guess"]} -->"

      assert File.read!(doc) =~ expected,
             "docs/community/wildstar-delta.md is stale: run `python -I tools/provenance/report.py`"
    end
  end

  @tag :tmp_dir
  test "the extractor's manifest.json is not a data file; the tables beside it and nested files are",
       %{tmp_dir: dir} do
    # tools/extract/extract_all.py writes manifest.json into the directory it extracted to.
    File.write!(Path.join(dir, "manifest.json"), ~s({"files": []}))
    File.write!(Path.join(dir, "Spell4.json"), "{}")
    File.mkdir_p!(Path.join(dir, "instances"))
    File.write!(Path.join([dir, "instances", "manifest.json"]), "{}")

    assert Provenance.data_files([dir]) == ["Spell4.json", "instances/manifest.json"]
  end
end
