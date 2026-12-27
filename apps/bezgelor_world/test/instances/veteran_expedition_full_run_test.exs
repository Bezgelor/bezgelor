defmodule BezgelorWorld.Instances.VeteranExpeditionFullRunTest do
  @moduledoc """
  The two veteran expeditions of level 50 from entering to the finished event, each in one piece (issues #2955 and
  #2956): Outpost M-13 (world 1319, public event 108) and Evil from the Ether (world 3404, public event 781).

  Two headless clients of level 50 (Warrior, Medic) group up, enter the veteran instance and take every objective in the
  order the event opens them, the way a player does it: they walk to the places, talk, use each unit over the wire
  (ClientActivateUnitCast, with its cast and its small game) and kill what must be killed. Nothing is advanced by hand.
  The kills are one large blow each through the zone's own damage path (as in the group sessions of `test/e2e`), and
  both players are in god mode: the test is about the run, not about the fights.

    * **Outpost M-13**: the mine's gate is shut, and its Door Controls are not there, until the datachrons (656) are in;
      then a use of the controls opens it. One member dies in the hall after the group has left the ship, wakes with the
      group, and the gathering beyond the gate (4701) waits for them.
    * **Evil from the Ether**: one member dies on the upper deck and wakes there.
    * **Levels**: every creature that stands there at the start is level 50, and so is every one the run's scripts bring
      in, the hazards too. A map script added to the running zone (`Arrivals`) notes each at the moment it comes in.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.ScriptCase, only: [script_errors: 1]

  alias BezgelorCore.EntityId
  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.ServerEntityCreate
  alias BezgelorWorld.{Death, GodMode, GroupRun, Instances, TestClient}
  alias BezgelorWorld.Zone.{Instance, Scripts}

  @moduletag timeout: 900_000

  @level 50
  @blow 100_000_000
  # InteractionType TalkTo (ClientEntityInteract)
  @talk 0x25

  # Things, not creatures, that a script drops without naming a level: they have the one level of their Creature2 row,
  # 1, on normal and on veteran. A shard a killed thief lets fall in Outpost M-13, Katja's drive schematics.
  @things [{23_451, 1}, {71_821, 1}]

  # Outpost M-13
  @controls 41_221
  @gate 41_224
  @landing {-121.55, -520.33, -158.35}
  @krause {-237.32, -497.93, 22.18}
  @hall {-292.0, -506.0, 137.0}
  @shuttle {-382.42, -500.52, 136.91}
  @dead_miners [29_512, 29_578, 29_579, 29_581, 29_582, 29_583, 29_585, 29_586, 29_587]
  @hive_young [69_084, 69_085]
  @asteroid 30_936

  # Evil from the Ether
  @crew [71_025, 71_040, 71_042, 71_066, 71_068, 71_074] ++ [71_466, 71_467, 71_468, 71_469]
  @organism 71_135
  @portal 71_132
  @katja 71_037

  defmodule Arrivals do
    @moduledoc false
    # Notes the level of every creature a script brings into the zone, as it comes in.
    use BezgelorWorld.Script

    @impl true
    def on_add_to_map(%{type: :creature} = unit, ctx) do
      :ets.insert(
        BezgelorWorld.Script.Context.args(ctx),
        {unit.guid, unit.creature_id, unit.level}
      )

      :ok
    end

    def on_add_to_map(_unit, _ctx), do: :ok
  end

  setup_all do
    {:ok, _} =
      BezgelorProtocol.TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :veteran_expedition_full_run_listener
      )

    on_exit(fn -> BezgelorProtocol.TcpListener.stop(:veteran_expedition_full_run_listener) end)
    {:ok, port: BezgelorProtocol.TcpListener.get_port(:veteran_expedition_full_run_listener)}
  end

  setup do
    # (the death dialog offers what a server's does: the test build's Wake Here in instances would hide the way back)
    overrides = Application.get_env(:bezgelor_world, :death_overrides, %{})
    offered = Map.delete(overrides, :wake_here_everywhere)
    Application.put_env(:bezgelor_world, :death_overrides, offered)
    Application.put_env(:bezgelor_world, :gm_commands_for_all, true)

    on_exit(fn ->
      Application.put_env(:bezgelor_world, :death_overrides, overrides)
      Application.delete_env(:bezgelor_world, :gm_commands_for_all)
      for i <- Instances.list(), do: Instances.force_reset(i.key)
    end)
  end

  test "Outpost M-13 on veteran: two players play it from Captain Milo to his shuttle", ctx do
    run =
      ctx.port
      |> start_run(1319, 108, @hive_young)
      # The Steady Traveler: Captain Milo, the cargo hold, twelve marauders, Rorgh.
      |> talk(41_201)
      |> status(1441, :succeeded)
      |> status(1442, :active)
      |> gather(wl(33_115))
      |> status(1442, :succeeded)
      |> status(253, :active)
      |> hunt([23_453, 23_454], 253, 240)
      |> present(23_455, 1)
      |> listen(2_000)
      |> hunt([23_455], 254)
      |> status(262, :active)
      # The Exit Panel takes the group down to the asteroid.
      |> use_all([23_470], 262, 1)
      |> travel()

    for player <- run.players,
        do: await(run, fn -> near?(run, player, @landing) end, "both on the asteroid")

    run =
      run
      |> status(1440, :active)
      |> talk(29_468)
      |> status(1440, :succeeded)
      |> status(656, :active)

    await(run, fn -> arrived(run, @asteroid) > 0 end, "an asteroid falls", 30)

    # The mine's gate is shut, with nothing there to open it, until the ten datachrons are in.
    assert alive(run, @controls) == []
    refute gate_open?(run)

    run =
      run
      |> alive(@dead_miners)
      |> Enum.reduce_while(run, fn miner, run ->
        if objective(run, 656).status == :succeeded,
          do: {:halt, run},
          else: {:cont, use_counted(run, miner, 656)}
      end)
      |> status(656, :succeeded)
      |> status(4701, :active)
      |> present(@controls, 1)

    refute gate_open?(run)
    [controls] = alive(run, @controls)
    run = use_unit(run, controls, fn -> gate_open?(run) end, "the Door Controls open the gate")

    # One goes through the gate; the other dies in the hall. The gathering waits until they are back.
    [one, two] = run.clients
    run = %{run | clients: [GroupRun.move(one, wl(49_538)), GroupRun.move(two, @hall)]}
    await(run, fn -> objective(run, 4701).count == 1 end, "one gathers beyond the gate")
    run = die_and_wake(run, @krause)
    assert %{status: :active} = objective(run, 4701)

    run
    |> gather(wl(49_538))
    |> status(4701, :succeeded)
    # The raiders' camp, the mine, the hive, its queen.
    |> status(4697, :active)
    |> hunt([23_453], 4697)
    |> hunt([23_454], 4700)
    |> status(1439, :active)
    |> gather(wl(17_282))
    |> status(1439, :succeeded)
    |> hunt([23_536, 23_514, 23_500], 256)
    |> hunt([23_513], 257)
    # Back to Captain Milo's shuttle.
    |> status(5134, :active)
    |> gather(@shuttle)
    |> finished([23_451, 23_453, 23_454, 23_455, @asteroid, 69_085, 23_514, 69_126, 23_513])
  end

  test "Evil from the Ether on veteran: two players play it from Captain Weir's first talk to the last",
       ctx do
    run =
      ctx.port
      |> start_run(3404, 781, @crew)
      # Captain Weir, the airlock, and from there into the Shade's Medical Bay.
      |> talk(70_999)
      |> status(4895, :succeeded)
      |> status(4908, :active)
      |> gather(wl(50_278))
      |> status(4908, :succeeded)
      |> travel()
      # The decontamination bay, the spare parts, the repaired control, the medbay, Kondovich.
      |> use_all([71_283], 4937, 1)
      |> use_all([71_322], 4956, 3)
      |> use_all([71_323], 4957, 1)
      |> use_all([71_371], 4938, 1)
      |> hunt([71_287], 4939)
      # The corridor of lasers, the power plant, the crew quarters.
      |> status(4940, :active)
      |> gather(wl(50_631))
      |> status(4940, :succeeded)
      |> use_all([71_374, 71_375], 4941, 2)
      |> status(4974, :active)
      |> gather(wl(50_622))
      |> status(4974, :succeeded)
      |> hunt([71_621], 4975)
      # The teleporter: restored, found, what comes out of it, the way up.
      |> use_all([71_631], 4978, 1)
      |> status(4976, :active)
      |> gather(wl(50_623))
      |> status(4976, :succeeded)
      |> hunt([71_628], 4977)
      |> status(4979, :active)
      |> gather(wl(50_632))
      |> status(4979, :succeeded)
      |> travel()
      |> die_and_wake(wl(50_343))
      |> gather(wl(50_348))
      |> status(4920, :succeeded)
      # The hall's portal, the bridge's three, each destroyed with its Tethered Organisms.
      |> present(@portal, 1)
      |> present(@organism, 3)
      |> hunt([@organism], 4921)
      |> status(4922, :active)
      |> gather(wl(50_349))
      |> status(4922, :succeeded)
      |> present(@organism, 12)
      |> hunt([@organism], 4923)
      |> use_all([71_228], 4924, 1)
      |> present(@katja, 1)

    # Katja: her Etheric Burst comes out of portals thrown at the players, in both of her phases.
    [katja] = alive(run, @katja)
    before = arrived(run, @portal)
    run = gather(run, {-53.6, -836.1, 358.0})
    strike(run, katja, 1)
    await(run, fn -> arrived(run, @portal) > before end, "Katja throws a portal", 40)
    before = arrived(run, @portal)
    strike(run, katja, div(katja.entity.max_health * 6, 10))
    await(run, fn -> arrived(run, @portal) > before end, "Ravenous Katja throws a portal", 40)

    run
    |> hunt([@katja], 4925)
    # The schematics where she fell, the seven crew logs, the escape to Captain Weir's ship.
    |> use_all([71_821], 5013, 1)
    |> use_all([71_234], 4947, 7)
    |> status(4927, :active)
    |> gather(wl(50_343))
    |> status(4927, :succeeded)
    |> travel()
    |> status(4948, :active)
    |> talk(70_999)
    |> finished([71_287, 71_467, 71_621, 71_628, @organism, @portal, @katja, 71_311])
  end

  # -- a run --------------------------------------------------------------------------------------------------------

  # Two players of level 50 in a group, in the veteran instance of `world` with its event running. `foes`: the ones that
  # would keep a player from using a unit; they are put down first.
  defp start_run(port, world, event, foes) do
    players = for {class, n} <- [{1, 1}, {4, 2}], do: GroupRun.player("Vet", n, class, @level)
    {leader, members} = GroupRun.logged_in_group(port, players)

    clients =
      for client <- [leader | members],
          do: client |> GroupRun.chat("!instance enter #{world} veteran") |> reload(world)

    zone = GroupRun.instance_zone(world, players, event)
    assert %{difficulty: 1} = Enum.find(Instances.list(), &(&1.key == zone))

    guids = for p <- players, do: EntityId.player(p.character.id)
    for guid <- guids, do: GodMode.set(guid, true)
    on_exit(fn -> for guid <- guids, do: GodMode.set(guid, false) end)

    for c <- Instance.creatures_in_range(zone, {0.0, 0.0, 0.0}, 100_000.0, true),
        do:
          assert(c.entity.level == @level, "#{c.entity.creature_id} stands at #{c.entity.level}")

    run = %{
      zone: zone,
      world: world,
      event: event,
      foes: foes,
      players: guids,
      clients: clients,
      arrivals: watch_arrivals(zone)
    }

    await(run, fn -> members(run) == 2 end, "both in the event")
    run
  end

  defp watch_arrivals({world, instance}) do
    table = :ets.new(:arrivals, [:public, :set])
    key = {:map, Arrivals, nil}

    :sys.replace_state(Instance.via_tuple(world, instance), fn state ->
      %{state | scripts: Scripts.add(state.scripts, key, :map, Arrivals, table, nil)}
    end)

    table
  end

  # How many of a creature the scripts have brought in, and the creatures they brought in at another level than 50.
  defp arrived(run, id), do: length(:ets.match(run.arrivals, {:"$1", id, :_}))

  defp off_level(run) do
    run.arrivals
    |> :ets.tab2list()
    |> Enum.map(fn {_guid, id, level} -> {id, level} end)
    |> Enum.uniq()
    |> Enum.reject(fn {_id, level} = seen -> level == @level or seen in @things end)
    |> Enum.sort()
  end

  # The event has ended in success, both are told and have a medal; every creature of `seen` came in, and all that came
  # in were level 50.
  defp finished(run, seen) do
    ended? = fn -> match?(%{status: :success}, GroupRun.public_event(run.zone, run.event)) end
    await(run, ended?, "the event ends in success", 30)

    for client <- run.clients,
        do: TestClient.expect(client, :server_public_event_end, 30_000)

    assert map_size(GroupRun.public_event(run.zone, run.event).medals) == 2
    for id <- seen, do: assert(arrived(run, id) > 0, "no #{id} came in")

    assert off_level(run) == [],
           "every creature the scripts bring in is level #{@level}, not {creature, level}: #{inspect(off_level(run))}"

    assert script_errors(run.zone) == []
    Enum.each(run.clients, &TestClient.close/1)
  end

  # -- what the players do ------------------------------------------------------------------------------------------

  defp gather(run, place),
    do: %{run | clients: Enum.map(run.clients, &GroupRun.move(&1, place))}

  # The leader walks up to a unit and talks to it (ClientEntityInteract).
  defp talk(%{clients: [leader | others]} = run, id) do
    [unit | _] = alive(present(run, id, 1), id)

    interact =
      PacketWriter.new()
      |> PacketWriter.write_uint32(unit.entity.guid)
      |> PacketWriter.write_bits(@talk, 7)
      |> PacketWriter.to_binary()

    leader =
      leader
      |> GroupRun.move(unit.entity.position)
      |> TestClient.send_packet(:client_entity_interact, interact)

    %{run | clients: [leader | others]}
  end

  # The leader uses each of the `n` units of `ids`, and `objective` counts every use; then it is done.
  defp use_all(run, ids, objective, n) do
    run = run |> status(objective, :active) |> present(ids, n)

    run
    |> alive(ids)
    |> Enum.reduce(run, &use_counted(&2, &1, objective))
    |> status(objective, :succeeded)
  end

  defp use_counted(run, unit, objective) do
    before = progress(run, objective)
    counted? = fn -> progress(run, objective) > before end
    use_unit(run, unit, counted?, "#{objective} counts the use of #{unit.entity.creature_id}")
  end

  # The leader walks up to a unit and uses it (ClientActivateUnitCast): a cast, which a strike nearby may interrupt; a
  # player presses again.
  defp use_unit(run, unit, done?, what, tries \\ 3)
  defp use_unit(run, _unit, _done?, what, 0), do: stuck(run, what)

  defp use_unit(run, unit, done?, what, tries) do
    kill(run, run.foes)
    [leader | others] = run.clients
    cast = rem(System.unique_integer([:positive]), 0x7FFF_FFFF)

    leader =
      leader
      |> GroupRun.move(unit.entity.position)
      |> TestClient.clear()
      |> TestClient.send_packet(
        :client_activate_unit_cast,
        <<cast::little-32, unit.entity.guid::little-32>>
      )
      |> play_cast(done?, 30, [])

    run = %{run | clients: [leader | others]}
    if done?.(), do: run, else: use_unit(run, unit, done?, what, tries - 1)
  end

  # Until the use is done, for as long as a cast and its game take (`rounds` of half a second). A spell that opens a
  # small game on the client (cast method 5) is answered as the client does (ClientSpellClientSideInteraction): 3 when
  # it starts, 1 when it is won.
  defp play_cast(client, _done?, 0, _answered), do: client

  defp play_cast(client, done?, rounds, answered) do
    {client, packets} = TestClient.collect(client, 500)

    games =
      for {:server_spell_start, <<id::little-32, spell::little-32, _::binary>>} <- packets,
          id not in answered,
          {:ok, spell4} = BezgelorData.Store.get(:spells, Bitwise.band(spell, 0x3FFFF)),
          BezgelorWorld.Spell.CastMethod.of(spell4) == 5,
          do: id

    client =
      for id <- games, response <- [3, 1], reduce: client, do: (c -> answer(c, id, response))

    if done?.(), do: client, else: play_cast(client, done?, rounds - 1, games ++ answered)
  end

  defp answer(client, cast_id, response) do
    payload =
      PacketWriter.new()
      |> PacketWriter.write_bits(cast_id, 32)
      |> PacketWriter.write_bits(response, 3)
      |> PacketWriter.write_bits(0, 32)
      |> PacketWriter.flush_bits()
      |> PacketWriter.to_binary()

    TestClient.send_packet(client, :client_spell_client_side_interaction, payload)
  end

  # The creatures of `ids` are killed as they come, until `objective` is done.
  defp hunt(run, ids, objective, seconds \\ 30) do
    run
    |> status(objective, :active)
    |> hunt_until(ids, objective, now() + seconds * 1_000)
  end

  defp hunt_until(run, ids, objective, deadline) do
    kill(run, ids)

    cond do
      objective(run, objective).status == :succeeded -> run
      now() > deadline -> stuck(run, "#{objective} done by killing #{inspect(ids)}")
      true -> run |> listen(200) |> hunt_until(ids, objective, deadline)
    end
  end

  defp kill(run, ids), do: for(c <- alive(run, ids), do: strike(run, c, @blow))

  defp strike(run, creature, amount),
    do: Instance.damage_creature(run.zone, creature.entity.guid, hd(run.players), amount)

  # The second player dies and wakes at the Holo-Crypt, the one offer of the dialog that keeps them in the run: their
  # client is sent to `place`, where the group is, and loads there.
  defp die_and_wake(%{clients: [leader, member]} = run, place) do
    member = member |> TestClient.clear() |> GroupRun.chat("!death kill")
    {member, _} = TestClient.expect(member, :server_resurrection_show, 10_000)
    # (the countdown before the choice)
    Process.sleep(1_200)

    accept =
      PacketWriter.new()
      |> PacketWriter.write_uint32(0)
      |> PacketWriter.write_bits(Death.flag(:holocrypt), 7)
      |> PacketWriter.write_bits(0, 32)
      |> PacketWriter.to_binary()

    member =
      member
      |> TestClient.clear()
      |> TestClient.send_packet(:client_resurrect_accept, accept)
      |> reload(run.world)

    run = same_players(%{run | clients: [leader, member]})
    second = List.last(run.players)
    await(run, fn -> near?(run, second, place) end, "the dead one wakes at #{inspect(place)}")
    await(run, fn -> members(run) == 2 end, "the dead one is in the event again")
    run
  end

  # The event takes both to another part of the world: each client is sent there and loads.
  defp travel(run) do
    run = same_players(%{run | clients: Enum.map(run.clients, &reload(&1, run.world))})
    await(run, fn -> members(run) == 2 end, "both in the event after the way")
    run
  end

  # A player's unit has its other id after a world change (`EntityId.next_player/1`).
  defp same_players(run),
    do: %{run | players: Enum.map(run.players, &(&1 |> EntityId.character_id() |> EntityId.player()))}

  defp reload(client, world) do
    {client, ^world} = GroupRun.change_world(client)
    {client, _} = TestClient.expect(client, :server_instance_settings)
    GroupRun.loaded(client)
  end

  # Both clients take what the server sends them for `ms`.
  defp listen(run, ms) do
    clients =
      for client <- run.clients,
          do: client |> TestClient.collect(ms) |> elem(0) |> TestClient.clear()

    %{run | clients: clients}
  end

  # -- what the zone says ------------------------------------------------------------------------------------------

  defp alive(run, ids), do: GroupRun.alive(run.zone, ids)

  defp present(run, ids, n) do
    await(run, fn -> length(alive(run, ids)) == n end, "#{n} of #{inspect(ids)}")
    run
  end

  defp status(run, id, wanted) do
    await(run, fn -> match?(%{status: ^wanted}, objective(run, id)) end, "#{id} #{wanted}")
    run
  end

  defp members(run), do: GroupRun.public_event(run.zone, run.event).members

  defp objective(run, id),
    do: Enum.find(GroupRun.public_event(run.zone, run.event).objective_states, &(&1.id == id))

  # How far an objective is: {done?, count}.
  defp progress(run, id) do
    o = objective(run, id)
    {if(o.status == :succeeded, do: 1, else: 0), o.count}
  end

  defp gate_open?(run) do
    [gate] = alive(run, @gate)
    {12, 2, 4} in ServerEntityCreate.from_creature(gate).stats
  end

  defp near?(run, player, {x, _, z}) do
    case Instance.get_entity(run.zone, player) do
      {:ok, %{position: {px, _, pz}}} -> abs(px - x) < 2 and abs(pz - z) < 2
      _ -> false
    end
  end

  defp wl(id) do
    {:ok, w} = BezgelorData.get_world_location(id)
    {w.position0 / 1, w.position1 / 1, w.position2 / 1}
  end

  defp now, do: System.monotonic_time(:millisecond)

  defp await(run, fun, what, seconds \\ 15),
    do: await_until(run, fun, what, now() + seconds * 1_000)

  defp await_until(run, fun, what, deadline) do
    cond do
      fun.() -> :ok
      now() > deadline -> stuck(run, what)
      true -> Process.sleep(100) && await_until(run, fun, what, deadline)
    end
  end

  # The run does not go on: where it is, and what else was wrong on the way.
  defp stuck(run, what) do
    open =
      for %{status: :active} = o <- GroupRun.public_event(run.zone, run.event).objective_states,
          do: {o.id, o.count}

    flunk("""
    the run of world #{run.world} does not go on: waited for #{what}
    open objectives {id, count}: #{inspect(open)}
    creatures brought in at another level than #{@level}, {creature, level}: #{inspect(off_level(run))}
    script errors: #{inspect(script_errors(run.zone), limit: 5)}
    """)
  end
end
