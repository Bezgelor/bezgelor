defmodule BezgelorWorld.Script.LairRetailTest do
  use ExUnit.Case, async: true

  alias BezgelorWorld.Script.Registry

  defp spec(id) do
    [{_, spec}] = Registry.lookup(:creature, id)
    spec
  end

  test "Normal uses log health without scaling the Veteran kits" do
    for {normal, veteran, hp} <- [
          {17160, 33405, 117_590},
          {17166, 32703, 137_250},
          {17163, 33406, 225_000}
        ] do
      assert spec(normal).tuning["normal"].health == hp
      refute spec(veteran).tuning["veteran"]
    end
  end
end
