defmodule BezgelorWorld.Spell.DematerializeT4Test do
  @moduledoc """
  GitHub #2588 and #2911: the Medic's Dematerialize (Spell4Base 25735) at Tier 4 purged and built no Actuator.

  Client data: text 512951, "Purging a buff builds $(eff=124105.data02rawInt) Actuator", the one row of
  "Dematerialize - T4 Purge/Actuator" (52498: +1 of vital 6 on its caster). "Dematerialize - T4 Proc"
  (79746, row 210233) casts it on trigger 27 (the holder's spell landed) of the purge 79747, once in its 500 ms.
  No client row casts 79746. Dematerialize proxies 79747 at each foe under a buff that can be dispelled
  (Prerequisite 24119). Tier index 5 is Tier 4, 9 is Tier 8.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Store
  alias BezgelorProtocol.Packets.World.ClientRequestActionSetChanges
  alias BezgelorWorld.Ability.{Loadout, Persistence}
  alias BezgelorWorld.Spell.{Auras, DesignedLinks, Procs}
  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.Instance

  @position {1000.0, 10.0, 1000.0}
  @health 50_000_000

  @dematerialize 25_735
  @listener 79_746
  @purge 79_747
  @add_actuator 52_498
  @actuators 6

  # Spell4s of spellClass 36 (buffs that can be dispelled) and 37 (one that cannot).
  @buffs [4, 157, 188]
  @lasting_buff 110

  test "Tier 4: a purge builds one Actuator" do
    ctx = fight(4_961, 5, [[hd(@buffs)]])
    starts = press(ctx)

    assert buffs(ctx) == [0], "the buff was not purged"
    assert count(starts, @listener) == 1, inspect(starts)
    assert count(starts, @add_actuator) == 1, inspect(starts)
    assert actuators(ctx) == 1
  end

  test "Tier 8 keeps it" do
    ctx = fight(4_962, 9, [[hd(@buffs)]])
    starts = press(ctx)

    assert count(starts, @add_actuator) == 1, inspect(starts)
    assert actuators(ctx) == 1
  end

  test "Tier 4: two buffs from each of two foes still build one" do
    ctx = fight(4_963, 5, [@buffs, @buffs])
    starts = press(ctx)

    assert buffs(ctx) == [1, 1], "two buffs go from each foe"
    assert count(starts, @purge) == 2, inspect(starts)
    assert count(starts, @add_actuator) == 1, inspect(starts)
    assert actuators(ctx) == 1
  end

  test "Tier 3 purges and builds none" do
    ctx = fight(4_964, 4, [[hd(@buffs)]])
    starts = press(ctx)

    assert buffs(ctx) == [0], "the buff was not purged"
    assert count(starts, @listener) == 0, inspect(starts)
    assert count(starts, @add_actuator) == 0, inspect(starts)
    assert actuators(ctx) == 0
  end

  test "Tier 4: a hit with nothing to purge builds none" do
    for {id, theirs} <- [{4_965, []}, {4_966, [@lasting_buff]}] do
      ctx = fight(id, 5, [theirs])
      starts = press(ctx)

      assert creature(ctx.zone, hd(ctx.foes)).entity.health < @health, "Dematerialize did not hit"
      assert count(starts, @listener) == 1, inspect(starts)
      assert count(starts, @add_actuator) == 0, "under #{inspect(theirs)}: #{inspect(starts)}"
      assert actuators(ctx) == 0
    end
  end

  test "the listener goes on from tier index 5 up" do
    for tier <- 1..9 do
      {:ok, spell4} = Store.get_spell4_for_tier(@dematerialize, tier)
      expected = if tier >= 5, do: [@listener], else: []
      assert DesignedLinks.on_start(spell4) == expected, "tier index #{tier}"
    end
  end

  # -- the listener alone ------------------------------------------------------------------------

  @me 0x2000_0001
  @foe 0x4000_0001

  test "the listener answers Dematerialize's purge only, once in 500 ms" do
    auras = proc_aura(@listener, 210_233)

    assert {auras, _, [{@me, %{spell4_id: @add_actuator}}]} =
             fire(auras, :purge_landed, @purge, 0)

    assert {_, _, []} = fire(auras, :purge_landed, @purge, 499)
    assert {_, _, [_]} = fire(auras, :purge_landed, @purge, 500)

    fresh = proc_aura(@listener, 210_233)
    # Arcane Shock's purge, and a hit and a heal in place of a purge.
    assert {_, _, []} = fire(fresh, :purge_landed, 46_160, 0)
    assert {_, _, []} = fire(fresh, :spell_landed, @purge, 0)
    assert {_, _, []} = fire(fresh, :heal_landed, @purge, 0)
  end

  test "a purge sets off no other listener on trigger 27" do
    # Shrapnel Rounds with its spell filter dropped, so that only the event can keep it still.
    auras = proc_aura(43_095, 98_456, nil)

    assert {_, _, [_]} = fire(auras, :spell_landed, @purge, 0)
    assert {_, _, []} = fire(auras, :purge_landed, @purge, 0)
  end

  defp proc_aura(spell4_id, effect_id, filter \\ {1, @purge}) do
    proc = %{
      trigger: 27,
      spell4_id: @add_actuator,
      chance: 1.0,
      target: 12,
      cooldown_ms: 500,
      times: 1,
      filter: filter
    }

    aura = %{
      effect_unique_id: 1,
      spell4_id: spell4_id,
      effect_id: effect_id,
      caster_guid: @me,
      duration: 60_000,
      proc: proc
    }

    {auras, _events} = Auras.add(%{}, aura, 0)
    auras
  end

  defp fire(auras, event, source, now),
    do:
      Procs.fire(auras, event, @me, @foe, now,
        source: %{spell4_id: source, root_spell4_id: source}
      )

  # -- the fight ---------------------------------------------------------------------------------

  # A Medic with Dematerialize at tier index `tier`, in combat with no Actuators, and a foe under each
  # list of `buffs`, in its telegraph.
  defp fight(id, tier, buffs) do
    Persistence.reset(id)
    on_exit(fn -> Persistence.reset(id) end)
    {zone, world} = start_zone()
    medic = enter_player(zone, id, class: 4, level: 50, position: @position, health: 1_000_000)

    changes = %ClientRequestActionSetChanges{
      actions: [@dematerialize],
      action_set_index: 0,
      action_tiers: [{@dematerialize, tier}]
    }

    Instance.spec_request(zone, medic, {:changes, changes})
    assert Loadout.tier(zone_state(zone).player_info[medic].spec, @dematerialize) == tier

    foes =
      for {spells, n} <- Enum.with_index(buffs) do
        foe =
          spawn_creature(world, ahead(@position, 0.0, 3.0 + 2 * n), health: @health, level: 50)

        :ok =
          Instance.update_creature(
            zone,
            foe,
            &(&1 |> Map.put(:auto_attack, false) |> with_auras(spells))
          )

        foe
      end

    ctx = %{zone: zone, id: id, medic: medic, foes: foes}
    # Actuators come back out of combat, so the fight starts before they are taken away.
    for foe <- foes, do: :ok = Instance.creature_enter_combat(zone, foe, medic)
    eventually(fn -> in_combat?(ctx) end)
    Instance.change_vital(zone, medic, @actuators, -10)
    assert actuators(ctx) == 0
    ctx
  end

  defp with_auras(holder, spells) do
    now = System.monotonic_time(:millisecond)

    auras =
      for {spell4_id, n} <- Enum.with_index(spells), reduce: Map.get(holder, :auras) || %{} do
        auras ->
          aura = %{
            effect_unique_id: 9_000_001 + n,
            spell4_id: spell4_id,
            caster_guid: 1,
            duration: 60_000,
            effect_id: 0,
            stacks: 1
          }

          {auras, _events} = Auras.add(auras, aura, now)
          auras
      end

    Map.put(holder, :auras, auras)
  end

  # Press Dematerialize and return the Spell4 ids of the casts the Medic started, oldest first.
  defp press(ctx) do
    flush_sent()
    cast(ctx.zone, ctx.medic, @dematerialize, hd(ctx.foes), 1)

    for {:server_spell_start, bytes} <- collect(1_500, ctx.id),
        start = SpellPacketDecode.start(bytes),
        start.caster_id == ctx.medic,
        do: start.spell4_id
  end

  defp count(starts, spell4_id), do: Enum.count(starts, &(&1 == spell4_id))

  # How many of the buffs that can be dispelled each foe still has.
  defp buffs(ctx) do
    for foe <- ctx.foes do
      auras = Map.get(creature(ctx.zone, foe), :auras) || %{}
      Enum.count(Map.values(auras), &(&1.spell4_id in @buffs))
    end
  end

  defp in_combat?(ctx), do: MapSet.member?(zone_state(ctx.zone).players_in_combat, ctx.medic)

  # Read in combat only: out of it regeneration could pass for a built Actuator.
  defp actuators(ctx) do
    actuators = Instance.spell_state(ctx.zone, ctx.medic).vitals[@actuators]
    assert in_combat?(ctx), "the Medic left combat, where Actuators regenerate"
    actuators
  end
end
