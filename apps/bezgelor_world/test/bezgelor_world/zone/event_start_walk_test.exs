defmodule BezgelorWorld.Zone.EventStartWalkTest.Spawner do
  @moduledoc false
  use BezgelorWorld.Script

  @impl true
  def on_signal(:spawn, {creature_id, {x, y, z}}, _ctx), do: [{:spawn, creature_id, {x / 1, y / 1, z / 1}, tag: :spawned, count: 1}]
  def on_signal(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.Zone.EventStartWalkTest do
  @moduledoc """
  A public event's start looks only at the creatures it is about (`Creatures.units_among/2`), however many creatures
  the zone has and however many units the event brings. Measured with Battle For Sterling Lake (201) in Ellevar
  (world 22) and with an event that has a kill objective (49) in Algoroc (world 51).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.PublicEvent.Definitions
  alias BezgelorWorld.Zone.{Creatures, Instance}
  alias BezgelorWorld.Zone.EventStartWalkTest.Spawner

  @needs_client_data not BezgelorData.DataDir.available?() && "needs the extracted client data"
  @core 31_859

  describe "units_among/2" do
    test "lists the units of the creatures asked for, each once, in ascending guid, as a walk over all creatures does" do
      for seed <- 1..40 do
        :rand.seed(:exsss, {seed, 2, 3})
        creatures = Map.new(1..200, fn _ -> {0x4000_0000 + :rand.uniform(100_000), %{entity: %{creature_id: :rand.uniform(12)}}} end)
        # (a list with creatures that are not there and one named twice)
        ids = [3, 7, 3, 99 | Enum.take_random(1..12, 2)]
        walked = for({guid, c} <- creatures, c.entity.creature_id in ids, do: {guid, c}) |> Enum.sort()

        for index <- [nil, Creatures.units_by_creature(%{creatures: creatures})] do
          assert Creatures.units_among(%{creatures: creatures, by_creature: index}, ids) == walked,
                 "not the units of the walk, each once in ascending guid (seed #{seed}, index #{index != nil})"
        end
      end
    end

    test "the order is its own: a map of more than 32 creatures is not in ascending guid" do
      creatures = Map.new(1..200, &{&1 * 7, %{entity: %{creature_id: 1}}})
      guids = for {guid, _} <- creatures, do: guid
      assert guids != Enum.sort(guids)
      assert for({guid, _} <- Creatures.units_among(%{creatures: creatures}, [1]), do: guid) == Enum.sort(guids)
    end
  end

  describe "a start in a zone of its own" do
    test "a unit that stands there is claimed once: the second spawn on the same spot is a unit of its own" do
      zone = event_zone(count: 2, radius: 0.5)
      standing = place(zone, anchor())
      units = start(zone)
      assert standing in units, "the standing unit was not claimed"
      assert length(units) == 2, "two spawns gave #{length(units)} unit(s): the claimed one was claimed again"
    end

    test "a despawned unit is not claimed" do
      zone = event_zone(count: 1, radius: 0.5)
      gone = place(zone, anchor())
      Instance.update_creature(zone, gone, &Map.put(&1, :despawned, true))
      assert [unit] = start(zone)
      assert unit != gone, "the event claimed a unit that is not there any more"
    end

    test "the unit an event brings is the new one, not one of its creature that stood elsewhere before" do
      zone = event_zone(count: 1, radius: 0.5)
      {x, y, z} = anchor()
      older = place(zone, {x + 40.0, y, z})
      assert [unit] = start(zone)
      assert unit != older, "the event took the older unit for the one it brought"
    end
  end

  # Event 201 brings units; event 49 has a kill objective besides, whose foes are looked for as well (`EventFoes.opened/3`).
  # One walk over the creatures costs about 12 reductions a creature.
  for {event, name, world_id} <- [{201, "Battle For Sterling Lake in Ellevar", 22}, {49, "Pikefall Expedition in Algoroc", 51}] do
    @tag skip: @needs_client_data
    test "the start of #{name} costs the zone less than one walk over its creatures" do
      event = unquote(event)
      d = Definitions.get(event)
      # What is worked out once and kept, whichever event starts first, is not this start's: one in an empty zone goes ahead.
      assert :ok = activity(start_zone(public_events: [d]), {:start, event, :gm})

      {world, instance} =
        zone =
        start_zone(world_id: unquote(world_id), instance_id: 870_000 + System.unique_integer([:positive]), public_events: [d], load_timeout: 120_000)

      pid = GenServer.whereis(Instance.via_tuple(world, instance))
      creatures = map_size(:sys.get_state(pid, 60_000).zone_creatures.creatures)
      assert creatures > 20_000

      test = self()
      :ok = :sys.install(pid, {&measure/3, %{to: test, from: nil}})
      assert :ok = activity(zone, {:start, event, :gm})
      assert_receive {:start_cost, reductions}, 10_000
      :sys.remove(pid, &measure/3)

      assert event_units(zone, event) != []
      assert reductions < 8 * creatures, "the start cost #{reductions} reductions: the zone's creatures were walked again"
    end
  end

  # In the zone: the reductions of the message that starts the event.
  defp measure(st, {:in, {:"$gen_call", _, {:activity, {:start, _, _}}}}, _), do: %{st | from: reductions()}
  defp measure(%{from: nil} = st, _event, _), do: st

  defp measure(st, event, _) when elem(event, 0) in [:out, :noreply] do
    send(st.to, {:start_cost, reductions() - st.from})
    %{st | from: nil}
  end

  defp measure(st, _event, _), do: st

  defp reductions, do: elem(Process.info(self(), :reductions), 1)

  defp anchor, do: Definitions.get(201).anchor

  # Event 201 with one of its attackers' specs, brought to its anchor, that starts only when told to.
  defp event_zone(spec) do
    d = Definitions.get(201)
    s = Enum.find(d.objective_spawns[681], &(&1.creature_id == @core))
    s = Map.merge(%{s | offset: {0.0, 0.0, 0.0}}, Map.new(spec))
    d = %{d | start: %{d.start | kind: :script}, objective_spawns: %{681 => [s]}}
    start_zone(public_events: [d], scripts: [{:map, :all, Spawner, nil}])
  end

  defp place(zone, position) do
    :ok = trigger(zone, "Spawner", :on_signal, [:spawn, {@core, position}])
    [unit] = creatures_of(zone, @core, position, 5.0)
    unit.entity.guid
  end

  defp start(zone) do
    assert :ok = activity(zone, {:start, 201, :gm})
    event_units(zone, 201)
  end

  defp event_units({world, instance}, event) do
    state = :sys.get_state(GenServer.whereis(Instance.via_tuple(world, instance)), 60_000)
    Map.keys(state.public_events.events[event].units)
  end
end
