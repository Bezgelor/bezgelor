defmodule BezgelorWorld.Combat.RepairbotShieldBoostTest do
  @moduledoc """
  The Repairbot's Shield Boost against its tooltips. Every tier: "Command the Repairbot to return to
  you and restore ... shield to $(spell=35658.aoeTc) allies within $(spell=35658.aoeMax)m every
  $(spell=35658.channelPulseMS)s for $(spell=35658.channelMaxMS)s" (texts 284889, 490474 to 490481:
  5 allies, 10 m, 1 s, 4 s), a channel no client row casts. Displayed Tier 8 (text 491770): "Shield Boost grants a
  Defense: Technology and Magic Damage Taken reduced by $(eff=133445.data02pctSub)", a row of Spell4
  55919 (properties 160 and 161 times 0.83, 4 s, up to 5 allies within 10 m of the bot), which no
  client row casts.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{Auras, DamageCalculator, DesignedLinks, PropertyModifiers}
  alias BezgelorWorld.Zone.Instance

  @pos {1000.0, 10.0, 1000.0}
  @repairbot 26_998
  @command 55_871
  @defense 55_919
  # "Engineer - Pet - Repair Bot - Shield Boost", the channel that restores the shield (Spell4Base).
  @boost_base 21_308
  # "Shield Boost - Force Move", the bot's return.
  @move_base 47_609
  # The client's count for a 4 s channel with a pulse every 1 s (`Spell.CastMethod`): at 0, 1, 2, 3 and 4 s.
  @pulses 5
  @health 1_000_000
  @technology 2
  @magic 3
  @physical 1

  setup do
    {zone, world_id} = start_zone()

    engineer =
      enter_player(zone, 1, class: 2, position: @pos, level: 50, health: @health, report: false)

    %{zone: zone, world_id: world_id, engineer: engineer}
  end

  test "the client's rows: the Defense, which no effect row casts" do
    assert {:ok, %{duration: 4_000}} = Store.get(:spells, @defense)

    assert [160, 161] ==
             for(
               %{effectType: 11, targetFlags: 4} = row <- Store.get_spell4_effects(@defense),
               do: row.dataBits00
             )

    # Proxy (26) and PetCastSpell (111): the rows of the command's chain that name a spell to cast.
    refute Enum.any?(Store.list(:spell4_effects), fn row ->
             (row[:effectType] == 26 and row[:dataBits00] == @defense) or
               (row[:effectType] == 111 and row[:dataBits01] == @defense)
           end)
  end

  test "at Tier 8 the press gives the Engineer the Defense for 4 s, with no foe about",
       %{zone: zone, engineer: engineer} do
    bot = summon(zone, engineer, 9)
    # The bot has nothing to swing at, so none of its owner's shield healing runs.
    refute defense(zone, engineer), "the summon alone gave the Defense"

    boost(zone, engineer, 0)
    assert %{caster_guid: ^bot} = eventually(fn -> defense(zone, engineer) end)

    assert_in_delta taken(zone, engineer, @technology), 0.83, 0.001
    assert_in_delta taken(zone, engineer, @magic), 0.83, 0.001
    assert_in_delta taken(zone, engineer, @physical), 1.0, 0.001

    Process.sleep(3_000)
    assert defense(zone, engineer), "the Defense ended before its 4 s"
    eventually(fn -> not defense?(zone, engineer) end, 2_500, "the Defense outlasts its 4 s")
    assert_in_delta taken(zone, engineer, @technology), 1.0, 0.001
  end

  test "with a foe selected the bot returns to the Engineer and the Defense lands round them",
       %{zone: zone, world_id: world_id, engineer: engineer} do
    foe = foe(world_id, ahead(@pos, 0.0, 22.0))
    bot = summon(zone, engineer, 9)
    place(zone, bot, ahead(@pos, 0.0, 20.0))
    boost(zone, engineer, foe)

    eventually(fn -> defense(zone, engineer) end, 2_000, "the Engineer has no Defense")
    refute defense?(zone, foe), "the foe has the Defense"
    refute defense?(zone, bot), "the bot has the Defense"
  end

  test "allies within 10 m of the returned bot have the Defense, one further off has not",
       %{zone: zone, engineer: engineer} do
    near = ally(zone, 2, ahead(@pos, 0.0, -6.0))
    far = ally(zone, 3, ahead(@pos, 0.0, 20.0))
    bot = summon(zone, engineer, 9)
    # Before its return the bot stands by the ally who is out of reach after it.
    place(zone, bot, ahead(@pos, 0.0, 18.0))
    boost(zone, engineer, 0)

    eventually(
      fn -> defense(zone, engineer) && defense(zone, near) end,
      2_000,
      "the Defense is not round the returned bot"
    )

    refute defense?(zone, far), "an ally 20 m from the Engineer has the Defense"
  end

  for tier <- [1, 5, 8] do
    test "below Tier 8 (tier index #{tier}) the bot returns and gives no Defense",
         %{zone: zone, world_id: world_id, engineer: engineer} do
      foe = foe(world_id, ahead(@pos, 0.0, 22.0))
      bot = summon(zone, engineer, unquote(tier))
      place(zone, bot, ahead(@pos, 0.0, 20.0))
      boost(zone, engineer, foe)

      eventually(
        fn -> flat(creature(zone, bot).entity.position, @pos) < 3.0 end,
        2_000,
        "the bot did not return"
      )

      Process.sleep(300)
      refute defense?(zone, engineer)
    end
  end

  test "without the bot the command gives no Defense", %{zone: zone, engineer: engineer} do
    cast(zone, engineer, {:spell4, @command}, engineer)
    Process.sleep(500)
    refute defense?(zone, engineer)
  end

  describe "the shield it restores" do
    test "the client's rows: each tier's channel, which no effect row casts" do
      ids =
        for tier <- 1..9 do
          {:ok, spell} = Store.get_spell4_for_tier(@boost_base, tier)
          assert %{channel_max_time: 4_000, channel_pulse_time: 1_000} = spell
          assert Enum.any?(Store.get_spell4_effects(spell.id), &match?(%{effectType: 118}, &1))
          spell.id
        end

      assert ids == [35_658, 55_872, 55_873 | Enum.to_list(55_876..55_881)]

      refute Enum.any?(Store.list(:spell4_effects), fn row ->
               (row[:effectType] == 26 and row[:dataBits00] in ids) or
                 (row[:effectType] == 111 and row[:dataBits01] in ids)
             end)

      # The bot's move (Spell4Base 47609) casts the channel of its own tier, the Defense at the last.
      for {id, tier} <- Enum.with_index(ids, 1) do
        {:ok, move} = Store.get_spell4_for_tier(@move_base, tier)
        assert DesignedLinks.after_move(move) == if(tier == 9, do: [@defense, id], else: [id])
      end
    end

    for tier <- [1, 5, 9] do
      test "tier index #{tier}: every 1 s for 4 s, to the 5 allies within 10 m of the returned bot",
           %{zone: zone, engineer: engineer} do
        # With the Engineer, the 5 the channel takes: the bot itself uses up none of them.
        near = [engineer | for(id <- 2..5, do: ally(zone, id, ahead(@pos, 0.0, -1.5 * id)))]
        far = ally(zone, 6, ahead(@pos, 0.0, 20.0))
        bot = summon(zone, engineer, unquote(tier))
        # Before its return the bot stands by the ally who is out of reach after it.
        place(zone, bot, ahead(@pos, 0.0, 18.0))
        Enum.each([far | near], &empty_shield(zone, &1))
        own_buffs = if unquote(tier) >= 5, do: 1, else: 0
        assert bot_buffs(zone, bot) == own_buffs
        boost(zone, engineer, 0)

        gains = shield_gains(zone, [far | near], 5_500)

        for guid <- near do
          assert length(gains[guid]) == @pulses, "#{guid}: #{inspect(gains[guid])}"
          times = Enum.map(gains[guid], &elem(&1, 0))

          for [a, b] <- Enum.chunk_every(times, 2, 1, :discard),
              do: assert_in_delta(b - a, 1_000, 300)
        end

        assert gains[far] == [], "an ally 20 m from the Engineer was given shield"

        # The last tier's channel casts the bot's Tier 4 buff on it again with each pulse (row 174643).
        assert bot_buffs(zone, bot) == own_buffs, "the bot's own Shield Mitigation stacked"
      end
    end

    test "is apart from the shield of the bot's swings, which only its owner has",
         %{zone: zone, world_id: world_id, engineer: engineer} do
      near = ally(zone, 2, ahead(@pos, 0.0, -6.0))
      foe = foe(world_id, ahead(@pos, 0.0, 12.0))
      summon(zone, engineer, 1)
      Enum.each([engineer, near], &empty_shield(zone, &1))
      Instance.set_target(zone, engineer, foe)

      swings = shield_gains(zone, [engineer, near], 4_000)
      assert [{_, swing} | _] = swings[engineer], "the bot's swings gave its owner no shield"
      assert swings[near] == [], "the bot's swings gave an ally shield"

      boost(zone, engineer, foe)
      gains = shield_gains(zone, [engineer, near], 6_000)
      assert length(gains[near]) == @pulses, inspect(gains[near])

      # A swing and a pulse of one moment are one gain, so the sums are compared.
      [owner, ally] =
        for guid <- [engineer, near], do: gains[guid] |> Enum.map(&elem(&1, 1)) |> Enum.sum()

      assert owner - ally > swing / 2, "the swings' shield stopped: #{inspect(gains)}"
    end

    test "without the bot the command restores none", %{zone: zone, engineer: engineer} do
      empty_shield(zone, engineer)
      cast(zone, engineer, {:spell4, @command}, engineer)
      assert shield_gains(zone, [engineer], 1_500)[engineer] == []
    end
  end

  # A shield of 1,000,000 at 0, without its own regeneration (ShieldRegenPct, 176).
  defp empty_shield({world, instance}, guid) do
    :sys.replace_state(Instance.via_tuple(world, instance), fn state ->
      update_in(state.player_info[guid], fn info ->
        Map.merge(info, %{
          properties: Map.merge(info.properties, %{41 => 1_000_000.0, 176 => 0.0}),
          shield: 0
        })
      end)
    end)
  end

  # How many auras of its Tier 4 buff (Spell4 55852) the bot holds.
  defp bot_buffs(zone, bot) do
    auras = zone_state(zone).zone_creatures.creatures[bot][:auras] || %{}
    Enum.count(Map.values(auras), &(&1.spell4_id == 55_852))
  end

  # What each of `guids` is given in the next `ms`, as `[{ms since the start, amount}]`.
  defp shield_gains(zone, guids, ms) do
    start = System.monotonic_time(:millisecond)

    samples =
      Stream.repeatedly(fn ->
        Process.sleep(20)
        info = zone_state(zone).player_info
        {System.monotonic_time(:millisecond) - start, Map.new(guids, &{&1, info[&1].shield})}
      end)
      |> Enum.take_while(fn {at, _} -> at < ms end)

    Map.new(guids, fn guid ->
      gains =
        samples
        |> Enum.map(fn {at, shields} -> {at, shields[guid]} end)
        |> Enum.chunk_every(2, 1, :discard)
        |> Enum.flat_map(fn [{_, before}, {at, now}] ->
          if now > before, do: [{at, now - before}], else: []
        end)

      {guid, gains}
    end)
  end

  defp foe(world_id, position),
    do: spawn_creature(world_id, position, level: 50, health: 1_000_000_000)

  defp ally(zone, id, position),
    do:
      enter_player(zone, id,
        class: 1,
        position: position,
        level: 50,
        health: @health,
        report: false
      )

  # Summon the Repairbot with the Engineer's button, of Spell4 tier index `tier` (9 is the displayed Tier 8).
  defp summon({world, instance} = zone, engineer, tier) do
    :sys.replace_state(Instance.via_tuple(world, instance), fn state ->
      update_in(state.player_info[engineer].spec, fn spec ->
        %{spec | sets: Map.update!(spec.sets, spec.active, &%{&1 | tiers: %{@repairbot => tier}})}
      end)
    end)

    cast(zone, engineer, @repairbot, engineer)

    bot =
      eventually(fn ->
        List.first(Map.keys(zone_state(zone).player_info[engineer][:pets] || %{}))
      end)

    # The button is Shield Boost while the bot is out; past the summon's 1 s cooldown.
    Process.sleep(1_200)
    bot
  end

  defp boost(zone, engineer, target) do
    if target != 0, do: Instance.set_target(zone, engineer, target)
    cast(zone, engineer, @repairbot, target, 2)
  end

  defp place(zone, guid, position),
    do:
      :ok =
        Instance.update_creature(zone, guid, &%{&1 | entity: %{&1.entity | position: position}})

  defp defense?(zone, guid), do: defense(zone, guid) != nil

  defp defense(zone, guid) do
    state = zone_state(zone)
    holder = state.player_info[guid] || state.zone_creatures.creatures[guid]
    Enum.find(Map.values(holder[:auras] || %{}), &(&1.spell4_id == @defense))
  end

  # What a hit of `type` takes from the player with its auras, as a share of what it takes without them.
  defp taken(zone, guid, type) do
    info = zone_state(zone).player_info[guid]
    now = System.monotonic_time(:millisecond)
    auras = info.auras |> Map.values() |> Enum.reject(&Auras.expired?(&1, now))
    default = &Store.unit_property_default/1
    hit = fn auras -> hit(PropertyModifiers.apply(info.properties, auras, 50, default), type) end
    hit.(auras) / hit.(Enum.reject(auras, &(&1.spell4_id == @defense)))
  end

  defp hit(properties, type) do
    unit = %{type: :creature, level: 50, health: @health, max_health: @health, properties: %{}}
    attacker = Map.put(unit, :guid, 1)
    victim = %{unit | type: :player, properties: properties} |> Map.put(:guid, 2)
    effect = %{targetFlags: 2, damageType: type, parameterType00: 7, parameterValue00: 100.0}

    {:hit, d} =
      DamageCalculator.calculate(attacker, victim, effect,
        random: fn low, high -> div(low + high, 2) end
      )

    d.adjusted_damage + d.shield_absorb_amount
  end

  defp flat({x, _, z}, {a, _, b}), do: :math.sqrt((x - a) ** 2 + (z - b) ** 2)
end
