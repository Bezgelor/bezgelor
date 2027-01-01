defmodule BezgelorWorld.Zone.ScanbotScanVisualTest do
  @moduledoc """
  The look of a Scientist scan (#1297): the scan counted, but the player saw nothing, because the
  server told the client nothing when a scan began (`PathHooks.maybe_start_scan/4` only noted it).

  Retail: the scanbot flies to the unit it scans and its scanning pose plays, with a glow on the
  unit. The client's tables name no scan spell for the player's own scanbot
  (PathScientistScanBotProfile has no spell column); Spell4 45403 "Scientist Scanbot Scan" is a
  visual-only flavor spell made for a scanbot creature whose visual group plays the scanbot model's
  AP_State1 sequences (VisualEffect 13200) on the caster and a glow (VisualEffect 22367) on the
  target. The server now holds the bot beside the unit for the scan and, once it is within the
  profile's scanAOERange, sends that cast from the bot at the unit: ServerSpellStart at the start,
  ServerSpellGo and ServerSpellFinish at the end. A dismissed bot's cast is finished without its Go.

  Uses the Firestorm Fuel of "ANALYSIS: Firestorm Fuel" (PathMission 1518) as the scanned unit,
  as `FirestormFuelScanTest` does.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Path.{MemoryStore, Scientist}

  @moduletag :path_missions

  @everstar_grove 990
  @bloodbloom_vale 1419
  @scientist 2
  @fuel 28_320
  @fuel_place {441.285, -945.5696, -3527.631}
  # The scientist stands 12 m east of the canister, so the bot has to fly there first.
  @player_place {453.285, -945.5696, -3527.631}
  @scan_visual 45_403

  defp scientist_at(place, id) do
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    zone =
      start_zone(
        world_id: @everstar_grove,
        instance_id: 820_000 + System.unique_integer([:positive])
      )

    guid =
      enter(zone, connection(),
        id: id,
        position: place,
        character: [active_path: @scientist, world_zone_id: @bloodbloom_vale, level: 10]
      )

    _ = collect_packets(300)
    {zone, guid}
  end

  # Summon the scanbot and target a fuel canister: `{fuel_guid, bot_guid}`.
  defp ready_to_scan(zone, guid) do
    fuel =
      eventually(fn -> zone |> creatures_of(@fuel, @fuel_place, 5.0) |> List.first() end, 10_000)

    assert fuel, "no #{@fuel} spawned at #{inspect(@fuel_place)}"

    Instance.path_mission(zone, guid, {:request_scanbot, 1})
    state = await_packet(:server_path_scientist_scanbot_state, 30_000)
    {:ok, bot, _} = PacketReader.read_bits(PacketReader.new(state), 32)
    assert bot != 0, "no scanbot was summoned"

    Instance.set_target(zone, guid, fuel.entity.guid)
    # The Scan key (ClientPathScientistDismissScanbotPathAction, 0x015F).
    Instance.path_mission(zone, guid, :scan_with_scanbot)
    {fuel.entity.guid, bot}
  end

  # ServerSpellStart: cast id (32), spell4 (18), root (18), parent (18), caster (32), unused (16),
  # primary target (32).
  defp spell_start(data) do
    r = PacketReader.new(data)
    {:ok, cast, r} = PacketReader.read_uint32(r)
    {:ok, spell4, r} = PacketReader.read_bits(r, 18)
    {:ok, _root, r} = PacketReader.read_bits(r, 18)
    {:ok, _parent, r} = PacketReader.read_bits(r, 18)
    {:ok, caster, r} = PacketReader.read_uint32(r)
    {:ok, _unused, r} = PacketReader.read_bits(r, 16)
    {:ok, target, _} = PacketReader.read_uint32(r)
    %{cast: cast, spell4: spell4, caster: caster, target: target}
  end

  defp cast_id(data) do
    {:ok, id, _} = PacketReader.read_uint32(PacketReader.new(data))
    id
  end

  defp packets_of(packets, op, cast),
    do: for({^op, data} <- packets, cast_id(data) == cast, do: data)

  test "the scanbot flies to the unit and casts the scan visual on it while the scan runs" do
    {zone, guid} = scientist_at(@player_place, 9_101_297)
    {fuel, bot} = ready_to_scan(zone, guid)

    start = spell_start(await_spell_start(@scan_visual, 8_000))

    assert %{spell4: @scan_visual, caster: ^bot, target: ^fuel} = start,
           "the scan visual was not cast by the scanbot at the fuel: #{inspect(start)}"

    # The beam starts only once the bot hovers beside the unit (within the profile's scanAOERange).
    near =
      eventually(
        fn ->
          zone
          |> Instance.creatures_in_range(@fuel_place, 6.0, true)
          |> Enum.any?(&(&1.entity.guid == bot))
        end,
        5_000
      )

    assert near, "the scanbot did not come within 6 m of the fuel during the scan"

    # The scan ends: the cast goes off on the unit and finishes, then the cooldown follows.
    packets = collect_packets_for(6_000)

    assert [_] = packets_of(packets, :server_spell_go, start.cast),
           "no ServerSpellGo of the scan visual at the scan's end"

    assert [_] = packets_of(packets, :server_spell_finish, start.cast),
           "no ServerSpellFinish of the scan visual at the scan's end"

    assert Enum.any?(packets, fn {op, _} -> op == :server_path_scientist_scanbot_state end),
           "the scan did not finish (no scanbot cooldown)"

    assert script_errors(zone) == []
  end

  # From 6 to 8 m the bot was nearer than 5 m to the place beside the unit, so it stayed with its owner, out of the
  # beam's reach (scanAOERange, 6 m): the scan ran and nothing was seen.
  test "the scanbot flies to the unit from 7.5 m too, and hovers 3 m from it" do
    {x, y, z} = @fuel_place
    {zone, guid} = scientist_at({x + 7.5, y, z}, 9_101_299)
    {fuel, bot} = ready_to_scan(zone, guid)
    assert %{caster: ^bot, target: ^fuel} = spell_start(await_spell_start(@scan_visual, 8_000))

    assert eventually(
             fn ->
               zone
               |> Instance.creatures_in_range(@fuel_place, 4.0, true)
               |> Enum.any?(&(&1.entity.guid == bot))
             end,
             2_000
           ),
           "the scanbot does not hover beside the fuel"
  end

  # #3521: the scan's time began with the key, so the flight to a far unit used it up and the beam was soon over.
  test "a far unit is scanned for the whole scan time once the scanbot is there" do
    {x, y, z} = @fuel_place
    {zone, guid} = scientist_at({x + 27.0, y, z}, 9_101_300)
    {fuel, bot} = ready_to_scan(zone, guid)
    start = spell_start(await_spell_start(@scan_visual, 8_000))
    assert %{caster: ^bot, target: ^fuel} = start

    began = System.monotonic_time(:millisecond)
    await_go(start.cast, began + 8_000)
    took = System.monotonic_time(:millisecond) - began
    assert took >= Scientist.scan_ms(%{scanTimeMS: 3_200}) - 300, "the beam lasted #{took} ms"
  end

  # Waits for the ServerSpellGo of `cast`.
  defp await_go(cast, deadline) do
    left = max(deadline - System.monotonic_time(:millisecond), 1)
    if cast_id(await_packet(:server_spell_go, left)) != cast, do: await_go(cast, deadline)
  end

  test "a scanbot dismissed during a scan ends its visual without the cast going off" do
    {zone, guid} = scientist_at(@player_place, 9_101_298)
    {_fuel, _bot} = ready_to_scan(zone, guid)

    start = spell_start(await_spell_start(@scan_visual, 8_000))
    Instance.path_mission(zone, guid, :dismiss_scanbot)

    packets = collect_packets_for(2_000)

    assert [_] = packets_of(packets, :server_spell_finish, start.cast),
           "the dismissed scanbot's scan visual was not finished"

    assert [] = packets_of(packets, :server_spell_go, start.cast),
           "a dismissed scanbot's scan visual went off"
  end

  describe "where the scanbot hovers" do
    test "3 m from the unit, on the player's side, at the unit's height when it is higher" do
      {x, y, z} = Scientist.scan_spot({0.0, 5.0, 0.0}, {10.0, 0.0, 0.0})
      assert_in_delta x, 3.0, 1.0e-6
      assert y == 5.0
      assert_in_delta z, 0.0, 1.0e-6
    end

    test "at the player's height when the unit's origin is lower (not under the terrain)" do
      {_x, y, _z} = Scientist.scan_spot({0.0, -2.0, 0.0}, {10.0, 1.5, 0.0})
      assert y == 1.5
    end

    test "on the unit itself when the player stands on it" do
      assert Scientist.scan_spot({1.0, 2.0, 3.0}, {1.0, 9.0, 3.0}) == {1.0, 9.0, 3.0}
    end

    test "inside every profile's reach" do
      for profile <- [%{scanAOERange: 4.0}, %{scanAOERange: 6.0}, %{scanAOERange: 0.0}, %{}] do
        assert Scientist.scan_reach(profile) >= 3.0
      end
    end

    test "facing the unit" do
      # Forward is (-sin yaw, -cos yaw): from the origin towards -z is yaw 0.
      assert_in_delta Scientist.yaw_towards({0.0, 0.0, 0.0}, {0.0, 0.0, -5.0}), 0.0, 1.0e-6

      assert_in_delta Scientist.yaw_towards({0.0, 0.0, 0.0}, {-5.0, 0.0, 0.0}),
                      :math.pi() / 2,
                      1.0e-6
    end
  end
end
