defmodule BezgelorWorld.Spell.AoeTargetLimitTest do
  @moduledoc """
  An area spell takes at most its AoE target count (Spell4AoeTargetConstraints `targetCount`, the
  tooltips' `$(spell=N.aoeTc)`), the units it is for, by its `targetSelection`
  (`BezgelorWorld.Spell.AoeTargets`), with the client's tables: Mending Probes (41333: "yourself
  and 4 allies", Closest, preferred: no probes of this Medic yet), Atomic Surge (32351: 5 closest
  foes in a 12 m circle), Nullifier (70757: no constraints), and every level 1-15 class ability
  and creature spell that has a limit.
  """
  use ExUnit.Case, async: true

  alias BezgelorCore.{AI, Entity, Telegraph}
  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{AoeTargets, Caster, PlayerProperties, Prerequisite, Unit, Vital}
  alias BezgelorWorld.Test.SpellPacketDecode, as: Decode

  @mending_probes 41_333
  @probes_hot 41_334
  @crisis_wave 41_382
  @atomic_surge 32_351
  @nullifier 70_757

  @pos {100.0, 0.0, 100.0}
  @exile 167
  # A Dominion creature: hostile to Exile players (167); 171 is friendly to them (M.A.C.).
  @hostile 166

  defp player(guid, class, position, attrs \\ %{}) do
    vitals =
      for v <- [15, 18], {:ok, c} <- [Vital.canonical(v, class)], into: %{}, do: {c, 1_000.0}

    Map.merge(
      %{
        guid: guid,
        type: :player,
        entity_type: 20,
        position: position,
        rotation: {0.0, 0.0, 0.0},
        hit_radius: 1.0,
        faction: @exile,
        level: 15,
        health: 1_000,
        max_health: 1_000,
        shield: 0,
        max_shield: 0,
        properties: PlayerProperties.base(class, 15) |> Map.put(35, 100.0) |> Map.put(36, 100.0),
        alive?: true,
        class: class,
        vitals: vitals,
        abilities: [],
        action_set: [],
        auras: [],
        aura_casters: []
      },
      attrs
    )
  end

  defp creature(guid, position, faction) do
    Unit.from_creature(%{
      entity: %Entity{
        guid: guid,
        type: :creature,
        creature_id: 70_967,
        position: position,
        rotation: {0.0, 0.0, 0.0},
        level: 15,
        health: 1_000,
        max_health: 1_000
      },
      spawn_def: %{faction1: faction, faction2: faction, entity_type: 0},
      ai: AI.new(position)
    })
  end

  # `distance` m from the caster, `degrees` round from its facing.
  defp at(distance, degrees \\ 0.0),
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

  # Cast and execute `spell4_id` from `caster` among `units`: the execution's actions.
  defp execute(spell4_id, caster, units, target \\ nil) do
    {_state, actions} = run(spell4_id, caster, units, target)
    actions
  end

  defp run(spell4_id, caster, units, target, extra \\ %{}) do
    request = %{spell4_id: spell4_id, client_cast_id: 7, target_id: target || caster.guid}
    {state, actions} = Caster.cast(Caster.new(), request, caster, 1_000)
    cast_id = hd(for {:schedule, _, id} <- actions, do: id)
    Caster.execute(state, cast_id, caster, 1_000, Map.merge(world([caster | units]), extra))
  end

  # Cast `spell4_id` and run every execution it schedules (a channel's pulses), up to 5: all their actions.
  defp channel(spell4_id, caster, units, target) do
    request = %{spell4_id: spell4_id, client_cast_id: 7, target_id: target}
    {state, actions} = Caster.cast(Caster.new(), request, caster, 1_000)
    follow(state, actions, caster, units, 1_000, 5)
  end

  defp follow(_state, actions, _caster, _units, _now, 0), do: actions

  defp follow(state, actions, caster, units, now, n) do
    case for({:schedule, ms, id} <- actions, do: {ms, id}) do
      [] ->
        actions

      [{ms, id} | _] ->
        {state, more} = Caster.execute(state, id, caster, now + ms, world([caster | units]))
        actions ++ follow(state, more, caster, units, now + ms, n - 1)
    end
  end

  # The units that auras of `aura_spell4_id` land on when the casts the execution of `spell4_id`
  # proxied run (Mending Probes: its HoT, cast at the medic and at each unit it took).
  defp auras_of_proxied(spell4_id, aura_spell4_id, caster, units, extra \\ %{}) do
    {state, actions} = run(spell4_id, caster, units, nil, extra)

    for({:schedule, ms, id} <- actions, do: {ms, id})
    |> Enum.flat_map(fn {ms, id} ->
      {_state, actions} = Caster.execute(state, id, caster, 1_000 + ms, world([caster | units]))
      for {:apply_aura, guid, %{spell4_id: ^aura_spell4_id}} <- actions, do: guid
    end)
    |> Enum.uniq()
  end

  test "Empowering Probes buffs the Medic and party members, skipping a mining bot and an ungrouped player" do
    medic = player(0x2000_0001, 4, @pos)
    member = player(0x2000_0002, 4, at(4.0))
    stranger = player(0x2000_0003, 4, at(2.0))
    bot = %{creature(0x4000_0001, at(1.0), 219) | creature_id: 53_180}
    units = [bot, stranger, member]
    group = %{same_group?: fn a, b -> a == medic.guid and b == member.guid end}

    assert Enum.sort(auras_of_proxied(41_533, 41_534, medic, units, group)) == [medic.guid, member.guid]
    assert auras_of_proxied(41_533, 41_534, medic, units) == [medic.guid]
  end

  describe "the data" do
    test "Mending Probes: 4 allies besides the caster, Closest, preferring allies without its probes" do
      assert %{targetCount: 4, targetSelection: 1} =
               Store.spell4_aoe_target_constraints(@mending_probes)

      assert Store.spell4_aoe_preferred_target(@mending_probes) == 43_686
      # The probes' HoT is in Spell4Group 743, which the preferred prerequisite names.
      assert 743 in Store.get_spell4_groups(@probes_hot)
      # Its rows: a Proxy of the HoT at the caster (0x1) and at the telegraph targets (0x4).
      assert [%{effectType: 0x1A, targetFlags: 5, dataBits00: @probes_hot}] =
               Store.get_spell4_effects(@mending_probes)

      assert AoeTargets.disposition(%{id: @mending_probes, base_spell_id: 25_530}) == :allies
    end

    test "Crisis Wave is MissingMostHealth, Atomic Surge 5 Closest foes, Nullifier unlimited" do
      assert %{targetCount: 4, targetSelection: 5} =
               Store.spell4_aoe_target_constraints(@crisis_wave)

      assert %{targetCount: 5, targetSelection: 1} =
               Store.spell4_aoe_target_constraints(@atomic_surge)

      assert Store.spell4_aoe_target_constraints(@nullifier) == nil
      {:ok, surge} = Store.get(:spells, @atomic_surge)
      assert AoeTargets.disposition(surge) == :foes
    end
  end

  describe "Mending Probes (41333)" do
    test "with 6 allies in range it attaches to the medic and the 4 nearest allies, never a foe" do
      medic = player(0x2000_0001, 4, @pos)

      allies =
        for {d, n} <- Enum.with_index([2.0, 3.0, 4.0, 5.0, 6.0, 7.0], 1),
            do: player(0x2000_0010 + n, 4, at(d, 60.0 * n))

      foes = for n <- 1..2, do: creature(0x4000_0010 + n, at(1.0 + n * 0.2, -30.0 * n), @hostile)

      targets = auras_of_proxied(@mending_probes, @probes_hot, medic, allies ++ foes)

      assert Enum.sort(targets) ==
               Enum.sort([medic.guid | Enum.map(Enum.take(allies, 4), & &1.guid)])
    end

    test "allies that already carry this medic's probes come after those without" do
      medic = player(0x2000_0001, 4, @pos)
      other_medic = 0x2000_0099

      allies =
        for {d, n} <- Enum.with_index([2.0, 3.0, 4.0, 5.0, 6.0, 7.0], 1) do
          casters =
            case n do
              # The two nearest carry this medic's probes; the third another medic's.
              n when n in [1, 2] -> [{@probes_hot, medic.guid}]
              3 -> [{@probes_hot, other_medic}]
              _ -> []
            end

          player(0x2000_0010 + n, 4, at(d, 60.0 * n), %{
            auras: Enum.map(casters, &elem(&1, 0)),
            aura_casters: casters
          })
        end

      targets = auras_of_proxied(@mending_probes, @probes_hot, medic, allies)
      expected = for(n <- 3..6, do: 0x2000_0010 + n)

      assert Enum.sort(targets) == Enum.sort([medic.guid | expected])
    end
  end

  test "Atomic Surge (32351) hits the 5 nearest of 7 foes in its 12 m circle" do
    warrior = player(0x2000_0001, 1, @pos)

    foes =
      for {d, n} <- Enum.with_index([2.0, 3.0, 4.0, 5.0, 6.0, 7.0, 8.0], 1),
          do: creature(0x4000_0010 + n, at(d, 45.0 * n), @hostile)

    # An ally nearer than every foe is not one of the five.
    ally = player(0x2000_0002, 4, at(1.5))

    damaged =
      for {:damage, guid, _, _} <- execute(@atomic_surge, warrior, [ally | foes]),
          uniq: true,
          do: guid

    assert Enum.sort(damaged) == Enum.sort(Enum.map(Enum.take(foes, 5), & &1.guid))
  end

  # The damage the casts a spell's execution proxied at a delay do (a player's Proxy rows go off
  # later, `{:delayed_cast, ms, request}`): each is cast and executed as the zone does.
  defp damage_of_delayed_proxies(spell4_id, caster, units, target) do
    {state, actions} = run(spell4_id, caster, units, target)

    for {:delayed_cast, ms, request} <- actions, reduce: [] do
      acc ->
        now = 1_000 + ms
        {child_state, child} = Caster.cast(state, request, caster, now)
        timed = for {:schedule, _, id} <- child, do: id

        executed =
          for id <- timed do
            {_state, done} = Caster.execute(child_state, id, caster, now, world([caster | units]))
            done
          end

        acc ++ for {:damage, guid, _, _} <- List.flatten([child | executed]), do: guid
    end
  end

  # Esper Crush (32812, reports #1007): its cone takes the closest foe (targetCount 1), and the
  # Proxy row (42297, targetFlags 0x6, constraints 704: 4 closest foes within 4 m) hits the foes
  # round that one. The proxied cast has no telegraph of its own and no point, so the circle is
  # never taken and only the primary target is hit.
  test "Esper Crush (32812) hits the primary foe and the foes within 4 m of it" do
    esper = player(0x2000_0001, 3, @pos)
    primary = creature(0x4000_0011, at(5.0, 0.0), @hostile)
    near_a = creature(0x4000_0012, at(5.5, 6.0), @hostile)
    near_b = creature(0x4000_0013, at(6.0, -6.0), @hostile)
    far = creature(0x4000_0014, at(20.0, 0.0), @hostile)

    damaged =
      damage_of_delayed_proxies(32_812, esper, [primary, near_a, near_b, far], primary.guid)

    # Each once: the primary target is not hit a second time as one of the circle's units.
    assert Enum.sort(damaged) == Enum.sort([primary.guid, near_a.guid, near_b.guid])
  end

  # Crush's hit is aimed at its primary target and its area (targetFlags 0x6), and its 4 foes are the others: retail
  # logs have five foes in one Crush, though the tables say 4.
  test "Esper Crush (32812) hits the primary foe and the 4 closest of the five others within 4 m of it" do
    esper = player(0x2000_0001, 3, @pos)
    primary = creature(0x4000_0011, at(5.0, 0.0), @hostile)
    others = for i <- 1..5, do: creature(0x4000_0011 + i, at(5.0 + i * 0.5, 0.0), @hostile)

    damaged = damage_of_delayed_proxies(32_812, esper, Enum.reverse([primary | others]), primary.guid)

    assert Enum.sort(damaged) == Enum.map([primary | Enum.take(others, 4)], & &1.guid)
  end

  # SWAT: Fire in the Hole (path mission 1028, issue 992): the Soldier's Burrow Buster Grenade (28564)
  # has no Spell4Telegraph row and its damage (effect 50106) aims at telegraph targets only (0x4), with
  # AoE constraints of 10 targets within 10 m. The player throws it at a burrow it has targeted: with no
  # shape and no point it hit nothing, so no burrow closed (12 characters started it, none finished).
  test "the Burrow Buster Grenade (28564) hits the burrow it is thrown at and those near it" do
    soldier = player(0x2000_0001, 1, @pos)
    burrow = creature(0x4000_0021, at(8.0, 0.0), @hostile)
    near = creature(0x4000_0022, at(10.0, 15.0), @hostile)
    far = creature(0x4000_0023, at(40.0, 0.0), @hostile)

    # The grenade is a missile: the units it takes are hit on impact (`{:impact, ms, guid, landed, blocked}`).
    hit =
      for {:impact, _ms, guid, _landed, _blocked} <-
            channel(28_564, soldier, [burrow, near, far], burrow.guid),
          do: guid

    assert Enum.sort(hit) == Enum.sort([burrow.guid, near.guid])
  end

  # Its rows are aimed at the area alone (0x4), so the unit it is thrown at is one of its 10.
  test "the Burrow Buster Grenade (28564) takes 10 units, the one it is thrown at among them" do
    soldier = player(0x2000_0001, 1, @pos)
    foes = for i <- 0..11, do: creature(0x4000_0021 + i, at(8.0 + i * 0.5, 0.0), @hostile)

    hit =
      for {:impact, _ms, guid, _landed, _blocked} <- channel(28_564, soldier, foes, hd(foes).guid), do: guid

    assert Enum.sort(hit) == foes |> Enum.take(10) |> Enum.map(& &1.guid)
  end

  test "a Stalker Soldier's delayed Burrow Buster hit closes a Canimid Burrow" do
    soldier = player(0x2000_0001, 5, @pos)
    base = creature(0x4000_0021, at(8.0, 0.0), 219)
    burrow = %{base | creature_id: 20_627}
    guid = burrow.guid

    hits =
      for {:impact, ms, ^guid, landed, _blocked} <-
            channel(28_564, soldier, [burrow], guid),
          ms > 0,
          {:resolve_hit, ^guid, hit} <- landed,
          do: hit

    assert [hit] = hits
    victim = Unit.damage_impact_fields(%{entity: burrow})
    actions = Caster.resolve_hit(victim, hit)
    assert [burrow.health] == for({:damage, ^guid, amount, _} <- actions, do: amount)
  end

  # The real burrow (creature 20627, faction 219, a quest objective unit), not a hostile stand-in.
  test "the Burrow Buster Grenade (28564) hits a real Canimid Burrow (20627)" do
    soldier = player(0x2000_0001, 1, @pos)
    base = creature(0x4000_0021, at(8.0, 0.0), 219)
    burrow = %{base | creature_id: 20_627}

    hit =
      for {:impact, _ms, guid, _landed, _blocked} <-
            channel(28_564, soldier, [burrow], burrow.guid),
          do: guid

    assert hit == [burrow.guid]

    # One grenade closes the burrow: it takes the burrow's whole health.
    dealt =
      for {:impact, _ms, _guid, landed, _blocked} <-
            channel(28_564, soldier, [burrow], burrow.guid),
          {:damage, _, amount, _} <- landed,
          do: amount

    assert dealt == [burrow.health]
  end

  test "a spell without constraints (Nullifier 70757) still takes every unit in its shape" do
    medic = player(0x2000_0001, 4, @pos)
    # Its square is 14 m wide, 8 m ahead of the caster.
    foes =
      for n <- 1..8, do: creature(0x4000_0010 + n, at(4.0 + n, (rem(n, 3) - 1) * 10.0), @hostile)

    [go] =
      for {_, :server_spell_go, bin} <- execute(@nullifier, medic, foes, hd(foes).guid),
          do: Decode.go(bin)

    for foe <- foes, do: assert(foe.guid in go.target_ids)
  end

  # The powers of world 2967 ("Power by Proxy", issue #2436): their base's `targetGroupIdAoeGroup` names the
  # creatures they are for, plain objects their ally mechanics would leave out.
  describe "a spell for the creatures of its AoE TargetGroup" do
    @grow_plants 57_636
    @pod_group 8099

    test "Grow Plants (57636) takes a pod and a seedling, not the player, a villager or a foe beside them" do
      player = player(0x2000_0001, 1, @pos)
      {:ok, %{data0: a, data1: b}} = Store.get_target_group(@pod_group)
      members = AoeTargets.aoe_creatures(@grow_plants)
      assert a in members and b in members
      assert AoeTargets.disposition(%{id: @grow_plants}) == {:group, [], members}

      units =
        for {id, faction, n} <- [
              {a, 219, 1},
              {b, 219, 2},
              {70_967, 171, 3},
              {70_967, @hostile, 4}
            ],
            do: %{creature(0x4000_0010 + n, at(5.0 + n * 0.2), faction) | creature_id: id}

      request = %{
        spell4_id: @grow_plants,
        client_cast_id: 7,
        target_id: 0,
        ground_position: at(5.5)
      }

      {state, actions} = Caster.cast(Caster.new(), request, player, 1_000)
      done = follow(state, actions, player, units, 1_000, 3)
      [go | _] = for {_, :server_spell_go, bin} <- done, do: Decode.go(bin)

      # (its limit is the nearest one; which of the two is not this test's matter)
      assert [_ | _] = taken = go.target_ids -- [player.guid]
      assert Enum.all?(taken, &(&1 in [0x4000_0011, 0x4000_0012]))
    end

    test "every other spell is for whom it was for" do
      for id <- [@mending_probes, @crisis_wave, @atomic_surge, @nullifier, 31_757, 28_564] do
        assert AoeTargets.aoe_creatures(id) == []
        {:ok, spell} = Store.get(:spells, id)
        refute match?({:group, _, [_ | _]}, AoeTargets.disposition(spell))
      end
    end
  end

  describe "the selection rules (Spell.CodeEnumAOESelectionType)" do
    setup do
      units = [
        %{guid: 1, position: at(3.0), health: 900, max_health: 1_000},
        %{guid: 2, position: at(9.0), health: 100, max_health: 100},
        %{guid: 3, position: at(6.0), health: 400, max_health: 2_000},
        %{guid: 4, position: at(6.0, 90.0), health: 400, max_health: 500}
      ]

      %{units: units}
    end

    test "Closest, Furthest, LowestAbsoluteHealth, MissingMostHealth; ties to the nearer, then the lower guid",
         %{units: units} do
      ids = fn selection -> units |> AoeTargets.order(selection, @pos) |> Enum.map(& &1.guid) end

      assert ids.(1) == [1, 3, 4, 2]
      assert ids.(0) == [1, 3, 4, 2]
      assert ids.(2) == [2, 3, 4, 1]
      assert ids.(4) == [2, 3, 4, 1]
      assert ids.(5) == [3, 1, 4, 2]
      assert Enum.sort(ids.(3)) == [1, 2, 3, 4]
    end
  end

  # -- the audit ----------------------------------------------------------------------------

  @classes [1, 2, 3, 4, 5, 7]
  # Instances whose creatures are of levels 1-15 (their `level` blocks).
  @low_instances ~w(combat-training-room exile-arkship new-player-experience fragment-zero
                    hycrest-insurrection outpost-m-13 protogames-academy)

  describe "audit: levels 1-15" do
    test "100 of the 114 class abilities have a limit, in 135 spells (their own or proxied); each is applied" do
      abilities =
        for class <- @classes,
            row <- Store.get_class_spell_levels(class),
            row.characterLevel <= 15,
            uniq: true,
            do: row.spell4Id

      capped =
        for id <- abilities, into: %{}, do: {id, Enum.filter(with_proxies(id), &limited?/1)}

      spells = capped |> Map.values() |> List.flatten() |> Enum.uniq()

      assert length(abilities) == 114
      assert Enum.count(capped, fn {_id, s} -> s != [] end) == 100
      assert length(spells) == 135

      for id <- spells, do: assert_limit_applied(id)
    end

    test "creature spells: no attack of a level 1-15 creature has a limit; the encounter spells of level 1-15 instances that have one are applied" do
      encounter = Enum.flat_map(@low_instances, &instance_spells/1) |> Enum.uniq()

      spells =
        encounter |> Enum.flat_map(&with_proxies/1) |> Enum.uniq() |> Enum.filter(&limited?/1)

      # (267 with Fragment Zero's security beam, Spell4 78327: Spell4AoeTargetConstraints 357, at most 20 units;
      # 269 with All Aboard's Orbital Strikes 49944 and 49969; Volatile Death, Spell4 79027, is one of them:
      # Fragment Zero's Striker casts it no more, #4055, its X-825 Exploder does)
      assert length(spells) == 269
      for id <- spells, do: assert_limit_applied(id)
    end
  end

  # A spell and the spells its Proxy rows cast (a Spell4Base at tier 1 with dataBits08 = 1).
  defp with_proxies(id, seen \\ MapSet.new()) do
    if MapSet.member?(seen, id) or Store.get(:spells, id) == :error do
      []
    else
      seen = MapSet.put(seen, id)

      proxied =
        for %{effectType: 0x1A} = e <- Store.get_spell4_effects(id),
            next = proxy_target(e),
            next != nil,
            do: next

      [id | Enum.flat_map(proxied, &with_proxies(&1, seen))]
    end
  end

  defp proxy_target(%{dataBits00: base, dataBits08: 1}) do
    case Store.get_spell4_for_tier(base, 1) do
      {:ok, %{id: id}} -> id
      _ -> nil
    end
  end

  defp proxy_target(%{dataBits00: id}) when is_integer(id) and id > 0, do: id
  defp proxy_target(_effect), do: nil

  defp limited?(id),
    do: match?(%{targetCount: n} when n > 0, Store.spell4_aoe_target_constraints(id))

  # Every Spell4 id under a "spell" key of the instance's data (encounter abilities, passives,
  # phase casts, scripted spells).
  defp instance_spells(slug) do
    path = Path.join(:code.priv_dir(:bezgelor_data), "data/instances/#{slug}.json")
    path |> File.read!() |> Jason.decode!() |> spell_ids("")
  end

  defp spell_ids(map, _key) when is_map(map),
    do: Enum.flat_map(map, fn {k, v} -> spell_ids(v, to_string(k)) end)

  defp spell_ids(list, key) when is_list(list), do: Enum.flat_map(list, &spell_ids(&1, key))

  defp spell_ids(n, key) when is_integer(n) do
    if String.contains?(String.downcase(key), "spell") and Store.get(:spells, n) != :error,
      do: [n],
      else: []
  end

  defp spell_ids(_value, _key), do: []

  # The spell's limit, applied to more units than it may take: count + 3 it is for (at
  # different distances and health) and 2 it is not, as the caster's targeting passes them.
  defp assert_limit_applied(id) do
    {:ok, spell4} = Store.get(:spells, id)
    %{targetCount: count, targetSelection: selection} = Store.spell4_aoe_target_constraints(id)
    disposition = AoeTargets.disposition(spell4)
    # A spell whose AoE target prerequisite we check (players only: Shield and Destroy 76164, Pillar - Damage
    # 77139) is a creature's on players.
    players_only? = Prerequisite.handled?(Store.spell4_aoe_target_prerequisite(id) || 0) and disposition == :foes
    caster = if players_only?, do: creature(0x4000_0001, @pos, @hostile), else: player(0x2000_0001, 4, @pos)

    {wanted, unwanted} =
      case disposition do
        :foes when players_only? -> {&player(&1, 4, &2), &creature(&1, &2, @hostile)}
        :foes -> {&creature(&1, &2, @hostile), &player(&1, 4, &2)}
        :allies -> {&player(&1, 4, &2), &creature(&1, &2, @hostile)}
        :any -> {&creature(&1, &2, @hostile), nil}

        {:group, _, [id | _]} ->
          {&Map.put(creature(&1, &2, @hostile), :creature_id, id), &creature(&1, &2, @hostile)}
      end

    for_it =
      for n <- 1..(count + 3) do
        wanted.(0x3000_0000 + n, at(1.0 + n * 0.5, n * 17.0))
        |> Map.merge(%{health: 2_000 - n * 7, max_health: 3_000})
      end

    not_for_it =
      if unwanted, do: for(n <- 1..2, do: unwanted.(0x3100_0000 + n, at(0.5, n * 90.0))), else: []

    taken =
      AoeTargets.limit(%{spell4: spell4}, caster, not_for_it ++ for_it, &Caster.damageable?/2)

    guids = Enum.map(taken, & &1.guid)

    assert length(guids) == count, "spell #{id}: took #{length(guids)}, its count is #{count}"

    assert Enum.all?(guids, &(&1 in Enum.map(for_it, fn u -> u.guid end))),
           "spell #{id}: took a unit it is not for"

    unless selection == 3 do
      expected =
        for_it |> AoeTargets.order(selection, @pos) |> Enum.take(count) |> Enum.map(& &1.guid)

      assert Enum.sort(guids) == Enum.sort(expected),
             "spell #{id}: not the units of rule #{selection}"
    end
  end

  test "a creature's cast on itself with no telegraph or point takes its AoE targets round it" do
    # Blade-Wind's Shock (40599): Static Field proxies it on him every 4 s; 360 degrees, 50 m, 5
    # targets, and its damage tier by his script counter 13638 (Prerequisite type 76).
    shock = 40_599
    assert Store.get_spell4_telegraphs(shock) == []
    boss = creature(0x4000_0001, @pos, @hostile)
    players = for n <- 1..6, do: player(0x2000_0000 + n, 1, at(n * 6.0, n * 50.0))

    damaged = fn caster ->
      for {:damage, guid, _, _} <- execute(shock, caster, players), uniq: true, do: guid
    end

    hit = damaged.(Map.put(boss, :script_counters, %{13_638 => 4}))
    assert length(hit) == 5
    assert Enum.all?(hit, &(&1 in Enum.map(Enum.take(players, 5), fn p -> p.guid end)))
    # No counter: none of its four tiers is met.
    assert damaged.(boss) == []
  end

  test "Super-Invulnotron's Pillar - Damage, cast on himself with no telegraph, takes the players round him" do
    # 77139: Protogames Academy, his pillar's death; up to 20 targets in 200 m, the damage on players at 75 %
    # health or more. It hit nobody before it was a round caster spell (2026-12-09).
    explosion = 77_139
    assert Store.get_spell4_telegraphs(explosion) == []
    boss = creature(0x4000_0001, @pos, @hostile) |> Map.put(:difficulty, 0)
    players = for n <- 1..6, do: player(0x2000_0000 + n, 1, at(n * 6.0, n * 50.0))
    # his Energized Generator (faction 1230, which his side can attack) beside him: its AoE target prerequisite
    # takes players only (playtest 2026-12-09: the explosion hit the generator for 5,880)
    generator = creature(0x4000_0002, at(3.0, 10.0), 1230)
    hit = for {:damage, guid, _, _} <- execute(explosion, boss, [generator | players]), uniq: true, do: guid
    assert Enum.sort(hit) == Enum.sort(Enum.map(players, & &1.guid))
  end
end
