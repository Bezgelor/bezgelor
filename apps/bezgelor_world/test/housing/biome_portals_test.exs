defmodule BezgelorWorld.Housing.BiomePortalsTest do
  @moduledoc """
  The portals of the housing Biome plugs: every one of the 17 plugs stands the portal to the place it is made
  after, each faction is shown its own, and a use takes the player where the game sends that faction on that
  trip (`transport_ships.json`, `biome_portals`). The test process is the player's connection.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.TestHelpers

  alias BezgelorData.Housing, as: Data
  alias BezgelorDb.Housing, as: Db
  alias BezgelorProtocol.Connection
  alias BezgelorProtocol.Handler.{CharacterSelectHandler, WorldEntryHandler}
  alias BezgelorWorld.{Housing, Instances, TransportShips}
  alias BezgelorWorld.Housing.{Commands, Plugs}
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor, PortalPads}

  @open 625
  @exile 167
  @dominion 166
  # A 1x2 plot.
  @plot 1
  # The facing a plug is built at; at the others most Biome plugs draw a sign alone.
  @east 2

  # plug => {its name, the level of the trip, %{faction => the capital's ship to the same place, or the
  # WorldLocation2 it lands on}}. A faction that is left out has no portal there.
  @biomes %{
    354 => {"Biome: Ellevar", 14, %{@dominion => {:marker, 24_957}}},
    358 =>
      {"Biome: Halon Ring", 50, %{@exile => {:marker, 37_950}, @dominion => {:marker, 37_950}}},
    359 => {"Biome: Deradune", 14, %{@dominion => {:marker, 20_092}}},
    360 => {"Biome: Galeras", 14, %{@exile => {:marker, 15_422}}},
    361 => {"Biome: Celestion", 14, %{@exile => {:marker, 24_961}}},
    362 => {"Biome: Whitevale", 22, %{@exile => {:ship, 67_490}, @dominion => {:ship, 67_494}}},
    363 => {"Biome: Auroria", 14, %{@dominion => {:marker, 24_603}}},
    364 =>
      {"Biome: Crimson Isle", 50, %{@exile => {:ship, 67_480}, @dominion => {:ship, 67_491}}},
    380 => {"Biome: Algoroc", 14, %{@exile => {:marker, 4_497}}},
    381 => {"Biome: Levian Bay", 50, %{@exile => :platform, @dominion => :platform}},
    382 => {"Biome: Malgrave", 41, %{@exile => {:ship, 51_207}, @dominion => {:ship, 51_202}}},
    383 =>
      {"Biome: Northern Wilds", 50, %{@exile => {:ship, 67_489}, @dominion => {:ship, 67_501}}},
    506 =>
      {"Biome: Everstar Grove", 50,
       %{@exile => {:marker, 37_015}, @dominion => {:marker, 37_015}}},
    507 => {"Biome: Farside", 29, %{@exile => {:ship, 67_487}, @dominion => {:ship, 67_492}}},
    508 => {"Biome: Grimvault", 45, %{@exile => {:ship, 67_488}, @dominion => {:ship, 67_493}}},
    509 => {"Biome: Wilderrun", 35, %{@exile => {:ship, 47_459}, @dominion => {:ship, 47_505}}},
    546 => {"Biome: Arcterra", 50, %{@exile => {:ship, 70_782}, @dominion => {:ship, 70_783}}}
  }

  # The portal of `plug` a player of `faction` is shown, or nil.
  defp portal_of(plug, facing, faction) do
    shown =
      for %{kind: :biome_portal, creature_id: id} <- Plugs.prop_units(plug, facing),
          TransportShips.allowed?(TransportShips.biome_portal(id), faction),
          do: id

    assert length(shown) <= 1, "plug #{plug}: portals #{inspect(shown)} for faction #{faction}"
    List.first(shown)
  end

  defp landing({:ship, ship}), do: TransportShips.all()[ship].to |> Map.delete(:world_change)

  defp landing({:marker, id}) do
    {:ok, place} = BezgelorProtocol.Teleport.world_location(id)
    place
  end

  describe "the data" do
    test "the table names every Biome plug on sale" do
      named =
        for plug <- Data.plugs(),
            not Plugs.internal?(plug),
            name = Data.name(plug),
            name =~ ~r/^Biome: /,
            do: {plug.id, name}

      assert Map.new(named) == Map.new(@biomes, fn {id, {name, _, _}} -> {id, name} end)
    end

    test "each stands one portal for each faction that goes there" do
      for {plug, {name, _level, landings}} <- @biomes, faction <- [@exile, @dominion] do
        portal = portal_of(plug, @east, faction)

        if Map.has_key?(landings, faction),
          do: assert(portal, "#{name}: no portal for faction #{faction}"),
          else:
            assert(
              portal == nil,
              "#{name}: a portal for faction #{faction}, which has no landing"
            )
      end
    end

    test "each lands where the game sends the faction on that trip, and asks for the trip's level" do
      for {plug, {name, level, landings}} <- @biomes, {faction, expected} <- landings do
        creature = portal_of(plug, @east, faction)
        assert PortalPads.clickable_portal?(creature), "#{name}: #{creature} is not clicked"
        refute PortalPads.walk_in?(creature)

        assert {:ok, %{direction: :travel, levels: {^level, _}} = portal} =
                 Instances.portal(creature),
               "#{name} (#{creature}): #{inspect(Instances.portal(creature))}"

        to = TransportShips.destination_for(portal, faction)
        assert BezgelorProtocol.Teleport.valid_world?(to.world_id)

        if expected == :platform do
          # Star-Comm Basin: on the camp's platform, 8 m over the marker its job postings name (44371).
          {:ok, %{world_id: world, position: {mx, my, mz}}} =
            BezgelorProtocol.Teleport.world_location(44_371)

          assert %{world_id: ^world, position: {x, y, z}} = to
          assert :math.sqrt((x - mx) ** 2 + (z - mz) ** 2) < 20.0
          assert_in_delta y, my + 7.8, 0.5
        else
          assert Map.take(to, [:world_id, :position]) ==
                   Map.take(landing(expected), [:world_id, :position]),
                 "#{name} for faction #{faction}: #{inspect(to)}"
        end
      end
    end

    test "every portal of the file stands on a plug, and none is a ship" do
      standing =
        for {plug, _} <- @biomes,
            %{kind: :biome_portal, creature_id: id} <- Plugs.prop_units(plug, @east),
            uniq: true,
            do: id

      assert Enum.sort(standing) == TransportShips.biome_portals() |> Map.keys() |> Enum.sort()
      assert Map.take(TransportShips.all(), standing) == %{}
    end

    test "a ship a portal names that is not in the file leaves the portal out" do
      ships = %{1 => %{creature: 1, to: %{world_id: 51, world_change: true}}}

      assert TransportShips.parse_biome_portals(
               [
                 %{"creature" => 10, "faction" => 167, "to" => %{"ship" => 1}},
                 %{"creature" => 11, "to" => %{"ship" => 2}},
                 %{
                   "creature" => 12,
                   "to_by_faction" => %{"166" => %{"ship" => 1}, "167" => %{"ship" => 2}}
                 }
               ],
               ships
             ) == %{10 => %{creature: 10, faction: 167, to: %{world_id: 51}}}
    end
  end

  # A character of `faction` at home; its connection state.
  defp at_home(faction, level) do
    {account, character} =
      account_with_character(%{
        faction_id: faction,
        race: 1,
        level: level,
        world_id: @open,
        world_zone_id: 0
      })

    env = Application.get_env(:bezgelor_world, :housing_build_ms)
    Application.put_env(:bezgelor_world, :housing_build_ms, 40)

    on_exit(fn ->
      if env,
        do: Application.put_env(:bezgelor_world, :housing_build_ms, env),
        else: Application.delete_env(:bezgelor_world, :housing_build_ms)

      for {world, id} <- [{@open, 1}] ++ Enum.map(Instances.list(), & &1.key) do
        Instances.force_reset({world, id})
        InstanceSupervisor.stop_instance(world, id)
      end
    end)

    state = %Connection{
      connection_type: :world,
      state: :authenticated,
      buffer: <<>>,
      session_data: %{account_id: account.id}
    }

    {:reply_multi_world_encrypted, _, state} =
      CharacterSelectHandler.handle(<<character.id::little-64>>, state)

    {_, state} = Commands.run(["home"], enter_world(state))
    {character, enter_world(state)}
  end

  defp enter_world(state) do
    {:reply_multi_world_encrypted, _packets, state} = WorldEntryHandler.handle(<<>>, state)
    state
  end

  defp zone(%{session_data: %{zone_key: {world, id}}}),
    do: :sys.get_state(Instance.via_tuple(world, id))

  defp hidden(%{session_data: %{zone_key: key, entity_guid: guid}}),
    do: Instance.hidden_units(key, guid)

  # The biome portals that stand in the player's residence, `%{creature_id => {unit_id, position}}`.
  defp portals(state) do
    for {unit,
         %{
           entity: %{creature_id: creature, position: position},
           spawn_def: %{housing: %{kind: :biome_portal}}
         }} <-
          zone(state).zone_creatures.creatures,
        into: %{},
        do: {creature, {unit, position}}
  end

  # The player walks to `position`, for the zone and for the connection.
  defp walk(state, position) do
    :ok =
      Instance.player_moved(
        state.session_data.zone_key,
        state.session_data.entity_guid,
        position,
        nil
      )

    put_in(state.session_data.entity.position, position)
  end

  describe "at home" do
    for {faction, own, other} <- [{167, 56_534, 56_624}, {166, 56_624, 56_534}] do
      test "a player of faction #{faction} is shown its own Whitevale portal, uses it and lands with its ship" do
        {_character, state} = at_home(unquote(faction), 30)
        {_, state} = Commands.run(["plug", "#{@plot}", "362"], state)
        wait_until(fn -> map_size(portals(state)) == 2 end, 5_000)
        %{unquote(own) => {own, {x, y, z}}, unquote(other) => {other, _}} = portals(state)

        wait_until(fn -> MapSet.member?(hidden(state), other) end, 2_000)
        refute MapSet.member?(hidden(state), own)

        # Out of reach: nothing.
        state = walk(state, {x + 60.0, y, z})

        :ok =
          Instance.activate_unit(
            state.session_data.zone_key,
            state.session_data.entity_guid,
            own,
            :cast
          )

        refute_receive {:use_portal, _}, 2_500

        state = walk(state, {x + 2.0, y, z})

        :ok =
          Instance.activate_unit(
            state.session_data.zone_key,
            state.session_data.entity_guid,
            own,
            :cast
          )

        assert_receive {:use_portal, ^own}, 5_000

        # The other faction's leads nowhere.
        assert {[], ^state} = Instances.portal_interact(state, other)

        ship = TransportShips.all()[if(unquote(faction) == 167, do: 67_490, else: 67_494)].to
        {[_ | _], travelled} = Instances.portal_interact(state, own)

        assert %{location: %{world_id: world, position: arrival}} =
                 travelled.session_data.pending_teleport

        assert {world, arrival} == {ship.world_id, ship.position}
      end
    end

    test "too low a level is refused with the message, and stays home" do
      {_character, state} = at_home(@exile, 21)
      {_, state} = Commands.run(["plug", "#{@plot}", "362"], state)
      wait_until(fn -> map_size(portals(state)) == 2 end, 5_000)
      {unit, position} = portals(state)[56_534]
      state = walk(state, position)
      error = BezgelorProtocol.Packets.World.ServerGenericError.opcode()
      assert {[{^error, _}], after_use} = Instances.portal_interact(state, unit)
      assert after_use.session_data[:pending_teleport] == state.session_data[:pending_teleport]
    end

    test "Malgrave's one portal lands each faction at its own landing" do
      for {faction, ship} <- [{@exile, 51_207}, {@dominion, 51_202}] do
        {_character, state} = at_home(faction, 45)
        {_, state} = Commands.run(["plug", "#{@plot}", "382"], state)
        wait_until(fn -> map_size(portals(state)) == 1 end, 5_000)
        {unit, position} = portals(state)[56_535]
        refute MapSet.member?(hidden(state), unit)
        {[_ | _], travelled} = state |> walk(position) |> Instances.portal_interact(unit)

        assert travelled.session_data.pending_teleport.location.position ==
                 TransportShips.all()[ship].to.position
      end
    end

    test "the plug removed, its portals go, and the vendor of the other faction stays hidden" do
      {character, state} = at_home(@exile, 30)
      limited = fn -> zone(state).faction_limited end
      vendors = limited.()
      assert Enum.sort(Map.values(vendors)) == [@dominion, @exile]

      {_, state} = Commands.run(["plug", "#{@plot}", "362"], state)
      wait_until(fn -> map_size(limited.()) == 4 end, 5_000)
      assert Map.take(limited.(), Map.keys(vendors)) == vendors

      assert %{plug_item_id: 362} =
               Db.load(Housing.residence_of(character.id).id).plots |> plot(@plot)

      {_, _state} = Commands.run(["unplug", "#{@plot}"], state)
      wait_until(fn -> portals(state) == %{} end, 5_000)
      assert limited.() == vendors
    end
  end

  defp plot(plots, index), do: Enum.find(plots, &(&1.index == index))
end
