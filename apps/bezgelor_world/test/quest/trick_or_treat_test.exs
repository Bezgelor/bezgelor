defmodule BezgelorWorld.Quest.TrickOrTreatTest do
  @moduledoc """
  "Trick or Treat" (Shade's Eve; Exile 9772 in Thayd, Dominion 9732 in Illium): "Collect candy from Candy Bowls on
  different housing sky plots", an ActivateTargetGroupChecklist of 8 on the Candy Bowl (creature 66088), the active prop
  of eight decor (HousingDecorInfo 1830 to 1837).

  The house's own decor list sells the bowls: the client shows them while their unlock holds (prerequisite 35911, the
  public event 648 of Shade's Eve). Here an owner buys one with the client's message and sets it up, and a guest takes
  candy from it. Who gives the quests is `BezgelorWorld.LiveEvents.EventQuestsInSeasonTest`'s; how a step of this kind
  counts homes is `BezgelorWorld.Quest.CommercialCarolingTest`'s.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.ScriptCase, only: [eventually: 2, script_errors: 1]

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorData.Housing
  alias BezgelorProtocol.PacketWriter
  alias BezgelorWorld.Handler.HousingHandler
  alias BezgelorWorld.Instances
  alias BezgelorWorld.LiveEvents
  alias BezgelorWorld.Quest.{MemoryStore, TaskHandIn}
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @dominion 9_732
  @exile 9_772
  @bowl 66_088
  @bowls 1830..1837
  @price 5000
  @house 1229

  test "the eight Candy Bowls are sold by the house itself, for the event the client is told of" do
    for id <- @bowls do
      assert %{creature2IdActiveProp: @bowl, cost: @price, costCurrencyTypeId: 1} =
               info = Housing.decor(id)

      assert BezgelorWorld.Housing.Rules.sold?(info)
      assert info.prerequisiteIdUnlock == 35_911
    end

    assert %{public_event_ids: [648]} =
             Enum.find(LiveEvents.definitions(), &(&1.id == "shades_eve"))
  end

  test "both quests have somebody who takes them back" do
    refute is_map_key(TaskHandIn.absent(), @dominion)
    refute is_map_key(TaskHandIn.absent(), @exile)
  end

  for {side, quest, faction} <- [{"a Dominion", @dominion, 166}, {"an Exile", @exile, 167}] do
    test "a bowl bought at home gives #{side} guest candy, and the owner none" do
      quest = unquote(quest)
      {_, host} = account_with_character(%{level: 14, faction_id: unquote(faction)})
      {_, guest} = account_with_character(%{level: 14, faction_id: unquote(faction)})
      on_exit(fn -> Enum.each([host, guest], &MemoryStore.reset(&1.id)) end)

      {:ok, residence} = BezgelorWorld.Housing.ensure_residence(host)
      {:ok, _} = BezgelorDb.Inventory.modify_currency(host.id, 1, @price)
      key = start_home(residence)
      owner = join(key, host, quest)

      {:ok, _} =
        HousingHandler.handle(
          :client_housing_decor_update,
          buy(residence.id, 1830, {23.5, 0.29, 39.85}),
          session(host, key)
        )

      assert [bowl] = bowls(key)
      assert %{entity: %{creature_id: @bowl, position: beside}} = Instance.get_creature(key, bowl)
      assert BezgelorDb.Inventory.money(host.id)[1] == 0

      Instance.leave(key, owner)
      Instance.activate_unit(key, join(key, host, quest, beside), bowl, :cast, 1)
      Instance.activate_unit(key, join(key, guest, quest, beside), bowl, :cast, 1)

      assert eventually(fn -> progress(guest, quest) == [1] end, 8_000),
             inspect(progress(guest, quest))

      # The owner's use came first, so it has been dealt with by now.
      assert progress(host, quest) == [0]
      assert script_errors(key) == []
    end
  end

  # The zone of a residence.
  defp start_home(residence) do
    instance_id = 510_000 + System.unique_integer([:positive])
    key = {@house, instance_id}

    {:ok, _pid} =
      InstanceSupervisor.start_instance(@house, instance_id, %{
        id: @house,
        name: "Residence test",
        instance: %{owner: {:residence, residence.id}}
      })

    Instance.info(key)

    on_exit(fn ->
      InstanceSupervisor.stop_instance(@house, instance_id)
      Instances.force_reset(key)
    end)

    key
  end

  # The units of the usable decor that stands in the home.
  defp bowls({world_id, instance_id}) do
    {:ok, props} = GenServer.call(Instance.via_tuple(world_id, instance_id), {:housing, :props})
    Map.values(props)
  end

  # The connection's state, as the client's messages find it.
  defp session(character, {world_id, instance_id}) do
    %{
      session_data: %{
        character_id: character.id,
        character: character,
        character_name: character.name,
        entity_guid: EntityId.player(character.id),
        world_id: world_id,
        instance_id: instance_id
      }
    }
  end

  # ClientHousingDecorUpdate (Create) that buys one decor and places it freely, as the client writes it
  # (`ClientHousing`): operation, count, realm, residence, no decor id yet; type 4, mannequin, flags, hook and plot;
  # scale, position and rotation; decor info, prop, parent and colour; paid without a service token.
  defp buy(residence_id, decor_info_id, {x, y, z}) do
    fields =
      [{0, 3}, {1, 32}, {1, 14}, {residence_id, 64}, {0, 64}] ++
        [{4, 32}, {0, 32}, {0, 32}, {0, 32}, {0x7FFF_FFFF, 32}] ++
        [1.0, x, y, z, 0.0, 0.0, 0.0, 1.0] ++
        [{decor_info_id, 32}, {0, 32}, {0, 64}, {0, 14}, {0, 1}]

    fields
    |> Enum.reduce(PacketWriter.new(), fn
      {value, bits}, writer -> PacketWriter.write_bits(writer, value, bits)
      float, writer -> PacketWriter.write_float32_bits(writer, float)
    end)
    |> PacketWriter.to_binary()
  end

  defp join(key, character, quest, position \\ {1527.0, -700.0, 1340.0}) do
    MemoryStore.save_quest(character.id, %{
      id: quest,
      state: 1,
      flags: 2,
      objectives: [0],
      reset: nil
    })

    entity = %Entity{
      guid: EntityId.player(character.id),
      type: :player,
      name: character.name,
      level: character.level,
      position: position,
      rotation: {0.0, 0.0, 0.0},
      health: 600,
      max_health: 600
    }

    :ok = Instance.enter(key, entity, character, connection())
    entity.guid
  end

  # A connection that drops what it is sent.
  defp connection, do: spawn_link(fn -> Process.sleep(:infinity) end)

  defp progress(character, quest),
    do: (character.id |> MemoryStore.dump() |> get_in([:quests, quest]) || %{})[:objectives]
end
