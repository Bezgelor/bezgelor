defmodule BezgelorWorld.Scripts.SummoningObjectsTest do
  @moduledoc """
  GitHub #4982: the Thundercall Staff of High Henge (Creature2 37613) asks "Invoke the summoning ritual?", and a yes
  brought nothing. Its spell (40605) only signals retail's server script, 9.5 s after the yes. Now the Vengeful
  Elemental comes (`BezgelorWorld.Scripts.SummoningObjects`), and so it does in Auroria, where an Extinguisher (62997)
  calls one out of the Spontaneous Fire.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Scripts.SummoningObjects

  @moduletag timeout: 180_000

  @staff 37_613
  @staff_at {4537.248, -661.9568, -2863.196}
  @staff_spell 40_605
  @elemental 62_991
  @dustdevil 37_631
  @unresponsive 589_076

  @extinguisher 62_997
  @extinguisher_at {-1089.5, -923.2, -1646.5}
  @extinguisher_spell 72_740
  @fire 62_990
  @fire_at {-1095.27, -923.274, -1643.409}
  @fire_elemental 62_992

  @exile 167
  @dominion 166
  # Faction2 218 "Hates Player".
  @hostile 218

  defp start(world, object, {x, y, z} = at, faction) do
    id = 78_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    # The scripts bound to the object, as the zone loads them.
    scripts =
      for {module, args} <- Registry.lookup(:creature, object),
          do: {:creature, [object], module, args}

    zone =
      start_zone(
        world_id: world,
        instance_id: 870_000 + System.unique_integer([:positive]),
        scripts: scripts
      )

    player =
      enter(zone, connection(),
        id: id,
        position: {x + 1.0, y, z},
        health: 10_000_000,
        character: [level: 19, faction_id: faction]
      )

    collect_packets(200)
    assert [%{entity: %{guid: unit}}] = creatures_of(zone, object, at, 1.0)
    %{zone: zone, player: player, unit: unit}
  end

  # The player uses the object and the client answers its window (1 yes, 0 no).
  defp use_object(%{zone: zone, player: player, unit: unit}, spell, answer) do
    Instance.activate_unit(zone, player, unit, :cast, System.unique_integer([:positive]))

    {:ok, cast, _} =
      spell |> await_spell_start(5_000) |> PacketReader.new() |> PacketReader.read_uint32()

    Instance.client_side_interaction(zone, player, cast, 3)
    Instance.client_side_interaction(zone, player, cast, answer)
  end

  defp alive(zone, creature, at),
    do: zone |> creatures_of(creature, at, 60.0) |> Enum.filter(&(&1.ai.state != :dead))

  defp phase(zone), do: script_state(zone, "SummoningObjects").phase

  test "a yes at the Thundercall Staff calls the Vengeful Elemental, once until it is over and the staff has recharged" do
    %{zone: zone, player: player, unit: staff} = run = start(51, @staff, @staff_at, @exile)

    use_object(run, @staff_spell, 1)
    assert eventually(fn -> match?([_], alive(zone, @dustdevil, @staff_at)) end, 4_000)
    assert alive(zone, @elemental, @staff_at) == []

    assert eventually(fn -> match?([_], alive(zone, @elemental, @staff_at)) end, 20_000),
           "no Vengeful Elemental came"

    assert [%{entity: elemental}] = alive(zone, @elemental, @staff_at)
    assert %{level: 19, faction: @hostile} = elemental
    assert eventually(fn -> alive(zone, @dustdevil, @staff_at) == [] end, 2_000)

    # While it is there the staff says so, and no second one comes.
    use_object(run, @staff_spell, 1)

    assert <<@unresponsive::little-32, _::binary>> =
             await_packet(:server_story_panel_custom_show, 10_000)

    assert phase(zone) == :out

    damage(zone, elemental.guid, player, 100_000_000)
    assert eventually(fn -> phase(zone) == :recharging end, 10_000)
    assert alive(zone, @elemental, @staff_at) == []

    use_object(run, @staff_spell, 1)

    assert <<@unresponsive::little-32, _::binary>> =
             await_packet(:server_story_panel_custom_show, 10_000)

    # Recharged: it answers again, and the staff itself never left.
    trigger(zone, "SummoningObjects", :on_timer, [:charged, nil])
    assert phase(zone) == :ready
    use_object(run, @staff_spell, 1)
    assert eventually(fn -> phase(zone) == :called end, 5_000)
    assert [%{entity: %{guid: ^staff}}] = creatures_of(zone, @staff, @staff_at, 1.0)
    assert script_errors(zone) == []
  end

  test "a no calls nothing" do
    %{zone: zone} = run = start(51, @staff, @staff_at, @exile)
    use_object(run, @staff_spell, 0)
    Process.sleep(1_000)
    assert phase(zone) == :ready
    assert alive(zone, @dustdevil, @staff_at) == []
  end

  test "the Extinguisher in Auroria calls its elemental out of the Spontaneous Fire" do
    %{zone: zone} = run = start(22, @extinguisher, @extinguisher_at, @dominion)
    assert [_] = creatures_of(zone, @fire, @fire_at, 1.0)

    use_object(run, @extinguisher_spell, 1)

    assert eventually(fn -> match?([_], alive(zone, @fire_elemental, @fire_at)) end, 10_000),
           "no Vengeful Elemental came"

    assert [%{entity: %{level: 19, faction: @hostile}, spawn_position: {x, _y, z}}] =
             alive(zone, @fire_elemental, @fire_at)

    {fx, _, fz} = @fire_at
    assert_in_delta x, fx, 0.5
    assert_in_delta z, fz, 0.5
    assert script_errors(zone) == []
  end

  test "the time to the creature is the client's: the delay of the signal in the object's spell" do
    assert SummoningObjects.comes_ms(@staff) == 9_500
    assert SummoningObjects.comes_ms(@extinguisher) == 2_000
  end
end
