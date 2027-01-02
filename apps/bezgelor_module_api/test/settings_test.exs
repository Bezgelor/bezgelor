defmodule Bezgelor.Module.SettingsTest do
  use ExUnit.Case, async: true

  alias Bezgelor.Module.Settings

  @schema [
    rate: [type: :float, default: 1.0, min: 1.0, max: 10.0],
    on: [type: :boolean, default: true],
    name: [type: :string, default: "x"],
    count: [type: :integer, default: 3, min: 0]
  ]

  test "cast checks the type and the bounds" do
    assert {:ok, 3.0} = Settings.cast(@schema[:rate], 3)
    assert {:error, "must be at most 10.0"} = Settings.cast(@schema[:rate], 11)
    assert {:error, "must be at least 1.0"} = Settings.cast(@schema[:rate], 0.5)
    assert {:error, _} = Settings.cast(@schema[:on], "yes")
    assert {:error, _} = Settings.cast(@schema[:count], 1.5)
    assert {:ok, "hi"} = Settings.cast(@schema[:name], "hi")
  end

  test "resolve overlays valid stored values on the defaults and ignores the rest" do
    assert %{rate: 1.0, on: true, name: "x", count: 3} = Settings.resolve(@schema, %{})

    stored = %{"rate" => 4, "on" => false, "count" => -1, "unknown" => 1, "name" => 5}
    assert %{rate: 4.0, on: false, name: "x", count: 3} = Settings.resolve(@schema, stored)
  end
end
