defmodule BezgelorWorld.Spell.PhasedCastOverTest do
  @moduledoc """
  A multiphase cast that leaves auras is over for the server once its last phase has run and its hits have landed
  (`{:cast_over, id}`): the cast that proxied it and its field unit wait no longer. Only its ServerSpellFinish waits for
  the auras (`{:late_finish, data}`), which would drop their buffs on the client.
  """
  use ExUnit.Case, async: true

  alias BezgelorCore.{AI, Entity}
  alias BezgelorWorld.Spell.{Caster, PlayerProperties, Unit}

  @pos {100.0, 0.0, 100.0}
  # "Warrior - Flash Bang - CC": a hit and a crowd control of 3.75 s, in one phase. Cast here by a Stalker, whose
  # weapon's animation for it has a moment for the hit.
  @flash_bang 47_202
  # Stagger: a stun in the first of its four phases.
  @stagger 38_780
  # A quest's cannon, aimed at the ground: a phase that proxies its shot at the field unit, and a look of 1.5 s.
  @veggie_cannon 34_617
  # The field Restraint casts: five pulses in 4 s, a root of 3 s.
  @restraint 38_836
  @press 99

  test "it is over when its last hit has landed, and no sooner" do
    {caster, id, _foe, actions} = run(@flash_bang, player(5), %{parent_cast_id: @press}, waiting_press())
    assert Enum.any?(actions, &match?({:apply_aura, _, _}, &1))
    # (a second one is its Multi-Hit)
    assert %{impact_results: hits} = caster.finishing[id]
    assert hits > 0
    refute over(actions, id), "it was over with its hit on the way"
    assert caster.finishing[@press].children == 1
    assert Caster.open_casts?(caster)

    caster =
      for _ <- 2..hits//1, reduce: caster do
        caster ->
          assert {caster, []} = Caster.finish_impact_result(caster, id)
          caster
      end

    {caster, landed} = Caster.finish_impact_result(caster, id)
    assert over(landed, id), "it was not over with its hit landed: #{inspect(landed)}"
    assert finishes(landed) == [@press], "the press still waited"
    refute Caster.open_casts?(caster), "a cast that waits only for its auras counts as open"

    # Its own Finish: not while the aura is on, then once, and it ends nothing else.
    {caster, [{:schedule_finish, _, ^id}]} = Caster.finish_due(caster, id, fn [_] -> {:until, 5_000} end, 2_000)
    assert {caster, [{:late_finish, <<^id::little-32>>}]} = Caster.finish_due(caster, id, fn [_] -> :none end, 5_100)
    assert caster.finishing == %{}
  end

  test "its field unit goes when it is over, once" do
    {caster, id, _foe, actions} = run(@veggie_cannon, player(1), %{place_field_unit: true})
    assert over(actions, id)
    assert [{:spawn_field_unit, %{guid: field}}] = for({:spawn_field_unit, _} = a <- actions, do: a)
    assert [^field] = for(a <- actions, elem(a, 0) == :despawn_field_unit, do: elem(a, 1))
    assert {_caster, [{:late_finish, _}]} = Caster.finish_due(caster, id, fn _ -> :none end, 9_000)
  end

  test "a caster who leaves the zone ends it on the clients at once" do
    unit = player(5)
    {caster, id, _foe, actions} = run(@stagger, unit)
    assert over(actions, id)
    assert finishes(actions) == []
    {caster, left} = Caster.leave(caster, 0x22, unit, 3_000)
    assert id in finishes(left), "the client keeps the cast of a player who left"
    refute is_map_key(caster.finishing, id)
  end

  # A ChanneledField (Restraint's root) is over at its last pulse in the same way.
  test "a field is over at its last pulse: the cast that proxied it waits no longer, only its packet does" do
    {caster, id, _foe, actions} =
      run(@restraint, player(3), %{parent_cast_id: @press}, waiting_press())

    assert Enum.count(actions, &match?({:to_all, :server_spell_go, _}, &1)) == 5
    caster = landed(caster, id)
    assert caster.finishing[id].over, "it was not over"
    refute is_map_key(caster.finishing, @press), "the press still waited"
    refute Caster.open_casts?(caster)
    refute Caster.holds_unit?(caster), "a creature that leaves would stay for it"

    {caster, [{:schedule_finish, _, ^id}]} =
      Caster.finish_due(caster, id, fn [_] -> {:until, 9_000} end, 6_000)

    assert {caster, [{:late_finish, <<^id::little-32>>}]} =
             Caster.finish_due(caster, id, fn [_] -> :none end, 9_100)

    assert caster.finishing == %{}
  end

  # The client lets a field's visuals go at the last Go it counts on, and that one never comes here.
  test "a field that ends before its last pulse gets its Finish at once" do
    {caster, _id, _foe, actions} = run(@restraint, player(3), %{}, Caster.new(), gone_after: 1)
    assert Enum.any?(actions, &match?({:apply_aura, _, _}, &1))
    caster = Enum.reduce(Map.keys(caster.finishing), caster, &landed(&2, &1))
    assert caster.finishing == %{}, "its Finish waited: #{inspect(caster.finishing)}"
  end

  # An activation is the caster's cast on the client whatever its method (its Start says "use creature overrides").
  test "a field a unit's activation cast does not wait" do
    {caster, id, foe, actions} = run(@restraint, player(3), %{activate_unit: 0x4000_0001})
    assert Enum.any?(actions, &match?({:apply_aura, _, _}, &1)), inspect(foe.guid)
    refute is_map_key(landed(caster, id).finishing, id)
  end

  defp landed(caster, id) do
    case caster.finishing[id] do
      %{impact_results: n} when n > 0 ->
        caster |> Caster.finish_impact_result(id) |> elem(0) |> landed(id)

      _ ->
        caster
    end
  end

  defp over(actions, id), do: {:cast_over, id} in actions

  defp finishes(actions), do: for({:to_all, :server_spell_finish, <<id::little-32>>} <- actions, do: id)
  # A cast that waits for the one it proxied.
  defp waiting_press do
    %{Caster.new() | finishing: %{@press => %{due: true, held: false, children: 1, parent: nil}}}
  end

  defp player(class, attrs \\ %{}) do
    vitals = Map.new(0..30, &{&1, 1_000.0})

    Map.merge(
      %{
        guid: 0x2000_0001,
        type: :player,
        entity_type: 20,
        position: @pos,
        rotation: {0.0, 0.0, 0.0},
        hit_radius: 1.0,
        faction: 167,
        level: 15,
        health: 1_000,
        max_health: 1_000,
        shield: 0,
        max_shield: 0,
        properties: PlayerProperties.base(class, 15) |> Map.put(35, 100.0) |> Map.put(36, 100.0),
        alive?: true,
        class: class,
        race: 1,
        sex: 0,
        vitals: vitals,
        abilities: [],
        action_set: [],
        auras: [],
        aura_casters: []
      },
      attrs
    )
  end

  # A Dominion creature, hostile to Exile players (167), `distance` m from the caster.
  defp creature(distance) do
    {x, y, z} = @pos

    Unit.from_creature(%{
      entity: %Entity{
        guid: 0x4000_0001,
        type: :creature,
        creature_id: 70_967,
        position: {x, y, z - distance},
        rotation: {0.0, 0.0, 0.0},
        level: 15,
        health: 5_000,
        max_health: 5_000
      },
      spawn_def: %{faction1: 166, faction2: 166, entity_type: 0},
      ai: AI.new({x, y, z - distance})
    })
  end

  # Casts `spell` at a foe 3 m away and runs all its phases: the caster, the cast's id, the foe and all the actions.
  # `gone_after: n`: the foe leaves the world after the n-th phase.
  defp run(spell, unit, request \\ %{}, caster \\ Caster.new(), opts \\ []) do
    foe = creature(3.0)

    world = %{
      world_id: nil,
      units_near: fn _position, _radius -> [unit, foe] end,
      unit: fn guid -> Enum.find([unit, foe], &(&1.guid == guid)) end,
      random: fn
        95, 103 -> 100
        1, 10_000 -> 9_999
        lo, hi when hi <= 103 -> div(lo + hi, 2)
        _lo, hi -> hi
      end
    }

    request =
      Map.merge(
        %{spell4_id: spell, target_id: foe.guid, client_cast_id: 7, user_initiated: false, ground_position: foe.position},
        request
      )

    {caster, started} = Caster.cast(caster, request, unit, 1_000)
    [{delay, id}] = for {:schedule, delay, id} <- started, do: {delay, id}
    {caster, actions} = phases(caster, id, unit, 1_000 + delay, world, opts[:gone_after])
    {caster, id, foe, started ++ actions}
  end

  defp phases(caster, id, unit, now, world, left) do
    {caster, actions} = Caster.execute(caster, id, unit, now, world)
    left = left && left - 1

    world =
      if left == 0,
        do: %{world | units_near: fn _, _ -> [unit] end, unit: &if(&1 == unit.guid, do: unit)},
        else: world

    case for({:schedule, ms, ^id} <- actions, is_map_key(caster.pending, id), do: ms) do
      [ms] ->
        {caster, more} = phases(caster, id, unit, now + ms, world, left)
        {caster, actions ++ more}

      [] ->
        {caster, actions}
    end
  end
end
