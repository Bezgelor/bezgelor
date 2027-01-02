defmodule BezgelorWorld.LiveEvents.WinterfestTrialDecorationTest do
  @moduledoc """
  The trial decoration of the two capitals for Winterfest (`designed_live_event_spawns.json`, the
  rows of `events.winterfest.spawns` whose basis is the trial's basis; `docs/design/designed-values.md`,
  "Winterfest trial decorations"). Retail decorated both capitals; the positions are not known, so
  these are our own: a ring of 8 to 25 m round Papa Phineas, on the terrain, clear of every unit, marker
  and walk line of the capital that the client data or the captures give.

  The height and area checks use the terrain files (`BezgelorData.Terrain`, tag `:terrain`) and the
  client's map (`BezgelorData.ZoneMap`, tag `:zone_map`); a clone without them skips those tests. The
  obstacles are the units of the event, the captured and designed units of the world, and the
  WorldLocation2 markers within 60 m of Papa Phineas. The terrain files carry heights only, so walls and
  props of a capital are not seen: that is for a client to check.
  """
  use BezgelorWorld.ScriptCase, async: false

  import Bitwise

  alias BezgelorData.Store
  alias BezgelorWorld.{DesignedSpawns, Faction, LiveEvents}
  alias BezgelorWorld.Zone.{CreatureCombat, Creatures}

  @illium 22
  @thayd 51

  @basis "our own placement; retail decorated the capitals, positions unknown"
  # Illium's rows name their side and its relaxed walk-line clearance in their basis text.
  @basis_prefix "our own placement"
  @tree 68_477
  @garlands [68_538, 68_643]
  @snowman 68_623
  @presents [72_725, 72_726, 72_727, 72_728]
  @emitter 16_544
  @trial_creatures [@tree, @snowman, @emitter | @garlands ++ @presents]
  @per_city 12

  # The Papa Phineas units of each capital (Creature2 68648 Illium, 68652 Thayd).
  @phineas %{@illium => 68_648, @thayd => 68_652}
  @area %{@illium => 2196, @thayd => 4408}

  @ring {8.0, 25.0}
  # Walk-line clearance: 3 m for a giver's line and for Thayd. Illium's other walk lines are relaxed to
  # 1.5 m, the smallest step that fits all 12 of its units on the far side of Papa Phineas (the owner's play
  # results fixed the side; the step was chosen so that no unit stands on a line to a giver).
  @clearance 3.0
  @walk_clearance %{@illium => 1.5, @thayd => 3.0}
  @ground 0.6
  @reach 60.0
  @spacing 6.0

  # Creature2 activationFlags the server reads as a service or a chair: bank 0x1, registrar 0x100, war coin
  # 0x200, stylist 0x1000, guild bank 0x8000, commodities 0x20000, auction 0x40000, chair 0x200000,
  # engraving station 0x400000, CREDD 0x2000000, community registrar 0x4000000, shared bank 0x10000000.
  # 0x80 (the trees, garlands and snowmen carry it) is read by none of them.
  @service_bits 0x1 ||| 0x100 ||| 0x200 ||| 0x1000 ||| 0x8000 ||| 0x20000 ||| 0x40000 |||
                  0x200000 ||| 0x400000 ||| 0x2000000 ||| 0x4000000 ||| 0x10000000

  setup do
    keys = [:live_events, :live_event_calendar_on, :live_event_overrides]
    before = for key <- keys, do: {key, Application.fetch_env(:bezgelor_world, key)}
    Application.put_env(:bezgelor_world, :live_events, [])
    Application.delete_env(:bezgelor_world, :live_event_calendar_on)
    Application.delete_env(:bezgelor_world, :live_event_overrides)

    on_exit(fn ->
      for {key, value} <- before do
        case value do
          {:ok, v} -> Application.put_env(:bezgelor_world, key, v)
          :error -> Application.delete_env(:bezgelor_world, key)
        end
      end
    end)

    :ok
  end

  defp read_data(name) do
    :bezgelor_data
    |> :code.priv_dir()
    |> Path.join("data/" <> name)
    |> File.read!()
    |> Jason.decode!()
  end

  defp xz([x, _y, z]), do: {x, z}

  defp dist({ax, az}, {bx, bz}), do: :math.sqrt((ax - bx) ** 2 + (az - bz) ** 2)

  defp near?(point, center, reach), do: dist(point, center) <= reach

  # Everything the trial is checked against, for one capital. The trial's own rows are kept apart.
  defp context(world) do
    events = read_data("designed_live_event_spawns.json")["events"]

    # Papa Phineas, the middle of it, is the SuperMall's unit (`supermall`); all others are Winterfest's.
    rows =
      Enum.filter(
        events["supermall"]["spawns"],
        &(&1["creature_id"] in Map.values(@phineas))
      ) ++ events["winterfest"]["spawns"]

    event = Enum.filter(rows, &(&1["world_id"] == world))

    center =
      case Enum.find(event, &(&1["creature_id"] == @phineas[world])) do
        nil -> flunk("no Papa Phineas (creature #{@phineas[world]}) in world #{world}")
        row -> xz(row["position"])
      end

    %{
      world: world,
      center: center,
      trial:
        for(
          row <- event,
          trial_basis?(row["basis"]),
          do: %{creature_id: row["creature_id"], at: xz(row["position"]), row: row}
        ),
      event_units:
        for(
          row <- event,
          not trial_basis?(row["basis"]),
          do: %{creature_id: row["creature_id"], at: xz(row["position"]), entity_type: 10}
        ),
      designed: units_of("designed_spawns.json", world),
      scenery: units_of("designed_scenery.json", world),
      captured:
        for(
          zone <- read_data("creature_spawns.json")["zone_spawns"],
          zone["world_id"] == world,
          s <- zone["creature_spawns"],
          do: %{
            creature_id: s["creature_id"],
            at: xz(s["position"]),
            entity_type: s["entity_type"]
          }
        ),
      markers:
        for(row <- Store.get_world_locations_for_world(world), do: {row.position0, row.position2})
    }
  end

  defp units_of(file, world) do
    for s <- read_data(file)["spawns"],
        s["world_id"] == world,
        do: %{
          creature_id: s["creature_id"],
          at: xz(s["position"]),
          entity_type: s["entity_type"],
          role: s["role"]
        }
  end

  # A capital's obstacles: every unit and marker within reach of Papa Phineas, in the horizontal plane.
  defp obstacles(c) do
    units = c.event_units ++ c.designed ++ c.scenery ++ c.captured

    Enum.map(Enum.filter(units, &near?(&1.at, c.center, @reach + 5.0)), & &1.at) ++
      Enum.filter(c.markers, &near?(&1, c.center, @reach + 5.0))
  end

  # Each walk line is tagged :giver (Papa Phineas to a giver: 3 m) or :other (@walk_clearance).
  # The walk lines of a capital: Papa Phineas to each unit within reach, and between the givers within
  # reach of one another (the event's units, the designed units and the captured NPCs, entity type 10).
  # A designed unit that a quest step has a player use (role "activate") is no giver.
  defp walk_lines(c) do
    units = c.event_units ++ c.designed ++ c.scenery ++ c.captured

    designed = Enum.reject(c.designed, &(&1.role == "activate"))

    givers =
      Enum.filter(
        c.event_units ++ designed ++ Enum.filter(c.captured, &(&1.entity_type == 10)),
        &near?(&1.at, c.center, @reach)
      )

    to_phineas =
      for unit <- units,
          near?(unit.at, c.center, @reach),
          do: {if(unit in givers, do: :giver, else: :other), {c.center, unit.at}}

    between =
      for {a, i} <- Enum.with_index(givers),
          {b, j} <- Enum.with_index(givers),
          i < j,
          dist(a.at, b.at) <= @reach,
          do: {:other, {a.at, b.at}}

    to_phineas ++ between
  end

  defp trial_basis?(basis), do: String.starts_with?(basis, @basis_prefix)

  defp seg_dist({px, pz}, {{ax, az}, {bx, bz}}) do
    dx = bx - ax
    dz = bz - az
    len = dx * dx + dz * dz
    t = if len == 0, do: 0.0, else: max(0.0, min(1.0, ((px - ax) * dx + (pz - az) * dz) / len))
    dist({px, pz}, {ax + t * dx, az + t * dz})
  end

  # The trial must be there before any of its places are read: an empty trial would pass every place check.
  defp trial!(c) do
    assert length(c.trial) == @per_city,
           "world #{c.world}: #{length(c.trial)} trial rows, want #{@per_city}"

    c.trial
  end

  describe "the trial's counts" do
    test "each capital has 3 trees, 2 garlands, 2 snowmen, 4 presents and 1 snow emitter" do
      for world <- [@illium, @thayd] do
        counts = Enum.frequencies_by(trial!(context(world)), & &1.creature_id)
        count = fn creature -> Map.get(counts, creature, 0) end

        assert count.(@tree) == 3, "world #{world}: #{count.(@tree)} trees, want 3"
        assert count.(@snowman) == 2, "world #{world}: #{count.(@snowman)} snowmen, want 2"
        assert count.(@emitter) == 1, "world #{world}: #{count.(@emitter)} snow emitters, want 1"

        garlands = Enum.sum(Enum.map(@garlands, count))
        assert garlands in 2..3, "world #{world}: #{garlands} garlands, want 2 or 3"

        presents = Enum.sum(Enum.map(@presents, count))
        assert presents == 4, "world #{world}: #{presents} presents, want 4"
      end
    end

    test "every trial row is a guess, in its capital's area, and names only the trial's creatures" do
      for world <- [@illium, @thayd], %{row: row} <- trial!(context(world)) do
        assert row["provenance"] == "guess"
        assert row["entity_type"] == 0

        assert row["area_id"] == @area[world],
               "world #{world}: area #{row["area_id"]}, want #{@area[world]}"

        assert row["creature_id"] in @trial_creatures,
               "world #{world}: creature #{row["creature_id"]} is not a trial creature"
      end
    end
  end

  describe "the trial's places" do
    test "each unit is 8 to 25 m round Papa Phineas" do
      {lo, hi} = @ring

      for world <- [@illium, @thayd], c = context(world), unit <- trial!(c) do
        d = dist(unit.at, c.center)

        assert d >= lo and d <= hi,
               "creature #{unit.creature_id} in world #{world} at #{inspect(unit.at)} is #{Float.round(d, 2)} m from Papa Phineas, want 8 to 25"
      end
    end

    @tag :terrain
    test "each unit stands on the terrain (within 0.6 m of the height under it)" do
      for world <- [@illium, @thayd], unit <- trial!(context(world)) do
        [x, y, z] = unit.row["position"]

        assert ground = BezgelorData.Terrain.height_at(world, x, z),
               "no terrain under creature #{unit.creature_id} in world #{world} at #{inspect(unit.row["position"])}"

        assert abs(y - ground) <= @ground,
               "creature #{unit.creature_id} in world #{world} stands at #{y}, the ground is #{Float.round(ground, 3)}"
      end
    end

    @tag :zone_map
    test "each unit stands in its capital's area on the client's own map" do
      for world <- [@illium, @thayd], unit <- trial!(context(world)) do
        assert {:ok, area} =
                 BezgelorData.ZoneMap.zone_at(world, List.to_tuple(unit.row["position"]))

        assert area == @area[world],
               "creature #{unit.creature_id} in world #{world} is in area #{area}"
      end
    end

    test "each unit is 3 m or more from every event unit, captured or designed unit and marker of its capital" do
      for world <- [@illium, @thayd], c = context(world), unit <- trial!(c), q <- obstacles(c) do
        d = dist(unit.at, q)

        assert d >= @clearance,
               "creature #{unit.creature_id} in world #{world} at #{inspect(unit.at)} is #{Float.round(d, 2)} m from #{inspect(q)}, want 3 or more"
      end
    end

    test "each unit is 3 m or more off the line from Papa Phineas to each giver, and Illium's walk-line clearance off the others" do
      for world <- [@illium, @thayd],
          c = context(world),
          unit <- trial!(c),
          {kind, line} <- walk_lines(c) do
        need = if kind == :giver, do: @clearance, else: @walk_clearance[world]
        d = seg_dist(unit.at, line)

        assert d >= need,
               "creature #{unit.creature_id} in world #{world} at #{inspect(unit.at)} is #{Float.round(d, 2)} m from the #{kind} walk line #{inspect(line)} (want #{need} m)"
      end
    end

    test "trees and snowmen stand 6 m or more apart, and no two units are within 3 m" do
      for world <- [@illium, @thayd],
          units = trial!(context(world)),
          a <- units,
          b <- units,
          a != b do
        d = dist(a.at, b.at)

        assert d >= @clearance,
               "creatures #{a.creature_id} and #{b.creature_id} in world #{world} are #{Float.round(d, 2)} m apart"

        if a.creature_id == b.creature_id and a.creature_id in [@tree, @snowman] do
          assert d >= @spacing,
                 "two #{a.creature_id} in world #{world} are #{Float.round(d, 2)} m apart, want #{@spacing} or more"
        end
      end
    end

    test "each present stands 3 to 5 m from a tree of its capital" do
      for world <- [@illium, @thayd], units = trial!(context(world)) do
        trees = for u <- units, u.creature_id == @tree, do: u.at

        for u <- units, u.creature_id in @presents do
          nearest = trees |> Enum.map(&dist(&1, u.at)) |> Enum.min()

          assert nearest >= 3.0 and nearest <= 5.0,
                 "present #{u.creature_id} in world #{world} is #{Float.round(nearest, 2)} m from its nearest tree"
        end
      end
    end
  end

  describe "the trial's units" do
    test "no trial creature gives, takes or sells a quest, activates a spell, or has a service bit" do
      for creature <- @trial_creatures do
        assert {:ok, row} = Store.get_creature_full(creature),
               "creature #{creature} has no Creature2 row"

        for i <- 0..3 do
          key = String.to_atom("spell4IdActivate0#{i}")

          assert (Map.get(row, key) || 0) == 0,
                 "creature #{creature} has an activate spell in #{key}"
        end

        for kind <- ["questIdGiven", "questIdReceive"], i <- 0..24 do
          key = String.to_atom("#{kind}#{String.pad_leading(Integer.to_string(i), 2, "0")}")
          assert (Map.get(row, key) || 0) == 0, "creature #{creature} has a quest in #{key}"
        end

        refute match?({:ok, _}, Store.get_vendor_by_creature(creature)),
               "creature #{creature} is in the vendor tables"

        flags = Map.get(row, :activationFlags) || 0

        assert (flags &&& @service_bits) == 0,
               "creature #{creature} has service activation bits #{inspect(flags &&& @service_bits)}"
      end
    end

    # The plug on the district of Papa Phineas brings the client's own decoration, and its props stand
    # where the trial does: while the plug's row is there its trial units are not (`Plugs.place/2`).
    test "the units stand in each capital while winterfest is on, unless the district has its plug, and none while it is off" do
      for plugs? <- [true, false], {world, socket} <- [{@illium, 2293}, {@thayd, 1976}] do
        unless plugs?, do: BezgelorWorld.LivePlugWire.put_rows(%{})
        LiveEvents.override("winterfest", :on)
        plug? = Enum.any?(LiveEvents.plugs(world), &(&1.socket_id == socket))
        want = if plug?, do: 0, else: @per_city
        unless plugs?, do: refute(plug?)
        on = for def <- LiveEvents.spawn_defs(world), def.creature_id in @trial_creatures, do: def

        assert length(on) == want,
               "world #{world}: #{length(on)} trial units while winterfest is on, want #{want}"

        LiveEvents.override("winterfest", :off)

        off =
          for def <- LiveEvents.spawn_defs(world), def.creature_id in @trial_creatures, do: def

        assert off == [], "world #{world}: #{length(off)} trial units stand with winterfest off"
      end

      LiveEvents.override("winterfest", :auto)
    end
  end

  describe "the trial's factions" do
    # The player factions (Dominion 166, Exile 167); 219 is Friendly To All, as the Quantica rows of the same kind are.
    @player_factions [166, 167]

    # The zone's pick with the trial's own faction, against a control. Creature 11441 has attacks, so only its
    # faction decides whom it aggroes. At Dominion's faction 166 it does draw an Exile player's aggro 3 m off
    # (the control: if it does not, the check below proves nothing and this test fails here). With the faction
    # the trial rows carry it draws nobody's. The player stands at the creature's own level: a player four
    # levels above a creature is grey to it and is never aggroed (`CreatureCombat.level_factor/2`), and the
    # creature's level is its Creature2 level, not the spawn definition's `level`.
    test "control: a faction 166 creature with attacks (11441) aggroes a player 3 m off; with the trial's faction it does not" do
      at = {3000.0, 0.0, 3000.0}

      spawn_at = fn faction ->
        def = %{
          creature_id: 11_441,
          position: [3000.0, 0.0, 3000.0],
          entity_type: 0,
          faction1: faction,
          faction2: faction,
          respawn_time_ms: 0
        }

        assert {{:ok, guid}, cs} = Creatures.spawn_dynamic(Creatures.new(@illium), def)
        {guid, cs.creatures[guid]}
      end

      player = fn level, faction ->
        %{
          position: {3003.0, 0.0, 3000.0},
          hit_radius: 1.0,
          faction: faction,
          reputation: %{},
          alive?: true,
          level: level,
          connection: nil,
          stealthed?: false
        }
      end

      {guid, hostile} = spawn_at.(166)
      level = BezgelorWorld.Spell.Unit.aggro_fields(hostile).level

      # `aggro_target/3` answers with the key of the player it picks (here 1), not the creature's guid.
      assert CreatureCombat.aggro_target(hostile, %{1 => player.(level, 167)}, at) == 1,
             "control: the faction 166 creature 11441 (guid #{guid}, level #{level}) does not aggro a faction 167 player of its own level 3 m off, so the trial's nil below would prove nothing"

      trial_factions =
        for world <- [@illium, @thayd],
            %{row: row} <- trial!(context(world)),
            uniq: true,
            do: row["faction1"]

      assert trial_factions != [], "no trial rows"

      for faction <- trial_factions, player_faction <- @player_factions do
        {guid, friendly} = spawn_at.(faction)
        own_level = BezgelorWorld.Spell.Unit.aggro_fields(friendly).level

        assert CreatureCombat.aggro_target(
                 friendly,
                 %{1 => player.(own_level, player_faction)},
                 at
               ) == nil,
               "a faction #{faction} creature 11441 (guid #{guid}) aggroes a faction #{player_faction} player of its level (#{own_level}) 3 m off"
      end
    end

    test "every trial row is Friendly To All (219) on both faction fields, with a respawn of 0" do
      for world <- [@illium, @thayd], %{row: row} <- trial!(context(world)) do
        assert row["faction1"] == 219 and row["faction2"] == 219,
               "creature #{row["creature_id"]} in world #{world}: factions #{row["faction1"]}/#{row["faction2"]}, want 219"

        assert row["respawn_time_ms"] == 0,
               "creature #{row["creature_id"]} in world #{world}: respawn #{row["respawn_time_ms"]}, want 0"
      end
    end

    test "no trial unit is hostile to a player of either faction, under the zone's own data path" do
      for world <- [@illium, @thayd], c = context(world), %{row: row} <- trial!(c) do
        unit = %{faction: row["faction1"]}

        for pf <- @player_factions do
          player = %{type: :player, faction: pf, reputation: %{}}

          refute Faction.units_hostile?(player, unit),
                 "creature #{row["creature_id"]} in world #{world} is hostile to faction #{pf}"
        end
      end
    end

    test "a player of either faction 3 m from each trial unit draws no aggro from it (the zone's pick)" do
      for world <- [@illium, @thayd] do
        c = context(world)

        defs =
          DesignedSpawns.parse(%{"spawns" => Enum.map(trial!(c), & &1.row)}) |> Map.fetch!(world)

        {cs, guids} =
          Enum.reduce(defs, {Creatures.new(world), []}, fn def, {cs, acc} ->
            assert {{:ok, guid}, cs} = Creatures.spawn_dynamic(cs, def)
            {cs, [{guid, List.to_tuple(def.position)} | acc]}
          end)

        for {guid, {x, y, z} = at} <- guids, pf <- @player_factions do
          player = %{
            position: {x + 3.0, y, z},
            hit_radius: 1.0,
            faction: pf,
            reputation: %{},
            alive?: true,
            level: 50,
            connection: nil,
            stealthed?: false
          }

          assert CreatureCombat.aggro_target(cs.creatures[guid], %{1 => player}, at) == nil,
                 "a faction #{pf} player 3 m from the trial unit #{guid} (world #{world}) draws its aggro"
        end
      end
    end
  end
