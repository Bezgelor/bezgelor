defmodule BezgelorWorld.MapPads do
  @moduledoc """
  For the tests of the teleport pads of the client's map that no captured unit marks (rule `map_pads` of
  `tools/teleporters/generate.py`): a player who walks onto one, and what stands beside it. `use BezgelorWorld.ScriptCase`
  in the test itself.
  """
  import ExUnit.Assertions
  import BezgelorWorld.ScriptCase

  alias BezgelorData.{Paths, Store}
  alias BezgelorWorld.{DesignedSpawns, Instances, ObjectiveTeleports, Teleporters}
  alias BezgelorWorld.Quest.{MemoryStore, Relations}
  alias BezgelorWorld.Zone.{Instance, PortalPads}

  @objectives [:objective0, :objective01, :objective02, :objective03, :objective04, :objective05]
  @indicators [
    :worldLocationsIdIndicator00,
    :worldLocationsIdIndicator01,
    :worldLocationsIdIndicator02,
    :worldLocationsIdIndicator03
  ]

  @doc "A zone of `world` with everything that stands in it."
  def pad_zone(world) do
    start_zone(
      world_id: world,
      instance_id: 880_000 + System.unique_integer([:positive]),
      load_timeout: 240_000
    )
  end

  @doc "A character id nobody else has, with no quests."
  def walker do
    id = 88_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    ExUnit.Callbacks.on_exit(fn -> MemoryStore.reset(id) end)
    id
  end

  @doc "The place of WorldLocation2 `id`."
  def place(id) do
    {:ok, l} = Store.get_world_location(id)
    {l.position0 / 1, l.position1 / 1, l.position2 / 1}
  end

  def offset({x, y, z}, dz), do: {x, y, z + dz}

  def distance({ax, ay, az}, {bx, by, bz}),
    do: :math.sqrt((ax - bx) ** 2 + (ay - by) ** 2 + (az - bz) ** 2)

  @doc "A player at `at`, one step taken: the first report after an arrival only notes the pads they stand on."
  def enter_at(zone, id, at, faction) do
    guid =
      enter(zone, connection(),
        id: id,
        position: at,
        character: [level: 50, faction_id: faction],
        health: 1_000_000
      )

    walk(zone, guid, [offset(at, 0.3)])
    collect_packets(300)
    guid
  end

  def walk(zone, guid, points) do
    for p <- points, do: Instance.player_moved(zone, guid, p, nil)
    _ = Instance.info(zone)
  end

  @doc """
  A player walks from beside the pad at WorldLocation2 `here` onto it and is carried to `there`, and a player who has
  landed there stays: neither standing on the pad nor a step on it sends them back.
  """
  def carries({world, _} = zone, id, here, there, faction) do
    guid = enter_at(zone, id, offset(place(here), 9.0), faction)
    refute_receive {:teleport_to, _}, 300
    walk(zone, guid, [place(here)])

    assert_receive {:teleport_to, %{world_id: ^world, position: landing}},
                   3_000,
                   "#{here} carries nobody"

    assert distance(landing, place(there)) < 0.5, "#{here} lands at #{inspect(landing)}"
    leave(zone, guid)

    guid = enter_at(zone, id, landing, faction)
    walk(zone, guid, [offset(landing, 1.0)])
    refute_receive {:teleport_to, _}, 800
    leave(zone, guid)
    landing
  end

  @doc """
  The pad under WorldLocation2 `here` that is the unit `creature`: a player walks onto it, and their connection takes
  them to `there`.
  """
  def unit_carries({world, instance} = zone, id, creature, here, there, faction) do
    assert PortalPads.walk_in_door?(creature)
    top = place(here)
    guid = enter_at(zone, id, offset(top, 12.0), faction)
    assert [%{entity: %{guid: pad}} | _] = creatures_of(zone, creature, top, 8.0)
    walk(zone, guid, [offset(top, 1.0)])
    assert_receive {:connection_message, {:use_portal, ^pad}}, 3_000, "#{creature} carries nobody"

    session = %{
      character_name: "Walker",
      character: %{level: 50, faction_id: faction},
      entity: %{position: offset(top, 1.0)},
      world_id: world,
      zone_id: world,
      instance_id: instance
    }

    assert {[], _} = Instances.portal_interact(%{session_data: session}, pad)
    assert_receive {:teleport_to, %{world_id: ^world, position: landing}}, 1_000
    assert distance(landing, place(there)) < 0.5, "#{creature} lands at #{inspect(landing)}"
    leave(zone, guid)
  end

  def leave(zone, guid) do
    {:ok, _} = Instance.leave(zone, guid)
    collect_packets(100)
  end

  def save(id, quest, state, objectives),
    do:
      MemoryStore.save_quest(id, %{
        id: quest,
        state: state,
        flags: 2,
        objectives: objectives,
        reset: nil
      })

  @doc """
  The creatures that stand within 5 m of WorldLocation2 `marker`. A pad fires again for a player who has left it by 6 m
  and comes back within 4 m of its centre, so nobody they come back to may stand there.
  """
  def beside_pad(world, marker) do
    at = place(marker)

    for({creature, position} <- units(world), distance(position, at) <= 5.0, do: creature)
    |> Enum.uniq()
    |> Enum.sort()
  end

  @doc "Every unit the data stands in the world: `{creature, position}`."
  def units(world) do
    captured =
      case Store.get_creature_spawns(world) do
        {:ok, zone} -> zone.creature_spawns ++ zone.object_spawns
        _ -> []
      end

    for %{creature_id: creature, position: [x, y, z]} <-
          captured ++ DesignedSpawns.for_world(world),
        do: {creature, {x, y, z}}
  end

  @doc """
  The people of a quest beside one of the pads `ids` (a teleporter's id, or the Creature2 of a pad that is a unit) whom a
  straight way leads to over the pad: `{pad, creature, quest}`. A pad takes whoever comes within its trigger, so a person
  beside one stands on the side the players come from. They come from the places of the quest's steps on the pad's level;
  where it has none there, from anywhere on the level. A person may stand behind the pad when the same person stands clear
  of it on that level too.
  """
  def behind_pad(world, ids) do
    people = quest_people()
    units = units(world)
    triggers = Enum.filter(triggers(world, units), &(&1.id in ids))

    assert Enum.sort(Enum.uniq(for t <- triggers, do: t.id)) == Enum.sort(ids),
           "not every pad of #{inspect(ids)} is there"

    for trigger <- triggers,
        {creature, at} <- Enum.uniq(units),
        beside?(at, trigger.position, 12.0, 8.0),
        quest <- Map.get(people, creature, []),
        crosses?(trigger, units, creature, at, quest),
        uniq: true,
        do: {trigger.id, creature, quest}
  end

  # The pads of the world, and the pads that are a unit of their own, wherever that unit stands.
  defp triggers(world, units) do
    doors =
      for {{creature, _quest}, _entry} <- ObjectiveTeleports.all().units,
          PortalPads.walk_in_door?(creature),
          into: MapSet.new(),
          do: creature

    Teleporters.live(world) ++
      for {creature, at} <- units,
          creature in doors,
          do: %{id: creature, world_id: world, position: at}
  end

  # The people of each quest by creature: who gives it, who takes it, and whom a step says to speak with.
  defp quest_people do
    for row <- Store.list(:quests),
        quest = Map.get(row, :id) || Map.get(row, :ID),
        talk = for(%{type: 5, data: creature} <- steps(quest), do: creature),
        creature <- Relations.givers(quest) ++ Relations.receivers(quest) ++ talk,
        uniq: true do
      {creature, quest}
    end
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
  end

  # Does a straight way to the person at `at` pass through the trigger, with no clear way to another of the same person?
  defp crosses?(trigger, units, creature, at, quest) do
    pad = trigger.position
    starts = starts(trigger, units, creature, quest)
    blocked? = fn at -> Enum.any?(starts, &through?(&1, at, trigger)) end

    blocked?.(at) and
      not Enum.any?(units, fn {other, position} ->
        other == creature and flat(position, at) > 1.0 and beside?(position, pad, 60.0, 8.0) and
          not blocked?.(position)
      end)
  end

  # Where the players of the quest come from: its steps' markers and units within 200 m of the pad, else every unit of the
  # pad's level within 60 m. Whoever stands within 12 m of the pad is beside it, not on the way.
  defp starts(%{world_id: world, position: pad}, units, creature, quest) do
    steps = steps(quest)

    markers =
      for step <- steps,
          key <- @indicators,
          id = Map.get(step, key),
          id not in [nil, 0],
          {:ok, l} <- [Store.get_world_location(id)],
          l.worldId == world,
          do: place(id)

    targets = steps |> Enum.flat_map(&step_units/1) |> MapSet.new() |> MapSet.delete(creature)
    stand = for {c, position} <- units, c in targets, do: position

    case for p <- markers ++ stand, beside?(p, pad, 200.0, 20.0), flat(p, pad) > 12.0, do: p do
      [] -> for {_, p} <- units, beside?(p, pad, 60.0, 8.0), flat(p, pad) > 12.0, do: p
      places -> places
    end
  end

  defp steps(quest_id) do
    {:ok, quest} = Store.get_quest(quest_id)

    for key <- @objectives,
        id = Map.get(quest, key),
        id not in [nil, 0],
        {:ok, step} <- [Store.get_quest_objective(id)],
        do: step
  end

  # Kill, speak with and activate name a creature; the types of a group name its TargetGroup.
  defp step_units(%{type: type, data: data} = step) do
    own = if type in [2, 5, 12], do: [data], else: []
    group = if type in [8, 14, 16, 31, 33], do: Paths.target_group_creatures(data), else: []
    own ++ group ++ Paths.target_group_creatures(Map.get(step, :targetGroupIdRewardPane) || 0)
  end

  defp beside?({_, y, _} = position, {_, pad_y, _} = pad, reach, height),
    do: flat(position, pad) <= reach and abs(y - pad_y) <= height

  # Does the straight way from `a` to `b`, seen from above, pass through the trigger?
  defp through?({ax, _, az}, {bx, _, bz}, trigger) do
    {cx, _, cz} = trigger.position
    {dx, dz} = {bx - ax, bz - az}
    t = ((cx - ax) * dx + (cz - az) * dz) / max(dx * dx + dz * dz, 1.0e-6)
    t = t |> max(0.0) |> min(1.0)
    radius = Map.get(trigger, :radius) || Teleporters.radius()
    flat({ax + t * dx, 0.0, az + t * dz}, {cx, 0.0, cz}) <= radius
  end

  defp flat({ax, _, az}, {bx, _, bz}), do: :math.sqrt((ax - bx) ** 2 + (az - bz) ** 2)
end
