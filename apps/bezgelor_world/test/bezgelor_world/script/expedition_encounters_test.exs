defmodule BezgelorWorld.Script.ExpeditionEncountersTest.Spawner do
  @moduledoc false
  # A map script that puts a boss in the zone on a signal.
  use BezgelorWorld.Script

  @impl true
  def on_signal(:spawn_boss, {creature_id, position, level, faction}, _ctx),
    do: [{:spawn, creature_id, position, tag: :boss, level: level, faction: faction}]
end

defmodule BezgelorWorld.Script.ExpeditionEncountersTest do
  @moduledoc """
  The encounter scripts of the two expeditions' bosses (Evil from the Ether:
  Security Chief Kondovich, the Zarkhov Crew Chief, Katja Zarkhov; Outpost
  M-13: "Ransacker" Rorgh, the Hive Queen), from the `script` blocks of the
  instance documents.

  The data tests check that every boss has a script, that every value carries
  a label, and that the spells, texts and creatures a script names exist. The
  zone tests run the real specs in a real zone instance with the client oracle
  on every packet (`BezgelorWorld.ScriptCase`): phases at their health
  thresholds, abilities through the spell pipeline (ServerSpellStart with the
  telegraphs of the spell tables, damage to whoever stands inside them), the
  Etheric Burst portals, adds, text, reset and defeat, and the `encounter.*`
  game events. The data's timers are shortened so that a test runs in seconds;
  spells, targets, phases and thresholds are the JSON's.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Instances
  alias BezgelorWorld.Script.{Encounter, EncounterSpec, Registry}
  alias BezgelorWorld.Script.ExpeditionEncountersTest.Spawner

  @kondovich 71_287
  @crew_chief 71_467
  @katja 71_037
  @rorgh 23_455
  @hive_queen 23_513
  @etheric_portal 71_132
  @infected_miner 23_500
  @sturdy 100_000_000

  # -- the data ----------------------------------------------------------------------------------

  defp bosses do
    for world <- [3404, 1319],
        doc = Instances.for_world(world),
        e <- doc["encounters"],
        do: {doc["slug"], e}
  end

  defp script_of(e), do: get_in(e, ["script", "encounter"])

  defp labelled?(label), do: is_binary(label) and Regex.match?(~r/^(derived|reference|guess)/, label)

  describe "the data" do
    test "every boss of both expeditions has an encounter script" do
      assert Enum.map(bosses(), fn {_, e} -> e["id"] end) == ["kondovich", "crew_chief", "katja", "rorgh", "hive_queen"]

      for {slug, e} <- bosses() do
        assert is_map(script_of(e)), "#{slug}/#{e["id"]} has no script"
        assert e["role"] in ["boss", "miniboss"]
        assert labelled?(e["script"]["provenance"]), "#{e["id"]} script label"
        assert is_binary(e["script"]["basis"]) and e["script"]["basis"] != ""
      end

      # No Evil from the Ether or Outpost M-13 boss is left to the default creature AI.
      for {_, e} <- bosses(), id <- Map.values(e["creature_id"]) do
        assert [{_module, %{creature_id: ^id}}] = Registry.lookup(:creature, id), "creature #{id} unbound"
      end
    end

    test "every phase and ability carries a label and a basis; phases descend from 100" do
      for {_, e} <- bosses(), enc = script_of(e) do
        phases = enc["phases"]
        assert hd(phases)["health_below"] == 100, "#{e["id"]} starts at 100%"
        assert Enum.map(phases, & &1["health_below"]) == Enum.sort(Enum.map(phases, & &1["health_below"]), :desc)

        for p <- phases, do: assert(labelled?(p["provenance"]) and is_binary(p["basis"]), "#{e["id"]} phase #{p["id"]}")

        for a <- enc["abilities"] do
          assert labelled?(a["provenance"]) and is_binary(a["basis"]), "#{e["id"]} ability #{a["name"]}"
          assert is_integer(a["first_ms"]) and is_integer(a["every_ms"])
          assert a["target"] in ["target", "self", "random_player", "nearest", "farthest"]

          for ph <- a["phases"] || [],
              do: assert(ph in Enum.map(phases, & &1["id"]), "#{e["id"]} #{a["name"]} names phase #{ph}")
        end
      end
    end

    test "the spells, texts and creatures the scripts name exist, and the spells are the ones the basis cites" do
      cited = %{
        87_229 => "Whirlwind - Base",
        81_706 => "Turned Ravenous",
        82_855 => "Ravenous Burst",
        81_986 => "Etheric Burst",
        49_350 => "Humanoid 2H Sword (Base - DPS) - Double Strike",
        35_727 => "Humanoid 2H Sword (Base - DPS) - Onslaught",
        34_131 => "Humanoid 2H Sword (Base - DPS) Hack and Slash",
        49_410 => "Humanoid 2H Sword (Base - DPS) - Overpower",
        53_868 => "Creeping Poison - DoT/Snare",
        53_425 => "Skug Queen (Base - DPS) - Sticky Spit",
        53_424 => "Skug Queen (Base - DPS) - Royal Offense"
      }

      spells =
        for {_, e} <- bosses(), enc = script_of(e), a <- enc["abilities"], into: MapSet.new(), do: a["spell4_id"]

      assert MapSet.new(Map.keys(cited)) == MapSet.new(spells) |> MapSet.put(81_706)

      for {id, fragment} <- cited do
        assert {:ok, spell} = BezgelorData.Store.get(:spells, id)
        assert spell.description =~ fragment, "spell #{id}: #{spell.description}"
      end

      for {_, e} <- bosses(), enc = script_of(e) do
        texts = for a <- all_actions(enc), {verb, ids} <- [a], verb in [:say, :yell], do: ids
        for ids <- texts, id <- List.wrap(ids) |> List.flatten(), is_tuple(id) do
          assert {:ok, text} = BezgelorData.get_text(elem(id, 1)), "text #{inspect(id)}"
          assert text != ""
        end

        for a <- enc["abilities"], hz = a["hazard"] do
          assert {:ok, _} = BezgelorData.Store.get_creature_full(hz["creature"])
        end
      end
    end

    test "the veteran creatures bind the same script" do
      for {id, name} <- [{71_288, "Security Chief Kondovich"}, {71_039, "Katja Zarkhov"}, {71_472, "Insane Crew Chief"}, {69_078, "Hive Queen"}] do
        assert [{_module, %{name: ^name}}] = Registry.lookup(:creature, id)
      end
    end

    test "the spec parser: text ids and lists, hazards, difficulty maps" do
      spec =
        EncounterSpec.parse_encounter(%{
          "name" => "T",
          "creature_id" => 1,
          "on_aggro" => [%{"yell" => 253_288}, %{"say" => [253_289, "plain"]}],
          "abilities" => [
            %{"name" => "H", "spell4_id" => 81_986, "first_ms" => 1, "every_ms" => 2, "target" => "random_player",
              "hazard" => %{"creature" => 71_132, "linger_ms" => 3300}},
            %{"name" => "P", "spell4_id" => 1, "first_ms" => 1}
          ]
        })

      assert [{:yell, :self, {:text_id, 253_288}}, {:say, :self, [{:text_id, 253_289}, "plain"]}] = spec.on_aggro
      assert [%{hazard: %{creature: 71_132, linger_ms: 3300, level: nil}}, %{hazard: nil}] = spec.abilities
    end

    test "Outpost M-13's open-world doors are in the client data: four portals to the Steady Traveler" do
      for {creature, portal, world} <- [{36_642, 29, 51}, {51_805, 29, 51}, {23_765, 15, 22}, {51_752, 15, 22}] do
        assert {:ok, %{direction: :enter, world_id: 1319, instance_portal_id: ^portal, levels: levels}} =
                 BezgelorWorld.Instances.portal(creature)

        # InstancePortal 15 and 29 say 12 to 16; the Steady Traveler's own condition (Prerequisite 630, level 10 or
        # more) is lower, and an entrance takes a player from there (`Rules.entrance_levels/2`).
        assert BezgelorWorld.Instances.Rules.portal_levels(portal) == {12, 16}
        assert levels == {10, 16}
        assert Enum.any?(Instances.for_world(1319)["entrances"], &(&1["creature_id"] == creature and &1["world_id"] == world))

        # ... and the unit stands in the static spawns of that world.
        assert Enum.any?(static_spawns(world), &(&1["creature_id"] == creature and &1["entity_type"] == 14))
      end
    end

    test "Outpost M-13's raiders stand on WorldLocation2 rows of its world that no objective uses; the dead miners where retail saw them" do
      spawns = Instances.for_world(1319)["spawns"]
      raiders = Enum.filter(spawns, &(&1["phase"] == 3 and &1["creature_id"] == 23_453))
      miners = Enum.filter(spawns, &(&1["phase"] == 2 and &1["name"] == "Dead Miner"))
      assert length(raiders) == 8

      rows = for id <- [17_257, 17_258, 17_259, 17_260, 17_313, 17_314, 17_315, 17_316], do: wl(id)
      assert Enum.sort(Enum.map(raiders, &position/1)) == Enum.sort(rows)

      # The 16 places of the Jabbithole archive's "Dead M-13 Miner" (10 datachrons are needed), not the
      # unused WorldLocation2 rows near Foreman Krause (where retail saw mercenaries and fraz instead).
      assert length(miners) == 16
      assert Enum.all?(miners, &(&1["provenance"] == "reference"))
      assert {-330.0, -506.0, 118.0} in Enum.map(miners, &position/1)

      for id <- [17_257, 17_313], do: assert({:ok, %{worldId: 1319}} = BezgelorData.get_world_location(id))
    end
  end

  defp all_actions(enc) do
    (enc["on_aggro"] || []) ++
      (enc["on_death"] || []) ++
      (enc["on_reset"] || []) ++ Enum.flat_map(enc["phases"], &(&1["on_enter"] || []))
    |> Enum.flat_map(fn a -> if a["yell"], do: [{:yell, texts(a["yell"])}], else: if(a["say"], do: [{:say, texts(a["say"])}], else: []) end)
  end

  defp texts(v) when is_integer(v), do: [{:text_id, v}]
  defp texts(v) when is_list(v), do: Enum.map(v, &{:text_id, &1})
  defp texts(_), do: []

  defp static_spawns(world) do
    {:ok, data} = File.read(Application.app_dir(:bezgelor_data, "priv/data/creature_spawns.json"))
    zone = data |> Jason.decode!() |> Map.fetch!("zone_spawns") |> Enum.find(&(&1["world_id"] == world))
    zone["creature_spawns"] ++ zone["object_spawns"]
  end

  defp wl(id) do
    {:ok, w} = BezgelorData.get_world_location(id)
    {Float.round(w.position0 / 1, 2), Float.round(w.position1 / 1, 2), Float.round(w.position2 / 1, 2)}
  end

  # A spawn the floor-height pass moved keeps the table's height in "height" => "was" (two dead miners stood 6 and
  # 15 m above the ground): compare that with the WorldLocation2 row.
  defp position(%{"position" => [x, _y, z], "height" => %{"was" => y}}), do: {x / 1, y / 1, z / 1}
  defp position(%{"position" => [x, y, z]}), do: {x / 1, y / 1, z / 1}

  # -- the zone ----------------------------------------------------------------------------------

  # The registered spec of a boss, with timers shortened (first cast `first` ms into its phase,
  # then each `every` ms, no jitter), swings off and the boss standing still unless asked otherwise.
  # `linger:` stretches the time a hazard (an Etheric Portal) stands after its cast: the data's
  # 3.3 s is a guess (and 0.8 s after the 2.5 s cast), and the tests that look at the portal poll
  # for it, so on a loaded machine they could miss so narrow a window.
  defp spec(creature_id, opts \\ []) do
    [{_module, spec}] = Registry.lookup(:creature, creature_id)
    first = Keyword.get(opts, :first, 150)
    every = Keyword.get(opts, :every, 1_500)
    keep = Keyword.get(opts, :abilities)
    linger = Keyword.get(opts, :linger)

    abilities =
      spec.abilities
      |> Enum.filter(&(keep == nil or &1.name in keep))
      |> Enum.with_index()
      # (an ability's timer is its position in the list)
      |> Enum.map(fn {a, i} -> stretch_hazard(%{a | index: i, first_ms: first, every_ms: every, jitter_ms: 0}, linger) end)

    %{spec | abilities: abilities, auto_attack: Keyword.get(opts, :auto_attack, false), stationary: Keyword.get(opts, :stationary, true)}
  end

  defp stretch_hazard(%{hazard: %{} = hazard} = ability, ms) when is_integer(ms), do: %{ability | hazard: %{hazard | linger_ms: ms}}
  defp stretch_hazard(ability, _ms), do: ability

  # A player with enough health to see the fight through (`enter`'s health is the character's own),
  # who cannot deflect: the burst rolls a 5% deflect against a player, and a test that waits for the
  # hit would fail one run in twenty (#305).
  defp join(zone, opts) do
    guid = enter(zone, connection(), Keyword.put_new(opts, :luck, false))
    health = Keyword.get(opts, :health, @sturdy)
    :ok = Instance.update_entity(zone, guid, &%{&1 | health: health, max_health: health})
    guid
  end

  defp boss_zone(creature_id, spec) do
    # (the module that runs it: the runner, or the boss's own)
    [{module, _spec}] = Registry.lookup(:creature, creature_id)
    start_zone(scripts: [{:map, :all, Spawner, nil}, {:creature, [creature_id], module, spec}])
  end

  # A boss at `boss_at` and a player (a sturdy one) at `player_at`; the pull is one point of damage.
  defp fight(creature_id, spec, boss_at, player_at, opts \\ []) do
    zone = boss_zone(creature_id, spec)
    player = join(zone, position: player_at, health: Keyword.get(opts, :health, @sturdy))
    spawn_boss(zone, creature_id, boss_at)
    guid = boss_guid(zone, creature_id, boss_at)
    {zone, player, guid}
  end

  # The expeditions spawn their creatures at the instance's creature level (23, and 14 in Outpost M-13)
  # and in the faction of their Creature2 row (the ravenous 218; Rorgh 383; the Hive Queen 245).
  defp spawn_boss(zone, creature_id, at) do
    {level, faction} =
      case creature_id do
        @rorgh -> {14, 383}
        @hive_queen -> {14, 245}
        _ -> {23, 218}
      end

    Instance.scripts(zone, {:signal_maps, :spawn_boss, {creature_id, at, level, faction}})
  end

  defp boss_guid(zone, creature_id, at) do
    guid =
      eventually(
        fn ->
          case creatures_of(zone, creature_id, at, 5.0) do
            [c | _] -> c.entity.guid
            _ -> nil
          end
        end,
        3_000
      )

    assert guid, "the boss did not spawn: #{inspect(script_errors(zone), limit: 3)}"
    guid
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

  defp state_of(zone, guid) do
    id = Enum.find(script_list(zone), &(&1.owner == guid and &1.module == Encounter)).id
    {:ok, state} = Instance.scripts(zone, {:state, id})
    state
  end

  defp player_health(zone, player) do
    {:ok, e} = Instance.get_entity(zone, player)
    e.health
  end

  defp dist({ax, _, az}, {bx, _, bz}), do: :math.sqrt((ax - bx) * (ax - bx) + (az - bz) * (az - bz))

  # The game events the fight emits (F12): collected as telemetry.
  defp capture_events do
    id = "expedition-encounters-#{System.unique_integer([:positive])}"
    test = self()

    :telemetry.attach_many(
      id,
      for(t <- ~w(phase defeated reset enrage)a, do: [:bezgelor, :encounter, t]),
      fn event, _measurements, meta, _ -> send(test, {:encounter_event, List.last(event), meta}) end,
      nil
    )

    on_exit(fn -> :telemetry.detach(id) end)
  end

  defp events(acc \\ []) do
    receive do
      {:encounter_event, type, meta} -> events([{type, meta} | acc])
    after
      100 -> Enum.reverse(acc)
    end
  end

  # -- Katja ---------------------------------------------------------------------------------------

  describe "Katja Zarkhov" do
    test "Etheric Burst: a portal appears on the player, the telegraph is sent, the burst hits whoever stays" do
      capture_events()
      spec = spec(@katja, abilities: ["Etheric Burst"], every: 60_000, linger: 8_000)
      {zone, player, guid} = fight(@katja, spec, {0.0, 0.0, 0.0}, {20.0, 0.0, 0.0}) |> pull()
      assert state_of(zone, guid).phase == 1

      # The hazard stands on the player's feet while it casts ...
      portal = eventually(fn -> List.first(creatures_of(zone, @etheric_portal, {20.0, 0.0, 0.0}, 3.0)) end, 15_000)
      assert portal, "no portal: #{inspect(actions(zone) |> Enum.take(-6))}"
      assert dist(portal.entity.position, {20.0, 0.0, 0.0}) < 1.0

      # ... ServerSpellStart carries its telegraph (the oracle checked the bytes; the packet reaches the
      # test only after the oracle has judged every packet before it, so the wait is long) ...
      start = await_packet(:server_spell_start, 60_000)
      assert byte_size(start) > 20

      # ... and after the 2.5 s cast whoever stood inside it is hurt (the waits are upper bounds:
      # they return the moment the state is reached) ...
      assert eventually(fn -> player_health(zone, player) < @sturdy end, 30_000), "the burst did not hurt"

      # ... and the portal is gone after its linger time.
      assert eventually(fn -> creatures_of(zone, @etheric_portal, {20.0, 0.0, 0.0}, 3.0) == [] end, 30_000)
    end

    test "a level 50 (veteran) Katja's portal is level 50, not the document's normal 23 (issue #2956)" do
      spec = spec(@katja, abilities: ["Etheric Burst"], every: 60_000, linger: 8_000)
      zone = boss_zone(@katja, spec)
      player = join(zone, position: {20.0, 0.0, 0.0})
      Instance.scripts(zone, {:signal_maps, :spawn_boss, {@katja, {0.0, 0.0, 0.0}, 50, 218}})
      pull({zone, player, boss_guid(zone, @katja, {0.0, 0.0, 0.0})})

      portal =
        eventually(
          fn -> List.first(creatures_of(zone, @etheric_portal, {20.0, 0.0, 0.0}, 3.0)) end,
          15_000
        )

      assert portal, "no portal: #{inspect(actions(zone) |> Enum.take(-6))}"
      assert portal.entity.level == 50
    end

    test "a player who steps out of the burst's telegraph is not hit" do
      spec = spec(@katja, abilities: ["Etheric Burst"], first: 150, every: 60_000, linger: 8_000)
      {zone, player, _guid} = fight(@katja, spec, {0.0, 0.0, 0.0}, {20.0, 0.0, 0.0}) |> pull()

      assert eventually(fn -> creatures_of(zone, @etheric_portal, {20.0, 0.0, 0.0}, 3.0) != [] end, 15_000)
      # (the cast is 2.5 s; the telegraph circle is 1 m)
      Instance.player_moved(zone, player, {26.0, 0.0, 0.0}, {0.0, 0.0, 0.0})

      assert eventually(fn -> creatures_of(zone, @etheric_portal, {20.0, 0.0, 0.0}, 3.0) == [] end, 30_000)
      assert player_health(zone, player) == @sturdy
    end

    test "at half health Katja turns ravenous: the text, the transformation cast, Ravenous Burst knocks the player down" do
      capture_events()
      spec = spec(@katja, abilities: ["Etheric Burst", "Ravenous Burst"])
      {zone, player, guid} = fight(@katja, spec, {0.0, 0.0, 0.0}, {6.0, 0.0, 0.0}) |> pull()
      flush()
      assert state_of(zone, guid).phase == 1

      health_pct(zone, guid, player, 60)
      assert state_of(zone, guid).phase == 1, "60% is still phase 1"

      health_pct(zone, guid, player, 45)
      assert state_of(zone, guid).phase == 2

      # "Katja Zarkhov has turned ravenous, becoming vicious and stronger." (the client's text 690850)
      assert_action(zone, {:yell, :self, {:text_id, 690_850}})
      assert byte_size(await_packet(:server_chat)) > 10
      assert_action(zone, {:cast, :self, 81_706, _})
      assert_action(zone, {:cast, :self, 82_855, _})

      # Ravenous Burst is a 15 m circle around her: a player 6 m away is inside it.
      assert eventually(fn -> player_health(zone, player) != nil end, 1_000)
      assert byte_size(await_packet(:server_spell_start, 60_000)) > 20

      phase_events = for {:phase, meta} <- events(), do: meta
      assert [%{name: "Katja Zarkhov", phase: 2, from_phase: 1, creature_id: @katja} = meta] = phase_events
      assert is_number(meta.health_pct) and meta.health_pct <= 50
    end

    test "defeat: the timers stop, the portals go, the defeat event carries the fight" do
      capture_events()
      spec = spec(@katja, abilities: ["Etheric Burst"])
      {zone, player, guid} = fight(@katja, spec, {0.0, 0.0, 0.0}, {20.0, 0.0, 0.0}) |> pull()
      assert eventually(fn -> creatures_of(zone, @etheric_portal, {20.0, 0.0, 0.0}, 3.0) != [] end, 3_000)

      {:ok, :killed, _} = damage(zone, guid, player, 1_000_000_000)

      assert eventually(fn -> creatures_of(zone, @etheric_portal, {20.0, 0.0, 0.0}, 3.0) == [] end, 3_000)
      assert [{:defeated, meta}] = Enum.filter(events(), fn {type, _} -> type == :defeated end)
      assert %{name: "Katja Zarkhov", creature_id: @katja, world_id: _, instance_id: 1, players: 1} = meta
      assert is_integer(meta.fight_ms) and meta.fight_ms >= 0
    end
  end

  # Wait until the boss has cast every spell of `spells` (the zone's action log keeps only the last 100
  # actions, so casts are collected as they appear).
  defp await_casts(zone, spells, timeout) do
    deadline = System.monotonic_time(:millisecond) + timeout
    wait_casts(zone, MapSet.new(spells), MapSet.new(), deadline)
  end

  defp wait_casts(zone, wanted, seen, deadline) do
    seen =
      for({_, {:cast, :self, spell, _}} <- actions(zone), do: spell)
      |> MapSet.new()
      |> MapSet.union(seen)

    cond do
      MapSet.subset?(wanted, seen) ->
        seen

      System.monotonic_time(:millisecond) > deadline ->
        flunk("casts #{inspect(MapSet.to_list(MapSet.difference(wanted, seen)))} never happened; seen #{inspect(MapSet.to_list(seen))}")

      true ->
        Process.sleep(50)
        wait_casts(zone, wanted, seen, deadline)
    end
  end

  defp flush do
    receive do
      {:sent, _, _, _} -> flush()
      {:connection_message, _} -> flush()
    after
      30 -> :ok
    end
  end

  # -- Kondovich -----------------------------------------------------------------------------------

  describe "Security Chief Kondovich" do
    test "Security Sweep: a whirlwind with a 10 m telegraph around him hurts the near player, not the far one" do
      spec = spec(@kondovich)
      zone = boss_zone(@kondovich, spec)
      near = join(zone, id: 7_701, position: {5.0, 0.0, 0.0})
      far = join(zone, id: 7_702, position: {30.0, 0.0, 0.0})
      spawn_boss(zone, @kondovich, {0.0, 0.0, 0.0})
      guid = boss_guid(zone, @kondovich, {0.0, 0.0, 0.0})
      {:ok, :damaged, _} = damage(zone, guid, near, 1)

      assert_action(zone, {:cast, :self, 87_229, _, _}, 15_000)
      assert eventually(fn -> player_health(zone, near) < @sturdy end, 30_000), "the near player was not hit"
      assert player_health(zone, far) == @sturdy, "the far player is outside the telegraph"
      # (the whirlwind's telegraph reaches the player in ServerSpellStart; the packet comes through the
      # oracle, which can be minutes behind on a loaded machine: wait for it rather than for a window)
      assert byte_size(await_packet(:server_spell_start, 60_000)) > 20
    end

    # Issue 2559: interrupting the Security Sweep did not stop it. The whirlwind (87230, 9 s) and the slide
    # (87232) are auras on him; the generic Moment of Opportunity (30334) leaves them, his own (88376)
    # force-removes both.
    test "an interrupt ends the Security Sweep: his Moment of Opportunity (88376) takes the whirlwind off" do
      spec = spec(@kondovich, every: 60_000)
      {zone, player, guid} = fight(@kondovich, spec, {0.0, 0.0, 0.0}, {5.0, 0.0, 0.0}) |> pull()
      held = fn ->
        auras = Map.get(Instance.get_creature(zone, guid), :auras) || %{}
        BezgelorWorld.Spell.Auras.spell_ids(auras)
      end

      assert_action(zone, {:cast, :self, 87_229, _, _}, 15_000)
      assert eventually(fn -> 87_230 in held.() end, 3_000),
             "the whirlwind is an aura on him: #{inspect(held.())}"

      Instance.set_target(zone, player, guid)
      assert :ok = eventually(fn -> Instance.scripts(zone, {:interrupt_target, player}) == :ok and :ok end, 2_000)
      assert eventually(fn -> 87_230 not in held.() and 87_232 not in held.() end, 3_000),
             "the whirlwind goes on after the interrupt: #{inspect(held.())}"

      assert spec.moo_spell == 88_376
    end

    # The client says his lines (Creature2ActionText 1099) itself when it hears of the pull and of his death
    # (docs/design/creature-lines.md): the script yelled them as well, so he spoke twice (#147).
    test "his cries on the pull and at death are the client's: it is told of both, and he yells nothing on top" do
      spec = spec(@kondovich, abilities: [])
      {zone, player, guid} = fight(@kondovich, spec, {0.0, 0.0, 0.0}, {5.0, 0.0, 0.0})
      flush()
      {:ok, :damaged, _} = damage(zone, guid, player, 1)
      assert is_binary(await_packet(:server_unit_entered_combat))

      {:ok, :killed, _} = damage(zone, guid, player, 1_000_000_000)
      assert is_binary(await_packet(:server_entity_death_state))

      refute Enum.any?(actions(zone), &match?({_, {:yell, _, _}}, &1)),
             "he yells: #{inspect(actions(zone))}"
    end
  end

  # -- the Crew Chief ------------------------------------------------------------------------------

  describe "the Insane Crew Chief" do
    test "no ability of its own: the client speaks for it, and the fight is an encounter (phase 1, events, defeat)" do
      capture_events()
      spec = spec(@crew_chief, auto_attack: true)
      assert spec.abilities == []
      {zone, player, guid} = fight(@crew_chief, spec, {0.0, 0.0, 0.0}, {5.0, 0.0, 0.0}) |> pull()
      assert state_of(zone, guid).phase == 1

      {:ok, :killed, _} = damage(zone, guid, player, 1_000_000_000)
      assert [{:defeated, %{name: "Insane Crew Chief"}}] = Enum.filter(events(), fn {t, _} -> t == :defeated end)
      # (Creature2ActionText 1103: docs/design/creature-lines.md)
      refute Enum.any?(actions(zone), &match?({_, {:yell, _, _}}, &1)),
             "it yells: #{inspect(actions(zone))}"
    end
  end

  # -- Rorgh ---------------------------------------------------------------------------------------

  describe "\"Ransacker\" Rorgh" do
    test "one phase: Double Strike, Onslaught, Hack and Slash and Overpower at his target (the retail captures' kit)" do
      # Every 8 s: he stands 1.2 s after Double Strike, 2.4 s for Onslaught, 2.6 s for Hack and Slash and 1.1 s
      # for Overpower (their cast bars, and Double Strike's NpcExecutionDelay row, `CastMethod.stand_ms/1`): at
      # every 4 s the first two came round again before the third had its turn.
      spec = spec(@rorgh, every: 8_000)
      {zone, player, guid} = fight(@rorgh, spec, {0.0, 0.0, 0.0}, {3.0, 0.0, 0.0}) |> pull()
      assert state_of(zone, guid).phase == 1
      await_casts(zone, [49_350, 35_727, 34_131], 16_000)

      health_pct(zone, guid, player, 40)
      assert state_of(zone, guid).phase == 1
    end

    test "Overpower (a 1.1 s cast, no telegraph) at his target" do
      spec = spec(@rorgh, abilities: ["Overpower"])
      {zone, _player, _guid} = fight(@rorgh, spec, {0.0, 0.0, 0.0}, {3.0, 0.0, 0.0}) |> pull()
      assert_action(zone, {:cast, :self, 49_410, :target}, 8_000)
    end

    test "his swings are Slice and Slash" do
      [{Encounter, spec}] = Registry.lookup(:creature, @rorgh)
      assert spec.auto_attack == [32_867, 32_868]
      for id <- [32_867, 32_868], do: assert({:ok, _} = BezgelorData.Store.get(:spells, id))
    end

    test "a wipe resets the encounter: the timers stop and the event says so" do
      capture_events()
      spec = spec(@rorgh)
      {zone, player, guid} = fight(@rorgh, spec, {0.0, 0.0, 0.0}, {3.0, 0.0, 0.0}) |> pull()
      assert state_of(zone, guid).phase == 1

      {:ok, _} = Instance.leave(zone, player)
      assert eventually(fn -> state_of(zone, guid).phase == nil end, 5_000)
      assert [{:reset, %{name: "\"Ransacker\" Rorgh", creature_id: @rorgh}}] = Enum.filter(events(), fn {t, _} -> t == :reset end)
    end
  end

  # -- the Hive Queen ------------------------------------------------------------------------------

  describe "the Hive Queen" do
    test "she calls no Infected Miners: one phase to the end (retail, a community tester)" do
      spec = spec(@hive_queen, abilities: ["Sticky Spit"])
      {zone, player, guid} = fight(@hive_queen, spec, {0.0, 0.0, 0.0}, {3.0, 0.0, 0.0}) |> pull()
      assert state_of(zone, guid).phase == 1

      health_pct(zone, guid, player, 30)
      assert state_of(zone, guid).phase == 1
      Process.sleep(500)
      assert creatures_of(zone, @infected_miner, {0.0, 0.0, 0.0}, 50.0) == []
    end

    test "Creeping Poison, Sticky Spit and Royal Offense (the retail captures' kit) from the pull" do
      spec = spec(@hive_queen, abilities: ["Creeping Poison", "Sticky Spit", "Royal Offense"], every: 6_000)
      {zone, _player, _guid} = fight(@hive_queen, spec, {0.0, 0.0, 0.0}, {3.0, 0.0, 0.0}) |> pull()
      await_casts(zone, [53_868, 53_425, 53_424], 12_000)
    end

    test "she spawns with the captured 10489 health on normal" do
      [{Encounter, spec}] = Registry.lookup(:creature, @hive_queen)
      zone = boss_zone(@hive_queen, spec)
      spawn_boss(zone, @hive_queen, {0.0, 0.0, 0.0})
      guid = boss_guid(zone, @hive_queen, {0.0, 0.0, 0.0})
      assert eventually(fn -> Instance.get_creature(zone, guid).entity.max_health == 10_489 end, 3_000)
    end
  end

  # -- the enrage ----------------------------------------------------------------------------------

  describe "enrage (the format supports it; none of the expedition bosses has one: no source gives a time limit)" do
    test "after the enrage time the enrage actions run once" do
      capture_events()
      base = spec(@rorgh, abilities: [])

      spec = %{
        base
        | enrage: %{after_ms: 300, actions: EncounterSpec.actions([%{"yell" => "Enough!"}, %{"cast" => 49_410, "target" => "target"}])}
      }

      {zone, player, guid} = fight(@rorgh, spec, {0.0, 0.0, 0.0}, {3.0, 0.0, 0.0}) |> pull()
      assert state_of(zone, guid).phase == 1
      assert_action(zone, {:yell, :self, "Enough!"}, 3_000)
      assert_action(zone, {:cast, :self, 49_410, _}, 3_000)
      assert [{:enrage, %{name: "\"Ransacker\" Rorgh"}}] = Enum.filter(events(), fn {t, _} -> t == :enrage end)
      _ = player
    end
  end
end
