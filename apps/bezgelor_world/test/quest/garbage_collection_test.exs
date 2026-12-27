defmodule BezgelorWorld.Quest.GarbageCollectionTest do
  @moduledoc """
  "Rig dead Corrupted Cankertails to explode" (Garbage Collection, 7669 for the Dominion, 8059 for the Exiles; GitHub
  #923, report 3574). A player finished it by killing living ones. The giver asks for more: "Kill scrab and inject
  their corpses with this." A kill leaves the body (Creature2 39225, `BezgelorWorld.Scripts.RiggedCankertails`) and the body
  is rigged with its own activate spell (41350 "Planting Explosives", a ClientSideInteraction).
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorWorld.CombatCase, only: [spawn_creature: 3, zone_state: 1]

  alias BezgelorCore.EntityId
  alias BezgelorProtocol.{CreatureView, PacketReader}
  alias BezgelorWorld.Group.Manager
  alias BezgelorWorld.Loot.Seed
  alias BezgelorWorld.Quest.{Info, MemoryStore, ObjectiveRules, Relations}
  alias BezgelorWorld.Scripts.RiggedCankertails
  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.Loot

  @moduletag timeout: 600_000

  @living 37_965
  @body 39_225
  # The smaller dead ones that lie about the battlefield.
  @lying 39_197
  @planting 41_350
  @blast 41_355
  # The invisible unit that carries the pieces of a blast.
  @carrier 44_309
  @accepted 1
  @achieved 2
  @completed 3
  @goal 14

  @dominion 166
  @exile 167

  # {quest, objective, faction}
  @quests [{7669, 14_394, @dominion}, {8059, 14_584, @exile}]

  setup do
    id = 77_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    {:ok, id: id}
  end

  describe "the rules" do
    test "the use of a body counts, the kill of a living one does not" do
      for {quest, id, _faction} <- @quests do
        {:ok, info} = Info.get(quest)
        assert [%{id: ^id, count: @goal} = step] = info.objectives

        for unit <- [@living, @body, @lying],
            do:
              refute(
                ObjectiveRules.matches?(step, {:kill, unit}, Relations.target_groups(unit)),
                "a kill of #{unit}"
              )

        for unit <- [@body, @lying],
            do:
              assert(
                ObjectiveRules.matches?(step, {:activate, unit}, Relations.target_groups(unit)),
                "a use of #{unit}"
              )

        # A rigged one is spent.
        refute ObjectiveRules.keeps_unit?(step)
      end
    end

    test "the body lies longer than any ordinary corpse" do
      assert RiggedCankertails.body_ms() >= 60_000
    end
  end

  for {quest, _objective, faction} <- @quests do
    describe "#{quest}" do
      test "a kill counts nothing and leaves a body, which counts once and is gone", %{id: id} do
        save(id, unquote(quest), [8])
        {zone, guid} = play(id, unquote(faction))
        living = scrab(zone, {4.0, 0.0, 0.0})

        kill(zone, guid, living)
        assert body = await_body(zone, guid)
        # The count a player already has stays.
        assert progress(id, unquote(quest)) == [8]
        assert distance(body.entity.position, {4.0, 0.0, 0.0}) < 1.0

        rig(zone, guid, id, unquote(quest), body)
        assert progress(id, unquote(quest)) == [9]

        assert eventually(fn -> out_of_view?(zone, guid, body.entity.guid) end, 5_000)
        assert script_errors(zone) == []
      end
    end
  end

  test "both members of a group rig a body of the same kill, also the one who did not fight", %{
    id: id
  } do
    other = id + 1_000_000
    on_exit(fn -> MemoryStore.reset(other) end)
    for player <- [id, other], do: save(player, 7669, [0])
    zone = field()
    sent = start_supervised!({Agent, fn -> MapSet.new() end})
    first = join(zone, id, @dominion, noting(sent, id))
    second = join(zone, other, @dominion, noting(sent, other))
    group([id, other])

    kill(zone, first, scrab(zone, {4.0, 0.0, 0.0}))
    members = [{first, id}, {second, other}]

    # Neither moves: the body is sent to the client of the one it is for as it comes.
    laid =
      for {guid, player} <- members do
        %{entity: %{guid: unit}} = body = await_body(zone, guid)
        assert eventually(fn -> sent?(sent, player, unit) end, 1_000), "#{player} is not sent it"
        {guid, player, body}
      end

    # One each, not one more.
    Process.sleep(1_000)
    units = for {_, _, %{entity: %{guid: unit}}} <- laid, do: unit
    assert zone |> bodies() |> Enum.map(& &1.entity.guid) |> Enum.sort() == Enum.sort(units)

    for {guid, player, body} <- laid, do: rig(zone, guid, player, 7669, body)

    # The other's body is sent to neither, also not as they walk to their own.
    for {_, player, _} <- laid, {_, owner, %{entity: %{guid: unit}}} <- laid, player != owner do
      refute sent?(sent, player, unit), "#{player} is sent the body of #{owner}"
    end

    assert progress(id, 7669) == [1]
    assert progress(other, 7669) == [1]

    # Each blows up, for its own player.
    for {guid, _, %{entity: %{guid: unit}}} <- laid do
      assert_action(zone, {:cast, ^unit, @blast, ^unit, _})
      assert_action(zone, {:spawn, @carrier, _, %{tag: {:pieces, ^unit}, only_for: ^guid}})
    end

    assert eventually(fn -> bodies(zone) == [] end, 6_000)
    assert script_errors(zone) == []
  end

  test "the blast of a killed one's body hurts its owner, not the member beside it who does not see it", %{id: id} do
    other = id + 1_000_000
    on_exit(fn -> MemoryStore.reset(other) end)
    for player <- [id, other], do: save(player, 7669, [0])
    zone = field()
    first = join(zone, id, @dominion)
    second = join(zone, other, @dominion)
    group([id, other])

    kill(zone, first, scrab(zone, {4.0, 0.0, 0.0}))
    body = await_body(zone, first)
    await_body(zone, second)
    # Both stand at the place, the second with the own body still to rig.
    move(zone, second, beside(body.entity.position))
    [before_first, before_second] = for guid <- [first, second], do: health(zone, guid)

    rig(zone, first, id, 7669, body)
    assert eventually(fn -> health(zone, first) < before_first end, 5_000), "the blast hit nobody"
    assert eventually(fn -> out_of_view?(zone, first, body.entity.guid) end, 5_000)
    assert health(zone, second) == before_second
    assert length(bodies(zone)) == 1
    assert script_errors(zone) == []
  end

  test "no body for a player without the step, or one who has all fourteen", %{id: id} do
    {zone, guid} = play(id, @dominion)
    kill(zone, guid, scrab(zone, {4.0, 0.0, 0.0}))

    done = id + 1_000_000
    on_exit(fn -> MemoryStore.reset(done) end)

    MemoryStore.save_quest(done, %{
      id: 7669,
      state: @achieved,
      flags: 2,
      objectives: [@goal],
      reset: nil
    })

    second = join(zone, done, @dominion)
    kill(zone, second, scrab(zone, {-4.0, 0.0, 0.0}))

    Process.sleep(RiggedCankertails.turn_ms() + 1_000)
    assert bodies(zone) == []
    # Their corpses lie there as any other's.
    assert length(creatures_of(zone, @living, {0.0, 0.0, 0.0}, 10.0)) == 2
  end

  test "the body takes the corpse's place, and the loot stays as it is", %{id: id} do
    save(id, 7669, [0])
    {zone, guid} = play(id, @dominion)
    on_exit(&Seed.clear/0)

    # What a kill drops is rolled: kills with the loot seeds 1, 2, 3 ... until one drops something.
    {living, kills} =
      Enum.reduce_while(1..80, nil, fn seed, _ ->
        Seed.put!(seed)
        living = scrab(zone, {4.0, 0.0, 0.0})
        kill(zone, guid, living)
        if drops(zone) == [], do: {:cont, {nil, seed}}, else: {:halt, {living, seed}}
      end)

    assert living, "#{kills} kills dropped nothing"
    drops = drops(zone)

    # Every kill's body is there.
    assert eventually(fn -> length(bodies(zone)) == kills end, 8_000)
    assert eventually(fn -> creatures_of(zone, @living, {0.0, 0.0, 0.0}, 10.0) == [] end, 3_000)
    assert drops(zone) == drops
  end

  test "a body nobody rigs goes when its time is up", %{id: id} do
    save(id, 7669, [0])
    {zone, guid} = play(id, @dominion)
    living = scrab(zone, {4.0, 0.0, 0.0})
    kill(zone, guid, living)
    await_body(zone, guid)

    trigger(zone, "RiggedCankertails", :on_timer, [{:body, living}, nil])
    assert eventually(fn -> bodies(zone) == [] end, 3_000)
    assert progress(id, 7669) == [0]
  end

  # {quest, faction, giver, where the giver stands, the middle of the battlefield}
  for {quest, faction, giver, at, field} <- [
        {7669, @dominion, 38_705, {2766.8, -1007.7, 383.8}, {3200.0, -953.0, 430.0}},
        {8059, @exile, 40_166, {932.9, -924.5, 64.5}, {740.0, -925.0, 165.0}}
      ] do
    @quest quest
    @faction faction
    @giver giver
    @at at
    @field field

    test "#{quest} on foot from its giver over the battlefield to the call that takes it in", %{
      id: id
    } do
      zone =
        start_zone(
          world_id: 1061,
          instance_id: 880_000 + System.unique_integer([:positive]),
          scripts: [{:map, 1061, RiggedCankertails, nil}],
          load_timeout: 120_000
        )

      guid =
        enter(zone, connection(),
          id: id,
          position: beside(@at),
          health: 50_000_000,
          character: [level: 50, faction_id: @faction]
        )

      assert [giver | _] = creatures_of(zone, @giver, @at, 10.0)
      Instance.entity_interact(zone, guid, giver.entity.guid)
      Instance.quest_accept(zone, guid, @quest)

      assert eventually(fn -> state(id, @quest) == @accepted end, 3_000),
             "quest #{@quest} was not taken"

      # Five living ones: killed, then their bodies.
      living = Enum.take(near(zone, @living, @field), 5)
      assert length(living) == 5

      here =
        Enum.reduce(living, beside(@at), fn unit, from ->
          count = progress(id, @quest)
          target = Instance.get_creature(zone, unit.entity.guid)
          to = beside(target.entity.position)
          walk(zone, guid, from, to)
          assert {:ok, :killed, _} = damage(zone, unit.entity.guid, guid, 100_000_000)
          assert progress(id, @quest) == count
          body = await_body(zone, guid, target.entity.position)
          rig(zone, guid, id, @quest, body)
          beside(body.entity.position)
        end)

      # The rest with those that lie there.
      lying = Enum.take(near(zone, @lying, @field), @goal - 5)
      assert length(lying) == @goal - 5

      Enum.reduce(lying, here, fn unit, from ->
        to = beside(unit.entity.position)
        walk(zone, guid, from, to)
        rig(zone, guid, id, @quest, unit)
        to
      end)

      assert progress(id, @quest) == [@goal]
      assert state(id, @quest) == @achieved

      # "Report to ... via your datachron"
      Instance.quest_complete(zone, guid, @quest, 0, true)

      assert eventually(fn -> state(id, @quest) == @completed end, 3_000),
             "quest #{@quest} was not taken in"

      assert script_errors(zone) == []
    end
  end

  # -- steps ---------------------------------------------------------------------------------------------------

  defp play(id, faction) do
    zone = field()
    {zone, join(zone, id, faction)}
  end

  # An empty zone with Southern Grimvault's script.
  defp field do
    world = 960_000 + System.unique_integer([:positive])
    start_zone(world_id: world, scripts: [{:map, world, RiggedCankertails, nil}])
  end

  # (without luck: a blast that is deflected hurts nobody)
  defp join(zone, id, faction, connection \\ connection()),
    do:
      enter(zone, connection,
        id: id,
        health: 1_000_000,
        luck: false,
        character: [level: 50, faction_id: faction]
      )

  # A connection that notes in `sent` which units its client is sent, as `{player, unit}`, and passes everything on.
  defp noting(sent, player) do
    test = self()
    connection(spawn_link(fn -> note(sent, player, test) end))
  end

  defp note(sent, player, test) do
    receive do
      {:sent, :server_entity_create, packet, _verdict} = msg ->
        %{guid: unit} = SpellPacketDecode.entity_create(packet)
        Agent.update(sent, &MapSet.put(&1, {player, unit}))
        send(test, msg)

      msg ->
        send(test, msg)
    end

    note(sent, player, test)
  end

  defp sent?(sent, player, unit), do: Agent.get(sent, &MapSet.member?(&1, {player, unit}))

  defp scrab({world, 1}, at),
    do: spawn_creature(world, at, creature_id: @living, level: 45, health: 1_000)

  defp kill(zone, guid, unit), do: assert({:ok, :killed, _} = damage(zone, unit, guid, 100_000))

  # The body the kill left for this player that is not rigged yet (one with a charge in it lies there until it blows up).
  defp await_body(zone, guid, at \\ {0.0, 0.0, 0.0}) do
    find = fn ->
      rigged = for {_, {:cast, unit, @blast, unit, _}} <- actions(zone), do: unit

      Enum.find(
        bodies(zone, at),
        &(CreatureView.shown_to?(&1, guid) and &1.entity.guid not in rigged and
            not hidden?(zone, guid, &1.entity.guid))
      )
    end

    body = eventually(find, RiggedCankertails.turn_ms() + 5_000)
    assert body, "the kill left no body"
    body
  end

  defp bodies(zone, at \\ {0.0, 0.0, 0.0}), do: creatures_of(zone, @body, at, 100.0)

  # The press opens the interaction of the unit's spell; the client answers that it started (3) and succeeded (1).
  defp rig(zone, guid, id, quest, %{entity: %{guid: unit, position: at}}, tries \\ 6) do
    [before] = progress(id, quest)
    move(zone, guid, beside(at))
    flush()
    Instance.activate_unit(zone, guid, unit)

    counted? =
      case planting_started(System.monotonic_time(:millisecond) + 1_500) do
        nil ->
          false

        cast_id ->
          Instance.client_side_interaction(zone, guid, cast_id, 3)
          Instance.client_side_interaction(zone, guid, cast_id, 1)
          eventually(fn -> progress(id, quest) == [before + 1] end, 5_000)
      end

    cond do
      counted? -> :ok
      # The global cooldown of the one before.
      tries > 1 -> rig(zone, guid, id, quest, %{entity: %{guid: unit, position: at}}, tries - 1)
      true -> flunk("rigging #{unit} at #{inspect(at)} counts nothing for #{quest}")
    end
  end

  # ServerSpellStart: the cast's id (32 bits), then the Spell4 id (18).
  defp planting_started(deadline) do
    receive do
      {:sent, :server_spell_start, packet, _verdict} ->
        {:ok, cast_id, reader} = PacketReader.read_uint32(PacketReader.new(packet))
        {:ok, spell, _} = PacketReader.read_bits(reader, 18)
        if spell == @planting, do: cast_id, else: planting_started(deadline)
    after
      max(deadline - System.monotonic_time(:millisecond), 0) -> nil
    end
  end

  defp flush do
    receive do
      _ -> flush()
    after
      0 -> :ok
    end
  end

  defp group([leader | _] = ids) do
    for id <- ids do
      Manager.player_online(id, %{
        name: "Rigger#{id}",
        faction: @dominion,
        race: 1,
        class: 1,
        sex: 0,
        level: 50,
        path: 0,
        guid: EntityId.player(id),
        connection: self(),
        world_id: 1061,
        world_zone_id: 2082,
        instance_id: 1,
        position: {0.0, 0.0, 0.0},
        health: 600,
        health_max: 600
      })
    end

    Manager.form_group(ids, leader)
    Manager.sync()
    assert Enum.sort(Manager.members(leader)) == Enum.sort(ids)

    on_exit(fn ->
      for id <- ids, do: Manager.player_offline(id)
      Manager.request(:leave, [leader, Manager.group_id(leader) || 0, true])
      Manager.sync()
    end)
  end

  defp out_of_view?(zone, guid, unit),
    do: Instance.get_creature(zone, unit) == nil or hidden?(zone, guid, unit)

  defp hidden?(zone, guid, unit), do: MapSet.member?(Instance.hidden_units(zone, guid), unit)

  defp health(zone, guid) do
    {:ok, entity} = Instance.get_entity(zone, guid)
    entity.health
  end

  defp drops(zone),
    do:
      zone
      |> zone_state()
      |> Loot.list()
      |> Map.fetch!(:drops)
      |> Enum.map(& &1.id)
      |> Enum.sort()

  # -- the player's quest --------------------------------------------------------------------------------------

  defp save(id, quest, objectives),
    do:
      MemoryStore.save_quest(id, %{
        id: quest,
        state: @accepted,
        flags: 2,
        objectives: objectives,
        reset: nil
      })

  defp saved(id, quest), do: id |> MemoryStore.dump() |> get_in([:quests, quest]) || %{}
  defp progress(id, quest), do: saved(id, quest)[:objectives]
  defp state(id, quest), do: saved(id, quest)[:state]

  # -- places --------------------------------------------------------------------------------------------------

  defp near(zone, creature, at),
    do:
      zone |> creatures_of(creature, at, 400.0) |> Enum.sort_by(&distance(&1.entity.position, at))

  defp beside({x, y, z}), do: {x + 2.0, y, z}

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) ** 2 + (y1 - y2) ** 2 + (z1 - z2) ** 2)

  defp move(zone, guid, position) do
    Instance.player_moved(zone, guid, position, nil)
    _ = Instance.info(zone)
    :ok
  end

  defp walk(zone, guid, {x1, y1, z1} = from, {x2, y2, z2} = to) do
    steps = max(ceil(distance(from, to) / 3.0), 1)

    for i <- 1..steps, f = i / steps do
      move(zone, guid, {x1 + (x2 - x1) * f, y1 + (y2 - y1) * f, z1 + (z2 - z1) * f})
    end

    :ok
  end
end
