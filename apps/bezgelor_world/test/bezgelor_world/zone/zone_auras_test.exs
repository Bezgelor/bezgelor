defmodule BezgelorWorld.Zone.ZoneAurasTest do
  @moduledoc """
  The low gravity and the space helmets of Farside, the Halon Ring and Palaver Point, and the low gravity of
  Fragment Zero's surface come with the place
  (`BezgelorWorld.Zone.ZoneAuras`): on entering, on walking into it, once, and they go when the player
  leaves it (GitHub #1433, #2414, #1459).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Store
  alias BezgelorWorld.Script.Commands
  alias BezgelorWorld.Spell.PropertyModifiers
  alias BezgelorWorld.Zone.ZoneAuras

  @farside 1421
  @halon_ring 1068
  @palaver_point 3519
  @fragment_zero 3180

  @farside_helmet 34_329
  @farside_gravity 32_477
  @halon_helmet 72_576
  @halon_gravity 51_514
  @halon_override 45_404
  @palaver_gravity 87_500
  @fragment_gravity 77_905
  @ours [
    @farside_helmet,
    @farside_gravity,
    @halon_helmet,
    @halon_gravity,
    @halon_override,
    @palaver_gravity,
    @fragment_gravity
  ]

  # WorldZones of Farside: two on the open ground, a landing at the Bio-Domes, a place in a Bio-Dome and
  # the hold of the Dustrunner (inside the crash site, inside the Farside Surface).
  @fatalis_fields 1476
  @shatter_ledge 1470
  @virtues_landing 2087
  @bio_dome 2037
  @dustrunner_hold 1506
  # Of the Halon Ring: Graylight, Wilderock on Apex-9, and Apex-9's three places without the helmet.
  @graylight 868
  @wilderock 2054
  @control_room 2061
  @avenger 2113
  @vault 2095

  # GravityMultiplier
  @gravity 130
  # DisguiseOutfit 9286's AMR_Helm_ShipHand_Bubble_Head is the outfit both helmets name.
  @helmet_outfit 9286
  # Anomaly Jump's aura, which `/c script aura` puts on in any zone: the zone runs its messages in order,
  # so once this one is on, everything sent before it has been handled.
  @control 24_881

  defp zone(world_id) do
    start_zone(
      world_id: world_id,
      instance_id: 870_000 + System.unique_integer([:positive]),
      load_timeout: 60_000
    )
  end

  defp player_in(zone, zone_id, id),
    do:
      enter(zone, connection(),
        id: id,
        position: {0.0, 500.0, 0.0},
        character: [world_zone_id: zone_id]
      )

  # The zone auras a player has. The zone keeps an aura for every effect row of a spell (87500 has two), so a
  # spell is named once for all its rows, and once more for each row that is on the player twice.
  defp held(zone, player) do
    rows =
      for %{spell4_id: s} = aura <- Instance.spell_state(zone, player)[:auras] || [],
          s in @ours,
          do: {s, aura[:effect_id]}

    twice = for {s, _row} <- rows -- Enum.uniq(rows), do: s
    Enum.sort(Enum.uniq(for {s, _row} <- rows, do: s) ++ twice)
  end

  defp info({world_id, instance_id}, player),
    do: GenServer.call(Instance.via_tuple(world_id, instance_id), :get_state).player_info[player]

  # The GravityMultiplier the player's auras give it.
  defp gravity(zone, player) do
    auras = zone |> info(player) |> Map.fetch!(:auras) |> Map.values()
    modifiers = Enum.filter(auras, &match?(%{modifier: %{property: @gravity}}, &1))
    PropertyModifiers.apply(%{@gravity => 1.0}, modifiers, 50)[@gravity]
  end

  defp helmet?(zone, player),
    do:
      zone
      |> info(player)
      |> Map.fetch!(:auras)
      |> Map.values()
      |> Enum.any?(&(&1[:outfit_info] == @helmet_outfit))

  defp assert_held(zone, player, spells, why) do
    spells = Enum.sort(spells)

    assert eventually(fn -> held(zone, player) == spells end, 5_000),
           "#{why}: #{inspect(held(zone, player))} instead of #{inspect(spells)}"
  end

  # Everything the zone was sent before this has been handled when it returns.
  defp settle(zone, player) do
    assert Commands.run(["aura", "#{@control}"], zone, player) =~ "on you"

    assert eventually(
             fn ->
               Enum.any?(Instance.spell_state(zone, player)[:auras], &(&1.spell4_id == @control))
             end,
             5_000
           )
  end

  # The rows this rests on: no aura runs out by itself, and the zones exist.
  test "the client's rows of the zone auras have no duration" do
    for {spell, _world, zones} <- ZoneAuras.auras() do
      assert [_ | _] = effects = Store.get_spell4_effects(spell)
      assert Enum.all?(effects, &((Map.get(&1, :durationTime) || 0) == 0)), "#{spell} runs out"
      for zone <- zones, do: assert({:ok, _} = Store.get(:zones, zone))
    end
  end

  test "Farside: helmet and low gravity on the open ground, not in the Bio-Domes nor in the Dustrunner" do
    zone = zone(@farside)
    player = player_in(zone, @fatalis_fields, 9_521)

    outside = [@farside_helmet, @farside_gravity]
    assert_held(zone, player, outside, "on entering the surface")
    assert_in_delta gravity(zone, player), 0.25, 0.001
    assert helmet?(zone, player)

    Instance.zone_entered(zone, player, @bio_dome)
    assert_held(zone, player, [], "in Bio-Dome 3")
    assert_in_delta gravity(zone, player), 1.0, 0.001
    refute helmet?(zone, player)

    Instance.zone_entered(zone, player, @virtues_landing)
    assert_held(zone, player, outside, "at Virtue's Landing")

    Instance.zone_entered(zone, player, @dustrunner_hold)
    assert_held(zone, player, [], "in the Dustrunner's hold")

    Instance.zone_entered(zone, player, @shatter_ledge)
    assert_held(zone, player, outside, "back on the surface")

    # Another place of the surface: the same auras, not cast again.
    before = aura_ids(zone, player)
    Instance.zone_entered(zone, player, @fatalis_fields)
    settle(zone, player)
    assert aura_ids(zone, player) == before
  end

  defp aura_ids(zone, player) do
    for %{spell4_id: s} = aura <- Instance.spell_state(zone, player)[:auras], s != @control do
      {s, aura.effect_unique_id}
    end
    |> Enum.sort()
  end

  test "the Halon Ring: low gravity everywhere but in the control room, the helmet but in three places" do
    zone = zone(@halon_ring)
    player = player_in(zone, @graylight, 9_522)

    outside = [@halon_helmet, @halon_gravity]
    assert_held(zone, player, outside, "in Graylight")
    assert_in_delta gravity(zone, player), 0.25, 0.001

    Instance.zone_entered(zone, player, @control_room)
    assert_held(zone, player, [@halon_gravity, @halon_override], "in the control room")
    assert_in_delta gravity(zone, player), 1.0, 0.001
    refute helmet?(zone, player)

    Instance.zone_entered(zone, player, @wilderock)
    assert_held(zone, player, outside, "in Wilderock")
    assert_in_delta gravity(zone, player), 0.25, 0.001

    for place <- [@avenger, @vault] do
      Instance.zone_entered(zone, player, place)
      assert_held(zone, player, [@halon_gravity], "in WorldZone #{place}")
    end
  end

  # A dead player casts nothing, so the zone they moved to while dead gave them no aura.
  test "a player who changes zone while dead has the place's auras on waking" do
    zone = zone(@farside)
    player = player_in(zone, @bio_dome, 9_527)
    settle(zone, player)
    assert held(zone, player) == []

    assert {:ok, :killed} = Instance.death_admin(zone, player, :kill)
    Instance.zone_entered(zone, player, @virtues_landing)
    Instance.resurrect(zone, player, BezgelorWorld.Death.flag(:wake_here))

    outside = [@farside_helmet, @farside_gravity]
    assert_held(zone, player, outside, "on waking at Virtue's Landing")
  end

  test "Palaver Point: low gravity, and a player who rejoins has it again" do
    zone = zone(@palaver_point)
    player = player_in(zone, 6019, 9_523)
    assert_held(zone, player, [@palaver_gravity], "at the Great Parley")
    assert_in_delta gravity(zone, player), 0.25, 0.001

    Instance.leave(zone, player)
    player = player_in(zone, 6016, 9_523)
    assert_held(zone, player, [@palaver_gravity], "after a rejoin")

    # A place the client reports that isn't Palaver Point.
    Instance.zone_entered(zone, player, @bio_dome)
    assert_held(zone, player, [], "outside Palaver Point")
  end

  # The landing 4619 lies inside the surface 4620. 4625 is where a player jumped too high indoors (the Incubation
  # Complex), 4629 a room of the Biomatics Chamber, 4633 one of the Life-Overseer's Creche, 4192 a Hazardous Area
  # inside the Creche and the Chamber.
  test "Fragment Zero: low gravity on the surface, not in its closed wings" do
    zone = zone(@fragment_zero)
    player = player_in(zone, 4619, 9_528)
    assert_held(zone, player, [@fragment_gravity], "at the landing")
    assert_in_delta gravity(zone, player), 0.25, 0.001

    for place <- [4625, 4629, 4633, 4192] do
      Instance.zone_entered(zone, player, place)
      assert_held(zone, player, [], "in WorldZone #{place}")
      assert_in_delta gravity(zone, player), 1.0, 0.001

      Instance.zone_entered(zone, player, 4620)
      assert_held(zone, player, [@fragment_gravity], "back on the surface from #{place}")
      assert_in_delta gravity(zone, player), 0.25, 0.001
    end
  end

  test "another world has none of them, whatever zone its player is in" do
    zone = start_zone()

    for {place, id} <- [
          {@fatalis_fields, 9_524},
          {@graylight, 9_525},
          {6016, 9_526},
          {4620, 9_529}
        ] do
      player = player_in(zone, place, id)
      settle(zone, player)
      assert held(zone, player) == []
    end
  end
end
