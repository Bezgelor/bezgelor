defmodule BezgelorProtocol.ShownHealthTest do
  use ExUnit.Case, async: true
  @moduletag :no_client_data

  alias BezgelorProtocol.ShownHealth

  # What the client reads back from the maximum's float32.
  defp arrives(max) do
    <<v::float-32>> = <<max / 1::float-32>>
    trunc(v)
  end

  test "an unhurt creature is sent the number its maximum arrives as" do
    # An Illium guard's 51,803,843 arrives as 51,803,844; the next ones round down.
    assert arrives(51_803_843) == 51_803_844
    assert arrives(51_803_841) == 51_803_840

    for max <- [
          1,
          19_043,
          16_777_216,
          16_777_217,
          51_803_841,
          51_803_843,
          51_803_844,
          480_000_001
        ],
        do: assert(ShownHealth.of(max, max) == arrives(max), "#{max}")
  end

  test "a hurt one is always below it, by its own number where that can be" do
    for max <- [2, 19_043, 16_777_217, 51_803_841, 51_803_842, 51_803_843, 480_000_001],
        hurt <- [max - 1, div(max, 2)] do
      assert ShownHealth.of(hurt, max) < arrives(max), "#{hurt} of #{max}"
    end

    assert ShownHealth.of(19_042, 19_043) == 19_042
    assert ShownHealth.of(51_803_842, 51_803_843) == 51_803_842
    assert ShownHealth.of(25_000_001, 51_803_843) == 25_000_001
    assert ShownHealth.of(0, 51_803_843) == 0
  end

  test "without a maximum the health is sent as it is" do
    assert ShownHealth.of(77, nil) == 77
    assert ShownHealth.of(nil, 77) == nil
  end
end
