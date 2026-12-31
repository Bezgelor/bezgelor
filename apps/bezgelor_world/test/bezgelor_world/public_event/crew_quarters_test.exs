defmodule BezgelorWorld.PublicEvent.CrewQuartersTest do
  @moduledoc """
  The crew quarters of Evil from the Ether (event 781, world 3404): "Enter the Crew Quarters" (4974) and "Defeat the Etheric
  Organism" (4975). The organism appears with the first of the two steps and does not come back, so whatever a group does first
  (goes in, or kills it from the door), both steps are done, once, and the teleporter's controls (4978) come next.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorCore.Telegraph
  alias BezgelorData.ZoneMap
  alias BezgelorProtocol.WorldZone
  alias BezgelorWorld.PublicEvent.Definitions
  alias BezgelorWorld.Scripts.EvilFromTheEther
  alias BezgelorWorld.Zone.CreatureCombat

  @moduletag timeout: 180_000

  @world 3404
  @event 781
  @enter 4974
  @defeat 4975
  @controls 4978

  @organism 71_621
  @organism_at {-52.67, -845.479, 118.806}
  # WorldZone "Crew Quarters", and the captured door into it (Creature2 71266, phase 10).
  @quarters 4828
  @door {-53.398, -844.355, 76.677}

  @spellslinger 7
  # Arcane Missiles (Spell4Base), 25 m.
  @missiles 27_736
  @sturdy 1_000_000_000

  # -- helpers -----------------------------------------------------------------------------------------

  defp wl(id) do
    {:ok, w} = BezgelorData.get_world_location(id)
    {w.position0 / 1, w.position1 / 1, w.position2 / 1}
  end

  # In front of the organism, outside the step's own circle (12 m).
  defp outside do
    {x, y, z} = wl(50_622)
    {x, y, z - 20.0}
  end

  defp quarters_zone(difficulty) do
    start_zone(
      scripts: [
        {:map, :all, EvilFromTheEther, nil},
        {:public_event, [@event], EvilFromTheEther.Event, nil}
      ],
      instance: %{kind: :expedition, owner: nil, difficulty: difficulty, defeated: []}
    )
  end

  defp join(zone, position, difficulty, id \\ 7_701) do
    guid =
      enter(zone, connection(),
        id: id,
        position: position,
        character: %{level: if(difficulty == 1, do: 50, else: 25), class: @spellslinger}
      )

    :ok = Instance.update_entity(zone, guid, &%{&1 | health: @sturdy, max_health: @sturdy})
    BezgelorWorld.GodMode.set(guid, true)
    on_exit(fn -> BezgelorWorld.GodMode.set(guid, false) end)
    guid
  end

  defp objective(zone, id) do
    with %{} = event <- public_events(zone)[@event],
         do: Enum.find(event.objective_states, &(&1.id == id))
  end

  defp status(zone, id), do: Map.get(objective(zone, id) || %{}, :status)

  defp await_status(zone, id, wanted) do
    assert eventually(fn -> status(zone, id) == wanted end, 15_000),
           "objective #{id} is #{inspect(objective(zone, id))}, not #{wanted}"
  end

  # An earlier step, done from outside once it is open.
  defp done(zone, id, n) do
    await_status(zone, id, :active)
    activity(zone, {:advance, @event, id, n})
    await_status(zone, id, :succeeded)
  end

  defp stand(zone, player, at, rotation \\ {0.0, 0.0, 0.0}) do
    Instance.player_moved(zone, player, at, rotation)
    :ok = Instance.update_entity(zone, player, &%{&1 | position: at, rotation: rotation})
  end

  # A gather step wants whoever stands there: before its first tick it wants nobody, and an advance is lost.
  defp gathered(zone, player, id, at) do
    await_status(zone, id, :active)
    stand(zone, player, at)
    await_status(zone, id, :succeeded)
  end

  defp organisms(zone),
    do:
      zone |> creatures_of(@organism, @organism_at, 60.0) |> Enum.filter(&(&1.ai.state != :dead))

  # The player stands at `from` and fires until the organism is dead. It has one point of health left: how long a fight takes is
  # not the question, and a hit can be deflected.
  defp shoot_dead(zone, player, from, tries \\ 10) do
    case organisms(zone) do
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

        eventually(fn -> organisms(zone) == [] end, 2_500)
        shoot_dead(zone, player, from, tries - 1)

      _ ->
        flunk("the organism does not die of a player's shots")
    end
  end

  # The run up to the crew quarters: the way in is open and the organism stands inside. `before` is what happens just before
  # the way opens.
  defp at_the_quarters(difficulty, before \\ fn _zone, _player -> :ok end) do
    record_run()
    zone = quarters_zone(difficulty)
    player = join(zone, wl(50_210), difficulty)
    up_to_the_quarters(zone, player, before)

    assert eventually(fn -> organisms(zone) != [] end, 5_000),
           "no organism: #{inspect(script_errors(zone), limit: 4)}"

    assert length(organisms(zone)) == 1
    {zone, player}
  end

  defp up_to_the_quarters(zone, player, before) do
    assert eventually(fn -> public_events(zone)[@event] end, 3_000)

    done(zone, 4895, 1)
    stand(zone, player, wl(50_278))
    for {id, n} <- [{4937, 1}, {4956, 3}, {4957, 1}, {4938, 1}, {4939, 1}], do: done(zone, id, n)
    stand(zone, player, wl(50_631))
    await_status(zone, 4940, :succeeded)
    before.(zone, player)
    done(zone, 4941, 2)
  end

  # Going in opens the fight, and nothing killed before counts for it.
  defp assert_waits_for_its_own_kill(zone, player) do
    await_status(zone, @enter, :active)
    Process.sleep(1_500)
    assert status(zone, @enter) == :active
    Instance.zone_entered(zone, player, @quarters)
    await_status(zone, @enter, :succeeded)
    await_status(zone, @defeat, :active)
    Process.sleep(1_500)
    assert %{status: :active, count: 0} = objective(zone, @defeat)
  end

  # Both steps done once each, the next one open and untouched.
  defp assert_goes_on(zone) do
    await_status(zone, @enter, :succeeded)
    await_status(zone, @defeat, :succeeded)
    await_status(zone, @controls, :active)
    assert %{count: 1} = objective(zone, @enter)
    assert %{count: 1} = objective(zone, @defeat)
    assert %{count: 0} = objective(zone, @controls)
    assert script_errors(zone) == []
  end

  # What the run told since the test began: how often each step was done, and how often each character was paid.
  defp record_run do
    id = "crew-quarters-#{System.unique_integer([:positive])}"
    test = self()

    :telemetry.attach_many(
      id,
      [[:bezgelor, :public_event, :objective], [:bezgelor, :public_event, :finished]],
      fn
        [_, _, :objective], _, %{event_id: @event, status: :succeeded, objective_id: oid}, _ ->
          send(test, {:step_done, oid})

        [_, _, :finished], _, %{public_event_id: @event, character_id: character}, _ ->
          send(test, {:paid, character})

        _, _, _, _ ->
          :ok
      end,
      nil
    )

    on_exit(fn -> :telemetry.detach(id) end)
  end

  defp told(kind, acc \\ []) do
    receive do
      {^kind, what} -> told(kind, [what | acc])
    after
      0 -> Enum.frequencies(acc)
    end
  end

  # The rest of the run, from the teleporter's controls to the last talk: it ends once, with each step done once and one
  # reward for the player.
  defp assert_ends_once(zone, player) do
    for {id, n} <- [{4978, 1}, {4976, 1}, {4977, 2}], do: done(zone, id, n)
    gathered(zone, player, 4979, wl(50_632))
    gathered(zone, player, 4920, wl(50_348))
    done(zone, 4921, 1)
    gathered(zone, player, 4922, wl(50_349))

    for {id, n} <- [{4923, 3}, {4924, 1}, {4925, 1}, {5013, 1}, {4927, 1}, {4948, 1}],
        do: done(zone, id, n)

    assert eventually(fn -> match?(%{status: :success}, public_events(zone)[@event]) end, 5_000)
    Process.sleep(500)
    steps = told(:step_done)
    assert %{@enter => 1, @defeat => 1, @controls => 1} = steps
    assert Enum.all?(steps, fn {_, n} -> n == 1 end), "steps done twice: #{inspect(steps)}"
    assert told(:paid) == %{7_701 => 1}
  end

  # -- tests -------------------------------------------------------------------------------------------

  test "the definition names the zone, the kill and the kill made early" do
    d = Definitions.get(@event)
    assert d.enter_zones == %{@enter => @quarters}
    assert d.early_kills == [@defeat]
    assert d.credit[@enter].kill == d.credit[@defeat].kill
    assert @organism in d.credit[@enter].kill
  end

  @tag :terrain
  test "the zone of the crew quarters begins at its door" do
    zone_at = fn position ->
      {:ok, map_zone} = ZoneMap.zone_at(@world, position)
      WorldZone.interior_at(@world, position, map_zone)
    end

    {x, y, z} = @door
    assert zone_at.({x, y, z + 1.0}) == {:ok, @quarters}
    assert zone_at.({x, y, z + 20.0}) == {:ok, @quarters}
    refute zone_at.({x, y, z - 5.0}) == {:ok, @quarters}
    # (where the group stands when the step opens)
    refute zone_at.(wl(50_631)) == {:ok, @quarters}
  end

  for {name, difficulty} <- [{"normal", 0}, {"veteran", 1}] do
    describe "on #{name}" do
      @difficulty difficulty

      test "the organism killed from range, with nobody inside: the run goes on, and going in later changes nothing" do
        {zone, player} = at_the_quarters(@difficulty)
        await_status(zone, @enter, :active)
        shoot_dead(zone, player, outside())
        assert_goes_on(zone)

        Instance.zone_entered(zone, player, @quarters)
        stand(zone, player, wl(50_622))
        Process.sleep(2_500)
        assert_goes_on(zone)
        assert_ends_once(zone, player)
      end

      test "walking in through the door opens the fight, and the kill ends it" do
        {zone, player} = at_the_quarters(@difficulty)
        {x, y, z} = @door
        stand(zone, player, {x, y, z + 2.0})
        Instance.zone_entered(zone, player, @quarters)

        await_status(zone, @enter, :succeeded)
        await_status(zone, @defeat, :active)
        assert %{count: 0} = objective(zone, @defeat)
        assert length(organisms(zone)) == 1, "the organism is there once"

        shoot_dead(zone, player, outside())
        assert_goes_on(zone)
        assert_ends_once(zone, player)
      end

      test "the middle of the room still does the step, for a client whose zone was never told" do
        {zone, player} = at_the_quarters(@difficulty)
        stand(zone, player, wl(50_622))
        await_status(zone, @enter, :succeeded)
        await_status(zone, @defeat, :active)
        shoot_dead(zone, player, outside())
        assert_goes_on(zone)
        assert_ends_once(zone, player)
      end

      test "a player behind the door before the step opens has it as it opens" do
        {zone, player} =
          at_the_quarters(@difficulty, fn zone, player ->
            {x, y, z} = @door
            stand(zone, player, {x, y, z + 2.0})
            Instance.zone_entered(zone, player, @quarters)
          end)

        await_status(zone, @enter, :succeeded)
        await_status(zone, @defeat, :active)
        shoot_dead(zone, player, outside())
        assert_goes_on(zone)
      end
    end
  end

  test "a member who joins behind the door has the step done" do
    {zone, _player} = at_the_quarters(0)
    await_status(zone, @enter, :active)
    {x, y, z} = @door
    late = join(zone, {x, y, z + 2.0}, 0, 7_702)
    Instance.zone_entered(zone, late, @quarters)
    await_status(zone, @enter, :succeeded)
    await_status(zone, @defeat, :active)
  end

  test "a kill never counts in another run: neither when the event starts over nor in another instance" do
    {zone, player} = at_the_quarters(0)
    shoot_dead(zone, player, outside())
    assert_goes_on(zone)

    # The event over again in the same instance, by a player who is told to be outside.
    Instance.zone_entered(zone, player, 4826)
    stand(zone, player, wl(50_210))
    assert :ok = activity(zone, {:stop, @event, :reset})

    assert eventually(fn -> activity(zone, {:start, @event, :script}) == :ok end, 5_000),
           "it does not start again"

    assert Map.get(objective(zone, @defeat), :count) == 0
    up_to_the_quarters(zone, player, fn _, _ -> :ok end)
    assert_waits_for_its_own_kill(zone, player)

    # Another instance.
    other = quarters_zone(0)
    second = join(other, wl(50_210), 0, 7_702)
    up_to_the_quarters(other, second, fn _, _ -> :ok end)
    assert_waits_for_its_own_kill(other, second)
  end

  test "a dead member outside and a member who comes late keep nobody back and repeat nothing" do
    {zone, player} = at_the_quarters(0)
    dead = join(zone, wl(50_631), 0, 7_702)
    BezgelorWorld.GodMode.set(dead, false)
    :ok = Instance.update_entity(zone, dead, &%{&1 | health: 0})

    shoot_dead(zone, player, outside())
    assert_goes_on(zone)

    late = join(zone, wl(50_631), 0, 7_703)
    stand(zone, late, wl(50_622))
    Instance.zone_entered(zone, late, @quarters)
    Process.sleep(2_500)
    assert_goes_on(zone)
    assert organisms(zone) == []
  end
end
