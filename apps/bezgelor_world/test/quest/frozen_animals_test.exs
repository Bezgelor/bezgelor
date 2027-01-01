defmodule BezgelorWorld.Quest.FrozenAnimalsTest do
  @moduledoc """
  "Finding Frozen Fuzzies" (Quest2 5367) and "Thawing Out the Wildlife" (5061), Whitevale: the eight frozen
  animals wear Deep Freeze 28262 from their create (`BezgelorProtocol.StandingSpells`), their tools
  (Spell4 29633, 28356) thaw them for the player who cast, the ice ends for that player only and the animal
  runs off before it leaves that player's view.
  """
  use BezgelorWorld.ScriptCase, async: false

  import Bitwise
  import BezgelorWorld.CombatCase, only: [spawn_creature: 3]

  alias BezgelorProtocol.{ClientOracle, PacketReader, StandingSpells}
  alias BezgelorProtocol.Packets.World.ServerEntityCreate
  alias BezgelorWorld.CreatureViewers
  alias BezgelorWorld.Quest.{MemoryStore, ZoneAbilities}

  @quest 5061
  @laser_quest 5367
  @thaw 7231
  @laser_step 7854
  @melter 28_356
  @laser 29_633
  @jabbit 19_950
  @at {4800.405, -916.5729, 248.5747}
  @frozen [19_950, 19_968, 19_969, 19_970, 22_764, 22_765, 22_766, 22_767]

  defp progress(id, quest),
    do: (id |> MemoryStore.dump() |> get_in([:quests, quest]))[:objectives]

  defp save(id, quest) do
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    MemoryStore.save_quest(id, %{id: quest, state: 1, flags: 2, objectives: [0], reset: nil})
  end

  # A connection that tags each packet with its player's id and the oracle's verdict.
  defp conn(player_id) do
    test = self()

    spawn_link(fn ->
      loop = fn loop ->
        receive do
          {:"$gen_cast", {:send_packet, opcode, data}} ->
            verdict = if ClientOracle.available?(), do: ClientOracle.accepts?(opcode, data), else: :ok
            send(test, {:sent, player_id, opcode, data, verdict})
            loop.(loop)

          _ ->
            loop.(loop)
        end
      end

      loop.(loop)
    end)
  end

  # The next packet of `opcode` for the player that is about `unit`: the zone's other creatures walk and come and go too.
  defp await_for(player_id, opcode, unit, timeout \\ 15_000) do
    receive do
      {:sent, ^player_id, sent, data, verdict} ->
        assert verdict == :ok, "#{sent} rejected by the client: #{inspect(verdict)}"
        if sent == opcode and about?(sent, data, unit), do: data, else: await_for(player_id, opcode, unit, timeout)
    after
      timeout -> flunk("no #{opcode} for #{player_id} within #{timeout} ms")
    end
  end

  defp await_start(player_id) do
    assert_receive {:sent, ^player_id, :server_spell_start, data, _}, 5_000
    data
  end

  defp about?(:server_spell_buff_remove, <<cast::little-32, _::binary>>, unit), do: cast == StandingSpells.cast_id(unit)
  defp about?(_opcode, <<guid::little-32, _::binary>>, unit), do: guid == unit

  defp cast_at(zone, guid, spell, target) do
    Instance.cast_objective_ability(zone, guid, %{spell4_id: spell, target_id: target, client_cast_id: 7})
  end

  defp zone51, do: start_zone(world_id: 51, load_timeout: 120_000)

  defp enter_watch(zone, id, unit, opts) do
    c = conn(id)
    guid = enter(zone, c, opts)
    CreatureViewers.add(unit, c)
    guid
  end

  test "the eight frozen animals are placed in Whitevale and the laser is the tool of 7854" do
    {:ok, zone} = BezgelorData.Store.get_creature_spawns(51)
    ids = MapSet.new(zone.creature_spawns, & &1.creature_id)

    for id <- @frozen do
      assert MapSet.member?(ids, id), "#{id} is placed nowhere"
      assert StandingSpells.of(id) != nil
    end

    assert ZoneAbilities.spell_for(@laser_step) == @laser
    assert ZoneAbilities.radius(@laser) == 10.0
    assert ZoneAbilities.spell_for(@thaw) == @melter
  end

  test "a melter cast thaws the jabbit for its player: buff removal, run, then destroy" do
    id = 75_100 + System.unique_integer([:positive])
    save(id, @quest)
    zone = zone51()
    {world_id, _} = zone
    jabbit = spawn_creature(world_id, @at, creature_id: @jabbit, faction: 219)
    {x, y, z} = @at
    guid = enter_watch(zone, id, jabbit, id: id, position: {x + 3.0, y, z}, character: [level: 24])
    Process.sleep(200)

    cast_at(zone, guid, @melter, jabbit)
    cast = StandingSpells.cast_id(jabbit)
    remove = await_for(id, :server_spell_buff_remove, jabbit)
    assert {:ok, server_unique_id, r} = PacketReader.read_uint32(PacketReader.new(remove))
    assert server_unique_id == cast
    assert {:ok, 1, r} = PacketReader.read_uint32(r)
    assert {:ok, ^jabbit, _} = PacketReader.read_uint32(r)

    await_for(id, :server_entity_command, jabbit)
    assert eventually(fn -> progress(id, @quest) == [1] end, 8_000)

    await_for(id, :server_entity_destroy, jabbit)
    assert eventually(fn -> MapSet.member?(Instance.hidden_units(zone, guid), jabbit) end, 8_000)
  end

  test "two players at one animal: the thaw is only for the one who thawed it" do
    a = 75_200 + System.unique_integer([:positive])
    b = a + 10_000
    save(a, @quest)
    save(b, @quest)
    zone = zone51()
    {world_id, _} = zone
    jabbit = spawn_creature(world_id, @at, creature_id: @jabbit, faction: 219)
    {x, y, z} = @at
    ga = enter_watch(zone, a, jabbit, id: a, position: {x + 3.0, y, z}, character: [level: 24])
    gb = enter_watch(zone, b, jabbit, id: b, position: {x - 3.0, y, z}, character: [level: 24])
    Process.sleep(200)

    cast_at(zone, ga, @melter, jabbit)
    assert await_for(a, :server_spell_buff_remove, jabbit)
    assert await_for(a, :server_entity_command, jabbit)
    assert await_for(a, :server_entity_destroy, jabbit)

    # Nothing of it reaches the other player, whose animal is still there and still frozen.
    ice = StandingSpells.cast_id(jabbit)
    refute_receive {:sent, ^b, :server_spell_buff_remove, <<^ice::little-32, _::binary>>, _}, 200
    refute_receive {:sent, ^b, :server_entity_command, <<^jabbit::little-32, _::binary>>, _}, 200
    refute_receive {:sent, ^b, :server_entity_destroy, <<^jabbit::little-32, _::binary>>, _}, 200
    refute MapSet.member?(Instance.hidden_units(zone, gb), jabbit)

    cast_at(zone, gb, @melter, jabbit)
    assert await_for(b, :server_spell_buff_remove, jabbit)
    assert eventually(fn -> progress(b, @quest) == [1] end, 8_000)
  end

  test "a thawed animal stays away when the player walks off and back, and counts once also after a new login" do
    id = 75_300 + System.unique_integer([:positive])
    save(id, @quest)
    zone = zone51()
    {world_id, _} = zone
    jabbit = spawn_creature(world_id, @at, creature_id: @jabbit, faction: 219)
    {x, y, z} = @at
    guid = enter_watch(zone, id, jabbit, id: id, position: {x + 3.0, y, z}, character: [level: 24])
    Process.sleep(200)

    cast_at(zone, guid, @melter, jabbit)
    assert await_for(id, :server_spell_buff_remove, jabbit)
    assert await_for(id, :server_entity_command, jabbit)
    assert await_for(id, :server_entity_destroy, jabbit)

    assert MapSet.member?(Instance.hidden_units(zone, guid), jabbit)

    Instance.player_moved(zone, guid, {x + 3.0, y, z + 300.0}, nil)
    Instance.player_moved(zone, guid, {x + 3.0, y, z}, nil)
    Process.sleep(200)
    assert MapSet.member?(Instance.hidden_units(zone, guid), jabbit)

    Instance.leave(zone, guid)
    c2 = conn(id + 1)
    guid2 = enter(zone, c2, id: id, position: {x + 3.0, y, z}, character: [level: 24])
    CreatureViewers.add(jabbit, c2)

    # As every used unit it stands there again for one who logs in anew, frozen: the melter is refused on it
    # until its time is up, and nothing is counted.
    Process.sleep(200)
    cast_at(zone, guid2, @melter, jabbit)
    seen = id + 1
    assert_receive {:sent, ^seen, :server_spell_cast_result, _, :ok}, 5_000
    refute_receive {:sent, ^seen, :server_spell_start, _, _}, 1_000
    assert progress(id, @quest) == [1]
  end

  test "a player who teleports out of range before the animal goes doesn't find it frozen again on the way back" do
    id = 75_350 + System.unique_integer([:positive])
    save(id, @quest)
    zone = zone51()
    {world_id, _} = zone
    jabbit = spawn_creature(world_id, @at, creature_id: @jabbit, faction: 219)
    {x, y, z} = @at

    guid =
      enter_watch(zone, id, jabbit, id: id, position: {x + 3.0, y, z}, character: [level: 24])

    Process.sleep(200)

    cast_at(zone, guid, @melter, jabbit)
    assert await_for(id, :server_spell_buff_remove, jabbit)
    refute MapSet.member?(Instance.hidden_units(zone, guid), jabbit)
    Instance.update_entity(zone, guid, &%{&1 | position: {x + 3.0, y, z + 300.0}})

    assert eventually(fn -> MapSet.member?(Instance.hidden_units(zone, guid), jabbit) end, 5_000)
  end

  test "the animal's create carries the standing spell again after its next life and at zone start" do
    id = 75_400 + System.unique_integer([:positive])
    save(id, @quest)
    zone = start_zone(world_id: 51, instance_id: 845_000 + System.unique_integer([:positive]), load_timeout: 120_000)
    [jabbit] = creatures_of(zone, @jabbit, @at, 5.0)
    assert ServerEntityCreate.from_creature(jabbit).spell_inits == StandingSpells.spell_inits(@jabbit, jabbit.entity.guid)

    guid = enter_watch(zone, id, jabbit.entity.guid, id: id, position: @at, character: [level: 24])
    Process.sleep(200)
    cast_at(zone, guid, @melter, jabbit.entity.guid)
    assert await_for(id, :server_spell_buff_remove, jabbit.entity.guid)
    assert await_for(id, :server_entity_command, jabbit.entity.guid)
    assert await_for(id, :server_entity_destroy, jabbit.entity.guid)

    {world_id, instance_id} = zone
    pid = Instance.via_tuple(world_id, instance_id) |> GenServer.whereis()
    send(pid, {:respawn_creature, jabbit.entity.guid})

    assert eventually(
             fn ->
               case creatures_of(zone, @jabbit, @at, 5.0) do
                 [c] ->
                   ServerEntityCreate.from_creature(c).spell_inits ==
                     StandingSpells.spell_inits(@jabbit, c.entity.guid)

                 _ ->
                   false
               end
             end,
             5_000
           )
  end

  test "a click on a jabbit thaws it the same way" do
    id = 75_500 + System.unique_integer([:positive])
    save(id, @quest)
    zone = zone51()
    {world_id, _} = zone
    [spawned] = creatures_of(zone, @jabbit, @at, 5.0)
    jabbit = spawned.entity.guid
    {x, y, z} = @at
    guid = enter_watch(zone, id, jabbit, id: id, position: {x + 1.0, y, z}, character: [level: 24])
    Process.sleep(200)

    Instance.activate_unit(zone, guid, jabbit, :cast)
    # Its activate spell 28305 is chipping at the ice: the player taps until the client says it is done.
    <<cast_id::little-32, _::binary>> = await_start(id)
    Instance.client_side_interaction(zone, guid, cast_id, 3)
    Instance.client_side_interaction(zone, guid, cast_id, 1)
    assert await_for(id, :server_spell_buff_remove, jabbit)
    assert await_for(id, :server_entity_command, jabbit)
    assert await_for(id, :server_entity_destroy, jabbit)
  end

  test "the laser of Finding Frozen Fuzzies thaws a frozen girrok" do
    id = 75_600 + System.unique_integer([:positive])
    save(id, @laser_quest)
    zone = zone51()
    {world_id, _} = zone
    girrok = spawn_creature(world_id, @at, creature_id: 22_764, faction: 219)
    {x, y, z} = @at
    guid = enter_watch(zone, id, girrok, id: id, position: {x + 3.0, y, z}, character: [level: 24])
    Process.sleep(200)

    cast_at(zone, guid, @laser, girrok)
    assert await_for(id, :server_spell_buff_remove, girrok)
    assert await_for(id, :server_entity_command, girrok)
    assert await_for(id, :server_entity_destroy, girrok)
    assert eventually(fn -> progress(id, @laser_quest) == [1] end, 8_000)
  end
end
