defmodule BezgelorWorld.Spell.WhiplashTargetsTest do
  @moduledoc """
  Whiplash hits every foe in its area (issue 1234), twice (issue 4224), with the client's tables.

  Whiplash (Spell4Base 23500, tier 1 Spell4 39157: "Deal ... physical damage twice to
  $(spell=39157.aoeTc) foes", constraints 694: 360 degrees, 5 targets, 0-6.5 m, Closest) draws a
  6.5 m cone of 90 degrees (TelegraphDamage 2071, shape 4) and has only Proxy rows: Slash 1 (39167)
  and Slash 2 (39169) at the telegraph targets (targetFlags 0x4), each a Damage row aimed at its
  primary target (0x2), and 39162, a VitalModifier on the caster (0x1). All three Proxy rows have
  `dataBits04` 1. Each slash has three phases within 0.07 s and strikes in the first only
  (`CastMethod.once_on_primary?/2`).
  """
  use ExUnit.Case, async: true

  alias BezgelorCore.{AI, Entity, Telegraph}
  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{Caster, CastMethod, PlayerProperties, Unit, Vital}

  @whiplash 39_157
  @slash_1 39_167
  @slash_2 39_169
  @whiplash_resource 39_162

  @stalker 5
  @pos {100.0, 0.0, 100.0}
  @exile 167
  @hostile 166

  defp player(guid, class, position) do
    vitals =
      for v <- [15, 18], {:ok, c} <- [Vital.canonical(v, class)], into: %{}, do: {c, 1_000.0}

    %{
      guid: guid,
      type: :player,
      entity_type: 20,
      position: position,
      rotation: {0.0, 0.0, 0.0},
      hit_radius: 1.0,
      faction: @exile,
      level: 8,
      health: 1_000,
      max_health: 1_000,
      shield: 0,
      max_shield: 0,
      properties: PlayerProperties.base(class, 8) |> Map.put(35, 100.0) |> Map.put(36, 100.0),
      alive?: true,
      class: class,
      vitals: vitals,
      abilities: [],
      action_set: [],
      auras: [],
      aura_casters: []
    }
  end

  defp creature(guid, position) do
    Unit.from_creature(%{
      entity: %Entity{
        guid: guid,
        type: :creature,
        creature_id: 70_967,
        position: position,
        rotation: {0.0, 0.0, 0.0},
        level: 8,
        health: 1_000,
        max_health: 1_000
      },
      spawn_def: %{faction1: @hostile, faction2: @hostile, entity_type: 0},
      ai: AI.new(position)
    })
  end

  # `distance` m from the caster, `degrees` round from its facing.
  defp at(distance, degrees),
    do: Telegraph.point_for_telegraph(@pos, :math.pi() / 2 + degrees * :math.pi() / 180, distance)

  defp world(units) do
    %{
      units_near: fn _position, _radius -> units end,
      unit: fn guid -> Enum.find(units, &(&1.guid == guid)) end,
      random: fn
        lo, hi when hi <= 103 -> div(lo + hi, 2)
        _lo, hi -> hi
      end
    }
  end

  # Cast `spell4_id` and run everything it leads to, as the zone does: its executions, the casts it
  # proxies (at once or delayed) and theirs. Every action, in order.
  defp cast_all(spell4_id, caster, units, target) do
    request = %{spell4_id: spell4_id, client_cast_id: 7, target_id: target}
    {state, actions} = Caster.cast(Caster.new(), request, caster, 1_000)
    drain(state, actions, caster, world([caster | units]), 1_000, 50)
  end

  defp drain(_state, actions, _caster, _world, _now, 0), do: actions

  defp drain(state, actions, caster, world, now, budget) do
    Enum.reduce(actions, {state, []}, fn
      {:schedule, ms, id} = action, {state, acc} ->
        {state, more} = Caster.execute(state, id, caster, now + ms, world)
        {state, acc ++ [action | drain(state, more, caster, world, now + ms, budget - 1)]}

      {:delayed_cast, ms, request} = action, {state, acc} ->
        {state, more} = Caster.cast(state, request, caster, now + ms)
        {state, acc ++ [action | drain(state, more, caster, world, now + ms, budget - 1)]}

      action, {state, acc} ->
        {state, acc ++ [action]}
    end)
    |> elem(1)
  end

  test "the data: a 5-foe cone whose damage is in two proxied slashes, each Proxy row dataBits04 1" do
    assert %{targetCount: 5, angle: angle, maxRange: 6.5} =
             Store.spell4_aoe_target_constraints(@whiplash)

    assert angle == 360

    proxies = for %{effectType: 0x1A} = e <- Store.get_spell4_effects(@whiplash), do: e

    assert Enum.sort(for e <- proxies, do: {e.dataBits00, e.targetFlags, e.dataBits04}) ==
             [{@whiplash_resource, 4, 1}, {@slash_1, 4, 1}, {@slash_2, 4, 1}]

    for slash <- [@slash_1, @slash_2] do
      assert [%{effectType: 0x08, targetFlags: 2} | _] = Store.get_spell4_effects(slash)
    end
  end

  test "Whiplash (39157) lands both slashes on each of three foes in its cone, and its caster row once" do
    stalker = player(0x2000_0001, @stalker, @pos)

    foes =
      for {d, deg, n} <- [{2.0, -20.0, 1}, {3.0, 0.0, 2}, {4.0, 20.0, 3}],
          do: creature(0x4000_0010 + n, at(d, deg))

    actions = cast_all(@whiplash, stalker, foes, stalker.guid)

    # How many times a slash lands is the next test's; this one checks that both reach every foe.
    hits =
      for {:damage, guid, amount, %{spell4_id: slash}} <- actions,
          amount > 0,
          uniq: true,
          do: {guid, slash}

    for foe <- foes, slash <- [@slash_1, @slash_2] do
      assert {foe.guid, slash} in hits,
             "foe #{foe.guid} not hit by #{slash}: #{inspect(hits)}"
    end

    # The row aimed at the caster through the telegraph targets (39162, a VitalModifier on the
    # caster) still goes off once per execution, not once per foe.
    assert length(for {:modify_vital, guid, _, _} <- actions, guid == stalker.guid, do: guid) == 1
  end

  # "Deal ... physical damage twice to ... foes", at every tier: one hit a slash. Each slash's Damage row names all
  # three of its phases, and a hit in each of them made six (issue 4224).
  test "every tier of Whiplash hits each foe twice, once with each slash" do
    stalker = player(0x2000_0001, @stalker, @pos)
    foes = [creature(0x4000_0011, at(2.0, -20.0)), creature(0x4000_0012, at(3.0, 10.0))]

    tiers = for %{base_spell_id: 23_500, id: id} <- Store.list(:spells), do: id
    assert length(tiers) == 9

    for spell4_id <- tiers do
      slashes =
        for %{effectType: 0x1A, dataBits00: id} <- Store.get_spell4_effects(spell4_id),
            Enum.any?(Store.get_spell4_effects(id), &(&1.effectType == 0x08)),
            do: id

      hits =
        for {:damage, guid, amount, %{spell4_id: slash}} <-
              cast_all(spell4_id, stalker, foes, stalker.guid),
            amount > 0,
            do: {guid, slash}

      expected = for foe <- foes, slash <- slashes, do: {foe.guid, slash}

      assert length(slashes) == 2

      assert Enum.sort(hits) == Enum.sort(expected),
             "Spell4 #{spell4_id}: #{inspect(Enum.frequencies(hits))}, not one hit a slash on each foe"
    end
  end

  # The same shape but for its target: Shred's one Damage row (every phase, targetFlags 0x4) is a hit in each of its
  # three phases, "Deal ... physical damage 3 times to 5 foes" (text 310887).
  test "Shred, whose row takes its area's foes, still hits each foe in all three phases" do
    stalker = player(0x2000_0001, @stalker, @pos)
    foes = [creature(0x4000_0011, at(2.0, -20.0)), creature(0x4000_0012, at(3.0, 10.0))]

    hits =
      for {:damage, guid, amount, _} <- cast_all(38_767, stalker, foes, stalker.guid),
          amount > 0,
          do: guid

    assert Enum.frequencies(hits) == Map.new(foes, &{&1.guid, 3})
  end

  test "a slash strikes in its first phase, and an area's row in each" do
    for slash <- [@slash_1, @slash_2] do
      assert Enum.map(Store.get_spell_phases(slash), &Map.get(&1, :orderIndex, 0)) == [0, 1, 2]
      [damage | _] = Store.get_spell4_effects(slash)
      assert Enum.map(0..2, &CastMethod.runs_in_phase?(slash, damage, &1)) == [true, false, false]
    end

    [shred] = Store.get_spell4_effects(38_767)
    assert Enum.map(0..2, &CastMethod.runs_in_phase?(38_767, shred, &1)) == [true, true, true]
  end

  # The rule goes by the shape of the rows. Another client or a wider rule would show here which spells it takes in.
  test "the once-per-cast rows are those of Whiplash's slashes, and no other spell's" do
    found =
      for spell4 <- Store.list(:spells),
          CastMethod.of(spell4) == CastMethod.multiphase(),
          length(Store.get_spell_phases(spell4.id)) > 1,
          Enum.any?(
            Store.get_spell4_effects(spell4.id),
            &CastMethod.once_on_primary?(spell4.id, &1)
          ),
          do: spell4.id

    assert Enum.sort(found) ==
             [@slash_1, @slash_2, 45_191, 45_192] ++
               Enum.to_list(59_942..59_957) ++ [76_502, 76_503]
  end

  # A count above 1 is the count the tooltip prints: Epiphany's heal (88086, 5 allies) "Plants a
  # lesser thought seed in up to $(eff=231160.data04rawint) allies healed", Proxy row 231160 of
  # 88291 at the telegraph targets with dataBits04 3. The seed (88291) proxies its burst (88292)
  # 2.5 s later, once per seeded ally.
  test "a Proxy row's dataBits04 above 1 still caps it: Epiphany seeds 3 of the 5 allies it heals" do
    esper = player(0x2000_0001, 3, @pos)

    allies =
      for {d, n} <- Enum.with_index([1.5, 2.0, 2.5, 3.0, 3.5], 1),
          do: player(0x2000_0010 + n, 3, at(d, 60.0 * n))

    actions = cast_all(88_086, esper, allies, esper.guid)

    bursts = for {:delayed_cast, _, %{spell4_id: 88_292} = r} <- actions, do: r.target_id
    assert length(bursts) == 3
  end
end
