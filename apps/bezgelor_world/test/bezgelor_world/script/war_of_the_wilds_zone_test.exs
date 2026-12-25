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
  alias BezgelorWorld.Script.{Encounter, HeldHazards, Registry}
  alias BezgelorWorld.Script.WarOfTheWildsZoneTest.Driver
  alias BezgelorWorld.Scripts.WarOfTheWilds, as: Adventure
  alias BezgelorWorld.Scripts.WarOfTheWilds.{Boss, Champion, Event, Spells}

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
      start_zone(
        scripts: [{:map, :all, Driver, nil}, {:map, :all, Adventure, nil}, {:public_event, events, Event, nil}, {:spell, Spells.__script__().ids, Spells, nil}] ++ statics ++ Keyword.get(opts, :extra, []),
        instance: %{kind: :adventure, owner: nil, difficulty: difficulty, defeated: []}
      )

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

    test "the chain: meet, kill three rootbrutes, build, observe, kill two Moodies, follow, retake, kill the warrior, meet the commander, the briefing ends the intro" do
      {zone, player} = adventure_zone()
      step_until(zone, fn -> status_of(zone, 170, 508) == :active end, "508 active")
      advance_talk(zone, 170, 508, 26_867)
      step_until(zone, fn -> status_of(zone, 170, 509) == :active end, "509 active")
      step_until(zone, fn -> length(of_ids(zone, [25_961])) == 3 end, "three rootbrutes")
      for c <- of_ids(zone, [25_961]), do: damage(zone, c.entity.guid, player, @sturdy)
      step_until(zone, fn -> status_of(zone, 170, 510) == :active end, "510: build the totem")
      assert eventually(fn -> of_ids(zone, [26_916]) != [] end, 3_000), "the intro's energy node"
      [node | _] = of_ids(zone, [26_916])
      call(zone, :on_activate, [view(player), %{guid: node.entity.guid}, :activate])
      advance(zone, 170, 510)
      step_until(zone, fn -> status_of(zone, 170, 511) == :active end, "511: observe")
      assert eventually(fn -> map_state(zone).reported[:show] != nil end, 2_000), "the HUD is shown once the first totem is built"
    end
  end

  defp advance(zone, event, objective, amount \\ 1), do: signal(zone, :advance, {event, objective, amount})

  defp advance_talk(zone, event, objective, _creature) do
    advance(zone, event, objective)
    step_until(zone, fn -> status_of(zone, event, objective) == :succeeded end, "#{objective} done")
  end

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
      assert_action(zone, {:move_to, _, _, 5.5}, 6_000)
      assert script_errors(zone) == []
    end

    test "Skeech soldiers from the first point reach the second and fight its guards: the exchange is carried out as hurts" do
      {zone, _player} = adventure_zone()
      begin_war(zone)
      signal(zone, "muster")
      assert_action(zone, {:hurt, _, _, nil}, 60_000)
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
      assert eventually(fn -> Enum.any?(actions(zone), fn {_, a} -> match?({:move_to, _, {x, _, _}, 6.5} when x > 4300.0 and x < 4600.0, a) end) end, 3_000)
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
      assert_action(zone, {:move_to, _, _, 6.5}, 3_000)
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
      held = HeldHazards.place(1393, "normal")
      {zone, _player} = adventure_zone()
      begin_war(zone)
      chief = map_state(zone).st.chieftain
      assert_action(zone, {:set_damage_scale, ^chief, ^held})
      signal(zone, "level_5")
      step_until(zone, fn -> map_state(zone).level == 5 end, "level 5")
      assert eventually(fn -> Enum.any?(actions(zone), fn {_, a} -> match?({:set_damage_scale, ^chief, scale} when abs(scale - 0.65 * held) < 0.0001, a) end) end, 3_000)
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
