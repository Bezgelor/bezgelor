defmodule BezgelorWorld.Spell.FieldUnitTest do
  @moduledoc """
  A ground-targeted cast's invisible unit at its point (`BezgelorWorld.Spell.FieldUnit`), with the
  client's tables: Fear Fetish Mojo (34610, Spell4Base 20580 names Creature2 4064 "Hostile
  Invisible Unit for Fields (1.2 hit radius)"), GOOP Cannon (36528, 16623, a Proxy aimed at the
  primary target), Tether Mine (38860, 16623, a SummonTrap aimed at the primary target), Voidspring
  (39134, 12045). The client sends a missile with targetFlags 0x2 (Fear Fetish's water ball 6558)
  to the cast's primary target (0x140545760), so the unit is that target.
  """
  use ExUnit.Case, async: true

  alias BezgelorCore.{AI, Entity}
  alias BezgelorData.Store
  alias BezgelorProtocol.ClientOracle
  alias BezgelorWorld.Spell.{Caster, FieldUnit, Missile, PlayerProperties, Unit}
  alias BezgelorWorld.Test.SpellPacketDecode, as: Decode

  @fear_fetish_mojo 34_610
  @fear_fetish 46_291
  @goop_cannon 36_528
  @goop_proxy 69_964
  @tether_mine 38_860
  @voidspring 39_134
  @kick 38_017
  @defense_grid 54_475

  @pos {100.0, 0.0, 100.0}
  @yaw 0.25
  # 12 m from the caster: within the Fetish's 20 m range.
  @point {112.0, 0.5, 100.0}

  defp player do
    %{
      guid: 0x2000_0001,
      type: :player,
      entity_type: 20,
      position: @pos,
      rotation: {@yaw, 0.0, 0.0},
      hit_radius: 1.0,
      faction: 167,
      level: 12,
      health: 300,
      max_health: 600,
      shield: 0,
      max_shield: 0,
      properties: PlayerProperties.base(5, 12) |> Map.put(36, 100.0) |> Map.put(35, 100.0),
      alive?: true,
      class: 5,
      vitals: %{},
      abilities: [],
      action_set: [],
      auras: []
    }
  end

  # A creature as the zone sees it (a Moodie of objective 10488's TargetGroup).
  defp creature(guid, creature_id, position) do
    Unit.from_creature(%{
      entity: %Entity{
        guid: guid,
        type: :creature,
        creature_id: creature_id,
        position: position,
        rotation: {0.0, 0.0, 0.0},
        level: 8,
        health: 1000,
        max_health: 1000
      },
      spawn_def: %{faction1: 171, faction2: 171, entity_type: 0},
      ai: AI.new(position)
    })
  end

  defp world(units) do
    %{
      units_near: fn _position, _radius -> units end,
      unit: fn guid -> Enum.find(units, &(&1.guid == guid)) end,
      # No dice: a hit is never deflected (every unit has a base avoid chance) nor a crit or glance.
      random: fn
        95, 103 -> 100
        1, 10_000 -> 9_999
        low, _high -> low
      end
    }
  end

  defp cast(request, unit \\ player()), do: Caster.cast(Caster.new(), request, unit, 1_000)

  defp cast_id(actions), do: hd(for {:schedule, _, id} <- actions, do: id)

  defp packet(actions, op), do: hd(for {_, ^op, bin} <- actions, do: bin)

  defp field(actions), do: hd(for {:spawn_field_unit, field} <- actions, do: field)

  defp check_packets(actions) do
    if ClientOracle.available?() do
      for {_, opcode, payload} <- actions,
          is_atom(opcode) and is_binary(payload),
          do: assert({^opcode, :ok} = {opcode, ClientOracle.accepts?(opcode, payload)})
    end
  end

  test "the data: each spell's base names its positional unit, a Simple invisible unit; Kick none" do
    for {id, creature_id} <- [
          {@fear_fetish_mojo, 4064},
          {@goop_cannon, 16_623},
          {@tether_mine, 16_623},
          {@voidspring, 12_045}
        ] do
      {:ok, spell4} = Store.get(:spells, id)
      assert Store.spell4_target_type(spell4) == 4
      assert Store.spell4_positional_unit(spell4) == creature_id

      {:ok, creature} = BezgelorData.get_creature(creature_id)
      assert creature.creation_type == 10
      assert creature.description =~ "Invisible Unit for Field Spell Visuals"
    end

    {:ok, kick} = Store.get_spell4_for_tier(@kick, 1)
    assert Store.spell4_positional_unit(kick) == nil
  end

  test "a positional unit that is an ordinary creature is created as one, at the point; it does not fight" do
    # Tower Defender's Flame Tower (45459): the fire the player sees is the model of its unit, 46778.
    {:ok, flame} = Store.get(:spells, 45_459)
    assert Store.spell4_positional_unit(flame) == 46_778
    tower = FieldUnit.new(flame, @point, player())
    assert %{entity_type: 0, keep_height: true} = FieldUnit.spawn_def(tower)

    unit = FieldUnit.unit(tower)
    refute Unit.attackable?(unit)
    assert Unit.attackable?(%{unit | field_unit?: false})

    # Nor would a creature that fights elsewhere (an Osun Acolyte, 46782), placed as a field unit.
    fighter = %{entity: %Entity{guid: 1, type: :creature, creature_id: 46_782, level: 50}, spawn_def: %{}}
    assert BezgelorWorld.Zone.CreatureCombat.combatant?(fighter)
    refute BezgelorWorld.Zone.CreatureCombat.combatant?(%{fighter | spawn_def: FieldUnit.spawn_def(tower)})

    # The invisible units stay Simple entities.
    assert %{entity_type: 10, keep_height: false} = FieldUnit.spawn_def(%{tower | creature_id: 16_623})
  end

  test "a field with a cooldown is placed again once that is over, while the first still stands" do
    # Flame Tower (45459): 21 s on the ground, 7.5 s of cooldown (its refusal: the plug challenge's flow test).
    press = fn id -> %{spell4_id: 45_459, client_cast_id: id, ground_position: @point, user_initiated: true} end
    placed? = fn actions -> Enum.any?(actions, &match?({:spawn_field_unit, _}, &1)) end

    {caster, actions} = Caster.cast(Caster.new(), press.(1), player(), 1_000)
    assert placed?.(actions)
    # The cooldown starts as the cast goes off; a second press before that is refused.
    [{:schedule, ms, first} | _] = for {:schedule, _, _} = step <- actions, do: step
    {_, actions} = Caster.cast(caster, press.(2), player(), 1_000)
    refute placed?.(actions)
    {caster, _} = Caster.execute(caster, first, player(), 1_000 + ms)
    {caster, actions} = Caster.cast(caster, press.(3), player(), 1_000 + ms + 7_600)
    assert placed?.(actions)
    assert Enum.count(caster.pending, fn {_, cast} -> cast.spell4.id == 45_459 end) == 2
  end

  test "Defense Grid's field is laid where the caster stands; a proxied cast of it lays none" do
    {_caster, actions} = cast(%{spell4_id: @defense_grid, client_cast_id: 7})
    assert %{creature_id: 16_623, position: @pos} = field(actions)

    {_caster, actions} = cast(%{spell4_id: @defense_grid, user_initiated: false})
    refute Enum.any?(actions, &match?({:spawn_field_unit, _}, &1))
  end

  describe "Fear Fetish Mojo (34610) placed 12 m away" do
    test "the field unit is placed first, at the point, facing as the caster; it is the start's primary target" do
      {_caster, actions} =
        cast(%{spell4_id: @fear_fetish_mojo, client_cast_id: 7, ground_position: @point})

      assert [{:spawn_field_unit, field} | rest] = actions
      assert %{creature_id: 4064, position: @point, yaw: @yaw, owner: 0x2000_0001} = field

      start = Decode.start(packet(rest, :server_spell_start))
      assert start.primary_target_id == field.guid
      assert start.field_position == @point

      def = FieldUnit.spawn_def(field)
      assert %{guid: guid, entity_type: 10, respawn_time_ms: 0, field_unit: 0x2000_0001} = def
      assert guid == field.guid

      check_packets(actions)
    end

    test "the player's own press: the confirm names the field unit as its primary target" do
      {_caster, actions} =
        cast(%{
          spell4_id: @fear_fetish_mojo,
          client_cast_id: 7,
          confirm_cast: true,
          ground_position: @point
        })

      field = field(actions)
      confirm = Decode.confirm(packet(actions, :server_spell_confirm_cast))
      assert confirm.primary_target_id == field.guid
      assert confirm.position == @point
      assert Decode.start(packet(actions, :server_spell_start)).primary_target_id == field.guid

      check_packets(actions)
    end

    test "its circle takes the Moodies at the point, never the field unit; the field unit is not a unit it hit" do
      {caster, actions} =
        cast(%{spell4_id: @fear_fetish_mojo, client_cast_id: 7, ground_position: @point})

      field = field(actions)

      # The zone's world has the field unit at the point, beside two Moodies, of their spawns'
      # faction (1017): the Fetish takes foes, and 171 is friendly to the Exile caster
      # (Spell.AoeTargets).
      # Their guids lie above the field unit's, which comes from the global creature counter
      # (`WorldManager.generate_guid/1`): fixed guids collided with it when this ran early in a VM.
      moodies =
        for {offset, position} <- [{0x1000, {110.0, 0.0, 100.0}}, {0x1001, {114.0, 0.0, 101.0}}],
            do: creature(field.guid + offset, 30_233, position) |> Map.put(:faction, 1017)

      units = [FieldUnit.unit(field) | moodies]

      {_caster, actions} = Caster.execute(caster, cast_id(actions), player(), 1_000, world(units))

      # The Proxy (108390, telegraph targets, up to 5) casts 46291 on each Moodie, not on the field unit, as the
      # water ball reaches them (flags 0x1, 20 m/s: 10 and 14 m, and minMissileSpeed 20 ms).
      children =
        for {:delayed_cast, ms, %{spell4_id: @fear_fetish, target_id: guid}} <- actions, do: {guid, ms}

      assert Enum.sort(children) == Enum.sort([{hd(moodies).guid, 520}, {List.last(moodies).guid, 721}])

      [success] = for {:spell_success, @fear_fetish_mojo, hit} <- actions, do: hit
      assert Enum.sort(success) == Enum.sort(Enum.map(moodies, & &1.guid))

      go =
        Decode.go(
          hd(
            for {_, :server_spell_go, bin} <- actions,
                Decode.go(bin).primary_destination == @point,
                do: bin
          )
        )

      refute field.guid in go.target_ids
      check_packets(actions)
    end

    test "with nothing at the point: no proxy, nothing hit, and its Finish takes the field unit away" do
      {caster, actions} =
        cast(%{spell4_id: @fear_fetish_mojo, client_cast_id: 7, ground_position: @point})

      field = field(actions)
      id = cast_id(actions)

      {caster, actions} =
        Caster.execute(caster, id, player(), 1_000, world([FieldUnit.unit(field)]))

      assert [[]] = for({:spell_success, @fear_fetish_mojo, hit} <- actions, do: hit)
      refute Enum.any?(actions, &match?({:despawn_field_unit, _}, &1))
      assert {:schedule_finish, _hold, ^id} = List.keyfind(actions, :schedule_finish, 0)

      {_caster, actions} = Caster.finish_due(caster, id, fn _ -> :none end, 20_000)
      assert [{:to_all, :server_spell_finish, _}, {:despawn_field_unit, guid}] = actions
      assert guid == field.guid
    end
  end

  describe "a cast that ends early takes its field unit with it" do
    test "GOOP Cannon (1 s cast) cancelled by the player, or interrupted" do
      for stop <- [&Caster.stop(&1, &2), fn caster, _id -> Caster.interrupt(caster, 0x24) end] do
        {caster, actions} =
          cast(%{spell4_id: @goop_cannon, client_cast_id: 7, ground_position: @point})

        field = field(actions)
        assert field.creature_id == 16_623

        {_caster, actions} = stop.(caster, cast_id(actions))
        assert {:despawn_field_unit, field.guid} in actions
      end
    end
  end

  describe "a proxy at the field unit" do
    test "GOOP Cannon's Proxy (aimed at the primary target) casts 69964 at the field unit, at the point" do
      {caster, actions} =
        cast(%{spell4_id: @goop_cannon, client_cast_id: 7, ground_position: @point})

      field = field(actions)
      id = cast_id(actions)
      units = [FieldUnit.unit(field)]

      # Multiphase: run its executions until the Proxy's phase has run.
      proxied =
        Enum.reduce_while(1..8, caster, fn _, caster ->
          {caster, actions} = Caster.execute(caster, id, player(), 5_000, world(units))

          delayed =
            for {:delayed_cast, _, %{spell4_id: @goop_proxy} = r} <- actions, do: {:delayed, r}

          started =
            for {_, :server_spell_start, bin} <- actions,
                s = Decode.start(bin),
                s.spell4_id == @goop_proxy,
                do: {:started, s, actions}

          case delayed ++ started do
            [one] -> {:halt, one}
            [] -> {:cont, caster}
          end
        end)

      case proxied do
        {:delayed, request} ->
          assert %{target_id: guid, ground_position: @point, field_unit: %{guid: guid}} = request
          assert guid == field.guid

          # Cast when its delay is up: aimed at the field unit, placed at the point, no unit of its own.
          {_caster, actions} = Caster.cast(Caster.new(), request, player(), 6_000)
          refute Enum.any?(actions, &match?({:spawn_field_unit, _}, &1))
          start = Decode.start(packet(actions, :server_spell_start))
          assert start.primary_target_id == field.guid
          assert start.field_position == @point

        {:started, start, actions} ->
          assert start.primary_target_id == field.guid
          assert start.field_position == @point
          assert for({:spawn_field_unit, _} <- actions, do: 1) == []
      end
    end
  end

  describe "where the client draws the circle (#1446)" do
    # It draws a TelegraphDamage row with telegraphDamageFlags 0x1000 (GOOP Cannon's 2120) at each InitialPosition whose
    # flags share a bit with the row's targetTypeFlags (0x2 here): it must be the field unit's, not the player's.
    test "every start and Go of the GOOP Cannon and its proxy names the field unit as primary target, at the point" do
      request = %{
        spell4_id: @goop_cannon,
        client_cast_id: 7,
        confirm_cast: true,
        ground_position: @point
      }

      {caster, actions} = cast(request)
      field = field(actions)

      assert drawn_at(Decode.confirm(packet(actions, :server_spell_confirm_cast))) ==
               {field.guid, @point}

      assert drawn_at(Decode.start(packet(actions, :server_spell_start))) == {field.guid, @point}

      all = play(caster, actions, world([FieldUnit.unit(field)]))
      starts = for {_, :server_spell_start, bin} <- all, do: Decode.start(bin)
      assert [proxied] = Enum.filter(starts, &(&1.spell4_id == @goop_proxy))
      assert drawn_at(proxied) == {field.guid, @point}

      # The cannon's two phases and the proxy.
      gos = for {_, :server_spell_go, bin} <- all, do: Decode.go(bin)
      assert length(gos) == 3
      assert Enum.all?(gos, &(drawn_at(&1) == {field.guid, @point}))
    end

    # Row 2120 is drawn for 1 s (telegraphTimeEndMs), at a unit the client knows, once the goop has flown 12 m at 35 m/s.
    test "the field unit stays for as long as the circle of the shot is drawn" do
      {caster, actions} = cast(%{spell4_id: @goop_cannon, ground_position: @point})
      field = field(actions)
      all = play(caster, actions, world([FieldUnit.unit(field)]))

      assert [{:despawn_field_unit, field.guid, 1_343}] ==
               Enum.filter(all, &(is_tuple(&1) and elem(&1, 0) == :despawn_field_unit))
    end

    test "a cast at no point still names the player" do
      {_caster, actions} = cast(%{spell4_id: @kick, client_cast_id: 7})
      start = Decode.start(packet(actions, :server_spell_start))
      assert [%{unit_id: 0x2000_0001, flags: 0x2}] = start.initial_positions
    end

    # The one unit named as primary target, and where; the player is named as caster only.
    defp drawn_at(packet) do
      assert [%{unit_id: 0x2000_0001, flags: 0x1}, %{unit_id: guid, flags: 0x2, position: at}] =
               packet.initial_positions

      {guid, at}
    end

    # The actions of the cast and of all it casts, run to the end.
    defp play(caster, actions, world, now \\ 1_000) do
      {caster, later} =
        Enum.reduce(actions, {caster, []}, fn
          {:schedule, ms, id}, {caster, acc} ->
            {caster, new} = Caster.execute(caster, id, player(), now + ms, world)
            {caster, acc ++ new}

          {:delayed_cast, ms, request}, {caster, acc} ->
            {caster, new} = Caster.cast(caster, request, player(), now + ms)
            {caster, acc ++ new}

          _, acc ->
            acc
        end)

      if later == [], do: actions, else: actions ++ play(caster, later, world, now + 1_000)
    end
  end

  describe "Eldan EMP (34168, quest 6585)" do
    # Its Proxy 67199 (aimed at the primary target) casts 34169 at the field unit; 34169 has no
    # telegraph, so its CCStateSet and Damage rows (telegraph targets) take Spell4AoeTargetConstraints
    # 277's units: 3, within 5 m of the point (Spell.AoeTargets).
    test "the pulse at the field unit takes the 3 nearest foes within 5 m of the point" do
      {caster, actions} = cast(%{spell4_id: 34_168, client_cast_id: 7, ground_position: @point})
      field = field(actions)
      {px, py, pz} = @point

      foes =
        for {n, dx} <- [{1, 1.0}, {2, 2.0}, {3, 3.0}, {4, 4.0}, {5, 9.0}],
            do: creature(0x4000_0010 + n, 31_000, {px + dx, py, pz}) |> Map.put(:faction, 170)

      units = [FieldUnit.unit(field) | foes]

      {caster, actions} = Caster.execute(caster, cast_id(actions), player(), 3_000, world(units))

      # The proxied pulse, as the thrown device arrives: aimed at the field unit, placed at the point.
      [{ms, request}] = for {:delayed_cast, ms, %{spell4_id: 34_169} = r} <- actions, do: {ms, r}
      assert ms > 0
      {caster, actions} = Caster.cast(caster, request, player(), 3_000 + ms)

      [pulse] =
        for {_, :server_spell_start, bin} <- actions,
            s = Decode.start(bin),
            s.spell4_id == 34_169,
            do: s

      assert pulse.primary_target_id == field.guid
      assert pulse.field_position == @point

      {_caster, actions} =
        Caster.execute(caster, pulse.server_unique_id, player(), 3_000 + ms, world(units))

      damaged = for {:damage, guid, _, _} <- actions, uniq: true, do: guid
      cc = for {:apply_aura, guid, %{cc_state: 9}} <- actions, uniq: true, do: guid
      nearest = Enum.map(Enum.take(foes, 3), & &1.guid)

      assert Enum.sort(damaged) == Enum.sort(nearest)
      assert Enum.sort(cc) == Enum.sort(nearest)
      check_packets(actions)
    end
  end

  describe "missile timing (Spell.Missile, 0x140543460)" do
    # A Heal row flagged 0x1 aimed at the caster (the shape of Spell4Effects 78168) on Fear Fetish
    # Mojo, whose first missile is the water ball 6558 (20 m/s, minMissileSpeed 20): the client
    # times a hit on the caster to the primary target, here the field unit. (No ground spell's own missile-timed rows aim at the caster or
    # the primary target: all 139 of their timed rows aim at telegraph targets, timed to the unit hit.)
    test "a hit on the caster times to the field unit" do
      {:ok, spell4} = Store.get(:spells, @fear_fetish_mojo)
      missile = Store.spell4_timing_missile(@fear_fetish_mojo)
      assert %{speedMps: 20} = missile

      field = %{
        guid: 0x4000_00F0,
        creature_id: Store.spell4_positional_unit(spell4),
        position: @point,
        yaw: 0.0,
        owner: 1
      }

      caster = player()

      heal = %{
        id: 78_168,
        effectType: 0x0A,
        targetFlags: 1,
        flags: 1,
        dataBits00: 1_065_353_216,
        parameterType00: 13,
        parameterType01: 10,
        parameterValue00: 0.1576,
        parameterValue01: 8.41
      }

      assert Missile.timing(heal, spell4) != nil

      targets = [
        %{flags: 1, unit: caster, effects: []},
        %{flags: 2, unit: FieldUnit.unit(field), effects: []}
      ]

      {_targets, actions, _proxies} =
        Caster.run_effect(heal, spell4, caster, {targets, [], []}, %{})

      assert [{:impact, ms, guid, landed, _blocked}] = for({:impact, _, _, _, _} = i <- actions, do: i)
      assert guid == caster.guid
      assert landed != []
      # 12.01 m at 20 m/s, and the spell's 20 ms.
      assert ms == Missile.impact_ms(missile, @pos, @point)
      assert ms == 620
    end
  end
end
