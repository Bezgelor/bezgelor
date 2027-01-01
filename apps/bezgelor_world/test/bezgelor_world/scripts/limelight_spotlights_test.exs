defmodule BezgelorWorld.Scripts.LimelightSpotlightsTest do
  @moduledoc """
  The Department Spotlights (39102) of Limelight (7689, and 8103 for the Exiles) went over the players and nothing
  happened (#4386). Their spell 41267 knocks down and burns who stays in the light, until the three Security Control
  Boards are hacked. The real ships of Western Grimvault.
  """
  use BezgelorWorld.ScriptCase, async: false

  import Bitwise

  alias BezgelorData.Store
  alias BezgelorWorld.CreatureViewers
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Script.Registry, as: Scripts
  alias BezgelorWorld.Scripts.LimelightSpotlights

  @moduletag timeout: 240_000

  @world 1061
  @light 39_102
  @fire 41_267
  # The middle of Department YYZ of the Fist of Azrion, and of the Widowmaker's.
  @azrion {980.0, -1345.5, -3960.0}
  @widowmaker {980.0, -1345.5, -3750.0}
  @dominion 166
  @exile 167
  @accepted 1
  @achieved 2
  @red 3

  setup do
    zone =
      start_zone(
        world_id: @world,
        instance_id: 904_000 + System.unique_integer([:positive]),
        load_timeout: 180_000,
        scripts: [{:creature, [@light], LimelightSpotlights, nil}]
      )

    {:ok, zone: zone}
  end

  test "the script is bound to the lights, four in each ship", %{zone: zone} do
    assert Enum.any?(Scripts.lookup(:creature, @light), &(elem(&1, 0) == LimelightSpotlights))
    assert length(lights(zone, @azrion)) == 4
    assert length(lights(zone, @widowmaker)) == 4
  end

  test "who is in the light with boards left to hack is burned and knocked down, and the light goes", %{zone: zone} do
    for {middle, quest, faction} <- [{@azrion, 7689, @dominion}, {@widowmaker, 8103, @exile}] do
      light = hd(lights(zone, middle))
      conn = viewer(light)
      # As in the report: two of the three boards hacked.
      player = player(zone, conn, position(zone, light), faction, quest, @accepted, 2)
      whole = health(zone, player)

      assert turns_red?(light, 2_000), "#{quest}: the light saw nobody"
      stopped = position(zone, light)
      assert health(zone, player) == whole, "#{quest}: hurt before the cast is done"

      assert eventually(fn -> health(zone, player) < whole end, 3_000), "#{quest}: the fire hurt nobody"
      assert position(zone, light) == stopped, "#{quest}: the light went on"
      # (30% of the whole and 350 more, before armor)
      assert health(zone, player) > whole * 0.3, "#{quest}: #{health(zone, player)} of #{whole} left"

      assert Enum.any?(collect_packets_for(300), &match?({:server_entity_cc_state_set, _}, &1)),
             "#{quest}: not knocked down"

      assert eventually(fn -> gone?(zone, light) end, 4_000), "#{quest}: the light stayed"
    end

    assert script_errors(zone) == []
  end

  test "who leaves the circle before the cast is done is not hurt", %{zone: zone} do
    light = hd(lights(zone, @azrion))
    {x, y, z} = at = position(zone, light)
    player = player(zone, viewer(light), at, @dominion, 7689, @accepted, 0)
    assert turns_red?(light, 2_000), "the light saw nobody"
    whole = health(zone, player)

    Instance.player_moved(zone, player, {x + 14.0, y, z}, {0.0, 0.0, 0.0})
    assert eventually(fn -> gone?(zone, light) end, 6_000), "the light stayed"
    assert health(zone, player) == whole
  end

  test "once all the boards are hacked no light looks for the player, and none burns them", %{zone: zone} do
    light = hd(lights(zone, @azrion))
    at = position(zone, light)
    hacked = player(zone, viewer(light), at, @dominion, 7689, @achieved, 3)
    whole = health(zone, hacked)
    refute turns_red?(light, 1_000)
    refute fired?(zone)

    # Beside one who has boards left: the light fires, at that one.
    other = player(zone, connection(), position(zone, light), @dominion, 7689, @accepted, 0)
    Instance.player_moved(zone, hacked, position(zone, light), {0.0, 0.0, 0.0})
    assert eventually(fn -> health(zone, other) < 10_000 end, 5_000), "the fire hurt nobody"
    Process.sleep(300)
    assert health(zone, hacked) == whole
  end

  test "the spell's rows are those the script is written from" do
    assert [%{param00: 8.0}] = Store.get_spell4_telegraphs(@fire)
    rows = Store.get_spell4_effects(@fire)

    # DespawnUnit on the caster, 2 s later.
    assert Enum.any?(rows, &match?(%{effectType: 97, targetFlags: 1, delayTime: 2_000}, &1))
    # Knockdown (CC state 8), 3 s.
    assert Enum.any?(rows, &match?(%{effectType: 4, dataBits00: 8, durationTime: 3_000}, &1))

    # The damage: a player whose boards are not all hacked (IsPlayer and not QuestObjective 0 of 7689).
    assert %{prerequisiteIdTargetApply: gate} =
             Enum.find(rows, &match?(%{effectType: 8, prerequisiteIdTargetApply: 22_122}, &1))

    assert {:ok, %{prerequisiteTypeId1: 68, objectId1: 7689}} = Store.get_prerequisite(gate)
  end

  # -- helpers -----------------------------------------------------------------------

  defp lights(zone, middle),
    do: zone |> creatures_of(@light, middle, 80.0) |> Enum.map(& &1.entity.guid) |> Enum.sort()

  defp position(zone, guid), do: Instance.get_creature(zone, guid).entity.position
  defp gone?(zone, guid), do: Map.get(Instance.get_creature(zone, guid), :despawned, false)

  defp viewer(light) do
    conn = connection()
    CreatureViewers.add(light, conn)
    on_exit(fn -> CreatureViewers.remove(light, conn) end)
    conn
  end

  defp player(zone, conn, at, faction, quest, state, boards) do
    id = 9_704_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    MemoryStore.save_quest(id, %{id: quest, state: state, flags: 2, objectives: [boards], reset: nil})

    enter(zone, conn,
      id: id,
      position: at,
      health: 10_000,
      luck: false,
      character: [level: 47, faction_id: faction]
    )
  end

  defp health(zone, guid) do
    {:ok, %{health: health}} = Instance.get_entity(zone, guid)
    health
  end

  defp fired?(zone),
    do: Enum.any?(actions(zone), &match?([:cast, _who, @fire | _], Tuple.to_list(elem(&1, 1))))

  # ServerEntityStandState: unit 32 bits, then the state in 4 bits.
  defp turns_red?(guid, ms) do
    receive do
      {:sent, :server_entity_stand_state, <<^guid::little-32, b, _::binary>>, verdict} when (b &&& 0xF) == @red ->
        verdict == :ok
    after
      ms -> false
    end
  end
end
