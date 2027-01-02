defmodule BezgelorWorld.FloorPlaces do
  @moduledoc """
  Where a player stands to reach the units an instance places: the nearest free floor beside each one, in the client's own map
  (its ground, buildings and props; `tools/placement_check/floor_places.py`). An event can be right in every rule and still not be
  playable, because a unit a step needs stands under the mountain or inside a house: the server does not know the map's buildings,
  so a test that puts the player at the unit's own coordinates passes there.

      @tag skip: FloorPlaces.missing(1323) || false
      test "..." do
        assert FloorPlaces.short_steps(BezgelorData.Instances.for_world(1323)) == []

  The floors are read from the client's archive, which few test machines have. In order:

    1. `<world>.json` in `BEZGELOR_FLOORS_DIR` (default `$XDG_DATA_HOME/bezgelor/floors`), made on a machine with the archive;
    2. made here, with the archive `WILDSTAR_CLIENT_INDEX` names and a Python with NumPy (`BEZGELOR_FLOORS_PYTHON`, default
       `python3`); it takes about a minute;
    3. nothing: `missing/1` says so, once on the console and as the reason of the skipped test.

  A unit that has moved since the file was made is not in it: `short_steps/1` and `beside/2` raise and ask for a new one.
  That a player could stand there does not say that a way leads there.
  """

  alias BezgelorData.{Instances, PublicEvents, Store}
  alias BezgelorWorld.PublicEvent.Definitions

  @tool Path.expand("../../../../tools/placement_check/floor_places.py", __DIR__)

  # How near a player must be. A kill: a melee weapon's reach. A use: the unit's own activateSpellMaxRange, and where the client's
  # row has none, this (our choice, for the test only).
  @kill_reach 5.0
  @use_reach 4.0

  @type place :: {float(), float(), float()}

  @doc "Why the floors of `world` are not known here, or nil when they are (a test's `skip:`)."
  @spec missing(pos_integer()) :: String.t() | nil
  def missing(world) do
    if not File.exists?(file(world)) and not tool?() do
      reason =
        "the floors of world #{world} are not known here: no #{file(world)}, and no client archive with a Python that has " <>
          "NumPy to make them (tools/placement_check/README.md)"

      once({:said, world}, fn -> IO.puts(:stderr, "\n*** #{reason} ***\n") end)
      reason
    end
  end

  @doc "`%{place of a unit => floor beside it, or nil}` of a world; nil where they are not known."
  @spec of(pos_integer()) :: %{place() => place() | nil} | nil
  def of(world),
    do: once({:floors, world}, fn -> if(missing(world) == nil, do: read(world)) end)

  @doc "`{:ok, floor or nil}` for a unit placed at `position`, `:unknown` for a place no unit of the data files has."
  @spec find(pos_integer(), place()) :: {:ok, place() | nil} | :unknown
  def find(world, position) do
    with :error <- Map.fetch(of(world), key(position)), do: :unknown
  end

  @doc "The floor beside a unit the data files place at `position`, or nil: a player cannot get to it."
  @spec beside(pos_integer(), place()) :: place() | nil
  def beside(world, position) do
    case find(world, position) do
      {:ok, floor} ->
        floor

      :unknown ->
        raise "#{inspect(position)} is not among the floors of world #{world}: #{stale(world)}"
    end
  end

  @doc "How near a player must come to `creature_id` to kill it (`:kill`) or to use it (`:use`), in metres."
  @spec reach(:kill | :use, non_neg_integer()) :: float()
  def reach(:kill, _creature_id), do: @kill_reach

  def reach(:use, creature_id) do
    case Store.get_creature_full(creature_id) do
      {:ok, %{activateSpellMaxRange: range}} when is_number(range) and range > 0 -> range / 1
      _ -> @use_reach
    end
  end

  @doc "Can a player who stands on `floor` kill or use a unit at `position`?"
  @spec within?(place() | nil, place(), :kill | :use, non_neg_integer()) :: boolean()
  def within?(nil, _position, _how, _creature_id), do: false

  def within?({ax, ay, az}, {bx, by, bz}, how, creature_id),
    do:
      :math.sqrt((ax - bx) ** 2 + (ay - by) ** 2 + (az - bz) ** 2) <=
        reach(how, creature_id) + 0.01

  @doc """
  The steps of an adventure (the `events` of its document's `adventure` block) that ask for more units than a player can get to, each
  as a line of text. A step counts the units of its variant's phases that its event credits, by their kill or their use.
  """
  @spec short_steps(map()) :: [String.t()]
  def short_steps(%{"world_id" => world, "adventure" => %{"events" => events}} = document) do
    for difficulty <- [:normal, :veteran],
        spawns = Instances.spawns(document, difficulty),
        {id, spec} <- Enum.sort(events),
        event = String.to_integer(id),
        definition = Definitions.get(event),
        {variant, n} <- Enum.with_index(spec["variants"], 1),
        phases = Map.values(variant["phases"]),
        objective <- List.flatten(variant["chain"]),
        credit = (definition[:credit] || %{})[objective],
        credit != nil,
        needed = needed(definition, event, objective),
        units =
          for(s <- spawns, s.phase in phases, how = how(credit, s.creature_id), do: {s, how}),
        near =
          for({s, how} <- units, reached?(world, s, how), do: weight(credit, s.creature_id))
          |> Enum.sum(),
        near < needed do
      "#{id} #{spec["name"]}, form #{n} (#{variant["label"]}), #{difficulty}: objective #{objective} needs #{needed}, " <>
        "#{length(units)} are placed and a player gets to #{near}"
    end
  end

  defp needed(definition, event, objective) do
    row = PublicEvents.objective(event, objective) || %{}
    max((definition[:counts] || %{})[objective] || row[:count] || 1, 1)
  end

  # What a unit counts for (`amounts` of the credit: Cap'n Barugh is two of the 14 of his finale).
  defp weight(credit, creature_id), do: Map.get(credit[:amounts] || %{}, creature_id, 1)

  defp how(credit, creature_id) do
    cond do
      creature_id in credit.kill -> :kill
      creature_id in credit.activate or creature_id in credit.interact -> :use
      true -> nil
    end
  end

  defp reached?(world, spawn, how),
    do: world |> beside(spawn.position) |> within?(spawn.position, how, spawn.creature_id)

  # -- the file ------------------------------------------------------------------------------------------------------------

  defp file(world) do
    dir =
      System.get_env("BEZGELOR_FLOORS_DIR") ||
        Path.join([
          System.get_env("XDG_DATA_HOME") || Path.join(System.user_home!(), ".local/share"),
          "bezgelor",
          "floors"
        ])

    Path.join(dir, "#{world}.json")
  end

  defp stale(world) do
    if File.exists?(file(world)),
      do: "#{file(world)} is older than the unit's place, make it again (floor_places.py)",
      else: "the unit is not in the project's data files"
  end

  defp read(world) do
    if File.exists?(file(world)), do: world |> file() |> decode(), else: make(world)
  end

  defp make(world) do
    out =
      Path.join(System.tmp_dir!(), "floors-#{world}-#{System.unique_integer([:positive])}.json")

    try do
      case System.cmd(python(), ["-I", @tool, "--world", "#{world}", "--out", out],
             stderr_to_stdout: true
           ) do
        {_, 0} -> decode(out)
        {text, code} -> raise "#{@tool} failed (#{code}): #{text}"
      end
    after
      File.rm(out)
    end
  end

  defp decode(path) do
    %{"places" => places} = path |> File.read!() |> Jason.decode!()
    Map.new(places, fn %{"at" => at, "floor" => floor} -> {key(at), floor && key(floor)} end)
  end

  # (+ 0.0 makes a whole number a float, and -0.0 the same key as 0.0)
  defp key([x, y, z]), do: key({x, y, z})
  defp key({x, y, z}), do: {x + 0.0, y + 0.0, z + 0.0}

  defp tool? do
    once(:tool?, fn ->
      index = System.get_env("WILDSTAR_CLIENT_INDEX")

      File.exists?(@tool) and index != nil and File.exists?(index) and
        System.find_executable(python()) != nil and
        match?(
          {_, 0},
          System.cmd(python(), ["-I", "-c", "import numpy"], stderr_to_stdout: true)
        )
    end)
  end

  defp python, do: System.get_env("BEZGELOR_FLOORS_PYTHON") || "python3"

  # `fun`'s answer, worked out once in a test run (tests that ask at the same moment wait for the first).
  defp once(what, fun) do
    key = {__MODULE__, what}

    with :none <- known(key) do
      :global.trans({key, self()}, fn ->
        with :none <- known(key), do: :persistent_term.put(key, {:answer, fun.()})
      end)
    end

    {:answer, answer} = known(key)
    answer
  end

  defp known(key), do: :persistent_term.get(key, :none)
end
