defmodule BezgelorWorld.Spell.ClassFieldTest do
  @moduledoc """
  GitHub #2304: a field that a player's ability leaves for some seconds (Telekinetic Storm, Rejuvenator, Radiate) gave its
  ticks once, to who stood in it as it landed. They went on wherever that unit ran, and who walked in later took none. It
  looks who is in it every 250 ms now (`Spell.GroundField.class_field?/1`, `Spell.Caster`, `stand_field/10`).

  Most tests here run the casts themselves on a clock of their own, with the units placed by the time since the start.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{Auras, Caster, GroundField, PlayerProperties}
  alias BezgelorWorld.Zone.Instance

  @pos {1_000.0, 10.0, 1_000.0}
  @caster 0x2000_0001

  # Telekinetic Storm at 5 Psi Points: 7 s, a tick a second, 8 m, 5 foes. Pyrokinetic Flame at tiers 0 and 8: 6 s, 10 m.
  @storm 32_834
  @flame 43_973
  @flame_t8 61_150
  # Nullifier: 6 s, a square ahead of the Medic. Rejuvenator: 8 s, a tick every 0.5 s.
  @nullifier 58_868
  @rejuvenator 40_664
  # Radiate: 6 s, a tick every 2 s, 10 m round its Warrior.
  @radiate 60_883
  # UnitProperty2: Assault Rating.
  @assault_rating 35

  test "the rule finds the classes' fields that tick, and no other spell of theirs" do
    handled = [22_866, 25_601, 35_779, 63_072]

    found =
      for id <- 1..90_000,
          {:ok, spell4} <- [Store.get(:spells, id)],
          GroundField.class_field?(spell4),
          uniq: true do
        spell4.base_spell_id
      end

    assert Enum.sort(found -- handled) ==
             [
               19_038,
               19_041,
               19_042,
               19_043,
               19_044,
               23_339,
               24_878,
               25_687,
               28_129,
               38_237,
               39_169
             ]
  end

  describe "a field that stays" do
    test "ticks on who walks in, not on who has left, and again on who comes back, at every tier" do
      point = ahead(@pos, 0.0, 15.0)

      for id <- Store.spell4_ids_for_base(25_687) do
        units = fn t ->
          [
            foe(1, 15.0),
            foe(2, if(t < 1_100, do: 16.0, else: 60.0)),
            foe(3, if(t < 600, do: 60.0, else: 16.0)),
            foe(4, if(t in 1_100..1_699, do: 60.0, else: 14.0))
          ]
        end

        timed = run(%{spell4_id: id, ground_position: point}, units)
        # (at once, and not as the field ends: 3 in 3 s)
        assert ticks(timed, 1) == [0, 1_000, 2_000], "Spell4 #{id}"
        assert ticks(timed, 2) == [0, 1_000], "Spell4 #{id} went on hurting a foe who had left"

        assert ticks(timed, 3) == [750, 1_750, 2_750],
               "Spell4 #{id}: a foe who walked in took #{inspect(ticks(timed, 3))}"

        assert ticks(timed, 4) == [0, 1_000, 1_750, 2_750],
               "Spell4 #{id}: a foe who came back took #{inspect(ticks(timed, 4))}"
      end
    end

    test "stands for its time with nobody in it, and takes who comes then" do
      units = fn t -> [foe(1, if(t < 2_100, do: 60.0, else: 8.0))] end
      timed = run(%{spell4_id: @nullifier}, units)
      assert [_ | _] = auras(timed, 1), "the field was over before the foe came"

      assert Enum.any?(timed, &match?({0, {:schedule_finish, ms, _}} when ms >= 6_000, &1)),
             "the client was to be told at once that the empty field is over"
    end

    test "for allies takes the ones inside and its Medic, no foe" do
      point = ahead(@pos, 0.0, 15.0)
      ally = &%{caster(4) | guid: @caster + 1, position: ahead(@pos, 0.0, &1)}

      # The Medic walks in after a second and out again after three.
      medic = fn t -> %{caster(4) | position: if(t in 900..3_100, do: point, else: @pos)} end
      units = fn t -> [ally.(if(t < 1_100, do: 15.0, else: 60.0)), foe(1, 15.0)] end
      timed = run(%{spell4_id: @rejuvenator, ground_position: point}, units, medic)

      assert ticks_of(timed, @caster + 1) == [0, 500, 1_000]
      assert ticks_of(timed, @caster) == [1_000, 1_500, 2_000, 2_500, 3_000]
      assert ticks(timed, 1) == []
    end
  end

  describe "a field that goes with a unit" do
    test "follows the foe it was cast at, who takes every tick, and stays where that foe dies" do
      # (the rows of Telekinetic Storm and Polarity Field have a delayTime of a tick, Pyrokinetic Flame's has none)
      for {id, seconds, first} <- [{@storm, 7, 1_000}, {@flame, 6, 0}, {38_975, 10, 1_000}] do
        units = fn t ->
          far = if t < 1_100, do: 15.0, else: 50.0

          dead =
            if t < 3_100,
              do: %{},
              else: %{alive?: false, health: 0, position: ahead(@pos, 0.0, 90.0)}

          [Map.merge(foe(1, far), dead), foe(2, 17.0), foe(3, 52.0)]
        end

        timed = run(%{spell4_id: id, target_id: 0x4000_0001}, units)

        assert Enum.filter(ticks(timed, 1), &(&1 <= 3_000)) == Enum.to_list(first..3_000//1_000),
               "Spell4 #{id} lost the foe it is on"

        assert ticks(timed, 2) == Enum.to_list(first..1_000//1_000),
               "Spell4 #{id} did not go with its foe"

        assert ticks(timed, 3) == Enum.to_list((1_250 + first)..(seconds * 1_000)//1_000),
               "Spell4 #{id}"
      end
    end

    test "Radiate goes with its Warrior" do
      warrior = fn t ->
        %{caster(1) | position: if(t < 2_100, do: @pos, else: ahead(@pos, 0.0, 50.0))}
      end

      timed = run(%{spell4_id: @radiate}, fn _t -> [foe(1, 5.0), foe(2, 52.0)] end, warrior)
      assert ticks(timed, 1) == [0, 2_000]
      assert ticks(timed, 2) == [2_250, 4_250]
    end
  end

  describe "as in the retail logs, who stands in a field throughout is hit" do
    # Pyrokinetic Flame 7 times in 6 s, Radiate 4 times, Unsteady Miasma 3 times in 3 s, Telekinetic Storm 7 times in
    # 7 s, Polarity Field 10 times in 10 s; Rejuvenator and Nullifier cast their spell at once and until they end.
    for {name, id, expected} <- [
          {"Pyrokinetic Flame", 43_973, 0..6_000//1_000},
          {"Radiate", 60_883, 0..6_000//2_000},
          {"Unsteady Miasma", 41_491, 0..2_000//1_000},
          {"Nullifier", 58_868, 0..6_000//1_000},
          {"Telekinetic Storm", 32_834, 1_000..7_000//1_000},
          {"Polarity Field", 38_975, 1_000..10_000//1_000}
        ] do
      test name do
        near = fn _t -> [foe(1, 8.0)] end
        request = %{spell4_id: unquote(id), target_id: 0x4000_0001}

        request =
          if unquote(id) == 41_491,
            do: Map.merge(request, %{target_id: 0, ground_position: ahead(@pos, 0.0, 8.0)}),
            else: request

        assert ticks(run(request, near), 1) == Enum.to_list(unquote(Macro.escape(expected)))
      end
    end

    test "Rejuvenator" do
      point = ahead(@pos, 0.0, 15.0)
      ally = %{caster(4) | guid: @caster + 1, position: point}
      request = %{spell4_id: @rejuvenator, ground_position: point}
      timed = run(request, fn _t -> [ally] end, fn _t -> caster(4) end)
      assert ticks_of(timed, @caster + 1) == Enum.to_list(0..8_000//500)
    end
  end

  test "who gets a field's ticks back from another field of the same spell is not hit for it at once" do
    # From 1 s to 2 s foe 1 holds the ticks of another cast of the spell, as a second field's.
    aura_casts = fn t ->
      fn _guid, _spell4, _caster ->
        if t in 1_000..1_999, do: [%{cast_id: -1, ticks?: true}], else: []
      end
    end

    timed =
      run(
        %{spell4_id: @flame, target_id: 0x4000_0001},
        fn _t -> [foe(1, 15.0)] end,
        fn _t -> nil end,
        aura_casts
      )

    assert [_, {back, aura}] =
             for(
               {t, {:apply_aura, 0x4000_0001, %{periodic: %{tick_ms: 1_000}} = a}} <- timed,
               do: {t, a}
             )

    assert back == 2_000

    assert %{next_tick_at: 3_000} = Auras.first_tick(aura, back),
           "two fields taking turns would hit at every turn"
  end

  test "five foes at a time: the place of one who leaves goes to another" do
    units = fn t ->
      for n <- 1..6, do: foe(n, if(n == 2 and t >= 1_100, do: 60.0, else: 14.0 + n))
    end

    timed = run(%{spell4_id: @storm, target_id: 0x4000_0001}, units)
    assert ticks(timed, 2) == [1_000]
    assert ticks(timed, 6) == [2_250, 3_250, 4_250, 5_250, 6_250]
    for n <- [1, 3, 4, 5], do: assert(ticks(timed, n) == Enum.to_list(1_000..7_000//1_000))
  end

  test "what a hit leaves on a foe for a time of its own stays when they leave: tier 8 Pyrokinetic Flame's Weaken" do
    units = fn t ->
      [
        foe(1, 15.0),
        foe(2, if(t < 1_100, do: 16.0, else: 60.0)),
        foe(3, if(t < 5_100, do: 60.0, else: 16.0))
      ]
    end

    timed = run(%{spell4_id: @flame_t8, target_id: 0x4000_0001}, units)

    assert Enum.sort(for a <- auras(timed, 3), a.type == 11, do: a.duration) == [4_000, 4_000],
           "a foe hit in the field's last second is weakened for the whole time"

    # What foe 2 holds after they left, by the zone's own bookkeeping.
    held =
      for {t, action} <- timed, reduce: Auras.new() do
        held ->
          case action do
            {:apply_aura, 0x4000_0002, aura} ->
              held |> Auras.add(aura, t) |> elem(0)

            {:remove_auras, 0x4000_0002, selector, reason, opts} ->
              held |> Auras.remove(selector, reason, opts) |> elem(0)

            _ ->
              held
          end
      end

    assert held |> Map.values() |> Enum.map(& &1.type) |> Enum.sort() == [11, 11],
           "the Weaken stays for its 4 s and the damage goes"
  end

  test "a dead caster's field lets go of who leaves and takes in nobody" do
    dead = fn t -> if t < 1_100, do: caster(3), else: %{caster(3) | alive?: false, health: 0} end

    units = fn t ->
      [
        foe(1, 15.0),
        foe(2, if(t < 1_600, do: 16.0, else: 60.0)),
        foe(3, if(t < 1_600, do: 60.0, else: 16.0))
      ]
    end

    timed = run(%{spell4_id: @storm, target_id: 0x4000_0001}, units, dead)
    assert ticks(timed, 1) == Enum.to_list(1_000..7_000//1_000)
    assert ticks(timed, 2) == [1_000]
    assert ticks(timed, 3) == []
  end

  test "a caster who leaves the zone takes the field along" do
    {caster, [{:schedule, _, id} | _]} =
      start(%{spell4_id: @storm, target_id: 0x4000_0001}, caster(3))

    {caster, _} = Caster.execute(caster, id, caster(3), 0, world([foe(1, 15.0), foe(2, 16.0)]))
    {caster, actions} = Caster.leave(caster, 0x22, caster(3), 500)

    for n <- [1, 2],
        do:
          assert(
            Enum.any?(
              actions,
              &match?({:remove_auras, guid, _, _, _} when guid == 0x4000_0000 + n, &1)
            )
          )

    assert Enum.any?(actions, &match?({:to_all, :server_spell_finish, _}, &1))
    refute Map.has_key?(caster.finishing, id)
  end

  test "in a zone: an ally walks into a Rejuvenator field and out of it, also once its Medic is dead" do
    {zone, _world} = start_zone()
    medic = enter_player(zone, 23_041, class: 4, level: 50, position: @pos)
    point = ahead(@pos, 0.0, 15.0)
    outside = ahead(@pos, 0.0, -40.0)

    [stays, walks] =
      for id <- [23_042, 23_043], do: enter_player(zone, id, level: 50, position: outside)

    move(zone, stays, point)

    request = %{
      spell4_id: @rejuvenator,
      target_id: 0,
      ground_position: point,
      user_initiated: false
    }

    Instance.cast_spell(zone, medic, request)
    eventually(fn -> held(zone, stays) != [] end, 3_000, "the field took nobody")
    assert held(zone, walks) == []

    move(zone, walks, point)
    eventually(fn -> held(zone, walks) != [] end, 2_000, "who walked in was not taken")

    Instance.death_admin(zone, medic, :kill)
    assert zone_state(zone).player_info[medic].ghost != nil
    move(zone, walks, outside)

    # Both hold what ends with the field at one moment, so one alone without it was let go by the field.
    eventually(
      fn ->
        state = zone_state(zone)
        held_in(state, walks) == [] and held_in(state, stays) != []
      end,
      9_000,
      "the field held the ally who had walked out until its end"
    )

    assert_consistent(zone)
  end

  test "in a zone: who walks into a field takes the power its caster has then" do
    {zone, world} = start_zone()
    esper = enter_player(zone, 23_051, class: 3, level: 50, position: @pos)

    [stays, walks] =
      for distance <- [10.0, 60.0] do
        foe = spawn_creature(world, ahead(@pos, 0.0, distance), level: 50, health: 50_000_000)

        :ok =
          Instance.update_creature(
            zone,
            foe,
            &Map.merge(&1, %{auto_attack: false, script_flags: %{stationary: true}})
          )

        foe
      end

    Instance.cast_spell(zone, esper, %{spell4_id: @storm, target_id: stays, user_initiated: false})

    eventually(fn -> power_on(zone, stays) != nil end, 3_000, "the field took nobody")
    laid = power_on(zone, stays)
    assert power_on(zone, walks) == nil

    # The Esper gets a rating of 5,000 more while the field lies there.
    {world_id, instance} = zone

    :sys.replace_state(Instance.via_tuple(world_id, instance), fn state ->
      update_in(
        state.player_info[esper].properties,
        &Map.update(&1, @assault_rating, 5_000.0, fn v -> v + 5_000.0 end)
      )
    end)

    :ok =
      Instance.update_creature(zone, walks, &put_in(&1.entity.position, ahead(@pos, 0.0, 12.0)))

    eventually(fn -> power_on(zone, walks) != nil end, 3_000, "who came in was not taken")

    assert_in_delta power_on(zone, walks), laid + 5_000.0, 0.01

    assert_in_delta power_on(zone, stays),
                    laid,
                    0.01,
                    "who was inside keeps the power of when it came in"
  end

  # -- helpers ---------------------------------------------------------------------------

  # The Assault Rating of the caster that the field's ticks on a creature strike with, nil without them.
  defp power_on(zone, guid) do
    Enum.find_value(Map.get(creature(zone, guid), :auras) || %{}, fn
      {_, %{spell4_id: @storm, periodic: %{caster: caster}}} ->
        Map.get(caster.properties, @assault_rating, 0.0)

      _ ->
        nil
    end)
  end

  # The field's own rows on a player, as the zone holds them.
  defp held(zone, guid), do: zone |> zone_state() |> held_in(guid)

  defp held_in(state, guid) do
    for {_, %{spell4_id: @rejuvenator} = aura} <- Map.get(state.player_info[guid], :auras) || %{},
        do: aura
  end

  defp foe(n, distance) do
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
    }
  end

  defp caster(class) do
    %{
      guid: @caster,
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
      properties: PlayerProperties.base(class, 50),
      alive?: true,
      class: class,
      vitals: %{},
      abilities: [],
      action_set: [],
      auras: []
    }
  end

  defp auras(timed, n),
    do: for({_t, {:apply_aura, guid, aura}} <- timed, guid == 0x4000_0000 + n, do: aura)

  defp ticks(timed, n), do: ticks_of(timed, 0x4000_0000 + n)

  # When a unit takes the field's ticks, in ms, as the zone counts them (`Auras`): each periodic aura's, up to its end or
  # its removal.
  defp ticks_of(timed, guid) do
    for {t, {:apply_aura, ^guid, %{periodic: %{tick_ms: tick}} = aura}} <- timed,
        # (Pyrokinetic Flame heals round its foe by a row of its own, every 950 ms)
        tick != 950,
        gone = for({at, {:remove_auras, ^guid, _, _, _}} <- timed, at > t, do: at),
        at <- due(Auras.new() |> Auras.add(aura, t) |> elem(0), t + aura.duration),
        Enum.all?(gone, &(at < &1)),
        uniq: true,
        do: at
  end

  defp due(auras, until) do
    [%{next_tick_at: at}] = Map.values(auras)

    case Auras.advance_ticks(auras, at) do
      {auras, [_]} when at <= until -> [at | due(auras, until)]
      _ -> []
    end
  end

  # The field spell itself, as its ability casts it: it goes off at 0.
  defp start(request, unit) do
    request = Map.merge(%{target_id: 0, user_initiated: false}, request)
    {caster, actions} = Caster.cast(Caster.new(), request, unit, 0)
    {caster, Enum.filter(actions, &match?({:schedule, _, _}, &1))}
  end

  defp run(request, units, caster_at \\ fn _t -> nil end, aura_casts \\ nil) do
    unit = &(caster_at.(&1) || caster(3))
    {caster, [{:schedule, delay, id} | _]} = start(request, unit.(0))

    world = fn t ->
      if aura_casts,
        do: Map.put(world(units.(t)), :aura_casts, aura_casts.(t)),
        else: world(units.(t))
    end

    drain(caster, [{delay, id}], unit, world, delay, [])
  end

  # The field's own cast from its execution on (what it proxies is not run), times counted from there.
  defp drain(_caster, [], _unit, _world, _from, done), do: done

  defp drain(caster, [{at, id} | rest], unit, world, from, done) do
    t = at - from
    {caster, actions} = Caster.execute(caster, id, unit.(t), at, world.(t))
    looks = for {:schedule, wait, ^id} <- actions, do: {at + wait, id}
    drain(caster, rest ++ looks, unit, world, from, done ++ Enum.map(actions, &{t, &1}))
  end

  defp world(units) do
    %{
      units_near: fn _position, _radius -> units end,
      unit: fn guid -> Enum.find(units, &(&1.guid == guid)) end,
      random: fn low, _high -> low end,
      effect_id: fn -> System.unique_integer([:positive]) end
    }
  end
end
