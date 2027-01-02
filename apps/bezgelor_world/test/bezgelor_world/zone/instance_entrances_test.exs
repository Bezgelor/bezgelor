defmodule BezgelorWorld.Zone.InstanceEntrancesTest do
  @moduledoc """
  The ways into the dungeons and adventures, over the data: every entrance the instance data names
  (`instances/*.json`, `open_world_portal`) of a dungeon or an adventure stands in its world where the
  data puts it, is a portal the server takes a player through (walked into: a pad of its world,
  `BezgelorWorld.Zone.PortalPads`; or clicked: `PortalPads.clickable_portal?/1`), and leads into an
  instance that exists, with a start to arrive at. And every unit of the open world that opens the game
  mode dialog (InstancePortal type 0: dungeons, adventures, raids) is a portal the server knows.

  Stormtalon's Lair (reports 418 and 837, "You cannot walk into Stormtalon's Lair from the portal"): the
  In portal's unit (23700) stands where the retail capture has it, (5597.3, -997.7, -1787.3), but the
  players who walk up to it stand 6 m to one side of that and 7.6 m below it, at about (5592.9, -1005.4,
  -1783.6): report 418, report 837 (whose target was 23700 itself, 9.7 m away) and a third player whose
  saved place before an expedition was that spot. No position a player reports there is within any
  trigger round the unit's centre, so the portal never fired. The entrance now carries a trigger where
  they stand (instance data `triggers`).

  The Ruins of Kel Voreth (33528, reports 487 and 3524) and the Sanctuary of the Swordmaiden (52411,
  report 3525): the unit is the middle of a portal 33 m in radius (the client's map props 1053944 and
  2479831), 17 and 19 m above its floor. Report 3524 stood at (-753.1, -811.7, -434.4), 3.7 m behind the
  drawn disc, and no trigger was there. The heights below are the client map's floor.
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorData.Store
  alias BezgelorWorld.Instances
  alias BezgelorWorld.Instances.Rules
  alias BezgelorWorld.Zone.{Creatures, Instance, InstanceSupervisor, PortalPads}

  @moduletag timeout: 300_000

  @character_id 4384
  @kinds ["dungeon", "adventure"]
  # InstancePortal.tbl instancePortalTypeEnum 0: the game mode dialog (`BezgelorWorld.Instances`).
  @dialog_type 0
  # How far a captured or derived spawn may stand from the place the instance data gives its entrance.
  @placed_within 5.0

  @stl_in 23_700
  @stl_unit {5597.289, -997.7077, -1787.267}
  # Where the players who reported it stood (reports 418 and 837; a third player's saved place).
  @stood [{5592.7, -1005.3, -1783.6}, {5592.1, -1005.2, -1783.9}, {5593.8, -1005.6, -1783.3}]
  # WorldLocation2 12676 (Galeras, zone 945), on the same ground 12 m south of where they stood: the case's start.
  @wl_12676 {5594.752, -1005.421, -1795.636}

  setup_all do
    worlds = entrances() |> Enum.map(& &1.world) |> Enum.uniq()

    zones =
      for world <- worlds, into: %{} do
        instance_id = 900 + rem(System.unique_integer([:positive]), 90_000)

        {:ok, pid} =
          InstanceSupervisor.start_instance(world, instance_id, %{
            id: world,
            name: "world #{world}"
          })

        # The spawns (and the pads) are indexed in handle_continue, before any call is served.
        state = :sys.get_state(pid, 120_000)

        {world,
         %{
           zone: {world, instance_id},
           creatures: Creatures.list(state.zone_creatures),
           pads: state.portal_pads
         }}
      end

    on_exit(fn ->
      for {world, %{zone: {_, id}}} <- zones, do: InstanceSupervisor.stop_instance(world, id)
    end)

    {:ok, zones: zones}
  end

  # The dungeons' and adventures' entrances of the instance data.
  defp entrances do
    for doc <- BezgelorData.Instances.all(),
        doc["kind"] in @kinds,
        e <- doc["entrances"] || [],
        e["kind"] == "open_world_portal",
        is_integer(e["creature_id"]) do
      %{
        slug: doc["slug"],
        instance_world: doc["world_id"],
        creature_id: e["creature_id"],
        world: e["world_id"],
        position: e["position"] && List.to_tuple(e["position"])
      }
    end
  end

  defp where(e), do: "#{e.slug}: #{e.creature_id} in world #{e.world}"

  test "the sweep covers the dungeons and adventures of both continents" do
    ids = for e <- entrances(), do: e.creature_id

    # Stormtalon's Lair, Ruins of Kel Voreth, Protogames Academy; War of the Wilds, Crimelords of Whitevale.
    for id <- [23_700, 33_528, 67_845, 52_541, 51_915], do: assert(id in ids, "#{id}")
  end

  test "every dungeon and adventure entrance stands in its world where the instance data puts it",
       %{zones: zones} do
    failures =
      for e <- entrances(),
          spawned =
            for(
              c <- zones[e.world].creatures,
              c.entity.creature_id == e.creature_id,
              do: c.entity.position
            ),
          why = placement_failure(e, spawned),
          do: "#{where(e)}: #{why}"

    assert failures == [], Enum.join(failures, "\n")
  end

  defp placement_failure(_e, []), do: "no spawn"
  defp placement_failure(%{position: nil}, _spawned), do: nil

  defp placement_failure(e, spawned) do
    nearest = spawned |> Enum.map(&dist(&1, e.position)) |> Enum.min()

    if nearest > @placed_within,
      do: "nearest spawn #{Float.round(nearest, 1)} m from the data's place"
  end

  test "every dungeon and adventure entrance is walked into (a pad of its world) or clicked", %{
    zones: zones
  } do
    failures =
      for e <- entrances(),
          walk_in = PortalPads.walk_in?(e.creature_id),
          padded = Enum.any?(zones[e.world].pads, &(&1.creature_id == e.creature_id)),
          not ((walk_in and padded) or
                 (not walk_in and PortalPads.clickable_portal?(e.creature_id))),
          do:
            "#{where(e)}: walk-in #{walk_in}, pad #{padded}, clickable #{PortalPads.clickable_portal?(e.creature_id)}"

    assert failures == [], Enum.join(failures, "\n")
  end

  test "every dungeon and adventure entrance leads into an instance that exists, with a start" do
    failures =
      for e <- entrances(),
          why = destination_failure(e),
          do: "#{where(e)}: #{why}"

    assert failures == [], Enum.join(failures, "\n")
  end

  defp destination_failure(e) do
    with {:ok, %{direction: :enter, world_id: world} = portal} <- Instances.portal(e.creature_id),
         true <- world == e.instance_world || "leads to #{world}, not #{e.instance_world}",
         {:ok, _} <- Store.get_world(world),
         true <- Rules.instanced?(world) || "world #{world} is not instanced",
         doc when is_map(doc) <- BezgelorData.Instances.for_world(world),
         %{position: {_, _, _}} <- BezgelorData.Instances.start(doc, e.creature_id),
         {min, _max} <- portal.levels || {0, 0},
         true <-
           Rules.level_ok?(portal.levels, max(min, 1)) || "refuses its own minimum level #{min}" do
      nil
    else
      why when is_binary(why) -> why
      other -> inspect(other)
    end
  end

  # The open world's spawns (creature_spawns.json: creatures and objects) of units with an InstancePortal row.
  defp spawned_portals do
    path = Path.join(:code.priv_dir(:bezgelor_data), "data/creature_spawns.json")
    %{"zone_spawns" => zones} = path |> File.read!() |> Jason.decode!()

    for z <- zones,
        s <- (z["creature_spawns"] || []) ++ (z["object_spawns"] || []),
        {:ok, row} <- [Store.get_creature_full(s["creature_id"])],
        (Map.get(row, :instancePortalId) || 0) > 0,
        {:ok, portal} <- [Store.get_instance_portal(row.instancePortalId)],
        uniq: true,
        do: {z["world_id"], s["creature_id"], row.instancePortalId, portal.instancePortalTypeEnum}
  end

  test "every unit of the open world that opens the game mode dialog is a portal the server knows" do
    dialog = for {_w, _c, _p, @dialog_type} = s <- spawned_portals(), do: s
    # Stormtalon's Lair In, the Combat Training Room teleporters, War of the Wilds.
    for id <- [23_700, 71_123, 52_541],
        do: assert(Enum.any?(dialog, &(elem(&1, 1) == id)), "#{id}")

    failures =
      for {world, creature_id, portal_id, _type} <- dialog,
          not match?(
            {:ok, %{direction: d}} when d in [:enter, :exit, :travel, :unbuilt],
            Instances.portal(creature_id)
          ),
          do:
            "#{creature_id} in world #{world} (InstancePortal #{portal_id}): #{inspect(Instances.portal(creature_id))}"

    assert failures == [], Enum.join(failures, "\n")

    # Known, but without its instance: Riot in the Void's entrance in Illium only (unbuilt_entrance_test.exs).
    assert [{22, 53_446}] =
             for(
               {world, creature_id, _portal_id, _type} <- dialog,
               match?({:ok, %{direction: :unbuilt}}, Instances.portal(creature_id)),
               do: {world, creature_id}
             )
  end

  describe "Stormtalon's Lair, the In portal (reports 418, 837)" do
    test "it is a walk-in portal into the Lair (382) that stands at its captured place", %{
      zones: zones
    } do
      assert PortalPads.walk_in?(@stl_in)

      assert {:ok, %{direction: :enter, world_id: 382, levels: {17, 20}}} =
               Instances.portal(@stl_in)

      assert [unit] =
               for(
                 c <- zones[51].creatures,
                 c.entity.creature_id == @stl_in,
                 do: c.entity.position
               )

      assert dist(unit, @stl_unit) < 0.1
    end

    test "where each reporter stood, the portal is used", %{zones: zones} do
      %{zone: zone} = zones[51]
      guid = enter(zone, @wl_12676)
      unit = stl_unit(zones)

      for spot <- @stood do
        Instance.player_moved(zone, guid, @wl_12676, nil)
        Instance.player_moved(zone, guid, shift(@wl_12676, 0.3), nil)
        Instance.player_moved(zone, guid, spot, nil)
        assert_receive {:use_portal, ^unit}, 2_000, "standing at #{inspect(spot)}"
      end

      {:ok, _} = Instance.leave(zone, guid)
    end

    test "walking from WorldLocation2 12676 up to the portal, in 1.5 m steps, uses it once", %{
      zones: zones
    } do
      %{zone: zone} = zones[51]
      guid = enter(zone, @wl_12676)
      unit = stl_unit(zones)
      Instance.player_moved(zone, guid, shift(@wl_12676, 0.3), nil)

      walk(zone, guid, @wl_12676, Enum.at(@stood, 0))
      assert_receive {:use_portal, ^unit}, 2_000
      refute_receive {:use_portal, _}, 300
      {:ok, _} = Instance.leave(zone, guid)
    end

    test "standing at WorldLocation2 12676, 12 m from where the reporters stood, does nothing", %{
      zones: zones
    } do
      %{zone: zone} = zones[51]
      guid = enter(zone, @wl_12676)
      Instance.player_moved(zone, guid, shift(@wl_12676, 0.3), nil)
      Instance.player_moved(zone, guid, shift(@wl_12676, -0.3), nil)
      refute_receive {:use_portal, _}, 300
      {:ok, _} = Instance.leave(zone, guid)
    end

    test "the unit's own centre takes a trigger of 1.5 m, as Morek Throg's Lair portals of the same model do" do
      assert PortalPads.radius_of(@stl_in) == 1.5
    end

    test "from where the reporters stood, the unit is within reach of the portal's own checks" do
      for spot <- @stood,
          do: assert(BezgelorWorld.Interaction.within_reach?(spot, @stl_unit), inspect(spot))
    end
  end

  # {name, portal, its marker outside (WorldLocation2), where a player stands behind the drawn disc: in the
  # middle, and at both edges of the floor}
  @drawn [
    {"the Ruins of Kel Voreth", 33_528, 24_997, {-753.1, -811.7, -434.4},
     [{-745.2, -811.7, -443.9}, {-758.7, -811.7, -421.7}]},
    {"the Sanctuary of the Swordmaiden", 52_411, 32_913, {545.3, -539.8, -3803.1},
     [{544.4, -539.4, -3790.1}, {546.3, -538.2, -3816.1}]}
  ]

  for {name, portal, marker, middle, edges} <- @drawn do
    describe "#{name}, a portal far above its floor" do
      @portal portal
      @marker marker
      @middle middle
      @edges edges

      test "walking from its marker onto the floor behind the drawn disc uses it, once", %{
        zones: zones
      } do
        %{zone: zone} = zones[22]
        unit = unit_of(zones[22], @portal)
        at = marker(@marker)

        for spot <- [@middle | @edges] do
          guid = enter(zone, at)
          Instance.player_moved(zone, guid, shift(at, 0.3), nil)
          Instance.player_moved(zone, guid, shift(at, -0.3), nil)
          refute_receive {:use_portal, _}, 200, "outside, at its marker"

          walk(zone, guid, at, spot)
          assert_receive {:use_portal, ^unit}, 2_000, "standing at #{inspect(spot)}"
          refute_receive {:use_portal, _}, 200
          {:ok, _} = Instance.leave(zone, guid)
        end
      end

      test "from every part of that floor the portal opens the game mode dialog", %{zones: zones} do
        %{zone: {world, instance_id}} = zones[22]
        unit = unit_of(zones[22], @portal)

        for spot <- [@middle | @edges] do
          state = %{
            session_data: %{
              character_name: "Gatewalker",
              character_id: @character_id,
              character: %{level: 40, faction_id: 166},
              entity: %{position: spot},
              world_id: world,
              zone_id: world,
              instance_id: instance_id
            }
          }

          assert {[{:server_show_instance_game_mode_dialog, _}], state} =
                   Instances.portal_interact(state, unit),
                 "standing at #{inspect(spot)}"

          assert %{unit_id: ^unit} = state.session_data.instance_portal
        end
      end

      test "a player who comes back out onto that floor is not taken straight in again", %{
        zones: zones
      } do
        %{zone: zone} = zones[22]
        guid = enter(zone, @middle)

        for d <- [0.0, 0.5, -0.5], do: Instance.player_moved(zone, guid, shift(@middle, d), nil)
        refute_receive {:use_portal, _}, 300

        walk(zone, guid, @middle, marker(@marker))
        refute_receive {:use_portal, _}, 300
        {:ok, _} = Instance.leave(zone, guid)
      end
    end
  end

  defp unit_of(zone, creature_id) do
    assert [guid] =
             for(c <- zone.creatures, c.entity.creature_id == creature_id, do: c.entity.guid)

    guid
  end

  defp marker(id) do
    {:ok, l} = Store.get_world_location(id)
    {l.position0 / 1, l.position1 / 1, l.position2 / 1}
  end

  defp stl_unit(zones) do
    assert [guid] =
             for(c <- zones[51].creatures, c.entity.creature_id == @stl_in, do: c.entity.guid)

    guid
  end

  defp shift({x, y, z}, d), do: {x + d, y, z}

  # Walks from `from` to `to` in 1.5 m steps (a running client's report interval, about).
  defp walk(zone, guid, {fx, fy, fz} = from, {tx, ty, tz} = to) do
    d = dist(from, to)

    for i <- 1..trunc(d / 1.5) do
      f = i * 1.5 / d

      Instance.player_moved(
        zone,
        guid,
        {fx + (tx - fx) * f, fy + (ty - fy) * f, fz + (tz - fz) * f},
        nil
      )
    end

    Instance.player_moved(zone, guid, to, nil)
  end

  defp dist({ax, ay, az}, {bx, by, bz}),
    do: :math.sqrt((ax - bx) * (ax - bx) + (ay - by) * (ay - by) + (az - bz) * (az - bz))

  # The test process is the player's connection: it receives `{:use_portal, unit}`.
  defp enter(zone, position) do
    player = %Entity{
      guid: EntityId.player(@character_id),
      type: :player,
      name: "Gatewalker",
      level: 20,
      position: position,
      rotation: {0.0, 0.0, 0.0},
      health: 2000,
      max_health: 2000
    }

    character = %{
      id: @character_id,
      class: 1,
      race: 1,
      level: 20,
      total_xp: 100_000,
      faction_id: 167,
      name: "Gatewalker"
    }

    :ok = Instance.enter(zone, player, character, self())
    EntityId.player(@character_id)
  end
end
