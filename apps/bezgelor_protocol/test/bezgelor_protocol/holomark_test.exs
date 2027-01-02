defmodule BezgelorProtocol.HolomarkTest do
  @moduledoc """
  The item visuals of a guild's holomark, against the client's tables: GuildStandardPart names the
  ItemDisplay of each part, ItemSlot the slots (52 GuildStandardScanLines, 54 GuildStandardBackgroundIcon,
  55 GuildStandardForegroundIcon, 56 GuildStandardChest, 61 to 63 GuildStandardBack, ShoulderL and ShoulderR).
  """
  use ExUnit.Case, async: true

  alias BezgelorProtocol.Holomark

  @standard %{background: 4, foreground: 5, scan_lines: 6}
  @parts [{52, 2961, 0, 0}, {54, 2634, 0, 0}, {55, 2635, 0, 0}, {56, 5411, 0, 0}]

  defp flags(options),
    do:
      Holomark.flags(
        Map.merge(
          %{left_hidden: false, right_hidden: false, back_hidden: false, near: false},
          options
        )
      )

  test "everything is shown, from afar, until the player chooses" do
    all = @parts ++ [{61, 5580, 0, 0}, {62, 5581, 0, 0}, {63, 5582, 0, 0}]
    assert Holomark.visuals(@standard, 0) == all
    assert Holomark.visuals(@standard, nil) == all
    # Another flag of the character (IgnoreDuelRequests) is none of its business.
    assert Holomark.visuals(@standard, 0x8) == all
  end

  test "each place can be hidden, and near has displays of its own" do
    assert flags(%{left_hidden: true}) == 0x20
    assert flags(%{right_hidden: true}) == 0x40
    assert flags(%{back_hidden: true}) == 0x80
    assert flags(%{near: true}) == 0x200
    assert Holomark.flag_mask() == 0x2E0

    assert Holomark.visuals(@standard, 0x20 + 0x200) ==
             @parts ++ [{61, 7163, 0, 0}, {63, 7165, 0, 0}]

    assert Holomark.visuals(@standard, 0x40 + 0x80) == @parts ++ [{62, 5581, 0, 0}]
  end

  test "no guild, or a guild without parts, shows nothing" do
    assert Holomark.visuals(nil, 0) == []
    assert Holomark.visuals(%{background: 0, foreground: 0, scan_lines: 0}, 0) == []
  end
end
