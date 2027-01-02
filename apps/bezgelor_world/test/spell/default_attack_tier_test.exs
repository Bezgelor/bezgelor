defmodule BezgelorWorld.Spell.DefaultAttackTierTest do
  @moduledoc """
  A class's default attack casts the builder on the action set at the tier the player holds it at.

  Its Proxy rows name the builder by Spell4Base (dataBits08 1), as the action bar does, and the click names
  nothing (ClientCastDefaultAttack is one flag). The proxy was cast at tier 1 whatever the player's tier: a
  Tier 8 Relentless Strikes hit with 32078 by click and with 48050 by key. A Spell4's tier index is one more
  than the displayed tier: 5 is Tier 4, 9 is Tier 8.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Spell.{Caster, PlayerProperties}

  # {class, default attack, builder's Spell4Base, its Spell4 at Tier 0, 4 and 8, their global cooldowns}
  @builders [
    {"Warrior, Relentless Strikes", 55_543, 18_309, {32_078, 48_046, 48_050}, {750, 565, 565}},
    {"Warrior, Menacing Strike", 55_543, 39_339, {61_053, 61_057, 61_061}, {1250, 1250, 1250}},
    {"Engineer, Pulse Blast", 40_510, 26_468, {42_276, 56_140, 56_144}, {1250, 1250, 1250}},
    {"Engineer, Flak Cannon", 40_510, 25_623, {41_426, 56_195, 56_199}, {1250, 1250, 1250}},
    {"Esper, Telekinetic Strike", 960, 19_102, {32_893, 52_354, 52_358}, {1000, 1250, 1250}},
    {"Esper, Psychic Frenzy", 960, 21_613, {36_009, 55_377, 55_381}, {750, 750, 750}},
    {"Medic, Discharge", 55_533, 38_201, {58_832, 59_979, 59_985}, {1250, 1250, 1250}},
    {"Stalker, Shred", 55_198, 23_148, {38_765, 59_232, 59_236}, {1000, 1000, 1000}},
    {"Stalker, Whiplash", 55_198, 23_500, {39_157, 59_937, 59_941}, {1000, 1000, 1000}},
    {"Spellslinger, Quick Draw", 55_665, 27_638, {43_468, 49_027, 49_031}, {1000, 1000, 1000}}
  ]

  @sword_strike 55_543
  @relentless 18_309
  @heavy_shot 40_510
  @flak 25_623

  defp player(tiers, extra \\ %{}) do
    Map.merge(
      %{
        guid: 0x2000_0001,
        type: :player,
        entity_type: 20,
        position: {100.0, 0.0, 100.0},
        rotation: {0.0, 0.0, 0.0},
        hit_radius: 1.0,
        faction: 166,
        level: 50,
        health: 10_000,
        max_health: 10_000,
        properties: %{},
        abilities: Map.keys(tiers),
        action_set: Map.keys(tiers),
        ability_tiers: tiers
      },
      extra
    )
  end

  # The default attack at `now`, and its execution, which the zone runs at once.
  defp click(caster, attack, unit, now) do
    {caster, actions} = Caster.cast(caster, %{spell4_id: attack}, unit, now)

    case for({:schedule, _delay, id} <- actions, do: id) do
      [id] ->
        {caster, go} = Caster.execute(caster, id, unit, now, %{})
        {caster, actions ++ go}

      [] ->
        {caster, actions}
    end
  end

  # The Spell4 of the newest cast, and the one the last ServerSpellStart names to the client.
  defp newest(caster),
    do: caster.pending |> Enum.max_by(&elem(&1, 0)) |> elem(1) |> then(& &1.spell4.id)

  defp told(actions) do
    <<_cast::little-32, spell4_id::little-32, _::binary>> =
      for({:to_all, :server_spell_start, bin} <- actions, do: bin) |> List.last()

    # (18 bits, packed with what follows)
    rem(spell4_id, 262_144)
  end

  for {name, attack, base, {t0, t4, t8}, {gcd0, gcd4, gcd8}} <- @builders,
      {shown, tier, spell4, gcd} <- [{0, 1, t0, gcd0}, {4, 5, t4, gcd4}, {8, 9, t8, gcd8}] do
    test "#{name}: a click casts what the key casts at Tier #{shown}" do
      unit = player(%{unquote(base) => unquote(tier)})

      {by_click, actions} = click(Caster.new(), unquote(attack), unit, 0)

      assert newest(by_click) == unquote(spell4),
             "the click cast #{newest(by_click)}, not #{unquote(spell4)}"

      assert told(actions) == unquote(spell4)
      assert Caster.global_cooldown_until(by_click, 0) == unquote(gcd)

      press = %{spell4_base_id: unquote(base), tier: unquote(tier)}
      {by_key, actions} = Caster.cast(Caster.new(), press, unit, 0)
      assert newest(by_key) == newest(by_click)
      assert told(actions) == unquote(spell4)
      assert Caster.global_cooldown_until(by_key, 0) == unquote(gcd)
    end
  end

  test "an ability the player holds at no tier is cast at the first" do
    unit = player(%{@relentless => 9}) |> Map.put(:ability_tiers, %{})
    {caster, _} = click(Caster.new(), @sword_strike, unit, 0)
    assert newest(caster) == 32_078

    {caster, _} = click(Caster.new(), @sword_strike, Map.delete(unit, :ability_tiers), 0)
    assert newest(caster) == 32_078
  end

  test "a tier kept for an ability that is off the action set casts nothing" do
    unit = player(%{@relentless => 9}) |> Map.put(:action_set, [])
    {caster, _} = click(Caster.new(), @sword_strike, unit, 0)
    assert caster.pending == %{}
  end

  test "the next click of a held button takes the tier the action set has by then" do
    {caster, _} = click(Caster.new(), @sword_strike, player(%{@relentless => 1}), 0)
    assert newest(caster) == 32_078

    {caster, _} = click(caster, @sword_strike, player(%{@relentless => 9}), 750)
    assert newest(caster) == 48_050
  end

  # At tier 1 the click began a chain of its own beside the key's.
  test "a click goes on with the combo the key began, at Tier 8's pace" do
    unit = player(%{@relentless => 9})
    {caster, _} = Caster.cast(Caster.new(), %{spell4_base_id: @relentless, tier: 9}, unit, 0)

    {_, actions} = click(caster, @sword_strike, unit, 380)
    assert actions == [{:schedule_queued, 185, 2}]

    {caster, _} = click(caster, @sword_strike, unit, 565)
    assert newest(caster) == 48_063
    assert Caster.global_cooldown_until(caster, 0) == 1_130
  end

  test "Flak Cannon at Tier 8 runs that tier's channel, and a click waits for it" do
    unit = player(%{@flak => 9})
    {caster, _} = click(Caster.new(), @heavy_shot, unit, 0)

    [press] = for {id, %{spell4: %{id: 56_199}}} <- caster.pending, do: id
    {caster, _} = Caster.execute(caster, press, unit, 0, %{})
    assert newest(caster) == 56_224

    {_, actions} = click(caster, @heavy_shot, unit, 1_300)
    assert actions == [{:schedule_queued, 1_200, 2}]
    assert Caster.held_repeat_waits?(caster, @flak, 1_300)
  end

  # Spell Surge's buff (47439) turns a press into the surged spell of its tier (spell4IdMechanicAlternateSpell).
  for {shown, tier, surged} <- [{0, 1, 76_002}, {8, 9, 76_012}] do
    test "Spellslinger: under Spell Surge a click casts the surged Quick Draw of Tier #{shown}, as the key does" do
      unit =
        player(%{27_638 => unquote(tier)}, %{
          class: 7,
          auras: [47_439],
          vitals: %{15 => 1000.0, 9 => 100.0, 8 => 100.0},
          properties: PlayerProperties.base(7, 50)
        })

      {by_click, actions} = click(Caster.new(), 55_665, unit, 0)
      assert newest(by_click) == unquote(surged)
      assert told(actions) == unquote(surged)

      press = %{spell4_base_id: 27_638, tier: unquote(tier)}
      {by_key, _} = Caster.cast(Caster.new(), press, unit, 0)
      assert newest(by_key) == unquote(surged)
    end
  end

  # The surged spell costs 25 Spell Power. (In a zone the buff goes at 25 or less, `prerequisite.ex`.)
  test "Spellslinger: with too little Spell Power a surged click casts nothing, as the key does" do
    unit =
      player(%{27_638 => 9}, %{
        class: 7,
        auras: [47_439],
        vitals: %{15 => 1000.0, 9 => 10.0, 8 => 10.0},
        properties: PlayerProperties.base(7, 50)
      })

    {by_click, _} = click(Caster.new(), 55_665, unit, 0)
    assert by_click.pending == %{}

    {by_key, _} = Caster.cast(Caster.new(), %{spell4_base_id: 27_638, tier: 9}, unit, 0)
    assert by_key.pending == %{}
  end
end
