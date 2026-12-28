defmodule BezgelorWorld.Zone.MountVehicleAndFlairTest do
  @moduledoc """
  What a ride looks like: the UnitVehicle that poses the rider (a Grinder's rider did not hold its
  handlebars), and the flair the player chose for the mount (issue 2638: it was saved and never shown).
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorData.Store
  alias BezgelorDb.PetCustomisations
  alias BezgelorProtocol.{PacketReader, PacketWriter}
  alias BezgelorProtocol.Packets.World.{ServerEntityCreate, ServerEntityVisualUpdate}
  alias BezgelorWorld.Handler.PetHandler
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor, Mounts}

  # [PMOUNT] Summon Spell - Ground Mount - Grinder: Creature2 11085.
  @grinder 18_990
  # [PMOUNT] Summon Spell - Pumera (Grey), an animal whose spell names a bike's vehicle.
  @pumera 84_083
  # GoGo Hover Board - Mount Spell.
  @gogo_board 69_410

  @ground 1
  @board 2

  # PetFlair rows {id, ItemDisplay}: the Lopp front and back, the Strain sides (left and right have
  # their own models), and the GoGo board's front, back and sides.
  @front {1, 6992}
  @back {2, 6993}
  @sides {10, 7813, 7814}
  @board_front 22
  @board_back 23
  @board_sides 24

  @rider EntityId.player(91)
  @watcher EntityId.player(92)

  # The SummonMount effect of a mount spell, as the caster hands it to the zone.
  defp effect(spell4_id) do
    row = Enum.find(Store.get_spell4_effects(spell4_id), &(&1.effectType == 0x24))

    %{
      spell4_id: spell4_id,
      creature_id: row.dataBits00,
      vehicle_id: Map.get(row, :dataBits01, 0),
      item_display_id: Map.get(row, :dataBits04, 0)
    }
  end

  defp summon(spell4_id, character_id \\ nil) do
    player = %{
      guid: @rider,
      position: {1.0, 2.0, 3.0},
      rotation: {0.0, 0.0, 0.0},
      faction: 167,
      character_id: character_id
    }

    Mounts.summon(player, effect(spell4_id), 0x9001)
  end

  describe "the vehicle that poses the rider" do
    test "the Grinder is a bike: its creature's vehicle, not the plain saddle of its spell" do
      assert effect(@grinder).vehicle_id == 1

      {mount, [{:all, %ServerEntityCreate{} = create} | _]} = summon(@grinder)

      assert mount.vehicle_id == 167
      assert create.unit_vehicle_id == 167
      assert {:ok, %{vehicleTypeEnum: 1}} = Store.get_unit_vehicle(mount.vehicle_id)
    end

    test "a Pumera is an animal, though its spell names a bike's vehicle" do
      assert effect(@pumera).vehicle_id == 167
      assert {%{vehicle_id: 1}, _} = summon(@pumera)
    end

    test "a creature that names no vehicle rides on its spell's" do
      row = %{spell4_id: @grinder, creature_id: 999_999, vehicle_id: 320, item_display_id: 0}
      player = %{guid: @rider, position: {1.0, 2.0, 3.0}, rotation: nil, faction: 167}
      assert {%{vehicle_id: 320}, _} = Mounts.summon(player, row, 0x9001)
    end
  end

  describe "the chosen flair" do
    setup do
      {_account, character} = account_with_character()
      {:ok, character: character}
    end

    defp choose(character, type, object_id, flair_ids) do
      flair_ids
      |> Enum.with_index()
      |> Enum.map(fn {id, slot} -> PetCustomisations.set_flair(character.id, type, object_id, slot, id) end)
      |> List.last()
    end

    test "a ground mount wears it, each side with its own model", %{character: character} do
      {front, front_display} = @front
      {back, back_display} = @back
      {sides, left_display, right_display} = @sides
      choose(character, @ground, @grinder, [front, back, sides, sides])

      {mount, [{:all, %ServerEntityCreate{} = create} | _]} = summon(@grinder, character.id)

      worn = [
        {66, front_display, 0, 0},
        {67, back_display, 0, 0},
        {68, left_display, 0, 0},
        {69, right_display, 0, 0}
      ]

      assert create.visible_items == worn
      assert Mounts.pilot_visuals(mount) == []
      # A player who arrives later sees it too.
      assert [%ServerEntityCreate{visible_items: ^worn} | _] = Mounts.introduce(mount)
    end

    test "another mount's flair, or none, leaves the mount bare", %{character: character} do
      choose(character, @ground, @pumera, [elem(@front, 0)])
      {_, [{:all, create} | _]} = summon(@grinder, character.id)
      assert create.visible_items == []
    end

    test "a hoverboard's is worn by its pilot, with the board", %{character: character} do
      choose(character, @board, @gogo_board, [@board_front, @board_back, @board_sides])
      {mount, [{:all, create} | _]} = summon(@gogo_board, character.id)

      assert create.visible_items == []
      assert [{65, _board, 0, 0}, {66, _, 0, 0}, {67, _, 0, 0}, {68, 7049, 0, 0}] = Mounts.pilot_visuals(mount)
    end
  end

  test "a flair without a model for the right side shows nothing there" do
    mount = %{vehicle_id: 1}

    for id <- [elem(@front, 0), elem(@back, 0), elem(@sides, 0)], slot <- 0..3 do
      {:ok, flair} = Store.get_pet_flair(id)
      flairs = List.replace_at([0, 0, 0, 0], slot, id)
      display = if slot == 3, do: flair.itemDisplayId01, else: flair.itemDisplayId00
      expected = if display > 0, do: [{66 + slot, display, 0, 0}], else: []
      assert Mounts.mount_visuals(Map.put(mount, :flairs, flairs)) == expected
    end
  end

  describe "changing flair while riding" do
    setup do
      world_id = 960_000 + System.unique_integer([:positive])
      {:ok, _} = InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "Test"})
      on_exit(fn -> InstanceSupervisor.stop_instance(world_id, 1) end)

      {_account, character} = account_with_character()
      zone = {world_id, 1}
      enter(zone, :rider, @rider, character)
      enter(zone, :watcher, @watcher, %{character | id: character.id + 1_000_000})
      {:ok, zone: zone, character: character}
    end

    defp enter(zone, tag, guid, character) do
      test = self()

      conn =
        spawn_link(fn ->
          Stream.repeatedly(fn ->
            receive do
              {:"$gen_cast", {:send_packet, opcode, data}} -> send(test, {:sent, tag, opcode, data})
              _ -> :ok
            end
          end)
          |> Stream.run()
        end)

      player = %Entity{
        guid: guid,
        type: :player,
        name: "P",
        level: 10,
        position: {1000.0, 10.0, 1000.0},
        rotation: {0.0, 0.0, 0.0},
        health: 100,
        max_health: 100
      }

      :ok = Instance.enter(zone, player, character, conn)
    end

    # Ride `spell4_id` as the zone does when the summon spell lands.
    defp ride({world_id, instance_id} = zone, spell4_id) do
      Instance.cast_spell(zone, @rider, %{spell4_id: spell4_id, user_initiated: false})
      pid = GenServer.whereis(Instance.via_tuple(world_id, instance_id))

      BezgelorWorld.TestHelpers.wait_until(fn ->
        match?(%{}, :sys.get_state(pid).player_info[@rider].mount)
      end, 6_000)

      :sys.get_state(pid).player_info[@rider].mount
    end

    # The next visual update `tag` gets for `unit` that wears `slot`.
    defp visuals_of(tag, unit, slot) do
      receive do
        {:sent, ^tag, :server_entity_visual_update, data} ->
          {:ok, update, _} = ServerEntityVisualUpdate.read(PacketReader.new(data))

          if update.unit_id == unit and List.keymember?(update.item_visuals, slot, 0),
            do: update,
            else: visuals_of(tag, unit, slot)
      after
        5_000 -> flunk("#{tag} got no visual update for unit #{unit} with ItemSlot #{slot}")
      end
    end

    # ClientPetCustomisation as the client writes it, through its handler.
    defp send_choice({world_id, instance_id}, character, type, object_id, slot, flair_id) do
      payload =
        PacketWriter.new()
        |> PacketWriter.write_bits(type, 2)
        |> PacketWriter.write_bits(object_id, 32)
        |> PacketWriter.write_bits(slot, 16)
        |> PacketWriter.write_bits(flair_id, 14)
        |> PacketWriter.to_binary()

      state = %{
        session_data: %{
          account_id: character.account_id,
          character_id: character.id,
          character: character,
          in_world: true,
          world_id: world_id,
          instance_id: instance_id,
          entity_guid: @rider
        }
      }

      PetHandler.Customisation.handle(payload, state)
    end

    test "a ground mount shows the new flair to everyone at once", %{zone: zone, character: character} do
      {front, display} = @front
      {:ok, _} = BezgelorDb.Collections.unlock_character_mount(character.id, @grinder, "test")
      {:ok, _} = BezgelorWorld.Appearance.Pets.unlock_flair(character.id, front)
      mount = ride(zone, @grinder)

      send_choice(zone, character, @ground, @grinder, 0, front)

      for tag <- [:rider, :watcher] do
        update = visuals_of(tag, mount.guid, 66)
        assert update.item_visuals == [{66, display, 0, 0}]
        # The message replaces the unit's look: it names the mount's own creature and model.
        assert update.creature_id == mount.creature_id
        assert update.display_info == mount.display_info
      end
    end

    test "a hoverboard shows it on the rider, and keeps the board", %{zone: zone, character: character} do
      ride(zone, @gogo_board)

      pet = PetCustomisations.set_flair(character.id, @board, @gogo_board, 0, @board_front)
      Instance.mount_flair(zone, @rider, pet)

      for tag <- [:rider, :watcher] do
        assert List.keymember?(visuals_of(tag, @rider, 66).item_visuals, 65, 0)
      end
    end
  end
end
