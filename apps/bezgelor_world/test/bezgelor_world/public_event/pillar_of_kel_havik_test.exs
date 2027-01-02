defmodule BezgelorWorld.PublicEvent.PillarOfKelHavikTest do
  @moduledoc """
  The Pillar of Kel Havik (public event 817, Arcterra), played in its real zone from the Soulfrost Focus to the Soulfrost
  Phantasm by a player with Priming the Pillar (10413), the 15 minutes after it (event 851), and the next run. Before
  every press the client's own gates are asked (`BezgelorWorld.ClientGate`). And its places against the client's own.
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorWorld.ClientGate, only: [assert_offered: 3, offer: 3, refute_offered: 3]
  import BezgelorWorld.ShiphandHelpers, only: [enter_sturdy: 3, move: 3, objective: 3, wl: 1]

  alias BezgelorData.Store
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Faction
  alias BezgelorWorld.PublicEvent.Definitions
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Scripts.PillarOfKelHavik

  @moduletag timeout: 180_000

  @arcterra 3335
  @event 817
  @rest 851

  @powering_on 5135
  @echoes_step 4959
  @witches_step 4928
  @siphons_step 4958
  @phantasm_step 4929
  @stabilized 5019

  @focus 71_326
  @siphon 71_327
  @pillar 72_536
  @echoes [71_241, 71_242, 71_243, 71_244, 71_245]
  @phantasm 71_284
  # Each witch and the marker of her pod
  @witches %{71_250 => 50_543, 71_251 => 50_544}

  @priming_the_pillar 10_413

  setup do
    id = 83_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    {:ok, id: id}
  end

  # Arcterra with the two events and the scripts the registry binds to them.
  defp arcterra do
    scripts =
      for {type, id} <- [creature: @focus, public_event: @event, public_event: @rest],
          {module, args} <- Registry.lookup(type, id),
          do: {type, [id], module, args}

    start_zone(
      world_id: @arcterra,
      instance_id: 910_000 + System.unique_integer([:positive]),
      scripts: scripts,
      public_events: [Definitions.get(@event), Definitions.get(@rest)]
    )
  end

  defp living(zone, creature) do
    for c <- creatures_of(zone, creature, Definitions.get(@event).anchor, 150.0),
        c.ai.state != :dead,
        do: c
  end

  defp kill(zone, guid, unit), do: damage(zone, unit.entity.guid, guid, 2_000_000_000)

  defp running?(zone, event), do: match?(%{^event => %{status: :active}}, public_events(zone))
  defp won?(zone), do: match?(%{@event => %{status: :success}}, public_events(zone))

  defp await(zone, event, id, status) do
    assert eventually(fn -> match?(%{status: ^status}, objective(zone, event, id)) end, 8_000),
           "objective #{id} is #{inspect(objective(zone, event, id))}, not #{status}"
  end

  # An objective's own time, over at once: it began that long ago.
  defp time_passes({world, instance}, event, id, ms) do
    :sys.replace_state(GenServer.whereis(Instance.via_tuple(world, instance)), fn state ->
      update_in(state.public_events.events[event].objectives[id], fn o ->
        assert %{status: :active, def: %{failure_ms: ^ms}} = o
        %{o | activated_at: o.activated_at - ms}
      end)
    end)
  end

  # ClientActivateUnitCast of a unit the client offers, with yes to the window its spell opens.
  defp press(zone, guid, unit) do
    move(zone, guid, beside(unit.entity.position))
    assert_offered(zone, guid, unit)
    collect_packets_for(50)
    Instance.activate_unit(zone, guid, unit.entity.guid, :cast, 1)

    {:ok, creature} = Store.get_creature_full(unit.entity.creature_id)

    spells =
      for i <- 0..3, id = Map.get(creature, :"spell4IdActivate0#{i}"), id not in [nil, 0], do: id

    answer(zone, guid, spells, System.monotonic_time(:millisecond) + 3_000)
  end

  defp answer(zone, guid, spells, deadline) do
    receive do
      {:sent, :server_spell_start, data, _} ->
        {:ok, cast_id, reader} = PacketReader.read_uint32(PacketReader.new(data))
        {:ok, spell, _} = PacketReader.read_bits(reader, 18)

        if spell in spells do
          Instance.client_side_interaction(zone, guid, cast_id, 3)
          Instance.client_side_interaction(zone, guid, cast_id, 1)
        else
          answer(zone, guid, spells, deadline)
        end
    after
      max(deadline - System.monotonic_time(:millisecond), 0) ->
        flunk("the use of #{inspect(spells)} cast nothing")
    end
  end

  defp beside({x, y, z}), do: {x + 2.0, y, z}

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) ** 2 + (y1 - y2) ** 2 + (z1 - z2) ** 2)

  defp flat({x1, _, z1}, {x2, _, z2}), do: :math.sqrt((x1 - x2) ** 2 + (z1 - z2) ** 2)

  # Where the event puts the units of an objective: its anchor and the offset of the spawn.
  defp places(objective) do
    %{anchor: {ax, ay, az}} = d = Definitions.get(@event)

    for %{offset: {x, y, z}} = spawn <- d.objective_spawns[objective],
        do: {spawn.creature_id, spawn.count, spawn.radius, {ax + x, ay + y, az + z}}
  end

  test "the Focus starts it, five steps win it, and the Pillar rests for 15 minutes", %{id: id} do
    MemoryStore.save_quest(id, %{
      id: @priming_the_pillar,
      state: 1,
      flags: 2,
      objectives: [1, 0, 0],
      reset: nil
    })

    zone = arcterra()
    guid = enter_sturdy(zone, connection(), id: id, position: wl(50_559), character: [level: 50])

    assert [focus] = living(zone, @focus)
    siphons = living(zone, @siphon)
    assert length(siphons) == 2
    for siphon <- siphons, do: refute_offered(zone, guid, siphon)
    for creature <- @echoes, do: assert(living(zone, creature) == [])
    refute running?(zone, @event)

    press(zone, guid, focus)
    await(zone, @event, @powering_on, :active)
    assert running?(zone, @event)
    refute_offered(zone, guid, focus)
    await(zone, @event, @echoes_step, :inactive)

    time_passes(zone, @event, @powering_on, 25_000)
    await(zone, @event, @echoes_step, :active)

    assert eventually(
             fn -> length(Enum.flat_map(@echoes, &living(zone, &1))) == 30 end,
             5_000
           )

    {first, [last | _]} = @echoes |> Enum.flat_map(&living(zone, &1)) |> Enum.split(24)
    for echo <- first, do: kill(zone, guid, echo)
    assert eventually(fn -> objective(zone, @event, @echoes_step).count == 24 end, 8_000)
    await(zone, @event, @echoes_step, :active)
    for {witch, _} <- @witches, do: assert(living(zone, witch) == [])

    kill(zone, guid, last)
    await(zone, @event, @witches_step, :active)

    witches =
      for {creature, marker} <- @witches do
        assert [witch] = eventually(fn -> present(living(zone, creature)) end, 5_000)
        assert flat(witch.ai.spawn_position, wl(marker)) < 1.0
        witch
      end

    for siphon <- siphons, do: refute_offered(zone, guid, siphon)
    for witch <- witches, do: kill(zone, guid, witch)
    await(zone, @event, @siphons_step, :active)

    [one, other] = siphons
    press(zone, guid, one)
    assert eventually(fn -> offer(zone, guid, one) != :offered end, 8_000)
    assert %{status: :active} = objective(zone, @event, @siphons_step)
    assert living(zone, @phantasm) == []
    press(zone, guid, other)
    await(zone, @event, @phantasm_step, :active)

    assert [phantasm] = eventually(fn -> present(living(zone, @phantasm)) end, 5_000)
    kill(zone, guid, phantasm)
    assert eventually(fn -> won?(zone) end, 8_000), inspect(public_events(zone)[@event])

    # Priming the Pillar: the Focus and the Phantasm counted, and it can be handed in (Achieved).
    quest = fn -> MemoryStore.dump(id).quests[@priming_the_pillar] end
    assert eventually(fn -> quest.().state == 2 end, 5_000), inspect(quest.())
    assert quest.().objectives == [1, 1, 1]

    # "... has been stabilized for now...": no use of the Focus, and a late press starts nothing.
    await(zone, @rest, @stabilized, :active)
    refute_offered(zone, guid, focus)

    trigger(zone, "PillarOfKelHavik", :on_activate, [%{guid: guid}, focus.entity, :activate])
    refute running?(zone, @event)

    time_passes(zone, @rest, @stabilized, 900_000)
    assert eventually(fn -> not running?(zone, @rest) end, 8_000)

    press(zone, guid, focus)
    assert eventually(fn -> running?(zone, @event) end, 8_000)
    assert script_errors(zone) == []
  end

  test "a run that was not won is followed by no rest" do
    for status <- [:active, :failure, :reset],
        do: assert(PillarOfKelHavik.Event.on_public_event_status(status, nil) == :ok)
  end

  test "its units stand at the client's own markers, in the event's area" do
    d = Definitions.get(@event)
    assert distance(d.anchor, wl(50_333)) < 0.1

    standing =
      for s <- BezgelorWorld.DesignedSpawns.for_world(@arcterra),
          s.creature_id in [@focus, @siphon, @pillar],
          do: {s.creature_id, List.to_tuple(s.position), s.quest_checklist_idx}

    for {creature, marker, idx} <- [
          {@focus, 51_284, nil},
          {@siphon, 50_561, 0},
          {@siphon, 50_560, 1},
          {@pillar, 51_283, nil}
        ] do
      assert [{_, at, _}] =
               Enum.filter(standing, &(elem(&1, 0) == creature and elem(&1, 2) == idx)),
             "#{creature} (#{inspect(idx)}): #{inspect(standing)}"

      assert flat(at, wl(marker)) < 6.0, "#{creature} is not at #{marker}"
      assert distance(at, d.anchor) < d.radius
    end

    assert [{@phantasm, 1, _, at}] = places(@phantasm_step)
    assert distance(at, wl(53_048)) < 0.1

    for {creature, 1, _, at} <- places(@witches_step),
        do: assert(distance(at, wl(@witches[creature])) < 0.1)

    # Thirty Restless Echoes for the 25 that count, all in the circle the client draws for the step.
    {:ok, circle} = BezgelorData.get_world_location(53_047)
    packs = places(@echoes_step)
    assert packs |> Enum.map(&elem(&1, 0)) |> Enum.sort() == @echoes
    assert packs |> Enum.map(&elem(&1, 1)) |> Enum.sum() == 30
    for {_, _, r, at} <- packs, do: assert(flat(at, wl(53_047)) + r < circle.radius)
  end

  test "its enemies are hostile to both sides" do
    for creature <- [@phantasm | @echoes] ++ Map.keys(@witches), player <- [166, 167] do
      {:ok, %{factionId: faction}} = Store.get_creature_full(creature)
      assert Faction.disposition(faction, player) == :hostile, "#{creature} to #{player}"
    end
  end

  defp present([]), do: nil
  defp present(units), do: units
end
