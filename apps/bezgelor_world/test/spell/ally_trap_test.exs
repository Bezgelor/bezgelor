defmodule BezgelorWorld.Spell.AllyTrapTest do
  @moduledoc """
  SummonTrap units whose spell is for allies: the Esper's Mirage and Rupture orb, the Medic's
  Rejuvenator. An eligible ally sets them off (`BezgelorWorld.Zone.Traps`), a foe never does, and a
  trap for foes (the Stalker's Tether Mine) still waits for a foe.
  """
  use BezgelorDb.DataCase
  import BezgelorWorld.CombatCase
  @moduletag :capture_log

  alias BezgelorCore.EntityId
  alias BezgelorData.Store
  alias BezgelorWorld.Group.Manager, as: Groups
  alias BezgelorWorld.Spell.{AoeTargets, Prerequisite}
  alias BezgelorWorld.Spell.Traps, as: SpellTraps
  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.{Creatures, Instance, Traps}

  # Mirage tiers 0, 4 and 8 and the heals of tiers 4 and 8.
  @mirage 33_366
  @mirage_t4 55_060
  @mirage_t8 55_064
  @mirage_t8_heal 84_404

  # Rejuvenator tiers 0, 4 and 8, the fields of tiers 0 and 8, the heal and tier 4's riders.
  @rejuvenator 40_653
  @rejuvenator_t4 60_371
  @rejuvenator_t8 60_376
  @field 40_664
  @field_t8 60_385
  @field_heal 77_058
  @interrupt_armor 76_767
  @once_per_8s 41_903
  @field_heal_t8 77_067
  @closing_heal_row 200_123

  # Field Probes tier 8 (Spell4 tier 9), its field for allies, what that field's ticks put on them (a heal
  # over time among it) and what its field for foes puts on those.
  @field_probes_t8 60_453
  @field_probes_field 60_461
  @field_probes_buff 77_076
  @field_probes_debuff 77_093

  @rupture_orb 41_776
  @tether_mine 38_860

  # The Explorer's Safe Fall, rank 1.
  @safe_fall 57_781

  # The probe of the Medic's AMP Health Probes, whose only condition is Health below 100% (13867), and a
  # test spell's trap for allies with no condition at all.
  @health_probe 60_886
  @unconditional 37_079

  # "Healing - Heal Over Time + Bloom - Tier 1" and its closing Heal row.
  @bloom_potion 35_001
  @bloom_row 69_958

  # The owner is out of the trap's reach; members and strangers stand within it.
  @owner_at {1000.0, 10.0, 1000.0}
  @trap_at {1010.0, 10.0, 1000.0}
  @beside_trap {1011.0, 10.0, 1000.0}
  @by_trap {1010.0, 10.0, 1002.0}
  @far {1060.0, 10.0, 1000.0}

  # Where Rejuvenator's activator lies for a Medic at @owner_at who faces -z, and beside it.
  @activator_at {1000.0, 10.0, 985.0}
  @by_activator {1002.0, 10.0, 985.0}

  # More than regeneration restores while a test waits, less than any of the heals.
  @heal_floor 800
  @injured 1_000

  setup do
    {zone, world_id} = start_zone()
    Groups.sync()
    {:ok, zone: zone, world_id: world_id}
  end

  defp enter(zone, id, class, position),
    do: enter_player(zone, id, class: class, level: 50, position: position)

  defp party(ids) do
    {:ok, group} = Groups.form_group(ids, hd(ids))

    on_exit(fn ->
      for id <- Enum.reverse(ids), do: Groups.leave_group(id, group)
      Groups.sync()
    end)
  end

  defp place(zone, owner, spell4_id, position) do
    Instance.cast_spell(zone, owner, %{
      spell4_id: spell4_id,
      client_cast_id: 5,
      target_id: 0,
      ground_position: position
    })

    eventually(fn -> traps(zone) != [] end, 3_000, "no trap was placed")
  end

  # A trap put where its owner stands (the Rupture orb, the Health Probe).
  defp drop(zone, owner, spell4_id), do: cast(zone, owner, {:spell4, spell4_id}, owner, 5)

  # Rejuvenator's activator lies 15 m ahead of the Medic (`RejuvenatorActivatorTest`): placed, then `walkers`
  # ({guid, position}) go to it.
  defp deploy(zone, medic, spell4_id, walkers) do
    drop(zone, medic, spell4_id)
    eventually(fn -> waiting?(zone) end, 3_000, "no activator waits")
    for {guid, position} <- walkers, do: move(zone, guid, position)
  end

  defp traps(zone), do: zone |> zone_state() |> Traps.traps() |> Map.values()
  defp waiting?(zone), do: match?([_], Enum.reject(traps(zone), &Map.get(&1, :spent, false)))
  defp health(zone, guid), do: player(zone, guid).health
  defp healed?(zone, guid), do: health(zone, guid) > @injured + @heal_floor

  defp auras(zone, guid) do
    info = zone_state(zone).player_info[guid]
    for {_, aura} <- Map.get(info, :auras, %{}), uniq: true, do: aura.spell4_id
  end

  # The heals that landed for `row` on `target` as `viewer` was told: ServerSpellEffectResultAnnounce
  # is the cast id (32 bits), the Spell4Effects id (19) and the target (32).
  defp announced(packets, row, target) do
    Enum.count(packets, fn
      {:server_spell_effect_result_announce, data} ->
        <<bits::little-unsigned-size(byte_size(data))-unit(8)>> = data

        Bitwise.band(Bitwise.bsr(bits, 32), 0x7FFFF) == row and
          Bitwise.band(Bitwise.bsr(bits, 51), 0xFFFFFFFF) == target

      _ ->
        false
    end)
  end

  defp sent(viewer, acc \\ []) do
    receive do
      {:sent, ^viewer, opcode, data} -> sent(viewer, [{opcode, data} | acc])
    after
      0 -> Enum.reverse(acc)
    end
  end

  describe "the data" do
    test "whom a trap waits for is its spell's target mechanic" do
      for {spell4_id, for} <- [
            {@mirage, :allies},
            {@rejuvenator, :allies},
            {@rupture_orb, :allies},
            {@tether_mine, :foes}
          ] do
        row =
          Enum.find(
            Store.get_spell4_effects(spell4_id),
            &(Map.get(&1, :effectType) == SpellTraps.type())
          )

        trap = SpellTraps.trap(row, %{position: @trap_at}, %{guid: 1}, %{id: spell4_id})
        assert {spell4_id, trap.for} == {spell4_id, for}
      end
    end

    test "an area whose heal is named only by its tick takes allies, as its target mechanic says" do
      # Rejuvenator's and Field Probes' fields, a Dawngrazer heal aura, a creature's area heal, Radiant
      # Sanctum's and the warbot's Shield Resonator.
      for id <- [@field, @field_t8, @field_probes_field, 7_441, 57_412, 60_923, 61_234] do
        {:ok, spell4} = Store.get(:spells, id)
        assert {id, AoeTargets.mechanic_disposition(spell4)} == {id, :allies}
        assert {id, AoeTargets.disposition(spell4)} == {id, :allies}
      end
    end

    test "Prerequisite type 106 is the party of the other unit" do
      party([4401, 4402])
      unit = fn id -> %{guid: EntityId.player(id), type: :player} end

      # 14680 is the condition alone ("Your target is not in your party").
      assert Prerequisite.met?(14_680, unit.(4402), unit.(4401))
      refute Prerequisite.met?(14_680, unit.(4403), unit.(4401))
      refute Prerequisite.met?(14_680, unit.(4404), unit.(4403))
      refute Prerequisite.met?(14_680, unit.(4402))

      refute Prerequisite.met?(
               14_680,
               %{guid: EntityId.build(:creature, 4401), type: :creature},
               unit.(4401)
             )
    end
  end

  describe "Mirage" do
    test "an injured foe in its reach leaves it", %{zone: zone, world_id: world_id} do
      esper = enter(zone, 4401, 3, @owner_at)
      foe = spawn_creature(world_id, @beside_trap, level: 50, health: 100_000)

      Instance.update_creature(zone, foe, fn c -> put_in(c.entity.health, 50_000) end)

      place(zone, esper, @mirage, @trap_at)
      Process.sleep(700)
      assert waiting?(zone)
      assert creature(zone, foe).entity.health == 50_000
    end

    test "waits for an injured party member; a healthy member and an injured stranger leave it",
         %{zone: zone} do
      esper = enter(zone, 4401, 3, @owner_at)
      member = enter(zone, 4402, 1, @beside_trap)
      stranger = enter(zone, 4403, 1, @by_trap)
      party([4401, 4402])
      set_player_health(zone, stranger, @injured)

      place(zone, esper, @mirage, @trap_at)
      Process.sleep(1_000)
      assert waiting?(zone)
      refute healed?(zone, stranger)

      set_player_health(zone, member, @injured)

      eventually(
        fn -> healed?(zone, member) end,
        2_000,
        "the injured party member was not healed"
      )

      refute waiting?(zone)

      # Used up: a second injury is not healed, and tier 0 healed only the one who set it off.
      set_player_health(zone, member, @injured)
      Process.sleep(1_000)
      refute healed?(zone, member)
      refute healed?(zone, stranger)
    end

    test "an Esper in no party uses their own when injured, and not while healthy", %{zone: zone} do
      esper = enter(zone, 4401, 3, @owner_at)
      assert Groups.group_id(4401) == nil

      place(zone, esper, @mirage, @trap_at)
      move(zone, esper, @beside_trap)
      Process.sleep(1_000)
      assert waiting?(zone), "a healthy Esper used their Mirage up"

      set_player_health(zone, esper, @injured)
      eventually(fn -> healed?(zone, esper) end, 2_000, "the Mirage did not heal its lone Esper")
      refute waiting?(zone)
    end

    test "tier 4 heals the allies round it too", %{zone: zone} do
      esper = enter(zone, 4401, 3, @owner_at)
      member = enter(zone, 4402, 1, @beside_trap)
      stranger = enter(zone, 4403, 1, @by_trap)
      party([4401, 4402])

      # Injured only once it is placed: it goes off at once, and is gone. The stranger does not set it off.
      place(zone, esper, @mirage_t4, @trap_at)
      for guid <- [stranger, member], do: set_player_health(zone, guid, @injured)

      eventually(
        fn -> healed?(zone, member) and healed?(zone, stranger) end,
        2_000,
        "tier 4 healed one unit"
      )
    end

    test "tier 8 leaves a heal over time", %{zone: zone} do
      esper = enter(zone, 4401, 3, @owner_at)
      member = enter(zone, 4402, 1, @beside_trap)
      party([4401, 4402])

      place(zone, esper, @mirage_t8, @trap_at)
      set_player_health(zone, member, @injured)
      eventually(fn -> healed?(zone, member) end, 2_000, "tier 8 did not heal")
      eventually(fn -> @mirage_t8_heal in auras(zone, member) end, 2_000, "no heal over time")
    end
  end

  describe "Rejuvenator" do
    test "its field heals allies in it, the Medic included, and nobody outside", %{zone: zone} do
      medic = enter(zone, 4401, 4, @owner_at)
      member = enter(zone, 4402, 1, {1002.0, 10.0, 1000.0})
      outside = enter(zone, 4403, 1, @far)
      party([4401, 4402])
      for guid <- [medic, member, outside], do: set_player_health(zone, guid, @injured)

      deploy(zone, medic, @rejuvenator, [{medic, @activator_at}, {member, @by_activator}])

      eventually(
        fn -> @field_heal in auras(zone, medic) and @field_heal in auras(zone, member) end,
        2_000,
        "the field did not heal"
      )

      refute waiting?(zone)
      Process.sleep(3_000)
      refute @field_heal in auras(zone, outside)

      for guid <- [medic, member],
          do: assert(health(zone, guid) > health(zone, outside) + @heal_floor)
    end

    test "a Medic in no party sets off their own and is healed", %{zone: zone} do
      medic = enter(zone, 4401, 4, @owner_at)
      assert Groups.group_id(4401) == nil
      set_player_health(zone, medic, @injured)

      deploy(zone, medic, @rejuvenator, [{medic, @activator_at}])

      eventually(
        fn -> @field_heal in auras(zone, medic) end,
        2_000,
        "the field did not heal its lone Medic"
      )

      refute waiting?(zone)
      eventually(fn -> healed?(zone, medic) end, 4_000, "the lone Medic was not healed")
    end

    test "tier 4 gives its Interrupt Armor once in 8 s", %{zone: zone} do
      medic = enter(zone, 4401, 4, @owner_at)
      member = enter(zone, 4402, 1, {1002.0, 10.0, 1000.0})
      party([4401, 4402])

      deploy(zone, medic, @rejuvenator_t4, [{member, @by_activator}])
      eventually(fn -> @interrupt_armor in auras(zone, member) end, 2_000, "no Interrupt Armor")

      eventually(
        fn -> @interrupt_armor not in auras(zone, member) end,
        4_000,
        "it outlasted its 3 s"
      )

      # The field still stands and the member is still in it.
      Process.sleep(1_500)
      assert @once_per_8s in auras(zone, member)
      refute @interrupt_armor in auras(zone, member)
    end

    test "tier 8's closing heal lands once, when the last heal over time runs out", %{zone: zone} do
      medic = enter(zone, 4401, 4, @owner_at)
      member = enter(zone, 4402, 1, {1002.0, 10.0, 1000.0})
      party([4401, 4402])
      for guid <- [medic, member], do: set_player_health(zone, guid, 100)
      flush_sent()

      deploy(zone, medic, @rejuvenator_t8, [{medic, @activator_at}, {member, @by_activator}])

      # The field stands 8 s and casts its heal every 500 ms; the last one runs 3 s more.
      Process.sleep(8_000)
      during = sent(4401)
      Process.sleep(5_000)
      after_field = sent(4401)

      for guid <- [medic, member] do
        assert announced(during, @closing_heal_row, guid) == 0
        assert announced(after_field, @closing_heal_row, guid) == 1
      end
    end

    for {phase, duration} <- [active: 5_000, expired: 0] do
      @duration duration
      test "only the second Medic closes a shared heal when its aura is #{phase}",
           %{zone: {world, instance} = zone} do
        first = enter(zone, 4401, 4, @owner_at)
        second = enter(zone, 4402, 4, @beside_trap)
        member = enter(zone, 4403, 1, @trap_at)
        party([4401, 4402, 4403])
        set_player_health(zone, member, 100)
        flush_sent()

        [_, latest] =
          for medic <- [first, second] do
            cast(zone, medic, {:spell4, @field_heal_t8}, member)

            eventually(fn ->
              auras = Map.get(zone_state(zone).player_info[member], :auras, %{})

              case Enum.filter(Map.values(auras), &(&1.spell4_id == @field_heal_t8)) do
                [%{caster_guid: ^medic} = aura] -> aura
                _ -> false
              end
            end)
          end

        # Put the expiry sweep on either side of the two impacts, as in a busy zone.
        :sys.replace_state(Instance.via_tuple(world, instance), fn state ->
          expiry = latest.applied_at + @duration
          put_in(state.player_info[member].auras[latest.effect_unique_id].expires_at, expiry)
        end)

        closing =
          for {:server_spell_effect_result_announce, data} <- collect(4_000, 4403),
              result = SpellPacketDecode.effect_result_announce(data),
              result.spell4_effect_id == @closing_heal_row and result.target_id == member,
              do: result.server_unique_id

        assert closing == [latest.cast_id]
      end
    end

    test "tier 8's closing heal lands once in a zone that stalled until every heal over time ran out",
         %{zone: {world_id, instance} = zone} do
      medic = enter(zone, 4401, 4, @owner_at)
      set_player_health(zone, medic, 100)
      flush_sent()

      deploy(zone, medic, @rejuvenator_t8, [{medic, @activator_at}])
      eventually(fn -> @field_heal_t8 in auras(zone, medic) end, 2_000, "the field did not heal")

      # The field stands 8 s. The closing heals of its last casts, up to 3 s old, then all come due while
      # the zone stands still, and find no heal over time left when it goes on.
      Process.sleep(8_000)
      pid = GenServer.whereis(Instance.via_tuple(world_id, instance))
      :ok = :sys.suspend(pid)
      Process.sleep(4_000)
      :ok = :sys.resume(pid)
      Process.sleep(500)

      assert announced(sent(4401), @closing_heal_row, medic) == 1
    end

    test "tier 8's closing heal lands though its own heal over time ends a moment after it is due",
         %{zone: {world_id, instance} = zone} do
      medic = enter(zone, 4401, 4, @owner_at)
      set_player_health(zone, medic, 100)
      flush_sent()

      # One cast. Its closing heal is timed as the cast goes off, its heal over time from when the zone puts
      # it on: in a busy zone that is later, here by 400 ms.
      drop(zone, medic, @field_heal_t8)
      eventually(fn -> @field_heal_t8 in auras(zone, medic) end, 1_000, "no heal over time")

      :sys.replace_state(GenServer.whereis(Instance.via_tuple(world_id, instance)), fn state ->
        update_in(state.player_info[medic].auras, fn auras ->
          Map.new(auras, fn
            {id, %{spell4_id: @field_heal_t8} = aura} ->
              {id, %{aura | expires_at: aura.expires_at + 400}}

            other ->
              other
          end)
        end)
      end)

      Process.sleep(4_000)

      assert announced(sent(4401), @closing_heal_row, medic) == 1,
             "the cast's own heal over time was taken for a renewal"
    end
  end

  # Its row for the others (193067, 193068 and 193066 of the three ranks) persists by Prerequisite 33469: out of
  # combat, and in the Explorer's party (type 106).
  test "an Explorer's Safe Fall stays on a party member until they part, and not on a stranger",
       %{
         zone: zone
       } do
    explorer = enter(zone, 4401, 1, @owner_at)
    member = enter(zone, 4402, 1, {1001.0, 10.0, 1000.0})
    stranger = enter(zone, 4403, 1, {1000.0, 10.0, 1001.0})
    party([4401, 4402])

    drop(zone, explorer, @safe_fall)
    eventually(fn -> @safe_fall in auras(zone, member) end, 1_000, "no Safe Fall on the member")

    # Persistence is checked every 250 ms.
    Process.sleep(1_000)
    assert @safe_fall in auras(zone, explorer)
    assert @safe_fall in auras(zone, member), "Safe Fall left the party member"
    refute @safe_fall in auras(zone, stranger)

    Groups.leave_group(4402, Groups.group_id(4402))
    Groups.sync()

    eventually(
      fn -> @safe_fall not in auras(zone, member) end,
      2_000,
      "Safe Fall stayed on one who left the party"
    )

    assert @safe_fall in auras(zone, explorer)
  end

  test "Field Probes at tier 8 heals the allies in its field and leaves the foes", %{
    zone: zone,
    world_id: world_id
  } do
    # Its field is a square of 14 m in front of the Medic, who faces -z.
    medic = enter(zone, 4401, 4, @owner_at)
    at = {1000.0, 10.0, 994.0}
    member = enter_player(zone, 4402, class: 1, level: 50, health: 1_000_000, position: at)
    foe = spawn_creature(world_id, {1002.0, 10.0, 993.0}, level: 50, health: 10_000_000)

    on_foe? = fn spell4_id ->
      auras = Creatures.auras(zone_state(zone).zone_creatures, foe)
      Enum.any?(auras, fn {_, aura} -> aura.spell4_id == spell4_id end)
    end

    drop(zone, medic, @field_probes_t8)

    # The ability's other field, for foes, shows that the foe stands in the square too.
    eventually(fn -> on_foe?.(@field_probes_debuff) end, 3_000, "the foe is not in the field")

    eventually(
      fn -> @field_probes_buff in auras(zone, member) end,
      2_000,
      "the field's heal did not reach the ally"
    )

    refute on_foe?.(@field_probes_buff), "the field's heal went to the foe"
  end

  test "the Rupture orb heals its injured Esper and is gone; another injured ally leaves it", %{
    zone: zone
  } do
    esper = enter(zone, 4401, 3, @owner_at)
    member = enter(zone, 4402, 1, {1000.0, 10.0, 1001.0})
    party([4401, 4402])
    set_player_health(zone, member, @injured)

    drop(zone, esper, @rupture_orb)
    eventually(fn -> traps(zone) != [] end, 3_000, "no orb was placed")
    Process.sleep(700)
    assert waiting?(zone)
    refute healed?(zone, member)

    set_player_health(zone, esper, @injured)
    eventually(fn -> healed?(zone, esper) end, 2_000, "the orb did not heal its Esper")
    refute waiting?(zone)
    refute healed?(zone, member)
  end

  test "Tether Mine still waits for a foe: an injured party member leaves it, a foe sets it off",
       %{zone: zone, world_id: world_id} do
    stalker = enter(zone, 4401, 5, @owner_at)
    member = enter(zone, 4402, 1, @beside_trap)
    party([4401, 4402])
    set_player_health(zone, member, @injured)

    place(zone, stalker, @tether_mine, @trap_at)
    Process.sleep(700)
    assert waiting?(zone)

    spawn_creature(world_id, {1012.0, 10.0, 1000.0}, level: 50, health: 100_000)
    eventually(fn -> not waiting?(zone) end, 2_000, "the foe did not set the mine off")
  end

  test "the other spell with a closing heal, a potion, heals once as its heal over time ends", %{
    zone: zone
  } do
    drinker = enter(zone, 4401, 1, @owner_at)
    set_player_health(zone, drinker, 100)
    flush_sent()

    # 35001: a heal over time of 5 s from 1 s on, and its "bloom" at 6 s.
    drop(zone, drinker, @bloom_potion)
    Process.sleep(5_000)
    during = sent(4401)
    Process.sleep(2_500)

    assert announced(during, @bloom_row, drinker) == 0
    assert announced(sent(4401), @bloom_row, drinker) == 1
  end

  describe "Health Probes" do
    test "the probe heals an injured ally and is gone; a healthy one leaves it", %{zone: zone} do
      medic = enter(zone, 4401, 4, @owner_at)
      member = enter(zone, 4402, 1, {1001.0, 10.0, 1000.0})
      party([4401, 4402])

      drop(zone, medic, @health_probe)
      eventually(fn -> traps(zone) != [] end, 3_000, "no probe was placed")
      Process.sleep(700)
      assert waiting?(zone)

      set_player_health(zone, member, @injured)
      eventually(fn -> not waiting?(zone) end, 2_000, "the injured ally did not use the probe")
      eventually(fn -> healed?(zone, member) end, 2_000, "the probe did not heal")
    end

    test "an injured foe in its reach leaves it", %{zone: zone, world_id: world_id} do
      medic = enter(zone, 4401, 4, @owner_at)

      drop(zone, medic, @health_probe)
      eventually(fn -> traps(zone) != [] end, 3_000, "no probe was placed")
      move(zone, medic, @far)

      foe = spawn_creature(world_id, {1001.0, 10.0, 1000.0}, level: 50, health: 100_000)
      Instance.update_creature(zone, foe, fn c -> put_in(c.entity.health, 50_000) end)
      Process.sleep(700)
      assert waiting?(zone)
      assert creature(zone, foe).entity.health == 50_000
    end
  end

  test "a trap for allies without a prerequisite does not set itself off", %{zone: zone} do
    owner = enter(zone, 4401, 4, @owner_at)

    # It arms after 2 s; by then its owner is out of its reach and nobody else is near.
    drop(zone, owner, @unconditional)
    eventually(fn -> traps(zone) != [] end, 1_000, "no trap was placed")
    assert [%{prerequisite: 0, for: :allies}] = traps(zone)
    move(zone, owner, @far)
    Process.sleep(3_000)
    assert waiting?(zone), "the trap set itself off"

    enter(zone, 4402, 1, {1001.0, 10.0, 1000.0})
    eventually(fn -> not waiting?(zone) end, 2_000, "an ally did not set it off")
  end

  test "an unused trap for allies goes when its time is up" do
    row =
      Enum.find(
        Store.get_spell4_effects(@mirage),
        &(Map.get(&1, :effectType) == SpellTraps.type())
      )

    trap = SpellTraps.trap(row, %{position: @trap_at}, %{guid: 7}, %{id: @mirage})
    assert trap.duration_ms == 30_000

    state = %{zone_creatures: BezgelorWorld.Zone.Creatures.new(1), traps: %{}}
    {state, guid} = Traps.summon(state, 7, trap, now: 0, faction: 166, level: 50)

    nobody = fn _owner, _position, _radius, _prerequisite -> nil end

    foe = fn _owner, _position, _radius, _prerequisite ->
      flunk("a trap for allies looked for a foe")
    end

    {state, []} = Traps.tick(state, 29_999, foe, nobody, nobody)
    assert Map.has_key?(state.zone_creatures.creatures, guid)

    # At its time it goes even with an ally in reach.
    {state, []} = Traps.tick(state, 30_000, foe, nobody, fn _, _, _, _ -> 7 end)
    refute Map.has_key?(state.zone_creatures.creatures, guid)
    assert state.traps == %{}
  end
end
