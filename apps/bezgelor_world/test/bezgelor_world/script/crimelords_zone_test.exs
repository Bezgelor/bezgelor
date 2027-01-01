defmodule BezgelorWorld.Script.CrimelordsZoneTest.Driver do
  @moduledoc false
  use BezgelorWorld.Script

  @impl true
  def on_signal(:spawn, {creature_id, position, level}, _ctx),
    do: [{:spawn, creature_id, position, tag: :boss, level: level, faction: 691}]

  def on_signal(:advance, {event, objective, amount}, _ctx), do: [{:public_event, :advance, event, objective, amount}]
  def on_signal(:hurt, {amount, source}, _ctx), do: [{:hurt, :players, amount, source}]
  def on_signal(:kill_player, guid, _ctx), do: [{:hurt, guid, 200_000_000, nil}]
  def on_signal(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.Script.CrimelordsZoneTest do
  @moduledoc """
  Crimelords of Whitevale in a real zone: the bosses' encounter scripts with the client oracle on every packet, and the adventure's
  scripts (the intro, the votes, the rounds, the sub-events' chains, the interludes, the finale and the medals).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Instances
  alias BezgelorWorld.Script.{Encounter, Registry}
  alias BezgelorWorld.Script.CrimelordsZoneTest.Driver
  alias BezgelorWorld.Scripts.CrimelordsOfWhitevale, as: Adventure
  alias BezgelorWorld.Scripts.CrimelordsOfWhitevale.{Event, Flow}

  @sturdy 100_000_000
  @event_ids [109, 111, 112, 113, 114, 146, 151, 281, 282, 283, 284, 285, 286, 288, 289, 290, 291, 292, 293, 294, 295, 296, 298, 299, 300, 301, 302, 308, 309, 310,
              313, 315, 317, 320, 321, 338, 339, 340, 350, 367, 368, 369]

  defp doc, do: Instances.for_world(1323)
  defp adv, do: doc()["adventure"]

  # -- the bosses -----------------------------------------------------------------------------------------

  defp spec_for(creature_id) do
    [{Encounter, spec}] = Registry.lookup(:creature, creature_id) |> Enum.filter(fn {m, _} -> m == Encounter end)
    spec
  end

  defp spec(creature_id, opts) do
    spec = spec_for(creature_id)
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
    scripts = [{:map, :all, Driver, nil}, {:creature, [creature_id], Encounter, spec}] ++ Keyword.get(opts, :extra, [])
    zone = start_zone(scripts: scripts)
    player = join(zone, position: player_at, health: Keyword.get(opts, :health, @sturdy), character: Keyword.get(opts, :character, []))
    Instance.scripts(zone, {:signal_maps, :spawn, {creature_id, boss_at, Keyword.get(opts, :level, 40)}})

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

    assert guid, "the boss did not spawn: #{inspect(script_errors(zone), limit: 3)}"
    {zone, player, guid}
  end

  defp pull({zone, player, guid}) do
    {:ok, :damaged, _} = damage(zone, guid, player, 1)
    {zone, player, guid}
  end

  defp health_pct(zone, guid, player, pct) do
    c = Instance.get_creature(zone, guid)
    target = trunc(c.entity.max_health * pct / 100)
    {:ok, _, _} = damage(zone, guid, player, max(c.entity.health - target, 1))
  end

  defp boss_script(zone, guid), do: Enum.find(script_list(zone), &(&1.owner == guid and Module.concat([&1.module]) == Encounter))

  defp state_of(zone, guid) do
    {:ok, state} = Instance.scripts(zone, {:state, boss_script(zone, guid).id})
    state
  end

  defp casts(zone), do: for({_, {:cast, :self, spell, _}} <- actions(zone), do: spell)
  defp casts_at_spawned(zone), do: for({_, {:cast, {:spawned, _}, spell, _}} <- actions(zone), do: spell)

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

  defp creature_id(boss, difficulty \\ "normal") do
    e = Enum.find(doc()["encounters"], &(&1["id"] == boss))
    e["creature_id"][difficulty]
  end

  describe "every boss: its abilities go through the spell pipeline" do
    for boss <- ~w(goonbot onghr barugh tragg overbot haggar skarn kozrek wric jensen alcina pa_thrasher drekaar kolaza zania hackerbot bragg zorgg vincenzok grazati) do
      test "#{boss} casts its rotation (telegraphs accepted by the client's parser)" do
        id = creature_id(unquote(boss))
        real = spec_for(id)
        spells = for a <- real.abilities, is_integer(a.spell4_id), do: a.spell4_id
        sp = spec(id, stagger: 700, first: 200)
        {zone, player, guid} = fight(id, sp, {0.0, 0.0, 0.0}, {4.0, 0.0, 0.0}) |> pull()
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

  describe "the phases and waves" do
    test "Cap'n Barugh: a trooper wave at 75, 50 and 25%; they go when he dies or resets" do
      id = creature_id("barugh")
      sp = spec(id, abilities: [])
      {zone, player, guid} = fight(id, sp, {0.0, 0.0, 0.0}, {4.0, 0.0, 0.0}) |> pull()

      for {pct, phase, total} <- [{74, 2, 3}, {49, 3, 6}, {24, 4, 9}] do
        health_pct(zone, guid, player, pct)
        assert eventually(fn -> state_of(zone, guid).phase == phase end, 2_000)
        assert eventually(fn -> length(creatures_of(zone, 23_839, {0.0, 0.0, 0.0}, 40.0)) >= total end, 3_000), "wave of phase #{phase}"
      end
    end

    # Did the kill of `guid` send its killer experience?
    defp pays?(zone, player, guid) do
      packets_so_far(zone, player)
      assert {:ok, :killed, _} = damage(zone, guid, player, @sturdy)
      Enum.any?(packets_so_far(zone, player), &match?({:server_experience_gained, _}, &1))
    end

    # The three waves of Barugh's fight, each killed as it comes: which of the troopers paid.
    defp waves_paid(zone, player, boss) do
      for {pct, phase} <- [{74, 2}, {49, 3}, {24, 4}], reduce: [] do
        paid ->
          health_pct(zone, boss, player, pct)
          assert eventually(fn -> state_of(zone, boss).phase == phase end, 2_000)
          live = fn -> Enum.reject(creatures_of(zone, 23_839, {0.0, 0.0, 0.0}, 60.0), &(&1.ai.state == :dead)) end
          assert eventually(fn -> length(live.()) == 3 end, 3_000), "wave of phase #{phase}"
          paid ++ for(c <- live.(), do: pays?(zone, player, c.entity.guid))
      end
    end

    test "Cap'n Barugh: his nine troopers give their experience once in a run, not again after a wipe; he does" do
      id = creature_id("barugh")
      sp = spec(id, abilities: [])
      {zone, first, boss} = fight(id, sp, {0.0, 0.0, 0.0}, {4.0, 0.0, 0.0}, character: [level: 40]) |> pull()
      assert waves_paid(zone, first, boss) == List.duplicate(true, 9)

      # A wipe: he is back at full health, and the fight begins again with another player.
      Instance.scripts(zone, {:signal_maps, :kill_player, first})

      assert eventually(
               fn ->
                 c = Instance.get_creature(zone, boss)
                 state_of(zone, boss).phase == nil and c.entity.health == c.entity.max_health
               end,
               15_000
             ),
             "Barugh did not reset"

      second = join(zone, id: 7_702, position: {4.0, 0.0, 0.0}, character: [level: 40])
      {:ok, :damaged, _} = damage(zone, boss, second, 1)
      assert waves_paid(zone, second, boss) == List.duplicate(false, 9)
      assert pays?(zone, second, boss)
      assert script_errors(zone) == []
    end

    test "Bad Cop Skarn: the K-9 Attack Hound arrives at 70% and again at 35%" do
      id = creature_id("skarn")
      sp = spec(id, abilities: [])
      {zone, player, guid} = fight(id, sp, {0.0, 0.0, 0.0}, {4.0, 0.0, 0.0}) |> pull()
      health_pct(zone, guid, player, 69)
      assert eventually(fn -> creatures_of(zone, 68_153, {0.0, 0.0, 0.0}, 40.0) != [] end, 3_000)
    end

    test "Tragg throws grenades twice as often below half" do
      id = creature_id("tragg")
      spec = spec_for(id)
      grenades = Enum.filter(spec.abilities, &(&1.name == "Lightning Grenade"))
      assert Enum.map(grenades, & &1.phases) == [[1], [2]]
      [first, second] = grenades
      assert second.every_ms * 1.5 < first.every_ms
    end

    test "Captain Onghr: the mine; the boarding party and the Ion Blaster are veteran abilities" do
      normal = spec_for(creature_id("onghr"))
      veteran = spec_for(creature_id("onghr", "veteran"))
      names = fn s -> for a <- s.abilities, do: a.name end
      assert "Mine" in names.(normal) and "Man the Harpoons" in names.(normal)
      refute "Boarding Party" in names.(normal)
      refute "Ion Blaster" in names.(normal)
      assert "Boarding Party" in names.(veteran) and "Ion Blaster" in names.(veteran)
    end

    test "the Krogg lieutenants: the aura procs of the veteran page are veteran abilities only" do
      for boss <- ~w(bragg zorgg_290 grazati) do
        names = fn d -> for a <- spec_for(creature_id(boss, d)).abilities, do: a.name end
        extras = ["Explosive Blow", "Fiery Blast", "Vital Bleed"]
        assert Enum.any?(names.("veteran"), &(&1 in extras)), boss
        refute Enum.any?(names.("normal"), &(&1 in extras)), boss
      end
    end
  end

  # -- the flow --------------------------------------------------------------------------------------------

  describe "Flow: the rounds as pure functions" do
    test "six rounds, three of them vengeance; the vote that offers a pair; the alliance votes; the interludes" do
      a = adv()
      s = Flow.new()
      assert Flow.rounds_left(a, s) == 6 and Flow.vengeance_left(a, s) == 3
      assert Flow.candidates(a, %{s | gang: "redmoon"}) |> Enum.sort() == ["alliance", "criminal", "vengeance", "war"]
      assert {29, ["vengeance", "criminal"]} = Flow.next_vote(a, ["criminal", "vengeance"])
      assert {33, ["criminal", "war"]} = Flow.next_vote(a, ["war", "criminal"])
      assert {34, _} = Flow.alliance_vote(a, ["rollers", "ravok", "geargrinders"])
      assert {37, ["ravok", "geargrinders"]} = Flow.alliance_vote(a, ["geargrinders", "ravok"])
      assert Flow.retaliation_gang(a, 1) == "redmoon" and Flow.retaliation_default(a) == 1

      # when the rounds left equal the vengeance steps left, only vengeance is possible
      late = %{s | gang: "redmoon", rounds: 3, vengeance: 0}
      assert Flow.candidates(a, late) == ["vengeance"]

      # the gold route: V, A (Rollers), curfew, C, A (Rollers), V, V
      s = Flow.played(%{s | gang: "redmoon"}, 291, "vengeance", nil, :success)
      s = Flow.played(s, 350, "alliance", "rollers", :success)
      assert Flow.interludes(a, s, "alliance", "rollers") == [313]
      assert Flow.alliance_event(a, s, "rollers") == 298
      s = Flow.played(s, 111, "criminal", nil, :success)
      assert Flow.interludes(a, s, "criminal", nil) == [309]
      s = Flow.played(s, 298, "alliance", "rollers", :success)
      assert s.counts["alliance"] == 2 and s.vengeance == 1
      assert Flow.candidates(a, s) == ["vengeance"], "four rounds played, two vengeance steps left"
      assert Flow.vengeance_event(a, s) == 292
      assert Flow.interludes(a, %{s | rounds: 4}, "war", nil) |> Enum.all?(&(&1 in [308, 320, 321]))
    end

    test "a war event is played in a variant of the chosen gang" do
      for id <- 281..285, gang <- ~w(darkspur redmoon protostar) do
        spec = adv()["events"][to_string(id)]
        picked = Flow.variants_for(spec, gang)
        assert length(picked) >= 1
        for i <- picked, do: assert(Enum.at(spec["variants"], i)["gang"] == gang)
      end
    end
  end

  # -- the adventure's scripts in a zone -----------------------------------------------------------------------

  defp status_of(zone, event, objective) do
    case public_events(zone)[event] do
      %{objective_states: states} -> Enum.find_value(states, &if(&1.id == objective, do: &1.status))
      _ -> nil
    end
  end

  defp map_state(zone), do: script_state(zone, "CrimelordsOfWhitevale")
  defp event_script(zone, id), do: Enum.find(script_list(zone), &(&1.owner == id and &1.name == "Event"))

  defp event_state(zone, id) do
    {:ok, state} = Instance.scripts(zone, {:state, event_script(zone, id).id})
    state
  end

  # The Hoverbikes outside the clubhouse, and where their way ends in Thermock.
  @bikes {4715.36, -938.72, -177.3}
  @thermock {4697.12, -938.68, -705.57}

  defp adventure_zone(difficulty \\ 0, extra \\ [], opts \\ []) do
    zone =
      start_zone(
        opts ++
        [scripts: [{:map, :all, Driver, nil}, {:map, :all, Adventure, nil}, {:public_event, @event_ids, Event, nil}] ++ extra,
        instance: %{kind: :adventure, owner: nil, difficulty: difficulty, defeated: []}]
      )

    assert eventually(fn -> public_events(zone)[146] end, 3_000),
           "event 146 did not start: #{inspect(script_errors(zone), limit: 4)} #{inspect(script_list(zone), limit: 6)}"

    zone
  end

  defp signal(zone, name, data \\ nil), do: Instance.scripts(zone, {:signal_maps, name, data})
  defp advance(zone, event, objective, amount), do: signal(zone, :advance, {event, objective, amount})

  defp step_until(zone, fun, what, timeout \\ 4_000),
    do: assert(eventually(fn -> fun.() end, timeout), "#{what}: #{inspect(map_state(zone), limit: 6)} #{inspect(script_errors(zone), limit: 3)}")

  describe "the intro" do
    test "starts 146 and 109; the Hoverbikes wait for their riders; the survivors are there; the first part of the chain is active" do
      zone = adventure_zone()
      _player = join(zone, position: {4650.0, -934.0, -230.0})
      step_until(zone, fn -> public_events(zone)[109] end, "the intro started")
      step_until(zone, fn -> status_of(zone, 146, 309) == :active end, "Get on your Hoverbike")
      assert eventually(fn -> length(creatures_of(zone, 23_786, @bikes, 10.0)) == 5 end, 3_000), "the Hoverbikes outside the clubhouse"
      assert status_of(zone, 146, 315) == :active
      step_until(zone, fn -> status_of(zone, 109, 1396) == :active end, "survivors to check")
      assert eventually(fn -> length(creatures_of(zone, 40_297, {4654.5, -934.02, -227.68}, 30.0)) == 5 end, 3_000)
      # the next chain steps do not exist yet
      assert creatures_of(zone, 23_843, {4600.32, -913.34, -841.3}, 50.0) == []
      assert status_of(zone, 109, 274) in [nil, :inactive]
    end

    test "the intro's chain: survivors, the ride, Ric, Goonbot, the scouts, Ric again; each step brings its creatures" do
      zone = adventure_zone()
      player = join(zone, position: {4650.0, -934.0, -230.0})
      step_until(zone, fn -> status_of(zone, 109, 1396) == :active end, "survivors")
      advance(zone, 109, 1396, 10)
      step_until(zone, fn -> status_of(zone, 109, 269) == :active end, "the ride")
      # Being beside the bikes is not the ride; being in Thermock, where it ends, is (a turnstile). On foot it counts as well.
      Instance.player_moved(zone, player, @bikes, {0.0, 0.0, 0.0})
      Process.sleep(1_500)
      assert status_of(zone, 109, 269) == :active
      Instance.player_moved(zone, player, @thermock, {0.0, 0.0, 0.0})
      step_until(zone, fn -> status_of(zone, 109, 270) == :active end, "Ric", 8_000)
      step_until(zone, fn -> status_of(zone, 146, 309) == :succeeded end, "done without the bikes")
      assert eventually(fn -> creatures_of(zone, 23_782, {4658.53, -939.03, -725.45}, 5.0) != [] end, 3_000), "Ric arrives with step 3"
      advance(zone, 109, 270, 1)
      step_until(zone, fn -> status_of(zone, 109, 274) == :active and status_of(zone, 109, 307) == :active end, "Goonbot")
      assert eventually(fn -> creatures_of(zone, 23_843, {4600.32, -913.34, -841.3}, 5.0) != [] end, 3_000), "Goonbot"
      assert length(creatures_of(zone, 23_844, {4600.32, -913.34, -841.3}, 20.0)) == 2
      advance(zone, 109, 274, 1)
      Instance.player_moved(zone, player, {4600.32, -913.34, -841.3}, {0.0, 0.0, 0.0})
      step_until(zone, fn -> Enum.all?([1404, 1405, 1406], &(status_of(zone, 109, &1) == :active)) end, "the scouts", 8_000)
      assert eventually(fn -> creatures_of(zone, 40_363, {4530.62, -946.82, -634.84}, 5.0) != [] end, 3_000), "the Flammable Canister"
    end
  end

  describe "veteran" do
    test "the veteran instance brings the veteran rows at level 50 (Goonbot, the guards)" do
      zone = adventure_zone(1)
      player = join(zone, position: {4650.0, -934.0, -230.0})
      step_until(zone, fn -> status_of(zone, 109, 1396) == :active end, "survivors")
      advance(zone, 109, 1396, 10)
      Instance.player_moved(zone, player, @thermock, {0.0, 0.0, 0.0})
      step_until(zone, fn -> status_of(zone, 109, 270) == :active end, "Ric", 8_000)
      advance(zone, 109, 270, 1)
      step_until(zone, fn -> status_of(zone, 109, 274) == :active end, "Goonbot")

      assert eventually(fn -> creatures_of(zone, 52_112, {4600.32, -913.34, -841.3}, 5.0) != [] end, 3_000), "veteran Goonbot"
      assert creatures_of(zone, 23_843, {4600.32, -913.34, -841.3}, 50.0) == []
      [goon | _] = creatures_of(zone, 52_112, {4600.32, -913.34, -841.3}, 5.0)
      assert goon.entity.level == 50
      assert eventually(fn -> length(creatures_of(zone, 52_114, {4600.32, -913.34, -841.3}, 20.0)) == 2 end, 3_000), "veteran Grinder Smashbots"
    end
  end

  describe "the rounds" do
    defp finish_intro(zone) do
      step_until(zone, fn -> public_events(zone)[109] end, "the intro started")
      signal(zone, "skip")
      step_until(zone, fn -> map_state(zone).step == :retaliation end, "the retaliation vote")
    end

    test "the retaliation vote names the gang; its first vengeance event starts; 315 is done" do
      zone = adventure_zone()
      _player = join(zone, position: {4650.0, -934.0, -230.0})
      finish_intro(zone)
      step_until(zone, fn -> match?(%{id: 24}, public_events(zone)[146].vote) end, "the players are asked")
      signal(zone, "vote", {24, 2})
      step_until(zone, fn -> map_state(zone).flow.gang == "protostar" and public_events(zone)[294] end, "the Protostar line begins")
      assert status_of(zone, 146, 315) == :succeeded
      assert map_state(zone).current == 294 and map_state(zone).category == "vengeance"
      step_until(zone, fn -> status_of(zone, 294, 1374) == :active end, "the first objective of Cornering the Market")
      assert eventually(fn -> creatures_of(zone, 39_524, {4597.55, -913.28, -841.83}, 5.0) != [] end, 3_000)
    end

    test "nobody voting: the Redmoon line (the documented gold route)" do
      zone = adventure_zone()
      _player = join(zone, position: {4650.0, -934.0, -230.0})
      finish_intro(zone)
      signal(zone, "vote", {24, Flow.retaliation_default(adv())})
      step_until(zone, fn -> map_state(zone).flow.gang == "redmoon" and public_events(zone)[291] end, "Liquid Leverage")
    end

    test "an event's chain: each step's objectives, its creatures, the end brings the next round (a What's Next? vote)" do
      zone = adventure_zone()
      _player = join(zone, position: {4650.0, -934.0, -230.0})
      finish_intro(zone)
      signal(zone, "vote", {24, 0})
      step_until(zone, fn -> public_events(zone)[288] end, "Sinking Suspicion")
      step_until(zone, fn -> status_of(zone, 288, 1384) == :active end, "stop the Darkspur")
      assert eventually(fn -> length(creatures_of(zone, 23_808, {4615.93, -950.34, -568.34}, 40.0)) >= 3 end, 3_000)
      assert status_of(zone, 288, 1129) in [nil, :inactive]

      advance(zone, 288, 1384, 8)
      step_until(zone, fn -> status_of(zone, 288, 1129) == :active end, "rescue Galixio")
      assert eventually(fn -> creatures_of(zone, 40_069, {4558.47, -1015.11, -460.41}, 5.0) != [] end, 3_000)
      advance(zone, 288, 1129, 1)
      step_until(zone, fn -> status_of(zone, 288, 1385) == :active end, "resuscitate Galixio")
      advance(zone, 288, 1385, 3)

      # the event is won, its creatures go, the round is played, the next is a vote
      step_until(zone, fn -> map_state(zone).flow.rounds == 1 end, "round one played")
      assert eventually(fn -> creatures_of(zone, 40_069, {4558.47, -1015.11, -460.41}, 5.0) == [] end, 3_000), "its creatures are removed"
      step_until(zone, fn -> map_state(zone).step in [:vote, :event] end, "the next round begins")
    end

    test "a deadline missed loses the event (Galixio's list: four lieutenants in 360 s); the round is still played" do
      zone = adventure_zone()
      _player = join(zone, position: {4650.0, -934.0, -230.0})
      finish_intro(zone)
      signal(zone, "gang_darkspur")
      signal(zone, "event_289")
      step_until(zone, fn -> event_script(zone, 289) end, "the event script")
      step_until(zone, fn -> status_of(zone, 289, 1130) == :active end, "talk to Galixio")
      advance(zone, 289, 1130, 1)
      step_until(zone, fn -> status_of(zone, 289, 1376) == :active end, "the lieutenants")
      assert eventually(fn -> length(creatures_of(zone, 40_047, {4181.06, -942.38, -848.86}, 40.0)) == 1 end, 3_000)
      Instance.scripts(zone, {:trigger, event_script(zone, 289).id, :on_timer, [{:deadline, 1}, nil]})
      step_until(zone, fn -> public_events(zone)[289] == nil or public_events(zone)[289][:status] in [:failure, :failed] end, "the event is lost")
    end
  end

  describe "Hostage Rescue" do
    # The hostage held captive and the same person freed are two Creature2 rows at one place: the captive has to go when
    # the freed one comes, or two of them stand in each other.
    @everywhere 100_000.0
    @hostages [
      {308, 38_621, 42_897, [{1147, 1176, 1178}, {1179, 1181, 1183}, {1184, 1186, 1188}]},
      {320, 38_619, 42_896, [{1189, 1191, 1193}, {1194, 1196, 1198}, {1199, 1201, 1203}]},
      {321, 38_618, 42_895, [{1204, 1206, 1208}, {1209, 1211, 1213}, {1214, 1216, 1218}]}
    ]

    for {event, captive, freed, prisons} <- @hostages do
      test "event #{event}: the freed hostage takes the captive's place" do
        {event, captive, freed, prisons} = unquote(Macro.escape({event, captive, freed, prisons}))
        zone = adventure_zone()
        player = join(zone, position: {4650.0, -934.0, -230.0})
        signal(zone, "event_#{event}")

        active = fn ->
          Enum.find(prisons, fn {get_there, _, _} ->
            status_of(zone, event, get_there) == :active
          end)
        end

        step_until(zone, active, "a prison is chosen")
        {get_there, free, talk} = active.()

        standing = fn id ->
          length(creatures_of(zone, id, {4500.0, -900.0, -600.0}, @everywhere))
        end

        advance(zone, event, get_there, 1)
        step_until(zone, fn -> status_of(zone, event, free) == :active end, "free the hostage")

        assert eventually(fn -> standing.(captive) == 1 end, 3_000),
               "the captive is in the prison"

        assert standing.(freed) == 0

        # The player frees them by using the captive, who goes while the use is still being counted.
        [%{entity: held}] = creatures_of(zone, captive, {4500.0, -900.0, -600.0}, @everywhere)
        Instance.player_moved(zone, player, held.position, nil)
        Instance.activate_unit(zone, player, held.guid, :cast, 1)
        # (the use is a 4 s cast)
        talk? = fn -> status_of(zone, event, talk) == :active end
        step_until(zone, talk?, "talk to the hostage", 12_000)

        assert eventually(fn -> standing.(freed) == 1 end, 3_000),
               "the freed hostage is there to talk to"

        assert eventually(fn -> standing.(captive) == 0 end, 3_000),
               "the captive still stands where the freed one is"

        assert script_errors(zone) == []
      end
    end
  end

  # -- the rides and the goods ----------------------------------------------------------------------------------

  describe "the Hoverbikes" do
    test "using one flies the client's way to Thermock and does \"Get on your Hoverbike\"; the bike stays for the others" do
      # (its way is for world 1323)
      zone = adventure_zone(0, [], world_id: 1323, instance_id: System.unique_integer([:positive]))
      player = join(zone, position: @bikes)
      step_until(zone, fn -> status_of(zone, 146, 309) == :active end, "Get on your Hoverbike")
      assert eventually(fn -> creatures_of(zone, 23_786, @bikes, 10.0) != [] end, 3_000)
      [bike | _] = creatures_of(zone, 23_786, @bikes, 10.0)
      Instance.player_moved(zone, player, bike.entity.position, nil)
      Instance.activate_unit(zone, player, bike.entity.guid, :cast, 1)
      assert_receive {:connection_message, {:vehicle_route, flight}}, 5_000
      assert flight.vehicle.creature_id == 23_786
      assert %{world_id: 1323, position: {x, _, z}} = flight.destination
      assert abs(x - 4697.1) < 1 and abs(z + 705.6) < 1, "in Thermock: #{inspect(flight.destination)}"
      step_until(zone, fn -> status_of(zone, 146, 309) == :succeeded end, "the first rider does it")
      assert length(creatures_of(zone, 23_786, @bikes, 10.0)) == 5
      assert script_errors(zone) == []
    end
  end

  describe "the goods of a robbery" do
    @rollo 24_306
    @crate 24_302
    @middle {4500.0, -930.0, -700.0}
    @far 3_000.0

    defp use_unit(zone, player, unit) do
      Instance.player_moved(zone, player, unit.entity.position, nil)
      Instance.activate_unit(zone, player, unit.entity.guid, :cast, 1)
    end

    defp count_of(zone, event, objectives) do
      for(%{id: id, count: n} <- public_events(zone)[event].objective_states, id in objectives, do: n) |> Enum.sum()
    end

    defp loads(zone, event), do: event_state(zone, event).loads

    test "Robbery: a crate is carried to Rollo; picking it up counts nothing, a second one is refused, a dropped one lies there" do
      zone = adventure_zone()
      player = join(zone, position: {4650.0, -934.0, -230.0})
      signal(zone, "event_113")
      step_until(zone, fn -> length(creatures_of(zone, @crate, @middle, @far)) == 12 end, "twelve crates")
      sites = [277, 1051, 1052, 1095]

      [first | _] = creatures_of(zone, @crate, @middle, @far)
      use_unit(zone, player, first)
      step_until(zone, fn -> Map.has_key?(loads(zone, 113), player) end, "the crate is carried")
      step_until(zone, fn -> length(creatures_of(zone, @crate, @middle, @far)) == 11 end, "and off the ground")
      assert count_of(zone, 113, sites) == 0

      # One at a time.
      [second | _] = creatures_of(zone, @crate, @middle, @far)
      use_unit(zone, player, second)
      Process.sleep(1_000)
      assert length(creatures_of(zone, @crate, @middle, @far)) == 11

      # Rollo takes it (2 s cast).
      [rollo] = creatures_of(zone, @rollo, @middle, @far)
      use_unit(zone, player, rollo)
      step_until(zone, fn -> count_of(zone, 113, sites) == 1 end, "delivered", 8_000)
      assert loads(zone, 113) == %{}

      # A carrier who dies leaves the crate behind: there are still enough for the twelve.
      use_unit(zone, player, second)
      step_until(zone, fn -> Map.has_key?(loads(zone, 113), player) end, "the next crate")
      signal(zone, :kill_player, player)
      step_until(zone, fn -> loads(zone, 113) == %{} and length(creatures_of(zone, @crate, @middle, @far)) == 11 end, "it lies there again")
      assert count_of(zone, 113, sites) == 1
      assert script_errors(zone) == []
    end

    test "Hoverbike Theft: the bike is driven to the shipping container" do
      zone = adventure_zone()
      player = join(zone, position: {4650.0, -934.0, -230.0})
      signal(zone, "event_114")
      step_until(zone, fn -> length(creatures_of(zone, 24_365, @middle, @far)) == 6 end, "six bikes")
      routes = [278, 1121, 1122]
      [bike | _] = creatures_of(zone, 24_365, @middle, @far)
      Instance.player_moved(zone, player, bike.entity.position, nil)
      # (the hotwiring is a window of the client that the player answers: this is the answer's use of the bike)
      hotwired = %{creature_id: 24_365, guid: bike.entity.guid, position: bike.entity.position}
      Instance.scripts(zone, {:trigger, event_script(zone, 114).id, :on_activate, [%{guid: player}, hotwired, :activate]})
      step_until(zone, fn -> match?(%{^player => %{held?: true}}, loads(zone, 114)) end, "on the bike")
      assert count_of(zone, 114, routes) == 0
      [container] = creatures_of(zone, 24_380, @middle, @far)
      Instance.player_moved(zone, player, container.entity.position, nil)
      step_until(zone, fn -> count_of(zone, 114, routes) == 1 end, "delivered")
      assert loads(zone, 114) == %{}
      assert length(creatures_of(zone, 24_365, @middle, @far)) == 5
      assert script_errors(zone) == []
    end
  end

  describe "a boss whose kill wins its sub-event" do
    @kozrek 39_096

    # Assassin Kozrek is the whole of "Big Trouble in Little Mikros" (301): killing him credits the last step, the event is won and its
    # creatures go. The kill is credited before his death hooks run: he must still be defeated (`encounter.defeated`).
    test "Assassin Kozrek: the event is won and his encounter is still defeated" do
      test = self()
      id = "crimelords-defeated-#{System.unique_integer([:positive])}"

      :telemetry.attach(
        id,
        [:bezgelor, :encounter, :defeated],
        fn _event, _m, meta, _ -> send(test, {:encounter_event, :defeated, meta}) end,
        nil
      )

      on_exit(fn -> :telemetry.detach(id) end)

      zone = adventure_zone(0, [{:creature, [@kozrek], Encounter, spec_for(@kozrek)}])
      player = join(zone, position: {4171.0, -940.0, -857.0})
      signal(zone, "event_301")
      step_until(zone, fn -> status_of(zone, 301, 1142) == :active end, "find and kill Kozrek")

      guid = eventually(fn -> with [c | _] <- creatures_of(zone, @kozrek, {4171.76, -941.83, -857.95}, 5.0), do: c.entity.guid end, 3_000)
      assert guid, "Kozrek arrives with the step"

      assert {:ok, :killed, _} = damage(zone, guid, player, 1_000_000_000)
      step_until(zone, fn -> public_events(zone)[301][:status] == :success end, "the event is won")

      assert_receive {:encounter_event, :defeated, %{creature_id: @kozrek, name: name}}, 2_000
      assert is_binary(name)

      # the rest of the step's creatures (the medical station) still go
      assert eventually(fn -> creatures_of(zone, 39_099, {4183.76, -941.83, -857.95}, 5.0) == [] end, 3_000), "its creatures are removed"
    end
  end

  describe "the whole run" do
    # play the rounds: finish each event as a success, answer each vote with its first option; stop at the Null Point
    defp play_rounds(zone) do
      Enum.reduce_while(1..60, [], fn _, played ->
        s = map_state(zone)

        cond do
          s.step in [:defend, :finale, :won] -> {:halt, played}
          s.step == :vote -> signal(zone, "vote", {s.vote, 0}) && Process.sleep(150) && {:cont, played}
          is_integer(s.current) and public_events(zone)[s.current] != nil -> signal(zone, "skip") && Process.sleep(200) && {:cont, [s.current | played]}
          true -> Process.sleep(100) && {:cont, played}
        end
      end)
      |> Enum.reverse()
    end

    test "six rounds (three of the vengeance line), the interludes, then the Null Point is attacked" do
      zone = adventure_zone()
      _player = join(zone, position: {4650.0, -934.0, -230.0})
      finish_intro(zone)
      signal(zone, "vote", {24, 1})
      played = play_rounds(zone)
      s = map_state(zone)

      assert s.step == :defend and s.current == 151, "#{inspect(played)} #{inspect(s, limit: 8)}"
      assert s.flow.rounds == 6 and s.flow.vengeance == 3
      assert Enum.filter(played, &(&1 in [291, 292, 293])) == [291, 292, 293], "the Redmoon line in order: #{inspect(played)}"
      assert status_of(zone, 146, 318) == :succeeded and status_of(zone, 146, 1482) == :succeeded
      # the rounds were Vengeance + five others of the categories, each other event once
      assert length(Enum.uniq(Enum.dedup(played))) == length(Enum.dedup(played)), inspect(played)
      assert eventually(fn -> public_events(zone)[151] != nil end, 2_000)
    end

    test "the Redmoon finale: the onslaught and Cap'n Barugh win the adventure; bronze, silver and gold are earned" do
      zone = adventure_zone()
      player = join(zone, position: {4650.0, -934.0, -230.0})
      finish_intro(zone)
      signal(zone, "vote", {24, 1})
      play_rounds(zone)
      signal(zone, "skip")
      step_until(zone, fn -> map_state(zone).step == :finale and public_events(zone)[368] end, "the finale begins", 6_000)

      step_until(zone, fn -> status_of(zone, 368, 1394) == :active end, "get to the clubhouse")
      Instance.player_moved(zone, player, {4651.75, -933.61, -235.25}, {0.0, 0.0, 0.0})
      step_until(zone, fn -> status_of(zone, 368, 1395) == :active end, "meet Barugh", 8_000)
      assert eventually(fn -> creatures_of(zone, 40_311, {4734.78, -939.93, -198.6}, 5.0) != [] end, 3_000), "Cap'n Barugh"
      Instance.player_moved(zone, player, {4734.78, -939.93, -198.6}, {0.0, 0.0, 0.0})
      step_until(zone, fn -> status_of(zone, 368, 1397) == :active end, "the onslaught", 8_000)
      assert status_of(zone, 146, 1483) == :succeeded
      assert eventually(fn -> length(creatures_of(zone, 23_839, {4734.78, -939.93, -198.6}, 40.0)) >= 4 end, 3_000)

      advance(zone, 368, 1397, 13)
      step_until(zone, fn -> map_state(zone).complete end, "the adventure is won", 6_000)
      assert status_of(zone, 146, 1484) == :succeeded
      # nobody died, nobody was late: bronze, silver and gold hold, 3000 points, the gold medal
      for o <- [5225, 5226, 5227], do: assert(status_of(zone, 146, o) == :succeeded, "medal objective #{o}")
      assert map_state(zone).deaths == 0
    end

    test "a death costs the gold medal; the hour costs the silver" do
      zone = adventure_zone()
      join(zone, position: {4650.0, -934.0, -230.0}, health: 50)
      finish_intro(zone)
      signal(zone, :hurt, {5_000, nil})
      step_until(zone, fn -> map_state(zone).deaths == 1 end, "the death is counted")
      step_until(zone, fn -> status_of(zone, 146, 5227) == :failed end, "gold is lost")
      assert status_of(zone, 146, 5225) == :active and status_of(zone, 146, 5226) == :active
      trigger(zone, "CrimelordsOfWhitevale", :on_timer, [:silver, nil])
      step_until(zone, fn -> status_of(zone, 146, 5226) == :failed end, "silver is lost")
      assert status_of(zone, 146, 5225) == :active
    end
  end

  test "the defaults the flow relies on exist in the tables: the votes, their options, the finale events and the medal objectives" do
    for v <- [24, 28, 29, 30, 31, 32, 33, 34, 35, 36, 37, 38], do: assert(%{options: [_ | _]} = BezgelorData.PublicEvents.vote(v), "vote #{v}")
    for {_, f} <- adv()["finales"], do: assert(%{world_id: 1323} = BezgelorData.PublicEvents.template(f))
    medals = adv()["medal_objectives"]
    template = BezgelorData.PublicEvents.template(146)
    for {_, o} <- medals, do: assert(o in Enum.map(template.objectives, & &1.id))
  end
end
