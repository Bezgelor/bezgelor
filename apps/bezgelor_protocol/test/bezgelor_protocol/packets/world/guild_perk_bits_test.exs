defmodule BezgelorProtocol.Packets.World.GuildPerkBitsTest do
  @moduledoc """
  GitHub #4955: an unlocked perk was shown as locked after the next login, and unlocking it was refused
  ("already unlocked"). Its bit was one too low, so the client showed another perk as unlocked.
  """
  use ExUnit.Case, async: true
  @moduletag :no_client_data

  alias BezgelorProtocol.Packets.World.Guild

  # As the client looks a perk up (0x140580541): bit `id & 63` of the 64-bit word `id >> 6`.
  defp unlocked?(<<low::little-64, high::little-64>>, id) do
    word = if Bitwise.bsr(id, 6) == 0, do: low, else: high
    Bitwise.band(Bitwise.bsr(word, Bitwise.band(id, 63)), 1) == 1
  end

  test "the client finds the perks a guild has unlocked, and no others" do
    for perks <- [[10], [36, 3], [1, 31, 37], [63, 64, 127], []] do
      bits = Guild.perk_bits(perks)
      assert for(id <- 0..127, unlocked?(bits, id), do: id) == Enum.sort(perks)
    end
  end
end
