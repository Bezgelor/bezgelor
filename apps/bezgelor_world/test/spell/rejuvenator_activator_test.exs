defmodule BezgelorWorld.Spell.RejuvenatorActivatorTest do
  @moduledoc """
  Where the Medic's Rejuvenator puts its activator (GitHub #2280, #2911): some way in front of the caster, for 60 s,
  until the first party member walks into it (the tooltip, text 348687).

  The client's rows give the place: the spell's caster row (TelegraphDamage 2825) lies 15 m ahead of the caster, its
  60 s circle (2826) at the cast's field position, and its base's distance and the first rank's range are 15 m. The
  2.5 m of the SummonTrap row and of both circles is the activator's radius.
  """
  use BezgelorDb.DataCase
  import BezgelorWorld.CombatCase
  @moduletag :capture_log

  alias BezgelorData.Store
  alias BezgelorWorld.FloorsFixture
  alias BezgelorWorld.Group.Manager, as: Groups
  alias BezgelorWorld.Spell.Traps, as: SpellTraps
  alias BezgelorWorld.Test.SpellPacketDecode, as: Decode
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor, Traps}

  # Rejuvenator's nine ranks, its field and the field's heal at tier 0.
  @rejuvenator 40_653
  @ranks [40_653, 60_368, 60_369, 60_370, 60_371, 60_372, 60_373, 60_375, 60_376]
  @field 40_664
  @field_heal 77_058
  @activator 37_712
  @positional_unit 24_524

  @medic_at {1000.0, 10.0, 1000.0}
  # A caster of yaw 0 faces -z.
  @ahead {1000.0, 10.0, 985.0}
  @audit_spot {1000.0, 10.0, 997.5}
  @aside {1030.0, 10.0, 1000.0}

  # A test world with no spawns, and its map (World.assetPath), whose terrain the tests write themselves.
  @slope_world 8
  @slope_map "smorettestworld"

  # The client's SetMode modes (`Zone.Breath.mode/4`).
  @mode_walk 0
  @mode_swim 1

  setup do
    {zone, world_id} = start_zone()
    Groups.sync()
    {:ok, zone: zone, world_id: world_id}
  end

  defp enter(zone, id, class, position, yaw \\ 0.0),
    do: enter_player(zone, id, class: class, level: 50, position: position, yaw: yaw)

  defp party(ids) do
    {:ok, group} = Groups.form_group(ids, hd(ids))

    on_exit(fn ->
      for id <- Enum.reverse(ids), do: Groups.leave_group(id, group)
      Groups.sync()
    end)
  end

  defp traps(zone), do: zone |> zone_state() |> Traps.traps() |> Map.values()
  defp waiting?(zone), do: match?([_], Enum.reject(traps(zone), &Map.get(&1, :spent, false)))

  defp press(zone, medic, spell4_id \\ @rejuvenator) do
    cast(zone, medic, {:spell4, spell4_id}, medic, 5)

    [trap] =
      eventually(fn -> with [] <- traps(zone), do: nil end, 3_000, "no activator was placed")

    trap
  end

  defp healed_by_field?(zone, guid) do
    auras = Map.get(zone_state(zone).player_info[guid], :auras, %{})
    Enum.any?(auras, fn {_, aura} -> aura.spell4_id == @field_heal end)
  end

  defp assert_at({x, y, z}, {ex, ey, ez}) do
    assert_in_delta x, ex, 0.05
    assert_in_delta y, ey, 0.05
    assert_in_delta z, ez, 0.05
  end

  test "of all the spells that place a trap, only Rejuvenator's ranks place it ahead" do
    ahead =
      for id <- 1..90_000,
          {:ok, spell4} <- [Store.get(:spells, id)],
          SpellTraps.placed_ahead?(spell4),
          do: id

    assert ahead == @ranks

    # Mirage and Tether Mine are aimed by the player; the Health Probe lies at its caster; Kick places nothing.
    for id <- [33_366, 38_860, 60_886, 38_017], {:ok, spell4} <- [Store.get(:spells, id)] do
      assert SpellTraps.point_ahead(
               spell4,
               %{position: @medic_at, rotation: {0.0, 0.0, 0.0}},
               nil
             ) == nil
    end
  end

  test "the data: every rank's caster row lies 15 m ahead, its 60 s circle at the field position" do
    for id <- @ranks do
      {:ok, spell4} = Store.get(:spells, id)
      assert {id, Store.spell4_target_type(spell4)} == {id, 7}
      assert {id, Store.spell4_positional_unit(spell4)} == {id, @positional_unit}
      assert {:ok, %{parameterAEDistance: 15.0}} = Store.get_spell4_base(spell4.base_spell_id)

      rows =
        for td <- Store.get_spell4_telegraphs(id),
            do: {td.targetTypeFlags, td.zPositionOffset, td.param00, td.telegraphTimeEndMs}

      assert {id, Enum.sort(rows)} == {id, [{1, 15, 2.5, 0}, {8, 0, 2.5, 60_000}]}
    end
  end

  test "the activator waits 15 m ahead of the Medic, who does not set it off", %{zone: zone} do
    medic = enter(zone, 4601, 4, @medic_at)

    trap = press(zone, medic)
    assert %{creature_id: @activator, spell4_id: @field, duration_ms: 60_000} = trap
    assert_at(trap.position, @ahead)
    assert_at(creature(zone, trap.guid).entity.position, @ahead)

    Process.sleep(1_500)
    assert waiting?(zone), "the activator went off with nobody in it"
    refute healed_by_field?(zone, medic)
  end

  test "ahead is where the Medic faces", %{zone: zone} do
    medic = enter(zone, 4601, 4, @medic_at, :math.pi() / 2)
    assert_at(press(zone, medic).position, {985.0, 10.0, 1000.0})
  end

  test "a party member who walks in later sets it off; one short of it, a stranger and a foe do not",
       %{zone: zone, world_id: world_id} do
    medic = enter(zone, 4601, 4, @medic_at)
    member = enter(zone, 4602, 1, @aside)
    stranger = enter(zone, 4603, 1, @aside)
    party([4601, 4602])

    press(zone, medic)
    spawn_creature(world_id, @ahead, level: 50, health: 100_000)
    move(zone, stranger, @ahead)
    move(zone, member, @audit_spot)
    Process.sleep(1_000)
    assert waiting?(zone), "it went off for a stranger, a foe or a member 12.5 m short of it"

    move(zone, member, @ahead)

    eventually(
      fn -> healed_by_field?(zone, member) end,
      2_000,
      "the member who walked in was not healed"
    )

    refute waiting?(zone)
  end

  test "while the Medic is dead it waits: a member who walks in uses it up only once the Medic lives again", %{zone: zone} do
    medic = enter(zone, 4601, 4, @medic_at)
    member = enter(zone, 4602, 1, @aside)
    party([4601, 4602])

    press(zone, medic)
    set_player_health(zone, medic, 0)
    move(zone, member, @ahead)
    Process.sleep(1_000)
    assert waiting?(zone), "it was used up by a cast its dead owner cannot make"

    set_player_health(zone, medic, 1_000)
    eventually(fn -> healed_by_field?(zone, member) end, 2_000, "the member was not healed")
    refute waiting?(zone)
  end

  test "the casts name the point: the client draws the 60 s circle at the field position", %{
    zone: zone
  } do
    medic = enter(zone, 4601, 4, @medic_at)
    flush_sent()
    press(zone, medic)

    [start] =
      for {:server_spell_start, bin} <- collect(300, 4601),
          s = Decode.start(bin),
          s.spell4_id == @rejuvenator,
          do: s

    assert_at(start.field_position, @ahead)
    refute start.primary_target_id == medic
  end

  test "a cast the server makes, not a press, keeps its place", %{zone: zone} do
    medic = enter(zone, 4601, 4, @medic_at)

    Instance.cast_spell(zone, medic, %{
      spell4_id: @rejuvenator,
      user_initiated: false,
      target_id: medic
    })

    [trap] =
      eventually(fn -> with [] <- traps(zone), do: nil end, 3_000, "no activator was placed")

    assert_at(trap.position, @medic_at)
  end

  describe "over the terrain" do
    setup context do
      dir =
        Path.join(System.tmp_dir!(), "rejuvenator_slope_#{System.unique_integer([:positive])}")

      previous = Application.get_env(:bezgelor_data, :terrain_dir)
      Application.put_env(:bezgelor_data, :terrain_dir, dir)
      write_terrain(dir, if(context[:flat], do: fn _z -> -50 end, else: &(-100 + div(&1, 2))))

      # The surfaces of buildings around the Medic, where the test names them.
      if floors = context[:floors],
        do: FloorsFixture.write(dir, @slope_map, {50.0, 100.0}, surfaces(floors))

      on_exit(fn ->
        if previous,
          do: Application.put_env(:bezgelor_data, :terrain_dir, previous),
          else: Application.delete_env(:bezgelor_data, :terrain_dir)

        File.rm_rf!(dir)
      end)

      {:ok, _} =
        InstanceSupervisor.start_instance(@slope_world, 1, %{id: @slope_world, name: "Slope"})

      on_exit(fn -> InstanceSupervisor.stop_instance(@slope_world, 1) end)
      {:ok, zone: {@slope_world, 1}}
    end

    # The ground is -100 + z / 2: at z 100 it is -50, and 15 m ahead (z 85) it is 7.5 m lower.
    test "the activator lies on the ground ahead, where a member who walks there sets it off", %{
      zone: zone
    } do
      medic = enter(zone, 4601, 4, {50.0, -50.0, 100.0})
      member = enter(zone, 4602, 1, {80.0, -50.0, 100.0})
      party([4601, 4602])

      assert_at(press(zone, medic).position, {50.0, -57.5, 85.0})

      move(zone, member, {50.0, -57.5, 85.0})

      eventually(
        fn -> healed_by_field?(zone, member) end,
        2_000,
        "the member on the ground did not set it off"
      )
    end

    test "a Medic on a floor above the ground keeps the floor's height", %{zone: zone} do
      medic = enter(zone, 4601, 4, {50.0, -45.0, 100.0})
      assert_at(press(zone, medic).position, {50.0, -45.0, 85.0})
    end

    @tag :flat
    test "a jump on flat ground leaves it on the ground, where a member sets it off", %{
      zone: zone
    } do
      jump_and_walk_in(zone, [-48.5, -46.0], {50.0, -50.0, 85.0})
    end

    test "a jump on a slope leaves it on the ground ahead, where a member sets it off", %{
      zone: zone
    } do
      jump_and_walk_in(zone, [-48.5, -46.0], {50.0, -57.5, 85.0})
    end

    test "so does the top of a jump, whose steps are small", %{zone: zone} do
      jump_and_walk_in(zone, [-49.2, -48.4, -47.8, -47.6], {50.0, -57.5, 85.0})
    end

    @tag floors: []
    test "so does the top of a double jump, where no floor is known under the Medic", %{
      zone: zone
    } do
      jump_and_walk_in(zone, [-49.2, -48.4, -47.6, -46.8, -46.0, -45.6], {50.0, -57.5, 85.0})
    end

    @tag floors: [-45.0]
    test "a jump on a known floor leaves it at the floor's height, where a member sets it off", %{
      zone: zone
    } do
      jump_and_walk_in(zone, [-43.0, -41.0], {50.0, -45.0, 85.0}, -45.0)
    end

    @tag floors: [-45.0, -40.0]
    test "a floor over the Medic's head is not the one it stands on", %{zone: zone} do
      medic = enter(zone, 4601, 4, {50.0, -45.0, 100.0})
      assert_at(press(zone, medic).position, {50.0, -45.0, 85.0})
    end

    @tag floors: []
    test "a Medic on a platform that moves keeps its height", %{zone: zone} do
      medic = enter(zone, 4601, 4, {50.0, -45.0, 100.0})
      Instance.player_platform(zone, medic, 77)
      assert_at(press(zone, medic).position, {50.0, -45.0, 85.0})
    end

    @tag floors: []
    test "a swimmer's stays at the swimmer's height, not on the bed, where a member who swims there sets it off",
         %{zone: zone} do
      swim_and_swim_in(zone, [-44.0])
    end

    test "so does a diver's, where the floors are not known", %{zone: zone} do
      swim_and_swim_in(zone, [-41.0, -44.0])
    end

    @tag floors: []
    test "a swimmer who faces the shore has it on the shore, not under it", %{zone: zone} do
      medic = enter(zone, 4601, 4, {50.0, -44.0, 100.0}, :math.pi())
      Instance.player_mode(zone, medic, @mode_swim)
      # (the ground at z 115 is -42.5)
      assert_at(press(zone, medic).position, {50.0, -42.5, 115.0})
    end

    @tag floors: []
    test "one who swims under the terrain, in a cave, has it at their height, not on the terrain above",
         %{zone: zone} do
      medic = enter(zone, 4601, 4, {50.0, -52.0, 100.0}, :math.pi())
      Instance.player_mode(zone, medic, @mode_swim)
      assert_at(press(zone, medic).position, {50.0, -52.0, 115.0})
    end

    @tag floors: []
    test "a Medic who has left the water has it on the ground again", %{zone: zone} do
      medic = enter(zone, 4601, 4, {50.0, -50.0, 100.0})
      Instance.player_mode(zone, medic, @mode_swim)
      Instance.player_mode(zone, medic, @mode_walk)
      assert_at(press(zone, medic).position, {50.0, -57.5, 85.0})
    end

    # The floors of the tests below are in the cell of z 96 to 128, over flat ground at -50.
    @tag :flat
    @tag floors: :ramp_down
    test "down a ramp it lies on the ramp, not at the Medic's height or on the roof over it", %{
      zone: zone
    } do
      press_and_walk_in(zone, {50.0, -38.0, 120.0}, {50.0, -45.5, 105.0})
    end

    @tag :flat
    @tag floors: :ramp_up
    test "up a ramp it lies on the ramp, not under it", %{zone: zone} do
      press_and_walk_in(zone, {50.0, -45.0, 120.0}, {50.0, -37.5, 105.0})
    end

    @tag :flat
    @tag floors: :ramp_from_ground
    test "up a ramp that starts on the ground it lies on the ramp, not on the ground under it", %{
      zone: zone
    } do
      press_and_walk_in(zone, {50.0, -50.0, 120.0}, {50.0, -42.5, 105.0})
    end

    @tag :flat
    @tag floors: :edge
    test "past the edge of a floor it lies on the ground below", %{zone: zone} do
      press_and_walk_in(zone, {50.0, -45.0, 120.0}, {50.0, -50.0, 105.0})
    end

    @tag :flat
    @tag floors: :gap
    test "past a gap in a floor it lies on the floor again", %{zone: zone} do
      press_and_walk_in(zone, {50.0, -45.0, 120.0}, {50.0, -45.0, 105.0})
    end

    @tag :flat
    @tag floors: [-44.0]
    test "under a bridge it lies on the ground, not on the bridge", %{zone: zone} do
      press_and_walk_in(zone, {50.0, -50.0, 120.0}, {50.0, -50.0, 105.0})
    end

    @tag :flat
    @tag floors: [-44.0]
    test "on a bridge it lies on the bridge, not on the ground", %{zone: zone} do
      press_and_walk_in(zone, {50.0, -44.0, 120.0}, {50.0, -44.0, 105.0})
    end
  end

  # The floors by square: half a metre down or up for each metre ahead of a Medic at z 120 who faces -z.
  defp surfaces(:ramp_down),
    do: fn _x, z -> [-38.0 - max(120 - z, 0) / 2 | if(z < 112, do: [-33.0], else: [])] end

  defp surfaces(:ramp_up), do: fn _x, z -> [-45.0 + max(120 - z, 0) / 2] end

  defp surfaces(:ramp_from_ground),
    do: fn _x, z -> if(z < 120, do: [-50.0 + (120 - z) / 2], else: []) end

  defp surfaces(:edge), do: fn _x, z -> if(z >= 112, do: [-45.0], else: []) end
  defp surfaces(:gap), do: fn _x, z -> if(z in 110..114, do: [], else: [-45.0]) end
  defp surfaces(heights), do: heights

  # The Medic presses the spell at `from`; a member then walks to `spot`, where the activator must lie.
  defp press_and_walk_in(zone, {_, y, _} = from, spot) do
    medic = enter(zone, 4601, 4, from)
    member = enter(zone, 4602, 1, {80.0, y, 120.0})
    party([4601, 4602])

    assert_at(press(zone, medic).position, spot)
    move(zone, member, spot)

    eventually(
      fn -> healed_by_field?(zone, member) end,
      2_000,
      "the member who walked in did not set it off"
    )
  end

  # The Medic swims through `heights`, 6 m over the bed at the last, and presses the spell; a member swims to it.
  defp swim_and_swim_in(zone, heights) do
    y = List.last(heights)
    medic = enter(zone, 4601, 4, {50.0, hd(heights), 100.0})
    member = enter(zone, 4602, 1, {80.0, y, 100.0})
    party([4601, 4602])

    for guid <- [medic, member], do: Instance.player_mode(zone, guid, @mode_swim)
    for y <- heights, do: move(zone, medic, {50.0, y, 100.0})
    assert_at(press(zone, medic).position, {50.0, y, 85.0})

    move(zone, member, {50.0, y, 85.0})

    eventually(
      fn -> healed_by_field?(zone, member) end,
      2_000,
      "the member who swam in did not set it off"
    )
  end

  # The Medic goes up from `floor` through `heights` and presses the spell at the last; a member then walks to `spot`.
  defp jump_and_walk_in(zone, heights, spot, floor \\ -50.0) do
    medic = enter(zone, 4601, 4, {50.0, floor, 100.0})
    member = enter(zone, 4602, 1, {80.0, floor, 100.0})
    party([4601, 4602])

    for y <- [floor | heights], do: move(zone, medic, {50.0, y, 100.0})
    assert_at(press(zone, medic).position, spot)

    move(zone, member, spot)

    eventually(
      fn -> healed_by_field?(zone, member) end,
      2_000,
      "the member who walked in did not set it off"
    )
  end

  # Grid (64, 64), x and z 0..512: the ground at `height.(z)` (the layout of BezgelorData.Terrain).
  defp write_terrain(dir, height) do
    File.mkdir_p!(dir)
    grid_at = 8 + 128 * 128 * 4
    cells_at = grid_at + 256 * 4

    grid_index =
      for i <- 0..(128 * 128 - 1),
          into: <<>>,
          do: <<if(i == 64 * 128 + 64, do: grid_at, else: 0)::little-32>>

    cell_index = for i <- 0..255, into: <<>>, do: <<cells_at + i * 17 * 17 * 2::little-32>>

    cells =
      for cz <- 0..15, _cx <- 0..15, vz <- 0..16, _vx <- 0..16, into: <<>> do
        <<(height.(cz * 32 + vz * 2) + 2048) * 8::little-16>>
      end

    File.write!(Path.join(dir, @slope_map <> ".bzt"), [
      "BZTR",
      <<1::little-32>>,
      grid_index,
      cell_index,
      cells
    ])
  end
end
