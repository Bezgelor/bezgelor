defmodule BezgelorWorld.FarsideTwinsTest do
  @moduledoc """
  Farside (world 1421) is one half for the Exiles and one for the Dominion, and the client has many of its units twice, one
  for each side, under one name: Lost Relic is 38862 for "Lost Relics" (7878) and 40033 for "Traces of the Eldan" (7879).
  The archive our spawns come from keys a creature by its name, so one of the two had the places of both, and in the other
  side's half stood a unit that side can neither use nor count.

  Nothing here lists units: whose unit it is and where its own places are is read from the client's tables, for every name.
  The tool that shares the sightings out is `tools/spawn_importer/jabbithole_spawns.py` (step 5 f).
  """
  use ExUnit.Case, async: true

  import Bitwise

  alias BezgelorData.{Names, Paths, Store}
  alias BezgelorWorld.Challenge
  alias BezgelorWorld.Zone.Creatures

  @farside 1421
  @exile 1
  @dominion 2
  @both 3
  # Further than this from every place the tables name, a unit is not told to be anyone's by them. The furthest a unit of
  # the quests stands from its own circle's edge is 68 m; an Experimental Console no quest asks for stands 110 m from one.
  @reach 100.0
  # "The Caretaker" and "Lucent" are holograms that stand in many places for a while; which of their places are real is
  # another question than whose they are.
  @elsewhere ["The Caretaker", "Lucent"]
  # They come with what the player does, and stand nowhere before.
  @scripted ["Beach Bum"]

  setup_all do
    {:ok, defs, _} = Creatures.world_spawn_defs(@farside)
    stands = Enum.group_by(defs, & &1.creature_id, &point(&1.position))
    {:ok, stands: stands, pairs: pairs()}
  end

  test "no unit of one side stands at the other side's place", %{stands: stands, pairs: pairs} do
    assert length(pairs) > 40

    wrong =
      for {name, units} <- pairs,
          name not in @elsewhere,
          {unit, side, own} <- units,
          at <- Map.get(stands, unit, []),
          theirs = for({_, s, places} <- units, s != side, p <- places, do: p),
          gap(at, theirs) <= @reach,
          gap(at, theirs) < gap(at, own),
          do: {name, unit, at}

    assert wrong == [], "#{length(wrong)} units of the other side:\n" <> lines(wrong)
  end

  test "each step that counts such a unit has as many as it asks for at its place", %{
    stands: stands,
    pairs: pairs
  } do
    names = for {name, _} <- pairs, name not in (@elsewhere ++ @scripted), do: name

    steps =
      for {step, side, units, places} <- steps(),
          name(hd(units)) in names,
          do: {step, side, units, places}

    assert Enum.any?(steps, &(elem(&1, 1) == @dominion)) and
             Enum.any?(steps, &(elem(&1, 1) == @exile))

    short =
      for {step, side, units, places} <- steps,
          # of its own side's: a group may name both
          own = Enum.filter(units, &(side(&1) in [0, side] or side == @both)),
          n =
            Enum.count(Enum.flat_map(own, &Map.get(stands, &1, [])), &(gap(&1, places) <= @reach)),
          n < step.count,
          do: {name(hd(units)), step.id, "#{n} of #{step.count}"}

    assert short == [], "#{length(short)} steps without their units:\n" <> lines(short)
  end

  test "where the tables give each side a unit and a place of its own, each has its unit there",
       %{stands: stands, pairs: pairs} do
    empty =
      for {name, units} <- pairs,
          name not in (@elsewhere ++ @scripted),
          {unit, side, own} <- units,
          # a place each side has for itself
          not Enum.any?(units, fn {_, s, places} -> s != side and gap(hd(own), places) == 0.0 end),
          Enum.any?(units, fn {other, _, _} -> Map.has_key?(stands, other) end),
          same = for({u, s, _} <- units, s == side, at <- Map.get(stands, u, []), do: at),
          not Enum.any?(same, &(gap(&1, own) <= @reach)),
          do: {name, unit, hd(own)}

    assert empty == [], "#{length(empty)} units stand at none of their places:\n" <> lines(empty)
  end

  # The units whose own places no table names: {unit, its side, where the archive saw one of the name, what tells whose it is}.
  # The same table with the other side's unit says where that one stands.
  @named [
    # It offers 8001, and a recording shows the Dominion's player take it there
    # (https://www.youtube.com/watch?v=5VBcHQuKVWI&t=2440, 2018).
    {38_221, 38_220, [{1397.0, -2031.0}], [{1278.0, -1132.0}]},
    # It offers 7999 (the same recording, t=2479). The Exiles' offers 7924
    # (https://www.youtube.com/watch?v=4euUaA8luac&t=666, 2015).
    {38_219, 38_554, [{1282.0, -2126.0}, {1779.0, -2119.0}],
     [{1281.0, -933.0}, {1785.0, -934.0}]},
    # Their descriptions name the side, and each scene stands once in each half.
    {59_137, 59_135, [{2980.0, -2026.0}], [{3008.0, -1077.0}]},
    {59_138, 59_136, [{2979.0, -2026.0}], [{3008.0, -1076.0}]},
    {38_227, 38_224, [{4909.0, -1733.0}], []},
    # "Q6494", the Dominion's quest, and "Q6162", the Exiles'.
    {29_572, 27_982, [{3062.0, -5880.0}], [{2906.0, -5857.0}]},
    # Spigo takes the bounty in at two places of each side.
    {29_360, 27_647, [{4047.0, -5277.0}, {4210.0, -6160.0}],
     [{4259.0, -5962.0}, {4319.0, -5688.0}]},
    # Two beacons of one name 14 m apart, each on its own mission's marker.
    {29_824, 28_870, [{3435.0, -5661.0}], [{3441.0, -5674.0}]}
  ]

  for {dominion, exile, there, here} <- @named do
    test "#{dominion} stands at the Dominion's place and #{exile} at the Exiles'", %{
      stands: stands
    } do
      for {unit, places} <- [{unquote(dominion), unquote(there)}, {unquote(exile), unquote(here)}] do
        stand = stands |> Map.get(unit, []) |> Enum.map(fn {x, _, z} -> {x, z} end) |> Enum.sort()
        assert length(stand) == length(places), "#{unit} stands at #{inspect(stand)}"

        for {{x, z}, {px, pz}} <- Enum.zip(stand, Enum.sort(places)),
            do:
              assert(
                abs(x - px) < 2.0 and abs(z - pz) < 2.0,
                "#{unit} stands at #{inspect(stand)}"
              )
      end
    end
  end

  # --- the client's tables -------------------------------------------------------------------------------------------

  # [{name, [{unit, its side, its own places}]}]: the names both sides have a unit of, each with a place of its own.
  defp pairs do
    own_places()
    |> Enum.map(fn {unit, places} -> {unit, side(unit), Enum.uniq(places)} end)
    |> Enum.filter(fn {unit, side, _} -> side in [@exile, @dominion] and name(unit) != nil end)
    |> Enum.group_by(fn {unit, _, _} -> name(unit) end)
    |> Enum.filter(fn {_, units} ->
      units |> Enum.map(&elem(&1, 1)) |> Enum.uniq() |> length() == 2
    end)
  end

  # %{unit => [{x, y, z, radius}]} of this world: the steps of the quests that count it, where it takes a quest in, and
  # what a depot, a datacube, a path mission's unit and a challenge's unit name.
  defp own_places do
    counted =
      for {_step, side, units, places} <- steps(),
          unit <- units,
          side in [side(unit), @both],
          p <- places,
          do: {unit, p}

    (counted ++ taken_in() ++ depots() ++ datacubes() ++ missions() ++ challenges())
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
  end

  defp steps do
    for quest <- Store.list(:quests),
        {key, id} <- quest,
        String.starts_with?(Atom.to_string(key), "objective"),
        is_integer(id) and id > 0,
        {:ok, step} <- [Store.get_quest_objective(id)],
        places = Enum.flat_map(0..3, &place(Map.get(step, :"worldLocationsIdIndicator0#{&1}"))),
        places != [],
        units = Enum.filter(step_units(step), &match?({:ok, _}, Store.get_creature_full(&1))),
        units != [],
        do: {step, quest_side(quest), units, places}
  end

  # What a step's `data` or its reward pane names, by its type.
  defp step_units(%{type: type, data: data} = step) do
    pane = Map.get(step, :targetGroupIdRewardPane) || 0

    cond do
      type in [2, 3, 4, 5, 9, 10, 12, 21, 46] and match?({:ok, _}, Store.get_creature_full(data)) ->
        [data]

      type in [5, 25, 28, 32] ->
        Paths.target_group_creatures(pane)

      type in [8, 14, 16, 23] ->
        Paths.target_group_creatures(data)

      true ->
        []
    end
  end

  defp taken_in do
    for unit <- Store.list(:creatures_full),
        {key, quest} <- unit,
        is_integer(quest) and quest > 0 and
          String.starts_with?(Atom.to_string(key), "questIdReceive"),
        {:ok, q} <- [Store.get_quest(quest)],
        key <- [
          :WorldLocation2IdReceiver,
          :worldLocation2IdAltReceiver00,
          :worldLocation2IdAltReceiver01,
          :worldLocation2IdAltReceiver02
        ],
        p <- place(Map.get(q, key)),
        do: {id(unit), p}
  end

  defp depots do
    for g <- Paths.rows(:improvement_group),
        g.creature2IdDepot > 0,
        p <- place(g.worldLocation2IdDisplayPoint),
        do: {g.creature2IdDepot, p}
  end

  defp datacubes do
    for unit <- Store.list_referencing(:creatures_full, :datacubeId),
        {:ok, cube} <- [Store.get(:datacubes, unit.datacubeId)],
        p <- place(cube.worldLocation2Id),
        do: {id(unit), p}
  end

  # An experiment's unit, and a Soldier's beacon.
  defp missions do
    experiments =
      for %{pathMissionTypeEnum: 22} = m <- Store.list(:path_missions),
          unit <- Store.list_referencing(:creatures_full, :pathScientistExperimentationId),
          unit.pathScientistExperimentationId == m.objectId,
          p <- place(m.worldLocation2Id00),
          do: {id(unit), p}

    beacons =
      for unit <- Store.list_referencing(:creatures_full, :pathMissionIdSoldier),
          m = Paths.mission(unit.pathMissionIdSoldier),
          p <- place(m.worldLocation2Id00),
          do: {id(unit), p}

    experiments ++ beacons
  end

  # The units of a challenge that no table but their own label ties to it ("Farside - Ch954").
  defp challenges do
    for c <- Store.list(:challenges),
        p <- place(c.worldLocation2IdIndicator),
        unit <- Challenge.labelled_creatures(id(c)),
        {:ok, row} <- [Store.get_creature_full(unit)],
        Regex.match?(~r/\bch ?#{id(c)}\b/i, Map.get(row, :description) || ""),
        do: {unit, p}
  end

  # Whose unit it is: who it can be seen or used by, then the quests it gives and takes, then those that count it, its
  # datacube, its faction.
  defp side(unit) do
    cached({:side, unit}, fn ->
      {:ok, row} = Store.get_creature_full(unit)

      gates =
        for {key, v} <- row,
            String.starts_with?(Atom.to_string(key), "prerequisiteId"),
            do: gate(v, 0)

      state = quest_side(Map.get(row, :questAnimStateId))

      served =
        for {key, q} <- row,
            String.starts_with?(Atom.to_string(key), ["questIdGiven", "questIdReceive"]),
            do: quest_side(q)

      cube =
        case Store.get(:datacubes, Map.get(row, :datacubeId) || 0) do
          {:ok, %{datacubeFactionEnum: f}} -> f
          :error -> 0
        end

      faction = %{170 => @dominion, 171 => @exile}[row.factionId] || 0

      Enum.find_value([[state | gates], served, [cube], [faction]], 0, fn sides ->
        case Enum.reduce(sides, 0, &bor/2) do
          0 -> nil
          s -> s
        end
      end)
    end)
  end

  # The sides a prerequisite lets through: the player's base faction (type 250: 166 Dominion, 167 Exile), a quest's state
  # (6, 43, 94), or another prerequisite (11).
  defp gate(id, depth) when id in [0, nil] or depth > 4, do: 0

  defp gate(id, depth) do
    case Store.get_prerequisite(id) do
      {:ok, p} ->
        for i <- 0..2, reduce: 0 do
          acc ->
            [type, comparison, value, object] =
              for k <- ["prerequisiteTypeId", "prerequisiteComparisonId", "value", "objectId"],
                  do: Map.get(p, :"#{k}#{i}") || 0

            bor(acc, condition(type, comparison, value, object, depth))
        end

      :error ->
        0
    end
  end

  defp condition(250, 1, 166, _, _), do: @dominion
  defp condition(250, 1, 167, _, _), do: @exile
  defp condition(type, _, _, quest, _) when type in [6, 43, 94], do: quest_side(quest)
  defp condition(11, _, _, id, depth), do: gate(id, depth + 1)
  defp condition(_, _, _, _, _), do: 0

  defp quest_side(%{questPlayerFactionEnum: f}), do: elem({@exile, @dominion, @both}, f)

  defp quest_side(id) when is_integer(id) and id > 0 do
    case Store.get_quest(id) do
      {:ok, q} -> quest_side(q)
      :error -> 0
    end
  end

  defp quest_side(_), do: 0

  defp place(id) when is_integer(id) and id > 0 do
    case Store.get_world_location(id) do
      {:ok, %{worldId: @farside} = l} -> [{l.position0, l.position1, l.position2, l.radius}]
      _ -> []
    end
  end

  defp place(_), do: []

  defp point([x, y, z]), do: {x, y, z}
  defp point({_, _, _} = at), do: at

  # Metres from the nearest of the circles' edges, seen from above; 0 inside one.
  defp gap({x, _, z}, places),
    do:
      places
      |> Enum.map(fn {px, _, pz, r} ->
        max(0.0, :math.sqrt((x - px) ** 2 + (z - pz) ** 2) - r)
      end)
      |> Enum.min(fn -> 1.0e9 end)

  defp gap({x, y, z, _r}, places), do: gap({x, y, z}, places)

  defp name(unit) do
    cached({:name, unit}, fn ->
      with {:ok, row} <- Store.get_creature_full(unit),
           do: Names.text(row.localizedTextIdName),
           else: (_ -> nil)
    end)
  end

  defp id(row), do: Map.get(row, :id) || Map.get(row, :ID)

  defp cached(key, fun) do
    with nil <- Process.get(key) do
      value = fun.()
      Process.put(key, value)
      value
    end
  end

  defp lines(list), do: Enum.map_join(list, "\n", &("  " <> inspect(&1)))
end
