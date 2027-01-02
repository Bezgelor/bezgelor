defmodule BezgelorWorld.Spell.VitalShareZoneTest do
  @moduledoc """
  VitalModifier rows (Spell4Effects type 1) whose amount is a share of the vital's maximum
  (dataBits05, a float), in a real zone instance and at two different maximums each: Meditate's and
  Recharge's Focus, To the Pain's heal and drain, a ration's Focus per tick and a shield refill.
  Focus regeneration is switched off in these players, so what is left is the spell's.

  A Stalker's stance passives take all of its Suit Power (173780, 173773, 173785: -1.0) when they go
  on in combat and the player is not under 59312 (Prerequisite 37067).
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.{Amps, Store}
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Ability.Persistence
  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.{Instance, PlayerResources}

  @moduletag timeout: 120_000

  @focus 15
  @actuators 6
  # UnitProperty2 BaseFocusPool, BaseFocusRecovery in and out of combat, ShieldCapacityMax.
  @focus_pool 5
  @focus_recovery [107, 108]
  @shield_max 41
  # Resource3, and UnitProperty2 ResourceMax_3 and ResourceRegenMultiplier_3.
  @suit_power 8
  @suit_power_max 12
  @suit_power_regen 19

  setup do
    {zone, _world_id} = start_zone(978_000)
    {:ok, zone: zone}
  end

  defp change_info(zone, guid, fun) do
    {world_id, instance} = zone

    :sys.replace_state(Instance.via_tuple(world_id, instance), fn state ->
      update_in(state.player_info[guid], fun)
    end)
  end

  # A player of `class` with an empty Focus pool of `max` that does not refill by itself.
  defp focus_player(zone, id, class, max, vitals \\ %{}) do
    guid = enter_player(zone, id, class: class, level: 50, health: 100_000)

    change_info(zone, guid, fn info ->
      properties = Enum.reduce(@focus_recovery, info.properties, &Map.put(&2, &1, 0.0))

      %{
        info
        | properties: Map.put(properties, @focus_pool, max / 1),
          vitals: info.vitals |> Map.put(@focus, 0.0) |> Map.merge(vitals)
      }
    end)

    guid
  end

  defp vital(zone, guid, vital),
    do: Map.get(zone_state(zone).player_info[guid].vitals, vital, 0.0)

  # The vital reaches `expected` in time and is still there 1.5 s later, longer than the time
  # between two ticks of the spells here: no tick is missing and none comes after.
  defp assert_settles(zone, guid, vital, expected) do
    wait_for(
      fn -> vital(zone, guid, vital) >= expected - 0.1 end,
      System.monotonic_time(:millisecond) + 15_000
    )

    assert_in_delta vital(zone, guid, vital), expected, 0.1
    Process.sleep(1_500)
    assert_in_delta vital(zone, guid, vital), expected, 0.1
  end

  defp wait_for(done?, deadline) do
    if not done?.() and System.monotonic_time(:millisecond) < deadline do
      Process.sleep(50)
      wait_for(done?, deadline)
    end
  end

  defp aura?(zone, guid, spell4_id) do
    zone_state(zone).player_info[guid]
    |> Map.get(:auras, %{})
    |> Map.values()
    |> Enum.any?(&(&1.spell4_id == spell4_id))
  end

  # When the player was last hit (the shield's reboot time counts from it), and its armor's wear.
  defp hit_marks(zone, guid) do
    state = zone_state(zone)
    {state.player_info[guid].shield_hit_at, get_in(state, [:services, :wear, guid])}
  end

  # The health values the player's client was told, in order.
  defp healths(packets) do
    for {:server_player_health_update, data} <- packets do
      {:ok, _unit, r} = data |> PacketReader.new() |> PacketReader.read_uint32()
      {:ok, health, _r} = PacketReader.read_uint32(r)
      health
    end
  end

  # The losses between one health the client was told and the next.
  defp losses(healths) do
    for [a, b] <- Enum.chunk_every(healths, 2, 1, :discard), b < a, do: a - b
  end

  for {max, id} <- [{1_000, 1}, {2_500, 2}] do
    test "Meditate restores 4% of a maximum Focus of #{max} on each of its 5 pulses", ctx do
      guid = focus_player(ctx.zone, unquote(id), 3, unquote(max))
      cast(ctx.zone, guid, {:spell4, 32_818}, guid)
      assert_settles(ctx.zone, guid, @focus, 5 * 0.04 * unquote(max))
    end

    test "Recharge restores 5% (T4: 7%) of a maximum Focus of #{max} per Actuator", ctx do
      for {spell4, each, left, n} <- [{42_596, 0.05, 0.0, 10}, {59_885, 0.07, 2.0, 20}] do
        guid = focus_player(ctx.zone, unquote(id) + n, 4, unquote(max), %{@actuators => 4.0})
        cast(ctx.zone, guid, {:spell4, spell4}, guid)

        eventually(
          fn -> vital(ctx.zone, guid, @focus) > 0 end,
          4_000,
          "Spell4 #{spell4} restored no Focus"
        )

        assert_in_delta vital(ctx.zone, guid, @focus), 4 * each * unquote(max), 0.1
        assert_in_delta vital(ctx.zone, guid, @actuators), left, 0.7
      end
    end

    test "Recharge with 2 Actuators restores 10% of a maximum Focus of #{max}", ctx do
      guid = focus_player(ctx.zone, unquote(id) + 30, 4, unquote(max), %{@actuators => 2.0})
      # Actuators come back out of combat: a maximum of 2 keeps it at 2 during the 2 s cast.
      change_info(ctx.zone, guid, &put_in(&1.properties[10], 2.0))
      cast(ctx.zone, guid, {:spell4, 42_596}, guid)

      eventually(fn -> vital(ctx.zone, guid, @focus) > 0 end, 4_000, "Recharge restored no Focus")
      assert_in_delta vital(ctx.zone, guid, @focus), 0.1 * unquote(max), 0.1
    end

    test "a ration's ticks restore 2.5% of a maximum Focus of #{max} each", ctx do
      guid = focus_player(ctx.zone, unquote(id) + 40, 1, unquote(max))
      cast(ctx.zone, guid, {:spell4, 59_770}, guid)
      assert_settles(ctx.zone, guid, @focus, 10 * 0.025 * unquote(max))
    end
  end

  # A player's base health is 200 per level, and the zone sets it again when the AMP goes on.
  for {level, max, id} <- [{50, 10_000, 51}, {25, 5_000, 52}] do
    test "To the Pain: a fatal hit gives half of #{max} health, then 10 drains of 2.5%", ctx do
      guid =
        enter_player(ctx.zone, unquote(id), class: 1, level: unquote(level), health: unquote(max))

      {:ok, %{spell4IdAugment: augment}} = Amps.get(71)
      {world_id, instance} = ctx.zone

      send(
        GenServer.whereis(Instance.via_tuple(world_id, instance)),
        {:spec_auras, guid, [], [augment]}
      )

      eventually(fn ->
        zone_state(ctx.zone).player_info[guid]
        |> Map.get(:auras, %{})
        |> Map.values()
        |> Enum.any?(&is_map(&1[:delay_death]))
      end)

      change_info(ctx.zone, guid, &Map.put(&1, :shield_hit_at, nil))
      flush_sent()
      Instance.death_admin(ctx.zone, guid, :kill)

      # The fatal hit starts the shield's reboot time and wears armor; the drains after it do not.
      {hit_at, wear} = hit_marks(ctx.zone, guid)
      assert is_integer(hit_at)
      assert wear != nil

      healths = healths(collect(12_500, unquote(id)))

      assert [1, healed | _] = healths
      assert healed == 1 + div(unquote(max), 2)

      drained = healths |> Enum.drop(1) |> losses()
      assert drained == List.duplicate(round(unquote(max) * 0.025), 10)

      {hit_at_after, wear_after} = hit_marks(ctx.zone, guid)
      assert hit_at_after == hit_at, "a drain restarted the shield's reboot time"
      assert wear_after == wear, "a drain wore the armor"
    end
  end

  describe "a Stalker's stance passive" do
    setup ctx do
      previous = Application.fetch_env(:bezgelor_world, :innate_passives)
      Application.put_env(:bezgelor_world, :innate_passives, true)
      Persistence.reset(81)

      on_exit(fn ->
        Persistence.reset(81)

        case previous do
          {:ok, value} -> Application.put_env(:bezgelor_world, :innate_passives, value)
          :error -> Application.delete_env(:bezgelor_world, :innate_passives)
        end
      end)

      {:ok, class} = Store.get_class(5)
      passives = for i <- 0..2, do: Map.fetch!(class, :"spell4IdInnateAbilityPassive0#{i}")
      assert Enum.sort(passives) == [45_057, 45_058, 46_059]

      guid = enter_player(ctx.zone, 81, class: 5, level: 50, health: 100_000)
      eventually(fn -> aura?(ctx.zone, guid, hd(passives)) end, 3_000, "no passive on entry")
      # Read before anything else is set: what the passive cast on entry left.
      entry = vital(ctx.zone, guid, @suit_power)
      max = zone_state(ctx.zone).player_info[guid].properties[@suit_power_max]
      assert max > 0

      {:ok, guid: guid, passives: passives, entry: entry, max: max}
    end

    # The Suit Power left after changing to each stance, from a full bar that does not refill.
    defp suit_power_after_changes(ctx) do
      for index <- [1, 2, 0] do
        change_info(ctx.zone, ctx.guid, fn info ->
          info = put_in(info.properties[@suit_power_regen], 0.0)
          put_in(info.vitals[@suit_power], ctx.max)
        end)

        Instance.spec_request(ctx.zone, ctx.guid, {:set_stance, index})
        passive = Enum.at(ctx.passives, index)
        eventually(fn -> aura?(ctx.zone, ctx.guid, passive) end, 3_000, "no passive #{passive}")
        vital(ctx.zone, ctx.guid, @suit_power)
      end
    end

    defp enter_combat(ctx) do
      {world_id, _instance} = ctx.zone
      position = ahead({1000.0, 10.0, 1000.0}, 0.0, 2.0)
      creature = spawn_creature(world_id, position, health: 1_000_000)
      Instance.set_target(ctx.zone, ctx.guid, creature)
      Instance.default_attack(ctx.zone, ctx.guid)
      eventually(fn -> in_combat?(ctx) end, 5_000, "never entered combat")
    end

    defp in_combat?(ctx), do: MapSet.member?(zone_state(ctx.zone).players_in_combat, ctx.guid)

    test "leaves Suit Power alone on zone entry and on a change out of combat", ctx do
      assert ctx.entry == ctx.max
      refute in_combat?(ctx)
      assert suit_power_after_changes(ctx) == [ctx.max, ctx.max, ctx.max]
    end

    test "empties Suit Power on a change in combat", ctx do
      enter_combat(ctx)
      assert suit_power_after_changes(ctx) == [0.0, 0.0, 0.0]
      assert in_combat?(ctx)
    end

    test "leaves Suit Power alone on a change in combat under 59312", ctx do
      {world_id, instance} = ctx.zone
      pid = GenServer.whereis(Instance.via_tuple(world_id, instance))
      send(pid, {:spec_auras, ctx.guid, [], [59_312]})
      eventually(fn -> aura?(ctx.zone, ctx.guid, 59_312) end, 3_000, "59312 never went on")

      enter_combat(ctx)
      assert suit_power_after_changes(ctx) == [ctx.max, ctx.max, ctx.max]
      assert in_combat?(ctx)
    end

    # 59312 is the AMP Follow Up: each passive proxies its Suit Power over time (60868) when it goes on
    # (Prerequisite 28773). Its only row is the ticking VitalModifier, and the client shows a buff only
    # when the cast's Go names its holder with a time (report #2533).
    test "shows the buff of the AMP Follow Up on a change of stance", ctx do
      {world_id, instance} = ctx.zone
      pid = GenServer.whereis(Instance.via_tuple(world_id, instance))
      send(pid, {:spec_auras, ctx.guid, [], [59_312]})
      eventually(fn -> aura?(ctx.zone, ctx.guid, 59_312) end, 3_000, "59312 never went on")

      flush_sent()
      Instance.spec_request(ctx.zone, ctx.guid, {:set_stance, 1})
      eventually(fn -> aura?(ctx.zone, ctx.guid, 60_868) end, 3_000, "60868 never went on")
      packets = collect(500, 81)

      assert [cast_id] =
               for(
                 {:server_spell_start, data} <- packets,
                 %{spell4_id: 60_868, server_unique_id: id} <- [SpellPacketDecode.start(data)],
                 do: id
               )

      assert [go] =
               for(
                 {:server_spell_go, data} <- packets,
                 %{server_unique_id: ^cast_id} = go <- [SpellPacketDecode.go(data)],
                 do: go
               )

      guid = ctx.guid

      assert [%{unit_id: ^guid, effects: [%{spell4_effect_id: 147_617, time_remaining: 6_000}]}] =
               go.targets
    end
  end

  test "a share of the shield follows the shield's maximum (38839 'Vital Mod Test': 5%)", ctx do
    for {max, id} <- [{1_000, 61}, {3_000, 62}] do
      guid = enter_player(ctx.zone, id, level: 50, health: 100_000)

      change_info(ctx.zone, guid, fn info ->
        info = put_in(info.properties[@shield_max], max / 1)
        # Hit just now, far from its reboot: the shield does not refill by itself.
        Map.merge(info, %{shield: 0, shield_hit_at: System.monotonic_time(:millisecond) + 60_000})
      end)

      cast(ctx.zone, guid, {:spell4, 38_839}, guid)
      shield = fn -> PlayerResources.shield(zone_state(ctx.zone).player_info[guid]) end
      eventually(fn -> shield.() > 0 end, 3_000, "no shield restored")
      assert shield.() == div(max, 20)
    end
  end

  test "a row with a fixed amount keeps it whatever the maximum, though it sets dataBits05 too",
       ctx do
    # 25098: 100 Kinetic Energy (dataBits01), dataBits05 1.0.
    assert [%{dataBits00: 6, dataBits01: 100, dataBits05: 0x3F80_0000}] =
             Enum.filter(Store.get_spell4_effects(25_098), &(&1.effectType == 1))

    for {max, id} <- [{500.0, 71}, {1_000.0, 72}] do
      guid = enter_player(ctx.zone, id, class: 1, level: 50, health: 100_000)
      change_info(ctx.zone, guid, &put_in(&1.properties[10], max))
      cast(ctx.zone, guid, {:spell4, 25_098}, guid)
      eventually(fn -> vital(ctx.zone, guid, 6) > 0 end, 1_400, "no Kinetic Energy")
      assert vital(ctx.zone, guid, 6) == 100.0
    end
  end
end
