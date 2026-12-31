defmodule BezgelorWorld.Zone.EventFoesTest.Driver do
  @moduledoc false
  use BezgelorWorld.Script

  @impl true
  def on_signal(:play, {event, data}, _ctx),
    do: [{:public_event, :start, event}, {:signal, {:public_event, event}, :begin, data}]

  def on_signal(:advance, {event, objective, amount}, _ctx),
    do: [{:public_event, :advance, event, objective, amount}]

  def on_signal(:lose, event, _ctx), do: [{:public_event, :complete, event, :failure}]

  def on_signal(:spawn, {creature_id, position, faction}, _ctx),
    do: [{:spawn, creature_id, position, tag: :extra, faction: faction}]

  def on_signal(:kill_player, guid, _ctx), do: [{:hurt, guid, 2_000_000_000, nil}]
  def on_signal(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.Zone.EventFoesTest do
  @moduledoc """
  A public event's foes (`BezgelorWorld.Zone.EventFoes`), in the events of the two adventures that need them: whom a kill
  objective credits and nobody can fight turns when the objective opens, not before. An Exile and a Dominion player are in the
  zone together, and what they can hurt is measured by a cast.
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorWorld.ShiphandHelpers,
    only: [enter_sturdy: 3, objective: 3, wl: 1, move: 3, flush: 0]

  alias BezgelorProtocol.Packets.World.ServerEntityCreate
  alias BezgelorWorld.{CombatCase, Faction}
  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Scripts.{CrimelordsOfWhitevale, MalgraveTrail}
  alias BezgelorWorld.Zone.EventFoesTest.Driver

  @exile 167
  @dominion 166
  @friendly 219
  # The Warrior's builder.
  @builder 18_309
  # The Redmoon Marauders, the Darkspur of Whitevale, Ob'mar's Blisterbone Dreg, "Hates Player".
  @redmoon 390
  @darkspur 709
  @dreg 853
  @hates_player 218

  # Where the finale's crew and the raiders of Bonebreaker Village stand.
  @clubhouse {4735.0, -940.0, -190.0}
  @village {923.0, -844.0, 2181.0}
  # The step's own place, for the objectives that everybody has to walk to.
  @places %{1394 => 32_286, 1395 => 32_288, 1411 => 32_286, 1412 => 32_359}

  # (`crew`: with the troopers Barugh calls, of the normal row on veteran too)
  for {mode, difficulty, captain, tragg, lieutenants, barugh, crew} <- [
        {"normal", 0, 23_832, 23_801, [45_227, 45_228, 45_229, 45_230], 40_311,
         [23_839, 23_840, 23_842]},
        {"veteran", 1, 52_102, 52_091, [52_198, 52_199, 52_200, 52_201], 52_186,
         [52_106, 52_107, 52_110, 23_839]}
      ] do
    describe "Crimelords of Whitevale, #{mode}:" do
      test "Captain Onghr is a friend until his objective opens, and then one of his crew, for everybody" do
        captain = unquote(captain)
        {zone, [exile, dominion]} = play(293, difficulty: unquote(difficulty))
        done(zone, 293, 1134)
        assert %{} = c = stands(zone, captain)
        guid = c.entity.guid
        assert faction(c) == @friendly
        assert can_fight(c) == [false, false]
        assert strike(zone, exile, guid) == 0

        done(zone, 293, 1431)
        assert %{status: :active} = objective(zone, 293, 1371)
        c = Instance.get_creature(zone, guid)
        assert faction(c) == @redmoon, "Onghr is of faction #{faction(c)} with his objective open"
        assert can_fight(c) == [true, true]
        assert peace(c, stands(zone, unquote(hd(crew)))), "his crew would fight him"
        assert strike(zone, exile, guid) > 0
        assert strike(zone, dominion, guid) > 0

        late = join(zone, 7_703, @exile)
        assert strike(zone, late, guid) > 0

        kill(zone, guid, late)
        assert eventually(fn -> over?(zone, 293) end, 3_000)
        assert script_errors(zone) == []
      end

      test "Tragg and his four lieutenants, who arrive with their objective open, arrive as foes" do
        {zone, [exile, dominion]} = play(290, difficulty: unquote(difficulty))
        done(zone, 290, 1131)
        bosses = [unquote(tragg) | unquote(lieutenants)]
        for id <- bosses, do: assert(stands(zone, id), "#{id} did not arrive")

        for id <- bosses, c = stands(zone, id) do
          assert faction(c) == @darkspur, "#{c.entity.name} (#{id}) is of faction #{faction(c)}"
          assert can_fight(c) == [true, true]
          assert peace(c, stands(zone, unquote(if(difficulty == 0, do: 23_805, else: 52_093))))
        end

        tragg = stands(zone, unquote(tragg)).entity.guid
        assert strike(zone, exile, tragg) > 0
        assert strike(zone, dominion, tragg) > 0
        for id <- bosses, do: kill(zone, stands(zone, id).entity.guid, exile)
        assert eventually(fn -> over?(zone, 290) end, 3_000)
      end

      test "Cap'n Barugh turns with his crew, who leave him alone; the crew and his troopers are not won without him" do
        barugh = unquote(barugh)
        {zone, [exile, dominion]} = play(368, difficulty: unquote(difficulty), fights: [barugh])
        done(zone, 368, 1394)
        c = stands(zone, barugh)
        guid = c.entity.guid
        assert can_fight(c) == [false, false]
        done(zone, 368, 1395)
        assert eventually(fn -> length(crew(zone, unquote(crew), @clubhouse)) == 12 end, 3_000)

        c = Instance.get_creature(zone, guid)

        assert faction(c) == @redmoon,
               "Barugh is of faction #{faction(c)} with his objective open"

        for m <- crew(zone, unquote(crew), @clubhouse),
            do: assert(peace(c, m), "#{m.entity.name} would fight him")

        assert strike(zone, exile, guid) > 0
        assert strike(zone, dominion, guid) > 0

        # At three quarters he calls his troopers: they are his, and no part of the thirteen.
        c = Instance.get_creature(zone, guid)

        {:ok, :damaged, _} =
          damage(zone, guid, exile, c.entity.health - trunc(c.entity.max_health * 0.7))

        assert eventually(fn -> length(crew(zone, unquote(crew), @clubhouse)) > 12 end, 5_000),
               "no troopers came"

        for m <- crew(zone, unquote(crew), @clubhouse),
            do:
              assert(peace(Instance.get_creature(zone, guid), m) and can_fight(m) == [true, true])

        for m <- crew(zone, unquote(crew), @clubhouse), do: kill(zone, m.entity.guid, exile)
        assert eventually(fn -> crew(zone, unquote(crew), @clubhouse) == [] end, 3_000)
        assert %{status: :active, count: 12} = objective(zone, 368, 1397)

        kill(zone, guid, exile)
        assert eventually(fn -> over?(zone, 368) end, 3_000)
        assert script_errors(zone) == []
      end
    end
  end

  describe "a second try" do
    test "after a wipe Onghr goes back whole and can still be fought" do
      {zone, [exile, dominion]} = play(293)
      done(zone, 293, 1134)
      done(zone, 293, 1431)
      guid = stands(zone, 23_832).entity.guid
      {x, y, z} = Instance.get_creature(zone, guid).entity.position
      for p <- [exile, dominion], do: move(zone, p, {x + 3.0, y, z})
      assert {:ok, :damaged, _} = damage(zone, guid, exile, 100_000)
      for p <- [exile, dominion], do: signal(zone, :kill_player, p)

      assert eventually(
               fn ->
                 match?(
                   %{ai: %{state: :idle}, entity: %{health: h, max_health: h}},
                   Instance.get_creature(zone, guid)
                 )
               end,
               20_000
             ),
             "he did not go back: #{inspect(Instance.get_creature(zone, guid).ai.state)}"

      again = join(zone, 7_703, @dominion)
      assert %{status: :active} = objective(zone, 293, 1371)
      assert strike(zone, again, guid) > 0
    end

    test "an event that was lost and starts anew has him friendly again until the objective opens" do
      {zone, [exile, _]} = play(293)
      done(zone, 293, 1134)
      done(zone, 293, 1431)
      assert can_fight(stands(zone, 23_832)) == [true, true]
      signal(zone, :lose, 293)
      assert eventually(fn -> over?(zone, 293) and stands_now(zone, 23_832) == nil end, 3_000)

      start(zone, 293, 0)
      done(zone, 293, 1134)
      assert can_fight(stands(zone, 23_832)) == [false, false]
      done(zone, 293, 1431)
      assert strike(zone, exile, stands(zone, 23_832).entity.guid) > 0
    end

    test "who comes back while the objective is open comes back a foe, and after it as their own row has them" do
      {zone, [exile, _]} = play(50, world: 1181, script: MalgraveTrail.Event)
      for o <- [18, 38, 39], do: done(zone, 50, o)
      raider = stands(zone, 20_597).entity.guid
      assert faction(Instance.get_creature(zone, raider)) == @dreg

      kill(zone, raider, exile)
      come_back(zone, raider)
      assert faction(Instance.get_creature(zone, raider)) == @dreg
      assert strike(zone, exile, raider) > 0

      kill(zone, raider, exile)
      done(zone, 50, 63)
      come_back(zone, raider)
      assert faction(Instance.get_creature(zone, raider)) == @friendly
    end
  end

  describe "killed early" do
    test "Haggar the Hammer, a foe from the start, counts when his step comes" do
      {zone, [exile, _]} = play(369)
      done(zone, 369, 1411)
      kill(zone, stands(zone, 40_406).entity.guid, exile)
      for o <- [1412, 1413], do: done(zone, 369, o)

      assert eventually(fn -> over?(zone, 369) end, 3_000),
             "still open: #{inspect(objective(zone, 369, 1414))}"
    end
  end

  describe "the Malgrave Trail:" do
    test "the Dreg who raid Bonebreaker Village turn, the villagers do not, and the siege is won" do
      {zone, [exile, dominion]} = play(50, world: 1181, script: MalgraveTrail.Event)
      for o <- [18, 38, 39], do: done(zone, 50, o)
      raid = [20_597, 20_598, 20_599, 20_600, 20_714]
      assert eventually(fn -> length(crew(zone, raid, @village)) == 18 end, 3_000)
      villager = stands(zone, 20_588)
      assert faction(villager) == 805

      for c <- crew(zone, raid, @village) do
        assert faction(c) == @dreg, "#{c.entity.name} is of faction #{faction(c)}"
        assert can_fight(c) == [true, true]
      end

      guid = hd(crew(zone, raid, @village)).entity.guid
      assert strike(zone, exile, guid) > 0
      assert strike(zone, dominion, guid) > 0
      for c <- crew(zone, raid, @village), do: kill(zone, c.entity.guid, exile)
      assert eventually(fn -> match?(%{status: :active}, objective(zone, 50, 824)) end, 3_000)
      assert %{status: :succeeded} = objective(zone, 50, 63)
      kill(zone, stands(zone, 19_665).entity.guid, dominion)
      assert eventually(fn -> over?(zone, 50) end, 3_000)
    end

    test "the warmongers of the other clan turn, who are friends of the players elsewhere" do
      {zone, [_, dominion]} = play(41, world: 1181, script: MalgraveTrail.Event)
      done(zone, 41, 19)
      c = stands(zone, 33_293)
      assert faction(c) == @hates_player
      assert can_fight(c) == [true, true]
      assert strike(zone, dominion, c.entity.guid) > 0
      assert can_fight(stands(zone, 20_918)) == [false, false]
    end

    test "an event without foes of its own turns them to Hates Player" do
      {zone, [exile, _]} = play(514, world: 1181, script: MalgraveTrail.Event)

      for id <- [33_675, 33_676, 33_677] do
        c = stands(zone, id)
        assert faction(c) == @hates_player
        assert can_fight(c) == [true, true]
      end

      assert strike(zone, exile, stands(zone, 33_675).entity.guid) > 0
    end
  end

  describe "who does not turn" do
    test "a unit of one side's own, which the other side can fight as it is" do
      {zone, _} = play(293)
      done(zone, 293, 1134)
      done(zone, 293, 1431)

      # (Captain Onghr's row, placed as a Dominion NPC and as an Exile one)
      for {faction, i} <- Enum.with_index([170, 171]) do
        at = {500.0 + 20 * i, 0.0, 0.0}
        signal(zone, :spawn, {23_832, at, faction})

        assert [c] =
                 eventually(
                   fn -> with [] <- creatures_of(zone, 23_832, at, 5.0), do: nil end,
                   3_000
                 )

        assert faction(c) == faction
      end
    end

    test "the players' own helper, the Freebot Basher who hates the Dreg of Clunk's Scrap-O-Teria" do
      {zone, _} = play(40, world: 1181, script: MalgraveTrail.Event)
      for o <- [29, 47], do: done(zone, 40, o)
      assert %{status: :active} = objective(zone, 40, 858)
      assert can_fight(stands(zone, 19_776)) == [true, true]
      assert faction(stands(zone, 19_778)) == 1060
    end

    test "a unit a use frees (the Accruals Supervisor of \"Protostar Property\")" do
      {zone, _} = play(285)
      for o <- first_steps(285, 41_768), do: done(zone, 285, o)
      c = stands(zone, 41_768)

      assert Enum.any?(
               credited(285, 41_768),
               &match?(%{status: :active}, objective(zone, 285, &1))
             )

      assert faction(c) == @friendly
    end
  end

  # -- the event ------------------------------------------------------------------------------------------------

  # Event `id` of an adventure, played alone, with an Exile and a Dominion player of level 50 in the zone.
  defp play(id, opts \\ []) do
    script = Keyword.get(opts, :script, CrimelordsOfWhitevale.Event)

    fights =
      for boss <- Keyword.get(opts, :fights, []),
          {module, args} <- Registry.lookup(:creature, boss),
          do: {:creature, [boss], module, args}

    zone =
      start_zone(
        world_id: Keyword.get(opts, :world, 1323),
        instance_id: System.unique_integer([:positive]),
        scripts: [{:map, :all, Driver, nil}, {:public_event, [id], script, nil} | fights],
        instance: %{
          kind: :adventure,
          owner: nil,
          difficulty: Keyword.get(opts, :difficulty, 0),
          defeated: []
        }
      )

    players = [join(zone, 7_701, @exile), join(zone, 7_702, @dominion)]
    start(zone, id, variant(id))
    {zone, players}
  end

  defp start(zone, id, variant) do
    signal(zone, :play, {id, %{variant: variant, at: {0.0, 0.0, 0.0}}})

    assert eventually(fn -> not over?(zone, id) end, 3_000),
           "event #{id} did not start: #{inspect(script_errors(zone), limit: 3)}"
  end

  defp variant(285), do: Enum.find_index(variants(285), &(inspect(spawned(&1)) =~ "41768"))
  defp variant(_), do: 0

  defp variants(id),
    do: BezgelorData.Instances.for_world(1323)["adventure"]["events"][to_string(id)]["variants"]

  defp spawned(variant) do
    phases = Map.values(variant["phases"])

    for s <- BezgelorData.Instances.for_world(1323)["spawns"],
        s["phase"] in phases,
        do: s["creature_id"]["normal"]
  end

  # The steps of the variant before the one whose objective credits `creature_id`.
  defp first_steps(id, creature_id) do
    chain = Enum.at(variants(id), variant(id))["chain"]

    chain
    |> Enum.take_while(fn step -> not Enum.any?(step, &(&1 in credited(id, creature_id))) end)
    |> List.flatten()
  end

  defp credited(id, creature_id) do
    for {objective, %{kill: ids}} <- BezgelorWorld.PublicEvent.Definitions.get(id).credit,
        creature_id in ids,
        do: objective
  end

  defp join(zone, id, faction) do
    race = if faction == @exile, do: 1, else: 4

    enter_sturdy(zone, connection(),
      id: id,
      luck: false,
      character: [faction_id: faction, race: race, level: 50]
    )
  end

  # Objective `o` is done: the players walk to its place where it has one, else the event counts it.
  defp done(zone, event, o) do
    assert eventually(fn -> match?(%{status: :active}, objective(zone, event, o)) end, 5_000),
           "#{o} did not open: #{inspect(objective(zone, event, o))}"

    case @places[o] do
      nil -> signal(zone, :advance, {event, o, 1_000})
      place -> for p <- [player_guid(7_701), player_guid(7_702)], do: move(zone, p, wl(place))
    end

    assert eventually(fn -> not match?(%{status: :active}, objective(zone, event, o)) end, 8_000),
           "#{o} is not done"

    # (the zone has played the step's scripts: a message of ours waits behind them)
    Instance.info(zone)
  end

  defp over?(zone, event), do: not match?(%{status: :active}, public_events(zone)[event])

  defp signal(zone, name, data), do: Instance.scripts(zone, {:signal_maps, name, data})

  # -- the units ------------------------------------------------------------------------------------------------

  defp living(zone, id),
    do:
      zone |> creatures_of(id, {0.0, 0.0, 0.0}, 200_000.0) |> Enum.filter(&(&1.ai.state != :dead))

  defp stands_now(zone, id), do: List.first(living(zone, id))

  defp stands(zone, id),
    do: eventually(fn -> stands_now(zone, id) end, 3_000) || flunk("no #{id} stands there")

  # Those of `ids` at the event's own place: more of the same rows stand elsewhere in these worlds from the start.
  defp crew(zone, ids, at),
    do: for(id <- ids, c <- creatures_of(zone, id, at, 100.0), c.ai.state != :dead, do: c)

  defp faction(c), do: c |> ServerEntityCreate.creature_factions() |> elem(0)
  defp view(c), do: %{type: :creature, creature_id: c.entity.creature_id, faction: faction(c)}

  # Whether an Exile and a Dominion player can fight it.
  defp can_fight(c),
    do:
      for(
        f <- [@exile, @dominion],
        do: Faction.units_hostile?(%{type: :player, faction: f, reputation: %{}}, view(c))
      )

  defp peace(a, b),
    do:
      not Faction.units_hostile?(view(a), view(b)) and
        not Faction.units_hostile?(view(b), view(a))

  defp kill(zone, guid, player),
    do: assert({:ok, :killed, _} = damage(zone, guid, player, 2_000_000_000))

  defp come_back(zone, guid) do
    send(
      GenServer.whereis(Instance.via_tuple(elem(zone, 0), elem(zone, 1))),
      {:respawn_creature, guid}
    )

    assert eventually(
             fn ->
               match?(%{ai: %{state: s}} when s != :dead, Instance.get_creature(zone, guid))
             end,
             3_000
           ),
           "it did not come back"
  end

  # The health up to four casts of the player's builder take from the unit, from 2.5 m.
  defp strike(zone, player, guid) do
    flush()
    before = Instance.get_creature(zone, guid).entity.health

    Enum.reduce_while(1..4, 0, fn i, _ ->
      {x, y, z} = Instance.get_creature(zone, guid).entity.position
      {dx, _, dz} = CombatCase.ahead({0.0, 0.0, 0.0}, 0.0, 2.5)
      move(zone, player, {x - dx, y, z - dz})

      Instance.cast_spell(zone, player, %{
        spell4_base_id: @builder,
        target_id: guid,
        client_cast_id: i
      })

      if eventually(fn -> Instance.get_creature(zone, guid).entity.health < before end, 700),
        do: {:halt, before - Instance.get_creature(zone, guid).entity.health},
        else: {:cont, 0}
    end)
  end
end
