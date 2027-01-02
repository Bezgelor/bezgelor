defmodule BezgelorWorld.Spell.TranslocateTest do
  @moduledoc """
  The Explorer's Translocate Beacon (`BezgelorWorld.Zone.Translocate`): the first press saves the place, the second goes back
  to it, and the cooldown is the longer the farther it was. Before, both presses did nothing but start an hour's cooldown.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Store
  alias BezgelorWorld.Instances.Rules
  alias BezgelorWorld.Spell.Caster
  alias BezgelorWorld.Zone.{FallDamage, Translocate}

  @ability 58_701
  @unit 53_806
  @at {1000.0, 10.0, 1000.0}
  @other 7_702
  # [PMOUNT] Summon Spell - Ground Mount - Equivar
  @equivar 2_823

  defp state({world_id, instance_id}),
    do: Instance.via_tuple(world_id, instance_id) |> GenServer.whereis() |> :sys.get_state()

  # As the client casts it: with its cooldown, its prerequisites and the global cooldown.
  defp press(zone, guid) do
    Instance.cast_spell(zone, guid, %{
      spell4_id: @ability,
      target_id: guid,
      client_cast_id: 1,
      user_initiated: true
    })
  end

  # What the connection is told of the place, or where it is told to go.
  defp told(kind) do
    receive do
      {:connection_message, {^kind, message}} -> message
      {^kind, message} -> message
    after
      3_000 -> flunk("the connection was told no #{kind}")
    end
  end

  defp cooldown(zone, guid) do
    caster = state(zone).player_info[guid].caster
    Caster.remaining_cooldowns(caster, System.monotonic_time(:millisecond))[@ability]
  end

  defp units(zone), do: creatures_of(zone, @unit, @at, 5.0)

  defp move(zone, guid, position),
    do: :ok = Instance.update_entity(zone, guid, &%{&1 | position: position})

  test "the client's own times are the ones used" do
    times =
      for tier <- [69_723, 69_733, 69_735, 69_744, 69_745, 69_746],
          %{effectType: 73, dataBits02: 3} = row <- Store.get_spell4_effects(tier) do
        # (0: the bits name a Spell4Base)
        assert Map.get(row, :dataBits00, 0) == 0
        assert row.dataBits01 == Translocate.base()
        <<ms::float-32>> = <<Map.get(row, :dataBits03, 0)::unsigned-32>>
        round(ms)
      end

    distances = [50.0, 200.0, 400.0, 900.0, 5_000.0]
    assert times == [0 | Enum.map(distances, &Translocate.cooldown_ms/1)]
    assert Translocate.cooldown_ms(nil) == List.last(times)

    base = Translocate.base()
    assert {:ok, %{cooldown: 3_600_000, base_spell_id: ^base}} = Store.get(:spells, @ability)
    assert Store.get_spell4_casting(@ability)[:prerequisiteIdCasterCast] == 26_796

    assert Enum.sort(for %{base_spell_id: ^base, id: id} <- Store.list(:spells), do: id) ==
             Translocate.tiers()
  end

  test "the first press saves the place, the second goes back to it" do
    zone = start_zone()
    guid = enter(zone, connection(), position: @at)

    press(zone, guid)
    assert %{position: @at, world_id: world_id} = place = told(:translocate)
    assert world_id == elem(zone, 0)

    assert [%{spawn_def: %{only_for: ^guid}}] =
             eventually(fn -> with [] <- units(zone), do: nil end, 2_000)

    assert cooldown(zone, guid) == nil

    move(zone, guid, {1060.0, 10.0, 1000.0})
    # (the global cooldown of the first press)
    Process.sleep(1_600)
    press(zone, guid)

    # The connection still has its copy: it is told which place the way back uses up.
    assert %{
             position: @at,
             world_id: ^world_id,
             rotation: rotation,
             source: :spell,
             translocate: ^place
           } = told(:teleport_to)

    assert rotation == place.rotation
    assert units(zone) == []
    assert_in_delta cooldown(zone, guid), 30_000, 2_000
    refute Map.has_key?(state(zone).player_info[guid], :translocate)
    assert script_errors(zone) == []
  end

  test "a second tap within the global cooldown does not use the place up" do
    zone = start_zone()
    guid = enter(zone, connection(), position: @at)

    press(zone, guid)
    press(zone, guid)
    place = told(:translocate)
    # (longer than the global cooldown, at whose end a kept press would be cast)
    refute_receive {:connection_message, {:teleport_to, _}}, 2_500
    assert state(zone).player_info[guid].translocate == place
    assert cooldown(zone, guid) == nil
    assert [_] = units(zone)
  end

  test "a press on a mount says so and leaves the player in the saddle" do
    zone = start_zone()
    guid = enter(zone, connection(), position: @at, health: 1_000_000)
    Instance.cast_spell(zone, guid, %{spell4_id: @equivar})
    assert_receive {:connection_message, {:control_unit, mount, :mount}}, 8_000
    # (the global cooldown of the ride's own spell)
    Process.sleep(1_600)

    press(zone, guid)
    refute_receive {:connection_message, {:translocate, _}}, 1_000
    assert %{mount: %{guid: ^mount}} = info = state(zone).player_info[guid]
    refute Map.has_key?(info, :translocate)
    assert cooldown(zone, guid) == nil
  end

  test "the place goes along to another map, and the way back from there takes half an hour" do
    home = start_zone()
    there = start_zone()
    first = enter(home, connection(), position: @at)
    press(home, first)
    place = told(:translocate)
    Instance.remove_entity(home, first)
    assert eventually(fn -> units(home) == [] end, 2_000)

    conn = connection()
    guid = enter(there, conn, position: @at)
    # (not from a connection the player has left)
    Instance.translocate_place(there, guid, place)
    refute Map.has_key?(state(there).player_info[guid], :translocate)

    Instance.translocate_place(there, guid, place, conn)
    assert state(there).player_info[guid].translocate == place
    assert units(there) == []

    press(there, guid)
    assert %{position: @at, world_id: world_id, translocate: ^place} = told(:teleport_to)
    assert world_id == elem(home, 0)
    assert_in_delta cooldown(there, guid), 1_800_000, 2_000

    # Back on the map of the place without having used it: its unit stands there again.
    conn = connection()
    again = enter(home, conn, position: @at)
    Instance.translocate_place(home, again, place, conn)
    assert [_] = eventually(fn -> with [] <- units(home), do: nil end, 2_000)

    # Another character of the same connection has no place.
    conn = connection()
    other = enter(there, conn, id: @other, position: @at)
    Instance.translocate_place(there, other, place, conn)
    refute Map.has_key?(state(there).player_info[other], :translocate)
  end

  test "a refused return gives the place, its unit and the ability back" do
    zone = start_zone()
    conn = connection()
    guid = enter(zone, conn, position: @at)
    press(zone, guid)
    place = told(:translocate)
    assert eventually(fn -> units(zone) != [] end, 2_000)

    Process.sleep(1_600)
    press(zone, guid)
    assert %{translocate: ^place} = told(:teleport_to)
    assert eventually(fn -> cooldown(zone, guid) end, 2_000)
    assert units(zone) == []

    # What the connection does when the teleport is refused.
    Instance.translocate_place(zone, guid, place, conn)
    assert state(zone).player_info[guid].translocate == place
    assert [_] = eventually(fn -> with([] <- units(zone), do: nil) end, 2_000)
    assert cooldown(zone, guid) == nil
  end

  describe "where the ability cannot be used" do
    # A zone's state with one player, as far as `press/2` reads it.
    defp still(world_id, info \\ %{}) do
      player = Map.merge(%{connection: self(), character: %{id: 1}}, info)
      entity = %{position: @at, rotation: {0.0, 0.0, 0.0}}
      %{zone_id: world_id, player_info: %{5 => player}, entities: %{5 => entity}}
    end

    defp place(world_id),
      do: %{
        character_id: 1,
        world_id: world_id,
        zone_id: 0,
        position: @at,
        rotation: {0.0, 0.0, 0.0}
      }

    # Nothing is saved or used, the player is told, and the hour's cooldown is taken back.
    defp assert_refused(state) do
      assert {^state, [{:modify_cooldown_of, 5, 0, 38_113, 3, +0.0}]} =
               Translocate.press(state, 5)

      assert_received {:"$gen_cast", {:send_packet, _chat, _payload}}
      refute_received {:translocate, _}
      refute_received {:teleport_to, _}
    end

    # A world of each kind the client's prerequisite 26796 names.
    @barred [
      dungeon: 1336,
      raid: 1462,
      adventure: 1149,
      pvp: 797,
      pvp: 1535,
      warplot: 1610,
      warplot: 1940
    ]

    for {kind, world} <- @barred do
      test "neither press does anything in world #{world} (#{kind}), and the place is kept" do
        assert Rules.kind(unquote(world)) == unquote(kind)
        assert_refused(still(unquote(world)))
        assert_refused(still(unquote(world), %{translocate: place(426)}))
      end
    end

    test "nor on a mount, in a vehicle or on a taxi" do
      for riding <- [%{mount: %{}}, %{vehicle: %{}}, %{taxi: %{}}] do
        assert_refused(still(426, riding))
        assert_refused(still(426, Map.put(riding, :translocate, place(426))))
      end
    end

    # An expedition, a residence, a community.
    for world <- [3180, 1229, 3174] do
      test "in world #{world} no place is saved, but the way back works" do
        assert Rules.instanced?(unquote(world))
        assert_refused(still(unquote(world)))

        state = still(unquote(world), %{translocate: place(426)})

        assert {after_it, [{:modify_cooldown_of, 5, 0, 38_113, 3, ms}]} =
                 Translocate.press(state, 5)

        assert ms == 1_800_000.0
        refute Map.has_key?(after_it.player_info[5], :translocate)
        assert_received {:teleport_to, %{world_id: 426, translocate: %{character_id: 1}}}
      end
    end

    # (a lift knows its riders itself: only what the client says it stands on names it)
    test "on a lift on its way no place is saved; while it stands it is" do
      on = FallDamage.platform(still(426), 5, 70)
      assert_refused(Map.put(on, :lifts, %{70 => %{moving: %{to: :top}}}))

      stands = Map.put(on, :lifts, %{70 => %{moving: nil}})
      assert {%{player_info: %{5 => %{translocate: _}}}, _} = Translocate.press(stands, 5)
      assert_received {:translocate, %{world_id: 426, position: @at}}
    end

    test "on a platform that is moving no place is saved; standing still it is" do
      moving = still(426, %{on_platform: {70, {0.0, 0.0, 0.0}}})
      spline = struct(BezgelorCore.Spline)
      assert_refused(Map.put(moving, :platforms, %{70 => %{spline: spline}}))

      halted = Map.put(moving, :platforms, %{70 => %{spline: spline, halted: 1}})
      assert {%{player_info: %{5 => %{translocate: _}}}, _} = Translocate.press(halted, 5)
      assert_received {:translocate, %{world_id: 426, position: @at}}
    end
  end
end
