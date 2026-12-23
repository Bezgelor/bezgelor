defmodule BezgelorWorld.Zone.IdleWanderDataTest do
  @moduledoc """
  The creatures that wander while idle and their walks (`idle_wander.json`, `tools/idle_wander`, #1291): nobody a
  player talks to, no guard, soldier or miner, nothing scripted or in an instance, and only walks that stay in the
  creature's circle and lead home.
  """
  use ExUnit.Case, async: false

  alias BezgelorData.{IdleWander, Names, Store}
  alias BezgelorWorld.Instances.Rules
  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Vendor
  alias BezgelorWorld.Zone.{Creatures, CreatureWander, Hazards}

  @moduletag timeout: 300_000
  # The starting zones: small enough to load whole.
  @small [426, 870, 990, 1387]

  defp units,
    do: for({world, units} <- IdleWander.all(), {key, entry} <- units, do: {world, key, entry})

  defp ids, do: units() |> Enum.map(fn {_world, {id, _, _, _}, _entry} -> id end) |> Enum.uniq()

  test "thousands of creatures walk, in the open world only" do
    assert length(units()) > 7_000
    for world <- Map.keys(IdleWander.all()), do: refute(Rules.instanced?(world), "world #{world}")
  end

  test "none gives or takes a quest, sells, is a hazard or is a script's" do
    scripted = Registry.ids(:creature)

    for id <- ids() do
      {:ok, row} = Store.get_creature_full(id)

      for i <- 0..24, kind <- ["questIdGiven", "questIdReceive"] do
        column = :"#{kind}#{String.pad_leading(Integer.to_string(i), 2, "0")}"
        assert (row[column] || 0) == 0, "#{id} #{column}"
      end

      assert (row[:prerequisiteIdVisibility] || 0) == 0, "#{id} is a quest scene's"
      refute Vendor.offered?(id), "#{id} is a vendor"
      refute MapSet.member?(scripted, id), "#{id} is a script's"
      refute Map.has_key?(Hazards.all(), id), "#{id} is a hazard"
      assert BezgelorData.RestCycles.get(id) == nil, "#{id} has a rest cycle"
    end
  end

  test "none is a guard, a soldier or a miner by name" do
    for id <- ids(), {:ok, %{localizedTextIdName: text}} <- [Store.get_creature_full(id)] do
      refute (Names.text(text) || "") =~ ~r/\b(Guard|Soldier|Trooper|Sentry|Miner|Lookout)\b/,
             "#{id}"
    end
  end

  test "every place is in the circle, on a leg from home, and no leg is steeper than a creature climbs" do
    for {world, key, entry} <- units() do
      name = "world #{world} #{inspect(key)}"
      count = div(tuple_size(entry.places), 3)
      home = {0.0, 0.0, 0.0}
      place = &CreatureWander.place(entry, home, &1)
      assert count > 0, name
      assert entry.radius <= 12, name

      for i <- 1..count do
        {x, y, z} = place.(i)
        assert :math.sqrt(x * x + z * z) <= entry.radius + 0.02, name
        assert abs(y) <= 4.01, name

        assert Enum.any?(entry.legs, &match?({0, ^i, _}, &1)),
               "#{name}: no way home from place #{i}"

        assert CreatureWander.way(%{entry | home: 1.0}, home, place.(i), fn -> 0.0 end)
               |> List.last() == home,
               name
      end

      for {from, to, bends} <- entry.legs do
        between =
          for [x, y, z] <- bends |> Tuple.to_list() |> Enum.chunk_every(3),
              do: {x / 100, y / 100, z / 100}

        line = [place.(from)] ++ between ++ [place.(to)]

        for [{ax, ay, az}, {bx, by, bz}] <- Enum.chunk_every(line, 2, 1, :discard) do
          run = :math.sqrt((bx - ax) ** 2 + (bz - az) ** 2)
          # A 40 degree slope, or one step of half a metre (and the rounding).
          assert abs(by - ay) <= max(run * 0.95, 0.0) + 0.6, "#{name}: leg #{from}-#{to}"
        end
      end
    end
  end

  test "each entry is a captured creature of the zone, and a walker there" do
    for world <- @small do
      {_count, cs} = Creatures.load_spawns(Creatures.new(world))
      walkers = Enum.filter(Creatures.list(cs), &Map.has_key?(&1, :wander))
      # (Some captured twice on one spot are spawned once.)
      entries = map_size(Map.fetch!(IdleWander.all(), world))
      assert length(walkers) > 0.95 * entries, "world #{world}: #{length(walkers)} of #{entries}"

      for c <- walkers do
        refute c.ai.patrol_enabled
        refute c.ai.wander_enabled
        refute c.spawn_def[:designed]
        assert c.ai.wander_speed > 0
      end
    end
  end
end
