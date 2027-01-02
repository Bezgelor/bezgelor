defmodule BezgelorWorld.Spell.ThunderCrossSizeTest do
  @moduledoc """
  Blade-Wind's Thunder Cross: two arms 10 m wide and 103 m long at right angles, drawn as one cross and struck from the
  middle outwards by a short cross and twelve squares of 10 m, 23, 35 and 47 m out. The squares were read as twice as
  wide as drawn, so they struck up to 5 m beside the arms (GitHub #2288).
  """
  use ExUnit.Case, async: true

  alias BezgelorCore.Telegraph
  alias BezgelorData.Store
  alias BezgelorWorld.Spell.Caster

  # {name, spell}
  @crosses [{"Thunder Cross", 38_786}, {"its veteran row", 63_231}]
  @center {-88.5, -11.51, 123.56}
  @radius 1.0
  # Of a creature's areas half of a player's hit radius counts at the edge.
  @edge 5.0 + @radius / 2

  # Where players stood on normal difficulty who were hit beside the arms, with the way the cross lay: 1.6 to 5.3 m from
  # the drawn edge (played on a test server, 2026-12-31).
  @hit_beside [
    {-1.53, {-68.95, -9.01, 133.11}},
    {2.3, {-106.59, -9.31, 130.87}},
    {-1.65, {-67.46, -8.83, 134.49}},
    {-1.65, {-67.42, -8.88, 133.96}},
    {-0.46, {-68.87, -9.16, 122.67}},
    {0.46, {-87.95, -9.27, 104.6}}
  ]

  defp struck(spell4_id, yaw) do
    {:ok, spell4} = Store.get(:spells, spell4_id)
    unit = %{type: :creature, owner_guid: nil, position: @center, rotation: {yaw, 0.0, 0.0}, hit_radius: 1.0}
    # (0x40: a row that strikes; the drawn cross is a row of its own)
    for t <- Caster.telegraphs(spell4, unit), Bitwise.band(t.telegraph_damage.telegraphDamageFlags, 0x40) != 0, do: t
  end

  defp hit?(telegraphs, position), do: Enum.any?(telegraphs, &Telegraph.inside?(&1, position, @radius))

  # `along` metres out on arm `arm` (0 to 3) and `side` metres beside its middle line.
  defp place(yaw, arm, along, side) do
    out = yaw + :math.pi() / 2 * (arm + 1)
    @center |> Telegraph.point_for_telegraph(out, along) |> Telegraph.point_for_telegraph(out + :math.pi() / 2, side)
  end

  for {name, spell4_id} <- @crosses do
    test "#{name} strikes as wide as its arms are drawn, out to the end, and nobody 2 m beside them" do
      for yaw <- [0.0, -1.65, 0.32], arm <- 0..3 do
        telegraphs = struck(unquote(spell4_id), yaw)
        assert length(telegraphs) == 13

        for along <- [14.0, 23.0, 35.0, 47.0], side <- [1, -1] do
          at = "#{along} m out on arm #{arm}, facing #{yaw}"
          assert hit?(telegraphs, place(yaw, arm, along, 0.0)), at
          assert hit?(telegraphs, place(yaw, arm, along, side * (@edge - 0.1))), at
          refute hit?(telegraphs, place(yaw, arm, along, side * (@edge + 0.1))), at
          refute hit?(telegraphs, place(yaw, arm, along, side * 7.0)), "2 m beside the arm, " <> at
        end
      end
    end
  end

  test "Thunder Cross spares the places beside its arms where players were hit" do
    for {yaw, position} <- @hit_beside do
      refute hit?(struck(38_786, yaw), position), "still hit at #{inspect(position)}, facing #{yaw}"
    end
  end
end
