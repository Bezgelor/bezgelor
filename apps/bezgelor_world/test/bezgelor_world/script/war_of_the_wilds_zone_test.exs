defmodule BezgelorWorld.Script.WarOfTheWildsZoneTest.Driver do
  @moduledoc false
  use BezgelorWorld.Script

  @impl true
  def on_signal(:spawn, {creature_id, position, level, faction}, _ctx), do: [{:spawn, creature_id, position, tag: :boss, level: level, faction: faction}]
  def on_signal(:advance, {event, objective, amount}, _ctx), do: [{:public_event, :advance, event, objective, amount}]
  def on_signal(:hurt, {amount, source}, _ctx), do: [{:hurt, :players, amount, source}]
  def on_signal(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.Script.WarOfTheWildsZoneTest do
  @moduledoc """
  War of the Wilds in a real zone, with the client oracle on every packet: every boss and champion casts its rotation through the spell pipeline; the opening for both
  sides; the intro; the war (control points and their guards, the armies, the champions, the shrines, the level and the HUD); promotions; the strategy objectives; the
  medals; the win and the loss.
  """
  use BezgelorWorld.ScriptCase, async: false

  import Bitwise

  alias BezgelorData.Instances
  alias BezgelorWorld.{ClientUse, Faction}
  alias BezgelorWorld.Script.{Encounter, HeldHazards, Registry}
  alias BezgelorWorld.Script.WarOfTheWildsZoneTest.Driver
  alias BezgelorWorld.Scripts.WarOfTheWilds, as: Adventure
  alias BezgelorWorld.Scripts.WarOfTheWilds.{Army, Boss, Champion, Event, Spells}

  @sturdy 100_000_000
  @base {4994.0, -709.15, -5773.0}
  @team ["warrior", "medic", "esper_cc", "slinger_dps", "stalker_ganker"]

  defp doc, do: Instances.for_world(1393)
  defp adv, do: doc()["adventure"]

  setup do
    Application.put_env(:bezgelor_world, :wotw_team, @team)
    on_exit(fn -> Application.delete_env(:bezgelor_world, :wotw_team) end)
    :ok
  end

  # -- the bosses and the champions -----------------------------------------------------------------------------------------------

  defp spec_for(creature_id) do
    [{module, spec}] = Registry.lookup(:creature, creature_id) |> Enum.filter(fn {m, _} -> m in [Encounter, Boss, Champion] end)
    {module, spec}
  end

  defp spec(creature_id, opts) do
    {_m, spec} = spec_for(creature_id)
    first = Keyword.get(opts, :first, 150)
    every = Keyword.get(opts, :every, 60_000)
    keep = Keyword.get(opts, :abilities)

    abilities =
      spec.abilities
      |> Enum.filter(&(keep == nil or &1.name in keep))
      |> Enum.with_index()
      |> Enum.map(fn {a, i} -> %{a | index: i, first_ms: first + i * Keyword.get(opts, :stagger, 0), every_ms: every, jitter_ms: 0} end)

    %{spec | abilities: abilities, auto_attack: Keyword.get(opts, :auto_attack, false), stationary: Keyword.get(opts, :stationary, true)}
  end

  defp join(zone, opts) do
    guid = enter(zone, connection(), opts)
    health = Keyword.get(opts, :health, @sturdy)
    :ok = Instance.update_entity(zone, guid, &%{&1 | health: health, max_health: health})
    guid
  end

  defp fight(creature_id, spec, boss_at, player_at, opts \\ []) do
    {module, _} = spec_for(creature_id)
    scripts = [{:map, :all, Driver, nil}, {:creature, [creature_id], module, spec}] ++ Keyword.get(opts, :extra, [])
    zone = start_zone(scripts: scripts)
    player = join(zone, position: player_at)
    Instance.scripts(zone, {:signal_maps, :spawn, {creature_id, boss_at, Keyword.get(opts, :level, 25), Keyword.get(opts, :faction, 897)}})

    guid =
      eventually(
        fn ->
          case creatures_of(zone, creature_id, boss_at, 5.0) do
            [c | _] -> c.entity.guid
            _ -> nil
          end
        end,
        3_000
      )

    assert guid, "the creature did not spawn: #{inspect(script_errors(zone), limit: 3)}"
    {zone, player, guid}
  end

  defp pull({zone, player, guid}) do
    {:ok, :damaged, _} = damage(zone, guid, player, 1)
    {zone, player, guid}
  end

  defp casts(zone), do: for({_, {:cast, :self, spell, _}} <- actions(zone), do: spell)

  defp packets_for(ms), do: take_until(System.monotonic_time(:millisecond) + ms, [])

  defp take_until(deadline, acc) do
    left = deadline - System.monotonic_time(:millisecond)

    if left <= 0 do
      Enum.reverse(acc)
    else
      receive do
        {:sent, op, data, verdict} ->
          assert verdict == :ok, "#{op} rejected by the client: #{inspect(verdict)}"
          take_until(deadline, [{op, data} | acc])
      after
        left -> Enum.reverse(acc)
      end
    end
  end

  defp encounter(id), do: Enum.find(doc()["encounters"] ++ doc()["units"], &(&1["id"] == id))
  defp creature_id(id), do: encounter(id)["creature_id"]["normal"]

  @fighters ~w(hoarfrost corrupter glaciax chieftain) ++
              for(side <- ~w(dominion exile), key <- ~w(warrior medic esper_cc esper_pet engineer_bot engineer_pyro slinger_dps slinger_heal stalker_zerk stalker_ganker), do: "champion-#{side}-#{key}")

  describe "every boss and champion: its abilities go through the spell pipeline" do
    for boss <- @fighters do
      test "#{boss} casts its rotation (telegraphs accepted by the client's parser)" do
        id = creature_id(unquote(boss))
        {_m, real} = spec_for(id)
        spells = for a <- real.abilities, is_integer(a.spell4_id), do: a.spell4_id
        sp = spec(id, stagger: 700, first: 200)
        {zone, player, guid} = fight(id, sp, {0.0, 0.0, 0.0}, {4.0, 0.0, 0.0}, faction: if(String.contains?(unquote(boss), "exile"), do: 171, else: 170)) |> pull()
        _ = {player, guid}
        direct = for a <- sp.abilities, is_integer(a.spell4_id), is_nil(a.hazard), do: a.spell4_id

        if direct != [] do
          want = min(2, length(direct))

          assert eventually(fn -> Enum.count(direct, &(&1 in casts(zone))) >= want end, 14_000),
                 "#{unquote(boss)} should have cast #{want} of #{inspect(direct)}, cast #{inspect(casts(zone))}"
        end

        packets_for(300)
        assert is_list(spells)
        assert script_errors(zone) == []
      end
    end
  end

  describe "the mechanics that need more than a cast" do
    test "Call of Darkness: adds when it starts, six more when it is cast to the end, only the two when it is interrupted" do
      id = creature_id("corrupter")
      shadowling = 46_709
      sp = spec(id, abilities: ["Call of Darkness"], first: 150)
      {zone, _player, guid} = fight(id, sp, {0.0, 0.0, 0.0}, {4.0, 0.0, 0.0}) |> pull()
      assert eventually(fn -> length(creatures_of(zone, shadowling, {0.0, 0.0, 0.0}, 60.0)) >= 2 end, 6_000), "the first two adds"
      # cast to the end: the hook of a finished cast (not the first hit) brings six more
      _ = guid
      trigger(zone, encounter("corrupter")["name"], :on_cast_completed, [45_390, []])
      assert eventually(fn -> length(creatures_of(zone, shadowling, {0.0, 0.0, 0.0}, 60.0)) >= 8 end, 4_000), "six more adds"
      assert script_errors(zone) == []
    end

    test "Request Assistance cast to the end by a champion: the map script is told, the others run to the pad" do
      id = creature_id("champion-dominion-warrior")
      sp = spec(id, abilities: ["Request Assistance"], first: 150)
      scripts = [{:map, :all, Driver, nil}, {:map, :all, Adventure, nil}]
      {zone, _p, guid} = fight(id, sp, {0.0, 0.0, 0.0}, {4.0, 0.0, 0.0}, extra: scripts) |> pull()
      _ = guid
      trigger(zone, encounter("champion-dominion-warrior")["name"], :on_cast_completed, [32_069, []])
      assert_action(zone, {:signal, :map, "champion_assist", _}, 3_000)
    end

    test "the pull and the kill of a shrine boss are game events (encounter.engaged, encounter.defeated)" do
      Bezgelor.Events.TestHelpers.subscribe([:encounter_engaged, :encounter_defeated])
      id = creature_id("glaciax")
      {zone, player, guid} = fight(id, spec(id, abilities: []), {0.0, 0.0, 0.0}, {4.0, 0.0, 0.0}) |> pull()
      assert_receive {:event, :encounter_engaged, %{creature_id: ^id}}, 3_000
      {:ok, _, _} = damage(zone, guid, player, @sturdy)
      assert_receive {:event, :encounter_defeated, %{creature_id: ^id, name: name}}, 3_000
      assert name =~ "Glaciax"
    end
  end

  # -- the adventure's scripts in a zone ---------------------------------------------------------------------------------------

  defp adventure_zone(opts \\ []) do
    difficulty = Keyword.get(opts, :difficulty, 0)
    faction = Keyword.get(opts, :faction, 167)
    events = [170, 171]
    # (the Giant Totems and the Chieftain run their encounter scripts, as the registry binds them in the real world: the tuned health)
    statics = for id <- [25_952, 25_956, 25_958], do: {:creature, [id], Encounter, spec(id, abilities: [], stationary: true)}

    zone =
      start_zone([
        scripts: [{:map, :all, Driver, nil}, {:map, :all, Adventure, nil}, {:public_event, events, Event, nil}, {:spell, Spells.__script__().ids, Spells, nil}] ++ statics ++ Keyword.get(opts, :extra, []),
        instance: %{kind: :adventure, owner: nil, difficulty: difficulty, defeated: []}
      ] ++ Keyword.take(opts, [:world_id, :instance_id]))

    Keyword.get(opts, :before, fn _zone -> :ok end).(zone)
    player = join(zone, position: @base, character: [faction_id: faction])

    assert eventually(fn -> public_events(zone)[158] end, 3_000),
           "the adventure did not start: #{inspect(script_errors(zone), limit: 4)} #{inspect(script_list(zone), limit: 6)}"

    {zone, player}
  end

  defp map_state(zone), do: script_state(zone, "WarOfTheWilds")
  defp signal(zone, name, data \\ nil), do: Instance.scripts(zone, {:signal_maps, name, data})

  defp status_of(zone, event, objective) do
    case public_events(zone)[event] do
      %{objective_states: states} -> Enum.find_value(states, &if(&1.id == objective, do: &1.status))
      _ -> nil
    end
  end

  defp count_of(zone, event, objective) do
    case public_events(zone)[event] do
      %{objective_states: states} -> Enum.find_value(states, &if(&1.id == objective, do: &1.count))
      _ -> nil
    end
  end

  defp step_until(zone, fun, what, timeout \\ 5_000),
    do: assert(eventually(fn -> fun.() end, timeout), "#{what}: #{inspect(Map.take(map_state(zone) || %{}, [:phase, :side, :captures, :kills, :level, :points, :strategy]), limit: 12)} #{inspect(script_errors(zone), limit: 3)}")

  defp field(zone), do: Instance.creatures_in_range(zone, @base, 3000.0, true)
  defp of_ids(zone, ids), do: Enum.filter(field(zone), &(&1.entity.creature_id in ids))
  defp view(player), do: %{guid: player, type: :player, name: "Scripted", faction: 167, alive?: true, position: @base, level: 25}
  defp call(zone, hook, args), do: trigger(zone, "WarOfTheWilds", hook, args)
  defp activate(zone, player, guid), do: call(zone, :on_activate, [view(player), %{guid: guid}, :activate])

  # The shrine boss `key` falls and the player takes its shrine; the shrine's guid.
  defp take_shrine(zone, player, key) do
    step_until(zone, fn -> map_state(zone).st.shrines[key].boss end, "the boss is in the zone")
    signal(zone, "shrine_#{key}")

    step_until(
      zone,
      fn ->
        map_state(zone).st.shrines[key].state == :open and map_state(zone).st.shrines[key].shrine
      end,
      "the shrine stands"
    )

    shrine = map_state(zone).st.shrines[key].shrine
    activate(zone, player, shrine)
    assert map_state(zone).st.shrines[key].state == :skeech
    shrine
  end

  # The ActionBarShortcutSet on show in the floating slot, and a press of its button `index` (the client's own message).
  @floating 7
  defp bar({zone_id, instance_id}, player) do
    state = :sys.get_state(Instance.via_tuple(zone_id, instance_id))
    BezgelorWorld.Zone.PlayerAuras.shown_bar(state.player_info[player], @floating)
  end

  defp press(zone, player, index),
    do:
      Instance.bar_button(zone, player, %{
        set: @floating,
        index: index,
        target: player,
        position: nil,
        client_cast_id: 1
      })

  # The player stands by a soldier of the kind `key` and casts the Promote spell at it.
  defp promote(zone, player, key, spell) do
    {unit, _} =
      Enum.find(map_state(zone).units, fn {_g, u} -> u.key == key and u.kind == :unit end)

    position = creature(zone, unit).entity.position
    :ok = Instance.update_entity(zone, player, &%{&1 | position: position})
    signal(zone, "spell", %{caster: player, spell: spell, targets: [unit]})
  end

  defp tick(zone), do: call(zone, :on_timer, [:tick, nil])

  defp begin_war(zone) do
    signal(zone, "skip_intro")
    step_until(zone, fn -> map_state(zone).phase == :war and map_size(map_state(zone).champions) == 5 and Enum.all?(map_state(zone).champions, fn {_k, c} -> c.guid end) end, "the war has begun", 8_000)
  end

  defp lua_ids(packets), do: for({:server_quest_lua_event, <<b0, b1, _::binary>>} <- packets, do: b0 + ((b1 &&& 0x3F) <<< 8))

  # Every LuaEvent of `ids` among the packets as they come (each through the client's parser), however long the
  # oracle's queue of the war's opening packets takes; `timeout` only bounds a failure.
  defp await_lua_events(ids, timeout \\ 10_000), do: await_lua_events(ids, [], System.monotonic_time(:millisecond) + timeout)

  defp await_lua_events([], _seen, _deadline), do: :ok

  defp await_lua_events(missing, seen, deadline) do
    receive do
      {:sent, op, data, verdict} ->
        assert verdict == :ok, "#{op} rejected by the client: #{inspect(verdict)}"
        got = lua_ids([{op, data}])
        await_lua_events(missing -- got, got ++ seen, deadline)
    after
      max(deadline - System.monotonic_time(:millisecond), 0) -> flunk("LuaEvents #{inspect(missing)} not sent (seen #{inspect(Enum.reverse(seen))})")
    end
  end

  describe "the opening and the intro" do
    test "the first Exile player: Dominion champions, the intro 170 (the professor, Meet Darven active), the adventure's bars" do
      {zone, _player} = adventure_zone()
      s = map_state(zone)
      assert s.side == "exile" and s.phase == :intro
      step_until(zone, fn -> public_events(zone)[170] && status_of(zone, 170, 508) == :active end, "the intro is on")
      assert eventually(fn -> of_ids(zone, [26_867]) != [] end, 3_000), "Professor Darven"
      assert status_of(zone, 158, 1658) == :active or count_of(zone, 158, 1658) != nil
      assert status_of(zone, 158, 5228) == :active and status_of(zone, 158, 5230) == :active
    end

    test "a Dominion player: Exile champions, the intro 171 with Director Gigasta" do
      {zone, _player} = adventure_zone(faction: 166)
      step_until(zone, fn -> map_state(zone).side == "dominion" and public_events(zone)[171] end, "171")
      assert eventually(fn -> of_ids(zone, [27_056]) != [] end, 3_000), "Director Gigasta"
    end

    # The whole intro as the players of each side do it: every use is one their client offers (`ClientUse`), made where the unit stands.
    for {side, faction, event, cast} <- [
          {"Exile", 167, 170, %{professor: 26_867, warrior: 26_961, commander: 26_868}},
          {"Dominion", 166, 171, %{professor: 27_056, warrior: 27_102, commander: 27_057}}
        ] do
      @tag timeout: 400_000
      test "the chain, #{side}: meet, kill three rootbrutes, build, follow out of the cave, observe, kill two Moodies, retake, kill the warrior, meet the commander; the briefing ends it" do
        event = unquote(event)
        cast = unquote(Macro.escape(cast))

        [meet, rootbrutes, build, follow, observe, moodies, retake, warrior, commander, briefing] =
          adv()["events"][to_string(event)]["variants"]
          |> hd()
          |> Map.fetch!("chain")
          |> List.flatten()

        {zone, player} = adventure_zone(faction: unquote(faction))
        active(zone, event, meet)
        call(zone, :on_timer, [{:intro_line, "meet"}, nil])
        assert_action(zone, {:yell, _, "I am here, deeper in the cave" <> _})

        # where the client's arrow for the step points (WorldLocation2 20262), not beside the arrival
        cave = one(zone, cast.professor)
        assert flat(place(zone, cave), {5071.5, 0.0, -5760.7}) < 4.0
        walk_and_use(zone, player, cave)

        active(zone, event, rootbrutes)
        step_until(zone, fn -> length(of_ids(zone, [25_961])) == 3 end, "three rootbrutes")
        kill(zone, player, 25_961)

        active(zone, event, build)
        assert_action(zone, {:yell, _, "Now use the Energy Node" <> _})
        walk_and_use(zone, player, one(zone, 26_916))
        active(zone, event, follow, 30_000)

        assert eventually(fn -> map_state(zone).reported[:show] != nil end, 2_000),
               "the HUD is shown once the first totem is built"

        # out of the cave: ten metres from the mark is near enough, and the professor of the cave goes
        assert_action(zone, {:yell, _, "Well done! Now leave the cave" <> _})
        assert status_of(zone, event, observe) != :active
        stand(zone, player, {4791.5, -719.7, -5664.2})
        active(zone, event, observe)

        step_until(
          zone,
          fn -> length(of_ids(zone, [cast.professor])) == 1 end,
          "one professor, outside"
        )

        outside = one(zone, cast.professor)
        assert outside != cave
        assert_action(zone, {:yell, _, "Here I am. Talk to me" <> _})
        walk_and_use(zone, player, outside)

        active(zone, event, moodies)
        step_until(zone, fn -> length(of_ids(zone, [26_046])) == 2 end, "two Moodies")
        kill(zone, player, 26_046)
        active(zone, event, retake)
        walk_and_use(zone, player, one(zone, 26_889))
        active(zone, event, warrior, 30_000)
        one(zone, cast.warrior)
        assert_action(zone, {:yell, _, "An enemy warrior stands at the control point!" <> _})
        kill(zone, player, cast.warrior)
        active(zone, event, commander)
        walk_and_use(zone, player, one(zone, cast.commander))

        active(zone, event, briefing)

        assert_action(
          zone,
          {:yell, _, "The Moodies will march on the control point you have just taken. Hold it!"},
          35_000
        )

        assert map_state(zone).phase == :intro
        step_until(zone, fn -> map_state(zone).phase == :war end, "the war", 30_000)
        assert script_errors(zone) == []
      end
    end

    test "a group of both sides: every champion is an enemy of each member" do
      {zone, _player} = adventure_zone()
      join(zone, position: @base, id: 7_702, character: [faction_id: 166])
      begin_war(zone)
      champions = for {_key, c} <- map_state(zone).champions, do: c.guid
      assert length(champions) == 5
      for guid <- champions, do: assert(foes(zone, guid) == [166, 167])
      assert script_errors(zone) == []
    end

    test "a member of the other side who joins in the war: the champions that stand there are their enemies too" do
      {zone, _player} = adventure_zone()
      begin_war(zone)
      champions = for {_key, c} <- map_state(zone).champions, do: c.guid
      assert length(champions) == 5
      join(zone, position: @base, id: 7_702, character: [faction_id: 166])

      step_until(
        zone,
        fn -> Enum.all?(champions, &(foes(zone, &1) == [166, 167])) end,
        "all five are enemies of both"
      )

      assert script_errors(zone) == []
    end

    for {what, other, first} <- [
          {"a group of both sides", :before, :stays},
          {"who is left when the first player, who decided the side, has gone", :before, :leaves},
          {"a member of the other side who joins when the warrior stands there", :after, :stays}
        ] do
      @tag timeout: 200_000
      test "the intro's warrior is an enemy of #{what}" do
        {zone, player} = adventure_zone()

        join_other = fn ->
          join(zone, position: @base, id: 7_702, character: [faction_id: 166])
        end

        if unquote(other) == :before, do: join_other.()
        if unquote(first) == :leaves, do: Instance.leave(zone, player)

        chain =
          adv()["events"]["170"]["variants"] |> hd() |> Map.fetch!("chain") |> List.flatten()

        for objective <- Enum.take_while(chain, &(&1 != 515)) do
          active(zone, 170, objective, 30_000)
          advance(zone, 170, objective, 3)
        end

        active(zone, 170, 515, 30_000)
        warrior = one(zone, 26_961)
        if unquote(other) == :after, do: join_other.()

        step_until(
          zone,
          fn -> foes(zone, warrior) == [166, 167] end,
          "the warrior is an enemy of both"
        )

        assert script_errors(zone) == []
      end
    end

    # The factions of players that may fight this unit.
    defp foes(zone, guid) do
      c = Instance.get_creature(zone, guid).entity
      unit = %{type: :creature, creature_id: c.creature_id, faction: c.faction}
      for f <- [166, 167], Faction.units_hostile?(%{type: :player, faction: f}, unit), do: f
    end

    test "what the war is about cannot be hurt while the intro runs, and can once the war has begun" do
      {zone, player} = adventure_zone()
      {boss, boss_at} = {creature_id("hoarfrost"), {4349.4, -746.3, -5608.4}}

      units = [
        {25_952, {3928.7, -695.3, -5313.6}, 891},
        {25_958, {3928.7, -695.9, -5310.1}, 891},
        {boss, boss_at, 897}
      ]

      for {id, at, faction} <- units, do: signal(zone, :spawn, {id, at, 25, faction})

      guids =
        for {id, _, _} <- units do
          guid = one(zone, id)
          assert refused?(zone, guid, player), "creature #{id} can be hurt in the intro"
          assert_action(zone, {:set_flags, ^guid, %{invulnerable: true, passive: true}})
          guid
        end

      begin_war(zone)
      assert for({id, _, _} <- units, do: one(zone, id)) == guids
      for guid <- guids, do: assert({:ok, _, _} = damage(zone, guid, player, 1))
      damage(zone, hd(guids), player, @sturdy)
      step_until(zone, fn -> map_state(zone).phase == :won end, "won")
      assert script_errors(zone) == []
    end

    # As in the real zone, whose units are there before the first player.
    test "nor can a unit that stood in the zone before anybody came" do
      {zone, player} =
        adventure_zone(
          before: fn zone ->
            signal(zone, :spawn, {25_958, {3928.7, -695.9, -5310.1}, 25, 891})
            assert eventually(fn -> of_ids(zone, [25_958]) != [] end, 3_000), "the Chieftain"
          end
        )

      assert map_state(zone).phase == :intro
      chieftain = one(zone, 25_958)
      assert refused?(zone, chieftain, player), "it can be hurt in the intro"
      begin_war(zone)
      assert one(zone, 25_958) == chieftain
      assert {:ok, _, _} = damage(zone, chieftain, player, 1)
      assert script_errors(zone) == []
    end

    defp refused?(zone, guid, player),
      do: eventually(fn -> damage(zone, guid, player, 1) == {:error, :invulnerable} end, 2_000)
  end

  defp active(zone, event, objective, timeout \\ 5_000),
    do:
      step_until(
        zone,
        fn -> status_of(zone, event, objective) == :active end,
        "#{objective} active",
        timeout
      )

  defp one(zone, creature_id) do
    step_until(zone, fn -> of_ids(zone, [creature_id]) != [] end, "creature #{creature_id}")
    [unit | _] = of_ids(zone, [creature_id])
    unit.entity.guid
  end

  defp place(zone, guid), do: Instance.get_creature(zone, guid).entity.position
  defp flat({x, _, z}, {a, _, b}), do: :math.sqrt((x - a) ** 2 + (z - b) ** 2)

  defp stand(zone, player, at),
    do: :ok = Instance.update_entity(zone, player, &%{&1 | position: at})

  # Up to a unit and use it, as far as the player's client offers that.
  defp walk_and_use(zone, player, guid) do
    {x, y, z} = place(zone, guid)
    stand(zone, player, {x + 1.0, y, z})

    step_until(
      zone,
      fn -> ClientUse.offered(zone, player, guid) != nil end,
      "the client offers a use of unit #{guid}"
    )

    ClientUse.use!(zone, player, guid)
  end

  defp kill(zone, player, creature_id),
    do: for(c <- of_ids(zone, [creature_id]), do: damage(zone, c.entity.guid, player, @sturdy))

  defp advance(zone, event, objective, amount \\ 1),
    do: signal(zone, :advance, {event, objective, amount})

  describe "the war" do
    test "skipping the intro: 13 control points (the first the group's, seven neutral, six the Moodies'), their guards, five champions, the Giant Totems and the bars" do
      {zone, _player} = adventure_zone()
      begin_war(zone)
      s = map_state(zone)
      assert map_size(s.nodes) == 13
      assert s.nodes[1].owner == :skeech
      owners = s.nodes |> Map.values() |> Enum.frequencies_by(& &1.owner)
      assert owners == %{skeech: 1, neutral: 6, moodie: 6}
      step_until(zone, fn -> Enum.all?(Map.values(map_state(zone).nodes), & &1.guid) end, "every control point is in the zone")
      assert length(of_ids(zone, [25_429])) == 6 and length(of_ids(zone, [26_292])) == 6 and length(of_ids(zone, [26_291])) == 1
      # a Moodie Guardian and two minions at each guarded point: twelve points
      guards = Enum.count(s.units, fn {_g, u} -> u.kind == :guard end)
      assert guards >= 12 * 3 - 2
      assert map_size(s.champions) == 5
      champs = for {_k, c} <- s.champions, do: c.cid
      assert length(of_ids(zone, champs)) == 5
      assert Enum.all?(of_ids(zone, champs), &(&1.entity.faction == 170))
      for id <- [25_952, 25_958, 25_956, 25_957, 26_704, 26_705, 26_706], do: assert(of_ids(zone, [id]) != [], "creature #{id}")
      assert script_errors(zone) == []
    end

    test "the HUD: the client's LuaEvents for the level, the progress, the totem counts, the shrines and the kill / death ratio" do
      {zone, _player} = adventure_zone()
      begin_war(zone)
      await_lua_events([64, 66, 67, 68, 69, 70, 71, 72, 87])
      assert map_state(zone).reported[:skeech] == [1] and map_state(zone).reported[:moodie] == [6]
    end

    test "a control point with live guards is refused; once they are dead the group takes it: points, the counts, a Skeech guardian" do
      {zone, player} = adventure_zone()
      begin_war(zone)
      step_until(zone, fn -> map_state(zone).nodes[2].guid end, "node 2")
      node = map_state(zone).nodes[2].guid
      activate(zone, player, node)
      assert map_state(zone).nodes[2].owner == :neutral
      assert_action(zone, {:say, ^node, _})
      guards = for {g, u} <- map_state(zone).units, u.kind == :guard and u.node == 2, do: g
      assert length(guards) == 3
      for g <- guards, do: damage(zone, g, player, @sturdy)
      step_until(zone, fn -> Enum.all?(guards, &(not Map.has_key?(map_state(zone).units, &1))) end, "the guards are dead")
      activate(zone, player, node)
      step_until(zone, fn -> map_state(zone).nodes[2].owner == :skeech end, "taken")
      s = map_state(zone)
      assert s.captures == 1 and s.neutral_captures == 1 and s.points >= 40.0
      step_until(zone, fn -> length(of_ids(zone, [26_291])) == 2 end, "the Skeech Totem stands at 2")
      step_until(zone, fn -> Enum.any?(map_state(zone).units, fn {_g, u} -> u.key == "skeech_guardian" and u.node == 2 end) end, "a Skeech guardian")
      assert map_state(zone).reported[:skeech] == [2]
    end
  end

  # -- the armies, the champions, the shrines -------------------------------------------------------------------------------------------

  defp units_of(zone, side, kind \\ :unit), do: Enum.count(map_state(zone).units, fn {_g, u} -> u.side == side and u.kind == kind end)
  defp units_with(zone, key), do: Enum.count(map_state(zone).units, fn {_g, u} -> u.key == key end)
  defp node_pos(n), do: List.to_tuple(Enum.at(adv()["places"]["totems"], n - 1)["position"])
  defp creature(zone, guid), do: Instance.creatures_in_range(zone, {0.0, 0.0, 0.0}, 100_000.0, true) |> Enum.find(&(&1.entity.guid == guid))

  describe "the armies" do
    test "every source is due: Skeech soldiers at the base and the first point, Moodies at the lair and the points they hold; they are told to march" do
      {zone, _player} = adventure_zone()
      begin_war(zone)
      signal(zone, "muster")
      step_until(zone, fn -> units_of(zone, :skeech) >= 4 and units_of(zone, :moodie) >= 8 end, "soldiers and Moodies", 8_000)
      assert_action(zone, {:move_path, _, [_ | _], 5.5}, 6_000)

      # by the roads, 66 m at a time: some way has a bend in it
      ways = for {_, {:move_path, _, points, 5.5}} <- actions(zone), do: points
      assert Enum.any?(ways, &(length(&1) > 2))
      assert script_errors(zone) == []
    end

    # 214 m by the road from the first point to the second, at 5.5 m/s
    @tag timeout: 120_000
    test "Skeech soldiers from the first point reach the second and fight its guards: the exchange is carried out as hurts" do
      {zone, _player} = adventure_zone()
      begin_war(zone)
      signal(zone, "muster")
      assert_action(zone, {:hurt, _, _, nil}, 90_000)
      assert eventually(fn -> Enum.any?(actions(zone), fn {_, a} -> match?({:hurt, _, n, nil} when n > 0, a) end) end, 1_000)
    end

    test "Moodies standing 12 s at a Skeech point with nobody near take it back, with new guards" do
      {zone, _player} = adventure_zone()
      begin_war(zone)
      step_until(zone, fn -> Enum.all?(map_state(zone).nodes |> Map.values(), & &1.guid) end, "the points are in the zone")
      # the first soldiers have come (the spawners are due 8 s in); the thirteenth point is off the way the Skeech march
      step_until(zone, fn -> units_of(zone, :moodie) >= 2 and units_of(zone, :skeech) >= 2 end, "the first soldiers", 12_000)
      signal(zone, "capture_13")
      step_until(zone, fn -> map_state(zone).nodes[13].owner == :skeech end, "taken")
      # its Skeech guardian is dead and a Moodie soldier stands on it
      step_until(zone, fn -> Enum.any?(map_state(zone).units, fn {_g, u} -> u.key == "skeech_guardian" and u.node == 13 end) end, "the guardian is in")

      with {guard, _} <- map_state(zone).units |> Enum.find(fn {_g, u} -> u.key == "skeech_guardian" and u.node == 13 end) do
        damage(zone, guard, player_guid(), @sturdy)
        step_until(zone, fn -> not Map.has_key?(map_state(zone).units, guard) end, "the guardian is dead", 4_000)
      end

      signal(zone, "squad_at", node_pos(13))
      step_until(zone, fn -> map_state(zone).recapture[13] end, "the clock starts", 6_000)
      step_until(zone, fn -> map_state(zone).nodes[13].owner == :moodie end, "taken back", 25_000)
      assert eventually(fn -> Enum.count(map_state(zone).units, fn {_g, u} -> u.kind == :guard and u.node == 13 and u.side == :moodie end) >= 3 end, 3_000)
    end
  end

  describe "neutral control points" do
    test "a champion that stands 24 s at a neutral point with nobody near claims it for the Moodies (it stays there meanwhile); the champions are sent to the one nearest their lair" do
      {zone, _player} = adventure_zone()
      begin_war(zone)
      assert map_state(zone).nodes[5].owner == :neutral
      champ = map_state(zone).champions["warrior"].guid
      :ok = Instance.update_creature(zone, champ, &put_in(&1.entity.position, node_pos(5)))
      step_until(zone, fn -> map_state(zone).recapture[{:claim, 5}] end, "the clock starts", 6_000)
      step_until(zone, fn -> map_state(zone).nodes[5].owner == :moodie end, "claimed", 40_000)
      assert map_state(zone).reported[:moodie] == [7]
      tick(zone)
      # the champions' goal is the point they do not hold that is nearest their lair: the seventh
      # (it is told the first 130 m of the way, which end nearer to the seventh than the fifth is)
      roads = Army.network(adv()["places"]["roads"])

      left = fn from ->
        Enum.zip([from | Army.way(roads, from, node_pos(7))], Army.way(roads, from, node_pos(7)))
        |> Enum.map(fn {a, b} -> Army.dist(a, b) end)
        |> Enum.sum()
      end

      whole = left.(node_pos(5))

      assert eventually(
               fn ->
                 Enum.any?(actions(zone), fn {_, a} ->
                   match?({:move_path, ^champ, [_ | _], 6.5}, a) and
                     left.(List.last(elem(a, 2))) < whole - 100
                 end)
               end,
               3_000
             )
    end
  end

  describe "the champions" do
    test "a champion falls to a player: a tagged kill, the K:D HUD, the points; it is back after the respawn timer" do
      {zone, player} = adventure_zone()
      begin_war(zone)
      guid = map_state(zone).champions["warrior"].guid
      damage(zone, guid, player, @sturdy)
      step_until(zone, fn -> map_state(zone).kills == 1 end, "a kill")
      s = map_state(zone)
      assert s.champions["warrior"].guid == nil and s.champions["warrior"].respawn_at != nil
      assert s.points >= 15.0 and s.promo >= 13
      assert s.reported[:kdr] == [1, 0]
      assert_action(zone, {:timer, {:respawn_champion, "warrior"}, 60_000}, 2_000)
      call(zone, :on_timer, [{:respawn_champion, "warrior"}, nil])
      step_until(zone, fn -> map_state(zone).champions["warrior"].guid != nil end, "back")
    end

    test "a player's death is a death on the K:D; the champions are sent to the Skeech point nearest their lair and heal each other" do
      {zone, player} = adventure_zone()
      begin_war(zone)
      call(zone, :on_unit_death, [%{type: :player, guid: player, name: "x"}, nil])
      step_until(zone, fn -> map_state(zone).deaths == 1 and map_state(zone).reported[:kdr] == [0, 1] end, "a death")
      tick(zone)
      assert_action(zone, {:move_path, _, _, 6.5}, 3_000)
      # the Medic heals a hurt ally
      medic = map_state(zone).champions["medic"].guid
      ally = map_state(zone).champions["warrior"].guid
      :ok = Instance.update_creature(zone, ally, &put_in(&1.entity.health, 10))
      near = {4600.0, -735.0, -5500.0}
      for g <- [medic, ally], do: Instance.update_creature(zone, g, &put_in(&1.entity.position, near))
      Process.sleep(2_200)
      tick(zone)
      assert eventually(fn -> Enum.any?(actions(zone), fn {_, a} -> match?({:set_health, ^ally, n} when n > 10, a) end) end, 3_000)
    end

    test "the champions' kills: only the group's champion kills count (a tagged one); the Moodie soldiers count too for the level" do
      {zone, player} = adventure_zone()
      begin_war(zone)
      signal(zone, "kills_5")
      for _ <- 1..2 do
        g = map_state(zone).champions |> Map.values() |> Enum.find(& &1.guid) |> Map.fetch!(:guid)
        damage(zone, g, player, @sturdy)
      end

      step_until(zone, fn -> map_state(zone).kills == 7 end, "seven kills")
    end
  end

  describe "the shrines" do
    test "a shrine boss falls, its shrine stands, the group takes it: the upgrade, the points, the HUD; taking it again picks the other upgrade; the Moodies can take it back" do
      {zone, player} = adventure_zone()
      begin_war(zone)
      step_until(zone, fn -> map_state(zone).st.shrines["hoarfrost"].boss end, "the boss is in the zone")
      signal(zone, "shrine_hoarfrost")
      step_until(zone, fn -> map_state(zone).st.shrines["hoarfrost"].state == :open and map_state(zone).st.shrines["hoarfrost"].shrine end, "the shrine stands")
      shrine = map_state(zone).st.shrines["hoarfrost"].shrine
      activate(zone, player, shrine)
      s = map_state(zone)
      assert s.st.shrines["hoarfrost"].state == :skeech and s.upgrades["skeech"]["battle"] == 1 and s.points >= 80.0
      assert s.reported[:battle] == [1, 0]

      # (with the bar of the choice still open: without a button pressed, the shrine itself takes the other upgrade)
      step_until(zone, fn -> bar(zone, player) == 246 end, "the bar of the Battle shrine")
      activate(zone, player, shrine)
      assert map_state(zone).upgrades["skeech"]["battle"] == 2
      assert map_state(zone).reported[:battle] == [2, 0]
      # a champion stands at the shrine for 12 s with nobody near
      champ = map_state(zone).champions["warrior"].guid
      sp = creature(zone, shrine).entity.position
      :ok = Instance.update_creature(zone, champ, &put_in(&1.entity.position, sp))
      :ok = Instance.update_entity(zone, player, &%{&1 | position: {0.0, 0.0, 0.0}})
      step_until(zone, fn -> map_state(zone).st.shrines["hoarfrost"].state == :moodie end, "the Moodies took it", 25_000)
      assert map_state(zone).upgrades["moodie"]["battle"] == 1 and map_state(zone).upgrades["skeech"]["battle"] == 0
      step_until(zone, fn -> bar(zone, player) == nil end, "nothing is left to choose there")
    end

    # The client's bars: ActionBarShortcutSet 246 to 248, two buttons each, the first upgrade and the second.
    for {key, line, set} <- [
          {"hoarfrost", "battle", 246},
          {"glaciax", "magic", 247},
          {"corrupter", "hunt", 248}
        ] do
      test "the #{line} shrine's bar picks the line's upgrade, at no cost, and comes back with the next use" do
        {zone, player} = adventure_zone()
        begin_war(zone)
        shrine = take_shrine(zone, player, unquote(key))
        upgrade = fn -> map_state(zone).upgrades["skeech"][unquote(line)] end
        step_until(zone, fn -> bar(zone, player) == unquote(set) end, "the shrine's bar")
        assert upgrade.() == 1, "until a button is pressed"
        points = map_state(zone).promo

        assert press(zone, player, 1) == :cast
        step_until(zone, fn -> upgrade.() == 2 end, "the second upgrade")
        step_until(zone, fn -> bar(zone, player) == nil end, "the bar goes with the choice")

        activate(zone, player, shrine)
        step_until(zone, fn -> bar(zone, player) == unquote(set) end, "the bar again")
        assert upgrade.() == 2, "the use alone changes nothing"
        assert press(zone, player, 0) == :cast
        step_until(zone, fn -> upgrade.() == 1 end, "the first upgrade again")
        assert map_state(zone).reported[String.to_existing_atom(unquote(line))] == [1, 0]
        assert map_state(zone).promo == points
        assert script_errors(zone) == []
      end
    end

    test "the picked upgrade is the soldier a tier-2 one of the line becomes; the bars go at the end of the run" do
      {zone, player} = adventure_zone()
      begin_war(zone)
      for n <- 2..3, do: signal(zone, "capture_#{n}")
      take_shrine(zone, player, "hoarfrost")
      step_until(zone, fn -> bar(zone, player) == 246 end, "the bar")
      assert press(zone, player, 1) == :cast
      step_until(zone, fn -> map_state(zone).upgrades["skeech"]["battle"] == 2 end, "Berserkers")

      signal(zone, "muster")
      step_until(zone, fn -> units_of(zone, :skeech) > 0 end, "soldiers")
      promote(zone, player, "skeech_basic", 31_725)
      step_until(zone, fn -> units_with(zone, "skeech_warrior") == 1 end, "a Skeech Warrior")
      promote(zone, player, "skeech_warrior", 31_728)
      step_until(zone, fn -> units_with(zone, "skeech_berserker") == 1 end, "a Skeech Berserker")

      take_shrine(zone, player, "glaciax")
      step_until(zone, fn -> bar(zone, player) == 247 end, "the Magic shrine's bar")
      signal(zone, "win")
      step_until(zone, fn -> map_state(zone).complete end, "won")
      step_until(zone, fn -> bar(zone, player) == nil end, "no bar after the run")
    end
  end

  describe "promotions" do
    test "a hut promotes a basic soldier near the player to the line's tier 2 for 5 points; a tier 3 needs the line's shrine and 10 more" do
      {zone, player} = adventure_zone()
      begin_war(zone)
      signal(zone, "muster")
      step_until(zone, fn -> units_of(zone, :skeech) >= 2 end, "soldiers")
      {unit, _} = map_state(zone).units |> Enum.find(fn {_g, u} -> u.side == :skeech and u.kind == :unit and u.tier == 1 end)
      pos = creature(zone, unit).entity.position
      :ok = Instance.update_entity(zone, player, &%{&1 | position: pos})
      hut = map_state(zone).st.huts |> Enum.find_value(fn {g, line} -> if line == "battle", do: g end)
      before = map_state(zone).promo
      basic = units_with(zone, "skeech_basic")
      activate(zone, player, hut)
      step_until(zone, fn -> Enum.any?(map_state(zone).units, fn {_g, u} -> u.key == "skeech_warrior" end) end, "a Skeech Warrior", 3_000)
      assert map_state(zone).promo == before - 5
      assert units_with(zone, "skeech_basic") == basic - 1
      # without the shrine, no tier 3
      signal(zone, "capture_2")
      signal(zone, "capture_3")
      step_until(zone, fn -> map_state(zone).promo >= 10 end, "points")
      activate(zone, player, hut)
      refute Enum.any?(map_state(zone).units, fn {_g, u} -> u.tier == 3 and u.side == :skeech end)
    end
  end

  describe "strategy objectives" do
    test "ten captures bring the first one (event 175); doing it is an optional; a second at fifteen" do
      {zone, _player} = adventure_zone()
      begin_war(zone)
      for i <- 2..11, do: signal(zone, "capture_#{i}")
      step_until(zone, fn -> map_state(zone).strategy.running and public_events(zone)[175] end, "the first strategy objective")
      key = map_state(zone).strategy.current
      obj = adv()["sides"]["exile"]["strategy"][key]
      assert status_of(zone, 175, obj) == :active
      need = Enum.find(doc()["objectives"], &(&1["event_id"] == 175 and &1["objective_id"] == obj))["count"]
      if key != "survive", do: advance(zone, 175, obj, max(need, 1))
      if key == "survive", do: signal(zone, "win")
      step_until(zone, fn -> not map_state(zone).strategy.running and map_state(zone).optionals == 1 end, "an optional done", 6_000)
    end

    test "'Kill the targeted champion' marks one champion, 'Don't Die' fails when a player dies" do
      {zone, player} = adventure_zone()
      begin_war(zone)
      signal(zone, "strategy_targeted")
      step_until(zone, fn -> map_state(zone).strategy.target end, "a champion is marked")
      target = map_state(zone).strategy.target
      damage(zone, target, player, @sturdy)
      step_until(zone, fn -> map_state(zone).optionals == 1 end, "done")
      signal(zone, "strategy_survive")
      step_until(zone, fn -> map_state(zone).strategy.current == "survive" end, "survive")
      call(zone, :on_unit_death, [%{type: :player, guid: player, name: "x"}, nil])
      assert_action(zone, {:public_event, :fail, 175, 570}, 3_000)
    end

    test "'Don't Die' running when the Giant Moodie Totem falls is done, and counted once" do
      {zone, _player} = adventure_zone()
      begin_war(zone)
      signal(zone, "strategy_survive")
      step_until(zone, fn -> map_state(zone).strategy.current == "survive" end, "survive")
      signal(zone, "win")
      # the win's advance finishes event 175; the match is over once the main event is
      step_until(zone, fn -> map_state(zone).complete and public_events(zone)[175][:status] == :success end, "the win")
      s = map_state(zone)
      assert s.optionals == 1 and s.strategy.running == false
    end
  end

  describe "the level and the Chieftain" do
    test "the army's level changes the Chieftain's damage by the client's steps and is told to the HUD" do
      {zone, _player} = adventure_zone()
      begin_war(zone)
      chief = map_state(zone).st.chieftain
      assert_action(zone, {:set_damage_scale, ^chief, 1.0})
      signal(zone, "level_5")
      step_until(zone, fn -> map_state(zone).level == 5 end, "level 5")

      assert eventually(
               fn ->
                 Enum.any?(actions(zone), fn {_, a} ->
                   match?({:set_damage_scale, ^chief, scale} when abs(scale - 0.65) < 0.0001, a)
                 end)
               end,
               3_000
             )

      signal(zone, "level_10")
      step_until(zone, fn -> map_state(zone).level == 10 and map_state(zone).reported[:progress] == [100] end, "level 10")
    end
  end

  describe "Request Assistance" do
    test "a player asks (a pad at their feet, event 165, the optional objective 462); another answers and is put beside them" do
      {zone, player} = adventure_zone()
      begin_war(zone)
      other = join(zone, id: 7_702, position: {0.0, 0.0, 0.0})
      signal(zone, "spell", %{caster: player, spell: 31_967, targets: []})
      step_until(zone, fn -> map_state(zone).assist != nil and public_events(zone)[165] end, "the request")
      assert eventually(fn -> of_ids(zone, [26_482]) != [] end, 3_000), "the Portable Teleporter Pad"
      signal(zone, "spell", %{caster: other, spell: 31_962, targets: []})
      step_until(zone, fn -> map_state(zone).assist == nil end, "answered")
      assert_action(zone, {:push, ^other, _}, 3_000)
      # a second request within the cooldown is ignored
      signal(zone, "spell", %{caster: player, spell: 31_967, targets: []})
      Process.sleep(300)
      assert map_state(zone).assist == nil
    end
  end

  describe "veteran" do
    test "the veteran rows: the Energy Node, the Moodie minions and the champions are the level 50 ones" do
      {zone, _player} = adventure_zone(difficulty: 1)
      begin_war(zone)
      step_until(zone, fn -> Enum.all?(Map.values(map_state(zone).nodes), & &1.guid) end, "the points are in the zone")
      assert length(of_ids(zone, [52_464])) == 6
      assert of_ids(zone, [52_470]) != []
      champs = for {_k, c} <- map_state(zone).champions, do: c.cid
      assert Enum.any?(champs, &(&1 in [52_436, 52_429, 52_432, 52_438, 52_431]))
      assert script_errors(zone) == []
    end
  end

  # -- the gear of a veteran group ------------------------------------------------------------------------------------------------

  # (a player of the tests has no class, and so no gear)
  defp pid(zone), do: GenServer.whereis(Instance.via_tuple(elem(zone, 0), elem(zone, 1)))
  defp as_warrior(zone, player), do: :sys.replace_state(pid(zone), &put_in(&1.player_info[player].character[:class], 1))
  defp gear(zone), do: for(%{drop: %{source: :stage} = drop} <- Instance.loot_list(pid(zone)).drops, do: drop.item_id)

  # (the gear goes by the world)
  defp real_world(difficulty), do: adventure_zone(difficulty: difficulty, world_id: 1393, instance_id: 900_000 + System.unique_integer([:positive]))

  defp take_to(zone, i, side \\ :skeech) do
    signal(zone, "#{if side == :skeech, do: "capture", else: "moodie"}_#{i}")
    step_until(zone, fn -> map_state(zone).nodes[i].owner == side end, "#{side} hold #{i}")
  end

  describe "the gear" do
    test "a veteran group gets two or three of the adventure's items when it first holds 3, 7 and 11 control points, and none for taking them again or for the victory" do
      {zone, player} = real_world(1)
      as_warrior(zone, player)
      begin_war(zone)
      own = for i <- BezgelorData.AdventureLoot.items_for(1393, 1), do: i.id

      # (the group holds the first from the start, so point n makes n held)
      for n <- 2..13 do
        before = length(gear(zone))
        take_to(zone, n)
        assert (length(gear(zone)) - before) in if(n in [3, 7, 11], do: [2, 3], else: [0]), "#{n} control points"
      end

      total = gear(zone)
      assert Enum.all?(total, &(&1 in own))

      # down to ten, and eleven again
      for n <- 11..13, do: take_to(zone, n, :moodie)
      take_to(zone, 11)
      assert length(gear(zone)) == length(total)

      signal(zone, "win")
      step_until(zone, fn -> map_state(zone).phase == :won end, "won")
      step_until(zone, fn -> map_state(zone).complete end, "finished")
      assert length(gear(zone)) == length(total)
      assert script_errors(zone) == []
    end

    test "on normal difficulty the control points give nothing" do
      {zone, player} = real_world(0)
      as_warrior(zone, player)
      begin_war(zone)
      for n <- 2..13, do: take_to(zone, n)
      assert gear(zone) == []
      assert script_errors(zone) == []
    end
  end

  # -- the end ----------------------------------------------------------------------------------------------------------------------------

  describe "the end" do
    test "the Giant Moodie Totem falls: the bars, the medals by the rules, the event is a success and the match is over" do
      Bezgelor.Events.TestHelpers.subscribe([:instance_completed])
      {zone, player} = adventure_zone()
      begin_war(zone)
      signal(zone, "kills_6")
      for i <- 2..13, do: signal(zone, "capture_#{i}")
      signal(zone, "strategy_survive")
      signal(zone, "win")
      step_until(zone, fn -> map_state(zone).phase == :won end, "won")
      assert_action(zone, {:public_event, :complete, 158, :success}, 3_000)
      assert_receive {:event, :instance_completed, %{outcome: "success", medal: medal}}, 5_000
      assert medal >= 1
      _ = player
      assert script_errors(zone) == []
    end

    test "gold: the Giant Moodie Totem, struck down for real, with six kills, all thirteen points and two optionals earns the third medal; the bars followed its health" do
      Bezgelor.Events.TestHelpers.subscribe([:instance_completed])
      {zone, player} = adventure_zone()
      begin_war(zone)
      giant = map_state(zone).st.giant_moodie
      damage(zone, giant, player, 100_000)
      tick(zone)
      step_until(zone, fn -> count_of(zone, 158, 1659) in 60..70 and count_of(zone, 158, 408) in 30..40 end, "the bars follow the Totem's health")
      signal(zone, "kills_5")
      for i <- 2..13, do: signal(zone, "capture_#{i}")
      signal(zone, "strategy_targeted")
      step_until(zone, fn -> map_state(zone).strategy.target end, "a champion is marked")
      damage(zone, map_state(zone).strategy.target, player, @sturdy)
      step_until(zone, fn -> map_state(zone).optionals == 1 and map_state(zone).kills >= 6 end, "the first optional")
      signal(zone, "strategy_moodies20")
      step_until(zone, fn -> map_state(zone).strategy.current == "moodies20" end, "the second")
      advance(zone, 175, 568, 20)
      step_until(zone, fn -> map_state(zone).optionals == 2 end, "the second optional")
      damage(zone, giant, player, @sturdy)
      step_until(zone, fn -> map_state(zone).phase == :won end, "won")
      assert_receive {:event, :instance_completed, %{outcome: "success", medal: 3, challenges: 2}}, 5_000
    end

    test "bronze only: no optional, no kills: the silver and gold carriers fail" do
      Bezgelor.Events.TestHelpers.subscribe([:instance_completed])
      {zone, _player} = adventure_zone()
      begin_war(zone)
      signal(zone, "win")
      assert_receive {:event, :instance_completed, %{outcome: "success", medal: 1}}, 5_000
    end

    test "the Giant Skeech Totem falls: the adventure is lost and every carrier fails" do
      {zone, _player} = adventure_zone()
      begin_war(zone)
      signal(zone, "lose")
      step_until(zone, fn -> map_state(zone).phase == :lost end, "lost")
      assert_action(zone, {:public_event, :complete, 158, :failure}, 3_000)
    end
  end
end
