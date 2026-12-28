defmodule BezgelorWorld.Spell.ElectroDrillZoneTest do
  @moduledoc """
  The Engineer's Electro-Drill (87977, tier 5 87986, tier 9 87990; GitHub #2911): the drill it sends out
  (87970, 87994, 87998, `Spell.TravellingField`) runs 30 m ahead in 4 s and casts the tier's damage (87979,
  88002, 88006) once at each foe it reaches, while Building Pressure (87978) builds up on the Engineer.

  The fights of a test run at the same time, each in a zone of its own.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorWorld.Spell.{Caster, PlayerProperties, TravellingField}
  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @caster_needs_los 0xA6
  @at {1000.0, 10.0, 1000.0}
  @health 50_000_000
  @building_pressure 87_978
  @volatility 6
  @drill_unit 67_771

  # A server builds its lookup tables at start-up. Left to the first cast, they hold the zone for most of a second, and
  # the times below are late by that.
  setup_all do
    BezgelorWorld.Warmup.run()
    :ok
  end

  # `foes` are positions as {ahead, aside} in metres of an Engineer who faces -z.
  # `:zone` (`{zone, world}`) and `:at` put the fight in a zone that runs already, at another place.
  defp fight(spell4_id, foes, volatility \\ 0, opts \\ []) do
    {zone, world} = Keyword.get_lazy(opts, :zone, fn -> start_zone() end)
    {x, y, z} = at = Keyword.get(opts, :at, @at)
    id = 5_000_000 + System.unique_integer([:positive])
    guid = enter_player(zone, id, class: 2, level: 50, position: at, health: 1_000_000)

    foes =
      for {ahead, aside} <- foes do
        foe = spawn_creature(world, {x + aside, y, z - ahead}, health: @health, level: 50)
        :ok = Instance.update_creature(zone, foe, &Map.put(&1, :auto_attack, false))
        foe
      end

    eventually(fn -> zone_state(zone).player_info[guid] end)
    now = Map.get(Instance.spell_state(zone, guid).vitals, @volatility) || 0
    Instance.change_vital(zone, guid, @volatility, volatility - now)
    %{zone: zone, id: id, guid: guid, foes: foes, spell4_id: spell4_id}
  end

  defp point(ahead, aside) do
    {x, y, z} = @at
    {x + aside, y, z - ahead}
  end

  # A zone of world 8, whose map "smorettestworld" is a test world with no spawns (Combat.SightAtImpactTest).
  defp start_ridge_zone do
    {:ok, _} = InstanceSupervisor.start_instance(8, 1, %{id: 8, name: "Ridge"})
    on_exit(fn -> InstanceSupervisor.stop_instance(8, 1) end)
    {{8, 1}, 8}
  end

  # Its heightmap (the layout of BezgelorData.Terrain), x and z 0..512: ground at -100, and for x under 256 a 6 m ridge
  # along z = 84..88.
  defp write_ridge do
    dir =
      Path.join(System.tmp_dir!(), "bezgelor_electro_drill_#{System.unique_integer([:positive])}")

    File.mkdir_p!(dir)
    previous = Application.get_env(:bezgelor_data, :terrain_dir)
    Application.put_env(:bezgelor_data, :terrain_dir, dir)

    on_exit(fn ->
      if previous,
        do: Application.put_env(:bezgelor_data, :terrain_dir, previous),
        else: Application.delete_env(:bezgelor_data, :terrain_dir)

      File.rm_rf!(dir)
    end)

    grid_at = 8 + 128 * 128 * 4
    cells_at = grid_at + 256 * 4

    grid_index =
      for i <- 0..(128 * 128 - 1),
          into: <<>>,
          do: <<if(i == 64 * 128 + 64, do: grid_at, else: 0)::little-32>>

    cell_index = for i <- 0..255, into: <<>>, do: <<cells_at + i * 17 * 17 * 2::little-32>>

    cells =
      for cz <- 0..15, cx <- 0..15, vz <- 0..16, vx <- 0..16, into: <<>> do
        ridge? = cx * 32 + vx * 2 < 256 and (cz * 32 + vz * 2) in 84..88
        <<round((if(ridge?, do: -94.0, else: -100.0) + 2048) * 8)::little-16>>
      end

    File.write!(Path.join(dir, "smorettestworld.bzt"), [
      "BZTR",
      <<1::little-32>>,
      grid_index,
      cell_index,
      cells
    ])
  end

  # Cast them all and follow them for `:ms` (the 1 s cast and the drill's 4 s way): per fight, the ms at which each foe
  # first lost health, what it lost, the most stacks of Building Pressure, where the drill was seen, the spells
  # started, and the cast results the Engineer was sent.
  defp follow(fights, opts \\ []) do
    flush_sent()
    t0 = System.monotonic_time(:millisecond)
    for f <- fights, do: cast(f.zone, f.guid, {:spell4, f.spell4_id}, 0)

    looks =
      look(
        fights,
        t0,
        Keyword.get(opts, :ms, 5_300),
        Keyword.get(opts, :meanwhile, fn _ms -> :ok end),
        []
      )

    packets = Enum.group_by(sent([]), &elem(&1, 0), &elem(&1, 1))

    for {f, i} <- Enum.with_index(fights) do
      seen = for {ms, snaps} <- looks, do: {ms, Enum.at(snaps, i)}

      %{
        lost: seen |> List.last() |> elem(1) |> Map.fetch!(:lost),
        hit_at: for(n <- 0..(length(f.foes) - 1)//1, do: first_hit(seen, n)),
        stacks: seen |> Enum.map(fn {_, s} -> s.stacks end) |> Enum.max(),
        drill: for({_ms, %{drill: {_, _, _} = at}} <- seen, do: at),
        drill_left?: seen |> List.last() |> elem(1) |> Map.fetch!(:drill) != nil,
        started:
          for({:start, caster, id} <- Map.get(packets, f.id, []), caster == f.guid, do: id),
        results: for({:result, result} <- Map.get(packets, f.id, []), do: result)
      }
    end
  end

  defp look(fights, t0, until, meanwhile, acc) do
    ms = System.monotonic_time(:millisecond) - t0

    if ms > until do
      Enum.reverse(acc)
    else
      meanwhile.(ms)
      snaps = Enum.map(fights, &snapshot/1)
      Process.sleep(50)
      look(fights, t0, until, meanwhile, [{ms, snaps} | acc])
    end
  end

  defp snapshot(f) do
    state = zone_state(f.zone)
    auras = Map.values(Map.get(state.player_info[f.guid], :auras) || %{})
    now = System.monotonic_time(:millisecond)

    %{
      lost: for(foe <- f.foes, do: @health - state.zone_creatures.creatures[foe].entity.health),
      stacks: Enum.max([0 | for(%{spell4_id: @building_pressure} = a <- auras, do: a.stacks)]),
      drill:
        Enum.find_value(state.zone_creatures.creatures, fn {_, c} ->
          if c.entity.creature_id == @drill_unit,
            do: BezgelorWorld.Zone.CreatureCombat.current_position(c, now)
        end)
    }
  end

  defp first_hit(seen, n),
    do: Enum.find_value(seen, fn {ms, s} -> if Enum.at(s.lost, n) > 0, do: ms end)

  # What each player was sent: `{player id, {:start, caster guid, spell4 id}}` and `{player id, {:result, cast result}}`.
  defp sent(acc) do
    receive do
      {:sent, id, :server_spell_start, data} ->
        start = SpellPacketDecode.start(data)
        sent([{id, {:start, start.caster_id, start.spell4_id}} | acc])

      {:sent, id, :server_spell_cast_result, data} ->
        {:ok, _client_cast_id, reader} = data |> PacketReader.new() |> PacketReader.read_uint32()
        {:ok, _spell4_id, reader} = PacketReader.read_bits(reader, 18)
        {:ok, result, _reader} = PacketReader.read_bits(reader, 9)
        sent([{id, {:result, result}} | acc])

      {:sent, _id, _opcode, _data} ->
        sent(acc)
    after
      0 -> Enum.reverse(acc)
    end
  end

  # A test for each tier, so that a run says which of them fail.
  for {tier, ability, damage} <- [
        {"T0", 87_977, 87_979},
        {"T4", 87_986, 88_002},
        {"T8", 87_990, 88_006}
      ] do
    test "#{tier}: the drill deals its damage once to each foe on its way, when it gets there, and to nobody off it" do
      # 5, 20 and 29 m ahead; then 4 m to the side, 5 m behind, and 5 m past the end of the way.
      foes = [{5.0, 0.0}, {20.0, 0.0}, {29.0, 0.0}, {15.0, 4.0}, {-5.0, 0.0}, {35.0, 0.0}]
      [r] = follow([fight(unquote(ability), foes)])
      hits = Enum.count(r.started, &(&1 == unquote(damage)))

      assert hits == 3,
             "#{unquote(tier)}: #{hits} casts of its damage for the 3 foes on its way (#{inspect(r.started)})"

      assert [near, far, last, 0, 0, 0] = r.lost
      assert near > 0 and far > 0 and last > 0, "#{unquote(tier)} dealt #{inspect(r.lost)}"

      # The drill sets off with the 1 s cast's end, at 7.5 m/s: 20 m are 2.7 s, less its own and the foe's size.
      [near_at, far_at | _] = r.hit_at
      assert near_at in 1_000..2_100, "the foe 5 m ahead was hit at #{near_at} ms"
      assert far_at in 3_000..4_100, "the foe 20 m ahead was hit at #{far_at} ms"
    end
  end

  # The damage is the Engineer's own cast at the foe, so the terrain between those two stops it (`BezgelorWorld.Sight`),
  # though the drill itself goes over the ridge.
  test "a foe the drill reaches behind a ridge takes nothing, and the Engineer is told why" do
    write_ridge()
    zone = start_ridge_zone()
    foes = [{8.0, 0.0}, {24.0, 0.0}]

    # The ridge lies 12 to 16 m ahead of the first Engineer; the second stands where the ground is flat.
    ridge = fight(87_977, foes, 0, zone: zone, at: {100.0, -100.0, 100.0})
    flat = fight(87_977, foes, 0, zone: zone, at: {400.0, -100.0, 100.0})
    [behind_ridge, open_ground] = follow([ridge, flat])

    # Both drills reach both foes.
    for r <- [behind_ridge, open_ground],
        do: assert(Enum.count(r.started, &(&1 == 87_979)) == 2, inspect(r.started))

    assert [before, 0] = behind_ridge.lost
    assert before > 0, "the foe on the Engineer's side of the ridge was not hit"
    assert behind_ridge.results == [@caster_needs_los]

    assert [near, far] = open_ground.lost
    assert near > 0 and far > 0, "on open ground: #{inspect(open_ground.lost)}"
    assert open_ground.results == []
  end

  test "the drill goes its own way, and is gone when it is done" do
    f = fight(87_977, [{20.0, 0.0}, {5.0, 15.0}])

    # The Engineer walks 15 m aside and turns round once it is out: neither takes the drill along.
    walk = fn ms -> if ms in 1_300..1_500, do: move(f.zone, f.guid, point(0.0, 15.0), 0.0) end
    [r] = follow([f], meanwhile: walk, ms: 6_500)

    assert [ahead, 0] = r.lost
    assert ahead > 0, "the drill did not reach the foe it was sent at"
    assert Enum.all?(r.drill, fn {x, _, _} -> abs(x - 1000.0) < 0.1 end), inspect(r.drill)
    {_, _, last} = List.last(r.drill)
    assert_in_delta last, 970.0, 0.5
    refute r.drill_left?, "the drill's unit stayed"
  end

  # Spell4AoeTargetConstraints 771: 6 units.
  test "a drill takes six foes at most" do
    f = fight(87_977, for(n <- 1..8, do: {3.0 * n, 0.0}))
    [r] = follow([f])
    assert Enum.count(r.lost, &(&1 > 0)) == 6
  end

  test "Building Pressure: a stack a second for 3 s, and at tier 9 one more each between 30 and 70 Volatility" do
    cases = [{87_977, 50, 3}, {87_990, 29, 3}, {87_990, 30, 6}, {87_990, 70, 6}, {87_990, 71, 3}]
    fights = for {id, volatility, _stacks} <- cases, do: fight(id, [], volatility)

    for {{id, volatility, stacks}, r} <- Enum.zip(cases, follow(fights)),
        do:
          assert(
            r.stacks == stacks,
            "#{id} at #{volatility} Volatility: #{r.stacks} stacks, not #{stacks}"
          )
  end

  # The looks of a busy zone: one comes at 499 ms, so the one due at 500 ms finds no way made since.
  # The last look, at 4 s, is where the drill stops: only it reaches the foe 31.5 m ahead.
  test "a look with no way made since a late one takes nobody round the start, and the last one takes who is at the end" do
    unit = fn guid, type, position ->
      %{
        guid: guid,
        type: type,
        entity_type: if(type == :player, do: 20, else: 0),
        class: if(type == :player, do: 2),
        position: position,
        rotation: {0.0, 0.0, 0.0},
        hit_radius: 1.0,
        faction: if(type == :player, do: 166, else: 171),
        level: 50,
        health: 10_000,
        max_health: 10_000,
        alive?: true,
        properties: PlayerProperties.base(2, 50),
        vitals: %{},
        auras: []
      }
    end

    engineer = unit.(0x2000_0001, :player, @at)
    behind = unit.(0x4000_0001, :creature, point(-4.0, 0.0))
    ahead = unit.(0x4000_0002, :creature, point(10.0, 0.0))
    at_end = unit.(0x4000_0003, :creature, point(31.5, 0.0))
    units = [engineer, behind, ahead, at_end]

    world = %{
      units_near: fn _position, _radius -> units end,
      unit: fn guid -> Enum.find(units, &(&1.guid == guid)) end,
      random: fn low, _high -> low end,
      effect_id: fn -> System.unique_integer([:positive]) end
    }

    request = %{spell4_id: 87_970, user_initiated: false}
    {caster, actions} = Caster.cast(Caster.new(), request, engineer, 0)
    [id] = for {:schedule, _, id} <- actions, do: id

    {_caster, struck} =
      Enum.reduce([0, 499, 500, 1_400, 3_750, 4_000], {caster, []}, fn now, {caster, struck} ->
        {caster, actions} = Caster.execute(caster, id, engineer, now, world)

        starts =
          for {:to_all, :server_spell_start, data} <- actions, do: SpellPacketDecode.start(data)

        {caster,
         struck ++ for(%{spell4_id: 87_979} = s <- starts, do: {now, s.primary_target_id})}
      end)

    assert struck == [{1_400, ahead.guid}, {4_000, at_end.guid}]
  end

  describe "the way (TravellingField)" do
    test "is the ForcedMove row's, for the drill's tiers only" do
      for id <- [87_970, 87_994, 87_998] do
        {:ok, spell4} = BezgelorData.Store.get(:spells, id)
        assert TravellingField.travel(spell4) == {30.0, 4_000}
      end

      # Its ability, its damage, and another Aura spell with a positional unit (Defense Grid).
      for id <- [87_977, 87_979, 54_475] do
        {:ok, spell4} = BezgelorData.Store.get(:spells, id)
        refute TravellingField.travels?(spell4)
        assert TravellingField.travel(spell4) == nil
      end
    end

    test "runs along the facing at an even pace and keeps the height where there is no terrain" do
      path = TravellingField.path({30.0, 4_000}, {0.0, 5.0, 0.0}, :math.pi() / 2, nil)
      {last_ms, {x, y, z}} = List.last(path)
      assert last_ms == 4_000
      assert_in_delta x, -30.0, 0.001
      assert_in_delta z, 0.0, 0.001
      assert y == 5.0

      for {ms, {x, _, _}} <- path, do: assert_in_delta(-x, ms * 0.0075, 0.01)
    end
  end
end
