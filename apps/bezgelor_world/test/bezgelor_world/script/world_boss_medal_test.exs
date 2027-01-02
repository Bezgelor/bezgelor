defmodule BezgelorWorld.Script.WorldBossMedalTest do
  @moduledoc """
  The medal of a world boss's event (`"medal": "took_part"`, `PublicEvent.medal_of/2`): the same gold for everybody who
  took part in the kill, by blows, heals or shields, whatever their share. Who only stood there has none.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias Bezgelor.Events.TestHelpers, as: Events
  alias BezgelorWorld.PublicEvent.{Definitions, Rewards}
  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Scripts.WorldBoss
  alias BezgelorWorld.Zone.{CreatureCombat, Creatures, HealThreat}

  @fighter 7_981
  @healer 7_982
  @passer_by 7_983
  @runner 7_984
  # A Vulcarrion Blazer, one of the guardians of Scorchwing's egg.
  @guardian 59_744
  @all [@fighter, @healer, @passer_by, @runner]
  # (the event looks for its boss, and at who stands in its area, once a second)
  @next_tick 1_500

  defp landed do
    boss = %{Map.fetch!(Registry.world_bosses(), "scorchwing") | arrival_ms: 200}
    definition = Definitions.get(boss.public_event_id)
    zone = start_zone(public_events: [definition], scripts: [{:map, :all, WorldBoss, boss}])
    :ok = trigger(zone, "WorldBoss(scorchwing)", :on_signal, [:summon, %{boss: boss.slug}])

    guid =
      eventually(
        fn ->
          case creatures_of(zone, boss.creature_id, boss.position) do
            [landed] -> landed.entity.guid
            _ -> nil
          end
        end,
        5_000
      ) || flunk("the boss did not land")

    Process.sleep(@next_tick)
    Events.subscribe([:public_event_finished])
    {zone, boss, guid}
  end

  # Inside the event's area, out of the boss's own reach.
  defp comes(zone, boss, id, level \\ 50) do
    {x, y, z} = boss.position

    enter(zone, connection(),
      id: id,
      position: {x + 60.0, y, z},
      login: false,
      health: 50_000_000,
      character: [level: level, class: 1]
    )
  end

  defp all_in_the_event(zone, boss, ids) do
    assert eventually(
             fn ->
               ids -- Map.keys(public_events(zone)[boss.public_event_id].contributions) == []
             end,
             4_000
           )
  end

  # A unit the boss's own script called into its fight (its spawn def names the boss: `Zone.ScriptHooks`).
  defp adds({world, instance}, boss, guid) do
    pid = GenServer.whereis(Instance.via_tuple(world, instance))
    test = self()
    {x, y, z} = boss.position

    :sys.replace_state(pid, fn state ->
      {{:ok, add}, creatures} =
        Creatures.spawn_dynamic(state.zone_creatures, %{
          creature_id: @guardian,
          position: [x + 10.0, y, z],
          faction1: 171,
          faction2: 171,
          add_of: guid
        })

      send(test, {:add, add})
      %{state | zone_creatures: creatures}
    end)

    assert_receive {:add, add}

    :ok =
      Instance.update_creature({world, instance}, add, fn c ->
        put_in(c.entity, %{c.entity | health: 1_000_000, max_health: 1_000_000})
      end)

    add
  end

  # What a heal or an absorb of `healer` on `target` tells the zone (the `:heal_threat` action).
  defp heals({world, instance}, healer, target) do
    pid = GenServer.whereis(Instance.via_tuple(world, instance))
    :sys.replace_state(pid, &HealThreat.apply(&1, healer, target, 500))
    :ok
  end

  # %{character id => tier} of everybody the event paid.
  defp paid(event_id, sum \\ %{}) do
    receive do
      {:event, :public_event_finished,
       %{public_event_id: ^event_id, character_id: id, tier: tier}} ->
        refute is_map_key(sum, id), "character #{id} was paid twice"
        paid(event_id, Map.put(sum, id, tier))
    after
      1_000 -> sum
    end
  end

  test "exactly the thirteen world bosses have the rule" do
    bosses = for {_slug, boss} <- Registry.world_bosses(), do: boss.public_event_id
    ruled = for {id, %{medal: :took_part}} <- Definitions.all(), do: id
    assert length(bosses) == 13
    assert Enum.sort(ruled) == Enum.sort(bosses)
  end

  test "one blow, a heal and the whole of the work earn the same; standing there earns no medal" do
    {zone, boss, guid} = landed()
    [fighter, healer, _passer_by, runner] = for id <- @all, do: comes(zone, boss, id)
    all_in_the_event(zone, boss, @all)

    {:ok, :damaged, _} = damage(zone, guid, runner, 1)
    {:ok, :damaged, _} = damage(zone, guid, fighter, 1_000)
    heals(zone, healer, fighter)
    {:ok, :killed, _} = damage(zone, guid, fighter, 2_000_000_000)

    assert paid(boss.public_event_id) == %{
             @fighter => 3,
             @healer => 3,
             @passer_by => 0,
             @runner => 3
           }

    assert %{@fighter => 3, @healer => 3, @passer_by => 0, @runner => 3} =
             public_events(zone)[boss.public_event_id].medals

    assert script_errors(zone) == []
  end

  test "whoever fought, died and is on the way back when the boss falls is paid like the others, once" do
    {zone, boss, guid} = landed()
    [fighter, runner, away] = for id <- [@fighter, @runner, @passer_by], do: comes(zone, boss, id)
    all_in_the_event(zone, boss, [@fighter, @runner, @passer_by])
    {:ok, :damaged, _} = damage(zone, guid, runner, 1_000)
    {:ok, :damaged, _} = damage(zone, guid, fighter, 1_000)

    # The way back begins far outside the event's area; one who never fought goes there too.
    {x, y, z} = boss.position

    for player <- [runner, away],
        do: Instance.player_moved(zone, player, {x + 400.0, y, z}, {0.0, 0.0, 0.0})

    Process.sleep(2 * @next_tick)
    {:ok, :killed, _} = damage(zone, guid, fighter, 2_000_000_000)

    assert paid(boss.public_event_id) == %{@fighter => 3, @runner => 3}
    assert script_errors(zone) == []
  end

  test "whoever only fights what the boss called, or heals who does, takes part, but not once the boss's fight is over" do
    {zone, boss, guid} = landed()
    [fighter, healer, off_boss, runner] = for id <- @all, do: comes(zone, boss, id)
    all_in_the_event(zone, boss, @all)
    add = adds(zone, boss, guid)

    # (the boss does not fight yet: a blow at what stands beside it is no part in its fight)
    {:ok, :damaged, _} = damage(zone, add, runner, 1)
    {:ok, :damaged, _} = damage(zone, guid, fighter, 1_000)
    {:ok, :damaged, _} = damage(zone, add, off_boss, 1)
    heals(zone, healer, off_boss)

    # Only the boss's own reward counts that: for everything else (a group's renown) it is no part in his kill.
    creature = Instance.get_creature(zone, guid)
    assert CreatureCombat.took_part_with_adds?(creature, off_boss)
    refute CreatureCombat.took_part?(creature, off_boss)
    assert CreatureCombat.took_part?(creature, fighter)

    {:ok, :killed, _} = damage(zone, guid, fighter, 2_000_000_000)

    assert paid(boss.public_event_id) == %{
             @fighter => 3,
             @healer => 3,
             @passer_by => 3,
             @runner => 0
           }

    assert script_errors(zone) == []
  end

  test "a player far below the boss's level is paid at their own level" do
    {zone, boss, guid} = landed()
    [fighter, low] = [comes(zone, boss, @fighter), comes(zone, boss, @runner, 13)]
    all_in_the_event(zone, boss, [@fighter, @runner])
    {:ok, :damaged, _} = damage(zone, guid, low, 1)
    {:ok, :killed, _} = damage(zone, guid, fighter, 2_000_000_000)

    assert paid(boss.public_event_id) == %{@fighter => 3, @runner => 3}

    # (gold is a quest of Quest2Difficulty 5 at the player's own level)
    assert {:xp, xp, _} = List.keyfind(Rewards.for_event(3, 13), :xp, 0)
    assert xp == elem(Rewards.quest_like(5, 13), 0)
    assert elem(Rewards.quest_like(5, 13), 1) * 10 < elem(Rewards.quest_like(5, 50), 1)
  end
end
