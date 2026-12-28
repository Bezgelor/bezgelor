defmodule BezgelorWorld.Zone.LoftiteCrystalsTest do
  @moduledoc """
  The Loftite Crystals of the Loftite Cliffs (Algoroc, world 51; Creature2 13120), end to end in a
  zone instance: a player on foot who jumps through one gets the cliffs' jump buff (Spell4 29931,
  JumpHeight x8.0) for 10 s (a designed duration, spell_effect_overrides.json), and the client is
  told the new JumpHeight. Troublesome Tremors (4541) needs it to scale the cliffs (reports 543, 553).
  Celestion's Jumpshrooms (37703, in the same world) cast their jump spell on foot too (reports 302, 370).
  """
  use BezgelorDb.DataCase

  # A world 51 zone loads thousands of spawns; on a busy machine that takes a while.
  @moduletag timeout: 180_000

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor, SpeedPads}

  @world 51
  @crystal 13_120
  @jump_buff 29_931
  @jump_height 129
  # Report 543 was made here, at a crystal that did nothing.
  @report {3587.0, -992.0, -4590.0}

  @player EntityId.player(72)
  @character %{id: 72, name: "Climber", race: 1, sex: 0, class: 1, level: 6, faction_id: 167}

  setup do
    instance_id = 900 + rem(System.unique_integer([:positive]), 90_000)
    zone = {@world, instance_id}

    {:ok, _} =
      InstanceSupervisor.start_instance(@world, instance_id, %{id: @world, name: "Algoroc"})

    on_exit(fn -> InstanceSupervisor.stop_instance(@world, instance_id) end)
    {:ok, zone: zone}
  end

  defp connection do
    test = self()

    spawn_link(fn ->
      loop = fn loop ->
        receive do
          {:"$gen_cast", {:send_packet, opcode, data}} -> send(test, {:sent, opcode, data})
          _ -> :ok
        end

        loop.(loop)
      end

      loop.(loop)
    end)
  end

  defp enter(zone, position) do
    player = %Entity{
      guid: @player,
      type: :player,
      name: "Climber",
      level: 6,
      position: position,
      rotation: {0.0, 0.0, 0.0},
      health: 100,
      max_health: 100
    }

    :ok = Instance.enter(zone, player, @character, connection())
  end

  defp via({world, id}), do: Instance.via_tuple(world, id)

  defp crystals(zone) do
    assert wait_until(fn -> :sys.get_state(via(zone), 60_000).speed_pads != [] end, 90_000)
    Enum.filter(:sys.get_state(via(zone), 60_000).speed_pads, &(&1.creature_id == @crystal))
  end

  defp jump_auras(zone),
    do:
      Enum.filter(
        Instance.spell_state(zone, @player)[:auras] || [],
        &(&1.spell4_id == @jump_buff)
      )

  test "the cliffs' crystals are on-foot pads with the jump buff and a 2 m trigger", %{zone: zone} do
    pads = crystals(zone)
    assert length(pads) > 30
    assert Enum.all?(pads, &(&1.on_foot and &1.spell4_id == @jump_buff and &1.radius == 2.0))
    # One stands within a few metres of where report 543 was made.
    assert Enum.any?(pads, &(dist(&1.position, @report) < 5.0))
  end

  test "a player on foot who jumps through a crystal gets JumpHeight x8 for 10 s", %{zone: zone} do
    %{position: {x, y, z}} = Enum.min_by(crystals(zone), &dist(&1.position, @report))
    enter(zone, {x - 6.0, y, z})

    Instance.player_moved(zone, @player, {x + 6.0, y + 0.5, z}, {0.0, 0.0, 0.0})

    assert wait_until(fn -> jump_auras(zone) != [] end, 3_000), "the crystal cast no jump buff"
    [aura] = jump_auras(zone)
    assert_in_delta aura.remaining_ms, 10_000, 1_500

    assert [%{property: @jump_height, percentage: 8.0}] =
             for(
               e <- BezgelorData.Store.get_spell4_effects(@jump_buff),
               e.effectType == 0x0B,
               do: BezgelorWorld.Spell.PropertyModifiers.from_effect(e)
             )

    assert_receive {:sent, :server_entity_properties_update,
                    <<_unit::little-32, 1, @jump_height, base::little-float-32,
                      value::little-float-32, _::binary>>},
                   3_000

    assert_in_delta base, 2.5, 0.01
    assert_in_delta value, 20.0, 0.01
  end

  # Round 11 (case D2): a teleport counted as a walk along the straight line between its two ends, so it logged a
  # near miss on a Jumpshroom it passed over; one passing through a crystal would have cast its buff.
  test "a teleport over a crystal is not a walk through it", %{zone: zone} do
    %{position: {x, y, z}} = Enum.min_by(crystals(zone), &dist(&1.position, @report))
    enter(zone, {x - 30.0, y, z})
    Instance.player_moved(zone, @player, {x - 29.0, y, z}, {0.0, 0.0, 0.0})
    Instance.player_relocated(zone, @player, {x + 30.0, y, z}, {0.0, 0.0, 0.0})
    _ = Instance.spell_state(zone, @player)
    Process.sleep(300)
    assert jump_auras(zone) == []

    # and the next step from where it landed is an ordinary move again
    Instance.player_moved(zone, @player, {x + 29.0, y, z}, {0.0, 0.0, 0.0})
    _ = Instance.spell_state(zone, @player)

    refute Map.has_key?(
             :sys.get_state(via(zone), 60_000).player_info[@player],
             :speed_pad_arrived
           )
  end

  test "walking past a crystal, out of its reach, gives nothing", %{zone: zone} do
    %{position: {x, y, z}} = Enum.min_by(crystals(zone), &dist(&1.position, @report))
    enter(zone, {x - 6.0, y, z + 5.0})
    Instance.player_moved(zone, @player, {x + 6.0, y, z + 5.0}, {0.0, 0.0, 0.0})
    _ = Instance.spell_state(zone, @player)
    Process.sleep(300)
    assert jump_auras(zone) == []
  end

  # The Jumpshroom's cap (display 26872's mesh): its top is 2.9 m above the spawn point, and it reaches about 3 m
  # sideways. Round 11 (case D2): a player who jumped onto a cap got nothing, as the trigger was 2.5 m round the
  # spawn point, under the cap.
  @cap_top 2.9

  defp shrooms(zone) do
    crystals(zone)
    Enum.filter(:sys.get_state(via(zone), 60_000).speed_pads, &(&1.creature_id == 37_703))
  end

  # The spawn height of an upright mushroom under a pad entry's trigger centre (the record's centre height above it).
  defp spawn_y(center_y), do: center_y - SpeedPads.center_height(37_703)

  defp shroom_cast?(zone, timeout) do
    wait_until(
      fn ->
        Enum.any?(Instance.spell_state(zone, @player)[:auras] || [], &(&1.spell4_id == 40_649))
      end,
      timeout
    )
  end

  test "Celestion's Jumpshrooms are on-foot pads too: landing on one casts its jump spell", %{
    zone: zone
  } do
    shrooms = shrooms(zone)
    assert length(shrooms) > 10
    assert Enum.all?(shrooms, &(&1.on_foot and &1.spell4_id == 40_649))

    %{position: {x, cy, z}} = hd(shrooms)
    y = spawn_y(cy)
    enter(zone, {x, y + 6.0, z})
    # Falling onto the middle of the cap, and stopping there.
    Instance.player_moved(zone, @player, {x, y + @cap_top, z}, {0.0, 0.0, 0.0})

    assert shroom_cast?(zone, 3_000), "the Jumpshroom cast nothing"
  end

  test "landing on the rim of a Jumpshroom's cap casts nothing, landing nearer the middle does", %{zone: zone} do
    %{position: {x, cy, z}} = hd(shrooms(zone))
    y = spawn_y(cy)
    enter(zone, {x + 2.6, y + 6.0, z})
    Instance.player_moved(zone, @player, {x + 2.6, y + @cap_top - 0.2, z}, {0.0, 0.0, 0.0})
    refute shroom_cast?(zone, 700), "a player on the cap's rim was launched"

    Instance.player_moved(zone, @player, {x + 2.0, y + @cap_top, z}, {0.0, 0.0, 0.0})
    assert shroom_cast?(zone, 3_000), "a player 2 m from the middle got nothing"
  end

  test "the trigger of a leaning Jumpshroom is on its cap, along its own axis", %{zone: zone} do
    # The one that leans the most: roll -0.657, pitch -0.120, yaw 2.404.
    leaning = {2105.78, -854.2443, -1761.494}
    %{position: {x, y, z}} = Enum.min_by(shrooms(zone), &dist(&1.position, leaning))
    assert_in_delta dist({x, y, z}, leaning), @cap_top, 0.01
    assert_in_delta x, 2104.284, 0.01
    assert_in_delta y, -851.965, 0.01
    assert_in_delta z, -1762.483, 0.01
  end

  test "walking past a Jumpshroom's stem on the ground casts nothing", %{zone: zone} do
    %{position: {x, cy, z}} = hd(shrooms(zone))
    y = spawn_y(cy)
    enter(zone, {x - 6.0, y, z + 1.6})
    Instance.player_moved(zone, @player, {x + 6.0, y, z + 1.6}, {0.0, 0.0, 0.0})

    refute shroom_cast?(zone, 2_000)
  end

  test "the record and the duration override are as designed" do
    assert {:ok, %{kind: "jump_boost", on_foot: true}} =
             BezgelorData.Store.get_speed_pad(@crystal)

    assert SpeedPads.cooldown(@jump_buff) == 10_000
  end

  defp dist({ax, ay, az}, {bx, by, bz}),
    do: :math.sqrt((ax - bx) ** 2 + (ay - by) ** 2 + (az - bz) ** 2)

  defp wait_until(fun, timeout) do
    deadline = System.monotonic_time(:millisecond) + timeout
    do_wait(fun, deadline)
  end

  defp do_wait(fun, deadline) do
    cond do
      fun.() -> true
      System.monotonic_time(:millisecond) > deadline -> false
      true -> Process.sleep(20) && do_wait(fun, deadline)
    end
  end
end
