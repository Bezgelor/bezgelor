defmodule BezgelorWorld.Combat.CreatureShieldTest do
  @moduledoc """
  Creature shields (`Zone.CreatureShield`) in a real zone instance: the maximum from the client tables, a hit
  split between shield and health, what the players around are told, regeneration and the reset.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorProtocol.Packets.World.ServerEntityCreate
  alias BezgelorWorld.CreatureProperties
  alias BezgelorWorld.Spell.{DamageCalculator, Unit}
  alias BezgelorWorld.Zone.{CreatureShield, Creatures, Instance}

  @moduletag timeout: 120_000

  @pos {1000.0, 10.0, 1000.0}
  # Exterminator (Rage Logic), archetype 13: a shield of 0.22 of its level's row.
  @exterminator 32_324
  # Overseerbot (Rage Logic): its own BaseHealth of 500, the shield of the table.
  @overseerbot 44_232
  # Snowstalker, an archetype without a shield.
  @snowstalker 2370
  @relentless_strikes 18_309

  describe "the maximum" do
    test "is the level's row times archetype, difficulty and tier" do
      assert trunc(CreatureProperties.property(@exterminator, 29, 41)) == 3467
      assert CreatureProperties.max_health(@exterminator, 29) == 14_240
      assert trunc(CreatureProperties.property(@overseerbot, 29, 41)) == 3467
      assert CreatureProperties.max_health(@overseerbot, 29) == 3392
      assert CreatureProperties.property(@snowstalker, 3, 41) == 0.0
    end

    test "is the creature's own ShieldCapacityMax when it has one" do
      own =
        Enum.find(
          BezgelorData.Store.list(:creature_overrides),
          &Enum.any?(&1.properties, fn [p, v] -> p == 41 and v > 0 end)
        )

      [_, value] = Enum.find(own.properties, fn [p, _] -> p == 41 end)
      id = Map.get(own, :id) || Map.get(own, :ID)
      assert CreatureProperties.property(id, 50, 41) == value / 1
    end

    # The Shield stat (20) of the retail captures (NexusForever world database, final live era). A creature captured
    # with part of its shield gone has less than the maximum, never more.
    @tag timeout: 120_000
    test "is the retail captures' Shield stat" do
      path = Application.app_dir(:bezgelor_data, "priv/data/creature_spawns.json")

      rows =
        for z <- Jason.decode!(File.read!(path))["zone_spawns"],
            s <- z["creature_spawns"],
            st = s["stat_overrides"],
            is_list(st),
            %{"value" => captured} <- [Enum.find(st, &(&1["stat_id"] == 20))],
            %{"value" => level} <- [Enum.find(st, &(&1["stat_id"] == 10))],
            uniq: true do
          {captured, trunc(CreatureProperties.property(s["creature_id"], trunc(level), 41)),
           s["creature_id"]}
        end

      # (a capture is rounded to seven digits)
      same? = fn {captured, max, _id} -> abs(captured - max) <= 1 + max * 1.0e-6 end
      shielded = Enum.filter(rows, fn {_captured, max, _id} -> max > 0 end)

      assert length(shielded) > 1_000
      assert Enum.count(shielded, same?) / length(shielded) > 0.95

      assert Enum.reject(rows, fn {captured, max, _id} = row -> captured < max or same?.(row) end) ==
               []
    end

    test "the shield's rules come from the last level row: half of a hit, 5% every 500 ms after 10 s" do
      assert Enum.map(
               [175, 176, 177, 178],
               &Float.round(CreatureProperties.property(@exterminator, 29, &1), 4)
             ) ==
               [0.5, 0.05, 500.0, 10_000.0]
    end

    test "only a unit has one, not a node" do
      state = %{entity: %{creature_id: @exterminator, level: 29}, spawn_def: %{entity_type: 5}}
      assert CreatureShield.values(CreatureShield.spawned(state)) == {0, 0}

      assert CreatureShield.values(CreatureShield.spawned(put_in(state.spawn_def, %{}))) ==
               {3467, 3467}
    end
  end

  describe "regeneration" do
    setup do
      c =
        CreatureShield.spawned(%{
          entity: %{creature_id: @exterminator, level: 29},
          spawn_def: %{}
        })
        |> CreatureShield.consume(3000, 1_000)

      {:ok, c: c}
    end

    test "starts 10 s after the last hit and fills 5% of the maximum per 500 ms", %{c: c} do
      assert CreatureShield.regen(c, 10_999, 250) == c
      # 467 left, and 3467 x 0.05 x 250 / 500 = 87 back.
      assert c |> CreatureShield.regen(11_000, 250) |> CreatureShield.values() == {554, 3467}
    end

    test "a later hit, also one on the health alone, starts the wait again", %{c: c} do
      c = CreatureShield.damaged(c, 9_000)
      assert CreatureShield.regen(c, 18_999, 250) == c
      assert CreatureShield.regen(c, 19_000, 250) != c
    end

    test "stops at the maximum", %{c: c} do
      full = Enum.reduce(1..100, c, fn _, c -> CreatureShield.regen(c, 11_000, 250) end)
      assert CreatureShield.values(full) == {3467, 3467}
      refute CreatureShield.down?(full)
    end
  end

  describe "in a zone" do
    setup do
      packet_log()
      {zone, world_id} = start_zone()
      {:ok, zone: zone, world_id: world_id}
    end

    defp hit(zone, player, target) do
      before = creature(zone, target)
      cast(zone, player, @relentless_strikes, target)
      eventually(fn -> creature(zone, target).entity.health < before.entity.health end)
      creature(zone, target)
    end

    defp spawned(creature_id) do
      def = %{creature_id: creature_id, position: Tuple.to_list(@pos), respawn_time_ms: 0}
      {{:ok, guid}, cs} = Creatures.spawn_dynamic(Creatures.new(1), def)
      cs.creatures[guid] |> Creatures.view_state()
    end

    test "a spawned creature is sent with its shield and the maximum" do
      c = spawned(@exterminator)
      {max, max} = CreatureShield.values(c)
      assert max == trunc(CreatureProperties.property(@exterminator, c.entity.level, 41))

      packet = ServerEntityCreate.from_creature(c)
      assert {20, 0, max} in packet.stats
      assert {41, max / 1, max / 1} in packet.properties

      packet = ServerEntityCreate.from_creature(spawned(@snowstalker))
      refute List.keymember?(packet.stats, 20, 0)
      refute List.keymember?(packet.properties, 41, 0)
    end

    test "a hit is split evenly, the players are told, and it all counts as threat", ctx do
      player = enter_player(ctx.zone, 1, level: 29, position: @pos, health: 1_000_000)

      target =
        spawn_creature(ctx.world_id, ahead(@pos, 0.0, 2.0),
          creature_id: @exterminator,
          level: 29,
          health: 14_240
        )

      view(target, zone_state(ctx.zone).player_info[player].connection)
      flush_sent()

      c = hit(ctx.zone, player, target)
      {shield, 3467} = CreatureShield.values(c)
      on_shield = 3467 - shield
      on_health = 14_240 - c.entity.health

      assert on_shield > 0
      assert_in_delta on_shield, on_health, 1 + div(on_health, 4)
      assert c.ai.threat_table[player] >= on_health + on_shield

      assert Enum.any?(collect(200, 1), &match?({:server_entity_stat_update_integer, _}, &1))

      assert_consistent(ctx.zone)
    end

    test "a hit that lands later (a missile) meets the shield as it is then" do
      c = spawned(@exterminator)
      {max, max} = CreatureShield.values(c)
      later = c |> CreatureShield.consume(max - 30, 0) |> Unit.damage_impact_fields()

      assert %{adjusted_damage: 50, shield_absorb_amount: 50} =
               DamageCalculator.apply_shield(Unit.damage_impact_fields(c), %{
                 adjusted_damage: 100,
                 shield_absorb_amount: 0
               })

      assert %{adjusted_damage: 70, shield_absorb_amount: 30} =
               DamageCalculator.apply_shield(later, %{
                 adjusted_damage: 100,
                 shield_absorb_amount: 0
               })
    end

    test "with the shield gone the whole hit goes to the health", ctx do
      player = enter_player(ctx.zone, 1, level: 29, position: @pos, health: 1_000_000)

      target =
        spawn_creature(ctx.world_id, ahead(@pos, 0.0, 2.0),
          creature_id: @exterminator,
          level: 29,
          health: 100_000
        )

      :ok =
        Instance.update_creature(
          ctx.zone,
          target,
          &CreatureShield.consume(&1, 3467, System.monotonic_time(:millisecond))
        )

      c = hit(ctx.zone, player, target)
      assert CreatureShield.values(c) == {0, 3467}
    end
  end
end
