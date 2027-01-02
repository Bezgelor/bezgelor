defmodule BezgelorWorld.Script.MalgraveQuestionsTest.Starter do
  @moduledoc false
  use BezgelorWorld.Script

  # As the adventure's own script starts an event at a destination, with Caravan Master Braithwait there.
  @impl true
  def on_signal(:begin, {event, variant, {x, y, z}}, _ctx),
    do: [
      {:spawn, 33_173, {x + 3.0, y, z + 3.0}, tag: :caravan, faction: 219},
      {:public_event, :start, event},
      {:signal, {:public_event, event}, :begin, begin_data(event, variant, {x, y, z})}
    ]

  def on_signal(:advance, {event, objective, amount}, _ctx),
    do: [{:public_event, :advance, event, objective, amount}]

  def on_signal(_name, _data, _ctx), do: :ok

  # A road event is told where it happens.
  defp begin_data(event, variant, at) when event in [29, 219], do: %{variant: variant, at: at}
  defp begin_data(_event, variant, _at), do: %{variant: variant}
end

defmodule BezgelorWorld.Script.MalgraveQuestionsTest do
  @moduledoc """
  The two destinations of the Malgrave Trail where the group has to find or to question somebody: Area 77 (event 35, the Protostar
  employees and the thief) and Brokenhorn Valley (event 34, Clanlord Vezrek). The client offers no talk for "find" and "discover"
  (objectives 41, 42 and 2285, type 5) and presses the unit instead, and it offers the talk of a checklist (4383, type 18) only on a
  unit whose own entry is open. Both are played as a player can (`BezgelorWorld.AdventurePlayer`): nothing is advanced by hand.

  And the two road events whose people the client offers nothing on: the Lost Caravan Member (219), who is found by coming near him,
  and the Flux Outbreak (29), whose sick are cured with the objective's own Medical Grenade.
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorDb.DataCase, only: [account_with_character: 1]

  alias BezgelorWorld.AdventurePlayer
  alias BezgelorWorld.Script.MalgraveQuestionsTest.Starter
  alias BezgelorWorld.Scripts.MalgraveTrail.Event
  alias Ecto.Adapters.SQL.Sandbox

  @moduletag :database
  @moduletag timeout: 600_000

  @area77 {1644.25, -819.84, 2808.38}
  @brokenhorn {1932.37, -787.34, 1928.88}
  @employees Enum.to_list(19_643..19_649)
  @thief 19_650
  @generic_activate 1817

  setup do
    owner = Sandbox.start_owner!(BezgelorDb.Repo, shared: true, ownership_timeout: :infinity)
    on_exit(fn -> Sandbox.stop_owner(owner) end)
  end

  defp begin(event, variant, at, opts \\ []) do
    difficulty = Keyword.get(opts, :difficulty, 0)
    faction = Keyword.get(opts, :faction, 167)

    zone =
      start_zone(
        scripts: [{:map, :all, Starter, nil}, {:public_event, [29, 34, 35, 219], Event, nil}],
        instance: %{kind: :adventure, owner: nil, difficulty: difficulty, defeated: []}
      )

    {_account, character} = account_with_character(%{faction_id: faction, race: 1})

    player =
      AdventurePlayer.enter(zone,
        id: character.id,
        faction: faction,
        level: if(difficulty == 1, do: 50, else: 45),
        at: Keyword.get(opts, :stands, at)
      )

    Instance.scripts(zone, {:signal_maps, :begin, {event, variant, at}})

    assert eventually(fn -> AdventurePlayer.event(player, event) != nil end, 5_000),
           inspect(script_errors(zone), limit: 3)

    player
  end

  defp objective(player, event, id),
    do: Enum.find(AdventurePlayer.event(player, event).objective_states, &(&1.id == id))

  defp count(player, id), do: objective(player, 35, id).count

  defp unit(player, creature_id) do
    assert eventually(
             fn -> creatures_of(player.zone, creature_id, @area77, 60.0) != [] end,
             5_000
           ),
           "creature #{creature_id} does not stand in Area 77"

    hd(creatures_of(player.zone, creature_id, @area77, 60.0))
  end

  defp offer(player, unit),
    do: AdventurePlayer.offer(player, AdventurePlayer.event(player, 35), unit, [])

  defp beside(player, unit) do
    {x, y, z} = unit.entity.position
    Instance.player_moved(player.zone, player.guid, {x, y, z + 1.5}, {0.0, 0.0, 0.0})
  end

  defp talk(player, unit) do
    beside(player, unit)
    Instance.entity_interact(player.zone, player.guid, unit.entity.guid)
  end

  defp press(player, unit) do
    beside(player, unit)
    id = System.unique_integer([:positive])
    Instance.activate_unit(player.zone, player.guid, unit.entity.guid, :cast, id)
  end

  # What the zone holds of the units used up for the player: `:hidden_units`, and of those the ones that stay in view, `:kept_units`.
  defp among?(player, unit, which) do
    {world, instance} = player.zone
    state = :sys.get_state(GenServer.whereis(Instance.via_tuple(world, instance)))
    MapSet.member?(state.player_info[player.guid][which] || MapSet.new(), unit.entity.guid)
  end

  describe "played as a player can" do
    for {name, event, variant, at} <- [
          {"Area 77", 35, 0, @area77},
          {"Brokenhorn Valley, the transmitter", 34, 0, @brokenhorn},
          {"Brokenhorn Valley, the spirits", 34, 1, @brokenhorn}
        ],
        {what, difficulty, faction} <- [
          {"normal, an Exile", 0, 167},
          {"veteran, a Dominion player", 1, 166}
        ] do
      test "#{name} is finished: #{what}" do
        {event, at} = {unquote(event), unquote(Macro.escape(at))}
        opts = [difficulty: unquote(difficulty), faction: unquote(faction)]
        player = begin(event, unquote(variant), at, opts)
        assert AdventurePlayer.play(player, event) == {:over, :success}
        assert script_errors(player.zone) == []
      end
    end
  end

  describe "the road events" do
    # A place on the road; the player stands 60 m from it.
    @road {2500.0, -800.0, 2500.0}

    defp stand(player, x, height \\ 0.0) do
      {rx, ry, rz} = @road
      Instance.player_moved(player.zone, player.guid, {rx + x, ry + height, rz}, {0.0, 0.0, 0.0})
    end

    defp status(player, event, id) do
      case AdventurePlayer.event(player, event) do
        nil -> :over
        _ -> objective(player, event, id).status
      end
    end

    defp road_event(event),
      do: begin(event, 0, @road, stands: put_elem(@road, 0, elem(@road, 0) + 60.0))

    test "the lost caravan member is found by coming near him, however high the ground is there" do
      player = road_event(219)
      assert eventually(fn -> creatures_of(player.zone, 53_302, @road, 5.0) != [] end, 5_000)
      [lost] = creatures_of(player.zone, 53_302, @road, 5.0)
      assert AdventurePlayer.offer(player, AdventurePlayer.event(player, 219), lost, []) == nil

      stand(player, 14.0)
      refute eventually(fn -> status(player, 219, 795) != :active end, 1_500), "14 m is not near"

      stand(player, 10.0, 15.0)
      assert eventually(fn -> status(player, 219, 795) in [:succeeded, :over] end, 3_000)
      assert script_errors(player.zone) == []
    end

    test "a Medical Grenade cures the sick it reaches, each once" do
      player = road_event(29)

      assert eventually(
               fn -> length(creatures_of(player.zone, 19_388, @road, 20.0)) == 4 end,
               5_000
             )

      assert status(player, 29, 36) == :active
      [one | _] = sick = creatures_of(player.zone, 19_388, @road, 20.0)

      throw_at = fn at ->
        Instance.cast_objective_ability(player.zone, player.guid, %{
          spell4_id: 35_834,
          target_id: 0,
          ground_position: at,
          client_cast_id: System.unique_integer([:positive])
        })
      end

      near =
        Enum.count(
          sick,
          &(BezgelorWorld.Script.Context.distance(&1.entity.position, one.entity.position) <= 10.0)
        )

      assert near in 1..3, "one throw does not reach all four"

      stand(player, 1.0)
      throw_at.(one.entity.position)

      assert eventually(fn -> objective(player, 29, 36).count in 1..3 end, 4_000),
             "nobody was cured"

      cured = objective(player, 29, 36).count

      # (its cooldown is 2 s)
      Process.sleep(2_500)
      throw_at.(one.entity.position)

      refute eventually(fn -> objective(player, 29, 36).count != cured end, 2_500),
             "each counts once"

      for unit <- sick do
        Process.sleep(2_500)
        if status(player, 29, 36) == :active, do: throw_at.(unit.entity.position)
      end

      assert eventually(fn -> status(player, 29, 36) in [:succeeded, :over] end, 4_000)
      assert script_errors(player.zone) == []
    end
  end

  describe "the Protostar employees" do
    setup do
      player = begin(35, 0, @area77)
      Instance.scripts(player.zone, {:signal_maps, :advance, {35, 22, 1}})
      assert eventually(fn -> objective(player, 35, 4383).status == :active end, 5_000)
      assert objective(player, 35, 42).status == :active
      %{player: player}
    end

    test "each has an entry of their own: the client offers the talk until that one has answered",
         %{player: player} do
      units = Enum.map(@employees, &unit(player, &1))

      assert units |> Enum.map(& &1.spawn_def[:quest_checklist_idx]) |> Enum.sort() ==
               Enum.to_list(0..6)

      for u <- units, do: assert(offer(player, u) == :talk)

      [first | others] = units
      talk(player, first)
      assert eventually(fn -> count(player, 4383) == 1 end, 3_000)
      assert offer(player, first) == {:cast, @generic_activate}
      for u <- others, do: assert(offer(player, u) == :talk)
    end

    test "each counts once, however often they are asked", %{player: player} do
      [first, second | _] = Enum.map(@employees, &unit(player, &1))

      talk(player, first)
      assert eventually(fn -> count(player, 4383) == 1 end, 3_000)
      talk(player, first)
      press(player, first)
      refute eventually(fn -> count(player, 4383) != 1 end, 1_500), "the first counts once"

      talk(player, second)
      assert eventually(fn -> count(player, 4383) == 2 end, 3_000)
      assert count(player, 42) == 0
    end

    test "the thief is one of the eight to question: the talk with him counts for both, once", %{
      player: player
    } do
      thief = unit(player, @thief)
      assert thief.spawn_def[:quest_checklist_idx] == 7
      assert offer(player, thief) == :talk

      talk(player, thief)
      assert eventually(fn -> objective(player, 35, 42).status == :succeeded end, 3_000)
      assert count(player, 4383) == 1
      talk(player, thief)
      refute eventually(fn -> count(player, 4383) != 1 end, 1_500), "he counts once"
    end

    test "with five others questioned the client presses the thief: that finds him, and he stays where he is",
         %{
           player: player
         } do
      for {id, n} <- Enum.with_index(Enum.take(@employees, 5), 1) do
        talk(player, unit(player, id))
        assert eventually(fn -> count(player, 4383) == n end, 3_000)
      end

      assert objective(player, 35, 42).status == :active,
             "he is not found by questioning the others"

      thief = unit(player, @thief)
      assert offer(player, thief) == {:cast, @generic_activate}

      press(player, thief)
      assert eventually(fn -> objective(player, 35, 42).status == :succeeded end, 3_000)
      assert count(player, 4383) == 5

      assert eventually(fn -> among?(player, thief, :hidden_units) end, 3_000),
             "he is spent for the player"

      assert among?(player, thief, :kept_units), "and stays before them: he was only asked"
    end
  end
end
