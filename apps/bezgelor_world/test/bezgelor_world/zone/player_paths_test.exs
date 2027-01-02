defmodule BezgelorWorld.Zone.PlayerPathsTest do
  @moduledoc """
  Paths of a player in a zone: episodes on entry and zone change, kill and
  activate mission progress, completion XP, path levels and their abilities,
  path change and unlock. Uses the real client tables and the in-memory path
  store; every packet produced is checked against the client's parser when
  the client is present.
  """
  use BezgelorDb.DataCase

  import Bitwise

  alias BezgelorProtocol.{AbilityPackets, ClientOracle, PacketReader}
  alias BezgelorWorld.Path.MemoryStore
  alias BezgelorWorld.Zone.PlayerPaths

  @character_id 4_243_001

  # Northern Wilds subzone (-> 35, Soldier episode 8: three holdouts) and Algoroc.
  @northern_wilds_sub 647
  @algoroc 13
  @grimvault 2228

  # Algoroc Soldier episode 40 (Exile)
  @swat 716
  # PathSoldierSWAT 11: TargetGroup 1984, count 5
  @rescue_mission 717
  # PathSoldierActivate 15: creature 19708, count 6, no mode
  @demolition_checklist 3172
  # PathSoldierActivate 215: creature 53242, count 5, mode 1 (checklist)

  setup do
    MemoryStore.reset(@character_id)
    on_exit(fn -> MemoryStore.reset(@character_id) end)
    :ok
  end

  defp info(overrides \\ %{}) do
    character =
      Map.merge(
        %{id: @character_id, faction_id: 167, active_path: 0, level: 10, class: 1, race: 1},
        overrides
      )

    %{
      character: character,
      guid: 0x0100_0001,
      connection: self(),
      spells: %{abilities: [], action_set: []}
    }
    |> Map.put(:path, PlayerPaths.load(character))
  end

  defp opcodes(out), do: Enum.map(out, fn {_to, opcode, _data} -> opcode end)

  defp payloads(out, opcode),
    do: for({_to, ^opcode, data} <- out, do: data)

  # Every packet is accepted whole by the client's parser.
  defp oracle!(out) do
    if ClientOracle.available?() do
      for {_to, opcode, data} <- out, do: assert(:ok = ClientOracle.accepts?(opcode, data), "#{opcode}")
    end

    out
  end

  defp mission_updates(out) do
    for data <- payloads(out, :server_path_mission_update) do
      r = PacketReader.new(data)
      {:ok, id, r} = PacketReader.read_bits(r, 15)
      {:ok, completed, r} = PacketReader.read_bits(r, 1)
      {:ok, flags, r} = PacketReader.read_bits(r, 32)
      {:ok, state, _} = PacketReader.read_bits(r, 32)
      %{id: id, completed: completed == 1, flags: flags, state: state}
    end
  end

  defp episode_header(data) do
    r = PacketReader.new(data)
    {:ok, episode, r} = PacketReader.read_bits(r, 14)
    {:ok, count, _} = PacketReader.read_bits(r, 16)
    {episode, count}
  end

  defp total_xp([data]) do
    <<xp::little-32>> = data
    xp
  end

  test "entering Northern Wilds gives the Soldier episode and makes it current" do
    {info, out} = PlayerPaths.entered(info(), @northern_wilds_sub)
    oracle!(out)

    assert opcodes(out) == [:server_path_episode_progress, :server_path_set_current_episode]
    assert [data] = payloads(out, :server_path_episode_progress)
    assert episode_header(data) == {8, 3}
    assert info.path.episode == 8
  end

  test "unit_view/1: the active path's level and the current episode's missions (path prerequisites)" do
    {info, _out} = PlayerPaths.entered(info(), @northern_wilds_sub)
    view = PlayerPaths.unit_view(info)

    assert view.path_level == 1
    assert map_size(view.path_missions) == 3
    assert Enum.all?(view.path_missions, fn {id, %{row: row, progress: p}} -> row.id == id and p.mission_id == id end)
    assert PlayerPaths.unit_view(%{}) == %{}
  end

  test "a zone without an episode clears the current episode" do
    {info, out} = PlayerPaths.entered(info(), 0)
    assert opcodes(out) == [:server_path_set_current_episode]
    assert info.path.episode == 0
  end

  test "crossing into another top-level zone switches the episode" do
    {info, _} = PlayerPaths.entered(info(), @northern_wilds_sub)
    {info, out} = PlayerPaths.zone_changed(info, @algoroc)
    oracle!(out)

    assert opcodes(out) == [:server_path_episode_progress, :server_path_set_current_episode]
    assert info.path.episode == 40

    # Same episode again: nothing to send.
    assert {_info, []} = PlayerPaths.zone_changed(info, @algoroc)
  end

  test "SWAT: a unit counts once in its life, hit by the tool or killed" do
    {info, _} = PlayerPaths.entered(info(), @algoroc)
    {info, _} = PlayerPaths.start_mission(info, @swat)
    [creature | _] = BezgelorData.Paths.target_group_creatures(1984)
    # The flamethrower 28097 of 716; 28564 is another mission's.
    # (a respawn time long over: the unit still lives)
    unit = fn n -> {{creature, [1.0, 2.0, 3.0, n]}, 0} end

    {info, out} = PlayerPaths.tool_hit(info, 28_097, [{creature, unit.(1)}, {creature, unit.(2)}, {1, unit.(3)}])
    oracle!(out)
    assert [%{flags: 1}, %{id: @swat, completed: false, flags: 2}] = mission_updates(out)

    assert {info, []} = PlayerPaths.tool_hit(info, 28_097, [{creature, unit.(1)}])
    assert {info, []} = PlayerPaths.creature_killed(info, creature, unit.(1))
    assert {info, []} = PlayerPaths.tool_hit(info, 28_564, [{creature, unit.(4)}])

    {info, out} = PlayerPaths.creature_killed(info, creature, unit.(4))
    assert [%{flags: 3}] = mission_updates(out)
    assert {info, []} = PlayerPaths.tool_hit(info, 28_097, [{creature, unit.(4)}])

    # The next life of the first unit (`Creatures.unit_ref/2`: the last part of its key) counts again.
    {_info, out} = PlayerPaths.tool_hit(info, 28_097, [{creature, {{creature, [1.0, 2.0, 3.0, 101]}, 300_000}}])
    assert [%{flags: 4}] = mission_updates(out)
  end

  test "SWAT: Stimulus Pack-Age! (3256) names no target: each use of its stimpack counts" do
    {info, _} = PlayerPaths.entered(info(%{level: 50}), @grimvault)
    {info, _} = PlayerPaths.start_mission(info, 3256)
    {info, out} = PlayerPaths.tool_used(info, 63_262)
    oracle!(out)
    assert [%{id: 3256, flags: 1}] = mission_updates(out)
    assert {_info, []} = PlayerPaths.tool_used(info, 28_097)
  end

  test "SWAT: kills of the target group count up to completion, which gives path XP" do
    {info, _} = PlayerPaths.entered(info(), @algoroc)
    # Started at its beacon first (Missions.awaits_beacon?/2).
    {info, _} = PlayerPaths.start_mission(info, @swat)
    [creature | _] = BezgelorData.Paths.target_group_creatures(1984)

    {info, out} =
      Enum.reduce(1..4, {info, []}, fn _, {info, _} -> PlayerPaths.creature_killed(info, creature) end)

    oracle!(out)
    assert [%{id: @swat, completed: false, flags: 4, state: 1}] = mission_updates(out)

    # Other creatures don't count.
    assert {_, []} = PlayerPaths.creature_killed(info, 1)

    {info, out} = PlayerPaths.creature_killed(info, creature)
    oracle!(out)
    assert [%{id: @swat, completed: true, flags: 5}] = mission_updates(out)

    reward = BezgelorWorld.Path.Missions.reward_xp(0, 1)
    assert total_xp(payloads(out, :server_path_update_xp)) == reward
    assert info.path.entries[0].total_xp == reward

    # Saved, and nothing more once complete.
    assert %{completed: true, objective_flags: 5} = MemoryStore.dump(@character_id).missions[@swat]
    assert {_, []} = PlayerPaths.creature_killed(info, creature)
  end

  # "ASSASSINATION: The Munchking" (1837) is Celestion's; the Munchking (33439) stands over the border, in Whitevale (zone
  # 137), so that zone's episode is the current one where he is fought.
  test "a started Soldier mission counts its target in the next zone too" do
    {zone_missions, target_zone} = {248, 137}
    exile = info()
    {info, _} = PlayerPaths.entered(exile, zone_missions)
    assert info.path.episode == 256

    # Not started: nothing counts there.
    {crossed, _} = PlayerPaths.zone_changed(info, target_zone)
    assert crossed.path.episode != 256
    assert {_, []} = PlayerPaths.creature_killed(crossed, 33_439)

    {info, _} = PlayerPaths.start_mission(info, 1837)
    {crossed, _} = PlayerPaths.zone_changed(info, target_zone)
    assert {_, []} = PlayerPaths.creature_killed(crossed, 1)
    {done, out} = PlayerPaths.creature_killed(crossed, 33_439)
    oracle!(out)
    assert [%{id: 1837, completed: true, flags: 1}] = mission_updates(out)
    assert MemoryStore.dump(@character_id).missions[1837].completed
    assert {_, []} = PlayerPaths.creature_killed(done, 33_439)

    # Another path's player and another world hear nothing of it.
    assert {_, []} = PlayerPaths.creature_killed(put_in(crossed.path.active, 1), 33_439)
    {away, _} = PlayerPaths.entered(info, soldier_zone(1061))
    assert {_, []} = PlayerPaths.creature_killed(away, 33_439)
  end

  # Whitevale (zone 137) has 31 datacubes, 23 of them for an Exile.
  test "a datacube discovery is done with the datacubes of the player's faction" do
    {whitevale, mission} = {137, 3103}
    {info, _} = PlayerPaths.entered(info(%{active_path: 2}), whitevale)

    {info, out} =
      Enum.reduce(1..22, {info, []}, fn _, {info, _} ->
        PlayerPaths.advance(info, mission, {:add, 1, 23})
      end)

    assert [%{id: ^mission, completed: false, flags: 22}] = mission_updates(out)
    # Entering again with one still missing changes nothing.
    {_, out} = PlayerPaths.entered(info, whitevale)
    assert mission_updates(out) == []

    {_, out} = PlayerPaths.advance(info, mission, {:add, 1, 23})
    oracle!(out)
    assert [%{id: ^mission, completed: true, flags: 23}] = mission_updates(out)
  end

  # Read as an Explorer, or before a relog: the character has them.
  test "a datacube discovery counts what the character has read before" do
    {whitevale, mission} = {137, 3103}
    me = info(%{active_path: 2})

    cubes =
      BezgelorWorld.Path.Scientist.zone_datacubes(
        BezgelorData.Paths.mission(mission).objectId,
        167
      )

    id = Map.fetch!(me.character, :id)
    on_exit(fn -> BezgelorWorld.Progress.PlayerCache.delete(id) end)

    BezgelorWorld.Progress.PlayerCache.put_datacubes(
      id,
      Map.new(Enum.take(cubes, 4), &{{:datacube, &1}, 1})
    )

    {entered, out} = PlayerPaths.entered(me, whitevale)
    oracle!(out)
    assert [%{id: ^mission, completed: false, flags: 4}] = mission_updates(out)
    {again, out} = PlayerPaths.entered(entered, whitevale)
    assert mission_updates(out) == []

    BezgelorWorld.Progress.PlayerCache.put_datacubes(id, Map.new(cubes, &{{:datacube, &1}, 1}))
    {_, out} = PlayerPaths.entered(again, whitevale)
    assert [%{id: ^mission, completed: true, flags: 23}] = mission_updates(out)
  end

  test "a datacube discovery left open with every datacube found is done at the next entry" do
    {whitevale, mission} = {137, 3103}
    {info, _} = PlayerPaths.entered(info(%{active_path: 2}), whitevale)
    {info, _} = PlayerPaths.advance(info, mission, {:add, 23, 31})
    refute info.path.missions[mission].completed

    {entered, out} = PlayerPaths.entered(info, whitevale)
    oracle!(out)
    assert [%{id: ^mission, completed: true, flags: 23}] = mission_updates(out)
    assert entered.path.missions[mission].completed

    # Crossing the border into the zone does it too, and once only.
    {away, _} = PlayerPaths.entered(info, 248)
    {crossed, out} = PlayerPaths.zone_changed(away, whitevale)
    assert [%{id: ^mission, completed: true}] = mission_updates(out)
    {_, out} = PlayerPaths.entered(crossed, whitevale)
    assert mission_updates(out) == []
  end

  test "a finished datacube discovery stays finished when its zone gets another datacube" do
    {whitevale, mission} = {137, 3103}
    {info, _} = PlayerPaths.entered(info(%{active_path: 2}), whitevale)
    # (finished with one less than it asks for now)
    {info, _} = PlayerPaths.advance(info, mission, {:add, 22, 22})
    assert info.path.missions[mission].completed

    for {entered, out} <- [
          PlayerPaths.entered(info, whitevale),
          PlayerPaths.advance(info, mission, {:add, 1, 23})
        ] do
      assert mission_updates(out) == []
      assert %{completed: true, objective_flags: 22} = entered.path.missions[mission]
    end
  end

  # A zone of `world` with a Soldier episode.
  defp soldier_zone(world) do
    %{worldZoneId: zone} =
      Enum.find(
        BezgelorData.Store.list(:path_episodes),
        &(&1.pathTypeEnum == 0 and &1.worldId == world)
      )

    zone
  end

  describe "SWAT: Eyes and Ears Everywhere (2424, Illium, #2444) is counted by its tool" do
    @illium 2191
    @eyes_and_ears 2424
    @we_75 42_385
    # "Spied Upon": the spell that increments the mission, not one the Soldier throws.
    @spied_upon 42_373
    @discontented_soldier 41_146

    defp illium_soldier(started?) do
      {info, _} = PlayerPaths.entered(info(%{faction_id: 166, level: 20}), @illium)
      if started?, do: info |> PlayerPaths.start_mission(@eyes_and_ears) |> elem(0), else: info
    end

    test "each unit the tool takes hold of adds one, the fifth completes it" do
      {info, updates} =
        Enum.reduce(1..5, {illium_soldier(true), []}, fn _, {info, updates} ->
          {info, out} = PlayerPaths.tool_landed(info, @we_75, @discontented_soldier)
          oracle!(out)
          {info, updates ++ mission_updates(out)}
        end)

      assert [1, 2, 3, 4, 5] == Enum.map(updates, & &1.flags)
      assert [false, false, false, false, true] == Enum.map(updates, & &1.completed)

      assert %{completed: true, objective_flags: 5} =
               MemoryStore.dump(@character_id).missions[@eyes_and_ears]

      # Nothing more once complete.
      assert {_, []} = PlayerPaths.tool_landed(info, @we_75, @discontented_soldier)
    end

    test "nothing counts before the beacon, by another spell, on another unit or by a kill" do
      assert {_, []} =
               PlayerPaths.tool_landed(illium_soldier(false), @we_75, @discontented_soldier)

      info = illium_soldier(true)
      assert {_, []} = PlayerPaths.tool_landed(info, @spied_upon, @discontented_soldier)
      assert {_, []} = PlayerPaths.tool_landed(info, @we_75, 41_135)
      assert {_, []} = PlayerPaths.creature_killed(info, @discontented_soldier)
    end

    test "a mission that counts kills is not counted by its tool" do
      {info, _} = PlayerPaths.entered(info(), @algoroc)
      {info, _} = PlayerPaths.start_mission(info, @swat)
      [creature | _] = BezgelorData.Paths.target_group_creatures(1984)

      assert {_, []} =
               PlayerPaths.tool_landed(
                 info,
                 BezgelorData.Paths.soldier_mission(@swat).spell,
                 creature
               )
    end

    test "a Soldier who started it before has the tool on the tracker at the next entry, with their count" do
      MemoryStore.save_mission(@character_id, %{
        mission_id: @eyes_and_ears,
        completed: false,
        objective_flags: 2,
        state_flags: 1
      })

      {info, out} = PlayerPaths.entered(info(%{faction_id: 166, level: 20}), @illium)
      assert {@we_75, @eyes_and_ears} in PlayerPaths.mission_shortcuts(info)
      assert PlayerPaths.mission_ability?(info, @we_75)
      refute PlayerPaths.mission_ability?(info, @spied_upon)

      assert [@we_75] =
               for(
                 data <- payloads(out, :server_quest_spell_shortcut),
                 {:ok, spell, _} = PacketReader.read_bits(PacketReader.new(data), 18),
                 do: spell
               )

      {_, out} = PlayerPaths.tool_landed(info, @we_75, @discontented_soldier)
      assert [%{flags: 3, completed: false}] = mission_updates(out)
    end
  end

  test "Rescue: activations of the target creature count" do
    {info, _} = PlayerPaths.entered(info(), @algoroc)
    # Before its beacon: nothing counts, nothing starts.
    assert {_, []} = PlayerPaths.activated(info, 19708, 0x2000_0001)
    {info, _} = PlayerPaths.start_mission(info, @rescue_mission)
    {_info, out} = PlayerPaths.activated(info, 19708, 0x2000_0001)
    oracle!(out)
    assert [%{id: @rescue_mission, completed: false, flags: 1, state: 1}] = mission_updates(out)
  end

  test "checklist missions count each activated unit once" do
    {info, _} = PlayerPaths.entered(info(), @algoroc)
    {info, _} = PlayerPaths.start_mission(info, @demolition_checklist)

    {info, out} = PlayerPaths.activated(info, 53242, 0x2000_0010)
    assert [%{id: @demolition_checklist, flags: 0b1}] = mission_updates(out)

    # The same unit again: no progress.
    assert {info, []} = PlayerPaths.activated(info, 53242, 0x2000_0010)

    {info, out} =
      Enum.reduce(0x11..0x14, {info, []}, fn guid, {info, _} ->
        PlayerPaths.activated(info, 53242, 0x2000_0000 + guid)
      end)

    oracle!(out)
    assert [%{id: @demolition_checklist, completed: true, flags: 0b11111}] = mission_updates(out)
    assert info.path.missions[@demolition_checklist].completed
  end

  # The client draws a unit done by its own QuestChecklistIdx bit of the mission's progress, so a unit
  # sets that bit, not the lowest clear one (Rockridge Recovery, report 2099).
  test "checklist missions set the activated unit's own bit" do
    {info, _} = PlayerPaths.entered(info(), @algoroc)
    {info, _} = PlayerPaths.start_mission(info, @demolition_checklist)

    {info, out} = PlayerPaths.activated(info, 53242, 0x2000_0010, 3)
    assert [%{id: @demolition_checklist, flags: 0b1000}] = mission_updates(out)

    # a second unit with the same bit is still counted, in the lowest clear one
    {_info, out} = PlayerPaths.activated(info, 53242, 0x2000_0011, 3)
    assert [%{id: @demolition_checklist, flags: 0b1001}] = mission_updates(out)
  end

  test "the GM command completes any mission and sends its episode when it isn't current" do
    {info, _} = PlayerPaths.entered(info(), @northern_wilds_sub)

    {info, out} = PlayerPaths.complete_mission(info, 33)
    oracle!(out)
    assert [%{id: 33, completed: true}] = mission_updates(out)
    assert :server_path_update_xp in opcodes(out)

    {_info, out} = PlayerPaths.complete_mission(info, @swat)
    oracle!(out)
    assert List.last(opcodes(out)) == :server_path_episode_progress
  end

  test "completing every mission of an episode" do
    {info, _} = PlayerPaths.entered(info(), @northern_wilds_sub)

    {info, _} =
      Enum.reduce([33, 34, 156], {info, []}, fn id, {info, _} -> PlayerPaths.complete_mission(info, id) end)

    assert Enum.all?([33, 34, 156], &info.path.missions[&1].completed)
  end

  describe "an episode is sent once per map entry (client crashes in OnPlayerPathRefresh, 2026-12-03 and 2026-12-06)" do
    # The client deletes the episode it holds before building the one a second
    # ServerPathEpisodeProgress describes, and its path UI reads the deleted one.
    defp sent_episodes(out), do: for(data <- payloads(out, :server_path_episode_progress), do: elem(episode_header(data), 0))

    defp current_episode([data]) do
      {:ok, _unused, r} = PacketReader.read_bits(PacketReader.new(data), 15)
      {:ok, episode, _} = PacketReader.read_bits(r, 14)
      episode
    end

    # Progress in the Algoroc episode 40, made while in Northern Wilds (episode 8).
    defp with_algoroc_progress do
      {info, _} = PlayerPaths.entered(info(), @northern_wilds_sub)
      {info, out} = PlayerPaths.complete_mission(info, @swat)
      assert sent_episodes(out) == [40]
      info
    end

    test "a map entry at zone 0 sends the episodes with progress; the zone found next only makes one current" do
      # The crash: arrival with world zone 0, the episode with progress sent, then the
      # zone resolution (0 -> a zone of that episode) sent it again.
      {info, out} = PlayerPaths.entered(with_algoroc_progress(), 0)
      assert sent_episodes(out) == [40]
      assert current_episode(payloads(out, :server_path_set_current_episode)) == 0

      {info, out} = PlayerPaths.zone_changed(info, @algoroc)
      oracle!(out)
      assert opcodes(out) == [:server_path_set_current_episode]
      assert current_episode(payloads(out, :server_path_set_current_episode)) == 40
      assert info.path.episode == 40

      # Northern Wilds' episode, not held yet, is sent; back in Algoroc nothing is sent again.
      {info, out} = PlayerPaths.zone_changed(info, @northern_wilds_sub)
      assert sent_episodes(out) == [8]
      {info, out} = PlayerPaths.zone_changed(info, @algoroc)
      assert opcodes(out) == [:server_path_set_current_episode]
      {_info, out} = PlayerPaths.zone_changed(info, @northern_wilds_sub)
      assert opcodes(out) == [:server_path_set_current_episode]
    end

    # The zones the Thayd tour's vehicle (69653) passes, in order, from the map (the server's
    # zone resolution, BezgelorProtocol.WorldZone), sampled along its route as the flight
    # flies it; [] without the map.
    defp thayd_tour_zones do
      if BezgelorData.ZoneMap.available?(51) do
        {:ok, route} = BezgelorData.Store.get_vehicle_route(69653)
        [x, y, z] = route.at

        %{splines: splines} =
          BezgelorWorld.VehicleRoutes.flight(51, 69653, 0, %{position: {x, y, z}})

        for spline <- splines,
            step <- 0..4000,
            position = BezgelorCore.Spline.position_at_offset(spline, step / 4000),
            {:ok, zone_id} <- [BezgelorData.ZoneMap.zone_at(51, position)] do
          zone_id
        end
        |> Enum.dedup()
      else
        []
      end
    end

    defp top_zone(zone_id) do
      case BezgelorData.Store.get(:zones, zone_id) do
        {:ok, %{parent_zone_id: parent}} when is_integer(parent) and parent > 0 ->
          top_zone(parent)

        _ ->
          zone_id
      end
    end

    # Issue 917: the client crashed on the Thayd tour ride (Spaceships and Science, 9898; build
    # of 2026-12-01). The ride's route (Spline2 22053) leaves Thayd (122) through Galeras (29)
    # into Algoroc (13) and comes back through Galeras to Thayd, and every path type has an
    # episode in each of the three: the way back sent Galeras' and Thayd's episodes again.
    # Before episodes were sent once per map entry (836bfdbf9) it sent [451, 51, 40, 51, 451].
    @tag :terrain
    test "the Thayd tour ride (9898) sends each zone's episode once, coming back included" do
      route_zones = thayd_tour_zones()

      if route_zones != [] do
        # The route crosses into Algoroc and back (the map's zones, parents resolved by PlayerPaths).
        assert Enum.dedup(Enum.map(route_zones, &top_zone/1)) == [122, 29, 13, 29, 122]

        for path <- 0..3 do
          [first | rest] = route_zones
          {info, out} = PlayerPaths.entered(info(%{active_path: path}), first)

          {_info, sent} =
            Enum.reduce(rest, {info, sent_episodes(out)}, fn zone_id, {info, sent} ->
              {info, out} = PlayerPaths.zone_changed(info, zone_id)
              {info, sent ++ sent_episodes(out)}
            end)

          assert sent == Enum.uniq(sent),
                 "path #{path}: an episode was sent again on the ride: #{inspect(sent)}"

          assert length(sent) == 3
        end
      end
    end

    test "the GM command doesn't send an episode the client holds" do
      info = with_algoroc_progress()
      {info, out} = PlayerPaths.complete_mission(info, @rescue_mission)
      assert [%{id: @rescue_mission, completed: true}] = mission_updates(out)
      assert sent_episodes(out) == []

      {_info, out} = PlayerPaths.zone_changed(info, @algoroc)
      assert opcodes(out) == [:server_path_set_current_episode]
    end

    test "a new map entry sends them again (its ServerChangeWorld emptied the client's)" do
      {info, _} = PlayerPaths.entered(with_algoroc_progress(), @algoroc)
      {_info, out} = PlayerPaths.entered(info, @algoroc)
      assert sent_episodes(out) == [40]
    end

    test "a path change back and forth sends each path's episode once: the path log keeps the client's" do
      # Northern Wilds: Soldier episode 8, Explorer episode 9.
      {info, out} = PlayerPaths.entered(info(), @northern_wilds_sub)
      assert sent_episodes(out) == [8]

      {info, out} = PlayerPaths.request(info, {:force_change, 3})
      oracle!(out)
      assert :server_path_initialise in opcodes(out)
      assert sent_episodes(out) == [9]
      assert current_episode(payloads(out, :server_path_set_current_episode)) == 9

      {info, out} = PlayerPaths.request(info, {:force_change, 0})
      oracle!(out)
      assert :server_path_initialise in opcodes(out)
      assert sent_episodes(out) == []
      assert current_episode(payloads(out, :server_path_set_current_episode)) == 8
      assert info.path.episode == 8

      {_info, out} = PlayerPaths.request(info, {:force_change, 3})
      assert sent_episodes(out) == []
      assert current_episode(payloads(out, :server_path_set_current_episode)) == 9
    end

    test "a path unlock doesn't send the episodes the client holds" do
      {info, _} = PlayerPaths.entered(with_algoroc_progress(), @algoroc)
      {_info, out} = PlayerPaths.request(info, {:force_unlock, 2})
      oracle!(out)
      assert :server_path_initialise in opcodes(out)
      assert sent_episodes(out) == []
      assert current_episode(payloads(out, :server_path_set_current_episode)) == 40
    end
  end

  # Issue #3080: the Expansion mission's window never asks for its bars, and the client sets them to 0
  # on every map entry and ServerPathInitialise.
  describe "a Settler hub's bars" do
    # Galeras, Settler episode 57: mission 334 builds hub 21 (39 economy, 49 security, 49 quality of life).
    @galeras 29
    @tempest_refuge 334

    defp settler, do: info(%{active_path: 1})

    defp hub_updates(out) do
      for data <- payloads(out, :server_path_settler_hub_update) do
        r = PacketReader.new(data)
        {:ok, hub, r} = PacketReader.read_bits(r, 14)
        {:ok, economy, r} = PacketReader.read_bits(r, 32)
        {:ok, security, r} = PacketReader.read_bits(r, 32)
        {:ok, quality_of_life, _} = PacketReader.read_bits(r, 32)
        {hub, economy, security, quality_of_life}
      end
    end

    defp built(info, avenue, n),
      do: PlayerPaths.request(info, {:advance, @tempest_refuge, {:contribute, avenue, n}})

    defp with_builds do
      {info, out} = PlayerPaths.entered(settler(), @galeras)
      assert hub_updates(out) == []
      {info, out} = built(info, 1, 22)
      oracle!(out)
      assert hub_updates(out) == [{21, 0, 22, 0}]
      {info, out} = built(info, 0, 18)
      assert hub_updates(out) == [{21, 18, 22, 0}]
      # The mission's own update stays what the client knows: the count, and "started" alone.
      assert [%{id: @tempest_refuge, completed: false, flags: 40, state: 1}] =
               mission_updates(out)

      info
    end

    test "each contribution sends them; they are saved and sent again on the next map entry" do
      _ = with_builds()

      {info, out} = PlayerPaths.entered(settler(), @galeras)
      oracle!(out)
      assert hub_updates(out) == [{21, 18, 22, 0}]

      # In another zone too: the client keeps a hub's values, not the zone's.
      {_info, out} = PlayerPaths.entered(info, @algoroc)
      assert hub_updates(out) == [{21, 18, 22, 0}]
    end

    test "a path log empties them: after a path unlock, and a change away and back" do
      info = with_builds()

      {info, out} = PlayerPaths.request(info, {:force_unlock, 2})
      oracle!(out)
      assert hub_updates(out) == [{21, 18, 22, 0}]
      after_log = out |> opcodes() |> Enum.drop_while(&(&1 != :server_path_initialise))
      assert :server_path_settler_hub_update in after_log

      {info, out} = PlayerPaths.request(info, {:force_change, 0})
      assert hub_updates(out) == []
      {_info, out} = PlayerPaths.request(info, {:force_change, 1})
      oracle!(out)
      assert hub_updates(out) == [{21, 18, 22, 0}]
    end

    test "the mission's end fills all three, then and on the next entry" do
      {_info, out} = PlayerPaths.request(with_builds(), {:complete_mission, @tempest_refuge})
      oracle!(out)
      assert hub_updates(out) == [{21, 39, 49, 49}]
      {_info, out} = PlayerPaths.entered(settler(), @galeras)
      assert hub_updates(out) == [{21, 39, 49, 49}]
    end

    test "a hub without bars sends none (Northern Wilds, mission 650, hub 46)" do
      {info, _} = PlayerPaths.entered(settler(), @northern_wilds_sub)
      {_info, out} = PlayerPaths.request(info, {:advance, 650, {:contribute, 0, 1}})
      assert [%{id: 650, flags: 1}] = mission_updates(out)
      assert hub_updates(out) == []
    end
  end

  describe "path XP and levels" do
    test "XP up to a level with an ability fills an empty spell-book slot" do
      # Soldier level 3 (120 XP); level 4 (270) grants "Back into the Fray" (69661).
      MemoryStore.save_entry(@character_id, %{path: 0, unlocked: true, total_xp: 120, level_rewarded: 3})
      info = put_in(info(), [:spells, :abilities], [18_309, nil, 18_585])

      {info, out} = PlayerPaths.add_xp(info, 150)
      base = BezgelorProtocol.AbilityPackets.spell4_base(69661)

      {updates, out} = Enum.split_with(out, &match?({:ability_slots, _, _}, &1))
      assert [{:ability_slots, [18_309, ^base, 18_585], grants}] = updates
      assert [{:server_item_add, _}, {:server_spell_update, _}] = grants
      oracle!(out ++ Enum.map(grants, fn {opcode, data} -> {:player, opcode, data} end))
      assert total_xp(payloads(out, :server_path_update_xp)) == 270
      assert info.spells.abilities == [18_309, base, 18_585]
      assert info.path.entries[0].level_rewarded == 4
      assert MemoryStore.dump(@character_id).entries[0].total_xp == 270
      assert PlayerPaths.ability_tiers(info) == %{base => 1}
    end

    test "XP up to a level that grants a known ability again raises its tier (#2549)" do
      # Soldier level 13 (4320 XP); level 14 (5070) grants Back into the Fray tier 2 (69664).
      MemoryStore.save_entry(@character_id, %{
        path: 0,
        unlocked: true,
        total_xp: 4_320,
        level_rewarded: 13
      })

      base = AbilityPackets.spell4_base(69_661)
      info = put_in(info(), [:spells, :abilities], [18_309, base])
      assert PlayerPaths.ability_tiers(info)[base] == 1

      {info, out} = PlayerPaths.add_xp(info, 750)

      # No new slot: its book entry's tier, for the spell the client has.
      assert [{:ability_slots, [18_309, ^base], packets}] =
               Enum.filter(out, &match?({:ability_slots, _, _}, &1))

      assert [{:server_spell_update, data}] = packets
      {:ok, ^base, r} = PacketReader.read_bits(PacketReader.new(data), 18)
      assert {:ok, 2, _} = PacketReader.read_bits(r, 4)
      oracle!(Enum.map(packets, fn {opcode, data} -> {:player, opcode, data} end))

      assert info.spells.abilities == [18_309, base]
      assert PlayerPaths.ability_tiers(info)[base] == 2
    end

    test "no XP at the level cap" do
      MemoryStore.save_entry(@character_id, %{path: 0, unlocked: true, total_xp: 49_470, level_rewarded: 30})
      assert {_info, []} = PlayerPaths.add_xp(info(), 100)
    end
  end

  describe "a SWAT tool on the tracker: reset, complete, path change (client crash 2026-10-14)" do
    # ServerPathInitialise deletes the client's PathMission objects (0x1404927d0) while
    # the tracker's tool button still holds one: `!path mission reset` crashed the client.
    defp started_swat do
      {info, _} = PlayerPaths.entered(info(), @algoroc)
      {info, out} = PlayerPaths.start_mission(info, @swat)
      assert [_] = payloads(out, :server_quest_spell_shortcut)
      info
    end

    defp tool(data) do
      r = PacketReader.new(data)
      {:ok, spell, r} = PacketReader.read_bits(r, 18)
      {:ok, reason, r} = PacketReader.read_bits(r, 3)
      {:ok, source, r} = PacketReader.read_bits(r, 32)
      {:ok, add, _} = PacketReader.read_bits(r, 1)
      {spell, reason, source, add}
    end

    test "reset sends only the tool's removal: no path log mid-session; the next entry shows the fresh mission" do
      info = started_swat()
      {info, out} = PlayerPaths.reset_mission(info, @swat)
      oracle!(out)
      assert opcodes(out) == [:server_quest_spell_shortcut]
      assert [{28_097, 0, @swat, 0}] = Enum.map(payloads(out, :server_quest_spell_shortcut), &tool/1)
      refute MemoryStore.dump(@character_id).missions[@swat].state_flags == 1

      {_info, out} = PlayerPaths.entered(info, @algoroc)
      oracle!(out)
      assert payloads(out, :server_quest_spell_shortcut) == []
    end

    test "completion takes the tool off before the mission update" do
      info = started_swat()
      {_info, out} = PlayerPaths.complete_mission(info, @swat)
      oracle!(out)
      assert [:server_quest_spell_shortcut, :server_path_mission_update | _] = opcodes(out)
    end

    test "a path change takes the tool off before the path log" do
      info = started_swat()
      {_info, out} = PlayerPaths.request(info, {:force_change, 3})
      oracle!(out)
      ops = opcodes(out)
      assert hd(ops) == :server_quest_spell_shortcut
      assert Enum.find_index(ops, &(&1 == :server_quest_spell_shortcut)) <
               Enum.find_index(ops, &(&1 == :server_path_initialise))
    end
  end

  describe "path change" do
    test "changes learned Path abilities without moving class or returning Path cast indexes" do
      for path <- [0, 1] do
        MemoryStore.save_entry(@character_id, %{
          path: path,
          unlocked: true,
          total_xp: 270,
          level_rewarded: 4
        })
      end

      soldier = AbilityPackets.spell4_base(69_661)
      settler = AbilityPackets.spell4_base(32_759)
      info = put_in(info(), [:spells, :abilities], [18_309, soldier])

      {settler_info, out} = PlayerPaths.change_path(info, 1, false)
      assert settler_info.spells.abilities == [18_309, {:vacant, soldier}, settler]

      assert [{:ability_slots, _, packets}] =
               Enum.filter(out, &match?({:ability_slots, _, _}, &1))

      assert [
               {:server_ability_remove, _},
               {:server_spell_update, _},
               {:server_item_add, _},
               {:server_spell_update, _}
             ] =
               packets

      assert Enum.take(packets, 2) ==
               AbilityPackets.removal_packets(info.character, [{1, soldier}])

      oracle!(Enum.map(packets, fn {opcode, data} -> {:player, opcode, data} end))

      {soldier_info, _} = PlayerPaths.change_path(settler_info, 0, false, force: true)
      assert soldier_info.spells.abilities == [18_309, soldier, {:vacant, settler}]
    end

    test "a locked path can't be activated; a GM can" do
      {info, _} = PlayerPaths.entered(info(), @northern_wilds_sub)

      {info, out} = PlayerPaths.change_path(info, 3, false)
      assert [<<0xA5>>] = payloads(out, :server_path_change_result)

      {info, out} = PlayerPaths.request(info, {:force_change, 3})
      oracle!(out)

      # No request to answer: the client's PlayerPath addon reads a change result into the Mission
      # Log window it asked from, and raises an Addon Error when that window isn't open.
      assert payloads(out, :server_path_change_result) == []
      assert [{:all, :server_set_unit_path_type, _}] =
               Enum.filter(out, &match?({_, :server_set_unit_path_type, _}, &1))

      assert :server_path_initialise in opcodes(out)
      # Explorer episode of Northern Wilds (9).
      assert [data] = payloads(out, :server_path_episode_progress)
      assert {9, _} = episode_header(data)
      assert info.path.active == 3
      assert info.character.active_path == 3
      assert MemoryStore.dump(@character_id).active_path == 3

      # Just changed: on cooldown.
      MemoryStore.save_entry(@character_id, %{path: 0, unlocked: true, total_xp: 0, level_rewarded: 0})
      info = put_in(info.path.entries[0].unlocked, true)
      {_info, out} = PlayerPaths.change_path(info, 0, false)
      assert [<<0xA6>>] = payloads(out, :server_path_change_result)
      {_info, out} = PlayerPaths.change_path(info, 0, true)
      assert [<<0xA4>>] = payloads(out, :server_path_change_result)
    end

    test "the player's own change to an unlocked path, off cooldown, is answered Ok first" do
      {info, _} = PlayerPaths.entered(info(), @northern_wilds_sub)
      {info, _} = PlayerPaths.request(info, {:force_unlock, 2})

      {info, out} = PlayerPaths.change_path(info, 2, false)
      oracle!(out)

      assert [<<0>>] = payloads(out, :server_path_change_result)
      ops = opcodes(out)
      assert Enum.find_index(ops, &(&1 == :server_path_change_result)) <
               Enum.find_index(ops, &(&1 == :server_set_unit_path_type))

      assert info.path.active == 2
    end

    test "the active path again is refused" do
      {_info, out} = PlayerPaths.change_path(info(), 0, false)
      assert [<<0xA7>>] = payloads(out, :server_path_change_result)
    end

    # Retest I1 (vm1 r32g, 2026-12-08): `/c path activate` to the path the character already has
    # raised a Lua error. The refusal is a ServerPathChangeResult, which the client's PlayerPath
    # addon reads into the Mission Log window it asked from; a GM change asked nothing.
    test "a GM change to the active path changes nothing and sends nothing" do
      {info, _} = PlayerPaths.entered(info(), @northern_wilds_sub)

      {info2, out} = PlayerPaths.request(info, {:force_change, info.path.active})

      assert out == []
      assert info2.path.active == info.path.active
    end
  end

  describe "path unlock" do
    test "costs service tokens; a GM unlocks for free" do
      {info, out} = PlayerPaths.unlock_path(info(), 2)
      oracle!(out)
      assert [<<0xA3, 0b0001>>] = payloads(out, :server_path_unlock_result)

      {info, out} = PlayerPaths.request(info, {:force_unlock, 2})
      oracle!(out)
      assert [<<0x00, mask>>] = payloads(out, :server_path_unlock_result)
      assert mask == (1 ||| 4)
      assert info.path.entries[2].unlocked

      {_info, out} = PlayerPaths.unlock_path(info, 2)
      assert [<<0xA2, _>>] = payloads(out, :server_path_unlock_result)
    end
  end

  test "the path a player changes away from is still unlocked in the next zone" do
    # The path chosen at character creation: active, and never saved until it earns experience.
    {info, _} = PlayerPaths.request(info(), {:force_unlock, 2})
    {info, out} = PlayerPaths.request(info, {:change, 2, false})
    assert [<<0x00>>] = payloads(out, :server_path_change_result)
    assert info.path.entries[0].unlocked

    next_zone = info(%{active_path: 2})
    assert next_zone.path.entries[0].unlocked
    assert next_zone.path.entries[2].unlocked
    refute next_zone.path.entries[1].unlocked
  end

  describe "paths and service tokens" do
    alias BezgelorDb.AccountCurrencies
    alias BezgelorWorld.Account.Currencies

    # GameFormula 2365 (unlock) and 2366 (activate while cooling down): what the client's
    # GetPathUnlockCost and GetPathChangeCooldownBypassCost show in its service token prompt.
    @unlock_cost 60
    @bypass_cost 10

    setup do
      account = create_account()
      {:ok, account_id: account.id}
    end

    defp tokens(account_id), do: AccountCurrencies.balance(account_id, Currencies.service_token())

    defp give_tokens(account_id, amount),
      do: {:ok, _, _} = Currencies.grant(account_id, Currencies.service_token(), amount, "test")

    defp unlocked(info, path), do: put_in(info.path.entries[path].unlocked, true)

    test "a path is unlocked for 60 service tokens", %{account_id: account_id} do
      give_tokens(account_id, 100)
      {info, out} = PlayerPaths.request(info(%{account_id: account_id}), {:unlock, 2})
      oracle!(out)

      assert [<<0x00, 0b0101>>] = payloads(out, :server_path_unlock_result)
      assert info.path.entries[2].unlocked
      assert MemoryStore.dump(@character_id).entries[2].unlocked
      assert tokens(account_id) == 100 - @unlock_cost
      # the client is told its new balance, and nothing is active that wasn't
      assert :server_account_currency_grant in opcodes(out)
      assert info.path.active == 0

      # bought already: not a second time
      {_info, out} = PlayerPaths.request(info, {:unlock, 2})
      assert [<<0xA2, _>>] = payloads(out, :server_path_unlock_result)
      assert tokens(account_id) == 100 - @unlock_cost
    end

    test "one token short, a path stays locked and nothing is taken", %{account_id: account_id} do
      give_tokens(account_id, @unlock_cost - 1)
      {info, out} = PlayerPaths.request(info(%{account_id: account_id}), {:unlock, 2})
      oracle!(out)

      assert [<<0xA3, 0b0001>>] = payloads(out, :server_path_unlock_result)
      refute info.path.entries[2].unlocked
      assert MemoryStore.dump(@character_id).entries == %{}
      assert tokens(account_id) == @unlock_cost - 1
    end

    test "10 service tokens activate a path while the change cools down", %{account_id: account_id} do
      give_tokens(account_id, 15)
      {info, _} = PlayerPaths.request(unlocked(info(%{account_id: account_id}), 2), {:force_change, 2})
      info = unlocked(info, 0)

      # without tokens the player waits
      {info, out} = PlayerPaths.request(info, {:change, 0, false})
      assert [<<0xA6>>] = payloads(out, :server_path_change_result)

      {info, out} = PlayerPaths.request(info, {:change, 0, true})
      oracle!(out)
      assert [<<0x00>>] = payloads(out, :server_path_change_result)
      assert info.path.active == 0
      assert MemoryStore.dump(@character_id).active_path == 0
      assert :server_account_currency_grant in opcodes(out)
      assert tokens(account_id) == 15 - @bypass_cost

      # the change starts a new cooldown, and 5 tokens don't pay for it
      {info, out} = PlayerPaths.request(info, {:change, 2, true})
      assert [<<0xA4>>] = payloads(out, :server_path_change_result)
      assert info.path.active == 0
      assert tokens(account_id) == 15 - @bypass_cost
    end

    test "tokens are not taken for a locked path, nor once the cooldown is over", %{account_id: account_id} do
      give_tokens(account_id, 100)
      {info, _} = PlayerPaths.request(unlocked(info(%{account_id: account_id}), 2), {:force_change, 2})

      {info, out} = PlayerPaths.request(info, {:change, 3, true})
      assert [<<0xA5>>] = payloads(out, :server_path_change_result)
      assert tokens(account_id) == 100

      later = DateTime.add(DateTime.utc_now(), 1801, :second)
      {info, out} = PlayerPaths.change_path(unlocked(info, 0), 0, true, now: later)
      assert [<<0x00>>] = payloads(out, :server_path_change_result)
      assert info.path.active == 0
      refute :server_account_currency_grant in opcodes(out)
      assert tokens(account_id) == 100
    end

    test "a server whose store is free takes no tokens", %{account_id: account_id} do
      BezgelorWorld.Storefront.Mode.put(:free)
      on_exit(fn -> BezgelorWorld.Storefront.Mode.put(:paid) end)

      {info, out} = PlayerPaths.request(info(%{account_id: account_id}), {:unlock, 1})
      assert [<<0x00, 0b0011>>] = payloads(out, :server_path_unlock_result)
      assert MemoryStore.dump(@character_id).entries[1].unlocked
      {info, _} = PlayerPaths.request(info, {:change, 1, false})
      {info, out} = PlayerPaths.request(info, {:change, 0, true})
      assert [<<0x00>>] = payloads(out, :server_path_change_result)
      assert info.path.active == 0
      assert tokens(account_id) == 0
    end
  end

  describe "paths and service tokens in the database" do
    alias BezgelorDb.{AccountCurrencies, Paths}
    alias BezgelorWorld.Account.Currencies

    setup do
      store = Application.get_env(:bezgelor_world, :path_store)
      Application.put_env(:bezgelor_world, :path_store, BezgelorWorld.Path.DbStore)
      on_exit(fn -> Application.put_env(:bezgelor_world, :path_store, store) end)

      {account, character} = account_with_character()
      {:ok, _, _} = Currencies.grant(account.id, Currencies.service_token(), 100, "test")
      {:ok, account_id: account.id, character_id: character.id}
    end

    test "what was paid for is still there after a relog", %{account_id: account_id, character_id: id} do
      player = %{id: id, account_id: account_id}
      {info, _} = PlayerPaths.request(info(player), {:force_unlock, 1})
      {info, _} = PlayerPaths.request(info, {:change, 1, false})
      {info, _} = PlayerPaths.request(info, {:unlock, 2})
      {info, _} = PlayerPaths.request(info, {:change, 2, true})
      assert info.path.active == 2

      # saved with the payment, not later: read past the write-behind queue
      assert Paths.entries(id, 2)[2].unlocked
      assert BezgelorDb.Repo.get!(BezgelorDb.Schema.Character, id).active_path == 2
      assert AccountCurrencies.balance(account_id, Currencies.service_token()) == 30

      again = info(Map.put(player, :active_path, 2))
      assert again.path.entries[1].unlocked and again.path.entries[2].unlocked
      assert again.path.activated_at
    end

    test "a path that can't be saved is not paid for", %{account_id: account_id} do
      # (no character has this id, so the database refuses its path row)
      {info, out} = PlayerPaths.request(info(%{id: 2_000_000_000, account_id: account_id}), {:unlock, 2})
      assert [<<0xA3, 0b0001>>] = payloads(out, :server_path_unlock_result)
      refute info.path.entries[2].unlocked
      assert AccountCurrencies.balance(account_id, Currencies.service_token()) == 100
    end
  end

  test "describe lists the current episode's missions" do
    {info, _} = PlayerPaths.entered(info(), @algoroc)
    {_info, out} = PlayerPaths.request(info, :describe)
    assert length(out) > 5
    assert Enum.all?(out, &match?({:player, :server_chat, _}, &1))
  end
end
