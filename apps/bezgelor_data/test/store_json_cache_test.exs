defmodule BezgelorData.StoreJsonCacheTest do
  @moduledoc """
  The Store reads the data files it is given, whatever parsed copies lie in the compiled directory. That directory
  can be shared: by the checkouts of one machine, and by the releases of one instance, where the release put back
  after a failed update has older files than the one that wrote the copies.
  """
  use ExUnit.Case, async: false

  alias BezgelorData.Store

  @moduletag :no_client_data

  @world 990_001
  @sighted_world 990_002

  setup do
    base =
      Path.join(System.tmp_dir!(), "bezgelor_json_cache_#{System.unique_integer([:positive])}")

    designed = Application.fetch_env(:bezgelor_data, :designed_dir)
    compiled = System.get_env("BEZGELOR_COMPILED_DIR")
    System.put_env("BEZGELOR_COMPILED_DIR", Path.join(base, "compiled"))

    restore = fn ->
      case designed do
        {:ok, dir} -> Application.put_env(:bezgelor_data, :designed_dir, dir)
        :error -> Application.delete_env(:bezgelor_data, :designed_dir)
      end

      if compiled,
        do: System.put_env("BEZGELOR_COMPILED_DIR", compiled),
        else: System.delete_env("BEZGELOR_COMPILED_DIR")
    end

    on_exit(fn ->
      restore.()
      File.rm_rf!(base)
    end)

    {:ok, base: base, restore: restore}
  end

  # A data directory as release `name` ships it, its files `age` seconds old.
  defp release(base, name, age, files) do
    dir = Path.join(base, name)
    File.mkdir_p!(dir)
    for {file, data} <- files, do: write(Path.join(dir, file), data, age)
    dir
  end

  defp write(path, data, age) do
    File.write!(path, Jason.encode!(data))
    File.touch!(path, System.os_time(:second) - age)
  end

  defp stock(item), do: %{vendor_stock: [%{creature_id: 1, items: [item]}]}

  defp stock_of(dir) do
    {:ok, [%{items: [item]}]} = Store.read_vendor_inventories(Path.join(dir, "vendor_stock.json"))
    item
  end

  defp spawns(world, creature) do
    spawn = %{creature_id: creature, position: [1.0, 2.0, 3.0]}
    %{zone_spawns: [%{world_id: world, creature_spawns: [spawn], object_spawns: []}]}
  end

  defp creatures_in(world) do
    {:ok, zone} = Store.get_creature_spawns(world)
    Enum.map(zone.creature_spawns, & &1.creature_id)
  end

  test "a release with older files reads its own table, not the newer release's", %{base: base} do
    newer = release(base, "newer", 60, %{"vendor_stock.json" => stock(222)})
    older = release(base, "older", 3600, %{"vendor_stock.json" => stock(111)})

    assert stock_of(newer) == 222
    assert stock_of(older) == 111
    assert stock_of(newer) == 222
  end

  test "a table copied over the old one with its old date is read", %{base: base} do
    dir = release(base, "data", 3600, %{"vendor_stock.json" => stock(111)})
    assert stock_of(dir) == 111

    write(Path.join(dir, "vendor_stock.json"), stock(222), 7200)
    assert stock_of(dir) == 222
  end

  test "a release with older files places its own creatures", %{base: base, restore: restore} do
    on_exit(fn ->
      restore.()
      Store.reload_creature_spawns()
    end)

    files = fn captured, sighted ->
      %{
        "creature_spawns.json" => spawns(@world, captured),
        "creature_spawns_jabbithole.json" => spawns(@sighted_world, sighted)
      }
    end

    newer = release(base, "newer", 60, files.(2022, 2044))
    older = release(base, "older", 3600, files.(1011, 1033))

    for {dir, captured, sighted} <- [
          {newer, 2022, 2044},
          {older, 1011, 1033},
          {newer, 2022, 2044}
        ] do
      Application.put_env(:bezgelor_data, :designed_dir, dir)
      assert :ok = Store.reload_creature_spawns()
      assert {Path.basename(dir), creatures_in(@world)} == {Path.basename(dir), [captured]}
      assert {Path.basename(dir), creatures_in(@sighted_world)} == {Path.basename(dir), [sighted]}
    end
  end
end
