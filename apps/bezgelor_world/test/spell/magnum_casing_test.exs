defmodule BezgelorWorld.Spell.MagnumCasingTest do
  @moduledoc """
  Magnum's void casing (Spellslinger, Spell4Base 63078, Spell Surge 63193; issue 2911): caught, it halves what is left
  of Magnum's cooldown, and with Spell Surge it gives 20% damage for 7.5 s (text 767524). The casing is "Magnum -
  Recharge" (88041, surged 88308), which no client row
  casts: `Spell.DesignedLinks.casing/1`. In a real zone instance.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorCore.Telegraph
  alias BezgelorData.{Amps, Store}
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Spell.{AoeTargets, Caster, DesignedLinks, Vital}
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 120_000

  @pos {1000.0, 10.0, 1000.0}
  @id 7_801
  @ally 7_802
  @rival 7_803

  @magnum_base 63_078
  @magnum 88_040
  @magnum_surged 88_307
  @recharge 88_041
  @recharge_surged 88_308
  @marker 88_318
  @surge_buff 88_319
  @spell_surge 47_439
  @quick_draw 27_638
  # Dash Forward.
  @dash 25_295
  # Shock & Awe (Spellslinger AMP), its proc row on interrupting a foe, and Gate's stun.
  @shock_and_awe 279
  @interrupt_row 148_824
  @gate_stun 30_436
  @cooldown 35_000
  # The casing's flight: 10 m at 5 m/s, its spell's cast time.
  @flight 2_000

  setup do
    packet_log()
    {zone, world_id} = start_zone()
    player = enter_player(zone, @id, class: 7, level: 50, position: @pos, health: 1_000_000)
    creature = spawn_creature(world_id, ahead(@pos, 0.0, 8.0), health: 50_000_000, level: 50)
    {:ok, zone: zone, player: player, creature: creature}
  end

  test "the client's rows agree on the flight: 10 m, 5 m/s, a 2 s cast, a 2 m circle on the target" do
    for {recharge, missile} <- [{@recharge, 13_455}, {@recharge_surged, 13_504}] do
      {:ok, spell4} = Store.get(:spells, recharge)
      {:ok, base} = Store.get_spell4_base(spell4.base_spell_id)

      assert {base.parameterAEAngle, base.parameterAEMaxAngle} == {-150.0, 150.0}
      assert {base.parameterAEDistance, base.parameterAEMaxDistance} == {10.0, 10.0}
      assert {:ok, %{spell4ClientMissileId00: ^missile}} = Store.get(:spell4_missiles, recharge)
      assert Store.spell4_timing_missile(recharge).speedMps == 5
      assert spell4.cast_time == @flight

      assert [%{damageShapeEnum: 0, param00: 2.0, targetTypeFlags: 2}] =
               Store.get_spell4_telegraphs(recharge)
    end
  end

  test "caught, the casing takes half of the cooldown that is left, and gives no damage without Spell Surge",
       ctx do
    point = shoot(ctx)
    assert_in_delta Telegraph.distance(@pos, point), 10.0, 0.01
    before = left(ctx, @magnum)
    assert before > @cooldown - 1_500

    move(ctx.zone, ctx.player, point)
    landed(ctx)
    # Half of what was left at the catch, about 2 s after the shot.
    assert_in_delta left(ctx, @magnum), (@cooldown - @flight) / 2, 1_000
    refute aura?(ctx, @surge_buff)
    refute aura?(ctx, @marker), "the catch takes the marker off"
  end

  test "missed, it changes nothing", ctx do
    shoot(ctx)
    landed(ctx)
    assert_in_delta left(ctx, @magnum), @cooldown - @flight, 1_000
    refute aura?(ctx, @surge_buff)
  end

  test "it is caught where it lands, not where it was shot from: just outside the circle is a miss",
       ctx do
    {x, y, z} = shoot(ctx)
    # The 2 m circle and half of the player's hit radius.
    move(ctx.zone, ctx.player, {x + 4.0, y, z})
    landed(ctx)
    assert left(ctx, @magnum) > @cooldown - @flight - 1_000
  end

  test "with Spell Surge the catch also gives 20% damage for 7.5 s", ctx do
    surge(ctx)
    point = shoot(ctx, @recharge_surged)
    assert aura?(ctx, @marker)
    move(ctx.zone, ctx.player, point)
    landed(ctx)

    assert_in_delta left(ctx, @magnum_surged), (@cooldown - @flight) / 2, 1_000
    assert_in_delta left(ctx, @magnum), (@cooldown - @flight) / 2, 1_000
    eventually(fn -> aura?(ctx, @surge_buff) end)

    rows = for a <- auras(ctx), a.spell4_id == @surge_buff, do: a
    assert length(rows) == 3
    now = System.monotonic_time(:millisecond)
    for row <- rows, do: assert_in_delta(row.expires_at - now, 7_500, 1_000)
  end

  test "with Spell Surge a miss gives no damage", ctx do
    surge(ctx)
    shoot(ctx, @recharge_surged)
    landed(ctx)
    refute aura?(ctx, @surge_buff)
    assert_in_delta left(ctx, @magnum_surged), @cooldown - @flight, 1_000
  end

  test "the player's own dash does not stop the casing in the air", ctx do
    Instance.change_vital(ctx.zone, ctx.player, Vital.dash(), 200)
    point = shoot(ctx)
    flush_sent()

    # Dash Forward, whose SpellCounter row stops the dasher's own casts when it executes.
    Instance.mobility(ctx.zone, ctx.player, {:dash, 1})
    eventually(fn -> @dash in started(collect(50, @id)) end, 1_000, "the dash was not cast")
    eventually(fn -> not pending?(ctx, @dash) end, 1_000, "the dash never went off")
    assert casing_at(ctx) == point, "the dash stopped the casing"

    move(ctx.zone, ctx.player, point)
    landed(ctx)
    assert left(ctx, @magnum) < @cooldown / 2
  end

  test "another ability is cast while the casing is in the air, and does not stop it", ctx do
    point = shoot(ctx)
    quick_draw(ctx)
    assert casing_at(ctx) == point, "Quick Draw stopped the casing"

    move(ctx.zone, ctx.player, point)
    landed(ctx)
    assert left(ctx, @magnum) < @cooldown / 2
  end

  test "with only the casing in the air the shooter is casting nothing", ctx do
    shoot(ctx)
    caster = info(ctx).caster
    assert Caster.casting_spell4_id(caster) == 0
    refute Caster.under_way?(caster)
  end

  # Shock & Awe (Spellslinger AMP 279) row 148824: "Interrupting ... a foe", proc trigger 206.
  test "a stun while only the casing is in the air interrupts no cast, and stops the casing",
       ctx do
    rival = rival(ctx)
    point = shoot(ctx)
    move(ctx.zone, ctx.player, point)

    stun(ctx, rival)
    eventually(fn -> casing_at(ctx) == nil end, 500, "the stun did not stop the casing")
    assert interrupts(ctx, rival) == 0, "the casing in the air counted as an interrupted cast"

    # The shooter stands where it would have landed.
    Process.sleep(@flight + 300)
    assert left(ctx, @magnum) > @cooldown - 2 * @flight - 1_000
  end

  test "a stun that stops the shooter's own cast is an interrupt, casing in the air or not",
       ctx do
    rival = rival(ctx)
    shoot(ctx)
    quick_draw(ctx)
    assert casing_at(ctx), "the casing landed before the stun"

    stun(ctx, rival)
    eventually(fn -> interrupts(ctx, rival) == 1 end, 1_000, "Shock & Awe did not go off")
  end

  test "an ally in the circle who carries no marker is given nothing", ctx do
    ally = enter_player(ctx.zone, @ally, class: 7, level: 50, position: @pos, health: 1_000_000)
    other = %{ctx | player: ally}
    # The ally's Magnum runs from an earlier shot, whose casing is gone.
    until = System.monotonic_time(:millisecond) + 30_000
    update_info(other, &%{&1 | caster: %{&1.caster | cooldowns: %{@magnum => until}}})

    point = shoot(ctx)
    move(ctx.zone, ally, point)
    landed(ctx)
    assert left(other, @magnum) > 25_000
  end

  # The client's prerequisite 44293 asks for the marker, not for whose casing it is.
  test "another Spellslinger who carries a marker of their own can catch the casing", ctx do
    ally = enter_player(ctx.zone, @ally, class: 7, level: 50, position: @pos, health: 1_000_000)
    other = %{ctx | player: ally}
    until = System.monotonic_time(:millisecond) + 30_000
    update_info(other, &%{&1 | caster: %{&1.caster | cooldowns: %{@magnum => until}}})

    point = shoot(ctx)

    Instance.cast_spell(ctx.zone, ally, %{
      spell4_id: @marker,
      target_id: ally,
      user_initiated: false
    })

    eventually(fn -> aura?(other, @marker) end, 1_000, "no marker on the ally")
    move(ctx.zone, ally, point)
    landed(ctx)
    assert left(other, @magnum) < 15_000
    refute aura?(other, @marker)
    # The shooter, who stayed away, caught nothing.
    assert_in_delta left(ctx, @magnum), @cooldown - @flight, 1_000
  end

  test "every tier of Magnum throws its casing, normal and surged; no other ability does" do
    for tier <- 1..9, {base, recharge} <- [{63_078, @recharge}, {63_193, @recharge_surged}] do
      {:ok, spell4} = Store.get_spell4_for_tier(base, tier)
      assert %{recharge: ^recharge, marker: @marker} = DesignedLinks.casing(spell4)
    end

    {:ok, quick_draw} = Store.get_spell4_for_tier(@quick_draw, 1)
    assert DesignedLinks.casing(quick_draw) == nil
    # The casing does not throw another.
    {:ok, recharge} = Store.get(:spells, @recharge)
    assert DesignedLinks.casing(recharge) == nil
  end

  # The shared code asks these two questions of every spell (`Caster`, `AoeTargets`): only Magnum's rows get a yes.
  test "of all the client's spells only Magnum's eighteen throw a casing, and only its two casings are one" do
    spells = Store.list(:spells)
    assert length(spells) > 60_000

    assert spells |> Enum.filter(&DesignedLinks.casing/1) |> Enum.map(& &1.id) |> Enum.sort() ==
             Enum.sort([@magnum, @magnum_surged] ++ Enum.to_list(88_151..88_158) ++ Enum.to_list(88_309..88_316))

    assert spells |> Enum.filter(&DesignedLinks.casing?/1) |> Enum.map(& &1.id) |> Enum.sort() ==
             [@recharge, @recharge_surged]
  end

  test "it lands 10 m away, up to 150 degrees to either side of the way the shooter faces" do
    {:ok, recharge} = Store.get(:spells, @recharge)

    for yaw <- [0.0, 1.2, -2.5],
        {pick, degrees} <- [
          {fn low, _ -> low end, -150},
          {fn _, high -> high - 1 end, 150},
          {fn _, _ -> 0 end, 0}
        ] do
      point = DesignedLinks.casing_point(recharge, @pos, yaw, pick)
      assert_in_delta Telegraph.distance(@pos, point), 10.0, 0.001
      off = Telegraph.angle_to(@pos, point) - yaw - degrees * :math.pi() / 180
      assert_in_delta :math.sin(off), 0.0, 0.001
      assert_in_delta :math.cos(off), 1.0, 0.001
    end
  end

  test "only the casing reads the area's prerequisite for a player's cast" do
    unit = fn guid, auras ->
      %{guid: guid, type: :player, faction: 166, position: @pos, auras: auras, alive?: true}
    end

    caster = unit.(1, [])
    units = [unit.(2, []), unit.(3, [@marker])]
    {:ok, recharge} = Store.get(:spells, @recharge)

    taken = AoeTargets.limit(%{spell4: recharge}, caster, units, fn _, _ -> false end)
    assert Enum.map(taken, & &1.guid) == [3]
  end

  # -- the player ------------------------------------------------------------------------------

  # Press Magnum, as the client does by its base (under Spell Surge that casts the surged spell); the point the
  # casing `recharge` falls to.
  defp shoot(ctx, recharge \\ @recharge) do
    cast(ctx.zone, ctx.player, @magnum_base, ctx.creature)
    eventually(fn -> casing_at(ctx, [recharge]) end, 1_000, "no casing was thrown")
  end

  defp casing_at(ctx, ids \\ [@recharge, @recharge_surged]) do
    Enum.find_value(info(ctx).caster.pending, fn {_, cast} ->
      if cast.spell4.id in ids and cast.field_unit != nil, do: cast.ground_position
    end)
  end

  defp landed(ctx) do
    eventually(fn -> casing_at(ctx) == nil end, 4_000, "the casing never landed")
    zone_state(ctx.zone)
  end

  defp pending?(ctx, spell4_id),
    do: Enum.any?(info(ctx).caster.pending, fn {_, cast} -> cast.spell4.id == spell4_id end)

  # Press Quick Draw; it is under way (it waits for Magnum's global cooldown first).
  defp quick_draw(ctx) do
    {:ok, %{id: id}} = Store.get_spell4_for_tier(@quick_draw, 1)
    cast(ctx.zone, ctx.player, @quick_draw, ctx.creature, 2)
    eventually(fn -> pending?(ctx, id) end, 1_800, "Quick Draw was not cast")
    assert Caster.casting_spell4_id(info(ctx).caster) == id
  end

  # The Spell4 ids of the casts started (ServerSpellStart: uint32 cast id, then the Spell4 id in 18 bits).
  defp started(packets) do
    for {:server_spell_start, data} <- packets do
      {:ok, _id, reader} = PacketReader.read_uint32(PacketReader.new(data))
      {:ok, spell4_id, _reader} = PacketReader.read_bits(reader, 18)
      spell4_id
    end
  end

  # A Spellslinger of the other faction with Shock & Awe.
  defp rival(ctx) do
    rival =
      enter_player(ctx.zone, @rival, class: 7, level: 50, position: @pos, faction: 167)

    {:ok, %{spell4IdAugment: augment}} = Amps.get(@shock_and_awe)
    send(server(ctx), {:spec_auras, rival, [], [augment]})
    eventually(fn -> interrupts(ctx, rival) == 0 end, 5_000, "no Shock & Awe on the rival")
    rival
  end

  # How often the rival's "interrupted a foe" row went off, nil without the row.
  defp interrupts(ctx, rival) do
    Enum.find_value(auras(%{ctx | player: rival}), fn aura ->
      if aura[:effect_id] == @interrupt_row, do: aura.proc[:fired] || 0
    end)
  end

  # The rival's stun (Gate's) lands on the player.
  defp stun(ctx, rival) do
    aura = %{
      effect_unique_id: System.unique_integer([:positive]),
      effect_id: 0,
      spell4_id: @gate_stun,
      type: 4,
      cc_state: 0,
      caster_guid: rival,
      duration: 2_000,
      persistence: []
    }

    send(server(ctx), {:spell_impact, rival, ctx.player, [{:apply_aura, ctx.player, aura}], nil})
  end

  defp server(%{zone: {world_id, instance}}),
    do: GenServer.whereis(Instance.via_tuple(world_id, instance))

  defp surge(ctx) do
    Instance.change_vital(ctx.zone, ctx.player, 19, 100)

    Instance.cast_spell(ctx.zone, ctx.player, %{
      spell4_id: @spell_surge,
      target_id: ctx.player,
      user_initiated: false
    })

    eventually(fn -> aura?(ctx, @spell_surge) end)
  end

  # What is left of a cooldown, in ms. A spell without one is a failure, not a 0 (the clock may be negative).
  defp left(ctx, spell4_id) do
    cooldowns = info(ctx).caster.cooldowns
    assert is_map_key(cooldowns, spell4_id), "#{spell4_id} is not on cooldown"
    cooldowns[spell4_id] - System.monotonic_time(:millisecond)
  end

  defp info(ctx), do: zone_state(ctx.zone).player_info[ctx.player]
  defp auras(ctx), do: Map.values(Map.get(info(ctx), :auras) || %{})
  defp aura?(ctx, spell4_id), do: Enum.any?(auras(ctx), &(&1.spell4_id == spell4_id))

  defp update_info(ctx, fun),
    do: :sys.replace_state(server(ctx), &update_in(&1.player_info[ctx.player], fun))
end
