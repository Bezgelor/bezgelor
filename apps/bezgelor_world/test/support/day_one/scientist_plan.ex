defmodule BezgelorWorld.DayOne.ScientistPlan do
  @moduledoc """
  What the day-one bot does for the Scientist path missions, worked out from the data (pure; the bot
  walks, targets and waits, this says what and how many).

  The rules are the server's (`BezgelorWorld.Path.Scientist`, `BezgelorWorld.Path.Missions`,
  `BezgelorWorld.Zone.PathHooks`); this module reads them through those modules and invents none.

    * **Scan** (2): with the scanbot out, the Scan key scans the player's target when it is one of the
      mission's target creatures within the scanbot's seek distance; each scan adds
      `Scientist.scan_percent/0` percent, so five scans of five distinct units.
    * **Checklist kinds** (ScanChecklist 14, FieldStudy 20, SpecimenSurvey 23): one bit per scanned
      unit, as many as `Missions.needed_for/1` says. A unit is scanned once per player, so the world
      must hold at least that many units of the target creatures.

  Which creatures are targets is the server's derivation from the creature names
  (`BezgelorData.Paths.scan_targets/1`, mostly a guess: the tables link no creature to a scan mission).
  The plan follows it, and says when it is a guess (`basis/1`).
  """

  import Bitwise

  alias BezgelorData.Paths, as: PathData
  alias BezgelorWorld.Path.{Missions, Scientist}

  @doc "Scans still to make for a scan-type mission whose progress flags are `flags`."
  @spec scans_left(map(), non_neg_integer()) :: non_neg_integer()
  def scans_left(%{pathMissionTypeEnum: 2}, flags) do
    percent = Scientist.scan_percent()
    max(div(100 - min(flags, 100) + percent - 1, percent), 0)
  end

  def scans_left(row, flags), do: max(Missions.needed_for(row) - Missions.popcount(flags), 0)

  @doc """
  The plan of a scan-type mission (Scan, ScanChecklist, FieldStudy, SpecimenSurvey) in a world whose
  spawns are `spawns` (`%{creature_id => [%{live: boolean}]}`, `Knowledge.spawns/1`):

    * `{:ok, %{targets, scans, units}}`: the target creature ids, the scans still to make and the
      live units of those creatures in the world;
    * `{:error, :done}`, `{:error, :no_targets}` (the data derives no target creature), or
      `{:error, {:too_few_units, units, scans}}` (fewer live units than scans: each is scanned once).
  """
  @spec scan_plan(map(), non_neg_integer(), map()) :: {:ok, map()} | {:error, term()}
  def scan_plan(row, flags, spawns) do
    targets = Scientist.targets(row)
    scans = scans_left(row, flags)
    units = for c <- targets, sp <- Map.get(spawns, c, []), sp.live, do: sp

    cond do
      scans == 0 -> {:error, :done}
      targets == [] -> {:error, :no_targets}
      length(units) < scans -> {:error, {:too_few_units, length(units), scans}}
      true -> {:ok, %{targets: targets, scans: scans, units: length(units)}}
    end
  end

  @doc """
  The plan of a datacube discovery (24): the zone's datacubes that a creature holds and, in a player's own row
  (`BezgelorData.Paths.for_player/2`), that are for their side (`Scientist.zone_datacubes/2`), each counted once
  however many creatures hold it.

    * `{:ok, %{holders, left, needed}}`: `holders` is `%{datacube => [creature]}` for the cubes with a
      live holder in the world, `left` the discoveries still to make;
    * `{:error, :done}`, `{:error, :no_datacubes}` (the zone has none a creature holds), or
      `{:error, {:unreached, reachable, needed}}` (fewer cubes have a live holder in this world than the
      mission needs, so it cannot be completed from here).
  """
  @spec datacube_plan(map(), non_neg_integer(), map()) :: {:ok, map()} | {:error, term()}
  def datacube_plan(row, flags, spawns) do
    cubes = Scientist.zone_datacubes(row.objectId, Map.get(row, :side, 0))
    needed = Missions.needed_for(row)
    held = Enum.group_by(PathData.datacube_creatures(), &elem(&1, 1), &elem(&1, 0))

    holders =
      for d <- cubes,
          live = Enum.filter(Map.get(held, d, []), fn c -> Enum.any?(Map.get(spawns, c, []), & &1.live) end),
          live != [],
          into: %{},
          do: {d, live}

    cond do
      flags >= needed -> {:error, :done}
      cubes == [] -> {:error, :no_datacubes}
      map_size(holders) < needed -> {:error, {:unreached, map_size(holders), needed}}
      true -> {:ok, %{holders: holders, left: needed - flags, needed: needed}}
    end
  end

  @doc """
  The experimentation unit(s) of an Experimentation mission (22): `{creature, spawns_in_world}` for each
  creature the server links to the mission's experiment (`PathData.experimentation_for_creature/1`).
  The mission is not played (the rules are not known, see `describe_gap(_, {:experiment, _})`), only named.
  """
  @spec experiment_units(map(), map()) :: [{non_neg_integer(), non_neg_integer()}]
  def experiment_units(%{objectId: experiment}, spawns) do
    for {creature, ^experiment} <- PathData.experimentation_creatures(),
        do: {creature, length(Map.get(spawns, creature, []))}
  end

  @doc "How the mission's targets were found: the archive, `derived`, `derived (list by hand)`, or `guess (name holds 'X')`."
  @spec basis(map()) :: String.t()
  def basis(%{id: id}), do: PathData.scan_basis(id) || "unknown"

  @doc "True when a flag set `flags` has bit `index`."
  def bit?(flags, index), do: band(flags, bsl(1, index)) != 0

  @doc "The reason a scan mission cannot be played, as the report words it."
  @spec describe_gap(non_neg_integer(), term()) :: String.t()
  def describe_gap(mission, :no_targets) do
    "path mission #{mission}: server gap, no creature is derived as a scan target of this mission " <>
      "(the tables link none, and no creature name matches the mission's title or summary)"
  end

  def describe_gap(mission, {:experiment, units}) do
    "path mission #{mission}: server gap, experimentation is not modelled: the server completes it on the first " <>
      "attempt whatever the choices are (placeholder; the pattern rules and attempt count are unknown), " <>
      "so the bot does not play it; experiment unit(s) as {creature, spawns in this world}: #{inspect(units)}"
  end

  def describe_gap(mission, :no_datacubes) do
    "path mission #{mission}: server gap, no datacube of the mission's zone is held by a creature, so none can be discovered"
  end

  def describe_gap(mission, {:unreached, reachable, needed}) do
    "path mission #{mission}: server gap, #{needed} datacube(s) are needed but only #{reachable} have a creature " <>
      "that spawns in this world (the count is the zone's datacubes that some creature holds)"
  end

  def describe_gap(mission, {:too_few_units, units, scans}) do
    "path mission #{mission}: server gap, #{scans} scan(s) are needed but the world holds #{units} live unit(s) " <>
      "of the derived target creatures (a unit is scanned once per player)"
  end
end
