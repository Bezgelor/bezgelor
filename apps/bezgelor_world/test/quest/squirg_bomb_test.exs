defmodule BezgelorWorld.Quest.SquirgBombTest do
  @moduledoc """
  "Place and Detonate the Munitions" (If You Can't Beat Them, Blow Them Up, Exile 5532 and Dominion 5719, Squirg Cave,
  Whitevale). The step was done as the 5 s cast ended: no bomb lay there, nothing blew up and nothing burned.

  In a recording of retail (https://www.youtube.com/watch?v=1xsZ9J9W2D0&t=749) the cast ends at 12:35, the red target sign
  goes and a bomb lies in its place, a red circle grows round it for 6 s, it blows up, and the step is done 1 s later. The
  floor burns from then on and slime drips from the queen's egg. `BezgelorWorld.Scripts.SquirgBomb` runs it.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.{CreatureVisualEffects, Store}
  alias BezgelorWorld.DesignedSpawns
  alias BezgelorWorld.Quest.MemoryStore

  @moduletag timeout: 180_000

  # The zone script driven by hand: `trigger(zone, "Hand", :on_signal, [:do, actions])`.
  defmodule Hand do
    @moduledoc false
    use BezgelorWorld.Script

    @impl true
    def on_signal(:do, actions, _ctx), do: actions
    def on_signal(_name, _data, _ctx), do: :ok
  end

  @exile 5532
  @dominion 5719
  @accepted 1
  @achieved 2
  @completed 3
  @open [6, 1, 1, 0]
  @done [6, 1, 1, 1]

  @plant 30_716
  @explosion 30_878
  @sign 24_343
  @bomb 24_424
  @egg 25_416
  # The Huge Hatcher 15.8 m from the marker.
  @hatcher 61_917
  @smolder 24_667
  @slime 25_487
  @remains [@smolder, @slime]
  # WorldLocation2 17938, the marker of the step.
  @spot {3823.77, -1065.226, 811.093}
  # Out of the bomb's circle of 15 m, on the side away from the hatcher.
  @clear {3803.77, -1065.226, 811.093}

  @cast_ms 5_000
  @fuse_ms 6_000
  @counts_ms 7_000
  @patience 30_000

  # One zone for all: every test has players of its own.
  setup_all do
    zone =
      start_zone(
        world_id: 51,
        instance_id: 880_000 + System.unique_integer([:positive]),
        load_timeout: 120_000,
        scripts: [{:map, :all, Hand, nil} | plant_scripts()]
      )

    {:ok, zone: zone}
  end

  # The bombs of the test before are gone.
  setup %{zone: zone} do
    assert eventually(fn -> bombs(zone) == [] end, @patience)
    :ok
  end

  describe "the scene" do
    test "the sign gives way to the bomb, it burns for 6 s, and the step is done 1 s after the blast, on both sides",
         c do
      both =
        for {quest, faction} <- [{@exile, 167}, {@dominion, 166}] do
          {id, guid} = player(c.zone, quest: quest, faction: faction, at: beside(2.0))
          press(c.zone, guid)
          {quest, id, guid}
        end

      pressed = now()
      sign = sign(c.zone)

      assert eventually(fn -> length(bombs(c.zone)) == 2 end, @cast_ms + 3_000),
             "no bomb lies in the cave"

      planted = now()
      assert planted - pressed >= @cast_ms - 300

      for {_, _, guid} <- both, do: Instance.player_moved(c.zone, guid, @clear, nil)
      for %{entity: %{position: at}} <- bombs(c.zone), do: assert(at == sign.entity.position)

      for {quest, id, guid} <- both do
        assert sign.entity.guid in Instance.hidden_units(c.zone, guid),
               "the sign of #{quest} is still there"

        assert progress(id, quest) == @open, "#{quest} was done with the cast"
      end

      for {quest, id, guid} <- both do
        assert eventually(fn -> progress(id, quest) == @done end, @counts_ms + 3_000),
               "#{quest}: #{inspect(quest(id, quest))}"

        assert_in_delta now() - planted, @counts_ms, 900
        assert quest(id, quest).state == @achieved

        assert eventually(fn -> remains_seen(c.zone, guid) == @remains end, 2_000),
               "#{quest} sees #{inspect(remains_seen(c.zone, guid))}"

        assert sign.entity.guid in Instance.hidden_units(c.zone, guid)
      end

      assert eventually(fn -> bombs(c.zone) == [] end, 2_000), "the bomb still lies there"
      assert script_errors(c.zone) == []
    end

    test "the client is shown the bomb, its cast, the 6 s of the explosion's row, and the blast",
         c do
      assert {:ok, %{cast_time: @fuse_ms}} = Store.get(:spells, @explosion)
      {_id, guid} = player(c.zone)
      plant(c.zone, guid)
      assert eventually(fn -> length(bombs(c.zone)) == 1 end, 2_000), "no bomb"
      <<cast::little-32, _::binary>> = await_spell_start([@explosion])
      lit = now()
      assert blast(cast) == :server_spell_go, "the cast was broken off"
      assert_in_delta now() - lit, @fuse_ms, 700
    end
  end

  describe "the blast" do
    # In two recordings a hatcher stands at the circle's edge and outlives it (https://www.youtube.com/watch?v=a5wGoCJZEX8&t=1328,
    # https://www.youtube.com/watch?v=HIdwWEYKnos&t=3335).
    test "it hurts neither the Huge Hatcher at the circle's edge nor a player of either side",
         c do
      both =
        for {quest, faction} <- [{@exile, 167}, {@dominion, 166}] do
          {id, guid} = player(c.zone, quest: quest, faction: faction, at: beside(-3.0))
          {quest, id, guid, health(c.zone, guid)}
        end

      [{_, _, first, _}, _] = both
      plant(c.zone, first)
      assert eventually(fn -> bombs(c.zone) != [] end, 2_000), "no bomb"
      assert eventually(fn -> bombs(c.zone) == [] end, @counts_ms + 3_000)

      assert [%{entity: %{health: left, max_health: whole}}] =
               creatures_of(c.zone, @hatcher, @spot, 25.0)

      assert left == whole, "the hatcher has #{left} of #{whole}"

      for {quest, _, guid, before} <- both,
          do: assert(health(c.zone, guid) >= before, "the player of #{quest} is hurt")
    end
  end

  describe "between the cast and the explosion" do
    test "a second press plants no second bomb", c do
      {id, guid} = player(c.zone)
      plant(c.zone, guid)
      assert eventually(fn -> length(bombs(c.zone)) == 1 end, 2_000), "no bomb"
      Instance.player_moved(c.zone, guid, beside(2.0), nil)
      press(c.zone, guid)
      assert eventually(fn -> progress(id) == @done end, @counts_ms + 3_000), inspect(quest(id))
      # (the second cast would have ended by now)
      assert planted(c.zone, guid) == 1
    end

    test "two players: each step with its own bomb, and the sign stays for who has not planted",
         c do
      {one, first} = player(c.zone)
      {two, second} = player(c.zone)
      sign = sign(c.zone).entity.guid

      plant(c.zone, first)
      assert eventually(fn -> sign in Instance.hidden_units(c.zone, first) end, 2_000)
      refute sign in Instance.hidden_units(c.zone, second)
      Process.sleep(2_000)
      plant(c.zone, second)

      assert eventually(fn -> progress(one) == @done end, @counts_ms + 3_000), inspect(quest(one))
      assert progress(two) == @open, "the first bomb did the second player's step"
      assert length(bombs(c.zone)) == 1
      assert eventually(fn -> progress(two) == @done end, @counts_ms + 3_000), inspect(quest(two))
      assert eventually(fn -> bombs(c.zone) == [] end, 2_000)
    end

    test "who leaves the game has the step open again, with the sign and the munitions", c do
      {id, guid} = player(c.zone)
      plant(c.zone, guid)
      assert eventually(fn -> length(bombs(c.zone)) == 1 end, 2_000), "no bomb"
      {:ok, _} = Instance.leave(c.zone, guid)
      # The bomb goes off without them and does not stay.
      assert eventually(fn -> bombs(c.zone) == [] end, @counts_ms + 3_000),
             "the bomb still lies there"

      assert progress(id) == @open

      {^id, back} = player(c.zone, id: id)
      refute sign(c.zone).entity.guid in Instance.hidden_units(c.zone, back)
      assert remains_seen(c.zone, back) == []
      plant(c.zone, back)
      assert eventually(fn -> progress(id) == @done end, @counts_ms + 3_000), inspect(quest(id))
      assert script_errors(c.zone) == []
    end

    test "who comes back before the explosion and plants again: both bombs go", c do
      {id, guid} = player(c.zone)
      plant(c.zone, guid)
      {:ok, _} = Instance.leave(c.zone, guid)
      {^id, back} = player(c.zone, id: id)
      plant(c.zone, back)
      assert eventually(fn -> length(bombs(c.zone)) == 2 end, 2_000)
      assert eventually(fn -> progress(id) == @done end, @counts_ms + 3_000), inspect(quest(id))

      assert eventually(fn -> bombs(c.zone) == [] end, @counts_ms + 3_000),
             "a bomb still lies there"

      assert script_errors(c.zone) == []
    end

    test "who dies has blown the eggs up all the same", c do
      {id, guid} = player(c.zone)
      plant(c.zone, guid)
      hand(c.zone, [{:hurt, guid, 1_000_000, nil}])
      assert eventually(fn -> health(c.zone, guid) == 0 end, 2_000)
      assert eventually(fn -> progress(id) == @done end, @counts_ms + 3_000), inspect(quest(id))
      assert script_errors(c.zone) == []
    end

    test "a quest dropped meanwhile counts nothing, and the sign is there for the one taken anew",
         c do
      {id, guid} = player(c.zone)
      plant(c.zone, guid)
      Instance.quest_abandon(c.zone, guid, @exile)
      assert eventually(fn -> quest(id)[:state] != @accepted end, 5_000)

      assert eventually(
               fn -> planted(c.zone, guid) == 1 and bombs(c.zone) == [] end,
               @counts_ms + 3_000
             )

      refute quest(id)[:state] in [@accepted, @achieved]
      assert remains_seen(c.zone, guid) == []

      # Taken again, up to the munitions.
      assert {:ok, _} = Instance.quest_command(c.zone, guid, {:add, @exile})
      {:ok, %{objectives: objectives}} = BezgelorWorld.Quest.Info.get(@exile)

      for {%{id: step}, n} <- Enum.zip(objectives, @open),
          n > 0,
          do: hand(c.zone, [{:advance_objective, guid, step, n}])

      assert eventually(fn -> progress(id) == @open end, 5_000), inspect(quest(id))

      assert eventually(
               fn -> sign(c.zone).entity.guid not in Instance.hidden_units(c.zone, guid) end,
               2_000
             ),
             "the sign is gone for good"

      plant(c.zone, guid)
      assert eventually(fn -> progress(id) == @done end, @counts_ms + 3_000), inspect(quest(id))
      assert script_errors(c.zone) == []
    end
  end

  describe "what the blast leaves" do
    test "the smoldering floor is at the sign and the slime at the queen's egg, and each wears its effect",
         c do
      spawns = DesignedSpawns.for_world(51)

      for {creature, at, effect} <- [{@smolder, @spot, 12_747}, {@slime, egg_at(c.zone), 13_107}] do
        assert [%{position: position} = spawn] =
                 Enum.filter(spawns, &(&1.creature_id == creature)),
               "#{creature}"

        assert distance(List.to_tuple(position), at) < 1.0,
               "#{creature} is at #{inspect(position)}"

        assert spawn.keep_height, "#{creature}"
        assert CreatureVisualEffects.get(creature) == [effect]
      end
    end

    test "both are there for who has done the step, also after the hand-in, and for nobody else",
         c do
      for quest <- [@exile, @dominion],
          {progress, state, seen} <- [
            {@open, @accepted, []},
            {@done, @achieved, @remains},
            {@done, @completed, @remains}
          ] do
        {_, guid} = player(c.zone, quest: quest, progress: progress, state: state)

        assert eventually(fn -> remains_seen(c.zone, guid) == seen end, 2_000),
               "#{quest} #{state}: #{inspect(remains_seen(c.zone, guid))}"
      end

      {_, without} = player(c.zone, quest: nil)
      assert remains_seen(c.zone, without) == []
    end
  end

  # -- the cave ------------------------------------------------------------------------------------------------------

  # The live bindings of the munitions' cast.
  defp plant_scripts,
    do:
      for(
        {module, args} <- BezgelorWorld.Script.Registry.lookup(:spell, @plant),
        do: {:spell, [@plant], module, args}
      )

  defp player(zone, opts \\ []) do
    id = opts[:id] || 79_000 + System.unique_integer([:positive])
    quest = Keyword.get(opts, :quest, @exile)

    unless opts[:id] do
      MemoryStore.reset(id)
      on_exit(fn -> MemoryStore.reset(id) end)

      if quest,
        do:
          MemoryStore.save_quest(id, %{
            id: quest,
            state: opts[:state] || @accepted,
            flags: 2,
            objectives: opts[:progress] || @open,
            reset: nil
          })
    end

    guid =
      enter(zone, connection(),
        id: id,
        position: opts[:at] || @clear,
        character: [level: 26, faction_id: opts[:faction] || 167],
        health: 1_000
      )

    Instance.player_moved(zone, guid, opts[:at] || @clear, nil)
    {id, guid}
  end

  # The button of the tracker row.
  defp press(zone, guid),
    do:
      Instance.cast_objective_ability(zone, guid, %{
        spell4_id: @plant,
        target_id: 0,
        client_cast_id: 7
      })

  # The munitions planted at once: the cast at its end.
  defp plant(zone, guid) do
    trigger(zone, "SquirgBomb", :on_cast, [guid, @plant, [sign(zone).entity.guid]])
    _ = Instance.info(zone)
  end

  defp hand(zone, actions) do
    trigger(zone, "Hand", :on_signal, [:do, actions])
    _ = Instance.info(zone)
  end

  # How the cast ends for the client: the blast or its breaking off.
  defp blast(cast) do
    receive do
      {:sent, op, <<^cast::little-32, _::binary>>, verdict}
      when op in [:server_spell_go, :server_spell_interrupted1, :server_spell_finish] ->
        assert verdict == :ok
        op
    after
      @fuse_ms + 3_000 -> flunk("nothing of cast #{cast}")
    end
  end

  # How many bombs the script laid for the player.
  defp planted(zone, guid),
    do:
      Enum.count(
        actions(zone),
        &match?({_, {:spawn, @bomb, _, [{:tag, {:bomb, ^guid, _}} | _]}}, &1)
      )

  defp bombs(zone), do: creatures_of(zone, @bomb, @spot, 30.0)

  defp sign(zone) do
    assert [sign] = creatures_of(zone, @sign, @spot, 1.0)
    sign
  end

  defp egg_at(zone) do
    assert [egg] = creatures_of(zone, @egg, @spot, 30.0)
    egg.entity.position
  end

  # Which of the two units of the remains the player is shown.
  defp remains_seen(zone, guid) do
    hidden = Instance.hidden_units(zone, guid)

    for creature <- @remains,
        %{entity: %{guid: unit}} <- creatures_of(zone, creature, @spot, 40.0),
        unit not in hidden,
        do: creature
  end

  defp health({world, instance}, guid) do
    state = Instance.via_tuple(world, instance) |> GenServer.whereis() |> :sys.get_state()
    state.entities[guid].health
  end

  defp quest(id, quest \\ @exile), do: id |> MemoryStore.dump() |> get_in([:quests, quest]) || %{}
  defp progress(id, quest \\ @exile), do: quest(id, quest)[:objectives]

  defp beside(metres) do
    {x, y, z} = @spot
    {x + metres, y, z}
  end

  defp now, do: System.monotonic_time(:millisecond)

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) ** 2 + (y1 - y2) ** 2 + (z1 - z2) ** 2)
end
