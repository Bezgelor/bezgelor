defmodule BezgelorWorld.Combat.ChaseStandoffTest do
  @moduledoc """
  Where a fighting creature stands and when it moves (`Zone.CreatureCombat`), tick by tick with a
  player who moves every 250 ms as a client does. From a Protogames Academy playtest: creatures
  ended on top of the player, a player walking at one pushed it backwards, and a boss with a
  ranged attack ran into melee.

    * a creature stands while its target is in reach, and a target walking at it does not move
      it: it never takes a step away from its target;
    * a player who runs through a creature and on is followed from the edge of its reach, not
      ridden along with at no distance;
    * a dragged creature keeps its target in reach, and when the player stops it stops short of
      them, not against them;
    * its reach is that of the attacks it swings with: a script's ranged attack (Iruki
      Boldbeard's, 76263, 200 m) is fired from where it stands, and its melee one (the veteran
      76176, 5 m) is run in for;
    * it stops where a melee player reaches it: a 5 m swing tested as telegraphs are, with half of
      each hit radius, lands on a creature that has run in and stopped;
    * a creature whose script turned its swings off comes as close as the abilities it casts at
      its target need (the Melee Mech's Zap, 4 m), not to its model's unused attack (15 m), where
      neither it nor a player in melee reached the other;
    * a creature that swings comes as near as its cones are drawn, for they take nobody beyond.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorCore.{AI, Entity}
  alias BezgelorWorld.Script.{Context, Encounter, EncounterSpec}
  alias BezgelorWorld.Spell.{Caster, TelegraphRows, Unit}
  alias BezgelorWorld.Zone.CreatureCombat

  @snowstalker 11_441
  @player 10
  @tick_ms 250
  @run 8.75
  @iruki_attack 76_263
  @melee_attack 76_176

  # A hostile Famished Boreal Snowstalker at the origin (attack range 5 m, hit radius 2 m, run
  # speed 10), scripted so that no threat timeout ends the fight, on a leash that never does.
  defp creature(extra \\ %{}) do
    Map.merge(
      %{
        entity: %Entity{
          guid: 1,
          type: :creature,
          creature_id: @snowstalker,
          level: 3,
          health: 100,
          max_health: 100,
          position: {0.0, 0.0, 0.0}
        },
        ai: AI.new({0.0, 0.0, 0.0}, wander_enabled: false),
        spawn_def: %{faction1: 171, faction2: 171, entity_type: 0},
        spawn_position: {0.0, 0.0, 0.0},
        script_flags: %{},
        leash_range: 500.0
      },
      extra
    )
  end

  defp player_at(position),
    do: %{position: position, hit_radius: 1.0, faction: 166, alive?: true, level: 3, connection: nil, unseen: MapSet.new()}

  # Fight the player along `path` (seconds => x; the player and the creature stay on the x axis)
  # for `ms`. Returns a step per tick: the time, both x, the distance between them and whether
  # the creature swung.
  defp fight(c, path, ms) do
    c = %{c | ai: AI.enter_combat(c.ai, @player)} |> CreatureCombat.entered_combat({0.0, 0.0, 0.0})

    {steps, _c} =
      Enum.map_reduce(0..div(ms, @tick_ms), c, fn n, c ->
        now = 1_000_000 + n * @tick_ms
        px = path.(n * @tick_ms / 1000) / 1
        {c, casts} = CreatureCombat.tick(c, %{@player => player_at({px, 0.0, 0.0})}, now)
        {cx, _, _} = CreatureCombat.current_position(c, now)
        {%{t: n * @tick_ms / 1000, player: px, creature: cx, gap: abs(px - cx), swing?: casts != []}, c}
      end)

    steps
  end

  # Reach: range 5 + half the hit radii (2 and 1). Contact: that half.
  @reach 6.5
  @contact 1.5

  test "a player walking at a creature does not push it back" do
    # (until the player reaches it)
    steps = creature() |> fight(fn t -> 30.0 - @run * t end, 3_000) |> Enum.filter(&(&1.player > &1.creature))

    xs = Enum.map(steps, & &1.creature)
    assert xs == Enum.sort(xs), "the creature stepped back from the player walking at it: #{inspect(xs)}"
    assert Enum.any?(steps, & &1.swing?), "it never had the player in reach"
    # Once the player is in reach it stands where it is.
    [first | rest] = steps |> Enum.filter(&(&1.gap <= @reach - 1.0)) |> Enum.map(& &1.creature)
    assert Enum.all?(rest, &(&1 == first))
  end

  test "a player who runs through a creature is followed from the edge of its reach" do
    steps = fight(creature(), fn t -> 30.0 - @run * t end, 8_000)

    # From a second after the player passed it:
    passed = Enum.find(steps, &(&1.player < &1.creature)).t
    after_pass = Enum.filter(steps, &(&1.t >= passed + 1.0))
    assert Enum.all?(after_pass, &(&1.creature > &1.player)), "the creature got ahead of the player"
    assert Enum.min_by(after_pass, & &1.gap).gap > @contact + 2.0, "the creature ran along on top of the player"
    assert List.last(steps).gap <= @reach + 2.5, "the creature fell behind"
    assert after_pass |> Enum.filter(& &1.swing?) |> length() >= 1
  end

  # Recordings of "Gates of Fire": three Desolate Leachers swing from 0.6 to 3.3 m of the Flank Tank's centre, and the
  # Deadly Desolate Peeps come under Tank Stomp (3 m and half their hit radius).
  test "a swing at a Flank Tank comes from under its hull" do
    for id <- [54_697, 58_557, 46_330] do
      c = put_in(creature().entity.creature_id, id)
      tank = Map.put(player_at({20.0, 0.0, 0.0}), :swarmed?, true)
      c = %{c | ai: AI.enter_combat(c.ai, @player)} |> CreatureCombat.entered_combat({0.0, 0.0, 0.0})

      {gap, swings} =
        Enum.reduce(0..40, {c, 0}, fn n, {c, swings} ->
          {c, casts} = CreatureCombat.tick(c, %{@player => tank}, 1_000_000 + n * @tick_ms)
          {c, swings + length(casts)}
        end)
        |> then(fn {c, swings} ->
          {x, _, _} = CreatureCombat.current_position(c, 1_000_000 + 40 * @tick_ms)
          {20.0 - x, swings}
        end)

      assert gap > 0.5 and gap <= 3.3, "#{id} stands #{gap} m from the tank"
      assert swings > 0, "#{id} does not swing"
    end
  end

  test "a Leacher that runs after a driving Flank Tank swings at it" do
    c = put_in(creature().entity.creature_id, 54_697)
    c = %{c | ai: AI.enter_combat(c.ai, @player)} |> CreatureCombat.entered_combat({0.0, 0.0, 0.0})

    {_c, swings} =
      Enum.reduce(0..120, {c, 0}, fn n, {c, swings} ->
        tank = Map.put(player_at({8.0 + 9.0 * n * @tick_ms / 1000, 0.0, 0.0}), :swarmed?, true)
        {c, casts} = CreatureCombat.tick(c, %{@player => tank}, 1_000_000 + n * @tick_ms)
        {c, swings + length(casts)}
      end)

    assert swings >= 5, "it swung #{swings} times in 30 s"
  end

  test "a dragged creature keeps up, and stops short of a player who stops" do
    steps = fight(creature(), fn t -> 3.0 + @run * min(t, 4.0) end, 6_000)

    dragging = Enum.filter(steps, &(&1.t >= 1.0 and &1.t <= 4.0))
    assert Enum.all?(dragging, &(&1.gap <= @reach + 2.5)), "the creature fell out of reach: #{inspect(Enum.map(dragging, & &1.gap))}"
    assert Enum.all?(steps, &(&1.creature < &1.player)), "the creature passed the player"

    final = List.last(steps)
    assert final.gap <= @reach
    assert final.gap >= @contact + 1.5, "it stopped against the player (#{final.gap} m, contact at #{@contact})"
    assert steps |> Enum.filter(&(&1.t > 4.5)) |> Enum.any?(& &1.swing?)
  end

  test "a creature that has run in stands where a 5 m swing reaches it" do
    final = creature() |> fight(fn _ -> 30.0 end, 5_000) |> List.last()
    # A player's 5 m cone: its length, half the player's radius (the caster's) and half the
    # creature's (`BezgelorCore.Telegraph.inside?/3`).
    assert final.gap <= 5.0 + 0.5 + 1.0, "it stopped #{final.gap} m off, beyond a melee player's swing"
    assert final.gap > @contact
  end

  test "a creature with a script's ranged attack fires from where it stands" do
    steps = fight(creature(%{auto_attack: [@iruki_attack]}), fn t -> 30.0 - 4.0 * t end, 4_000)

    assert Enum.all?(steps, &(&1.creature == 0.0)), "it ran at a player in its attack's range"
    assert hd(steps).swing?
  end

  test "a creature with a script's melee attack runs in for it" do
    steps = fight(creature(%{auto_attack: [@melee_attack]}), fn _ -> 30.0 end, 4_000)

    refute hd(steps).swing?
    final = List.last(steps)
    assert final.gap <= @reach and final.gap > @contact
    assert Enum.any?(steps, & &1.swing?)
  end

  # What a humanoid holds says how it strikes (`CreatureCombat`, Creature2 itemIdDisplayItemRight). (Its script gives
  # it no stand-off flag, so its abilities do not draw it in: see the next tests.)
  test "a rifleman shoots from where it stands, and walks in from beyond its range" do
    # Dominion Gunner: a rifle, so the shared rifle attack (2764, 25 m).
    gunner = creature()
    gunner = %{gunner | entity: %{gunner.entity | creature_id: 11_953, display_info: 26_022}}

    steps = fight(gunner, fn _ -> 20.0 end, 4_000)
    assert Enum.all?(steps, &(&1.creature == 0.0)), "it walked up to shoot"
    assert Enum.any?(steps, & &1.swing?)

    far = fight(gunner, fn _ -> 45.0 end, 8_000)
    refute hd(far).swing?
    final = List.last(far)
    assert final.gap <= 25.0 + @contact and final.gap > 15.0, "it stopped #{final.gap} m off"
    assert Enum.any?(far, & &1.swing?)
  end

  describe "an unscripted creature that shoots and has abilities of a shorter range" do
    # Crimson Gunmancer: a heavy gun (25 m); its abilities 51828 and 52796 reach 15 m.
    @gunmancer 17_896
    @abilities [51_828, 52_796]

    defp gunmancer(extra \\ %{}) do
      c = creature(extra) |> Map.delete(:script_flags)
      %{c | entity: %{c.entity | creature_id: @gunmancer, display_info: 26_285}} |> Map.merge(Map.take(extra, [:script_flags]))
    end

    # The fight against a player who stands `x` m off for `ms`: the last distance, and the spells cast.
    defp casts(c, x, ms) do
      c = %{c | ai: AI.enter_combat(c.ai, @player)} |> CreatureCombat.entered_combat({0.0, 0.0, 0.0})

      {spells, {c, now}} =
        Enum.flat_map_reduce(0..div(ms, @tick_ms), {c, 0}, fn n, {c, _} ->
          now = 1_000_000 + n * @tick_ms
          # (hit all the while: nobody gives up the fight)
          c = %{c | ai: AI.add_threat(c.ai, @player, 1)}
          {c, casts} = CreatureCombat.tick(c, %{@player => player_at({x / 1, 0.0, 0.0})}, now)
          {for({_, %{spell4_id: id}} <- casts, do: id), {c, now}}
        end)

      {cx, _, _} = CreatureCombat.current_position(c, now)
      {abs(x - cx), spells}
    end

    # Stew-Shaman Tugga's encounter (Skullcano).
    defp tugga do
      EncounterSpec.load_instance_encounters()
      |> Enum.find_value(fn {_key, spec} -> if spec.creature_id == 24_493, do: spec end)
    end

    test "comes as near as it needs to cast them" do
      {gap, spells} = casts(gunmancer(), 22.0, 20_000)
      assert Enum.any?(spells, &(&1 in @abilities)), "it only shot: #{inspect(spells)}"
      assert 2_764 in spells
      assert gap <= 15.0 + @contact and gap > 8.0, "it stands #{gap} m off"
    end

    test "shoots from where it is held when it cannot" do
      # rooted (CCState 2), tethered for 2 m round where it stands (CCState 20), and one that never moves
      rooted = %{1 => %{cc_state: 2, expires_at: nil}}
      tether = %{anchor_id: 2, anchor_position: {0.0, 0.0, 0.0}, length: 2.0}
      tethered = %{1 => %{cc_state: 20, expires_at: nil, tether: tether}}

      for {what, c} <- [
            rooted: gunmancer(%{auras: rooted}),
            tethered: gunmancer(%{auras: tethered}),
            turret: gunmancer() |> put_in([:spawn_def, :entity_type], 13)
          ] do
        {gap, spells} = casts(c, 22.0, 10_000)
        assert 2_764 in spells, "#{what}: it did not shoot"
        assert gap > 19.0, "#{what}: it walked to #{gap} m"
      end
    end

    test "a script's creature stands at its attack's range" do
      {gap, _spells} = casts(gunmancer(%{script_flags: %{}}), 22.0, 5_000)
      assert gap == 22.0
    end

    # (10 m: nearer than its own abilities' 15 m, so that the flag and not its list decides)
    test "a script's creature comes as near as the abilities its encounter casts at its target need" do
      {gap, _spells} = casts(gunmancer(%{script_flags: %{standoff_range: 10.0}}), 22.0, 6_000)
      assert gap <= 10.0 + @contact and gap > 5.0, "it stands #{gap} m off"

      # Stew-Shaman Tugga: his staff shoots from 25 m, his Fire Bolt (36097) reaches 12; one whose script names its own
      # attacks, or turns its swings off, gets no such flag
      tugga = tugga()
      assert tugga.auto_attack == true
      assert EncounterSpec.standoff_range(tugga) == 12.0
      assert EncounterSpec.standoff_range(%{tugga | auto_attack: [65_717]}) == nil
      assert EncounterSpec.standoff_range(%{tugga | auto_attack: false}) == nil

      # the least range of those cast at the target: one more of 25 m (the rifle's attack) does not raise it, and one
      # of range 0 (the Voreth Darkwitch's Dread, 40708) does not bring it to contact
      fire_bolt = Enum.find(tugga.abilities, &(&1.spell4_id == 36_097))

      for extra <- [2_764, 40_708] do
        spec = %{tugga | abilities: tugga.abilities ++ [%{fire_bolt | spell4_id: extra}]}
        assert EncounterSpec.standoff_range(spec) == 12.0, "with #{extra}"
      end
    end

    test "the encounter's setup gives its creature the stand-off flag" do
      {actions, _state} = Encounter.on_load(%Context{args: tugga(), z: %{zone_data: %{}}})
      assert [flags] = for({:set_flags, :self, flags} <- actions, do: flags)
      assert flags.standoff_range == 12.0
    end

    test "a script's creature with the flag shoots from where it is held" do
      rooted = %{1 => %{cc_state: 2, expires_at: nil}}
      tether = %{anchor_id: 2, anchor_position: {0.0, 0.0, 0.0}, length: 2.0}
      tethered = %{1 => %{cc_state: 20, expires_at: nil, tether: tether}}
      flag = %{standoff_range: 10.0}

      for {what, c} <- [
            rooted: gunmancer(%{auras: rooted, script_flags: flag}),
            tethered: gunmancer(%{auras: tethered, script_flags: flag}),
            stationary: gunmancer(%{script_flags: Map.put(flag, :stationary, true)})
          ] do
        {gap, spells} = casts(c, 22.0, 10_000)
        assert 2_764 in spells, "#{what}: it did not shoot"
        assert gap > 19.0, "#{what}: it walked to #{gap} m"
      end
    end

    test "a flag beyond its attack's range does not keep a script's creature off" do
      {gap, spells} = casts(gunmancer(%{script_flags: %{standoff_range: 40.0}}), 35.0, 8_000)
      assert 2_764 in spells, "it did not shoot"
      assert gap <= 25.0 + @contact, "it stands #{gap} m off"
    end
  end

  describe "an unscripted creature's reach, from its captured spawn" do
    # Doomtide Storm-Striker: a staff (25 m), abilities of 5, 30, 20, 5 and 5 m. Its reach is that of its nearest
    # ability, but whether it swings at a target above or below it goes by its attack's own range: it shoots up at one.
    test "shoots at a player 3 m off and 4 m above it" do
      c = from_spawn(26_088)
      assert c.profile.range == 25.0
      {_gap, spells} = casts_at(c, {3.0, 4.0, 0.0}, 4_000)
      assert 34_062 in spells, "it did not shoot: #{inspect(spells)}"
    end

    # A palehusk scrapper: its attack reaches 15 m, an ability of its has no range (0): that does not draw it in.
    test "an ability with no range does not draw it in" do
      c = from_spawn(35_993)
      assert c.profile.range == 15.0
      assert Enum.any?(c.profile.abilities, &(&1.range == 0))
      {gap, _} = casts_at(c, {12.0, 0.0, 0.0}, 3_000)
      assert gap == 12.0, "it walked to #{gap} m"
    end

    # A Red Ember Goon: its attack reaches 25 m, its ability 50: a target 40 m off is still out of its reach.
    test "an ability that reaches farther than its attack does not keep it there" do
      c = from_spawn(27_425)
      assert c.profile.range == 25.0
      assert Enum.any?(c.profile.abilities, &(&1.range >= 40))
      {gap, _} = casts_at(c, {40.0, 0.0, 0.0}, 6_000)
      assert gap <= 25.0 + @contact, "it stayed #{gap} m off"
    end
  end

  describe "a creature that swings and strikes with cones" do
    # The War of the Wilds' Ganker Stalker, whose script has it swing 45174: a cone drawn at its bare size, to 6 m. Its
    # range of 6 m and the halves of both hit radii make a reach of 7 m, 0.75 m inside which it would stop: at 6.25 m.
    @ganker 25_714
    @ganker_swing 45_174

    # Does the spell, cast by the creature at a player `gap` m ahead of it, take them?
    defp takes?(spell4_id, creature_id, gap) do
      {:ok, spell4} = BezgelorData.Store.get(:spells, spell4_id)
      at = {gap, 0.0, 0.0}
      yaw = BezgelorCore.Telegraph.angle_to({0.0, 0.0, 0.0}, at)
      unit = %{type: :creature, guid: 1, position: {0.0, 0.0, 0.0}, rotation: {yaw, 0.0, 0.0}, hit_radius: Unit.hit_radius(creature_id)}
      spell4 |> Caster.telegraphs(unit, at) |> TelegraphRows.hit_areas() |> Enum.any?(&BezgelorCore.Telegraph.inside?(&1, at, 1.0))
    end

    test "a script's creature stops where its own swing takes a player who stands still" do
      c = creature(%{auto_attack: [@ganker_swing]})
      c = %{c | entity: %{c.entity | creature_id: @ganker}}
      final = c |> fight(fn _ -> 30.0 end, 6_000) |> List.last()
      assert takes?(@ganker_swing, @ganker, final.gap), "it stopped #{final.gap} m off, past its own swing"
    end

    # Large creatures of the open world and what they cast: a Verdant Shredder's Tooth and Nail, a Fluffy's Feeding
    # Frenzy, a Galehorn Charger's Bucking Frenzy, Pumeras' Razor Sharp and Ice Frenzy.
    for {id, ability} <- [{61_442, 34_455}, {53_132, 34_264}, {61_656, 34_227}, {61_900, 45_494}, {62_191, 45_685}] do
      test "#{id} stops where its #{ability} takes a player who stands still, and casts it" do
        c = from_spawn(unquote(id))
        assert Enum.any?(c.profile.abilities, &(&1.spell4_id == unquote(ability)))
        {gap, spells} = casts_at(c, {30.0, 0.0, 0.0}, 60_000)
        assert takes?(unquote(ability), unquote(id), gap), "it stands #{gap} m off, past its own cone"
        assert gap > 2.0, "it ran against the player: #{gap} m"
        assert unquote(ability) in spells, "it never cast it: #{inspect(Enum.uniq(spells))}"
      end
    end

    test "one that is rooted swings from where it is held" do
      c = from_spawn(61_656) |> Map.put(:auras, %{1 => %{cc_state: 2, expires_at: nil}})
      # (within its attack's 5 m and both bodies' 2.9 m, past the 6 m its Bucking Frenzy is drawn)
      {gap, spells} = casts_at(c, {7.5, 0.0, 0.0}, 10_000)
      assert gap == 7.5
      assert spells != [], "it stood there and did nothing"
    end

    test "how near its cones need a creature is what the client draws" do
      # (at its bare size; with the viewer's hit radius past it; the farthest of two; the nearest of two spells)
      assert reach([@ganker_swing]) == 6.0
      assert reach([34_227]) == 6.0
      assert reach([34_455]) == 7.0
      assert reach([34_455, 45_494]) == 5.0
      # Not a circle on the target (Bellow 37585), nor cones laid beside the caster (Leaping Swipe 33969).
      assert reach([37_585, 33_969]) == nil
      assert reach([]) == nil
    end

    defp reach(spell4_ids), do: spell4_ids |> TelegraphRows.cone_ends() |> TelegraphRows.cones_reach(1.0)
  end

  # A creature as it was captured, unscripted, in a fight with the player (its profile as it enters it).
  defp from_spawn(creature_id) do
    spawn =
      Enum.find_value(BezgelorData.Store.get_all_spawn_zones(), fn zone ->
        Enum.find(Map.get(zone, :creature_spawns, []), &(&1.creature_id == creature_id))
      end)

    assert spawn, "no captured spawn of #{creature_id}"
    c = creature() |> Map.delete(:script_flags)

    c = %{
      c
      | entity: %{c.entity | creature_id: creature_id, display_info: spawn.display_info, level: 20},
        spawn_def: %{faction1: spawn.faction1, faction2: spawn.faction2, entity_type: spawn.entity_type}
    }

    %{c | ai: AI.enter_combat(c.ai, @player)} |> CreatureCombat.entered_combat({0.0, 0.0, 0.0})
  end

  # The fight against a player who stands at `at` for `ms` (the creature entered it already): the last distance on the
  # ground, and the spells cast.
  defp casts_at(c, {x, _y, z} = at, ms) do
    {spells, {c, now}} =
      Enum.flat_map_reduce(0..div(ms, @tick_ms), {c, 0}, fn n, {c, _} ->
        now = 1_000_000 + n * @tick_ms
        c = %{c | ai: AI.add_threat(c.ai, @player, 1)}
        {c, casts} = CreatureCombat.tick(c, %{@player => player_at(at)}, now)
        {for({_, %{spell4_id: id}} <- casts, do: id), {c, now}}
      end)

    {cx, _, cz} = CreatureCombat.current_position(c, now)
    {:math.sqrt((x - cx) ** 2 + (z - cz) ** 2), spells}
  end

  describe "a creature whose swings are off" do
    @melee_mech 68_242
    @zap 77_292

    defp trash(name) do
      EncounterSpec.load_instance_encounters()
      |> Enum.find_value(fn {_key, %{name: n} = spec} -> if n == name, do: spec end)
    end

    test "the Academy's adds engage at their abilities' range" do
      mech = trash("Melee Mech")
      assert mech.auto_attack == false
      assert Enum.any?(mech.abilities, &(&1.spell4_id == @zap))
      assert EncounterSpec.engage_range(mech) == 4.0

      # The Flameling swings Burn (76774 / 76776, auto-attacks #1 and #2): cast as a timed ability
      # it hit from across the room (a tester, 2026-12-10). It closes to its swings' 7 m, as any
      # creature with a script's attacks does, so it needs no engage range of its own.
      flameling = trash("Flameling")
      assert flameling.auto_attack == [76_774, 76_776]
      assert {:ok, %{max_range: 7.0}} = BezgelorData.Store.get(:spells, 76_774)
      assert EncounterSpec.engage_range(flameling) == nil

      # One that swings keeps its attacks' reach.
      assert EncounterSpec.engage_range(%{auto_attack: true, abilities: mech.abilities}) == nil
    end

    test "it comes into its abilities' reach, and a melee player's" do
      mech = %{
        auto_attack: false,
        script_flags: %{engage_range: 4.0},
        entity: %Entity{
          guid: 1,
          type: :creature,
          creature_id: @melee_mech,
          level: 3,
          health: 100,
          max_health: 100,
          position: {0.0, 0.0, 0.0}
        }
      }

      final = creature(mech) |> fight(fn _ -> 30.0 end, 5_000) |> List.last()
      # (half of the hit radii, 1 and 1)
      assert final.gap <= 4.0 + 1.0, "it stopped #{final.gap} m off, out of a 4 m attack's reach"
      assert final.gap > 2.0
    end
  end

  describe "a snared creature under the chase" do
    # A Chill-like snare (CCState 21, share 0.35): a lasting aura on the creature, as `Spell.AuraEffects` makes it.
    @snare %{1 => %{snare: 0.35, expires_at: nil}}

    test "closes in on a player at its snared pace, not its run speed" do
      free = creature() |> fight(fn _ -> 30.0 end, 1_000) |> List.last()
      snared = creature(%{auras: @snare}) |> fight(fn _ -> 30.0 end, 1_000) |> List.last()

      free_run = free.creature
      snared_run = snared.creature
      assert free_run > 5.0, "the free creature did not run: #{free_run} m"
      assert snared_run < free_run * 0.8, "the snare did not slow the chase: #{snared_run} m vs #{free_run} m"
      # The snared creature still reaches its target (the snare slows, it does not stop it).
      arrived = creature(%{auras: @snare}) |> fight(fn _ -> 30.0 end, 6_000) |> List.last()
      assert arrived.gap <= @reach
    end

    test "a slowed leg does not outlast the snare when the player stands still" do
      # The creature runs at its snared pace toward a still player; the Snare then ends. The next leg must
      # be planned at the full run speed, not kept at the snared one until it arrives (a leg that
      # outlasts its Snare keeps the slow pace for seconds with a still target).
      c = creature(%{auras: @snare})
      c = %{c | ai: AI.enter_combat(c.ai, @player)} |> CreatureCombat.entered_combat({0.0, 0.0, 0.0})
      target = %{@player => player_at({30.0, 0.0, 0.0})}

      c =
        Enum.reduce(0..4, c, fn n, c ->
          {c, _} = CreatureCombat.tick(c, target, 1_000_000 + n * @tick_ms)
          c
        end)

      assert is_map(c.move), "it has no leg while the player stands in its chase"
      assert leg_speed(c.move) < 7.0, "the leg is not at the snared pace before the Snare ends"

      c = %{c | auras: %{}}
      {c, _} = CreatureCombat.tick(c, target, 1_000_000 + 5 * @tick_ms)

      assert leg_speed(c.move) > 9.0,
             "the leg planned under the Snare outlasted it: #{leg_speed(c.move)} m/s after it ended"
    end

    defp leg_speed(%{from: {fx, _, _}, to: {tx, _, _}, started_at: s, arrives_at: a}),
      do: abs(tx - fx) / ((a - s) / 1000)

    test "keeps pace with a fleeing player only at its snared speed" do
      # The player walks away at 8.75 m/s from inside reach; a free creature keeps pace, a snared one falls behind.
      flee = fn t -> 6.0 + @run * t end
      free = creature() |> fight(flee, 3_000) |> List.last()
      snared = creature(%{auras: @snare}) |> fight(flee, 3_000) |> List.last()

      assert snared.gap - free.gap > 2.0,
             "the snared creature kept pace: gap #{snared.gap} m vs free #{free.gap} m"
    end
  end

  describe "a target that jumps" do
    # Fight a player at `path.(t) = {x, y}` (on the x axis), sampling the creature's height every
    # 50 ms between ticks as a client draws it, and the end of each leg it is given.
    defp fight_heights(c, path, ms) do
      c = %{c | ai: AI.enter_combat(c.ai, @player)} |> CreatureCombat.entered_combat({0.0, 0.0, 0.0})

      {steps, _c} =
        Enum.flat_map_reduce(0..div(ms, @tick_ms), c, fn n, c ->
          now = 1_000_000 + n * @tick_ms
          {px, py} = path.(n * @tick_ms / 1000)
          {c, _casts} = CreatureCombat.tick(c, %{@player => player_at({px / 1, py / 1, 0.0})}, now)
          leg_end = with %{to: {_, y, _}} <- Map.get(c, :move), do: y

          drawn =
            for dt <- 0..(@tick_ms - 50)//50 do
              {cx, cy, _} = CreatureCombat.current_position(c, now + dt)
              %{t: (n * @tick_ms + dt) / 1000, x: cx, y: cy, leg_end: leg_end, player: {px, py}}
            end

          {drawn, c}
        end)

      steps
    end

    # A jump every 1.25 s, 2 m high, 0.75 s in the air.
    defp hop(t) do
      phase = :math.fmod(t, 1.25)
      if phase < 0.75, do: 2.0 * (1.0 - :math.pow(phase / 0.375 - 1.0, 2)), else: 0.0
    end

    test "it stays on the ground under a player who kites away jumping" do
      steps = creature() |> fight_heights(fn t -> {6.0 + @run * t, hop(t)} end, 5_000)


      assert List.last(steps).x > 20.0, "the creature did not follow the player"

      for s <- steps do
        assert abs(s.y) < 0.01, "at #{s.t} s the creature was #{s.y} m off the ground (player at #{inspect(s.player)})"
        assert s.leg_end == nil or abs(s.leg_end) < 0.01, "at #{s.t} s its leg ended #{s.leg_end} m off the ground"
      end
    end

    test "it stays on the ground under a player who jumps in place" do
      steps = creature() |> fight_heights(fn t -> {20.0, hop(t)} end, 5_000)

      for s <- steps do
        assert abs(s.y) < 0.01, "at #{s.t} s the creature was #{s.y} m off the ground"
        assert s.leg_end == nil or abs(s.leg_end) < 0.01, "at #{s.t} s its leg ended #{s.leg_end} m off the ground"
      end
    end

    test "it follows a player who jumps up onto a ledge" do
      # A 2 m ledge from x 15: the player jumps up onto it (a rise no slope makes) and runs on along it.
      path = fn t -> x = 6.0 + @run * t; {x, if(x >= 15.0, do: 2.0, else: 0.0)} end

      final = creature() |> fight_heights(path, 5_000) |> List.last()
      assert final.x > 15.0
      assert abs(final.y - 2.0) < 0.5, "the creature at x #{final.x} is at #{final.y} m, the ledge at 2 m"
    end

    test "it still climbs after a player who runs up a slope" do
      # 1 m up for every 4 along.
      steps = creature() |> fight_heights(fn t -> x = 6.0 + @run * t; {x, x / 4} end, 4_000)

      final = List.last(steps)
      assert abs(final.y - final.x / 4) < 1.0, "the creature at x #{final.x} is at #{final.y} m, the slope at #{final.x / 4} m"
    end
  end
end
