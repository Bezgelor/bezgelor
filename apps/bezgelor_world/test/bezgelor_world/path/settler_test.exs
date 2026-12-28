defmodule BezgelorWorld.Path.SettlerTest do
  @moduledoc """
  The pure rules of `BezgelorWorld.Path.Settler`: how many of a resource node's
  item one activation gives (`resource_count/1`).
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Path.Settler

  @moduletag :no_client_data

  test "usually gives one part" do
    assert Settler.resource_count(fn -> 0.9999 end) == 1
    assert Settler.resource_count(fn -> 0.20 end) == 1
  end

  test "sometimes gives a second part (a community recording shows a double collect)" do
    assert Settler.resource_count(fn -> 0.0 end) == 2
    assert Settler.resource_count(fn -> 0.1999 end) == 2
  end
end
