defmodule BezgelorWorld.LiveEvents.MainEventTest do
  @moduledoc """
  The SuperMall Main Event: what the run ends with (public event 679, world 3094).

  The showroom gather (`4578`, "Everyone gather inside the uphill Main Event Showroom") is followed
  by three stages - the Proto-Turrets (`72396`), the Holiday Hyper-Defense and Hyper-Hammer Bots
  (`68469`, `68472`), and the Patent Pending Proto-Probe (`68468`) - each of which opens its
  objective (`5060`, `5061`, `5062`, the client's "[DEV] Kill first/second/third group") when the one
  before it is cleared, and each of which is one count of the run's completing objective (`4577`,
  "Participate in the SuperMall Main Event ...", a kill cluster of three). The Proto-Probe's death
  ends the run.

  Everything the run counts, opens or pays is read here from the 679 definition and the stage data
  (`designed_live_event_stages.json`), and every unit it counts is checked to be placed: the instance document
  places the turrets, and the stage data places the two bots and the probe.
  """
  use ExUnit.Case, async: false

  alias BezgelorData.Instances
  alias BezgelorData.LiveEventStages
  alias BezgelorData.PublicEvents, as: Data
  alias BezgelorWorld.PublicEvent
  alias BezgelorWorld.PublicEvent.{Definitions, Run}

  @mall 3094
  @event 679

  # The showroom gather, the completing objective and the three stages' objectives.
  @gather 4578
  @main 4577
  @stages [5060, 5061, 5062]

  # The AutoMania station's display step, the only other objective the definition counts by hand.
  @displays 4568

  @turrets 72396
  @bots [68469, 68472]
  @probe 68468

  @player %{guid: 0x2000_0001, character_id: 1, name: "Shopper", class: 1, path: 0, level: 20}

  setup do
    Definitions.reload()
    :ok
  end

  defp definition, do: Definitions.get(@event)
  defp run, do: definition().run

  # The Main Event as the run plays it: its steps, the showroom gather, the completing objective and
  # the three stages' data (`Run.main_event_section/2`).
  defp main, do: Run.main_event_section(definition(), @event)

  defp objectives do
    Data.template(@event).objectives |> Enum.map(& &1.id) |> MapSet.new()
  end

  # The units the main event counts, by the instance document or the stage data. A unit a stage
  # spawns is placed too, so the run can count it when its stage opens.
  defp placed do
    instance =
      Instances.spawns(Instances.for_world(@mall), :normal) |> Enum.map(& &1.creature_id)

    spawned =
      for {objective, specs} <- definition().objective_spawns,
          %{creature_id: creature} <- specs,
          do: creature

    MapSet.new(instance ++ spawned)
  end

  defp event do
    {e, _out} = PublicEvent.new(Data.template(@event), Run.draw(definition(), 20_261_219), 0)
    {e, _} = PublicEvent.join(e, @player, 1)
    e
  end

  # Succeed every step of the drawn run that comes before the main event.
  defp to_main_event(e) do
    before = Enum.drop(e.definition.sequence, -length(Run.main_steps(run())))

    Enum.reduce(before, e, fn step, e ->
      Enum.reduce(step, e, fn oid, e -> elem(PublicEvent.succeed(e, oid, 10), 0) end)
    end)
  end

  # `n` kills of a creature (a kill of a unit nobody holds: the definition's credit names it).
  defp kill(e, creature_id, n) do
    Enum.reduce(1..n//1, {e, []}, fn i, {e, out} ->
      {e, more} = PublicEvent.unit_killed(e, 9_000_000 + i, creature_id, [], @player.guid, 20 + i)
      {e, out ++ more}
    end)
  end

  test "the run gathers in the showroom and ends in the Main Event's three stages" do
    assert main().gather == @gather
    assert main().objective == @main
    assert Enum.map(main().stages, & &1.objective) == @stages

    # Each stage is the units it counts: the turrets, then the two bots, then the probe.
    assert [%{creatures: [@turrets]}, %{creatures: @bots}, %{creatures: [@probe]}] = main().stages

    # The run's steps after the gather are the stages, so the Main Event is what it ends with.
    assert Enum.take(Run.main_steps(run()), 1) == [[@gather]]
    assert List.last(Run.main_steps(run())) == [List.last(@stages)]
  end

  test "each stage's count and what counts toward it are the 679 definition's" do
    # The three stages' counts, and the AutoMania station's display step, which the same `counts` map
    # gives its six (designed: docs/design/designed-values.md, "The AutoMania station").
    assert definition().counts == %{@displays => 6, 5060 => 4, 5061 => 2, 5062 => 1}
    assert Map.take(definition().counts, @stages) == %{5060 => 4, 5061 => 2, 5062 => 1}
    assert definition().credit[5060].kill == [@turrets]
    assert definition().credit[5061].kill == @bots
    assert definition().credit[5062].kill == [@probe]

    # The completing objective is one count per stage, and it opens with the first of them.
    assert definition().advance_with == %{@main => %{5060 => 1, 5061 => 1, 5062 => 1}}
    assert @main in Map.get(definition().alongside, 5060, [])

    # The guess #408 carried for the completing objective (one kill of a Corrupted Securobot) is gone:
    # the stages count it now, so one station's units cannot end the run.
    refute 68_922 in Map.get(definition().credit[@main] || %{kill: []}, :kill, [])
  end

  test "the first stage opens when the showroom gathering is done, and clears the next" do
    e = event() |> to_main_event()

    assert e.objectives[@gather].status == :active
    assert e.objectives[@main].status == :inactive

    {e, _out} = PublicEvent.succeed(e, @gather, 20)
    assert e.objectives[5060].status == :active
    assert e.objectives[@main].status == :active
    assert e.objectives[5061].status == :inactive
    assert e.objectives[5062].status == :inactive

    # Four turrets: the stage is cleared, the bots' objective opens, and the run counts one.
    {e, _out} = kill(e, @turrets, 4)
    assert e.objectives[5060].status == :succeeded
    assert e.objectives[5061].status == :active
    assert e.objectives[5062].status == :inactive
    assert e.objectives[@main].count == 1

    # The two bots, one each.
    {e, _out} = kill(e, hd(@bots), 1)
    assert e.objectives[@main].count == 1
    {e, _out} = kill(e, List.last(@bots), 1)
    assert e.objectives[5061].status == :succeeded
    assert e.objectives[5062].status == :active
    assert e.objectives[@main].count == 2
  end

  test "each stage's units appear when the stage opens, not before" do
    # The run does not stand the whole finale in the showroom from the start: the bots' stage spawns
    # its two units as 5061 opens, and the probe as 5062 opens (the definition's `objective_spawns`),
    # so the shopper meets the turrets, then the bots, then the probe, as the run goes.
    definition = definition()

    for {objective, creature} <- [{5061, hd(@bots)}, {5061, List.last(@bots)}, {5062, @probe}] do
      specs = Map.get(definition.objective_spawns, objective, [])

      assert Enum.any?(specs, &(&1.creature_id == creature)),
             "objective #{objective} does not spawn creature #{creature}"

      # Each spec is where the unit stands in the instance data's own place.
      assert Enum.all?(specs, &match?(%{creature_id: c, count: 1} when is_integer(c), &1))
    end

    # And the instance document does not also place them: the document places them one way, the
    # episode's spawns, not two.
    placed = Instances.spawns(Instances.for_world(@mall), :normal) |> Enum.map(& &1.creature_id)

    for creature <- @bots ++ [@probe] do
      refute creature in placed,
             "creature #{creature} is both placed by the instance and spawned by its stage"
    end

    # The turrets stay placed: the first stage's units are the mall's own (PR #408).
    assert @turrets in placed
  end

  test "the turrets are the first stage's own units, placed again for every run" do
    # The instance's own units do not come back once killed (its spawns have no respawn time), so a
    # second run in the same mall would find no turret to kill and could not finish: the stage places
    # its four itself, where the instance document does, and takes over any that still stand.
    specs = Map.get(definition().objective_spawns, 5060, [])
    assert length(specs) == 4
    assert Enum.all?(specs, &(&1.creature_id == @turrets and &1.count == 1))
    assert Enum.uniq_by(specs, & &1.offset) |> length() == 4

    # And a turret killed before the stage opens is not kept for it: it is spawned anew when it opens.
    refute 5060 in Map.get(definition(), :early_kills, [])
  end

  test "the Proto-Probe's death ends the run" do
    e = event() |> to_main_event()
    {e, _out} = PublicEvent.succeed(e, @gather, 20)
    {e, _out} = kill(e, @turrets, 4)
    {e, _out} = kill(e, hd(@bots), 1)
    {e, _out} = kill(e, List.last(@bots), 1)

    {e, out} = PublicEvent.unit_killed(e, 9_999_999, @probe, [], @player.guid, 60)

    assert e.objectives[5062].status == :succeeded
    assert e.objectives[@main].status == :succeeded
    assert e.status == :success
    assert {:transition, {:finished, :success}} in out
  end

  test "the units it counts are placed: the instance document or the main event's stage data" do
    relied =
      definition().credit
      |> Enum.flat_map(fn {_o, c} -> c.kill ++ c.activate ++ c.interact end)
      |> Kernel.++(Enum.flat_map(main().stages, & &1.creatures))
      |> Enum.uniq()

    assert relied != []
    for id <- relied, do: assert(id in placed(), "creature #{id} stands nowhere in the mall")

    # (the stage data names the units and what each stage counts; the instance document places them)
    assert LiveEventStages.creature_ids(@event) != []
  end

  test "the Main Event's units are drawn as themselves, not as the turrets' display" do
    # A spawn's `display_info` wins over the creature's own display group
    # (`Zone.Creatures.get_creature_template/2`), so a spawn that names one has to name one of its
    # creature's own: the bots and the probe drawn with the turrets' display made the finale four
    # turrets and three more, with no bots and no probe in it.
    instance = Instances.for_world(@mall)

    for creature <- [@turrets | @bots] ++ [@probe] do
      {:ok, row} = BezgelorData.Store.get(:creatures, creature)
      own = BezgelorData.Store.display_info_for_group(row.display_group_id, 0.0)
      assert own != 0, "creature #{creature} has no display of its own"

      # The instance document's placement, or the stage data's (a unit its stage spawns).
      placed = Enum.filter(instance["spawns"], &(&1["creature_id"] == creature))

      placed =
        placed ++
          for stage <- LiveEventStages.stages(@event),
              spawn <- stage.spawns,
              spawn.creature_id == creature,
              do: %{"id" => "stage #{stage.objective}", "display_info" => spawn.display_info}

      assert placed != [], "creature #{creature} stands nowhere in the mall"

      for spawn <- placed do
        shown = spawn["display_info"]

        assert shown in [nil, 0, own],
               "spawn #{spawn["id"]} (creature #{creature}) is sent display #{inspect(shown)}, " <>
                 "not its own #{own}: the client draws another creature's body"
      end
    end
  end

  test "every objective the main event names is the event's own" do
    known = objectives()

    named =
      ([main().gather, main().objective] ++
         Enum.map(main().stages, & &1.objective) ++
         Map.keys(definition().advance_with) ++
         Enum.flat_map(definition().advance_with, fn {_id, m} -> Map.keys(m) end) ++
         Map.keys(definition().credit))
      |> Enum.uniq()

    for id <- Enum.uniq(named),
        do: assert(id in known, "objective #{id} is not event #{@event}'s")
  end

  test "each stage is announced with the line the client's data gives it" do
    e = event() |> to_main_event()

    # The gather's success opens the first stage, and the stage's line goes out with it.
    {_e, out} = PublicEvent.succeed(e, @gather, 20)

    # The first stage opens with its line (637568, the Proto-Turret sales pitch), sent to the members.
    assert {:ok, text} = BezgelorData.get_text(637_568)
    assert text =~ "Proto"

    assert Enum.any?(
             out,
             &match?(
               {:members,
                %BezgelorProtocol.Packets.World.ServerStoryTextUnit{
                  text_id: 637_568,
                  text_bubble: false
                }},
               &1
             )
           ),
           "the first stage was not announced: #{inspect(out, limit: 8)}"

    # Each stage's own line, in the stage data as the client has it.
    assert LiveEventStages.line(@event, 5060) == 637_568
    assert LiveEventStages.line(@event, 5061) == 637_567
    assert LiveEventStages.line(@event, 5062) == 637_566

    for line <- [637_567, 637_566], do: assert({:ok, _} = BezgelorData.get_text(line))
    assert LiveEventStages.text(637_566) =~ "Proto-Probes"
  end

  test "the showroom gather is announced with the client's own line for it" do
    # The client has the announcement the showroom gather makes (637565): the mall's caller tells the
    # shoppers the main event is about to begin. The run sends it as the gather step opens, with the
    # stage data's line (LiveEventStages.gather_line/1), so the step is not silent.
    assert LiveEventStages.gather_line(@event) == 637_565
    assert LiveEventStages.text(637_565) =~ "main event extravaganza"

    # A drawn run with every station done, so the gather is the next step to open.
    drawn = Run.draw(definition(), 20_261_219)
    main = Run.main_steps(run())
    steps = Enum.take(drawn.sequence, length(drawn.sequence) - length(main))
    assert List.last(steps) != List.first(main)

    {e, _out} = PublicEvent.new(Data.template(@event), drawn, 0)
    {e, _out} = PublicEvent.join(e, @player, 1)

    {_e, out} =
      Enum.reduce(steps, {e, []}, fn step, {e, out} ->
        Enum.reduce(step, {e, out}, fn oid, {e, out} ->
          {e, more} = PublicEvent.succeed(e, oid, 20)
          {e, out ++ more}
        end)
      end)

    announced =
      Enum.any?(out, fn
        {:members, %BezgelorProtocol.Packets.World.ServerStoryTextUnit{text_id: 637_565}} -> true
        _ -> false
      end)

    assert announced, "the showroom gather was not announced: #{inspect(out, limit: 12)}"
  end

  test "the presentation the client data does not give the Main Event's units" do
    # What the client tables hold for the finale's units, read from Creature2: none of them has an
    # action set, an action text, a voice, an aggro or aware sound, or an animation priority, so the
    # server has no sound or animation of theirs to send. What they do have is their display (their
    # own, see the display test) and their name text, which the client draws itself.
    for creature <- [@turrets | @bots] ++ [@probe] do
      {:ok, row} = BezgelorData.Store.get(:creatures, creature)

      assert row.display_group_id > 0, "creature #{creature} has no display group"
      assert BezgelorData.Store.display_info_for_group(row.display_group_id, 0.0) > 0

      # (the Creature2 row's own id, not the full row: the store's simplified table has these fields)
      assert BezgelorData.CreatureVisualEffects.get(creature) == [],
             "creature #{creature} has a creation visual the finale does not send"
    end

    # The three stages' lines are the client's, and each stage has one; the gather's announcement too.
    for objective <- @stages do
      line = LiveEventStages.line(@event, objective)
      assert is_integer(line)
      assert LiveEventStages.text(line) not in [nil, ""]
    end

    assert LiveEventStages.text(LiveEventStages.gather_line(@event)) not in [nil, ""]
  end

  test "the run's payment is data: ColdCash by medal, 10 bronze, 20 silver and 30 gold" do
    # (the JSON file's own keys: the amounts are the data's, not the code's)
    assert %{"currency" => 9, "bronze" => 10, "silver" => 20, "gold" => 30} = run().reward
  end
end
