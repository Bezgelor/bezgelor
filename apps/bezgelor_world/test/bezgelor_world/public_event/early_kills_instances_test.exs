defmodule BezgelorWorld.PublicEvent.EarlyKillsInstancesTest do
  @moduledoc """
  A unit that falls before its step is open counts when the step opens (`early_kills` of the event's definition), in the
  instances where it does not come back: the organism of the crew quarters in Evil from the Ether, Captain Rotfin in Deep Space
  Exploration, Axiom in Rage Logic, the bosses of the three wings in the Sanctuary of the Swordmaiden, and Star-Eater and Alpha
  Cassus in the Redmoon Terror. In the Sanctuary the relics too: one pressed before their step is open stays where it lies.

  What falls early falls to a player's own shot (a Spellslinger's Arcane Missiles, 25 m), Axiom excepted, and a relic is used through
  the call the client's press makes.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorCore.Telegraph
  alias BezgelorWorld.PublicEvent.Definitions
  alias BezgelorWorld.Script.{Context, Registry}

  alias BezgelorWorld.Scripts.{
    DeepSpaceExploration,
    EvilFromTheEther,
    RageLogic,
    RageLogicSpeeders
  }

  alias BezgelorWorld.Zone.CreatureCombat

  @moduletag timeout: 180_000

  @spellslinger 7
  # Arcane Missiles (Spell4Base).
  @missiles 27_736
  @sturdy 1_000_000_000

  # -- helpers -----------------------------------------------------------------------------------------

  # The instance as it is played: its own spawns, and the scripts bound to them.
  defp instance_zone(world, events, instance) do
    scripts =
      for b <- Registry.all(),
          b.type == :creature or (b.type == :map and b.id == world) or
            (b.type == :public_event and b.id in events),
          do: {b.type, [b.id], b.module, b.args}

    zone =
      start_zone(
        world_id: world,
        instance_id: 730_000 + System.unique_integer([:positive]),
        instance: Map.merge(%{owner: nil, defeated: []}, instance),
        scripts: scripts
      )

    event = hd(events)

    assert eventually(fn -> public_events(zone)[event] end, 5_000),
           "event #{event} did not start: #{inspect(script_errors(zone), limit: 4)}"

    zone
  end

  defp join(zone, position, level) do
    player =
      enter(zone, connection(),
        position: position,
        character: %{level: level, class: @spellslinger}
      )

    :ok = Instance.update_entity(zone, player, &%{&1 | health: @sturdy, max_health: @sturdy})
    player
  end

  defp objective(zone, event, id) do
    case public_events(zone)[event] do
      nil -> nil
      e -> Enum.find(e.objective_states, &(&1.id == id))
    end
  end

  defp status(zone, event, id), do: Map.get(objective(zone, event, id) || %{}, :status)

  defp await_status(zone, event, id, wanted, ms \\ 15_000) do
    assert eventually(fn -> status(zone, event, id) == wanted end, ms),
           "objective #{id} is #{inspect(objective(zone, event, id))}, not #{wanted}"
  end

  # An earlier step, done from outside once it is open.
  defp done(zone, event, id, n \\ 1) do
    await_status(zone, event, id, :active)
    activity(zone, {:advance, event, id, n})
    await_status(zone, event, id, :succeeded)
  end

  defp live(zone, creature_id, at, range \\ 60.0),
    do: zone |> creatures_of(creature_id, at, range) |> Enum.filter(&(&1.ai.state != :dead))

  defp stand(zone, player, at, rotation \\ {0.0, 0.0, 0.0}) do
    Instance.player_moved(zone, player, at, rotation)
    :ok = Instance.update_entity(zone, player, &%{&1 | position: at, rotation: rotation})
  end

  # The player stands at `from` and fires at the creature of `at` until it is dead. It has one point of health left: how long a fight
  # takes is not the question, and a hit can be deflected.
  defp shoot_dead(zone, player, creature_id, at, from, tries \\ 10) do
    case live(zone, creature_id, at) do
      [] ->
        :ok

      [c | _] when tries > 0 ->
        guid = c.entity.guid

        :ok =
          Instance.update_creature(
            zone,
            guid,
            &put_in(&1.entity.health, min(&1.entity.health, 1))
          )

        aim = CreatureCombat.current_position(c, System.monotonic_time(:millisecond))
        stand(zone, player, from, {Telegraph.angle_to(from, aim), 0.0, 0.0})

        Instance.cast_spell(zone, player, %{
          spell4_base_id: @missiles,
          target_id: guid,
          client_cast_id: System.unique_integer([:positive])
        })

        eventually(fn -> live(zone, creature_id, at) == [] end, 2_500)
        shoot_dead(zone, player, creature_id, at, from, tries - 1)

      _ ->
        flunk("#{creature_id} does not die of a player's shots")
    end
  end

  defp await_live(zone, creature_id, at, range \\ 60.0) do
    assert eventually(fn -> live(zone, creature_id, at, range) != [] end, 5_000),
           "no #{creature_id}: #{inspect(script_errors(zone), limit: 4)}"
  end

  defp away({x, y, z}, metres), do: {x, y, z + metres}

  defp wl(id) do
    {:ok, w} = BezgelorData.get_world_location(id)
    {w.position0 / 1, w.position1 / 1, w.position2 / 1}
  end

  # An expedition with its steps and their creatures, and a player whom its creatures cannot kill.
  defp expedition(map_script, event_script, event, position, level) do
    zone =
      start_zone(
        scripts:
          for(map <- List.wrap(map_script), do: {:map, :all, map, nil}) ++
            [{:public_event, [event], event_script, nil}]
      )

    player = join(zone, position, level)
    BezgelorWorld.GodMode.set(player, true)
    on_exit(fn -> BezgelorWorld.GodMode.set(player, false) end)
    {zone, player}
  end

  test "the definitions name them" do
    assert Definitions.get(781).early_kills == [4975]
    assert Definitions.get(447).early_kills == [1998]
    assert Definitions.get(214).early_kills == [791]
    assert Definitions.get(166).early_kills == [480, 483, 486]
    assert Definitions.get(705).early_kills == [4556, 4620]
  end

  # -- Evil from the Ether ---------------------------------------------------------------------------------

  describe "Evil from the Ether" do
    @evil 781
    @organism 71_621
    @organism_at {-52.67, -845.479, 118.806}

    test "the organism of the crew quarters, shot from outside, does both steps of the room" do
      {zone, player} = expedition(EvilFromTheEther, EvilFromTheEther.Event, @evil, wl(50_210), 25)
      assert eventually(fn -> public_events(zone)[@evil] end, 3_000)

      done(zone, @evil, 4895)
      stand(zone, player, wl(50_278))

      for {id, n} <- [{4937, 1}, {4956, 3}, {4957, 1}, {4938, 1}, {4939, 1}],
          do: done(zone, @evil, id, n)

      stand(zone, player, wl(50_631))
      await_status(zone, @evil, 4940, :succeeded)
      done(zone, @evil, 4941, 2)

      # The way in is open, and the organism stands inside.
      await_status(zone, @evil, 4974, :active)
      await_live(zone, @organism, @organism_at)

      room = wl(50_622)
      outside = away(room, -20.0)
      assert Context.distance(outside, room) > 12.0
      shoot_dead(zone, player, @organism, @organism_at, outside)

      # Nobody has gone in: its death does "Enter the Crew Quarters" too (CrewQuartersTest).
      await_status(zone, @evil, 4974, :succeeded)
      await_status(zone, @evil, 4975, :succeeded)
      await_status(zone, @evil, 4978, :active)
      assert script_errors(zone) == []
    end
  end

  # -- Deep Space Exploration ------------------------------------------------------------------------------------

  describe "Deep Space Exploration" do
    @deep_space 447
    @rotfin 48_703
    @rotfin_at {-335.01, -88.34, -610.27}

    test "Captain Rotfin, shot from outside his quarters, counts once somebody has gone in" do
      {zone, player} =
        expedition(
          DeepSpaceExploration,
          DeepSpaceExploration.Event,
          @deep_space,
          wl(38_906),
          35
        )

      await_status(zone, @deep_space, 1843, :active)
      stand(zone, player, wl(39_025))
      await_status(zone, @deep_space, 1843, :succeeded)

      for {id, n} <- [{1844, 1}, {1851, 8}, {2000, 1}, {1965, 1}, {1845, 4}, {1846, 20}],
          do: done(zone, @deep_space, id, n)

      await_status(zone, @deep_space, 1999, :active)
      await_live(zone, @rotfin, @rotfin_at)

      quarters = wl(39_584)
      outside = away(quarters, 20.0)
      shoot_dead(zone, player, @rotfin, @rotfin_at, outside)
      assert status(zone, @deep_space, 1999) == :active, "nobody has gone in yet"
      assert status(zone, @deep_space, 1998) == :inactive

      stand(zone, player, quarters)
      await_status(zone, @deep_space, 1999, :succeeded)
      await_status(zone, @deep_space, 1998, :succeeded)
      await_status(zone, @deep_space, 1847, :active)
      assert script_errors(zone) == []
    end
  end

  # -- Rage Logic ------------------------------------------------------------------------------------------------

  describe "Rage Logic" do
    @positron 213
    @asteroid 214
    @axiom 32_326
    # (somewhere in his control room)
    @control_room {-214.8, -837.3, -65.7}

    # (Axiom's own faction is at peace with players here, so he falls to damage in the player's name, not to a shot.)
    test "Axiom, felled before anybody was at the marker in his control room, counts when it is reached, and the run ends" do
      {zone, player} =
        expedition([RageLogic, RageLogicSpeeders], RageLogic.Event, @asteroid, wl(24_958), 28)

      # The vehicle choice, made with nobody in a speeder, takes the group down to the asteroid and begins its event.
      await_status(zone, @positron, 781, :active)
      activity(zone, {:advance, @positron, 781, 1})

      assert eventually(
               fn -> match?(%{status: :active}, public_events(zone)[@asteroid]) end,
               10_000
             )

      for {id, n} <- [{783, 50}, {784, 3}], do: done(zone, @asteroid, id, n)
      await_status(zone, @asteroid, 786, :active)
      stand(zone, player, wl(36_417))
      await_status(zone, @asteroid, 786, :succeeded)

      required = List.flatten(Definitions.get(@asteroid).sequence)

      for {id, n} <- [{787, 6}, {789, 20}, {788, 10}, {1529, 1}],
          id in required,
          do: done(zone, @asteroid, id, n)

      await_status(zone, @asteroid, 790, :active)
      stand(zone, player, wl(24_994))
      await_status(zone, @asteroid, 790, :succeeded)

      # The teleporter's way out, 53 m before the marker.
      stand(zone, player, wl(49_650))
      await_live(zone, @axiom, @control_room, 300.0)
      [axiom] = live(zone, @axiom, @control_room, 300.0)
      damage(zone, axiom.entity.guid, player, 100_000_000)
      assert eventually(fn -> live(zone, @axiom, @control_room, 300.0) == [] end, 3_000)
      assert status(zone, @asteroid, 5107) == :active, "nobody was at the marker yet"
      assert status(zone, @asteroid, 791) == :inactive

      stand(zone, player, wl(51_033))
      await_status(zone, @asteroid, 5107, :succeeded)
      await_status(zone, @asteroid, 791, :succeeded)

      assert eventually(fn -> public_events(zone)[@asteroid].status == :success end, 5_000)
      assert script_errors(zone) == []
    end
  end

  # -- the Sanctuary of the Swordmaiden -----------------------------------------------------------------------

  describe "the Sanctuary of the Swordmaiden" do
    @defiled 166
    @shallaos {28_600, {4259.54, -799.45, -3886.19}}
    # {boss, where, its step, its relic}
    @wings [
      {28_721, {4033.02, -773.21, -2560.41}, 480, 28_638},
      {28_727, {3607.26, -728.58, -3484.01}, 483, 28_643},
      {28_733, {5040.48, -758.07, -3319.17}, 486, 28_644}
    ]

    defp sanctuary do
      zone = instance_zone(1271, [@defiled, 202], %{kind: :dungeon, difficulty: 0})
      await_status(zone, @defiled, 479, :active)
      {zone, join(zone, away(elem(@shallaos, 1), -60.0), 50)}
    end

    defp fell(zone, player, {boss, at}) do
      await_live(zone, boss, at)
      shoot_dead(zone, player, boss, at, away(at, 8.0))
    end

    # The relic a boss left (it lies some 10 m from where the boss stood).
    defp relic(zone, relic, at) do
      assert eventually(fn -> creatures_of(zone, relic, at, 30.0) != [] end, 3_000),
             "no relic #{relic}"

      hd(creatures_of(zone, relic, at, 30.0)).entity
    end

    # The player steps up to the relic and presses it, as the client does, until its spell (2.5 s) has gone off: a press right after a
    # shot, or one that is interrupted, does nothing.
    defp press(zone, player, relic, tries \\ 4) do
      stand(zone, player, away(relic.position, 2.0))
      collect_packets_for(100)
      id = System.unique_integer([:positive])
      Instance.activate_unit(zone, player, relic.guid, :cast, id)

      cond do
        went_off?(collect_packets_for(3_500), id) -> :ok
        tries > 1 -> press(zone, player, relic, tries - 1)
        true -> flunk("the relic's spell never goes off")
      end
    end

    # Was the player's press `id` taken up, and did its cast go off (ServerSpellConfirmCast names the press and the cast,
    # ServerSpellGo the cast)?
    defp went_off?(packets, id) do
      Enum.any?(packets, fn
        {:server_spell_confirm_cast, <<^id::little-32, cast::little-32, _::binary>>} ->
          Enum.any?(
            packets,
            &match?({:server_spell_go, <<^cast::little-32, _::binary>>}, &1)
          )

        _ ->
          false
      end)
    end

    defp taken?(zone, relic), do: match?(nil, Instance.get_creature(zone, relic.guid))

    test "the bosses of the wings, felled before Shallaos, count when she falls, and their relics can be taken then" do
      {zone, player} = sanctuary()

      for {boss, at, step, _relic} <- @wings do
        fell(zone, player, {boss, at})
        assert status(zone, @defiled, step) == :inactive
      end

      assert status(zone, @defiled, 479) == :active

      fell(zone, player, @shallaos)
      await_status(zone, @defiled, 479, :succeeded)
      for {_, _, step, _} <- @wings, do: await_status(zone, @defiled, step, :succeeded)
      await_status(zone, @defiled, 481, :active)

      for {{_boss, at, _step, relic}, n} <- Enum.with_index(@wings, 1) do
        relic = relic(zone, relic, at)
        press(zone, player, relic)

        assert eventually(fn -> objective(zone, @defiled, 481).count == n end, 3_000),
               "relic #{n} does not count"
      end

      await_status(zone, @defiled, 481, :succeeded)
      await_status(zone, @defiled, 482, :active)
      assert script_errors(zone) == []
    end

    test "a relic pressed before Shallaos has fallen stays, and is there when it counts" do
      {zone, player} = sanctuary()
      {boss, at, _step, relic} = hd(@wings)
      fell(zone, player, {boss, at})

      relic = relic(zone, relic, at)
      press(zone, player, relic)
      refute taken?(zone, relic), "the relic is gone, and it did not count"
      assert status(zone, @defiled, 481) == :inactive

      fell(zone, player, @shallaos)
      await_status(zone, @defiled, 481, :active)
      press(zone, player, relic)
      assert eventually(fn -> objective(zone, @defiled, 481).count == 1 end, 3_000)
      assert eventually(fn -> taken?(zone, relic) end, 3_000), "the relic is taken"
      assert script_errors(zone) == []
    end
  end

  # -- the Redmoon Terror --------------------------------------------------------------------------------------

  describe "the Redmoon Terror" do
    @raid 705
    @star_eater 72_758
    @star_eater_at {-4.3, 351.2, 493.3}
    @turret 75_645

    @navigation_core 73_622
    @alpha_cassus 66_154
    @starmap_at {-76.78, -95.0, 356.81}

    # The raid with everything up to Mordechai done: the seven turrets and Star-Eater stand on the deck.
    defp on_the_deck do
      zone = instance_zone(3032, [@raid], %{kind: :raid, difficulty: 1})
      player = join(zone, away(@star_eater_at, -70.0), 50)

      for id <- [4590, 4558, 4549, 4550, 4554], do: done(zone, @raid, id)
      await_status(zone, @raid, 4555, :active)
      await_live(zone, @star_eater, @star_eater_at)
      assert length(live(zone, @turret, @star_eater_at)) == 7
      {zone, player}
    end

    defp fell_star_eater(zone, player),
      do: shoot_dead(zone, player, @star_eater, @star_eater_at, away(@star_eater_at, -20.0))

    defp fell_turrets(zone, player) do
      for t <- live(zone, @turret, @star_eater_at),
          do: damage(zone, t.entity.guid, player, 100_000_000)

      await_status(zone, @raid, 4555, :succeeded)
    end

    test "Star-Eater, felled while one of the turrets still stands, counts when the last of them is gone" do
      {zone, player} = on_the_deck()
      fell_star_eater(zone, player)
      assert status(zone, @raid, 4555) == :active
      assert status(zone, @raid, 4556) == :inactive

      fell_turrets(zone, player)
      await_status(zone, @raid, 4556, :succeeded)
      await_status(zone, @raid, 4620, :active)
      assert script_errors(zone) == []
    end

    test "Alpha Cassus, felled after Star-Eater with turrets still up, counts too" do
      {zone, player} = on_the_deck()
      fell_star_eater(zone, player)

      # The simulation in the Navigation Core brings him in.
      stand(zone, player, away(@starmap_at, 10.0))

      trigger(zone, "RedmoonTerror", :on_activate, [
        %{guid: player, name: "Scripted"},
        %{creature_id: @navigation_core},
        :interact
      ])

      await_live(zone, @alpha_cassus, @starmap_at)
      shoot_dead(zone, player, @alpha_cassus, @starmap_at, away(@starmap_at, 12.0))
      assert status(zone, @raid, 4555) == :active
      assert status(zone, @raid, 4620) == :inactive

      fell_turrets(zone, player)
      for id <- [4556, 4620], do: await_status(zone, @raid, id, :succeeded)
      await_status(zone, @raid, 4621, :active)
      assert script_errors(zone) == []
    end
  end
end
