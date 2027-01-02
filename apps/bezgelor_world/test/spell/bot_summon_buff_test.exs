defmodule BezgelorWorld.Spell.BotSummonBuffTest do
  @moduledoc """
  The displayed Tier 4 of an Engineer's bot gives the Engineer and the bot a buff for as long as
  the bot is out (`Spell.DesignedLinks.bot_buff/1`). The client's texts name the spells, and no
  Spell4Effects row of a summon casts them:

    * Artillerybot, text 491666: "Grant yourself and your Artillerybot an Empower.
      $(spell=56265.cTooltip)" (Multi-Hit Severity, property 112).
    * Bruiserbot, text 491706: "Grant yourself and $(spell=56313) a $(spell=56308.cTooltip)"
      (Glance Mitigation, property 195).
    * Repairbot, text 491774: "Grant yourself and Repairbot increased Shield Mitigation by
      $(eff=133304.data03pct)" (133304 is the row of 55852, property 175).
    * Diminisherbot, text 491785: "Grant yourself and Diminisherbot a Boost: Increases Maximum Health
      by $(eff=133729.data02pctAdd)" (133729 is the row of 56022, property 7 times 1.05).

  Displayed Tier N is Spell4 tier index N + 1.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Store
  alias BezgelorProtocol.PacketReader
  alias BezgelorProtocol.Packets.World.ClientRequestActionSetChanges
  alias BezgelorWorld.Spell.Prerequisite
  alias BezgelorWorld.Zone.{Creatures, Pets}

  # {name, Spell4Base, displayed tiers 3, 4, 5 and 8, buff, property}
  @bots [
    {"Artillerybot", 27_002, {56_251, 56_252, 56_253, 56_256}, 56_265, 112},
    {"Bruiserbot", 27_082, {56_312, 56_313, 56_314, 56_317}, 56_308, 195},
    {"Repairbot", 26_998, {55_824, 55_825, 55_826, 55_829}, 55_852, 175},
    {"Diminisherbot", 27_021, {56_019, 56_024, 56_025, 56_028}, 56_022, 7}
  ]
  @buffs for {_, _, _, buff, _} <- @bots, do: buff
  @artillerybot_t4 56_252
  @artillerybot_t3 56_251
  @empower 56_265
  @bruiserbot_t4 56_313
  @defense 56_308
  @diminisherbot_t3 56_019
  @diminisherbot_t4 56_024
  @boost 56_022
  @max_health 7
  @bot_limiter 56_487
  # The Disruptor Bot and the old Repair Bot.
  @retired_summons [34_428, 35_655]

  setup do
    saved = Application.get_env(:bezgelor_world, :ability_store)
    Application.put_env(:bezgelor_world, :ability_store, :memory)

    on_exit(fn ->
      if saved == nil,
        do: Application.delete_env(:bezgelor_world, :ability_store),
        else: Application.put_env(:bezgelor_world, :ability_store, saved)
    end)

    zone = start_zone()
    id = 7_800 + System.unique_integer([:positive])
    guid = enter(zone, connection(), id: id, character: [class: 2, level: 50])
    %{zone: zone, guid: guid}
  end

  for {name, base, {t3, t4, t5, t8}, buff, property} <- @bots do
    describe name do
      test "the client's rows: the ranks, and a lasting buff on its own caster" do
        for {tier_index, id} <- [
              {4, unquote(t3)},
              {5, unquote(t4)},
              {6, unquote(t5)},
              {9, unquote(t8)}
            ] do
          assert {:ok, %{base_spell_id: unquote(base), tier_index: ^tier_index}} =
                   Store.get(:spells, id)
        end

        assert [%{targetFlags: 1, effectType: 11, flags: 2, dataBits00: unquote(property)} = row] =
                 Store.get_spell4_effects(unquote(buff))

        assert Map.get(row, :durationTime, 0) == 0
      end

      # The zone's two casts skip the cast prerequisite, as all triggered casts do. The buff's asks
      # only that its caster is under neither retired summon, so skipping it changes nothing.
      test "the buff's cast prerequisite only refuses the two retired bot summons" do
        assert %{prerequisiteIdCasterCast: id} = Store.get_spell4_casting(unquote(buff))
        assert Prerequisite.handled?(id)
        assert Prerequisite.met?(id, %{auras: [unquote(t4), unquote(buff), @bot_limiter]})

        for retired <- @retired_summons do
          assert {:ok, %{description: "[DEPRECATED] Engineer - Pet Summon" <> _}} =
                   Store.get(:spells, retired)

          refute Prerequisite.met?(id, %{auras: [retired]})
        end
      end

      test "Tier 4 buffs the Engineer and the bot; dismissing the bot ends it", %{
        zone: zone,
        guid: guid
      } do
        bot = summon(zone, guid, unquote(t4))
        assert_buffs(zone, guid, bot, [unquote(buff)])
        assert {base, value} = await_property(guid, unquote(property))
        assert value > base

        dismiss(zone, guid)
        assert buffs(zone, guid) == []
        assert Instance.get_creature(zone, bot) == nil
        # The client is told the property is back to what it was.
        assert {base, base} == await_property(guid, unquote(property))
      end

      test "Tier 3 gives nothing; Tiers 5 and 8 keep the Tier 4 buff", %{zone: zone, guid: guid} do
        bot = summon(zone, guid, unquote(t3))
        assert_buffs(zone, guid, bot, [])

        for spell <- [unquote(t5), unquote(t8)] do
          await_ready(zone, guid)
          bot = summon(zone, guid, spell)
          assert_buffs(zone, guid, bot, [unquote(buff)])
        end
      end
    end
  end

  describe "the Diminisherbot's Boost" do
    test "the client's row: maximum health times 1.05, and no effect row names the spell" do
      assert [%{id: 133_729, dataBits00: @max_health, dataBits02: bits}] =
               Store.get_spell4_effects(@boost)

      assert <<multiplier::float-32>> = <<bits::32>>
      assert_in_delta multiplier, 1.05, 0.0001

      # Proxy (26) and PetCastSpell (111): the rows that name a spell to cast.
      refute Enum.any?(Store.list(:spell4_effects), fn row ->
               (row[:effectType] == 26 and row[:dataBits00] == @boost) or
                 (row[:effectType] == 111 and row[:dataBits01] == @boost)
             end)
    end

    test "raises the maximum health of the Engineer and the bot by 5% until the bot goes",
         %{zone: zone, guid: guid} do
      {_, base} = health(zone, guid)
      boosted = boosted(base)

      bot = summon(zone, guid, @diminisherbot_t4)
      assert_buffs(zone, guid, bot, [@boost])
      assert {_, ^boosted} = health(zone, guid)
      assert {_, ^boosted} = health(zone, bot)

      # Both units' maximum is told to the client.
      assert {told_base, told} = await_property(guid, @max_health)
      assert {trunc(told_base), trunc(told)} == {base, boosted}
      assert {told_base, told} = await_property(bot, @max_health)
      assert {trunc(told_base), trunc(told)} == {base, boosted}

      # Out of combat both fill up to it, and the Engineer comes back down when the bot goes.
      assert eventually(fn -> health(zone, bot) == {boosted, boosted} end, 5_000)
      assert eventually(fn -> elem(health(zone, guid), 0) > base end, 5_000)
      dismiss(zone, guid)
      assert eventually(fn -> health(zone, guid) == {base, base} end, 2_000)
    end

    test "Tier 3, and the Tier 4 of another bot, leave maximum health alone",
         %{zone: zone, guid: guid} do
      {_, base} = health(zone, guid)

      for {spell, buffs} <- [{@diminisherbot_t3, []}, {@artillerybot_t4, [@empower]}] do
        bot = summon(zone, guid, spell)
        assert_buffs(zone, guid, bot, buffs)
        assert {_, ^base} = health(zone, guid)
        assert {_, ^base} = health(zone, bot)
        dismiss(zone, guid)
        await_ready(zone, guid)
      end
    end

    test "a bot summoned over the old one gives 5%, not 5% on top of the old one's",
         %{zone: zone, guid: guid} do
      {_, base} = health(zone, guid)
      first = summon(zone, guid, @diminisherbot_t4)
      assert_buffs(zone, guid, first, [@boost])
      await_ready(zone, guid)

      second = summon(zone, guid, @diminisherbot_t4)
      assert second != first
      assert_buffs(zone, guid, second, [@boost])
      assert {_, max} = health(zone, guid)
      assert max == boosted(base)
      assert {_, max} = health(zone, second)
      assert max == boosted(base)
      await_ready(zone, guid)

      # A Tier 3 one in its place has the maximum the Engineer has without the Boost.
      third = summon(zone, guid, @diminisherbot_t3)
      assert_buffs(zone, guid, third, [])
      assert {_, ^base} = health(zone, guid)
      assert {_, ^base} = health(zone, third)
    end

    test "beside another Tier 4 bot it raises its own maximum and the Engineer's, not the other's",
         %{zone: zone, guid: guid} do
      {_, base} = health(zone, guid)
      boosted = boosted(base)
      artillery = summon(zone, guid, @artillerybot_t4)
      diminisher = summon(zone, guid, @diminisherbot_t4)

      assert eventually(fn -> buffs(zone, guid) == [{@empower, 1}, {@boost, 1}] end, 2_000)
      assert eventually(fn -> buffs(zone, diminisher) == [{@boost, 1}] end, 2_000)
      assert {_, ^boosted} = health(zone, guid)
      assert {_, ^boosted} = health(zone, diminisher)
      assert {_, ^base} = health(zone, artillery)

      {world, instance} = zone

      :sys.replace_state(
        Instance.via_tuple(world, instance),
        &Pets.dismiss_spell(&1, guid, @diminisherbot_t4)
      )

      assert buffs(zone, guid) == [{@empower, 1}]
      assert {_, ^base} = health(zone, guid)
      assert {_, ^base} = health(zone, artillery)
    end

    test "the bot's maximum comes back down when its Boost is taken off", %{
      zone: zone,
      guid: guid
    } do
      {_, base} = health(zone, guid)
      bot = summon(zone, guid, @diminisherbot_t4)
      assert_buffs(zone, guid, bot, [@boost])
      boosted = boosted(base)
      assert eventually(fn -> health(zone, bot) == {boosted, boosted} end, 5_000)

      {world, instance} = zone

      :sys.replace_state(Instance.via_tuple(world, instance), fn state ->
        update_in(
          state.zone_creatures,
          &Creatures.remove_auras(&1, bot, fn aura -> aura.spell4_id == @boost end, :removed)
        )
      end)

      assert health(zone, bot) == {base, base}
      assert {_, ^boosted} = health(zone, guid)
    end
  end

  test "summoning again replaces the buff and does not stack it", %{zone: zone, guid: guid} do
    first = summon(zone, guid, @artillerybot_t4)
    assert_buffs(zone, guid, first, [@empower])
    await_ready(zone, guid)

    second = summon(zone, guid, @artillerybot_t4)
    assert second != first
    assert_buffs(zone, guid, second, [@empower])

    dismiss(zone, guid)
    assert buffs(zone, guid) == []
    await_ready(zone, guid)

    third = summon(zone, guid, @artillerybot_t4)
    assert_buffs(zone, guid, third, [@empower])
  end

  test "a Tier 3 bot that replaces a Tier 4 one ends the buff", %{zone: zone, guid: guid} do
    first = summon(zone, guid, @artillerybot_t4)
    assert_buffs(zone, guid, first, [@empower])
    await_ready(zone, guid)

    second = summon(zone, guid, @artillerybot_t3)
    assert_buffs(zone, guid, second, [])
  end

  test "each of two bots has its own buff, the Engineer both, and one leaving takes only its own",
       %{zone: zone, guid: guid} do
    artillery = summon(zone, guid, @artillerybot_t4)
    bruiser = summon(zone, guid, @bruiserbot_t4)
    assert eventually(fn -> buffs(zone, guid) == [{@empower, 1}, {@defense, 1}] end, 2_000)
    assert eventually(fn -> buffs(zone, artillery) == [{@empower, 1}] end, 2_000)
    assert eventually(fn -> buffs(zone, bruiser) == [{@defense, 1}] end, 2_000)

    {world, instance} = zone

    :sys.replace_state(
      Instance.via_tuple(world, instance),
      &Pets.dismiss_spell(&1, guid, @artillerybot_t4)
    )

    assert Instance.get_creature(zone, artillery) == nil
    assert buffs(zone, guid) == [{@defense, 1}]
    assert buffs(zone, bruiser) == [{@defense, 1}]
  end

  test "leaving the zone with the bot out takes the bot along and leaves the zone running",
       %{zone: {world, instance} = zone, guid: guid} do
    bot = summon(zone, guid, @artillerybot_t4)
    assert_buffs(zone, guid, bot, [@empower])
    pid = GenServer.whereis(Instance.via_tuple(world, instance))

    assert {:ok, _entity} = Instance.leave(zone, guid)
    assert Instance.get_creature(zone, bot) == nil
    refute Map.has_key?(zone_state(zone).player_info, guid)
    assert GenServer.whereis(Instance.via_tuple(world, instance)) == pid
  end

  test "the Engineer's death ends the buff with the bot", %{zone: zone, guid: guid} do
    bot = summon(zone, guid, @artillerybot_t4)
    assert_buffs(zone, guid, bot, [@empower])

    assert {:ok, :killed} = Instance.death_admin(zone, guid, :kill)
    assert eventually(fn -> Instance.get_creature(zone, bot) == nil end, 2_000)
    assert buffs(zone, guid) == []
  end

  test "the rank the action set holds decides: the button of a Tier 4 Artillerybot gives the buff",
       %{zone: zone, guid: guid} do
    set_tier(zone, guid, 4)
    Instance.cast_spell(zone, guid, %{spell4_base_id: 27_002, tier: 1, target_id: 0})
    assert_buffs(zone, guid, await_bot(@artillerybot_t3), [])

    set_tier(zone, guid, 5)
    dismiss(zone, guid)
    await_ready(zone, guid)
    Instance.cast_spell(zone, guid, %{spell4_base_id: 27_002, tier: 1, target_id: 0})
    assert_buffs(zone, guid, await_bot(@artillerybot_t4), [@empower])
  end

  defp set_tier(zone, guid, tier) do
    request = %ClientRequestActionSetChanges{actions: [27_002], action_tiers: [{27_002, tier}]}
    Instance.spec_request(zone, guid, {:changes, request})
    await_packet(:server_action_set)
  end

  defp summon(zone, guid, spell) do
    Instance.cast_spell(zone, guid, %{spell4_id: spell})
    await_bot(spell)
  end

  defp await_bot(spell) do
    reader = PacketReader.new(await_packet(:server_pet_spawned))
    assert {:ok, pet, reader} = PacketReader.read_uint32(reader)
    assert {:ok, ^spell, _reader} = PacketReader.read_bits(reader, 18)
    pet
  end

  defp dismiss(zone, guid) do
    Instance.pet_order(zone, guid, {:command, 2})
    assert eventually(fn -> pets(zone, guid) == %{} end, 2_000)
  end

  # A summon starts its own 1 s cooldown.
  defp await_ready(zone, guid),
    do: assert(eventually(fn -> Instance.spell_state(zone, guid).cooldowns == %{} end, 5_000))

  # The Engineer and the bot carry exactly these buffs, one stack each. The settling time lets a
  # buff that should not come (a lower rank) arrive.
  defp assert_buffs(zone, guid, bot, expected) do
    expected = Enum.map(expected, &{&1, 1})
    if expected == [], do: Process.sleep(300)

    settled =
      eventually(fn -> buffs(zone, guid) == expected and buffs(zone, bot) == expected end, 2_000)

    assert settled,
           "expected #{inspect(expected)} on both; the Engineer has #{inspect(buffs(zone, guid))}, the bot #{inspect(buffs(zone, bot))}"
  end

  # The bots' buffs on a unit as `{spell, stacks}`, in the order of `@buffs`.
  defp buffs(zone, guid) do
    state = zone_state(zone)
    holder = state.player_info[guid] || state.zone_creatures.creatures[guid] || %{}
    auras = holder |> Map.get(:auras, %{}) |> Map.values()
    for buff <- @buffs, %{spell4_id: ^buff, stacks: stacks} <- auras, do: {buff, stacks}
  end

  # A unit's `{health, maximum health}`.
  defp health(zone, guid) do
    state = zone_state(zone)
    entity = state.entities[guid] || state.zone_creatures.creatures[guid].entity
    {entity.health, entity.max_health}
  end

  # The client's float32 of 1.05 is a hair below it; the product is taken as the float32 it is sent.
  defp boosted(base) do
    <<product::float-32>> = <<base * 1.05::float-32>>
    trunc(product)
  end

  defp pets(zone, guid), do: Map.get(zone_state(zone).player_info[guid], :pets, %{})

  defp zone_state({world, instance}), do: :sys.get_state(Instance.via_tuple(world, instance))

  # The next single-property update of `property` for the unit: `{base, value}`.
  defp await_property(guid, property) do
    reader = PacketReader.new(await_packet(:server_entity_properties_update))
    {:ok, unit, reader} = PacketReader.read_uint32(reader)
    {:ok, count, reader} = PacketReader.read_bits(reader, 8)
    {:ok, first, reader} = PacketReader.read_bits(reader, 8)

    if unit == guid and count == 1 and first == property do
      {:ok, base, reader} = PacketReader.read_float32(reader)
      {:ok, value, _reader} = PacketReader.read_float32(reader)
      {base, value}
    else
      await_property(guid, property)
    end
  end
end
