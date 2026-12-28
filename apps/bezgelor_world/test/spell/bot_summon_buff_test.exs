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

  Displayed Tier N is Spell4 tier index N + 1.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Store
  alias BezgelorProtocol.PacketReader
  alias BezgelorProtocol.Packets.World.ClientRequestActionSetChanges
  alias BezgelorWorld.Spell.Prerequisite
  alias BezgelorWorld.Zone.Pets

  # {name, Spell4Base, displayed tiers 3, 4, 5 and 8, buff, property}
  @bots [
    {"Artillerybot", 27_002, {56_251, 56_252, 56_253, 56_256}, 56_265, 112},
    {"Bruiserbot", 27_082, {56_312, 56_313, 56_314, 56_317}, 56_308, 195},
    {"Repairbot", 26_998, {55_824, 55_825, 55_826, 55_829}, 55_852, 175}
  ]
  @buffs for {_, _, _, buff, _} <- @bots, do: buff
  @artillerybot_t4 56_252
  @artillerybot_t3 56_251
  @empower 56_265
  @bruiserbot_t4 56_313
  @defense 56_308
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

  defp pets(zone, guid), do: Map.get(zone_state(zone).player_info[guid], :pets, %{})

  defp zone_state({world, instance}), do: :sys.get_state(Instance.via_tuple(world, instance))

  # The next single-property update of `property` for the player: `{base, value}`.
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
