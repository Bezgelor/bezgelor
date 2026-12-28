defmodule BezgelorProtocol.CustomizationNoRowsTest do
  @moduledoc """
  A body the client tables have no CharacterCustomization row for (the table missing or not
  loaded yet) keeps its look: the character list must not wipe a stored look it cannot judge,
  and creation must not drop the labels sent. Race 99 has no row in any table, so these run
  with the extracted tables and without them.
  """
  use ExUnit.Case, async: true

  alias BezgelorProtocol.Customization

  @moduletag :no_client_data

  @race 99
  @labels [1, 2, 25]
  @values [3, 4, 1]

  test "a stored look of a body without rows is returned as it is" do
    character = %{
      id: 1,
      race: @race,
      sex: 0,
      faction_id: 167,
      appearance: %{
        labels: @labels,
        values: @values,
        visuals: [%{"slot" => 24, "display_id" => 5}, %{"slot" => 25, "display_id" => 6}]
      }
    }

    assert Customization.pickable(@race, 0, 167) == %{}
    assert Customization.repair(character) == character
    assert Customization.repair_all([character, character]) == [character, character]
  end

  test "no label of a look of a body without rows is left out" do
    index = Customization.index(@race, 0, 167)
    assert Customization.index_labels(index, @labels, @values) == {@labels, @values, []}
  end
end
