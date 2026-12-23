defmodule BezgelorWorld.Quest.Level50QuestUnitsTest do
  @moduledoc """
  Quests of level 50 whose holders waited for a unit that stood nowhere, each played in its real zone:

    * Forging Ahead (10425, 10431; Arcterra): the Osun Thought Forge and the Caretaker who takes the quest,
    * Defense of the Lightspire (9792; The Defile): Drusera's Portal there and back, the six rifts, the way to Drusera,
    * Supply Drop (7443; Crimson Badlands): the step of the second Rations Flare,
    * Guarding the Front (7463, 7467; Crimson Badlands): the Stolen Munitions in the Dreg camps.

  Each is taken from its giver too, and two are played across a new login. The quest after Forging Ahead is not offered:
  its terminals stand nowhere (`Quest.UnservedDailies.stories/0`).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.PublicEvent.Definitions
  alias BezgelorWorld.Quest.{ClientActivation, MemoryStore}

  @moduletag timeout: 180_000

  @exile 167
  @dominion 166
  @achieved 2
  @completed 3

  setup do
    id = 82_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    {:ok, id: id}
  end

  defp zone(world, opts \\ []),
    do:
      start_zone(
        [world_id: world, instance_id: 910_000 + System.unique_integer([:positive])] ++ opts
      )

  defp hold(id, quest, objectives, state \\ 1),
    do:
      MemoryStore.save_quest(id, %{
        id: quest,
        state: state,
        flags: 2,
        objectives: objectives,
        reset: nil
      })

  defp quest(id, quest), do: get_in(MemoryStore.dump(id), [:quests, quest]) || %{}
  defp counted(id, quest, index), do: Enum.at(quest(id, quest)[:objectives] || [], index)

  defp join(zone, id, at, faction \\ @exile, path \\ 0) do
    guid =
      enter(zone, connection(),
        id: id,
        position: at,
        character: [level: 50, faction_id: faction, active_path: path],
        health: 100_000_000
      )

    collect_packets(300)
    guid
  end

  # ClientActivateUnitCast, with yes to an interaction window.
  defp press(zone, guid, unit) do
    collect_packets(50)
    Instance.activate_unit(zone, guid, unit.entity.guid, :cast, 1)

    receive do
      {:sent, :server_spell_start, <<cast_id::little-32, _::binary>>, _} ->
        Instance.client_side_interaction(zone, guid, cast_id, 3)
        Instance.client_side_interaction(zone, guid, cast_id, 1)

      {:sent, :server_spell_confirm_cast, _, _} ->
        :ok
    after
      3_000 -> flunk("using #{unit.entity.creature_id} cast nothing")
    end
  end

  defp beside({x, y, z}, metres \\ 2.0), do: {x + metres, y, z}

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) ** 2 + (y1 - y2) ** 2 + (z1 - z2) ** 2)

  describe "the offer" do
    # {quest, world, giver, where it stands, side, path (Guarding the Front is for path 1: Prerequisite 2968)}
    for {quest, world, giver, at, faction, path} <- [
          {10_425, 3335, 70_779, {-158.9, -895.4, -311.7}, @exile, 0},
          {10_431, 3335, 70_779, {-158.9, -895.4, -311.7}, @dominion, 0},
          {9792, 1061, 68_209, {3997.2, -936.3, -4376.4}, @exile, 0},
          {9792, 1061, 68_209, {3997.2, -936.3, -4376.4}, @dominion, 0},
          {7443, 2997, 36_498, {-22_028.0, -992.5, -28_152.0}, @exile, 0},
          {7463, 2997, 36_023, {-21_983.0, -970.5, -28_327.0}, @exile, 1},
          {7467, 2997, 36_022, {-22_487.0, -941.5, -27_820.0}, @dominion, 1}
        ] do
      test "#{quest} is taken from #{giver} (faction #{faction})", %{id: id} do
        zone = zone(unquote(world))
        at = unquote(Macro.escape(at))
        guid = join(zone, id, beside(at), unquote(faction), unquote(path))

        assert [giver | _] = creatures_of(zone, unquote(giver), at, 5.0)
        refute MapSet.member?(Instance.hidden_units(zone, guid), giver.entity.guid)
        assert {:new, unquote(quest)} in ClientActivation.dialog(unquote(giver), %{})

        Instance.quest_accept(zone, guid, unquote(quest))

        assert eventually(fn -> quest(id, unquote(quest))[:state] == 1 end, 5_000),
               inspect(quest(id, unquote(quest)))

        assert script_errors(zone) == []
      end
    end

    for {done, next, faction} <- [{10_425, 10_029, @exile}, {10_431, 10_421, @dominion}] do
      test "after #{done} the Caretaker does not hand out #{next}, which has no end here", %{
        id: id
      } do
        hold(id, unquote(done), [1, 1], @completed)
        zone = zone(3335)
        guid = join(zone, id, beside({-158.9, -895.4, -311.7}), unquote(faction))

        refute {:new, unquote(next)} in ClientActivation.dialog(70_779, %{
                 unquote(done) => {@completed, [1, 1]}
               })

        Instance.quest_accept(zone, guid, unquote(next))
        collect_packets_for(1_500)
        assert quest(id, unquote(next)) == %{}
      end
    end
  end

  describe "a new login in the middle" do
    defp relog(zone, id, guid, at, faction \\ @exile) do
      {:ok, _} = Instance.leave(zone, guid)
      join(zone, id, at, faction)
    end

    test "a sealed rift stays sealed, and the next one counts", %{id: id} do
      first_at = {2180.9, -900.9, -3636.1}
      second_at = {2641.8, -900.9, -3565.6}
      hold(id, 9792, [0, 0, 0, 0, 0, 0])
      zone = zone(1061)
      guid = join(zone, id, beside(first_at))
      press(zone, guid, hd(creatures_of(zone, 68_260, first_at, 1.0)))
      assert eventually(fn -> counted(id, 9792, 2) == 1 end, 8_000), inspect(quest(id, 9792))

      guid = relog(zone, id, guid, beside(second_at))
      assert quest(id, 9792).objectives == [0, 0, 1, 0, 0, 0]
      press(zone, guid, hd(creatures_of(zone, 68_283, second_at, 1.0)))

      assert eventually(fn -> quest(id, 9792).objectives == [0, 0, 1, 1, 0, 0] end, 8_000),
             inspect(quest(id, 9792))

      assert script_errors(zone) == []
    end

    test "the munitions taken so far stay counted", %{id: id} do
      {at, radius} = {{-22_760.4, -941.2, -28_508.3}, 157.6}
      hold(id, 7463, [0, 0])
      zone = zone(2997)
      [first, second | _] = creatures_of(zone, 36_211, at, radius)
      guid = join(zone, id, beside(first.entity.position))
      press(zone, guid, first)
      assert eventually(fn -> counted(id, 7463, 0) == 1 end, 8_000), inspect(quest(id, 7463))

      guid = relog(zone, id, guid, beside(second.entity.position))
      assert counted(id, 7463, 0) == 1
      press(zone, guid, second)
      assert eventually(fn -> counted(id, 7463, 0) == 2 end, 8_000), inspect(quest(id, 7463))
      assert script_errors(zone) == []
    end
  end

  describe "Forging Ahead (10425, 10431)" do
    # WorldLocation2 50194 and 50196
    @forge {70_834, {-136.3, -894.4, -206.4}}
    @caretaker {70_779, {-158.9, -895.4, -311.7}}

    for {quest, faction} <- [{10_425, @exile}, {10_431, @dominion}] do
      test "#{quest}: the Thought Forge stands on the step's marker and does both steps", %{
        id: id
      } do
        hold(id, unquote(quest), [0, 0])
        zone = zone(3335)
        {forge_id, at} = @forge
        guid = join(zone, id, beside(at), unquote(faction))

        assert [forge] = creatures_of(zone, forge_id, at, 1.0)
        press(zone, guid, forge)

        assert eventually(fn -> quest(id, unquote(quest))[:state] == @achieved end, 8_000),
               inspect(quest(id, unquote(quest)))

        assert script_errors(zone) == []
      end
    end

    test "the Caretaker who takes it stands at its receiver location" do
      {caretaker, at} = @caretaker
      assert [_] = creatures_of(zone(3335), caretaker, at, 1.0)
    end
  end

  describe "Defense of the Lightspire (9792)" do
    # WorldLocation2 48939 (Exile) and 48940 (Dominion), beside Drusera
    @portals [{@exile, {3997.5, -936.3, -4369.6}}, {@dominion, {4125.1, -937.7, -4401.7}}]
    # WorldLocation2 49283, the Promenade of Light
    @promenade {2446.7, -869.0, -3182.5}

    for {faction, at} <- @portals do
      test "Drusera's Portal takes a player of faction #{faction} to the Lightspire", %{id: id} do
        hold(id, 9792, [0, 0, 0, 0, 0, 0])
        zone = zone(1061)
        guid = join(zone, id, beside(unquote(Macro.escape(at))), unquote(faction))

        assert [portal] = creatures_of(zone, 68_210, unquote(Macro.escape(at)), 1.0)
        press(zone, guid, portal)

        assert_receive {:teleport_to, %{world_id: 1061, position: landing}}, 8_000
        assert distance(landing, @promenade) < 2.0
      end
    end

    # The three rifts that need no more than the quest: {step, rift, marker}
    for {index, rift, at} <- [
          {2, 68_260, {2180.9, -900.9, -3636.1}},
          {3, 68_283, {2641.8, -900.9, -3565.6}},
          {5, 68_294, {2734.9, -900.9, -2666.9}}
        ] do
      test "rift #{rift} stands at its ward and sealing it counts", %{id: id} do
        hold(id, 9792, [0, 0, 0, 0, 0, 0])
        zone = zone(1061)
        guid = join(zone, id, beside(unquote(Macro.escape(at))))

        assert [rift] = creatures_of(zone, unquote(rift), unquote(Macro.escape(at)), 1.0)
        press(zone, guid, rift)

        assert eventually(fn -> counted(id, 9792, unquote(index)) == 1 end, 8_000),
               inspect(quest(id, 9792))

        assert script_errors(zone) == []
      end
    end

    # The other three come when their ward has been defended: {step, event, rift, what is used first, who attacks}
    for {index, event, rift, first, foe} <- [
          {0, 700, 68_422, 68_231, 68_237},
          {1, 703, 68_318, nil, 68_395},
          {4, 699, 68_429, 68_244, 68_227}
        ] do
      test "event #{event}: once the ward is defended rift #{rift} is there to be sealed", %{
        id: id
      } do
        hold(id, 9792, [0, 0, 0, 0, 0, 0])
        d = Definitions.get(unquote(event))
        zone = zone(1061, public_events: [d])
        guid = join(zone, id, beside(d.anchor))

        assert eventually(
                 fn -> match?(%{unquote(event) => %{status: :active}}, public_events(zone)) end,
                 5_000
               )

        assert creatures_of(zone, unquote(rift), d.anchor, 100.0) == []

        for first <- unquote(List.wrap(first)) do
          assert eventually(fn -> creatures_of(zone, first, d.anchor, 100.0) != [] end, 5_000)
          press(zone, guid, hd(creatures_of(zone, first, d.anchor, 100.0)))
        end

        assert eventually(
                 fn -> creatures_of(zone, unquote(foe), d.anchor, 100.0) != [] end,
                 8_000
               )

        for foe <- creatures_of(zone, unquote(foe), d.anchor, 100.0),
            do: damage(zone, foe.entity.guid, guid, 100_000_000)

        assert eventually(
                 fn -> creatures_of(zone, unquote(rift), d.anchor, 5.0) != [] end,
                 8_000
               ),
               inspect(public_events(zone))

        press(zone, guid, hd(creatures_of(zone, unquote(rift), d.anchor, 5.0)))

        assert eventually(fn -> counted(id, 9792, unquote(index)) == 1 end, 8_000),
               inspect(quest(id, 9792))

        assert script_errors(zone) == []
      end
    end

    test "with all six sealed a portal leads to Drusera, who takes the quest, and one leads back",
         %{id: id} do
      portal_at = {2417.6, -869.0, -3187.5}
      hold(id, 9792, [1, 1, 1, 1, 1, 0])
      zone = zone(1061)
      guid = join(zone, id, beside(portal_at))
      assert [portal] = creatures_of(zone, 68_212, portal_at, 1.0)
      assert MapSet.member?(Instance.hidden_units(zone, guid), portal.entity.guid)

      done = id + 500_000
      MemoryStore.reset(done)
      on_exit(fn -> MemoryStore.reset(done) end)
      hold(done, 9792, [1, 1, 1, 1, 1, 1], @achieved)
      guid = join(zone, done, beside(portal_at))
      refute MapSet.member?(Instance.hidden_units(zone, guid), portal.entity.guid)
      press(zone, guid, portal)

      # WorldLocation2 47112
      assert_receive {:teleport_to, %{world_id: 1061, position: landing}}, 8_000
      assert distance(landing, {2922.6, -1417.5, -4445.4}) < 2.0

      # WorldLocation2 48942
      assert [_] = creatures_of(zone, 67_381, {2923.4, -1417.2, -4522.1}, 1.0)

      Instance.player_moved(zone, guid, landing, nil)
      assert [back] = creatures_of(zone, 68_241, landing, 5.0)
      press(zone, guid, back)

      # WorldLocation2 48936, the Exile's quest hub
      assert_receive {:teleport_to, %{world_id: 1061, position: hub}}, 8_000
      assert distance(hub, {4000.2, -936.6, -4372.4}) < 2.0
    end
  end

  describe "Supply Drop (7443)" do
    # WorldLocation2 28650 and 29269
    for {n, at} <- [{1, {-22_003.8, -994.0, -27_950.8}}, {2, {-22_140.9, -991.0, -28_025.6}}] do
      test "one flare and the rations of its drop finish the quest (drop point #{n})", %{id: id} do
        hold(id, 7443, [0, 0, 0, 0, 0, 0])
        zone = zone(2997)
        at = unquote(Macro.escape(at))
        guid = join(zone, id, beside(at))

        assert [flare] = creatures_of(zone, 36_412, at, 5.0)
        press(zone, guid, flare)

        assert eventually(
                 fn -> match?([1, 0, 1, 1, 1, 1], quest(id, 7443)[:objectives]) end,
                 8_000
               ),
               inspect(quest(id, 7443))

        [rations | _] = creatures_of(zone, 36_403, at, 10.0)
        Instance.player_moved(zone, guid, beside(rations.entity.position), nil)
        press(zone, guid, rations)

        assert eventually(fn -> quest(id, 7443)[:state] == @achieved end, 8_000),
               inspect(quest(id, 7443))

        assert script_errors(zone) == []
      end
    end
  end

  describe "Guarding the Front (7463, 7467)" do
    # WorldLocation2 28484 and 28485: centre and radius
    @camps [{{-22_760.4, -941.2, -28_508.3}, 157.6}, {{-22_547.4, -950.3, -28_493.2}, 125.0}]

    test "both Dreg camps hold munitions, more in all than the twenty the step asks for" do
      zone = zone(2997)
      camps = for {at, radius} <- @camps, do: creatures_of(zone, 36_211, at, radius)
      assert Enum.all?(camps, &(length(&1) >= 10))
      assert camps |> List.flatten() |> Enum.uniq_by(& &1.entity.guid) |> length() >= 20
    end

    for {quest, faction} <- [{7463, @exile}, {7467, @dominion}] do
      test "#{quest}: each crate that is taken counts", %{id: id} do
        hold(id, unquote(quest), [0, 0])
        zone = zone(2997)
        {at, radius} = hd(@camps)
        [first, second | _] = creatures_of(zone, 36_211, at, radius)
        guid = join(zone, id, beside(first.entity.position), unquote(faction))

        press(zone, guid, first)

        assert eventually(fn -> counted(id, unquote(quest), 0) == 1 end, 8_000),
               inspect(quest(id, unquote(quest)))

        Instance.player_moved(zone, guid, beside(second.entity.position), nil)
        press(zone, guid, second)

        assert eventually(fn -> counted(id, unquote(quest), 0) == 2 end, 8_000),
               inspect(quest(id, unquote(quest)))

        assert script_errors(zone) == []
      end
    end
  end
end
