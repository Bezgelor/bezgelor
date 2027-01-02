defmodule BezgelorWorld.Spell.CreatureRecordedPositionsTest do
  @moduledoc """
  The InitialPositions of a creature's cast. The client places a ground-locked telegraph (telegraphDamageFlags 0x1000)
  and some effect models at the entry of the unit they belong to, by TargetFlags: 0x1 the caster, 0x2 the primary
  target. Each ServerSpellGo overwrites them.

  So a cast at another unit names both, and a spell with a ground-locked telegraph names them, in every Go, where they
  were as the cast began. Fire Storm (34074) named the creature alone, as both, and moved with it from phase to phase.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorCore.Telegraph
  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{Caster, CastMethod, GroundField, ProxyRow, TelegraphRows}
  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.Instance

  @fire_storm 34_074
  @rings 51_563
  # Creature spells of several executions with a ground-locked telegraph, whose effect is on the target ...
  @on_target [
    34_074,
    35_647,
    35_648,
    35_649,
    34_085,
    34_098,
    35_617,
    35_618,
    35_624,
    34_585,
    35_461,
    35_543,
    35_550,
    35_564,
    36_159,
    36_173,
    36_339,
    39_259,
    43_873,
    47_741,
    74_481,
    48_399,
    58_546,
    63_415,
    65_999,
    66_000,
    66_001,
    66_002,
    66_045,
    66_046,
    66_047,
    66_048,
    69_214,
    75_921,
    75_924,
    78_674
  ]
  # ... or on the caster.
  @on_caster [
    34_009,
    35_505,
    35_535,
    35_601,
    35_304,
    35_459,
    35_815,
    35_818,
    35_819,
    38_416,
    38_417,
    38_418,
    42_070,
    44_435,
    44_726,
    45_093,
    51_563,
    63_120,
    56_926,
    57_743,
    65_982,
    65_983,
    65_985,
    65_986,
    66_208,
    69_833,
    70_400,
    75_121,
    75_922,
    76_038,
    79_187
  ]
  @target_type_self 2
  # "Self" spells with a circle at the primary target's place, cast at a player: Derez and its like.
  @self_at_target [47_741, 74_481, 76_556]

  @caster 0x4000_0001
  @victim 0x2000_0001
  @at {100.0, 0.0, 100.0}
  @yaw 0.5
  @victim_at {110.0, 0.0, 100.0}
  @victim_yaw 2.0

  defp unit(guid, type, position, yaw) do
    %{
      guid: guid,
      type: type,
      entity_type: if(type == :player, do: 20, else: 0),
      position: position,
      rotation: {yaw, 0.0, 0.0},
      hit_radius: 1.0,
      faction: if(type == :player, do: 166, else: 171),
      level: 50,
      health: 500_000,
      max_health: 500_000,
      shield: 0,
      max_shield: 0,
      properties: %{},
      alive?: true,
      vitals: %{}
    }
  end

  # Both units after `n` executions, each further on and turned.
  defp caster_unit(n),
    do: unit(@caster, :creature, {100.0 - 3.0 * n, 0.0, 100.0 + 2.0 * n}, @yaw + 0.1 * n)

  defp victim(n), do: unit(@victim, :player, {110.0 + 6.0 * n, 0.0, 100.0}, @victim_yaw + 0.2 * n)

  defp world(units) do
    %{
      units_near: fn _position, _radius -> units end,
      unit: fn guid -> Enum.find(units, &(&1.guid == guid)) end,
      random: fn
        95, 103 -> 100
        1, 10_000 -> 9_999
        lo, _hi -> lo
      end
    }
  end

  defp aimed(spell4_id),
    do: %{
      spell4_id: spell4_id,
      target_id: @victim,
      target_position: @victim_at,
      target_yaw: @victim_yaw,
      user_initiated: false
    }

  # The start of a cast and `{go, hurt}` of each execution, while caster and victim move. `others` stand still.
  defp run(request, others \\ []) do
    {caster, actions} = Caster.cast(Caster.new(), request, caster_unit(0), 0)
    [start] = for {_, :server_spell_start, bin} <- actions, do: SpellPacketDecode.start(bin)
    [id] = for {:schedule, _, id} <- actions, do: id
    {:ok, spell4} = Store.get(:spells, request.spell4_id)

    {gos, _} =
      CastMethod.schedule(spell4, spell4.cast_time).steps
      |> Enum.with_index(1)
      |> Enum.map_reduce(caster, fn {step, n}, caster ->
        {caster, actions} = strike(caster, id, caster_unit(n), step.at, world([victim(n) | others]))

        [go] =
          for {_, :server_spell_go, bin} <- actions,
              go = SpellPacketDecode.go(bin),
              go.server_unique_id == start.server_unique_id,
              do: go

        {{go, for({:damage, guid, _, _} <- actions, uniq: true, do: guid)}, caster}
      end)

    {start, gos}
  end

  # The next execution of the cast. One that strikes after its red has gone (Symbiotic Shockwave 56926) is called before that
  # too, to look who stands in the red (`TelegraphRows.red_ends/2`): it sends nothing then and only asks for its next call.
  defp strike(caster, id, unit, at, world) do
    case Caster.execute(caster, id, unit, at, world) do
      {caster, [{:schedule, _, ^id}]} -> strike(caster, id, unit, at, world)
      struck -> struck
    end
  end

  defp entry(unit_id, flags, position, yaw),
    do: %{unit_id: unit_id, flags: flags, position: position, yaw: yaw}

  test "Fire Storm names the creature as caster and the player as target, where they were, in every phase" do
    {start, gos} = run(aimed(@fire_storm))

    assert start.initial_positions == [
             entry(@caster, 1, @at, @yaw),
             entry(@victim, 2, @victim_at, @victim_yaw)
           ]

    assert length(gos) == 7
    for {go, _} <- gos, do: assert(go.initial_positions == start.initial_positions)

    assert [_, _] = start.telegraphs

    for %{attached_unit_id: unit, position: at} <- start.telegraphs,
        do: assert({unit, at} == {@victim, @victim_at})

    for {go, _} <- gos,
        t <- go.telegraphs,
        do: assert({t.attached_unit_id, t.position} == {@victim, @victim_at})
  end

  test "Fire Storm hits who stands where its target stood as it began, not its target who left" do
    stays = unit(0x2000_0002, :player, @victim_at, 0.0)
    {_start, gos} = run(aimed(@fire_storm), [stays])
    hurt = gos |> Enum.flat_map(&elem(&1, 1)) |> Enum.uniq()
    assert hurt == [stays.guid]
  end

  test "every listed spell keeps what its start named in each Go, both units where the cast was at another" do
    for id <- @on_target ++ @on_caster do
      {start, gos} = run(aimed(id))
      {:ok, spell4} = Store.get(:spells, id)

      expected =
        if Store.spell4_target_type(spell4) == @target_type_self and id not in @self_at_target,
          do: [entry(@caster, 3, @at, @yaw)],
          else: [entry(@caster, 1, @at, @yaw), entry(@victim, 2, @victim_at, @victim_yaw)]

      assert start.initial_positions == expected, "#{id}: #{inspect(start.initial_positions)}"

      for {go, _} <- gos,
          do: assert(go.initial_positions == expected, "#{id}: #{inspect(go.initial_positions)}")
    end
  end

  test "a spell on itself with a circle at its target's place is drawn where it hits (Derez, Flash Freeze)" do
    for id <- @self_at_target do
      {:ok, spell4} = Store.get(:spells, id)
      assert Store.spell4_target_type(spell4) == @target_type_self
      {start, _gos} = run(aimed(id))

      assert start.initial_positions == [entry(@caster, 1, @at, @yaw), entry(@victim, 2, @victim_at, @victim_yaw)],
             "#{id}: #{inspect(start.initial_positions)}"

      # (Derez: four circles round that place)
      assert [_ | _] = drawn = start.telegraphs
      assert Enum.all?(drawn, &(&1.attached_unit_id == @victim))
      middle = fn axis -> Enum.sum(for t <- drawn, do: elem(t.position, axis)) / length(drawn) end
      assert_in_delta middle.(0), elem(@victim_at, 0), 0.01
      assert_in_delta middle.(2), elem(@victim_at, 2), 0.01
    end
  end

  test "each telegraph is named with the unit whose entry the client looks it up by" do
    for id <- @on_target ++ @on_caster do
      {start, _gos} = run(aimed(id))

      for t <- start.telegraphs do
        row = Enum.find(Store.get_spell4_telegraphs(id), &(&1.id == t.telegraph_id))
        wanted = if row.targetTypeFlags == 0, do: 2, else: row.targetTypeFlags

        if Bitwise.band(row.targetTypeFlags, 8) == 0 and Bitwise.band(wanted, 3) != 0 do
          named =
            for p <- start.initial_positions, Bitwise.band(p.flags, wanted) != 0, do: p.unit_id

          assert t.attached_unit_id in named,
                 "#{id}, row #{row.id}: #{t.attached_unit_id} not in #{inspect(named)}"
        end
      end
    end
  end

  test "a row with no target flag of a ground-locked spell lies at the target too (Conjure Twister)" do
    assert [%{targetTypeFlags: 0, telegraphDamageFlags: 0x1000}] =
             Store.get_spell4_telegraphs(34_098)

    {start, _} = run(aimed(34_098))
    assert [%{attached_unit_id: @victim, position: @victim_at}] = start.telegraphs
  end

  test "Suppression Wave's rings stay on the creature's place as it moves" do
    {start, gos} = run(%{spell4_id: @rings, target_id: @caster, user_initiated: false})
    assert start.initial_positions == [entry(@caster, 3, @at, @yaw)]
    assert length(gos) > 3
    for {go, _} <- gos, do: assert(go.initial_positions == start.initial_positions)
    for {go, _} <- gos, t <- go.telegraphs, do: assert(t.position == @at)
  end

  test "a spell with no ground-locked telegraph names its units where they are at each Go" do
    # Burrowed Blitz, a Multiphase spell cast at a unit.
    assert Enum.all?(
             Store.get_spell4_telegraphs(36_841),
             &(Bitwise.band(&1.telegraphDamageFlags, 0x5000) == 0)
           )

    {_start, gos} = run(aimed(36_841))
    assert length(gos) > 1

    for {{go, _}, n} <- Enum.with_index(gos, 1) do
      assert [
               %{unit_id: @caster, flags: 1, position: at},
               %{unit_id: @victim, flags: 2, position: target_at}
             ] =
               go.initial_positions

      for {{x, _, z}, {ex, _, ez}} <- [
            {at, caster_unit(n).position},
            {target_at, victim(n).position}
          ] do
        assert_in_delta x, ex, 0.01
        assert_in_delta z, ez, 0.01
      end
    end
  end

  # Every spell with a cast time that shows a circle at its target and then casts another one there, with circles of its own
  # and no cast time: `{warning, hit, kind}`. The client leaves a circle in its place with telegraphDamageFlags 0x1000 or
  # 0x4000 (`:left`); any other goes with its target (`:goes`). (Not the fields a hit lays, nor a class's own spells.)
  @effect_proxy 0x1A
  @at_target 0x2
  @left_in_place 0x5000
  defp follow_ups do
    for %{id: warning, cast_time: time, base_spell_id: base} <- Store.list(:spells),
        is_integer(time) and time > 0,
        {:ok, of} <- [Store.get_spell4_base(base)],
        Map.get(of, :classIdPlayer, 0) in [nil, 0],
        rows = Enum.filter(Store.get_spell4_telegraphs(warning), &at_target?/1),
        [_ | _] = drawn <- [Enum.reject(rows, &TelegraphRows.hidden?/1)],
        row <- Store.get_spell4_effects(warning),
        row.effectType == @effect_proxy and Bitwise.band(row.targetFlags, @at_target) != 0,
        (Map.get(row, :delayTime) || 0) == 0,
        {:ok, %{id: hit} = spell4} <- [Store.get(:spells, ProxyRow.spell(row))],
        (Map.get(spell4, :cast_time) || 0) == 0 and not GroundField.field?(spell4),
        [_ | _] = own <- [Enum.filter(Store.get_spell4_telegraphs(hit), &at_target?/1)],
        Enum.any?(own, &middle?/1) and not Enum.any?(own, &(&1 in rows)),
        uniq: true do
      left? = Enum.all?(drawn, &(Bitwise.band(&1.telegraphDamageFlags, @left_in_place) != 0))
      {warning, hit, if(left?, do: :left, else: :goes)}
    end
  end

  defp at_target?(row), do: Bitwise.band(Map.get(row, :targetTypeFlags) || 0, @at_target) != 0

  defp middle?(row),
    do: Enum.all?([:xPositionOffset, :yPositionOffset, :zPositionOffset], &((Map.get(row, &1) || 0) == 0))

  # Where the circles of `hit` lie that `warning` casts, and where its target is then, while that walks on.
  defp lands(warning, hit) do
    # (a target the reach of a cast at a player does not matter for)
    walks = &Map.put(victim(&1), :type, :creature)
    {caster, actions} = Caster.cast(Caster.new(), aimed(warning), caster_unit(0), 0)
    ids = for {:schedule, _, id} <- actions, do: id
    {:ok, spell4} = Store.get(:spells, warning)

    CastMethod.schedule(spell4, spell4.cast_time).steps
    |> Enum.with_index(1)
    |> Enum.flat_map_reduce(caster, fn {step, n}, caster ->
      {next, _} = Enum.reduce(ids, {caster, []}, fn id, {c, _} -> Caster.execute(c, id, caster_unit(n), step.at, world([walks.(n)])) end)

      new =
        for {id, %{spell4: %{id: ^hit}, telegraphs: telegraphs}} <- next.pending,
            not is_map_key(caster.pending, id),
            t <- telegraphs,
            at_target?(t.telegraph_damage) and middle?(t.telegraph_damage),
            do: {t.position, walks.(n).position}

      {new, next}
    end)
    |> elem(0)
  end

  test "a hit lies where its warning was left, or with its target when the warning goes with that" do
    found =
      for {warning, hit, kind} <- follow_ups(), {at, target} <- lands(warning, hit) do
        {kind, warning, hit, Telegraph.distance(at, if(kind == :left, do: @victim_at, else: target)) < 0.1}
      end

    assert [] == Enum.uniq(for {kind, warning, hit, false} <- found, do: {kind, warning, hit})
    hits = fn kind -> found |> Enum.filter(&(elem(&1, 0) == kind)) |> Enum.uniq_by(&elem(&1, 2)) |> length() end
    assert hits.(:left) >= 10 and hits.(:goes) >= 40, "#{hits.(:left)} left, #{hits.(:goes)} going with the target"

    # Tri-Shot; Golgox's shared damage and a rifleman's Mortar Barrage.
    for hit <- [{:left, 39_037, 74_369}, {:goes, 56_877, 76_817}, {:goes, 51_960, 52_010}],
        do: assert(Enum.any?(found, &match?({_, _, _, true}, &1) and Tuple.delete_at(&1, 3) == hit), inspect(hit))
  end

  test "in a zone, a creature's plain attack names the player it is cast at and lays its circles there" do
    {zone, world_id} = start_zone()
    start = {1000.0, 10.0, 1000.0}
    id = 56_291_303
    player = enter_player(zone, id, level: 50, position: start, health: 50_000_000, yaw: 1.0)
    guard = spawn_creature(world_id, ahead(start, 0.0, 3.0), level: 50, health: 50_000_000)
    view(guard, zone_state(zone).player_info[player].connection)
    :ok = Instance.update_creature(zone, guard, &Map.put(&1, :attack_override, @fire_storm))
    Instance.creature_enter_combat(zone, guard, player)

    casts = fn packets ->
      for {:server_spell_start, bin} <- packets,
          s = SpellPacketDecode.start(bin),
          s.spell4_id == @fire_storm,
          do: s
    end

    packets = collect(4_000, id)
    assert [cast | _] = casts.(packets), "the creature did not cast"

    assert [%{unit_id: ^guard, flags: 1}, %{unit_id: ^player, flags: 2, position: at}] =
             cast.initial_positions

    assert Telegraph.distance(at, start) < 0.1
    for t <- cast.telegraphs, do: assert({t.attached_unit_id, t.position} == {player, at})
  end
end
