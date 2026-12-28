defmodule BezgelorWorld.Combat.FrenzyDeflectTest do
  @moduledoc """
  Stalker Frenzy's Tier 8 Defense (GitHub #2911), in a real zone instance. Text 514857: "Landing a hit
  on a foe grants a Defense: Increases Deflect Chance by $(eff=97831.data03pct) while channeling."
  Row 97831 is the one row of "Stalker - Frenzy - Deflect Buff" (Spell4 42872: UnitProperty2 101 by 12%,
  on its caster, with no duration). No row of Frenzy casts it. A Spell4's tier index is one more than
  the displayed tier: 9 is Tier 8.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{Caster, DesignedLinks}
  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 120_000

  @id 7_743
  @pos {1000.0, 10.0, 1000.0}
  @health 50_000_000
  @suit_power 8
  @deflect_chance 101

  @frenzy 23_699
  @damage 23_700
  @tier8 59_832
  @tier8_damage 59_840
  @tier7 59_831
  @defense 42_872
  # An ability that ends a running channel (Impale and Punish may be cast during one).
  @clone 38_973

  setup tags do
    packet_log()
    {zone, world_id} = start_zone()
    player = enter_player(zone, @id, class: 5, level: 50, position: @pos, health: 1_000_000)
    yaw = if tags[:behind], do: :math.pi(), else: 0.0
    creature = spawn_creature(world_id, ahead(@pos, yaw, 3.0), level: 50, health: @health)
    :ok = Instance.update_creature(zone, creature, &Map.put(&1, :auto_attack, false))
    view(creature, zone_state(zone).player_info[player].connection)
    Instance.change_vital(zone, player, @suit_power, 100)
    {:ok, zone: zone, player: player, creature: creature}
  end

  test "Tier 8: a landed hit gives 12% Deflect Chance until the channel ends", ctx do
    before = deflect(ctx)
    start(ctx, @tier8)
    eventually(fn -> defense?(ctx) end, 1_500, "a landed hit gave no Defense")
    assert channeling?(ctx, @tier8)
    assert hit?(ctx)
    assert_in_delta deflect(ctx) - before, 0.12, 0.0001

    # Every sample until the last pulse: it holds for as long as the channel runs, and no longer.
    assert held_while_channeling(ctx, 0) > 10
    eventually(fn -> not defense?(ctx) end, 300, "the Defense outlived the channel")
    assert_in_delta deflect(ctx), before, 0.0001

    # The last pulse's hit lands after the channel: it does not bring the Defense back.
    Process.sleep(600)
    refute defense?(ctx)
    assert_consistent(ctx.zone)
  end

  test "Tier 7 lands its hits and gives no Defense", ctx do
    start(ctx, @tier7)
    started = started(ctx, 3_200)
    assert hit?(ctx)
    refute @defense in started
    refute defense?(ctx)
  end

  @tag behind: true
  test "a Tier 8 channel that strikes nothing gives no Defense", ctx do
    start(ctx, @tier8)
    started = started(ctx, 3_200)
    assert @tier8 in started
    refute hit?(ctx)
    refute @defense in started
  end

  test "deflected hits give no Defense", ctx do
    :ok =
      Instance.update_creature(ctx.zone, ctx.creature, fn c ->
        put_in(c.entity.properties[@deflect_chance], 10.0)
      end)

    start(ctx, @tier8)
    started = started(ctx, 3_200)
    assert @tier8_damage in started
    refute hit?(ctx), "the creature did not deflect"
    refute @defense in started
  end

  test "the player stopping the channel ends the Defense at once", ctx do
    start(ctx, @tier8)
    eventually(fn -> defense?(ctx) end, 1_500, "a landed hit gave no Defense")
    Instance.stop_cast(ctx.zone, ctx.player, channel_id(ctx, @tier8))
    refute channeling?(ctx, @tier8)
    refute defense?(ctx)
    Process.sleep(600)
    refute defense?(ctx)
  end

  test "running out of Suit Power ends the Defense with the channel", ctx do
    left = zone_state(ctx.zone).player_info[ctx.player].vitals[@suit_power]
    Instance.change_vital(ctx.zone, ctx.player, @suit_power, 22 - left)
    start(ctx, @tier8)
    eventually(fn -> defense?(ctx) end, 1_500, "a landed hit gave no Defense")
    eventually(fn -> not channeling?(ctx, @tier8) end, 2_000, "the channel did not end early")
    refute defense?(ctx)
    Process.sleep(600)
    refute defense?(ctx)
  end

  test "the Stalker's death in the channel ends the Defense", ctx do
    start(ctx, @tier8)
    eventually(fn -> defense?(ctx) end, 1_500, "a landed hit gave no Defense")
    assert {:ok, :killed} = Instance.death_admin(ctx.zone, ctx.player, :kill)
    eventually(fn -> not defense?(ctx) end, 1_000, "the Defense outlived the Stalker")
    Process.sleep(600)
    refute defense?(ctx)
  end

  # The other ends of a cast, on the caster alone: each takes the Defense off.
  describe "a channel that ends early takes the Defense off:" do
    for {name, result} <- [{"crowd control", 0x101}, {"death", 0x39}, {"a change of world", 0x22}] do
      test name do
        {caster, _id} = running()
        {caster, actions} = Caster.interrupt(caster, unquote(result), unit(), 700)
        assert caster.pending == %{}
        assert removal() in actions
      end
    end

    test "another ability" do
      {caster, id} = running()
      {caster, actions} = Caster.cast(caster, %{spell4_id: @clone, tier: 1}, unit(), 700, world())
      refute is_map_key(caster.pending, id)
      assert removal() in actions
    end
  end

  # Spell4 59832 has no propertyFlags 0x200 (interrupted by movement).
  test "moving ends neither the channel nor the Defense" do
    {caster, id} = running()
    {caster, actions} = Caster.moved(caster, 1)
    assert is_map_key(caster.pending, id), "moving ended the channel"
    refute removal() in actions
  end

  test "the end of another tier's channel takes nothing off" do
    {caster, id} = running(@tier7)
    {_caster, actions} = Caster.stop(caster, id, unit(), 700)
    refute removal() in actions
  end

  test "a grant still waiting when its channel ends is not given" do
    {caster, id} = running()

    request = %{spell4_id: @defense, user_initiated: false, activate_root: id}
    {caster, _} = Caster.cast(caster, request, unit(), 700, world())
    [grant] = for {cast_id, %{spell4: %{id: @defense}}} <- caster.pending, do: cast_id

    # With the channel running it is put on ...
    {_, actions} = Caster.execute(caster, grant, unit(), 700, world())
    assert Enum.any?(actions, &match?({:apply_aura, 1, %{spell4_id: @defense}}, &1))

    # ... and with the channel stopped before it goes off, not.
    {stopped, _} = Caster.stop(caster, id, unit(), 700)
    {stopped, actions} = Caster.execute(stopped, grant, unit(), 700, world())
    refute List.keymember?(actions, :apply_aura, 0)
    refute is_map_key(stopped.pending, grant)
  end

  # A hit's cast keeps its ServerSpellFinish for the grant it gave. The channel can end between the hit
  # and the grant's own execution: the hit's cast must still finish, once.
  describe "a hit whose grant is dropped still gets its ServerSpellFinish, the channel ended by" do
    test "the player" do
      {caster, id, hit} = hit_with_grant_waiting()
      assert_hit_finishes(Caster.stop(caster, id, unit(), 700), id, hit)
    end

    test "the caster's own counter" do
      {caster, id, hit} = hit_with_grant_waiting()
      assert_hit_finishes(Caster.counter_own(caster, 0x101, unit(), 700), id, hit)
    end

    test "its last pulse" do
      {caster, id, hit} = hit_with_grant_waiting()
      assert_hit_finishes(run_out(caster, id, 1_000, []), id, hit)
    end
  end

  test "the link: the Tier 8 damage spell alone, held by the Tier 8 channel alone" do
    for tier <- 1..9 do
      {:ok, channel} = Store.get_spell4_for_tier(@frenzy, tier)
      {:ok, damage} = Store.get_spell4_for_tier(@damage, tier)
      expected = if tier == 9, do: [@defense], else: []
      assert DesignedLinks.on_hit(damage) == expected, "tier index #{tier}"
      assert DesignedLinks.on_hit(channel) == []
      assert DesignedLinks.while_channeling(channel) == expected, "tier index #{tier}"
      assert DesignedLinks.while_channeling(damage) == []
    end
  end

  test "the client data: 12% Deflect Chance on the caster with no duration of its own" do
    assert [%{id: 97_831, effectType: 11, targetFlags: 1, dataBits00: @deflect_chance} = row] =
             Store.get_spell4_effects(@defense)

    assert Map.get(row, :durationTime, 0) == 0
  end

  # Why the link is ours: the one Proxy row (effect type 26) that casts the Defense is that of "Frenzy -
  # Deflect Buff Proxy" (39657), and no Proxy row casts that.
  test "the client data: no row of Frenzy leads to the Defense" do
    casting = fn spell4_id ->
      for %{effectType: 26, dataBits00: ^spell4_id} = row <-
            Store.list_referencing(:spell4_effects, :dataBits00),
          do: {row.id, row.spellId}
    end

    assert casting.(@defense) == [{87_304, 39_657}]
    assert casting.(39_657) == []
  end

  defp start(ctx, spell4_id) do
    flush_sent()
    cast(ctx.zone, ctx.player, {:spell4, spell4_id}, ctx.creature)
    assert channeling?(ctx, spell4_id), "the channel did not start"
  end

  # Samples in which the channel ran, each with the Defense on.
  defp held_while_channeling(ctx, samples) do
    info = zone_state(ctx.zone).player_info[ctx.player]

    if pending(info.caster, @tier8) == [] do
      samples
    else
      assert held?(info), "the Defense went while the channel ran"
      Process.sleep(50)
      held_while_channeling(ctx, samples + 1)
    end
  end

  defp started(ctx, ms) do
    for {:server_spell_start, data} <- collect(ms, @id),
        start = SpellPacketDecode.start(data),
        start.caster_id == ctx.player,
        do: start.spell4_id
  end

  defp defense?(ctx), do: held?(zone_state(ctx.zone).player_info[ctx.player])
  defp held?(info), do: Enum.any?(Map.values(info[:auras] || %{}), &(&1.spell4_id == @defense))

  defp deflect(ctx) do
    world = Instance.spell_world(zone_state(ctx.zone))
    Map.get(world.unit.(ctx.player).properties, @deflect_chance, 0.0)
  end

  defp channeling?(ctx, spell4_id),
    do: pending(zone_state(ctx.zone).player_info[ctx.player].caster, spell4_id) != []

  defp channel_id(ctx, spell4_id),
    do: hd(pending(zone_state(ctx.zone).player_info[ctx.player].caster, spell4_id))

  defp pending(caster, spell4_id),
    do: for({id, %{spell4: %{id: ^spell4_id}}} <- caster.pending, do: id)

  defp hit?(ctx), do: creature(ctx.zone, ctx.creature).entity.health < @health

  defp removal, do: {:remove_auras, 1, {:spell4, @defense}, :removed, []}

  # A channel after its first two pulses.
  defp running(spell4_id \\ @tier8) do
    {caster, _} = Caster.cast(Caster.new(), %{spell4_id: spell4_id, tier: 1}, unit(), 0, world())
    [id] = Map.keys(caster.pending)
    {caster, _} = Caster.execute(caster, id, unit(), 0, world())
    {caster, actions} = Caster.execute(caster, id, unit(), 500, world())
    refute removal() in actions
    assert is_map_key(caster.pending, id)
    {caster, id}
  end

  # A running channel and a damage cast of it (`hit`) that has landed and is due to finish, but for the
  # Defense it gave, which waits for its own execution.
  defp hit_with_grant_waiting do
    {caster, id} = running()
    hit = 900_001

    request = %{
      spell4_id: @defense,
      user_initiated: false,
      activate_root: id,
      parent_cast_id: hit
    }

    entry = %{
      due: false,
      held: false,
      children: 0,
      parent: nil,
      aura_targets: [],
      impact_results: 0,
      on_hit: [request]
    }

    caster = put_in(caster.finishing[hit], entry)
    {caster, _} = Caster.cast_on_hit(caster, hit, unit(), 650)
    assert [_grant] = pending(caster, @defense)
    {caster, actions} = Caster.finish_due(caster, hit, fn _ -> :none end, 660)
    assert finishes(actions, hit) == 0, "the hit finished before the Defense it gave"
    {caster, id, hit}
  end

  defp assert_hit_finishes({caster, actions}, id, hit) do
    refute is_map_key(caster.pending, id)
    assert pending(caster, @defense) == []
    assert removal() in actions
    assert finishes(actions, hit) == 1, "the hit's cast got no ServerSpellFinish"
    refute is_map_key(Caster.finishing(caster), hit)
  end

  defp finishes(actions, cast_id) do
    finished =
      for {:to_all, :server_spell_finish, <<id::little-32, _::binary>>} <- actions, do: id

    Enum.count(finished, &(&1 == cast_id))
  end

  # The channel's pulses until its last.
  defp run_out(caster, id, now, actions) do
    if is_map_key(caster.pending, id) do
      assert now < 10_000, "the channel did not end"
      {caster, more} = Caster.execute(caster, id, unit(), now, world())
      run_out(caster, id, now + 500, actions ++ more)
    else
      {caster, actions}
    end
  end

  defp world do
    %{
      units_near: fn _, _ -> [] end,
      unit: fn _ -> nil end,
      random: fn _, _ -> 1 end,
      effect_id: fn -> System.unique_integer([:positive]) end
    }
  end

  defp unit do
    %{
      guid: 1,
      type: :player,
      position: @pos,
      rotation: {0.0, 0.0, 0.0},
      class: 5,
      level: 50,
      health: 1_000,
      max_health: 1_000,
      alive?: true,
      properties: %{},
      auras: [],
      vitals: %{@suit_power => 100.0}
    }
  end
end
