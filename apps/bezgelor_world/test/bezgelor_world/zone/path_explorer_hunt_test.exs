defmodule BezgelorWorld.Zone.PathExplorerHuntTest do
  @moduledoc """
  Explorer scavenger hunts in the real world, as the client plays them (#1149: Leona's Research could not
  be collected): Celestial Alchemist (mission 1716, Celestion) is started at Leona, its clues are an object
  to use (ClientActivateUnitCast), a bird to kill and a place to search. The kinds are the client's
  PathMission.ExplorerScavengerClueType: CreatureDrop 0, ActivateCreature 1, Dig 2. A started hunt is state
  flag bit 30 of its mission, so it outlives the visit.
  """
  use BezgelorWorld.ScriptCase, async: false

  import Bitwise

  alias BezgelorData.Paths, as: PathData
  alias BezgelorData.Store
  alias BezgelorProtocol.{PacketReader, PacketWriter}
  alias BezgelorWorld.DayOne.Knowledge
  alias BezgelorWorld.Faction
  alias BezgelorWorld.Handler.PathMissionHandler
  alias BezgelorWorld.Path.{Explorer, MemoryStore, Missions}

  @moduletag timeout: 300_000

  @hunt 1716
  @started bsl(1, 30)
  @leona_at {1146.1, -952.6, -2381.7}
  @research_at {1081.5, -895.8, -2412.1}
  @mossbeak 30_330

  setup do
    id = 74_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    zone = start_zone(world_id: 51, instance_id: 840_000 + System.unique_integer([:positive]))
    {:ok, id: id, zone: zone}
  end

  defp join(zone, id, {x, y, z}) do
    guid =
      enter(zone, connection(),
        id: id,
        position: {x + 1.5, y, z},
        character: [level: 7, faction_id: 167, active_path: 3, world_zone_id: 248],
        health: 1_000_000
      )

    _ = Instance.info(zone)
    guid
  end

  defp beside(zone, guid, {x, y, z}) do
    Instance.player_moved(zone, guid, {x + 1.5, y, z}, nil)
    _ = Instance.info(zone)
  end

  defp start_hunt(zone, guid) do
    assert [leona] = creatures_of(zone, 31_080, @leona_at, 10.0)
    Instance.activate_unit(zone, guid, leona.entity.guid)
    _ = await_packet(:server_path_explorer_scavenger_hunt_clue_add_unit_list, 5_000)
  end

  # ClientActivateUnitCast: the server confirms the client's own cast.
  defp press(zone, guid, unit) do
    Instance.activate_unit(zone, guid, unit.entity.guid, :cast, 1)
    _ = await_packet(:server_spell_confirm_cast, 3_000)
  end

  defp progress(id),
    do: Map.get(MemoryStore.dump(id).missions, @hunt) || Missions.new(PathData.mission(@hunt))

  defp solved?(id, index), do: Missions.bit?(progress(id), index)

  defp clue_ids(packets, op) do
    skip = if op == :server_path_explorer_scavenger_hunt_clue_add_world_location, do: 17, else: 0

    for {^op, data} <- packets do
      r = PacketReader.new(data)
      r = if skip > 0, do: r |> PacketReader.read_bits(skip) |> elem(2), else: r
      {:ok, clue, _} = PacketReader.read_bits(r, 14)
      clue
    end
  end

  test "Leona's Research counts for the started hunt", %{id: id, zone: zone} do
    guid = join(zone, id, @leona_at)
    start_hunt(zone, guid)
    assert [research] = creatures_of(zone, 31_119, @research_at, 10.0)
    beside(zone, guid, research.entity.position)
    press(zone, guid, research)
    assert eventually(fn -> solved?(id, 0) end, 6_000)
  end

  test "a CreatureDrop clue counts on the kill, not on a use", %{id: id, zone: zone} do
    guid = join(zone, id, @leona_at)
    start_hunt(zone, guid)
    assert [bird | _] = creatures_of(zone, @mossbeak, @leona_at, 5_000.0)
    beside(zone, guid, bird.entity.position)

    Instance.activate_unit(zone, guid, bird.entity.guid, :plain)
    _ = Instance.info(zone)
    refute solved?(id, 1)

    damage(zone, bird.entity.guid, guid, 10_000_000)
    assert eventually(fn -> solved?(id, 1) end, 3_000)
  end

  test "the client is told that the hunt has started", %{id: id, zone: zone} do
    guid = join(zone, id, @leona_at)
    assert band(progress(id).state_flags, @started) == 0
    start_hunt(zone, guid)
    assert band(progress(id).state_flags, @started) != 0
  end

  test "a started hunt is still started after a relog, its open clues sent again, to the end", %{
    id: id,
    zone: zone
  } do
    guid = join(zone, id, @leona_at)
    start_hunt(zone, guid)
    assert [bird | _] = creatures_of(zone, @mossbeak, @leona_at, 5_000.0)
    damage(zone, bird.entity.guid, guid, 10_000_000)
    assert eventually(fn -> solved?(id, 1) end, 3_000)

    {:ok, _} = Instance.leave(zone, guid)
    _ = collect_packets(300)
    guid = join(zone, id, @research_at)
    packets = collect_packets(1_000)
    assert clue_ids(packets, :server_path_explorer_scavenger_hunt_clue_add_unit_list) == [248]

    assert clue_ids(packets, :server_path_explorer_scavenger_hunt_clue_add_world_location) == [
             467
           ]

    assert [research] = creatures_of(zone, 31_119, @research_at, 10.0)
    press(zone, guid, research)
    assert eventually(fn -> solved?(id, 0) end, 6_000)

    {2, dig} = List.keyfind(Explorer.clues(PathData.mission(@hunt)), 2, 0)
    beside(zone, guid, Explorer.dig_site(dig).position)
    Instance.path_mission(zone, guid, {:search, dig.id})
    assert eventually(fn -> progress(id).completed end, 3_000)
  end

  # The hunt's dig clue and the centre of its circle, 60 units in radius.
  defp dig_place do
    {2, dig} = List.keyfind(Explorer.clues(PathData.mission(@hunt)), 2, 0)
    {:ok, place} = Store.get(:world_locations, dig.worldLocation2IdMiniMap)
    assert place.radius == 60.0
    {dig, {place.position0, place.position1, place.position2}}
  end

  test "a dig counts 45 units from the centre of the clue's circle", %{id: id, zone: zone} do
    guid = join(zone, id, @leona_at)
    start_hunt(zone, guid)
    {dig, {x, y, z}} = dig_place()

    # The client shows the button there (radius band 1), and the marker's middle is out of sight.
    Instance.player_moved(zone, guid, {x + 45.0, y, z}, nil)
    _ = collect_packets_for(100)
    dig_from_client(zone, guid, 78, 1, dig.id)

    # The character digs for 2 s (the spell of band 1), and the clue is solved as that ends. The digger's own client
    # has made the cast and gets it confirmed under its number, not started a second time.
    assert <<78::little-32, _::binary>> = await_packet(:server_spell_confirm_cast, 1_000)
    sent = collect_packets_for(1_200)

    refute Enum.any?(sent, fn
             {:server_spell_start, <<_cast::little-32, spell::little-24, _::binary>>} ->
               Bitwise.band(spell, 0x3FFFF) == 27_713

             _ ->
               false
           end)

    refute solved?(id, 2)
    assert eventually(fn -> solved?(id, 2) end, 3_000)
    refute Enum.any?(collect_packets_for(300), &(elem(&1, 0) == :server_spell_cast_result))
  end

  test "who walks off while digging has not found it", %{id: id, zone: zone} do
    guid = join(zone, id, @leona_at)
    start_hunt(zone, guid)
    {dig, {x, y, z}} = dig_place()
    Instance.player_moved(zone, guid, {x + 45.0, y, z}, nil)
    _ = collect_packets_for(100)
    dig_from_client(zone, guid, 81, 1, dig.id)
    await_packet(:server_spell_confirm_cast, 1_000)
    # (a cast keeps through the first second of movement, and through a drift of a metre after it)
    _ = collect_packets_for(1_100)
    Instance.player_moved(zone, guid, {x + 45.2, y, z}, nil)
    Instance.player_moved(zone, guid, {x + 48.0, y, z}, nil)
    _ = collect_packets_for(3_000)
    refute solved?(id, 2)
  end

  test "who leaves the zone while digging has not found it, and digs again on return", %{
    id: id,
    zone: zone
  } do
    guid = join(zone, id, @leona_at)
    start_hunt(zone, guid)
    {dig, {x, y, z}} = dig_place()
    Instance.player_moved(zone, guid, {x + 45.0, y, z}, nil)
    dig_from_client(zone, guid, 82, 1, dig.id)
    await_packet(:server_spell_confirm_cast, 1_000)
    assert {:ok, _} = Instance.leave(zone, guid)
    _ = collect_packets_for(2_500)
    refute solved?(id, 2)
    guid = join(zone, id, {x + 45.0, y, z})
    dig_from_client(zone, guid, 83, 1, dig.id)
    assert eventually(fn -> solved?(id, 2) end, 4_000)
  end

  test "a dig outside the circle finds nothing and is refused as the cast it is", %{
    id: id,
    zone: zone
  } do
    guid = join(zone, id, @leona_at)
    start_hunt(zone, guid)
    {dig, {x, y, z}} = dig_place()

    # "Invalid position", for the spell of radius band 0.
    Instance.player_moved(zone, guid, {x + 90.0, y, z}, nil)
    dig_from_client(zone, guid, 77, 0, dig.id)
    assert refusal(await_packet(:server_spell_cast_result, 3_000)) == {77, 27_712, 174}
    refute solved?(id, 2)
  end

  test "a dig belongs to a started hunt, as the use of an object does", %{id: id, zone: zone} do
    guid = join(zone, id, @leona_at)
    {dig, at} = dig_place()
    Instance.player_moved(zone, guid, at, nil)
    dig_from_client(zone, guid, 79, 2, dig.id)
    _ = collect_packets_for(500)
    refute solved?(id, 2)

    # Leona is half a kilometre away: nobody uses a unit their client is not shown.
    beside(zone, guid, @leona_at)
    start_hunt(zone, guid)
    Instance.player_moved(zone, guid, at, nil)
    dig_from_client(zone, guid, 80, 2, dig.id)
    # (3 s of digging)
    assert eventually(fn -> solved?(id, 2) end, 6_000)
  end

  # ClientCastPathExplorerSearching: the client's cast id, the radius band, the clue.
  defp dig_from_client({world, instance}, guid, cast, band, clue) do
    writer =
      PacketWriter.new()
      |> PacketWriter.write_bits(cast, 32)
      |> PacketWriter.write_bits(band, 2)
      |> PacketWriter.write_bits(clue, 14)

    session = %{session_data: %{entity_guid: guid, world_id: world, instance_id: instance}}
    {:ok, _} = PathMissionHandler.Searching.handle(PacketWriter.to_binary(writer), session)
  end

  defp refusal(payload) do
    {:ok, cast, r} = PacketReader.read_bits(PacketReader.new(payload), 32)
    {:ok, spell, r} = PacketReader.read_bits(r, 18)
    {:ok, result, _} = PacketReader.read_bits(r, 9)
    {cast, spell, result}
  end

  test "a clue whose row names no unit is given the one at its place, in a started hunt only", %{
    id: id,
    zone: zone
  } do
    # Receiving Stolen Property (880): "One piece of the relic was stored in a lockbox", Dominion Lockbox 23136.
    mission = PathData.mission(880)
    start = Explorer.hunt(mission).creature2IdStart
    [giver | _] = creatures_of(zone, start, {0.0, 0.0, 0.0}, 100_000.0)
    {x, y, z} = giver.entity.position

    guid =
      enter(zone, connection(),
        id: id,
        position: {x + 1.5, y, z},
        character: [
          level: 50,
          faction_id: 166,
          active_path: 3,
          world_zone_id: PathData.episode(mission.pathEpisodeId).worldZoneId
        ],
        health: 1_000_000
      )

    saved = fn -> Map.get(MemoryStore.dump(id).missions, 880) || Missions.new(mission) end
    [box | _] = creatures_of(zone, 23_136, {x, y, z}, 100_000.0)
    beside(zone, guid, box.entity.position)
    Instance.activate_unit(zone, guid, box.entity.guid, :plain)
    _ = Instance.info(zone)
    refute Missions.bit?(saved.(), 0)

    beside(zone, guid, giver.entity.position)
    Instance.activate_unit(zone, guid, giver.entity.guid)
    assert eventually(fn -> Missions.hunt_started?(saved.()) end, 5_000)

    beside(zone, guid, box.entity.position)
    Instance.activate_unit(zone, guid, box.entity.guid, :plain)
    assert eventually(fn -> Missions.bit?(saved.(), 0) end, 3_000)
  end

  test "a hunt that was not started gets no clues on entry and counts nothing", %{
    id: id,
    zone: zone
  } do
    guid = join(zone, id, @research_at)
    packets = collect_packets(1_000)
    assert clue_ids(packets, :server_path_explorer_scavenger_hunt_clue_add_unit_list) == []
    assert [research] = creatures_of(zone, 31_119, @research_at, 10.0)
    press(zone, guid, research)
    _ = collect_packets(4_000)
    refute solved?(id, 0)
  end

  # The hunts whose start creature and clues all have a spawn (docs/design/explorer-hunts-doors-and-checklists.md).
  @playable [311, 700, 792, 816, 843, 879, 881, 1132, 1140, 1156, 1189, 1309, 1325, 1338, 1385] ++
              [
                1689,
                1701,
                1716,
                1746,
                1843,
                1853,
                1949,
                1954,
                1956,
                2094,
                3059,
                3062,
                3165,
                3169,
                3234
              ] ++
              [713, 787, 815, 880, 1483, 2082, 2311] ++
              [1583, 2274, 2310, 2356, 2959] ++ [2204, 2382, 3090, 3094, 3209]

  @tag timeout: 900_000
  test "every hunt with its units in the world can be played to the end", %{id: id} do
    failed =
      @playable
      |> Enum.map(&PathData.mission/1)
      |> Enum.group_by(&PathData.episode(&1.pathEpisodeId).worldId)
      |> Enum.flat_map(fn {world, missions} ->
        zone =
          start_zone(world_id: world, instance_id: 850_000 + System.unique_integer([:positive]))

        # `start_zone/1` gives a test's first zone the database, and this test starts several: a kill reads the bags.
        [{pid, _}] = Registry.lookup(BezgelorWorld.ZoneRegistry, zone)
        Ecto.Adapters.SQL.Sandbox.allow(BezgelorDb.Repo, self(), pid)

        for {m, n} <- Enum.with_index(missions),
            unsolved = play(zone, m, id + 100_000 + n),
            do: {m.id, unsolved}
      end)

    assert failed == []
  end

  # Plays mission `m`; nil, or what is left of it.
  defp play(zone, m, id) do
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    start = Explorer.hunt(m).creature2IdStart
    [giver | _] = creatures_of(zone, start, {0.0, 0.0, 0.0}, 100_000.0)
    {x, y, z} = giver.entity.position

    guid =
      enter(zone, connection(),
        id: id,
        position: {x + 1.5, y, z},
        character: [
          level: 50,
          faction_id: if(m.pathMissionFactionEnum == 2, do: 166, else: 167),
          active_path: 3,
          world_zone_id: PathData.episode(m.pathEpisodeId).worldZoneId
        ],
        health: 1_000_000_000
      )

    saved = fn -> Map.get(MemoryStore.dump(id).missions, m.id) || Missions.new(m) end
    Instance.activate_unit(zone, guid, giver.entity.guid)

    if eventually(fn -> Missions.hunt_started?(saved.()) end, 5_000) do
      for {index, clue} <- Explorer.clues(m) do
        solve(zone, guid, Explorer.clue_kind(clue), clue, {x, y, z})
        eventually(fn -> saved.().completed or Missions.bit?(saved.(), index) end, 8_000)
      end
    end

    {:ok, _} = Instance.leave(zone, guid)
    _ = collect_packets(100)
    unless saved.().completed, do: saved.()
  end

  defp solve(zone, guid, :dig, clue, _near) do
    Instance.player_moved(zone, guid, Explorer.dig_site(clue).position, nil)
    Instance.path_mission(zone, guid, {:search, clue.id})
  end

  defp solve(zone, guid, kind, clue, near) do
    [unit | _] =
      for c <- Explorer.clue_creatures(clue),
          u <- creatures_of(zone, c, near, 100_000.0),
          # (one an earlier hunt killed)
          u.ai.state != :dead,
          do: u

    beside(zone, guid, unit.entity.position)
    {:ok, row} = Store.get_creature_full(unit.entity.creature_id)

    cond do
      kind == :kill -> damage(zone, unit.entity.guid, guid, 100_000_000)
      row.spell4IdActivate00 == 0 -> Instance.activate_unit(zone, guid, unit.entity.guid, :plain)
      true -> use_unit(zone, guid, unit)
    end
  end

  # ClientActivateUnitCast, with the client's yes to a spell that opens an interaction window (ServerSpellStart).
  defp use_unit(zone, guid, unit) do
    _ = collect_packets(50)
    Instance.activate_unit(zone, guid, unit.entity.guid, :cast, 1)

    receive do
      {:sent, :server_spell_confirm_cast, _, _} ->
        :ok

      {:sent, :server_spell_start, <<cast_id::little-32, _::binary>>, _} ->
        Instance.client_side_interaction(zone, guid, cast_id, 3)
        Instance.client_side_interaction(zone, guid, cast_id, 1)
    after
      3_000 -> :ok
    end
  end

  describe "the clues of every hunt" do
    # `{mission, world, clue index, kind, the spawned creatures of the clue}`.
    defp clues do
      for m <- Store.list(:path_missions), m.pathMissionTypeEnum == 13 do
        world = PathData.episode(m.pathEpisodeId).worldId
        spawns = Knowledge.spawns(world)

        for {index, clue} <- Explorer.clues(m), Explorer.clue_kind(clue) != :dig do
          here =
            for c <- Explorer.clue_creatures(clue),
                live = Enum.filter(Map.get(spawns, c, []), & &1.live),
                live != [],
                do: {c, live}

          {m, index, Explorer.clue_kind(clue), here}
        end
      end
      |> List.flatten()
    end

    test "a clue whose row leaves its unit out has that unit at its place" do
      by_id =
        for m <- Store.list(:path_missions),
            m.pathMissionTypeEnum == 13,
            {_, clue} <- Explorer.clues(m),
            into: %{},
            do: {clue.id, clue}

      for {id, creature} <- Explorer.clue_units() do
        clue = Map.fetch!(by_id, id)
        assert {clue.creature2Id, clue.targetGroupId} == {0, 0}
        assert Explorer.clue_kind(clue) == :activate
        assert Explorer.clue_creatures(clue) == [creature]
        {:ok, wl} = Store.get(:world_locations, clue.worldLocation2IdMiniMap)

        assert Enum.any?(Map.get(Knowledge.spawns(wl.worldId), creature, []), fn u ->
                 {x, _y, z} = u.position
                 off = :math.sqrt((x - wl.position0) ** 2 + (z - wl.position2) ** 2)
                 u.live and off <= wl.radius
               end),
               "clue #{id}: no #{creature} in its circle"
      end
    end

    test "a unit with an activate spell is used, never killed" do
      wrong =
        for {m, index, :kill, here} <- clues(),
            {c, _} <- here,
            {:ok, row} <- [Store.get_creature_full(c)],
            row.spell4IdActivate00 != 0,
            do: {m.id, index, c}

      assert wrong == []
    end

    test "what a clue wants killed is a unit its player may fight" do
      wrong =
        for {m, index, :kill, [_ | _] = here} <- clues(),
            not Enum.any?(here, &fightable?(m, &1)),
            do: {m.id, index, Enum.map(here, &elem(&1, 0))}

      assert wrong == []
    end

    defp fightable?(m, {c, live}) do
      {:ok, row} = Store.get_creature_full(c)

      factions =
        case m.pathMissionFactionEnum do
          1 -> [167]
          2 -> [166]
          _ -> [166, 167]
        end

      Enum.any?(live, &(&1.entity_type == 0)) and
        Enum.all?(factions, fn f ->
          Faction.units_hostile?(%{type: :player, faction: f}, %{
            type: :creature,
            faction: row.factionId,
            creature_id: c
          })
        end)
    end
  end
end
