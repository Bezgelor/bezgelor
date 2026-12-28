defmodule BezgelorWorld.Spell.WhirlwindPullTest do
  @moduledoc """
  Tier 8 Whirlwind's opening hit and pull (issue 2911, M41).

  Text 516891 links the opening hit and pull to Spell4 53597, which no client row casts.
  Spell4AoeTargetConstraints 760 selects the five farthest foes. Spell4 53597 has damage row
  127215 and CCStateSet row 210012 (state 17). The latter names CCStateAdditionalData 309
  (state 18), which names Spell4 53596, a ForcedMove of kind 3 over 10 m.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase, except: [cast: 3, creature: 2, player: 2]

  alias BezgelorData.Store
  alias BezgelorWorld.CombatCase
  alias BezgelorWorld.Spell.{Auras, Caster, EffectCoverage, PlayerProperties}
  alias BezgelorWorld.Zone.Instance

  @pos {1_000.0, 10.0, 1_000.0}
  @tier_7 48_301
  @tier_8 48_302
  @opening 53_597
  @pull 53_596
  @empower 79_671

  describe "the child cast" do
    test "Tier 8 casts 53597 once, at the first pulse, on the 5 farthest foes" do
      foes = foes([2.0, 3.0, 4.0, 5.0, 5.5, 6.0, 6.5])

      assert [{0, hit}] = successes(run(@tier_8, foes), @opening)
      assert Enum.sort(hit) == foes |> Enum.drop(2) |> Enum.map(& &1.guid)
    end

    test "the opening uses the 7 m telegraph plus half the target's hit radius" do
      # Spell4Telegraph 42182 uses circle 174. Constraint 760 limits those inside it to five.
      for {radius, edge} <- [{1.0, 7.5}, {3.5, 8.75}] do
        inside = foe(1, edge, %{hit_radius: radius})
        outside = foe(2, edge + 0.01, %{hit_radius: radius})
        timed = run(@tier_8, [inside, outside])

        assert [{0, [inside.guid]}] == successes(timed, @opening)
        assert [{0, amount}] = damage(timed, inside.guid, @opening)
        assert amount > 0
        assert [_] = moves(timed, inside.guid)
        assert damage(timed, outside.guid, @opening) == []
        assert moves(timed, outside.guid) == []
      end
    end

    test "Tier 7 never casts it" do
      assert successes(run(@tier_7, foes([4.0, 6.0])), @opening) == []
    end

    test "Tier 8 has no other caster of it in the tables, and its closure names it" do
      refute Enum.any?(Store.get_spell4_effects(@tier_8), &(Map.get(&1, :dataBits00) == @opening))
      assert @opening in EffectCoverage.closure([@tier_8])
      refute @opening in EffectCoverage.closure([@tier_7])
    end
  end

  describe "the damage" do
    test "each foe takes 53597's own hit besides the six pulses" do
      foes = foes([4.0, 6.0])
      timed = run(@tier_8, foes)

      for %{guid: guid} <- foes do
        assert [{0, amount}] = damage(timed, guid, @opening)
        assert amount > 0
        assert length(damage(timed, guid, 57_607)) == 6
      end
    end

    test "the nearest of six foes takes the pulse and not the opening hit" do
      [near | _] = foes = foes([2.0, 3.0, 4.0, 5.0, 5.5, 6.0])
      timed = run(@tier_8, foes)

      assert damage(timed, near.guid, @opening) == []
      assert length(damage(timed, near.guid, 57_607)) == 6
    end
  end

  describe "the pull" do
    test "each foe hit is moved once, straight to the Warrior" do
      foes = foes([4.0, 5.0, 5.5, 6.0])
      timed = run(@tier_8, foes)

      for foe <- foes do
        assert [to] = moves(timed, foe.guid)
        assert_in_delta flat(to, @pos), 1.5, 0.01
        assert_in_delta flat(to, foe.position), flat(foe.position, @pos) - 1.5, 0.01
      end
    end

    test "the nearest of six foes is not moved" do
      [near | _] = foes = foes([2.0, 3.0, 4.0, 5.0, 5.5, 6.0])
      assert moves(run(@tier_8, foes), near.guid) == []
    end

    test "Tier 7 moves no one" do
      timed = run(@tier_7, foes([4.0, 6.0]))
      assert for({_t, {:forced_move, _, _} = move} <- timed, do: move) == []
    end

    test "interrupt armor stops the pull and not the damage" do
      foe = foe(1, 6.0, %{interrupt_armor: 2})
      timed = run(@tier_8, [foe])

      assert [_] = damage(timed, foe.guid, @opening)
      assert moves(timed, foe.guid) == []
    end

    test "a duelling opponent's bot can be pulled, but its owner and other bots cannot" do
      owner = foe(1, 5.0, %{type: :player, entity_type: 20, guid: 0x2000_0003, duel_opponent: warrior().guid})
      bot = foe(2, 6.0, %{hurtable_pet?: true, owner_guid: owner.guid, duel_opponent: warrior().guid})
      other = foe(3, 4.0, %{hurtable_pet?: true, owner_guid: 0x2000_0002})
      timed = run(@tier_8, [owner, bot, other])

      assert [_] = damage(timed, owner.guid, @opening)
      assert moves(timed, owner.guid) == []
      assert [_] = moves(timed, bot.guid)
      assert damage(timed, other.guid, @opening) == []
      assert moves(timed, other.guid) == []
    end

    test "a crowd-control immune creature takes damage without moving" do
      foe = foe(1, 6.0, %{cc_immune?: true})
      timed = run(@tier_8, [foe])

      assert [_] = damage(timed, foe.guid, @opening)
      assert moves(timed, foe.guid) == []
    end

    test "a pull goes no further than its row's 10 m" do
      # Cast the proxy itself to check the movement cap independently of the opening area.
      foe = foe(1, 14.0, %{hit_radius: 8.0})
      assert [to] = moves(run(@pull, [foe], foe.guid), foe.guid)
      assert_in_delta flat(to, foe.position), 10.0, 0.01
    end

    test "210012 is the only Pushback row in the tables that names a Pull row" do
      rows =
        for e <- Store.list(:spell4_effects),
            Map.get(e, :effectType) == 0x04 and Map.get(e, :dataBits00) == 17,
            %{ccStatesId: 18} <- [Store.cc_state_additional_data(Map.get(e, :dataBits07))],
            do: {e.id, e.spellId}

      assert rows == [{210_012, @opening}]
    end

    test "another kind 3 pull (Generic Pull - 15m) still moves no one" do
      foe = foe(1, 6.0)
      assert moves(run(36_225, [foe], foe.guid), foe.guid) == []
      assert [_] = moves(run(@pull, [foe], foe.guid), foe.guid)
    end
  end

  test "in a zone, the foe is pulled at once and the opening hit takes no stack of Whirlwind's Empower" do
    {zone, world} = start_zone()
    player = enter_player(zone, 13_411, class: 1, level: 50, position: @pos, health: 100_000)
    foe = spawn_creature(world, ahead(@pos, 0.0, 6.0), level: 50, health: 1_000_000)

    Instance.change_vital(zone, player, 6, 1_000)
    CombatCase.cast(zone, player, {:spell4, @tier_8})

    # Well before the second pulse, and sooner than its chase would bring it (it fails without the pull).
    eventually(fn -> flat(CombatCase.creature(zone, foe).entity.position, @pos) < 2.0 end, 400)
    eventually(fn -> Caster.casting?(zone_state(zone).player_info[player].caster) end)

    finished =
      eventually(fn ->
        info = zone_state(zone).player_info[player]
        if not Caster.casting?(info.caster), do: info
      end)

    # One stack for each of the six pulses.
    assert Auras.stack_counts(finished.auras)[@empower] == 6
  end

  defp successes(timed, spell4_id),
    do: for({t, {:spell_success, ^spell4_id, hit}} <- timed, do: {t, hit})

  defp damage(timed, guid, spell4_id),
    do: for({t, {:damage, ^guid, amount, %{spell4_id: ^spell4_id}}} <- timed, do: {t, amount})

  defp moves(timed, guid), do: for({_t, {:forced_move, ^guid, to}} <- timed, do: to)

  defp flat({x, _, z}, {px, _, pz}), do: :math.sqrt((x - px) ** 2 + (z - pz) ** 2)

  defp foes(distances) do
    for {distance, n} <- Enum.with_index(distances, 1), do: foe(n, distance)
  end

  defp foe(n, distance, extra \\ %{}) do
    Map.merge(
      %{
        guid: 0x4000_0000 + n,
        type: :creature,
        entity_type: 0,
        position: ahead(@pos, 0.0, distance),
        rotation: {0.0, 0.0, 0.0},
        hit_radius: 1.0,
        faction: 171,
        level: 50,
        health: 100_000,
        max_health: 100_000,
        shield: 0,
        max_shield: 0,
        properties: %{},
        alive?: true,
        vitals: %{}
      },
      extra
    )
  end

  defp warrior do
    %{
      guid: 0x2000_0001,
      type: :player,
      entity_type: 20,
      position: @pos,
      rotation: {0.0, 0.0, 0.0},
      hit_radius: 1.0,
      faction: 166,
      level: 50,
      health: 100_000,
      max_health: 100_000,
      shield: 0,
      max_shield: 0,
      properties: PlayerProperties.base(1, 50),
      alive?: true,
      class: 1,
      vitals: %{6 => 1_000.0},
      abilities: [],
      action_set: [],
      auras: []
    }
  end

  # The cast and everything it schedules, in time order: [{time, action}].
  defp run(spell4_id, units, target \\ 0) do
    counter = :counters.new(1, [])

    world = %{
      units_near: fn _position, _radius -> units end,
      unit: fn guid -> Enum.find(units, &(&1.guid == guid)) end,
      random: fn
        95, 103 -> 100
        1, 10_000 -> 9_999
        0, _total -> 0
      end,
      effect_id: fn ->
        :counters.add(counter, 1, 1)
        :counters.get(counter, 1)
      end
    }

    {caster, actions} =
      Caster.cast(Caster.new(), %{spell4_id: spell4_id, target_id: target}, warrior(), 0)

    drain(caster, Enum.map(actions, &{0, &1}), [], world)
  end

  defp drain(_caster, [], done, _world), do: Enum.reverse(done)

  defp drain(caster, [{t, action} | rest], done, world) do
    {caster, at, more} =
      case action do
        {:schedule, delay, id} ->
          {caster, more} = Caster.execute(caster, id, warrior(), t + delay, world)
          {caster, t + delay, more}

        {:delayed_cast, delay, request} ->
          {caster, more} = Caster.cast(caster, request, warrior(), t + delay)
          {caster, t + delay, more}

        {:impact, delay, _target, landed, _blocked} ->
          {caster, t + delay, landed}

        _ ->
          {caster, t, []}
      end

    queue = Enum.sort_by(rest ++ Enum.map(more, &{at, &1}), &elem(&1, 0))
    drain(caster, queue, [{t, action} | done], world)
  end
end
