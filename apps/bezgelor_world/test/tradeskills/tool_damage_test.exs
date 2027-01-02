defmodule BezgelorWorld.Tradeskills.ToolDamageTest do
  @moduledoc """
  A gathering tool's damage to its nodes is the client's own: its spell's share of the node
  kind's base health (not of the spawn's own, so a bigger rock takes more pulses), ignoring the
  node's armor, rolled for spread, crit and Multi-Hit, and scaled by
  `:gathering_tool_damage_multiplier` (1.0 unless configured). The yield does not depend on it.
  """
  use ExUnit.Case, async: false

  import BezgelorWorld.MailFixtures, only: [player: 2]

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorWorld.Tradeskills
  alias BezgelorWorld.Harvest.Tools
  alias BezgelorWorld.Spell.DamageCalculator
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @moduletag :database

  @position {3606.116, -844.536, -2145.469}
  @iron_node 18_563
  @relic_node 26_369
  @pickaxe 12_631
  @pickaxe_spell 42_389
  @tree 24_861
  # The Harvesting Multi-Tool: its channel, and the pulses the channel casts at ore, wood and relics.
  @multi_tool 81_893
  @multi_spell 82_517
  @multi_pulses %{18_563 => 82_522, 24_861 => 82_520, 26_369 => 82_526}

  setup do
    BezgelorDb.DataCase.checkout_sandbox(%{async: false})
    world_id = 990_000 + System.unique_integer([:positive])
    {:ok, pid} = InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "ToolDamageTest"})

    on_exit(fn ->
      InstanceSupervisor.stop_instance(world_id, 1)
      Application.delete_env(:bezgelor_world, :gathering_tool_damage_multiplier)
    end)

    c = player("ToolHand", level: 10).character
    {:ok, zone: {world_id, 1}, world_id: world_id, pid: pid, character: c}
  end

  defp equip_pickaxe(c) do
    {:ok, _} = Tradeskills.learn(%{id: c.id, name: c.name}, 13, 0)
    item = c.id |> BezgelorDb.Inventory.get_items(:bag) |> Enum.find(&(&1.item_id == @pickaxe))
    {:ok, _} = BezgelorDb.Inventory.move_item(item, :equipped, 0, 6)
  end

  defp equip_multi_tool(c) do
    {:ok, _} = Tradeskills.learn(%{id: c.id, name: c.name}, 13, 0)

    {:ok, model} =
      c.id
      |> BezgelorWorld.Inventory.load()
      |> BezgelorWorld.Inventory.create(@multi_tool, 1, :admin)

    {:ok, _} = BezgelorWorld.Inventory.commit(model)
    item = c.id |> BezgelorDb.Inventory.get_items(:bag) |> Enum.find(&(&1.item_id == @multi_tool))
    {:ok, _} = BezgelorDb.Inventory.move_item(item, :equipped, 0, 6)
  end

  defp node_view(creature_id), do: %{entity_type: 5, creature_id: creature_id}
  defp attacker(c), do: %{type: :player, character_id: c.id}

  # {pickaxe, relic blaster and chainsaw spells by tool tier}, and the client's pulses to break a
  # node: 15, 18, 20, 22 and 25% a pulse.
  @tool_spells [
    {[42_389, 35_736, 42_394], 7},
    {[42_390, 42_413, 42_407], 6},
    {[42_391, 42_414, 42_410], 5},
    {[42_392, 42_415, 42_411], 5},
    {[42_393, 42_416, 42_412], 4}
  ]

  test "a tool pulse takes its tier's share of any node: no armor, spread, dodge or critical hit" do
    # The least favourable rolls, and a node with armor and a dodge chance.
    worst = fn low, _high -> low end
    caster = %{guid: 1, type: :player, level: 10, properties: %{}}

    for {spells, pulses} <- @tool_spells, spell <- spells, health <- [1992, 2156, 2310, 7974] do
      effect = spell |> BezgelorData.Store.get_spell4_effects() |> hd()
      node = %{guid: 2, type: :creature, level: 10, max_health: health, health: health, properties: %{}}
      assert {:hit, d} = DamageCalculator.calculate(caster, node, effect, exact: true, random: worst)
      assert d.combat_result == 2 and d.shield_absorb_amount == 0 and d.glance_amount == 0

      assert ceil(health / d.adjusted_damage) == pulses,
             "spell #{spell}: #{d.adjusted_damage} a pulse of #{health}"
    end
  end

  test "with rolls, a pulse spreads 95-103%, crits at the attacker's severity and Multi-Hits for half" do
    # Novice pickaxe on 2310 health: 347 a pulse unrolled.
    effect = 42_389 |> BezgelorData.Store.get_spell4_effects() |> hd()
    node = %{guid: 2, type: :creature, level: 10, max_health: 2310, health: 2310, properties: %{}}
    plain = %{guid: 1, type: :player, level: 10, properties: %{}}
    # Base crit chance (102) and Multi-Hit chance (154) of 100%, crit severity (127) 1.5.
    lucky = %{plain | properties: %{102 => 1.0, 154 => 1.0, 127 => 1.5}}
    low = fn low, _high -> low end
    high = fn _low, high -> high - 1 end

    assert {:hit, %{adjusted_damage: 329, combat_result: 2} = d} =
             DamageCalculator.calculate(plain, node, effect, exact: true, rolls: true, random: low)

    refute Map.has_key?(d, :multi_hit)

    # (The highest roll is 102%: the calculator's random draws low..high - 1.)
    assert {:hit, %{adjusted_damage: 353}} =
             DamageCalculator.calculate(plain, node, effect, exact: true, rolls: true, random: high)

    assert {:hit, %{adjusted_damage: crit, combat_result: 1, multi_hit: multi}} =
             DamageCalculator.calculate(lucky, node, effect, exact: true, rolls: true, random: low)

    assert crit == round(329 * 1.5)
    assert multi.raw_scaled_damage == round(329 * 0.5)
  end

  test "an iron node's base health puts a Novice pulse near retail's 383-410" do
    base = Tools.base_health(%{creature_id: @iron_node, level: 10})
    # The BaseHealth row (2777.49 at level 10 x the archetype's 0.9109), not with Stamina (3083).
    assert base in 2500..2560
    assert round(base * 0.15) in 375..385
    assert Tools.base_health(%{creature_id: nil}) == nil
  end

  test "a pulse takes its share of the base health given, whatever the node's own" do
    effect = 42_389 |> BezgelorData.Store.get_spell4_effects() |> hd()
    caster = %{guid: 1, type: :player, level: 10, properties: %{}}
    low = fn low, _high -> low end

    # Small, middle and big iron nodes (2, 3 and 4 steps of 770): the same pulse on each.
    damage =
      for health <- [1540, 2310, 3080] do
        node = %{guid: 2, type: :creature, level: 10, max_health: health, health: health, properties: %{}}
        opts = [exact: true, rolls: true, random: low, target_max_health: 2530]
        assert {:hit, d} = DamageCalculator.calculate(caster, node, effect, opts)
        d.adjusted_damage
      end

    # 15% of 2530 (379.5, rounded up to 380), at the lowest spread (95%, truncated).
    assert damage == List.duplicate(trunc(380 * 0.95), 3)
  end

  test "the tools' channels are known as tool spells" do
    for {spells, _pulses} <- @tool_spells, spell <- spells, do: assert(Tools.tool_spell?(spell), "#{spell}")
    refute Tools.tool_spell?(18_309)
  end

  test "the multiplier is 1.0 unless configured", %{character: c} do
    equip_pickaxe(c)
    assert Tools.damage_multiplier(node_view(@iron_node), attacker(c), @pickaxe_spell) == 1.0
  end

  test "it applies to the equipped tool's own spell on a node of its tradeskill only", %{character: c} do
    Application.put_env(:bezgelor_world, :gathering_tool_damage_multiplier, 1.5)
    # No tool equipped yet.
    assert Tools.damage_multiplier(node_view(@iron_node), attacker(c), @pickaxe_spell) == 1.0
    equip_pickaxe(c)

    assert Tools.damage_multiplier(node_view(@iron_node), attacker(c), @pickaxe_spell) == 1.5
    # An ordinary attack with the pickaxe equipped, the wrong node, a creature.
    assert Tools.damage_multiplier(node_view(@iron_node), attacker(c), 18_309) == 1.0
    assert Tools.damage_multiplier(node_view(@relic_node), attacker(c), @pickaxe_spell) == 1.0
    assert Tools.damage_multiplier(%{entity_type: 0, creature_id: @iron_node}, attacker(c), @pickaxe_spell) == 1.0
  end

  test "only the worn tool's own spell on its node lands exactly", %{character: c} do
    refute Tools.node_pulse?(node_view(@iron_node), attacker(c), @pickaxe_spell)
    equip_pickaxe(c)
    assert Tools.node_pulse?(node_view(@iron_node), attacker(c), @pickaxe_spell)
    refute Tools.node_pulse?(node_view(@iron_node), attacker(c), 18_309)
    refute Tools.node_pulse?(node_view(@relic_node), attacker(c), @pickaxe_spell)
    refute Tools.node_pulse?(%{entity_type: 0, creature_id: @iron_node}, attacker(c), @pickaxe_spell)
  end

  test "the Multi-Tool's channel casts the pulses, and each lands exactly on its node", %{
    character: c
  } do
    assert %{spell4IdOnActivate: @multi_spell} = BezgelorData.Store.get_item_special(@multi_tool)

    proxied =
      for %{effectType: 26, dataBits00: id} <- BezgelorData.Store.get_spell4_effects(@multi_spell),
          do: id

    assert Enum.sort(proxied) == @multi_pulses |> Map.values() |> Enum.sort()

    equip_multi_tool(c)

    for {node, pulse} <- @multi_pulses,
        do: assert(Tools.node_pulse?(node_view(node), attacker(c), pulse), "#{node}")

    refute Tools.node_pulse?(node_view(@tree), attacker(c), 18_309)
    refute Tools.node_pulse?(node_view(@iron_node), attacker(c), @pickaxe_spell)
  end

  # The player in the zone with a node of `health` in front of it.
  defp stand_at_node(ctx, health) do
    c = ctx.character
    guid = EntityId.player(c.id)

    entity = %Entity{
      guid: guid,
      type: :player,
      name: c.name,
      level: 10,
      position: @position,
      rotation: {0.0, 0.0, 0.0},
      health: 600,
      max_health: 600
    }

    character = %{
      c
      | race: 1, level: 10, total_xp: 0, faction_id: 167, active_path: 0, world_id: ctx.world_id, world_zone_id: 0, title: 0
    }

    conn = spawn_link(fn -> Process.sleep(:infinity) end)
    :ok = Instance.enter(ctx.zone, entity, character, conn)

    {x, y, z} = @position
    send(ctx.pid, {:harvest_respawn, %{entity_type: 5, creature_id: @iron_node, position: [x, y, z], display_info: 27_356}})
    [%{entity: %{guid: node}}] = Enum.filter(Instance.creatures_in_range(ctx.zone, @position, 5.0), &(&1.entity.creature_id == @iron_node))
    :ok = Instance.update_creature(ctx.zone, node, fn n -> %{n | entity: %{n.entity | health: health, max_health: health}} end)
    {guid, node}
  end

  defp pickaxe(ctx, guid, node),
    do: Instance.cast_spell(ctx.zone, guid, %{spell4_id: @pickaxe_spell, target_id: node, client_cast_id: 1, user_initiated: false})

  defp health(ctx, node), do: Instance.get_creature(ctx.zone, node)

  # A Novice pulse unrolled: 15% of the node kind's base health at the node's level.
  defp novice_pulse(ctx, node) do
    %{entity: n} = health(ctx, node)
    ceil(Tools.base_health(%{creature_id: @iron_node, level: n.level}) * 0.15)
  end

  test "a Novice pickaxe breaks a middle iron node (2310) in six or seven pulses, about 6 s", ctx do
    equip_pickaxe(ctx.character)
    {guid, node} = stand_at_node(ctx, 2310)
    pulse = novice_pulse(ctx, node)
    started = System.monotonic_time(:millisecond)
    pickaxe(ctx, guid, node)

    BezgelorWorld.TestHelpers.wait_until(fn -> health(ctx, node).entity.health < 2310 end, 3_000)
    # One pulse rolled 95-103%, maybe a crit (x1.5) and a Multi-Hit (half); one more while the
    # spell's farm-plant row (a flat 1) also lands.
    lo = trunc(pulse * 0.95)
    hi = round(pulse * 1.03)
    assert (2310 - health(ctx, node).entity.health) in lo..(round(hi * 1.5) + round(hi * 0.5) + 1)

    BezgelorWorld.TestHelpers.wait_until(fn -> health(ctx, node) == nil end, 10_000)
    assert System.monotonic_time(:millisecond) - started in 4_000..8_500
  end

  test "the Multi-Tool takes a quarter of the iron node's base health a pulse", ctx do
    equip_multi_tool(ctx.character)
    {guid, node} = stand_at_node(ctx, 10_000)
    %{entity: n} = health(ctx, node)
    pulse = Tools.base_health(%{creature_id: @iron_node, level: n.level}) * 0.25

    Instance.cast_spell(ctx.zone, guid, %{
      spell4_id: @multi_spell,
      target_id: node,
      client_cast_id: 1,
      user_initiated: false
    })

    BezgelorWorld.TestHelpers.wait_until(
      fn -> health(ctx, node).entity.health < 10_000 end,
      5_000
    )

    # (rolled as the pickaxe's is, above; beside it a flat 1)
    hi = round(pulse * 1.03)

    assert (10_000 - health(ctx, node).entity.health) in trunc(pulse * 0.95)..(round(hi * 1.5) +
                                                                                 round(hi * 0.5) +
                                                                                 2)
  end

  test "a bigger node takes more pulses of the same size", ctx do
    equip_pickaxe(ctx.character)
    {guid, node} = stand_at_node(ctx, 3080)
    pulse = novice_pulse(ctx, node)
    pickaxe(ctx, guid, node)

    BezgelorWorld.TestHelpers.wait_until(fn -> health(ctx, node).entity.health < 3080 end, 3_000)
    hi = round(pulse * 1.03)
    # The same pulse as on the middle node, not 15% of this one's 3080 (462).
    assert (3080 - health(ctx, node).entity.health) in trunc(pulse * 0.95)..(round(hi * 1.5) + round(hi * 0.5) + 1)
  end

  test "a configured multiplier scales the pickaxe's pulse on an iron node", ctx do
    Application.put_env(:bezgelor_world, :gathering_tool_damage_multiplier, 4.0)
    equip_pickaxe(ctx.character)
    {guid, node} = stand_at_node(ctx, 10_000)
    pulse = novice_pulse(ctx, node)
    pickaxe(ctx, guid, node)

    # (A crit with a Multi-Hit can break it at once.)
    hp = fn -> if c = health(ctx, node), do: c.entity.health, else: 0 end
    BezgelorWorld.TestHelpers.wait_until(fn -> hp.() < 10_000 end, 3_000)
    # Four times the pulse, rolled as above (and four times the farm-plant row's 1, while it also lands).
    assert (10_000 - hp.()) in trunc(4 * (pulse - 1) * 0.95)..10_000
  end

  test "walking out of reach ends the channel: the node takes no more pulses", ctx do
    equip_pickaxe(ctx.character)
    {guid, node} = stand_at_node(ctx, 10_000)
    pickaxe(ctx, guid, node)

    BezgelorWorld.TestHelpers.wait_until(fn -> health(ctx, node).entity.health < 10_000 end, 3_000)
    {x, y, z} = @position
    :ok = Instance.update_entity_position(ctx.zone, guid, {x + 60.0, y, z})
    after_walk = health(ctx, node).entity.health

    # The pulses of the rest of the 10 s channel would have taken most of it.
    Process.sleep(3_000)
    assert health(ctx, node).entity.health >= after_walk - 1
  end
end
