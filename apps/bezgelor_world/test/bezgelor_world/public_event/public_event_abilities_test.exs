defmodule BezgelorWorld.PublicEvent.AbilitiesTest do
  @moduledoc """
  The definition key `abilities`: an objective's ability (`objective id => %{spell4_id, creatures}`). While the
  objective is active the members are sent ServerQuestSpellShortcut with reason 3 (a public event objective) and
  the objective's id as its source; a cast of the spell on one of the listed creatures credits the objective, and
  one on another creature does not. The Last Resistance (142) is the template.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.PublicEvents, as: Data
  alias BezgelorProtocol.Packets.World
  alias BezgelorWorld.PublicEvent
  alias BezgelorWorld.PublicEvent.Definitions

  @player %{guid: 0x2000_0001, character_id: 1, name: "Tester", class: 1, path: 0, level: 3}
  @contractor 31_895
  @merc 31_864
  @medicine 29_487

  defp definition(extra \\ %{}) do
    Definitions.parse(%{
      "events" => [
        Map.merge(
          %{
            "id" => 142,
            "anchor" => [0.0, 0.0, 0.0],
            "radius" => 60,
            "sequence" => [[773], [774], [308]]
          },
          extra
        )
      ]
    })
    |> Map.get(142)
  end

  defp ability_definition do
    definition(%{
      "abilities" => %{"773" => %{"spell4_id" => @medicine, "creatures" => [@contractor]}}
    })
  end

  defp shortcuts(out) do
    for {:members, %World.ServerQuestSpellShortcut{} = p} <- out,
        do: {p.spell4_id, p.reason, p.source_id, p.add}
  end

  # The shortcuts sent to one player: `{guid, spell, objective, add}`.
  defp own_shortcuts(out) do
    for {:send, guid, %World.ServerQuestSpellShortcut{} = p} <- out,
        do: {guid, p.spell4_id, p.source_id, p.add}
  end

  defp music(out), do: for({:music, guid, spell, on?} <- out, do: {guid, spell, on?})

  defp transitions(out), do: for({:transition, t} <- out, do: t)

  test "without the key no shortcut is sent, and a cast of any spell credits nothing" do
    {e, out} = PublicEvent.new(Data.template(142), definition(), 0)
    assert shortcuts(out) == []

    # The objective is a kill objective: no spell credits it, whatever the creatures the cast reached.
    {e, out} = PublicEvent.ability_cast(e, @player.guid, @medicine, [@contractor], 10)
    assert e.objectives[773].count == 0
    assert transitions(out) == []
  end

  test "an active objective with an ability has its shortcut: reason 3, its id as the source" do
    {_e, out} = PublicEvent.new(Data.template(142), ability_definition(), 0)
    assert [{@medicine, 3, 773, true}] = shortcuts(out)
  end

  test "a cast of the spell on a listed creature credits the objective; on another creature it does not" do
    {e, _} = PublicEvent.new(Data.template(142), ability_definition(), 0)
    {e, _} = PublicEvent.join(e, @player, 0)

    {e, out} = PublicEvent.ability_cast(e, @player.guid, @medicine, [@merc], 10)
    assert e.objectives[773].count == 0
    assert transitions(out) == []

    {e, out} = PublicEvent.ability_cast(e, @player.guid, @medicine, [@contractor], 20)
    assert e.objectives[773].count == 1
    assert {:objective, 773, :active, 1} in transitions(out)
    assert PublicEvent.contribution(e, @player.character_id) > 0

    # Another spell credits nothing, even on the listed creature.
    {e, _} = PublicEvent.ability_cast(e, @player.guid, 18_17, [@contractor], 30)
    assert e.objectives[773].count == 1
  end

  test "a cast credits once per creature the cast reached" do
    {e, _} = PublicEvent.new(Data.template(142), ability_definition(), 0)
    {e, _} = PublicEvent.join(e, @player, 0)

    {e, _} =
      PublicEvent.ability_cast(e, @player.guid, @medicine, [@contractor, @contractor, @merc], 10)

    assert e.objectives[773].count == 2
  end

  test "a player who is not a member is credited nothing: the ability is a member's" do
    {e, _} = PublicEvent.new(Data.template(142), ability_definition(), 0)
    {e, _} = PublicEvent.ability_cast(e, @player.guid, @medicine, [@contractor], 10)
    assert e.objectives[773].count == 0
  end

  test "the shortcut goes when the objective is no longer active" do
    {e, _} = PublicEvent.new(Data.template(142), ability_definition(), 0)

    {_e, out} = PublicEvent.succeed(e, 773, 10)
    assert [{@medicine, 3, 773, false} | _] = shortcuts(out)
  end

  test "the shortcut goes when the event ends with the objective still active" do
    {e, _} = PublicEvent.new(Data.template(142), ability_definition(), 0)
    assert e.objectives[773].status == :active

    {e, out} = PublicEvent.finish(e, :failure, 10)
    assert e.status == :failure
    assert [{@medicine, 3, 773, false} | _] = shortcuts(out)
  end

  test "the shortcut goes with a member who leaves, and with everybody when the event is reset" do
    {e, _} = PublicEvent.new(Data.template(142), ability_definition(), 0)
    {e, _} = PublicEvent.join(e, @player, 0)
    {e, _} = PublicEvent.join(e, %{@player | guid: 0x2000_0002, character_id: 2}, 0)

    for {reason, code} <- [left_area: 3, logout: 0] do
      {left, out} = PublicEvent.leave(e, @player.guid, reason)

      assert [{guid, @medicine, 773, false}] = own_shortcuts(out)
      assert guid == @player.guid

      assert [%World.ServerPublicEventLeave{reason: ^code}] =
               for({:send, _, %World.ServerPublicEventLeave{} = p} <- out, do: p)

      # not a member any more: nothing is sent a second time
      assert {^left, []} = PublicEvent.leave(left, @player.guid, reason)
    end

    {e, out} = PublicEvent.reset(e, 10)
    assert e.members == %{}

    assert Enum.sort(own_shortcuts(out)) == [
             {0x2000_0001, @medicine, 773, false},
             {0x2000_0002, @medicine, 773, false}
           ]
  end

  test "the event's music is put on each member who joins, and taken off at the leaving, the logout and every end" do
    {e, out} = PublicEvent.new(Data.template(142), definition(%{"music" => 83_876}), 0)
    assert music(out) == []

    {e, out} = PublicEvent.join(e, @player, 0)
    assert music(out) == [{@player.guid, 83_876, true}]

    off = [{@player.guid, 83_876, false}]
    for reason <- [:left_area, :logout], do: assert(music(elem(PublicEvent.leave(e, @player.guid, reason), 1)) == off)
    for result <- [:success, :failure], do: assert(music(elem(PublicEvent.finish(e, result, 10), 1)) == off)
    assert music(elem(PublicEvent.reset(e, 10), 1)) == off

    # an event without music has none
    {e, _} = PublicEvent.new(Data.template(142), definition(), 0)
    assert music(elem(PublicEvent.join(e, @player, 0), 1)) == []
  end

  test "an inactive objective has no shortcut and an inactive one is not credited" do
    # 774 comes after 773 in the sequence.
    {e, out} = PublicEvent.new(Data.template(142), ability_definition(), 0)
    assert {774, 3} not in for({spell, reason, id, true} <- shortcuts(out), do: {id, reason})
    assert {_e, out} = PublicEvent.ability_cast(e, @player.guid, @medicine, [@contractor], 10)
    assert Enum.all?(shortcuts(out), &(elem(&1, 2) != 774))

    other =
      definition(%{
        "abilities" => %{"774" => %{"spell4_id" => @medicine, "creatures" => [@contractor]}}
      })

    {e, out} = PublicEvent.new(Data.template(142), other, 0)
    assert shortcuts(out) == []
    {e, _} = PublicEvent.ability_cast(e, @player.guid, @medicine, [@contractor], 10)
    assert e.objectives[774].count == 0
    assert e.objectives[774].status == :inactive
  end

  test "one spell on two active objectives: each has its shortcut, and the cast credits both" do
    both =
      definition(%{
        "abilities" => %{
          "773" => %{"spell4_id" => @medicine, "creatures" => [@contractor]},
          "774" => %{"spell4_id" => @medicine, "creatures" => [@contractor]}
        },
        "alongside" => %{"773" => [774]}
      })

    {e, out} = PublicEvent.new(Data.template(142), both, 0)
    assert e.objectives[774].status == :active
    assert Enum.sort(shortcuts(out)) == [{@medicine, 3, 773, true}, {@medicine, 3, 774, true}]

    # The zone accepts the cast while an objective with the spell is active, whichever one the definition lists
    # first; with none active it is refused.
    assert PublicEvent.ability_cast?(e, @medicine)
    # 773 done, 774 still active: the spell stays acceptable, from the objective that is left.
    {one_left, _} = PublicEvent.succeed(e, 773, 20)
    assert one_left.objectives[774].status == :active
    assert PublicEvent.ability_cast?(one_left, @medicine)
    {none_left, _} = PublicEvent.succeed(one_left, 774, 30)
    refute PublicEvent.ability_cast?(none_left, @medicine)

    {both_active, _} = PublicEvent.new(Data.template(142), both, 0)
    {both_active, _} = PublicEvent.join(both_active, @player, 0)

    {both_active, _} =
      PublicEvent.ability_cast(both_active, @player.guid, @medicine, [@contractor], 10)

    assert both_active.objectives[773].count == 1
    assert both_active.objectives[774].count == 1
  end

  test "a member who joins while the objective is active is sent the shortcut" do
    {e, _} = PublicEvent.new(Data.template(142), ability_definition(), 0)
    {_e, out} = PublicEvent.join(e, @player, 10)

    assert [{@medicine, 3, 773, true}] =
             for(
               {:send, _, %World.ServerQuestSpellShortcut{} = p} <- out,
               do: {p.spell4_id, p.reason, p.source_id, p.add}
             )
  end
end

defmodule BezgelorWorld.PublicEvent.AbilitiesZoneTest.Spawner do
  @moduledoc false
  use BezgelorWorld.Script

  @impl true
  def on_signal(:spawn, {creature_id, {x, y, z}, count}, _ctx),
    do: [{:spawn, creature_id, {x / 1, y / 1, z / 1}, tag: :spawned, count: count}]

  def on_signal(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.PublicEvent.AbilitiesZoneTest do
  @moduledoc """
  The `abilities` key in a real zone instance (ScriptCase): the shortcut reaches the member while the objective is
  active, a ClientCastObjectiveAbility of the spell on a listed creature credits the objective (and one on another
  creature does not), and the shortcut goes once the objective is no longer active.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.PublicEvent.Definitions

  # Spell4 1817: an instant, 5 m spell, so a test cast executes at once on the creature in reach.
  @ability 1817
  @contractor 31_895
  @merc 31_864

  defp definition(extra \\ %{}) do
    [d] =
      Definitions.parse(%{
        "events" => [
          Map.merge(
            %{
              "id" => 142,
              "start" => %{"kind" => "script"},
              "anchor" => [0.0, 0.0, 0.0],
              "radius" => 60,
              "sequence" => [[773], [774], [308]],
              "abilities" => %{"773" => %{"spell4_id" => @ability, "creatures" => [@contractor]}}
            },
            extra
          )
        ]
      })
      |> Map.values()

    d
  end

  defp zone(opts),
    do:
      start_zone(
        Keyword.put(opts, :scripts, [
          {:map, :all, BezgelorWorld.PublicEvent.AbilitiesZoneTest.Spawner, nil}
        ])
      )

  defp spawn_units(zone, creature_id, position, count \\ 1) do
    before = creatures_of(zone, creature_id, position, 60.0) |> Enum.map(& &1.entity.guid)
    :ok = trigger(zone, "Spawner", :on_signal, [:spawn, {creature_id, position, count}])

    eventually(
      fn ->
        fresh =
          (creatures_of(zone, creature_id, position, 60.0) |> Enum.map(& &1.entity.guid)) --
            before

        fresh != [] && fresh
      end,
      3_000
    )
  end

  defp shortcut(data) do
    r = PacketReader.new(data)
    {:ok, spell4_id, r} = PacketReader.read_bits(r, 18)
    {:ok, reason, r} = PacketReader.read_bits(r, 3)
    {:ok, source_id, r} = PacketReader.read_uint32(r)
    {:ok, add, _} = PacketReader.read_bits(r, 1)
    {spell4_id, reason, source_id, add == 1}
  end

  defp objective(zone, event, id) do
    public_events(zone)
    |> Map.get(event, %{objective_states: []})
    |> Map.get(:objective_states, [])
    |> Enum.find(&(&1.id == id))
  end

  test "the shortcut while the objective is active; a cast on a listed creature credits it; the shortcut goes" do
    zone = zone(public_events: [definition()])
    player = enter(zone, connection(), position: {1.0, 0.0, 1.0}, health: 10_000_000)
    [contractor] = spawn_units(zone, @contractor, {4.0, 0.0, 1.0})
    [merc] = spawn_units(zone, @merc, {2.0, 0.0, 4.0})

    assert :ok = activity(zone, {:start, 142, :gm})
    await_packet(:server_public_event_start, 3_000)
    assert {@ability, 3, 773, true} = shortcut(await_packet(:server_quest_spell_shortcut, 3_000))

    # A cast on another creature credits nothing.
    Instance.cast_objective_ability(zone, player, %{
      spell4_id: @ability,
      target_id: merc,
      client_cast_id: 7
    })

    await_spell_start(@ability, 3_000)
    Process.sleep(2_500)
    assert %{count: 0} = objective(zone, 142, 773)

    # On a listed creature it counts.
    Instance.cast_objective_ability(zone, player, %{
      spell4_id: @ability,
      target_id: contractor,
      client_cast_id: 8
    })

    assert eventually(fn -> match?(%{count: 1}, objective(zone, 142, 773)) end, 4_000)

    # 773 done, the step's objective leaves the tracker with its shortcut.
    assert :ok = activity(zone, {:advance, 142, 773, 5})
    assert {@ability, 3, 773, false} = shortcut(await_packet(:server_quest_spell_shortcut, 3_000))
    assert script_errors(zone) == []
  end
end
