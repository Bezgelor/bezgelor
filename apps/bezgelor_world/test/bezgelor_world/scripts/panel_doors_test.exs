defmodule BezgelorWorld.Scripts.PanelDoorsTest do
  @moduledoc """
  GitHub #2791 (player report 3343): hacking the Door Control Panel (30041) of the crashed ship in Wilderrun does
  nothing. Its door (30039, captured as entity type 4 on map prop 1238263) was never spawned, and no script
  listened to the panel. The same held for seven more doors with a switch beside them
  (`BezgelorWorld.Scripts.PanelDoors`).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Scripts.PanelDoors

  # {world, door, where it stands, its map prop, [{switch, where it stands}]}
  @captured [
    {22, 30_039, {2679.05, -662.19, -2815.0}, 1_238_263, [{30_041, {2685.7, -655.4, -2820.9}}]},
    {22, 39_765, {1846.47, -735.54, -4587.07}, 2_986_378,
     [{39_772, {1845.5, -735.9, -4576.2}}, {58_780, {1848.4, -732.9, -4595.0}}]},
    {22, 31_244, {-2385.07, -812.9, -3267.87}, 1_321_545,
     [{46_864, {-2389.4, -815.0, -3259.1}}, {32_350, {-2374.6, -812.3, -3279.3}}]},
    {51, 31_746, {700.51, -963.86, -2441.57}, 1_332_433,
     [{31_744, {698.77, -957.3, -2461.32}}, {31_745, {710.3, -968.6, -2434.4}}]},
    {51, 16_927, {5624.57, -1013.52, -2140.82}, 876_650,
     [{21_769, {5633.1, -1011.9, -2136.1}}, {21_769, {5611.6, -1012.7, -2148.1}}]},
    {51, 28_556, {5339.32, -876.31, -3222.05}, 1_272_681,
     [{28_549, {5328.7, -874.7, -3225.3}}, {28_555, {5349.8, -873.2, -3226.6}}]},
    {1061, 36_981, {2212.69, -863.88, 2914.27}, 2_213_842,
     [{37_637, {2200.8, -868.3, 2910.0}}, {43_369, {2220.8, -871.7, 2904.9}}]},
    # Two of Grimvault's six Iris Doors: a panel opens its own door, not the other.
    {1061, 65_769, {4842.38, -1303.43, -4937.78}, 57_475_257_803_029,
     [{65_772, {4838.5, -1296.5, -4943.5}}, {65_772, {4846.2, -1296.5, -4943.3}}]},
    {1061, 65_769, {4781.75, -1312.12, -4937.78}, 57_479_552_770_325,
     [{65_772, {4785.5, -1306.0, -4943.1}}, {65_772, {4777.9, -1305.9, -4943.2}}]}
  ]

  @lasting 100_000_000

  defp open?(zone, door), do: Instance.get_creature(zone, door)[:door_open] == true

  defp unit(zone, creature_id, at) do
    assert [%{entity: %{guid: guid}}] = creatures_of(zone, creature_id, at, 1.0)
    guid
  end

  defp visit(world, {x, y, z}) do
    id = 72_900 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    zone =
      start_zone(
        world_id: world,
        instance_id: 872_900 + System.unique_integer([:positive]),
        scripts: [{:map, :all, PanelDoors, nil}]
      )

    guid = enter(zone, connection(), id: id, position: {x + 1.0, y, z})

    # A creature on patrol (22271) passes switch 28555 and attacks, as it should: two or three hits kill this player of 600
    # health before the four seconds of the use are over. The zone works a player's health out itself as they enter; it is set here.
    :ok = Instance.update_entity(zone, guid, &%{&1 | health: @lasting, max_health: @lasting})
    collect_packets(200)
    {zone, guid}
  end

  # Waits for `opened?`; a player who was killed uses no switch, and the test says so.
  defp assert_used(zone, guid, opened?) do
    used? = eventually(opened?, 6_000)
    {:ok, %{health: health}} = Instance.get_entity(zone, guid)
    assert health > 0, "the player was killed at the switch"
    assert used?, "the switch was used and nothing opened"
  end

  for {{world, door, at, prop, switches}, n} <- Enum.with_index(@captured),
      {{switch, switch_at}, m} <- Enum.with_index(switches) do
    test "world #{world}: switch #{switch} opens door #{door} beside it (#{n}.#{m}), and it shuts again" do
      {door_id, at, switch_at} =
        unquote(Macro.escape({door, at, switch_at}))

      {zone, guid} = visit(unquote(world), switch_at)
      door = unit(zone, door_id, at)
      assert Instance.get_creature(zone, door).spawn_def[:active_prop_id] == unquote(prop)
      refute open?(zone, door)

      Instance.activate_unit(zone, guid, unit(zone, unquote(switch), switch_at))
      assert_used(zone, guid, fn -> open?(zone, door) end)

      # No other door of that kind opened with it.
      for %{entity: %{guid: other}} <- creatures_of(zone, door_id, at, 300.0), other != door do
        refute open?(zone, other)
      end

      trigger(zone, "PanelDoors", :on_timer, [{:close, door}, 1])
      assert eventually(fn -> not open?(zone, door) end, 3_000)
    end
  end

  test "a second use keeps the door open past the first use's time" do
    [{world, door_id, at, _prop, [{switch, switch_at}]} | _] = @captured
    {zone, guid} = visit(world, switch_at)
    door = unit(zone, door_id, at)
    panel = unit(zone, switch, switch_at)

    for n <- 1..2 do
      Instance.activate_unit(zone, guid, panel, :plain)
      assert_used(zone, guid, fn -> script_state(zone, "PanelDoors").uses[door] == n end)
    end

    trigger(zone, "PanelDoors", :on_timer, [{:close, door}, 1])
    Process.sleep(200)
    assert open?(zone, door)
  end

  test "the script is bound to the worlds of its doors, with the designed time" do
    for {world, _door, _switches} <- PanelDoors.doors() do
      assert {PanelDoors, nil} in BezgelorWorld.Script.Registry.lookup(:map, world)
    end

    assert PanelDoors.open_ms() == 60_000
  end
end
