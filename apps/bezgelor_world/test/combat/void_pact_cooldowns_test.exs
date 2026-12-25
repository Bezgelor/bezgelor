defmodule BezgelorWorld.Combat.VoidPactCooldownsTest do
  @moduledoc """
  Void Pact's Tier 4, in a real zone instance (GitHub #2911, #990). Text 508353: "Reduce your active
  Assault and Support ability cooldowns by `$(eff=177231.data03pctSub)`", a row of "Spellslinger - Void
  Pact - CDR" (Spell4 70075): ModifySpellCooldown x 0.5 on spell groups 559 (Assault) and 560 (Support).
  No client row casts 70075 (`Spell.DesignedLinks.on_finish/1`).

  The cooldowns are read from the caster's own timers, apart from the Empower that every tier gives. A
  Spell4's tier index is one more than the displayed tier: 5 is Tier 4, 9 is Tier 8.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Store
  alias BezgelorDb.ActionSets
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Ability.Persistence
  alias BezgelorWorld.Group.Manager, as: Groups
  alias BezgelorWorld.Spell.DesignedLinks
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 120_000

  @id 7_934
  @ally_id 7_935
  @pos {1000.0, 10.0, 1000.0}

  @void_pact 34_372
  @void_pact_amp 254
  @reduction 70_075
  # The Empower of each tier index.
  @empower %{4 => 59_539, 5 => 59_540, 9 => 59_544}

  # Flame Burst (Assault), Sustain (Support) and Gate (Utility), with the shared timers of the first two.
  @flame_burst_base 30_666
  @flame_burst 46_690
  @crit_fluff 69_706
  @sustain 43_326
  @gate 34_355
  @shared %{@flame_burst => 173, @sustain => 162}

  setup do
    previous = Application.fetch_env(:bezgelor_world, :ability_store)
    Application.put_env(:bezgelor_world, :ability_store, :memory)
    Persistence.reset(@id)

    on_exit(fn ->
      Persistence.reset(@id)

      case previous do
        {:ok, value} -> Application.put_env(:bezgelor_world, :ability_store, value)
        :error -> Application.delete_env(:bezgelor_world, :ability_store)
      end
    end)

    packet_log()
    :ok
  end

  test "the client's rows: Assault and Support by half, Void Pact and Gate in neither group" do
    rows = Store.get_spell4_effects(@reduction)

    # 1_056_964_608 is the float 0.5.
    assert Enum.map(
             rows,
             &{&1.effectType, &1.targetFlags, &1.dataBits00, &1.dataBits01, &1.dataBits02,
              &1.dataBits03}
           ) ==
             [{73, 1, 2, 559, 1, 1_056_964_608}, {73, 1, 2, 560, 1, 1_056_964_608}]

    assert reduced_groups(@flame_burst) == [559]
    assert reduced_groups(@sustain) == [560]
    assert reduced_groups(@gate) == []

    for tier <- 1..9 do
      {:ok, %{id: id}} = Store.get_spell4_for_tier(@void_pact, tier)
      assert reduced_groups(id) == []
    end
  end

  for {name, tier, own_cooldown} <- [{"Tier 4", 5, 15_000}, {"Tier 8", 9, 10_000}] do
    test "#{name} halves the running Assault and Support cooldowns, once, and no other" do
      ctx = spellslinger(unquote(tier))
      before = prime(ctx, @id)
      sent = press(ctx, 1)
      pact = pact(unquote(tier))

      assert Enum.count(started(sent), &(&1 == @reduction)) == 1
      now = now()
      caster = info(ctx, ctx.player).caster

      for id <- [@flame_burst, @sustain] do
        # Half of what was left at the press, up to a second ago.
        assert_in_delta caster.cooldowns[id] - now, div(before.cooldowns[id] - now, 2), 1_000
        {^id, until} = caster.shared_cooldowns[@shared[id]]
        assert_in_delta until, caster.cooldowns[id], 5
      end

      assert caster.cooldowns[@gate] == before.cooldowns[@gate]
      assert_in_delta caster.cooldowns[pact] - now, unquote(own_cooldown), 1_500

      # The client is told the new times, and nothing of Gate's.
      told = for {:server_spell_cooldown_start, data} <- sent, do: cooldown_of(data)
      assert_in_delta last(told, @flame_burst), 30_000, 500
      assert_in_delta last(told, @sustain), 20_000, 500
      assert last(told, @gate) == nil

      # Pressed again, Void Pact is on cooldown and reduces nothing.
      assert started(press(ctx, 2)) == []
      assert info(ctx, ctx.player).caster.cooldowns == caster.cooldowns
    end
  end

  test "Tier 3 gives the Empower and leaves every cooldown alone" do
    ctx = spellslinger(4)
    before = prime(ctx, @id)
    sent = press(ctx, 1)
    assert pact(4) in started(sent)
    refute @reduction in started(sent)
    assert aura?(ctx, ctx.player, @empower[4])
    assert_unchanged(ctx, ctx.player, before)
  end

  test "Tier 4's Empower alone leaves every cooldown alone" do
    ctx = spellslinger(5)
    before = prime(ctx, @id)
    server_cast(ctx, @empower[5])
    assert_unchanged(ctx, ctx.player, before)
  end

  test "a party member gets the Empower and keeps their cooldowns" do
    ctx = spellslinger(5)

    ally =
      enter_player(ctx.zone, @ally_id,
        class: 7,
        level: 50,
        position: ahead(@pos, 0.0, 3.0),
        health: 1_000_000
      )

    group_up()
    prime(ctx, @id)
    before = prime(ctx, @ally_id)
    assert @reduction in started(press(ctx, 1))
    eventually(fn -> aura?(ctx, ally, @empower[5]) end)
    assert_unchanged(ctx, ally, before)
  end

  test "a cooldown a real press started is halved, and one started afterwards runs in full" do
    ctx = spellslinger(5)
    foe = spawn_creature(ctx.world, ahead(@pos, 0.0, 8.0), level: 50, health: 50_000_000)
    Instance.set_target(ctx.zone, ctx.player, foe)
    burst(ctx, foe, 1)
    until = eventually(fn -> info(ctx, ctx.player).caster.cooldowns[@flame_burst] end)
    assert_in_delta until - now(), 8_000, 500

    press(ctx, 2, 300)
    left = info(ctx, ctx.player).caster.cooldowns[@flame_burst] - now()
    assert left < 4_000, "Flame Burst still has #{left} ms"

    eventually(fn -> info(ctx, ctx.player).caster.cooldowns[@flame_burst] <= now() end)
    burst(ctx, foe, 3)

    eventually(fn ->
      left = info(ctx, ctx.player).caster.cooldowns[@flame_burst] - now()
      left > 7_000
    end)
  end

  test "the reduction is linked from Tier 4 up, to Void Pact alone" do
    for tier <- 1..9 do
      {:ok, spell4} = Store.get_spell4_for_tier(@void_pact, tier)
      expected = if tier >= 5, do: [@reduction], else: []
      assert DesignedLinks.on_finish(spell4) == expected, "tier index #{tier}"
      assert DesignedLinks.reachable(spell4) == expected, "tier index #{tier}"
    end

    for id <- [@reduction, @flame_burst, @sustain, @gate | Map.values(@empower)] do
      {:ok, spell4} = Store.get(:spells, id)
      refute @reduction in DesignedLinks.reachable(spell4), "linked from #{id}"
    end
  end

  # -- the players -----------------------------------------------------------------------------

  defp spellslinger(tier) do
    set = %{
      ActionSets.empty_set()
      | slots: %{0 => @void_pact, 1 => @flame_burst_base},
        tiers: %{@void_pact => tier},
        amps: [@void_pact_amp]
    }

    :ok = Persistence.save(@id, %{ActionSets.new_state() | sets: %{0 => set}})
    {zone, world} = start_zone()
    player = enter_player(zone, @id, class: 7, level: 50, position: @pos, health: 1_000_000)
    ctx = %{zone: zone, world: world, player: player}
    loaded = eventually(fn -> info(ctx, player)[:spec] end).sets[0]
    assert loaded.slots[0] == @void_pact and loaded.tiers[@void_pact] == tier
    ctx
  end

  defp group_up do
    Groups.request(:invite, [@id, "Fighter#{@ally_id}", now()])
    Groups.sync()
    group = Groups.group_id(@id)
    Groups.request(:invite_response, [@ally_id, group, true])
    Groups.sync()
    assert group != nil and Groups.group_id(@ally_id) == group

    on_exit(fn ->
      Groups.request(:leave, [@id, group, true])
      Groups.sync()
    end)
  end

  # Running cooldowns of an Assault, a Support and a Utility ability; returns the caster's timers.
  defp prime(ctx, id) do
    guid = BezgelorCore.EntityId.player(id)
    now = now()
    cooldowns = %{@flame_burst => now + 60_000, @sustain => now + 40_000, @gate => now + 50_000}
    shared = Map.new(@shared, fn {spell4, group} -> {group, {spell4, cooldowns[spell4]}} end)
    timers = %{cooldowns: cooldowns, shared_cooldowns: shared}
    {world, instance} = ctx.zone

    :sys.replace_state(Instance.via_tuple(world, instance), fn state ->
      update_in(state.player_info[guid].caster, &Map.merge(&1, timers))
    end)

    timers
  end

  defp press(ctx, n, ms \\ 700) do
    flush_sent()
    cast(ctx.zone, ctx.player, @void_pact, ctx.player, n)
    collect(ms, @id)
  end

  # Press Flame Burst, made usable as a critical hit does (69706, "Crit Fluff").
  defp burst(ctx, foe, n) do
    server_cast(ctx, @crit_fluff)
    cast(ctx.zone, ctx.player, @flame_burst_base, foe, n)
  end

  defp server_cast(ctx, spell4_id) do
    Instance.cast_spell(ctx.zone, ctx.player, %{
      spell4_id: spell4_id,
      target_id: ctx.player,
      user_initiated: false
    })

    eventually(fn -> aura?(ctx, ctx.player, spell4_id) end)
  end

  defp assert_unchanged(ctx, guid, before) do
    caster = info(ctx, guid).caster
    assert Map.take(caster.cooldowns, Map.keys(before.cooldowns)) == before.cooldowns

    assert Map.take(caster.shared_cooldowns, Map.keys(before.shared_cooldowns)) ==
             before.shared_cooldowns
  end

  defp info(ctx, guid), do: zone_state(ctx.zone).player_info[guid]
  defp now, do: System.monotonic_time(:millisecond)

  defp aura?(ctx, guid, spell4_id),
    do:
      Enum.any?(Map.values(Map.get(info(ctx, guid), :auras) || %{}), &(&1.spell4_id == spell4_id))

  defp pact(tier) do
    {:ok, %{id: id}} = Store.get_spell4_for_tier(@void_pact, tier)
    id
  end

  defp reduced_groups(spell4_id),
    do: Enum.filter(Store.get_spell4_groups(spell4_id), &(&1 in [559, 560]))

  # -- the packets -----------------------------------------------------------------------------

  defp started(sent), do: for({:server_spell_start, data} <- sent, do: start_of(data))

  defp last(told, spell4_id) do
    told |> Enum.filter(&(elem(&1, 0) == spell4_id)) |> List.last({nil, nil}) |> elem(1)
  end

  defp start_of(data) do
    {:ok, _id, r} = data |> PacketReader.new() |> PacketReader.read_uint32()
    {:ok, spell4, _} = PacketReader.read_bits(r, 18)
    spell4
  end

  defp cooldown_of(data) do
    {:ok, _type, r} = data |> PacketReader.new() |> PacketReader.read_bits(3)
    {:ok, source, r} = PacketReader.read_bits(r, 18)
    {:ok, _id, r} = PacketReader.read_uint32(r)
    {:ok, ms, _} = PacketReader.read_uint32(r)
    {source, ms}
  end
end
