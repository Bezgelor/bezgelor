defmodule BezgelorWorld.Script.ProtogamesAcademyTest.Spawner do
  @moduledoc false
  use BezgelorWorld.Script

  @impl true
  def on_signal(:spawn, {creature_id, position, level}, _ctx),
    do: [{:spawn, creature_id, position, tag: :boss, level: level, faction: 691}]

  def on_signal(:spawn_add, {creature_id, position}, _ctx),
    do: [{:spawn, creature_id, position, tag: :add, level: 10, faction: 219}]

  def on_signal(:hurt, {amount, source}, _ctx), do: [{:hurt, :players, amount, source}]
  # (the boss casts a spell on itself, as the zone has it cast its Moment of Opportunity)
  def on_signal(:self_cast, spell4_id, _ctx), do: [{:cast, {:spawned, :boss}, spell4_id, {:spawned, :boss}}]
  def on_signal(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.Script.ProtogamesAcademyTest do
  @moduledoc """
  Protogames Academy to Level 2: the data (every boss, kit, objective and medal rule), the encounter
  scripts run in a real zone with the client oracle on every packet (`BezgelorWorld.ScriptCase`), the
  dungeon's map script (the gauntlet, challenges, timer bonus, finish) and the event's medal rule. The
  data's timers are shortened where a test would wait for them; spells, targets, phases and thresholds are
  the JSON's.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Instances
  alias BezgelorProtocol.Packets.World.ServerStoryPanelCustomShow
  alias BezgelorWorld.PublicEvent
  alias BezgelorWorld.PublicEvent.Definitions
  alias BezgelorWorld.Script.{Context, Encounter, Registry, SpellRows}
  alias BezgelorWorld.Script.ProtogamesAcademyTest.Spawner
  alias BezgelorWorld.Scripts.ProtogamesAcademy, as: Dungeon
  alias BezgelorWorld.Scripts.ProtogamesAcademy.{BombOTron, Botherbot, FlameWave, Flameling, Generator, Gromka, Icebox, Invulnotron, Iruki, Launcher, SeekNSlaughter, Shrapnel, SuperInvulnotron, Wrathbone}

  @invulnotron 67_475
  @invulnotron_vet 71_082
  @gromka 67_594
  @gromka_vet 71_319
  @iruki 67_663
  @iruki_vet 71_538
  @seek 67_668
  # (his spawn point, the middle of his room: WorldLocation 50174; his Bomb-O-Trons appear on it)
  @seek_home {-19_777.14, -946.84, -29_457.42}
  @seek_vet 71_203
  @icebox 67_757
  @icebox_vet 71_205
  @super 68_096
  @super_vet 71_209
  # (SW with its own floor height, as a tester's marks give them)
  @super_quadrants [{"NE", [25.0, -25.0]}, {"NW", [-25.0, -25.0]}, {"SE", [25.0, 25.0]}, {"SW", [-25.0, 0.5, 25.0]}]
  @wrathbone 67_944
  @wrathbone_vet 71_226
  @bosses [@invulnotron, @gromka, @iruki, @seek, @icebox, @super, @wrathbone]
  @sturdy 100_000_000

  defp doc, do: Instances.for_world(3173)
  defp script_of(e), do: get_in(e, ["script", "encounter"])
  defp labelled?(label), do: is_binary(label) and Regex.match?(~r/^(derived|reference|guess)/, label)

  defp modules, do: [Invulnotron, Gromka, Iruki, SeekNSlaughter, BombOTron, Icebox, SuperInvulnotron, Wrathbone]

  # -- the data ------------------------------------------------------------------------------------

  describe "the data" do
    test "the seven bosses and every kit have a labelled encounter script, bound to both difficulties" do
      assert Enum.map(doc()["encounters"], & &1["id"]) ==
               ["invulnotron", "gromka", "iruki", "seek_n_slaughter", "icebox", "super_invulnotron", "wrathbone"]

      for e <- doc()["encounters"] ++ doc()["trash"] do
        assert labelled?(e["script"]["provenance"]), "#{e["id"]} label"
        assert is_binary(e["script"]["basis"]) and e["script"]["basis"] != ""
        assert is_map(script_of(e)), "#{e["id"]} has no script"

        expected = if e["script"]["module"], do: Module.concat(BezgelorWorld.Scripts, e["script"]["module"]), else: Encounter

        for id <- Map.values(e["creature_id"]) do
          bound = Enum.filter(Registry.lookup(:creature, id), fn {m, _} -> m in [Encounter | modules()] end)
          assert [{^expected, %{creature_id: ^id}}] = bound, "creature #{id} unbound: #{inspect(bound)}"
        end
      end
    end

    test "every phase and ability carries a label and a basis; phase and ability names agree" do
      for e <- doc()["encounters"] ++ doc()["trash"], enc = script_of(e) do
        ids = Enum.map(enc["phases"], & &1["id"])

        for p <- enc["phases"], do: assert(labelled?(p["provenance"]) and is_binary(p["basis"]), "#{e["id"]} phase #{p["id"]}")

        for a <- enc["abilities"] do
          assert labelled?(a["provenance"]) and is_binary(a["basis"]), "#{e["id"]} ability #{a["name"]}"
          assert a["target"] in ["target", "self", "random_player", "nearest", "farthest", "all_players"]
          for ph <- a["phases"] || [], do: assert(ph in ids, "#{e["id"]} #{a["name"]} names phase #{inspect(ph)}")
        end
      end
    end

    test "the spells the scripts cast exist and belong to the encounter the basis names" do
      belong = %{
        "invulnotron" => ~r/e4342 - Invulnotron/,
        "gromka" => ~r/e4496 - Gromka|Fire Totem/,
        "iruki" => ~r/e4495 - Iruki/,
        "seek_n_slaughter" => ~r/e4497 - Seek-N-Slaughter/,
        "icebox" => ~r/e4498 - Icebox Mk. 2/,
        "super_invulnotron" => ~r/e4499 - Super-Invulnotron/,
        "wrathbone" => ~r/e4346 - Room 3/
      }

      for e <- doc()["encounters"], a <- script_of(e)["abilities"], spell <- spells_of(a["spell4_id"]), spell != nil do
        assert {:ok, row} = BezgelorData.Store.get(:spells, spell), "spell #{spell}"
        assert row.description =~ belong[e["id"]], "#{e["id"]} #{a["name"]}: #{row.description}"
      end

      # the cycle, the donuts and the extras
      for e <- doc()["encounters"], v <- get_in(script_of(e), ["extra", "cycle", "variants"]) |> Kernel.||(%{}) |> Map.values(), spell <- spells_of(v["spell"]) do
        assert {:ok, row} = BezgelorData.Store.get(:spells, spell), "cycle spell #{spell}"
        assert row.description =~ belong[e["id"]], "#{e["id"]} cycle: #{row.description}"
      end

      for t <- doc()["trash"], a <- script_of(t)["abilities"], spell <- spells_of(a["spell4_id"]) do
        assert {:ok, row} = BezgelorData.Store.get(:spells, spell), "spell #{spell}"
        assert row.description =~ ~r/e4496|e4497|e4498|e4499|e4346/, "#{t["id"]} #{a["name"]}: #{row.description}"
      end
    end

    test "creatures, hazards, adds, spawns and routes exist in the client data" do
      for e <- doc()["encounters"], enc = script_of(e) do
        for a <- enc["abilities"], hz = a["hazard"], do: assert({:ok, _} = BezgelorData.Store.get_creature_full(first_id(hz["creature"])))

        for a <- walk(enc) ++ Enum.flat_map(enc["abilities"], &(&1["actions"] || [])), id = a["spawn"], do: assert({:ok, _} = BezgelorData.Store.get_creature_full(first_id(id)))
      end

      for s <- doc()["spawns"], do: assert({:ok, _} = BezgelorData.Store.get_creature_full(first_id(s["creature_id"])), "spawn #{s["id"]}")
      assert {:ok, _} = BezgelorData.Store.get_creature_full(get_in(iruki_extra(), ["annihilate", "anchor"]))
      assert {:ok, _} = BezgelorData.Store.get_creature_full(get_in(wrathbone_extra(), ["shards", "creature"]))

      transfers = doc()["routes"]["transfers"]["positions"]
      assert Map.keys(transfers) |> Enum.sort() == ["gromka", "iruki", "review", "seminar", "start"]
      assert [_, _, _] = doc()["routes"]["gromka_room"]["center"]

      # the Launcher of the first room: the client's creature and spells, bound to its script; it stands in the
      # middle of the room it throws from
      launcher = doc()["routes"]["transfers"]["launcher"]
      assert launcher["creature_id"] == Launcher.creature_id()
      assert launcher["to"] == ["gromka", "iruki"]
      assert launcher["from"]["gromka"] == [-24_360.83, -973.99, -28_943.64]
      assert launcher["land"]["gromka"] == [-24_512.6, -974.72, -28_866.48]
      assert launcher["land"]["iruki"] == [-24_412.31, -974.34, -28_987.58]
      assert launcher["from"]["iruki"] == doc()["routes"]["gromka_room"]["center"]
      assert Launcher.stands("gromka") == {-24_360.83, -973.99, -28_943.64}
      assert Launcher.stands("seminar") == nil
      assert Launcher.flight() == %{ms: 3_000, height: 40.0, spins: 2.3, hitch: %{after_m: 37.5, right_m: 2.0}, fall_damage: false}
      assert labelled?(launcher["provenance"]) and is_binary(launcher["basis"])
      assert {:ok, _} = BezgelorData.Store.get_creature_full(launcher["creature_id"])
      assert {Launcher, _} = Registry.lookup(:creature, launcher["creature_id"]) |> Enum.find(&(elem(&1, 0) == Launcher))
    end

    # Playtest 2026-12-09: Seek-N-Slaughter's Homing Missile, cast by a hazard of faction 691 (not friendly to him),
    # hit him as well as the players. The bosses' hazards are on their side ("owner": the boss's faction).
    test "the bosses' hazards are on their side: they spare the boss" do
      # Its bosses lend their spawned units difficulty and stats (opt-in: no other dungeon sets it).
      for boss <- @bosses, do: assert(spec_for(boss).helpers_inherit, "#{boss} does not set helpers_inherit")

      for boss <- @bosses, %{hazard: %{} = h} <- spec_for(boss).abilities do
        assert h.faction == "owner", "a hazard of #{boss} (#{h.creature}) has faction #{inspect(h.faction)}"
      end
    end

    test "difficulty maps resolve per creature: interrupt armor, spells, cast times, thresholds" do
      assert spec_for(@invulnotron).moo_spell == 76_107 and spec_for(@gromka).moo_spell == 76_204 and spec_for(@iruki).moo_spell == 76_303
      # (-1 is armor that cannot be broken: Invulnotron's outside his casts)
      assert spec_for(@invulnotron).interrupt_armor == -1

      # (the first cast is the Basic one; the Knockdown cast 76101 is not used: a tester's review of reference videos)
      assert get_in(spec_for(@invulnotron).extra, ["cycle", "variants", "1", "spell"]) == 76_164
      assert get_in(spec_for(@invulnotron_vet).extra, ["cycle", "variants", "1", "spell"]) == 81_673
      refute Enum.any?(Map.values(get_in(spec_for(@invulnotron).extra, ["cycle", "variants"])), &(&1["spell"] == 76_101))
      # the casts' lengths are their rows' (30 s, veteran 25 s; Gromka's 35 s; Iruki's 15 s), not the JSON's
      assert SpellRows.cast_ms(76_164) == 30_000 and SpellRows.cast_ms(81_673) == 25_000 and SpellRows.cast_ms(76_201) == 35_000
      refute get_in(spec_for(@invulnotron).extra, ["cycle", "variants", "1", "cast_ms"])
      # after his group's first failure every completed cast kills (designed)
      assert get_in(spec_for(@invulnotron).extra, ["cycle", "after_fail_share"]) == 2.0
      refute get_in(spec_for(@gromka).extra, ["cycle", "after_fail_share"]) || get_in(iruki_extra(), ["cycle", "after_fail_share"])
      # Annihilate, 10 s both times (veteran 20 s), at one of two places; Meteor Fire's circle 0.7 s in, followed to
      # 5.6 s, its meteor landing 2.5 s later and its ground burning for 20 s: the rows'
      assert %{"spell" => 76_328, "spots" => [_, _]} = iruki_extra()["annihilate"]
      assert SpellRows.cast_ms(76_328) == 10_000 and SpellRows.cast_ms(82_235) == 20_000

      assert %{"spell" => 76_269, "damage_spell" => 76_532, "targets" => 5, "cast_after_ms" => 700, "follow_ms" => 5_600, "drop_ms" => 2_500, "field_ms" => 20_000, "tick_ms" => 1_000} =
               Iruki.meteor_timings(iruki_extra()["meteor_fire"])

      # (the two places are about 51 m from where he stands, on either side of him)
      iruki_at = Enum.find(doc()["spawns"], &(&1["id"] == "pa-iruki"))["position"]
      for [x, _, z] <- iruki_extra()["annihilate"]["spots"], do: assert_in_delta(distance({x, 0.0, z}, {Enum.at(iruki_at, 0), 0.0, Enum.at(iruki_at, 2)}), 51.0, 1.0)
      assert get_in(spec_for(@wrathbone).extra, ["ground_and_pound", "armor"]) == 2
      assert get_in(spec_for(@wrathbone_vet).extra, ["ground_and_pound", "armor"]) == 5

      # the tether and the disarm of the later casts (which cast is used when is the fight's, tested below), each
      # with the unit the client's GameFormula 646 / 608 names: the Tether Anchor and the Disarmed Weapon
      assert %{"spell" => 76_109, "hold" => %{"kind" => "anchor", "aura" => 76_110, "creature" => 33_916}} =
               Enum.find(Map.values(get_in(spec_for(@invulnotron).extra, ["cycle", "variants"])), &(&1["spell"] == 76_109))

      assert %{"spell" => 76_111, "hold" => %{"kind" => "weapon", "aura" => 76_112}} =
               Enum.find(Map.values(get_in(spec_for(@invulnotron).extra, ["cycle", "variants"])), &(&1["spell"] == 76_111))

      assert {:ok, %{dataint0: 33_916}} = BezgelorData.Store.get_game_formula(646)
      assert {:ok, %{dataint0: 60_075}} = BezgelorData.Store.get_game_formula(608)
      # the next cast comes when the Moment of Opportunity ends (10 s, 5 s on veteran)
      assert get_in(spec_for(@invulnotron).extra, ["cycle", "repeat_ms"]) == 10_000 and get_in(spec_for(@invulnotron_vet).extra, ["cycle", "repeat_ms"]) == 5_000
      assert Enum.map(spec_for(@invulnotron).phases, & &1.health_below) == [100.0]
      # he stands still for the whole fight
      assert spec_for(@invulnotron).stationary
      assert get_in(spec_for(@invulnotron).extra, ["cycle", "variants", "3", "hold", "away_m"]) == 16.0

      # Gromka's stages and the phases of Iruki and Wrathbone
      assert Enum.map(spec_for(@gromka).phases, &{&1.id, &1.health_below}) == [{1, 100.0}, {2, 66.0}, {3, 33.0}]
      assert spec_for(@wrathbone).phases |> Enum.map(& &1.id) |> Enum.sort() == ["F", "P1", "P2", "P3", "S1", "S2"]

      # veteran only: Disintegrate, Kinetic Lance, Ice Spikes, Demon's Step
      assert "Disintegrate" in names(spec_for(@invulnotron_vet)) and "Disintegrate" not in names(spec_for(@invulnotron))
      assert "Kinetic Lance" in names(spec_for(@super_vet)) and "Kinetic Lance" not in names(spec_for(@super))
      assert "Ice Spikes" in names(spec_for(@icebox_vet)) and "Ice Spikes" not in names(spec_for(@icebox))
      assert "Demon's Step" in names(spec_for(@gromka_vet)) and "Demon's Step" not in names(spec_for(@gromka))
      assert ability(@seek, "Barrage").spell4_id == 76_262 and ability(@seek_vet, "Barrage").spell4_id == 81_647
      assert spec_for(@iruki_vet).extra["meteor_fire"]["spell"] == 76_269 and ability(@wrathbone_vet, "Ground and Pound").spell4_id == 82_381
    end

    # (from full health to 66% he only attacks; Annihilate and what follows it come at 66% and again at 33%)
    test "Iruki's fight changes at 66% and at 33% of his health" do
      assert Enum.map(spec_for(@iruki).phases, & &1.health_below) == [100.0, 66.0, 33.0]
    end

    test "tuning: the archived Jabbithole health, the client's formula at level 50 on veteran, and no damage scale (retail footage at level 10 matches the client's own damage)" do
      for {normal, vet, health, v_health} <- [
            {@invulnotron, @invulnotron_vet, 49_350, 1_200_000},
            {@gromka, @gromka_vet, 65_690, 1_750_000},
            {@iruki, @iruki_vet, 65_690, 1_396_641},
            {@seek, @seek_vet, 105_000, 1_396_641},
            {@icebox, @icebox_vet, 105_000, 1_396_641},
            {@super, @super_vet, 110_000, 1_620_000},
            {@wrathbone, @wrathbone_vet, 130_690, 2_000_000}
          ] do
        assert %{"normal" => %{health: ^health, damage_scale: nil}, "veteran" => %{health: ^v_health}} = spec_for(normal).tuning
        assert spec_for(vet).tuning == spec_for(normal).tuning
      end

      for a <- spec_for(@gromka_vet).abilities, a.hazard, do: assert(a.hazard.damage_scale == nil)
      assert spec_for(@iruki).extra["meteor_fire"]["damage_scale"] == nil
      # What a failed cast costs the group is the cast's own row since the first three bosses read their spell rows:
      # the cycle no longer carries a designed share per boss.
      for id <- [@invulnotron, @gromka, @iruki, @invulnotron_vet, @gromka_vet, @iruki_vet],
          do: assert(get_in(spec_for(id).extra, ["cycle", "fail_share"]) == nil)
    end

    test "Level 1: the exits, the start, no lockout, one boss per phase and the loot tier of a group boss" do
      kinds = Enum.map(doc()["entrances"], & &1["kind"])
      assert "start" in kinds and "open_world_portal" in kinds
      # (no exit portal in the last room: the way out is the Exit Panel of the saucer and the players' own)
      refute "exit_portal" in kinds
      assert doc()["lockout"]["period"] == "none"
      assert {:ok, %{direction: :enter, world_id: 3173}} = BezgelorWorld.Instances.portal(67_845)
      assert {:ok, %{direction: :exit}} = BezgelorWorld.Instances.portal(69_790)

      refute Enum.find(Instances.spawns(doc(), :normal), &(&1.id == "pa-exit")), "an exit portal unit in the last room"
      # (the way out before the first pull is the Exit Panel in the saucer, not a portal in the first room)
      refute Enum.find(Instances.spawns(doc(), :normal), &(&1.id == "pa-exit-start"))

      for id <- @bosses, do: assert(%{tier: :group_boss} = BezgelorWorld.Loot.Profile.for_creature(id, 10), "creature #{id}")

      boss_phase = for s <- Instances.spawns(doc(), :normal), s.role == "boss", do: {s.encounter, s.phase}

      assert boss_phase ==
               [{"invulnotron", 1}, {"gromka", 2}, {"iruki", 3}, {"seek_n_slaughter", 4}, {"icebox", 5}, {"super_invulnotron", 6}, {"wrathbone", 7}]

      assert Instances.phases(doc()) == [0, 1, 2, 3, 4, 5, 6, 7]

      # The group arrives in the saucer of zone 4509 (WL48284); the Start Button stands 6 m in front (WL49626), from the start.
      assert %{"position" => [-29_439.25, -775.67, -29_386.15], "world_location_id" => 48_284} = Enum.find(doc()["entrances"], &(&1["kind"] == "start"))
      assert [%{id: "pa-start-button", creature_id: 68_339, phase: 0, position: {-29_439.25, -776.48, -29_390.1}}, %{id: "pa-exit-console", creature_id: 67_330, phase: 0, position: {-29_439.22, -772.47, -29_375.0}}] =
               Enum.filter(Instances.spawns(doc(), :normal), &(&1.role == "object"))

      # It is created in StandState State0 (3), the model's red look (in Stand it is green).
      button = Enum.find(Instances.spawns(doc(), :normal), &(&1.id == "pa-start-button"))
      assert %{stat_overrides: overrides} = BezgelorWorld.Zone.InstanceHooks.spawn_def(button, 10)
      assert %{stat_id: 12, value: 3} in overrides
      assert Enum.map(Dungeon.order(), &elem(&1, 0)) == Enum.map(doc()["encounters"], & &1["id"])
    end

    # Retest D2 on vm1 (build e16bfc626c, 2026-12-06 22:26): every boss down, "I couldn't leave via the portal after
    # dropping wrathbone". The exit stood on the very spot the map script puts the group for Wrathbone (WL48850), so
    # every player arrived inside the portal; the log has no click on it at all (no [Portal], [Reach] or [Instance]
    # line after the clear), while the start's exit, 18.6 m from where players arrive, was clicked 86 times on
    # production.
    # The group now lands at the Review Zone's entrance (`routes.transfers.arrive`) and the exit appears only when Wrathbone
    # falls, above where the last ready circle was (`routes.transfers.exit`), so nobody arrives inside it.
    test "the Review Zone exit is not where the group lands for Wrathbone, appears only at the end, and takes a player out" do
      [x, y, z] = doc()["routes"]["transfers"]["arrive"]["review"]
      landing = {x / 1, y / 1, z / 1}
      exit = doc()["routes"]["transfers"]["exit"]
      assert %{"creature_id" => 69_790, "entity_type" => 14, "position" => [ex, ey, ez]} = exit
      exit = %{position: {ex / 1, ey / 1, ez / 1}}
      refute Enum.find(Instances.spawns(doc(), :normal), &(&1.id == "pa-exit")), "the exit stands from the start"

      d = distance(exit.position, landing)
      assert d >= 6.0, "the exit stands #{Float.round(d, 2)} m from the Review Zone landing: players arrive inside it"

      # Clicked (ClientActivateUnit) from 4 m: the player's connection is told to use it.
      guid = 7_001
      unit = 9_001
      {px, py, pz} = exit.position
      state = %{zone_id: 3173, player_info: %{guid => %{connection: self(), quests: nil, character: %{name: "Leaver"}}}}
      BezgelorWorld.Zone.PortalPads.activated(state, guid, unit, 69_790, exit.position, {px + 4.0, py, pz})
      assert_receive {:use_portal, ^unit}
      assert {:ok, %{direction: :exit}} = BezgelorWorld.Instances.portal(69_790)
      assert BezgelorWorld.Instances.default_return(3173, %{}).world_id == 51
    end
  end

  defp distance({ax, ay, az}, {bx, by, bz}), do: :math.sqrt((ax - bx) ** 2 + (ay - by) ** 2 + (az - bz) ** 2)

  defp iruki_extra, do: spec_for(@iruki).extra
  defp wrathbone_extra, do: spec_for(@wrathbone).extra

  defp spells_of(%{} = by), do: Map.values(by)
  defp spells_of(nil), do: []
  defp spells_of(id), do: [id]

  defp first_id(%{} = ids), do: ids["normal"] || ids["veteran"]
  defp first_id(id), do: id

  defp walk(enc) do
    (enc["on_aggro"] || []) ++ (enc["on_death"] || []) ++ (enc["on_reset"] || []) ++ Enum.flat_map(enc["phases"], &(&1["on_enter"] || []))
  end

  defp names(spec), do: Enum.map(spec.abilities, & &1.name)

  defp ability(creature_id, name, phases \\ nil) do
    Enum.find(spec_for(creature_id).abilities, &(&1.name == name and (phases == nil or &1.phases == phases)))
  end

  defp spec_for(creature_id) do
    [{_module, spec}] = Registry.lookup(:creature, creature_id) |> Enum.filter(fn {m, _} -> m in [Encounter | modules()] end)
    spec
  end

  # -- the medals --------------------------------------------------------------------------------

  describe "the event's medals (points, like the other dungeons)" do
    defp event(statuses) do
      {e, _} = PublicEvent.new(BezgelorData.PublicEvents.template(667), Definitions.get(667), 0)

      objectives =
        Enum.reduce(statuses, e.objectives, fn {id, status}, acc -> Map.update!(acc, id, &%{&1 | status: status}) end)

      %{e | objectives: objectives}
    end

    @boss_objectives [4342, 4496, 4495, 4497, 4498, 4499, 4346]
    defp done(ids), do: for(id <- ids, do: {id, :succeeded})

    test "the thresholds follow the launch rule: bronze every boss, silver + the 23-minute bonus, gold + no deaths" do
      assert Definitions.get(667).thresholds == [4000, 6500, 10_000]
      assert PublicEvent.medal_points(event(done(@boss_objectives))) == 4000
      assert PublicEvent.medal_points(event(done(@boss_objectives ++ [4960]))) == 6500
      assert PublicEvent.medal_points(event(done(@boss_objectives ++ [4960, 4436]))) == 10_000

      assert PublicEvent.medal_tier(event(done(Enum.drop(@boss_objectives, 1))), 0) == 0
      assert PublicEvent.medal_tier(event(done(@boss_objectives)), 0) == 1
      assert PublicEvent.medal_tier(event(done(@boss_objectives ++ [4960])), 0) == 2
      assert PublicEvent.medal_tier(event(done(@boss_objectives ++ [4960, 4436])), 0) == 3
      # a late clear with no deaths is silver (4000 + 3500): the timer bonus is what gold needs
      assert PublicEvent.medal_tier(event(done(@boss_objectives ++ [4436])), 0) == 2
      # the veteran challenges (500 each) can stand in for a death
      assert PublicEvent.medal_tier(event(done(@boss_objectives ++ [4960] ++ Enum.to_list(4930..4936))), 0) == 3
    end

    test "the definition holds the challenges unless a script fails them; the sequence" do
      d = Definitions.get(667)
      assert d.medal == :points
      assert Enum.sort(d.hold_unless_failed) == Enum.sort([4436, 4437, 4438, 4439, 4487, 4517, 4518, 4519, 4930, 4931, 4933, 4934, 5156])
      # (a gather objective before every boss: the map script opens each, `script_activates`)
      assert d.sequence == [[4341], [4490], [4342], [4493], [4496], [4492], [4495], [4491], [4497], [4494], [4498], [4343], [4499], [4345], [4346]]
      assert d.script_activates == Enum.map(BezgelorWorld.Scripts.ProtogamesAcademy.gathers(), &elem(&1, 0))
      # (counted within the ring on the ground, not the 15 m of the objectives' locations)
      assert d.radii == Map.new(d.script_activates, &{&1, 8.5})
      assert Definitions.get(148).medal == :points and Definitions.get(161).medal == :points
    end
  end

  # -- the zone: shared helpers --------------------------------------------------------------------

  defp spec(creature_id, opts) do
    spec = spec_for(creature_id)
    first = Keyword.get(opts, :first, 150)
    every = Keyword.get(opts, :every, 1_500)
    keep = Keyword.get(opts, :abilities)

    abilities =
      spec.abilities
      |> Enum.filter(&(keep == nil or &1.name in keep))
      |> Enum.with_index()
      |> Enum.map(fn {a, i} -> %{a | index: i, first_ms: first + i * Keyword.get(opts, :stagger, 0), every_ms: every, jitter_ms: 0} end)

    %{spec | abilities: abilities, auto_attack: Keyword.get(opts, :auto_attack, false), stationary: Keyword.get(opts, :stationary, true)}
  end

  # the cycle starts at once and again 150 ms after a phase begins
  # The ServerEntityCommand payloads sent to the test's player so far.
  defp entity_commands(acc \\ []) do
    receive do
      {:sent, :server_entity_command, data, _} -> entity_commands([data | acc])
    after
      0 -> Enum.reverse(acc)
    end
  end

  # A SetRotationFaceUnit to `target` for `guid`: the payload but its clock (bytes 4-7) matches.
  defp face_unit?(<<g::binary-size(4), _::binary-size(4), rest::binary>>, guid, target) do
    <<eg::binary-size(4), _::binary-size(4), erest::binary>> =
      BezgelorProtocol.CreatureMovement.encode(guid, [%{type: :set_rotation_face_unit, unit_id: target, blend: false}])

    g == eg and rest == erest
  end

  defp face_unit?(_data, _guid, _target), do: false

  defp quick(spec) do
    update_in(spec.extra["cycle"], &Map.merge(&1, %{"first_ms" => 150, "gap_ms" => 150, "retry_ms" => 150}))
  end

  defp module_of(creature_id), do: Registry.lookup(:creature, creature_id) |> Enum.find_value(fn {m, _} -> if m in [Encounter | modules()], do: m end)

  defp join(zone, opts) do
    guid = enter(zone, connection(), opts)
    health = Keyword.get(opts, :health, @sturdy)
    :ok = Instance.update_entity(zone, guid, &%{&1 | health: health, max_health: health})
    guid
  end

  defp fight(creature_id, spec, boss_at, player_at, opts \\ []) do
    scripts = [{:map, :all, Spawner, nil}, {:creature, [creature_id], module_of(creature_id), spec}] ++ Keyword.get(opts, :extra, [])
    zone = start_zone(scripts: scripts)
    # (`luck: false`: the player never deflects, for a test that waits for one hit to hurt: ScriptCase.enter/3)
    player = join(zone, position: player_at, health: Keyword.get(opts, :health, @sturdy), luck: Keyword.get(opts, :luck, true))
    Instance.scripts(zone, {:signal_maps, :spawn, {creature_id, boss_at, Keyword.get(opts, :level, 10)}})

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

  defp boss_script(zone, guid), do: Enum.find(script_list(zone), &(&1.owner == guid and boss_module?(&1.module)))
  defp boss_module?(module), do: Module.concat([module]) in [Encounter | modules()]

  defp state_of(zone, guid) do
    {:ok, state} = Instance.scripts(zone, {:state, boss_script(zone, guid).id})
    state
  end

  defp script_name(zone, guid), do: boss_script(zone, guid).name

  defp player_health(zone, player) do
    {:ok, e} = Instance.get_entity(zone, player)
    e.health
  end

  defp armor_of(zone, guid) do
    Instance.get_creature(zone, guid).spawn_def
    |> Map.get(:stat_overrides, [])
    |> Enum.find_value(&if(&1.stat_id == 21, do: &1.value))
  end

  defp untouchable?(zone, guid), do: Instance.get_creature(zone, guid).script_flags |> Map.get(:invulnerable, false)

  # A player's running spell cooldowns (`%{spell4_id => remaining_ms}`), and setting them.
  defp player_cooldowns({zone_id, instance_id}, player) do
    caster = :sys.get_state(Instance.via_tuple(zone_id, instance_id)).player_info[player].caster
    BezgelorWorld.Spell.Caster.remaining_cooldowns(caster, System.monotonic_time(:millisecond))
  end

  defp put_cooldowns({zone_id, instance_id}, player, remaining) do
    :sys.replace_state(Instance.via_tuple(zone_id, instance_id), fn state ->
      update_in(state.player_info[player].caster, &BezgelorWorld.Spell.Caster.with_cooldowns(&1, remaining, System.monotonic_time(:millisecond)))
    end)
  end

  # The unit a player's Tether is measured from, or nil.
  defp player_auras({zone_id, instance_id}, player), do: :sys.get_state(Instance.via_tuple(zone_id, instance_id)).player_info[player][:auras] || %{}
  # The crowd-control states on a player (CCState ids: 8 Knockdown, 20 Tether, 24 Subdue).
  # The crowd-control states on the player: auras without one (the tether's line, 47447, a visual) are not counted.
  defp cc_states(zone, player), do: for({_, %{cc_state: cc}} <- player_auras(zone, player), is_integer(cc), uniq: true, do: cc)

  # The tether's line on the player: the anchor's cast of "CC - Tether - Beam - Default Tether CC Visual" (47447).
  defp tether_lines(zone, player, anchor),
    do: for({_, %{spell4_id: 47_447, caster_guid: ^anchor} = a} <- player_auras(zone, player), do: a)

  defp tethered_to(zone, player) do
    case BezgelorWorld.Spell.Tether.active(player_auras(zone, player), System.monotonic_time(:millisecond)) do
      %{anchor_id: anchor} -> anchor
      nil -> nil
    end
  end

  defp casts(zone), do: actions(zone) |> Enum.map(fn {_, a} -> cast_spell(a) end) |> Enum.reject(&is_nil/1)
  defp cast_spell({:cast, :self, spell, _}), do: spell
  defp cast_spell({:cast, :self, spell, _, _}), do: spell
  defp cast_spell(_), do: nil
  defp aura_ids(zone, guid), do: for({_, a} <- Map.get(Instance.get_creature(zone, guid), :auras) || %{}, do: a.spell4_id)
  defp casts_at_spawned(zone), do: for({_, cast} <- actions(zone), {:spawned, _} <- [elem_or(cast, 1)], match?({:cast, _, _, _}, cast) or match?({:cast, _, _, _, _}, cast), do: elem(cast, 2))

  defp elem_or(tuple, i) when is_tuple(tuple) and tuple_size(tuple) > i, do: elem(tuple, i)
  defp elem_or(_, _), do: nil
  # Gromka's totems' flame: each totem's one held cast (`repeat_ms`), and any other cast of it
  defp flames_held(zone), do: Enum.count(actions(zone), &match?({_, {:cast, guid, 76_209, nil, [repeat_ms: 500]}} when is_integer(guid), &1))
  defp flames_cast(zone), do: Enum.count(actions(zone), &match?({_, {:cast, _, 76_209, _}}, &1))
  # (one id per creature a spawn action makes: a count, or a list of places)
  defp spawned_ids(zone) do
    for {_, {:spawn, id, where, opts}} <- actions(zone), _ <- 1..if(is_list(where), do: length(where), else: Keyword.get(opts, :count, 1)), do: id
  end

  defp capture_events(types \\ ~w(phase defeated reset enrage mechanic)a) do
    id = "protogames-#{System.unique_integer([:positive])}"
    test = self()

    :telemetry.attach_many(
      id,
      for(t <- types, do: [:bezgelor, :encounter, t]),
      fn event, _m, meta, _ -> send(test, {:encounter_event, List.last(event), meta}) end,
      nil
    )

    on_exit(fn -> :telemetry.detach(id) end)
  end

  # Every creature spell that executes (proxies included), as `{:creature_spell, spell4_id, hit_guids}`.
  defp capture_creature_spells do
    id = "protogames-spells-#{System.unique_integer([:positive])}"
    test = self()

    :telemetry.attach(
      id,
      [:bezgelor, :script, :creature_spell],
      fn _event, _m, %{spell4_id: spell, hit: hit}, _ -> send(test, {:creature_spell, spell, hit}) end,
      nil
    )

    on_exit(fn -> :telemetry.detach(id) end)
    id
  end

  # Super-Invulnotron in a room about {0, 0, 0}: a square of 40 m (`extra.room`), his quadrant pillars 25 m along each
  # axis from its middle and the last in it (`extra.pillars`); with the scripts of his pillar and his Botherbots; pulled
  # by a player 30 m off. Returns the zone, player and boss. `bots_speed:` the Botherbots' speed; `first_ms:` when the
  # first come, by the clock (default: not in the test; `:data` for the data's own rule); `moo_ms:` his Moment of Opportunity's length;
  # `extra:` more of his `extra` (the safety net's times).
  defp super_fight(opts \\ []) do
    spec = spec(@super, abilities: [], stationary: Keyword.get(opts, :stationary, true))
    room = %{"points" => [[40.0, 40.0], [-40.0, 40.0], [-40.0, -40.0], [40.0, -40.0]], "y" => 0.0}
    pillars = %{"quadrants" => Map.new(@super_quadrants), "middle" => [0.0, 0.0]}

    spec =
      update_in(spec.extra, fn extra ->
        extra
        |> Map.put("room", room)
        |> Map.put("pillars", pillars)
        |> then(&if(is_integer(opts[:moo_ms]), do: Map.put(&1, "moo_ms", opts[:moo_ms]), else: &1))
        |> update_in(["bots"], &Map.put(&1, "speed", Keyword.get(opts, :bots_speed, &1["speed"])))
        |> update_in(["bots"], &Map.merge(&1, Keyword.get(opts, :bots, %{})))
        |> update_in(["bots"], fn bots ->
          case Keyword.get(opts, :first_ms, 600_000) do
            :data -> bots
            ms -> Map.merge(bots, %{"first_ms" => ms, "first_below" => nil})
          end
        end)
        |> Map.merge(Keyword.get(opts, :extra, %{}))
      end)

    extra = [
      {:creature, [68_062], module_of(68_062), spec_for(68_062)},
      {:creature, [68_062], Generator, nil},
      {:creature, [68_101], module_of(68_101), spec_for(68_101)},
      {:creature, [68_101], Botherbot, nil}
    ]

    fight(@super, spec, {0.0, 0.0, 0.0}, {30.0, 0.0, 0.0}, extra: extra) |> pull()
  end

  defp pillars(zone), do: for(c <- creatures_of(zone, 68_062, {0.0, 0.0, 0.0}, 100.0), c.entity.health > 0, do: c)
  defp botherbots(zone), do: for(c <- creatures_of(zone, 68_101, {0.0, 0.0, 0.0}, 100.0), c.entity.health > 0, do: c)
  defp flat_distance({ax, _, az}, {bx, _, bz}), do: :math.sqrt((ax - bx) ** 2 + (az - bz) ** 2)

  # His health to `pct`: his shield comes, with one pillar. Returns the pillar.
  defp super_shielded(zone, player, guid, pct \\ 60), do: hd(super_shielded_with(zone, player, guid, pct, 1))

  # His health to `pct`: his shield comes, with `n` pillars, each with his line to it. Returns them.
  defp super_shielded_with(zone, player, guid, pct, n) do
    health_pct(zone, guid, player, pct)
    assert eventually(fn -> untouchable?(zone, guid) end, 3_000), "no shield at #{pct}%: #{inspect(script_errors(zone), limit: 3)}"
    assert eventually(fn -> length(pillars(zone)) == n end, 3_000), "not #{n} pillars: #{length(pillars(zone))}"
    for p <- pillars(zone), do: assert(eventually(fn -> 79_016 in aura_ids(zone, p.entity.guid) end, 2_000), "no line from him to a pillar")
    pillars(zone)
  end

  # Whether `spell` executes with `guid` among the units it hit within `ms` (`capture_creature_spells/0`).
  defp hits?(spell, guid, ms), do: hits_by?(spell, guid, System.monotonic_time(:millisecond) + ms)

  defp hits_by?(spell, guid, deadline) do
    receive do
      {:creature_spell, ^spell, hit} -> if guid in hit, do: true, else: hits_by?(spell, guid, deadline)
    after
      max(deadline - System.monotonic_time(:millisecond), 0) -> false
    end
  end

  # Keeps a creature at `at` for `ms` (a Botherbot runs about; a boss chases). Its run is taken away each time too: where
  # a creature is follows its run while it has one, not its position.
  defp hold(zone, guid, at, ms) do
    for _ <- 1..div(ms, 100) do
      :ok = Instance.update_creature(zone, guid, fn c -> %{c | entity: %{c.entity | position: at}} |> Map.put(:move, nil) end)
      Process.sleep(100)
    end
  end

  # -- Invulnotron ---------------------------------------------------------------------------------

  # Tests tagged `:to_build` state a mechanic of the live dungeon that a tester confirmed against reference videos
  # (a `guess` whose basis is that review, until a recording is cited) and that the scripts do not do yet. They fail
  # until it is built; `mix test --exclude to_build` runs the rest. What is not known (a count, a place, a cast
  # time) is left out of them and named in a comment.

  describe "Invulnotron" do
    # His fight with the data's own `auto_attack` (the `spec/2` helper's default is no swings, so no other test saw
    # him swing) and with an attack for his model. His Creature2 rows name no model info, so `true` lets him swing with
    # the attack of the model his appearance draws (`creature_display_attacks.json`, an extracted table). Where the
    # table is absent or gives his model none, the test gives it one (BattleBot's, 4535), so that it does not pass
    # for want of a spell to swing with. `first_ms`: when his first cast begins. Returns his swings so far as a fun.
    defp invulnotron_swings(first_ms) do
      {:ok, row} = BezgelorData.Store.get(:creatures, @invulnotron)
      display = BezgelorData.Store.display_info_for_group(row.display_group_id)
      table = :bezgelor_data_creature_display_attacks

      unless (BezgelorData.Store.get_display_auto_attack(display) || 0) > 0 do
        before = :ets.lookup(table, display)
        :ets.insert(table, {display, %{ID: display, family: "BattleBot", spell4Id: 4_535}})
        on_exit(fn -> if before == [], do: :ets.delete(table, display), else: :ets.insert(table, before) end)
      end

      spec = spec(@invulnotron, abilities: [], auto_attack: spec_for(@invulnotron).auto_attack) |> quick()
      spec = update_in(spec.extra["cycle"], &Map.merge(&1, %{"first_ms" => first_ms, "repeat_ms" => 300}))
      {zone, player, guid} = fight(@invulnotron, spec, {0.0, 0.0, 0.0}, {4.0, 0.0, 0.0}) |> pull()
      {zone, player, guid, fn -> Map.get(Instance.get_creature(zone, guid), :swing, 0) end}
    end

    test "normal: his data turns his swings off; veteran keeps the client's own veteran swings" do
      assert spec_for(@invulnotron).auto_attack == false, "normal Invulnotron auto-attacks: #{inspect(spec_for(@invulnotron).auto_attack)}"
      assert spec_for(@invulnotron_vet).auto_attack == [80_564, 80_565]
      # (no ability of his is cast at his target, so turning the swings off gives him no `engage_range`)
      assert BezgelorWorld.Script.EncounterSpec.engage_range(spec_for(@invulnotron)) == nil
    end

    test "he never swings while his shield is up: not in his first cast, nor in a later one once its tether has landed" do
      {zone, player, guid, swings} = invulnotron_swings(150)
      assert eventually(fn -> untouchable?(zone, guid) end, 4_000), "no shield"
      # (counted from the shield: on a build where he swings, one swing may come in the 150 ms before the cast)
      shielded = swings.()
      refute eventually(fn -> swings.() > shielded end, 3_000), "he swung at the player 4 m from him during his first cast"

      # The next cast throws the player back and tethers them; they walk back to him.
      trigger(zone, script_name(zone, guid), :on_interrupted, [[state_of(zone, guid).cycle.spell]])
      refute untouchable?(zone, guid)
      assert eventually(fn -> untouchable?(zone, guid) and tethered_to(zone, player) != nil end, 6_000), "no second cast with its tether"
      :ok = Instance.update_entity(zone, player, &%{&1 | position: {4.0, 0.0, 0.0}})
      tethered = swings.()
      refute eventually(fn -> swings.() > tethered end, 4_000), "he swung at the player 4 m from him while shielded, his tether landed"
      assert swings.() == 0, "he swung between his casts"
      refute Map.has_key?(Instance.get_creature(zone, guid).script_flags, :engage_range)
      assert script_errors(zone) == []
    end

    # Disintegrate's square is 80 m wide and 4 m long: it reaches 40 m to either side, so his `cast_range` is 40 m, not
    # 4. That is only whom he keeps in the fight: he never walks, and his swings keep their own reach.
    test "veteran: a player in reach of his Disintegrate stays in the fight; he stands still and swings at who is beside him" do
      spec = spec(@invulnotron_vet, abilities: ["Disintegrate"], first: 60_000, auto_attack: spec_for(@invulnotron_vet).auto_attack) |> quick()
      assert_in_delta BezgelorWorld.Script.EncounterSpec.cast_range(spec), 40.05, 0.01
      spec = update_in(spec.extra["cycle"], &Map.put(&1, "repeat_ms", 60_000))
      {zone, tank, guid} = fight(@invulnotron_vet, spec, {0.0, 0.0, 0.0}, {4.0, 0.0, 0.0}) |> pull()
      [aside, away] = for {id, x} <- [{7_102, 30.0}, {7_103, 60.0}], do: join(zone, id: id, position: {x, 0.0, 0.0})

      assert eventually(fn -> untouchable?(zone, guid) end, 4_000), "no shield"
      trigger(zone, script_name(zone, guid), :on_interrupted, [[state_of(zone, guid).cycle.spell]])
      # (his shield is down)
      for {player, n} <- [{aside, 1}, {away, 1}, {tank, 100}], do: {:ok, :damaged, _} = damage(zone, guid, player, n)

      # (the cast throws the players back; they stand in their places again from then on)
      place = fn -> for {player, x} <- [{tank, 4.0}, {aside, 30.0}, {away, 60.0}], do: Instance.update_entity(zone, player, &%{&1 | position: {x, 0.0, 0.0}}) end
      threat = fn -> Instance.get_creature(zone, guid).ai.threat_table end
      swings = fn -> Map.get(Instance.get_creature(zone, guid), :swing, 0) end

      # (who has hit him within 10 s stays wherever they stand)
      for _ <- 1..13 do
        place.()
        Process.sleep(1_000)
      end

      assert swings.() >= 3, "he swung #{swings.()} times in 13 s at the player 4 m from him"
      assert Instance.get_creature(zone, guid).ai.target_guid == tank
      refute is_map_key(threat.(), away), "the player at 60 m stays"
      assert is_map_key(threat.(), aside), "the player at 30 m was dropped"
      assert Instance.get_creature(zone, guid).entity.position == {0.0, 0.0, 0.0}, "he left his place"
    end

    # The beam is a spell without an end (81694): a unit stands where the player stood, warns for 3 s, and its beam burns who is in
    # it until the unit goes.
    test "veteran: Disintegrate burns who stands in its beam, no more once they have stepped out of it, and the beam goes" do
      spec = spec(@invulnotron_vet, abilities: ["Disintegrate"], first: 150, every: 60_000) |> quick()
      spec = update_in(spec.extra["cycle"], &Map.merge(&1, %{"first_ms" => 60_000, "repeat_ms" => 60_000}))
      {zone, player, _guid} = fight(@invulnotron_vet, %{spec | auto_attack: false}, {0.0, 0.0, 0.0}, {12.0, 0.0, 0.0}, level: 50) |> pull()
      beams = fn -> length(creatures_of(zone, 56_572, {12.0, 0.0, 0.0}, 5.0)) end
      assert eventually(fn -> beams.() == 1 end, 3_000), "no beam where the player stood"
      full = player_health(zone, player)
      assert eventually(fn -> player_health(zone, player) < full end, 5_000), "the beam burns nobody"

      # (50 m away: the beam reaches 40 m to either side of its unit)
      :ok = Instance.update_entity(zone, player, &%{&1 | position: {12.0, 0.0, 50.0}})
      Process.sleep(700)
      left_with = player_health(zone, player)
      Process.sleep(1_500)
      assert player_health(zone, player) >= left_with, "burned outside of the beam"
      assert beams.() == 1, "the beam was over before it could be left"
      assert eventually(fn -> beams.() == 0 end, 8_000), "the beam stays"
    end

    # Its fire is a spell without an end (Hellfire 82114, a 7 m circle): it lies until the next one is thrown.
    test "veteran: the fire of Gromka's Demon's Step burns who stands in it again and again, nobody outside, and goes" do
      assert [%{every_ms: 30_000, hazard: %{linger_ms: 30_000}}] = for(a <- spec_for(@gromka_vet).abilities, a.name == "Demon's Step", do: a)

      spec = spec(@gromka_vet, abilities: ["Demon's Step"], first: 150, every: 60_000) |> quick()
      spec = update_in(spec.extra["cycle"], &Map.put(&1, "first_ms", 60_000))
      spec = %{spec | abilities: for(a <- spec.abilities, do: %{a | phases: nil, hazard: %{a.hazard | linger_ms: 9_000}})}
      {zone, player, gromka} = fight(@gromka_vet, spec, {0.0, 0.0, 0.0}, {12.0, 0.0, 0.0}, level: 50, luck: false) |> pull()
      fires = fn -> length(creatures_of(zone, 56_572, {12.0, 0.0, 0.0}, 5.0)) end
      stand = fn who, x -> :ok = Instance.update_entity(zone, who, &%{&1 | position: {x, 0.0, 0.0}}) end
      assert eventually(fn -> fires.() == 1 end, 3_000), "no fire where the player stood"
      full = player_health(zone, player)
      assert eventually(fn -> player_health(zone, player) < full end, 5_000), "it hurts nobody"

      # (past the landing, and what throws the player about with it)
      Process.sleep(1_200)
      late = join(zone, id: 7_104, position: {60.0, 0.0, 0.0}, luck: false)
      {:ok, :damaged, _} = damage(zone, gromka, late, 1)
      Process.sleep(1_200)
      assert player_health(zone, late) == @sturdy, "burned 48 m from the fire"

      # (the fire burns every second: two times at least in 2.6 s)
      stand.(late, 12.0)
      assert eventually(fn -> player_health(zone, late) < @sturdy end, 1_600), "the fire burns nobody who walks in"
      once = player_health(zone, late)
      assert eventually(fn -> player_health(zone, late) < once end, 1_600), "it burned once only"

      stand.(late, 60.0)
      Process.sleep(300)
      left_with = player_health(zone, late)
      Process.sleep(1_500)
      assert player_health(zone, late) >= left_with, "burned outside of the fire"
      assert eventually(fn -> fires.() == 0 end, 8_000), "the fire stays"
      assert script_errors(zone) == []
    end

    test "he does not swing before his first cast" do
      {zone, _player, guid, swings} = invulnotron_swings(60_000)
      refute eventually(fn -> swings.() > 0 end, 4_000), "he swung at the player 4 m from him before his first cast"
      refute untouchable?(zone, guid)
    end

    test "he never turns to his target: no face-unit command when pulled or while casting (fixed_facing)" do
      capture_events()
      spec = quick(spec(@invulnotron, abilities: []))
      assert spec.fixed_facing
      {zone, player, guid} = fight(@invulnotron, spec, {0.0, 0.0, 0.0}, {4.0, 0.0, 0.0}) |> pull()
      assert Instance.get_creature(zone, guid).script_flags.fixed_facing
      assert eventually(fn -> 76_164 in casts(zone) end, 4_000)
      refute Enum.any?(entity_commands(), &face_unit?(&1, guid, player))

      # Control: the same pull without the flag turns him to the player (the check can see a turn); his cast later,
      # as a Shield and Destroy holds the facing it begins with (`hold_facing`).
      control = %{spec | fixed_facing: false} |> update_in([Access.key(:extra), "cycle"], &Map.put(&1, "first_ms", 60_000))
      {_zone, player, guid} = fight(@invulnotron, control, {0.0, 0.0, 0.0}, {4.0, 0.0, 0.0}) |> pull()
      assert eventually(fn -> Enum.any?(entity_commands(), &face_unit?(&1, guid, player)) end, 4_000)
    end

    # (the Basic cast's rows: Shielded 76103 at once, its 3 points of interrupt armor 1 s later, delayTime 1000)
    test "pulled: he shields himself and casts Shield and Destroy through the spell pipeline; its 3 points of interrupt armor open 1 s later" do
      capture_events()
      spec = quick(spec(@invulnotron, abilities: []))
      {zone, player, guid} = fight(@invulnotron, spec, {0.0, 0.0, 0.0}, {4.0, 0.0, 0.0}) |> pull()
      assert armor_of(zone, guid) == -1
      assert Instance.get_creature(zone, guid).script_flags.moo_spell == 76_107

      assert eventually(fn -> 76_164 in casts(zone) end, 4_000), "Shield and Destroy: #{inspect(casts(zone))}"
      assert untouchable?(zone, guid)
      assert armor_of(zone, guid) == -1, "the armor opened with the cast"
      assert match?({:error, _}, damage(zone, guid, player, 1)), "untouchable while the shield is up"
      assert eventually(fn -> armor_of(zone, guid) == 3 end, 1_500), "no armor 1 s into the cast"
      await_spell_start(76_164)
      assert %{cycle: %{spell: 76_164}} = state_of(zone, guid)
    end

    # (each Shield and Destroy proxies "IA Cycle - Reset Cooldowns" 76329 on him as it begins; its CooldownReset row,
    # effect 108, lands on the players its 200 m round area takes)
    test "his cast resets the group's running cooldowns as it begins" do
      spec = quick(spec(@invulnotron, abilities: []))
      {zone, player, guid} = fight(@invulnotron, spec, {0.0, 0.0, 0.0}, {4.0, 0.0, 0.0})
      far = System.monotonic_time(:millisecond) + 600_000
      server = Instance.via_tuple(elem(zone, 0), elem(zone, 1))
      cooldowns = fn -> get_in(:sys.get_state(server), [Access.key(:player_info), player, Access.key(:caster), Access.key(:cooldowns)]) end

      :sys.replace_state(server, fn state ->
        update_in(state, [Access.key(:player_info), player, Access.key(:caster), Access.key(:cooldowns)], &Map.put(&1, 23_161, far))
      end)

      assert %{23_161 => ^far} = cooldowns.()
      pull({zone, player, guid})
      assert eventually(fn -> 76_164 in casts(zone) end, 4_000)
      assert eventually(fn -> not Map.has_key?(cooldowns.(), 23_161) end, 2_000), "the cooldown still runs: #{inspect(cooldowns.())}"
    end

    test "an interrupt that gets through stops the cast: the shield is down, no armor, he can be hurt" do
      capture_events()
      spec = quick(spec(@invulnotron, abilities: []))
      {zone, player, guid} = fight(@invulnotron, spec, {0.0, 0.0, 0.0}, {4.0, 0.0, 0.0}) |> pull()
      assert eventually(fn -> 76_164 in casts(zone) end, 4_000)

      trigger(zone, script_name(zone, guid), :on_interrupted, [[76_164]])
      assert armor_of(zone, guid) == -1
      refute untouchable?(zone, guid)
      assert state_of(zone, guid).cycle == nil
      assert_receive {:encounter_event, :mechanic, %{name: "Invulnotron", mechanic: "shield", outcome: "interrupted"}}, 2_000
      assert {:ok, :damaged, _} = damage(zone, guid, player, 1)

      # the cast that completes after an interrupt does nothing
      before = player_health(zone, player)
      trigger(zone, script_name(zone, guid), :on_timer, [:cycle_end, nil])
      assert player_health(zone, player) == before
    end

    # (the cast's Damage row: half of each player's maximum health, parameterType 7; its last phase's ForcedMove throws
    # them 20 m. The kill after a failure is designed: `after_fail_share`.)
    test "a cast that completes takes half of everyone's health and throws them back; after that first failure a completed cast kills; the map script hears of it" do
      capture_events()
      spec = quick(spec(@invulnotron, abilities: []))
      {zone, player, guid} = fight(@invulnotron, spec, {0.0, 0.0, 0.0}, {4.0, 0.0, 0.0}) |> pull()
      other = join(zone, id: 7_702, position: {6.0, 0.0, 0.0})
      assert eventually(fn -> 76_164 in casts(zone) end, 4_000)
      full = player_health(zone, player)

      trigger(zone, script_name(zone, guid), :on_timer, [:cycle_end, nil])
      assert_action(zone, {:signal, :map, "shield_failed", %{"boss" => "invulnotron"}})
      assert_receive {:encounter_event, :mechanic, %{mechanic: "shield", outcome: "failed"}}, 2_000
      assert eventually(fn -> player_health(zone, player) < full end, 3_000)
      assert_in_delta player_health(zone, player), full / 2, 1
      assert player_health(zone, other) > 0
      assert_action(zone, {:push, ^player, {24.0, _, _}, flight: %{ms: 1_500, height: 10.0}})

      trigger(zone, script_name(zone, guid), :on_timer, [:cycle_begin, nil])
      trigger(zone, script_name(zone, guid), :on_timer, [:cycle_end, nil])
      assert eventually(fn -> player_health(zone, player) <= 0 and player_health(zone, other) <= 0 end, 3_000), "the completed cast after a failure did not kill everyone"
    end

    # GitHub #1039
    defp pushed(zone), do: for({_, {:push, who, _, _}} <- actions(zone), do: who)

    test "a cast that completes does not throw a player in Void Slip's Void" do
      spec = quick(spec(@invulnotron, abilities: []))
      {zone, player, guid} = fight(@invulnotron, spec, {0.0, 0.0, 0.0}, {4.0, 0.0, 0.0}) |> pull()
      slipped = join(zone, id: 7_702, position: {6.0, 0.0, 0.0})
      assert eventually(fn -> 76_164 in casts(zone) end, 4_000)

      in_the_void? = slip_into_void(zone, slipped)
      trigger(zone, script_name(zone, guid), :on_timer, [:cycle_end, nil])
      assert in_the_void?.()
      assert pushed(zone) == [player]
      assert script_errors(zone) == []
    end

    test "a cast that begins with a throw neither throws nor tethers a player in Void Slip's Void" do
      spec = quick(spec(@invulnotron, abilities: []))
      {zone, player, guid} = fight(@invulnotron, spec, {0.0, 0.0, 0.0}, {4.0, 0.0, 0.0}) |> pull()
      slipped = join(zone, id: 7_702, position: {6.0, 0.0, 0.0})
      assert eventually(fn -> 76_164 in casts(zone) end, 4_000)
      trigger(zone, script_name(zone, guid), :on_interrupted, [[76_164]])

      in_the_void? = slip_into_void(zone, slipped)
      trigger(zone, script_name(zone, guid), :on_timer, [:cycle_begin, nil])
      assert in_the_void?.()
      assert pushed(zone) == [player]

      # (who is tethered as they land was settled with the throw: this holds after the Void too)
      assert_action(zone, {:apply_aura, ^player, 76_110, :self, _})
      assert Map.keys(state_of(zone, guid).holds) == [player]
      assert script_errors(zone) == []
    end

    test "every later cast begins when the Moment of Opportunity ends, whatever his health, and pushes the group back; above a third of his health it tethers, and the tether does not end by itself" do
      capture_events()
      spec = quick(spec(@invulnotron, abilities: []))
      {zone, player, guid} = fight(@invulnotron, spec, {0.0, 0.0, 0.0}, {4.0, 0.0, 0.0}) |> pull()
      assert eventually(fn -> 76_164 in casts(zone) end, 4_000)
      trigger(zone, script_name(zone, guid), :on_interrupted, [[76_164]])
      refute untouchable?(zone, guid)
      # (40% of his health: no cast comes of the health itself, and it is still the tether, not the disarm)
      health_pct(zone, guid, player, 40)

      # The next cast comes when the 10 s Moment of Opportunity (76107) is over.
      # It opens with the pushback (its ForcedMove row: 20 m in 1.5 s, 10 m high): the player, 4 m from him, is thrown
      # further off, and is tethered (76110). Its shield comes 0.5 s in and its armor 1 s after that (Shielded's rows).
      assert eventually(fn -> 76_109 in casts(zone) end, 13_000), "no second cast"
      assert_action(zone, {:push, ^player, {24.0, _, _}, flight: %{ms: 1_500, height: 10.0}})
      assert eventually(fn -> untouchable?(zone, guid) end, 1_000)
      assert eventually(fn -> armor_of(zone, guid) == 3 end, 1_500)
      # When the player lands a Tether Anchor (33916) stands there, and he casts the tether (76110) at them from
      # it, as a proxy of his cast: the anchor is the unit the tether is measured from. They are not knocked
      # down (76102): they move again at once.
      assert_action(zone, {:apply_aura, ^player, 76_110, :self, origin: {:spawned, {:hold, ^player}}, parent: 76_109})
      refute Enum.any?(actions(zone), &match?({_, {:apply_aura, ^player, 76_102, _}}, &1)), "knocked down on landing"
      refute Enum.any?(actions(zone), &(match?({_, {:apply_aura, ^player, 76_112, _}}, &1) or match?({_, {:apply_aura, ^player, 76_112, _, _}}, &1))), "disarmed above a third of his health"
      {:ok, %{position: {x, _, z}}} = Instance.get_entity(zone, player)
      assert :math.sqrt(x * x + z * z) > 4.5, "not pushed back"
      assert [anchor] = eventually(fn -> with [] <- creatures_of(zone, 33_916, {24.0, 0.0, 0.0}, 1.0), do: nil end, 3_000)
      assert tethered_to(zone, player) == anchor.entity.guid
      assert Enum.sort(cc_states(zone, player)) == [20]
      # The anchor draws the line to the player (Zone.TetherAnchors.beam_spell/0).
      assert eventually(fn -> match?([_], tether_lines(zone, player, anchor.entity.guid)) end, 2_000), "no tether line"
      # Nothing takes the tether off while the cast runs: the player has to break it. An interrupt does not either.
      Process.sleep(3_000)
      trigger(zone, script_name(zone, guid), :on_interrupted, [[76_109]])
      Process.sleep(1_000)
      refute Enum.any?(actions(zone), &match?({_, {:remove_aura, ^player, 76_110}}, &1)), "the tether ended by itself"
      assert tethered_to(zone, player) == anchor.entity.guid

      # The player destroys the anchor: the tether ends and the anchor goes.
      {:ok, _, _} = damage(zone, anchor.entity.guid, player, anchor.entity.max_health)
      assert_action(zone, {:remove_aura, ^player, 76_110})
      assert_receive {:encounter_event, :mechanic, %{name: "Invulnotron", mechanic: "tether", outcome: "broken"}}, 2_000
      assert eventually(fn -> tethered_to(zone, player) == nil end, 2_000), "still tethered with the anchor gone"
      assert eventually(fn -> tether_lines(zone, player, anchor.entity.guid) == [] end, 2_000), "the line outlived the tether"
      assert eventually(fn -> creatures_of(zone, 33_916, {24.0, 0.0, 0.0}, 1.0) == [] end, 2_000)
      assert script_errors(zone) == []
    end

    test "the cast that throws ends every cooldown of each player it hits too" do
      spec = quick(spec(@invulnotron, abilities: []))
      {zone, player, guid} = fight(@invulnotron, spec, {0.0, 0.0, 0.0}, {4.0, 0.0, 0.0}) |> pull()
      assert eventually(fn -> 76_164 in casts(zone) end, 4_000)
      trigger(zone, script_name(zone, guid), :on_interrupted, [[76_164]])
      # (an interrupt of 30 s and a spell of 2 min, both just used)
      put_cooldowns(zone, player, %{19_190 => 30_000, 23_276 => 120_000})
      assert eventually(fn -> 76_109 in casts(zone) end, 13_000), "no second cast"
      assert_action(zone, {:push, ^player, _, _})
      assert eventually(fn -> player_cooldowns(zone, player) == %{} end, 2_000), "the cooldowns still run: #{inspect(player_cooldowns(zone, player))}"
      assert script_errors(zone) == []
    end

    # ("a third" is the tester's estimate)
    test "below about a third of his health the pushback disarms and does not tether, and the weapon does not come back by itself" do
      capture_events()
      spec = quick(spec(@invulnotron, abilities: []))
      {zone, player, guid} = fight(@invulnotron, spec, {0.0, 0.0, 0.0}, {4.0, 0.0, 0.0}) |> pull()
      assert eventually(fn -> 76_164 in casts(zone) end, 4_000)
      trigger(zone, script_name(zone, guid), :on_interrupted, [[76_164]])
      health_pct(zone, guid, player, 30)

      assert eventually(fn -> Enum.any?(actions(zone), &match?({_, {:apply_aura, ^player, 76_112, :self, parent: 76_111, subdue_at: _}}, &1)) end, 13_000), "no disarm"
      assert 76_111 in casts(zone)
      refute Enum.any?(actions(zone), &(match?({_, {:apply_aura, ^player, 76_110, _}}, &1) or match?({_, {:apply_aura, ^player, 76_110, _, _}}, &1))), "tethered below a third of his health"
      # The Disarmed Weapon (60075) lies 16 m from where the player landed (24 m from him), in any direction.
      assert [weapon] = eventually(fn -> with [] <- creatures_of(zone, 60_075, {24.0, 0.0, 0.0}, 17.0), do: nil end, 3_000)
      {wx, _, wz} = weapon.entity.position
      assert_in_delta :math.sqrt((wx - 24.0) * (wx - 24.0) + wz * wz), 16.0, 0.01
      assert match?({:error, _}, damage(zone, weapon.entity.guid, player, 1)), "the weapon can be destroyed"
      assert eventually(fn -> Enum.sort(cc_states(zone, player)) == [24] end, 2_000), "not subdued alone: #{inspect(cc_states(zone, player))}"
      Process.sleep(5_000)
      refute Enum.any?(actions(zone), &match?({_, {:remove_aura, ^player, 76_112}}, &1)), "the weapon came back by itself"

      # The player walks to the weapon: armed again, and the weapon is gone.
      Instance.player_moved(zone, player, {wx, 0.0, wz - 1.0}, {0.0, 0.0, 0.0})
      assert_action(zone, {:remove_aura, ^player, 76_112})
      assert_receive {:encounter_event, :mechanic, %{name: "Invulnotron", mechanic: "disarm", outcome: "broken"}}, 2_000
      assert eventually(fn -> 24 not in cc_states(zone, player) end, 2_000), "still subdued with the weapon in hand"
      assert eventually(fn -> creatures_of(zone, 60_075, {24.0, 0.0, 0.0}, 17.0) == [] end, 2_000)
      assert script_errors(zone) == []
    end

    test "the first cast of a fight neither throws nor holds anyone; a wipe ends what held a player" do
      spec = quick(spec(@invulnotron, abilities: []))
      {zone, player, guid} = fight(@invulnotron, spec, {0.0, 0.0, 0.0}, {4.0, 0.0, 0.0}) |> pull()
      assert eventually(fn -> 76_164 in casts(zone) end, 4_000)
      Process.sleep(400)
      refute Enum.any?(actions(zone), &match?({_, {:push, _, _, _}}, &1)), "the first cast throws the group"
      refute Enum.any?(actions(zone), &(match?({_, {:apply_aura, _, _, _}}, &1) or match?({_, {:apply_aura, _, _, _, _}}, &1))), "the first cast puts an effect on a player"

      # (a later cast above a third of his health: the tether; then the fight ends)
      trigger(zone, script_name(zone, guid), :on_interrupted, [[76_164]])
      trigger(zone, script_name(zone, guid), :on_timer, [:cycle_begin, nil])
      assert_action(zone, {:apply_aura, ^player, 76_110, :self, _})
      assert eventually(fn -> creatures_of(zone, 33_916, {24.0, 0.0, 0.0}, 1.0) != [] end, 3_000)
      trigger(zone, script_name(zone, guid), :on_evade, [])
      assert_action(zone, {:remove_aura, ^player, 76_110})
      assert eventually(fn -> creatures_of(zone, 33_916, {24.0, 0.0, 0.0}, 1.0) == [] end, 2_000)
      assert state_of(zone, guid).holds == %{}
    end

    # The rows of his Moment of Opportunity (76107) are gated by the Difficulty prerequisite (type 143): Vulnerability
    # for 10 s under value 0 (normal, prerequisite 14409) and for 5 s under value 1 (veteran, 14893). Before the
    # server knew the difficulty of an encounter's boss neither landed, and he had no Moment of Opportunity at all.
    test "his Moment of Opportunity lands on him for 10 s on normal: the Difficulty prerequisite" do
      alias BezgelorWorld.Spell.{Prerequisite, Unit}
      assert Prerequisite.met?(14_409, %{difficulty: 0}) and not Prerequisite.met?(14_893, %{difficulty: 0})
      assert Prerequisite.met?(14_893, %{difficulty: 1}) and not Prerequisite.met?(14_409, %{difficulty: 1})
      refute Prerequisite.met?(14_409, %{})

      spec = quick(spec(@invulnotron, abilities: []))
      {zone, _player, guid} = fight(@invulnotron, spec, {0.0, 0.0, 0.0}, {4.0, 0.0, 0.0})
      assert Unit.from_creature(Instance.get_creature(zone, guid)).difficulty == 0
      now = System.monotonic_time(:millisecond)
      Instance.scripts(zone, {:signal_maps, :self_cast, 76_107})

      vulnerable = fn -> Enum.find(Map.values(Map.get(Instance.get_creature(zone, guid), :auras) || %{}), &(&1[:cc_state] == 9)) end
      assert %{expires_at: until} = eventually(vulnerable, 2_000), "no Vulnerability on him"
      assert_in_delta until - now, 10_000, 500
    end

    # (the bounds are a guess from where a tester stood: `extra.cycle.arena`)
    test "nobody is thrown out of the arena, and no weapon lands outside it" do
      arena = get_in(spec_for(@invulnotron).extra, ["cycle", "arena"])
      assert %{"center" => [cx, cz], "toward" => [tx, tz], "along_m" => [from, to], "half_width_m" => half} = arena
      n = :math.sqrt((tx - cx) * (tx - cx) + (tz - cz) * (tz - cz))
      local = fn {x, _, z} -> {((x - cx) * (tx - cx) + (z - cz) * (tz - cz)) / n, ((x - cx) * (tz - cz) - (z - cz) * (tx - cx)) / n} end
      inside? = fn at -> with {a, l} <- local.(at), do: a >= from - 0.01 and a <= to + 0.01 and abs(l) <= half + 0.01 end

      # He stands where the dungeon has him; the player stands 15 m to his side, towards the fence.
      {bx, by, bz} = boss_at = {-24_330.6, -974.09, -28_917.8}
      assert inside?.(boss_at)
      {sx, sz} = {(tz - cz) / n, -(tx - cx) / n}
      stood = {bx + sx * 15.0, by, bz + sz * 15.0}
      spec = quick(spec(@invulnotron, abilities: []))
      {zone, player, guid} = fight(@invulnotron, spec, boss_at, stood) |> pull()
      assert eventually(fn -> 76_164 in casts(zone) end, 4_000)
      trigger(zone, script_name(zone, guid), :on_interrupted, [[76_164]])
      health_pct(zone, guid, player, 30)
      trigger(zone, script_name(zone, guid), :on_timer, [:cycle_begin, nil])

      # Thrown 20 m further he would land 35 m to the side: he lands at the arena's edge instead, straight out from him.
      assert eventually(fn -> with {:ok, %{position: at}} <- Instance.get_entity(zone, player), do: at != stood and at end, 3_000)
      {:ok, %{position: landed}} = Instance.get_entity(zone, player)
      assert inside?.(landed), "thrown out of the arena: #{inspect(local.(landed))}"
      assert_in_delta abs(elem(local.(landed), 1)), half, 0.01
      {lx, _, lz} = landed
      out = :math.sqrt((lx - bx) * (lx - bx) + (lz - bz) * (lz - bz))
      assert out > 15.0, "thrown nearer to him: #{out} m"
      assert_in_delta (lx - bx) / out, sx, 0.001
      assert_in_delta (lz - bz) / out, sz, 0.001
      assert [weapon] = eventually(fn -> with [] <- creatures_of(zone, 60_075, landed, 17.0), do: nil end, 3_000)
      assert inside?.(weapon.entity.position), "the weapon lies outside the arena: #{inspect(local.(weapon.entity.position))}"
    end

    test "the throw always goes away from him, however far off the player already stands" do
      spec = quick(spec(@invulnotron, abilities: []))
      {zone, player, guid} = fight(@invulnotron, spec, {0.0, 0.0, 0.0}, {4.0, 0.0, 0.0}) |> pull()
      assert eventually(fn -> 76_164 in casts(zone) end, 4_000)
      trigger(zone, script_name(zone, guid), :on_interrupted, [[76_164]])
      # The player runs off: 28 m from him, then 40 m, when the next cast begins. Each time they land 20 m further out.
      for {from, to} <- [{{0.0, 0.0, 28.0}, {0.0, 0.0, 48.0}}, {{-40.0, 0.0, 0.0}, {-60.0, 0.0, 0.0}}] do
        Instance.player_moved(zone, player, from, {0.0, 0.0, 0.0})
        assert eventually(fn -> match?({:ok, %{position: ^from}}, Instance.get_entity(zone, player)) end, 2_000)
        trigger(zone, script_name(zone, guid), :on_timer, [:cycle_begin, nil])
        assert eventually(fn -> match?({:ok, %{position: ^to}}, Instance.get_entity(zone, player)) end, 3_000),
               "not thrown from #{inspect(from)} to #{inspect(to)}: #{inspect(Instance.get_entity(zone, player))}"
      end
    end

    test "a wipe resets the cycle: no shield, no armor, no timers" do
      spec = quick(spec(@invulnotron, abilities: []))
      {zone, _player, guid} = fight(@invulnotron, spec, {0.0, 0.0, 0.0}, {4.0, 0.0, 0.0}) |> pull()
      assert eventually(fn -> 76_164 in casts(zone) end, 4_000)
      trigger(zone, script_name(zone, guid), :on_evade, [])
      refute untouchable?(zone, guid)
      assert state_of(zone, guid).cycle == nil
      assert armor_of(zone, guid) == -1
    end
  end

  # -- /c script marks show ---------------------------------------------------------------------------

  describe "shown marks" do
    test "a creature stands on each mark, facing as marked, until they are hidden" do
      zone = start_zone(scripts: [])
      player = join(zone, position: {0.0, 0.0, 0.0})
      marks = [{{10.0, 0.0, 5.0}, 0.63}, {{-8.0, 0.0, 12.0}, -1.47}]
      assert {:ok, 2} = Instance.scripts(zone, {:marks_show, player, 67_609, marks})

      for {at, yaw} <- marks do
        assert [c] = creatures_of(zone, 67_609, at, 0.5)
        assert_in_delta elem(c.entity.rotation, 0), yaw, 0.001
      end

      # (shown again: the same two, not four)
      assert {:ok, 2} = Instance.scripts(zone, {:marks_show, player, 67_609, marks})
      assert length(creatures_of(zone, 67_609, {0.0, 0.0, 0.0}, 50.0)) == 2
      assert {:error, :no_creature} = Instance.scripts(zone, {:marks_show, player, nil, marks})
      assert {:ok, 2} = Instance.scripts(zone, :marks_hide)
      assert creatures_of(zone, 67_609, {0.0, 0.0, 0.0}, 50.0) == []
    end
  end

  # -- Gromka --------------------------------------------------------------------------------------

  describe "Gromka the Flamewitch" do
    # (the totems stand in her room, where a tester placed them: a fight with totems is fought there)
    @gromka_top {-24_424.6, -974.09, -28_788.1}

    test "stage 1: the Fire Totems hold their flame on and sweep it round all the time; a Shield and Destroy of 35 s with 3 points of armor" do
      spec = quick(spec(@gromka, abilities: []))
      {zone, _player, guid} = fight(@gromka, spec, @gromka_top, {-24_439.7, -974.09, -28_801.1}) |> pull()
      assert eventually(fn -> 76_201 in casts(zone) end, 4_000), "Shield and Destroy: #{inspect(casts(zone))}"
      assert armor_of(zone, guid) == 3
      # (she keeps the facing she has through the cast, not turning after the players: a tester on the client, 2026-12-07)
      assert eventually(fn -> is_number(Map.get(Instance.get_creature(zone, guid), :facing_held)) end, 2_000), "she turns during her cast"
      # ... and that facing looks at the middle of her room, wherever she stands (a tester on the client, 2026-12-08)
      [fx, fy, fz] = spec.extra["cycle"]["face"]
      her = Instance.get_creature(zone, guid)
      assert_in_delta her.facing_held, BezgelorCore.Telegraph.angle_to(her.entity.position, {fx, fy, fz}), 0.001
      assert eventually(fn -> creatures_of(zone, 67_609, @gromka_top, 150.0) != [] end, 3_000), "no totems"
      assert eventually(fn -> flames_held(zone) == 8 end, 3_000), "the totems' flame"
      # (the harness checks every packet before passing it on, and eight held cones send one each tick: a wider margin)
      await_spell_start(76_209, 15_000)

      # Eight of them, each where it was placed and turning its own way: all anticlockwise from above (left) but two.
      places = spec.extra["stages"]["1"]["totems"]
      assert length(places) == 8 and length(creatures_of(zone, 67_609, @gromka_top, 150.0)) == 8
      assert Enum.count(places, &(&1["spin"] == "right")) == 2
      spins = state_of(zone, guid).spins

      for c <- creatures_of(zone, 67_609, @gromka_top, 150.0) do
        place = Enum.min_by(places, fn %{"at" => [x, y, z]} -> Context.distance(c.entity.position, {x, y, z}) end)
        assert spins[c.entity.guid] == if(place["spin"] == "left", do: 1, else: -1)
      end

      # The rate is the Spin rows' of the instance's difficulty (dataBits08 turns in dataBits03 ms): 3 turns in 180 s on
      # normal, 1.5 in 60 s on veteran; each 0.5 s step on normal is a 120th of a turn.
      assert spec.extra["opening_ms"] == 8_000
      refute spec.extra["spin"]
      for {difficulty, turns, ms} <- [{0, 3.0, 180_000}, {1, 1.5, 60_000}] do
        assert [%{dataBits03: ^ms} = row | _] = SpellRows.rows(76_211, 3, difficulty)
        assert_in_delta SpellRows.float(row.dataBits08), turns, 0.001
      end

      assert eventually(fn -> Enum.any?(actions(zone), &match?({_, {:turn, _, _, 500}}, &1)) end, 1_000)
      {_, {:turn, _, step, 500}} = Enum.find(actions(zone), &match?({_, {:turn, _, _, 500}}, &1))
      assert_in_delta abs(step), 2 * :math.pi() / 120, 0.0001

      # A totem never stops turning: it faces another way a second later, and again a second after that.
      yaws = fn -> for c <- creatures_of(zone, 67_609, @gromka_top, 150.0), into: %{}, do: {c.entity.guid, elem(c.entity.rotation, 0)} end
      first = yaws.()
      Process.sleep(1_000)
      second = yaws.()
      Process.sleep(1_000)
      third = yaws.()
      for {totem, yaw} <- first, do: assert(second[totem] != yaw and third[totem] != second[totem], "a totem stands still")
      # ... in the one cast each, held on as it turns (cast again each tick, the client drew the cone afresh, a flicker)
      assert flames_held(zone) == 8 and flames_cast(zone) == 0, "the flame was cast again"
    end

    # (her data's abilities as they are, not stripped: a Firebolt Volley, her swing 76199 cast on a timer, struck players
    # across her room before her first cast and after her Teleport; a tester on the client, 2026-12-08)
    test "she never swings at a player out of her reach: not before her first cast, not after an interrupt, not across her teleport" do
      top = {-24_424.6, -974.09, -28_788.1}
      bottom = {-24_510.5, -974.72, -28_862.3}
      spec = quick(spec(@gromka, auto_attack: [76_199, 76_200]))
      refute Enum.any?(spec_for(@gromka).abilities, &(&1.spell4_id in [76_199, 76_200])), "an ability casts her swing"

      # (the player 20 m from her; her swings, auto-attacks, reach their Spell4's 200 m, and no ability of hers casts them)
      {zone, player, guid} = fight(@gromka, spec, top, {-24_439.7, -974.09, -28_801.1}) |> pull()
      swings = fn -> Enum.count(casts(zone), &(&1 in [76_199, 76_200])) end
      assert eventually(fn -> 76_201 in casts(zone) end, 4_000)
      trigger(zone, script_name(zone, guid), :on_interrupted, [[76_201]])
      Process.sleep(1_000)
      health_pct(zone, guid, player, 65)
      # (her auto-attack is off from the stage's start, across the Teleport)
      assert_action(zone, {:auto_attack, :self, false})
      assert eventually(fn -> Context.distance(Instance.get_creature(zone, guid).entity.position, bottom) < 1.0 end, 3_000)
      Process.sleep(2_000)
      assert swings.() == 0, "she swung: #{inspect(casts(zone))}"
      refute Instance.get_creature(zone, guid).auto_attack, "her auto-attack came back across her teleport"
    end

    test "the first stage's totems stand from her spawn, unlit; her first cast lights them, not new ones" do
      spec = quick(spec(@gromka, abilities: []))
      {zone, player, guid} = fight(@gromka, spec, @gromka_top, {-24_439.7, -974.09, -28_801.1})
      assert eventually(fn -> length(creatures_of(zone, 67_609, @gromka_top, 150.0)) == 8 end, 3_000), "no totems at her spawn"
      standing = MapSet.new(creatures_of(zone, 67_609, @gromka_top, 150.0), & &1.entity.guid)
      refute flames_held(zone) > 0, "lit before the pull"

      pull({zone, player, guid})
      # (lit at the pull, before her first cast)
      assert eventually(fn -> flames_held(zone) == 8 end, 500), "the totems are not lit at the pull"
      assert MapSet.new(creatures_of(zone, 67_609, @gromka_top, 150.0), & &1.entity.guid) == standing, "the totems were made again"

      # A wipe takes them away; the next pull brings them back, lit at once.
      trigger(zone, script_name(zone, guid), :on_evade, [])
      assert eventually(fn -> creatures_of(zone, 67_609, @gromka_top, 150.0) == [] end, 2_000), "the totems stay after a wipe"
      refute Map.get(state_of(zone, guid), :standing)
      trigger(zone, script_name(zone, guid), :on_enter_combat, [player])
      assert eventually(fn -> length(creatures_of(zone, 67_609, @gromka_top, 150.0)) == 8 end, 2_000), "no totems at the next pull"
      assert eventually(fn -> flames_held(zone) == 16 end, 1_000), "the new totems are not lit"
    end

    test "the first time she appears her totems light and she waits out Phineas's line, then attacks; one who pulls her first is not attacked anew; her swings reach their Spell4's 200 m" do
      spec = quick(spec(@gromka, abilities: []))
      # (the player 40 m off, out of her aggro range)
      {zone, player, guid} = fight(@gromka, spec, @gromka_top, {-24_464.6, -974.09, -28_788.1})
      refute Map.has_key?(Instance.get_creature(zone, guid).script_flags, :attack_range), "her swings' reach is set by the script"

      # (the map script's signal as she first appears)
      trigger(zone, script_name(zone, guid), :on_signal, [:opening, nil])
      assert eventually(fn -> Enum.any?(actions(zone), &match?({_, {:timer, :opening, 8_000}}, &1)) end, 1_000)
      refute Instance.get_creature(zone, guid).ai.target_guid, "she attacks before the line ends"
      # (her totems light and turn as the line begins, before the fight)
      assert eventually(fn -> flames_held(zone) == 8 end, 1_000), "the totems wait for the pull"
      assert eventually(fn -> Enum.any?(actions(zone), &match?({_, {:turn, _, _, 500}}, &1)) end, 1_000), "the totems do not turn"

      # The line is over: she attacks the nearest player, and the fight is on (the totems lit).
      trigger(zone, script_name(zone, guid), :on_timer, [:opening, nil])
      assert eventually(fn -> Instance.get_creature(zone, guid).ai.target_guid == player end, 2_000), "she does not attack when the line ends"
      assert eventually(fn -> state_of(zone, guid).engaged_at != nil end, 2_000), "the fight did not begin"
      assert flames_held(zone) == 8, "the totems were lit again at the pull"

      # Pulled already: the end of the line changes nothing.
      settles = Enum.count(actions(zone), &match?({_, {:settle, :self}}, &1))
      trigger(zone, script_name(zone, guid), :on_timer, [:opening, nil])
      Process.sleep(100)
      assert Enum.count(actions(zone), &match?({_, {:settle, :self}}, &1)) == settles
      assert script_errors(zone) == []
    end

    test "below 66% she teleports to the far end, the totems go and a new Shield and Destroy begins; below 33% she is back and the totems return" do
      # (in her room: she stands at the top end, the player 20 m from her; her teleports are to the room's two
      # ends, which a fight elsewhere would leash)
      top = {-24_424.6, -974.09, -28_788.1}
      # (the bottom is Teleport (Bottom)'s WorldLocation 48385)
      bottom = {-24_510.5, -974.72, -28_862.3}
      spec = quick(spec(@gromka, abilities: []))
      {zone, player, guid} = fight(@gromka, spec, top, {-24_439.7, -974.09, -28_801.1}) |> pull()
      assert eventually(fn -> 76_201 in casts(zone) end, 4_000)
      trigger(zone, script_name(zone, guid), :on_interrupted, [[76_201]])
      health_pct(zone, guid, player, 65)
      assert state_of(zone, guid).phase == 2

      # She is at the far end at once (Teleport 76206): she does not run or dash there. The Teleport is a
      # multiphase spell that moves her in its third phase, 1.2 s after the cast (SpellPhase 19951-19954).
      at? = fn place -> Context.distance(Instance.get_creature(zone, guid).entity.position, place) < 1.0 end
      assert eventually(fn -> at?.(bottom) end, 2_000), "she is not at the far end"
      refute Enum.any?(actions(zone), &match?({_, {:move_to, :self, ^bottom, _}}, &1)), "she travelled there"
      assert_action(zone, {:despawn, {:spawned, "totems"}})
      before = length(Enum.filter(casts(zone), &(&1 == 76_201)))
      assert eventually(fn -> length(Enum.filter(casts(zone), &(&1 == 76_201))) > before end, 5_000), "the second Shield and Destroy"
      # (she casts it facing the middle of her room, not the way she looked before her Teleport: a tester on the client,
      # 2026-12-08)
      [fx, fy, fz] = spec.extra["cycle"]["face"]
      middle = BezgelorCore.Telegraph.angle_to(bottom, {fx, fy, fz})
      assert eventually(fn -> match?(%{facing_held: yaw} when abs(yaw - middle) < 0.001, Instance.get_creature(zone, guid)) end, 2_000),
             "she faces #{inspect(Map.get(Instance.get_creature(zone, guid), :facing_held))}, not the middle #{middle}"
      assert creatures_of(zone, 67_609, top, 150.0) == [], "no totems in stage 2"

      trigger(zone, script_name(zone, guid), :on_interrupted, [[76_201]])
      health_pct(zone, guid, player, 32)
      assert state_of(zone, guid).phase == 3
      assert eventually(fn -> at?.(top) end, 5_000), "she did not return"
      assert eventually(fn -> creatures_of(zone, 67_609, top, 60.0) != [] end, 5_000), "the totems return in the last stage"

      # Six of the eight: not the bottom left one nor the middle right one; and they hold still (patch 2015-09-29).
      totems = creatures_of(zone, 67_609, top, 150.0)
      assert length(totems) == 6

      for %{"at" => [x, y, z]} <- Enum.map([0, 4], &Enum.at(spec.extra["stages"]["1"]["totems"], &1)),
          do: refute(Enum.any?(totems, &(Context.distance(&1.entity.position, {x, y, z}) < 1.0)), "a totem stands at #{inspect({x, y, z})}")

      yaws = fn -> for c <- creatures_of(zone, 67_609, top, 150.0), into: %{}, do: {c.entity.guid, elem(c.entity.rotation, 0)} end
      # Their flame is one cast held on (its damage every 0.5 s in it), not cast again each tick: the client drew
      # the cone afresh at each cast, a flicker.
      # (these six, each held once: the log of script actions keeps only the latest, and the first stage's eight may be gone from it)
      held = fn -> for c <- totems, do: Enum.count(actions(zone), &match?({_, {:cast, g, 76_209, nil, [repeat_ms: 500]}} when g == c.entity.guid, &1)) end
      assert eventually(fn -> held.() == List.duplicate(1, 6) end, 3_000), "the totems' flame: #{inspect(held.())}"
      first = yaws.()
      Process.sleep(1_500)
      assert yaws.() == first, "a totem turns in the last stage"

      # ... each facing as a tester marked it on the client (2026-12-07), the top right one as in stage 1.
      marked = [{1, -1.647}, {2, -3.134}, {3, 3.124}, {5, 1.005}, {6, -0.628}, {7, -1.975}]

      for {i, yaw} <- marked do
        %{"at" => [x, y, z]} = Enum.at(spec.extra["stages"]["1"]["totems"], i)
        totem = Enum.find(totems, &(Context.distance(&1.entity.position, {x, y, z}) < 1.0))
        assert totem && abs(elem(totem.entity.rotation, 0) - yaw) < 0.01, "totem #{i} faces #{inspect(totem && totem.entity.rotation)}, not #{yaw}"
      end
      assert held.() == List.duplicate(1, 6) and flames_cast(zone) == 0, "the flame was cast again"
    end

    # (76201's Damage row: half of the maximum health, parameterType 7; every completion, a failure before or not)
    test "a Shield and Destroy that completes takes half of each player's health, each time" do
      spec = quick(spec(@gromka, abilities: []))
      {zone, player, guid} = fight(@gromka, spec, {0.0, 0.0, 0.0}, {30.0, 0.0, 0.0}) |> pull()
      assert eventually(fn -> 76_201 in casts(zone) end, 4_000)
      full = player_health(zone, player)
      trigger(zone, script_name(zone, guid), :on_timer, [:cycle_end, nil])
      assert_action(zone, {:signal, :map, "shield_failed", %{"boss" => "gromka"}})
      assert eventually(fn -> player_health(zone, player) < full end, 3_000)
      assert_in_delta player_health(zone, player), full / 2, 1
      trigger(zone, script_name(zone, guid), :on_timer, [:cycle_begin, nil])
      trigger(zone, script_name(zone, guid), :on_timer, [:cycle_end, nil])
      assert eventually(fn -> player_health(zone, player) <= 0 end, 3_000), "the second completed cast did not take the other half"
    end

    for speed <- [8.0, 25.0] do
      test "a player who runs into a wave at #{speed} m/s is burned: the wave looks every 0.05 s, so nobody slips through its 3 m band" do
        speed = unquote(speed)
        top = {-24_424.6, -974.09, -28_788.1}
        spec = quick(spec(@gromka, abilities: []))
        # (one row: the player meets a single wave, none from the rows beside it)
        %{"at" => [ax, ay, az], "to" => [tx, _, tz]} = row = Enum.at(spec.extra["wave"]["rows"], 5)
        spec = put_in(spec.extra["wave"]["rows"], [row])
        {dx, dz} = {(tx - ax) / 85.0, (tz - az) / 85.0}
        # (the player starts at the lane's far end and runs back towards the wave)
        start = {ax + dx * 80.0, ay, az + dz * 80.0}
        extra = [{:creature, [67_620], FlameWave, nil}]
        {zone, player, guid} = fight(@gromka, spec, top, start, extra: extra, luck: false) |> pull()
        assert eventually(fn -> 76_201 in casts(zone) end, 4_000)
        trigger(zone, script_name(zone, guid), :on_interrupted, [[76_201]])
        health_pct(zone, guid, player, 65)
        before = player_health(zone, player)
        t0 = System.monotonic_time(:millisecond)

        # (the run ends 2 m short of the row's start, before the next wave appears there)
        burned =
          Enum.reduce_while(1..200, false, fn _, _ ->
            Process.sleep(50)
            run = speed * (System.monotonic_time(:millisecond) - t0) / 1000

            cond do
              player_health(zone, player) < before -> {:halt, true}
              run >= 78.0 -> {:halt, (Process.sleep(300) && player_health(zone, player) < before)}
              true ->
                :ok = Instance.update_entity(zone, player, &%{&1 | position: {ax + dx * (80.0 - run), ay, az + dz * (80.0 - run)}})
                {:cont, false}
            end
          end)

        assert burned, "the player ran through the wave unburned"
      end
    end

    for {drop, burns?} <- [{-1.5, true}, {5.0, false}] do
      test "a player #{drop} m from a wave's height in its lane is #{if burns?, do: "burned (a dip of the floor)", else: "not burned (another level)"}" do
        {drop, burns?} = {unquote(drop), unquote(burns?)}
        top = {-24_424.6, -974.09, -28_788.1}
        spec = quick(spec(@gromka, abilities: []))
        %{"at" => [ax, ay, az], "to" => [tx, _, tz]} = row = Enum.at(spec.extra["wave"]["rows"], 5)
        spec = put_in(spec.extra["wave"]["rows"], [row])
        # (standing still 20 m into the lane)
        {dx, dz} = {(tx - ax) / 85.0, (tz - az) / 85.0}
        spot = {ax + dx * 20.0, ay + drop, az + dz * 20.0}
        extra = [{:creature, [67_620], FlameWave, nil}]
        {zone, player, guid} = fight(@gromka, spec, top, spot, extra: extra, luck: false) |> pull()
        assert eventually(fn -> 76_201 in casts(zone) end, 4_000)
        trigger(zone, script_name(zone, guid), :on_interrupted, [[76_201]])
        health_pct(zone, guid, player, 65)
        before = player_health(zone, player)

        # (the wave reaches 20 m in 3 s and is past by 4 s)
        if burns? do
          assert eventually(fn -> player_health(zone, player) < before end, 5_000), "not burned in a dip"
        else
          # (still drawn: the field is cast for the client every 0.5 s, burning nobody)
          assert eventually(fn -> Enum.any?(actions(zone), &match?({_, {:cast, :self, 76_221, :self, _}}, &1)) end, 1_500), "the wave was not drawn"
          Process.sleep(4_500)
          assert player_health(zone, player) == before, "burned on another level"
        end
      end
    end

    # The look reached half a metre farther than the cast: who was found in between counted as burned, was not, and the wave was past before
    # the next look at them. Six players 0.1 m apart, over the way the wave walks between two looks, so some always stood there.
    test "players who stand in a wave's way are all burned by it, and nobody counts as burned whom the cast did not hit" do
      capture_creature_spells()
      top = {-24_424.6, -974.09, -28_788.1}
      spec = quick(spec(@gromka, abilities: []))
      %{"at" => [ax, ay, az], "to" => [tx, _, tz]} = row = Enum.at(spec.extra["wave"]["rows"], 5)
      spec = put_in(spec.extra["wave"]["rows"], [row])
      {dx, dz} = {(tx - ax) / 85.0, (tz - az) / 85.0}
      spot = fn k -> {ax + dx * (20.0 + 0.1 * k), ay, az + dz * (20.0 + 0.1 * k)} end
      extra = [{:creature, [67_620], FlameWave, nil}]
      {zone, player, guid} = fight(@gromka, spec, top, spot.(0), extra: extra) |> pull()
      players = [player | for(k <- 1..5, do: join(zone, id: 7_900 + k, position: spot.(k)))]
      assert eventually(fn -> 76_201 in casts(zone) end, 4_000)
      trigger(zone, script_name(zone, guid), :on_interrupted, [[76_201]])
      health_pct(zone, guid, player, 65)

      found = fn ->
        for %{id: id, module: FlameWave} <- script_list(zone), {:ok, %{burned: burned}} <- [Instance.scripts(zone, {:state, id})], g <- Map.keys(burned), uniq: true, do: g
      end

      assert eventually(fn -> players -- found.() == [] end, 6_000), "the wave did not burn them all"
      # (well before the wave may look at any of them again, 0.5 s after it burned them)
      hit = fn hit, all -> receive(do: ({:creature_spell, 76_221, guids} -> hit.(hit, all ++ guids)), after: (50 -> all)) end
      assert players -- hit.(hit, []) == [], "counted as burned, but not hit"
    end

    # The band is drawn 10 m across: 5 m to either side of the wave, and half a body (0.5 m) more for who stands beside it.
    for {beside, burns?} <- [{0.4, true}, {0.6, false}] do
      test "a player #{beside} m beside the drawn edge of a wave is #{if burns?, do: "burned", else: "not burned"}" do
        capture_creature_spells()
        top = {-24_424.6, -974.09, -28_788.1}
        spec = quick(spec(@gromka, abilities: []))
        %{"at" => [ax, ay, az], "to" => [tx, _, tz]} = row = Enum.at(spec.extra["wave"]["rows"], 5)
        spec = put_in(spec.extra["wave"]["rows"], [row])
        {dx, dz} = {(tx - ax) / 85.0, (tz - az) / 85.0}
        # (20 m into the lane, and off to its side)
        off = 5.0 + unquote(beside)
        spot = {ax + dx * 20.0 - dz * off, ay, az + dz * 20.0 + dx * off}
        extra = [{:creature, [67_620], FlameWave, nil}]
        {zone, player, guid} = fight(@gromka, spec, top, spot, extra: extra, luck: false) |> pull()
        assert eventually(fn -> 76_201 in casts(zone) end, 4_000)
        trigger(zone, script_name(zone, guid), :on_interrupted, [[76_201]])
        health_pct(zone, guid, player, 65)
        before = player_health(zone, player)
        # (the wave reaches 20 m in 3.3 s and is past by 4 s)
        assert hits?(76_221, player, 5_000) == unquote(burns?)
        assert player_health(zone, player) < before == unquote(burns?)
      end
    end

    test "a player standing between two rows, as their waves pass one another, is not burned: the band is 10 m across" do
      top = {-24_424.6, -974.09, -28_788.1}
      spec = quick(spec(@gromka, abilities: []))
      [r4, r5] = rows = Enum.slice(spec.extra["wave"]["rows"], 4, 2)
      spec = put_in(spec.extra["wave"]["rows"], rows)
      mid = fn %{"at" => [ax, ay, az], "to" => [tx, _, tz]} -> {(ax + tx) / 2, ay, (az + tz) / 2} end
      {{x4, y4, z4}, {x5, y5, z5}} = {mid.(r4), mid.(r5)}
      # (halfway between the two lanes, 7.7 m from each)
      spot = {(x4 + x5) / 2, (y4 + y5) / 2, (z4 + z5) / 2}
      extra = [{:creature, [67_620], FlameWave, nil}]
      {zone, player, guid} = fight(@gromka, spec, top, spot, extra: extra) |> pull()
      assert eventually(fn -> 76_201 in casts(zone) end, 4_000)
      trigger(zone, script_name(zone, guid), :on_interrupted, [[76_201]])
      health_pct(zone, guid, player, 65)
      before = player_health(zone, player)
      # (both waves reach the middle of the room at 6.4 s and are past it by 8 s)
      Process.sleep(8_500)
      assert player_health(zone, player) == before, "burned between the waves"
    end

    test "she does not swing as she teleports: her attacks stop when the teleport begins, and come back with the next interrupt" do
      top = {-24_424.6, -974.09, -28_788.1}
      spec = quick(spec(@gromka, abilities: [], auto_attack: [76_199, 76_200]))
      {zone, player, guid} = fight(@gromka, spec, top, {-24_439.7, -974.09, -28_801.1}) |> pull()
      assert eventually(fn -> 76_201 in casts(zone) end, 4_000)
      trigger(zone, script_name(zone, guid), :on_interrupted, [[76_201]])
      attacks = fn -> for {_, {:auto_attack, :self, a}} <- actions(zone), do: a end
      assert List.last(attacks.()) == [76_199, 76_200]
      health_pct(zone, guid, player, 65)
      assert eventually(fn -> 76_206 in casts(zone) end, 2_000), "no teleport"
      assert List.last(attacks.()) == false, "she can swing as she teleports"
    end

    test "the Fire Totems cannot be attacked: no spell takes one as a target (a cast at her is not spent on one)" do
      assert Enum.any?(spec_for(67_609).on_spawn, &match?({:set_flags, :self, %{untargetable: true, invulnerable: true}}, &1)),
             inspect(spec_for(67_609).on_spawn)

      refute BezgelorWorld.Spell.Unit.attackable?(%{entity_type: 0, untargetable?: true})
    end

    test "she opens with the cast, not a swing; an interrupt ends the shield, takes the cast's totems away and lets her attack" do
      spec = quick(spec(@gromka, abilities: [], auto_attack: [76_199, 76_200]))
      {zone, _player, guid} = fight(@gromka, spec, @gromka_top, {-24_439.7, -974.09, -28_801.1}) |> pull()
      assert_action(zone, {:auto_attack, :self, false})
      assert eventually(fn -> 76_201 in casts(zone) end, 4_000)
      assert eventually(fn -> creatures_of(zone, 67_609, @gromka_top, 150.0) != [] end, 3_000), "no totems"
      assert eventually(fn -> 76_202 in aura_ids(zone, guid) end, 3_000), "Shielded"

      trigger(zone, script_name(zone, guid), :on_interrupted, [[76_201]])
      assert eventually(fn -> 76_202 not in aura_ids(zone, guid) end, 3_000), "Shielded outlasts the interrupt"
      assert 76_203 in casts(zone), "her Dispel"
      assert eventually(fn -> creatures_of(zone, 67_609, @gromka_top, 150.0) == [] end, 3_000), "the totems stay"
      assert_action(zone, {:auto_attack, :self, [76_199, 76_200]})
    end

    test "the Flame Waves come from the moment she begins her teleport: seven rows each send a wave every 3.8 s straight across the room to the far wall, and one that reaches a player burns; an interrupt takes them away" do
      top = {-24_424.6, -974.09, -28_788.1}
      spec = quick(spec(@gromka, abilities: []))
      rows = spec.extra["wave"]["rows"]
      assert length(rows) == 7
      assert spec.extra["stages"]["2"]["waves"] == %{"every_ms" => 3_800}
      extra = [{:creature, [67_620], FlameWave, nil}]
      # (the player stands in the sixth row's lane, halfway across, on the floor there)
      %{"at" => [ax, ay, az], "to" => [tx, _, tz]} = Enum.at(rows, 5)
      lane = {(ax + tx) / 2, ay, (az + tz) / 2}
      {zone, player, guid} = fight(@gromka, spec, top, lane, extra: extra, luck: false) |> pull()
      assert eventually(fn -> 76_201 in casts(zone) end, 4_000)
      trigger(zone, script_name(zone, guid), :on_interrupted, [[76_201]])
      refute 67_620 in spawned_ids(zone), "waves in stage 1"
      health_pct(zone, guid, player, 65)
      before = player_health(zone, player)

      # The first wave of every row with her Teleport, before the stage's Shield and Destroy begins.
      waves = fn -> creatures_of(zone, 67_620, top, 250.0) end
      assert eventually(fn -> length(waves.()) == 7 end, 1_000), "a wave from every row as she teleports"
      refute Enum.count(casts(zone), &(&1 == 76_201)) > 1, "the waves waited for the cast"
      # (field units, as the field's base names them: Simple entities, each facing across the room)
      for {_, {:spawn, 67_620, _at, opts}} <- actions(zone), do: assert(opts[:entity_type] == 10 and is_float(opts[:yaw]), inspect(opts))
      Process.sleep(3_000)
      assert length(waves.()) == 7, "the next waves came too soon"
      assert eventually(fn -> length(waves.()) == 14 end, 3_000), "the next wave of every row"

      # Each walks straight across in its row's lane, at Flame Wave (Move)'s speed (76222's ForcedMove: 90 m in 15 s, so the 85 m
      # in about 14.2 s): never off the line from its start to its end.
      assert_in_delta FlameWave.speed(), 6.0, 0.0001
      off_lane = fn {px, _, pz} ->
        Enum.all?(rows, fn %{"at" => [ax, _, az], "to" => [tx, _, tz]} ->
          {dx, dz} = {tx - ax, tz - az}
          t = max(0.0, min(1.0, ((px - ax) * dx + (pz - az) * dz) / (dx * dx + dz * dz)))
          :math.sqrt(:math.pow(px - (ax + t * dx), 2) + :math.pow(pz - (az + t * dz), 2)) > 1.0
        end)
      end

      for w <- waves.(), do: refute(off_lane.(BezgelorWorld.Zone.CreatureCombat.current_position(w, System.monotonic_time(:millisecond))), "a wave left its lane")
      ends = for %{"to" => [x, y, z]} <- rows, do: {x, y, z}
      walks = for {_, {:move_to, :self, to, speed}} <- actions(zone), abs(speed - 6.0) < 0.0001, do: to
      assert walks != [], "no wave walks at 6 m/s"
      for to <- walks, do: assert(Enum.any?(ends, &(Context.distance(&1, to) < 0.5)), inspect(to))
      for %{"at" => [ax, _, az], "to" => [tx, _, tz]} <- rows, do: assert_in_delta(:math.sqrt(:math.pow(tx - ax, 2) + :math.pow(tz - az, 2)), 85.0, 0.1)

      assert eventually(fn -> player_health(zone, player) < before end, 8_000), "the wave did not burn the player in its lane"
      assert state_of(zone, guid).phase == 2

      trigger(zone, script_name(zone, guid), :on_interrupted, [[76_201]])
      assert eventually(fn -> creatures_of(zone, 67_620, top, 200.0) == [] end, 3_000), "the waves stay"
    end
  end

  # -- Iruki Boldbeard -----------------------------------------------------------------------------

  describe "Iruki Boldbeard" do
    # Meteor Fire's timings shortened: the circle follows for 1.5 s, the meteor lands 0.5 s later, the ground hurts every
    # 0.25 s for 2 s (the data's are 5.5 s, 2.75 s, 1 s and 20 s: asserted with the data above).
    defp quick_meteor(spec) do
      update_in(spec.extra["meteor_fire"], fn m ->
        Map.merge(m, %{"cast_after_ms" => 50, "follow_ms" => 1_500, "drop_ms" => 500, "tick_ms" => 250, "field_ms" => 2_000})
      end)
    end

    # (where he stands in the room: the two safe places are the room's own)
    defp iruki_at do
      [x, y, z] = Enum.find(doc()["spawns"], &(&1["id"] == "pa-iruki"))["position"]
      {x / 1, y / 1, z / 1}
    end

    # (opts: `meteor:` more of Meteor Fire's values, `auto_attack:` his swings, off by default)
    defp iruki_fight(opts \\ []) do
      spec = @iruki |> spec(abilities: [], auto_attack: Keyword.get(opts, :auto_attack, false)) |> quick() |> quick_meteor()
      spec = update_in(spec.extra["meteor_fire"], &Map.merge(&1, Keyword.get(opts, :meteor, %{})))
      {x, y, z} = iruki_at()
      fight(@iruki, spec, iruki_at(), {x + 4.0, y, z}) |> pull()
    end

    # To 66%, into the bubble, and Annihilate ends.
    defp through_annihilate(zone, guid, player, pct \\ 65) do
      health_pct(zone, guid, player, pct)
      assert eventually(fn -> state_of(zone, guid).donut != nil end, 6_000), "no Annihilate at #{pct}%"
      %{donut: %{position: bubble}} = state_of(zone, guid)
      Instance.player_moved(zone, player, bubble, {0.0, 0.0, 0.0})
      trigger(zone, script_name(zone, guid), :on_timer, [:annihilate_end, nil])
      bubble
    end

    defp meteors(zone), do: Enum.count(spawned_ids(zone), &(&1 == 67_838))

    defp flush_creature_spells do
      receive do
        {:creature_spell, _, _} -> flush_creature_spells()
      after
        0 -> :ok
      end
    end

    test "from full health to 66% he only attacks: no Shield and Destroy, no Annihilate and no Meteor Fire" do
      {zone, player, guid} = iruki_fight()
      Process.sleep(1_500)
      refute 76_300 in casts(zone), "Shield and Destroy at the pull"
      refute untouchable?(zone, guid)
      health_pct(zone, guid, player, 70)
      Process.sleep(1_500)
      refute 76_300 in casts(zone), "Shield and Destroy above 66%"
      assert state_of(zone, guid).donut == nil
      assert armor_of(zone, guid) == -1
      assert meteors(zone) == 0
    end

    test "at 66% Annihilate (10 s): he is untouchable, the safe bubble is one of the two places, and whoever is outside it when the cast ends dies" do
      capture_events()
      _ = capture_creature_spells()
      {zone, safe, guid} = iruki_fight()
      outside = join(zone, id: 7_702, position: iruki_at())
      health_pct(zone, guid, safe, 65)
      assert eventually(fn -> state_of(zone, guid).donut != nil end, 6_000), "no Annihilate at 66%"
      assert untouchable?(zone, guid), "untouchable during Annihilate"
      assert 67_690 in spawned_ids(zone)
      assert 76_328 in casts(zone), "not the 10 s Annihilate"

      %{donut: %{position: {bx, by, bz} = bubble, radius: 10.0}} = state_of(zone, guid)
      assert Tuple.to_list(bubble) in iruki_extra()["annihilate"]["spots"]
      Instance.player_moved(zone, safe, {bx + 3.0, by, bz}, {0.0, 0.0, 0.0})

      trigger(zone, script_name(zone, guid), :on_timer, [:annihilate_end, nil])
      assert eventually(fn -> player_health(zone, outside) <= 0 end, 3_000), "the player outside is wiped"
      assert player_health(zone, safe) > 0
      assert_receive {:encounter_event, :mechanic, %{mechanic: "annihilate", outcome: "wiped_1"}}, 2_000
      # (the cast's own rows take no player: the 9 m circle of the hole is drawn on the ground too, TelegraphDamage 14157;
      # its target, the anchor, they do take)
      {:messages, mailbox} = Process.info(self(), :messages)
      hit_players? = fn
        {:creature_spell, 76_328, hit} -> safe in hit or outside in hit
        _ -> false
      end

      refute Enum.any?(mailbox, hit_players?), "Annihilate's cast hit a player"
      assert state_of(zone, guid).donut == nil
    end

    # (16 Annihilates: both places come up unless chance picks one sixteen times, 1 in 32,768)
    # ServerSpellStart's caster, primary target and telegraphs (`{telegraph_id, position}`).
    defp spell_start_units(data) do
      alias BezgelorProtocol.PacketReader, as: R
      r = R.new(data)
      {:ok, _, r} = R.read_uint32(r)
      {:ok, _, r} = R.read_bits(r, 18)
      {:ok, _, r} = R.read_bits(r, 18)
      {:ok, _, r} = R.read_bits(r, 18)
      {:ok, caster, r} = R.read_uint32(r)
      {:ok, _, r} = R.read_uint16(r)
      {:ok, target, r} = R.read_uint32(r)
      {_, r} = read_vec3(r)
      {:ok, _, r} = R.read_float32(r)
      {:ok, n, r} = R.read_bits(r, 8)

      r =
        Enum.reduce(List.duplicate(nil, n), r, fn _, r ->
          {:ok, _, r} = R.read_uint32(r)
          {:ok, _, r} = R.read_byte(r)
          {_, r} = read_vec3(r)
          {:ok, _, r} = R.read_float32(r)
          {:ok, _, r} = R.read_float32(r)
          r
        end)

      {:ok, m, r} = R.read_bits(r, 8)

      {telegraphs, _} =
        Enum.map_reduce(List.duplicate(nil, m), r, fn _, r ->
          {:ok, id, r} = R.read_uint16(r)
          {:ok, _, r} = R.read_uint32(r)
          {:ok, _, r} = R.read_byte(r)
          {at, r} = read_vec3(r)
          {:ok, _, r} = R.read_float32(r)
          {:ok, _, r} = R.read_float32(r)
          {{id, at}, r}
        end)

      {caster, target, telegraphs}
    end

    defp read_vec3(r) do
      {:ok, x, r} = BezgelorProtocol.PacketReader.read_float32(r)
      {:ok, y, r} = BezgelorProtocol.PacketReader.read_float32(r)
      {:ok, z, r} = BezgelorProtocol.PacketReader.read_float32(r)
      {{x, y, z}, r}
    end

    # (a tester's review of reference videos, 2026-12-08: a yellow beam from the tip of his staff to the top of the bubble
    # for the whole cast; derived: the Annihilate rows put his immunity on their caster and the ring and the summon on
    # their target, so the client's design is his cast at the Donut Anchor)
    # (a tester, 2026-12-08: during the cast players' hits still showed numbers and hit feedback on him; in the reference
    # videos their telegraphs stop taking him)
    test "while Annihilate goes off no spell takes him as a target; after it he can be hit again" do
      {zone, player, guid} = iruki_fight()
      attackable? = fn -> BezgelorWorld.Spell.Unit.attackable?(BezgelorWorld.Spell.Unit.from_creature(Instance.get_creature(zone, guid))) end
      assert attackable?.()
      health_pct(zone, guid, player, 65)
      assert eventually(fn -> state_of(zone, guid).donut != nil end, 6_000)
      refute attackable?.(), "players' spells still take him during Annihilate"

      %{donut: %{position: bubble}} = state_of(zone, guid)
      Instance.player_moved(zone, player, bubble, {0.0, 0.0, 0.0})
      trigger(zone, script_name(zone, guid), :on_timer, [:annihilate_end, nil])
      assert eventually(fn -> attackable?.() end, 2_000), "he stays out of reach of spells after Annihilate"
    end

    # (76328's UnitPropertyModifier rows on its caster last 9.5 s of the 10 s cast)
    test "his immunity during Annihilate lasts the cast's own 9.5 s, half a second short of the cast" do
      {zone, player, guid} = iruki_fight()
      health_pct(zone, guid, player, 65)
      assert eventually(fn -> state_of(zone, guid).donut != nil end, 6_000)
      assert SpellRows.caster_modifier_ms(76_328) == 9_500
      assert_action(zone, {:timer, :annihilate_immune_end, 9_500})
      assert_action(zone, {:timer, :annihilate_end, 10_300})
      assert untouchable?(zone, guid)

      trigger(zone, script_name(zone, guid), :on_timer, [:annihilate_immune_end, nil])
      assert eventually(fn -> not untouchable?(zone, guid) end, 1_000), "still untouchable after the cast's immunity"
      assert state_of(zone, guid).donut != nil, "Annihilate ended with its immunity"
    end

    test "Annihilate is his own cast at the Donut Anchor in the bubble: the ring is drawn around the anchor" do
      {zone, player, guid} = iruki_fight()
      health_pct(zone, guid, player, 65)
      data = await_spell_start(76_328)
      %{donut: %{position: bubble}} = state_of(zone, guid)
      [anchor] = creatures_of(zone, 67_690, bubble, 1.0)

      {caster, target, telegraphs} = spell_start_units(data)
      assert caster == guid, "the anchor casts Annihilate, not Iruki"
      assert target == anchor.entity.guid
      assert {_, ring_at} = List.keyfind(telegraphs, 14_092, 0), "no ring"
      assert distance(ring_at, bubble) < 0.5, "the ring is not around the bubble"
    end

    test "both places are chosen" do
      places =
        for _ <- 1..16, into: MapSet.new() do
          {zone, player, guid} = iruki_fight()
          health_pct(zone, guid, player, 65)
          assert eventually(fn -> state_of(zone, guid).donut != nil end, 6_000)
          state_of(zone, guid).donut.position
        end

      assert MapSet.size(places) == 2
    end

    test "as Annihilate ends Shield and Destroy (15 s, armor 2) and Meteor Fire begin together; a cast that completes takes half of each player's health" do
      {zone, player, guid} = iruki_fight()
      Process.sleep(500)
      assert meteors(zone) == 0, "Meteor Fire before the first Annihilate"

      through_annihilate(zone, guid, player)

      assert eventually(fn -> 76_300 in casts(zone) end, 4_000), "no Shield and Destroy after Annihilate"
      assert armor_of(zone, guid) == 2 and untouchable?(zone, guid)
      assert meteors(zone) == 1, "no Meteor Fire with it"

      full = player_health(zone, player)
      trigger(zone, script_name(zone, guid), :on_timer, [:cycle_end, nil])
      assert eventually(fn -> player_health(zone, player) < full end, 3_000), "a completed Shield and Destroy did not hurt"
      assert_in_delta player_health(zone, player), full / 2, 1
    end

    test "Meteor Fire: the circle follows its player, stops, the meteor lands there and the ground hurts whoever stands in it until the field is gone" do
      _ = capture_creature_spells()
      {zone, player, guid} = iruki_fight()
      {bx, by, bz} = through_annihilate(zone, guid, player)

      # the circle is cast at the player (the client draws it on them and moves it with them)
      tag = {:meteor, 1, player}
      assert eventually(fn -> Enum.any?(actions(zone), &match?({_, {:cast, {:spawned, ^tag}, 76_269, ^player, [target_visuals: false]}}, &1)) end, 2_000), "the circle is not cast at the player"

      # it stops where the player is (follow_ms 1.5 s): its caster goes, a field unit stands there and casts the landing
      there = {bx + 12.0, by, bz}
      Instance.player_moved(zone, player, there, {0.0, 0.0, 0.0})
      assert eventually(fn -> state_of(zone, guid).meteors |> Map.values() |> Enum.all?(&(&1.at != nil)) end, 2_000), "the circle did not stop"
      assert eventually(fn -> creatures_of(zone, 67_838, there, 1.0) != [] end, 1_000), "no field where the player stood"
      assert Enum.any?(actions(zone), &match?({_, {:despawn, {:spawned, ^tag}}}, &1)), "the circle's caster stayed"
      assert Enum.any?(actions(zone), &match?({_, {:cast, {:spawned, {:field, 1, ^player}}, 76_271, {:spawned, {:field, 1, ^player}}, [spared: _]}}, &1))

      # the player walks off and it stays
      away = {bx + 30.0, by, bz}
      Instance.player_moved(zone, player, away, {0.0, 0.0, 0.0})
      Process.sleep(200)
      assert creatures_of(zone, 67_838, there, 1.0) != []
      assert creatures_of(zone, 67_838, away, 3.0) == []

      # nobody in it: the meteor lands (drop_ms 0.5 s) and hurts nobody
      Process.sleep(500)
      refute_received {:creature_spell, 76_532, _}

      # someone steps in while the ground burns: hurt every tick
      Instance.player_moved(zone, player, there, {0.0, 0.0, 0.0})
      assert_receive {:creature_spell, 76_532, [^player]}, 1_000
      assert_receive {:creature_spell, 76_532, [^player]}, 1_000

      # the field goes (field_ms 2 s) with its unit
      assert eventually(fn -> creatures_of(zone, 67_838, there, 2.0) == [] end, 3_000), "the field stayed"
      flush_creature_spells()
      Process.sleep(600)
      refute_received {:creature_spell, 76_532, _}
    end

    # (a tester, 2026-12-08: after one hit the ground kept hurting them as they ran away. The field unit's 76271 proxies
    # 76278 2.5 s on, and 76278 put its periodic 76532 on every unit in the circle, which went with them.)
    test "the ground hurts only who stands in it: standing in it as it lands, then leaving, nothing follows the player" do
      _ = capture_creature_spells()
      {zone, player, guid} = iruki_fight(meteor: %{"cast_after_ms" => 600, "follow_ms" => 5_500, "drop_ms" => 2_750, "tick_ms" => 1_000, "field_ms" => 8_000})
      {bx, by, bz} = through_annihilate(zone, guid, player)
      assert eventually(fn -> state_of(zone, guid).meteors |> Map.values() |> Enum.all?(&(&1.at != nil)) end, 7_000)

      # in it as it lands and as the field unit's chain runs (76271 1.5 s, then 76278), then far away
      Process.sleep(4_000)
      Instance.player_moved(zone, player, {bx + 40.0, by, bz}, {0.0, 0.0, 0.0})
      Process.sleep(200)
      flush_creature_spells()
      health = player_health(zone, player)
      Process.sleep(3_000)

      {:messages, msgs} = Process.info(self(), :messages)
      chain = for {:creature_spell, id, hit} <- msgs, id in [76_271, 76_278, 76_532], player in hit, do: id
      assert chain == [], "the player was hit away from the ground by #{inspect(chain)}"
      assert player_health(zone, player) == health, "the player lost health away from the ground"
    end

    # (a tester, 2026-12-08: the shield stayed on him after the interrupt. 76300 proxies Shielded 76301; his Dispel 76302
    # takes it, as Gromka's 76203 takes her 76202.)
    test "an interrupt ends his shield: Shielded goes with his Dispel" do
      {zone, player, guid} = iruki_fight()
      through_annihilate(zone, guid, player)
      assert eventually(fn -> 76_301 in aura_ids(zone, guid) end, 5_000), "Shielded"
      trigger(zone, script_name(zone, guid), :on_interrupted, [[76_300]])
      assert eventually(fn -> 76_301 not in aura_ids(zone, guid) end, 3_000), "Shielded outlasts the interrupt"
      assert 76_302 in casts(zone), "his Dispel"
    end

    # (a tester, 2026-12-08: as Annihilate ended the player flinched as if hit, in the bubble, taking nothing. The circle
    # 76269 names them as its target, and a TargetInfo with 0x4 plays the spell's target visuals, a wound among them, on
    # its unit: `Caster.target_info_flags/3`. The circle's own drawing goes by the cast's primary target, not by 0x4.)
    test "the circle is drawn on the player without playing a hit on them: their entry in its Go has no 0x4" do
      {zone, player, guid} = iruki_fight(meteor: %{"follow_ms" => 3_000})
      through_annihilate(zone, guid, player)
      {:ok, cast_id, _} = BezgelorProtocol.PacketReader.read_uint32(BezgelorProtocol.PacketReader.new(await_spell_start(76_269)))
      flags = await_go_flags(cast_id, player, 2_000)
      assert flags != nil, "the player is not in the circle's Go"
      assert Bitwise.band(flags, 0x2) != 0, "the player is not its primary target"
      assert Bitwise.band(flags, 0x4) == 0, "the circle plays its target visuals on the player (flags #{flags})"
    end

    # A ServerSpellGo of cast `cast_id`: the TargetFlags of `unit`'s TargetInfo (nil when it has none).
    defp await_go_flags(cast_id, unit, timeout) do
      receive do
        {:sent, :server_spell_go, <<^cast_id::little-32, _::binary>> = data, _} ->
          alias BezgelorProtocol.PacketReader, as: R
          r = R.new(data)
          {:ok, _, r} = R.read_uint32(r)
          {:ok, _, r} = R.read_bits(r, 1)
          r = Enum.reduce(1..3, r, fn _, r -> elem(R.read_float32(r), 2) end)
          {:ok, count, r} = R.read_bits(r, 8)

          # (only the first TargetInfo: the circle's Go has the one, its player)
          if count > 0 do
            {:ok, id, r} = R.read_uint32(r)
            {:ok, _ndx, r} = R.read_bits(r, 8)
            {:ok, flags, _} = R.read_bits(r, 8)
            if id == unit, do: flags
          end
      after
        timeout -> nil
      end
    end

    # (a tester's review of reference videos, 2026-12-08: Annihilate clears the meteors on the ground as its cast starts,
    # so their red can never cover the safe zone)
    test "Annihilate clears Meteor Fire's ground as its cast starts; the next Meteor Fire comes after it" do
      # (the first field burns 30 s, longer than the whole second set here)
      {zone, player, guid} = iruki_fight(meteor: %{"field_ms" => 30_000})
      through_annihilate(zone, guid, player)
      assert eventually(fn -> state_of(zone, guid).meteors != %{} and state_of(zone, guid).meteors |> Map.values() |> Enum.all?(&(&1.at != nil)) end, 3_000)
      assert eventually(fn -> creatures_of(zone, 67_838, iruki_at(), 200.0) != [] end, 1_000), "the first field did not land"
      assert eventually(fn -> 76_300 in casts(zone) end, 2_000)
      trigger(zone, script_name(zone, guid), :on_interrupted, [[76_300]])

      health_pct(zone, guid, player, 32)
      assert eventually(fn -> state_of(zone, guid).donut != nil end, 6_000), "no second Annihilate"
      assert eventually(fn -> creatures_of(zone, 67_838, iruki_at(), 200.0) == [] end, 1_000), "the ground still burns as Annihilate starts"
      assert state_of(zone, guid).meteors == %{}

      %{donut: %{position: bubble}} = state_of(zone, guid)
      Instance.player_moved(zone, player, bubble, {0.0, 0.0, 0.0})
      trigger(zone, script_name(zone, guid), :on_timer, [:annihilate_end, nil])
      assert eventually(fn -> Enum.count(casts_at_spawned(zone), &(&1 == 76_269)) == 2 end, 2_000), "no second Meteor Fire"
      assert eventually(fn -> state_of(zone, guid).meteors |> Map.values() |> Enum.all?(&(&1.volley == 2)) end, 2_000)
    end

    # (TelegraphDamage 14078 has neither 0x1000 nor 0x4000: the client places it by its targetTypeFlags, 2, on the cast's
    # primary target: docs/research/2026-10-13-telegraph-rows.md. A unit moved after the player from the server lagged.)
    test "the circle follows on the client: its cast names the player as its primary target, and nothing is moved after them" do
      {zone, player, guid} = iruki_fight(meteor: %{"follow_ms" => 3_000})
      {bx, by, bz} = through_annihilate(zone, guid, player)
      data = await_spell_start(76_269)
      {caster, target, _} = spell_start_units(data)
      assert target == player, "the circle is drawn on #{target}, not the player"
      refute caster == player

      for n <- 1..10 do
        Instance.player_moved(zone, player, {bx + 0.7 * n, by, bz}, {0.0, 0.0, 0.0})
        Process.sleep(100)
      end

      refute Enum.any?(actions(zone), &match?({_, {:move_to, {:spawned, {:meteor, _, _}}, _, _}}, &1)), "a unit is moved after the player"
    end

    test "Annihilate takes the place of his next swing: it begins when that swing was due, and he does not swing then" do
      {zone, player, guid} = iruki_fight(auto_attack: [76_263])
      swings = fn -> Map.get(Instance.get_creature(zone, guid), :swing, 0) end
      # just after a swing, so the next is a whole interval away
      first = swings.()
      assert eventually(fn -> swings.() > first end, 6_000), "he does not swing"
      due = Instance.get_creature(zone, guid).next_attack_at
      before = swings.()
      health_pct(zone, guid, player, 65)

      Process.sleep(100)
      if due - System.monotonic_time(:millisecond) > 300, do: assert(state_of(zone, guid).donut == nil, "Annihilate began at once")
      assert eventually(fn -> state_of(zone, guid).donut != nil end, 6_000), "no Annihilate"
      assert System.monotonic_time(:millisecond) >= due - 300, "Annihilate began before his swing was due"
      assert swings.() == before, "he swung as well"
    end

    test "after a set he only attacks: the interrupt that gets through gives a Moment of Opportunity, and no Meteor Fire or Annihilate follows until 33%" do
      {zone, player, guid} = iruki_fight()
      through_annihilate(zone, guid, player)
      assert eventually(fn -> 76_300 in casts(zone) end, 4_000), "no Shield and Destroy after Annihilate"
      assert Instance.get_creature(zone, guid).script_flags.moo_spell == 76_303
      trigger(zone, script_name(zone, guid), :on_interrupted, [[76_300]])
      refute untouchable?(zone, guid)

      assert eventually(fn -> state_of(zone, guid).meteors == %{} end, 4_000), "Meteor Fire did not end"
      health_pct(zone, guid, player, 40)
      Process.sleep(1_000)
      assert state_of(zone, guid).volleys == 1, "a second Meteor Fire"
      assert state_of(zone, guid).donut == nil
      assert Enum.count(casts(zone), &(&1 == 76_300)) == 1, "a second Shield and Destroy"
    end

    test "at 33% the set comes once more, and after it he only attacks until he dies" do
      {zone, player, guid} = iruki_fight()
      through_annihilate(zone, guid, player)
      assert eventually(fn -> 76_300 in casts(zone) end, 4_000)
      trigger(zone, script_name(zone, guid), :on_interrupted, [[76_300]])

      through_annihilate(zone, guid, player, 32)
      assert untouchable?(zone, guid)
      assert eventually(fn -> Enum.count(casts(zone), &(&1 == 76_300)) == 2 end, 4_000), "no second Shield and Destroy"
      trigger(zone, script_name(zone, guid), :on_interrupted, [[76_300]])

      health_pct(zone, guid, player, 5)
      Process.sleep(1_000)
      assert state_of(zone, guid).donut == nil
      assert Enum.count(casts(zone), &(&1 == 76_300)) == 2, "a third Shield and Destroy"
    end

    test "passing 33% during the first set: the second set begins when the first is over" do
      {zone, player, guid} = iruki_fight()
      through_annihilate(zone, guid, player)
      assert eventually(fn -> 76_300 in casts(zone) end, 4_000)
      trigger(zone, script_name(zone, guid), :on_interrupted, [[76_300]])
      # (the same hit takes him from 65% to 20%: phases 2 and 3 are both reached)
      health_pct(zone, guid, player, 20)
      assert eventually(fn -> state_of(zone, guid).donut != nil end, 6_000), "no second Annihilate"
    end

    test "a wipe takes the meteors and the anchor away and the next pull starts from the beginning" do
      {zone, player, guid} = iruki_fight()
      through_annihilate(zone, guid, player)
      assert eventually(fn -> meteors(zone) == 1 end, 2_000)
      trigger(zone, script_name(zone, guid), :on_evade, [])
      assert eventually(fn -> creatures_of(zone, 67_838, iruki_at(), 200.0) == [] end, 2_000), "the meteor stayed"
      assert %{set: nil, sets: 0, meteors: %{}, donut: nil} = state_of(zone, guid)
    end
  end

  # -- Seek-N-Slaughter ----------------------------------------------------------------------------

  describe "Seek-N-Slaughter" do
    # A point `dx` m east and `dz` m south of his spawn point.
    defp seek_at(dx, dz \\ 0.0), do: {elem(@seek_home, 0) + dx, elem(@seek_home, 1), elem(@seek_home, 2) + dz}

    test "no armor to break, except during Barrage (2 points, the tank's 8 s cast); an interrupt that gets through cancels it" do
      capture_events()
      spec = spec(@seek, abilities: ["Barrage"], first: 150, every: 60_000)
      {zone, _player, guid} = fight(@seek, spec, @seek_home, seek_at(4.0)) |> pull()
      assert armor_of(zone, guid) == -1
      assert eventually(fn -> 76_262 in casts(zone) end, 4_000), "Barrage"
      assert armor_of(zone, guid) == 2
      await_spell_start(76_262)

      trigger(zone, script_name(zone, guid), :on_interrupted, [[76_262]])
      assert armor_of(zone, guid) == -1
      assert_receive {:encounter_event, :mechanic, %{mechanic: "barrage", outcome: "interrupted"}}, 2_000

    end

    # (the tester's reference videos, 2026-12-09: Homing Missile at 10 s, then every 25 s; Barrage at 15 s, then 25 s
    # after the cast finishes or from the moment the Moment of Opportunity starts)
    test "the footage's cadences: Homing Missile 10 s then every 25 s; Barrage 15 s, then 25 s after it ends" do
      assert %{first_ms: 10_000, every_ms: 25_000, jitter_ms: 0} = ability(@seek, "Homing Missile")
      assert %{first_ms: 15_000, every_ms: nil, jitter_ms: 0} = ability(@seek, "Barrage")
      assert spec_for(@seek).extra["barrage_every_ms"] == 25_000

      spec = spec(@seek, abilities: ["Barrage"], first: 150, every: nil)
      {zone, _player, guid} = fight(@seek, spec, @seek_home, seek_at(4.0)) |> pull()
      assert eventually(fn -> 76_262 in casts(zone) end, 4_000), "Barrage"
      next? = fn -> Enum.any?(actions(zone), &match?({_, {:timer, {:ability, 0}, 25_000}}, &1)) end
      refute next?.(), "the next Barrage is timed from its start"

      # the cast runs its course: the next one 25 s on
      trigger(zone, script_name(zone, guid), :on_timer, [:barrage_end, nil])
      assert eventually(next?, 1_000), "no next Barrage after the cast finished"
    end

    test "an interrupted Barrage comes again 25 s from the moment his Moment of Opportunity starts" do
      spec = spec(@seek, abilities: ["Barrage"], first: 150, every: nil)
      {zone, _player, guid} = fight(@seek, spec, @seek_home, seek_at(4.0)) |> pull()
      assert eventually(fn -> 76_262 in casts(zone) end, 4_000), "Barrage"
      next? = fn -> Enum.any?(actions(zone), &match?({_, {:timer, {:ability, 0}, 25_000}}, &1)) end
      refute next?.()

      trigger(zone, script_name(zone, guid), :on_interrupted, [[76_262]])
      assert next?.(), "the next Barrage is not timed from the interrupt"
      assert script_errors(zone) == []
    end

    test "when the cast runs its course the armor closes by itself" do
      spec = spec(@seek, abilities: ["Barrage"], first: 150, every: 60_000)
      {zone, _player, guid} = fight(@seek, spec, @seek_home, seek_at(4.0)) |> pull()
      assert eventually(fn -> armor_of(zone, guid) == 2 end, 4_000)
      trigger(zone, script_name(zone, guid), :on_timer, [:barrage_end, nil])
      assert armor_of(zone, guid) == -1
      assert state_of(zone, guid).barrage == false
    end

    test "the Homing Missile circle falls from a unit on a player; the bomb is a creature that explodes (Explosion, 20 s) unless killed" do
      spec = spec(@seek, abilities: ["Homing Missile", "Spawn Battlebot"], first: 150, every: 60_000, stagger: 500)
      {zone, _player, _guid} = fight(@seek, spec, @seek_home, seek_at(10.0)) |> pull()
      assert eventually(fn -> 76_282 in casts_at_spawned(zone) end, 5_000), "Homing Missile from a hazard unit"
      assert eventually(fn -> 67_724 in spawned_ids(zone) end, 5_000), "a Bomb-O-Tron"
      assert eventually(fn -> length(creatures_of(zone, 67_724, @seek_home, 1.0)) == 1 end, 3_000)

      bomb_spec = spec(67_724, abilities: ["Explosion"], first: 150, every: 60_000)
      zone2 = start_zone(scripts: [{:map, :all, Spawner, nil}, {:creature, [67_724], Encounter, bomb_spec}])
      player2 = join(zone2, position: {4.0, 0.0, 0.0})
      Instance.scripts(zone2, {:signal_maps, :spawn, {67_724, {0.0, 0.0, 0.0}, 10}})
      bomb = eventually(fn -> with [c | _] <- creatures_of(zone2, 67_724, {0.0, 0.0, 0.0}, 5.0), do: c.entity.guid end, 3_000)
      {:ok, :damaged, _} = damage(zone2, bomb, player2, 1)
      assert eventually(fn -> 76_342 in casts(zone2) end, 4_000), "the fuse is the 20 s Explosion cast"
    end

    test "one phase; he swings in melee (Punch, Bash: 5 m) and his armor is unbreakable but for Barrage" do
      s = spec_for(@seek)
      assert [%{id: 1}] = s.phases
      assert s.auto_attack == [76_176, 76_177]
      assert s.interrupt_armor == -1 and s.interrupt_armor_recharge == false
      assert ability(@seek, "Barrage").spell4_id == 76_262
    end

    # (the tester, 2026-12-09: a random person in the group, as far as the spell reaches: Spell4 76282 maxRange 60 m)
    test "Homing Missile picks anyone alive within the spell's 60 m, not only within the usual 40 m" do
      assert ability(@seek, "Homing Missile").target_range == :spell
      {:ok, %{max_range: 60.0}} = BezgelorData.Store.get(:spells, 76_282)
      spec = spec(@seek, abilities: ["Homing Missile"], first: 150, every: 60_000)
      # (the only player 50 m off: out of the 40 m, within the 60 m)
      {zone, far, _guid} = fight(@seek, spec, @seek_home, seek_at(50.0)) |> pull()
      assert eventually(fn -> Enum.any?(actions(zone), &match?({_, {:cast, {:spawned, _}, 76_282, ^far}}, &1)) end, 3_000), "the player 50 m off was not picked"
      assert script_errors(zone) == []
    end

    # (TelegraphDamage 14093 has neither 0x1000 nor 0x4000: the client places it by its targetTypeFlags, 2, on the cast's
    # primary target, as Iruki's Meteor Fire circle. Cast at the unit's own place, the circle stayed where the player was.)
    test "Homing Missile: the circle is cast at one player and goes with them; when it fills it hurts who stands within 5 m of them, not the group they left" do
      _ = capture_creature_spells()
      spec = spec(@seek, abilities: ["Homing Missile"], first: 150, every: 60_000)
      {zone, carrier, guid} = fight(@seek, spec, @seek_home, seek_at(4.0)) |> pull()
      # (the carrier alone within the boss's 40 m of picks at first; the group comes after)
      data = await_spell_start(76_282)
      {caster, target, _} = spell_start_units(data)
      assert target == carrier, "the circle is drawn on #{target}, not the player"
      refute caster == guid, "the boss casts it himself"
      assert Enum.any?(actions(zone), &match?({_, {:cast, {:spawned, _}, 76_282, ^carrier}}, &1))

      # the group stands where the circle began; the carrier walks out of it
      group = join(zone, id: 7_711, position: seek_at(4.0, 1.0))
      buddy = join(zone, id: 7_712, position: seek_at(22.0, 1.0))
      for n <- 1..6, do: (Instance.player_moved(zone, carrier, seek_at(4.0 + 3.0 * n), {0.0, 0.0, 0.0}); Process.sleep(100))

      assert_receive {:creature_spell, 76_304, hit}, 10_000
      assert carrier in hit, "the missile missed its carrier"
      assert buddy in hit, "nobody beside the carrier was hit"
      refute group in hit, "the group the carrier left was hit"
      refute Enum.any?(actions(zone), &match?({_, {:move_to, {:spawned, _}, _, _}}, &1)), "a unit is moved after the player"
    end

    test "a Bomb-O-Tron's fuse runs from the moment it appears, nobody near it; it explodes after 20 s unless it is killed" do
      _ = capture_creature_spells()
      spec = spec(@seek, abilities: ["Spawn Battlebot"], first: 150, every: 60_000)
      bomb_spec = spec_for(67_724)
      # (the player 60 m off: no bomb is pulled; the boss stands still)
      {zone, player, guid} = fight(@seek, spec, @seek_home, seek_at(60.0), extra: [{:creature, [67_724], Encounter, bomb_spec}]) |> pull()
      assert eventually(fn -> length(creatures_of(zone, 67_724, @seek_home, 1.0)) == 1 end, 3_000), "a Bomb-O-Tron"
      started = System.monotonic_time(:millisecond)
      trigger(zone, script_name(zone, guid), :on_timer, [{:ability, 0}, nil])
      assert eventually(fn -> length(creatures_of(zone, 67_724, @seek_home, 1.0)) == 2 end, 3_000), "a second Bomb-O-Tron"
      assert eventually(fn -> Enum.count(casts(zone), &(&1 == 76_342)) == 2 end, 2_000), "the fuse waits for a pull"
      [first, _second] = creatures_of(zone, 67_724, @seek_home, 1.0) |> Enum.sort_by(& &1.entity.guid)

      # the first is killed; the second goes off 20 s after it appeared, and hits the player 60 m off
      {:ok, _, _} = damage(zone, first.entity.guid, player, 1_000_000)
      assert_receive {:creature_spell, 76_342, hit}, 22_000
      assert player in hit
      assert System.monotonic_time(:millisecond) - started >= 19_000, "it went off before its 20 s"
      refute_receive {:creature_spell, 76_342, _}, 1_500
    end

    # (the tester's reference videos, 2026-12-09: in place of a swing, at 75%, 50% and 25% of his health; not on a timer.
    # The tester, 2026-12-09: "going straight from 75 to 25 in one MoO should only spawn one bomb", like a phase skip)
    # (the tester, 2026-12-09: each bomb comes with the warning "Destroy the Bomb-O-Tron before it detonates!",
    # LocalizedText 634999, shown to the whole group as an Urgent story panel)
    test "he puts down a Bomb-O-Tron at 75%, 50% and 25% of his health; thresholds passed in one hit give one bomb; each comes with its warning" do
      assert spec_for(@seek).extra["bomb_at_health"] == [75, 50, 25]
      spec = spec(@seek, abilities: ["Spawn Battlebot"], first: 3_600_000, every: nil)
      {zone, player, guid} = fight(@seek, spec, @seek_home, seek_at(4.0)) |> pull()
      bombs = fn -> length(creatures_of(zone, 67_724, @seek_home, 1.0)) end

      warnings = fn ->
        Enum.count(actions(zone), &match?({_, {:packet, :players, %ServerStoryPanelCustomShow{text_id: 634_999, panel_type: 6, duration_ms: 5_000}}}, &1))
      end

      health_pct(zone, guid, player, 80)
      Process.sleep(500)
      assert bombs.() == 0, "a bomb before 75%"
      assert warnings.() == 0, "a warning before 75%"

      health_pct(zone, guid, player, 74)
      assert eventually(fn -> bombs.() == 1 end, 2_000), "no bomb at 75%"
      assert warnings.() == 1, "no warning with the bomb"

      # one hit past 50% and 25%: one bomb, the other threshold is skipped
      health_pct(zone, guid, player, 20)
      assert eventually(fn -> bombs.() == 2 end, 2_000), "no bomb after 50% and 25%"
      Process.sleep(500)
      assert bombs.() == 2, "a bomb for each threshold of one hit"
      assert warnings.() == 2, "one warning per bomb"
      assert script_errors(zone) == []
    end

    test "while he cannot act the bomb waits, and thresholds passed meanwhile in separate hits add none" do
      # (Barrage, an 8 s cast, first; the bomb ability never starts by itself)
      spec = spec(@seek, abilities: ["Barrage", "Spawn Battlebot"], first: 150, every: 60_000, stagger: 3_600_000)
      {zone, player, guid} = fight(@seek, spec, @seek_home, seek_at(4.0)) |> pull()
      bombs = fn -> length(creatures_of(zone, 67_724, @seek_home, 1.0)) end
      assert eventually(fn -> 76_262 in casts(zone) end, 4_000), "Barrage"

      health_pct(zone, guid, player, 74)
      health_pct(zone, guid, player, 45)
      Process.sleep(500)
      assert bombs.() == 0, "a bomb while he casts"

      # the cast is over: one bomb for 75% and 50%
      assert eventually(fn -> bombs.() == 1 end, 10_000), "no bomb when Barrage ended"
      Process.sleep(1_000)
      assert bombs.() == 1, "a bomb for each threshold passed while he cast"

      health_pct(zone, guid, player, 20)
      assert eventually(fn -> bombs.() == 2 end, 2_000), "no bomb at 25%: #{inspect(Map.take(state_of(zone, guid), [:bombs_at, :bomb_due, :phase]))} #{inspect(Instance.get_creature(zone, guid).entity.health)} #{bombs.()}"
      assert script_errors(zone) == []
    end

    # (the tester's reference videos, 2026-12-09: a killed bomb fades away, with no death animation and no body left)
    test "a Bomb-O-Tron killed mid-fuse: its Explosion is called off for the client, and it is gone at once" do
      bomb_spec = spec_for(67_724)
      spec = spec(@seek, abilities: ["Spawn Battlebot"], first: 150, every: 60_000)
      {zone, player, _guid} = fight(@seek, spec, @seek_home, seek_at(60.0), extra: [{:creature, [67_724], Encounter, bomb_spec}]) |> pull()
      start = BezgelorWorld.Test.SpellPacketDecode.start(await_spell_start(76_342))
      [bomb] = creatures_of(zone, 67_724, @seek_home, 1.0)
      {:ok, :killed, _} = damage(zone, bomb.entity.guid, player, 1_000_000)

      interrupted =
        receive_until(
          fn
            {:sent, :server_spell_interrupted1, <<id::little-32, _::binary>>, _} -> id == start.server_unique_id
            _ -> false
          end,
          2_000
        )

      # (that it never lands, whoever stands near: "a Bomb-O-Tron's fuse runs from the moment it appears", above)
      assert interrupted, "no ServerSpellInterrupted1 for the Explosion cast"
      assert eventually(fn -> Instance.get_creature(zone, bomb.entity.guid) == nil end, 1_000), "its body stays"
      assert script_errors(zone) == []
    end

    defp receive_until(fun, ms) do
      receive do
        msg -> if fun.(msg), do: true, else: receive_until(fun, ms)
      after
        ms -> false
      end
    end

    # (the tester's reference videos, 2026-12-09: no circle on the ground under a Bomb-O-Tron, only its cast bar; the
    # group runs to it to kill it. TelegraphDamage 14112 has 0x4000: the client draws it only where the server says.)
    test "a Bomb-O-Tron's Explosion shows its cast bar but no circle: its Start names no telegraph" do
      bomb_spec = spec_for(67_724)
      assert [%{name: "Explosion", draw_telegraphs: false}] = bomb_spec.abilities
      spec = spec(@seek, abilities: ["Spawn Battlebot"], first: 150, every: 60_000)
      {_zone, _player, _guid} = fight(@seek, spec, @seek_home, seek_at(60.0), extra: [{:creature, [67_724], Encounter, bomb_spec}]) |> pull()
      start = BezgelorWorld.Test.SpellPacketDecode.start(await_spell_start(76_342))
      assert start.telegraphs == [], "the bomb's circle is drawn: #{inspect(start.telegraphs)}"
    end
  end

  # -- Icebox Mk. 2 --------------------------------------------------------------------------------

  describe "Icebox Mk. 2" do
    # (the machine 20 m east of him, where the test can see it; the dungeon puts it in the middle of the arena)
    @machine_at {20.0, 0.0, 0.0}

    # (the machine stands from the start, with its own kit, as the map script's phase spawns it in the dungeon)
    defp icebox_fight(opts \\ []) do
      spec = spec(@icebox, abilities: Keyword.get(opts, :abilities, []), first: 150, every: 60_000)
      {zone, _, _} = fight = fight(@icebox, spec, {0.0, 0.0, 0.0}, {4.0, 0.0, 0.0}, extra: [{:creature, [67_738], Encounter, spec_for(67_738)}])
      Instance.scripts(zone, {:signal_maps, :spawn, {67_738, @machine_at, 10}})
      assert eventually(fn -> length(machines(zone)) == 1 end, 3_000), "no Frost Machine at the start"
      pull(fight)
    end

    defp machines(zone), do: creatures_of(zone, 67_738, @machine_at, 200.0)
    defp mechs(zone), do: creatures_of(zone, 68_242, @machine_at, 200.0)
    defp living_mechs(zone), do: Enum.count(mechs(zone), &(&1.ai.state != :dead and &1.entity.health > 0))
    defp yaw_of(zone, guid), do: elem(Instance.get_creature(zone, guid).entity.rotation, 0)
    # (the casts the machine was told to make, and at whom)
    defp machine_casts(zone, machine), do: for({_, {:cast, ^machine, spell, target, _}} <- actions(zone), do: {spell, target})

    # (the machine's first cast, 18 s after the pull, at once)
    defp first_blast(zone, guid), do: trigger(zone, script_name(zone, guid), :on_timer, [:frost_blast, nil])

    # (the machine's next cast at once; `n`: the cast it is)
    defp blast(zone, guid, n) do
      trigger(zone, script_name(zone, guid), :on_timer, [:frost_blast, nil])
      assert eventually(fn -> state_of(zone, guid).blasts == n end, 2_000), "cast #{n}"
    end

    # (what the script told players and Phineas, in order)
    # (the actions from the latest cast's alert on: that cast's)
    defp since_alert(zone) do
      acts = actions(zone)
      last = acts |> Enum.with_index() |> Enum.filter(&match?({{_, {:packet, :players, %BezgelorProtocol.Packets.World.ServerStoryPanelCustomShow{}}}, _}, &1)) |> List.last() |> elem(1)
      Enum.drop(acts, last)
    end

    defp datachron(zone), do: for({_, {:packet, :players, %BezgelorProtocol.Packets.World.Chat.ServerChat{channel_type: 23, text: t}}} <- actions(zone), do: t)

    defp alerts(zone), do: for({_, {:packet, :players, %BezgelorProtocol.Packets.World.ServerStoryPanelCustomShow{text_id: id, panel_type: 6}}} <- actions(zone), do: id)

    # (the four quadrants: yaw 0 faces -Z)
    defp degrees(yaw), do: Integer.mod(round(yaw * 180 / :math.pi()), 360)

    test "the data: unbreakable armor, Blast, the machine's first cast at 18 s, its 10 s cast and aura, mechs from the second cast, the alert, Phineas's lines" do
      spec = spec_for(@icebox)
      assert spec.interrupt_armor == -1
      assert Enum.map(spec.phases, &{&1.id, &1.health_below}) == [{1, 100.0}]
      assert names(spec) == ["Blast"]
      assert %{spell4_id: 76_460, target: :target, every_ms: 8_000} = ability(@icebox, "Blast")

      assert %{"creature" => 67_738, "first_ms" => 18_000, "spell" => 79_253, "cast_ms" => 10_000, "aura_ms" => 10_000, "tick_ms" => 1_000, "gap_ms" => 0,
               "aura_telegraphs" => [14_164, 14_207], "damage_spell" => 77_408, "safe_yaw_degrees" => [45, 135, 225, 315],
               "mechs" => %{"creature" => 68_242, "count" => 3, "from_cast" => 2, "chances" => 3}, "at" => [-19_777.14, -946.84, -29_457.42],
               "alert_text" => 635_000, "lines" => %{"speaker" => 68_342, "first_cast" => 642_039, "mechs" => [642_041, 642_040], "mechs_every" => 7}} =
               spec.extra["frost_machine"]

      # (the client's texts)
      assert {:ok, "Beware! The Frost Machine has activated!"} = BezgelorData.get_text(635_000)
      assert {:ok, "The contestants are up against another dangerous area!"} = BezgelorData.get_text(642_039)
      assert {:ok, "These new challengers are extra deadly" <> _} = BezgelorData.get_text(642_041)
      assert {:ok, "Additional enemies can target anyone" <> _} = BezgelorData.get_text(642_040)

      assert %{"spell" => 79_254, "creature" => 71_207} = spec_for(@icebox_vet).extra["frost_machine"]
      # (the cast is the client's 10 s row, its aura lasts 10 s and ticks every second, and the damage row is an instant hit)
      assert {:ok, %{cast_time: 10_000}} = BezgelorData.Store.get(:spells, 79_253)
      assert {:ok, %{duration: 10_000}} = BezgelorData.Store.get(:spells, 76_576)
      assert {:ok, %{cast_time: 0, duration: 0}} = BezgelorData.Store.get(:spells, 77_408)
      # (the machine stands in the middle of the arena, where the objective's location is, and appears with him)
      assert Enum.find(doc()["anchors"], &(&1["world_location_id"] == 50_174))["position"] == spec.extra["frost_machine"]["at"]
      machine = Enum.find(doc()["spawns"], &(&1["id"] == "pa-frost-machine"))
      boss = Enum.find(doc()["spawns"], &(&1["id"] == "pa-icebox"))
      assert %{"phase" => 5, "creature_id" => %{"normal" => 67_738}} = machine
      assert machine["position"] == spec.extra["frost_machine"]["at"]
      assert boss["phase"] == 5
      # (he stands a little in front of it, towards the Seminar's ready circle the group comes from)
      [mx, _, mz] = machine["position"]
      [bx, _, bz] = boss["position"]
      [sx, _, sz] = doc()["routes"]["transfers"]["positions"]["seminar"]
      assert_in_delta :math.sqrt((bx - mx) ** 2 + (bz - mz) ** 2), 6.0, 0.1
      assert :math.sqrt((bx - sx) ** 2 + (bz - sz) ** 2) < :math.sqrt((mx - sx) ** 2 + (mz - sz) ** 2) - 5.0
      # (it casts only when he tells it to)
      assert spec_for(67_738).abilities == []
    end

    test "he Blasts his target and cannot be interrupted; the Frost Machine stands from the start and first casts 18 s after the pull, whatever his health, and there is never a second" do
      capture_events()
      {zone, player, guid} = icebox_fight(abilities: ["Blast"])
      [machine] = machines(zone)
      assert eventually(fn -> 76_460 in casts(zone) end, 4_000), "Blast"
      assert Enum.any?(actions(zone), &match?({_, {:cast, :self, 76_460, :target}}, &1)), "Blast at another than his target"
      # (armor that cannot be broken, -1: he has nothing to interrupt)
      assert armor_of(zone, guid) == -1, "his interrupt armor can be broken"
      # (the pull starts the machine's clock: its first cast 18 s later, and his health does not bring it sooner)
      assert_receive {:encounter_event, :mechanic, %{mechanic: "frost_machine", outcome: "active"}}, 2_000
      assert Enum.count(actions(zone), &match?({_, {:timer, :frost_blast, 18_000}}, &1)) == 1
      health_pct(zone, guid, player, 60)
      Process.sleep(500)
      assert machine_casts(zone, machine.entity.guid) == [], "the Frost Machine cast before its 18 s"
      assert Enum.count(actions(zone), &match?({_, {:timer, :frost_blast, _}}, &1)) == 1, "his health started the machine"
      first_blast(zone, guid)
      assert eventually(fn -> {79_253, machine.entity.guid} in machine_casts(zone, machine.entity.guid) end, 3_000), "no Frost Blast at 18 s"
      health_pct(zone, guid, player, 45)
      Process.sleep(1_000)
      assert length(machines(zone)) == 1, "a second Frost Machine"
      # (the one spawn is the test's, standing in for the map script's)
      assert Enum.count(actions(zone), &match?({_, {:spawn, 67_738, _, _}}, &1)) == 1, "he spawned a machine"
      assert armor_of(zone, guid) == -1
    end

    test "the machine cannot be attacked; it faces one quarter of the room, the safe one, between the world's axes, and casts the 10 s Frost Blast; no mechs come with the first cast, three with the second" do
      {zone, player, guid} = icebox_fight()
      [machine] = machines(zone)
      first_blast(zone, guid)
      assert eventually(fn -> {79_253, machine.entity.guid} in machine_casts(zone, machine.entity.guid) end, 3_000), "no Frost Blast"
      %{safe: safe, blasts: 1} = state_of(zone, guid)
      Process.sleep(300)
      assert mechs(zone) == [], "mechs with the first cast"
      assert safe in [45, 135, 225, 315]
      assert degrees(yaw_of(zone, machine.entity.guid)) == safe, "it does not face the safe quadrant"
      flags = Instance.get_creature(zone, machine.entity.guid).script_flags
      assert %{invulnerable: true, untargetable: true, passive: true} = Map.take(flags, [:invulnerable, :untargetable, :passive])
      assert match?({:error, _}, damage(zone, machine.entity.guid, player, 1)), "the machine takes damage"

      blast(zone, guid, 2)
      assert eventually(fn -> length(mechs(zone)) == 3 end, 3_000), "three Melee Mechs with the second cast"
      for {_, {:spawn, 68_242, at, _}} <- actions(zone), do: assert(distance(at, @machine_at) <= 4.5, "a mech far from the machine")
    end

    test "the next cast comes as the aura of the last one ends (10 s cast, 10 s aura), toward another quadrant; each cast shows the alert" do
      capture_events()
      {zone, _player, guid} = icebox_fight()
      first_blast(zone, guid)
      assert eventually(fn -> state_of(zone, guid).blasts == 1 end, 3_000)
      # (the 10 s cast, then the 10 s aura; the frost's ten ticks from the cast's end)
      assert Enum.any?(actions(zone), &match?({_, {:timer, :frost_blast, 20_000}}, &1))
      assert Enum.any?(actions(zone), &match?({_, {:timer, :frost_tick, 10_000, 10}}, &1))
      [machine] = machines(zone)

      quadrants =
        for n <- 2..9 do
          %{safe: before} = state_of(zone, guid)
          trigger(zone, script_name(zone, guid), :on_timer, [:frost_blast, nil])
          assert eventually(fn -> state_of(zone, guid).blasts == n end, 2_000)
          %{safe: safe} = state_of(zone, guid)
          refute safe == before, "the same quadrant twice"
          assert eventually(fn -> degrees(yaw_of(zone, machine.entity.guid)) == safe end, 1_000)
          safe
        end

      assert length(Enum.uniq(quadrants)) > 1
      assert Enum.count(machine_casts(zone, machine.entity.guid), &match?({79_253, _}, &1)) == 9
      assert alerts(zone) == List.duplicate(635_000, 9), "an urgent panel a cast"
    end

    # (a tester's review of reference videos of the fight after an update, 2026-12-09)
    test "Melee Mechs: none with the first cast; a wave is skipped while mechs of an earlier one live; after 3 skipped waves they come every wave" do
      {zone, player, guid} = icebox_fight()
      first_blast(zone, guid)
      assert eventually(fn -> state_of(zone, guid).blasts == 1 end, 2_000)
      assert datachron(zone) == [], "the mechs' line with no mechs"
      blast(zone, guid, 2)
      assert eventually(fn -> length(mechs(zone)) == 3 end, 3_000), "no mechs with the second cast"
      # (the client's 635004, "$m(creature=68242) have joined the fight!", in the chat log's Datachron channel)
      assert datachron(zone) == ["Melee Mechs have joined the fight!"]

      # they are killed before the next cast: the next wave comes, and no chance is spent
      for m <- mechs(zone), do: damage(zone, m.entity.guid, player, 100_000_000)
      assert eventually(fn -> living_mechs(zone) == 0 end, 2_000)
      blast(zone, guid, 3)
      assert eventually(fn -> living_mechs(zone) == 3 end, 3_000), "no wave after the last was killed"
      assert state_of(zone, guid).skipped == 0

      # they live on: three casts bring none, and spend the three chances
      for n <- 4..6 do
        blast(zone, guid, n)
        Process.sleep(200)
        assert living_mechs(zone) == 3, "a wave while mechs live (cast #{n})"
        assert Enum.drop_while(since_alert(zone), &(not match?({_, {:packet, :players, %BezgelorProtocol.Packets.World.Chat.ServerChat{}}}, &1))) == [],
               "the mechs' line with no mechs (cast #{n})"
        assert state_of(zone, guid).skipped == n - 3
      end

      # from then on every wave comes, alive or not
      blast(zone, guid, 7)
      assert eventually(fn -> living_mechs(zone) == 6 end, 3_000), "no wave after the three chances"
      blast(zone, guid, 8)
      assert eventually(fn -> living_mechs(zone) == 9 end, 3_000), "they do not stack"
    end

    # (a tester's review of reference videos, 2026-12-09)
    test "Phineas: the dangerous area at the first cast; from the second, extra deadly and focus on the TANK in turn every 7 casts" do
      {zone, _player, guid} = icebox_fight()
      first_blast(zone, guid)
      assert eventually(fn -> state_of(zone, guid).blasts == 1 end, 2_000)
      # (the words as an NPC say too)
      assert Enum.any?(actions(zone), &match?({_, {:say, {:creature_id, 68_342}, "The contestants are up against another dangerous area!"}}, &1))

      # (each cast's line: what Phineas was told after the cast's alert; the log keeps only the latest actions)
      lines =
        for n <- 1..23 do
          if n > 1, do: blast(zone, guid, n)
          {n, for({_, {:say, {:creature_id, 68_342}, {:line, id}}} <- since_alert(zone), do: id)}
        end

      assert for({n, [id]} <- lines, do: {n, id}) == [{1, 642_039}, {2, 642_041}, {9, 642_040}, {16, 642_041}, {23, 642_040}]
      assert Enum.all?(lines, fn {_, ids} -> length(ids) <= 1 end)
    end

    test "the frost is a field: every second of the aura it takes whoever stands in the three quarters the machine does not face, or within 8 m of it, whether or not they stood there as the cast ended" do
      _ = capture_creature_spells()
      {zone, safe_player, guid} = icebox_fight()
      hit_player = join(zone, id: 7_703, position: {4.0, 0.0, 4.0})
      [machine] = machines(zone)
      m = machine.entity.guid
      first_blast(zone, guid)
      assert eventually(fn -> state_of(zone, guid).blasts == 1 end, 3_000)
      %{safe: safe} = state_of(zone, guid)
      yaw = safe * :math.pi() / 180
      {mx, my, mz} = @machine_at
      at = fn d, a -> {mx - :math.sin(a) * d, my, mz - :math.cos(a) * d} end

      # the cast spares every player: its aura shows and hurts nobody; the frost is the script's
      assert {_, {:cast, ^m, 79_253, ^m, opts}} = Enum.find(actions(zone), &match?({_, {:cast, ^m, 79_253, _, _}}, &1))
      assert opts[:hold_facing] == true and safe_player in opts[:spared] and hit_player in opts[:spared]
      # (and its aura stays open for its 10 s, so its telegraphs show with nobody in them: Spell.KeepAuraOpenTest)
      assert opts[:keep_aura_open] == true

      # both in the safe quarter as the cast ends: nobody is hit
      Instance.player_moved(zone, safe_player, at.(30, yaw), {0.0, 0.0, 0.0})
      Instance.player_moved(zone, hit_player, at.(30, yaw + 0.2), {0.0, 0.0, 0.0})
      trigger(zone, script_name(zone, guid), :on_timer, [:frost_tick, 10])
      refute Enum.any?(machine_casts(zone, m), &match?({77_408, _}, &1)), "the frost hit the safe quarter"
      assert Enum.any?(actions(zone), &match?({_, {:timer, :frost_tick, 1_000, 9}}, &1)), "the field ended with nobody in it"

      # one walks into the opposite quarter: the next second takes them, and only them
      Instance.player_moved(zone, hit_player, at.(30, yaw + :math.pi()), {0.0, 0.0, 0.0})
      trigger(zone, script_name(zone, guid), :on_timer, [:frost_tick, 9])
      assert_receive {:creature_spell, 77_408, hit}, 3_000
      assert hit_player in hit, "the player who walked into a frosted quarter is spared"
      refute safe_player in hit, "the player in the safe quarter is hit"
      # the machine does not turn to the player it hits: the client draws the aura along its heading, and the safe wedge
      # followed the player (a tester on the client, 2026-12-09)
      assert {_, {:cast, ^m, 77_408, ^hit_player, [hold_facing: {_, _, _} = look]}} =
               Enum.find(actions(zone), &match?({_, {:cast, ^m, 77_408, _, _}}, &1))

      assert degrees(BezgelorCore.Telegraph.angle_to(@machine_at, look)) == safe
      Process.sleep(300)
      assert degrees(yaw_of(zone, m)) == safe, "the machine turned to the player it hit"

      # they step back out: the next second spares them; the safe player close to the machine is taken by the 8 m circle
      Instance.player_moved(zone, hit_player, at.(30, yaw), {0.0, 0.0, 0.0})
      Instance.player_moved(zone, safe_player, at.(5, yaw), {0.0, 0.0, 0.0})
      before = length(machine_casts(zone, m))
      trigger(zone, script_name(zone, guid), :on_timer, [:frost_tick, 1])
      assert eventually(fn -> length(machine_casts(zone, m)) > before end, 2_000)
      assert Enum.drop(machine_casts(zone, m), before) == [{77_408, safe_player}]
      # (the last tick schedules no other)
      assert Enum.count(actions(zone), &match?({_, {:timer, :frost_tick, _, 0}}, &1)) == 0
    end

    test "a wipe takes the mechs away and stops the machine; his death takes the machine too" do
      {zone, _player, guid} = icebox_fight()
      first_blast(zone, guid)
      assert eventually(fn -> state_of(zone, guid).blasts == 1 end, 2_000)
      blast(zone, guid, 2)
      assert eventually(fn -> length(mechs(zone)) == 3 end, 3_000)
      trigger(zone, script_name(zone, guid), :on_evade, [])
      assert eventually(fn -> mechs(zone) == [] end, 2_000), "the mechs stay after a wipe"
      assert %{machine: false, safe: nil, blasts: 0, skipped: 0} = state_of(zone, guid)
      assert Enum.any?(actions(zone), &match?({_, {:cancel_timer, :frost_tick}}, &1))
      assert Enum.any?(actions(zone), &match?({_, {:cancel_timer, :frost_blast}}, &1))

      {zone, player, guid} = icebox_fight()
      first_blast(zone, guid)
      assert eventually(fn -> state_of(zone, guid).blasts == 1 end, 2_000)
      blast(zone, guid, 2)
      assert eventually(fn -> length(mechs(zone)) == 3 end, 3_000)
      damage(zone, guid, player, 100_000_000)
      assert eventually(fn -> machines(zone) == [] and mechs(zone) == [] end, 2_000), "the machine or the mechs stay after his death"
    end

    test "a Melee Mech detonates (Detonate, 18 m)" do
      mech = spec(68_242, abilities: ["Detonate"], first: 150, every: 60_000)
      zone = start_zone(scripts: [{:map, :all, Spawner, nil}, {:creature, [68_242], Encounter, mech}])
      player = join(zone, position: {10.0, 0.0, 0.0})
      Instance.scripts(zone, {:signal_maps, :spawn, {68_242, {0.0, 0.0, 0.0}, 10}})
      guid = eventually(fn -> with [c | _] <- creatures_of(zone, 68_242, {0.0, 0.0, 0.0}, 5.0), do: c.entity.guid end, 3_000)
      assert guid
      damage(zone, guid, player, 1)
      assert eventually(fn -> 81_891 in casts(zone) end, 4_000), "Detonate"
    end
  end

  # -- Super-Invulnotron ---------------------------------------------------------------------------

  # The fight from a tester's review of reference videos (2026-12-08, 2026-12-10) and account of the live fight (2026-12-10):
  # his frontal cones only; at 75%, 50% and 25% his shield and a pillar (two quadrants, then the middle); Botherbots that
  # stay; the tank brings him to the pillar, which breaks the shield.
  describe "Super-Invulnotron" do
    test "he appears out of combat when his ready circle fills and waits for a pull, unshielded, with only his frontal cones; down, objective 4499 and the teleporter" do
      # (normal: no Smash and Pound, Blast or Kinetic Lance; veteran is not reviewed and keeps them)
      assert spec_for(@super).abilities == []
      assert Enum.sort(Enum.map(spec_for(@super_vet).abilities, & &1.spell4_id)) == [77_044, 77_057, 81_943]
      assert spec_for(@super).auto_attack == [77_033, 77_034]
      # (his Creature2 row names no model, whose run would be his: 10 m/s, most models' run, not the 7 m/s default)
      assert spec_for(@super).run_speed == 10.0
      # (his pillars: the three quadrants a tester marked, none at the front of the room, NW, where the teleporter comes)
      assert Enum.sort(Map.keys(spec_for(@super).extra["pillars"]["quadrants"])) == ["NE", "SE", "SW"]

      spec = spec(@super, abilities: [], auto_attack: [77_033, 77_034], stationary: false)
      extra = [{:creature, [@super], module_of(@super), spec}, {:creature, [68_062], Generator, nil}, {:creature, [68_101], Botherbot, nil}]
      zone = dungeon_zone(0, extra)
      ring = {-19_804.34, -946.94, -29_483.94}
      spot = {-19_777.14, -946.84, -29_457.42}
      player = join(zone, position: {-19_804.34 + 30.0, -945.54, -29_483.94})

      trigger(zone, "ProtogamesAcademy", :on_timer, [{:next, 5}, nil])
      assert eventually(fn -> status_of(zone, 4343) == :active end, 3_000), "no ready circle: #{inspect(script_errors(zone), limit: 3)}"
      assert creatures_of(zone, @super, spot, 5.0) == [], "he does not wait for the group"
      Instance.player_moved(zone, player, {-19_804.34 + 7.0, -945.54, -29_483.94}, {0.0, 0.0, 0.0})
      assert eventually(fn -> creatures_of(zone, @super, spot, 5.0) != [] end, 4_000), "he did not come: #{inspect(script_errors(zone), limit: 3)}"
      assert creatures_of(zone, 70_003, ring, 3.0) == []

      # Nobody has pulled him: he waits, out of combat (a tester, 2026-12-10: as Iruki does).
      [boss] = creatures_of(zone, @super, spot, 5.0)
      guid = boss.entity.guid
      # He faces his ready circle (a tester on the client, 2026-12-10: he faced away from it). A unit faces -Z at yaw 0.
      {yaw, _, _} = boss.entity.rotation
      {rx, _, rz} = ring
      {sx, _, sz} = spot
      want = :math.atan2(-(rx - sx), -(rz - sz))
      assert_in_delta :math.atan2(:math.sin(yaw - want), :math.cos(yaw - want)), 0.0, 0.05, "he faces #{yaw}, not his circle (#{want})"
      Process.sleep(1_000)
      refute Instance.get_creature(zone, guid).ai.state == :combat, "he came in combat"
      refute untouchable?(zone, guid)

      # Pulled: in combat, unshielded, nothing of his yet.
      {:ok, :damaged, _} = damage(zone, guid, player, 1)
      assert eventually(fn -> Instance.get_creature(zone, guid).ai.state == :combat end, 3_000), "a pull does not start him"
      refute untouchable?(zone, guid)
      assert creatures_of(zone, 68_062, spot, 100.0) == [] and creatures_of(zone, 68_101, spot, 100.0) == []

      # Down (a GM's blow): his objective, the teleporter to the Review Zone, and nothing of his left standing.
      c = Instance.get_creature(zone, guid)
      assert {:ok, :killed, _} = damage(zone, guid, player, c.entity.health)
      assert eventually(fn -> status_of(zone, 4499) == :succeeded end, 3_000)
      assert eventually(fn -> creatures_of(zone, 62_475, {-19_804.34, -945.54, -29_483.94}, 1.0) != [] end, 3_000), "no teleporter"
      assert eventually(fn -> creatures_of(zone, 68_062, spot, 100.0) == [] and creatures_of(zone, 68_101, spot, 100.0) == [] end, 3_000)
      assert script_errors(zone) == []
    end

    # A tester, 2026-12-10: a player walking straight away kept out of his reach; in reference videos he is faster.
    test "he chases at 10 m/s, faster than a player runs (7 m/s)" do
      {zone, player, guid} = super_fight(stationary: false)
      assert Map.get(Instance.get_creature(zone, guid), :run_speed) == 10.0
      Instance.player_moved(zone, player, {60.0, 0.0, 0.0}, {0.0, 0.0, 0.0})
      assert eventually(fn -> Map.get(Instance.get_creature(zone, guid), :chase_pace) == 10.0 end, 3_000),
             "his pace: #{inspect(Map.get(Instance.get_creature(zone, guid), :chase_pace))}"
    end

    # Seven retail recordings, 2015-08-31 to 2017-07-14: the warning comes 2.5 to 23 s after the pull, each time as his
    # health passes 90% (docs/design/designed-values.md).
    test "Botherbots: two as his health reaches 90%, at the walls, with the DANGER warning and Phineas's line; three more as each Moment of Opportunity ends, with More Botherbots arrive" do
      capture_events()
      {zone, player, guid} = super_fight(first_ms: :data, moo_ms: 300)
      health_pct(zone, guid, player, 91)
      Process.sleep(300)
      assert botherbots(zone) == [], "Botherbots above 90%"
      refute Enum.any?(actions(zone), &match?({_, {:timer, :first_bots, _}}, &1)), "the first Botherbots still come by the clock"

      health_pct(zone, guid, player, 90)
      assert eventually(fn -> length(botherbots(zone)) == 2 end, 3_000), "no first Botherbots: #{inspect(script_errors(zone), limit: 3)}"
      # (the test room: a square of 40 m about {0, 0, 0}; a Botherbot keeps 2.5 m from a wall)
      for %{entity: %{position: {x, _, z}}} <- botherbots(zone), do: assert_in_delta(max(abs(x), abs(z)), 37.5, 0.5, "not at a wall")
      assert_receive {:encounter_event, :mechanic, %{mechanic: "botherbots", outcome: "first"}}, 2_000
      assert alerts(zone) == [635_016]
      assert_action(zone, {:say, {:creature_id, 68_342}, {:line, 642_042}})
      assert Enum.any?(actions(zone), &match?({_, {:say, {:creature_id, 68_342}, "Can our contestants track everything going on at once?" <> _}}, &1))

      # His shield brings none; the end of his Moment of Opportunity does.
      _ = super_shielded(zone, player, guid, 70)
      Process.sleep(300)
      assert length(botherbots(zone)) == 2
      trigger(zone, script_name(zone, guid), :on_signal, [:generator_down, nil])
      assert eventually(fn -> length(botherbots(zone)) == 5 end, 3_000), "no Botherbots as his Moment of Opportunity ends"
      assert_receive {:encounter_event, :mechanic, %{mechanic: "botherbots", outcome: "more"}}, 2_000
      assert alerts(zone) == [635_016, 635_017]
      assert length(for({_, {:say, {:creature_id, 68_342}, {:line, _}}} <- actions(zone), do: :said)) == 1, "Phineas says his line again"
      assert script_errors(zone) == []
    end

    # (one blow past both steps: the wave of 90% is not lost, and it comes once)
    test "taken from above 90% to under 75% at once, he has his first two Botherbots and his shield" do
      {zone, player, guid} = super_fight(first_ms: :data)
      _ = super_shielded(zone, player, guid, 70)
      assert eventually(fn -> length(botherbots(zone)) == 2 end, 3_000), "no first Botherbots: #{inspect(script_errors(zone), limit: 3)}"
      Process.sleep(300)
      assert length(botherbots(zone)) == 2
      assert alerts(zone) == [635_016]
      assert script_errors(zone) == []
    end

    # (veteran's recordings have them about 2 s after the pull, his health nearly full: not built, GitHub #224)
    test "on veteran the first Botherbots still come 10 s after the pull, whatever his health" do
      assert %{"first_ms" => 10_000, "first_below" => nil} = spec_for(@super_vet).extra["bots"]
      {zone, player, guid} = super_fight(first_ms: 10_000)
      assert_action(zone, {:timer, :first_bots, 10_000})
      health_pct(zone, guid, player, 85)
      Process.sleep(300)
      assert botherbots(zone) == []
      trigger(zone, script_name(zone, guid), :on_timer, [:first_bots, nil])
      assert eventually(fn -> length(botherbots(zone)) == 2 end, 3_000), "no first Botherbots: #{inspect(script_errors(zone), limit: 3)}"
    end

    test "shields at 75%, 50% and 25%: a pillar in one quadrant, then in another, then in the middle" do
      capture_events()
      {zone, player, guid} = super_fight(moo_ms: 200)
      health_pct(zone, guid, player, 80)
      Process.sleep(300)
      refute untouchable?(zone, guid), "a shield above 75%"
      assert pillars(zone) == []

      first = super_shielded(zone, player, guid, 70)
      assert_receive {:encounter_event, :mechanic, %{mechanic: "shield", outcome: "raised"}}, 2_000
      assert match?({:error, _}, damage(zone, guid, player, 1))
      assert eventually(fn -> 77_001 in aura_ids(zone, guid) end, 2_000), "no Super ProtoShield aura"
      q1 = quadrant_of(first)
      assert q1, "the first pillar is in no quadrant: #{inspect(first.entity.position)}"

      second = super_broken_then_shielded(zone, player, guid, 45)
      q2 = quadrant_of(second)
      assert q2 && q2 != q1, "the second pillar: #{inspect(q2)} after #{q1}"

      off_middle(zone, guid)
      third = super_broken_then_shielded(zone, player, guid, 20)
      assert flat_distance(third.entity.position, {0.0, 0.0, 0.0}) < 0.5, "the last pillar is not in the middle"
      assert %{shields: 3, step: 3} = state_of(zone, guid)

      # Broken again: no fourth shield.
      trigger(zone, script_name(zone, guid), :on_signal, [:generator_down, nil])
      assert eventually(fn -> not untouchable?(zone, guid) and not state_of(zone, guid).moo end, 3_000)
      health_pct(zone, guid, player, 5)
      Process.sleep(300)
      refute untouchable?(zone, guid)
      assert eventually(fn -> pillars(zone) == [] end, 4_000)
      assert script_errors(zone) == []
    end

    test "a step he is taken past during his Moment of Opportunity waits for its end; a step passed over has no shield, but its pillar comes with the next" do
      {zone, player, guid} = super_fight(moo_ms: 1_000)
      first = super_shielded(zone, player, guid, 70)
      trigger(zone, script_name(zone, guid), :on_signal, [:generator_down, nil])
      assert eventually(fn -> not untouchable?(zone, guid) end, 3_000)

      # Burst past 50% and 25% in his Moment of Opportunity: no shield until it ends. (He is away from the middle, where
      # the last pillar stands: there it would go off on him as it came.)
      off_middle(zone, guid)
      health_pct(zone, guid, player, 20)
      Process.sleep(400)
      refute untouchable?(zone, guid), "a shield during his Moment of Opportunity"
      assert %{moo: true} = state_of(zone, guid)

      # It ends: one shield, the 25%, and two pillars: the middle, and the skipped 50%'s in another quadrant (a tester's
      # reference video, 2026-12-10).
      assert eventually(fn -> untouchable?(zone, guid) end, 3_000), "no shield after his Moment of Opportunity"
      assert eventually(fn -> length(pillars(zone)) == 2 end, 3_000), "not two pillars: #{length(pillars(zone))}"
      [middle] = Enum.filter(pillars(zone), &(flat_distance(&1.entity.position, {0.0, 0.0, 0.0}) < 0.5))
      [edge] = pillars(zone) -- [middle]
      assert quadrant_of(edge) && quadrant_of(edge) != quadrant_of(first), "the second quadrant pillar: #{inspect(quadrant_of(edge))}"
      assert %{shields: 2, step: 3} = state_of(zone, guid)
      Process.sleep(500)
      assert length(pillars(zone)) == 2
      assert untouchable?(zone, guid)

      # Either breaks it: that one goes, the other stays, his line to it too.
      trigger(zone, script_name(zone, guid), :on_signal, [:generator_down, middle.entity.guid])
      assert eventually(fn -> not untouchable?(zone, guid) end, 3_000)
      assert eventually(fn -> Enum.map(pillars(zone), & &1.entity.guid) == [edge.entity.guid] end, 2_000), "not the other pillar alone"
      Process.sleep(500)
      assert Enum.map(pillars(zone), & &1.entity.guid) == [edge.entity.guid]
      assert 79_016 in aura_ids(zone, edge.entity.guid)
      assert script_errors(zone) == []
    end

    test "from above 75% to below 25% at once: one shield, the 25%, with the pillars of all three steps" do
      # (two quadrants only, as many as the steps need: both are used; SW has its own floor height)
      two = %{"quadrants" => Map.take(Map.new(@super_quadrants), ["SE", "SW"]), "middle" => [0.0, 0.0]}
      {zone, player, guid} = super_fight(moo_ms: 200, extra: %{"pillars" => two})
      off_middle(zone, guid)
      pillars = super_shielded_with(zone, player, guid, 20, 3)
      assert Enum.count(pillars, &(flat_distance(&1.entity.position, {0.0, 0.0, 0.0}) < 0.5)) == 1
      quadrants = for p <- pillars, q = quadrant_of(p), do: q
      assert Enum.sort(quadrants) == ["SE", "SW"], "two pillars in one quadrant: #{inspect(quadrants)}"
      [sw] = Enum.filter(pillars, &(quadrant_of(&1) == "SW"))
      assert elem(sw.entity.position, 1) == 0.5, "the SW pillar is not at its marked height"
      assert %{shields: 1, step: 3} = state_of(zone, guid)

      trigger(zone, script_name(zone, guid), :on_signal, [:generator_down, nil])
      assert eventually(fn -> not untouchable?(zone, guid) and not state_of(zone, guid).moo end, 3_000)
      health_pct(zone, guid, player, 5)
      Process.sleep(300)
      refute untouchable?(zone, guid)
      assert %{shields: 1} = state_of(zone, guid)
    end

    # vm1 r32c, 2026-12-07 (bot run, case D3): the pillar's Electrical Field (78985) proxied Pillar Explosion (76981) onto a
    # Botherbot standing 2.3 m from it, which took the pillar away: the Proxy row's target prerequisite 36882 ("the target
    # is Super-Invulnotron") was not checked.
    test "brought to the pillar: it explodes on him alone, once, the pillar goes 200 ms on, the shield breaks and he has his Moment of Opportunity" do
      capture_events()
      _ = capture_creature_spells()
      {zone, player, guid} = super_fight(first_ms: 100)
      pillar = super_shielded(zone, player, guid)
      g = pillar.entity.guid
      {gx, gy, gz} = pillar.entity.position

      # Players do not destroy it.
      assert match?({:error, _}, damage(zone, g, player, 1))

      # A player and a Botherbot in its field while it is held on: nothing goes off.
      Instance.player_moved(zone, player, {gx + 4.0, gy, gz}, {0.0, 0.0, 0.0})
      assert eventually(fn -> botherbots(zone) != [] end, 3_000)
      bot = hd(botherbots(zone))
      hold(zone, bot.entity.guid, {gx - 2.0, gy, gz}, 1_500)
      assert_received {:creature_spell, 78_985, _}
      refute_received {:creature_spell, 76_981, _}, "Pillar Explosion went off on a unit that is not Super-Invulnotron"
      assert pillars(zone) != []
      assert untouchable?(zone, guid)

      # He is brought to it: it explodes (Pillar Explosion, its visual) and goes 200 ms on, before the field's next tick
      # (500 ms) could set it off again (a tester, 2026-12-10: three explosions while it stood 1.5 s).
      hold(zone, guid, {gx + 3.0, gy, gz}, 1_000)
      assert hits?(76_981, guid, 3_000), "Pillar Explosion did not go off on him"
      assert eventually(fn -> not untouchable?(zone, guid) end, 3_000), "the shield holds after the pillar exploded on him"
      assert_receive {:encounter_event, :mechanic, %{mechanic: "shield", outcome: "broken"}}, 2_000
      assert_action(zone, {:cast, :self, 77_002, :self})
      assert eventually(fn -> pillars(zone) == [] end, 1_000), "the pillar stays"
      hold(zone, guid, {gx + 3.0, gy, gz}, 1_000)
      refute_received {:creature_spell, 76_981, _}, "the pillar exploded twice"
      # its explosion hurts the players (Explosion 77139, retail footage 2026-12-09), once
      assert Enum.count(actions(zone), &match?({_, {:cast, :self, 77_139, :self}}, &1)) == 1
      assert eventually(fn -> 77_001 not in aura_ids(zone, guid) end, 2_000), "the Super ProtoShield aura stays"
      assert script_errors(zone) == []
    end

    # A tester's reference video, 2026-12-10: with two pillars up, he was brought to one; the other stayed, its line to him too.
    test "several pillars: brought to one, it alone goes; the others stay with his lines to them; one he is brought to unshielded explodes, goes and does nothing" do
      _ = capture_creature_spells()
      {zone, player, guid} = super_fight(moo_ms: 300)
      off_middle(zone, guid)
      [p1 | _] = pillars = super_shielded_with(zone, player, guid, 20, 3)
      {gx, gy, gz} = p1.entity.position
      hold(zone, guid, {gx + 3.0, gy, gz}, 1_500)
      assert eventually(fn -> not untouchable?(zone, guid) end, 3_000), "the shield holds"
      others = Enum.map(pillars -- [p1], & &1.entity.guid) |> Enum.sort()
      assert eventually(fn -> Enum.sort(Enum.map(pillars(zone), & &1.entity.guid)) == others end, 2_000), "#{length(pillars(zone))} pillars stand"
      for g <- others, do: assert(79_016 in aura_ids(zone, g), "his line to a pillar that stays went")

      # Unshielded, he is brought to one that stays: it explodes once and goes (76981's own DespawnUnit row), and nothing
      # else happens (a tester, 2026-12-10).
      assert eventually(fn -> not state_of(zone, guid).moo end, 3_000)
      [left | _] = others
      {lx, ly, lz} = Instance.get_creature(zone, left).entity.position
      flush = fn flush -> receive do: ({:creature_spell, _, _} -> flush.(flush)), after: (0 -> :ok) end
      flush.(flush)
      before = state_of(zone, guid)
      hold(zone, guid, {lx + 3.0, ly, lz}, 2_000)
      assert explosions(guid) == 1, "not one explosion on him"
      refute left in Enum.map(pillars(zone), & &1.entity.guid), "the pillar stays after it went off"
      refute untouchable?(zone, guid)
      assert Map.take(state_of(zone, guid), [:shield, :shields, :moo, :step]) == Map.take(before, [:shield, :shields, :moo, :step])

      c = Instance.get_creature(zone, guid)
      {:ok, :killed, _} = damage(zone, guid, player, c.entity.health)
      assert eventually(fn -> pillars(zone) == [] end, 3_000), "a pillar outlives him"
      assert script_errors(zone) == []
    end

    test "the Botherbots attack nobody: they hold their circle and run about the room, bouncing off its walls, and the circle hurts whoever it passes" do
      _ = capture_creature_spells()
      # (fast, to see them reach the walls within the test; the data's speed is 10 m/s, their model's run)
      assert get_in(spec_for(@super).extra, ["bots", "speed"]) == 10.0
      {zone, player, _guid} = super_fight(bots_speed: 40.0, first_ms: 100, bots: %{"first_count" => 3})
      assert eventually(fn -> length(botherbots(zone)) == 3 end, 3_000)
      guids = Enum.map(botherbots(zone), & &1.entity.guid)

      # Their circle fills over Smashy's 2 s cast, then they run.
      samples =
        for _ <- 1..30 do
          Process.sleep(200)
          Map.new(botherbots(zone), &{&1.entity.guid, &1.entity.position})
        end

      # (the test room: a square of 40 m about {0, 0, 0}; a Botherbot turns 2.5 m short of a wall)
      for bot <- guids do
        track = for s <- samples, {x, _, z} = s[bot], s[bot] != nil, do: max(abs(x), abs(z))
        assert Enum.max(track) <= 40.0 - 2.5 + 0.5, "a Botherbot left the room: #{Enum.max(track)}"
        assert Enum.max(track) >= 40.0 - 2.5 - 4.0, "a Botherbot never reached a wall: #{Enum.max(track)}"
        legs = Enum.count(actions(zone), &match?({_, {:move_to, ^bot, _, _}}, &1))
        assert legs >= 2, "a Botherbot did not turn at the wall (#{legs} runs)"
      end

      for c <- botherbots(zone) do
        refute c.ai.state == :combat, "a Botherbot fights a player"
        assert match?({:error, _}, damage(zone, c.entity.guid, player, 1)), "a Botherbot can be struck"
      end

      # Its circle hurts a player it passes (Smashy).
      {:ok, %{position: at}} = Instance.get_entity(zone, player)
      flush_spells = fn flush -> receive do: ({:creature_spell, _, _} -> flush.(flush)), after: (0 -> :ok) end
      flush_spells.(flush_spells)
      # (Smashy strikes every 2 s, both circles at once)
      hold(zone, hd(guids), at, 2_500)
      assert hits?(77_081, player, 2_500), "Smashy did not hit the player in its circle"
      assert script_errors(zone) == []
    end

    # Production, 2026-12-07 (v1.1.4) and vm1 r32c: a pillar that left without going off on him (a DespawnUnit) left him
    # shielded until a wipe. The safety net (designed): once no pillar of his stands and he has been shielded
    # `shield_safety_ms`, the shield breaks as if it had gone off; he is then unshielded until the next step.
    test "a pillar that leaves without going off does not leave him shielded: the safety net breaks the shield" do
      capture_events()
      {zone, player, guid} = super_fight(extra: %{"shield_safety_ms" => 300, "shield_watch_ms" => 100})
      pillar = super_shielded(zone, player, guid)
      g = pillar.entity.guid

      # a DespawnUnit on the pillar (the vm1 vanish): no Pillar Explosion on him
      {zone_id, instance_id} = zone
      incarnation = Map.get(Instance.get_creature(zone, g), :incarnation, 0)
      send(GenServer.whereis(Instance.via_tuple(zone_id, instance_id)), {:despawn_unit, g, incarnation})
      assert eventually(fn -> pillars(zone) == [] end, 7_000), "the pillar stayed"

      assert eventually(fn -> not untouchable?(zone, guid) end, 3_000), "he stays shielded with no pillar"
      assert_receive {:encounter_event, :mechanic, %{mechanic: "shield", outcome: "broken"}}, 2_000
      assert %{shield: false, shields: 1, moo: true} = state_of(zone, guid)
      assert script_errors(zone) == []
    end

    test "the safety net cannot be waited out: while his pillar stands, the shield holds" do
      {zone, player, guid} = super_fight(extra: %{"shield_safety_ms" => 300, "shield_watch_ms" => 100})
      _ = super_shielded(zone, player, guid)
      # several times the net's time (300 ms here)
      Process.sleep(1_500)
      assert untouchable?(zone, guid), "the shield broke with the pillar standing"
      assert match?({:error, _}, damage(zone, guid, player, 1))
      assert pillars(zone) != []
    end

    # The client's factions: the Energized Generator's faction (1230) is Beloved (10) towards the players' parent faction
    # (165) and Reviled (0) towards the creatures' (164) (Faction2Relationship 2404, 2408). It is the players' pillar, not
    # their target: their hits on it are refused (`Faction.at_peace?/3`). The way to break the shield is to bring him to it.
    test "the players cannot hurt the Energized Generator: its faction is friendly to theirs" do
      generator = %{type: :creature, faction: 1230, creature_id: 68_062}

      for side <- [166, 167] do
        refute BezgelorWorld.Faction.units_hostile?(%{type: :player, faction: side, reputation: %{}}, generator)
      end

      # (his side can: his cleaves land on it)
      assert BezgelorWorld.Faction.can_attack?(1230, 164)
    end

    test "a wipe takes his pillar and his Botherbots away, and the next pull starts unshielded" do
      {zone, player, guid} = super_fight(first_ms: 100)
      _ = super_shielded(zone, player, guid)
      assert eventually(fn -> length(botherbots(zone)) == 2 end, 3_000)

      trigger(zone, script_name(zone, guid), :on_evade, [])
      assert eventually(fn -> pillars(zone) == [] and botherbots(zone) == [] end, 3_000), "the pillar or the Botherbots stay after a wipe"
      refute untouchable?(zone, guid)
      assert %{shield: false, shields: 0, step: 0, moo: false, waves: 0, used: [], bots: %{}} = state_of(zone, guid)
      assert script_errors(zone) == []
    end

    # How many Pillar Explosions went off on `guid` since the last look (`capture_creature_spells/0`).
    defp explosions(guid, n \\ 0) do
      receive do
        {:creature_spell, 76_981, hit} -> explosions(guid, if(guid in hit, do: n + 1, else: n))
      after
        0 -> n
      end
    end

    # The four quadrant spots of `super_fight/1`'s pillars, by name.
    defp quadrant_of(pillar) do
      Enum.find_value(@super_quadrants, fn {name, spot} ->
        {x, z} = {hd(spot), List.last(spot)}
        if flat_distance(pillar.entity.position, {x, 0.0, z}) < 0.5, do: name
      end)
    end

    # The shield is broken (the pillar went off on him), his Moment of Opportunity ends, and his health goes to `pct`:
    # the next shield. Returns its pillar.
    defp super_broken_then_shielded(zone, player, guid, pct) do
      trigger(zone, script_name(zone, guid), :on_signal, [:generator_down, nil])
      assert eventually(fn -> not untouchable?(zone, guid) end, 3_000)
      assert eventually(fn -> not state_of(zone, guid).moo end, 3_000), "his Moment of Opportunity does not end"
      assert eventually(fn -> pillars(zone) == [] end, 4_000), "the last pillar stays"
      super_shielded(zone, player, guid, pct)
    end

    # He stands 30 m from the middle of the room (where `super_fight/1` puts him), by the player.
    defp off_middle(zone, guid) do
      :ok = Instance.update_creature(zone, guid, fn c -> %{c | entity: %{c.entity | position: {28.0, 0.0, 0.0}}} |> Map.put(:move, nil) end)
    end
  end

  # -- Wrathbone -----------------------------------------------------------------------------------

  # Wrathbone at his spawn point (the origin), the room's middle 16 m to his east (the real room is far from the tests).
  @wrathbone_middle {16.0, 0.0, 0.0}

  defp wrathbone_fight(opts \\ []) do
    spec = spec(@wrathbone, abilities: Keyword.get(opts, :abilities, []), first: Keyword.get(opts, :first, 150), every: Keyword.get(opts, :every, 60_000), auto_attack: Keyword.get(opts, :auto_attack, false), stationary: Keyword.get(opts, :stationary, true))
    spec = %{spec | ability_gap_ms: Keyword.get(opts, :gap, spec.ability_gap_ms)}
    # (the room's circle round the test's middle; its walls only when a test gives them, `room_points:` [[x, z], ...])
    walls = if points = opts[:room_points], do: %{"points" => points}, else: %{}
    spec = update_in(spec.extra["room"], &(&1 |> Map.delete("points") |> Map.merge(%{"center" => Tuple.to_list(@wrathbone_middle), "radius" => 20.0, "landing" => Tuple.to_list(@wrathbone_middle)}) |> Map.merge(walls)))
    spec = update_in(spec.extra["magma_rock"], &Map.merge(&1, Keyword.get(opts, :rock, %{})))
    # (the real room's orb places left out: the test's room is not there)
    spec = update_in(spec.extra["destruction"], &(&1 |> Map.delete("positions") |> Map.put("radius_m", 20.0)))
    spec = update_in(spec.extra["destruction"], &Map.merge(&1, Keyword.get(opts, :destruction, %{})))
    spec = put_in(spec.extra["swarm"]["ring_m"], 17.0)
    # (the real perch left out too: his spawn point in the test's room)
    spec = update_in(spec.extra["transitions"]["leap_target"], &Map.drop(&1, ["at", "yaw"]))
    extra = [{:creature, [67_977], Flameling, nil}, {:creature, [68_095], Shrapnel, nil}]
    fight(@wrathbone, spec, {0.0, 0.0, 0.0}, Keyword.get(opts, :player_at, {4.0, 0.0, 0.0}), extra: extra, health: Keyword.get(opts, :health, @sturdy), luck: Keyword.get(opts, :luck, true)) |> pull()
  end

  # A transition begun: its cast under way (the leap is over).
  defp wrathbone_transition(zone, guid, player, pct, spell) do
    health_pct(zone, guid, player, pct)
    assert eventually(fn -> spell in casts(zone) end, 8_000), "no #{spell}: #{inspect(script_errors(zone), limit: 3)}"
  end

  # A DelayDeath that would keep its holder alive for 10 s (Spell.AuraEffects).
  defp saved_from_death(guid) do
    %{delay_death: %{mode: 0, spell4_id: 0, hold_ms: 10_000, prerequisite: 0}, caster_guid: guid, spell4_id: 1, cast_id: 1, cast_key: {guid, 1},
      effect_id: 1, effect_unique_id: System.unique_integer([:positive]), type: 0, duration: 0}
  end

  # A line shown in the urgent story panel.
  defp told?(zone, id), do: Enum.any?(actions(zone), &match?({_, {:packet, :players, %ServerStoryPanelCustomShow{text_id: ^id, panel_type: 6}}}, &1))

  # Both transitions over.
  defp wrathbone_past_transitions(zone, guid, player) do
    wrathbone_transition(zone, guid, player, 65, 76_975)
    trigger(zone, script_name(zone, guid), :on_timer, [{:transition_end, :storm}, nil])
    assert eventually(fn -> state_of(zone, guid).phase == "P2" end, 2_000)
    wrathbone_transition(zone, guid, player, 32, 76_982)
    clear_flamelings(zone, player)
    trigger(zone, script_name(zone, guid), :on_timer, [{:transition_end, :swarm}, nil])
    assert eventually(fn -> state_of(zone, guid).phase == "P3" end, 2_000)
  end

  # The swarm killed before it ends (alive, six would detonate for 25% of a player's maximum health each).
  defp clear_flamelings(zone, player) do
    assert eventually(fn -> creatures_of(zone, 67_977, {0.0, 0.0, 0.0}, 40.0) != [] end, 3_000), "no Flamelings"
    for c <- creatures_of(zone, 67_977, {0.0, 0.0, 0.0}, 40.0), do: damage(zone, c.entity.guid, player, 1_000_000_000)
    assert eventually(fn -> creatures_of(zone, 67_977, {0.0, 0.0, 0.0}, 40.0) |> Enum.all?(&(&1.entity.health <= 0)) end, 3_000)
  end

  describe "Wrathbone" do
    # (a tester's review of reference videos, 2026-12-11: only the Moment of Opportunity's standing pose; a Kick laid him
    # down, and after a Grapple's Root and Pull he walked in place through it)
    for {name, spell, at} <- [{"Kick", 32_127, {2.0, 0.0, 0.0}}, {"Grapple", 32_132, {8.0, 0.0, 0.0}}] do
      test "he is immune to crowd control: a #{name} past his armor interrupts him into his Moment of Opportunity, and lands no state" do
        {zone, player, guid} = wrathbone_fight(abilities: ["Ground and Pound"], player_at: unquote(Macro.escape(at)))
        assert eventually(fn -> 76_742 in casts(zone) end, 4_000), "no Ground and Pound"
        Process.sleep(300)
        # (facing him: Grapple's lane is 2.5 m to each side and runs straight ahead)
        facing = BezgelorCore.Telegraph.angle_to(unquote(Macro.escape(at)), boss_at(zone, guid))
        :ok = Instance.update_entity(zone, player, &%{&1 | rotation: {facing, 0.0, 0.0}})
        :ok = Instance.update_creature(zone, guid, &Map.put(&1, :interrupt_armor, 0))
        Instance.cast_spell(zone, player, %{spell4_id: unquote(spell), target_id: guid, client_cast_id: 2})
        cc = fn -> for(%{cc_state: s} <- Map.values(Map.get(Instance.get_creature(zone, guid), :auras, %{})), s != nil, do: s) end
        assert eventually(fn -> 9 in cc.() end, 2_000), "no Moment of Opportunity"
        Process.sleep(700)
        assert Enum.uniq(cc.()) == [9], "states on him: #{inspect(cc.())}"
      end
    end

    # (a tester, 2026-12-15: taunts and detaunts always land, through interrupt armor and immunity both)
    for {name, spell, cc} <- [{"Taunt (Plasma Blast)", 32_342, 13}, {"Detaunt (Calm)", 41_603, 14}] do
      test "his immunity and his interrupt armor let a #{name} through, and it does not interrupt him" do
        {zone, player, guid} = wrathbone_fight(abilities: ["Ground and Pound"], player_at: {2.0, 0.0, 0.0})
        assert eventually(fn -> 76_742 in casts(zone) end, 4_000), "no Ground and Pound"
        assert armor_of(zone, guid) == 2
        Instance.cast_spell(zone, player, %{spell4_id: unquote(spell), target_id: guid, client_cast_id: 2})
        cc = fn -> for(%{cc_state: s} <- Map.values(Map.get(Instance.get_creature(zone, guid), :auras, %{})), s != nil, do: s) end
        assert eventually(fn -> unquote(cc) in cc.() end, 2_000), "the state did not land: #{inspect(cc.())}"
        assert Enum.uniq(cc.()) == [unquote(cc)], "states on him: #{inspect(cc.())}"
        assert armor_of(zone, guid) == 2, "it took interrupt armor"
      end
    end

    test "Ground and Pound is a 30 s channel with 2 points of armor for its length only; an interrupt that gets through stops it" do
      capture_events()
      spec = spec(@wrathbone, abilities: ["Ground and Pound"], first: 150, every: 60_000)
      {zone, _player, guid} = fight(@wrathbone, spec, {0.0, 0.0, 0.0}, {4.0, 0.0, 0.0}) |> pull()
      assert armor_of(zone, guid) == -1
      assert eventually(fn -> 76_742 in casts(zone) end, 4_000), "Ground and Pound"
      assert armor_of(zone, guid) == 2
      await_spell_start(76_742)

      trigger(zone, script_name(zone, guid), :on_interrupted, [[76_742]])
      assert armor_of(zone, guid) == -1
      assert_receive {:encounter_event, :mechanic, %{mechanic: "ground_and_pound", outcome: "interrupted"}}, 2_000
    end

    # (a tester's review of the reference videos, 2026-12-12: 5 s; the generic dungeon one of that length, Ignore CC)
    test "an interrupt through Ground and Pound's armor gives a 5 s Moment of Opportunity (54211)" do
      assert spec_for(@wrathbone).moo_spell == 54_211
      rows = BezgelorData.Store.get_spell4_effects(54_211)
      assert Enum.any?(rows, &(&1.effectType == 4 and &1.dataBits00 == 9 and &1.durationTime == 5_000)), "no 5 s Vulnerability"
      {zone, _player, guid} = wrathbone_fight()
      assert Instance.get_creature(zone, guid).script_flags.moo_spell == 54_211
    end

    test "Ground and Pound: every slam hurts the whole party, and a slam does not kill" do
      # (4,730: the health of a level 10 character on retail footage, docs/design/designed-values.md)
      _ = capture_creature_spells()
      # Either player could otherwise deflect both slams.
      {zone, player, _guid} = wrathbone_fight(abilities: ["Ground and Pound"], health: 4_730, luck: false)
      other = join(zone, id: 2, position: {-12.0, 0.0, 5.0}, health: 4_730, luck: false)
      # (its first slam after the channel's initial delay, 5.1 s; then one every second)
      assert_receive {:creature_spell, 76_742, hit}, 8_000
      assert Enum.sort(hit) == Enum.sort([player, other]), "a slam missed part of the party: #{inspect(hit)}"
      assert_receive {:creature_spell, 76_742, _}, 2_000
      assert player_health(zone, player) < 4_730 and player_health(zone, other) < 4_730, "the slams did no damage"
      assert player_health(zone, player) > 2_365 and player_health(zone, other) > 2_365, "two slams took half a player's health or more"
    end

    test "a step waits for his cast to end (Flame Breath), then begins on his next swing" do
      {zone, player, guid} = wrathbone_fight(abilities: ["Flame Breath"], player_at: {3.0, 0.0, 0.0}, auto_attack: spec_for(@wrathbone).auto_attack)
      assert eventually(fn -> 76_762 in casts(zone) end, 4_000), "no Flame Breath"
      health_pct(zone, guid, player, 65)
      Process.sleep(1_000)
      assert Instance.get_creature(zone, guid).casting_until > System.monotonic_time(:millisecond), "the breath ended early"
      refute Enum.any?(actions(zone), &match?({_, {:cast, :self, 76_806, _}}, &1)), "he leapt during Flame Breath"
      assert eventually(fn -> 76_975 in casts(zone) end, 8_000), "no Meteor Storm after the breath"
      assert Enum.any?(actions(zone), &match?({_, {:hold, :self, _}}, &1)), "the swing it replaces was not held"
    end

    # (a tester, 2026-12-11: pushed past 66% during Flame Breath, he swung once more before he perched)
    test "a step owed during Flame Breath takes the swing that came due: no swing between the breath and the leap" do
      swings = spec_for(@wrathbone).auto_attack
      capture_creature_spells()
      {zone, player, guid} = wrathbone_fight(abilities: ["Flame Breath"], player_at: {3.0, 0.0, 0.0}, auto_attack: swings)
      assert eventually(fn -> 76_762 in casts(zone) end, 4_000), "no Flame Breath"
      health_pct(zone, guid, player, 65)
      assert eventually(fn -> 76_806 in casts(zone) end, 10_000), "no leap"
      seen = Stream.repeatedly(fn -> receive do: ({:creature_spell, id, _} -> id), after: (0 -> nil) end) |> Enum.take_while(& &1)
      after_breath = seen |> Enum.drop_while(&(&1 != 76_762)) |> Enum.take_while(&(&1 != 76_806))
      refute Enum.any?(after_breath, &(&1 in swings)), "a swing between the breath and the leap: #{inspect(after_breath)}"
    end

    # (a tester, 2026-12-11: pushed to 6.6% in his Moment of Opportunity, he breathed fire and swung once more before
    # Inevitable Destruction)
    test "an ability due while a step waits does not go first: the step begins as soon as he is free" do
      {zone, player, guid} = wrathbone_fight(abilities: ["Flame Breath"], first: 60_000, player_at: {3.0, 0.0, 0.0})
      :ok = Instance.update_creature(zone, guid, &Map.put(&1, :casting_until, System.monotonic_time(:millisecond) + 60_000))
      health_pct(zone, guid, player, 65)
      assert eventually(fn -> match?({:due, :storm}, state_of(zone, guid).step) end, 1_000)
      # (free again, his ability due before the step looks again)
      :ok = Instance.update_creature(zone, guid, &Map.put(&1, :casting_until, nil))
      trigger(zone, script_name(zone, guid), :on_timer, [{:ability, 0}, nil])
      assert eventually(fn -> 76_806 in casts(zone) end, 4_000), "no leap"
      refute 76_762 in casts(zone), "Flame Breath went before the step"
    end

    # (a tester, 2026-12-11: a Grapple that broke his Ground and Pound and took him under 33% gave his Moment of
    # Opportunity, and he went straight into Elemental Swarm: the hit landed before the Vulnerability, the step was set
    # for his next swing, and nothing looked again)
    test "a Moment of Opportunity that begins after a step was set for his next swing holds the step until it ends" do
      {zone, player, guid} = wrathbone_fight()
      now = System.monotonic_time(:millisecond)
      :ok = Instance.update_creature(zone, guid, &Map.put(&1, :next_attack_at, now + 1_000))
      health_pct(zone, guid, player, 65)
      assert eventually(fn -> match?({:starting, :storm}, state_of(zone, guid).step) end, 1_000)
      moo = %{cast_key: {guid, 1}, cc_state: 9, spell4_id: 30_334, expires_at: System.monotonic_time(:millisecond) + 2_500}
      :ok = Instance.update_creature(zone, guid, &Map.update(&1, :auras, %{test_moo: moo}, fn a -> Map.put(a, :test_moo, moo) end))
      Process.sleep(max(now + 2_000 - System.monotonic_time(:millisecond), 0))
      refute 76_806 in casts(zone), "he leapt in his Moment of Opportunity"
      assert eventually(fn -> 76_806 in casts(zone) end, 3_000), "no leap after it"
    end

    test "Inevitable Destruction's bombs: 91 over the twelve rings, just enough at 1.1% each for all of a player's health" do
      d = wrathbone_extra()["destruction"]
      counts = for k <- 0..(d["rings"] - 1), do: BezgelorWorld.Scripts.ProtogamesAcademy.Wrathbone.ring_count(d["total"], d["rings"], k)
      assert d["total"] == 91 and Enum.sum(counts) == 91
      assert counts == Enum.sort(counts, :desc) and List.last(counts) >= 1
    end

    test "a Magma Shard's path keeps to the ground, and ends at the first point 1 m past the room's edge" do
      alias BezgelorWorld.Scripts.ProtogamesAcademy.Shrapnel
      # (a bowl: the floor rises 0.1 m a metre out from the middle)
      ground = fn x, z -> 0.1 * :math.sqrt(x * x + z * z) end
      path = Shrapnel.path({0.0, 0.0, 0.0}, 0.0, ground)
      assert length(path) == 15
      for {x, y, z} <- path, do: assert_in_delta(y, ground.(x, z), 1.0e-9)
      assert_in_delta elem(List.last(path), 2), -30.0, 1.0e-9
      cut = Shrapnel.path({0.0, 0.0, 0.0}, 0.0, ground, %{center: {0.0, 0.0, 10.0}, edge_m: 21.0})
      assert {_, _, z} = List.last(cut)
      assert_in_delta z, -12.0, 1.0e-9
      assert Shrapnel.path({0.0, 5.0, 0.0}, 0.0, fn _, _ -> nil end) |> Enum.all?(&(elem(&1, 1) == 5.0))
      # (a rock that lands outside the room's circle: the circle is wrong there, and its shards fly all the way)
      assert length(Shrapnel.path({0.0, 0.0, 0.0}, 0.0, ground, %{center: {0.0, 0.0, 30.0}, edge_m: 21.0})) == 15
    end

    test "the room's walls (a tester's walk): a closed outline round the middle, and Inevitable Destruction's rings follow them" do
      [_, _, _ | _] = points = Map.fetch!(wrathbone_extra()["room"], "points")
      walls = %{points: for([x, z] <- points, do: {x / 1, z / 1})}
      [lx, _, lz] = wrathbone_extra()["room"]["landing"]
      assert BezgelorCore.Arena.inside?(walls, {lx / 1, lz / 1}, 10.0)
      # (a room 20 m wide east and west of the middle, 10 m north and south: the first ring reaches the walls less 2 m)
      {mx, _, mz} = @wrathbone_middle
      box = [[mx - 20, mz - 10], [mx + 20, mz - 10], [mx + 20, mz + 10], [mx - 20, mz + 10]]
      {zone, player, guid} = wrathbone_fight(room_points: box)
      wrathbone_past_transitions(zone, guid, player)
      health_pct(zone, guid, player, 14)
      assert eventually(fn -> 76_991 in casts(zone) end, 4_000), "no Inevitable Destruction"
      trigger(zone, script_name(zone, guid), :on_timer, [{:ring, 0}, nil])
      assert eventually(fn -> creatures_of(zone, 68_079, @wrathbone_middle, 30.0) != [] end, 3_000), "no fireballs"
      for c <- creatures_of(zone, 68_079, @wrathbone_middle, 30.0) do
        {x, _, z} = c.entity.position
        assert BezgelorCore.Arena.inside?(%{points: for([a, b] <- box, do: {a / 1, b / 1})}, {x, z}, 1.99), "a fireball at #{inspect({x, z})}"
      end
      assert Enum.any?(creatures_of(zone, 68_079, @wrathbone_middle, 30.0), &(abs(elem(&1.entity.position, 0) - mx) > 15.0)), "the ring is a circle"
    end

    test "Inevitable Destruction's stored orb places are the rings the script would work out from the walls" do
      alias BezgelorWorld.Scripts.ProtogamesAcademy.Wrathbone
      room = wrathbone_extra()["room"]
      d = wrathbone_extra()["destruction"]
      walls = %{points: for([x, z] <- room["points"], do: {x / 1, z / 1})}
      [cx, _, cz] = room["landing"]
      assert length(d["positions"]) == d["rings"]

      for {ring, k} <- Enum.with_index(d["positions"]) do
        n = Wrathbone.ring_count(d["total"], d["rings"], k)
        assert length(ring) == n, "ring #{k}"

        for {[x, _y, z], i} <- Enum.with_index(ring) do
          a = Wrathbone.ring_angle(k, i, n)
          {_, t, _} = BezgelorCore.Arena.leg(walls, {cx / 1, cz / 1}, {:math.cos(a), :math.sin(a)}, room["margin_m"])
          r = (d["rings"] - k) / d["rings"] * t
          assert_in_delta x, cx + r * :math.cos(a), 0.01
          assert_in_delta z, cz + r * :math.sin(a), 0.01
        end
      end
    end

    test "a Magma Shard's path stops 1 m past the room's walls" do
      alias BezgelorWorld.Scripts.ProtogamesAcademy.Shrapnel
      walls = %{arena: %{points: [{-10.0, -10.0}, {10.0, -10.0}, {10.0, 10.0}, {-10.0, 10.0}]}, slack_m: 1.0}
      # (heading -z from the middle: the wall at z = -10, past it by more than 1 m at z = -12)
      assert {_, _, z} = List.last(Shrapnel.path({0.0, 0.0, 0.0}, 0.0, fn _, _ -> nil end, walls))
      assert_in_delta z, -12.0, 1.0e-9
    end

    # (a tester, 2026-12-11: an ability cut his swing short; they go on his swing's beat)
    test "an ability that is ready waits for his next swing and goes off in its place" do
      assert spec_for(@wrathbone).abilities_on_swing
      {zone, _player, guid} = wrathbone_fight(abilities: ["Flame Breath"], first: 60_000, player_at: {3.0, 0.0, 0.0})
      :ok = Instance.update_creature(zone, guid, &Map.put(&1, :next_attack_at, System.monotonic_time(:millisecond) + 800))
      trigger(zone, script_name(zone, guid), :on_timer, [{:ability, 0}, nil])
      assert_action(zone, {:timer, {:ability_beat, 0}, _}, 1_000)
      Process.sleep(400)
      refute 76_762 in casts(zone), "Flame Breath before his swing was due"
      assert eventually(fn -> 76_762 in casts(zone) end, 1_500), "no Flame Breath on his swing's beat"
    end

    # (a tester, 2026-12-11: pushed past 15% as Magma Rock was thrown, Inevitable Destruction began at once)
    test "a step waits for a thrown Magma Rock to land" do
      {zone, player, guid} = wrathbone_fight(abilities: ["Magma Rock"], rock: %{"follow_ms" => 600, "land_ms" => 6_000}, player_at: {10.0, 0.0, 0.0})
      assert eventually(fn -> creatures_of(zone, 68_086, {10.0, 0.0, 0.0}, 0.5) != [] end, 4_000), "no spot"
      t0 = System.monotonic_time(:millisecond)
      health_pct(zone, guid, player, 65)
      # (his cast ends 5 s in, the rock lands 6 s after its circle stopped)
      Process.sleep(max(t0 + 5_200 - System.monotonic_time(:millisecond), 0))
      assert Instance.get_creature(zone, guid).casting_until <= System.monotonic_time(:millisecond), "his cast still on"
      refute 76_806 in casts(zone), "he leapt before the rock landed"
      assert eventually(fn -> 76_806 in casts(zone) end, 3_000), "no leap after it landed"
    end

    # (a tester, 2026-12-11: the leap to the 33% transition cut Flame Breath's last cones)
    test "a step waits for Flame Breath's cones too, which go on past its cast bar" do
      {zone, player, guid} = wrathbone_fight(abilities: ["Flame Breath"], player_at: {3.0, 0.0, 0.0})
      assert eventually(fn -> 76_762 in casts(zone) end, 4_000), "no Flame Breath"
      t0 = System.monotonic_time(:millisecond)
      # its bar over (3.37 s), its last cones not (4.5 s)
      Process.sleep(max(t0 + 3_500 - System.monotonic_time(:millisecond), 0))
      health_pct(zone, guid, player, 65)
      Process.sleep(max(t0 + 4_200 - System.monotonic_time(:millisecond), 0))
      refute 76_806 in casts(zone), "he leapt while Flame Breath's cones were still going off"
      assert eventually(fn -> 76_806 in casts(zone) end, 3_000), "no leap after the breath"
    end

    # (a tester's review of reference videos, 2026-12-11: he does not move until the whole breath is over; its phases run
    # 1.1 s past the bar, 76762's SpellPhase rows: 3366 + 400 + 400 + 334 ms)
    test "he stands through Flame Breath's last cones: he does not go after the tank until it is over" do
      assert spec_for(@wrathbone).abilities |> Enum.find(&(&1.name == "Flame Breath")) |> Map.get(:stands_through_phases)
      {zone, player, guid} = wrathbone_fight(abilities: ["Flame Breath"], player_at: {3.0, 0.0, 0.0}, auto_attack: spec_for(@wrathbone).auto_attack, stationary: false)
      assert eventually(fn -> 76_762 in casts(zone) end, 4_000), "no Flame Breath"
      t0 = System.monotonic_time(:millisecond)
      assert_in_delta Instance.get_creature(zone, guid).casting_until - t0, 4_500, 300
      Process.sleep(max(t0 + 3_600 - System.monotonic_time(:millisecond), 0))
      at = Instance.get_creature(zone, guid).entity.position
      Instance.player_moved(zone, player, {20.0, 0.0, 0.0}, {0.0, 0.0, 0.0})
      Process.sleep(max(t0 + 4_300 - System.monotonic_time(:millisecond), 0))
      c = Instance.get_creature(zone, guid)
      assert c.entity.position == at and c[:move] == nil, "he went after the tank while the breath went on"
      assert eventually(fn -> Instance.get_creature(zone, guid)[:move] != nil end, 2_000), "he did not go after the tank after the breath"
    end

    # (a tester, 2026-12-10: Flame Breath's cones still going off as Magma Rock began, then Ground and Pound with no pause)
    test "his abilities do not run into each other: each waits until the last has played out, then the gap" do
      assert spec_for(@wrathbone).ability_gap_ms == 3_000
      {zone, _player, _guid} = wrathbone_fight(abilities: ["Flame Breath", "Magma Rock", "Ground and Pound"], gap: 300, player_at: {3.0, 0.0, 0.0})

      t0 = System.monotonic_time(:millisecond)

      started =
        Enum.reduce_while(Stream.repeatedly(fn -> :tick end), %{}, fn _, at ->
          now = casts(zone)
          t = System.monotonic_time(:millisecond) - t0
          at = Enum.reduce([76_762, 76_999, 76_742], at, &if(&1 in now, do: Map.put_new(&2, &1, t), else: &2))
          if map_size(at) == 3 or t > 16_000, do: {:halt, at}, else: (Process.sleep(50) && {:cont, at})
        end)

      assert map_size(started) == 3, "not all three: #{inspect(started)}"
      # Flame Breath: a 3.37 s cast whose last cones end at 4.5 s; Magma Rock a 5 s cast (50 ms polling slack)
      assert started[76_999] - started[76_762] >= 4_500 + 300 - 100, "Magma Rock ran into Flame Breath: #{inspect(started)}"
      assert started[76_742] - started[76_999] >= 5_000 + 300 - 100, "Ground and Pound ran into Magma Rock: #{inspect(started)}"
    end

    # (a tester's fight, 2026-12-10: after an interrupted Ground and Pound the next ability came as his Moment of
    # Opportunity ended)
    test "an interrupted cast holds the next ability only for the gap, counted from the interrupt, while he is held" do
      {zone, _player, guid} = wrathbone_fight(abilities: ["Ground and Pound"], every: 1_000, gap: 2_000, player_at: {3.0, 0.0, 0.0})
      assert eventually(fn -> 76_742 in casts(zone) end, 4_000), "no Ground and Pound"
      Process.sleep(1_500)
      assert Enum.count(casts(zone), &(&1 == 76_742)) == 1, "a second Ground and Pound during the channel"
      # the interrupt: his cast stops and he is held 1.5 s (as in a Moment of Opportunity)
      t0 = System.monotonic_time(:millisecond)
      :ok = Instance.update_creature(zone, guid, &Map.put(&1, :casting_until, t0 + 1_500))
      trigger(zone, script_name(zone, guid), :on_interrupted, [[76_742]])
      assert eventually(fn -> Enum.count(casts(zone), &(&1 == 76_742)) == 2 end, 4_000), "the next ability waits out the 30 s channel"
      after_ms = System.monotonic_time(:millisecond) - t0
      assert after_ms >= 1_900 and after_ms < 2_900, "the gap is not counted from the interrupt: #{after_ms} ms"
    end

    # (a tester's fight, 2026-12-10: after each transition Magma Rock came first, a few seconds after he landed)
    test "after a transition his abilities come back at their `resume_ms`, not their first-pull times: Magma Rock first" do
      resume = for a <- spec_for(@wrathbone).abilities, into: %{}, do: {a.name, a.resume_ms}
      assert resume["Magma Rock"] < resume["Flame Breath"] and resume["Magma Rock"] < resume["Ground and Pound"]
      {zone, player, guid} = wrathbone_fight(abilities: ["Magma Rock"], player_at: {3.0, 0.0, 0.0})
      assert eventually(fn -> 76_999 in casts(zone) end, 2_000), "no Magma Rock at the pull (first_ms 150 here)"
      wrathbone_transition(zone, guid, player, 65, 76_975)
      trigger(zone, script_name(zone, guid), :on_timer, [{:transition_end, :storm}, nil])
      assert eventually(fn -> state_of(zone, guid).phase == "P2" end, 2_000)
      t0 = System.monotonic_time(:millisecond)
      # (the rocks he has thrown: the action log is too short to count casts past the shards')
      assert eventually(fn -> state_of(zone, guid).rocks == 2 end, resume["Magma Rock"] + 3_000), "no Magma Rock after the transition"
      after_ms = System.monotonic_time(:millisecond) - t0
      assert after_ms >= resume["Magma Rock"] - 300, "Magma Rock at its first-pull time after the transition: #{after_ms} ms"
    end

    # (a tester, 2026-12-10: killed, he sat up in a stunned pose; the out-of-combat stand state came after his death)
    test "his death: he leaves combat, then dies, and no stand state follows to take him out of his death pose" do
      {zone, player, guid} = wrathbone_fight(auto_attack: spec_for(@wrathbone).auto_attack, player_at: {3.0, 0.0, 0.0})
      Process.sleep(500)
      _ = collect_packets(50)
      damage(zone, guid, player, 1_000_000_000)
      mine = for {op, <<^guid::little-32, _::binary>>} <- collect_packets(500), do: op
      assert :server_entity_death_state in mine
      refute :server_entity_stand_state in mine, "a stand state after his death: #{inspect(mine)}"
      assert Enum.find_index(mine, &(&1 == :server_unit_entered_combat)) < Enum.find_index(mine, &(&1 == :server_entity_death_state))
    end

    test "he swings in melee" do
      _ = capture_creature_spells()
      {_zone, player, _guid} = wrathbone_fight(auto_attack: spec_for(@wrathbone).auto_attack, player_at: {3.0, 0.0, 0.0})
      assert_receive {:creature_spell, spell, [^player]} when spell in [76_740, 76_741], 6_000
    end

    test "Flame Breath is cast at the tank and follows them: the cones go off where the tank stands when it completes" do
      _ = capture_creature_spells()
      {zone, player, _guid} = wrathbone_fight(abilities: ["Flame Breath"], player_at: {15.0, 0.0, 0.0})
      assert_action(zone, {:cast, :self, 76_762, :target, [track: true, stand: :phases]}, 4_000)
      # (a quarter turn away: out of the cones he began with)
      Instance.player_moved(zone, player, {0.0, 0.0, 15.0}, {0.0, 0.0, 0.0})
      assert_receive {:creature_spell, 76_762, hit}, 5_000
      assert player in hit, "the breath went off where the tank was when it began"
    end

    test "Magma Rock: his own cast at a player; where its circle stops he throws (77000, part of his cast), eight shards" do
      # (the rock lands 3.1 s after its circle stops; shortened here)
      assert %{"throw_ms" => 2_950, "missile_mps" => 75} = wrathbone_extra()["magma_rock"]
      {zone, player, guid} = wrathbone_fight(abilities: ["Magma Rock"], rock: %{"follow_ms" => 600, "land_ms" => 1_000}, player_at: {10.0, 0.0, 0.0})
      # he casts it himself (his 5 s cast; the client draws the circle on the player); the throw is left to the script
      assert_action(zone, {:cast, :self, 76_999, ^player, [skip_proxies: [77_000], target_visuals: false]}, 3_000)
      assert Instance.get_creature(zone, guid).casting_until - System.monotonic_time(:millisecond) > 3_000, "he does not stand through it"
      until = Instance.get_creature(zone, guid).casting_until
      there = {12.0, 0.0, 6.0}
      Instance.player_moved(zone, player, there, {0.0, 0.0, 0.0})

      # it stops where the player is: a unit there (the Rock, no model), and his throw at it begins as part of his cast
      assert eventually(fn -> creatures_of(zone, 68_086, there, 0.5) != [] end, 2_000), "no spot"
      # (its circle held until the spot goes: past 77000's last phase at 2.5 s to the landing and 0.4 s more; a tester,
      # 2026-12-11, saw it taken down before the rock landed)
      assert_action(zone, {:apply_aura, {:spawned, {:rock_spot, 1}}, 77_000, :self, [parent: 76_999, skip_proxies: [77_003], hold_finish_ms: _]}, 2_000)
      [hold] = for {_, {:apply_aura, _, 77_000, :self, opts}} <- actions(zone), do: opts[:hold_finish_ms]
      assert is_integer(hold) and hold >= 0
      assert Instance.get_creature(zone, guid).casting_until == until, "the throw ended or changed his cast"
      refute Enum.any?(actions(zone), &match?({_, {:cast, {:spawned, {:rock_spot, 1}}, 76_999, _, _}}, &1)), "a second Magma Rock cast at the spot (it draws a rock there)"
      assert_action(zone, {:cast, {:spawned, {:rock_spot, 1}}, 77_003, {:spawned, {:rock_spot, 1}}, _}, 2_000)

      # the rock lands: eight shards, each facing its own way, 45 degrees apart, centred on the edge of the rock's 5 m
      # circle on its line (a tester's review of reference footage, 2026-12-11)
      assert eventually(fn -> length(for({_, {:spawn, 68_095, _, _}} <- actions(zone), do: 1)) == 8 end, 2_000), "eight shards"
      {tx, _, tz} = there
      starts = for {_, {:spawn, 68_095, {x, _, z}, opts}} <- actions(zone), do: {Keyword.fetch!(opts, :yaw), x, z}
      assert Enum.map(Enum.sort(Enum.map(starts, &elem(&1, 0))), &Float.round(&1 * 4 / :math.pi(), 6)) == Enum.map(0..7, &(&1 / 1))
      for {yaw, x, z} <- starts do
        assert_in_delta x, tx - :math.sin(yaw) * 5.0, 1.0e-6
        assert_in_delta z, tz - :math.cos(yaw) * 5.0, 1.0e-6
      end
      assert eventually(fn -> 77_004 in casts(zone) end, 2_000), "a shard casts its circle"

      # straight out along its facing: 30 m in 3 s (looked at 0.3 s in, before the ones nearest the test room's 20 m
      # edge reach it, starting 5 m out)
      Process.sleep(300)
      shards = creatures_of(zone, 68_095, there, 40.0)
      assert length(shards) == 8

      for c <- shards do
        {yaw, _, _} = c.entity.rotation
        {x, _, z} = c.entity.position
        {dx, dz} = {x - 12.0, z - 6.0}
        far = :math.sqrt(dx * dx + dz * dz)
        assert far > 5.0, "a shard has not flown"
        assert abs(dx / far + :math.sin(yaw)) < 0.05 and abs(dz / far + :math.cos(yaw)) < 0.05, "a shard is off its line"
      end
    end

    # (a tester, 2026-12-11: the rock and the shards hit, the challenge was lost, and no damage. Their damage rows (77003,
    # 77006) are gated on the Difficulty prerequisite (14409 / 14893), and the units the script spawns had no difficulty)
    test "Magma Rock and its shards hurt: the units his script spawns are in his difficulty" do
      alias BezgelorWorld.Spell.Unit
      # (on the spot no shard hits: the impact is the one hit, and a deflect, 5% of hits, would leave the player untouched)
      {zone, player, _guid} = wrathbone_fight(abilities: ["Magma Rock"], rock: %{"follow_ms" => 600, "land_ms" => 1_000}, player_at: {10.0, 0.0, 0.0}, health: 1_000_000, luck: false)
      assert eventually(fn -> creatures_of(zone, 68_086, {10.0, 0.0, 0.0}, 0.5) != [] end, 4_000), "no spot"
      [spot] = creatures_of(zone, 68_086, {10.0, 0.0, 0.0}, 0.5)
      assert Unit.from_creature(Instance.get_creature(zone, spot.entity.guid)).difficulty == 0
      assert eventually(fn -> creatures_of(zone, 68_095, {10.0, 0.0, 0.0}, 40.0) != [] end, 3_000), "no shards"
      for c <- creatures_of(zone, 68_095, {10.0, 0.0, 0.0}, 40.0), do: assert(Unit.from_creature(Instance.get_creature(zone, c.entity.guid)).difficulty == 0)
      assert eventually(fn -> player_health(zone, player) < 1_000_000 end, 3_000), "the rock and its shards did no damage"
    end

    # The rock's landing (77003) proxies the eight shard circles at the units it hits. The shards hold their circles
    # themselves (`Shrapnel`); cast at the player by the rock, a circle stayed on them as an endless aura and Magma
    # Shard (77006) ticked on them wherever they went (playtest, 2026-12-16: only after a hit by the falling rock).
    # The player stands where the rock lands, then runs far from every shard: from then on their health stays.
    test "Magma Rock: the falling rock leaves no shard circle on the player it hits" do
      {zone, player, _guid} = wrathbone_fight(abilities: ["Magma Rock"], rock: %{"follow_ms" => 600, "land_ms" => 1_000}, player_at: {10.0, 0.0, 0.0}, health: 1_000_000, luck: false)
      # (the circles 77003 proxies: 77004 "Sharpnel 0" to 77030 "Sharpnel 315")
      circles = [77_004, 77_018, 77_020, 77_022, 77_024, 77_026, 77_028, 77_030]

      assert eventually(fn -> length(for({_, {:spawn, 68_095, _, _}} <- actions(zone), do: 1)) == 8 end, 9_000), "eight shards"
      Process.sleep(300)

      on_player = for {_, %{spell4_id: id}} <- player_auras(zone, player), id in circles, do: id
      assert on_player == [], "shard circles on the player: #{inspect(on_player)}"

      # 68 m from where the rock landed: no shard flies that far (42 m)
      :ok = Instance.update_entity(zone, player, &%{&1 | position: {-60.0, 0.0, 0.0}})
      Process.sleep(1_500)
      before = player_health(zone, player)

      # the health every 10 ms for 3 s: a Magma Shard tick comes every 500 ms
      samples =
        for _ <- 1..300 do
          Process.sleep(10)
          player_health(zone, player)
        end

      assert Enum.all?(samples, &(&1 == before)), "Magma Shard kept ticking: #{inspect(Enum.dedup([before | samples]))}"
    end

    # (a tester, 2026-12-11: the circle at the spot vanished before it had filled; a fixed 3.1 s landing was early for a
    # far player)
    # (a tester, 2026-12-11: the circle at the spot went before the rock landed, at any distance. Its spell, 77000, is a
    # proxy of his cast, and a proxy's Finish went out with its last execution, past the script's hold)
    test "Magma Rock's circle at the spot (77000) stays until the rock has landed (77003)" do
      {_zone, _player, _guid} = wrathbone_fight(abilities: ["Magma Rock"], player_at: {10.0, 0.0, 0.0})

      # Read the casts' starts and finishes until the circle's own Finish arrives, however long a loaded
      # machine takes to get there (the rock lands about 9 s in); the 60 s only ends a run where it never comes.
      seen = spell_starts_and_finishes_until_circle_goes(System.monotonic_time(:millisecond) + 60_000, nil, [])

      circle = Enum.find_value(seen, fn {:start, cid, 77_000} -> cid; _ -> nil end)
      assert circle, "no circle at the spot"
      landed = Enum.find_index(seen, &match?({:start, _, 77_003}, &1))
      gone = Enum.find_index(seen, &match?({:finish, ^circle, _}, &1))
      assert gone, "the circle never went"
      # (the reading stops at the circle's Finish: a rock not seen landing by then landed after it, or not at all)
      assert landed && landed < gone, "the circle went before the rock landed"
    end

    # The Spell Starts (`{:start, cast id, Spell4 id}`) and Finishes (`{:finish, cast id, nil}`) sent, in order, up
    # to and with the Finish of the first 77000 cast, or all of them by the deadline.
    defp spell_starts_and_finishes_until_circle_goes(deadline, circle, acc) do
      message =
        receive do
          {:sent, op, <<cid::little-32, rest::binary>>, _} when op in [:server_spell_start, :server_spell_finish] -> {op, cid, rest}
          {:sent, _, op, <<cid::little-32, rest::binary>>} when op in [:server_spell_start, :server_spell_finish] -> {op, cid, rest}
        after max(deadline - System.monotonic_time(:millisecond), 0) -> nil
        end

      case message do
        nil ->
          Enum.reverse(acc)

        {:server_spell_start, cid, <<bits::little-32, _::binary>>} ->
          spell4 = Bitwise.band(bits, 0x3FFFF)
          circle = if circle == nil and spell4 == 77_000, do: cid, else: circle
          spell_starts_and_finishes_until_circle_goes(deadline, circle, [{:start, cid, spell4} | acc])

        {:server_spell_finish, cid, _} when cid == circle ->
          Enum.reverse([{:finish, cid, nil} | acc])

        {:server_spell_finish, cid, _} ->
          spell_starts_and_finishes_until_circle_goes(deadline, circle, [{:finish, cid, nil} | acc])
      end
    end



    test "Magma Rock lands when its missile gets there: 2.95 s after the circle stops, and its flight at 75 m/s" do
      {zone, _player, guid} = wrathbone_fight(abilities: ["Magma Rock"], rock: %{"follow_ms" => 600, "land_ms" => nil}, player_at: {30.0, 0.0, 0.0})
      assert %{"throw_ms" => 2_950, "missile_mps" => 75} = wrathbone_extra()["magma_rock"]
      at = Instance.get_creature(zone, guid).entity.position
      expected = 2_950 + round(distance(at, {30.0, 0.0, 0.0}) / 75 * 1000)
      assert expected > 3_200
      assert_action(zone, {:timer, {:rock_land, 1}, ^expected, _}, 4_000)
    end

    # (a tester, 2026-12-11: the rock seemed to do no damage. It took 16 with the spot's own Assault Power, 60 with his)
    test "Magma Rock's impact strikes with his power: as hard as his own spell, not the spot's" do
      alias BezgelorWorld.Spell.{DamageCalculator, Unit}
      # (one hit, the impact: a deflect, 5% of hits, would leave the player untouched)
      {zone, player, guid} = wrathbone_fight(abilities: ["Magma Rock"], rock: %{"follow_ms" => 600, "land_ms" => 1_000}, player_at: {10.0, 0.0, 0.0}, health: 1_000_000, luck: false)
      assert eventually(fn -> creatures_of(zone, 68_086, {10.0, 0.0, 0.0}, 0.5) != [] end, 4_000), "no spot"
      [spot] = creatures_of(zone, 68_086, {10.0, 0.0, 0.0}, 0.5)
      row = Enum.find(BezgelorData.Store.get_spell4_effects(77_003), &(&1.effectType == 8 and &1.prerequisiteIdTargetApply == 14_409))
      boss = Unit.from_creature(Instance.get_creature(zone, guid))
      victim = %{boss | guid: player}
      assert DamageCalculator.base_value(Unit.from_creature(Instance.get_creature(zone, spot.entity.guid)), victim, row) == DamageCalculator.base_value(boss, victim, row)
      # (on the spot, where no shard hits: the impact alone)
      assert eventually(fn -> player_health(zone, player) <= 1_000_000 - 40 end, 3_000), "the impact took #{1_000_000 - player_health(zone, player)}"
    end

    # (a tester, 2026-12-11: hit by all eight shards at once on the landing spot; at most one, so a player of the level is
    # not killed by one rock. The eight start on the rock circle's edge, 5 m out, and fly on from there)
    for {where, offset, most} <- [{"on the landing spot", {0.0, 0.0, 0.0}, 0}, {"5 m out on a shard's line", {0.0, 0.0, -5.0}, 1}, {"10 m out on a shard's line", {0.0, 0.0, -10.0}, 1}] do
      test "Magma Shards: a player #{where} is hit by #{most}" do
        {dx, dy, dz} = unquote(Macro.escape(offset))
        _ = capture_creature_spells()
        {zone, player, _guid} = wrathbone_fight(abilities: ["Magma Rock"], rock: %{"follow_ms" => 600, "land_ms" => 1_000}, player_at: {10.0, 0.0, 0.0})
        assert eventually(fn -> creatures_of(zone, 68_086, {10.0, 0.0, 0.0}, 0.5) != [] end, 4_000), "no spot"
        Instance.player_moved(zone, player, {10.0 + dx, dy, dz}, {0.0, 0.0, 0.0})
        assert eventually(fn -> creatures_of(zone, 68_095, {10.0, 0.0, 0.0}, 40.0) != [] end, 3_000), "no shards"
        hits = Stream.repeatedly(fn -> receive do: ({:creature_spell, 77_006, hit} -> player in hit), after: (3_500 -> nil) end) |> Enum.take_while(&(&1 != nil)) |> Enum.count(& &1)
        assert hits == unquote(most), "#{hits} shard hits"
      end
    end

    # GitHub #1039: 77006 would not reach them, but the shards took them for hit and spared them after the Void.
    test "a Magma Shard does not take a player in Void Slip's Void for hit" do
      zone =
        start_zone(scripts: [{:map, :all, Spawner, nil}, {:creature, [68_095], Shrapnel, nil}])

      # (on its way, 1 m from where it starts)
      at = {0.0, 0.0, -1.0}
      player = join(zone, id: 7_701, position: at)
      slipped = join(zone, id: 7_702, position: at)
      in_the_void? = slip_into_void(zone, slipped)
      Instance.scripts(zone, {:signal_maps, :spawn, {68_095, {0.0, 0.0, 0.0}, 10}})

      assert_action(zone, {:cast, :self, 77_006, ^player}, 2_000)
      assert script_state(zone, "Shrapnel").hit == [player]
      assert in_the_void?.()
      assert for({_, {:cast, :self, 77_006, who}} <- actions(zone), do: who) == [player]
      assert script_errors(zone) == []
    end

    # (76975's signals at 0.5 s and 28 s; the veteran storm's meteors run 28 s: to the cast's end, the last ones landed
    # while he leapt)
    test "Meteor Storm's meteors fall from 0.5 s to 28 s, not to the end of the 30 s cast" do
      assert %{"first_ms" => 500, "every_ms" => 100, "last_ms" => 28_000} = wrathbone_extra()["meteors"]
      {zone, player, guid} = wrathbone_fight()
      wrathbone_transition(zone, guid, player, 65, 76_975)
      # (meteor n falls at 0.5 s + (n - 1) x 0.1 s: the 276th at 28 s is the last)
      trigger(zone, script_name(zone, guid), :on_timer, [{:meteor, 275}, nil])
      assert_action(zone, {:timer, {:meteor, 276}, 100})
      trigger(zone, script_name(zone, guid), :on_timer, [{:meteor, 276}, nil])
      refute Enum.any?(actions(zone), &match?({_, {:timer, {:meteor, 277}, _}}, &1)), "a meteor after 28 s"
    end

    test "below 66%: Meteor Storm. A leap to the Leap Target at his spawn point; meteors at random points; no disarm; a leap to the middle" do
      {zone, player, guid} = wrathbone_fight()
      # (somewhere else in the room when his health reaches the step)
      :ok = Instance.update_creature(zone, guid, &put_in(&1.entity.position, {8.0, 0.0, 6.0}))
      health_pct(zone, guid, player, 65)

      # the leap, cast at the Leap Target (68009) standing at his spawn point
      assert_action(zone, {:cast, :self, 76_806, {:spawned, :leap_target}}, 2_000)
      assert eventually(fn -> creatures_of(zone, 68_009, {0.0, 0.0, 0.0}, 0.5) != [] end, 1_000), "no Leap Target at his spawn point"
      assert_action(zone, {:say, {:creature_id, 68_342}, {:line, 657_166}}, 1_000)
      assert told?(zone, 633_488), "no warning \"shields himself as fire rains down\""
      assert eventually(fn -> untouchable?(zone, guid) end, 1_000)
      {_, {:pose, :self, samples}} = Enum.find(actions(zone), &match?({_, {:pose, :self, _}}, &1))
      {ms, home, _} = List.last(samples)
      # (he stands through Leap's 1 s cast, then flies for its ForcedMove's 1 s: a tester, 2026-12-11, saw the leap played
      # as he landed when he flew during the cast)
      assert ms == 2_000 and distance(home, {0.0, 0.0, 0.0}) < 0.01, "he does not leap home in two seconds: #{inspect(List.last(samples))}"
      [{0, start, _}, {1_000, start, _} | _] = samples
      assert distance(start, home) > 1.0, "he does not stand through the cast"
      assert Enum.any?(samples, fn {_, {_, y, _}, _} -> y > 5.0 end), "no arc"

      middle = @wrathbone_middle
      assert_action(zone, {:cast, :self, 76_975, :self, [spared: [^player], hold_facing: ^middle]}, 3_000)
      await_spell_start(76_975, 2_000)
      # Shielded (76815) once, from the cast (its proxy): a second copy from the script replaced the first, and the
      # cast bar did not show on the perch (a tester, 2026-12-11)
      assert eventually(fn -> 76_815 in aura_ids(zone, guid) end, 1_000), "no Shielded from the cast"
      refute Enum.any?(actions(zone), &match?({_, {:apply_aura, :self, 76_815, _, _}}, &1)), "Shielded applied again by the script"
      {yaw, _, _} = Instance.get_creature(zone, guid).entity.rotation
      assert abs(yaw - BezgelorCore.Telegraph.angle_to({0.0, 0.0, 0.0}, middle)) < 0.01, "he does not face the room's middle: #{inspect({yaw, Instance.get_creature(zone, guid).entity.position, Instance.get_creature(zone, guid).ai.state})}"
      assert eventually(fn -> creatures_of(zone, 68_009, {0.0, 0.0, 0.0}, 0.5) == [] end, 1_000), "the Leap Target stays"
      refute 76_982 in casts(zone), "Elemental Swarm came first"
      assert creatures_of(zone, 67_977, {0.0, 0.0, 0.0}, 40.0) == [], "Flamelings in the first transition"

      # a meteor every 0.1 s, each from a Meteor Unit (68025) at a random point of the room (20 m about the middle here)
      assert eventually(fn -> length(for({_, {:spawn, 68_025, _, _}} <- actions(zone), do: 1)) >= 10 end, 3_000), "too few meteors"
      spots = for {_, {:spawn, 68_025, at, _}} <- actions(zone), do: at
      assert Enum.all?(spots, &(distance(&1, middle) <= 20.0)), "a meteor outside the room"
      assert length(Enum.uniq(spots)) == length(spots), "meteors on the same spot"
      assert Enum.any?(spots, &(distance(&1, {4.0, 0.0, 0.0}) > 6.0)), "the meteors only fall on the player"
      assert eventually(fn -> 76_820 in casts_at_spawned(zone) end, 2_000), "no Meteor Strike from a Meteor Unit"
      # (its hit reaction only when it hurts: its second phase, not the Fluff of its first)
      assert Enum.any?(for({_, {:cast, {:spawned, {:meteor, _}}, 76_820, _, opts}} <- actions(zone), do: opts[:target_visuals]), &(&1 == [1]))
      refute 24 in cc_states(zone, player), "the player is disarmed"

      trigger(zone, script_name(zone, guid), :on_timer, [{:transition_end, :storm}, nil])
      assert eventually(fn -> not untouchable?(zone, guid) and state_of(zone, guid).phase == "P2" end, 2_000), "the storm does not end"

      # the leap to the middle of the room, at a Leap Target there (a tester, 2026-12-11: cast at himself, the client drew
      # no leap down)
      assert eventually(fn -> Enum.count(actions(zone), &match?({_, {:cast, :self, 76_806, {:spawned, :leap_target}}}, &1)) == 2 end, 1_000), "no leap after the storm"
      refute Enum.any?(actions(zone), &match?({_, {:cast, :self, 76_806, :self}}, &1)), "a leap at himself"
      assert eventually(fn -> creatures_of(zone, 68_009, middle, 0.5) != [] end, 1_000), "no Leap Target in the middle"
      {_, {:pose, :self, out}} = actions(zone) |> Enum.filter(&match?({_, {:pose, :self, _}}, &1)) |> List.last()
      assert distance(elem(List.last(out), 1), middle) < 0.01, "he does not land in the middle"
      assert eventually(fn -> state_of(zone, guid).step == nil end, 3_000), "he does not land"
      assert eventually(fn -> creatures_of(zone, 68_009, middle, 0.5) == [] end, 1_000), "the Leap Target in the middle stays"
      n = length(for({_, {:spawn, 68_025, _, _}} <- actions(zone), do: 1))
      Process.sleep(400)
      assert length(for({_, {:spawn, 68_025, _, _}} <- actions(zone), do: 1)) == n, "meteors after the storm"
      assert script_errors(zone) == []
    end

    test "below 33%: Elemental Swarm. The leap again; Flamelings come and the last one killed ends his cast and his shield" do
      {zone, player, guid} = wrathbone_fight()
      wrathbone_transition(zone, guid, player, 65, 76_975)
      trigger(zone, script_name(zone, guid), :on_timer, [{:transition_end, :storm}, nil])
      wrathbone_transition(zone, guid, player, 32, 76_982)
      assert Enum.count(actions(zone), &match?({_, {:cast, :self, 76_806, {:spawned, :leap_target}}}, &1)) == 3, "no leap for the second transition"
      assert Enum.any?(actions(zone), &match?({_, {:say, {:creature_id, 68_342}, {:line, 657_170}}}, &1)), "Phineas says nothing"
      assert told?(zone, 633_490), "no warning \"Destroy the Flamelings\""
      assert untouchable?(zone, guid)
      assert eventually(fn -> length(creatures_of(zone, 67_977, {0.0, 0.0, 0.0}, 40.0)) == 6 end, 3_000), "no Flamelings"
      # spread on a ring round the room's middle (17 m here), not around him
      for c <- creatures_of(zone, 67_977, {0.0, 0.0, 0.0}, 40.0), do: assert_in_delta(distance(c.entity.position, @wrathbone_middle), 17.0, 0.5)
      assert match?({:error, _}, damage(zone, guid, player, 1))

      # a stack of Instability on each Flameling every 3 s, as a proxy of his cast, which goes on; the warning 6 s before the end
      until = Instance.get_creature(zone, guid).casting_until
      stops = fn -> Enum.count(actions(zone), &match?({_, {:stop_casting, :self}}, &1)) end
      stopped = stops.()
      # (the real stacks would come between the two given here)
      %{id: script} = script(zone, script_name(zone, guid))
      hold_timers(zone, script)
      trigger(zone, script_name(zone, guid), :on_timer, [{:instability, 1}, nil])
      trigger(zone, script_name(zone, guid), :on_timer, [{:instability, 2}, nil])
      stacks = fn -> for c <- creatures_of(zone, 67_977, {0.0, 0.0, 0.0}, 40.0), do: BezgelorWorld.Spell.Unit.from_creature(Instance.get_creature(zone, c.entity.guid)).aura_stacks[76_777] end
      assert eventually(fn -> stacks.() == List.duplicate(2, 6) end, 2_000), "Instability does not stack: #{inspect(stacks.())}"
      # Every stack is a cast of its own, by which the client makes a Flameling larger: a size sent beside them would count twice.
      for c <- creatures_of(zone, 67_977, {0.0, 0.0, 0.0}, 40.0), flameling = Instance.get_creature(zone, c.entity.guid) do
        casts = for {_, %{spell4_id: 76_777} = a} <- flameling.auras, do: a.cast_id
        assert length(Enum.uniq(casts)) == 2
        assert_in_delta flameling.spawn_def.scale, 1.21, 0.001
      end

      refute Enum.any?(actions(zone), &match?({_, {:packet, :players, %{commands: [%{type: :set_scale} | _]}}}, &1))
      assert stops.() == stopped, "his cast stopped"
      assert Instance.get_creature(zone, guid).casting_until == until, "his cast changed"
      trigger(zone, script_name(zone, guid), :on_timer, [:swarm_warning, nil])
      assert eventually(fn -> told?(zone, 633_837) end, 1_000), "no warning \"about to detonate\""

      release_timers(zone, script)
      for c <- creatures_of(zone, 67_977, {0.0, 0.0, 0.0}, 40.0), do: damage(zone, c.entity.guid, player, 1_000_000_000)
      # (a tester, 2026-12-11: he leapt a couple of seconds too early) his cast and shield end `cleared_ms` later
      assert wrathbone_extra()["swarm"]["cleared_ms"] == 2_000
      Process.sleep(1_000)
      assert untouchable?(zone, guid) and state_of(zone, guid).phase == "S2", "the swarm ended at once"
      assert eventually(fn -> not untouchable?(zone, guid) end, 3_000), "the swarm is not over"
      assert state_of(zone, guid).phase == "P3"
      assert_action(zone, {:stop_casting, :self}, 1_000)
    end

    test "the Flamelings that live when Elemental Swarm ends explode" do
      {zone, player, guid} = wrathbone_fight()
      wrathbone_transition(zone, guid, player, 65, 76_975)
      trigger(zone, script_name(zone, guid), :on_timer, [{:transition_end, :storm}, nil])
      wrathbone_transition(zone, guid, player, 32, 76_982)
      assert eventually(fn -> length(creatures_of(zone, 67_977, {0.0, 0.0, 0.0}, 40.0)) == 6 end, 3_000), "not six Flamelings"
      # (two left alive: their 25% each leaves the player standing. All six took 150%, the player died, and he reset to
      # full health within 2 s, sometimes before the check below)
      for c <- creatures_of(zone, 67_977, {0.0, 0.0, 0.0}, 40.0) |> Enum.drop(2), do: damage(zone, c.entity.guid, player, 1_000_000_000)
      assert eventually(fn -> length(creatures_of(zone, 67_977, {0.0, 0.0, 0.0}, 40.0) |> Enum.filter(&(&1.entity.health > 0))) == 2 end, 3_000)
      before = player_health(zone, player)
      trigger(zone, script_name(zone, guid), :on_timer, [{:transition_end, :swarm}, nil])
      assert eventually(fn -> not untouchable?(zone, guid) end, 2_000)
      boss_health = Instance.get_creature(zone, guid).entity.health
      assert eventually(fn -> Enum.count(casts(zone), &(&1 == 76_781)) == 2 end, 3_000), "the two Flamelings left do not detonate: #{Enum.count(casts(zone), &(&1 == 76_781))}"
      # (a tester, 2026-12-11: the detonations did no damage. 76781 has no telegraph and no area constraints: its 25% of
      # maximum health reaches every player in the instance, not him)
      assert eventually(fn -> player_health(zone, player) < before end, 2_000), "the detonations did no damage"
      assert player_health(zone, player) > 0, "the player died, and he resets"
      assert Instance.get_creature(zone, guid).entity.health == boss_health, "the detonations hurt him"
    end

    # (a tester's call, 2026-12-11: damage that takes him past 33% before Meteor Storm begins is rewarded)
    test "a hit past both steps: Elemental Swarm, and Meteor Storm is skipped" do
      {zone, player, guid} = wrathbone_fight()
      wrathbone_transition(zone, guid, player, 30, 76_982)
      refute 76_975 in casts(zone), "Meteor Storm was not skipped"
      clear_flamelings(zone, player)
      trigger(zone, script_name(zone, guid), :on_timer, [{:transition_end, :swarm}, nil])
      assert eventually(fn -> state_of(zone, guid).phase == "P3" end, 2_000)
      Process.sleep(1_500)
      refute 76_975 in casts(zone), "Meteor Storm after the swarm"
      assert state_of(zone, guid).done == 2
    end

    test "past 33% while Meteor Storm waits for his cast to end: Elemental Swarm, and the storm is skipped" do
      {zone, player, guid} = wrathbone_fight(abilities: ["Flame Breath"], player_at: {3.0, 0.0, 0.0})
      assert eventually(fn -> 76_762 in casts(zone) end, 4_000), "no Flame Breath"
      health_pct(zone, guid, player, 65)
      Process.sleep(300)
      refute 76_806 in casts(zone), "he leapt during Flame Breath"
      health_pct(zone, guid, player, 30)
      assert eventually(fn -> 76_982 in casts(zone) end, 8_000), "no Elemental Swarm"
      refute 76_975 in casts(zone), "Meteor Storm was not skipped"
      assert state_of(zone, guid).phase == "S2"
    end

    test "Inevitable Destruction: one cast at 15%, with Phineas and the warning; fireballs in rings from the room's edge inward, Growing Weary on him, nothing hurts, and when it completes everyone dies" do
      # (its 200% 0.5 s after the detonations, the row's delayTime; 2 s here, so the hits can be counted first)
      assert wrathbone_extra()["destruction"]["kill_ms"] == 500
      {zone, player, guid} = wrathbone_fight(destruction: %{"kill_ms" => 2_000})
      wrathbone_past_transitions(zone, guid, player)
      refute 76_991 in casts(zone)
      health_pct(zone, guid, player, 16)
      Process.sleep(200)
      refute 76_991 in casts(zone), "before 15%"
      health_pct(zone, guid, player, 14)
      assert_action(zone, {:cast, :self, 76_991, :self, [spared: [^player]]}, 2_000)
      assert Enum.any?(actions(zone), &match?({_, {:say, {:creature_id, 68_342}, {:line, 657_168}}}, &1)), "Phineas says nothing"
      assert told?(zone, 633_491), "no warning \"Kill Wrathbone before\""
      trigger(zone, script_name(zone, guid), :on_timer, [{:weary, 1}, nil])
      trigger(zone, script_name(zone, guid), :on_timer, [{:weary, 2}, nil])
      weary = fn -> BezgelorWorld.Spell.Unit.from_creature(Instance.get_creature(zone, guid)).aura_stacks[83_872] end
      assert eventually(fn -> weary.() == 2 end, 1_000), "Growing Weary does not stack: #{inspect(weary.())}"
      refute 83_872 in casts(zone), "Growing Weary cast on its own (it ends his cast)"

      # twelve rings, one every 1.5 s from the start, the last 1.5 s before the end (76991's twelve summon phases, a
      # tester's choice, 2026-12-12); the first at the edge (20 m here), the next nearer the middle
      assert %{"rings" => 12, "first_ring_ms" => 0, "ring_ms" => 1_500, "cast_ms" => 18_000, "total" => 91} = wrathbone_extra()["destruction"]
      assert_action(zone, {:timer, {:ring, 0}, 1})
      assert_action(zone, {:timer, {:ring, 11}, 16_500})
      trigger(zone, script_name(zone, guid), :on_timer, [{:ring, 0}, nil])
      assert eventually(fn -> creatures_of(zone, 68_079, @wrathbone_middle, 21.0) != [] end, 2_000), "no fireballs"
      assert Enum.all?(creatures_of(zone, 68_079, @wrathbone_middle, 21.0), &(abs(distance(&1.entity.position, @wrathbone_middle) - 20.0) < 0.1))
      trigger(zone, script_name(zone, guid), :on_timer, [{:ring, 3}, nil])
      assert eventually(fn -> Enum.any?(creatures_of(zone, 68_079, @wrathbone_middle, 21.0), &(abs(distance(&1.entity.position, @wrathbone_middle) - 15.0) < 0.1)) end, 2_000)

      before = player_health(zone, player)
      health_pct(zone, guid, player, 5)
      Process.sleep(300)
      assert player_health(zone, player) == before, "hurt before the cast completed"
      assert Enum.count(casts(zone), &(&1 == 76_991)) == 1, "cast more than once"

      # (a tester's review of reference videos, 2026-12-11: a screen of small hits at once, then dead. Every fireball
      # detonates, Burn Down (Detonate - AOE) 76994: 1.1% of the player's maximum health; 0.5 s later its 200%, which
      # nothing survives: the player holds a DelayDeath, as a tank's AMP or a medic's probe would give)
      {world_id, instance_id} = zone
      :sys.replace_state(Instance.via_tuple(world_id, instance_id), fn state -> put_in(state.player_info[player][:auras], %{{1, 1} => saved_from_death(player)}) end)
      _ = capture_creature_spells()
      boss_health = Instance.get_creature(zone, guid).entity.health
      trigger(zone, script_name(zone, guid), :on_timer, [:doom, nil])
      # (counted once it has completed: the cast's own ring timers run beside the ones this test fires, and a ring that
      # came between a count before and the completion detonated uncounted. None comes after it; they stay 2.5 s here)
      bombs = length(creatures_of(zone, 68_079, @wrathbone_middle, 21.0))
      hits = Stream.repeatedly(fn -> receive do: ({:creature_spell, 76_994, hit} -> player in hit), after: (1_000 -> nil) end) |> Enum.take_while(&(&1 != nil)) |> Enum.count(& &1)
      assert hits == bombs, "#{hits} detonations hit the player, of #{bombs} fireballs"
      # (a tester, 2026-12-11: the detonations killed him instead)
      assert Instance.get_creature(zone, guid).entity.health == boss_health, "the detonations hurt him"
      assert player_health(zone, player) > 0, "dead before the 200%"
      assert eventually(fn -> player_health(zone, player) <= 0 end, 2_000), "the player lived through it"
    end

    test "a wipe: his rocks, Flamelings and shards go, and the next pull starts from the beginning" do
      # (the rock lands at once and its spot stays: a step waits while a rock is in flight)
      {zone, player, guid} = wrathbone_fight(abilities: ["Magma Rock"], rock: %{"follow_ms" => 100, "land_ms" => 200, "linger_ms" => 60_000})
      assert eventually(fn -> creatures_of(zone, 68_086, {4.0, 0.0, 0.0}, 0.5) != [] end, 3_000), "no rock"
      wrathbone_transition(zone, guid, player, 65, 76_975)
      trigger(zone, script_name(zone, guid), :on_timer, [{:transition_end, :storm}, nil])
      wrathbone_transition(zone, guid, player, 32, 76_982)
      assert eventually(fn -> creatures_of(zone, 67_977, {0.0, 0.0, 0.0}, 40.0) != [] end, 3_000)

      trigger(zone, script_name(zone, guid), :on_evade, [])
      assert eventually(fn -> creatures_of(zone, 67_977, {0.0, 0.0, 0.0}, 40.0) == [] end, 3_000), "the Flamelings stay"
      assert eventually(fn -> creatures_of(zone, 68_086, {4.0, 0.0, 0.0}, 40.0) == [] end, 3_000), "the rock stays"
      assert %{step: nil, done: 0, doom: false, gp: false} = state_of(zone, guid)
      assert script_errors(zone) == []
    end
  end

  # -- interrupt armor -----------------------------------------------------------------------------

  describe "interrupt armor" do
    # Elsewhere armor that an interrupt took comes back on a timer (a point every 5 s unless the creature says
    # otherwise). No boss of this dungeon gets any back while its cast runs (a tester's statement of the live dungeon).
    test "a point taken from a boss's armor during its cast does not come back" do
      fights =
        for {id, spec, spell, armor} <- [
              {@invulnotron, quick(spec(@invulnotron, abilities: [])), 76_164, 3},
              {@seek, spec(@seek, abilities: ["Barrage"], first: 150, every: 60_000), 76_262, 2},
              {@wrathbone, spec(@wrathbone, abilities: ["Ground and Pound"], first: 150, every: 60_000), 76_742, 2}
            ] do
          {zone, _player, guid} = fight(id, spec, {0.0, 0.0, 0.0}, {4.0, 0.0, 0.0}) |> pull()
          assert eventually(fn -> spell in casts(zone) and armor_of(zone, guid) == armor end, 4_000), "#{id}: no cast with armor"
          # (an interrupt that the armor blocked: one point gone, as `Zone.Creatures.interrupt_armor_hit/2` leaves it)
          :ok = Instance.update_creature(zone, guid, &(&1 |> Map.put(:interrupt_armor, armor - 1) |> Map.put(:armor_hit_at, System.monotonic_time(:millisecond))))
          {id, zone, guid, armor}
        end

      Process.sleep(6_500)
      for {id, zone, guid, armor} <- fights, do: assert(Instance.get_creature(zone, guid).interrupt_armor == armor - 1, "#{id}: the armor came back")
    end
  end

  describe "immune to crowd control" do
    # Every boss of the dungeon is immune to crowd control, as Wrathbone is (`cc_immune`): a Warrior's Grapple used as
    # the interrupt interrupted the cast but also pulled the boss to the Warrior, who could drag it round its room.
    # A Grapple (32132) roots and pulls; on these bosses an interrupt that gets past the armor interrupts the cast into
    # the Moment of Opportunity, and neither the Root nor the Pull lands.
    defp boss_cc(zone, guid), do: for(%{cc_state: s} <- Map.values(Map.get(Instance.get_creature(zone, guid), :auras) || %{}), s != nil, do: s)
    # (where it is now, along any move it is making)
    defp boss_at(zone, guid), do: BezgelorWorld.Zone.CreatureCombat.current_position(Instance.get_creature(zone, guid), System.monotonic_time(:millisecond))

    # A Warrior come in 5 m east of the boss and facing it (the Grapple's telegraph, in front of the caster, takes
    # it), and a Grapple on it.
    defp grapple(zone, guid, id) do
      {x, y, z} = at = boss_at(zone, guid)
      from = {x + 5.0, y, z}
      warrior = join(zone, id: id, position: from)
      :ok = Instance.update_entity(zone, warrior, &%{&1 | rotation: {BezgelorCore.Telegraph.angle_to(from, at), 0.0, 0.0}})
      Instance.cast_spell(zone, warrior, %{spell4_id: 32_132, target_id: guid, client_cast_id: 2})
    end

    # A boss pulled, and the cast that an interrupt breaks.
    defp interruptible(:invulnotron) do
      {zone, player, guid} = fight(@invulnotron, quick(spec(@invulnotron, abilities: [])), {0.0, 0.0, 0.0}, {4.0, 0.0, 0.0}) |> pull()
      {zone, player, guid, 76_164}
    end

    defp interruptible(:gromka) do
      {zone, player, guid} = fight(@gromka, quick(spec(@gromka, abilities: [])), @gromka_top, {-24_439.7, -974.09, -28_801.1}) |> pull()
      {zone, player, guid, 76_201}
    end

    defp interruptible(:iruki) do
      {zone, player, guid} = iruki_fight()
      through_annihilate(zone, guid, player)
      {zone, player, guid, 76_300}
    end

    defp interruptible(:seek) do
      {zone, player, guid} = fight(@seek, spec(@seek, abilities: ["Barrage"], first: 150, every: 60_000), @seek_home, seek_at(4.0)) |> pull()
      {zone, player, guid, 76_262}
    end

    for {name, key} <- [{"Invulnotron", :invulnotron}, {"Gromka the Flamewitch", :gromka}, {"Iruki Boldbeard", :iruki}, {"Seek-N-Slaughter", :seek}] do
      test "#{name}: a Grapple past the armor interrupts the cast into the Moment of Opportunity, lands no state and does not move the boss" do
        {zone, _player, guid, spell} = interruptible(unquote(key))
        assert eventually(fn -> spell in casts(zone) end, 6_000), "no cast #{spell}: #{inspect(casts(zone))}"
        assert eventually(fn -> (armor_of(zone, guid) || 0) > 0 end, 3_000), "no armor on the cast"
        at = boss_at(zone, guid)
        # Warriors Grapple it in turn: the armor takes the first, and the one after it is broken gets through.
        moo? = fn -> 9 in boss_cc(zone, guid) end
        Enum.reduce_while(2..9, nil, fn id, _ -> if(grapple(zone, guid, id) && eventually(moo?, 500), do: {:halt, id}, else: {:cont, nil}) end)
        assert moo?.(), "no Moment of Opportunity after eight Grapples: #{inspect(boss_cc(zone, guid))}"
        Process.sleep(700)
        assert distance(boss_at(zone, guid), at) < 0.5, "the Grapple moved the boss from #{inspect(at)} to #{inspect(boss_at(zone, guid))}"
        assert Enum.uniq(boss_cc(zone, guid)) == [9], "states on the boss: #{inspect(boss_cc(zone, guid))}"
        assert script_errors(zone) == []
      end
    end

    # Icebox Mk. 2 and Super-Invulnotron have no cast an interrupt can break (their armor cannot be broken; Super-
    # Invulnotron's Moment of Opportunity comes when a pillar breaks his shield): a Grapple neither moves them nor lands.
    for {name, key} <- [{"Icebox Mk. 2", :icebox}, {"Super-Invulnotron", :super}] do
      test "#{name}: a Grapple lands no state and does not move him" do
        {zone, _player, guid} = if unquote(key) == :icebox, do: icebox_fight(), else: super_fight()
        before = boss_cc(zone, guid)
        at = boss_at(zone, guid)
        grapple(zone, guid, 2)
        Process.sleep(1_000)
        assert distance(boss_at(zone, guid), at) < 0.5, "the Grapple moved him from #{inspect(at)} to #{inspect(boss_at(zone, guid))}"
        assert boss_cc(zone, guid) == before, "states on him: #{inspect(boss_cc(zone, guid))}"
        assert script_errors(zone) == []
      end
    end
  end

  # -- the dungeon's map script -------------------------------------------------------------------

  defp status_of(zone, objective) do
    case public_events(zone)[667] do
      %{objective_states: states} -> Enum.find_value(states, &if(&1.id == objective, do: &1.status))
      _ -> nil
    end
  end

  defp count_of(zone, objective), do: public_events(zone)[667].objectives[objective]
  defp lost?(zone, objective), do: status_of(zone, objective) == :failed

  defp dungeon_zone(difficulty \\ 0, extra \\ []) do
    zone =
      start_zone(
        scripts: [{:map, :all, Spawner, nil}, {:map, :all, Dungeon, nil}] ++ extra,
        instance: %{kind: :dungeon, owner: nil, difficulty: difficulty, defeated: []}
      )

    assert eventually(fn -> public_events(zone)[667] end, 3_000),
           "event 667 did not start: #{inspect(script_errors(zone), limit: 4)} #{inspect(script_list(zone), limit: 6)}"

    zone
  end

  defp boss_down(zone, boss), do: Instance.scripts(zone, {:signal_maps, "boss_down", %{"boss" => boss}})

  describe "the map script" do
    test "starts the event: the initiation waits for the Start Button, the challenges and the timer bonus are active" do
      zone = dungeon_zone()
      assert status_of(zone, 4341) == :active
      refute status_of(zone, 4342) == :active
      for id <- [4436, 4437, 4438, 4439, 4487, 4517, 4518, 4519, 4960, 5156], do: assert(status_of(zone, id) == :active, "objective #{id}")
      # The Holo-Crypts of the two platforms of the first room are there from the start.
      for at <- [{-24_398.37, -974.83, -29_015.54}, {-24_541.98, -974.71, -28_849.04}, {-19_834.91, -945.61, -29_498.26}, {-15_751.26, -905.08, -29_625.81}], do: assert([_] = creatures_of(zone, 36_495, at, 1.0))
    end

    test "goto: a tester starts at a boss, its ready circle open and the bosses before it done; not in a run under way" do
      zone = dungeon_zone()
      did? = fn pattern -> Enum.any?(actions(zone), fn {_, action} -> pattern.(action) end) end
      said = fn -> for {_, {:packet, 77, %{text: text}}} <- actions(zone), do: text end
      seminar = {-19_804.34, -946.94, -29_483.94}
      player = join(zone, position: {-29_439.25, -775.67, -29_386.15})

      # Each start is a little short of its boss's circle (outside the ring's 8.5 m, within 25 m) and faces it.
      for n <- 1..7 do
        {at, yaw} = Dungeon.boss_start(n)
        {_, place} = Enum.at(Dungeon.gathers(), n - 1)
        [x, y, z] = doc()["routes"]["transfers"]["positions"][place]
        d = BezgelorWorld.Script.Context.distance(at, {x, y, z})
        assert d > 9.0 and d <= 25.0, "boss #{n}: #{d} m from its circle"
        assert_in_delta yaw, :math.atan2(-(x - elem(at, 0)), -(z - elem(at, 2))), 0.001
      end

      assert Dungeon.boss_start(0) == nil
      assert Dungeon.boss_start(8) == nil
      assert Dungeon.boss_start("6") == nil

      Instance.scripts(zone, {:signal_maps, "goto", %{gm: 77, boss: "9"}})
      assert eventually(fn -> Enum.any?(said.(), &(&1 =~ "Usage: /c script signal goto <1-7>")) end, 2_000)
      assert status_of(zone, 4341) == :active

      # Boss 6, Super-Invulnotron: the initiation, the five bosses and the teleporter to the Seminar are done; the
      # ready circles of those bosses never open.
      Instance.scripts(zone, {:signal_maps, "goto", %{gm: 77, boss: "6"}})
      assert eventually(fn -> status_of(zone, 4343) == :active end, 2_000), inspect(script_errors(zone), limit: 3)
      for id <- [4341, 4342, 4496, 4495, 4497, 4498, 4501], do: assert(status_of(zone, id) == :succeeded, "objective #{id}")
      for id <- [4490, 4493, 4492, 4491, 4494, 4499, 4345, 4346, 4500], do: refute(status_of(zone, id) in [:active, :succeeded], "objective #{id}")
      for id <- [4436, 4437, 4438, 4960, 5156], do: assert(status_of(zone, id) == :active, "challenge #{id}")
      assert creatures_of(zone, 68_339, {-29_439.25, -775.67, -29_386.15}, 50.0) == [], "the Start Button stays"
      assert eventually(fn -> creatures_of(zone, 70_003, seminar, 3.0) != [] end, 2_000), "no ring"
      assert %{started: true, departed: true, place: "seminar", gather: 5, killed: ["icebox", "seek_n_slaughter", "iruki", "gromka", "invulnotron"]} = script_state(zone, "ProtogamesAcademy")
      # Nothing of the assessments before it stands, no teleporter, no Launcher.
      for id <- @bosses ++ [62_475, 67_539], do: assert(creatures_of(zone, id, seminar, 10_000.0) == [], "creature #{id}")
      # Phineas is where his Seminar scene (phineas2) leaves him, on his platform, and stays for the fights there: his lines
      # in them are said by his unit (a tester, 2026-12-09: with a goto he was nowhere).
      [_ | _] = keys = hd(doc()["routes"]["scenes"]["phineas2"]["units"])["keys"]
      [px, py, pz] = List.last(keys)["position"]
      assert eventually(fn -> creatures_of(zone, 68_342, {px, py, pz}, 1.0) != [] end, 2_000), "Phineas is not at his place in the Seminar"
      assert length(creatures_of(zone, 68_342, seminar, 10_000.0)) == 1
      assert creatures_of(zone, 68_372, seminar, 10_000.0) != [], "no platform under him"
      # Whoever is inside is carried to the start.
      {at, yaw} = Dungeon.boss_start(6)
      assert did?.(&match?({:push, :players, ^at, [loading_screen: true, yaw: ^yaw]}, &1))
      assert Enum.any?(said.(), &(&1 =~ "The ready circle of super_invulnotron (boss 6) is open."))

      # The circle fills: the boss appears half a second later, without a scene of Phineas.
      trigger(zone, "ProtogamesAcademy", :on_public_event_objective, [667, 4343, :succeeded, 1])
      assert eventually(fn -> did?.(&match?({:timer, {:appear, 5}, 500}, &1)) end, 2_000)
      assert eventually(fn -> creatures_of(zone, @super, seminar, 400.0) != [] end, 3_000), "Super-Invulnotron does not appear"
      assert creatures_of(zone, 68_342, {px, py, pz}, 1.0) != [], "Phineas left"

      # A run under way is not moved.
      Instance.scripts(zone, {:signal_maps, "goto", %{gm: 77, boss: "2"}})
      assert eventually(fn -> Enum.any?(said.(), &(&1 =~ "This run has started")) end, 2_000)
      assert %{place: "seminar"} = script_state(zone, "ProtogamesAcademy")
      assert script_errors(zone) == []
      _ = player
    end

    test "/c scene: a tester stages the welcome, winds it, changes it and plays it slowly; the press then plays the changed scene" do
      zone = dungeon_zone()
      did? = fn pattern -> Enum.any?(actions(zone), fn {_, action} -> pattern.(action) end) end
      scene = fn words -> trigger(zone, "ProtogamesAcademy", :on_signal, ["scene", %{args: String.split(words), position: {-29_435.0, -770.0, -29_384.0}}]) end
      saucer = {-29_439.26, -776.49, -29_392.18}
      far = {:spawned, {:scene_unit, 2}}

      # Winding to the middle of the far Cambot's flight: Phineas and the Cambots appear, it is halfway, nothing runs.
      scene.("seek 7450")
      assert eventually(fn -> length(creatures_of(zone, 68_342, saucer, 1.0)) == 1 end, 2_000), inspect(script_errors(zone), limit: 3)
      assert eventually(fn -> did?.(&match?({:pose, ^far, [{0, {x, _, _}, _}]} when x < -29_435.0 and x > -29_435.3, &1)) end, 2_000)
      refute did?.(&match?({:timer, _, _}, &1))
      assert status_of(zone, 4341) == :active, "a preview does not start the dungeon"

      # The add-on's form (`ui` first) is answered with the scene's state in lines it reads: the clock, each unit with its
      # keys and events, the players' events and the effects it offers.
      trigger(zone, "ProtogamesAcademy", :on_signal, ["scene", %{gm: 77, args: ~w(ui state)}])
      said = fn -> for {_, {:packet, 77, %{text: text}}} <- actions(zone), do: text end
      assert eventually(fn -> "[scene:clock] 7450 1.0 0 17960 -1" in said.() end, 2_000), inspect(said.())
      assert "[scene:unit] 0 Phineas_A._Rotostar 0,-29439.26,-776.49,-29392.18,-29439.26,-776.49,-29387.18,0 2000,t,635784" in said.()
      assert Enum.any?(said.(), &String.starts_with?(&1, "[scene:unit] 2 Far_Cambot_(flies_in) 0,-29433.52,-771.17,-29382.08,-29444.75,-775.88,-29390.67,0;7200,"))
      assert Enum.any?(said.(), &String.ends_with?(&1, " 5000,s,58852;12200,s,58852"))
      assert "[scene:players] 14600,v,31382;16510,f,0" in said.()
      assert Enum.any?(said.(), &(String.starts_with?(&1, "[scene:spells] f0=Fade_to_black,") and String.contains?(&1, ";70371=Teleport_out_(generic);63103=")))

      # An event is added to a unit and to the players, moved in time, changed and tried; a preview's timers include them.
      scene.("addev u0 500 79602")
      scene.("addev p 13000 79602")
      scene.("set p.ev2 13500")
      scene.("set p.ev2.spell 79603")
      scene.("try p 87052")
      assert eventually(fn -> did?.(&match?({:visual, :players, 87_052}, &1)) end, 2_000)
      scene.("try u0 79604")
      assert eventually(fn -> did?.(&match?({:cast, {:spawned, {:scene_unit, 0}}, 79_604, :self}, &1)) end, 2_000)
      scene.("play 13000")
      assert eventually(fn -> did?.(&match?({:timer, {:scene, :event, :players, 2}, 500}, &1)) end, 2_000), inspect(script_errors(zone), limit: 3)
      assert did?.(&match?({:timer, {:scene, :event, :players, 0}, 1_600}, &1))
      assert did?.(&match?({:timer, {:scene, :end}, 4_960}, &1))
      trigger(zone, "ProtogamesAcademy", :on_timer, [{:scene, :event, :players, 2}, nil])
      assert eventually(fn -> did?.(&match?({:visual, :players, 79_603}, &1)) end, 2_000)
      scene.("delev p.ev1")
      # (wound forward a little over an event, the scene plays it; wound back or far, it does not)
      scene.("seek 13600")
      refute did?.(&match?({:visual_effect, :players, 31_382}, &1))
      scene.("step 1000")
      assert eventually(fn -> did?.(&match?({:visual_effect, :players, 31_382}, &1)) end, 2_000)
      # (the end of the scene can be moved: nobody is carried off by a preview)
      scene.("set end_ms 21000")
      scene.("seek 7450")

      # A key is put where the tester stands, and the scene is put again with it. Phineas's key moves too.
      scene.("here u2.key2 pos")
      scene.("nudge u0.key0.x 1")
      scene.("seek 9500")
      assert eventually(fn -> did?.(&match?({:pose, ^far, [{0, {-29_435.0, -770.0, -29_384.0}, _}]}, &1)) end, 2_000)
      assert did?.(&match?({:pose, {:spawned, {:scene_unit, 0}}, [{0, {-29_438.26, -776.49, -29_392.18}, _}]}, &1))
      scene.("nudge u0.key0.x -1")
      scene.("set u2.key1.at 6000")

      # Played from 6 s at half speed: the flight (now 1.7 s of the scene) is timed at once and takes 3.4 s; the group stays.
      scene.("rate 0.5")
      scene.("play 6000")
      assert eventually(fn -> did?.(&match?({:timer, {:scene, :glide, 2, 1}, 1}, &1)) end, 2_000)
      assert did?.(&match?({:timer, {:scene, :event, 2, 1}, 6_200}, &1))
      assert did?.(&match?({:timer, {:scene, :end}, 30_000}, &1))
      trigger(zone, "ProtogamesAcademy", :on_timer, [{:scene, :glide, 2, 1}, nil])
      assert eventually(fn -> did?.(&match?({:pose, ^far, [_, _ | _]}, &1)) end, 2_000)
      flight = Enum.find_value(actions(zone), fn {_, a} -> match?({:pose, ^far, [_, _ | _]}, a) && elem(a, 2) end)
      assert {ms, {-29_435.0, -770.0, -29_384.0}, _} = List.last(flight)
      assert_in_delta ms, 3_400, 200
      # (a preview that reaches the end stops there: nobody is carried off)
      trigger(zone, "ProtogamesAcademy", :on_timer, [{:scene, :end}, nil])
      Process.sleep(200)
      refute did?.(&match?({:push, _, _, _}, &1))
      assert script_errors(zone) == []

      # The real press plays the changed scene from the start, once (one Phineas), and it leaves at its new end.
      trigger(zone, "ProtogamesAcademy", :on_activate, [%{name: "Scripted", guid: 1}, %{creature_id: 68_339, guid: 2}, :activate])
      assert eventually(fn -> status_of(zone, 4341) == :succeeded end, 3_000)
      assert eventually(fn -> did?.(&match?({:timer, {:scene, :glide, 2, 1}, 6_000}, &1)) end, 2_000)
      assert did?.(&match?({:timer, {:scene, :end}, 21_000}, &1))
      assert eventually(fn -> length(creatures_of(zone, 68_342, saucer, 1.0)) == 1 end, 2_000)
      scene.("seek 0")
      Process.sleep(200)
      assert did?.(&match?({:timer, {:scene, :end}, 21_000}, &1)), "the real scene is not a tester's to wind"
      assert script_errors(zone) == []
    end

    test "the Start Button: Phineas welcomes the group while the Cambots take their pictures, it is carried to the first room, and the gather volume brings Invulnotron" do
      zone = dungeon_zone()
      at = {-24_330.6, -974.09, -28_917.8}
      press = fn id -> trigger(zone, "ProtogamesAcademy", :on_activate, [%{name: "Scripted", guid: 1}, %{creature_id: id, guid: 2}, :activate]) end
      did? = fn pattern -> Enum.any?(actions(zone), fn {_, action} -> pattern.(action) end) end
      {phineas, near, far} = {{:spawned, {:scene_unit, 0}}, {:spawned, {:scene_unit, 1}}, {:spawned, {:scene_unit, 2}}}
      assert creatures_of(zone, @invulnotron, at, 5.0) == []

      press.(12_345)
      assert status_of(zone, 4341) == :active, "another unit does nothing"

      # The exit console behind the group takes whoever uses it out of the instance.
      press.(67_330)
      assert eventually(fn -> did?.(&match?({:leave_instance, 1}, &1)) end, 2_000)
      assert status_of(zone, 4341) == :active

      # The press: the initiation is done and the button goes; the gather objective waits for the first room. Phineas stands
      # where the data says, on the floor, and the two Cambots hover at theirs.
      press.(68_339)
      assert eventually(fn -> status_of(zone, 4341) == :succeeded end, 3_000)
      Process.sleep(200)
      refute status_of(zone, 4490) == :active, "the gather objective opens in the first room, not in the saucer"
      refute status_of(zone, 4342) == :active
      assert did?.(&match?({:despawn, {:creature_id, 68_339}}, &1)), "the button stays"
      saucer = {-29_439.26, -776.49, -29_392.18}
      assert eventually(fn -> length(creatures_of(zone, 68_342, saucer, 1.0)) == 1 end, 2_000), "no Phineas: #{inspect(script_errors(zone), limit: 3)}"
      assert creatures_of(zone, 68_372, saucer, 20.0) == [], "he is not on his platform here"
      assert [beside] = creatures_of(zone, 69_884, {-29_442.26, -774.8, -29_391.68}, 0.5)
      assert [_aside] = creatures_of(zone, 69_884, {-29_433.52, -771.17, -29_382.08}, 0.5)
      # (the one beside him looks at the arriving group: +Z and +X of it, so its yaw is between pi/2 and pi)
      assert_in_delta abs(elem(beside.entity.rotation, 0)), 2.46, 0.2
      # (each is put at its first pose, looking at its point: Phineas at the group, upright)
      assert did?.(&match?({:pose, ^phineas, [{0, {-29_439.26, -776.49, -29_392.18}, {-29_439.26, -776.49, -29_387.18}}]}, &1))
      assert did?.(&match?({:pose, ^near, [{0, {-29_442.26, -774.8, -29_391.68}, {-29_437.75, -774.47, -29_386.15}}]}, &1))
      assert did?.(&match?({:pose, ^far, [{0, {-29_433.52, -771.17, -29_382.08}, {-29_444.75, -775.88, -29_390.67}}]}, &1))
      # (the timers of the scene: his welcome, the Cambots' flashes and motions (the near one turns to Phineas at 10 s, the
      # far one flies in at 7.2 s), the players' dissolve, the end)
      for {name, ms} <- [{{:event, 0, 0}, 2_000}, {{:event, 2, 0}, 1_700}, {{:event, 1, 0}, 5_000}, {{:glide, 2, 1}, 7_200}, {{:event, 2, 1}, 9_100}, {{:glide, 1, 1}, 10_100}, {{:event, 1, 1}, 12_200}, {{:event, :players, 0}, 14_600}] do
        name = Tuple.insert_at(name, 0, :scene)
        assert did?.(&match?({:timer, ^name, ^ms}, &1)), inspect(name)
      end

      assert did?.(&match?({:timer, {:scene, :end}, 17_960}, &1))
      refute did?.(&match?({:push, _, _, _}, &1))

      # His welcome is the client's own line (text, voice-over and visual: ServerStoryTextUnit).
      trigger(zone, "ProtogamesAcademy", :on_timer, [{:scene, :event, 0, 0}, nil])
      assert eventually(fn -> did?.(&match?({:say, ^phineas, {:line, 635_784}}, &1)) end, 2_000)
      # (and the words as an NPC say, for the bubble and the chat log, without the visual token)
      assert did?.(fn
               {:say, ^phineas, text} when is_binary(text) -> String.starts_with?(text, "Welcome to Protogames Academy!") and not String.contains?(text, "$(")
               _ -> false
             end)

      # The Cambots' part: each flashes; the far one flies up to the group and turns to it in one motion (a path with the
      # rotation that looks at the point on the way), the near one turns to Phineas where it hovers.
      for name <- [{:scene, :event, 2, 0}, {:scene, :event, 1, 0}, {:scene, :glide, 2, 1}, {:scene, :glide, 1, 1}], do: trigger(zone, "ProtogamesAcademy", :on_timer, [name, nil])
      assert eventually(fn -> did?.(&match?({:pose, ^near, [_, _ | _]}, &1)) end, 2_000)
      assert did?.(&match?({:cast, ^far, 58_852, :self}, &1))
      assert did?.(&match?({:cast, ^near, 58_852, :self}, &1))

      # (its slow turn from the start is another motion: the flight is the 0.5 s from 7.2 s)
      flight = Enum.find_value(actions(zone), fn {_, a} -> match?({:pose, ^far, [_, _ | _]}, a) && match?({500, _, _}, List.last(elem(a, 2))) && elem(a, 2) end)
      assert {0, {-29_433.52, -771.17, -29_382.08}, {-29_439.25, -775.88, -29_390.67}} = hd(flight)
      assert {500, {-29_436.77, -773.7, -29_384.82}, {-29_439.25, -774.47, -29_386.15}} = List.last(flight)
      assert length(flight) == 6
      assert script_errors(zone) == []

      # His line lingers, then the players dissolve into data.
      trigger(zone, "ProtogamesAcademy", :on_timer, [{:scene, :event, :players, 0}, nil])
      assert eventually(fn -> did?.(&match?({:visual_effect, :players, 31_382}, &1)) end, 2_000)

      # The end: they are gone, the group is carried to the first room with the loading screen and the gather objective
      # opens. Nobody stands there yet.
      # Somebody who comes in while the group is still in the saucer stays there.
      trigger(zone, "ProtogamesAcademy", :on_add_to_map, [%{type: :player, guid: 7, creature_id: nil}])
      Process.sleep(100)
      refute did?.(&match?({:timer, {:catch_up, 7}, _}, &1))
      trigger(zone, "ProtogamesAcademy", :on_timer, [{:scene, :end}, nil])
      assert eventually(fn -> creatures_of(zone, 68_342, saucer, 1.0) == [] and creatures_of(zone, 69_884, saucer, 20.0) == [] end, 2_000)
      assert did?.(&match?({:push, :players, {-24_411.86, -974.06, -28_988.45}, [loading_screen: true, yaw: yaw]} when abs(yaw - -2.3408) < 0.01, &1))
      # Somebody who comes in (or back in) after that is carried to the group's room once their client is in the world.
      trigger(zone, "ProtogamesAcademy", :on_add_to_map, [%{type: :player, guid: 7, creature_id: nil}])
      assert eventually(fn -> did?.(&match?({:timer, {:catch_up, 7}, 2_000}, &1)) end, 2_000)
      assert eventually(fn -> status_of(zone, 4490) == :active end, 2_000)
      assert creatures_of(zone, @invulnotron, at, 5.0) == [], "he has not appeared yet"
      # The ready circle: the ring (Creature2 70003) stands where the gather volume is, lifted so that all of it is above the floor.
      circle = {-24_400.12, -974.67, -28_977.07}
      assert eventually(fn -> creatures_of(zone, 70_003, circle, 3.0) != [] end, 2_000), "no ring: #{inspect(script_errors(zone), limit: 3)}"

      # Not everybody is in it yet, and another gather objective is not this one: nothing.
      trigger(zone, "ProtogamesAcademy", :on_public_event_objective, [667, 4490, :active, 0])
      trigger(zone, "ProtogamesAcademy", :on_public_event_objective, [667, 4493, :succeeded, 1])
      Process.sleep(700)
      assert creatures_of(zone, @invulnotron, at, 5.0) == []
      assert [_] = creatures_of(zone, 70_003, circle, 3.0)
      # (a tester's other ring takes its place, and the dungeon's comes back)
      Instance.scripts(zone, {:signal_maps, "ring", %{boss: "69452"}})
      assert eventually(fn -> creatures_of(zone, 69_452, circle, 1.0) != [] and creatures_of(zone, 70_003, circle, 3.0) == [] end, 2_000)
      # (and a unit drawn with another display: the unit's scale, the display's model)
      Instance.scripts(zone, {:signal_maps, "ring", %{boss: "18939:24016"}})
      assert eventually(fn -> did?.(&match?({:spawn, 18_939, ^circle, [tag: :ready_circle, entity_type: 10, faction: 219, display_info: 24_016]}, &1)) end, 2_000)
      # (the dungeon's ring three times, 1.4 m apart)
      Instance.scripts(zone, {:signal_maps, "ring", %{boss: "70003:0:0:3:1.4"}})
      assert eventually(fn -> length(creatures_of(zone, 70_003, circle, 4.0)) == 3 end, 2_000)
      # (and one that stands 8 m into the floor)
      Instance.scripts(zone, {:signal_maps, "ring", %{boss: "56251:0:8"}})
      assert eventually(fn -> did?.(&match?({:spawn, 56_251, {-24_400.12, y, -28_977.07}, [tag: :ready_circle, entity_type: 10, faction: 219]} when abs(y + 982.67) < 0.01, &1)) end, 2_000)
      Instance.scripts(zone, {:signal_maps, "ring", %{}})
      assert eventually(fn -> creatures_of(zone, 69_452, circle, 1.0) == [] and creatures_of(zone, 70_003, circle, 3.0) != [] end, 2_000)
      # Everybody in the gather volume (objective 4490): the ring goes, Phineas appears in front of the circle and does
      # his intro (the scene `phineas1`, shortened here as a tester would), and Invulnotron appears at his anchor half a
      # second after it.
      tune = fn words -> trigger(zone, "ProtogamesAcademy", :on_signal, ["scene", %{args: String.split(words)}]) end
      tune.("use phineas1")
      tune.("shift 0 60000 -21000")
      tune.("set end_ms 1500")
      tune.("stop")
      Process.sleep(300)
      trigger(zone, "ProtogamesAcademy", :on_public_event_objective, [667, 4490, :succeeded, 1])
      assert eventually(fn -> creatures_of(zone, 68_342, circle, 25.0) != [] end, 2_000), "no Phineas at the first circle: #{inspect(script_errors(zone), limit: 3)}"
      refute did?.(&match?({:timer, {:appear, 0}, _}, &1)), "the boss does not wait for Phineas"
      assert eventually(fn -> did?.(&match?({:timer, {:appear, 0}, 500}, &1)) end, 4_000)
      assert [_] = creatures_of(zone, 68_342, {-24_387.63, -962.07, -28_934.25}, 60.0), "Phineas stays to watch"
      assert [_] = creatures_of(zone, 68_372, {-24_387.63, -962.07, -28_934.25}, 60.0), "he is on his platform"
      assert eventually(fn -> creatures_of(zone, 70_003, circle, 3.0) == [] end, 2_000), "the ring stays"
      assert eventually(fn -> creatures_of(zone, @invulnotron, at, 5.0) != [] end, 3_000), "Invulnotron appears at his anchor"
      assert did?.(&match?({:spawn, @invulnotron, _, %{birth: true}}, &1)), "he appears with his birth sequence"
      # (once: the objective reported again brings no second one)
      trigger(zone, "ProtogamesAcademy", :on_public_event_objective, [667, 4490, :succeeded, 1])
      Process.sleep(900)
      assert [_] = creatures_of(zone, @invulnotron, at, 5.0)

      # (a second press starts nothing new, and a late timer or command of the scene does nothing)
      press.(68_339)
      trigger(zone, "ProtogamesAcademy", :on_timer, [{:scene, :event, 1, 0}, nil])
      trigger(zone, "ProtogamesAcademy", :on_signal, ["scene", %{args: ~w(seek 0)}])
      Process.sleep(300)
      assert creatures_of(zone, 68_342, saucer, 1.0) == []
      assert script_errors(zone) == []

      # Invulnotron falls: Phineas flies across the room (the scene `crossing`) as the same unit, on the same platform:
      # the scene takes over the two that stand there, so he does not go and come back.
      [%{entity: %{guid: phineas}}] = creatures_of(zone, 68_342, circle, 200.0)
      boss_down(zone, "invulnotron")
      assert eventually(fn -> did?.(&match?({:pose, {:spawned, {:scene_unit, 0}}, [_, _ | _], :still}, &1)) end, 3_000), "he does not fly across"
      assert [%{entity: %{guid: ^phineas}}] = creatures_of(zone, 68_342, circle, 300.0), "he was made anew for the crossing"
      refute did?.(&match?({:spawn, 68_342, _, [tag: {:scene_unit, 0}, yaw: _, birth: false]}, &1))
      assert script_errors(zone) == []
    end

    test "normal: the seven veteran-only challenges are failed at the start; veteran: the three whose mechanics are not built" do
      zone = dungeon_zone(0)
      for id <- 4930..4936, do: assert(eventually(fn -> lost?(zone, id) end, 3_000), "#{id} on normal")

      zone = dungeon_zone(1)
      for id <- 4930..4932, do: assert(eventually(fn -> lost?(zone, id) end, 3_000), "#{id} on veteran")
      for id <- 4933..4936, do: refute(lost?(zone, id), "#{id} stays on veteran")
    end

    test "a boss down completes its objective; the Launcher appears in the middle of the room at once, stays put, and throws who steps in" do
      zone = dungeon_zone(0, [{:creature, [Launcher.creature_id()], Launcher, nil}])
      middle = {-24_360.83, -973.99, -28_943.64}
      aside = {-24_330.83, -973.99, -28_943.64}
      gather = {-24_512.6, -974.72, -28_866.48}
      player = join(zone, position: aside)
      other = join(zone, id: 7_703, position: aside)
      boss_down(zone, "invulnotron")
      # Phineas flies across as the boss falls (the scene `crossing`): he leaves from where his intro left him, without
      # appearing anew, on his platform, and is carried (no run of his own).
      assert eventually(fn -> Enum.any?(actions(zone), &match?({_, {:spawn, 68_342, {-24_349.27, -959.56, -28_970.57}, [tag: {:scene_unit, 0}, yaw: _, birth: false]}}, &1)) end, 2_000), "Phineas does not cross"
      assert Enum.any?(actions(zone), &match?({_, {:spawn, 68_372, {-24_349.27, -959.56, -28_970.57}, [tag: {:scene_unit, 1}, yaw: _, birth: false]}}, &1))
      assert eventually(fn -> Enum.any?(actions(zone), &match?({_, {:pose, {:spawned, {:scene_unit, 0}}, [_, _ | _], :still}}, &1)) end, 3_000), "he does not fly"
      assert eventually(fn -> status_of(zone, 4342) == :succeeded end, 3_000)
      refute status_of(zone, 4496) == :active, "her objective waits for the ready circle"

      # The Launcher (Creature2 67539) is there the moment the boss falls, with its circle (76175) on itself.
      assert eventually(fn -> creatures_of(zone, Launcher.creature_id(), middle, 1.0) != [] end, 2_000), "no Launcher: #{inspect(script_errors(zone), limit: 3)}"
      refute Enum.any?(actions(zone), &match?({_, {:timer, {:next, 1}, _}}, &1)), "no loot timer before a Launcher"
      assert eventually(fn -> Enum.any?(actions(zone), &match?({_, {:cast, :self, 76_175, :self}}, &1)) end, 2_000), "no telegraph"

      # It follows nobody: players outside its 10 m circle stay where they are.
      Process.sleep(1_500)
      assert [launcher] = creatures_of(zone, Launcher.creature_id(), middle, 1.0)
      assert launcher.entity.position == middle
      assert {:ok, %{position: ^aside}} = Instance.get_entity(zone, player)
      refute Enum.any?(actions(zone), &match?({_, {:push, _, _, _}}, &1))

      # A player steps in: the Launch (77524) and the flight to Gromka's gather volume, 2.3 turns on the way.
      Instance.player_moved(zone, player, {-24_365.0, -973.99, -28_943.64}, {0.0, 0.0, 0.0})
      assert eventually(fn -> Enum.any?(actions(zone), &match?({_, {:cast, :self, 77_524, ^player}}, &1)) end, 3_000), "no Launch"
      assert eventually(fn -> match?({:ok, %{position: ^gather}}, Instance.get_entity(zone, player)) end, 3_000), "the player was not thrown"

      assert_receive {:connection_message,
                      {:server_carried, ^gather, [flight: %{ms: 3_000, height: 40.0, spins: 2.3, hitch: %{after_m: 37.5, right_m: 2.0}, fall_damage: false}]}},
                     1_000

      # In the air no ability can be used (the Launch restricts them for its 3 s): the cast is refused (CasterMovement).
      Instance.cast_spell(zone, player, %{spell4_id: 1, client_cast_id: 9})
      assert_receive {:sent, :server_spell_cast_result, <<9::little-32, _::binary>>, _}, 1_000

      # It stays until everybody is over: the other player has not jumped, so no boss yet.
      Process.sleep(1_500)
      assert [_] = creatures_of(zone, Launcher.creature_id(), middle, 1.0)
      refute Enum.any?(actions(zone), &match?({_, {:signal, :map, "group_over", _}}, &1))
      refute Enum.any?(actions(zone), &match?({_, {:timer, {:appear, 1}, _}}, &1))

      Instance.player_moved(zone, other, {-24_362.0, -973.99, -28_946.0}, {0.0, 0.0, 0.0})
      assert eventually(fn -> match?({:ok, %{position: ^gather}}, Instance.get_entity(zone, other)) end, 3_000)
      assert eventually(fn -> creatures_of(zone, Launcher.creature_id(), middle, 1.0) == [] end, 3_000), "the Launcher stays after the last throw"

      # Her ready circle opens at the last landing (3 s of flight): the gather objective 4493 and the ring at its volume.
      assert eventually(fn -> Enum.any?(actions(zone), &match?({_, {:timer, {:gather, 1}, 3_000}}, &1)) end, 3_000)
      refute Enum.any?(actions(zone), &match?({_, {:timer, {:appear, 1}, _}}, &1))
      assert creatures_of(zone, @gromka, {-24_424.6, -974.09, -28_788.1}, 5.0) == [], "she has not appeared yet"
      trigger(zone, "ProtogamesAcademy", :on_timer, [{:gather, 1}, nil])
      assert eventually(fn -> Enum.any?(actions(zone), &match?({_, {:spawn, 70_003, {-24_504.89, y, -28_857.48}, _}} when abs(y + 971.95) < 0.01, &1)) end, 2_000), "no ring"
      assert eventually(fn -> status_of(zone, 4493) in [:active, :succeeded] end, 2_000)
      # Everybody is in it (both landed inside): she appears, and her objective is open.
      trigger(zone, "ProtogamesAcademy", :on_public_event_objective, [667, 4493, :succeeded, 2])
      assert eventually(fn -> Enum.any?(actions(zone), &match?({_, {:timer, {:appear, 1}, 500}}, &1)) end, 3_000)
      assert eventually(fn -> creatures_of(zone, @gromka, {-24_424.6, -974.09, -28_788.1}, 5.0) != [] end, 3_000), "Gromka appears at her anchor"
      assert creatures_of(zone, 70_003, {-24_504.89, -974.75, -28_857.48}, 3.0) == [], "the ring goes"
      assert [boss] = creatures_of(zone, @gromka, {-24_424.6, -974.09, -28_788.1}, 5.0)
      assert boss.entity.level == 10

      # Her assessment opens as she appears (and Phineas's line with it, played as 4496 opens); she does not attack
      # until the line is over (`opening_ms`), nobody being near her.
      assert eventually(fn -> status_of(zone, 4496) == :active end, 2_000), "her objective did not open"
      assert Enum.any?(actions(zone), &match?({_, {:signal, {:creature_id, @gromka}, :opening, nil}}, &1))
      refute Enum.any?(actions(zone), &match?({_, {:spawn, @gromka, _, %{aggro: true}}}, &1)), "she was pulled at once"
      refute boss.ai.target_guid, "she attacks before the line ends"

      assert script_errors(zone) == []
    end

    test "Gromka down: the Launcher in the middle of her room throws back to the first platform (`land`); a body on its side keeps it there" do
      zone = dungeon_zone(0, [{:creature, [Launcher.creature_id()], Launcher, nil}])
      [mx, my, mz] = doc()["routes"]["gromka_room"]["center"]
      middle = {mx / 1, my / 1, mz / 1}
      start = {-24_412.31, -974.34, -28_987.58}
      player = join(zone, position: {mx + 3.0, my / 1, mz / 1})
      _dead = join(zone, id: 7_704, position: {mx + 4.0, my / 1, mz / 1}, health: 0)
      boss_down(zone, "gromka")
      # Phineas flies back to the first platform, to its other side (the scene `crossing_back`).
      assert eventually(fn -> Enum.any?(actions(zone), &match?({_, {:spawn, 68_342, {-24_435.11, -960.06, -28_839.76}, [tag: {:scene_unit, 0}, yaw: _, birth: false]}}, &1)) end, 2_000), "Phineas does not fly back"

      assert eventually(fn -> creatures_of(zone, Launcher.creature_id(), middle, 1.0) != [] end, 2_000)

      # Whoever stands in the circle when it appears (by the boss and the loot) is not thrown: out, and in again.
      Process.sleep(1_200)
      refute Enum.any?(actions(zone), &match?({_, {:push, _, _, _}}, &1))
      Instance.player_moved(zone, player, {mx + 20.0, my / 1, mz / 1}, {0.0, 0.0, 0.0})
      Process.sleep(700)
      Instance.player_moved(zone, player, {mx + 3.0, my / 1, mz / 1}, {0.0, 0.0, 0.0})
      assert eventually(fn -> match?({:ok, %{position: ^start}}, Instance.get_entity(zone, player)) end, 3_000), "not thrown to the start"
      Process.sleep(1_200)
      assert [_] = creatures_of(zone, Launcher.creature_id(), middle, 1.0), "it waits for the one who is down"
      refute Enum.any?(actions(zone), &match?({_, {:timer, {:gather, 2}, _}}, &1))
      assert script_errors(zone) == []
    end

    test "bosses 5 and 6 get their ready circle in the Seminar arena, without a transfer; a far transfer without a teleporter carries the group with a loading screen" do
      zone = dungeon_zone()
      player = join(zone, position: {0.0, 0.0, 0.0})
      boss_down(zone, "iruki")
      # (the teleporter, not the loot timer: the carries below are what the script does when the data has no teleporter)
      assert eventually(fn -> creatures_of(zone, 62_475, {-24_400.12, -974.67, -28_977.07}, 1.0) != [] end, 3_000)
      refute Enum.any?(actions(zone), &match?({_, {:timer, {:next, 3}, _}}, &1))
      # Icebox Mk. 2: no carry; the ring at the Seminar's gather volume, and he appears when everybody stands in it.
      seminar = {-19_804.34, -946.94, -29_483.94}
      trigger(zone, "ProtogamesAcademy", :on_timer, [{:next, 4}, nil])
      assert eventually(fn -> creatures_of(zone, 70_003, seminar, 3.0) != [] end, 3_000), "no ring: #{inspect(script_errors(zone), limit: 3)}"
      assert eventually(fn -> status_of(zone, 4494) == :active end, 2_000)
      # Beside the ring (12 m from its middle, inside the 15 m of the location) is not in it.
      Instance.player_moved(zone, player, {-19_804.34 + 12.0, -945.54, -29_483.94}, {0.0, 0.0, 0.0})
      Process.sleep(2_500)
      assert status_of(zone, 4494) == :active, "counted from outside the ring"
      assert creatures_of(zone, @icebox, {-19_777.14, -946.84, -29_457.42}, 10.0) == [], "he waits for the group"
      refute Enum.any?(actions(zone), &match?({_, {:push, :players, _, _}}, &1))
      # The ring cannot be selected on the client: `/c place near` lists it, and `pick` makes it the unit `/c place` moves.
      place = &BezgelorWorld.Script.Commands.place(&1, zone, player)
      assert place.(["near", "20"]) =~ "(70003)"
      assert [ring] = creatures_of(zone, 70_003, seminar, 3.0)
      assert place.(["nudge", "y", "1"]) == "Target a creature first."
      assert place.(["pick", "#{ring.entity.guid}"]) =~ "Creature 70003 (unit #{ring.entity.guid})"
      assert place.(["nudge", "y", "1"]) =~ "-943.14"
      assert place.(["pick"]) == "Placing your target again."
      place.(["forget"])
      # In it: the event counts the player and he appears.
      Instance.player_moved(zone, player, {-19_804.34 + 7.0, -945.54, -29_483.94}, {0.0, 0.0, 0.0})
      assert eventually(fn -> status_of(zone, 4494) == :succeeded end, 3_000), "not counted inside the ring"
      assert eventually(fn -> creatures_of(zone, @icebox, {-19_777.14, -946.84, -29_457.42}, 10.0) != [] end, 3_000)
      assert creatures_of(zone, 70_003, seminar, 3.0) == []

      for {index, {x, _y, z}} <- [{3, {-19_820.11, 0, -29_495.1}}, {6, {-15_647.39, 0, -29_715.36}}] do
        trigger(zone, "ProtogamesAcademy", :on_timer, [{:next, index}, nil])

        assert eventually(
                 fn -> Enum.any?(actions(zone), &match?({_, {:push, :players, {px, _, pz}, [loading_screen: true, yaw: yaw]}} when is_float(yaw) and abs(px - x) < 0.2 and abs(pz - z) < 0.2, &1)) end,
                 3_000
               ),
               "no carry before boss #{index}"

        # (the ready circle opens 6 s after the carry)
        assert eventually(fn -> Enum.any?(actions(zone), &match?({_, {:timer, {:gather, ^index}, 6_000}}, &1)) end, 2_000)
      end

      assert creatures_of(zone, Launcher.creature_id(), {-19_804.34, -945.54, -29_483.94}, 50.0) == [], "the Launcher is the first room's"
    end

    test "Iruki down: a teleporter stands where his ready circle was; who walks in is carried to the Seminar, and it stays until everybody has gone" do
      zone = dungeon_zone()
      teleporter = doc()["routes"]["transfers"]["teleporter"]
      assert teleporter["creature_id"] == 62_475
      assert teleporter["radius_m"] == 3.0
      # (its Creature2 row: CreationTypeEnum 20, a SimpleCollidable on the client, which gives it a body to stand on)
      assert teleporter["entity_type"] == 32 and teleporter["faction"] == 219
      # (derived: each stands at the WorldLocation2 of its turnstile objective, the gather volume the group leaves)
      assert teleporter["from"]["seminar"] == doc()["routes"]["transfers"]["positions"]["iruki"]
      # (the Seminar's ready circle stands 1.4 m lower, on the floor; its teleporter at the anchor, as placed on the client)
      assert teleporter["from"]["review"] == [-19_804.34, -945.54, -29_483.94]
      assert doc()["routes"]["transfers"]["positions"]["seminar"] == [-19_804.34, -946.94, -29_483.94]
      assert teleporter["yaw_degrees"] == %{"seminar" => 230.0, "review" => 230.0}
      assert teleporter["provenance"] == "guess" and is_binary(teleporter["basis"])

      pad = {-24_400.12, -974.67, -28_977.07}
      on_pad = {-24_400.12 + 1.0, -974.67, -28_977.07}
      aside = {-24_400.12 + 20.0, -974.67, -28_977.07}
      # (the ready circle stands at the Seminar's gather point, lowered to the floor; the group arrives at WL48292)
      seminar = {-19_804.34, -946.94, -29_483.94}
      arrive = {-19_820.11, -945.4, -29_495.1}
      assert doc()["routes"]["transfers"]["arrive"]["seminar"] == [-19_820.11, -945.4, -29_495.1]
      # One stands where it appears, one beside it, one lies dead beside it.
      player = join(zone, position: on_pad)
      other = join(zone, id: 7_705, position: aside)
      dead = join(zone, id: 7_706, position: aside, health: 0)
      refute status_of(zone, 4501) == :active
      boss_down(zone, "iruki")

      assert eventually(fn -> status_of(zone, 4495) == :succeeded end, 3_000)
      assert eventually(fn -> creatures_of(zone, 62_475, pad, 1.0) != [] end, 2_000), "no teleporter: #{inspect(script_errors(zone), limit: 3)}"
      assert [_] = creatures_of(zone, 62_475, pad, 1.0)
      assert Enum.any?(actions(zone), &match?({_, {:spawn, 62_475, ^pad, [tag: :teleporter, level: 1, yaw: yaw, entity_type: 32, faction: 219]}} when abs(yaw - 4.0143) < 0.001, &1)), "not created as a SimpleCollidable"
      assert eventually(fn -> status_of(zone, 4501) == :active end, 2_000), "the turnstile objective"
      refute Enum.any?(actions(zone), &match?({_, {:timer, {:next, 3}, _}}, &1)), "no timed carry with a teleporter"
      refute status_of(zone, 4491) == :active, "the Seminar's ready circle waits for the group"

      # Whoever stands on it when it appears is not taken, and nobody else is moved.
      Process.sleep(1_200)
      refute Enum.any?(actions(zone), &match?({_, {:push, _, _, _}}, &1))

      # The one beside it walks in: carried with the loading screen, alone.
      Instance.player_moved(zone, other, on_pad, {0.0, 0.0, 0.0})
      # (the dissolve, VisualEffect 47506: the scene's 31382 without its 1.5 s start delay, the fade to black 0.41 s after it and the carry 1.45 s after that, as in the scene)
      assert eventually(fn -> Enum.any?(actions(zone), &match?({_, {:visual_effect, ^other, 47_506}}, &1)) end, 2_000), "no dissolve"
      refute Enum.any?(actions(zone), &match?({_, {:fade, ^other}}, &1)), "the fade hides the dissolve"
      assert Enum.any?(actions(zone), &match?({_, {:timer, {:leave_fade, ^other}, 410}}, &1)), "the fade follows the dissolve as in the welcome scene"
      assert Enum.any?(actions(zone), &match?({_, {:timer, {:leave_go, ^other}, 1_860}}, &1))
      assert eventually(fn -> Enum.any?(actions(zone), &match?({_, {:fade, ^other}}, &1)) end, 1_500), "no fade"
      assert {:ok, %{position: ^on_pad}} = Instance.get_entity(zone, other)
      assert eventually(fn -> match?({:ok, %{position: ^arrive}}, Instance.get_entity(zone, other)) end, 4_000), "not carried to the Seminar"
      # (they arrive facing the first ready circle of the room, where Phineas waits: -19804.34, -29483.94 from there)
      assert Enum.any?(actions(zone), &match?({_, {:push, ^other, ^arrive, [loading_screen: true, yaw: yaw]}} when abs(yaw - -2.1865) < 0.01, &1))
      assert Enum.any?(actions(zone), &match?({_, {:fade_end, ^other}}, &1))
      assert Enum.count(actions(zone), &match?({_, {:visual_effect, ^other, _}}, &1)) == 1, "dissolved more than once"
      assert Enum.count(actions(zone), &match?({_, {:push, ^other, _, _}}, &1)) == 1
      refute Enum.any?(actions(zone), &match?({_, {:push, :players, _, _}}, &1))
      assert {:ok, %{position: ^on_pad}} = Instance.get_entity(zone, player)
      # Phineas is in the Seminar when the first of the group arrives: in front of its first circle (the scene `phineas2`, held at its start).
      assert eventually(fn -> length(creatures_of(zone, 68_342, {-19_785.54, -936.44, -29_474.25}, 1.0)) == 1 end, 2_000), "no Phineas in the Seminar: #{inspect(script_errors(zone), limit: 3)}"
      refute Enum.any?(actions(zone), &match?({_, {:timer, {:scene, :end}, _}}, &1)), "his scene runs before the circle fills"

      # It stays for those who are left; the objective stays open and no ready circle opens yet.
      Process.sleep(1_200)
      assert [_] = creatures_of(zone, 62_475, pad, 1.0)
      assert status_of(zone, 4501) == :active
      refute Enum.any?(actions(zone), &match?({_, {:timer, {:gather, 3}, _}}, &1))

      # Somebody who comes in now is carried to where the furthest player is: the Seminar.
      late = join(zone, id: 7_707, position: {-29_439.25, -775.67, -29_386.15})
      trigger(zone, "ProtogamesAcademy", :on_timer, [{:catch_up, late}, nil])
      assert eventually(fn -> match?({:ok, %{position: ^arrive}}, Instance.get_entity(zone, late)) end, 3_000), "the late arrival is not brought to the Seminar"

      # The one who stood on it steps out and in again: carried. The body beside it keeps the teleporter there.
      Instance.player_moved(zone, player, aside, {0.0, 0.0, 0.0})
      Process.sleep(700)
      Instance.player_moved(zone, player, on_pad, {0.0, 0.0, 0.0})
      assert eventually(fn -> match?({:ok, %{position: ^arrive}}, Instance.get_entity(zone, player)) end, 6_000)
      Process.sleep(1_200)
      assert [_] = creatures_of(zone, 62_475, pad, 1.0), "it waits for the one who is down"
      assert {:ok, %{position: ^aside}} = Instance.get_entity(zone, dead)
      refute Enum.any?(actions(zone), &match?({_, {:timer, {:gather, 3}, _}}, &1))

      # The last one is up again and walks in: the teleporter goes, the objective is done, the ready circle opens 6 s later.
      :ok = Instance.update_entity(zone, dead, &%{&1 | health: 100, max_health: 100})
      Instance.player_moved(zone, dead, on_pad, {0.0, 0.0, 0.0})
      assert eventually(fn -> match?({:ok, %{position: ^arrive}}, Instance.get_entity(zone, dead)) end, 6_000)
      assert eventually(fn -> creatures_of(zone, 62_475, pad, 1.0) == [] end, 3_000), "the teleporter stays after the last one"
      assert eventually(fn -> status_of(zone, 4501) == :succeeded end, 2_000)
      assert eventually(fn -> Enum.any?(actions(zone), &match?({_, {:timer, {:gather, 3}, 6_000}}, &1)) end, 2_000)
      assert Enum.count(actions(zone), &match?({_, {:timer, {:gather, 3}, _}}, &1)) == 1
      trigger(zone, "ProtogamesAcademy", :on_timer, [{:gather, 3}, nil])
      assert eventually(fn -> status_of(zone, 4491) == :active end, 2_000)
      assert eventually(fn -> creatures_of(zone, 70_003, seminar, 3.0) != [] end, 2_000)
      assert script_errors(zone) == []
    end

    test "Super-Invulnotron down: the teleporter of the Seminar leads to the Review Zone; using it carries too" do
      zone = dungeon_zone()
      pad = {-19_804.34, -945.54, -29_483.94}
      # (the Review Zone's own arrival anchor, WL48294, behind its gather volume; the ready circle stays at the volume)
      review = {-15_647.39, -885.17, -29_715.36}
      assert doc()["routes"]["transfers"]["arrive"]["review"] == [-15_647.39, -885.17, -29_715.36]
      assert doc()["routes"]["transfers"]["positions"]["review"] == [-15_760.69, -904.84, -29_638.53]
      player = join(zone, position: {-19_804.34 + 20.0, -945.54, -29_483.94})
      boss_down(zone, "super_invulnotron")

      assert eventually(fn -> creatures_of(zone, 62_475, pad, 1.0) != [] end, 3_000), "no teleporter: #{inspect(script_errors(zone), limit: 3)}"
      assert eventually(fn -> status_of(zone, 4500) == :active end, 2_000)
      refute Enum.any?(actions(zone), &match?({_, {:timer, {:next, 6}, _}}, &1))
      refute status_of(zone, 4345) == :active

      # Used from beside it (the client's interaction), not walked into.
      [unit] = creatures_of(zone, 62_475, pad, 1.0)
      {:ok, entity} = Instance.get_entity(zone, player)
      trigger(zone, "ProtogamesAcademy", :on_activate, [%{guid: player, name: entity.name}, %{creature_id: 62_475, guid: unit.entity.guid}, :interact])
      assert eventually(fn -> match?({:ok, %{position: ^review}}, Instance.get_entity(zone, player)) end, 6_000), "not carried to the Review Zone"
      assert eventually(fn -> creatures_of(zone, 62_475, pad, 1.0) == [] end, 3_000)
      assert eventually(fn -> status_of(zone, 4500) == :succeeded end, 2_000)
      assert eventually(fn -> Enum.any?(actions(zone), &match?({_, {:timer, {:gather, 6}, 6_000}}, &1)) end, 2_000)
      # Another unit that is used carries nobody.
      refute Enum.any?(actions(zone), &match?({_, {:push, :players, _, _}}, &1))
      assert script_errors(zone) == []
    end

    test "a boss that falls while a teleporter still leads to him (a GM's kill) closes it: no second ready circle for him" do
      zone = dungeon_zone()
      pad = {-24_400.12, -974.67, -28_977.07}
      _player = join(zone, position: {-24_400.12 + 20.0, -974.67, -28_977.07})
      boss_down(zone, "iruki")
      assert eventually(fn -> creatures_of(zone, 62_475, pad, 1.0) != [] end, 3_000)
      boss_down(zone, "seek_n_slaughter")
      assert eventually(fn -> creatures_of(zone, 62_475, pad, 1.0) == [] end, 3_000), "the teleporter stays"
      assert eventually(fn -> status_of(zone, 4501) == :succeeded end, 2_000)
      Process.sleep(1_200)
      refute Enum.any?(actions(zone), &match?({_, {:timer, {:gather, 3}, _}}, &1))
      # (the next assessment is in the same arena: its ready circle opens at once, with no wait)
      assert eventually(fn -> status_of(zone, 4494) == :active end, 2_000), "Icebox's ready circle does not open at once"
      assert eventually(fn -> creatures_of(zone, 70_003, {-19_804.34, -946.94, -29_483.94}, 3.0) != [] end, 2_000)
      refute Enum.any?(actions(zone), &match?({_, {:timer, {:next, 4}, _}}, &1))
      assert script_errors(zone) == []
    end

    test "Wrathbone down: the exit portal appears above where the last ready circle was, and not before" do
      zone = dungeon_zone()
      _player = join(zone, position: {-15_760.69, -904.84, -29_638.53})
      exit = doc()["routes"]["transfers"]["exit"]
      assert exit["creature_id"] == 69_790 and exit["entity_type"] == 14
      # (derived: WL50167, the anchor 2.86 m above the gather point of objective 4345)
      assert exit["position"] == [-15_760.67, -901.98, -29_638.55]
      at = {-15_760.67, -901.98, -29_638.55}
      assert creatures_of(zone, 69_790, at, 50.0) == [], "an exit portal before the end"
      boss_down(zone, "super_invulnotron")
      Process.sleep(300)
      assert creatures_of(zone, 69_790, at, 50.0) == []
      boss_down(zone, "wrathbone")
      assert eventually(fn -> Enum.any?(actions(zone), &match?({_, {:spawn, 69_790, ^at, [tag: :exit, yaw: yaw, entity_type: 14, faction: 219]}} when abs(yaw - 2.4016) < 0.001, &1)) end, 3_000),
             "no exit portal: #{inspect(script_errors(zone), limit: 3)}"
      # Once: a second report of his fall brings no second portal.
      boss_down(zone, "wrathbone")
      Process.sleep(300)
      assert Enum.count(actions(zone), &match?({_, {:spawn, 69_790, _, _}}, &1)) == 1
      assert creatures_of(zone, 62_475, {-19_804.34, -945.54, -29_483.94}, 5.0) == [], "the Seminar's teleporter stays after the end"
      assert script_errors(zone) == []
    end

    test "the Seminar's role holograms: TANK, HEALER and DPS of the first player's faction, each standing on a Holobase, each saying its role text when used" do
      zone = dungeon_zone()
      tutors = doc()["routes"]["tutors"]
      assert tutors["holobase"] == 69_845 and tutors["provenance"] == "guess" and tutors["stand_m"] == 1.8
      assert Enum.map(tutors["stations"], &{&1["role"], &1["exile"], &1["dominion"]}) == [{"tank", 69_840, 69_841}, {"healer", 69_838, 69_839}, {"dps", 69_842, 69_844}]
      assert Enum.map(tutors["stations"], & &1["position"]) == [[-19_816.07, -944.35, -29_506.24], [-19_823.49, -944.85, -29_500.94], [-19_811.09, -944.74, -29_513.26]]
      player = join(zone, position: {0.0, 0.0, 0.0})

      for %{"exile" => id, "position" => [x, y, z], "text_ids" => [text, _]} <- tutors["stations"] do
        assert eventually(fn -> creatures_of(zone, id, {x, y + 1.8, z}, 0.1) != [] end, 3_000), "no hologram #{id} on its base: #{inspect(script_errors(zone), limit: 3)}"
        assert [_] = creatures_of(zone, 69_845, {x, y, z}, 0.1)
        assert Enum.any?(actions(zone), &match?({_, {:spawn, 69_845, _, [tag: :tutor, yaw: _, entity_type: 32, faction: 219]}}, &1)), "the base is a SimpleCollidable"

        [hologram] = creatures_of(zone, id, {x, y + 1.8, z}, 0.1)
        # (held at that height: the client would otherwise stand it on the floor inside the base)
        assert Enum.any?(actions(zone), &match?({_, {:pose, {:spawned, {:tutor, _}}, [{0, {^x, hy, ^z}, _}], :still}} when abs(hy - (y + 1.8)) < 0.01, &1)), "hologram #{id} is not held on its base"
        # (a player who sees it later, as everybody does: the holograms appear while the group is still in the saucer,
        # is told that it is held there, after its create)
        assert eventually(fn -> match?([%{still: true}], creatures_of(zone, id, {x, y + 1.8, z}, 0.1)) end, 2_000)
        [held] = creatures_of(zone, id, {x, y + 1.8, z}, 0.1)
        assert [{:server_entity_create, _}, {:server_entity_command, _}] = BezgelorProtocol.CreatureView.packets_for(held)
        assert [{:server_entity_create, _}] = BezgelorProtocol.CreatureView.packets_for(hd(creatures_of(zone, 69_845, {x, y, z}, 0.1)))
        trigger(zone, "ProtogamesAcademy", :on_activate, [%{guid: player, name: "T"}, %{creature_id: id, guid: hologram.entity.guid}, :interact])
        assert eventually(fn -> Enum.any?(actions(zone), &match?({_, {:say, _, {:text_id, ^text}}}, &1)) end, 2_000), "hologram #{id} does not say #{text}"
      end

      # Once: a second player brings no second set.
      _other = join(zone, id: 7_711, position: {0.0, 0.0, 0.0})
      Process.sleep(500)
      assert length(creatures_of(zone, 69_845, {-19_816.07, -944.35, -29_506.24}, 30.0)) == 3
      assert script_errors(zone) == []
    end

    test "the scenes: /c scene use takes one; Wrathbone's is a friendly Wrathbone at the fire that appears anew at each play, and the boss appears where it has him" do
      zone = dungeon_zone()
      scenes = doc()["routes"]["scenes"]
      assert scenes["provenance"] == "guess"

      assert Enum.map(~w(phineas1 phineas2 phineas3), &{scenes[&1]["circle"], scenes[&1]["hold"], for(%{"say" => say} <- hd(scenes[&1]["units"])["events"], do: say)}) ==
               [{0, false, [635_960, 635_961, 635_962]}, {3, true, [640_598, 640_601]}, {6, true, [642_575, 642_577, 644_440]}]

      _player = join(zone, position: {0.0, 0.0, 0.0})
      did? = fn pattern -> Enum.any?(actions(zone), fn {_, action} -> pattern.(action) end) end
      tune = fn words, at -> trigger(zone, "ProtogamesAcademy", :on_signal, ["scene", %{gm: 77, position: at, args: String.split(words)}]) end
      said = fn -> for {_, {:packet, 77, %{text: text}}} <- actions(zone), do: text end
      fire = {-15_824.51, -895.4, -29_586.21}

      tune.("list", nil)
      assert eventually(fn -> Enum.any?(said.(), &(&1 =~ "intro, phineas1, crossing, crossing_back, phineas2, phineas3, wrathbone")) end, 2_000), inspect(said.())
      # (the add-on's form: the scenes for its list, and how many units this one has, so that it forgets the last one's)
      tune.("ui use phineas1", nil)
      assert eventually(fn -> "[scene:scenes] phineas1 intro,phineas1,crossing,crossing_back,phineas2,phineas3,wrathbone" in said.() and "[scene:count] 2" in said.() end, 2_000), inspect(said.())
      assert Enum.any?(said.(), &(&1 =~ ~r/^\[scene:unit\] 1 Phineas_Platform_\(rides_u0\) 0,-24393.82,-965.56,-28971.7,/)), "the platform has his keys"
      tune.("use nothing", nil)
      assert eventually(fn -> Enum.any?(said.(), &(&1 =~ "No such scene")) end, 2_000)

      # His scene: he stands at the fire, of a faction nobody fights, turned a quarter to the right of his old facing.
      tune.("use wrathbone", nil)
      assert eventually(fn -> length(creatures_of(zone, @wrathbone, fire, 0.5)) == 1 end, 2_000), inspect(script_errors(zone), limit: 3)
      assert did?.(&match?({:spawn, @wrathbone, ^fire, [tag: {:scene_unit, 0}, yaw: yaw, birth: true, faction: 219]} when abs(yaw - -1.0122) < 0.001, &1))
      # Played again he is made anew (the client plays a birth sequence when the unit is created).
      tune.("play", nil)
      assert eventually(fn -> Enum.count(actions(zone), &match?({_, {:spawn, @wrathbone, _, _}}, &1)) == 2 end, 2_000)
      assert length(creatures_of(zone, @wrathbone, fire, 0.5)) == 1
      # A tester stands somewhere else and puts him there.
      there = {-15_835.0, -903.0, -29_570.0}
      tune.("here u0.key0 pos", there)
      # (he is made anew there, so his appearing plays at the new place at once)
      assert eventually(fn -> did?.(&match?({:spawn, @wrathbone, ^there, [tag: {:scene_unit, 0}, yaw: _, birth: true, faction: 219]}, &1)) end, 2_000), "he is not made anew where he was put"
      assert eventually(fn -> length(creatures_of(zone, @wrathbone, there, 0.5)) == 1 end, 2_000)

      # Another scene is taken: the tester's Wrathbone goes. The boss then appears where the tester put him.
      tune.("use intro", nil)
      assert eventually(fn -> creatures_of(zone, @wrathbone, there, 30.0) == [] end, 2_000), "the scene's Wrathbone stays when another scene is taken"
      trigger(zone, "ProtogamesAcademy", :on_timer, [{:appear, 6}, nil])
      assert eventually(fn -> did?.(&match?({:spawn, @wrathbone, ^there, %{birth: true, yaw: _}}, &1)) end, 3_000), "the boss does not appear where the scene has him: #{inspect(script_errors(zone), limit: 3)}"
      # He gets up as the scene's track has it: until its last key nobody fights him, each motion starts at its time,
      # and then he is an ordinary boss where the track ends, who attacks the nearest player.
      assert did?.(&match?({:set_flags, {:creature_id, @wrathbone}, %{passive: true, invulnerable: true, stationary: true}}, &1))
      assert did?.(&match?({:hold, {:creature_id, @wrathbone}, 4_150}, &1))
      assert did?.(&match?({:timer, {:rise, @wrathbone, 1}, 3_600}, &1))
      assert did?.(&match?({:timer, {:risen, @wrathbone}, 4_150}, &1))
      trigger(zone, "ProtogamesAcademy", :on_timer, [{:rise, @wrathbone, 1}, nil])
      assert eventually(fn -> did?.(&match?({:pose, {:creature_id, @wrathbone}, [_, _ | _]}, &1)) end, 2_000)
      trigger(zone, "ProtogamesAcademy", :on_timer, [{:risen, @wrathbone}, nil])
      assert eventually(fn -> did?.(&match?({:settle, {:creature_id, @wrathbone}}, &1)) end, 2_000)
      assert did?.(&match?({:set_flags, {:creature_id, @wrathbone}, %{passive: false, invulnerable: false, stationary: false}}, &1))
      landed = {-15_822.51, -897.9, -29_588.21}
      # (he may be on his way to a player by now: his home is what stays)
      assert eventually(fn -> match?([%{spawn_position: ^landed}], creatures_of(zone, @wrathbone, landed, 400.0)) end, 3_000),
             "he is not at home where the track ends: #{inspect(Enum.map(creatures_of(zone, @wrathbone, landed, 400.0), &{&1.spawn_position, &1.entity.position, &1.ai.state}))}"
      # (in combat with the nearest player at once: nobody has to pull him)
      assert eventually(fn -> match?([%{ai: %{state: :combat}}], creatures_of(zone, @wrathbone, landed, 400.0)) end, 3_000), "he waits for a pull when he has risen"
      assert script_errors(zone) == []
    end

    test "a wipe: the boss and its assessment's units go, the ready circle opens again, and filling it brings the boss alone" do
      zone = dungeon_zone()
      circle = {-24_400.12, -974.67, -28_977.07}
      did? = fn fun -> Enum.any?(actions(zone), fn {_, a} -> fun.(a) end) end
      player = join(zone, position: {-24_380.0, -974.67, -28_977.07})

      # Invulnotron has appeared (the fight under way), then loses his targets: a wipe.
      trigger(zone, "ProtogamesAcademy", :on_timer, [{:appear, 0}, nil])
      assert eventually(fn -> creatures_of(zone, @invulnotron, circle, 400.0) != [] end, 3_000)
      trigger(zone, "ProtogamesAcademy", :on_unit_evade, [%{creature_id: @invulnotron}])
      assert eventually(fn -> creatures_of(zone, @invulnotron, circle, 400.0) == [] end, 3_000), "the boss stays after a wipe: #{inspect(script_errors(zone), limit: 3)}"
      assert eventually(fn -> creatures_of(zone, 70_003, circle, 4.0) != [] end, 2_000), "no ready circle after a wipe"
      assert did?.(&match?({:timer, {:regather, 0}, 1_000}, &1))

      # Nobody in the circle: it waits. Everybody in it: the ring goes and the boss appears, with no scene of Phineas.
      trigger(zone, "ProtogamesAcademy", :on_timer, [{:regather, 0}, nil])
      Process.sleep(200)
      assert creatures_of(zone, @invulnotron, circle, 400.0) == []
      Instance.player_moved(zone, player, circle, {0.0, 0.0, 0.0})
      Process.sleep(100)
      trigger(zone, "ProtogamesAcademy", :on_timer, [{:regather, 0}, nil])
      assert eventually(fn -> creatures_of(zone, 70_003, circle, 4.0) == [] end, 2_000), "the ring stays"
      assert eventually(fn -> Enum.count(actions(zone), &match?({_, {:timer, {:appear, 0}, 500}}, &1)) >= 1 end, 2_000)
      refute did?.(&match?({:spawn, 68_342, _, _}, &1)), "Phineas does his scene again after a wipe"

      # A reset of something that is not the boss of the fight under way opens nothing.
      trigger(zone, "ProtogamesAcademy", :on_unit_evade, [%{creature_id: @gromka}])
      Process.sleep(200)
      assert creatures_of(zone, 70_003, circle, 4.0) == []
      assert script_errors(zone) == []
    end

    test "the gate of Wrathbone's arena: a door on the map's own gate prop, open from the start, shut for the fight, open after it" do
      zone = dungeon_zone()
      assert [gate] = doc()["doors"]
      assert gate["creature_id"] == 68_396 and gate["active_prop_id"] == 6_589_041
      assert gate["provenance"] == "guess" and is_binary(gate["basis"])
      at = {-15_746.06, -904.84, -29_646.59}
      _player = join(zone, position: {-15_647.39, -885.17, -29_715.36})

      assert eventually(fn -> Enum.any?(actions(zone), &match?({_, {:spawn, 68_396, ^at, [door: true, tag: :gate, yaw: 1.8783, active_prop_id: 6_589_041]}}, &1)) end, 3_000),
             "no gate: #{inspect(script_errors(zone), limit: 3)}"

      assert eventually(fn -> match?([%{door_open: true}], creatures_of(zone, 68_396, at, 1.0)) end, 2_000), "the gate is not open on arrival"
      [unit] = creatures_of(zone, 68_396, at, 1.0)
      assert unit.spawn_def[:active_prop_id] == 6_589_041, "not bound to the map's prop"

      # The last ready circle is filled: it shuts.
      trigger(zone, "ProtogamesAcademy", :on_timer, [{:gather, 6}, nil])
      assert eventually(fn -> status_of(zone, 4345) == :active end, 2_000)
      trigger(zone, "ProtogamesAcademy", :on_public_event_objective, [667, 4345, :succeeded, 1])
      assert eventually(fn -> match?([%{door_open: false}], creatures_of(zone, 68_396, at, 1.0)) end, 4_000), "the gate stays open for the fight"
      # He falls: it opens (GitHub #2281). The exit portal stands inside the arena, and a player left outside when
      # it shut could not reach it.
      boss_down(zone, "wrathbone")
      assert eventually(fn -> creatures_of(zone, 69_790, {-15_760.67, -901.98, -29_638.55}, 1.0) != [] end, 3_000)
      assert eventually(fn -> match?([%{door_open: true}], creatures_of(zone, 68_396, at, 1.0)) end, 3_000), "the gate stays shut after the end"
      assert script_errors(zone) == []
    end

    # (a guess: the gate shuts the group in with the boss; after a wipe the dead wake outside the arena, so it opens)
    test "the gate of Wrathbone's arena opens on a wipe and shuts again when the group stands in the ready circle" do
      zone = dungeon_zone()
      at = {-15_746.06, -904.84, -29_646.59}
      circle = {-15_760.69, -904.84, -29_638.53}
      player = join(zone, position: {-15_647.39, -885.17, -29_715.36})
      assert eventually(fn -> match?([%{door_open: true}], creatures_of(zone, 68_396, at, 1.0)) end, 3_000)

      trigger(zone, "ProtogamesAcademy", :on_timer, [{:gather, 6}, nil])
      assert eventually(fn -> status_of(zone, 4345) == :active end, 2_000)
      trigger(zone, "ProtogamesAcademy", :on_public_event_objective, [667, 4345, :succeeded, 1])
      assert eventually(fn -> match?([%{door_open: false}], creatures_of(zone, 68_396, at, 1.0)) end, 4_000), "the gate stays open for the fight"

      # Wrathbone appears (the fight under way), then loses his targets: a wipe.
      trigger(zone, "ProtogamesAcademy", :on_timer, [{:appear, 6}, nil])
      assert eventually(fn -> creatures_of(zone, @wrathbone, circle, 400.0) != [] end, 3_000)
      trigger(zone, "ProtogamesAcademy", :on_unit_evade, [%{creature_id: @wrathbone}])
      assert eventually(fn -> match?([%{door_open: true}], creatures_of(zone, 68_396, at, 1.0)) end, 3_000), "the gate stays shut after a wipe"
      assert eventually(fn -> creatures_of(zone, 70_003, circle, 9.0) != [] end, 2_000), "no ready circle after a wipe"

      # The group stands in the circle again: it shuts.
      Instance.player_moved(zone, player, circle, {0.0, 0.0, 0.0})
      Process.sleep(100)
      trigger(zone, "ProtogamesAcademy", :on_timer, [{:regather, 6}, nil])
      assert eventually(fn -> match?([%{door_open: false}], creatures_of(zone, 68_396, at, 1.0)) end, 3_000), "the gate stays open for the next attempt"
      assert script_errors(zone) == []
    end

    test "a boss appears already in combat: nobody has to pull it" do
      zone = dungeon_zone()
      anchor = {-24_330.6, -974.09, -28_917.8}
      _player = join(zone, position: {-24_340.6, -974.09, -28_917.8})
      trigger(zone, "ProtogamesAcademy", :on_timer, [{:appear, 0}, nil])
      boss = eventually(fn -> List.first(creatures_of(zone, @invulnotron, anchor, 100.0)) end, 3_000)
      assert boss, "Invulnotron did not appear: #{inspect(script_errors(zone), limit: 3)}"
      assert eventually(fn -> Instance.get_creature(zone, boss.entity.guid).ai.state == :combat end, 3_000), "he stands and waits for a pull"
    end

    test "Icebox Mk. 2 appears with his Frost Machine when his ready circle fills and waits for a pull; on a wipe he, his Frost Machine and its mechs go and his circle opens again" do
      # (with his own script and the machine's kit, as the dungeon has them)
      zone = dungeon_zone(0, [{:creature, [@icebox], Icebox, spec_for(@icebox)}, {:creature, [67_738], Encounter, spec_for(67_738)}])
      arena = {-19_777.14, -946.84, -29_457.42}
      seminar = {-19_804.34, -946.94, -29_483.94}
      player = join(zone, position: seminar)
      trigger(zone, "ProtogamesAcademy", :on_timer, [{:appear, 4}, nil])
      boss = eventually(fn -> List.first(creatures_of(zone, @icebox, arena, 100.0)) end, 3_000)
      assert boss, "Icebox did not appear: #{inspect(script_errors(zone), limit: 3)}"
      # the machine with him, in the middle of the arena; he a little in front of it, towards the group
      assert eventually(fn -> creatures_of(zone, 67_738, arena, 1.0) != [] end, 3_000), "no Frost Machine with him"
      assert_in_delta distance(boss.entity.position, arena), 6.0, 0.2
      assert distance(boss.entity.position, seminar) < distance(arena, seminar)
      refute Enum.any?(actions(zone), &match?({_, {:spawn, @icebox, _, %{aggro: true}}}, &1)), "he was pulled at once"

      # the group waits at the ready circle: nothing happens
      Process.sleep(1_500)
      refute Instance.get_creature(zone, boss.entity.guid).ai.state == :combat, "he attacked the group at the ready circle"

      # someone walks up to him: the fight begins
      {bx, by, bz} = boss.entity.position
      Instance.player_moved(zone, player, {bx - 4.0, by, bz - 4.0}, {0.0, 0.0, 0.0})
      assert eventually(fn -> Instance.get_creature(zone, boss.entity.guid).ai.state == :combat end, 3_000), "coming near him did not pull him"

      # 18 s into the fight the machine casts, and with its second cast its mechs come out
      assert Enum.any?(actions(zone), &match?({_, {:timer, :frost_blast, 18_000}}, &1)), "the pull did not start the machine's clock"
      first_blast(zone, boss.entity.guid)
      assert eventually(fn -> state_of(zone, boss.entity.guid).blasts == 1 end, 2_000)
      trigger(zone, script_name(zone, boss.entity.guid), :on_timer, [:frost_blast, nil])
      assert eventually(fn -> length(creatures_of(zone, 68_242, arena, 10.0)) == 3 end, 3_000),
             "no Melee Mechs from the machine: #{inspect(script_errors(zone), limit: 3)}"

      # a wipe: his own reset, then the map script's
      trigger(zone, script_name(zone, boss.entity.guid), :on_evade, [])
      trigger(zone, "ProtogamesAcademy", :on_unit_evade, [%{creature_id: @icebox}])
      assert eventually(fn -> creatures_of(zone, @icebox, arena, 400.0) == [] end, 3_000), "he stays after a wipe"
      assert eventually(fn -> creatures_of(zone, 67_738, arena, 400.0) == [] and creatures_of(zone, 68_242, arena, 400.0) == [] end, 3_000), "the machine or the mechs stay"
      assert eventually(fn -> creatures_of(zone, 70_003, seminar, 4.0) != [] end, 2_000), "no ready circle after a wipe"
      assert Enum.any?(actions(zone), &match?({_, {:timer, {:regather, 4}, 1_000}}, &1))
      assert script_errors(zone) == []
    end

    # (unlike the first two bosses: a tester's review of reference videos, 2026-12-08)
    test "Iruki appears out of combat and waits for a pull: not the ready circle, not his line, only coming near him or striking him" do
      # (with his own script, as the dungeon has it)
      zone = dungeon_zone(0, [{:creature, [@iruki], Iruki, spec_for(@iruki)}])
      [x, y, z] = Enum.find(doc()["spawns"], &(&1["id"] == "pa-iruki"))["position"]
      [cx, cy, cz] = doc()["routes"]["transfers"]["positions"]["iruki"]
      player = join(zone, position: {cx / 1, cy / 1, cz / 1})
      trigger(zone, "ProtogamesAcademy", :on_timer, [{:appear, 2}, nil])
      boss = eventually(fn -> List.first(creatures_of(zone, @iruki, {x / 1, y / 1, z / 1}, 5.0)) end, 3_000)
      assert boss, "Iruki did not appear: #{inspect(script_errors(zone), limit: 3)}"
      refute Enum.any?(actions(zone), &match?({_, {:spawn, @iruki, _, %{aggro: true}}}, &1)), "he was pulled at once"
      refute Enum.any?(actions(zone), &match?({_, {:signal, {:creature_id, @iruki}, :opening, _}}, &1)), "he waits for a line"
      assert eventually(fn -> status_of(zone, 4495) == :active end, 2_000), "his objective did not open"

      # the group waits at the ready circle, 51 m off: nothing happens
      Process.sleep(1_500)
      refute Instance.get_creature(zone, boss.entity.guid).ai.state == :combat, "he attacked the group at the ready circle"

      # someone walks up to him: the fight begins
      Instance.player_moved(zone, player, {x + 6.0, y / 1, z / 1}, {0.0, 0.0, 0.0})
      assert eventually(fn -> Instance.get_creature(zone, boss.entity.guid).ai.state == :combat end, 3_000), "coming near him did not pull him"
    end

    # (the tester's reference videos, 2026-12-09: he waits for a pull, as Iruki does; section 13: on a wipe the boss goes,
    # the adds and hazards his own script made go, and his ready circle opens again)
    test "Seek-N-Slaughter appears out of combat and waits for a pull, after a wipe too; a wipe takes him, his Bomb-O-Trons and missile away and his ready circle opens again" do
      spec = spec(@seek, abilities: ["Homing Missile", "Spawn Battlebot"], first: 150, every: 60_000, stagger: 300)
      zone = dungeon_zone(0, [{:creature, [@seek], SeekNSlaughter, spec}, {:creature, [67_724], Encounter, spec_for(67_724)}])
      [x, y, z] = Enum.find(doc()["spawns"], &(&1["id"] == "pa-seek-n-slaughter"))["position"]
      home = {x / 1, y / 1, z / 1}
      [cx, cy, cz] = doc()["routes"]["transfers"]["positions"]["seminar"]
      circle = {cx / 1, cy / 1, cz / 1}
      player = join(zone, position: circle)
      did? = fn fun -> Enum.any?(actions(zone), fn {_, a} -> fun.(a) end) end

      trigger(zone, "ProtogamesAcademy", :on_timer, [{:appear, 3}, nil])
      boss = eventually(fn -> List.first(creatures_of(zone, @seek, home, 5.0)) end, 3_000)
      assert boss, "he did not appear: #{inspect(script_errors(zone), limit: 3)}"
      assert eventually(fn -> status_of(zone, 4497) == :active end, 2_000), "his objective did not open"
      refute did?.(&match?({:spawn, @seek, _, %{aggro: true}}, &1)), "he was pulled at once"
      refute did?.(&match?({:signal, {:creature_id, @seek}, :opening, _}, &1)), "he waits for a line"

      # the group waits at the ready circle: nothing happens
      Process.sleep(1_500)
      refute Instance.get_creature(zone, boss.entity.guid).ai.state == :combat, "he attacked the group at the ready circle"

      # someone walks up to him: the fight begins, a missile is on the player and a Bomb-O-Tron appears
      Instance.player_moved(zone, player, {x + 6.0, y / 1, z / 1}, {0.0, 0.0, 0.0})
      assert eventually(fn -> Instance.get_creature(zone, boss.entity.guid).ai.state == :combat end, 3_000), "coming near him did not pull him"
      assert eventually(fn -> creatures_of(zone, 67_724, home, 1.0) != [] end, 3_000), "no Bomb-O-Tron on his spawn point"
      assert eventually(fn -> creatures_of(zone, 56_572, home, 200.0) != [] end, 3_000), "no missile"

      # A wipe: his script resets first (the zone's order), then the map hears of it.
      Instance.player_moved(zone, player, circle, {0.0, 0.0, 0.0})
      trigger(zone, script_name(zone, boss.entity.guid), :on_evade, [])
      trigger(zone, "ProtogamesAcademy", :on_unit_evade, [%{creature_id: @seek}])
      assert eventually(fn -> creatures_of(zone, @seek, home, 400.0) == [] end, 3_000), "he stays after a wipe"
      assert eventually(fn -> creatures_of(zone, 67_724, home, 400.0) == [] end, 3_000), "a Bomb-O-Tron stays after a wipe"
      assert eventually(fn -> creatures_of(zone, 56_572, home, 400.0) == [] end, 3_000), "the missile stays after a wipe"
      assert eventually(fn -> creatures_of(zone, 70_003, circle, 4.0) != [] end, 2_000), "no ready circle after a wipe"

      # Everybody in it: he appears again, out of combat, and waits for a pull again.
      trigger(zone, "ProtogamesAcademy", :on_timer, [{:regather, 3}, nil])
      assert eventually(fn -> did?.(&match?({:timer, {:appear, 3}, 500}, &1)) end, 2_000)
      trigger(zone, "ProtogamesAcademy", :on_timer, [{:appear, 3}, nil])
      again = eventually(fn -> List.first(creatures_of(zone, @seek, home, 5.0)) end, 3_000)
      assert again, "he did not appear again"
      refute did?.(&match?({:spawn, @seek, _, %{aggro: true}}, &1)), "he was in combat at once after the wipe"
      Process.sleep(1_500)
      refute Instance.get_creature(zone, again.entity.guid).ai.state == :combat, "he attacked the group at the ready circle after the wipe"
      assert script_errors(zone) == []
    end

    # (a tester's review of reference videos, 2026-12-08; Energy Bolt, his only attack, reaches 200 m: Spell4 76263)
    test "Iruki does not move for the whole fight: he shoots a player who walks away from where he stands" do
      zone = dungeon_zone(0, [{:creature, [@iruki], Iruki, spec_for(@iruki)}])
      [x, y, z] = Enum.find(doc()["spawns"], &(&1["id"] == "pa-iruki"))["position"]
      home = {x / 1, y / 1, z / 1}
      player = join(zone, position: {x + 6.0, y / 1, z / 1})
      trigger(zone, "ProtogamesAcademy", :on_timer, [{:appear, 2}, nil])
      boss = eventually(fn -> List.first(creatures_of(zone, @iruki, home, 5.0)) end, 3_000)
      assert boss, "Iruki did not appear: #{inspect(script_errors(zone), limit: 3)}"
      assert eventually(fn -> Instance.get_creature(zone, boss.entity.guid).ai.state == :combat end, 3_000)

      Instance.player_moved(zone, player, {x + 40.0, y / 1, z / 1}, {0.0, 0.0, 0.0})
      Process.sleep(2_500)
      c = Instance.get_creature(zone, boss.entity.guid)
      assert distance(BezgelorWorld.Zone.CreatureCombat.current_position(c, System.monotonic_time(:millisecond)), home) < 0.5, "he walked after the player"
      assert c.ai.state == :combat, "he gave up the player 40 m off"
      assert spec_for(@iruki).stationary
    end

    @tag :to_build
    test "the throw back to the first platform is a clean arc, with no step to the side" do
      zone = dungeon_zone(0, [{:creature, [Launcher.creature_id()], Launcher, nil}])
      [mx, my, mz] = doc()["routes"]["gromka_room"]["center"]
      start = {-24_412.31, -974.34, -28_987.58}
      player = join(zone, position: {mx + 20.0, my / 1, mz / 1})
      boss_down(zone, "gromka")
      assert eventually(fn -> creatures_of(zone, Launcher.creature_id(), {mx / 1, my / 1, mz / 1}, 1.0) != [] end, 2_000)
      Process.sleep(700)
      Instance.player_moved(zone, player, {mx + 3.0, my / 1, mz / 1}, {0.0, 0.0, 0.0})
      assert_receive {:connection_message, {:server_carried, ^start, [flight: flight]}}, 5_000
      refute Map.get(flight, :hitch), "the flight back steps aside on the way: #{inspect(flight)}"
    end

    test "a death loses Immortal (4436) and Deathless in the Dungeon (5156), once" do
      zone = dungeon_zone()
      _player = join(zone, position: {0.0, 0.0, 0.0}, health: 50)
      refute lost?(zone, 4436)
      Instance.scripts(zone, {:signal_maps, :hurt, {5_000, nil}})
      assert eventually(fn -> lost?(zone, 4436) and lost?(zone, 5156) end, 3_000), "4436 and 5156 lost"
      assert eventually(fn -> script_state(zone, "ProtogamesAcademy").deaths == 1 end, 2_000)
    end

    test "the challenges from the bosses: a completed Shield and Destroy, and the spells that hit a player" do
      zone = dungeon_zone()
      player = join(zone, position: {0.0, 0.0, 0.0})

      refute lost?(zone, 4437)
      Instance.scripts(zone, {:signal_maps, "shield_failed", %{"boss" => "invulnotron"}})
      assert eventually(fn -> lost?(zone, 4437) end, 3_000)

      # (Dodge This: her Flame Wave, then her totems' Flamethrower in a fresh run)
      for {spell, objective} <- [{76_221, 4438}, {76_532, 4439}, {77_006, 4487}, {76_342, 4517}, {76_576, 4518}, {77_081, 4519}] do
        refute lost?(zone, objective)
        # a hit on nobody does not count
        trigger(zone, "ProtogamesAcademy", :on_creature_spell, [%{guid: 1}, spell, [99_999]])
        refute lost?(zone, objective)
        trigger(zone, "ProtogamesAcademy", :on_creature_spell, [%{guid: 1}, spell, [player]])
        assert eventually(fn -> lost?(zone, objective) end, 3_000), "#{objective} lost by spell #{spell}"
      end

      zone = dungeon_zone()
      player = join(zone, position: {0.0, 0.0, 0.0})
      trigger(zone, "ProtogamesAcademy", :on_creature_spell, [%{guid: 1}, 76_209, [player]])
      assert eventually(fn -> lost?(zone, 4438) end, 3_000), "Dodge This kept when a Flamethrower hit"

      # Stay Off Target: Meteor Fire's circle (76269) takes the player it followed as it stops, with no damage; only
      # the meteor's ground (76532) loses it
      for spell <- [76_269, 76_271, 76_278], do: trigger(zone, "ProtogamesAcademy", :on_creature_spell, [%{guid: 1}, spell, [player]])
      Process.sleep(300)
      refute lost?(zone, 4439), "Stay Off Target lost to Meteor Fire's circle"
    end

    # Short Fuse (Spell4 81663): "Unstable compound that explodes when destroyed."; it takes 3.3% of the bomb's health a
    # second. The veteran Explosion (81665) has no cast time: cast by the kit, it went off as the bomb appeared.
    defp veteran_bomb do
      _ = capture_creature_spells()
      zone = dungeon_zone(1, [{:creature, [71_204], module_of(71_204), spec_for(71_204)}])
      player = join(zone, position: {10.0, 0.0, 0.0})
      Instance.scripts(zone, {:signal_maps, :spawn_add, {71_204, {0.0, 0.0, 0.0}}})

      bomb =
        eventually(
          fn ->
            with [c | _] <- creatures_of(zone, 71_204, {0.0, 0.0, 0.0}, 5.0), do: c.entity.guid
          end,
          3_000
        )

      assert bomb, "no veteran Bomb-O-Tron"
      # (the boss's spawn attacks at once: the bomb is in the fight)
      {:ok, :damaged, _} = damage(zone, bomb, player, 1)
      {zone, player, bomb}
    end

    test "Bomb-O-Tron Blitz: a veteran bomb goes off when it is destroyed, not as it appears; destroyed in time it keeps 4933" do
      {zone, player, bomb} = veteran_bomb()
      refute_receive {:creature_spell, 81_665, _}, 2_500
      %{entity: %{health: health, max_health: max}} = Instance.get_creature(zone, bomb)
      # (the client's creature formula; the fuse takes 3.3 % of it a second)
      assert max == 160_000

      assert rem(max - health - 1, 5_280) == 0 and health < max - 1,
             "the fuse does not burn: #{health} of #{max}"

      {:ok, :killed, _} = damage(zone, bomb, player, 1_000_000)
      assert_receive {:creature_spell, 81_665, hit}, 2_000
      assert player in hit
      refute_receive {:creature_spell, 81_665, _}, 500
      assert Instance.get_creature(zone, bomb) == nil, "its body stays"
      refute lost?(zone, 4933)
      assert script_errors(zone) == []
    end

    test "Bomb-O-Tron Blitz: a bomb that stands for 18 s loses 4933; its fuse destroys it after 31 s, and it goes off" do
      {zone, player, bomb} = veteran_bomb()
      Process.sleep(16_000)
      refute lost?(zone, 4933), "lost before 18 s"

      assert eventually(fn -> lost?(zone, 4933) end, 6_000),
             "4933 kept with a bomb standing for 18 s"

      assert Instance.get_creature(zone, bomb), "it went before its fuse was out"
      assert_receive {:creature_spell, 81_665, hit}, 20_000
      assert player in hit
      assert script_errors(zone) == []
    end

    test "Scrapyard Cleanup: more than six Melee Mechs at once lose 4934 on veteran" do
      zone = dungeon_zone(1, [{:creature, [71_208], Encounter, spec(71_208, abilities: [])}])
      _player = join(zone, position: {0.0, 0.0, 0.0})
      for n <- 1..8, do: Instance.scripts(zone, {:signal_maps, :spawn_add, {71_208, {n * 1.0, 0.0, 0.0}}})
      assert eventually(fn -> length(creatures_of(zone, 71_208, {0.0, 0.0, 0.0}, 30.0)) == 8 end, 3_000)
      assert eventually(fn -> lost?(zone, 4934) end, 3_000), "4934 lost"

      zone = dungeon_zone(1)
      _player = join(zone, position: {0.0, 0.0, 0.0})
      for n <- 1..6, do: Instance.scripts(zone, {:signal_maps, :spawn_add, {71_208, {n * 1.0, 0.0, 0.0}}})
      Process.sleep(500)
      refute lost?(zone, 4934)
    end

    test "veteran: five Botherbots destroyed finish 4935; fifteen Flamelings within ten seconds finish 4936" do
      zone = dungeon_zone(1)
      player = join(zone, position: {0.0, 0.0, 0.0})

      for n <- 1..5, do: Instance.scripts(zone, {:signal_maps, :spawn_add, {71_213, {n * 1.0, 0.0, 0.0}}})
      assert eventually(fn -> length(creatures_of(zone, 71_213, {0.0, 0.0, 0.0}, 30.0)) == 5 end, 3_000)
      for c <- creatures_of(zone, 71_213, {0.0, 0.0, 0.0}, 30.0), do: damage(zone, c.entity.guid, player, 1_000_000_000)
      assert eventually(fn -> count_of(zone, 4935) == 5 end, 4_000), "five Botherbots"

      for n <- 1..15, do: Instance.scripts(zone, {:signal_maps, :spawn_add, {71_229, {n * 1.0, 0.0, 0.0}}})
      assert eventually(fn -> length(creatures_of(zone, 71_229, {0.0, 0.0, 0.0}, 30.0)) == 15 end, 3_000)
      for c <- creatures_of(zone, 71_229, {0.0, 0.0, 0.0}, 30.0), do: damage(zone, c.entity.guid, player, 1_000_000_000)
      assert eventually(fn -> status_of(zone, 4936) == :succeeded end, 4_000), "4936"
    end

    test "Wrathbone down within 23 minutes completes the event with the timer bonus; the medal carries the points" do
      Bezgelor.Events.TestHelpers.subscribe([:instance_completed])
      zone = dungeon_zone()
      _player = join(zone, position: {0.0, 0.0, 0.0})
      boss_down(zone, "wrathbone")
      assert eventually(fn -> public_events(zone)[667].status == :success end, 5_000), "the event did not complete"
      assert status_of(zone, 4346) == :succeeded and status_of(zone, 4960) == :succeeded, "timer bonus"
      assert status_of(zone, 4436) == :succeeded and status_of(zone, 5156) == :succeeded, "held challenges succeed"
      assert_receive {:event, :instance_completed, %{world_id: _, medal: medal, medal_points: points, deaths: 0, outcome: "success"}}, 5_000
      assert points >= 500 + 2500 + 3500 and medal in 0..3
    end
  end
end
