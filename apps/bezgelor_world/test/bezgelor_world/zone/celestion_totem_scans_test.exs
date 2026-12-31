defmodule BezgelorWorld.Zone.CelestionTotemScansTest do
  @moduledoc """
  The totems of two Exile Scientist scan missions in Celestion (world 51, WorldZone 248, path
  episode 255), scanned at their captured spawns (player reports 942 and 1360: "totems glow but
  cannot be scanned", "totems seem untargetable"):

    * "ANALYSIS: Hoogle Totems" (PathMission 1714, Scan, PathScientistCreatureInfo 375): the Hoogle
      Guardian Totems (Creature2 31073 "M1714 - ... (Scan Target)", captured as SimpleCollidable
      units around Woodhaven);
    * "ARCHAEOLOGY: Moodie Mojo" (1725, Scan, info 378): the Darkloam Totems (31161 "Darkloam Totem
      - Scientist Scan", captured as Simple units in Darkloam Hollow), the creature Jabbithole
      recorded for the mission.

  Both rows carry uiFlags 0x80 and no AnimState prerequisite, so the client's mouse pick
  (WildStar64 0x1403a2290) skips them (0x14046c6a0) unless the unit has a path activation. The
  Scientist scan activation (entry 89, set by 0x140570c90 through 0x140573dc0) needs the unit's
  scannable word (+0x3754), which only ServerPathScientistUnitScanParameters sets (0x1403ded30, which
  also marks the unit for the activation rebuild). The server marked the totems
  (ServerPathScientistAddCreatureInfoToCreature, which makes them glow) but never said they were
  scannable, so they could not be selected, and a scan needs the player's target (#1016).

  An Exile Scientist with the scanbot out is told each totem's scan info and then that it is
  scannable; targeting one and scanning adds a fifth to the mission.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Path.MemoryStore

  @moduletag :path_missions

  @celestion 51
  @celestion_zone 248
  @scientist 2

  @hoogle_totems 1714
  @hoogle_totem 31_073
  # A captured Hoogle Guardian Totem (creature_spawns.json, world 51).
  @hoogle_place {1064.557, -955.3417, -2304.819}
  # "M1714 - Shield of the Hoogle Guardian - Scan Spell" (info 375's spell4IdBuff00).
  @hoogle_shield 34_686
  # "M1714 - Hoogle Totem Protection Aura" (dataBits01 of that spell's row).
  @hoogle_protection 34_687

  @moodie_mojo 1725
  @darkloam_totem 31_161
  # A captured Darkloam Totem.
  @darkloam_place {1607.226, -949.9529, -2348.219}

  defp scientist_at(place, id) do
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    zone =
      start_zone(world_id: @celestion, instance_id: 810_000 + System.unique_integer([:positive]))

    guid =
      enter(zone, connection(),
        id: id,
        position: place,
        character: [active_path: @scientist, world_zone_id: @celestion_zone, level: 10]
      )

    _ = collect_packets(300)
    {zone, guid}
  end

  defp mission_update(data) do
    r = PacketReader.new(data)
    {:ok, id, r} = PacketReader.read_bits(r, 15)
    {:ok, completed, r} = PacketReader.read_bits(r, 1)
    {:ok, flags, _} = PacketReader.read_bits(r, 32)
    %{id: id, completed: completed == 1, flags: flags}
  end

  defp await_mission(mission, timeout) do
    case mission_update(await_packet(:server_path_mission_update, timeout)) do
      %{id: ^mission} = update -> update
      _ -> await_mission(mission, timeout)
    end
  end

  # ServerPathScientistAddCreatureInfoToCreature for `unit` within `timeout` ms: its info id.
  defp await_marker(unit, timeout) do
    receive do
      {:sent, :server_path_scientist_add_creature_info_to_creature, data, :ok} ->
        {:ok, id, r} = PacketReader.read_bits(PacketReader.new(data), 32)
        {:ok, info, _} = PacketReader.read_bits(r, 14)
        if id == unit, do: info, else: await_marker(unit, timeout)

      {:sent, op, _data, verdict} ->
        assert verdict == :ok, "#{op} rejected by the client: #{inspect(verdict)}"
        await_marker(unit, timeout)
    after
      timeout -> nil
    end
  end

  # ServerPathScientistUnitScanParameters for `unit` within `timeout` ms: `{reward_flags, scannable}`.
  defp await_scan_parameters(unit, timeout) do
    receive do
      {:sent, :server_path_scientist_unit_scan_parameters, data, :ok} ->
        {:ok, id, r} = PacketReader.read_bits(PacketReader.new(data), 32)
        {:ok, flags, r} = PacketReader.read_bits(r, 32)
        {:ok, scannable, _} = PacketReader.read_bits(r, 1)
        if id == unit, do: {flags, scannable == 1}, else: await_scan_parameters(unit, timeout)

      {:sent, op, _data, verdict} ->
        assert verdict == :ok, "#{op} rejected by the client: #{inspect(verdict)}"
        await_scan_parameters(unit, timeout)
    after
      timeout -> nil
    end
  end

  defp scan(zone, guid, creature_id, place) do
    totem =
      eventually(
        fn ->
          zone
          |> creatures_of(creature_id, place, 5.0)
          |> List.first()
        end,
        10_000
      )

    assert totem, "no #{creature_id} spawned at #{inspect(place)}"

    Instance.path_mission(zone, guid, {:request_scanbot, 1})
    _ = await_packet(:server_path_scientist_scanbot_state, 30_000)
    marker = await_marker(totem.entity.guid, 30_000)
    # (after the scan info: the client rebuilds the unit's activations on this message)
    parameters = await_scan_parameters(totem.entity.guid, 5_000)

    Instance.set_target(zone, guid, totem.entity.guid)
    hold_scan(zone, guid)
    {marker, parameters}
  end

  test "a Hoogle Guardian Totem is marked and its scan counts for ANALYSIS: Hoogle Totems" do
    {zone, guid} = scientist_at(@hoogle_place, 9_101_016)
    {marker, parameters} = scan(zone, guid, @hoogle_totem, @hoogle_place)

    assert marker == 375, "the totem was not given its scan info (marker #{inspect(marker)})"
    assert parameters == {0, true}, "the totem was not made scannable: #{inspect(parameters)}"
    assert %{completed: false, flags: 20} = await_mission(@hoogle_totems, 60_000)
  end

  # "M1714 - Shield of the Hoogle Guardian - Scan Spell" (34686, PathScientistCreatureInfo 375's
  # spell4IdBuff00) is aimed at its own caster (Spell4TargetMechanics 1, targetType 0); its one row
  # is a 30 s Fluff on the target (targetFlags 2) whose visuals (Spell4VisualGroup 6058) are a purple
  # ring pulse decal at scale 15 and a pink comet at scale 40. They filled the player's screen with
  # flashes while the Fluff lasted, first on the scientist and then on the totem beside them. So no
  # client is told of it, and the scientist has the protection its row names (34687).
  test "a scanned Hoogle Totem protects the scientist, and its flashing shield is not cast" do
    {zone, guid} = scientist_at(@hoogle_place, 9_101_018)
    {_marker, _parameters} = scan(zone, guid, @hoogle_totem, @hoogle_place)
    [totem | _] = creatures_of(zone, @hoogle_totem, @hoogle_place, 5.0)

    assert %{completed: false, flags: 20} = await_mission(@hoogle_totems, 60_000)

    protected? = fn -> @hoogle_protection in player_spells(zone, guid) end
    assert eventually(protected?, 5_000), "the scientist does not have the totem's protection"

    refute @hoogle_shield in player_spells(zone, guid), "the scientist holds the flashing shield"

    refute @hoogle_shield in creature_spells(zone, totem.entity.guid),
           "the totem holds the flashing shield"
  end

  defp player_spells({world_id, instance_id}, guid) do
    state = :sys.get_state(GenServer.whereis(Instance.via_tuple(world_id, instance_id)))
    auras = get_in(state, [Access.key(:player_info), guid, :auras]) || %{}
    for {_, %{spell4_id: s}} <- auras, into: MapSet.new(), do: s
  end

  defp creature_spells(zone, guid) do
    case Instance.get_creature(zone, guid) do
      %{} = c -> for {_, %{spell4_id: s}} <- Map.get(c, :auras, %{}), into: MapSet.new(), do: s
      _ -> MapSet.new()
    end
  end

  test "a Darkloam Totem is marked and its scan counts for ARCHAEOLOGY: Moodie Mojo" do
    {zone, guid} = scientist_at(@darkloam_place, 9_101_017)
    {marker, parameters} = scan(zone, guid, @darkloam_totem, @darkloam_place)

    assert marker == 378, "the totem was not given its scan info (marker #{inspect(marker)})"
    assert parameters == {0, true}, "the totem was not made scannable: #{inspect(parameters)}"
    assert %{completed: false, flags: 20} = await_mission(@moodie_mojo, 60_000)
  end
end
