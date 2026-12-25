defmodule BezgelorWorld.Combat.RepairbotShieldBoostTest do
  @moduledoc """
  The Repairbot's Shield Boost against its tooltips. Every tier: "Command the Repairbot to return to
  you" (texts 284889, 490474 to 490481). Displayed Tier 8 (text 491770): "Shield Boost grants a
  Defense: Technology and Magic Damage Taken reduced by $(eff=133445.data02pctSub)", a row of Spell4
  55919 (properties 160 and 161 times 0.83, 4 s, up to 5 allies within 10 m of the bot), which no
  client row casts.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{Auras, DamageCalculator, PropertyModifiers}
  alias BezgelorWorld.Zone.Instance

  @pos {1000.0, 10.0, 1000.0}
  @repairbot 26_998
  @command 55_871
  @defense 55_919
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
