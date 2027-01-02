defmodule BezgelorWorld.Spell.ProjectedSpiritTest do
  @moduledoc """
  Projected Spirit (Spell4Base 21812), "Dash forward, restoring ... health to yourself and" 5 allies, with the
  client's tables (GitHub #2911, #1096).

  The dash (36233, displayed tier 4 55162) casts its line heal (36696, 55171) at the Esper and moves them 25 m. The
  line is Multiphase: phases 0 to 3 have the hidden segments 1-6, 6-11, 11-16 and 16-25 m ahead, 200 ms apart, and
  phase 4 the whole drawn lane, 1-25 m. Its one row casts the heal (37052, 55179) at the primary target and at the
  units in the area. At displayed tier 4 each heal takes 2.5 s off the ability's cooldown.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorCore.Telegraph
  alias BezgelorData.Store
  alias BezgelorWorld.{Faction, Sight}
  alias BezgelorWorld.Spell.{Caster, PlayerProperties, Vital}
  alias BezgelorWorld.Test.SpellPacketDecode

  @dash 36_233
  @dash_t4 55_162
  @dash_t8 55_166
  @line 36_696
  @runic_healing 38_507

  @esper 0x2000_0001
  @pos {100.0, 0.0, 100.0}

  defp player_unit(guid, position, faction \\ 167) do
    vitals =
      for v <- Enum.to_list(5..11) ++ [15, 18, 19],
          {:ok, c} <- [Vital.canonical(v, 3)],
          into: %{},
          do: {c, 1_000.0}

    %{
      guid: guid,
      type: :player,
      entity_type: 20,
      position: position,
      rotation: {0.0, 0.0, 0.0},
      hit_radius: 1.0,
      faction: faction,
      level: 50,
      health: 10_000,
      max_health: 100_000,
      shield: 0,
      max_shield: 0,
      properties: PlayerProperties.base(3, 50) |> Map.put(35, 100.0) |> Map.put(36, 100.0),
      alive?: true,
      class: 3,
      vitals: vitals,
      abilities: [],
      action_set: [],
      auras: []
    }
  end

  defp ally(n, along, side \\ 0.0), do: player_unit(@esper + n, at(along, side))

  # `along` m ahead of where the Esper starts, `side` m to one side.
  defp at(along, side) do
    @pos
    |> Telegraph.point_for_telegraph(:math.pi() / 2, along)
    |> Telegraph.point_for_telegraph(0.0, side)
  end

  # Casts `spell4_id` and everything it proxies in time order, moving the Esper as its ForcedMove does, with 30 s
  # left on the ability's cooldown at the start. `%{heals, cooldown, moved, line_gos}`: the guid of each heal, sorted, when the
  # cooldown ends, how far the Esper went, and the Go packets of the line. `turn`: how far (radians) the Esper has
  # turned round from the first phase on.
  defp run(spell4_id, others, turn \\ 0.0, world_id \\ nil) do
    esper = Map.put(player_unit(@esper, @pos), :world_id, world_id)
    request = %{spell4_id: spell4_id, user_initiated: false}
    {state, actions} = Caster.cast(Caster.new(), request, esper, 0)
    state = %{state | cooldowns: %{spell4_id => 30_000}}
    {done, state, esper} = loop(state, queue([], actions, 0), others, esper, [], turn)

    %{
      heals: Enum.sort(for {:heal, guid, n} when n > 0 <- done, do: guid),
      cooldown: state.cooldowns[spell4_id],
      moved: Telegraph.distance(@pos, esper.position),
      line_gos: line_gos(done)
    }
  end

  defp line_gos(done) do
    lines =
      for {_whom, :server_spell_start, bin} <- done,
          start = SpellPacketDecode.start(bin),
          start.spell4_id == @line,
          do: start.server_unique_id

    for {:to_all, :server_spell_go, bin} <- done, go = SpellPacketDecode.go(bin), go.server_unique_id in lines, do: go
  end

  defp loop(state, [], _others, esper, done, _turn), do: {done, state, esper}

  defp loop(state, [{now, work} | rest], others, esper, done, turn) do
    units = [esper | others]

    world = %{
      world_id: esper.world_id,
      units_near: fn _position, _radius -> units end,
      unit: fn guid -> Enum.find(units, &(&1.guid == guid)) end,
      # (no critical and no multi-hit, which would add a heal of its own)
      random: fn
        1, 10_000 -> 9_999
        low, _high -> low
      end,
      effect_id: fn -> System.unique_integer([:positive]) end
    }

    {state, actions} =
      case work do
        {:execute, id} -> Caster.execute(state, id, esper, now, world)
        {:cast, request} -> Caster.cast(state, request, esper, now)
      end

    moved = for {:forced_move, @esper, to} <- actions, do: to
    # (the dash is made with the facing it began with; the Esper turns once it is under way)
    yaw = if moved == [], do: elem(esper.rotation, 0), else: turn
    esper = %{esper | position: List.last(moved) || esper.position, rotation: {yaw, 0.0, 0.0}}
    loop(state, queue(rest, actions, now), others, esper, done ++ actions, turn)
  end

  defp queue(queue, actions, now) do
    more =
      Enum.flat_map(actions, fn
        {:schedule, ms, id} -> [{now + ms, {:execute, id}}]
        {:delayed_cast, ms, request} -> [{now + ms, {:cast, request}}]
        _ -> []
      end)

    Enum.sort_by(queue ++ more, &elem(&1, 0))
  end

  defp guids(units), do: Enum.sort(for u <- units, do: u.guid)

  test "the data: the line's hidden segments and its drawn lane cover the 25 m of the dash from its start" do
    rows =
      for td <- Store.get_spell4_telegraphs(@line),
          do:
            {td.phaseFlags, td.zPositionOffset, td.param02, td.telegraphDamageFlags,
             td.targetTypeFlags}

    assert Enum.sort(rows) == [
             {1, 1.0, 5.0, 64, 1},
             {2, 6.0, 5.0, 64, 1},
             {4, 11.0, 5.0, 64, 1},
             {8, 16.0, 5.0, 64, 1},
             {8, 21.0, 4.0, 64, 1},
             {0xFFFFFFFF, 1.0, 24.0, 4640, 1}
           ]

    assert length(Store.get_spell_phases(@line)) == 5
    assert %{targetCount: 5} = Store.spell4_aoe_target_constraints(@line)
  end

  for {name, dash} <- [{"T0", @dash}, {"T4", @dash_t4}, {"T8", @dash_t8}] do
    test "#{name}: the Esper alone is healed once, and moves 25 m" do
      result = run(unquote(dash), [])

      assert result.heals == [@esper]
      assert_in_delta result.moved, 25.0, 0.1
    end

    test "#{name}: every ally along the path is healed once, one between two segments too" do
      allies =
        for {along, n} <- Enum.with_index([3.0, 6.0, 8.0, 13.5, 24.0], 1), do: ally(n, along)

      assert run(unquote(dash), allies).heals == Enum.sort([@esper | guids(allies)])
    end
  end

  @world 51

  # World 51's map with the height `fun.(m)` at `m` metres from the Esper's start (as a square round it).
  defp ground(dir, fun) do
    previous = Application.get_env(:bezgelor_data, :terrain_dir)

    on_exit(fn ->
      if previous,
        do: Application.put_env(:bezgelor_data, :terrain_dir, previous),
        else: Application.delete_env(:bezgelor_data, :terrain_dir)
    end)

    BezgelorWorld.FloorsFixture.write_map(dir, "Eastern", 64, 64, fn x, z -> fun.(max(abs(x - 100), abs(z - 100))) end)
    Application.put_env(:bezgelor_data, :terrain_dir, dir)
  end

  @tag :tmp_dir
  test "a ridge cuts off both the hidden segments and the final lane", %{tmp_dir: dir} do
    ground(dir, &if(&1 in 10..14, do: 6, else: 0))
    near = ally(1, 4.0)
    far = ally(2, 22.0)
    refute Sight.clear?(@world, @pos, far.position)
    assert Sight.steep?(@world, @pos, far.position)
    result = run(@dash_t4, [near, far], 0.0, @world)
    assert result.heals == [@esper, near.guid]
    assert result.cooldown == run(@dash_t4, [near]).cooldown
  end

  @tag :tmp_dir
  test "an ally behind a gentle mound, which the dash crosses, is healed", %{tmp_dir: dir} do
    # 3 m high over 20 m
    ground(dir, &max(3 - abs(&1 - 12) * 0.3, 0))
    behind = ally(1, 23.0)
    refute Sight.clear?(@world, @pos, behind.position)
    refute Sight.steep?(@world, @pos, behind.position)
    result = run(@dash_t4, [behind], 0.0, @world)
    assert result.heals == [@esper, behind.guid]
    assert result.cooldown == run(@dash_t4, [behind]).cooldown
  end

  @tag :tmp_dir
  test "an ally in sight on top of a steep bank is healed", %{tmp_dir: dir} do
    ground(dir, &if(&1 >= 12, do: 2.5, else: 0))
    on_top = update_in(ally(1, 20.0).position, &put_elem(&1, 1, 2.5))
    assert Sight.clear?(@world, @pos, on_top.position)
    assert Sight.steep?(@world, @pos, on_top.position)
    assert run(@dash_t4, [on_top], 0.0, @world).heals == [@esper, on_top.guid]
  end

  test "the path is the one the dash began on, for an Esper who turns round once under way" do
    allies = for {along, n} <- Enum.with_index([3.0, 8.0, 13.5, 24.0], 1), do: ally(n, along)
    behind = for {along, n} <- Enum.with_index([-8.0, -13.5, -24.0], 11), do: ally(n, along)

    assert run(@dash, allies ++ behind, :math.pi()).heals == Enum.sort([@esper | guids(allies)])
  end

  test "the client draws the lane from where the dash began: every Go of the line names that place, not the landing point" do
    %{line_gos: gos, moved: moved} = run(@dash, [ally(1, 8.0)], :math.pi())

    assert_in_delta moved, 25.0, 0.1
    assert length(gos) == 5

    for go <- gos do
      assert [%{unit_id: @esper, flags: 0x3, position: place}] = go.initial_positions
      assert Telegraph.distance(place, @pos) < 0.01
    end
  end

  test "nobody beside the path, behind its start or past its end is healed, nor a foe in it" do
    outside = [ally(1, 12.0, 8.0), ally(2, -4.0), ally(3, 30.0), ally(4, 40.0)]
    foe = %{player_unit(0x4000_0001, at(12.0, 0.0), 166) | type: :creature, entity_type: 0}
    assert Faction.can_attack?(foe.faction, 167)

    assert run(@dash, [foe | outside]).heals == [@esper]
  end

  test "five allies are healed in all, however many phases the line has" do
    together = for n <- 1..7, do: ally(n, 3.0 + n / 10)
    spread = for n <- 1..7, do: ally(n, n * 3.0)

    for allies <- [together, spread] do
      %{heals: heals} = run(@dash, allies)

      assert @esper in heals
      assert length(heals) == 6
      assert Enum.uniq(heals) == heals
    end
  end

  test "T4 takes 2.5 s off the cooldown for each unit healed, the Esper and each ally once; T0 takes none" do
    allies = [ally(1, 8.0), ally(2, 20.0)]

    left = fn dash -> for n <- 0..2, do: run(dash, Enum.take(allies, n)).cooldown end

    assert left.(@dash_t4) == [27_500, 25_000, 22_500]
    assert left.(@dash) == [30_000, 30_000, 30_000]
  end

  test "a Multiphase heal that is no line still heals in every phase (Runic Healing)" do
    assert run(@runic_healing, []).heals == List.duplicate(@esper, 4)
  end

  test "in a zone, the Esper and an ally on the path are healed, and an ally past its end is not" do
    {zone, _} = start_zone()
    start = {1000.0, 10.0, 1000.0}
    opts = [class: 3, level: 50, health: 50_000]
    esper = enter_player(zone, 56_291_201, [position: start] ++ opts)
    on_path = enter_player(zone, 56_291_202, [position: ahead(start, 0.0, 8.0)] ++ opts)
    past = enter_player(zone, 56_291_203, [position: ahead(start, 0.0, 32.0)] ++ opts)

    for guid <- [esper, on_path, past], do: set_player_health(zone, guid, 5_000)
    cast(zone, esper, {:spell4, @dash})

    # The line's last phase is 800 ms after the dash.
    collect(1_500)
    # (what health regeneration gives everyone)
    regenerated = player(zone, past).health
    gained = fn guid -> player(zone, guid).health - regenerated end

    assert_in_delta Telegraph.distance(start, player(zone, esper).position), 25.0, 0.6
    assert gained.(esper) > 500
    assert gained.(on_path) > 500
  end
end
