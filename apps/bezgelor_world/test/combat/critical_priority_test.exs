defmodule BezgelorWorld.Combat.CriticalPriorityTest do
  @moduledoc """
  Critical Priority (Medic AMP 718) in a real zone instance. The Medic's damage puts the mark 79899
  on the foe; its Proc row 210907 listens on trigger 252 (its holder took a Multi-Hit) and casts the
  Empower 79900 at the attacker (target 12), the Medic or a member of the Medic's group.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.{Amps, Store}
  alias BezgelorWorld.Group.Manager, as: Groups
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 180_000

  @pos {1000.0, 10.0, 1000.0}
  @amp 718
  @mark 79_899
  @mark_row 210_907
  @empower 79_900
  @empower_row 210_908
  # The Empower's 1 s Fluff: prerequisite 39937 keeps the mark from granting again while it is on.
  @lockout_row 221_103
  @discharge 38_201

  @medic_id 47_511
  @ally_id 47_512
  @outsider_id 47_513

  setup do
    packet_log()
    {zone, world_id} = start_zone()

    [medic, ally, outsider] =
      for id <- [@medic_id, @ally_id, @outsider_id],
          do: enter_player(zone, id, class: 4, level: 50, position: @pos, health: 1_000_000)

    Groups.sync()
    assert {:ok, group} = Groups.form_group([@medic_id, @ally_id], @medic_id)

    on_exit(fn ->
      Groups.leave_group(@ally_id, group)
      Groups.leave_group(@medic_id, group)
      Groups.sync()
    end)

    foe = spawn_creature(world_id, ahead(@pos, 0.0, 4.0), health: 50_000_000, level: 50)
    :ok = Instance.update_creature(zone, foe, &Map.put(&1, :auto_attack, false))

    {:ok, %{spell4IdAugment: augment}} = Amps.get(@amp)
    send(zone_pid(zone), {:spec_auras, medic, [], [augment]})
    eventually(fn -> Enum.any?(auras(zone, medic), &(&1.spell4_id == augment)) end)

    {:ok, zone: zone, medic: medic, ally: ally, outsider: outsider, foe: foe}
  end

  test "the mark's row names the Multi-Hit taken, the attacker and the lockout" do
    assert %{dataBits00: 252, dataBits01: @empower, dataBits03: 12, dataBits06: 39_937} =
             Enum.find(Store.get_spell4_effects(@mark), &(&1.id == @mark_row))

    assert {:ok,
            %{prerequisiteTypeId0: 102, prerequisiteComparisonId0: 2, objectId0: @lockout_row}} =
             Store.get_prerequisite(39_937)
  end

  test "the Medic's Multi-Hit on the marked foe grants the Empower, a normal hit does not", ctx do
    %{zone: zone, medic: medic, ally: ally, foe: foe} = ctx

    discharge(ctx, medic, 0.0, 1)
    assert %{caster_guid: ^medic, proc: %{fired: 0}} = mark(zone, foe)
    assert empower(zone, medic) == nil

    discharge(ctx, medic, 1.0, 2)

    # 102 BaseCritChance, for 8 s.
    assert %{caster_guid: ^medic, duration: 8_000, modifier: %{property: 102}} =
             eventually(fn -> empower(zone, medic) end)

    assert empower(zone, ally) == nil
    assert Enum.all?(Map.values(creature(zone, foe).auras), &(&1.spell4_id != @empower))
  end

  test "a group member's Multi-Hit on the marked foe grants that member the Empower", ctx do
    %{zone: zone, medic: medic, ally: ally, foe: foe} = ctx

    # An unmarked foe grants nothing.
    discharge(ctx, ally, 1.0, 1)
    assert mark(zone, foe) == nil
    assert empower(zone, ally) == nil

    discharge(ctx, medic, 0.0, 2)
    assert %{caster_guid: ^medic} = mark(zone, foe)

    discharge(ctx, ally, 0.0, 3)
    assert empower(zone, ally) == nil

    discharge(ctx, ally, 1.0, 4)
    assert %{caster_guid: ^medic, duration: 8_000} = eventually(fn -> empower(zone, ally) end)
    assert empower(zone, medic) == nil
  end

  test "a player outside the Medic's group gets nothing from the mark", ctx do
    %{zone: zone, medic: medic, outsider: outsider, foe: foe} = ctx

    discharge(ctx, medic, 0.0, 1)
    assert mark(zone, foe)

    multi_hit(ctx, outsider)
    assert %{proc: %{fired: 0}} = mark(zone, foe)
    refute empower(zone, outsider)

    # The same mark still answers the Medic.
    multi_hit(ctx, medic)
    assert eventually(fn -> empower(zone, medic) end)
    assert %{proc: %{fired: 1}} = mark(zone, foe)
  end

  test "a Multi-Hit renews the Empower once the one-second lockout is over, not before", ctx do
    %{zone: zone, medic: medic, foe: foe} = ctx

    discharge(ctx, medic, 0.0, 1)
    multi_hit(ctx, medic)
    first = eventually(fn -> empower(zone, medic) end)
    assert %{duration: 1_000} = Enum.find(auras(zone, medic), &(&1.effect_id == @lockout_row))

    multi_hit(ctx, medic)
    assert %{proc: %{fired: 1}} = mark(zone, foe)

    # Age the lockout instead of sleeping; the Empower itself has seven seconds left.
    :sys.replace_state(zone_pid(zone), fn state ->
      update_in(state.player_info[medic].auras, fn auras ->
        Map.new(auras, fn
          {key, %{effect_id: @lockout_row} = aura} ->
            {key, %{aura | expires_at: System.monotonic_time(:millisecond) - 1}}

          entry ->
            entry
        end)
      end)
    end)

    multi_hit(ctx, medic)

    renewed =
      eventually(fn ->
        aura = empower(zone, medic)
        aura && aura.effect_unique_id != first.effect_unique_id && aura
      end)

    assert renewed.expires_at > first.expires_at
  end

  # Discharge at the foe with a Multi-Hit chance of `chance` and no critical hits, its hits landed.
  defp discharge(%{zone: zone, foe: foe}, player, chance, n) do
    :ok =
      Instance.update_entity(
        zone,
        player,
        &Map.put(&1, :properties, %{154 => chance, 112 => 0.3, 29 => 0.0})
      )

    before = creature(zone, foe).entity.health
    cast(zone, player, @discharge, foe, n)
    eventually(fn -> creature(zone, foe).entity.health < before end)
    # Past Discharge's other hits and the casts its procs start.
    Process.sleep(1_500)
  end

  # A settled Multi-Hit through the zone's impact path: no roll, no cast time.
  defp multi_hit(%{zone: zone, foe: foe}, player) do
    source = %{spell4_id: 29_874, root_spell4_id: 0}

    send(
      zone_pid(zone),
      {:spell_impact, player, foe, [{:dealt_multi_hit, player, foe, source}], nil}
    )

    zone_state(zone)
  end

  defp zone_pid({world, instance}), do: GenServer.whereis(Instance.via_tuple(world, instance))

  defp auras(zone, player),
    do: Map.values(Map.get(zone_state(zone).player_info[player], :auras) || %{})

  defp empower(zone, player), do: Enum.find(auras(zone, player), &(&1.effect_id == @empower_row))

  defp mark(zone, foe),
    do:
      Enum.find(
        Map.values(Map.get(creature(zone, foe), :auras, %{})),
        &(&1.effect_id == @mark_row)
      )
end
