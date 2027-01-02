defmodule BezgelorWorld.Script.DungeonTimerBonusTest.Steps do
  @moduledoc false
  use BezgelorWorld.Script

  # Every named objective of the event is done, whatever it counts.
  @impl true
  def on_signal(:done, {event, objectives}, _ctx),
    do: for(id <- objectives, do: {:public_event, :succeed, event, id})

  def on_signal(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.Script.DungeonTimerBonusTest do
  @moduledoc """
  The timer bonus of a dungeon whose last boss is the last thing left to do. His objective then ends the event by
  itself, and an ended event takes no more objectives: the script has to give the bonus before it. The dungeons' own
  tests bring the last boss down with the rest undone, where the order makes no difference.

  Every other required objective is marked done here, also those of Skullcano and the Sanctuary that nothing in the
  server completes yet (and both of Skullcano's paths, of which a group takes one): the tests hold the scripts' order,
  they are not a run of those two dungeons.
  """
  use BezgelorWorld.ScriptCase, async: false

  import Bitwise

  alias BezgelorWorld.Scripts.{
    ProtogamesAcademy,
    SanctuaryOfTheSwordmaiden,
    Skullcano,
    StormtalonsLair
  }

  alias BezgelorWorld.Zone.Scripts

  # Client PublicEventObjectiveFlags 0x04: progress that does not hold up the event.
  @optional_progress 0x04

  setup do
    Bezgelor.Events.TestHelpers.subscribe([:instance_completed])
    :ok
  end

  test "Stormtalon's Lair: Stormtalon down within 40 minutes earns the timer bonus" do
    assert_bonus(%{
      script: StormtalonsLair,
      event: 145,
      last: 314,
      bonus: 3201,
      minutes: 40,
      kill: &stormtalon_down/1
    })
  end

  test "Skullcano: Mordechai down within 45 minutes earns the timer bonus" do
    assert_bonus(%{
      script: Skullcano,
      event: 148,
      last: 324,
      bonus: 3203,
      minutes: 45,
      kill: &boss_down(&1, "mordechai")
    })
  end

  test "Sanctuary of the Swordmaiden: Selene down within 60 minutes earns the timer bonus" do
    assert_bonus(%{
      script: SanctuaryOfTheSwordmaiden,
      event: 166,
      last: 492,
      bonus: 3204,
      minutes: 60,
      kill: &boss_down(&1, "selene")
    })
  end

  test "Protogames Academy: Wrathbone down within 23 minutes earns the timer bonus" do
    assert_bonus(%{
      script: ProtogamesAcademy,
      event: 667,
      last: 4346,
      bonus: 4960,
      minutes: 23,
      kill: &boss_down(&1, "wrathbone")
    })
  end

  # The same clear twice, in time and a minute late: the medal points differ by the bonus's own (the client's row).
  defp assert_bonus(dungeon) do
    in_time = clear(dungeon, 0)

    assert in_time.bonus == :succeeded,
           "in time, the timer bonus #{dungeon.bonus} is #{inspect(in_time.bonus)}"

    late = clear(dungeon, dungeon.minutes + 1)
    refute late.bonus == :succeeded, "a late clear earned the timer bonus #{dungeon.bonus}"

    assert in_time.worth > 0
    assert in_time.points - late.points == in_time.worth
  end

  # Everything required but the last boss is done, `minutes` have gone by, and he falls.
  defp clear(%{script: script, event: event} = dungeon, minutes) do
    zone =
      start_zone(
        scripts: [{:map, :all, script, nil}, {:map, :all, __MODULE__.Steps, nil}],
        instance: %{kind: :dungeon, owner: nil, difficulty: 0, defeated: []}
      )

    assert eventually(fn -> public_events(zone)[event] end, 3_000),
           "event #{event} did not start: #{inspect(script_errors(zone), limit: 4)}"

    enter(zone, connection(), position: {0.0, 0.0, 0.0})

    assert eventually(fn -> match?(%{members: 1}, public_events(zone)[event]) end, 5_000),
           "the player is not in the event"

    objectives = event_of(zone, event).objectives
    before = for {id, o} <- objectives, required?(o.def), id != dungeon.last, do: id
    Instance.scripts(zone, {:signal_maps, :done, {event, before}})

    assert eventually(
             fn -> Enum.all?(before, &(status_of(zone, event, &1) == :succeeded)) end,
             3_000
           ),
           "not all done before the last boss"

    assert public_events(zone)[event].status == :active, "the event ended before the last boss"
    assert status_of(zone, event, dungeon.bonus) == :active

    started_earlier(zone, script, minutes * 60_000)
    dungeon.kill.(zone)

    assert_receive {:event, :instance_completed, %{outcome: "success", medal_points: points}},
                   5_000

    assert status_of(zone, event, dungeon.last) == :succeeded
    assert script_errors(zone) == []

    %{
      bonus: status_of(zone, event, dungeon.bonus),
      points: points,
      worth: objectives[dungeon.bonus].def.medal_points
    }
  end

  # The rule by which an event ends itself (`PublicEvent`): its main objectives without the optional progress flag.
  defp required?(def), do: def.category == :main and (def.flags &&& @optional_progress) == 0

  defp boss_down(zone, boss),
    do: Instance.scripts(zone, {:signal_maps, "boss_down", %{"boss" => boss}})

  defp stormtalon_down(zone),
    do:
      trigger(zone, "StormtalonsLair", :on_unit_death, [
        %{type: :creature, creature_id: 17_163, name: "Stormtalon"},
        nil
      ])

  defp status_of(zone, event, objective),
    do:
      Enum.find_value(
        public_events(zone)[event].objective_states,
        &if(&1.id == objective, do: &1.status)
      )

  defp event_of({world_id, instance_id}, event),
    do:
      BezgelorWorld.Zone.PublicEvents.get(
        :sys.get_state(Instance.via_tuple(world_id, instance_id))
      ).events[event]

  # The clock of the script is set back, as if the run had begun `ms` earlier.
  defp started_earlier({world_id, instance_id} = zone, script, ms) do
    name = script |> Module.split() |> List.last()
    %{key: key} = script(zone, name)

    :sys.replace_state(Instance.via_tuple(world_id, instance_id), fn state ->
      %{
        state
        | scripts:
            Scripts.update(
              state.scripts,
              key,
              &%{&1 | state: Map.update!(&1.state, :started_at, fn at -> at - ms end)}
            )
      }
    end)
  end
end
