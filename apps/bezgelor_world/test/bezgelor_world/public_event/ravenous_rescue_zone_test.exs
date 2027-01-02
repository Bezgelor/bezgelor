defmodule BezgelorWorld.PublicEvent.RavenousRescueZoneTest.Placer do
  @moduledoc false
  use BezgelorWorld.Script

  @impl true
  def on_signal(:place, {creature_id, position}, _ctx),
    do: [{:spawn, creature_id, position, tag: :placed}]

  # The script's own way to take a citizen's last health: nobody killed them.
  def on_signal(:lose, guids, _ctx), do: for(guid <- guids, do: {:set_health, guid, 0})

  def on_signal(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.PublicEvent.RavenousRescueZoneTest do
  @moduledoc """
  A Ravenous Rescue (221, Celestion) in a real zone instance with its own definition, from its start to its end: the
  Ravenous the captures have in the streets, the nine waves, the three named Ravenous, the citizens who are to be kept
  alive, the reward of the first group that wins it, who comes late, the loss and the next run. The event could not be
  won before: its step "Kill the Ravenous" named a creature at peace with everybody (52374), and nobody could score a
  kill.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.{CombatCase, PublicEvent}
  alias BezgelorWorld.PublicEvent.{Definitions, Rewards}
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Scripts.RavenousRescue

  @moduletag timeout: 240_000

  @event 221
  @prepare 1115
  @hold 815
  @citizens 811
  @ravenous 813
  @named [1697, 1698, 1699]
  @credits 1
  @level 13
  # The Warrior's Kick (what stands in front, 7 m) and Atomic Surge (everything within 12 m).
  @kick 38_017
  @atomic_surge 18_578
  # Inside the event's area, a street away from the citizens, the gates and every way between them.
  @aside {3342.2, -839.1, -2239.0}
  @gate_lines [348_857, 348_858, 348_860]

  setup do
    id = 922_100_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    zone =
      start_zone(
        public_events: [Definitions.get(@event)],
        scripts: [
          {:public_event, @event, RavenousRescue, nil},
          {:map, :all, __MODULE__.Placer, nil}
        ]
      )

    player =
      enter(zone, connection(),
        id: id,
        position: @aside,
        health: 100_000_000,
        character: [level: @level]
      )

    await_packet(:server_public_event_start, 4_000)

    # The next wave comes when the test says so; the second-by-second walk and hits go on by themselves.
    hold_timers(zone, script(zone, "RavenousRescue").id, 30_000)

    {:ok, zone: zone, player: player, id: id}
  end

  # -- reading the zone -------------------------------------------------------------------------

  defp state({world_id, instance_id}),
    do: Instance.via_tuple(world_id, instance_id) |> GenServer.whereis() |> :sys.get_state()

  defp event(zone), do: state(zone).public_events.events[@event]

  defp objective(zone, id), do: event(zone).objectives[id]

  # The event's living units of an objective (nil: the Ravenous that come to the gates).
  defp units(zone, objective_id) do
    case event(zone) do
      nil -> []
      event -> for {guid, %{objective: ^objective_id}} <- event.units, do: guid
    end
  end

  # The Ravenous the captures have in the streets of District Falls, stood where they are in the real Celestion.
  defp captured(zone) do
    {:ok, %{creature_spawns: spawns}} = BezgelorData.Store.get_creature_spawns(51)

    %{credit: %{@ravenous => %{kill: kinds}}, anchor: anchor, radius: radius} =
      Definitions.get(@event)

    here =
      for %{creature_id: id, position: [x, y, z]} <- spawns,
          id in kinds,
          distance({x, y, z}, anchor) < radius,
          do: {id, {x, y, z}}

    for place <- here, do: :ok = trigger(zone, "Placer", :on_signal, [:place, place])
    waves = event(zone).units

    standing = fn ->
      for id <- Enum.uniq(kinds),
          c <- creatures_of(zone, id, anchor, radius),
          not Map.has_key?(waves, c.entity.guid),
          do: c.entity.guid
    end

    assert eventually(fn -> length(standing.()) == length(here) end, 3_000)
    standing.()
  end

  defp health(zone, guid), do: state(zone).zone_creatures.creatures[guid].entity.health

  defp await_status(zone, id, status, ms \\ 5_000) do
    eventually(fn -> objective(zone, id).status == status end, ms) ||
      flunk(
        "objective #{id} is #{inspect(Map.take(objective(zone, id), [:status, :count]))}, not #{status}"
      )
  end

  defp await_units(zone, objective_id, n) do
    eventually(fn -> length(units(zone, objective_id)) == n end, 5_000) ||
      flunk("#{length(units(zone, objective_id))} units of #{inspect(objective_id)}, not #{n}")

    units(zone, objective_id)
  end

  defp finished(zone),
    do: zone |> activity(:public_events) |> Map.fetch!(:finished) |> Enum.find(&(&1.id == @event))

  defp money(id), do: get_in(MemoryStore.dump(id), [:currency, @credits]) || 0

  # A timed objective's start is set back: the time has passed.
  defp pass_time({world_id, instance_id}, objective_id, ms) do
    path = [
      Access.key!(:public_events),
      Access.key!(:events),
      @event,
      Access.key!(:objectives),
      objective_id
    ]

    Instance.via_tuple(world_id, instance_id)
    |> GenServer.whereis()
    |> :sys.replace_state(fn state ->
      update_in(state, path, &%{&1 | activated_at: &1.activated_at - ms})
    end)
  end

  # The five minutes between two runs are over.
  defp end_rest({world_id, instance_id}) do
    Instance.via_tuple(world_id, instance_id)
    |> GenServer.whereis()
    |> :sys.replace_state(fn state ->
      update_in(
        state,
        [Access.key!(:public_events), Access.key!(:cooldowns)],
        &Map.delete(&1, @event)
      )
    end)
  end

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) ** 2 + (y1 - y2) ** 2 + (z1 - z2) ** 2)

  defp walking?(zone, guid), do: Map.get(state(zone).zone_creatures.creatures[guid], :move) != nil

  defp kill(zone, player, guids),
    do: for(guid <- guids, do: damage(zone, guid, player, 100_000_000))

  # A Warrior of the event's level two metres from `position`, facing it. Each cast has its own: the abilities rest.
  defp fighter(zone, faction, position) do
    id = 922_500_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    aside = connection(spawn_link(fn -> Process.sleep(:infinity) end))

    guid =
      enter(zone, aside,
        id: id,
        position: before(position),
        health: 100_000,
        luck: false,
        character: [level: @level, faction_id: faction]
      )

    stand_before(zone, {guid, id}, position)
    assert eventually(fn -> Map.has_key?(event(zone).members, guid) end, 3_000)
    {guid, id}
  end

  defp stand_before(zone, {guid, _id}, position),
    do: Instance.player_moved(zone, guid, before(position), {0.0, 0.0, 0.0})

  defp before({x, y, z}) do
    {dx, _, dz} = CombatCase.ahead({0.0, 0.0, 0.0}, 0.0, 2.0)
    {x - dx, y, z - dz}
  end

  defp cast(zone, {guid, _id}, ability, target) do
    Instance.cast_spell(zone, guid, %{
      spell4_base_id: ability,
      tier: 1,
      target_id: target,
      client_cast_id: 1
    })
  end

  defp contribution(zone, {_guid, id}), do: PublicEvent.contribution(event(zone), id)

  # Where a unit is now: of one that walks, the state holds the end of its way.
  defp at(zone, guid), do: Instance.get_creature(zone, guid).entity.position

  defp open_the_gates(zone) do
    pass_time(zone, @prepare, 120_000)
    await_status(zone, @hold, :active)
    await_units(zone, @citizens, 8)
  end

  # -- the tests --------------------------------------------------------------------------------

  test "played to its end the event is won, and the first group that finishes it gets its reward",
       %{zone: zone, player: player, id: id} do
    # The preparation: the few Ravenous that are inside already, the zone's own nine, count from the first kill on.
    assert objective(zone, @ravenous).status == :active
    assert units(zone, @citizens) == []
    few = captured(zone)
    assert length(few) == 9
    kill(zone, player, few)
    assert eventually(fn -> objective(zone, @ravenous).count == 9 end, 3_000)

    # Eight citizens to protect; the tracker's number is the citizens alive.
    citizens = open_the_gates(zone)
    assert %{status: :active, count: 8} = objective(zone, @citizens)

    for wave <- 1..RavenousRescue.waves() do
      if wave > 1, do: :ok = trigger(zone, "RavenousRescue", :on_timer, [:wave, wave])
      attackers = await_units(zone, nil, 2)

      if named = RavenousRescue.bosses()[wave] do
        await_status(zone, named, :active)
        kill(zone, player, await_units(zone, named, 1))
        await_status(zone, named, :succeeded)
      end

      kill(zone, player, attackers)

      assert eventually(fn -> objective(zone, @ravenous).count == 9 + 2 * wave end, 3_000),
             "wave #{wave}: #{inspect(Map.take(objective(zone, @ravenous), [:status, :count, :dynamic_max]))}"
    end

    # Every Ravenous is dead, the citizens stand, and the city still has to be held until the time is up.
    assert objective(zone, @ravenous).status == :succeeded
    assert Enum.map(@named, &objective(zone, &1).status) == [:succeeded, :succeeded, :succeeded]
    assert Enum.sort(units(zone, @citizens)) == Enum.sort(citizens)
    assert finished(zone) == nil

    # The ordinary reward of a gold public event at the player's level, experience and credits.
    {xp, credits} = Rewards.quest_like(5, state(zone).entities[player].level)
    assert xp > 0 and credits > 0
    before = money(id)
    pass_time(zone, @hold, 600_000)
    await_packet(:server_public_event_end, 5_000)
    await_packet(:server_experience_gained, 5_000)

    assert %{status: :success, medals: medals} = eventually(fn -> finished(zone) end, 3_000)
    assert medals[id] == 3

    assert eventually(fn -> money(id) - before == credits end, 3_000),
           "paid #{money(id) - before}, not #{credits}"

    # The citizens the event brought leave with it.
    assert for(
             id <- 33_179..33_182,
             c <- creatures_of(zone, id, @aside),
             c.ai.state != :dead,
             not Map.get(c, :despawned, false),
             do: c
           ) == []

    assert script_errors(zone) == []
  end

  test "each wave is announced by the gate it comes through", %{zone: zone} do
    open_the_gates(zone)
    assert gate_line() == 348_857

    for {wave, line} <- [{2, 348_858}, {3, 348_860}, {4, 348_857}] do
      :ok = trigger(zone, "RavenousRescue", :on_timer, [:wave, wave])
      assert gate_line() == line
    end

    assert script_errors(zone) == []
  end

  test "the Ravenous of the waves go for the citizens; the named ones, a group's fight, hold their gate",
       %{zone: zone} do
    open_the_gates(zone)
    :ok = trigger(zone, "RavenousRescue", :on_timer, [:wave, 4])
    [berserker] = await_units(zone, hd(@named), 1)
    street = captured(zone)
    :ok = trigger(zone, "RavenousRescue", :on_timer, [:tick, nil])

    assert eventually(fn -> Enum.all?(units(zone, nil), &walking?(zone, &1)) end, 3_000)
    refute walking?(zone, berserker)
    # Those of the streets are the zone's own and stay there.
    refute Enum.any?(street, &walking?(zone, &1))
    assert script_errors(zone) == []
  end

  test "who comes in the middle joins the run as it stands and is paid by their own part, once",
       %{zone: zone, player: player} do
    open_the_gates(zone)
    kill(zone, player, await_units(zone, nil, 2))

    late = 922_900_000 + System.unique_integer([:positive])
    MemoryStore.reset(late)
    on_exit(fn -> MemoryStore.reset(late) end)
    aside = connection(spawn_link(fn -> Process.sleep(:infinity) end))

    guid =
      enter(zone, aside,
        id: late,
        position: @aside,
        health: 100_000_000,
        character: [level: @level]
      )

    assert eventually(fn -> Map.has_key?(event(zone).members, guid) end, 3_000)

    # The run goes on: nothing starts anew for them.
    assert objective(zone, @ravenous).count == 2
    assert objective(zone, @citizens).count == 8

    # They kill one wave of two, each in two blows: 50 points for the first half of its health, 20 for the kill. (The
    # last blow itself gives no points for its damage.)
    :ok = trigger(zone, "RavenousRescue", :on_timer, [:wave, 2])
    wave = await_units(zone, nil, 2)
    for ravenous <- wave, do: damage(zone, ravenous, guid, div(health(zone, ravenous) + 1, 2))
    kill(zone, guid, wave)
    assert eventually(fn -> objective(zone, @ravenous).count == 4 end, 3_000)

    {_xp, credits} = Rewards.quest_like(5, state(zone).entities[guid].level)
    before = money(late)
    pass_time(zone, @hold, 600_000)

    assert %{status: :success, medals: %{^late => 3}} =
             eventually(fn -> finished(zone) end, 5_000)

    assert eventually(fn -> money(late) - before == credits end, 3_000)

    # The event rests, though both still stand in its area, and pays nobody a second time.
    refute eventually(fn -> event(zone) != nil or money(late) - before != credits end, 2_500)
    assert script_errors(zone) == []
  end

  test "left alone, the Ravenous walk to the citizens and kill them: with four left the event is lost and pays nothing",
       %{zone: zone, id: id} do
    citizens = open_the_gates(zone)
    whole = Map.new(citizens, &{&1, health(zone, &1)})

    # They come on foot from the gate, and hurt somebody.
    assert eventually(
             fn -> Enum.any?(units(zone, @citizens), &(health(zone, &1) < whole[&1])) end,
             60_000
           ),
           "no citizen was hurt: #{inspect(Enum.map(units(zone, nil), &state(zone).zone_creatures.creatures[&1].entity.position))}"

    # A citizen the Ravenous kill is lost, though no player and no creature is named as the killer.
    # The rest of the second-by-second hits, without the waiting.
    assert eventually(
             fn ->
               if script(zone, "RavenousRescue"),
                 do: trigger(zone, "RavenousRescue", :on_timer, [:tick, nil])

               finished(zone)
             end,
             90_000
           ),
           "the event did not end: #{inspect(public_events(zone))}"

    await_packet(:server_public_event_end, 5_000)
    assert %{status: :failure, objectives: %{@citizens => 4}} = finished(zone)
    assert money(id) == 0

    # After its rest it starts again for whoever is there, from the beginning.
    assert event(zone) == nil
    end_rest(zone)
    assert eventually(fn -> event(zone) end, 5_000)
    assert units(zone, nil) == []
    assert %{status: :active, count: 0} = objective(zone, @ravenous)
    assert %{status: :active} = objective(zone, @prepare)
    assert units(zone, @citizens) == []
    assert script_errors(zone) == []
  end

  for {side, faction} <- [Dominion: 166, Exile: 167] do
    test "a #{side} player's own casts hurt the event's Ravenous and count for the player", %{
      zone: zone
    } do
      open_the_gates(zone)
      [ravenous | _] = await_units(zone, nil, 2)
      whole = health(zone, ravenous)

      # A cast is deflected now and then, and the Ravenous walks: three tries, each from where it is then.
      hit =
        Enum.find_value(1..3, fn _try ->
          fighter = fighter(zone, unquote(faction), at(zone, ravenous))
          # (it has walked on while the event took the player in)
          stand_before(zone, fighter, at(zone, ravenous))
          cast(zone, fighter, @kick, ravenous)
          eventually(fn -> health(zone, ravenous) < whole end, 2_000) && fighter
        end)

      assert hit, "three casts of a #{unquote(side)} player did not hurt the Ravenous"
      assert contribution(zone, hit) > 0
      assert script_errors(zone) == []
    end

    test "a #{side} player's casts never hurt a citizen, nor count for the player, whatever stands beside them",
         %{zone: zone, player: player} do
      [citizen | _] = citizens = open_the_gates(zone)
      # The first wave would come and hurt the citizens itself.
      kill(zone, player, await_units(zone, nil, 2))
      {x, y, z} = at(zone, citizen)

      for ability <- [@kick, @atomic_surge] do
        # A Ravenous right beside the citizen shows that the cast lands.
        :ok = trigger(zone, "Placer", :on_signal, [:place, {32_843, {x + 0.5, y, z}}])

        beside =
          eventually(
            fn ->
              Enum.find(
                creatures_of(zone, 32_843, {x, y, z}, 5.0),
                &(&1.entity.health == &1.entity.max_health)
              )
            end,
            3_000
          )

        assert beside
        whole = Map.new(citizens, &{&1, health(zone, &1)})

        landed =
          Enum.find_value(1..3, fn _try ->
            fighter = fighter(zone, unquote(faction), {x, y, z})
            # Aimed at the citizen: the area takes in both.
            cast(zone, fighter, ability, citizen)

            eventually(fn -> health(zone, beside.entity.guid) < beside.entity.health end, 2_000) &&
              fighter
          end)

        assert landed, "ability #{ability} of a #{unquote(side)} player hit nothing"
        assert Map.new(citizens, &{&1, health(zone, &1)}) == whole, "ability #{ability}"
        assert contribution(zone, landed) == 0
        damage(zone, beside.entity.guid, player, 100_000_000)
      end

      assert %{status: :active, count: 8} = objective(zone, @citizens)
      assert Enum.sort(units(zone, @citizens)) == Enum.sort(citizens)
      assert script_errors(zone) == []
    end
  end

  test "the citizens can lose three of their number and the event is still won", %{
    zone: zone,
    player: player
  } do
    [a, b, c | _] = open_the_gates(zone)
    kill(zone, player, units(zone, nil))
    :ok = trigger(zone, "Placer", :on_signal, [:lose, [a, b, c]])

    assert eventually(fn -> objective(zone, @citizens).count == 5 end, 3_000)
    assert objective(zone, @citizens).status == :active

    # Nothing optional was done, and not every Ravenous was killed: the five citizens decide it.
    pass_time(zone, @hold, 600_000)
    await_packet(:server_public_event_end, 5_000)
    assert %{status: :success} = eventually(fn -> finished(zone) end, 3_000)
    assert script_errors(zone) == []
  end

  # The next line the game speaks to the player that is one of the three gates'.
  defp gate_line do
    data = await_packet(:server_story_text_unit, 5_000)
    {:ok, line, _} = PacketReader.read_bits(PacketReader.new(data), 32)
    if line in @gate_lines, do: line, else: gate_line()
  end
end
