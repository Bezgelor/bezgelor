defmodule BezgelorWorld.Zone.TeleporterQuietTest do
  @moduledoc """
  A step with no Eldan Teleporter pad near it is left alone (`Zone.TeleporterHooks.moved/4` and
  `fall_exempt/3`, `Teleporters.any_within?/4`). Steps at world 51's pads and their map markers,
  around them, and across the map.

  Where the pads are is read here from the data itself, not from the code under test: the pads of
  `eldan_teleporters.json` (their `from` position and `radius`, 4 m without one) and the client's
  WorldLocation2 rows their `from_marker` names, a second trigger when the marker stands more than
  6 m sideways from the pad (`Teleporters.marker_triggers/0`'s rule). A pad fires within its radius
  and is near within 4 m more, sideways (`Teleporters.inside/3` and `near/3`).
  """
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog

  alias BezgelorCore.HotLoad
  alias BezgelorWorld.Teleporters
  alias BezgelorWorld.Zone.TeleporterHooks

  @guid 11
  @world 51
  # Spell4 29073 "Exo-Lab - Teleport Out - Fluff Spell", the effect of stepping onto a pad.
  @depart 29_073

  setup do
    Logger.put_module_level(TeleporterHooks, :debug)
    on_exit(fn -> Logger.delete_module_level(TeleporterHooks) end)
  end

  # {x, z, radius} of every trigger of world 51, from the data files.
  defp triggers do
    path = Path.join(:code.priv_dir(:bezgelor_data), "data/eldan_teleporters.json")
    %{"teleporters" => pads} = path |> File.read!() |> Jason.decode!()

    for %{"from" => %{"world_id" => @world, "position" => [x, _y, z]}} = pad <- pads,
        radius = (pad["radius"] || 4.0) / 1,
        trigger <- [{x / 1, z / 1, radius} | marker(pad, x, z, radius)],
        do: trigger
  end

  defp marker(%{"from_marker" => id}, x, z, radius) when is_integer(id) and id > 0 do
    case BezgelorData.Store.get(:world_locations, id) do
      {:ok, %{worldId: @world, position0: mx, position2: mz}} ->
        if :math.sqrt((mx - x) ** 2 + (mz - z) ** 2) > 6.0,
          do: [{mx / 1, mz / 1, radius}],
          else: []

      _ ->
        []
    end
  end

  defp marker(_pad, _x, _z, _radius), do: []

  defp within?(triggers, {x, _, z}, margin),
    do:
      Enum.any?(triggers, fn {tx, tz, r} ->
        :math.sqrt((tx - x) ** 2 + (tz - z) ** 2) <= r + margin
      end)

  # Positions at each trigger, at its edges and further out, and across the map.
  defp positions(triggers) do
    :rand.seed(:exsss, {2, 7, 1})
    spread = fn reach -> (:rand.uniform() * 2 - 1) * reach end
    y = -1_000.0

    around =
      for {x, z, r} <- triggers,
          d <- [0.0, r - 0.01, r + 0.01, r + 3.99, r + 4.01, 9.0, 15.0, 40.0],
          {ox, oz} <- [{d, 0.0}, {0.0, -d}, {d * 0.7071, d * 0.7071}] do
        {x + ox, y, z + oz}
      end

    {x0, z0, _} = hd(triggers)
    around ++ for(_ <- 1..500, do: {x0 + spread.(3_000.0), y, z0 + spread.(3_000.0)})
  end

  defp state do
    info = %{
      connection: self(),
      character: %{name: "Tester"},
      teleporters: MapSet.new(),
      teleporter_near: MapSet.new()
    }

    %{zone_id: @world, player_info: %{@guid => info}}
  end

  defp drain(acc) do
    receive do
      message -> drain([message | acc])
    after
      0 -> Enum.reverse(acc)
    end
  end

  defp check_answers(triggers) do
    for position <- positions(triggers) do
      assert Teleporters.any_within?(@world, position, 0.0) == within?(triggers, position, 0.0),
             "inside a trigger at #{inspect(position)}"

      assert Teleporters.any_within?(@world, position, Teleporters.near_margin()) ==
               within?(triggers, position, 4.0),
             "near a trigger at #{inspect(position)}"
    end
  end

  test "a step is near a pad exactly when the data puts one within reach" do
    triggers = triggers()
    assert triggers != []
    check_answers(triggers)
  end

  test "a step near no pad changes, logs and sends nothing; a step onto a pad still fires it" do
    triggers = triggers()
    test = self()
    cast = fn state, spell -> send(test, {:cast, spell}) && state end

    quiet =
      for position <- positions(triggers), not within?(triggers, position, 4.0), reduce: 0 do
        quiet ->
          state = state()

          {moved, log} =
            with_log([level: :debug], fn ->
              TeleporterHooks.moved(state, @guid, position, cast)
            end)

          assert moved === state
          refute log =~ "[Teleporter]"
          assert drain([]) == []
          assert TeleporterHooks.fall_exempt(state, @guid, position) === state
          quiet + 1
      end

    assert quiet > 0

    # Standing on each pad (its own spot, at its own height) fires it: the departure effect is cast.
    path = Path.join(:code.priv_dir(:bezgelor_data), "data/eldan_teleporters.json")
    %{"teleporters" => pads} = path |> File.read!() |> Jason.decode!()

    # Every pad of the world fires but those the data switches off until named (`default_off`).
    on =
      for %{"from" => %{"world_id" => @world}} = pad <- pads, pad["default_off"] != true, do: pad

    fired =
      for %{"from" => %{"position" => [x, y, z]}} <- on, reduce: 0 do
        fired ->
          TeleporterHooks.moved(state(), @guid, {x / 1, y / 1, z / 1}, cast)
          if {:cast, @depart} in drain([]), do: fired + 1, else: fired
      end

    assert on != []
    assert fired == length(on)
  end

  # BezgelorCore.HotLoad erases the :persistent_term caches of a module it loads (those read with a
  # default): the pads and the marker triggers are built again on the next use, from the same data.
  test "after a hot load of Teleporters the pads are built again and the answers are the same" do
    triggers = triggers()
    check_answers(triggers)
    assert :persistent_term.get({Teleporters, :all}, nil) != nil

    # A version that differs from the loaded one, so that the hot load really loads (and so resets).
    original = :code.which(Teleporters)
    previous = Code.get_compiler_option(:ignore_module_conflict)
    Code.put_compiler_option(:ignore_module_conflict, true)

    try do
      source = to_string(Teleporters.module_info(:compile)[:source])
      text = File.read!(source)

      variant =
        String.replace(
          text,
          ~r/\nend\s*\z/,
          "\n  @doc false\n  def __hot_load_variant__, do: true\nend\n"
        )

      Code.compile_string(variant, source)
      assert function_exported?(Teleporters, :__hot_load_variant__, 0)

      # Back to the built module, through a hot load.
      assert {:ok, report} = HotLoad.apply([{Teleporters, to_string(original)}])
      assert Teleporters in report.loaded
      assert Teleporters in report.caches_reset
      refute function_exported?(Teleporters, :__hot_load_variant__, 0)
      assert :persistent_term.get({Teleporters, :all}, nil) == nil
      assert :persistent_term.get({Teleporters, :markers}, nil) == nil
    after
      Code.put_compiler_option(:ignore_module_conflict, previous)
    end

    check_answers(triggers)
    assert :persistent_term.get({Teleporters, :all}, nil) != nil
    assert :persistent_term.get({Teleporters, :markers}, nil) != nil
  end
end