end

defmodule BezgelorWorld.LiveEvents.WinterfestTrialFacingTest do
  @moduledoc """
  The two capitals face the same way: the middle of each city's trial set lies on the same side of Papa
  Phineas relative to his facing. The convention is the documented one (`docs/design/designed-values.md`,
  the Winterfest vendor entry): facing (-sin yaw, -cos yaw), so the offset from him is compared with that
  vector by a dot product.

  The owner's play results fix this relation, not the convention itself: Thayd passed with its set where it
  stands; Illium failed with its units turned half a turn (1.5616) and its set on the +x side. Illium's set
  must lie on Thayd's side (the far side, x below Papa Phineas, under the restored -1.58).
  """
  use ExUnit.Case, async: true

  @rows Path.expand("../../../bezgelor_data/priv/data/designed_live_event_spawns.json", __DIR__)
  @basis_prefix "our own placement"
  @phineas %{22 => 68_648, 51 => 68_652}

  # Winterfest's units, and the SuperMall's, of which Papa Phineas is one.
  defp rows do
    events = @rows |> File.read!() |> Jason.decode!() |> Map.fetch!("events")
    Enum.flat_map(["winterfest", "supermall"], &events[&1]["spawns"])
  end

  defp phineas(rows, world) do
    [p] = Enum.filter(rows, &(&1["world_id"] == world and &1["creature_id"] == @phineas[world]))
    [x, _, z] = p["position"]
    {x, z, p["rotation"] |> hd()}
  end

  # The middle of the trial set, as an offset from Papa Phineas.
  defp set_offset(rows, world) do
    {px, pz, _} = phineas(rows, world)

    trial =
      for r <- rows,
          r["world_id"] == world,
          String.starts_with?(r["basis"], @basis_prefix),
          do: r["position"]

    n = length(trial)
    mx = Enum.sum(for [x, _, _] <- trial, do: x) / n
    mz = Enum.sum(for [_, _, z] <- trial, do: z) / n
    {mx - px, mz - pz}
  end

  # The facing vector under the documented convention (-sin yaw, -cos yaw).
  defp facing(rows, world) do
    {_, _, yaw} = phineas(rows, world)
    {-:math.sin(yaw), -:math.cos(yaw)}
  end

  defp dot({ax, az}, {bx, bz}), do: ax * bx + az * bz

  test "the middle of each city's trial set lies on the same side of Papa Phineas as in Thayd" do
    rows = rows()
    thayd = dot(facing(rows, 51), set_offset(rows, 51))
    illium = dot(facing(rows, 22), set_offset(rows, 22))

    assert thayd < 0,
           "Thayd's set is not behind Papa Phineas under the facing (dot #{Float.round(thayd, 2)})"

    assert illium < 0,
           "Illium's set is in front of Papa Phineas under the facing (dot #{Float.round(illium, 2)}), not on Thayd's side"
  end
end
