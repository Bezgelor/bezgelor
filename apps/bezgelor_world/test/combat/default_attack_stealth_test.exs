defmodule BezgelorWorld.Combat.DefaultAttackStealthTest do
  @moduledoc """
  A click treats stealth as the builder's key does.

  The armed Stalker's default attack (55198) keeps stealth (spellCastStealthChange 2); the Shred or Whiplash it
  casts breaks it (1). As a proxied cast it was not asked, except as a Lethal opener (`stealth_state_test.exs`), so
  a Stalker without Lethal who clicked stayed in stealth, and each hit landed as an opener. Shred's Tier 4 damage
  spells (59248, the second hit's 59256) have a row for a front attack from stealth, which pierces 0.38 of armor
  (141976, 142016), and one for a front attack without it (180658, 180661).
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorProtocol.Packets.World.ClientRequestActionSetChanges
  alias BezgelorWorld.Ability.{Persistence, Wallet}
  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.{Instance, PlayerAuras}

  @moduletag timeout: 180_000

  @id 7_757
  @pos {1000.0, 10.0, 1000.0}
  @stealth_on 46_073
  @suit_power 8
  @attack 55_198
  @shred 23_148
  @whiplash 23_500
  # The index of Tier 4.
  @tier_4 5

  @first_stealth 141_976
  @second_normal 180_661
  @shred_rows [141_976, 180_656, 180_657, 180_658, 142_016, 180_659, 180_660, 180_661]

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
    # Death's Light Claws select the armed attack.
    claws = [%{item_id: 16_404, slot: 16}]
    opts = [class: 5, level: 50, position: @pos, health: 1_000_000, equipped: claws]
    player = enter_player(zone, @id, opts)
    {:ok, zone: zone, world_id: world_id, player: player}
  end

  for how <- [:key, :click] do
    test "Shred by #{how}: the first hit is the opener and ends stealth, the second is an ordinary one",
         ctx do
      ctx = ctx |> slot([@shred]) |> foe(3.0) |> enter_stealth()

      assert rows(strike(ctx, unquote(how), @shred)) == [@first_stealth]
      refute stealthed?(ctx)

      assert rows(strike(ctx, unquote(how), @shred)) == [@second_normal]
    end

    test "Whiplash by #{how} ends stealth", ctx do
      ctx = ctx |> slot([@whiplash]) |> foe(3.0) |> enter_stealth()
      assert 59_937 in started(strike(ctx, unquote(how), @whiplash))
      refute stealthed?(ctx)
    end

    test "Shred by #{how} with the foe out of reach ends stealth too", ctx do
      ctx = ctx |> slot([@shred]) |> foe(20.0) |> enter_stealth()
      sent = strike(ctx, unquote(how), @shred)
      assert 59_232 in started(sent)
      assert rows(sent) == []
      refute stealthed?(ctx)
    end
  end

  test "a click that casts nothing keeps stealth", ctx do
    ctx = ctx |> slot([]) |> enter_stealth()
    assert started(strike(ctx, :click, nil)) == [@attack]
    assert stealthed?(ctx)
  end

  # Put the abilities on the action set at Tier 4.
  defp slot(ctx, abilities) do
    packet = %ClientRequestActionSetChanges{
      actions: if(abilities == [], do: [0], else: abilities),
      action_set_index: 0,
      action_tiers: Enum.map(abilities, &{&1, @tier_4})
    }

    eventually(fn ->
      Instance.spec_request(ctx.zone, ctx.player, {:changes, packet})
      set = info(ctx).spec.sets[0]
      on_set = Enum.filter([@shred, @whiplash], &(&1 in Map.values(set.slots)))
      on_set == abilities and Enum.all?(abilities, &(Map.get(set.tiers, &1, 1) == @tier_4))
    end)

    ctx
  end

  # A foe `metres` ahead that faces the player and does not strike back.
  defp foe(ctx, metres) do
    creature =
      spawn_creature(ctx.world_id, ahead(@pos, 0.0, metres), level: 50, health: 50_000_000)

    Instance.update_creature(
      ctx.zone,
      creature,
      &(&1
        |> Map.put(:auto_attack, false)
        |> put_in([:entity, Access.key(:rotation)], {:math.pi(), 0.0, 0.0}))
    )

    view(creature, info(ctx).connection)
    Instance.set_target(ctx.zone, ctx.player, creature)
    Map.put(ctx, :creature, creature)
  end

  defp enter_stealth(ctx) do
    cast(ctx.zone, ctx.player, {:spell4, @stealth_on})
    eventually(fn -> stealthed?(ctx) end, 3_000, "stealth never applied")
    ctx
  end

  # One press or one click, and the packets of the next 1.5 s.
  defp strike(ctx, how, base) do
    Instance.change_vital(ctx.zone, ctx.player, @suit_power, 100)
    flush_sent()

    case how do
      :key -> cast(ctx.zone, ctx.player, base, ctx.creature)
      :click -> Instance.default_attack(ctx.zone, ctx.player)
    end

    collect(1_500, @id)
  end

  defp started(packets),
    do: for({:server_spell_start, data} <- packets, do: SpellPacketDecode.start(data).spell4_id)

  defp rows(packets) do
    for {:server_spell_go, data} <- packets,
        target <- SpellPacketDecode.go(data).targets,
        effect <- target.effects,
        effect.spell4_effect_id in @shred_rows,
        uniq: true,
        do: effect.spell4_effect_id
  end

  defp stealthed?(ctx), do: PlayerAuras.stealthed?(info(ctx))
  defp info(ctx), do: zone_state(ctx.zone).player_info[ctx.player]
end
