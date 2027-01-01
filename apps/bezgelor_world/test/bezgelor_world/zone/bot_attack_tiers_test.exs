defmodule BezgelorWorld.Zone.BotAttackTiersTest do
  @moduledoc """
  An Engineer's bot attacks with its own tier's spell, and the Repairbot restores its own tier's shield
  (docs/design/designed-values.md). Every tier used the first one's.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Store
  alias BezgelorWorld.CreatureViewers
  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.{Instance, Pets}

  @moduletag timeout: 120_000

  @damage 8
  @proxy 26
  # Assault and Support Rating, four to a point of power, and no critical hits.
  @power %{35 => 16_000.0, 36 => 16_000.0, 34 => 0.0, 102 => 0.0, 29 => 0.0, 154 => 0.0}

  # The bot, its summon's Spell4Base, its attack's, and the tooltips of its nine tiers.
  @bots [
    {"Artillerybot", 27_002, 20_491, [390_382 | Enum.to_list(491_336..491_343)]},
    {"Bruiserbot", 27_082, 21_194,
     [392_827 | Enum.to_list(491_362..491_364) ++ Enum.to_list(491_369..491_373)]},
    {"Diminisherbot", 27_021, 20_399,
     [390_920 | Enum.to_list(490_776..490_778) ++ Enum.to_list(490_816..490_820)]},
    {"Repairbot", 26_998, 32_801,
     [390_229 | Enum.to_list(490_356..490_358) ++ Enum.to_list(490_360..490_364)]}
  ]

  defp summon(base, tier) do
    {:ok, %{id: id}} = Store.get_spell4_for_tier(base, tier)
    id
  end

  defp text(id) do
    {:ok, text} = Store.get(:texts, id)
    text
  end

  # The ids of an attack's damage rows, its own or those of the spell it casts (the Bruiserbot's Crush).
  defp damage_rows(attack) do
    rows = Store.get_spell4_effects(attack)

    proxied =
      for %{effectType: @proxy, dataBits00: id} <- rows,
          row <- Store.get_spell4_effects(id),
          do: row

    for %{effectType: @damage, id: id} <- rows ++ proxied, do: id
  end

  test "each tier's tooltip names the damage row of the attack that tier's bot makes" do
    for {name, base, attack_base, texts} <- @bots, {text, tier} <- Enum.with_index(texts, 1) do
      attack = base |> summon(tier) |> Pets.pet_attack()
      assert {:ok, %{base_spell_id: ^attack_base, tier_index: ^tier}} = Store.get(:spells, attack)

      tooltip = text(text)
      [_, row] = Regex.run(~r/deals \$\(eff=(\d+)\.input0pct\)/, tooltip)
      assert {name, tier, damage_rows(attack)} == {name, tier, [String.to_integer(row)]}
    end
  end

  test "each tier's tooltip names the shield row of the heal that tier's Repairbot casts" do
    {_, base, _, texts} = List.last(@bots)

    for {text, tier} <- Enum.with_index(texts, 1) do
      tooltip = text(text)
      [_, row] = Regex.run(~r/restores \$\(eff=(\d+)\.input0pct\) shield to you/, tooltip)
      heal = base |> summon(tier) |> Pets.pet_owner_heal()

      assert {tier, String.to_integer(row)} in for(
               %{id: id} <- Store.get_spell4_effects(heal),
               do: {tier, id}
             )
    end

    for {_, base, _, _} <- Enum.take(@bots, 3),
        do: assert(Pets.pet_owner_heal(summon(base, 9)) == nil)
  end

  # What a bot of `tier` is shown to cast in 6.5 s, and the hardest hit its foe takes.
  defp fight(base, tier) do
    {zone, world_id} = start_zone()
    id = 7_992_000 + rem(base, 1_000) * 10 + tier
    at = {1000.0, 10.0, 1000.0}
    {entity, character, conn} = entrant(id, class: 2, level: 50, health: 100_000, position: at)
    :ok = Instance.enter(zone, entity, character, conn)
    foe = spawn_creature(world_id, {1000.0, 10.0, 996.0}, health: 500_000_000, level: 50)
    Instance.set_target(zone, entity.guid, foe)

    :sys.replace_state(Instance.via_tuple(elem(zone, 0), elem(zone, 1)), fn state ->
      update_in(
        state.player_info[entity.guid],
        &Map.put(&1, :properties, Map.merge(&1[:properties] || %{}, @power))
      )
    end)

    summon = summon(base, tier)

    Instance.cast_spell(zone, entity.guid, %{
      spell4_id: summon,
      target_id: entity.guid,
      user_initiated: false
    })

    bot = eventually(fn -> Pets.pet_of(zone_state(zone), entity.guid, summon) end)
    bot = if is_tuple(bot), do: elem(bot, 0), else: bot
    :ok = CreatureViewers.add(bot, conn)
    on_exit(fn -> CreatureViewers.remove_all(conn) end)
    health = fn -> creature(zone, foe).entity.health end
    watch(id, bot, health, System.monotonic_time(:millisecond) + 6_500, {[], health.(), 0})
  end

  defp watch(id, bot, health, deadline, {casts, left, hardest}) do
    receive do
      {:sent, ^id, :server_spell_start, data} ->
        start = SpellPacketDecode.start(data)
        casts = if start.caster_id == bot, do: [start.spell4_id | casts], else: casts
        watch(id, bot, health, deadline, {casts, left, hardest})
    after
      5 ->
        now = health.()
        hardest = max(hardest, left - now)

        if System.monotonic_time(:millisecond) < deadline,
          do: watch(id, bot, health, deadline, {casts, now, hardest}),
          else: {Enum.uniq(casts), hardest}
    end
  end

  # The spells the client is shown, the first tier's and the ninth's.
  for {name, base, first, ninth} <- [
        {"Artillerybot", 27_002, [34_521], [56_264]},
        {"Bruiserbot", 27_082, [35_503, 49_907], [56_325, 56_333]},
        {"Diminisherbot", 27_021, [34_429], [56_036]},
        {"Repairbot", 26_998, [49_983, 70_622], [55_837, 70_630]}
      ] do
    test "the client is shown the #{name}'s own tier's attack, which hits harder at tier 8" do
      {casts, hit} = fight(unquote(base), 1)
      assert unquote(first) -- casts == []
      assert casts -- (unquote(first) -- (casts -- unquote(first ++ ninth))) == []

      {casts, hit_9} = fight(unquote(base), 9)
      assert unquote(ninth) -- casts == []
      assert for(id <- casts, id in unquote(first), do: id) == [], "tier 8 cast #{inspect(casts)}"

      # By the tooltips 1.57 (the Bruiserbot) to 2.5 times as hard.
      assert hit > 0 and hit_9 > 1.4 * hit, "tier 0 hit for #{hit}, tier 8 for #{hit_9}"
    end
  end
end
