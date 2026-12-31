defmodule BezgelorWorld.Appearance.StylistTest do
  @moduledoc """
  A look saved at a stylist (ClientCharacterAppearanceChange): the checks, the price in
  credits and in service tokens (CharacterCustomizationSelection, GameFormula 1175 and
  1176), the charge and the stored result, and what the zone shows everyone. Packets sent
  to a player are checked against the client's parser when it is available.
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorDb.{Characters, Inventory}
  alias BezgelorProtocol.{ClientOracle, PacketReader}
  alias BezgelorProtocol.CustomizationReference, as: Ref
  alias BezgelorProtocol.Packets.World.{ClientCharacterAppearanceChange, ServerCombatReward}
  alias BezgelorProtocol.Packets.World.Chat.ServerChat
  alias BezgelorProtocol.Packets.World.ServerRealmBroadcast
  alias BezgelorWorld.Appearance.Stylist
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  # A Human man of faction 167 (the fixture's character): the labels of his index, the ones the
  # client sends, each at its first offered value, from the client tables
  # (CustomizationReference reads the JSON on its own). Among them hair color (label 4) and
  # face (22).
  @human_man if(BezgelorData.DataDir.available?(),
               do: Ref.base(Ref.load(), {167, 1, 0}),
               else: []
             )
  @labels Enum.map(@human_man, &elem(&1, 0))
  @values Enum.map(@human_man, &elem(&1, 1))
  @bones [0.0, 0.0, 0.0]

  setup do
    {account, character} = account_with_character()

    {:ok, _} =
      character.appearance
      |> BezgelorDb.Schema.CharacterAppearance.changeset(%{
        labels: @labels,
        values: @values,
        bones: @bones
      })
      |> BezgelorDb.Repo.update()

    character = Characters.get_character(account.id, character.id)
    {:ok, account: account, character: character}
  end

  defp request(overrides) do
    struct(
      ClientCharacterAppearanceChange,
      Map.merge(
        %{
          race: 1,
          sex: 0,
          labels: @labels,
          values: @values,
          bones: @bones,
          use_service_tokens: false
        },
        Map.new(overrides)
      )
    )
  end

  # A look an Exile race and sex can wear: the first value of each of their labels that is for
  # sale.
  defp look(race, sex) do
    BezgelorProtocol.Customization.pickable(race, sex, 167)
    |> Enum.flat_map(fn {label, values} ->
      case Enum.find(
             values,
             &match?({:ok, _}, BezgelorData.Store.customization_selection(label, &1))
           ) do
        nil -> []
        value -> [{label, value}]
      end
    end)
    |> Enum.sort()
    |> Enum.unzip()
  end

  defp with_value(label, value),
    do: Enum.map(Enum.zip(@labels, @values), fn {l, v} -> if l == label, do: value, else: v end)

  defp ctx(account, character, at_stylist? \\ true) do
    %{
      account_id: account.id,
      character_id: character.id,
      character: character,
      at_stylist?: at_stylist?
    }
  end

  describe "price/2" do
    test "a new hair color costs its price row", %{character: c} do
      assert {:ok, {:credits, 150_000}} = Stylist.price(c, request(values: with_value(4, 2)))
    end

    test "two changes cost both rows", %{character: c} do
      values =
        @labels
        |> Enum.zip(@values)
        |> Enum.map(fn {l, v} -> if l in [4, 25], do: 10, else: v end)

      # hair color 10 is not a Human man's: refused
      assert {:error, {:not_wearable, 4, 10}} = Stylist.price(c, request(values: values))

      values =
        @labels
        |> Enum.zip(@values)
        |> Enum.map(fn {l, v} -> if l == 4, do: 2, else: if(l == 25, do: 10, else: v) end)

      assert {:ok, {:credits, 550_000}} = Stylist.price(c, request(values: values))
    end

    test "new sliders alone cost GameFormula 1175", %{character: c} do
      assert {:ok, {:credits, 150_000}} = Stylist.price(c, request(bones: [0.5, 0.0, 0.0]))
    end

    test "sliders the character has none of stored are at 0: sending them unmoved costs nothing",
         %{account: a, character: c} do
      {:ok, _} =
        c.appearance
        |> BezgelorDb.Schema.CharacterAppearance.changeset(%{bones: []})
        |> BezgelorDb.Repo.update()

      c = Characters.get_character(a.id, c.id)
      assert {:error, :no_changes} = Stylist.price(c, request(bones: [0.0, 0.0, 0.0, 0.0]))

      assert {:ok, {:credits, 150_000}} =
               Stylist.price(c, request(values: with_value(4, 2), bones: [0.0, 0.0]))

      assert {:ok, {:credits, 150_000}} = Stylist.price(c, request(bones: [0.0, 0.25]))
    end

    test "new sliders with a new face are the face's price only", %{character: c} do
      assert {:ok, {:credits, 250_000}} =
               Stylist.price(c, request(values: with_value(22, 2), bones: [0.5, 0.0, 0.0]))
    end

    test "in service tokens: GameFormula 1176 for a look, the race row's price for a new race or sex",
         %{character: c} do
      assert {:ok, {:tokens, 10}} =
               Stylist.price(c, request(values: with_value(4, 2), use_service_tokens: true))

      # Granok (race 3) and a woman: the race row of faction 167 costs 300
      {labels, values} = look(3, 0)

      assert {:ok, {:tokens, 300}} =
               Stylist.price(
                 c,
                 request(race: 3, labels: labels, values: values, use_service_tokens: true)
               )

      {labels, values} = look(1, 1)

      assert {:ok, {:tokens, 300}} =
               Stylist.price(
                 c,
                 request(sex: 1, labels: labels, values: values, use_service_tokens: true)
               )
    end

    test "a new race checks the values it keeps too", %{character: c} do
      # a value a Human man wears and a Granok man does not, kept through the race change
      human = BezgelorProtocol.Customization.pickable(1, 0, 167)
      granok = BezgelorProtocol.Customization.pickable(3, 0, 167)

      {label, value} =
        Enum.find_value(@labels, fn l ->
          v = Enum.find(Map.get(human, l, []), &(&1 not in Map.get(granok, l, [&1])))
          if v, do: {l, v}
        end)

      values = with_value(label, value)

      {:ok, _} =
        c.appearance
        |> BezgelorDb.Schema.CharacterAppearance.changeset(%{values: values})
        |> BezgelorDb.Repo.update()

      c = %{c | appearance: %{c.appearance | values: values}}

      assert {:error, {:not_wearable, ^label, ^value}} =
               Stylist.price(c, request(race: 3, values: values, use_service_tokens: true))
    end

    test "a new race or sex is not sold for credits", %{character: c} do
      assert {:error, :race_or_sex_needs_tokens} = Stylist.price(c, request(race: 3))
      assert {:error, :race_or_sex_needs_tokens} = Stylist.price(c, request(sex: 1))
    end

    test "refused: nothing changed, another faction's race, a race the class can't be, another faction's label",
         %{character: c} do
      assert {:error, :no_changes} = Stylist.price(c, request([]))
      # Draken (race 5) are faction 166's
      assert {:error, :race_not_of_faction} =
               Stylist.price(c, request(race: 5, use_service_tokens: true))

      # an Aurin (race 4) can't be a Warrior (class 1)
      assert {:error, :race_not_of_class} =
               Stylist.price(c, request(race: 4, use_service_tokens: true))

      # label 21 is faction 166's face
      assert {:error, {:label_of_other_faction, 21}} =
               Stylist.price(c, request(labels: @labels ++ [21], values: @values ++ [1]))
    end

    test "with the same race and sex, a label the character has must stay", %{character: c} do
      assert {:error, {:labels_dropped, [4]}} =
               Stylist.price(
                 c,
                 request(labels: @labels -- [4], values: List.delete_at(@values, 2))
               )
    end

    test "a race and sex creation does not offer the faction is refused" do
      # A Chua (race 13, Dominion only, men only): a Dominion Warrior, as a woman.
      account = create_account("chua")

      chua =
        create_character!(account.id, %{race: 13, sex: 0, faction_id: 166, class: 1})
        |> then(&Characters.get_character(account.id, &1.id))

      {labels, values} = look(13, 0)

      assert {:error, :unknown_race_or_sex} =
               Stylist.price(
                 chua,
                 request(
                   race: 13,
                   sex: 1,
                   labels: labels,
                   values: values,
                   use_service_tokens: true
                 )
               )
    end

    test "refused: mismatched counts, a repeated label, a bone out of range", %{character: c} do
      assert {:error, :counts_differ} = Stylist.price(c, request(values: [1]))
      assert {:error, :repeated_label} = Stylist.price(c, request(labels: [4, 4], values: [1, 2]))
      assert {:error, :bone_out_of_range} = Stylist.price(c, request(bones: [11.0]))
    end
  end

  describe "change/2" do
    test "pays in credits, stores the look and its visuals, and asks the zone to show it",
         %{account: a, character: c} do
      {:ok, _} = Inventory.modify_currency(c.id, :gold, 1_000_000)
      gold = Inventory.get_currency(c.id, :gold)

      {packets, effects} =
        Stylist.change(ctx(a, c), request(values: with_value(4, 2), bones: [0.5, 0.0, 0.0]))

      assert [%ServerCombatReward{}] = packets
      assert Inventory.get_currency(c.id, :gold) == gold - 300_000

      stored = Characters.get_character(a.id, c.id)
      assert stored.appearance.values == with_value(4, 2)
      assert stored.appearance.bones == [0.5, 0.0, 0.0]

      # the client table's look (CustomizationReference reads the JSON on its own)
      expected = Ref.look(Ref.index(Ref.load(), {167, 1, 0}), Enum.zip(@labels, with_value(4, 2)))
      assert Ref.as_map(stored.appearance.visuals) == expected
      assert [{:appearance_changed, %{appearance: %{values: values}}}] = effects
      assert values == with_value(4, 2)
    end

    test "away from a stylist: nothing is paid or stored", %{account: a, character: c} do
      {:ok, _} = Inventory.modify_currency(c.id, :gold, 1_000_000)
      gold = Inventory.get_currency(c.id, :gold)

      assert {[], []} = Stylist.change(ctx(a, c, false), request(values: with_value(4, 2)))
      assert Inventory.get_currency(c.id, :gold) == gold
      assert Characters.get_character(a.id, c.id).appearance.values == @values
    end

    test "at_stylist?/1: no stylist used, or one not in the zone, is not at a stylist" do
      refute Stylist.at_stylist?(%{})

      refute Stylist.at_stylist?(%{
               stylist_unit: 1234,
               world_id: 999_999,
               entity: %{position: {0.0, 0.0, 0.0}}
             })
    end

    test "a look that can't be stored is paid back", %{account: a, character: c} do
      {:ok, _} = Inventory.modify_currency(c.id, :gold, 5_000_000)
      gold = Inventory.get_currency(c.id, :gold)

      # The stored look is priced and paid, then the save fails (no appearance row to update).
      broken = %{c | appearance: nil}
      assert {[], []} = Stylist.change(ctx(a, broken), request(values: with_value(4, 2)))
      assert Inventory.get_currency(c.id, :gold) == gold
    end

    test "a save that raises after the price is taken takes nothing", %{account: a, character: c} do
      {:ok, _} = Inventory.modify_currency(c.id, :gold, 5_000_000)
      gold = Inventory.get_currency(c.id, :gold)

      # The database fails in the save (a lost connection raises rather than returning an error).
      crash = fn _character, _attrs -> raise "database connection lost" end

      assert {[], []} = Stylist.change(Map.put(ctx(a, c), :save, crash), request(values: with_value(4, 2)))
      assert Inventory.get_currency(c.id, :gold) == gold
      assert Characters.get_character(a.id, c.id).appearance.values == @values
    end

    test "earlier changes still being written: nothing is paid or stored, and the player is told",
         %{account: a, character: c} do
      {:ok, _} = Inventory.modify_currency(c.id, :gold, 5_000_000)
      gold = Inventory.get_currency(c.id, :gold)
      BezgelorWorld.HeldWrites.hold(c.id)

      assert {[%ServerChat{}], []} = Stylist.change(ctx(a, c), request(values: with_value(4, 2)))
      assert Inventory.get_currency(c.id, :gold) == gold
      assert Characters.get_character(a.id, c.id).appearance.values == @values
    end

    test "too few credits: nothing is paid or stored", %{account: a, character: c} do
      gold = Inventory.get_currency(c.id, :gold)
      assert gold < 150_000

      assert {[], []} = Stylist.change(ctx(a, c), request(values: with_value(4, 2)))
      assert Inventory.get_currency(c.id, :gold) == gold
      assert Characters.get_character(a.id, c.id).appearance.values == @values
    end

    test "a new race and sex in service tokens (free storefront)", %{account: a, character: c} do
      previous = Application.get_env(:bezgelor_world, :storefront_mode)
      Application.put_env(:bezgelor_world, :storefront_mode, :free)

      on_exit(fn ->
        if previous,
          do: Application.put_env(:bezgelor_world, :storefront_mode, previous),
          else: Application.delete_env(:bezgelor_world, :storefront_mode)
      end)

      {[%ServerRealmBroadcast{tier: 1, message: text}],
       [{:appearance_changed, updated}, {:return_to_character_select, ms}]} =
        Stylist.change(
          ctx(a, c),
          request(
            race: 3,
            sex: 1,
            labels: elem(look(3, 1), 0),
            values: elem(look(3, 1), 1),
            use_service_tokens: true
          )
        )

      assert {updated.race, updated.sex} == {3, 1}
      stored = Characters.get_character(a.id, c.id)
      assert {stored.race, stored.sex} == {3, 1}

      # The player is told in the middle of the screen (tier Medium), then sent back to character select.
      assert text =~ "character select"
      assert ms == Stylist.relog_ms()
    end

    test "a look with the same race and sex keeps the player in the world", %{
      account: a,
      character: c
    } do
      {:ok, _} = Inventory.modify_currency(c.id, :gold, 1_000_000)
      {packets, effects} = Stylist.change(ctx(a, c), request(values: with_value(4, 2)))

      refute Enum.any?(packets, &match?(%ServerRealmBroadcast{}, &1))
      refute Enum.any?(effects, &match?({:return_to_character_select, _}, &1))
    end
  end

  describe "back to character select after a race or sex change" do
    test "is a logout whose countdown has run: due after the wait, then ServerLogout and out of the world" do
      state = %{session_data: %{character: %{id: 1}, logout: nil}}

      assert {:ok, %{session_data: %{logout: %{token: token, due: due}}} = state} =
               BezgelorWorld.Appearance.Session.finish(state, [], [
                 {:return_to_character_select, 10}
               ])

      assert_in_delta due, System.monotonic_time(:millisecond) + 10, 50
      assert_receive {:logout_due, ^token}, 1_000

      # What the connection does with it (BezgelorProtocol.Connection, `{:logout_due, token}`).
      state = Map.put(state, :connection_type, :realm)

      assert {:reply_world_encrypted, :server_logout, <<1>>, %{session_data: session}} =
               BezgelorProtocol.Handler.LogoutConfirmHandler.due(token, state)

      assert session[:logout] == nil
    end

    test "a logout the player cancels in the meantime cancels it too" do
      state = %{session_data: %{logout: nil}}

      {:ok, state} =
        BezgelorWorld.Appearance.Session.finish(state, [], [{:return_to_character_select, 10}])

      token = state.session_data.logout.token
      {:ok, state} = BezgelorProtocol.Handler.LogoutHandler.handle(<<0>>, state)

      assert_receive {:logout_due, ^token}, 1_000
      assert {:ok, ^state} = BezgelorProtocol.Handler.LogoutConfirmHandler.due(token, state)
    end
  end

  describe "the connection's copy of the character" do
    test "takes the new look, so entering the next zone (a teleport) shows it", %{
      account: a,
      character: c
    } do
      {:ok, updated} =
        Characters.change_appearance(c, %{
          race: 3,
          sex: 1,
          labels: @labels,
          values: with_value(4, 2),
          bones: [0.5]
        })

      state = %{session_data: %{character: Map.put(c, :level, 12)}}

      assert {:ok, %{session_data: %{character: kept}}} =
               BezgelorWorld.Appearance.Session.finish(state, [], [{:appearance_changed, updated}])

      assert {kept.race, kept.sex, kept.level} == {3, 1, 12}
      assert kept.appearance.values == with_value(4, 2)
      assert kept.appearance.bones == [0.5]
      _ = a
    end
  end

  describe "in the zone" do
    setup do
      world_id = 970_000 + System.unique_integer([:positive])
      {:ok, _} = InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "Test"})
      on_exit(fn -> InstanceSupervisor.stop_instance(world_id, 1) end)
      {:ok, zone: {world_id, 1}}
    end

    defp connection(tag) do
      test = self()

      spawn_link(fn ->
        loop = fn loop ->
          receive do
            {:"$gen_cast", {:send_packet, opcode, data}} ->
              verdict =
                if ClientOracle.available?(), do: ClientOracle.accepts?(opcode, data), else: :ok

              send(test, {:sent, tag, opcode, data, verdict})

            _ ->
              :ok
          end

          loop.(loop)
        end

        loop.(loop)
      end)
    end

    defp enter(zone, conn, character) do
      guid = EntityId.player(character.id)

      player = %Entity{
        guid: guid,
        type: :player,
        name: character.name,
        level: 10,
        position: {1000.0, 10.0, 1000.0},
        rotation: {0.0, 0.0, 0.0},
        health: 100,
        max_health: 100
      }

      :ok = Instance.enter(zone, player, character, conn)
      guid
    end

    defp wait_for(tag, opcode) do
      receive do
        {:sent, ^tag, ^opcode, data, verdict} ->
          assert verdict == :ok, "#{opcode} rejected by the client: #{inspect(verdict)}"
          data

        {:sent, ^tag, _other, _data, _verdict} ->
          wait_for(tag, opcode)
      after
        8_000 -> flunk("#{tag}: no #{opcode}")
      end
    end

    # A Protostar Appearance Modificator (Creature2 51913) standing in the running zone; its guid.
    defp spawn_stylist({world_id, instance_id}, position) do
      via = Instance.via_tuple(world_id, instance_id)

      :sys.replace_state(via, fn st ->
        {{:ok, _guid}, zc} =
          BezgelorWorld.Zone.Creatures.spawn_dynamic(st.zone_creatures, %{
            creature_id: 51_913,
            position: position
          })

        %{st | zone_creatures: zc}
      end)

      :sys.get_state(via).zone_creatures.creatures
      |> Enum.find_value(fn {guid, cr} -> if cr.entity.creature_id == 51_913, do: guid end)
    end

    # A ClientCharacterAppearanceChange as the client packs it.
    defp save_payload(race, sex, labels, values, bones, tokens) do
      alias BezgelorProtocol.PacketWriter

      w =
        PacketWriter.new() |> PacketWriter.write_bits(race, 5) |> PacketWriter.write_bits(sex, 2)

      w = PacketWriter.write_bits(w, length(labels), 32)
      w = Enum.reduce(labels ++ values, w, &PacketWriter.write_bits(&2, &1, 32))
      w = PacketWriter.write_bits(w, length(bones), 32)
      w = Enum.reduce(bones, w, &PacketWriter.write_float32_bits(&2, &1))
      w |> PacketWriter.write_bits(if(tokens, do: 1, else: 0), 1) |> PacketWriter.to_binary()
    end

    # ClientEntityInteract: unit u32, type 7 bits. The client sends type 69 when the player
    # clicks a stylist (seen in a client's log), and 0x65 with unit 0 when the window closes.
    defp interact_payload(unit, type) do
      alias BezgelorProtocol.PacketWriter

      PacketWriter.new()
      |> PacketWriter.write_uint32(unit)
      |> PacketWriter.write_bits(type, 7)
      |> PacketWriter.to_binary()
    end

    test "through the handlers: clicking the stylist, then saving, stores the look; away from one it is refused",
         %{zone: zone, account: a, character: c} do
      guid = enter(zone, connection(:owner), c)
      unit = spawn_stylist(zone, [1003.0, 10.0, 1000.0])
      {:ok, _} = Inventory.modify_currency(c.id, :gold, 1_000_000)

      state = %{
        session_data: %{
          account_id: a.id,
          character_id: c.id,
          character: c,
          in_world: true,
          world_id: elem(zone, 0),
          instance_id: 1,
          entity_guid: guid,
          entity: %{position: {1000.0, 10.0, 1000.0}}
        }
      }

      save = save_payload(1, 0, @labels, with_value(4, 2), @bones, false)

      # Not at a stylist yet: refused.
      assert {:ok, _} = BezgelorWorld.Handler.StylistHandler.handle(save, state)
      assert Characters.get_character(a.id, c.id).appearance.values == @values

      # Click the stylist (type 69), then the window's close (unit 0), then save.
      {:ok, state} = BezgelorWorld.Handler.NpcHandler.handle(interact_payload(unit, 69), state)
      assert state.session_data[:stylist_unit] == unit
      {:ok, state} = BezgelorWorld.Handler.NpcHandler.handle(interact_payload(0, 0x65), state)
      assert state.session_data[:stylist_unit] == unit

      assert {:reply_multi_world_encrypted, _, state} =
               BezgelorWorld.Handler.StylistHandler.handle(save, state)

      assert Characters.get_character(a.id, c.id).appearance.values == with_value(4, 2)
      assert state.session_data.character.appearance.values == with_value(4, 2)

      # Out of reach: refused.
      far = put_in(state.session_data[:entity], %{position: {1200.0, 10.0, 1000.0}})
      later = save_payload(1, 0, @labels, with_value(4, 3), @bones, false)
      assert {:ok, _} = BezgelorWorld.Handler.StylistHandler.handle(later, far)
      assert Characters.get_character(a.id, c.id).appearance.values == with_value(4, 2)
    end

    test "everyone sees the new race, sex, visuals and bones", %{
      zone: zone,
      account: a,
      character: c
    } do
      watcher = create_character!(create_account("watcher").id)
      guid = enter(zone, connection(:owner), c)
      enter(zone, connection(:watcher), watcher)

      {:ok, updated} =
        Characters.change_appearance(c, %{
          race: 3,
          sex: 1,
          labels: @labels,
          values: @values,
          bones: [0.25, 0.5],
          visuals: BezgelorProtocol.Customization.visuals(3, 1, 167, @labels, @values)
        })

      Instance.appearance_changed(zone, guid, updated)

      for tag <- [:owner, :watcher] do
        visual = wait_for(tag, :server_entity_visual_update)
        reader = PacketReader.new(visual)
        {:ok, ^guid, reader} = PacketReader.read_bits(reader, 32)
        assert {:ok, 3, reader} = PacketReader.read_bits(reader, 5)
        assert {:ok, 1, _} = PacketReader.read_bits(reader, 2)

        assert wait_for(tag, :server_entity_bone_update) ==
                 <<guid::little-32, 2::little-32, 0.25::little-float-32, 0.5::little-float-32>>
      end

      # the who and friends lists' record
      BezgelorWorld.Social.Presence.sync()
      assert %{race: 3, sex: 1} = BezgelorWorld.Social.Presence.get(c.id)

      state = GenServer.call(Instance.via_tuple(elem(zone, 0), elem(zone, 1)), :get_state)
      character = state.player_info[guid].character
      assert {character.race, character.sex, character.appearance.bones} == {3, 1, [0.25, 0.5]}
      _ = a
    end
  end
end
