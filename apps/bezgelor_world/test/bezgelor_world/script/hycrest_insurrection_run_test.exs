defmodule BezgelorWorld.Script.HycrestInsurrectionRunTest do
  @moduledoc """
  The Hycrest Insurrection's director (`Scripts.HycrestInsurrection`) in a real zone: the intro, the votes, the stages (their triggers,
  spawns, walkers and hazards), the regroups, the medal clocks and the finale. The bosses' own fights are in
  `HycrestInsurrectionBossTest`. Stages are started out of order with the `"stage"` signal where the test is about the stage only.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Script.{Encounter, EncounterSpec, Registry}
  alias BezgelorWorld.Scripts.HycrestInsurrection, as: Adventure
  alias BezgelorWorld.Scripts.HycrestInsurrection.{Mine, SecurityClearance, Stage}

  @barn {-2526.8, -925.8, -1190.9}
  @sturdy 1_000_000_000

  defp spec_for(creature_id) do
    {_, spec} = Enum.find(EncounterSpec.load_instance_encounters(), fn {_, s} -> s.creature_id == creature_id end)
    spec
  end

  defp bound_scripts(ids) do
    for id <- ids do
      module = Registry.lookup(:creature, id) |> Enum.find_value(fn {m, _} -> if m in [Encounter, Mine], do: m end)
      {:creature, [id], module, spec_for(id)}
    end
  end

  defp adventure_zone(bound \\ []) do
    zone =
      start_zone(
        scripts: [{:map, :all, Adventure, nil}, {:spell, [46_792], SecurityClearance, nil}, {:map, :all, BezgelorWorld.MallRunStations.Steps, nil}] ++ bound_scripts(bound),
        instance: %{kind: :adventure, owner: nil, difficulty: 0, defeated: []}
      )

    assert eventually(fn -> public_events(zone)[418] end, 3_000), "event 418 did not start: #{inspect(script_errors(zone), limit: 3)}"
    zone
  end

  defp join(zone, position \\ @barn, opts \\ []) do
    guid = enter(zone, connection(), [position: position, character: %{level: 15}] ++ opts)
    :ok = Instance.update_entity(zone, guid, &%{&1 | health: @sturdy, max_health: @sturdy})
    guid
  end

  # The "Carrying Shield Parts" aura on the player, or nil.
  defp carrying_buff(zone, player) do
    {zone_id, instance_id} = zone
    state = :sys.get_state(Instance.via_tuple(zone_id, instance_id))
    state.player_info[player] |> Map.get(:auras, %{}) |> Map.values() |> Enum.find(&(&1.spell4_id == 57_748))
  end

  defp state_of(zone), do: script_state(zone, "HycrestInsurrection")
  defp event(zone, id), do: public_events(zone)[id]

  defp status_of(zone, ev, objective) do
    case event(zone, ev) do
      %{objective_states: states} -> Enum.find_value(states, &if(&1.id == objective, do: &1.status))
      _ -> nil
    end
  end

  defp count_of(zone, ev, objective) do
    case event(zone, ev) do
      %{objective_states: states} -> Enum.find_value(states, &if(&1.id == objective, do: &1.count))
      _ -> nil
    end
  end

  defp running?(zone, id), do: match?(%{status: :active}, event(zone, id))
  defp live(zone, id), do: zone |> creatures_of(id, @barn, 3_000.0) |> Enum.filter(&(&1.ai.state != :dead))
  defp kill_all(zone, player, id), do: for(c <- live(zone, id), do: damage(zone, c.entity.guid, player, @sturdy))
  defp distance({x1, _, z1}, {x2, _, z2}), do: :math.sqrt((x1 - x2) ** 2 + (z1 - z2) ** 2)
  defp go_to(zone, guid, pos), do: Instance.update_entity(zone, guid, &%{&1 | position: pos})
  defp mount_of({world, instance}, guid), do: get_in(:sys.get_state(Instance.via_tuple(world, instance)).player_info, [guid, :mount])
  defp stage(zone, ev), do: Instance.scripts(zone, {:signal_maps, "stage", %{event: ev}})
  defp adv(zone, ev, objective, n \\ 1), do: activity(zone, {:advance, ev, objective, n})
  defp timer(zone, name), do: trigger(zone, "HycrestInsurrection", :on_timer, [name, nil])

  # (the unit as the zone hands it to a script: with its position, when it is a live creature)
  defp activated(zone, player, creature_id, guid \\ 1) do
    unit = Enum.find_value(live(zone, creature_id), %{}, &if(&1.entity.guid == guid, do: %{position: &1.entity.position}))
    unit = Map.merge(%{creature_id: creature_id, guid: guid}, unit)
    trigger(zone, "HycrestInsurrection", :on_activate, [%{name: "Scripted", guid: player}, unit, :activate])
  end

  # Does the client let `player` use a unit of `creature_id` now? It offers one only while the Prerequisite of its
  # Creature2 row (`prerequisiteIdAnimState`) holds, which for this adventure's units is mostly the state of an objective.
  defp offered?(zone, player, creature_id) do
    {zone_id, instance_id} = zone
    state = :sys.get_state(Instance.via_tuple(zone_id, instance_id))
    auras = state.player_info[player] |> Map.get(:auras, %{}) |> Map.values() |> Enum.map(& &1.spell4_id)
    unit = Map.merge(%{level: 15, auras: auras}, BezgelorWorld.Zone.PublicEvents.unit_view(state, player))
    {:ok, row} = BezgelorData.Store.get_creature_full(creature_id)
    BezgelorWorld.Spell.Prerequisite.met?(row.prerequisiteIdAnimState, unit)
  end

  # Is the creature of a TalkTo (17) objective's target group?
  defp talked_to?(ev, creature_id) do
    groups = BezgelorWorld.Quest.Relations.target_groups(creature_id)
    Enum.any?(BezgelorData.Store.get_public_event_objectives(ev), &(&1.publicEventObjectiveTypeEnum == 17 and &1.objectId in groups))
  end

  # As a player does it: `activated/4` for a unit the client offers.
  defp used(zone, player, creature_id, guid \\ 1) do
    assert offered?(zone, player, creature_id), "the client does not offer #{creature_id}"
    activated(zone, player, creature_id, guid)
  end

  # The cast that waits for the client's minigame, or nil.
  defp minigame({zone_id, instance_id}, player) do
    pending = :sys.get_state(Instance.via_tuple(zone_id, instance_id)).player_info[player].caster.pending
    Enum.find_value(pending, fn {id, cast} -> if cast[:csi] == :waiting, do: id end)
  end

  # Is the player where the intro's skip puts a group, by the barn?
  defp put_down?(zone, guid) do
    case Instance.player_position(zone, guid) do
      {x, y, z} -> abs(x + 2521.49) < 1 and abs(y + 929.28) < 1 and abs(z + 1225.30) < 1
      _ -> false
    end
  end

  # Where the script sent players, oldest first: `{who, position}`.
  defp pushes(zone), do: for({_, {:push, who, position}} <- actions(zone), do: {who, position})

  defp positions_of(zone, creature_id), do: zone |> live(creature_id) |> Enum.map(& &1.entity.position) |> Enum.sort()

  describe "the run" do
    test "the intro: Dawson stands on the drop ship and Vesna by the barn, the briefing runs, and the end of the intro starts the adventure and its first vote" do
      zone = adventure_zone()
      join(zone)
      assert status_of(zone, 418, 2113) == :active
      # (the first arrival starts the Caretaker's welcome; Dawson appears when it is over)
      assert eventually(fn -> live(zone, 56_685) != [] end, 3_000)
      assert live(zone, 18_365) == []
      timer(zone, {:stage, 418, "caretaker_done"})
      assert eventually(fn -> live(zone, 18_365) != [] end, 3_000)
      assert live(zone, 56_685) == []
      assert [dawson] = live(zone, 18_365)
      assert [_vesna] = live(zone, 17_778)
      # (on the ship's deck, 100 m above the barn, and drawn there: not lowered onto the terrain)
      {_, y, _} = dawson.entity.position
      assert_in_delta y, -827.4, 0.5
      assert dawson.spawn_def[:keep_height]
      refute running?(zone, 419)

      adv(zone, 418, 2113)
      assert eventually(fn -> status_of(zone, 418, 2155) == :active end, 3_000)
      assert status_of(zone, 418, 189) == :inactive
      activity(zone, {:stop, 418, :success})

      assert eventually(fn -> running?(zone, 419) end, 4_000), "the adventure did not begin: #{inspect(script_errors(zone), limit: 3)}"
      assert status_of(zone, 419, 1708) == :active
      assert Enum.all?([5237, 5238, 5239], &(status_of(zone, 419, &1) == :active))
      assert eventually(fn -> event(zone, 419).vote == %{id: 45, votes: 0} end, 8_000), "the first vote did not open"
    end

    test "the first vote chooses the stage: The Science of Revenge starts its lab, Groo comes after three scientists, his death ends the stage and the group regroups" do
      zone = adventure_zone([23_503])
      player = join(zone)
      activity(zone, {:stop, 418, :success})
      assert eventually(fn -> event(zone, 419) && event(zone, 419).vote end, 8_000)

      Instance.activity(zone, player, {:vote, %{event_id: 419, vote_id: 45, team: 1, choice: 1}})
      assert eventually(fn -> running?(zone, 421) end, 3_000), "stage 1 did not start: #{inspect(script_errors(zone), limit: 3)}"
      assert state_of(zone).choices == %{45 => 421} and state_of(zone).stage_no == 1

      assert eventually(fn -> length(live(zone, 50_465)) + length(live(zone, 50_466)) + length(live(zone, 17_824)) == 3 end, 3_000)
      assert live(zone, 23_503) == []
      for id <- [50_465, 50_466, 17_824], do: kill_all(zone, player, id)
      assert eventually(fn -> status_of(zone, 421, 202) == :succeeded end, 3_000)
      assert eventually(fn -> live(zone, 23_503) != [] end, 3_000), "Groo did not appear"

      kill_all(zone, player, 23_503)
      assert eventually(fn -> status_of(zone, 421, 1947) == :succeeded end, 3_000)
      assert eventually(fn -> running?(zone, 445) end, 3_000), "no regroup: #{inspect(script_errors(zone), limit: 3)}"
      assert status_of(zone, 445, 1775) == :active and status_of(zone, 445, 1776) == :inactive
      assert state_of(zone).path == [421]

      # at Sinnatus's Barn the group is together: the regroup is done and the second vote follows
      go_to(zone, player, Stage.anchor(24_808))
      assert eventually(fn -> not running?(zone, 445) end, 5_000)
      assert eventually(fn -> event(zone, 419).vote == %{id: 46, votes: 0} end, 10_000), "the second vote did not open"
    end

    test "skipping the intro puts the group by the barn, stops the ship's scene, and the intro waits for everyone at Vesna" do
      zone = adventure_zone()
      player = join(zone, {-2400.0, -925.8, -1100.0})
      trigger(zone, "HycrestInsurrection", :on_public_event_vote, [418, 54, 0])

      # (the briefing is done: "Meet with Vesna Taranoft" waits; no adventure, no vote yet)
      assert eventually(fn -> status_of(zone, 418, 189) == :active end, 3_000), "the intro did not go on to Vesna"
      assert status_of(zone, 418, 2113) == :succeeded and status_of(zone, 418, 2155) == :succeeded
      assert state_of(zone).skipped
      timer(zone, {:stage, 418, "caretaker_done"})
      Process.sleep(500)
      assert live(zone, 18_365) == [], "Dawson came after the skip"
      refute running?(zone, 419)

      # (a player who comes later, in the drop ship, is put down by the barn as well)
      late = join(zone, {-2522.0, -824.0, -1147.0})

      assert eventually(fn ->
               case Instance.player_position(zone, late) do
                 {x, y, z} -> abs(x + 2521.49) < 1 and abs(y + 929.28) < 1 and abs(z + 1225.30) < 1
                 _ -> false
               end
             end, 3_000), "the late player was not put down by the barn"

      go_to(zone, player, @barn)
      go_to(zone, late, @barn)
      assert eventually(fn -> not running?(zone, 418) end, 4_000), "the intro did not end at Vesna"
      assert eventually(fn -> running?(zone, 419) end, 4_000), "the adventure did not begin"
      assert eventually(fn -> event(zone, 419).vote == %{id: 45, votes: 0} end, 8_000), "the first vote did not open"
    end

    # The instance's start is in the drop ship, which flies on over the barn for the whole run: a client that has not
    # loaded it yet lets the player fall, and only the intro holds it. (On its loop: Spline2 4643, 100 m above the ground.)
    test "a player who comes back, or joins, after the intro is put down by the barn, not left in the flying drop ship" do
      zone = adventure_zone()
      player = join(zone)
      activity(zone, {:stop, 418, :success})
      assert eventually(fn -> running?(zone, 419) end, 4_000), "the adventure did not begin"

      in_ship = {-2498.0, -831.5, -1262.6}
      Instance.remove_entity(zone, player)
      ^player = join(zone, in_ship)
      assert eventually(fn -> put_down?(zone, player) end, 3_000), "the player who came back was left in the air"

      # (as often as it comes back, and a new member of the group)
      Instance.remove_entity(zone, player)
      ^player = join(zone, in_ship)
      assert eventually(fn -> put_down?(zone, player) end, 3_000), "the player who came back again was left in the air"

      other = join(zone, in_ship, id: 9_716)
      assert eventually(fn -> put_down?(zone, other) end, 3_000), "the new member was left in the air"
    end

    test "a player who enters the world by the blimp of Jailbreak, as high up as the drop ship, stays there" do
      zone = adventure_zone()
      join(zone)
      activity(zone, {:stop, 418, :success})
      assert eventually(fn -> running?(zone, 419) end, 4_000), "the adventure did not begin"

      at = {-2640.0, -826.0, -1745.0}
      other = join(zone, at, id: 9_717)
      Process.sleep(1_000)
      assert Instance.player_position(zone, other) == at
    end
  end

  describe "the stages" do
    test "every stage starts: its event runs and its first objectives are active without a script error" do
      for ev <- [420, 421, 422, 423, 424, 425, 426, 427, 428, 429, 430, 431, 432, 433, 434] do
        zone = adventure_zone()
        join(zone)
        stage(zone, ev)
        assert eventually(fn -> running?(zone, ev) end, 3_000), "stage #{ev}: #{inspect(script_errors(zone), limit: 3)}"
        assert script_errors(zone) == [], "stage #{ev}"
        assert state_of(zone).event == ev

        first = Enum.at(Stage.stage(ev)["triggers"], 0)
        if first["on"] == "start", do: assert(eventually(fn -> creatures_of(zone, hd(List.wrap(hd(first["do"])["spawn"])), @barn, 3_000.0) != [] end, 3_000), "stage #{ev} spawned nothing")
      end
    end

    # The client offers no press for Prema (no activate spell, no prerequisite), so a captive counts when her guards are down.
    test "The Farmer's Daughter: each captive stands among her guards at one of three places, and a talk frees her once they are down" do
      zone = adventure_zone()
      player = join(zone)
      stage(zone, 420)
      assert eventually(fn -> status_of(zone, 420, 1731) == :active end, 3_000)
      assert live(zone, 49_490) == [] and live(zone, 17_772) == []
      adv(zone, 420, 1731)
      assert eventually(fn -> status_of(zone, 420, 201) == :active end, 3_000)

      for {captive, guard, guards} <- [{49_490, 51_026, 3}, {17_772, 18_509, 1}] do
        assert eventually(fn -> length(live(zone, captive)) == 1 and length(live(zone, guard)) == guards end, 3_000), "#{captive}: #{inspect(script_errors(zone), limit: 3)}"
        [at] = positions_of(zone, captive)
        for g <- positions_of(zone, guard), do: assert(distance(at, g) < 12.0, "the guards of #{captive} stand elsewhere")
      end

      # a talk to her while the guards stand frees nobody
      [maid] = live(zone, 49_490)
      go_to(zone, player, maid.entity.position)
      Instance.entity_interact(zone, player, maid.entity.guid)
      Process.sleep(200)
      assert count_of(zone, 420, 201) == 0

      kill_all(zone, player, 51_026)
      Process.sleep(200)
      assert count_of(zone, 420, 201) == 0 and length(live(zone, 49_490)) == 1, "she waits for the talk"

      for _ <- 1..2, do: Instance.entity_interact(zone, player, maid.entity.guid)
      assert eventually(fn -> count_of(zone, 420, 201) == 1 end, 3_000)
      Process.sleep(200)
      assert count_of(zone, 420, 201) == 1, "a second talk to her is no second captive"
      timer(zone, {:gone, Stage.tag("s420_millithea")})
      assert eventually(fn -> live(zone, 49_490) == [] end, 3_000)

      kill_all(zone, player, 18_509)
      [prema] = live(zone, 17_772)
      go_to(zone, player, prema.entity.position)
      Instance.entity_interact(zone, player, prema.entity.guid)
      assert eventually(fn -> running?(zone, 445) end, 3_000), "the stage did not end: #{inspect(script_errors(zone), limit: 3)}"
      assert length(live(zone, 17_772)) == 1, "she still says her thanks"
      timer(zone, {:gone, Stage.tag("s420_prema")})
      assert eventually(fn -> live(zone, 17_772) == [] end, 3_000)
    end

    test "The Farmer's Daughter: every place of a captive has its guards, away from the houses" do
      triggers = Stage.stage(420)["triggers"]
      drawn = for %{"on" => "done:1731", "do" => verbs} <- triggers, %{"signal" => names} <- verbs, do: names
      assert Enum.map(drawn, &length/1) == [3, 3]

      for names <- drawn, name <- names do
        assert [%{"do" => [%{"spots" => [at]}, %{"spots" => guards}]}] = Stage.matching(420, "signal:" <> name)
        for g <- guards, do: assert(distance(List.to_tuple(at), List.to_tuple(g)) >= 3.0 and distance(List.to_tuple(at), List.to_tuple(g)) < 12.0)
      end
    end

    test "Leveling the Field: a part is carried to a granary, one at a time; ten returned finish the stage" do
      zone = adventure_zone()
      player = join(zone)
      stage(zone, 422)
      assert eventually(fn -> length(live(zone, 48_056)) == 13 end, 3_000)
      assert length(live(zone, 50_713)) == 6

      [a, b | _] = Enum.map(live(zone, 48_056), & &1.entity.guid)
      used(zone, player, 48_056, a)
      assert MapSet.member?(state_of(zone).carrying, player)
      assert_action(zone, {:apply_aura, ^player, 57_748})
      assert length(live(zone, 48_056)) == 12

      activated(zone, player, 48_056, b)
      assert length(live(zone, 48_056)) == 12, "a second part cannot be taken while one is carried"
      assert eventually(fn -> carrying_buff(zone, player) end, 3_000)
      refute offered?(zone, player, 48_056)

      # no part, nothing to hand over
      activated(zone, 99, 50_713)
      assert count_of(zone, 422, 1732) == 0
      for _ <- 1..10 do
        activated(zone, player, 50_713)
        parts = live(zone, 48_056)

        if parts != [] and count_of(zone, 422, 1732) < 10 do
          assert eventually(fn -> carrying_buff(zone, player) == nil end, 3_000)
          used(zone, player, 48_056, hd(parts).entity.guid)
          assert eventually(fn -> carrying_buff(zone, player) end, 3_000)
        end
      end

      assert eventually(fn -> status_of(zone, 422, 1732) == :succeeded end, 3_000), "returned: #{count_of(zone, 422, 1732)}"
      assert eventually(fn -> running?(zone, 445) end, 3_000)
      assert status_of(zone, 445, 1775) == :active
    end

    # The client offers no press for the Rebel Farmer (no activate spell, no prerequisite): it only plays the farmer's
    # line of thanks, and sends nothing. So the part changes hands when its carrier is there.
    test "Leveling the Field: a carrier who comes to a Rebel Farmer has handed the part over, without a press" do
      zone = adventure_zone()
      player = join(zone)
      stage(zone, 422)
      assert eventually(fn -> length(live(zone, 50_713)) == 6 end, 3_000)

      for {{x, y, z}, n} <- Enum.with_index(positions_of(zone, 50_713), 1) do
        # there without a part: nothing
        go_to(zone, player, {x + 2.0, y, z})
        timer(zone, {:reach, 422})
        assert count_of(zone, 422, 1732) == n - 1

        go_to(zone, player, {x + 40.0, y, z})
        used(zone, player, 48_056, hd(live(zone, 48_056)).entity.guid)
        assert eventually(fn -> carrying_buff(zone, player) end, 3_000)
        timer(zone, {:reach, 422})
        assert count_of(zone, 422, 1732) == n - 1, "too far away to hand it over"

        # (the stage's own look, every half second)
        go_to(zone, player, {x + 2.0, y, z})
        assert eventually(fn -> count_of(zone, 422, 1732) == n end, 3_000), "farmer #{n} took nothing"
        assert eventually(fn -> carrying_buff(zone, player) == nil end, 3_000)
      end
    end

    test "every unit a stage wants used is one the client offers a press for, or coming near is enough" do
      for ev <- 420..434, %{"on" => "activated:" <> id} = t <- Stage.stage(ev)["triggers"] do
        {:ok, row} = BezgelorData.Store.get_creature_full(String.to_integer(id))
        pressable? = (row[:spell4IdActivate00] || 0) != 0 or (row[:prerequisiteIdAnimState] || 0) != 0
        # (the client lets a player talk to the units of an active TalkTo objective: Prema in a retail video)
        assert pressable? or is_number(t["reach"]) or talked_to?(ev, String.to_integer(id)), "#{row[:description]} (#{id}) of stage #{ev} cannot be used by a player"
      end
    end

    # Report 2101: the "Carrying Shield Parts" buff (57748, class 36) can be right-clicked away; the part
    # is dropped, and the next one could not be picked up, because the script still counted the player as
    # carrying.
    test "Leveling the Field: a part can be taken again once the player has cancelled the carrying buff" do
      zone = adventure_zone()
      player = join(zone)
      stage(zone, 422)
      assert eventually(fn -> length(live(zone, 48_056)) == 13 end, 3_000)

      [a, b | _] = Enum.map(live(zone, 48_056), & &1.entity.guid)
      activated(zone, player, 48_056, a)
      assert eventually(fn -> carrying_buff(zone, player) end, 3_000), "no carrying buff"
      assert length(live(zone, 48_056)) == 12

      Instance.cancel_effect(zone, player, carrying_buff(zone, player).cast_id)
      assert eventually(fn -> carrying_buff(zone, player) == nil end, 3_000), "the buff stayed"
      # (a pick-up counts as carried for a second while its buff lands)
      Process.sleep(1_100)

      used(zone, player, 48_056, b)
      assert eventually(fn -> length(live(zone, 48_056)) == 11 end, 3_000), "the next part was refused"
      assert eventually(fn -> carrying_buff(zone, player) end, 3_000), "no carrying buff for the second part"

      # handing in works as before, with the new buff
      activated(zone, player, 50_713)
      assert count_of(zone, 422, 1732) == 1
    end

    test "Leveling the Field: a part that was taken is back at its place after a while, so lost parts cannot end the run" do
      zone = adventure_zone()
      player = join(zone)
      stage(zone, 422)
      assert eventually(fn -> length(live(zone, 48_056)) == 13 end, 3_000)
      places = positions_of(zone, 48_056)

      # Four parts are lost: taken, and the buff cancelled each time. Nine are left, ten are needed.
      for _ <- 1..4 do
        part = hd(live(zone, 48_056)).entity
        used(zone, player, 48_056, part.guid)
        assert eventually(fn -> carrying_buff(zone, player) end, 3_000)
        Instance.cancel_effect(zone, player, carrying_buff(zone, player).cast_id)
        assert eventually(fn -> carrying_buff(zone, player) == nil end, 3_000)
        Process.sleep(1_100)
      end

      assert length(live(zone, 48_056)) == 9
      for place <- places -- positions_of(zone, 48_056), do: timer(zone, {:returned, 422, 48_056, place})
      assert eventually(fn -> positions_of(zone, 48_056) == places end, 3_000), "the parts did not come back"
      # (client test: the parts were back and could not be picked up, as 191 had succeeded with the first one)
      assert status_of(zone, 422, 191) == :active
      used(zone, player, 48_056, hd(live(zone, 48_056)).entity.guid)
      assert eventually(fn -> carrying_buff(zone, player) end, 3_000), "a part that came back cannot be taken"
      assert script_errors(zone) == []
    end

    test "Leveling the Field: no part comes back once the stage is over" do
      zone = adventure_zone()
      join(zone)
      stage(zone, 422)
      assert eventually(fn -> length(live(zone, 48_056)) == 13 end, 3_000)
      part = hd(live(zone, 48_056)).entity

      activity(zone, {:stop, 422, :success})
      assert eventually(fn -> live(zone, 48_056) == [] end, 3_000)
      timer(zone, {:returned, 422, 48_056, part.position})
      assert live(zone, 48_056) == []
    end

    # The basement lies 44 m under the town; the entrance used to stand down there, out of reach.
    test "The Thresher Initiative: two daggers open the four entrances in the town, and they lead each player down as often as they need" do
      zone = adventure_zone()
      player = join(zone)
      other = join(zone, @barn, id: 2)
      stage(zone, 427)
      assert eventually(fn -> length(live(zone, 48_397)) == 3 end, 3_000)
      {_, basement_y, _} = Stage.anchor(38_797)
      for {_, y, _} <- positions_of(zone, 48_397), do: assert(y - basement_y > 15, "a dagger lies in the basement")

      adv(zone, 427, 1771, 2)
      assert eventually(fn -> live(zone, 48_383) != [] end, 3_000)
      doors = positions_of(zone, 48_383)

      for {x, y, z} <- doors,
          do: assert(Enum.any?(38_789..38_792, fn wl -> BezgelorWorld.Script.Context.distance({x, y, z}, Stage.anchor(wl)) < 2 end), "no entrance is at #{x}, #{z}")

      # They lean as the map's own doors do that they are set into (a unit is turned half round against a prop, so its pitch is the other way).
      assert [_, _, _, _] = pitches = for({:spawn, 48_383, _, %{pitch: pitch}} <- Enum.map(actions(zone), &elem(&1, 1)), do: pitch)
      assert_in_delta Enum.min(pitches), -22.2 * :math.pi() / 180, 0.001
      yaws = for({:spawn, 48_383, _, %{yaw: yaw}} <- Enum.map(actions(zone), &elem(&1, 1)), do: yaw)
      assert_in_delta hd(yaws), 127.0 * :math.pi() / 180, 0.001
      for {_, y, _} <- doors, do: assert(y - basement_y > 30, "an entrance stands in the basement it leads to")

      used(zone, player, 48_383)
      used(zone, other, 48_383)
      # (they died below, woke at the start and use the door again)
      activated(zone, player, 48_383)
      assert [{^player, down}, {^other, down}, {^player, down}] = pushes(zone)
      assert_in_delta elem(down, 1), basement_y, 3.0

      activated(zone, player, 51_080)
      assert {^player, {_, up_y, _}} = List.last(pushes(zone))
      assert_in_delta up_y, elem(Stage.anchor(38_789), 1), 1.0
    end

    test "a patrol walks its line of sightings, turns at the end of it, and stays on it" do
      zone = start_zone(world_id: 1149, scripts: [{:map, :all, Adventure, nil}], instance: %{kind: :adventure, owner: nil, difficulty: 0, defeated: []})
      spawns = Enum.filter(BezgelorData.Instances.for_world(1149)["spawns"], & &1["patrol"])
      assert Enum.count(spawns, &(&1["creature_id"]["normal"] == 18_211)) == 2
      way = Enum.find_value(spawns, &(&1["creature_id"]["normal"] == 17_823 && &1["patrol"])) |> Enum.map(fn [x, y, z] -> {x / 1, y / 1, z / 1} end)
      player = join(zone)
      {x, y, z} = hd(way)
      # (it wakes with a player around, who stands too far off to be noticed)
      go_to(zone, player, {x - 60.0, y, z})
      near = fn {x, _, z} -> Enum.find(live(zone, 17_823), fn c -> {cx, _, cz} = c.entity.position; abs(cx - x) < 12 and cz > z - 50 and cz < z + 10 end) end
      walker = near.(hd(way))
      assert walker.ai.patrol_enabled and walker.ai.patrol_mode == :back_and_forth
      assert Enum.map(walker.ai.patrol_waypoints, & &1.position) == way
      from = walker.entity.position
      assert eventually(fn -> Instance.get_creature(zone, walker.entity.guid).entity.position != from end, 12_000), "the patrol stands still"
    end

    test "the map's population stands from the start, notices a player, and its deaths leave the stages alone" do
      zone =
        start_zone(
          world_id: 1149,
          scripts: [{:map, :all, Adventure, nil}],
          instance: %{kind: :adventure, owner: nil, difficulty: 0, defeated: []}
        )

      assert eventually(fn -> public_events(zone)[418] end, 3_000)
      population = Enum.filter(BezgelorData.Instances.for_world(1149)["spawns"], &String.starts_with?(&1["id"], "hyc-map-"))
      places = fn id -> for %{"creature_id" => %{"normal" => ^id}, "position" => [x, _, z]} <- population, do: {x / 1, z / 1} end
      standing = fn id -> for {x, _, z} <- positions_of(zone, id), do: {x, z} end
      for id <- population |> Enum.map(& &1["creature_id"]["normal"]) |> Enum.uniq(), do: assert(Enum.sort(standing.(id)) == Enum.sort(places.(id)), "creature #{id}")

      # Raid Warning counts its attackers, not the soldiers on the fields.
      player = join(zone)
      stage(zone, 430)
      assert eventually(fn -> running?(zone, 430) end, 3_000)
      before = for {_, event} <- public_events(zone), o <- event.objective_states, do: {o.id, o.count, o.status}
      for id <- [17_857, 17_858, 17_859, 17_856], do: kill_all(zone, player, id)
      assert eventually(fn -> live(zone, 17_857) == [] and live(zone, 17_856) == [] end, 3_000)
      assert before == for({_, event} <- public_events(zone), o <- event.objective_states, do: {o.id, o.count, o.status})

      # A Tracker notices who comes near.
      [tracker | _] = live(zone, 18_516)
      {x, y, z} = tracker.entity.position
      go_to(zone, player, {x + 6.0, y, z})
      assert eventually(fn -> Instance.get_creature(zone, tracker.entity.guid).ai.state == :combat end, 8_000), "the tracker let the player pass"
    end

    # (client test: the patrols walked through the train)
    test "All Aboard takes the patrols off the train's road" do
      zone =
        start_zone(
          world_id: 1149,
          scripts: [{:map, :all, Adventure, nil}],
          instance: %{kind: :adventure, owner: nil, difficulty: 0, defeated: []}
        )

      assert eventually(fn -> length(live(zone, 18_211)) == 2 and length(live(zone, 18_517)) == 3 end, 3_000)
      stage(zone, 432)
      assert eventually(fn -> live(zone, 18_211) == [] and live(zone, 18_517) == [] end, 3_000)
      assert live(zone, 18_516) != [], "the rest of the map stays"
    end

    # (client test: the last assassin fell, the exit vanished with the stage and the player was locked in the basement)
    test "The Thresher Initiative: the exit still leads out once the stage is done, the entrances are gone" do
      zone = adventure_zone()
      player = join(zone)
      stage(zone, 427)
      assert eventually(fn -> length(live(zone, 48_397)) == 3 end, 3_000)
      adv(zone, 427, 1771, 2)
      assert eventually(fn -> live(zone, 48_383) != [] end, 3_000)
      adv(zone, 427, 1962)
      adv(zone, 427, 2173)
      assert eventually(fn -> length(live(zone, 27_148)) == 3 and length(live(zone, 27_150)) == 1 end, 3_000)

      # The room as the retail sightings give it: x -2515 to -2482, z -1807 to -1788.
      for {x, _, z} <- positions_of(zone, 27_148) ++ positions_of(zone, 27_150),
          do: assert(x > -2515 and x < -2482 and z > -1807 and z < -1788, "an agent stands in the wall at #{x}, #{z}")

      kill_all(zone, player, 27_148)
      kill_all(zone, player, 27_150)
      assert eventually(fn -> not running?(zone, 427) and live(zone, 48_383) == [] end, 5_000), "the stage did not end"
      assert length(live(zone, 51_080)) == 1, "the exit went with the stage"

      activated(zone, player, 51_080)
      assert {^player, {_, up_y, _}} = List.last(pushes(zone))
      assert_in_delta up_y, elem(Stage.anchor(38_789), 1), 1.0
    end

    test "The Underground: the doors take the player who uses them, both ways and again; the disk lies at the far end of the tunnel" do
      zone = adventure_zone()
      player = join(zone)
      other = join(zone, @barn, id: 2)
      stage(zone, 431)
      assert eventually(fn -> live(zone, 48_462) != [] end, 3_000)
      # (the planks of its model begin 0.45 m above its origin and rise 3 m from there)
      [{_, cellar_y, _}] = positions_of(zone, 48_462)
      assert cellar_y + 0.45 < elem(Stage.anchor(38_816), 1), "the cellar door hangs over the ground"

      activated(zone, player, 48_462)
      assert [{^player, entry}] = pushes(zone)
      assert eventually(fn -> live(zone, 48_457) != [] and live(zone, 50_577) != [] end, 3_000)
      [disk] = positions_of(zone, 48_457)
      [bunker] = positions_of(zone, 50_577)
      assert BezgelorWorld.Script.Context.distance(entry, bunker) < 15, "one comes in by the bunker door"
      assert BezgelorWorld.Script.Context.distance(entry, disk) > 150, "the disk is at the far end"

      # the bunker door takes out the one who uses it, not the group
      activated(zone, other, 48_462)
      activated(zone, other, 50_577)
      assert [{^player, ^entry}, {^other, ^entry}, {^other, {_, surface, _}}] = pushes(zone)
      assert surface > -940

      # (`player` died below, woke at the start and goes down again; nothing down there comes twice)
      activated(zone, player, 48_462)
      assert {^player, ^entry} = List.last(pushes(zone))
      assert length(live(zone, 48_457)) == 1 and length(live(zone, 49_464)) == 2
      assert MapSet.size(state_of(zone).hazards) == 1
    end

    test "The Great Escape: a family leaves with the player near, an ambush waits where its way ends, and a kept family is one escaped" do
      zone = adventure_zone()
      player = join(zone, Stage.anchor(13_099))
      stage(zone, 423)
      assert eventually(fn -> length(live(zone, 17_884)) == 1 and length(live(zone, 50_931)) == 1 and length(live(zone, 50_935)) == 1 end, 3_000)

      # (no press: the player goes up to the father)
      assert state_of(zone).walkers == %{}
      go_to(zone, player, hd(positions_of(zone, 17_884)))
      assert eventually(fn -> Map.has_key?(state_of(zone).walkers, "s423_thatcher") end, 3_000)
      way = state_of(zone).walkers["s423_thatcher"].path
      # (client test: all four walked inside each other. They go in single file.)
      family = for id <- 17_884..17_887, do: hd(live(zone, id)).entity.guid
      assert eventually(fn -> Enum.all?(family, &is_map(Map.get(Instance.get_creature(zone, &1), :move))) end, 4_000)
      ends = for guid <- family, do: List.last(Instance.get_creature(zone, guid).move.points)
      assert hd(ends) == List.last(hd(way))
      for {a, b} <- Enum.zip(ends, tl(ends)), do: assert_in_delta(BezgelorWorld.Script.Context.distance(a, b), 1.4, 0.3)
      assert eventually(fn -> length(live(zone, 17_857)) + length(live(zone, 17_858)) > 0 end, 3_000), "a patrol meets them on the road"

      # (the timers come early here: the family has only set out, so the player beside it is near)
      for _ <- way, do: timer(zone, {:walk, "s423_thatcher"})
      assert eventually(fn -> not Map.has_key?(state_of(zone).walkers, "s423_thatcher") end, 3_000)
      assert_action(zone, {:spawn, 17_859, {_, _, _}, %{aggro: true}})

      for id <- [17_857, 17_858, 17_859], do: kill_all(zone, player, id)
      assert eventually(fn -> count_of(zone, 423, 203) == 1 end, 3_000), "the family is safe: #{count_of(zone, 423, 203)}"
      assert eventually(fn -> live(zone, 17_884) == [] end, 3_000)
    end

    test "Jailbreak: the guards on the farmers' way are what holds them, four stabilizers within the window destroy the blimp" do
      zone = adventure_zone()
      player = join(zone, Stage.anchor(13_108))
      stage(zone, 425)
      assert eventually(fn -> length(live(zone, 48_141)) == 1 and length(live(zone, 17_992)) == 1 end, 3_000)
      assert offered?(zone, player, 48_141)
      for id <- [17_858, 17_859, 49_122], do: kill_all(zone, player, id)

      adv(zone, 425, 208)
      assert eventually(fn -> status_of(zone, 425, 208) == :succeeded and live(zone, 18_236) != [] end, 3_000)
      assert live(zone, 17_992) == [], "the freed farmers are the Hycrest Farmers now"

      # (no panel is offered from here on: the way is the three groups of guards)
      refute offered?(zone, player, 48_141)

      for n <- 1..3 do
        guards = fn -> Enum.flat_map([17_857, 17_858, 17_859], &live(zone, &1)) end
        assert eventually(fn -> length(guards.()) == 3 end, 3_000), "guards #{n}"
        assert Enum.all?(guards.(), &(length(&1.ai.patrol_waypoints) >= 4)), "patrol #{n} walks"
        for id <- [17_857, 17_858, 17_859], do: kill_all(zone, player, id)
        assert eventually(fn -> count_of(zone, 425, 1736) == n end, 3_000), "group #{n} does not count: #{count_of(zone, 425, 1736)}"
      end

      assert status_of(zone, 425, 1736) == :succeeded

      assert eventually(fn -> length(live(zone, 18_235)) == 4 and live(zone, 18_214) != [] and length(live(zone, 48_254)) == 4 end, 3_000), "the blimp stands: #{inspect(script_errors(zone), limit: 2)}"
      used(zone, player, 48_254)
      assert_action(zone, {:push, ^player, {_, _, _}})
      [{bx, y, bz}] = for {_, {:push, ^player, to}} <- actions(zone), do: to

      # The blimp is a Platform, and the client sends the position of a player who stands on it relative to it.
      [blimp] = live(zone, 18_214)
      assert blimp.spawn_def.entity_type == 11 and blimp.spawn_def.keep_height
      {_, by, _} = blimp.entity.position
      assert {:ok, {wx, wy, wz}} = Instance.platform_to_world(zone, blimp.entity.guid, {0.0, 28.9, 0.0})
      assert_in_delta wy, by + 28.9, 0.01
      assert abs(wx - bx) < 0.1 and abs(wz - bz) < 0.1 and y > wy, "the jetpack ends above the hull"
      assert Instance.platform_to_world(zone, hd(live(zone, 18_235)).entity.guid, {0.0, 0.0, 0.0}) == :error

      assert status_of(zone, 425, 1758) == :active
      [s1, s2, s3, s4] = Enum.map(live(zone, 18_235), & &1.entity.guid)
      for s <- [s1, s2, s3], do: used(zone, player, 18_235, s)
      assert status_of(zone, 425, 1737) == :active, "three are not enough"

      # The last one as the client does it: the press opens the minigame, and only winning it counts.
      [%{position: at}] = for c <- live(zone, 18_235), c.entity.guid == s4, do: c.entity
      go_to(zone, player, at)
      Instance.activate_unit(zone, player, s4, :cast, 1)
      assert eventually(fn -> minigame(zone, player) end, 3_000), "no minigame"
      Process.sleep(300)
      assert status_of(zone, 425, 1737) == :active and live(zone, 18_214) != [], "the blimp falls at the press"
      cast = minigame(zone, player)
      for answer <- [3, 1], do: Instance.client_side_interaction(zone, player, cast, answer)
      assert eventually(fn -> status_of(zone, 425, 1758) == :succeeded end, 3_000)
      assert eventually(fn -> status_of(zone, 425, 1737) == :succeeded end, 3_000), "the blimp is down"
      assert eventually(fn -> status_of(zone, 425, 2170) == :active end, 3_000)
    end

    # A stabilizer that counted is spent for the player who used it, so a try that ran out of time needs new ones.
    test "Jailbreak: stabilizers used in a try that ran out of time are replaced" do
      zone = adventure_zone()
      join(zone, Stage.anchor(13_108))
      stage(zone, 425)
      assert eventually(fn -> live(zone, 48_141) != [] end, 3_000)
      adv(zone, 425, 208)
      adv(zone, 425, 1736, 3)
      assert eventually(fn -> length(live(zone, 18_235)) == 4 end, 3_000)
      places = positions_of(zone, 18_235)
      before = Enum.map(live(zone, 18_235), & &1.entity.guid)

      trigger(zone, "HycrestInsurrection", :on_public_event_objective, [425, 1758, :retry, 2])
      assert eventually(fn -> length(live(zone, 18_235)) == 4 and Enum.all?(live(zone, 18_235), &(&1.entity.guid not in before)) end, 3_000)
      assert positions_of(zone, 18_235) == places
    end

    # (client test: the ambushers stood inside the mill, behind its door)
    test "Breach of Protocol: Ayita at the mill's door, 24 ambushers from the field, then Arsenax, who had stood by" do
      zone = adventure_zone()
      player = join(zone, Stage.anchor(13_109))
      stage(zone, 426)
      assert eventually(fn -> positions_of(zone, 56_411) == [Stage.anchor(13_109)] end, 3_000)
      adv(zone, 426, 207)
      assert eventually(fn -> live(zone, 48_373) != [] end, 3_000)
      [boss] = live(zone, 48_373)
      assert %{passive: true, invulnerable: true} = boss.script_flags

      # The mill is a round house about (-2411, -1791).
      for wave <- 1..4 do
        assert eventually(fn -> length(live(zone, 17_954)) == 6 end, 3_000), "wave #{wave}"
        assert count_of(zone, 426, 1767) == (wave - 1) * 6
        for {:s, {x, _, z}} <- Enum.map(live(zone, 17_954), &{:s, &1.spawn_position}), do: assert(:math.sqrt((x + 2411) ** 2 + (z + 1791) ** 2) > 25.0)
        assert hd(live(zone, 48_373)).ai.state != :combat
        kill_all(zone, player, 17_954)
      end

      assert eventually(fn -> count_of(zone, 426, 1767) == 24 end, 3_000)
      assert status_of(zone, 426, 1767) == :active
      assert eventually(fn -> hd(live(zone, 48_373)).ai.state == :combat end, 3_000), "Arsenax goes on standing there"
      refute Map.get(hd(live(zone, 48_373)).script_flags, :invulnerable, false)
      Instance.scripts(zone, {:signal_maps, "arsenax_left", %{}})
      assert eventually(fn -> status_of(zone, 426, 1767) == :succeeded end, 3_000)
      assert eventually(fn -> running?(zone, 445) end, 3_000)
    end

    # The parked bot used to be a seat that the server cleared after 5 s, and that stayed behind (client test).
    test "Clearance: a player rides off on a Securitybot, idle guards leave them alone, and its scan finds the farmers ahead" do
      zone = adventure_zone()
      [bot | _] = Stage.stage(429)["triggers"] |> Enum.flat_map(& &1["do"]) |> Enum.filter(&(&1["spawn"] == 48_438)) |> Enum.flat_map(&Stage.positions/1)
      player = join(zone, bot)
      stage(zone, 429)
      farmers = fn -> live(zone, 48_434) ++ live(zone, 50_805) end
      assert eventually(fn -> length(live(zone, 48_438)) == 5 and length(farmers.()) == 47 end, 3_000)
      # (the client offers the bot only while the scan objective is active, Prerequisite 20789, so both open together)
      assert status_of(zone, 429, 1923) == :active

      parked = Enum.min_by(live(zone, 48_438), &BezgelorWorld.Script.Context.distance(&1.entity.position, bot)).entity.guid
      Instance.board_vehicle(zone, player, parked, 3, 0)
      assert eventually(fn -> match?(%{creature_id: 48_438, vehicle_id: 486}, mount_of(zone, player)) end, 3_000)
      assert eventually(fn -> status_of(zone, 429, 541) == :succeeded and length(live(zone, 48_438)) == 4 end, 3_000)
      assert BezgelorWorld.Zone.Mounts.aggro_immune?(mount_of(zone, player))

      # 5 m before a farmer, looking at them (yaw 0 looks along -z)
      {x, y, z} = hd(farmers.()).entity.position
      go_to(zone, player, {x, y, z + 5.0})
      before = length(farmers.())
      Instance.cast_spell(zone, player, %{spell4_id: 46_792, user_initiated: true})
      Process.sleep(1_400)
      assert count_of(zone, 429, 1923) == 0 and length(farmers.()) == before, "they are scanned before the bar is full"
      assert eventually(fn -> count_of(zone, 429, 1923) > 0 end, 5_000), inspect(script_errors(zone), limit: 2)
      scanned = count_of(zone, 429, 1923)

      # The scan's Root row (118454, 3 s on its caster) does not land: the bar's spells are not the ride's own.
      held = for %{spell4_id: 46_792} = aura <- Instance.spell_state(zone, player).auras, do: Map.get(aura, :cc_state)
      refute 2 in held

      assert eventually(fn -> length(farmers.()) == before - scanned end, 3_000)
      assert mount_of(zone, player) != nil

      adv(zone, 429, 1923, 41 - scanned)
      assert status_of(zone, 429, 1923) == :active
      adv(zone, 429, 1923, 1)
      assert eventually(fn -> status_of(zone, 429, 2167) == :active and mount_of(zone, player) == nil end, 3_000)
    end

    # (client test: a press of the drive did nothing; whichever way the client presses it, the charge counts)
    test "All Aboard: a press of the drive without its spell plants the explosives too" do
      {world, instance} = zone = adventure_zone()
      player = join(zone)
      stage(zone, 432)
      assert eventually(fn -> running?(zone, 432) end, 3_000)
      for id <- [1975, 1976], do: adv(zone, 432, id)
      assert eventually(fn -> status_of(zone, 432, 190) == :active and live(zone, 17_939) != [] end, 6_000)
      [lead | _] = live(zone, 17_741)
      state = :sys.get_state(Instance.via_tuple(world, instance))
      go_to(zone, player, BezgelorWorld.Zone.Platforms.to_world(state.platforms[lead.entity.guid], System.monotonic_time(:millisecond), {0.0, 3.9, -2.0}))
      Instance.activate_unit(zone, player, hd(live(zone, 17_939)).entity.guid, :plain, 0)
      assert eventually(fn -> status_of(zone, 432, 190) == :succeeded end, 3_000)
      assert eventually(fn -> status_of(zone, 432, 1887) == :active end, 3_000)
    end

    test "All Aboard: the train drives with its guards aboard, the explosives stop it, two waves and the Suppressionbot; the stage and the adventure end" do
      zone = adventure_zone([50_758])
      player = join(zone, Stage.anchor(39_450))
      Instance.scripts(zone, {:signal_maps, "stage", %{event: 432, stage_no: 5}})
      assert eventually(fn -> live(zone, 48_032) != [] end, 3_000)
      adv(zone, 432, 1975)
      # (the way to the farmers is no task of its own: the train leaves as soon as Ayita has spoken)
      assert eventually(fn -> status_of(zone, 432, 190) == :active end, 4_000), "the train: #{inspect(script_errors(zone), limit: 2)}"
      assert eventually(fn -> length(live(zone, 17_742)) == 4 and length(live(zone, 26_360)) == 2 end, 3_000)
      assert live(zone, 25_992) == [], "an Exile Warbot of Levian Bay"
      assert length(live(zone, 48_971)) == 2 and length(live(zone, 48_972)) == 2 and live(zone, 19_110) != []

      # The guards stand on the deck and the roof of the lead car, wherever it is.
      [lead] = live(zone, 17_741)
      go_to(zone, player, lead.entity.position)
      for id <- [17_742, 26_360, 50_775, 17_939, 48_890], c <- live(zone, id), do: assert(c.aboard.platform == lead.entity.guid)
      start = lead.entity.position
      guard = hd(live(zone, 17_742)).entity.position
      assert eventually(fn -> distance(hd(live(zone, 17_741)).entity.position, start) > 2.0 end, 6_000), "the train stands still"
      assert distance(hd(live(zone, 17_742)).entity.position, guard) > 1.0, "the guards stay behind"

      # The lever takes the shields of the cabin's doors down, for a while. They stand in the doorways, 5.6 m to each side of the car's middle.
      assert length(live(zone, 48_890)) == 2
      assert Enum.sort(for(c <- live(zone, 48_890), do: c.aboard.at)) == [{-5.6, 4.4, 0.0}, {5.6, 4.4, 0.0}]
      activated(zone, player, 50_775)
      assert eventually(fn -> live(zone, 48_890) == [] end, 3_000)
      timer(zone, {:stage, 432, "s432_shields_up"})
      assert eventually(fn -> length(live(zone, 48_890)) == 2 end, 3_000)

      for id <- [17_742, 26_360], do: kill_all(zone, player, id)
      assert eventually(fn -> status_of(zone, 432, 2301) == :succeeded end, 3_000), "counted #{count_of(zone, 432, 2301)}"
      assert offered?(zone, player, 17_939) and offered?(zone, player, 50_775)
      {world, instance} = zone
      assert BezgelorWorld.Zone.PublicEvents.crediting(:sys.get_state(Instance.via_tuple(world, instance)), :activate, 17_939) == [190]
      # The charge is planted as the client does it, by a player who rides along; the wait for the trap comes after it, under the same clock.
      assert status_of(zone, 432, 1887) == :inactive
      assert BezgelorWorld.PublicEvent.Definitions.get(432).same_clock == %{1887 => 190}
      state = fn -> :sys.get_state(Instance.via_tuple(world, instance)) end
      at = BezgelorWorld.Zone.Platforms.to_world(state.().platforms[lead.entity.guid], System.monotonic_time(:millisecond), {0.0, 3.9, -2.0})
      go_to(zone, player, at)
      Instance.player_platform(zone, player, lead.entity.guid)
      Instance.activate_unit(zone, player, hd(live(zone, 17_939)).entity.guid, :cast, 1)
      Process.sleep(500)
      assert status_of(zone, 432, 190) == :active, "planting takes its 2 s"

      # The client goes on telling where its player is, and the train takes them along: that is no movement of theirs
      # (client test: the cast ended 1.5 s after the press, "the caster moved").
      for _ <- 1..12 do
        at = BezgelorWorld.Zone.Platforms.to_world(state.().platforms[lead.entity.guid], System.monotonic_time(:millisecond), {0.0, 3.9, -2.0})
        Instance.player_moved(zone, player, at, nil)
        Process.sleep(100)
      end

      assert eventually(fn -> status_of(zone, 432, 190) == :succeeded end, 5_000), "the charge does not count"
      assert eventually(fn -> status_of(zone, 432, 1887) == :active end, 3_000)
      assert eventually(fn -> live(zone, 48_890) == [] end, 3_000)
      adv(zone, 432, 1887)
      assert_action(zone, {:halt_platform, {:spawned, :hy_s432_lead}})
      assert is_integer(hd(live(zone, 17_741)).platform.halted) or eventually(fn -> is_integer(hd(live(zone, 17_741)).platform.halted) end, 3_000)
      assert eventually(fn -> status_of(zone, 432, 2165) == :active end, 4_000)
      assert live(zone, 49_118) == [], "nobody comes before the smoke has cleared"
      go_to(zone, player, Stage.anchor(13_142))
      timer(zone, {:stage, 432, "s432_ambush"})

      for wave <- 1..2 do
        assert eventually(fn -> length(live(zone, 49_118)) == 2 and length(live(zone, 17_858)) == 2 end, 3_000), "wave #{wave}"
        assert live(zone, 50_900) != [], "the dome"
        kill_all(zone, player, 49_118)
        kill_all(zone, player, 17_858)
        assert eventually(fn -> count_of(zone, 432, 1868) == wave end, 3_000), "wave #{wave} counted: #{count_of(zone, 432, 1868)}"
      end

      assert eventually(fn -> live(zone, 50_758) != [] end, 3_000), "the Suppressionbot is the third wave"
      assert live(zone, 49_118) == [] and live(zone, 53_908) == []
      # He stays. (Client test: he cast the drop ship's Drop-Off 58826 on himself, whose caster despawns, and nobody was left to kill.)
      refute eventually(fn -> live(zone, 50_758) == [] end, 4_000), "the Suppressionbot is gone"
      # The Battlecruiser fires on the field meanwhile.
      timer(zone, {:hazard, 432, "cannon"})
      assert_action(zone, {:spawn, 50_761, {_, _, _}, _})
      kill_all(zone, player, 50_758)
      assert eventually(fn -> not running?(zone, 432) end, 3_000)
      assert state_of(zone).complete, "the finale ends the adventure"
      assert_action(zone, {:spawn, 36_869, {_, _, _}, _})
    end

    test "All Aboard: the guards fight a player who rides along standing still" do
      zone = adventure_zone([17_742])
      player = join(zone, Stage.anchor(39_450))
      stage(zone, 432)
      assert eventually(fn -> running?(zone, 432) end, 3_000)
      adv(zone, 432, 1975)
      assert eventually(fn -> length(live(zone, 17_742)) == 4 end, 4_000)
      [lead] = live(zone, 17_741)
      state = fn -> :sys.get_state(Instance.via_tuple(elem(zone, 0), elem(zone, 1))) end
      # On the deck among them; the client says so once (SetPlatform) and then sends nothing.
      deck = BezgelorWorld.Zone.Platforms.to_world(state.().platforms[lead.entity.guid], System.monotonic_time(:millisecond), {0.0, 6.1, 14.5})
      go_to(zone, player, deck)
      Instance.player_platform(zone, player, lead.entity.guid)
      assert eventually(fn -> Enum.any?(actions(zone), &match?({_, {:cast, _, 32_258, _}}, &1)) or Enum.any?(actions(zone), &match?({_, {:cast, _, 32_258, _, _}}, &1)) end, 8_000), "no flames"
      assert eventually(fn -> distance(state.().entities[player].position, deck) > 4.0 end, 5_000), "the zone left the rider behind"
      for c <- live(zone, 17_742), do: assert(distance(c.entity.position, state.().entities[player].position) < 6.0)
    end

    test "a stage whose event failed starts again after a pause (the explosives not planted in time)" do
      zone = adventure_zone()
      join(zone)
      stage(zone, 432)
      assert eventually(fn -> running?(zone, 432) end, 3_000)
      adv(zone, 432, 1975)
      activity(zone, {:stop, 432, :failure})
      assert eventually(fn -> not running?(zone, 432) end, 3_000)
      assert_action(zone, {:timer, {:retry, 432}, 8_000})
      timer(zone, {:retry, 432})
      assert eventually(fn -> running?(zone, 432) end, 3_000)
      assert status_of(zone, 432, 1975) == :active, "from the beginning"
    end

    test "Raid Warning: the three skiffs are open at once; who attacks goes by the order they are disarmed in" do
      zone = adventure_zone()
      player = join(zone, Stage.anchor(38_898))
      stage(zone, 430)
      assert eventually(fn -> status_of(zone, 430, 205) == :active end, 3_000)
      # (an 18 s wait: only its clock ends it)
      trigger(zone, "Steps", :on_signal, [:succeed, {430, 205}])
      assert eventually(fn -> Enum.map([50_448, 50_449, 50_450], &length(live(zone, &1))) == [1, 1, 1] end, 3_000)
      assert Enum.map([1814, 1815, 1816], &status_of(zone, 430, &1)) == [:active, :active, :active]
      assert Enum.map([2161, 2162, 2163], &status_of(zone, 430, &1)) == [:inactive, :inactive, :inactive]

      # The last of the list first: its attackers are the first kind all the same, at the place their objective names.
      for {skiff, attack, place, kinds} <- [
            {1816, 2163, 40_217, %{18_516 => 1, 18_517 => 2}},
            {1814, 2161, 40_215, %{17_949 => 1, 49_118 => 2}},
            {1815, 2162, 40_216, %{17_949 => 3}}
          ] do
        assert status_of(zone, 430, 2169) == :inactive
        adv(zone, 430, skiff)
        assert eventually(fn -> status_of(zone, 430, attack) == :active end, 3_000)
        near = fn -> for id <- [18_516, 18_517, 17_949, 49_118], c <- live(zone, id), distance(c.entity.position, Stage.anchor(place)) < 8.0, do: {id, c.entity.guid} end
        assert eventually(fn -> near.() |> Enum.map(&elem(&1, 0)) |> Enum.frequencies() == kinds end, 3_000), inspect(near.())
        [{_, last} | others] = near.()
        for {_, guid} <- others, do: damage(zone, guid, player, @sturdy)
        assert eventually(fn -> length(near.()) == 1 end, 3_000)
        assert status_of(zone, 430, attack) == :active, "each counts once"
        damage(zone, last, player, @sturdy)
        assert eventually(fn -> status_of(zone, 430, attack) == :succeeded end, 3_000)
      end

      assert eventually(fn -> status_of(zone, 430, 2169) == :active end, 3_000)
    end

    test "Priority Target: the controls are the desks of the map, the force field goes with the third, and Arsenax fights once his two guards are down" do
      zone = adventure_zone()
      player = join(zone, Stage.anchor(45_894))
      stage(zone, 433)
      assert eventually(fn -> length(live(zone, 49_485)) == 3 end, 3_000)
      # (prop of the building's layout, the building on the map)
      assert zone |> live(49_485) |> Enum.map(&{Bitwise.bsr(&1.spawn_def.active_prop_id, 32), Bitwise.band(&1.spawn_def.active_prop_id, 0xFFFFFFFF)}) |> Enum.sort() ==
               [{50, 5_295_088}, {96, 5_295_088}, {189, 5_295_788}]

      assert length(live(zone, 17_745)) == 6
      assert [door] = live(zone, 27_205)
      assert distance(door.entity.position, Stage.anchor(45_046)) > 35.0, "it stands in the church's front, not beside Arsenax"
      adv(zone, 433, 1969, 3)
      assert eventually(fn -> status_of(zone, 433, 780) == :active and live(zone, 27_205) == [] end, 3_000)
      adv(zone, 433, 780)
      assert eventually(fn -> live(zone, 17_928) != [] end, 3_000)
      boss = hd(live(zone, 17_928)).entity.guid
      flags = Instance.get_creature(zone, boss).script_flags
      assert flags[:passive] && flags[:invulnerable]
      adv(zone, 433, 195)
      assert eventually(fn -> status_of(zone, 433, 2177) == :active end, 3_000)
      adv(zone, 433, 2177)
      guards = fn -> live(zone, 17_932) ++ live(zone, 52_719) end
      assert eventually(fn -> length(guards.()) == 2 end, 3_000)
      assert Instance.get_creature(zone, boss).script_flags[:invulnerable], "he watches his guards"
      for g <- guards.(), do: damage(zone, g.entity.guid, player, @sturdy)
      assert eventually(fn -> not Map.get(Instance.get_creature(zone, boss).script_flags, :invulnerable, false) end, 3_000)
      assert_action(zone, {:set_faction, {:spawned, :hy_s433_boss}, 1_452})
      assert status_of(zone, 433, 196) == :active
    end

    test "Coup de Grace: the escort walks with a player near, three waves and Twilo Pim, the citizens help against Rhadman" do
      zone = adventure_zone([48_778])
      player = join(zone, Stage.anchor(39_000))
      stage(zone, 434)
      assert eventually(fn -> live(zone, 17_777) != [] end, 3_000)
      adv(zone, 434, 1841)
      assert eventually(fn -> Map.has_key?(state_of(zone).walkers, "s434_lysion") end, 3_000)
      # He goes stretch by stretch and waits at the end of each for a player.
      stretches = state_of(zone).walkers["s434_lysion"].path
      go_to(zone, player, Stage.anchor(38_945))
      timer(zone, {:walk, "s434_lysion"})
      assert state_of(zone).walkers["s434_lysion"].leg == 0, "he goes on without the group"

      for stretch <- stretches do
        assert [%{move: %{points: [_ | points]}} = lysion] = live(zone, 17_777)
        assert points == stretch
        # (the timer comes early here: he has only set out)
        go_to(zone, player, lysion.entity.position)
        timer(zone, {:walk, "s434_lysion"})
      end

      assert eventually(fn -> positions_of(zone, 48_597) == [{-2601.32, -876.06, -1783.41}] end, 4_000), "the panel stands once he has arrived: #{inspect(state_of(zone).walkers)}"
      assert offered?(zone, player, 48_597)
      adv(zone, 434, 1823)
      assert eventually(fn -> status_of(zone, 434, 1824) == :active end, 3_000)
      assert eventually(fn -> live(zone, 17_857) != [] end, 3_000)
      # (client test: some hung in the air. The square before the controls lies at -881, its steps rise to -879.5.)
      for {x, y, _} <- positions_of(zone, 17_859), x < -2600, do: assert_in_delta(y, -881.0, 0.3)

      for id <- [17_857, 17_858, 17_859, 18_509], do: kill_all(zone, player, id)
      assert eventually(fn -> count_of(zone, 434, 1824) == 1 end, 3_000)
      for id <- [17_857, 17_858, 18_509], do: kill_all(zone, player, id)
      assert eventually(fn -> count_of(zone, 434, 1824) == 2 end, 3_000)
      assert eventually(fn -> live(zone, 48_778) != [] end, 3_000), "Twilo Pim is the third wave"
      kill_all(zone, player, 48_778)
      assert eventually(fn -> status_of(zone, 434, 1824) == :succeeded end, 3_000)
      assert eventually(fn -> live(zone, 48_613) != [] and live(zone, 17_733) != [] end, 3_000), "Rhadman and the square's citizens"

      citizen = hd(live(zone, 17_733))
      before = Instance.get_creature(zone, hd(live(zone, 48_613)).entity.guid).entity.health
      activated(zone, player, 17_733, citizen.entity.guid)
      timer(zone, {:stage, 434, "rebels"})
      assert eventually(fn -> Instance.get_creature(zone, hd(live(zone, 48_613)).entity.guid).entity.health < before end, 3_000)
    end
  end

  describe "the medal clocks, deaths and the end" do
    test "the 30 and 25 minutes take the silver and gold carriers; a wipe takes gold and the deathless carrier" do
      zone = adventure_zone()
      player = join(zone)
      activity(zone, {:stop, 418, :success})
      assert eventually(fn -> running?(zone, 419) end, 4_000)

      timer(zone, :silver_clock)
      assert eventually(fn -> status_of(zone, 419, 5237) == :failed end, 3_000)
      assert status_of(zone, 419, 5238) == :active

      trigger(zone, "HycrestInsurrection", :on_unit_death, [%{type: :player, guid: player}, nil])
      assert eventually(fn -> status_of(zone, 419, 5238) == :failed and status_of(zone, 419, 5239) == :failed end, 3_000)
      assert state_of(zone).deaths == 1 and state_of(zone).wipes == 1
    end

    test "the finale completes event 419 and the medal carries the points: bronze with the clocks lost, gold with them held" do
      for {lose_clock, tier} <- [{false, 3}, {true, 1}] do
        zone = adventure_zone([50_758])
        join(zone, Stage.anchor(13_143))
        activity(zone, {:stop, 418, :success})
        assert eventually(fn -> running?(zone, 419) end, 4_000)
        if lose_clock, do: (timer(zone, :silver_clock); timer(zone, :gold_clock))
        Instance.scripts(zone, {:signal_maps, "stage", %{event: 433, stage_no: 5}})
        assert eventually(fn -> running?(zone, 433) end, 3_000)
        activity(zone, {:stop, 433, :success})
        assert eventually(fn -> not running?(zone, 419) end, 4_000), "event 419 did not finish: #{inspect(script_errors(zone), limit: 2)}"
        last = event(zone, 419)
        assert last.status == :success
        assert Map.values(last.medals) == [tier], inspect(last.medals)

        # the group finder hears of the end, the achievements come, and the exit stands where the finale was
        assert_action(zone, {:match, :finish, :success})
        awarded = for {_, {:award, :players, id}} <- actions(zone), do: id
        medals = Enum.take([3347, 3348, 3349], tier)
        assert Enum.sort(awarded) == Enum.sort(medals ++ [3351, 4684, 4685, 4686])
        assert_action(zone, {:spawn, 36_869, {-2263.0, -865.0, -1862.0}, _})
      end
    end

    test "Hide in Crowds: while every living player is in a crowd the guards ignore the group; one leaving makes them see again" do
      zone = adventure_zone()
      player = join(zone)
      signal = fn on, crowd -> Instance.scripts(zone, {:signal_maps, "crowd_hide", %{guid: player, on: on, crowd: crowd}}) end
      signal.(true, 1)
      assert_action(zone, {:set_flags, {:creature_id, 17_929}, %{passive: true}})
      signal.(true, 2)
      signal.(false, 1)
      assert state_of(zone).unseen, "still in the second crowd"
      signal.(false, 2)
      assert eventually(fn -> not state_of(zone).unseen end, 3_000)
      assert_action(zone, {:set_flags, {:creature_id, 17_929}, %{passive: false}})
    end
  end
end
