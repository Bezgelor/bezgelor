defmodule BezgelorWorld.Combat.ColliderResidualEnergyTest do
  @moduledoc """
  GitHub #1874 and #2911: the Medic's Collider (Spell4Base 47793) at Tier 4 gave no Residual Energy, so
  no Actuator.

  Client data: text 575288, "Landing a hit grants $(eff=96818.data01rawInt) stack of $(spell=79729) for
  $(eff=210166.durationMS)s. ... Build $(eff=96818.data01rawInt) Actuator at $(spell=79729.sc) stacks":
  1 stack for 2 s, 1 Actuator at 2 stacks (Spell4StackGroup 1909). "Medic - Collider - T4 - Residual
  Energy - Stacks/Power Core" is three spells: 79737, a 1 s Proc row on dealing damage with Collider's
  own damage (Spell4Base 20712), at most once in 250 ms, casts 79729, the stack; at 2 stacks
  (prerequisite 37343) that casts 79730, which casts 42568 (+1 Actuator) and takes the stacks. No client
  row casts 79737 (`Spell.DesignedLinks.on_start/1`), and the 2 stacks were never counted on the Medic
  itself (`Spell.TierCountersTest`). Tier index 5 is Tier 4, 9 is Tier 8.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorCore.AI
  alias BezgelorData.Store
  alias BezgelorProtocol.PacketReader
  alias BezgelorProtocol.Packets.World.ClientRequestActionSetChanges
  alias BezgelorWorld.Ability.{Persistence, Wallet}
  alias BezgelorWorld.Spell.{Auras, Caster, DesignedLinks}
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 120_000

  @pos {1000.0, 10.0, 1000.0}
  @id 7_722
  @health 50_000_000

  @collider 47_793
  @gamma_rays 16_322

  @holder 79_737
  @residual_energy 79_729
  @payout 79_730
  @add_actuator 42_568
  @chain [@holder, @residual_energy, @payout, @add_actuator]

  @actuators 6
  @focus 15

  setup do
    previous = Application.fetch_env(:bezgelor_world, :ability_store)
    Application.put_env(:bezgelor_world, :ability_store, :memory)
    Persistence.reset(@id)
    Wallet.set_memory(@id, 0)

    on_exit(fn ->
      Persistence.reset(@id)

      case previous do
        {:ok, value} -> Application.put_env(:bezgelor_world, :ability_store, value)
        :error -> Application.delete_env(:bezgelor_world, :ability_store)
      end
    end)

    packet_log()
    {zone, world_id} = start_zone()
    player = enter_player(zone, @id, class: 4, level: 50, position: @pos, health: 1_000_000)
    ctx = %{zone: zone, world_id: world_id, player: player}
    creature = foe(ctx, 4.0)
    Instance.set_target(zone, player, creature)
    {:ok, Map.put(ctx, :creature, creature)}
  end

  test "Tier 4: each of Collider's two hits gives a stack, and the second builds one Actuator",
       ctx do
    equip(ctx, 5)
    both_hits(ctx)

    assert actuators(ctx) == 1
    assert stacks(ctx) == 0, "the payout takes both stacks"
  end

  test "Tier 4: one hit gives one stack, which builds nothing and ends after 2 s", ctx do
    equip(ctx, 5)
    # The first hit kills the only foe, so the second hits nothing.
    started = press(ctx, @collider, 1, 1_000, health: 1)

    assert chain(started) == [@holder, @residual_energy], inspect(started)
    assert stacks(ctx) == 1

    assert [2_000] =
             for({_, %{spell4_id: @residual_energy} = aura} <- auras(ctx), do: aura.duration)

    # (The foe's death ends the fight and Actuators come back, so the casts say that none was built.)
    eventually(fn -> stacks(ctx) == 0 end, 5_000, "the stack did not end")
    assert chain(started(ctx, 0)) == []
  end

  test "Tier 4: a hit on two foes gives one stack, not one a foe", ctx do
    second = foe(ctx, 6.0)
    equip(ctx, 5)
    both_hits(ctx)

    assert creature(ctx.zone, second).entity.health < @health, "the second foe was not hit"
    assert actuators(ctx) == 1
  end

  test "Tier 3 gives none", ctx do
    equip(ctx, 4)
    started = press(ctx, @collider, 1, 1_300)

    assert creature(ctx.zone, ctx.creature).entity.health < @health, "Collider did not hit"
    assert chain(started) == [], inspect(started)
    assert actuators(ctx) == 0
  end

  test "another ability's hits set off nothing, even with the passive on", ctx do
    equip(ctx, 5, [@gamma_rays])

    # Gamma Rays casts for 1250 ms and the passive lasts 1000 ms, so it goes on during the cast.
    # It costs an Actuator.
    assert chain(press(ctx, @gamma_rays, 1, 800, actuators: 4)) == []

    Instance.cast_spell(ctx.zone, ctx.player, %{
      spell4_id: @holder,
      target_id: ctx.player,
      user_initiated: false
    })

    eventually(fn -> creature(ctx.zone, ctx.creature).entity.health < @health end)
    assert aura?(ctx, @holder), "the passive ended before Gamma Rays hit"

    started = started(ctx, 300)
    assert chain(started) == [@holder], inspect(started)
    assert stacks(ctx) == 0
  end

  test "Collider's passive goes on from tier index 5 up" do
    for tier <- 1..9 do
      {:ok, spell4} = Store.get_spell4_for_tier(@collider, tier)
      expected = if tier >= 5, do: [@holder], else: []
      assert DesignedLinks.on_start(spell4) == expected, "tier index #{tier}"
    end
  end

  # -- the fight -------------------------------------------------------------------------------

  defp foe(ctx, distance) do
    guid = spawn_creature(ctx.world_id, ahead(@pos, 0.0, distance), health: @health, level: 50)
    view(guid, zone_state(ctx.zone).player_info[ctx.player].connection)
    guid
  end

  # Save an action set with Collider at tier index `tier`, out of combat (a change is refused in one).
  defp equip(ctx, tier, others \\ []) do
    packet = %ClientRequestActionSetChanges{
      actions: [@collider | others],
      action_set_index: 0,
      action_tiers: [{@collider, tier}]
    }

    eventually(
      fn ->
        :ok = Instance.update_creature(ctx.zone, ctx.creature, &%{&1 | ai: AI.exit_combat(&1.ai)})
        replace_state(ctx, &%{&1 | players_in_combat: MapSet.new()})
        Instance.spec_request(ctx.zone, ctx.player, {:changes, packet})
        set = info(ctx).spec.sets[0]
        set.slots[0] == @collider and Map.get(set.tiers, @collider, 1) == tier
      end,
      5_000,
      "the action set with Collider at tier index #{tier} was refused"
    )
  end

  # Press Collider and see its whole chain, in order: nothing is built at one stack, one Actuator at two.
  # The hits come 333 ms apart and the passive counts one in 250 ms, so a first hit that a busy test
  # machine runs late can cost the second its stack: up to three presses for a clean one. Any other
  # chain fails at once.
  defp both_hits(ctx, n \\ 1) do
    started = press(ctx, @collider, n, 1_300)

    if n < 3 and chain(started) == [@holder, @residual_energy],
      do: both_hits(ctx, n + 1),
      else:
        assert(
          chain(started) == [@holder, @residual_energy, @residual_energy, @payout, @add_actuator],
          inspect(started)
        )
  end

  # Press the ability, in combat, with no Actuators (`:actuators`) and nothing left of an earlier press, and
  # return the Spell4 ids the player started within `ms`. Actuators come back out of combat (one per
  # 1500 ms, `Spell.Vital.regen/6`), so the fight starts before they are taken away.
  defp press(ctx, base, n, ms, opts \\ []) do
    health = Keyword.get(opts, :health, @health)

    :ok = Instance.creature_enter_combat(ctx.zone, ctx.creature, ctx.player)
    eventually(fn -> in_combat?(ctx) end)

    replace_state(ctx, fn state ->
      update_in(state.player_info[ctx.player], fn info ->
        auras =
          Map.reject(Map.get(info, :auras) || %{}, fn {_id, aura} -> aura.spell4_id in @chain end)

        Map.merge(info, %{caster: Caster.new(), auras: auras})
      end)
    end)

    Instance.change_vital(ctx.zone, ctx.player, @focus, 1_000)
    Instance.change_vital(ctx.zone, ctx.player, @actuators, -10)
    assert actuators(ctx) == 0
    Instance.change_vital(ctx.zone, ctx.player, @actuators, Keyword.get(opts, :actuators, 0))

    :ok =
      Instance.update_creature(
        ctx.zone,
        ctx.creature,
        &%{&1 | entity: %{&1.entity | health: health}}
      )

    flush_sent()
    cast(ctx.zone, ctx.player, base, ctx.creature, n)
    started(ctx, ms)
  end

  # The Spell4 ids of the casts the player started within `ms`, oldest first.
  defp started(ctx, ms) do
    player = ctx.player

    for {:server_spell_start, data} <- collect(ms, @id),
        {spell4, ^player} <- [start_of(data)],
        do: spell4
  end

  defp replace_state(ctx, fun) do
    {world_id, instance} = ctx.zone
    :sys.replace_state(Instance.via_tuple(world_id, instance), fun)
  end

  defp chain(started), do: Enum.filter(started, &(&1 in @chain))
  defp info(ctx), do: zone_state(ctx.zone).player_info[ctx.player]
  defp auras(ctx), do: Map.get(info(ctx), :auras) || %{}
  defp aura?(ctx, spell4_id), do: Enum.any?(Map.values(auras(ctx)), &(&1.spell4_id == spell4_id))
  defp stacks(ctx), do: Map.get(Auras.stack_counts(auras(ctx)), @residual_energy, 0)
  defp in_combat?(ctx), do: MapSet.member?(zone_state(ctx.zone).players_in_combat, ctx.player)

  # The player's Actuators, read in combat only: out of it regeneration could pass for a payout.
  defp actuators(ctx) do
    actuators = Instance.spell_state(ctx.zone, ctx.player).vitals[@actuators]
    assert in_combat?(ctx), "the Medic left combat, where Actuators regenerate"
    actuators
  end

  defp start_of(data) do
    r = PacketReader.new(data)
    {:ok, _id, r} = PacketReader.read_uint32(r)
    {:ok, spell4, r} = PacketReader.read_bits(r, 18)
    {:ok, _root, r} = PacketReader.read_bits(r, 18)
    {:ok, _parent, r} = PacketReader.read_bits(r, 18)
    {:ok, caster, _} = PacketReader.read_uint32(r)
    {spell4, caster}
  end
end
