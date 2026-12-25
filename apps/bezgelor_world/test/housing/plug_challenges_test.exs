defmodule BezgelorWorld.Housing.PlugChallengesTest do
  @moduledoc """
  The challenges of housing plugs (GitHub #1020): every residence unlocked all of them, plug or
  not, since their area is the Housing zone; none could start or count, since nothing stood on the
  plot. A plug's challenge now belongs to its plug (the client's tooltips and locations), is
  unlocked and kept on the plot holding the plug, and its units stand where the plug's scenery is.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Challenge
  alias BezgelorWorld.Housing.PlugChallenges
  alias BezgelorWorld.Scripts.Housing.{EvasiveManeuvers, GoldGrab, RiderOnTheStorm, WhenCubigsFly}

  @gold_grab 963
  @hooch 649
  @prospector 283
  @moonshiner 261

  # Plot 6 of the residence property (35): WorldSocket 1852, 32 m by 64 m along z.
  @plot_six_socket 1852

  describe "which plug a challenge belongs to" do
    test "the plug's tooltip quotes it, else the plug's name is its location" do
      assert PlugChallenges.plug(@gold_grab) == @prospector
      assert PlugChallenges.plug(@hooch) == @moonshiner
      assert PlugChallenges.challenges(@prospector) == [@gold_grab]
      # Blasted Landscape has one for each faction.
      assert PlugChallenges.challenges(313) == [985, 987]

      # The Trench Battlefields by location: "Dominion Trench Battlefield", "Exile Trench Battlefield".
      assert PlugChallenges.plug(746) == 365
      assert PlugChallenges.plug(978) == 371
    end

    test "29 Housing challenges have a plug; the three no plug names have none" do
      housing =
        for c <- BezgelorData.Store.list(:challenges), PlugChallenges.housing?(c), do: c.id

      linked = Enum.filter(housing, &PlugChallenges.plug/1)

      assert length(linked) == 29
      for id <- [1114, 1117, 1137], do: assert(PlugChallenges.plug(id) == nil)
      assert Challenge.info(@gold_grab).plug == @prospector
    end
  end

  describe "where a plug's challenge is unlocked and kept" do
    test "not by its zone: entering a residence unlocks none of them" do
      refute Enum.any?(
               Challenge.area_index() |> Map.values() |> List.flatten(),
               &PlugChallenges.plug/1
             )

      {s, _out} = Challenge.zones_entered(%Challenge{}, [1136, PlugChallenges.housing_zone()], 0)
      refute Map.get(s.records, @gold_grab, %{unlocked: false}).unlocked
      refute Map.get(s.records, @hooch, %{unlocked: false}).unlocked
    end

    test "on the plot of its plug: unlocked there, in its area only there" do
      {s, out} = Challenge.plots_entered(%Challenge{}, MapSet.new([@gold_grab]), 0)
      assert s.records[@gold_grab].unlocked
      assert Enum.any?(out, &match?({:save, @gold_grab, _}, &1))

      info = Challenge.info(@gold_grab)

      assert Challenge.in_area?(info, %{zones: [1136, 1630], plug_areas: MapSet.new([@gold_grab])})

      refute Challenge.in_area?(info, %{zones: [1136, 1630], plug_areas: MapSet.new()})
      refute Challenge.in_area?(info, %{zones: [1136, 1630], plug_areas: MapSet.new([@hooch])})
    end

    test "walking off the plot warns, then fails it" do
      {s, _} = Challenge.plots_entered(%Challenge{}, [@gold_grab], 0)
      on = %{zones: [1136, 1630], plug_areas: MapSet.new([@gold_grab])}
      off = %{on | plug_areas: MapSet.new()}

      {s, _} = Challenge.activate(s, @gold_grab, 1_000, on)
      assert Challenge.active?(s, @gold_grab)

      {s, out} = Challenge.tick(s, 2_000, off)
      assert Enum.any?(out, &match?({:send, %{result: :left_area_warning}}, &1))

      {s, _} = Challenge.tick(s, 2_000 + Challenge.times().area_fail_ms, off)
      refute Challenge.active?(s, @gold_grab)
    end

    test "it does not start off its plot" do
      {s, _} = Challenge.plots_entered(%Challenge{}, [@gold_grab], 0)

      {s, _} =
        Challenge.activate(s, @gold_grab, 1_000, %{zones: [1136, 1630], plug_areas: MapSet.new()})

      refute Challenge.active?(s, @gold_grab)
    end
  end

  describe "the Prospector Plot's units" do
    test "the Mine Spots' explosions stay on the plot, which they cover" do
      area = PlugChallenges.area(@plot_six_socket)

      spots =
        for %{creature_id: 45_802, offset: o} <- PlugChallenges.layout(1924),
            do: PlugChallenges.place(o, area)

      assert length(spots) == 2

      explosions = GoldGrab.explosions()
      assert length(explosions) == 20

      circles =
        for {x, y, z} <- spots,
            spell <- explosions,
            [td | _] = BezgelorData.Store.get_spell4_telegraphs(spell) do
          {BezgelorCore.Telegraph.new(td, {x, y, z}, 0.0).position, td.param00}
        end

      for {{x, _, z}, radius} <- circles do
        assert x - radius >= area.x_min - PlugChallenges.margin() and
                 x + radius <= area.x_max + PlugChallenges.margin()

        assert z - radius >= area.z_min - PlugChallenges.margin() and
                 z + radius <= area.z_max + PlugChallenges.margin()
      end

      # Both halves of the plot are blasted.
      mid = (area.z_min + area.z_max) / 2
      assert Enum.any?(circles, fn {{_, _, z}, _} -> z < mid - 10 end)
      assert Enum.any?(circles, fn {{_, _, z}, _} -> z > mid + 10 end)
    end
  end

  describe "the Whirlwind's launch" do
    test "Dust Devil Swoop's kind 11 row, a 40 m arc, doubled by its GravityMultiplier, is the launch's height" do
      rows = BezgelorData.Store.get_spell4_effects(RiderOnTheStorm.swoop())
      assert %{dataBits06: arc} = Enum.find(rows, &(&1.effectType == 3 and &1.dataBits00 == 11))

      assert %{dataBits02: gravity} =
               Enum.find(rows, &(&1.effectType == 11 and &1.dataBits00 == 130))

      assert float(arc) / float(gravity) == RiderOnTheStorm.launch_apex()
    end
  end

  describe "the Cubig Feeder's bounces and the Ice Pond's ice" do
    test "the Bigpig's bounce and a Cubig's are one launch: a 33 m arc under GravityMultiplier 0.8, with Safe Fall" do
      apexes =
        for spell <- [WhenCubigsFly.bounce(), WhenCubigsFly.cubig_bounce()] do
          rows = BezgelorData.Store.get_spell4_effects(spell)

          assert %{dataBits06: arc} =
                   Enum.find(rows, &(&1.effectType == 3 and &1.dataBits00 == 11))

          assert %{dataBits02: gravity} =
                   Enum.find(rows, &(&1.effectType == 11 and &1.dataBits00 == 130))

          # Safe Fall (41888) by proxy: no falling damage from the height it throws to.
          assert Enum.any?(rows, &(&1.effectType == 26 and &1.dataBits00 == 41_888))
          float(arc) / float(gravity)
        end

      # (0.8 as the table's 32-bit float is 0.800000012: 41.2499994)
      for apex <- apexes, do: assert_in_delta(apex, WhenCubigsFly.bounce_apex(), 1.0e-4)
    end

    test "the Ice Pond's Slippery Ice is FrictionMax 0.1" do
      assert [%{effectType: 11, dataBits00: 110, dataBits02: bits}] =
               BezgelorData.Store.get_spell4_effects(
                 BezgelorWorld.Scripts.Housing.IceAnomalies.slippery()
               )

      assert_in_delta float(bits), 0.1, 1.0e-6
    end
  end

  describe "the Protostar Hazard Training Course's sequence" do
    test "Wave 02 cast 46.5 s after the start strikes the end squares on the seconds of every recording" do
      wave_at =
        Enum.find_value(EvasiveManeuvers.timeline(), fn
          {at, {:cast, :sides, 46_069}} -> at
          _ -> nil
        end)

      # Its 14 phases, each a Proxy of the bars, which strike 1.5 s after their telegraph (their second phase).
      phases = BezgelorData.Store.get_spell_phases(46_069) |> Enum.sort_by(& &1.orderIndex)
      starts = phases |> Enum.map(&(&1.phaseDelay || 0)) |> Enum.scan(&(&1 + &2))

      [bar_phase | _] =
        BezgelorData.Store.get_spell_phases(45_626) |> Enum.sort_by(& &1.orderIndex) |> tl()

      discharges = for t <- starts, do: (wave_at + t + bar_phase.phaseDelay) / 1000

      assert discharges ==
               [
                 48.0,
                 50.0,
                 52.0,
                 54.0,
                 56.0,
                 59.0,
                 61.0,
                 63.0,
                 65.0,
                 67.0,
                 70.0,
                 72.0,
                 74.0,
                 76.0
               ]
    end

    test "a cross turns as its ForcedMove row says: 0.5 rad a second for 6 s, from its burning phase" do
      for spell <- [45_614, 45_755, 45_787] do
        rows = BezgelorData.Store.get_spell4_effects(spell)
        assert %{dataBits03: ms, dataBits08: speed} = Enum.find(rows, &(&1.effectType == 3))
        assert ms == EvasiveManeuvers.cross_turn_ms()
        assert abs(float(speed)) == EvasiveManeuvers.cross_turn()

        [_, fire | _] =
          BezgelorData.Store.get_spell_phases(spell) |> Enum.sort_by(& &1.orderIndex)

        assert fire.phaseDelay == EvasiveManeuvers.cross_fire_ms()
      end
    end
  end

  describe "Stomping Grounds' and Give 'Em the Boot's client rows" do
    alias BezgelorData.Store
    alias BezgelorWorld.Scripts.Housing.{FirePatch, GiveEmTheBoot, StompingGrounds}
    alias BezgelorWorld.Spell.AuraEffects

    test "one round of the Strain Maw's waves is the challenge's goal" do
      assert %{tiers: [20 | _]} = Challenge.info(GiveEmTheBoot.challenge())
      assert GiveEmTheBoot.waves() |> Enum.map(&length(elem(&1, 1))) |> Enum.sum() == 20
    end

    test "no bar of the client holds the kick; the stand-in's one button casts it for who wears the kicks, and its own spell for others" do
      kick = GiveEmTheBoot.kick()

      assert {6, 71_680} = Store.action_bar_shortcut(1532, 0)
      worn = %{1 => %{spell4_id: GiveEmTheBoot.kicks()}}
      assert AuraEffects.bar_spell(worn, 71_680) == kick
      assert AuraEffects.bar_spell(worn, 77_109) == 77_109
      assert AuraEffects.bar_spell(%{1 => %{spell4_id: 47_730}}, 71_680) == 71_680
      assert AuraEffects.bar_spell(nil, 71_680) == 71_680
    end

    test "every Fire Patch the elemental lights is one of the client's, and hears a step" do
      assert %{tiers: [25 | _]} = Challenge.info(StompingGrounds.challenge())

      for id <- Map.keys(StompingGrounds.spots()) do
        assert {:ok, %{description: "Housing - 1x2 Magma Flow - Fire Patch" <> _}} =
                 Store.get_creature_full(id)

        assert id in FirePatch.__script__().ids
      end
    end
  end

  describe "Tower Defender's and Making It Snow's client rows" do
    alias BezgelorData.Store
    alias BezgelorWorld.Scripts.Housing.{MakingItSnow, TowerDefender}
    alias BezgelorWorld.Spell.Prerequisite

    test "their goals: the waves the clock counts and one for the end, and three balls" do
      assert %{tiers: tiers} = Challenge.info(TowerDefender.challenge())
      assert List.last(tiers) == length(TowerDefender.steps()) + 1
      assert %{tiers: [3]} = Challenge.info(MakingItSnow.challenge())
    end

    test "each bar's buttons are the powers of its plug" do
      assert for(i <- 0..3, do: Store.action_bar_shortcut(427, i)) ==
               [{6, 45_405}, {6, 45_452}, {6, 45_459}, {6, 45_460}]

      assert for(i <- 0..1, do: Store.action_bar_shortcut(1592, i)) == [{6, 77_845}, {6, 77_846}]
    end

    test "a power's share of an Osun's health is the one of its kind" do
      [acolyte, hammerlord, warhound] = TowerDefender.osun()

      for {id, holds} <- %{
            26_687 => [acolyte],
            26_688 => [hammerlord],
            30_005 => [warhound]
          } do
        assert Prerequisite.handled?(id)

        for osun <- TowerDefender.osun(),
            do:
              assert(
                Prerequisite.met?(id, %{creature_id: osun}) == osun in holds,
                inspect({id, osun})
              )
      end
    end

    test "Blow Snow lives on stacks of Snow Storage alone" do
      %{prerequisiteIdCasterPersistence: id} = Store.get_spell4_aura(77_846)
      assert Prerequisite.stacks_only?(id)
      # Power Charge's combat gate (903) and no prerequisite at all are not stacks.
      refute Prerequisite.stacks_only?(903)
      refute Prerequisite.stacks_only?(0)
    end
  end

  describe "Blasted Landscape Onslaught!'s and Trench Battlefield's client rows" do
    alias BezgelorWorld.Scripts.Housing.{BlastedLandscape, TrenchBattlefield}

    test "the onslaught's goal is its waves, in 4:00" do
      for beacon <- BlastedLandscape.beacons() do
        id = BlastedLandscape.challenge(beacon)
        assert List.last(Challenge.info(id).tiers) == length(BlastedLandscape.waves(beacon))
        assert Challenge.duration_ms(id) == 240_000
      end
    end

    test "each beacon's invaders are the other faction's, but for the Warbot of its own in the last wave" do
      for {beacon, theirs, robot} <- [{40_307, "Exile", 40_345}, {40_309, "Dominion", 40_344}] do
        {[[^robot]], five} = beacon |> BlastedLandscape.waves() |> Enum.reverse() |> Enum.split(1)

        for id <- List.flatten(five) do
          {:ok, %{name: name}} = BezgelorData.get_creature_with_name(id)
          assert name =~ theirs, inspect({id, name})
        end
      end
    end

    test "every invader but the mammodin has a spell that the world casts" do
      alias BezgelorWorld.Zone.CreatureAbilityRotation

      for id <-
            Enum.flat_map(BlastedLandscape.beacons(), &BlastedLandscape.invaders/1) ++
              Enum.map(TrenchBattlefield.controls(), &TrenchBattlefield.yeti/1),
          do: assert([_ | _] = CreatureAbilityRotation.for_creature(id, []), inspect(id))
    end

    test "Trench Battlefield is 15 of its target group, which the plug's script counts: a kill alone counts nothing and starts nothing" do
      for control <- TrenchBattlefield.controls() do
        id = TrenchBattlefield.challenge(control)
        assert %{target: target, tiers: tiers} = Challenge.info(id)
        assert target == TrenchBattlefield.group()
        assert List.last(tiers) == 15

        # (on the plot, far from the cell's own start location)
        ctx = %{plug_areas: MapSet.new([id]), zones: [1136, 1630], position: {1424.0, -715.0, 1472.0}}
        {s, _} = Challenge.plots_entered(%Challenge{}, [id], 0)
        kill = {:kill, TrenchBattlefield.yeti(control), [target]}
        {idle, _} = Challenge.event(s, kill, 1_000, ctx)
        assert idle.active == %{}
        {s, _} = Challenge.activate(s, id, 1_000, ctx)
        assert %{count: 0} = s.active[id]
        {s, _} = Challenge.event(s, kill, 2_000, ctx)
        assert %{count: 0} = s.active[id]
      end
    end
  end

  defp float(bits) do
    <<value::float-32>> = <<bits::32>>
    value
  end

  describe "the Boxing Gym and Ice-Shaper's Lair" do
    alias BezgelorWorld.Scripts.Housing.{IceShapersPrize, SuperBrawl}

    test "twelve rounds, an announcement each, the last against one of the challenge's two targets" do
      assert length(SuperBrawl.card()) == 12
      announced = for n <- 1..12, do: SuperBrawl.announcement(n)
      assert Enum.all?(announced, &is_integer/1) and Enum.uniq(announced) == announced

      final = SuperBrawl.card() |> List.last() |> List.flatten()
      {:ok, group} = BezgelorData.Store.get_target_group(13_008)
      assert Enum.all?(final, &(&1 in Map.values(group)))

      for round <- SuperBrawl.card(), out <- round do
        assert length(out) in 1..3
        # Neither of the two is seen before.
        assert Enum.all?(out, &(&1 not in final)) or out in Enum.map(final, fn id -> [id] end)
      end

      for id <- SuperBrawl.opponents() do
        {:ok, row} = BezgelorData.Store.get(:creatures_full, id)
        assert SuperBrawl.level(id) == row.minLevel
      end
    end

    test "each cyclone throws a player who comes to it from its pinnacle's side onto the pinnacle's top" do
      squall = IceShapersPrize.squall()
      cyclones = for %{creature_id: ^squall, offset: at} <- PlugChallenges.layout(3445), do: at
      row = throw_row()

      [near, far, arc] =
        for bits <- [row.dataBits01, row.dataBits02, row.dataBits06], do: metres(bits)

      # The tops, by the cell's collision meshes: the middle, the extent and the height.
      tops = [
        {{-0.8, -15.2}, {-10.5, 10.0}, {-24.5, -6.5}, 46.0},
        {{-5.8, 15.2}, {-14.0, 2.5}, {3.0, 26.0}, 36.6},
        {{5.2, 18.2}, {-4.0, 10.5}, {7.0, 27.0}, 23.0}
      ]

      for {{cx, _, cz}, {{tx, tz}, {x0, x1}, {z0, z1}, height}} <- Enum.zip(cyclones, tops),
          far <- [near, (near + far) / 2, far] do
        d = flat({cx, cz}, {tx, tz})
        # From 3 m off the cyclone; up an arc, and down onto the top after this share of the way.
        gone = 3.0 + far * (1 + :math.sqrt(1 - height / arc)) / 2
        x = cx + (tx - cx) / d * gone
        z = cz + (tz - cz) / d * gone

        assert x > x0 and x < x1 and z > z0 and z < z1,
               "#{inspect({cx, cz})} #{far} m: #{x}, #{z}"
      end
    end

    # (the row holds them as the bits of a float)
    defp metres(bits) do
      <<metres::float-32>> = <<bits::32>>
      metres
    end

    defp throw_row do
      IceShapersPrize.blast()
      |> BezgelorData.Store.get_spell4_effects()
      |> Enum.find(&(&1.effectType == 3))
    end

    defp flat({ax, az}, {bx, bz}), do: :math.sqrt((ax - bx) ** 2 + (az - bz) ** 2)
  end
end

defmodule BezgelorWorld.Housing.PlugChallengesPlaceTest do
  @moduledoc "Placing a plug's challenge units on a plot, and the Moonshiner's brew order (no client tables)."
  use ExUnit.Case, async: true
  @moduletag :no_client_data

  alias BezgelorWorld.Housing.PlugChallenges

  alias BezgelorWorld.Scripts.Housing.{
    BathtubHooch,
    Bigpig,
    CrackingTheCode,
    DumpDiving,
    Eggbeater,
    EvasiveManeuvers,
    FlyingCubig,
    GiveEmTheBoot,
    GroundingTheStorm,
    HeartAndSouls,
    IceAnomalies,
    IceAnomaly,
    InterceptTheIkthians,
    Medic,
    Patient,
    RiderOnTheStorm,
    ShinyVind,
    ShinyVindChase,
    SteamgliderFlurry,
    StompingGrounds,
    ThatsTheSpirit,
    WhenCubigsFly
  }

  @plot_six_socket 1852
  @spigot 39_144
  @bucket 48_559
  @still 39_158
  @oven 48_562
  @gauge 48_563

  test "a unit stands at the plot's centre and ground plus its offset" do
    area = PlugChallenges.area(@plot_six_socket)
    assert %{x_min: x0, z_min: z0, x_max: x1, z_max: z1, y: y} = area
    assert x1 - x0 == 32.0 and z1 - z0 == 64.0
    assert PlugChallenges.upright?(area)

    assert PlugChallenges.place({6.0, -1.2, 4.0}, area) ==
             {(x0 + x1) / 2 + 6.0, y - 1.2, (z0 + z1) / 2 + 4.0}
  end

  test "the area is the plot's rectangle and its margin, at any height" do
    area = %{x_min: 0.0, z_min: 0.0, x_max: 32.0, z_max: 64.0, y: 10.0}
    m = PlugChallenges.margin()

    assert PlugChallenges.inside?(area, {16.0, -500.0, 32.0})
    assert PlugChallenges.inside?(area, {-m, 10.0, 64.0 + m})
    refute PlugChallenges.inside?(area, {-m - 0.1, 10.0, 32.0})
    refute PlugChallenges.inside?(area, {16.0, 10.0, 64.0 + m + 0.1})
    refute PlugChallenges.inside?(nil, {16.0, 10.0, 32.0})
  end

  test "every unit of a layout stands on its plot" do
    area = PlugChallenges.area(@plot_six_socket)

    for world <- PlugChallenges.layout_worlds(), unit <- PlugChallenges.layout(world) do
      assert PlugChallenges.inside?(area, PlugChallenges.place(unit.offset, area)),
             "#{world}: #{inspect(unit)}"
    end
  end

  # Heights (m over the ground) of looks 200 ms apart, from a player in the vat in the client.
  defp stomps(heights) do
    {_foot, n} =
      Enum.reduce(heights, {nil, 0}, fn y, {foot, n} ->
        {foot, stomped?} = BathtubHooch.step(foot, y)
        {foot, if(stomped?, do: n + 1, else: n)}
      end)

    n
  end

  describe "the brew" do
    test "a jump is a fast rise, counted when the player comes down" do
      # Two jumps on the spot, then two from clump to clump.
      assert stomps([1.18, 1.18, 2.27, 3.26, 3.10, 1.57]) == 1
      assert stomps([1.15, 2.66, 3.09, 2.66, 0.91, 1.61, 3.01, 3.07, 1.91]) == 2
      assert stomps([0.56, 1.31, 1.37, 0.75, 0.86, 1.84, 1.69, 0.22]) == 2
      # Dropping into the vat counts nothing.
      assert stomps([4.0, 2.5, 1.0, 1.0]) == 0
    end

    test "a jump counts wherever it lands: the grapes are clumps at different heights" do
      # From a low clump onto a higher one, and from there down to a low one.
      assert stomps([0.49, 1.51, 1.86, 1.27]) == 1
      assert stomps([2.0, 2.74, 2.91, 2.35, 0.56]) == 1
    end

    test "walking over the clumps is no jump" do
      # Up and down the grapes, in the client: two of these counted under a rule of height alone.
      assert stomps([0.53, 1.01, 1.13, 0.86, 1.03, 1.48, 1.03, 0.84, 1.23, 0.93, 0.95, 1.03]) == 0

      assert stomps([
               0.21,
               0.19,
               -0.02,
               0.58,
               0.41,
               0.80,
               0.75,
               0.81,
               0.58,
               1.0,
               0.9,
               0.98,
               0.73,
               0.79,
               0.68,
               0.29
             ]) == 0
    end

    test "a rise that does not come down soon was a climb, not a jump" do
      {foot, false} = BathtubHooch.step(nil, 1.0)
      {foot, false} = BathtubHooch.step(foot, 1.0 + BathtubHooch.take_off_rise())
      assert foot.air
      looks = div(BathtubHooch.max_air_ms(), BathtubHooch.watch_ms())

      {foot, false} =
        Enum.reduce(1..looks, {foot, false}, fn _, {foot, false} ->
          BathtubHooch.step(foot, 1.7)
        end)

      refute foot.air
      {_foot, false} = BathtubHooch.step(foot, 1.0)
    end

    test "spigot at 20, bucket at 21, the still at 22, then the prompted unit to 27" do
      assert BathtubHooch.turn(20, @spigot, nil) == {:ok, nil}
      assert BathtubHooch.turn(21, @bucket, nil) == {:ok, nil}
      assert {:ok, first} = BathtubHooch.turn(22, @still, nil)
      assert first in [@still, @oven, @gauge]

      for n <- 23..25 do
        assert {:ok, next} = BathtubHooch.turn(n, @oven, @oven)
        assert next in BathtubHooch.prompted()
      end

      assert BathtubHooch.turn(26, @gauge, @gauge) == {:ok, nil}
    end

    test "a unit out of turn does nothing" do
      assert BathtubHooch.turn(19, @spigot, nil) == :no
      assert BathtubHooch.turn(20, @bucket, nil) == :no
      assert BathtubHooch.turn(21, @still, nil) == :no
      assert BathtubHooch.turn(23, @oven, @gauge) == :no
      assert BathtubHooch.turn(27, @still, @still) == :no
    end

    test "the Datachron says what to do next" do
      assert BathtubHooch.after_text(@spigot) == 360_816
      assert BathtubHooch.after_text(@bucket) == 441_820
      assert BathtubHooch.prompt_text(@oven) == 441_821
      assert BathtubHooch.prompt_text(@gauge) == 441_846
      assert BathtubHooch.prompt_text(@still) == 441_850
    end

    test "a unit used out of turn has the Datachron say again the step it waits for" do
      # The jumps, the spigot, the bucket, the still, then the prompted unit; nothing after the last.
      assert BathtubHooch.waiting_text(19, nil) == 626_208
      assert BathtubHooch.waiting_text(20, nil) == 626_205
      assert BathtubHooch.waiting_text(21, nil) == 360_816
      assert BathtubHooch.waiting_text(22, nil) == 441_820
      assert BathtubHooch.waiting_text(23, @gauge) == 441_846
      assert BathtubHooch.waiting_text(26, @still) == 441_850
      assert BathtubHooch.waiting_text(27, @oven) == nil
    end

    test "no step of the brew is without a line" do
      for n <- 1..26, do: assert(BathtubHooch.waiting_text(n, @oven), "nothing to say at #{n}")
    end

    test "each line names the unit to use next, which says it" do
      assert BathtubHooch.waiting(21, nil) == {360_816, @bucket}
      assert BathtubHooch.waiting(22, nil) == {441_820, @still}
      assert BathtubHooch.waiting(23, @oven) == {441_821, @oven}
      assert BathtubHooch.waiting(26, @gauge) == {441_846, @gauge}
      assert BathtubHooch.waiting(1, nil) == {626_208, 49_012}
      assert BathtubHooch.waiting(20, nil) == {626_205, @spigot}
      assert BathtubHooch.waiting(27, nil) == nil
    end
  end

  describe "the Whirlwind and the Weather Control Station" do
    # Plot 2 of the residence, a 1x1 plot (32 m by 32 m).
    @one_by_one_socket 1161

    test "their units stand on a 1x1 plot" do
      area = PlugChallenges.area(@one_by_one_socket)
      assert area.x_max - area.x_min == 32.0 and area.z_max - area.z_min == 32.0

      for world <- [1786, 1950], unit <- PlugChallenges.layout(world) do
        assert PlugChallenges.inside?(area, PlugChallenges.place(unit.offset, area)),
               "#{world}: #{inspect(unit)}"
      end
    end

    test "the funnel's launch throws a player above it and above every crystal, which hang around its upper part" do
      [{37_662, foot} | crystals] =
        for u <- PlugChallenges.layout(1786), do: {u.creature_id, u.offset}

      assert foot == {0.0, 0.0, 0.0}

      assert length(crystals) == 24
      assert Enum.all?(crystals, &match?({37_718, _}, &1))

      # Dust Devil Swoop's launch clears the funnel (its height from the spell's rows:
      # BezgelorWorld.Housing.PlugChallengesTest, which has the client tables).
      assert RiderOnTheStorm.launch_apex() > RiderOnTheStorm.funnel_height()

      for {_, {dx, dy, dz}} <- crystals do
        drawn = dy + RiderOnTheStorm.crystal_height()
        assert drawn > RiderOnTheStorm.funnel_height() / 3
        assert drawn + RiderOnTheStorm.crystal_range() < RiderOnTheStorm.launch_apex()
        # Out of the launch's 5 m circle.
        assert :math.sqrt(dx * dx + dz * dz) > 5.0
      end

      # 18 to take in a minute: more than that hang there.
      assert length(Enum.uniq(crystals)) > 18
    end

    test "a crystal is touched at its model, above its unit, and on the way through" do
      binding = BezgelorWorld.Scripts.Housing.AirInfusedCrystal.__script__()
      assert binding.range == RiderOnTheStorm.crystal_range()
      assert binding.range_height == RiderOnTheStorm.crystal_height()
      assert binding.sweep
    end

    test "the sixth strike in a row overloads the container" do
      results =
        Enum.map_reduce(1..6, 0, fn _, n ->
          case GroundingTheStorm.struck(n) do
            {:ok, m} -> {{:ok, m}, m}
            :overload -> {:overload, 0}
          end
        end)
        |> elem(0)

      assert results == [{:ok, 1}, {:ok, 2}, {:ok, 3}, {:ok, 4}, {:ok, 5}, :overload]
      assert GroundingTheStorm.overload() == 6
    end

    test "the strike is the 3 s one, then the faster 2 s one in the second minute" do
      assert GroundingTheStorm.strike_spell(0) == {42_764, 3_000}
      assert GroundingTheStorm.strike_spell(59_999) == {42_764, 3_000}
      assert GroundingTheStorm.strike_spell(60_000) == {42_778, 2_000}
    end

    test "an overload throws a player away from the container, onto the plot's ground" do
      area = PlugChallenges.area(@one_by_one_socket)
      [%{offset: offset} | _] = PlugChallenges.layout(1950)
      {cx, cy, cz} = container = PlugChallenges.place(offset, area)

      for {dx, dz} <- [{1.5, 0.0}, {-1.0, 1.0}, {0.0, -2.0}, {0.0, 0.0}] do
        {x, y, z} = GroundingTheStorm.thrown_to(container, {cx + dx, cy - 1.0, cz + dz}, area)
        assert y == area.y
        assert x >= area.x_min + 1.0 and x <= area.x_max - 1.0
        assert z >= area.z_min + 1.0 and z <= area.z_max - 1.0
        # Away from the container, on the player's side of it.
        assert (x - cx) * dx + (z - cz) * dz >= 0.0
        assert :math.sqrt((x - cx) * (x - cx) + (z - cz) * (z - cz)) >= 8.0
      end
    end
  end

  describe "the Cubig Feeder and the Ice Pond" do
    test "the feeder's units stand on a 1x1 plot, the Ice Pond's scanner in its area on a 1x2 plot" do
      area = PlugChallenges.area(@one_by_one_socket)

      for unit <- PlugChallenges.layout(605) do
        assert PlugChallenges.inside?(area, PlugChallenges.place(unit.offset, area)),
               inspect(unit)
      end

      pond = PlugChallenges.area(@plot_six_socket, 1966)

      assert [%{creature_id: 42_370, offset: offset}] = PlugChallenges.layout(1966)
      assert offset == PlugChallenges.ice_pond_scanner()
      assert PlugChallenges.inside?(pond, PlugChallenges.place(offset, pond))
    end

    test "the feeder unit is the invisible man, on the ground beside the feeder's body, not in it" do
      assert [%{creature_id: 45_419, offset: {x, y, z}, opts: opts} | others] =
               PlugChallenges.layout(605)

      # The cell's prop (1.0 m east of the cell's centre) draws the feeder; the unit is not drawn.
      assert opts == %{display_info: 21_780}
      assert PlugChallenges.invisible_display() == 21_780
      assert Enum.all?(others, &(&1.opts == %{}))

      # Out of the body (a player stands 2.0 to 2.1 m from the feeder's centre) and within 2 m
      # of a player beside it, on the ground.
      assert {x, y, z} == PlugChallenges.feeder_spot()
      assert y == 0.0
      d = :math.sqrt((x - 1.0) ** 2 + z ** 2)
      assert d >= 2.0 and d <= 2.5, "#{d} m from the feeder's centre"
    end

    test "four tiers of Flying Cubigs over the Bigpig under its bounce; the Golden Cubig above, in reach of a Cubig's" do
      units = for u <- PlugChallenges.layout(605), do: {u.creature_id, u.offset}
      assert [{45_419, _feeder}, {47_863, {bx, by, bz}} | _] = units
      assert by == 0.0

      cubigs = for {47_901, offset} <- units, do: offset
      assert [{gx, gy, gz}] = for({50_295, offset} <- units, do: offset)
      tiers = cubigs |> Enum.map(&elem(&1, 1)) |> Enum.uniq() |> Enum.sort()
      assert length(cubigs) == 16 and length(tiers) == 4

      apex = WhenCubigsFly.bounce_apex()
      h = WhenCubigsFly.cubig_height()
      reach = WhenCubigsFly.cubig_range()

      # Each in reach of a player the Bigpig throws up from the ground beside it: above the
      # Bigpig's own body, below the bounce's top, within the Bigpig's reach of its axis.
      for {x, y, z} <- cubigs do
        assert y + h - reach > 2 * WhenCubigsFly.bigpig_height()
        assert y + h + reach < apex
        assert :math.sqrt((x - bx) ** 2 + (z - bz) ** 2) <= WhenCubigsFly.bigpig_range() + 0.5
      end

      # The Golden Cubig: on the axis, out of the Bigpig's bounce, in reach of one from the top tier.
      assert {gx, gz} == {bx, bz}
      assert gy + h - reach > apex
      assert gy + h < List.last(tiers) + h + apex
    end

    test "a Cubig counts 1, the Golden Cubig 3" do
      assert WhenCubigsFly.points(WhenCubigsFly.flying_cubig()) == 1
      assert WhenCubigsFly.points(WhenCubigsFly.golden_cubig()) == 3
    end

    test "the Ice Pond's area is its ice and the ground about its scanner, not the whole plot" do
      plot = PlugChallenges.area(@plot_six_socket)
      pond = PlugChallenges.area(@plot_six_socket, 1966)
      assert Map.delete(pond, :discs) == plot
      assert PlugChallenges.area(@plot_six_socket, 605) == plot

      at = fn dx, dz -> PlugChallenges.place({dx, 0.0, dz}, plot) end

      for {dx, dz, r} <- PlugChallenges.ice() do
        assert PlugChallenges.on_ice?(pond, at.(dx, dz))
        assert PlugChallenges.inside?(pond, at.(dx, dz))
        # Each disc lies on the plot.
        assert PlugChallenges.inside?(plot, at.(dx - r, dz - r))
        assert PlugChallenges.inside?(plot, at.(dx + r, dz + r))
      end

      # The scanner stands on the grass by the ice; the area reaches as far from it as its 5 m use.
      {sx, _, sz} = PlugChallenges.ice_pond_scanner()
      refute PlugChallenges.on_ice?(pond, at.(sx, sz))
      assert PlugChallenges.inside?(pond, at.(sx - 4.9, sz))
      refute PlugChallenges.inside?(pond, at.(sx - 5.5, sz))

      # A corner of the plot, far from the ice: on the plot, out of the pond's area.
      corner = {plot.x_min + 1.0, plot.y, plot.z_min + 1.0}
      assert PlugChallenges.inside?(plot, corner)
      refute PlugChallenges.inside?(pond, corner)
      refute PlugChallenges.on_ice?(pond, corner)
    end

    test "the anomalies appear over the ice, low enough to run into, each at least 8 m from the last" do
      pond = PlugChallenges.area(@plot_six_socket, 1966)
      spots = IceAnomalies.spots(pond)
      assert length(spots) == length(PlugChallenges.ice())

      for {_x, y, _z} = spot <- spots do
        assert PlugChallenges.on_ice?(pond, spot)
        assert y == pond.y + IceAnomalies.light_height()
      end

      # A player on the ice under one reaches it.
      assert IceAnomalies.light_height() < IceAnomalies.anomaly_range()

      all = Enum.to_list(0..(length(spots) - 1))
      assert IceAnomalies.next_spot(spots, nil, & &1) == all

      for last <- all do
        far = IceAnomalies.next_spot(spots, last, & &1)
        assert far != [] and last not in far
        {lx, _, lz} = Enum.at(spots, last)

        for i <- far do
          {x, _, z} = Enum.at(spots, i)
          assert :math.sqrt((x - lx) ** 2 + (z - lz) ** 2) >= IceAnomalies.hop_m()
        end
      end
    end

    test "a Cubig, the Bigpig and an anomaly are touched at their bodies, and on the way through" do
      cubig = FlyingCubig.__script__()
      assert cubig.ids == [WhenCubigsFly.flying_cubig(), WhenCubigsFly.golden_cubig()]
      assert cubig.range == WhenCubigsFly.cubig_range()
      assert cubig.range_height == WhenCubigsFly.cubig_height()
      assert cubig.sweep

      bigpig = Bigpig.__script__()
      assert bigpig.range == WhenCubigsFly.bigpig_range()
      assert bigpig.range_height == WhenCubigsFly.bigpig_height()
      assert bigpig.sweep

      anomaly = IceAnomaly.__script__()
      assert anomaly.range == IceAnomalies.anomaly_range()
      assert anomaly.range_height == 0.0
      assert anomaly.sweep
    end
  end

  describe "the Eldan Excavation, the Lopp Party and the Bone Pit" do
    test "the Eldan Excavation's and the Lopp Party's units stand on a 1x2 plot, the Bone Pit's on a 1x1 plot" do
      wide = PlugChallenges.area(@plot_six_socket)
      square = PlugChallenges.area(@one_by_one_socket)

      assert Enum.sort(for u <- PlugChallenges.layout(1882), do: u.creature_id) ==
               Enum.sort([CrackingTheCode.desk() | CrackingTheCode.units()])

      assert [%{creature_id: 42_280}] = PlugChallenges.layout(1961)

      assert Enum.sort(for u <- PlugChallenges.layout(1701), do: u.creature_id) ==
               Enum.sort([37_881 | ThatsTheSpirit.trappers()])

      for {world, area} <- [{1882, wide}, {1961, wide}, {1701, square}],
          unit <- PlugChallenges.layout(world) do
        assert PlugChallenges.inside?(area, PlugChallenges.place(unit.offset, area)),
               "#{world}: #{inspect(unit)}"
      end

      for offset <- ShinyVindChase.spots(),
          do: assert(PlugChallenges.inside?(wide, PlugChallenges.place(offset, wide)))

      for offset <- ThatsTheSpirit.pit(),
          do: assert(PlugChallenges.inside?(square, PlugChallenges.place(offset, square)))
    end

    test "the Research Desk stands on the deck by the book crates, in reach from the machine" do
      [desk] =
        for u <- PlugChallenges.layout(1882), u.creature_id == CrackingTheCode.desk(), do: u

      [machine] = for u <- PlugChallenges.layout(1882), u.creature_id == 37_741, do: u
      {x, y, z} = desk.offset
      {mx, _my, mz} = machine.offset

      # The crates with books at (-7.66, 11.68): their collision spans about 1 m around that point;
      # the deck's floor is at 1.53.
      d = :math.sqrt((x + 7.66) ** 2 + (z - 11.68) ** 2)
      assert d > 1.0 and d < 2.0
      assert abs(y - 1.53) < 0.1

      # A player at the machine reaches the desk too (both are used within 5 m): the recording's
      # clock reads its full 1:40 with the machine's window already open.
      assert :math.sqrt((x - mx) ** 2 + (z - mz) ** 2) < 4.0
    end

    test "the Spirit Trappers come lit; a dark one is in its model's first state" do
      trappers =
        for u <- PlugChallenges.layout(1701), u.creature_id in ThatsTheSpirit.trappers(), do: u

      assert length(trappers) == 3
      for t <- trappers, do: assert(t.opts == %{stand_state: PlugChallenges.trapper_lit()})

      # StandState State2 (5) and State0 (3): AP_State2_Idle and AP_State0_Idle of the trapper's model.
      assert {PlugChallenges.trapper_lit(), PlugChallenges.trapper_dark()} == {5, 3}
    end

    test "the code goes in rounds: the machine first, then the other three; 3, 2, 1 and 1 points" do
      machine = CrackingTheCode.machine()
      assert [^machine | rest] = CrackingTheCode.round()
      assert Enum.sort(rest) == Enum.sort(CrackingTheCode.units() -- [machine])
      assert CrackingTheCode.round(&Enum.reverse/1) == [machine, 37_743, 37_740, 37_742]

      assert for(u <- [machine, 37_742, 37_740, 37_743], do: CrackingTheCode.points(u)) ==
               [3, 2, 1, 1]

      # The recording's order reached 20 at its eleventh use.
      recorded = [machine, 37_740, 37_742, 37_743, machine, 37_742, 37_740, 37_743, machine]
      assert Enum.sum(for u <- recorded ++ [37_740, 37_742], do: CrackingTheCode.points(u)) == 20
    end

    test "the incense is the invisible man beside the hookah, not in it" do
      assert [%{offset: {x, y, z}, opts: opts}] = PlugChallenges.layout(1961)
      assert opts == %{display_info: PlugChallenges.invisible_display()}
      assert {x, y, z} == PlugChallenges.incense_spot()
      assert y == 0.0

      # The hookah's collision mesh: x -9.01..-5.29, z -23.64..-20.11 (the cell's prop).
      refute x >= -9.01 and x <= -5.29 and z >= -23.64 and z <= -20.11
      dx = max(max(-9.01 - x, x - -5.29), 0.0)
      dz = max(max(-23.64 - z, z - -20.11), 0.0)
      assert :math.sqrt(dx * dx + dz * dz) <= 1.0
    end

    test "a Shiny Vind is touched at its body, and on the way through" do
      vind = ShinyVind.__script__()
      assert vind.ids == [ShinyVindChase.vind()]
      assert vind.range == ShinyVindChase.vind_range()
      assert vind.range_height == 0.0
      assert vind.sweep
    end

    test "a dragged spirit follows 2 m behind the player, and stays where it is when it is that close" do
      assert ThatsTheSpirit.follow_point({0.0, 1.0, 0.0}, {10.0, -4.0, 0.0}) == {2.0, 1.0, 0.0}
      assert ThatsTheSpirit.follow_point({0.0, 1.0, 0.0}, {0.0, 1.0, -6.0}) == {0.0, 1.0, -2.0}
      assert ThatsTheSpirit.follow_point({0.0, 1.0, 0.0}, {2.4, 1.0, 0.0}) == nil

      # A spirit 2 m behind a player who stands within 1.5 m of a trapper is in the trapper's reach.
      assert ThatsTheSpirit.follow_m() + 1.5 <= ThatsTheSpirit.trap_range()
    end

    test "the spirits drift on the pit's floor, the trappers stand on the grass around it" do
      for {_dx, dy, _dz} <- ThatsTheSpirit.pit(), do: assert(dy < -2.5)

      for %{creature_id: id, offset: {x, y, z}} <- PlugChallenges.layout(1701),
          id in ThatsTheSpirit.trappers() do
        assert y >= 0.0
        assert :math.sqrt(x * x + (z - 1.0) ** 2) >= 12.0
      end

      assert ThatsTheSpirit.spirit_count() <= length(ThatsTheSpirit.pit())
    end
  end

  describe "the Garbage Dump" do
    test "its six usable piles stand on a 1x2 plot, and each throws its diver onto the plot by its treasure" do
      wide = PlugChallenges.area(@plot_six_socket)
      layout = PlugChallenges.layout(1963)

      assert Enum.sort(for u <- layout, do: u.creature_id) ==
               Enum.sort(Map.keys(DumpDiving.piles()))

      for %{creature_id: id, offset: {px, _py, pz} = offset} <- layout do
        %{landing: {lx, ly, lz} = landing, lies: {tx, ty, tz} = lies} = DumpDiving.pile(id)
        assert PlugChallenges.inside?(wide, PlugChallenges.place(offset, wide))
        assert PlugChallenges.inside?(wide, PlugChallenges.place(landing, wide))
        assert PlugChallenges.inside?(wide, PlugChallenges.place(lies, wide))

        # On the grass at the mound's foot, outward from the pile, the treasure beside the landing.
        assert ly == -2.12 and ty == -2.12
        assert :math.sqrt(lx * lx + lz * lz) > :math.sqrt(px * px + pz * pz)
        apart = :math.sqrt((lx - tx) ** 2 + (lz - tz) ** 2)
        assert apart >= 1.5 and apart <= 3.0
      end
    end

    test "the higher the pile, the harder its minigame and the bigger its treasure" do
      by_height =
        PlugChallenges.layout(1963)
        |> Enum.sort_by(fn %{offset: {_, y, _}} -> y end)
        |> Enum.map(&DumpDiving.pile(&1.creature_id))

      points = Enum.map(by_height, &DumpDiving.points(&1.treasure))
      assert points == Enum.sort(points)
      assert List.last(points) == 10 and hd(points) == 1

      # Search for Treasure: Low, Med, High and Highest (ClientSideInteraction 623, 625, 626, 627).
      searches = Enum.map(by_height, & &1.search)
      assert searches == Enum.sort(searches)
      assert {hd(searches), List.last(searches)} == {42_745, 42_784}
    end

    test "a find counts by its size: Massive 10, Large 7, normal 2, Small 1, a Stinky monster 1" do
      assert Enum.map(DumpDiving.treasures(), &DumpDiving.points/1) == [1, 2, 7, 10]
      for id <- DumpDiving.stinkies(), do: assert(DumpDiving.points(id) == 1)
      assert DumpDiving.points(42_276) == 0
    end
  end

  describe "the Flying Saucer" do
    alias InterceptTheIkthians, as: Ik

    test "its controller stands at the centre of the pen, on a 1x1 plot" do
      area = PlugChallenges.area(@one_by_one_socket)
      assert [%{creature_id: 51_066, offset: {0.0, 0.0, 0.0}}] = PlugChallenges.layout(1951)

      for offset <- Ik.spots(),
          do: assert(PlugChallenges.inside?(area, PlugChallenges.place(offset, area)))
    end

    test "the animals stand inside the fences, each beam apart from the others" do
      # The ring of rope fences is about 12 m from the centre; a released animal lands 3 m further out.
      {_ms, away} = Ik.drop()

      for {x, 0.0, z} <- Ik.spots(), do: assert(:math.sqrt(x * x + z * z) + away < 11.5)

      for {a, i} <- Enum.with_index(Ik.spots()), {b, j} <- Enum.with_index(Ik.spots()), i < j do
        {ax, _, az} = a
        {bx, _, bz} = b
        assert :math.sqrt((ax - bx) ** 2 + (az - bz) ** 2) > 2 * Ik.beam_radius()
      end

      assert Ik.herd() < length(Ik.spots())
    end

    test "a Jabbit is released by one break, a Cubig by two, a Roan by three" do
      assert Enum.map([42_306, 42_308, 42_310], &Ik.breaks/1) == [1, 2, 3]
      assert MapSet.new(1..200, fn _ -> Ik.pick() end) == MapSet.new(Ik.animals())
    end

    test "an animal rises to below its saucer, and is lost about 15 s after its beam came" do
      slot = %{lift_at: 10_000, top: 6.0}
      assert Ik.height(slot, 9_000) == 0.0
      assert_in_delta Ik.height(slot, 12_000), 2 * Ik.rise_speed(), 0.001
      assert Ik.height(slot, 60_000) == 6.0

      {_low, high} = Ik.ship_height()
      lost = Ik.lift_ms() + (high - Ik.lost_below()) / Ik.rise_speed() * 1000
      assert lost > 12_000 and lost < 16_000
    end

    test "a player breaks a beam in the air at the animal, not on the ground, above it or beside the beam" do
      spot = {100.0, 50.0, 200.0}
      slot = %{phase: :abducted, beam_at: 1_000, lift_at: 2_500, top: 6.0}
      # At 4.5 s the animal is 1.1 m up.
      now = 4_500

      assert Ik.in_beam(slot, {100.5, 51.2, 200.0}, spot, now) == :air
      assert Ik.in_beam(slot, {100.0, 52.9, 200.0}, spot, now) == :air
      assert Ik.in_beam(slot, {100.0, 50.0, 200.0}, spot, now) == :ground
      assert Ik.in_beam(slot, {100.0, 54.0, 200.0}, spot, now) == :ground
      assert Ik.in_beam(slot, {102.0, 51.2, 200.0}, spot, now) == nil

      # Before its beam is down, the saucer only warps in; while the beam comes down, a player under
      # it is in it but breaks nothing.
      assert Ik.in_beam(slot, {100.0, 51.2, 200.0}, spot, 900) == nil
      assert Ik.in_beam(slot, {100.0, 51.2, 200.0}, spot, 1_200) == :ground
      assert Ik.in_beam(%{slot | phase: :grazing}, {100.0, 51.2, 200.0}, spot, now) == nil
    end

    test "a player breaks a beam on coming in, and again a second later while staying in" do
      inside = MapSet.new([1_007])
      assert Ik.breakers([1_007], MapSet.new(), %{}, nil, 5_000) == [1_007]
      assert Ik.breakers([1_007], inside, %{1_007 => 5_000}, 5_000, 5_700) == []
      assert Ik.breakers([1_007], inside, %{1_007 => 5_000}, 5_000, 6_000) == [1_007]

      # Out and in again: at once, but not within the beam's least gap.
      assert Ik.breakers([1_007], MapSet.new(), %{1_007 => 5_000}, 5_000, 5_600) == [1_007]
      assert Ik.breakers([1_007], MapSet.new(), %{1_007 => 5_000}, 5_000, 5_300) == []

      # Two players: one break a tick.
      assert Ik.breakers([1_007, 1_008], MapSet.new(), %{}, nil, 5_000) == [1_007]
    end
  end

  describe "the Medical Station" do
    test "its five beds stand on a 1x1 plot, the three of the ward side by side" do
      area = PlugChallenges.area(@one_by_one_socket)
      beds = PlugChallenges.layout(1755)

      assert Enum.sort(for b <- beds, do: b.creature_id) == Enum.to_list(56_195..56_199)

      for bed <- beds,
          do:
            assert(
              PlugChallenges.inside?(area, PlugChallenges.place(bed.offset, area)),
              inspect(bed)
            )

      # The ward of three: the stretchers' mattresses about 2.75 m apart along z, facing west.
      ward = for %{offset: {x, _, z}, yaw: yaw} <- beds, x > 4.0, do: {z, yaw}
      assert length(ward) == 3

      for {{z1, _}, {z2, _}} <- Enum.zip(Enum.sort(ward), tl(Enum.sort(ward))),
          do: assert(abs(z2 - z1 - 2.75) < 0.3)

      for {_, yaw} <- ward, do: assert_in_delta(yaw, -:math.pi() / 2, 0.01)
    end

    test "a bed takes a Lightly Wounded Patient half of the time, a Seriously or Critically Wounded one a quarter each" do
      assert Medic.kinds() == [{56_192, 2}, {56_193, 1}, {56_194, 1}]
      assert Enum.map(0..3, &Medic.pick/1) == [56_192, 56_192, 56_193, 56_194]
      assert MapSet.new(1..200, fn _ -> Medic.pick() end) == MapSet.new(Medic.patients())
    end

    test "each patient has its own lines and lies on its bed, the seriously wounded one sitting" do
      for kind <- Medic.patients() do
        %{pain: pain, dying: [_], thanks: thanks} = Patient.lines(kind)
        assert length(pain) == 5 and length(thanks) >= 5
      end

      assert Enum.map(Medic.patients(), &Patient.pose/1) == [2, 1, 2]

      # A critically wounded patient perishes first: 22 s in the recording.
      assert Patient.lifetime_ms(56_194) == 22_000
      assert Patient.lifetime_ms(56_194) < Patient.lifetime_ms(56_193)
      assert Patient.lifetime_ms(56_193) < Patient.lifetime_ms(56_192)
    end
  end

  describe "the Protostar Hazard Training Course" do
    test "its console and grav lift stand on the ground by the platform, outside the challenge's area, the platform's floor" do
      plot = PlugChallenges.area(@plot_six_socket)
      area = PlugChallenges.area(@plot_six_socket, 1970)
      layout = PlugChallenges.layout(1970)

      assert Enum.sort(for u <- layout, do: u.creature_id) == [46_991, 47_070]

      for %{offset: {_, dy, _} = offset} <- layout do
        assert dy == 0.0
        assert PlugChallenges.inside?(plot, PlugChallenges.place(offset, plot))
        refute PlugChallenges.inside?(area, PlugChallenges.place(offset, area))
      end

      # On the platform: the pad, the lift's landing, the end squares' edges and their far ends.
      for offset <- [
            EvasiveManeuvers.pad(),
            EvasiveManeuvers.landing(),
            EvasiveManeuvers.north_edge(),
            EvasiveManeuvers.south_edge(),
            {-1.25, 12.7, -26.5},
            {-1.25, 12.7, 26.0},
            {-13.0, 12.7, -1.0},
            {10.5, 12.7, -1.0}
          ],
          do: assert(PlugChallenges.inside?(area, PlugChallenges.place(offset, area)))

      # Under the pad, beside an end square, and below the floor.
      for offset <- [
            {-1.2, 0.0, -1.1},
            {-1.2, 9.0, -1.1},
            {12.0, 12.7, 20.0},
            {-14.0, 12.7, -22.0}
          ],
          do: refute(PlugChallenges.inside?(area, PlugChallenges.place(offset, area)))

      assert PlugChallenges.inside?(area, PlugChallenges.place({-1.2, 11.0, -1.1}, area))

      # Where the run ends, beside the console: the plot, not the platform.
      ground = PlugChallenges.place(EvasiveManeuvers.ground(), area)
      assert PlugChallenges.inside?(plot, ground)
      refute PlugChallenges.inside?(area, ground)
    end

    test "the side casters face out of the octagon, and their bars' 3x3 cells, 13.9 m ahead and 6.75 m aside, are on the platform" do
      area = PlugChallenges.area(@plot_six_socket, 1970)
      {cx, _, cz} = PlugChallenges.place(EvasiveManeuvers.pad(), area)

      for {edge, yaw} <- [
            {EvasiveManeuvers.north_edge(), EvasiveManeuvers.north_yaw()},
            {EvasiveManeuvers.south_edge(), EvasiveManeuvers.south_yaw()}
          ] do
        at = PlugChallenges.place(edge, area)
        {ax, _, az} = BezgelorWorld.Scripts.BossKit.offset(at, yaw, 0, 7.0)
        {ex, _, ez} = at

        assert :math.sqrt((ax - cx) ** 2 + (az - cz) ** 2) >
                 :math.sqrt((ex - cx) ** 2 + (ez - cz) ** 2) + 6.0

        for ahead <- [0.5, 7.0, 13.9], aside <- [-6.75, 0.0, 6.75] do
          point = BezgelorWorld.Scripts.BossKit.offset(at, yaw, aside, ahead)

          assert PlugChallenges.inside?(area, point),
                 "#{inspect(edge)}: #{ahead} ahead, #{aside} aside"
        end
      end
    end

    test "the sequence: a 15 s countdown, the start, steps in order, the end at 190 s and the way down after" do
      timeline = EvasiveManeuvers.timeline()
      times = Enum.map(timeline, &elem(&1, 0))
      assert times == Enum.sort(times)
      assert hd(times) == -EvasiveManeuvers.lead_ms()
      assert {0, :begin} in timeline
      assert {EvasiveManeuvers.end_ms(), :complete} in timeline
      assert [{_, :down}] = Enum.filter(timeline, &match?({_, :down}, &1))
      assert List.last(times) > EvasiveManeuvers.end_ms()

      says = for {at, {:say, text}} <- timeline, do: {at, text}
      assert says == Enum.zip([-15_000, -10_000, -5_000], EvasiveManeuvers.countdown())
      assert EvasiveManeuvers.limit() == 7
    end

    test "a prism laser moves 5 to 5.5 m a step and stays within 9 m of the pad; the orbs spiral out to 9 m and back" do
      {_, far} = EvasiveManeuvers.prism_radius()

      for _ <- 1..500 do
        a = :rand.uniform() * 2 * :math.pi()
        r = 3.0 + 6.0 * :rand.uniform()
        {x, z} = {r * :math.cos(a), r * :math.sin(a)}
        {nx, nz} = EvasiveManeuvers.prism_next({x, z})
        assert :math.sqrt(nx * nx + nz * nz) <= far + 1.0e-9
      end

      radii = Enum.map(EvasiveManeuvers.spiral(), &elem(&1, 0))
      assert hd(radii) == 4.0 and Enum.max(radii) == 9.0 and List.last(radii) == 4.0
    end
  end

  describe "the Spooky Graveyard, the Anti-Air Defense Tower and the Webbed Wood" do
    test "the graveyard's patches of dirt lie on its plot, clear of the crypt and the gravestones, more of them than are out at once" do
      area = PlugChallenges.area(@plot_six_socket)
      units = for u <- PlugChallenges.layout(1965), do: u.offset
      assert length(units) == 5
      assert length(HeartAndSouls.digs()) > HeartAndSouls.dig_count()

      for {dx, _, dz} = dig <- HeartAndSouls.digs() do
        assert PlugChallenges.inside?(area, PlugChallenges.place(dig, area))

        for {ux, _, uz} <- units,
            do:
              assert(:math.sqrt((dx - ux) ** 2 + (dz - uz) ** 2) >= 2.0, inspect({dig, {ux, uz}}))
      end
    end

    test "each spirit wants its own item and turns down each of the others with a line of its own" do
      spirits = HeartAndSouls.spirits()
      assert map_size(spirits) == 4
      assert Enum.sort(for {_, s} <- spirits, do: s.wants) == Enum.sort(HeartAndSouls.items())

      for {kind, s} <- spirits do
        assert Enum.sort(Map.keys(s.refusals)) == Enum.sort(HeartAndSouls.items() -- [s.wants]),
               "#{kind}"

        assert length(s.requests) == 3
      end

      lines =
        for {_, s} <- spirits,
            line <- s.requests ++ [s.thanks, s.cry] ++ Map.values(s.refusals),
            do: line

      assert length(lines) == length(Enum.uniq(lines))
    end

    test "a dig brings up at most two wrong items, each a different one and never the wanted one, then the right one or a Lost Soul" do
      rolls = for a <- 0..20, b <- 0..20, do: {a / 20.5, b / 20.5}

      for {kind, %{wants: wants}} <- HeartAndSouls.spirits() do
        for wrong <- [[], [hd(HeartAndSouls.items() -- [wants])]], roll <- rolls do
          case HeartAndSouls.outcome(kind, wrong, roll) do
            {:wrong, item} ->
              assert item != wants and item not in wrong and item in HeartAndSouls.items()

            other ->
              assert other in [:right, :hostile]
          end
        end

        two = Enum.take(HeartAndSouls.items() -- [wants], 2)
        for roll <- rolls, do: refute(match?({:wrong, _}, HeartAndSouls.outcome(kind, two, roll)))

        # Past the wrong items: a Lost Soul one time in four, else the right item.
        assert HeartAndSouls.outcome(kind, two, {0.0, 0.1}) == :hostile
        assert HeartAndSouls.outcome(kind, two, {0.0, 0.3}) == :right
        assert HeartAndSouls.outcome(kind, [], {0.9, 0.1}) == :hostile
        assert HeartAndSouls.outcome(kind, [], {0.9, 0.9}) == :right
        assert match?({:wrong, _}, HeartAndSouls.outcome(kind, [], {0.1, 0.9}))
      end
    end

    test "the next spirit is never of the kind just laid to rest, and any of the other three can come" do
      kinds = Map.keys(HeartAndSouls.spirits())

      for last <- [nil | kinds] do
        seen = MapSet.new(for _ <- 1..200, do: HeartAndSouls.next_kind(last))
        refute MapSet.member?(seen, last)
        assert MapSet.size(seen) == if(last, do: 3, else: 4)
      end
    end

    test "a spirit follows a player to a few metres behind them, and stays put when it is that near" do
      player = {10.0, 2.0, 10.0}
      assert HeartAndSouls.follow_point(player, {11.0, 0.0, 11.0}) == nil

      {x, y, z} = HeartAndSouls.follow_point(player, {10.0, 0.0, 30.0})
      assert y == 2.0 and x == 10.0
      assert_in_delta z - 10.0, HeartAndSouls.follow_m(), 1.0e-9
    end

    test "the Lost Souls, Anachronondax and her Brood come at the player's level, held within their rows' ranges" do
      for f <- [&HeartAndSouls.level_in/2, &Eggbeater.level_in/2] do
        assert f.(20, 6..50) == 20
        assert f.(3, 6..50) == 6
        assert f.(60, 6..50) == 50
        assert f.(nil, 6..50) == 6
      end

      assert Eggbeater.level_in(60, Eggbeater.levels()) == 60
    end

    test "the tower's pad is at its foot and the Teleport Destination in the middle of the platform, above it; the launchers on its rim" do
      area = PlugChallenges.area(@one_by_one_socket)
      units = PlugChallenges.layout(1767)

      for unit <- units,
          do: assert(PlugChallenges.inside?(area, PlugChallenges.place(unit.offset, area)))

      [{_, py, _} = pad] =
        for u <- units, u.creature_id == SteamgliderFlurry.teleporter(), do: u.offset

      [{_, ty, _} = top] =
        for u <- units, u.creature_id == SteamgliderFlurry.destination(), do: u.offset

      launchers = for u <- units, u.creature_id == SteamgliderFlurry.launcher(), do: u.offset

      assert length(launchers) == 2
      assert {elem(pad, 0), elem(pad, 2)} == {elem(top, 0), elem(top, 2)}
      assert ty - py > 25.0
      for {_, ly, _} <- launchers, do: assert(abs(ly - ty) < 0.5)
    end

    test "the Ivory Gliders fly their packs' circles round the tower, a lap's pose closing on itself at the gliders' speed" do
      {ax, az} = {0.79, -0.35}
      area = PlugChallenges.area(@one_by_one_socket)
      {cx, gy, cz} = PlugChallenges.place({0.0, 0.0, 0.0}, area)
      slots = SteamgliderFlurry.ivory_slots()
      assert length(slots) == length(SteamgliderFlurry.packs()) * SteamgliderFlurry.pack_size()

      for {:ivory, p, i} = slot <- slots, ms <- [0, 1_234, 60_000] do
        {radius, height, _dir} = Enum.at(SteamgliderFlurry.packs(), p)
        {_angle, {x, y, z}} = SteamgliderFlurry.flight(slot, ms)
        assert_in_delta :math.sqrt((x - ax) ** 2 + (z - az) ** 2), radius, 1.0e-9
        assert y == height + Enum.at(SteamgliderFlurry.heights(), i)
      end

      for {:ivory, p, _} = slot <- slots do
        {radius, _height, _dir} = Enum.at(SteamgliderFlurry.packs(), p)
        {angle, _} = SteamgliderFlurry.flight(slot, 5_000)
        lap = SteamgliderFlurry.lap(slot, angle, area)

        assert length(lap) == SteamgliderFlurry.lap_points() + 1
        times = Enum.map(lap, &elem(&1, 0))
        assert hd(times) == 0 and List.last(times) == SteamgliderFlurry.lap_ms(slot)
        assert times == Enum.sort(times)

        {_, first, _} = hd(lap)
        {_, last, _} = List.last(lap)

        for {a, b} <- Enum.zip(Tuple.to_list(first), Tuple.to_list(last)),
            do: assert_in_delta(a, b, 1.0e-6)

        for {_, {x, y, z}, _} <- lap do
          assert_in_delta :math.sqrt((x - cx - ax) ** 2 + (z - cz - az) ** 2), radius, 1.0e-6
          assert y > gy + 10.0
        end

        # The pose's polygon is a little shorter than the circle: its pace is the gliders' speed or a little less.
        length =
          lap
          |> Enum.map(&elem(&1, 1))
          |> Enum.chunk_every(2, 1, :discard)
          |> Enum.map(fn [a, b] -> dist(a, b) end)
          |> Enum.sum()

        pace = length / (SteamgliderFlurry.lap_ms(slot) / 1000)
        assert pace <= SteamgliderFlurry.speed() and pace > 0.95 * SteamgliderFlurry.speed()
      end

      # The packs start a third of a turn apart, the gliders of a pack a few metres behind each other.
      {a0, _} = SteamgliderFlurry.flight({:ivory, 0, 0}, 0)
      {a1, _} = SteamgliderFlurry.flight({:ivory, 0, 1}, 0)
      {radius, _, _} = hd(SteamgliderFlurry.packs())
      assert_in_delta abs(a1 - a0) * radius, SteamgliderFlurry.spacing(), 1.0e-9
    end
  end

  describe "Shardspire Canyon, the Magma Flow and the Strain Maw" do
    test "the ten fires burn on a 1x2 plot, apart from each other and from the lava's middle" do
      area = PlugChallenges.area(@plot_six_socket)
      spots = Map.values(StompingGrounds.spots())
      assert length(spots) == 10

      for {x, _, z} = spot <- spots do
        assert PlugChallenges.inside?(area, PlugChallenges.place(spot, area))
        assert abs(x) >= 5.0

        for {ox, _, oz} = other <- spots, other != spot do
          assert :math.sqrt((x - ox) ** 2 + (z - oz) ** 2) >= 5.0, inspect({spot, other})
        end
      end
    end

    test "the elemental lights the fire that is out longest, not before its time, one at a time" do
      wait = StompingGrounds.out_ms()
      gap = StompingGrounds.light_ms()
      out = %{49_056 => 1_000, 49_078 => 500, 49_079 => 4_000}

      assert StompingGrounds.next_fire(%{}, nil, 100_000) == nil
      assert StompingGrounds.next_fire(out, nil, 499 + wait) == nil
      assert StompingGrounds.next_fire(out, nil, 500 + wait) == 49_078
      assert StompingGrounds.next_fire(out, nil, 60_000) == 49_078
      assert StompingGrounds.next_fire(out, 60_000 - gap + 1, 60_000) == nil
      assert StompingGrounds.next_fire(out, 60_000 - gap, 60_000) == 49_078
      # (the script clock is monotonic and may be below zero)
      assert StompingGrounds.next_fire(%{49_056 => -90_000}, nil, -90_000 + wait) == 49_056
    end

    test "a Primal Blaze comes at the player's level, held within its row's 15 to 50" do
      for {level, held} <- [{1, 15}, {15, 15}, {30, 30}, {50, 50}, {60, 50}, {nil, 15}] do
        assert StompingGrounds.blaze_level(level) == held
        assert held in StompingGrounds.blaze_levels()
      end
    end

    test "the box stands on the grass outside the maw's rim, on a 1x1 plot with the jabbits' ring" do
      area = PlugChallenges.area(@one_by_one_socket)
      units = PlugChallenges.layout(3036)
      [{mx, my, mz}] = for u <- units, u.creature_id == GiveEmTheBoot.maw(), do: u.offset
      [{bx, by, bz}] = for u <- units, u.creature_id == GiveEmTheBoot.box(), do: u.offset
      assert my < -4.0 and by > 0.0
      assert :math.sqrt((bx - mx) ** 2 + (bz - mz) ** 2) > GiveEmTheBoot.clear_m()

      {near, far} = GiveEmTheBoot.ring()

      assert near > GiveEmTheBoot.clear_m() and
               GiveEmTheBoot.clear_m() > GiveEmTheBoot.swallow_m()

      for k <- 0..15, a = k * :math.pi() / 8 do
        at = {mx + far * :math.cos(a), 0.2, mz + far * :math.sin(a)}
        assert PlugChallenges.inside?(area, PlugChallenges.place(at, area))
      end
    end

    test "a jabbit gets to every place round the maw without crossing the pit" do
      {near, far} = GiveEmTheBoot.ring()

      point = fn k, r ->
        {r * :math.cos(k * :math.pi() / 8), r * :math.sin(k * :math.pi() / 8)}
      end

      for a <- 0..15, b <- 0..15, r <- [near, far], to_r <- [near, far] do
        {from, to} = {point.(a, r), point.(b, to_r)}

        legs =
          Enum.reduce_while(1..8, [from], fn _, [at | _] = legs ->
            next = GiveEmTheBoot.step_toward(at, to)
            if flat(next, to) < 0.01, do: {:halt, [next | legs]}, else: {:cont, [next | legs]}
          end)

        assert flat(hd(legs), to) < 0.01, "#{inspect({from, to})}: #{inspect(legs)}"

        for [p, q] <- Enum.chunk_every(legs, 2, 1, :discard), t <- 0..10 do
          {{px, pz}, {qx, qz}} = {p, q}
          x = px + (qx - px) * t / 10
          z = pz + (qz - pz) * t / 10

          assert :math.sqrt(x * x + z * z) > GiveEmTheBoot.swallow_m() + 1.5,
                 "#{inspect({p, q})} crosses the pit"
        end
      end
    end
  end

  describe "the Osun Foundry and the Protostar Snowfield" do
    alias BezgelorWorld.Scripts.Housing.{MakingItSnow, TowerDefender}

    test "the book, the portals and the whole way up are on a 1x2 plot, and every way ends at the endpoint" do
      area = PlugChallenges.area(@plot_six_socket)
      units = PlugChallenges.layout(1909)
      assert [%{offset: top}] = Enum.filter(units, &(&1.creature_id == TowerDefender.endpoint()))
      assert [%{offset: book}] = Enum.filter(units, &(&1.creature_id == TowerDefender.book()))
      assert PlugChallenges.inside?(area, PlugChallenges.place(book, area))
      assert map_size(TowerDefender.portals()) == 3

      for {name, portal} <- TowerDefender.portals() do
        way = TowerDefender.way(name)
        assert hd(way) == portal and List.last(way) == top, inspect(name)

        for at <- way,
            do: assert(PlugChallenges.inside?(area, PlugChallenges.place(at, area)), inspect(at))

        # (its ramps are walkable: no leg climbs steeper than 45 degrees)
        for [{ax, ay, az}, {bx, by, bz}] <- Enum.chunk_every(way, 2, 1, :discard),
            do: assert(abs(by - ay) <= flat({ax, az}, {bx, bz}), inspect({name, {ax, ay, az}}))
      end
    end

    test "what is left of a way and what is walked of it add up to its length" do
      way = TowerDefender.way(:north_west)
      length = TowerDefender.length_of(way)
      assert TowerDefender.ahead(way, 0.0) == tl(way)

      for done <- [0.0, 1.0, 25.0, 40.0, length - 0.1] do
        [next | _] = ahead = TowerDefender.ahead(way, done)
        walked = way |> Enum.take(length(way) - length(ahead) + 1) |> TowerDefender.length_of()
        [from | _] = way |> Enum.drop(length(way) - length(ahead) - 1)
        assert walked > done and walked - dist(from, next) <= done, inspect(done)
      end

      assert TowerDefender.ahead(way, length + 1.0) == []
    end

    test "the challenge's five waves: four counted by the clock, the fifth by its end" do
      assert length(TowerDefender.steps()) == 4

      # 3:24, 2:39, 1:54 and 1:09 left of 4:15.
      assert for(ms <- TowerDefender.steps(), do: 255 - div(ms, 1000)) == [204, 159, 114, 69]

      assert for(
               ms <- [0, 50_999, 51_000, 95_999, 96_000, 254_000],
               do: TowerDefender.waves_over(ms)
             ) == [0, 0, 1, 1, 2, 4]
    end

    test "every wave sends Osun of the challenge, the Hammerlords from the end of the second, the last with half a minute left" do
      [acolyte, hammerlord, warhound] = TowerDefender.osun()
      spawns = TowerDefender.spawns()
      assert spawns == Enum.sort(spawns)

      assert spawns |> Enum.map(&TowerDefender.waves_over(elem(&1, 0))) |> Enum.uniq() ==
               [0, 1, 2, 3, 4]

      assert [{6_500, :north_west, ^acolyte}, {8_000, :north_west, ^acolyte} | _] = spawns
      assert Enum.find(spawns, &(elem(&1, 2) == hammerlord)) |> elem(0) == 87_000
      assert Enum.any?(spawns, &(elem(&1, 2) == warhound))

      # The recordings: Acolytes with 0:50 left, two Warhounds with 0:41, three Hammerlords with 0:35
      # and a last Warhound with 0:26, so a run is not idle until its clock ends.
      late = for {at, _, id} <- spawns, at >= 205_000, do: id

      assert Enum.frequencies(late) == %{acolyte => 4, warhound => 3, hammerlord => 3}
      assert {229_000, :north_west, ^warhound} = List.last(spawns)

      # Those of the waves before could all reach the top.
      for {at, portal, id} <- spawns, at < 205_000 do
        walk = TowerDefender.length_of(TowerDefender.way(portal)) / TowerDefender.speed(id)
        assert at + walk * 1000 < 255_000, inspect({at, portal, id})
      end
    end

    test "the snowfield's units, piles, ball and rounds are on a 1x1 plot, the piles in heaps clear of the ball" do
      area = PlugChallenges.area(@one_by_one_socket)
      units = PlugChallenges.layout(3238)

      assert Enum.map(units, & &1.creature_id) |> Enum.sort() ==
               [MakingItSnow.detonator(), MakingItSnow.translocator()]

      {bx, _, bz} = ball = MakingItSnow.ball_spot()
      piles = MakingItSnow.piles()
      assert MakingItSnow.full() == 10

      for at <-
            [ball | piles] ++ Enum.map(units, & &1.offset) ++ List.flatten(MakingItSnow.rounds()),
          do: assert(PlugChallenges.inside?(area, PlugChallenges.place(at, area)), inspect(at))

      # (a full ball is about 3 m across its middle to its rim)
      for {x, _, z} <- piles, do: assert(flat({x, z}, {bx, bz}) > 6.0)

      # Three piles to a heap, near enough for one Vacuum Snow.
      for heap <- Enum.chunk_every(piles, 3), a <- heap, b <- heap, do: assert(dist(a, b) < 2.5)
      assert length(piles) == 12
    end
  end

  describe "the Blasted Landscape and the Trench Battlefields" do
    alias BezgelorWorld.Scripts.Housing.{BlastedLandscape, TrenchBattlefield, TrenchInvader}

    test "the beacons share one spot, and the invaders arrive on a 1x2 plot, apart from each other" do
      area = PlugChallenges.area(@plot_six_socket)
      assert [%{offset: at}, %{offset: at}] = units = PlugChallenges.layout(1921)
      assert Enum.map(units, & &1.creature_id) == BlastedLandscape.beacons()
      spots = BlastedLandscape.spots()

      for spot <- [at | spots],
          do: assert(PlugChallenges.inside?(area, PlugChallenges.place(spot, area)))

      for a <- spots, b <- spots, a != b, do: assert(dist(a, b) > 3.0)

      for beacon <- BlastedLandscape.beacons(),
          wave <- BlastedLandscape.waves(beacon),
          do: assert(length(wave) <= length(spots))
    end

    test "a control, three turrets, every way and both explosives are on a 1x2 plot; a way passes its turret and ends in the trench" do
      area = PlugChallenges.area(@plot_six_socket)

      for {world, control} <- [{1973, 42_357}, {1949, 47_122}] do
        units = PlugChallenges.layout(world)
        assert [%{offset: {px, _, pz}}] = Enum.filter(units, &(&1.creature_id == control))

        # The Dominion cannon's base is a dome 2.2 m wide each way round here: the panel is outside it.
        if world == 1973, do: assert(flat({px, pz}, {-11.25, 22.5}) > 2.2)
        turrets = TrenchBattlefield.turrets(control)

        # The cell draws the guns: what a player uses is invisible, on top of each, and so is what shoots, at
        # its muzzle, one to two metres to the north.
        uses = Enum.filter(units, &(&1.creature_id == TrenchBattlefield.turret(control)))
        shoot = Enum.filter(units, &(&1.creature_id == TrenchBattlefield.muzzle()))
        muzzles = TrenchBattlefield.muzzles(control)

        for u <- uses ++ shoot,
            do: assert(u.opts == %{display_info: PlugChallenges.invisible_display()})

        assert Enum.sort(Enum.map(uses, & &1.offset)) == Enum.sort(Map.values(turrets))

        assert Enum.sort(Enum.map(shoot, & &1.offset)) ==
                 Enum.sort(for({_, {at, _}} <- muzzles, do: at))

        for {n, {{mx, _, mz}, yaw}} <- muzzles do
          {x, _, z} = turrets[n]
          assert flat({x, z}, {mx, mz}) > 1.0 and mz < z, inspect({control, n})
          assert flat({x, z}, {mx, mz}) < 2.0, inspect({control, n})
          # (the Dominion gun has its barrels to either side)
          assert_in_delta BezgelorCore.Telegraph.angle_to({x, 0.0, z}, {mx, 0.0, mz}), yaw, 0.6
          assert :math.cos(yaw) > 0.9, inspect({control, n})
        end

        for {n, {tx, _, tz}} <- turrets do
          out = TrenchBattlefield.way(control, n, :turret)
          on = TrenchBattlefield.way(control, n, :trench)
          {x, _, z} = List.last(out)
          assert flat({x, z}, {tx, tz}) < 5.0, inspect({control, n})
          {_, y, z} = List.last(on)
          assert z >= 13.0 and y < 0.0, inspect({control, n})

          for at <- out ++ on,
              do: assert(PlugChallenges.inside?(area, PlugChallenges.place(at, area)), inspect(at))
        end

        assert [a, b] = for({at, _yaw} <- TrenchBattlefield.explosives(control), do: at)
        assert dist(a, b) > 5.0

        for at <- [a, b],
            do: assert(PlugChallenges.inside?(area, PlugChallenges.place(at, area)))
      end
    end

    test "fifteen invaders can come and be killed before the clock ends, two yetis to a mammodin" do
      last = TrenchBattlefield.first_invader_ms() + 14 * TrenchBattlefield.invader_ms()
      assert last < 300_000 - 60_000
      ids = for n <- 0..14, do: TrenchBattlefield.invader(42_357, n)
      assert Enum.frequencies(ids) == %{42_335 => 10, 42_385 => 5}
    end

    test "each invader has a turret in turn, a mammodin one that is active" do
      assert for(n <- 0..3, do: TrenchBattlefield.goal(42_335, n, [2])) == [1, 2, 3, 1]
      assert TrenchBattlefield.goal(42_385, 0, [2]) == 2
      assert TrenchBattlefield.goal(42_385, 2, []) == 3
    end

    test "what is left of a way is without the points reached" do
      way = [{0.0, 0.0, 0.0}, {0.0, 5.0, 10.0}, {0.0, 0.0, 20.0}]
      assert TrenchInvader.ahead(way, {0.2, 0.0, 0.2}) == tl(way)
      assert TrenchInvader.ahead(way, {0.0, 0.0, 5.0}) == way
      assert TrenchInvader.ahead([List.last(way)], {0.0, 3.0, 19.5}) == []
    end
  end

  describe "the Boxing Gym, the Shade's Pyre, Ice-Shaper's Lair and the Zombie Playground" do
    alias BezgelorWorld.Scripts.Housing.{ClimbingThePyre, IceShapersPrize, SquirgRun, SuperBrawl}

    test "the opponents and the Health Powerup are in the ring, clear of the ropes; P.A.P.P.I. is outside" do
      [%{creature_id: pappi, offset: at}] = PlugChallenges.layout(3093)
      assert pappi == SuperBrawl.pappi()
      refute SuperBrawl.in_ring?(at)

      {cx, _, cz} = SuperBrawl.center()

      for {x, _, z} = spot <- [SuperBrawl.health_spot() | SuperBrawl.spots()] do
        assert SuperBrawl.in_ring?(spot)

        # (the ropes' rectangles, TelegraphDamage 13738 to 13740: 4.5 m to each side of lines 10.5 m from the middle to
        # the sides and 17 m to the far end)
        assert abs(x - cx) < 10.5 - 4.5
        assert z > cz - 17.0 + 4.5
      end

      for a <- SuperBrawl.spots(), b <- SuperBrawl.spots(), a != b, do: assert(dist(a, b) > 2.5)
    end

    test "the climb starts on the pyre's first ledge and ends near its top, on a 1x1 plot" do
      base = ClimbingThePyre.base()
      top = ClimbingThePyre.top()

      assert [%{creature_id: ^base, offset: {_, y0, _}}, %{creature_id: ^top, offset: {_, y1, _}}] =
               units = PlugChallenges.layout(3177)

      # (a player on the ground under the ledge is out of the start's reach)
      assert y0 > 0.0 and y1 - y0 > 70.0

      for %{offset: {x, _, z}, opts: opts} <- units do
        assert abs(x) < 16.0 and abs(z) < 16.0
        assert opts.display_info == PlugChallenges.invisible_display()
      end
    end

    test "the snow's positions are on the plot, apart from each other and from the cyclones" do
      area = PlugChallenges.area(@plot_six_socket)
      positions = IceShapersPrize.positions()

      for at <- positions,
          do: assert(PlugChallenges.inside?(area, PlugChallenges.place(at, area)))

      for a <- positions, b <- positions, a != b, do: assert(dist(a, b) > 3.0)

      for at <- positions,
          %{creature_id: 73_006, offset: cyclone} <- PlugChallenges.layout(3445),
          do: assert(dist(at, cyclone) > 5.5)
    end

    test "each element has its zombie, its aura and its station in a corner of its own; there is a way past every hazard" do
      elements = SquirgRun.elements()
      assert Enum.sort(Map.keys(elements)) == [:acid, :fire, :lightning, :water]
      assert rem(SquirgRun.zombies(), 4) == 0

      corners = for {_, %{station: {x, _, z}}} <- elements, do: {x > 0, z > 0}
      assert length(Enum.uniq(corners)) == 4

      reach = SquirgRun.hazard_reach()

      for {hx, _, _} = hazard <- SquirgRun.hazards() do
        for {_, %{station: station}} <- elements, do: assert(dist(hazard, station) > reach + 3.0)
        # (the arena is 26 m wide)
        assert max(hx - reach + 12.5, 13.4 - hx - reach) > 5.0
      end

      area = PlugChallenges.area(@plot_six_socket)

      for at <- SquirgRun.gates() ++ SquirgRun.hazards(),
          do: assert(PlugChallenges.inside?(area, PlugChallenges.place(at, area)))
    end
  end

  defp flat({ax, az}, {bx, bz}), do: :math.sqrt((ax - bx) ** 2 + (az - bz) ** 2)

  defp dist({ax, ay, az}, {bx, by, bz}),
    do: :math.sqrt((ax - bx) ** 2 + (ay - by) ** 2 + (az - bz) ** 2)
end
