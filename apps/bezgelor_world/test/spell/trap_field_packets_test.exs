defmodule BezgelorWorld.Spell.TrapFieldPacketsTest do
  @moduledoc """
  What the client is told when a trap goes off: where the field it sets off lies, and that the circle round the trap is over.

  Rejuvenator's field (Spell4Base 24878) has one telegraph, 2827, on the cast's primary target with no flag that fixes it, so
  the client draws it, and the field's two visuals, on that unit and moves them with it. The unit was whoever set the
  activator off. It is the field's own invisible unit (Creature2 24524) where the activator was now. The circle round the
  activator (2826, 60 s) belongs to the cast that placed it, and stays on the client until that cast's ServerSpellFinish.

  The client turns the field, a square, with its unit too, so that unit faces, and the server's square lies, as the Medic
  faced when they placed the activator.
  """
  use BezgelorDb.DataCase
  import BezgelorWorld.CombatCase
  @moduletag :capture_log

  alias BezgelorCore.Telegraph
  alias BezgelorData.Store
  alias BezgelorWorld.Group.Manager, as: Groups
  alias BezgelorWorld.Spell.Auras
  alias BezgelorWorld.Spell.Traps, as: SpellTraps
  alias BezgelorWorld.Test.SpellPacketDecode, as: Decode
  alias BezgelorWorld.Zone.{Instance, Traps}

  # Rejuvenator's ranks with the field each sets off.
  @ranks %{
    40_653 => 40_664,
    60_368 => 60_378,
    60_369 => 60_379,
    60_370 => 60_380,
    60_371 => 60_381,
    60_372 => 60_382,
    60_373 => 60_383,
    60_375 => 60_384,
    60_376 => 60_385
  }
  @rejuvenator 40_653
  @field 40_664
  @field_unit 24_524
  # What the field casts on who stands in it every 0.5 s: a heal over time of 3 s.
  @field_heal 77_058
  @mirage 33_366
  @tether_mine_t4 59_915
  @tether 59_927
  @tether_snare 70_814

  @medic_at {1000.0, 10.0, 1000.0}
  # 15 m ahead of a Medic of yaw 0, where the activator lies.
  @activator_at {1000.0, 10.0, 985.0}
  @aside {1020.0, 10.0, 990.0}

  setup do
    {zone, world_id} = start_zone()
    Groups.sync()
    {:ok, zone: zone, world_id: world_id}
  end

  defp medic(zone), do: enter_player(zone, 4701, class: 4, level: 50, position: @medic_at)

  defp member(zone) do
    guid = enter_player(zone, 4702, class: 1, level: 50, position: @aside)
    {:ok, group} = Groups.form_group([4701, 4702], 4701)

    on_exit(fn ->
      for id <- [4702, 4701], do: Groups.leave_group(id, group)
      Groups.sync()
    end)

    guid
  end

  defp traps(zone), do: zone |> zone_state() |> Traps.traps() |> Map.values()

  # Places `spell4_id`'s trap; the trap, and the id of the cast that placed it.
  defp place(zone, caster, spell4_id, request \\ %{}) do
    before = traps(zone)

    Instance.cast_spell(
      zone,
      caster,
      Map.merge(%{spell4_id: spell4_id, client_cast_id: 5, target_id: caster}, request)
    )

    [trap | _] =
      eventually(
        fn -> with [] <- traps(zone) -- before, do: nil end,
        3_000,
        "no trap was placed"
      )

    {trap, trap.cast_id}
  end

  # What the Medic's client is sent until `done?` says it is all there, at the latest for 8 s (a busy machine).
  defp sent_until(done?, packets \\ [], left \\ 80) do
    packets = packets ++ collect(100, 4701)

    if left == 0 or done?.(packets),
      do: packets ++ collect(200, 4701),
      else: sent_until(done?, packets, left - 1)
  end

  defp starts(packets, spell4_id) do
    for {:server_spell_start, bin} <- packets,
        s = Decode.start(bin),
        s.spell4_id == spell4_id,
        do: s
  end

  defp finished?(packets, cast_id),
    do: Enum.any?(packets, &match?({:server_spell_finish, <<^cast_id::little-32>>}, &1))

  defp destroyed?(packets, guid),
    do: Enum.any?(packets, &match?({:server_entity_destroy, <<^guid::little-32, _::binary>>}, &1))

  defp created(packets),
    do: for({:server_entity_create, bin} <- packets, do: Decode.entity_create(bin))

  defp index(packets, fun), do: Enum.find_index(packets, fun)

  # The client draws the rows of `spell4_id` that lie on the primary target at `at`, on a unit that stays there.
  defp assert_fixed_at(packets, spell4_id, creature_id, at, players) do
    assert [start] = starts(packets, spell4_id)
    unit = start.primary_target_id

    refute unit in players,
           "Spell4 #{spell4_id}: the field's telegraph is on a player and goes with them"

    assert %{creature_id: ^creature_id} = Enum.find(created(packets), &(&1.guid == unit)),
           "Spell4 #{spell4_id}: the field's telegraph is on a unit that is not its field unit"

    assert index(packets, fn
             {:server_entity_create, bin} -> Decode.entity_create(bin).guid == unit
             _ -> false
           end) <
             index(packets, fn
               {:server_spell_start, bin} ->
                 Decode.start(bin).server_unique_id == start.server_unique_id

               _ ->
                 false
             end),
           "the client is told of the field before it knows the unit the field is on"

    assert start.field_position == at

    assert [at] ==
             for(p <- start.initial_positions, Bitwise.band(p.flags, 0x2) != 0, do: p.position)

    start
  end

  test "the data: which of the spells that traps cast lie on the ground" do
    cast =
      for id <- 1..90_000,
          e <- Store.get_spell4_effects(id),
          Map.get(e, :effectType) == SpellTraps.type(),
          uniq: true,
          do: e.dataBits01

    fields = Enum.filter(cast, &SpellTraps.lays_field?/1)
    assert Enum.sort(fields) == Enum.sort([@tether_snare | Map.values(@ranks)])

    for {_, id} <- @ranks do
      assert [%{targetTypeFlags: 2, telegraphTimeEndMs: 8_000} = row] =
               Store.get_spell4_telegraphs(id)

      assert Bitwise.band(row.telegraphDamageFlags, 0x5000) == 0
    end
  end

  describe "Rejuvenator" do
    for {rank, field} <- @ranks do
      test "Spell4 #{rank}: the field lies where the activator was, not on who set it off, and the activator's circle ends",
           %{zone: zone} do
        medic = medic(zone)
        member = member(zone)
        {trap, placing} = place(zone, medic, unquote(rank))
        Process.sleep(300)
        flush_sent()
        assert traps(zone) != [], "it went off with nobody in it"

        move(zone, member, @activator_at)
        packets = sent_until(&(starts(&1, unquote(field)) != [] and finished?(&1, placing)))
        assert_fixed_at(packets, unquote(field), @field_unit, @activator_at, [medic, member])

        assert finished?(packets, placing),
               "the activator's circle stays on the ground after it went off"

        assert destroyed?(packets, trap.guid)
      end
    end

    test "the field stays put while who set it off runs away, and its own cast and unit go after its 8 s",
         %{zone: zone} do
      medic = medic(zone)
      member = member(zone)
      place(zone, medic, @rejuvenator)
      flush_sent()
      move(zone, member, @activator_at)
      first = sent_until(&(starts(&1, @field) != []))
      start = assert_fixed_at(first, @field, @field_unit, @activator_at, [medic, member])

      refute finished?(first, start.server_unique_id)
      move(zone, member, {1060.0, 10.0, 985.0})
      later = collect(5_000, 4701)

      refute finished?(later, start.server_unique_id), "the field was over before its time"
      assert creature(zone, start.primary_target_id).entity.position == @activator_at

      last = sent_until(&finished?(&1, start.server_unique_id))

      assert finished?(last, start.server_unique_id), "the field's circle stays after its 8 s"
      assert destroyed?(last, start.primary_target_id)
    end

    test "a Medic who walks in is not what the field lies on", %{zone: zone} do
      medic = medic(zone)
      {_trap, placing} = place(zone, medic, @rejuvenator)
      flush_sent()
      move(zone, medic, @activator_at)
      packets = sent_until(&finished?(&1, placing))
      assert_fixed_at(packets, @field, @field_unit, @activator_at, [medic])
      assert finished?(packets, placing)
    end

    test "of two activators only the one that went off loses its circle, and the Medic can still use the other",
         %{zone: zone} do
      medic = medic(zone)
      {_, first} = place(zone, medic, @rejuvenator)
      change(zone, &put_in(&1.player_info[medic].caster.cooldowns, %{}))
      other = {1040.0, 10.0, 1000.0}
      move(zone, medic, other)
      {_, second} = place(zone, medic, @rejuvenator)
      flush_sent()

      move(zone, medic, {1040.0, 10.0, 985.0})
      packets = sent_until(&finished?(&1, second))
      assert finished?(packets, second)
      refute finished?(packets, first)

      move(zone, medic, @activator_at)
      packets = sent_until(&finished?(&1, first))
      assert [_] = starts(packets, @field), "the other activator no longer goes off for its Medic"
      assert finished?(packets, first)
    end

    test "one that nobody touches lies there for its 60 s, then goes with its circle and lays no field",
         %{zone: zone} do
      medic = medic(zone)
      {trap, placing} = place(zone, medic, @rejuvenator)
      assert_in_delta trap.expires_at - System.monotonic_time(:millisecond), 60_000, 1_500
      flush_sent()
      refute finished?(collect(1_000, 4701), placing)

      # Its time is up.
      change(zone, &put_in(&1.traps[trap.guid].expires_at, System.monotonic_time(:millisecond)))
      packets = sent_until(&finished?(&1, placing))
      assert destroyed?(packets, trap.guid)
      assert finished?(packets, placing)
      assert starts(packets, @field) == []
    end
  end

  # The field is a square, so its turn shows: a point well inside a corner of the square as it lies, outside the same square
  # turned by 45 degrees, and one straight out from the middle of a side, the other way round.
  describe "Rejuvenator's square is turned as the Medic faced when they placed the activator" do
    @eighth :math.pi() / 4

    # Half the side of the square that heals (12 m whole, or 12 m to each side as NexusForever reads the row), so that
    # these tests are about its turn alone.
    defp half_side do
      [row] = Store.get_spell4_telegraphs(@field)

      if Telegraph.inside?(Telegraph.new(row, {0.0, 0.0, 0.0}, 0.0), {9.0, 0.0, 0.0}, 0.0),
        do: 12.0,
        else: 6.0
    end

    # `along` and `across` (in half sides) from the activator, in the frame of a facing of `yaw`.
    defp spot({x, y, z}, yaw, along, across) do
      {a, c} = {along * half_side(), across * half_side()}
      {sin, cos} = {:math.sin(yaw), :math.cos(yaw)}
      {x - a * sin + c * cos, y, z - a * cos - c * sin}
    end

    defp healed?(zone, guid),
      do: @field_heal in Auras.spell_ids(Map.get(zone_state(zone).player_info[guid], :auras, %{}))

    for {who, trigger} <- [
          {"a party member who faces elsewhere", :member},
          {"the Medic, turned since", :medic}
        ],
        yaw <- [0.0, 0.5] do
      test "set off by #{who}, placed at yaw #{yaw}", %{zone: zone} do
        yaw = unquote(yaw)
        medic = medic(zone)
        member = member(zone)
        move(zone, medic, @medic_at, yaw)
        {trap, _} = place(zone, medic, @rejuvenator)
        assert_in_delta trap.yaw, yaw, 0.001

        # Two allies: one in a corner of the square, one beside it.
        corner =
          enter_player(zone, 4703,
            class: 1,
            level: 50,
            position: spot(trap.position, yaw, 0.93, 0.93)
          )

        beside =
          enter_player(zone, 4704,
            class: 1,
            level: 50,
            position: spot(trap.position, yaw, 1.2, 0.0)
          )

        flush_sent()

        # The Medic turns by 45 degrees, and whoever sets it off faces yet another way.
        move(zone, medic, @medic_at, yaw + @eighth)

        {walker, facing} =
          if unquote(trigger) == :medic, do: {medic, yaw + @eighth}, else: {member, yaw + 0.3}

        move(zone, walker, trap.position, facing)

        packets = sent_until(&(starts(&1, @field) != []))
        assert [start] = starts(packets, @field)

        # What the client turns the square by: the yaw of the unit it lies on.
        {drawn, _, _} = creature(zone, start.primary_target_id).entity.rotation

        assert_in_delta drawn,
                        yaw,
                        0.001,
                        "the square is drawn turned by #{drawn}, not as the Medic faced (#{yaw})"

        assert_in_delta start.yaw, yaw, 0.001

        assert [at] =
                 for(
                   p <- start.initial_positions,
                   p.unit_id == start.primary_target_id,
                   do: p.yaw
                 )

        assert_in_delta at, yaw, 0.001

        # What it heals is the square it draws.
        eventually(fn -> healed?(zone, walker) end, 2_000, "whoever set it off is not healed")
        Process.sleep(600)
        assert healed?(zone, corner), "nobody is healed in a corner of the drawn square"
        refute healed?(zone, beside), "somebody is healed beside the drawn square"
      end
    end

    test "it stays turned so while the Medic turns on", %{zone: zone} do
      medic = medic(zone)
      member = member(zone)
      {trap, _} = place(zone, medic, @rejuvenator)
      move(zone, member, trap.position)
      [start] = starts(sent_until(&(starts(&1, @field) != [])), @field)

      for n <- 1..4 do
        move(zone, medic, @medic_at, n * @eighth)
        Process.sleep(300)
        {drawn, _, _} = creature(zone, start.primary_target_id).entity.rotation
        assert_in_delta drawn, 0.0, 0.001, "the drawn square turned by #{drawn} with the Medic"
      end
    end
  end

  defp change({world_id, instance}, fun),
    do: :sys.replace_state(Instance.via_tuple(world_id, instance), fun)

  test "Mirage's circle goes as it heals", %{zone: zone} do
    esper = enter_player(zone, 4701, class: 3, level: 50, position: @medic_at)
    {_, placing} = place(zone, esper, @mirage, %{target_id: 0, ground_position: @activator_at})
    flush_sent()
    refute finished?(collect(700, 4701), placing)
    set_player_health(zone, esper, 1_000)
    move(zone, esper, @activator_at)
    assert finished?(sent_until(&finished?(&1, placing)), placing)
  end

  test "a tier 4 Tether Mine snares where the mine lay, and still tethers the foe itself", %{
    zone: zone,
    world_id: world_id
  } do
    stalker = enter_player(zone, 4701, class: 5, level: 50, position: @medic_at)
    foe = spawn_creature(world_id, @activator_at, level: 50, health: 100_000)
    move(zone, stalker, @medic_at)
    flush_sent()
    place(zone, stalker, @tether_mine_t4, %{target_id: 0, ground_position: @activator_at})
    packets = sent_until(&(starts(&1, @tether_snare) != [] and starts(&1, @tether) != []))
    assert_fixed_at(packets, @tether_snare, 16_623, @activator_at, [stalker, foe])
    assert [%{primary_target_id: ^foe}] = starts(packets, @tether)
  end
end
