defmodule BezgelorWorld.Quest.DetonatorDuplicatesTest.Hand do
  @moduledoc false
  use BezgelorWorld.Script

  @impl true
  def on_signal(:do, actions, _ctx), do: actions
  def on_signal(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.Quest.DetonatorDuplicatesTest do
  @moduledoc """
  "Detonator Duplicates" (Quest2 6346, Auroria; GitHub #3209): the Projectionbot Supply puts the player in a probe with
  a bar of its own, Clone at a running detonator does the scan, Detonate at the huts of Blackheart Village does the
  last step, and the player is back beside the supply.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.PacketReader
  alias BezgelorProtocol.Packets.World.ServerEntityVisualUpdate
  alias BezgelorWorld.Quest.{MemoryStore, RemoteProbes}
  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Scripts.{BlackheartDetonators, DetonatorDuplicates}
  alias BezgelorWorld.Zone.Mounts

  @moduletag timeout: 300_000

  @quest 6346
  @supply 29_491
  @probe 28_230
  @bar 265
  @vehicle_slot 0
  @clone 32_888
  @detonate 32_900
  @detonator 27_456
  @village_detonator 28_170
  @hut 28_280
  @blast 28_143
  @detonator_look 28_343
  @riding_skill 52_539
  # An ordinary mount: the creature of the SummonMount row of Spell4 2823.
  @other_mount 8_725
  @beside_supply {-2061.0, -903.16, -929.5}
  @village_at {-2045.0, -923.8, -777.0}
  @field {-2030.0, -906.0, -885.0}
  @hut_at {-2064.67, -929.93, -737.5}

  defp zone do
    scripts =
      for {type, ids} <- [creature: [@supply], quest: [@quest], spell: [@clone, @detonate]],
          id <- ids,
          {module, args} <- Registry.lookup(type, id),
          do: {type, [id], module, args}

    start_zone(
      world_id: 22,
      instance_id: 810_000 + System.unique_integer([:positive]),
      scripts:
        scripts ++ [{:map, [22], BlackheartDetonators, nil}, {:map, [22], __MODULE__.Hand, nil}],
      load_timeout: 240_000
    )
  end

  defp player(zone, objectives, position) do
    id = 74_000 + System.unique_integer([:positive])
    on_exit(fn -> MemoryStore.reset(id) end)

    MemoryStore.save_quest(id, %{
      id: @quest,
      state: 1,
      flags: 2,
      objectives: objectives,
      reset: nil
    })

    guid =
      enter(zone, connection(),
        id: id,
        position: position,
        character: [level: 18, class: 5, faction_id: 166]
      )

    BezgelorWorld.GodMode.set(guid, true)
    on_exit(fn -> BezgelorWorld.GodMode.set(guid, false) end)
    {id, guid}
  end

  defp steps(id), do: get_in(MemoryStore.dump(id), [:quests, @quest, :objectives])

  defp state(zone),
    do: :sys.get_state(GenServer.whereis(Instance.via_tuple(elem(zone, 0), elem(zone, 1))))

  defp riding(zone, guid), do: get_in(state(zone).player_info, [guid, :mount])
  defp position(zone, guid), do: state(zone).entities[guid].position

  defp auras(zone, guid),
    do: for({_, a} <- state(zone).player_info[guid][:auras] || %{}, do: a.spell4_id)

  defp use_supply(zone, guid) do
    [%{entity: %{guid: supply}}] = creatures_of(zone, @supply, @beside_supply, 15.0)
    Instance.activate_unit(zone, guid, supply, :cast)
    assert eventually(fn -> match?(%{creature_id: @probe}, riding(zone, guid)) end, 6_000)
  end

  # Script actions, run by the test's own map script.
  defp act(zone, actions), do: trigger(zone, "Hand", :on_signal, [:do, actions])

  defp unit(zone, guid), do: state(zone).zone_creatures.creatures[guid]

  defp walk(zone, guid, to) do
    Instance.update_entity_position(zone, guid, to)
    assert eventually(fn -> position(zone, guid) == to end, 2_000)
  end

  defp press(zone, guid, index, target \\ 0) do
    button = %{set: @vehicle_slot, index: index, target: target, position: nil, client_cast_id: 7}
    Instance.bar_button(zone, guid, button)
  end

  # ServerSpellStart's CasterId and PrimaryTargetId.
  defp start_units(packet) do
    r = PacketReader.new(packet)
    {:ok, _cast, r} = PacketReader.read_uint32(r)
    r = Enum.reduce(1..3, r, fn _, r -> r |> PacketReader.read_bits(18) |> elem(2) end)
    {:ok, caster, r} = PacketReader.read_uint32(r)
    {:ok, _, r} = PacketReader.read_bits(r, 16)
    {:ok, target, _} = PacketReader.read_uint32(r)
    {caster, target}
  end

  # Is the unit id anywhere in the packet? The wire is bit-packed, so at any bit.
  defp mentions?(packet, id) do
    Enum.any?(0..(bit_size(packet) - 32), fn at ->
      {:ok, _, r} = skip(PacketReader.new(packet), at)
      match?({:ok, ^id, _}, PacketReader.read_bits(r, 32))
    end)
  end

  defp skip(r, 0), do: {:ok, 0, r}

  defp skip(r, bits) when bits > 32,
    do: r |> PacketReader.read_bits(32) |> elem(2) |> skip(bits - 32)

  defp skip(r, bits), do: PacketReader.read_bits(r, bits)

  # The ServerSpellGo of the cast whose ServerSpellStart is `start`: both begin with the cast's unique id.
  defp go_of(<<cast::binary-size(4), _::binary>> = start) do
    case await_packet(:server_spell_go) do
      <<^cast::binary, _::binary>> = go -> go
      _ -> go_of(start)
    end
  end

  defp probe_update(probe) do
    {:ok, update, _} =
      ServerEntityVisualUpdate.read(
        PacketReader.new(await_packet(:server_entity_visual_update, 6_000))
      )

    if update.unit_id == probe, do: update, else: probe_update(probe)
  end

  defp bar_shown(packet) do
    r = PacketReader.new(packet)
    {:ok, slot, r} = PacketReader.read_bits(r, 4)
    {:ok, set, _} = PacketReader.read_bits(r, 14)
    {slot, set}
  end

  test "the client's rows of the two projectionbots" do
    for {supply, quest, probe, bar} <- [{29_491, 6346, 28_230, 265}, {28_231, 6440, 29_059, 271}] do
      assert RemoteProbes.probe(supply) == %{quest: quest, vehicle: probe}
      assert RemoteProbes.for_quest(quest) == probe
      assert Mounts.vehicle_bar(%{creature_id: probe}) == bar
    end

    assert for(i <- 0..2, do: BezgelorData.Store.action_bar_shortcut(@bar, i)) ==
             [{7, @clone}, {7, @detonate}, {6, 77_161}]
  end

  test "the whole quest: the bot, the clone, the blast at the hut, and back beside the supply" do
    zone = zone()
    {id, guid} = player(zone, [0, 0, 0], @beside_supply)

    use_supply(zone, guid)
    assert bar_shown(await_packet(:server_show_action_bar)) == {@vehicle_slot, @bar}
    assert eventually(fn -> steps(id) == [1, 0, 0] end, 2_000)

    # Detonate needs the look Clone gives.
    walk(zone, guid, @hut_at)
    press(zone, guid, 1)
    Process.sleep(1_500)
    assert steps(id) == [1, 0, 0]
    assert riding(zone, guid)

    walk(zone, guid, @village_at)

    [%{entity: %{guid: detonator}} | _] =
      creatures_of(zone, @village_detonator, @village_at, 15.0)

    assert :cast = press(zone, guid, 0, detonator)
    assert eventually(fn -> steps(id) == [1, 1, 0] end, 1_500)

    # The look comes when the beam is over: sent 3.2 s after the cast, seen at 4 s (the recording).
    refute @clone in auras(zone, guid)
    assert eventually(fn -> @clone in auras(zone, guid) end, 6_000)

    walk(zone, guid, @hut_at)
    assert [_] = creatures_of(zone, @hut, @hut_at, 10.0)
    assert :cast = press(zone, guid, 1)
    assert eventually(fn -> steps(id) == [1, 1, 1] end, 1_500)

    assert eventually(fn -> riding(zone, guid) == nil end, 3_000)
    assert position(zone, guid) == @beside_supply
    refute @clone in auras(zone, guid)
    refute @detonate in auras(zone, guid)
    assert script_errors(zone) == []
  end

  test "a blast away from the huts spends the projection, and the supply gives another bot" do
    zone = zone()
    {id, guid} = player(zone, [1, 1, 0], @beside_supply)
    use_supply(zone, guid)
    walk(zone, guid, @village_at)

    [%{entity: %{guid: detonator}} | _] =
      creatures_of(zone, @village_detonator, @village_at, 15.0)

    press(zone, guid, 0, detonator)
    assert eventually(fn -> @clone in auras(zone, guid) end, 6_000)
    probe = riding(zone, guid).guid
    # With the detonator still selected: Detonate is aimed at nobody.
    press(zone, guid, 1, detonator)
    assert start_units(await_spell_start(@detonate)) == {probe, probe}

    assert eventually(fn -> riding(zone, guid) == nil end, 3_000)
    assert position(zone, guid) == @beside_supply
    assert steps(id) == [1, 1, 0]

    use_supply(zone, guid)
  end

  test "Sever Connection and abandoning the quest put the player back; death does not" do
    zone = zone()
    {id, guid} = player(zone, [0, 0, 0], @beside_supply)

    use_supply(zone, guid)
    walk(zone, guid, @village_at)
    press(zone, guid, 2)
    assert eventually(fn -> riding(zone, guid) == nil end, 2_000)
    assert position(zone, guid) == @beside_supply

    [%{entity: %{guid: supply}}] = creatures_of(zone, @supply, @beside_supply, 15.0)
    refute supply in Instance.hidden_units(zone, guid)

    use_supply(zone, guid)
    walk(zone, guid, @village_at)
    Instance.quest_abandon(zone, guid, @quest)
    assert eventually(fn -> riding(zone, guid) == nil end, 2_000)
    assert position(zone, guid) == @beside_supply
    assert steps(id) == nil

    {_id, other} = player(zone, [0, 0, 0], @beside_supply)
    use_supply(zone, other)
    walk(zone, other, @village_at)
    BezgelorWorld.GodMode.set(other, false)
    act(zone, [{:hurt, other, 1_000_000, nil}])
    assert eventually(fn -> riding(zone, other) == nil end, 2_000)
    assert position(zone, other) == @village_at
  end

  test "the bot, not the pilot inside it, casts Clone at the detonator and becomes its hologram" do
    zone = zone()
    {_id, guid} = player(zone, [0, 0, 0], @beside_supply)
    use_supply(zone, guid)
    # The pilot's own spells stay the pilot's: the riding skill, cast as the ride begins.
    assert start_units(await_spell_start(@riding_skill)) == {guid, guid}
    walk(zone, guid, @village_at)
    probe = riding(zone, guid).guid

    [%{entity: %{guid: detonator}} | _] =
      creatures_of(zone, @village_detonator, @village_at, 15.0)

    collect_packets(100)
    press(zone, guid, 0, detonator)

    # The client plays Clone's beam from the caster to the primary target the packet names.
    start = await_spell_start(@clone)
    assert start_units(start) == {probe, detonator}

    # The Go: the detonator, and the probe where the pilot was hit; the pilot is named nowhere.
    go = go_of(start)
    assert mentions?(go, probe)
    assert mentions?(go, detonator)
    refute mentions?(go, guid)

    look = probe_update(probe)
    assert look.creature_id == @detonator_look
    assert look.display_info > 0

    # Whoever comes by later is sent the detonator's model too, and the next bot is a bot again.
    [create | _] = Mounts.introduce(riding(zone, guid))
    assert create.display_info == look.display_info
    press(zone, guid, 2)
    assert eventually(fn -> riding(zone, guid) == nil end, 2_000)
    use_supply(zone, guid)
    assert Map.get(riding(zone, guid), :look) == nil
  end

  test "Clone's look does not land on a pilot who has left the bot since" do
    zone = zone()
    {id, guid} = player(zone, [0, 0, 0], @beside_supply)
    use_supply(zone, guid)
    walk(zone, guid, @village_at)

    [%{entity: %{guid: detonator}} | _] =
      creatures_of(zone, @village_detonator, @village_at, 15.0)

    press(zone, guid, 0, detonator)
    assert eventually(fn -> steps(id) == [1, 1, 0] end, 1_500)
    act(zone, [{:dismount, guid}])
    Process.sleep(4_600)
    refute @clone in auras(zone, guid)
  end

  test "Clone cannot give a replacement probe the old probe's look" do
    zone = zone()
    {id, guid} = player(zone, [0, 0, 0], @beside_supply)
    use_supply(zone, guid)
    first = riding(zone, guid).guid
    walk(zone, guid, @village_at)

    [%{entity: %{guid: detonator}} | _] =
      creatures_of(zone, @village_detonator, @village_at, 15.0)

    press(zone, guid, 0, detonator)
    assert eventually(fn -> steps(id) == [1, 1, 0] end, 1_500)
    act(zone, [{:dismount, guid}, {:mount, guid, @probe}])
    assert %{creature_id: @probe, guid: second} = riding(zone, guid)
    refute first == second

    refute eventually(fn -> @clone in auras(zone, guid) end, 4_600)
    assert Map.get(riding(zone, guid), :look) == nil
  end

  test "the blast ends only the connection that fired it" do
    zone = zone()
    {_id, guid} = player(zone, [1, 1, 0], @beside_supply)
    use_supply(zone, guid)
    first = riding(zone, guid).guid
    act(zone, [{:dismount, guid}, {:mount, guid, @probe}])
    assert %{creature_id: @probe, guid: second} = riding(zone, guid)
    refute first == second

    trigger(zone, "DetonatorDuplicates", :on_timer, [{:blown, guid}, first])
    assert %{guid: ^second} = riding(zone, guid)
    assert script_errors(zone) == []
  end

  test "the supply used from a mount of their own puts the player in the bot" do
    zone = zone()
    {_id, guid} = player(zone, [0, 0, 0], @beside_supply)
    act(zone, [{:mount, guid, @other_mount}])
    assert %{creature_id: @other_mount} = riding(zone, guid)
    use_supply(zone, guid)
  end

  test "a pilot who logs out is stored beside the supply" do
    zone = zone()
    {_id, guid} = player(zone, [0, 0, 0], @beside_supply)
    use_supply(zone, guid)
    walk(zone, guid, @village_at)
    assert {:ok, _entity, %{position: @beside_supply}} = Instance.leave_status(zone, guid)
  end

  test "in the bot no creature starts a fight, and a default attack does not throw the pilot out" do
    zone = zone()
    {_id, guid} = player(zone, [0, 0, 0], @beside_supply)
    refute Mounts.aggro_immune?(riding(zone, guid))

    use_supply(zone, guid)
    assert Mounts.aggro_immune?(riding(zone, guid))
    Instance.default_attack(zone, guid)
    _ = Instance.info(zone)
    assert riding(zone, guid)
  end

  describe "the detonators" do
    test "run from the village to the manor's wall in 13 to 16 s" do
      for {route, wall} <- [west: {-2048.56, -904.95, -899.0}, east: {-2016.19, -905.21, -896.58}] do
        path = BlackheartDetonators.path(route)
        assert BezgelorWorld.Script.Context.distance(List.last(path), wall) < 0.1
        assert BlackheartDetonators.run_ms(route) in 13_000..16_500
        assert BlackheartDetonators.run_ms(route) < BlackheartDetonators.every_ms()
      end
    end

    defp detonators(zone),
      do:
        for(
          {_, c} <- state(zone).zone_creatures.creatures,
          c.entity.creature_id == @detonator,
          do: c
        )

    defp start(route), do: hd(BlackheartDetonators.path(route))
    defp wall(route), do: List.last(BlackheartDetonators.path(route))

    defp go(zone, route),
      do: trigger(zone, "BlackheartDetonators", :on_timer, [{:go, route}, nil])

    # The routes' own clock is held: the test sends the detonators off.
    defp held(zone) do
      hold_timers(zone, script(zone, "BlackheartDetonators").id, 17_000)
      zone
    end

    test "one waits at each start, sets off, blows up at the wall, and the next one waits" do
      zone = held(zone())
      {_id, _guid} = player(zone, [1, 0, 0], @field)

      # The four captured units are gone; one stands at each start.
      assert length(detonators(zone)) == 2

      for route <- BlackheartDetonators.routes(),
          do: assert([_] = creatures_of(zone, @detonator, start(route), 3.0))

      go(zone, :west)
      assert eventually(fn -> creatures_of(zone, @blast, wall(:west), 3.0) != [] end, 25_000)
      assert creatures_of(zone, @detonator, wall(:west), 5.0) == []
      assert [_] = creatures_of(zone, @detonator, start(:west), 3.0)
      assert script_errors(zone) == []
    end

    test "one killed while it waits lies where it fell, and the next one comes" do
      zone = held(zone())
      {_id, guid} = player(zone, [1, 0, 0], @field)
      [%{entity: %{guid: killed}}] = creatures_of(zone, @detonator, start(:west), 3.0)
      Instance.damage_creature(zone, killed, guid, 1_000_000)
      go(zone, :west)
      Process.sleep(1_500)
      assert unit(zone, killed).ai.state == :dead

      assert BezgelorWorld.Script.Context.distance(
               unit(zone, killed).entity.position,
               start(:west)
             ) < 1.0

      assert eventually(
               fn ->
                 Enum.any?(
                   creatures_of(zone, @detonator, start(:west), 3.0),
                   &(&1.ai.state != :dead)
                 )
               end,
               3_000
             )
    end

    test "everyone who hit one shares its kill, also when it was hit before it set off" do
      zone = held(zone())
      {_a, first} = player(zone, [1, 0, 0], @field)
      {_b, second} = player(zone, [1, 0, 0], @field)
      [%{entity: %{guid: shared}}] = creatures_of(zone, @detonator, start(:west), 3.0)
      Instance.damage_creature(zone, shared, first, 100)
      go(zone, :west)

      assert {:ok, :killed, %{participants: participants}} =
               Instance.damage_creature(zone, shared, second, 1_000_000)

      assert Enum.sort(participants) == Enum.sort([first, second])
    end

    test "with nobody near none runs, and the route asks again; three numbers serve all runs" do
      zone = held(zone())
      go(zone, :east)
      assert_action(zone, {:timer, {:go, :east}, 21_800})
      refute Enum.any?(actions(zone), &match?({_, {:patrol, _, _, _}}, &1))

      player(zone, [1, 0, 0], @field)
      assert script_state(zone, "BlackheartDetonators").east == 0

      for n <- [1, 2, 0] do
        go(zone, :east)
        assert script_state(zone, "BlackheartDetonators").east == n
      end
    end

    test "the wall timer of one run leaves the detonator of the next ones alone" do
      zone = held(zone())
      player(zone, [1, 0, 0], @field)

      for _run <- 1..2 do
        waiting = for c <- creatures_of(zone, @detonator, start(:west), 1.0), do: c.entity.guid
        go(zone, :west)

        assert eventually(
                 fn ->
                   Enum.any?(
                     creatures_of(zone, @detonator, start(:west), 1.0),
                     &(&1.entity.guid not in waiting)
                   )
                 end,
                 5_000
               )
      end

      [%{entity: %{guid: waits}}] = creatures_of(zone, @detonator, start(:west), 1.0)
      trigger(zone, "BlackheartDetonators", :on_timer, [{:wall, :west, 0}, 20_000])
      assert unit(zone, waits)
    end

    test "the wall does not blow up before the detonator is there" do
      zone = held(zone())
      player(zone, [1, 0, 0], @field)
      go(zone, :west)
      trigger(zone, "BlackheartDetonators", :on_timer, [{:wall, :west, 0}, 0])
      assert_action(zone, {:timer, {:wall, :west, 0}, 250, 250})
      assert creatures_of(zone, @blast, wall(:west), 3.0) == []
    end
  end

  test "the scan and the blast are the script's own steps" do
    assert Registry.owned_objective?(9723) and Registry.owned_objective?(9724)
    assert {DetonatorDuplicates, nil} in Registry.lookup(:spell, @clone)
  end
end
