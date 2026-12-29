defmodule BezgelorWorld.Spell.SquareTelegraphSizeTest do
  @moduledoc """
  The client's own square and rectangle rows against the ranges of the abilities that use them: a Square's sizes and a
  Rectangle's width are whole sizes (GitHub #2288, #170; docs/design/designed-values.md, "Telegraphs: squares and
  rectangles").
  """
  use ExUnit.Case, async: true

  alias BezgelorCore.Telegraph
  alias BezgelorData.Store

  # {ability, Spell4 id of tier 1, how far ahead of the caster its squares end}
  @squares [
    {"Mending Probes", 41_333, 15.0},
    {"Empowering Probes", 41_533, 25.0},
    {"Flash", 41_926, 17.5},
    {"Crisis Wave", 41_382, 17.6},
    {"Collider", 34_750, 14.4}
  ]

  defp placed(spell4_id) do
    rows = Store.get_spell4_telegraphs(spell4_id)
    assert rows != [], "no telegraph rows for #{spell4_id}"
    for td <- rows, do: Telegraph.new(td, {0.0, 0.0, 0.0}, 0.0)
  end

  defp hit?(telegraphs, position), do: Enum.any?(telegraphs, &Telegraph.inside?(&1, position, 0.0))

  for {name, spell4_id, ends} <- @squares do
    test "#{name} reaches #{ends} m ahead and no farther" do
      telegraphs = placed(unquote(spell4_id))
      assert Enum.all?(telegraphs, &(&1.telegraph_damage.damageShapeEnum == 2))
      assert hit?(telegraphs, {0.0, 0.0, -(unquote(ends) - 0.2)}), "it does not reach #{unquote(ends) - 0.2} m"
      refute hit?(telegraphs, {0.0, 0.0, -(unquote(ends) + 0.2)}), "it still hits at #{unquote(ends) + 0.2} m"
      {:ok, %{max_range: range}} = Store.get(:spells, unquote(spell4_id))
      assert unquote(ends) <= range + 0.2, "it reaches #{unquote(ends)} m, past its range of #{range} m"
    end
  end

  test "Soothe's lane is 4.5 m wide and ends 30 m ahead" do
    telegraphs = placed(36_941)
    assert hit?(telegraphs, {2.2, 0.0, -15.0})
    refute hit?(telegraphs, {2.3, 0.0, -15.0})
    refute hit?(telegraphs, {-2.3, 0.0, -15.0})
    assert hit?(telegraphs, {0.0, 0.0, -29.9})
    refute hit?(telegraphs, {0.0, 0.0, -30.1})
  end
end
