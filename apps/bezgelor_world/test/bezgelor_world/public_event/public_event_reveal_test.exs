defmodule BezgelorWorld.PublicEvent.RevealTest do
  @moduledoc """
  The definition key `reveal: "area"`: an instance's bonus objectives are gated, Inactive until the group
  reaches them (`PublicEvent.gated/1`, `PublicEvent.reveal/3`), until the objective that names them in
  `alongside` opens, or until a kill or use counts for them. `at_start` opens objectives with the event.

  The template is built here, shaped like the Genetic Archives' event 159 (a client-initial boss, a boss with a
  room, its challenge without a place, a room's kill objective, a use objective, a dungeon-wide timer), so the
  engine's rule is tested without the extracted client tables. The ids are the event's; the rows are stand-ins.
  """
  use ExUnit.Case, async: true

  @moduletag :no_client_data

  alias BezgelorProtocol.Packets.World
  alias BezgelorWorld.PublicEvent
  alias BezgelorWorld.PublicEvent.Definitions

  @player %{guid: 0x2000_0001, character_id: 1, name: "Tester", class: 1, path: 0, level: 50}

  # X-89, client-initial (flag 0x01), floor 1.
  @x89 410
  # Phage Maw, floor 2 (WorldLocation2 in the Techno-Phaged Laboratories).
  @phage_maw 411
  # Phage Maw's challenge: no location of its own, opens with its boss (`alongside`).
  @phage_maw_challenge 2499
  # The Guardians: a TargetGroup kill objective in a floor-2 room.
  @guardians 2393
  # An event room's use objective (activate a TargetGroup's units).
  @event_room 2450
  # A dungeon-wide challenge with no place and no boss (`at_start`).
  @timer 2615
  # The first and second steps of the sequence.
  @fetid 2433
  @ohmna 415

  @guardian_group 9_001
  @guardian_creature 70_001
  @console_group 9_002
  @console_creature 70_002

  defp objective(id, attrs) do
    Map.merge(
      %{
        id: id,
        event_id: 159,
        type: :script,
        type_id: 5,
        category: :challenge,
        flags: 0,
        type_flags: 0,
        team: 1,
        count: 1,
        object_id: 0,
        failure_ms: 0,
        location: 0,
        parent: 0,
        medal_points: 10,
        display_order: id,
        text_id: 0,
        other_team_text_id: 0,
        start_text_id: 0,
        initial?: false,
        dynamic_max?: false,
        target_group: 0
      },
      attrs
    )
  end

  defp template do
    %{
      id: 159,
      world_id: 1462,
      world_zone_id: 1327,
      type: 0,
      name_text_id: 0,
      failure_ms: 0,
      location: 0,
      parent: 0,
      min_level: 0,
      flags: 0,
      teams: [1],
      custom_stats: [],
      objectives: [
        objective(@x89, %{category: :main, initial?: true, flags: 0x01, location: 4263}),
        objective(@fetid, %{category: :main, location: 4266}),
        objective(@ohmna, %{category: :main, flags: 0x10}),
        objective(@phage_maw, %{category: :optional, location: 4275}),
        objective(@phage_maw_challenge, %{}),
        objective(@guardians, %{
          category: :optional,
          type: :kill_target_group,
          type_id: 1,
          count: 2,
          object_id: @guardian_group,
          location: 4269
        }),
        objective(@event_room, %{
          type: :activate_target_group,
          type_id: 3,
          count: 1,
          object_id: @console_group,
          location: 4271
        }),
        objective(@timer, %{})
      ]
    }
  end

  defp definition(extra) do
    Definitions.parse(%{
      "events" => [
        Map.merge(
          %{
            "id" => 159,
            "scope" => "instance",
            "medal" => "points",
            "sequence" => [[@fetid], [@ohmna]],
            "bonus" => [@phage_maw, @phage_maw_challenge, @guardians, @event_room, @timer],
            "alongside" => %{"#{@phage_maw}" => [@phage_maw_challenge]}
          },
          extra
        )
      ]
    })
    |> Map.fetch!(159)
  end

  defp gated_definition(extra \\ %{}),
    do: definition(Map.merge(%{"reveal" => "area", "at_start" => [@timer]}, extra))

  defp new(definition), do: PublicEvent.new(template(), definition, 0)

  defp transitions(out), do: for({:transition, t} <- out, do: t)

  defp updated(out) do
    for {:members,
         %World.ServerPublicEventObjectiveUpdate{objective: %{id: id, status: %{status: status}}}} <-
          out,
        do: {id, status}
  end

  defp status_updates(out),
    do: for({:members, %World.ServerPublicEventObjectiveStatusUpdate{} = p} <- out, do: p)

  defp status(e, id), do: e.objectives[id].status

  describe "parse" do
    test "reveal and at_start are read; without them the definition has no reveal and an empty at_start" do
      d = gated_definition()
      assert d.reveal == :area
      assert d.at_start == [@timer]

      plain = definition(%{})
      refute Map.has_key?(plain, :reveal)
      assert plain.at_start == []
    end
  end

  describe "without reveal" do
    test "every bonus objective opens with the event, as before" do
      {e, out} = new(definition(%{}))

      for id <- [@phage_maw, @phage_maw_challenge, @guardians, @event_room, @timer] do
        assert status(e, id) == :active, "bonus objective #{id} should open with the event"
        assert {id, :active} in updated(out)
      end

      assert PublicEvent.gated(e) == []
    end
  end

  describe "new/3 under reveal" do
    test "a bonus objective the group has not reached stays inactive and is gated" do
      {e, out} = new(gated_definition())

      # The client's initial objective, the first step and `at_start` open.
      assert status(e, @x89) == :active
      assert status(e, @fetid) == :active
      assert status(e, @timer) == :active
      assert {@timer, :active} in updated(out)

      # The bonus objectives wait for the group.
      for id <- [@phage_maw, @phage_maw_challenge, @guardians, @event_room] do
        assert status(e, id) == :inactive, "gated objective #{id} opened with the event"
        refute {id, :active} in updated(out)
      end

      # The second step waits for the first, as always.
      assert status(e, @ohmna) == :inactive
    end

    test "the start packet lists a gated objective as Inactive" do
      {e, _} = new(gated_definition())
      {_e, join_out} = PublicEvent.join(e, @player, 10)

      assert [%World.ServerPublicEventStart{objectives: objectives}] =
               for({:send, _, %World.ServerPublicEventStart{} = p} <- join_out, do: p)

      by_id = Map.new(objectives, &{&1.id, &1.status.status})
      assert by_id[@phage_maw] == :inactive
      assert by_id[@guardians] == :inactive
      assert by_id[@timer] == :active
    end

    test "gated/1 lists the closed gated objectives that have an area, with their WorldLocation2" do
      {e, _} = new(gated_definition())

      assert PublicEvent.gated(e) == [
               %{id: @phage_maw, location: 4275},
               %{id: @guardians, location: 4269},
               %{id: @event_room, location: 4271}
             ]
    end

    test "the definition's locations give a gated objective without one an area" do
      {e, _} = new(gated_definition(%{"at_start" => [], "locations" => %{"#{@timer}" => 4275}}))
      assert %{id: @timer, location: 4275} in PublicEvent.gated(e)
    end

    test "an objective named in alongside is not listed even with a location: its link opens it" do
      {e, _} = new(gated_definition())

      # (a challenge placed in its boss's room, as the Sanctuary's ritual challenge 2212 is in the Inner Sanctum)
      e = put_in(e.objectives[@phage_maw_challenge].def.location, 4275)

      refute Enum.any?(PublicEvent.gated(e), &(&1.id == @phage_maw_challenge)),
             "the linked challenge would open by its place: #{inspect(PublicEvent.gated(e))}"

      # Still gated (a script's fail stays quiet, a kill or use opens it), and its boss opens it.
      assert MapSet.member?(e.gated, @phage_maw_challenge)
      {e, _} = PublicEvent.reveal(e, [@phage_maw], 5_000)
      assert status(e, @phage_maw_challenge) == :active
    end
  end

  describe "reveal/3" do
    test "opens a gated objective with its update and start, and a second reveal sends nothing" do
      {e, _} = new(gated_definition())
      e = put_in(e.objectives[@guardians].def.start_text_id, 1234)

      {e, out} = PublicEvent.reveal(e, [@guardians], 5_000)

      assert status(e, @guardians) == :active
      assert e.objectives[@guardians].activated_at == 5_000
      assert updated(out) == [{@guardians, :active}]

      assert [%World.ServerPublicEventObjectiveStart{objective_id: @guardians}] =
               for({:members, %World.ServerPublicEventObjectiveStart{} = p} <- out, do: p)

      assert {:objective, @guardians, :active, 0} in transitions(out)
      refute Enum.any?(PublicEvent.gated(e), &(&1.id == @guardians))

      assert {^e, []} = PublicEvent.reveal(e, [@guardians], 6_000)
    end

    test "ignores ids that are not gated: a later step, an open objective, an unknown id" do
      {e, _} = new(gated_definition())

      assert {^e, []} = PublicEvent.reveal(e, [@ohmna, @x89, @timer, 999_999], 5_000)
      assert status(e, @ohmna) == :inactive
    end

    test "an event that has ended reveals nothing and lists nothing gated" do
      {e, _} = new(gated_definition())
      {e, _} = PublicEvent.finish(e, :failure, 1_000)

      assert {^e, []} = PublicEvent.reveal(e, [@guardians], 5_000)
      assert PublicEvent.gated(e) == []
    end

    test "a gated boss opens its challenge alongside" do
      {e, _} = new(gated_definition())

      {e, out} = PublicEvent.reveal(e, [@phage_maw], 5_000)

      assert status(e, @phage_maw) == :active
      assert status(e, @phage_maw_challenge) == :active
      assert {@phage_maw_challenge, :active} in updated(out)
      refute MapSet.member?(e.gated, @phage_maw_challenge)

      # The challenge is not opened twice by a reveal of its own.
      assert {_e, []} = PublicEvent.reveal(e, [@phage_maw_challenge], 6_000)
    end

    test "an objective opened by a script is no longer gated" do
      {e, _} = new(gated_definition())
      {e, _} = PublicEvent.activate(e, @event_room, 5_000)

      assert status(e, @event_room) == :active
      refute Enum.any?(PublicEvent.gated(e), &(&1.id == @event_room))
    end
  end

  describe "safety net" do
    test "a kill that counts for a closed gated objective opens it first, then counts" do
      {e, _} = new(gated_definition())

      {e, out} =
        PublicEvent.unit_killed(
          e,
          0x7000_0001,
          @guardian_creature,
          [@guardian_group],
          @player.guid,
          5_000
        )

      assert status(e, @guardians) == :active
      assert e.objectives[@guardians].count == 1

      ts = transitions(out)
      opened = Enum.find_index(ts, &(&1 == {:objective, @guardians, :active, 0}))
      counted = Enum.find_index(ts, &(&1 == {:objective, @guardians, :active, 1}))
      assert opened != nil and counted != nil and opened < counted
      assert {@guardians, :active} in updated(out)
    end

    test "a kill that counts for nothing gated opens nothing" do
      {e, _} = new(gated_definition())
      {e2, _} = PublicEvent.unit_killed(e, 0x7000_0001, 12_345, [42], @player.guid, 5_000)
      assert PublicEvent.gated(e2) == PublicEvent.gated(e)
    end

    test "a use that counts for a closed gated objective opens it first, then counts" do
      {e, _} = new(gated_definition())

      what = {:activate, @console_creature, [@console_group]}
      assert @event_room in PublicEvent.crediting(e, what)

      {e, out} = PublicEvent.credit(e, @player.guid, what, 5_000)

      assert status(e, @event_room) == :succeeded
      assert {@event_room, :active} in updated(out)
      assert {:objective, @event_room, :succeeded, 1} in transitions(out)
    end
  end

  describe "fail/3 on a gated objective" do
    test "a closed gated objective fails without a status update the client never needed" do
      {e, _} = new(gated_definition())

      {e, out} = PublicEvent.fail(e, @guardians, 5_000)

      assert status(e, @guardians) == :failed
      assert status_updates(out) == []
      assert {:objective, @guardians, :failed, 0} in transitions(out)
      refute Enum.any?(PublicEvent.gated(e), &(&1.id == @guardians))
      # It never opens afterwards.
      assert {_e, []} = PublicEvent.reveal(e, [@guardians], 6_000)
      assert e.status == :active
    end

    test "a revealed gated objective fails as any other, with its status update" do
      {e, _} = new(gated_definition())
      {e, _} = PublicEvent.reveal(e, [@guardians], 5_000)
      {e, out} = PublicEvent.fail(e, @guardians, 6_000)

      assert status(e, @guardians) == :failed

      assert [%World.ServerPublicEventObjectiveStatusUpdate{objective_id: @guardians}] =
               status_updates(out)
    end
  end

  describe "deactivate/3 on a gated objective" do
    test "a closed gated objective is withheld: its link, its place and a use no longer open it, its script does" do
      {e, _} = new(gated_definition())
      {e, out} = PublicEvent.deactivate(e, @phage_maw_challenge, 10)
      assert out == []
      {e, []} = PublicEvent.deactivate(e, @event_room, 10)

      {e, _} = PublicEvent.reveal(e, [@phage_maw, @event_room], 20)
      assert status(e, @phage_maw) == :active
      assert status(e, @phage_maw_challenge) == :inactive, "its link opened a withheld objective"
      assert status(e, @event_room) == :inactive, "its place opened a withheld objective"

      {e, _} =
        PublicEvent.credit(e, @player.guid, {:activate, @console_creature, [@console_group]}, 30)

      assert status(e, @event_room) == :inactive, "a use opened a withheld objective"

      {e, _} = PublicEvent.activate(e, @phage_maw_challenge, 40)
      assert status(e, @phage_maw_challenge) == :active
    end
  end

  describe "script_only under reveal" do
    test "a use does not open a gated objective that only its script advances" do
      {e, _} = new(gated_definition(%{"script_only" => [@event_room]}))
      what = {:activate, @console_creature, [@console_group]}
      refute @event_room in PublicEvent.crediting(e, what)
      {e, out} = PublicEvent.credit(e, @player.guid, what, 5_000)
      assert status(e, @event_room) == :inactive, "a use opened a script_only objective"
      assert updated(out) == []
    end
  end

  describe "script_counts under reveal" do
    test "a use does not open a gated objective that only its script counts" do
      {e, _} = new(gated_definition(%{"script_counts" => [@event_room]}))
      what = {:activate, @console_creature, [@console_group]}
      refute @event_room in PublicEvent.crediting(e, what)
      {e, out} = PublicEvent.credit(e, @player.guid, what, 5_000)
      assert status(e, @event_room) == :inactive, "a use opened a script_counts objective"
      assert updated(out) == []
    end
  end

  describe "succeed/3 on a gated objective" do
    test "a closed gated objective that succeeds is no longer gated" do
      {e, _} = new(gated_definition())
      {e, _} = PublicEvent.succeed(e, @guardians, 5_000)

      assert status(e, @guardians) == :succeeded

      refute MapSet.member?(e.gated, @guardians),
             "#{@guardians} is still in gated after its success"
    end
  end

  describe "the end" do
    test "a gated objective the group never reached earns nothing, a revealed one holds" do
      {e, _} =
        new(gated_definition(%{"hold_unless_failed" => [@guardians, @event_room]}))

      {e, _} = PublicEvent.join(e, @player, 10)
      {e, _} = PublicEvent.reveal(e, [@event_room], 5_000)
      {e, out} = PublicEvent.finish(e, :success, 9_000)

      assert status(e, @event_room) == :succeeded
      assert status(e, @guardians) == :inactive

      [%World.ServerPublicEventEnd{objective_statuses: statuses}] =
        for {:send, _, %World.ServerPublicEventEnd{} = p} <- out, do: p

      assert {@event_room, :succeeded} in statuses
      refute List.keymember?(statuses, @guardians, 0)
      refute @guardians in for(%{objective_id: id} <- status_updates(out), do: id)
    end
  end
end
