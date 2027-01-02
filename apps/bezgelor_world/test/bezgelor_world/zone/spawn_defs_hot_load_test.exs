defmodule BezgelorWorld.Zone.SpawnDefsHotLoadTest do
  @moduledoc """
  A hot code load of `BezgelorWorld.Zone.SpawnDefs` keeps the stored lists: erasing one copies it
  into every zone that uses it.
  """
  # Loads a new version of a module of the running application.
  use ExUnit.Case, async: false

  alias BezgelorCore.HotLoad
  alias BezgelorWorld.Zone.SpawnDefs

  @moduletag :tmp_dir

  setup do
    cache = Application.get_env(:bezgelor_world, :spawn_def_cache)
    Application.put_env(:bezgelor_world, :spawn_def_cache, true)
    path = List.to_string(:code.which(SpawnDefs))
    SpawnDefs.reset()

    on_exit(fn ->
      {:ok, _} = HotLoad.apply([{SpawnDefs, path}])
      SpawnDefs.reset()
      Application.put_env(:bezgelor_world, :spawn_def_cache, cache)
    end)

    {:ok, path: path}
  end

  test "loading a new version keeps the list a zone uses and builds a new one for the next zone",
       %{path: path, tmp_dir: dir} do
    {:ok, before} = SpawnDefs.fetch(3335)
    old_key = SpawnDefs.key(3335, SpawnDefs.generation())

    assert {:ok, report} = HotLoad.apply([{SpawnDefs, new_version(SpawnDefs, path, dir)}])
    assert report.loaded == [SpawnDefs]
    assert report.caches_reset == []

    # Still the same stored term, not a copy on this process's heap.
    assert :erts_debug.same(:persistent_term.get(old_key, nil), before)

    new_key = SpawnDefs.key(3335, SpawnDefs.generation())
    assert new_key != old_key
    assert {:ok, again} = SpawnDefs.fetch(3335)
    assert :erts_debug.same(:persistent_term.get(new_key), again)
    assert SpawnDefs.info().lists == 2
  end

  # The modules the build reads but the list's own code is not: a hot load of one of them must not
  # leave a list built by the old code under a key that still looks current.
  test "a change to a module the build reads gives a new generation", %{tmp_dir: dir} do
    for module <- [
          BezgelorWorld.Quest.BurnedUnits,
          BezgelorWorld.Quest.RiggedDrills,
          BezgelorWorld.Quest.Relations,
          BezgelorData.Names,
          BezgelorData.SingleUnits,
          BezgelorData
        ] do
      path = List.to_string(:code.which(module))
      before = SpawnDefs.generation()
      on_exit(fn -> HotLoad.apply([{module, path}], reset_caches: false) end)

      assert {:ok, _} =
               HotLoad.apply([{module, new_version(module, path, dir)}], reset_caches: false)

      assert SpawnDefs.generation() != before, "#{inspect(module)} is not part of the key"
      assert {:ok, _} = HotLoad.apply([{module, path}], reset_caches: false)
      assert SpawnDefs.generation() == before
    end
  end

  # The same module with one more function, so its code checksum differs.
  defp new_version(module_name, path, dir) do
    {:ok, {^module_name, [debug_info: {:debug_info_v1, backend, data}]}} =
      :beam_lib.chunks(String.to_charlist(path), [:debug_info])

    {:ok, forms} = backend.debug_info(:erlang_v1, module_name, data, [])
    {head, rest} = Enum.split_while(forms, &(not match?({:attribute, _, :module, _}, &1)))
    [module | rest] = rest
    export = {:attribute, 1, :export, [hot_load_test: 0]}
    function = {:function, 1, :hot_load_test, 0, [{:clause, 1, [], [], [{:atom, 1, :ok}]}]}

    {functions, eof} = Enum.split_while(rest, &(not match?({:eof, _}, &1)))

    {:ok, ^module_name, binary} =
      :compile.forms(head ++ [module, export] ++ functions ++ [function] ++ eof, [:debug_info])

    new_path = Path.join(dir, "#{module_name}.beam")
    File.write!(new_path, binary)
    new_path
  end
end
