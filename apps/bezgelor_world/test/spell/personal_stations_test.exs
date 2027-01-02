defmodule BezgelorWorld.Spell.PersonalStationsTest do
  @moduledoc """
  What the store's items put down for their user: the two personal stations (`Spell.Summons.station/2`), which only their
  owner has, and the toys whose spells the client's tables describe in full (the Crate of Fireworks, the Pot O' Shinies,
  Betsy's Kite).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Store
  alias BezgelorWorld.Bank.Access
  alias BezgelorWorld.{Crafting, Interaction}
  alias BezgelorWorld.Spell.Summons

  @moduletag :database

  # The items' spells and their units: the Personal Banking Terminal (77726) and Runecrafting Station (81275).
  @terminal_item 77_726
  @terminal_spell 82_069
  @terminal 71_447
  @rune_item 81_275
  @rune_spell 82_386
  @rune_station 71_681

  @crate_spell 83_626
  @crate 72_567
  @pot_spell 85_693
  @pot 73_719
  @kite_spell 87_413
  @kite 75_106

  @at {1000.0, 10.0, 1000.0}
  @other 7_702

  setup do
    zone = start_zone()
    owner = enter(zone, connection(), position: @at)
    %{zone: zone, owner: owner}
  end

  defp state({world_id, instance_id}),
    do: Instance.via_tuple(world_id, instance_id) |> GenServer.whereis() |> :sys.get_state()

  # The unit is there once the cast bar (3 s; the toys 1.5 s) is over.
  defp use_spell(zone, guid, spell4_id, creature_id) do
    before = Enum.map(creatures_of(zone, creature_id, @at), & &1.entity.guid)

    Instance.cast_spell(zone, guid, %{
      spell4_id: spell4_id,
      target_id: guid,
      client_cast_id: 1,
      user_initiated: false
    })

    eventually(
      fn -> Enum.find(creatures_of(zone, creature_id, @at), &(&1.entity.guid not in before)) end,
      6_000
    )
  end

  defp session({world_id, instance_id}, guid, position),
    do: %{
      world_id: world_id,
      instance_id: instance_id,
      entity_guid: guid,
      entity: %{position: position},
      character_id: 0
    }

  # The units a connection has been shown (ServerEntityCreate: the unit id, 32 bits).
  defp shown(packets),
    do: for({:server_entity_create, <<guid::little-32, _::binary>>} <- packets, do: guid)

  test "the items cast the spells that put the stations" do
    for {item, spell} <- [{@terminal_item, @terminal_spell}, {@rune_item, @rune_spell}],
        do: assert(%{spell4IdOnActivate: ^spell} = Store.get_item_special(item))
  end

  test "a station stands before its user and turned to them; any other spell and any creature has none" do
    caster = %{guid: 5, type: :player, position: {10.0, 2.0, 20.0}, rotation: {0.0, 0.0, 0.0}}
    assert [{:summon_creature, 5, summon}] = Summons.station(%{id: @terminal_spell}, caster)

    assert %{creature_id: @terminal, duration_ms: 180_000, personal: true, position: {x, 2.0, z}} =
             summon

    assert_in_delta x, 10.0, 0.001
    # (a unit at rest looks down the -z axis)
    assert_in_delta z, 17.5, 0.001
    assert_in_delta summon.yaw, :math.pi(), 0.001

    assert Summons.station(%{id: 38_860}, caster) == []
    assert Summons.station(%{id: @terminal_spell}, %{caster | type: :creature}) == []
  end

  test "the banking terminal opens its owner's bank for three minutes; another player neither sees nor uses it",
       ctx do
    other = enter(ctx.zone, connection(), id: @other, position: @at)
    packets_so_far(ctx.zone, ctx.owner)
    packets_so_far(ctx.zone, other)

    assert %{entity: %{guid: terminal, position: position}} =
             use_spell(ctx.zone, ctx.owner, @terminal_spell, @terminal)

    assert_in_delta Interaction.distance(@at, position), 2.5, 0.6

    # Shown to the owner alone. (Both connections are this test's; what each was sent stands ahead of its own marker.)
    seen = shown(packets_so_far(ctx.zone, ctx.owner) ++ packets_so_far(ctx.zone, other))
    assert Enum.count(seen, &(&1 == terminal)) == 1

    assert {:ok, session} = Access.open(session(ctx.zone, ctx.owner, @at), terminal)
    assert Access.open?(session)
    assert Access.open(session(ctx.zone, other, @at), terminal) == {:error, :no_unit}

    # Its time is up.
    state = state(ctx.zone)
    assert %{owner: owner, expires_at: expires_at} = state.summons[terminal]
    assert owner == ctx.owner
    assert_in_delta expires_at - System.monotonic_time(:millisecond), 180_000, 10_000
    assert BezgelorWorld.Zone.Summons.tick(state, expires_at - 1).summons == state.summons
    assert BezgelorWorld.Zone.Summons.tick(state, expires_at).summons == %{}
    assert script_errors(ctx.zone) == []
  end

  test "a station on a floor off the terrain keeps its user's height", ctx do
    {world_id, _} = ctx.zone
    {x, y, z} = @at
    unit = use_spell(ctx.zone, ctx.owner, @terminal_spell, @terminal)
    ground = BezgelorData.Terrain.height_at(world_id, x, z)

    assert Map.get(unit.spawn_def, :keep_height, false) ==
             BezgelorWorld.Zone.Summons.off_ground?(world_id, unit.entity.position)

    if ground do
      refute BezgelorWorld.Zone.Summons.off_ground?(world_id, {x, ground + 0.5, z})
      assert BezgelorWorld.Zone.Summons.off_ground?(world_id, {x, ground + 4.0, z})
      assert BezgelorWorld.Zone.Summons.off_ground?(world_id, {x, ground - 4.0, z})
    end

    # No terrain known: the user's own height.
    assert BezgelorWorld.Zone.Summons.off_ground?(nil, {x, y, z})
  end

  test "a second terminal takes the place of the first, and leaves another player's and the rune station",
       ctx do
    other = enter(ctx.zone, connection(), id: @other, position: @at)
    first = use_spell(ctx.zone, ctx.owner, @terminal_spell, @terminal).entity.guid
    theirs = use_spell(ctx.zone, other, @terminal_spell, @terminal).entity.guid
    runes = use_spell(ctx.zone, ctx.owner, @rune_spell, @rune_station).entity.guid

    assert state(ctx.zone).summons |> Map.keys() |> Enum.sort() ==
             Enum.sort([first, theirs, runes])

    # (the item's own cooldown is five minutes; the summon is asked of the zone's module)
    [{:summon_creature, _, again}] =
      Summons.station(%{id: @terminal_spell}, %{
        guid: ctx.owner,
        type: :player,
        position: @at,
        rotation: {0.0, 0.0, 0.0}
      })

    {after_it, [_new]} =
      BezgelorWorld.Zone.Summons.summon(state(ctx.zone), ctx.owner, again,
        now: System.monotonic_time(:millisecond)
      )

    assert Enum.count(after_it.summons, &match?({_, %{owner: _, creature_id: @terminal}}, &1)) ==
             2

    refute Map.has_key?(after_it.summons, first)
    assert Map.has_key?(after_it.summons, theirs)
    assert Map.has_key?(after_it.summons, runes)
  end

  # The item's use, as the bags send it.
  defp use_item(zone, guid, spell4_id),
    do:
      Instance.use_item(
        zone,
        guid,
        %{spell4_id: spell4_id, tier: 1, target_id: guid, client_cast_id: 1, position: @at},
        0,
        %{}
      )

  test "no station goes up in a fight, from a mount, a vehicle or a taxi, or in a match; the ride stays",
       ctx do
    %{zone: zone, owner: owner} = ctx
    free = state(zone)
    in_info = fn key -> &put_in(&1.player_info[owner][key], %{guid: 1, creature_id: 1}) end

    refused = [
      fight: &%{&1 | players_in_combat: MapSet.put(&1.players_in_combat, owner)},
      mount: in_info.(:mount),
      vehicle: in_info.(:vehicle),
      taxi: in_info.(:taxi),
      match: &Map.put(&1, :pvp, %{state: :in_progress}),
      # (a battleground's map without a match: the Walatiki Temple)
      map: &%{&1 | zone_id: 797}
    ]

    # What the client is told: in combat, piloting, embarked, on a taxi, prerequisites.
    said = %{fight: 0x3B, mount: 0x43, vehicle: 0x45, taxi: 0x47, match: 0x11, map: 0x11}

    for {where, put_in_place} <- refused, spell <- [@terminal_spell, @rune_spell] do
      packets_so_far(zone, owner)

      # The reply comes from the zone's own state as it would be: nothing else runs on it.
      {:reply, result, after_it} =
        Instance.handle_call(
          {:use_item, owner, %{spell4_id: spell, tier: 1, target_id: owner, client_cast_id: 1}, 0,
           %{}},
          {self(), make_ref()},
          put_in_place.(free)
        )

      assert {where, result} == {where, :refused}

      results =
        for {:server_spell_cast_result, <<_cast::little-32, rest::little-32>>} <-
              packets_so_far(zone, owner),
            do: {Bitwise.band(rest, 0x3FFFF), Bitwise.bsr(rest, 18)}

      assert {where, results} == {where, [{spell, said[where]}]}
      assert after_it.player_info[owner][:mount] == put_in_place.(free).player_info[owner][:mount]
    end

    assert BezgelorWorld.Zone.Summons.summons(state(zone)) == %{}
    assert use_item(zone, owner, @terminal_spell) == :started
  end

  test "a station goes when its owner leaves the zone", ctx do
    other = enter(ctx.zone, connection(), id: @other, position: @at)
    mine = use_spell(ctx.zone, ctx.owner, @terminal_spell, @terminal).entity.guid
    theirs = use_spell(ctx.zone, other, @terminal_spell, @terminal).entity.guid

    Instance.leave(ctx.zone, ctx.owner)

    assert eventually(fn -> Map.keys(state(ctx.zone).summons) == [theirs] end, 5_000)
    refute mine in Map.keys(state(ctx.zone).zone_creatures.creatures)
  end

  test "runes are made at its owner's runecrafting station", ctx do
    %{entity: %{guid: station}} = use_spell(ctx.zone, ctx.owner, @rune_spell, @rune_station)
    assert {:ok, unit} = Interaction.unit(session(ctx.zone, ctx.owner, @at), station)

    assert Crafting.station_serves?(unit.creature_id, %{
             tradeSkillId: BezgelorData.Tradeskills.id(:runecrafting)
           })

    assert Interaction.in_range?(session(ctx.zone, ctx.owner, @at), unit.position)
    assert Interaction.unit(session(ctx.zone, player_guid(@other), @at), station) == :error
  end

  for {name, spell, creature} <- [
        {"Crate of Fireworks", @crate_spell, @crate},
        {"Pot O' Shinies", @pot_spell, @pot}
      ] do
    test "the #{name} stands for a minute, for everyone, and can be used", ctx do
      other = enter(ctx.zone, connection(), id: @other, position: @at)

      assert %{entity: %{guid: toy}} =
               use_spell(ctx.zone, ctx.owner, unquote(spell), unquote(creature))

      assert %{expires_at: expires_at} = state(ctx.zone).summons[toy]
      assert_in_delta expires_at - System.monotonic_time(:millisecond), 60_000, 5_000
      assert {:ok, _} = Interaction.unit(session(ctx.zone, other, @at), toy)

      {:ok, %{spell4IdActivate00: use}} = Store.get_creature_full(unquote(creature))
      packets_so_far(ctx.zone, other)
      Instance.activate_unit(ctx.zone, other, toy)
      await_spell_start(use, 5_000)
    end
  end

  test "Betsy's Kite flies for 26 seconds and stays behind on the way to another map", ctx do
    Instance.cast_spell(ctx.zone, ctx.owner, %{
      spell4_id: @kite_spell,
      target_id: ctx.owner,
      client_cast_id: 1,
      user_initiated: false
    })

    pet = fn -> state(ctx.zone).player_info[ctx.owner].vanity_pet end
    assert %{creature_id: @kite, until: until} = eventually(pet, 5_000)
    assert_in_delta until - System.monotonic_time(:millisecond), 26_000, 3_000

    # The connection brings the pet it knows of along; of this one it is told that there is none.
    said = Stream.repeatedly(fn -> vanity_pet_said() end) |> Enum.take_while(&(&1 != :nothing))
    assert List.last(said) == nil

    later = fn ms ->
      state = state(ctx.zone)

      state =
        put_in(
          state.player_info[ctx.owner].vanity_pet.until,
          System.monotonic_time(:millisecond) + ms
        )

      BezgelorWorld.Zone.AppearanceHooks.follow_owners(state).player_info[ctx.owner].vanity_pet
    end

    assert %{creature_id: @kite} = later.(5_000)
    assert later.(-1) == nil
  end

  defp vanity_pet_said do
    receive do
      {:connection_message, {:vanity_pet, pet}} -> pet
    after
      500 -> :nothing
    end
  end
end
