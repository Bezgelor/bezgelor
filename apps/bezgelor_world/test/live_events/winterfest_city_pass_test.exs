defmodule BezgelorWorld.LiveEvents.WinterfestCityPassTest do
  @moduledoc """
  One pass through Thayd (world 51) and one through Illium (world 22) while Winterfest is on, on the
  real data and the real zone:

    1. every unit of `designed_live_event_spawns.json` (`events.winterfest.spawns`) is in the zone,
       once, at its place (the hook's own spawn in an empty zone, and a started zone instance);
    2. every unit stands on the ground: its y is within #{1.5} m of the terrain under its x, z
       (`BezgelorData.Terrain`, `BEZGELOR_TERRAIN_DIR`), or it is one of the four listed kinds of
       exception: a Snowblower that hangs over the street (70903, at the 25 captured places of
       `BezgelorWorld.SnowblowerSpots`, each a prop of the client's plug scenery), a unit that hovers by its Creature2 flag (0x1000, the "Failed Delivery" packages),
       a unit on a raised floor the terrain files do not hold (a client WorldLocation2 row within
       30 m at that height, the rule `winterfest_city_units_test.exs` already uses), or a unit
       named in `@off_ground` below, which no data we have explains: those are listed, not hidden,
       and the test fails when a listed unit is no longer off the ground or a new one is;
    3. no unit stands twice at one place: the same creature never within 0.5 m of itself, and two
       creatures share a spot only as the variants of one quest target (`@variants`);
    4. every creature id has a display the client tables hold (Creature2DisplayGroupEntry ->
       Creature2DisplayInfo), so nothing is invisible;
    5. every person gets an answer through a real zone session: the dialog for a quest giver,
       the vendor list for the vendor, the portal for the teleporter, the gossip set for a
       gossip speaker. `@silent` names the placed creatures that answer nothing and why.
  """
  use BezgelorWorld.ScriptCase, async: false

  import Bitwise
  import BezgelorWorld.ShiphandHelpers, only: [move: 3]

  alias BezgelorData.{Store, Terrain}
  alias BezgelorProtocol.Packets.World.{ClientEntityInteract, ServerDialogStart}
  alias BezgelorWorld.{Instances, LiveEvents, SnowblowerSpots}
  alias BezgelorWorld.Handler.NpcHandler
  alias BezgelorWorld.Quest.{LiveEventGivers, QuestLog, Relations}
  alias BezgelorWorld.Zone.{Creatures, Instance, LiveEventHooks, PortalPads}

  @illium 22
  @thayd 51
  @dominion 166
  @exile 167
  @faction %{@illium => @dominion, @thayd => @exile}

  @tolerance 1.5
  @hover_flag 0x1000
  # No hovering unit is further than this over the terrain (the Failed Delivery packages reach 37.5 m).
  @hover_max 40.0

  # Snowblower Stoppage's machine.
  @snowblower 70_903

  # Units more than #{@tolerance} m off the terrain that no hover flag and no client row explains:
  # `{world, creature, position}` => what is known. They are retail positions of the contributor's
  # capture (PR #408, provenance reference); the terrain files hold no structure, so a raised floor the
  # client's marker rows do not reach looks the same as a wrong height. Putting them at the terrain
  # height would put them inside the floor if they stand on one, so they are kept and named here
  # until a recording or the owner's eyes on vm1 settle them.
  @off_ground %{
    {@illium, 72_248, {-3023.33, -893.797, -1004.808}} =>
      "Vigilant Proselytizer, 3.5 m over the terrain, no client row within 30 m at that height",
    {@illium, 72_379, {-3240.476, -903.529, -536.014}} =>
      "Hesitant Customer, 1.7 m over the terrain",
    {@illium, 72_388, {-3186.191, -903.714, -581.611}} =>
      "Hesitant Customer, 1.5 m over the terrain",
    {@illium, 72_388, {-3112.978, -907.221, -645.773}} =>
      "Hesitant Customer, 1.6 m over the terrain",
    {@illium, 72_389, {-3240.476, -903.529, -536.014}} =>
      "Hesitant Customer (variant of 72379 at the same place), 1.7 m over the terrain",
    {@illium, 72_389, {-3112.978, -907.221, -645.773}} =>
      "Hesitant Customer (variant of 72388 at the same place), 1.6 m over the terrain",
    {@illium, 72_233, {-2907.364, -903.745, -498.421}} =>
      "Runaway Plushie, 1.5 m over the terrain",
    {@thayd, 67_660, {3510.633, -844.465, -1844.533}} =>
      "Package Recipient, 10.8 m over the terrain, the same y as the Wood Watcher 14 m away: a platform floor?",
    {@thayd, 72_197, {4188.799, -799.174, -1934.453}} =>
      "Runaway Plushie, 1.6 m over the terrain",
    {@thayd, 72_198, {4191.792, -798.388, -1958.629}} =>
      "Runaway Plushie, 2.4 m over the terrain",
    {@thayd, 72_233, {4191.79, -799.182, -1958.462}} => "Runaway Plushie, 1.6 m over the terrain",
    {@thayd, 72_257, {3506.282, -844.465, -1858.586}} =>
      "Concerned Wood Watcher, 7.1 m over the terrain, the same y as the Package Recipient 14 m away",
    {@thayd, 72_257, {3670.689, -827.368, -1950.787}} =>
      "Concerned Wood Watcher, 16.9 m over the terrain",
    {@thayd, 72_257, {3770.231, -834.259, -1827.209}} =>
      "Concerned Wood Watcher, 2.3 m over the terrain"
  }

  # Creatures that stand at one place as the variants of a single quest target: the client gives each
  # daily its own recipient or customer, the contributor's capture has them at the same spots, and
  # none of them has a visibility gate (Creature2 prerequisiteIdVisibility is 0 for all). They are
  # listed so that any other pair at one place fails.
  @variants [
    [67_660, 67_671, 67_674, 67_676],
    [67_677, 67_867, 67_868, 67_869],
    [72_379, 72_388, 72_389],
    [72_519, 72_520, 72_521],
    [70_816, 70_852],
    [70_816, 70_853]
  ]

  # The persons and what answers them (the interaction the client's Creature2 row gives each).
  @quest_givers [
    67_507,
    67_511,
    68_648,
    68_652,
    70_909,
    72_263,
    72_264,
    72_334,
    72_335,
    72_416,
    72_417,
    72_518
  ]
  @vendors [72_585]
  @portals [68_653, 68_654]
  @gossipers [72_248, 72_257]
  # Placed for the look only: the Snowtron Ice Field (70816) is the snow patch under the Snowtron 9000s
  # (70852/70853, which stand at its places); its Creature2 row has no quest, gossip, vendor or activate spell.
  # The trial decoration of the capitals (`winterfest_trial_decoration_test.exs`): trees, garlands, snowmen,
  # presents and a snow emitter, placed for the look only. Their Creature2 rows have no quest, vendor or
  # activate spell (checked by that test).
  @decoration [70_816, 68_477, 68_538, 68_643, 68_623, 16_544, 72_725, 72_726, 72_727, 72_728]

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

    LiveEvents.override("winterfest", :on)
    :ok
  end

  # What stands in a city: the units of the events that are on, and those of the SuperMall (shut unless a test
  # opens it) that stay for a finished quest: Papa Phineas.
  defp entries(world), do: LiveEvents.spawn_defs(world) ++ LiveEventHooks.hand_in_defs(world)

  # The units the real hook spawns into an empty zone of the world.
  defp placed(world) do
    {state, _added} =
      LiveEventHooks.sync(%{
        zone_id: world,
        instance_id: 1,
        zone_creatures: %Creatures{world_id: world}
      })

    for {_guid, %{spawn_def: %{live_event: _}} = unit} <- state.zone_creatures.creatures, do: unit
  end

  defp creature(id) do
    {:ok, row} = Store.get_creature_full(id)
    row
  end

  defp name(id),
    do:
      (case BezgelorData.get_text(creature(id).localizedTextIdName) do
         {:ok, t} -> t
         _ -> nil
       end) || "?"

  defp distance({ax, ay, az}, {bx, by, bz}),
    do: :math.sqrt((ax - bx) ** 2 + (ay - by) ** 2 + (az - bz) ** 2)

  defp tuple([x, y, z]), do: {x, y, z}
  defp tuple({_, _, _} = t), do: t
  defp fmt({x, y, z}), do: "{#{x}, #{y}, #{z}}"

  # The 25 places where a Winterfest Snowblower hangs in the air, `[{world, place}]`.
  defp hanging_places do
    {other_zone, _spot} = SnowblowerSpots.other_zone()

    [{@illium, other_zone}] ++
      for world <- [@illium, @thayd],
          {place, _spot} <- SnowblowerSpots.hanging(world),
          do: {world, place}
  end

  defp hangs?(world, id, position),
    do:
      id == @snowblower and
        Enum.any?(hanging_places(), fn {w, at} -> w == world and distance(at, position) < 0.05 end)

  # How a unit stands: :ground, {:hang, dy}, {:hover, dy}, {:raised_floor, row_id} or {:off, dy}.
  defp stance(world, creature_id, {x, y, z} = position) do
    ground = Terrain.height_at(world, x, z)
    hovers = (creature(creature_id).flags &&& @hover_flag) != 0

    floor =
      Enum.find(Store.get_world_locations_for_world(world), fn row ->
        :math.sqrt((row.position0 - x) ** 2 + (row.position2 - z) ** 2) <= 30.0 and
          abs(row.position1 - y) <= 1.0
      end)

    cond do
      ground == nil -> {:no_terrain, position}
      abs(y - ground) <= @tolerance -> :ground
      y > ground and hangs?(world, creature_id, position) -> {:hang, y - ground}
      hovers and y - ground > 0 and y - ground <= @hover_max -> {:hover, y - ground}
      floor -> {:raised_floor, floor.id}
      true -> {:off, y - ground}
    end
  end

  # -- 1. placed -----------------------------------------------------------------------------

  describe "every placed unit is spawned, once, at its place" do
    test "the hook spawns the file's units of Thayd and Illium and nothing else" do
      problems =
        for world <- [@illium, @thayd], problem <- spawn_problems(world), do: problem

      assert problems == [], Enum.join(problems, "\n")
    end
  end

  defp spawn_problems(world) do
    wanted = Enum.map(entries(world), &{&1.creature_id, tuple(&1.position)})
    got = Enum.map(placed(world), &{&1.entity.creature_id, &1.entity.position})

    missing = wanted -- got
    extra = got -- wanted

    for(
      {id, pos} <- missing,
      do: "world #{world}: #{id} #{name(id)} at #{fmt(pos)} is in the file and not spawned"
    ) ++
      for {id, pos} <- extra,
          do: "world #{world}: #{id} #{name(id)} at #{fmt(pos)} is spawned and not in the file"
  end

  # -- 2. on the ground ----------------------------------------------------------------------

  describe "every unit stands on the ground" do
    @describetag :terrain
    test "within #{@tolerance} m of the terrain, or a listed hover, raised floor or known item" do
      {problems, seen} =
        for world <- [@illium, @thayd], unit <- placed(world), reduce: {[], MapSet.new()} do
          {problems, seen} ->
            id = unit.entity.creature_id
            pos = unit.entity.position
            key = {world, id, pos}

            case stance(world, id, pos) do
              :ground ->
                {problems, seen}

              {:hang, _} ->
                {problems, seen}

              {:hover, _} ->
                {problems, seen}

              {:raised_floor, _} ->
                {problems, seen}

              {:no_terrain, _} ->
                {["world #{world}: no terrain under #{id} #{name(id)} at #{fmt(pos)}" | problems],
                 seen}

              {:off, dy} ->
                if Map.has_key?(@off_ground, key) do
                  {problems, MapSet.put(seen, key)}
                else
                  {[
                     "world #{world}: #{id} #{name(id)} at #{fmt(pos)} is #{Float.round(dy, 2)} m " <>
                       "#{if dy > 0, do: "above", else: "below"} the terrain"
                     | problems
                   ], seen}
                end
            end
        end

      stale =
        for {key, why} <- @off_ground,
            not MapSet.member?(seen, key),
            do: "#{inspect(key)} (#{why}) is no longer off the ground"

      assert problems ++ stale == [], Enum.join(Enum.reverse(problems) ++ stale, "\n")
    end

    test "a Snowblower hangs at each of its 25 places, and nothing else hangs" do
      hanging =
        for world <- [@illium, @thayd],
            unit <- placed(world),
            match?({:hang, _}, stance(world, unit.entity.creature_id, unit.entity.position)),
            do: {world, unit.entity.position}

      assert length(hanging_places()) == 25
      assert Enum.sort(hanging) == Enum.sort(hanging_places())
    end

    test "the hovering units are the Failed Delivery packages and nothing else" do
      hovering =
        for world <- [@illium, @thayd],
            unit <- placed(world),
            match?({:hover, _}, stance(world, unit.entity.creature_id, unit.entity.position)),
            do: unit.entity.creature_id

      assert Enum.uniq(hovering) |> Enum.sort() == [72_269, 72_283]
    end
  end

  # -- 3. duplicates -------------------------------------------------------------------------

  describe "no unit stands twice at one place" do
    test "the same creature is never within 0.5 m of itself, and creatures share a spot only as variants" do
      problems =
        for world <- [@illium, @thayd],
            {a, i} <- Enum.with_index(entries(world)),
            b <- Enum.drop(entries(world), i + 1),
            distance(tuple(a.position), tuple(b.position)) < 0.5,
            not variants?(a.creature_id, b.creature_id) do
          "world #{world}: #{a.creature_id} #{name(a.creature_id)} and #{b.creature_id} at #{fmt(tuple(a.position))}"
        end

      assert problems == [], Enum.join(problems, "\n")
    end
  end

  defp variants?(a, b), do: a != b and Enum.any?(@variants, &(a in &1 and b in &1))

  # -- 4. displays ---------------------------------------------------------------------------

  describe "nothing is invisible" do
    test "every creature id has a display group with a display the client holds" do
      ids =
        for world <- [@illium, @thayd],
            unit <- placed(world),
            uniq: true,
            do: unit.entity.creature_id

      problems =
        for id <- ids,
            row = creature(id),
            Store.display_info_for_group(row.creature2DisplayGroupId) == 0 or
              Store.get_display_hit_radius(
                Store.display_info_for_group(row.creature2DisplayGroupId)
              ) == nil do
          "#{id} #{name(id)}: display group #{row.creature2DisplayGroupId} gives no Creature2DisplayInfo"
        end

      assert problems == [], Enum.join(problems, "\n")
    end

    test "the spawned entity carries a display the client holds" do
      problems =
        for world <- [@illium, @thayd],
            unit <- placed(world),
            display = unit.entity.display_info,
            display in [nil, 0] or Store.get_display_hit_radius(display) == nil do
          "world #{world}: #{unit.entity.creature_id} #{name(unit.entity.creature_id)} has display #{inspect(display)}"
        end

      assert problems == [], Enum.join(problems, "\n")
    end
  end

  # -- the table -----------------------------------------------------------------------------

  # Prints, for each city, one row per placed creature id (CITY_TABLE=1 in the environment): how many
  # stand, how they stand on the ground, what a click can be and whether the persons' answer is proved
  # by the test below. The test itself checks that every id has a kind and that nothing is left out.
  describe "the table of the placed pieces" do
    @describetag :terrain
    test "every placed creature id has a kind, and the table says what each is" do
      rows =
        for world <- [@illium, @thayd] do
          units = placed(world)

          for {id, group} <- Enum.group_by(units, & &1.entity.creature_id) |> Enum.sort() do
            stances =
              group
              |> Enum.map(&stance(world, id, &1.entity.position))
              |> Enum.map(fn
                :ground -> :ground
                {:hover, _} -> :hover
                {:raised_floor, _} -> :raised
                {:hang, _} -> :hanging
                {:off, _} -> :off
                {:no_terrain, _} -> :no_terrain
              end)
              |> Enum.frequencies()

            row = creature(id)
            kind = kind(id)

            %{
              world: world,
              id: id,
              name: name(id),
              kind: kind,
              placed: length(group),
              wanted: Enum.count(entries(world), &(&1.creature_id == id)),
              ground: stances,
              clickable: clickable(id, row),
              answers: answers(kind, row)
            }
          end
        end
        |> List.flatten()

      if System.get_env("CITY_TABLE") do
        for world <- [@illium, @thayd] do
          IO.puts("\n## world #{world}\n")
          IO.puts("| id | name | kind | placed/file | ground | clickable | answers |")
          IO.puts("|---|---|---|---|---|---|---|")

          for r <- rows, r.world == world do
            ground = Enum.map_join(r.ground, ", ", fn {k, n} -> "#{n} #{k}" end)

            IO.puts(
              "| #{r.id} | #{r.name} | #{r.kind} | #{r.placed}/#{r.wanted} | #{ground} | #{r.clickable} | #{r.answers} |"
            )
          end
        end
      end

      missing =
        for r <- rows,
            r.placed != r.wanted,
            do: "world #{r.world}: #{r.id} #{r.name} placed #{r.placed} of #{r.wanted}"

      assert missing == [], Enum.join(missing, "\n")
      assert Enum.all?(rows, &(&1.kind != nil))
    end
  end

  defp kind(id) do
    cond do
      id in @quest_givers -> "giver"
      id in @vendors -> "vendor"
      id in @portals -> "teleporter"
      id in @gossipers -> "gossip"
      id in @decoration -> "decoration"
      true -> "object"
    end
  end

  # What a click can reach, from the client's own rows (not from what the server does with it).
  defp clickable(id, row) do
    cond do
      id in @quest_givers or id in @vendors or id in @portals or id in @gossipers ->
        "talk"

      row.spell4IdActivate00 not in [0, nil] ->
        "activate spell #{row.spell4IdActivate00}"

      Relations.target_groups(id) != [] ->
        "quest target (group #{inspect(Relations.target_groups(id))})"

      true ->
        "no"
    end
  end

  defp answers(kind, _row) when kind in ["giver", "vendor", "teleporter", "gossip"],
    do: "yes (each person answers)"

  defp answers("decoration", _row), do: "n/a (not clickable)"

  defp answers("object", row) do
    if row.spell4IdActivate00 in [0, nil], do: "n/a (no click)", else: "unproven"
  end

  # -- 5. the persons answer -----------------------------------------------------------------

  describe "every person answers" do
    @describetag :database

    test "every placed creature is a person with an answer or a named kind of non-person" do
      persons = @quest_givers ++ @vendors ++ @portals ++ @gossipers

      problems =
        for world <- [@illium, @thayd],
            id <- placed(world) |> Enum.map(& &1.entity.creature_id) |> Enum.uniq(),
            id not in persons,
            id not in @decoration,
            row = creature(id),
            not non_person?(id, row) do
          "world #{world}: #{id} #{name(id)} is placed and has no interaction (flags #{inspect(row.flags, base: :hex)})"
        end

      assert problems == [], Enum.join(problems, "\n")
    end

    # What the client's own rows make of a creature that is not a person: an activate spell, a
    # member of a TargetGroup an objective can name (`Relations.target_groups/1`), or none of
    # the person flags the row's neighbours with a gossip set carry (0x1016193's 0x10000).
    defp non_person?(id, row) do
      Relations.target_groups(id) != [] or row.spell4IdActivate00 not in [0, nil] or
        (row.flags &&& 0x10000) == 0
    end

    test "each person answers a real player in a real zone, in each city" do
      # Papa Phineas' 9829 is the SuperMall's quest (supermall): the people answer with the mall on.
      LiveEvents.override("supermall", :on)

      for world <- [@illium, @thayd] do
        key = start_zone(world_id: world, instance_id: 1, load_timeout: 240_000)

        wanted = Enum.frequencies(Enum.map(entries(world), & &1.creature_id))
        eventually(fn -> standing(key) == wanted end, 240_000)

        conn = connection()
        phineas = Enum.find(unit_list(key), &(&1.entity.creature_id in [68_648, 68_652]))

        enter(key, conn,
          position: phineas.entity.position,
          character: [level: 50, faction_id: @faction[world]]
        )

        session = %{world_id: world, instance_id: 1, entity_guid: player_guid()}

        problems =
          for id <- persons_of(world), reduce: [] do
            acc -> acc ++ answer_problems(key, session, world, id)
          end

        assert problems == [], Enum.join(problems, "\n")
        assert script_errors(key) == []
      end
    end
  end

  # The three Dominion givers the first draft found "never accepted": its check named no giver in view,
  # and a quest that is not a task (type 11) needs one (`QuestLog.check_giver/2`, `:no_quest_giver`).
  # Each is taken with its giver in view on a day that offers it, and refused without one.
  describe "the Dominion givers of Illium: Papa Phineas, the Holiday Return Manager, Samuel" do
    for {giver, quest, what} <- [
          {68_648, 9829, "To the Lofty Outlet (not a daily: the mall's way in)"},
          {72_334, 10_418, "Rising Returns (a daily of set 72, group 91)"},
          {72_416, 10_447, "Skinflint Savings (a daily of set 72, group 91)"}
        ] do
      test "#{giver} gives #{quest}, #{what}" do
        giver = unquote(giver)
        quest = unquote(quest)

        # 9829 is the SuperMall's quest (supermall, off in 1.2.7): the mall's quest is offered with it on.
        LiveEvents.override("supermall", :on)

        assert quest in Relations.given_by(giver),
               "#{giver} #{name(giver)} does not give #{quest}"

        assert offered_some_day?(quest, @dominion),
               "#{quest} is refused to a Dominion player with #{giver} in view: #{inspect(refusals(quest, @dominion))}"

        # Without the giver in view the same quest is refused for the reason that fooled the first draft.
        ctx = %{
          visible_creatures: MapSet.new(),
          level: 50,
          race: 1,
          class: 1,
          faction: @dominion,
          meets_prerequisite: fn _ -> true end,
          item: nil,
          now: offering_day(quest, @dominion)
        }

        assert {:error, :no_quest_giver} = QuestLog.accept(QuestLog.new(), quest, ctx)
      end
    end
  end

  # The clickable objects of the cities (the table's "activate spell" rows): a player who has NOT taken
  # the quest presses each one. The click is answered (the unit's own activate spell is cast on it, the
  # same spell the quest's play test casts with the quest), nothing is credited, the player's log stays
  # empty, no script fails and the unit is not left stuck busy or gone for good. The quest side of each
  # click is played by the dailies' own tests (`quest/dicey_deliveries_test.exs` for the two uniforms,
  # `winterfest_snowblower_test.exs` for the two suits, `winterfest_dailies_b_play_test.exs` for the
  # plushies, both sides): this is what a click does for everybody else.
  @clickables %{
    @illium =>
      [{67_866, 76_588}, {70_902, 80_397}] ++
        for(id <- 72_197..72_198, do: {id, 83_219}) ++ for(id <- 72_231..72_234, do: {id, 83_219}),
    @thayd =>
      [{67_652, 76_240}, {72_523, 83_529}] ++
        for(id <- 72_197..72_198, do: {id, 83_219}) ++ for(id <- 72_231..72_234, do: {id, 83_219})
  }

  describe "a player without the quest presses every clickable object" do
    @describetag :database
    @describetag timeout: 900_000
    for world <- [22, 51] do
      test "world #{world}: each press is answered with the unit's own spell, credits nothing and leaves nothing stuck" do
        world = unquote(world)
        key = start_zone(world_id: world, instance_id: 1, load_timeout: 240_000)
        wanted = Enum.frequencies(Enum.map(entries(world), & &1.creature_id))
        eventually(fn -> standing(key) == wanted end, 240_000)

        conn = connection()
        phineas = Enum.find(unit_list(key), &(&1.entity.creature_id in [68_648, 68_652]))

        player =
          enter(key, conn,
            position: phineas.entity.position,
            character: [level: 50, faction_id: @faction[world]]
          )

        :ok =
          Instance.update_entity(key, player, &%{&1 | health: 5_000_000, max_health: 5_000_000})

        problems =
          for {id, spell} <- @clickables[world], reduce: [] do
            acc ->
              unit = Enum.find(unit_list(key), &(&1.entity.creature_id == id))

              cond do
                unit == nil ->
                  acc ++ ["world #{world}: #{id} #{name(id)} is not in the zone"]

                creature(id).spell4IdActivate00 != spell ->
                  acc ++
                    [
                      "world #{world}: #{id} #{name(id)} activates #{creature(id).spell4IdActivate00}, not #{spell}"
                    ]

                true ->
                  acc ++ press_problems(key, player, unit, id, world)
              end
          end

        assert problems == [], Enum.join(problems, "\n")
        assert script_errors(key) == []
      end
    end
  end

  defp press_problems(key, player, unit, id, world) do
    guid = unit.entity.guid
    move(key, player, unit.entity.position)
    collect_packets(200)
    Instance.activate_unit(key, player, guid, :cast, 3)
    label = "world #{world}: #{id} #{name(id)}"

    # Answered by a cast: the plain spells with ServerSpellConfirmCast, a ClientSideInteraction spell (the
    # uniform) with ServerSpellStart, which the client answers yes (`Zone.ClientSideInteractions`).
    answered =
      receive do
        {:sent, :server_spell_confirm_cast, data, verdict} ->
          if BezgelorWorld.Test.SpellPacketDecode.confirm(data).primary_target_id == guid,
            do: verdict,
            else: :other_target

        {:sent, :server_spell_start, <<cast_id::little-32, _::binary>>, _} ->
          Instance.client_side_interaction(key, player, cast_id, 3)
          Instance.client_side_interaction(key, player, cast_id, 1)
          :ok
      after
        4_000 -> {:silence, instead(key, player)}
      end

    # Let the cast and its despawn/respawn run; the unit must stand again, not busy.
    # (a caught unit comes back at its spawn, as a new unit: it is looked for by creature and place)
    at = unit.entity.position

    standing_again = fn ->
      Enum.find(unit_list(key), fn c ->
        c.entity.creature_id == id and distance(c.entity.position, at) < 2.0 and
          c.ai.state != :dead and not Map.get(c, :busy, false)
      end)
    end

    back = eventually(fn -> standing_again.() != nil end, 20_000)

    seen =
      for c <- unit_list(key),
          c.entity.creature_id == id,
          distance(c.entity.position, at) < 2.0,
          do: {c.entity.guid, c.ai.state, Map.get(c, :busy), Map.get(c, :despawned)}

    Enum.reject(
      [
        if(answered != :ok,
          do: "#{label}: the press was not answered with a cast (#{inspect(answered)})"
        ),
        if(not back,
          do: "#{label}: the unit is not standing and free 20 s after the press: #{inspect(seen)}"
        )
      ],
      &is_nil/1
    )
  end

  # What there was instead of an answer: the packets that came, what the zone was doing and how long it took
  # to get to a call after the press, and the state of the player's casts.
  defp instead(key, player) do
    pid = BezgelorWorld.ProcessLookup.whereis(BezgelorWorld.ZoneRegistry, key)
    {:messages, messages} = Process.info(self(), :messages)
    {:message_queue_len, waiting} = Process.info(pid, :message_queue_len)
    {:current_stacktrace, stack} = Process.info(pid, :current_stacktrace)
    {took_us, state} = :timer.tc(fn -> :sys.get_state(pid, 60_000) end)
    info = state.player_info[player] || %{}

    %{
      packets: Enum.frequencies(for {:sent, opcode, _, _} <- messages, do: opcode),
      results: for({:sent, :server_spell_cast_result, data, _} <- messages, do: data),
      zone_queue: waiting,
      zone_ms: div(took_us, 1_000),
      zone_at: for({module, name, arity, _} <- Enum.take(stack, 8), do: {module, name, arity}),
      at: state.entities[player] && state.entities[player].position,
      ghost: info[:ghost],
      pending: info[:caster] && map_size(info.caster.pending)
    }
  end

  defp persons_of(world) do
    ids = Enum.map(entries(world), & &1.creature_id) |> Enum.uniq()
    Enum.filter(@quest_givers ++ @vendors ++ @portals ++ @gossipers, &(&1 in ids))
  end

  # The persons the client's rows give each city; a person missing from the city is a problem of
  # its own (the zone must spawn what the file places). The mall's teleporters (68653, 68654) are not
  # in it: they are the SuperMall's own units (live event `supermall`, off in 1.2.7), so a city shows
  # them only while that event is on (test/live_events/supermall_split_test.exs). Papa Phineas (68648, 68652) is
  # its unit too and stands while it is off, for a player with his quest finished (event_hand_ins_test.exs).
  defp expected(@illium),
    do: [67_507, 67_511, 68_648, 70_909, 72_263, 72_334, 72_416, 72_417, 72_585, 72_248]

  defp expected(@thayd),
    do: [67_507, 67_511, 68_652, 70_909, 72_264, 72_335, 72_417, 72_518, 72_585, 72_257]

  defp standing({world, instance}) do
    case BezgelorWorld.ProcessLookup.whereis(BezgelorWorld.ZoneRegistry, {world, instance}) do
      nil ->
        %{}

      pid ->
        for {_guid, c} <- :sys.get_state(pid).zone_creatures.creatures,
            Map.has_key?(c.spawn_def || %{}, :live_event),
            reduce: %{},
            do: (acc -> Map.update(acc, c.entity.creature_id, 1, &(&1 + 1)))
    end
  end

  defp unit_list({world, instance}) do
    pid = BezgelorWorld.ProcessLookup.whereis(BezgelorWorld.ZoneRegistry, {world, instance})

    for {_guid, c} <- :sys.get_state(pid).zone_creatures.creatures,
        Map.has_key?(c.spawn_def || %{}, :live_event),
        do: c
  end

  defp answer_problems(key, session, world, id) do
    label = "world #{world}: #{id} #{name(id)}"

    case Enum.find(unit_list(key), &(&1.entity.creature_id == id)) do
      nil ->
        ["#{label} is a person of the city and the zone has none"]

      unit ->
        guid = unit.entity.guid
        row = creature(id)

        cond do
          id in @quest_givers -> quest_problems(label, session, world, guid, row)
          id in @vendors -> vendor_problems(label, session, guid)
          id in @portals -> portal_problems(label, id)
          id in @gossipers -> gossip_problems(label, session, guid, row)
        end
    end
  end

  defp dialog_problems(label, session, guid) do
    flush()

    NpcHandler.handle_interact(
      self(),
      %ClientEntityInteract{unit_id: guid, type: ClientEntityInteract.talk_to()},
      session
    )

    receive do
      {:send_packet, %ServerDialogStart{dialog_unit_id: ^guid}} -> []
    after
      2_000 -> ["#{label}: talking to it gets no dialog"]
    end
  end

  defp quest_problems(label, session, world, guid, row) do
    given =
      for k <- 0..24,
          q = Map.get(row, :"questIdGiven#{pad(k)}"),
          q not in [0, nil],
          uniq: true,
          do: q

    received =
      for k <- 0..24,
          q = Map.get(row, :"questIdReceive#{pad(k)}"),
          q not in [0, nil],
          uniq: true,
          do: q

    offer =
      cond do
        given == [] and received == [] -> ["#{label}: gives and receives no quest"]
        true -> []
      end

    quests =
      for q <- given ++ received, uniq: true do
        cond do
          LiveEventGivers.event_of(q) not in ["winterfest", "supermall"] and q in given ->
            "#{label}: quest #{q} is not a Winterfest or SuperMall quest"

          true ->
            nil
        end
      end

    # A giver of both sides' quests (the Home Delivery Clerk: 9758 Exile, 9759 Dominion) gives its
    # city's side at least one, offered on some day of a fortnight.
    some =
      if given == [] or Enum.any?(given, &offered_some_day?(&1, @faction[world])),
        do: [],
        else: [
          "#{label}: no quest of #{inspect(given)} is offered to faction #{@faction[world]} on any day: " <>
            inspect(for q <- given, do: {q, refusals(q, @faction[world])})
        ]

    offer ++ some ++ Enum.reject(quests, &is_nil/1) ++ dialog_problems(label, session, guid)
  end

  defp pad(k), do: String.pad_leading(Integer.to_string(k), 2, "0")

  # Over a fortnight of days (the rotation turns daily), the quest can be taken by a player of the faction.
  defp refusals(quest_id, faction) do
    for day <- 0..13 do
      ctx = %{
        visible_creatures: MapSet.new(Relations.givers(quest_id)),
        level: 50,
        race: 1,
        class: 1,
        faction: faction,
        meets_prerequisite: fn _ -> true end,
        item: nil,
        now: DateTime.add(~U[2026-12-20 12:00:00Z], day * 86_400)
      }

      case QuestLog.accept(QuestLog.new(), quest_id, ctx) do
        {:error, reason} -> reason
        _ -> :ok
      end
    end
    |> Enum.uniq()
  end

  # A day of the fortnight on which a player of `faction` with the giver in view can take the quest.
  defp offering_day(quest_id, faction) do
    Enum.find_value(0..13, fn day ->
      now = DateTime.add(~U[2026-12-20 12:00:00Z], day * 86_400)

      ctx = %{
        visible_creatures: MapSet.new(Relations.givers(quest_id)),
        level: 50,
        race: 1,
        class: 1,
        faction: faction,
        meets_prerequisite: fn _ -> true end,
        item: nil,
        now: now
      }

      if match?({:ok, _, _}, QuestLog.accept(QuestLog.new(), quest_id, ctx)), do: now
    end)
  end

  defp offered_some_day?(quest_id, faction) do
    Enum.any?(0..13, fn day ->
      now = DateTime.add(~U[2026-12-20 12:00:00Z], day * 86_400)

      ctx = %{
        visible_creatures: MapSet.new(Relations.givers(quest_id)),
        level: 50,
        race: 1,
        class: 1,
        faction: faction,
        meets_prerequisite: fn _ -> true end,
        item: nil,
        now: now
      }

      match?({:ok, _, _}, QuestLog.accept(QuestLog.new(), quest_id, ctx))
    end)
  end

  defp vendor_problems(label, session, guid) do
    flush()

    NpcHandler.handle_interact(
      self(),
      %ClientEntityInteract{unit_id: guid, type: ClientEntityInteract.vendor()},
      session
    )

    receive do
      {:send_packet, %BezgelorProtocol.Packets.World.ServerVendorItemsUpdated{items: [_ | _]}} ->
        []

      {:send_packet, %BezgelorProtocol.Packets.World.ServerVendorItemsUpdated{items: []}} ->
        ["#{label}: its shop is empty"]
    after
      2_000 -> ["#{label}: opening the vendor gets no list"]
    end
  end

  defp portal_problems(label, id) do
    case Instances.portal(id) do
      {:ok, %{direction: :enter}} ->
        if PortalPads.clickable_portal?(id),
          do: [],
          else: ["#{label}: the portal is not clickable"]

      other ->
        ["#{label}: no portal into the mall (#{inspect(other)})"]
    end
  end

  defp gossip_problems(label, session, guid, row) do
    set = row.gossipSetId

    cond do
      set in [0, nil] ->
        ["#{label}: no gossip set"]

      Store.get_gossip_entries_for_set(set) == [] ->
        ["#{label}: gossip set #{set} has no entries"]

      true ->
        dialog_problems(label, session, guid)
    end
  end

  defp flush do
    receive do
      {:send_packet, _} -> flush()
    after
      0 -> :ok
    end
  end

  test "the persons of each city are the ones the file places (the roster is whole)" do
    for world <- [@illium, @thayd] do
      assert Enum.sort(persons_of(world)) == Enum.sort(expected(world)),
             "world #{world}: the file's persons are #{inspect(Enum.sort(persons_of(world)))}"
    end
  end
end
