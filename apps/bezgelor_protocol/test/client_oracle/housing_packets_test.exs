defmodule BezgelorProtocol.ClientOracle.HousingPacketsTest do
  @moduledoc """
  Housing: every server message, checked against the client's own parser
  (accepted whole, rejected when cut short), and the readers of the client's
  housing messages, built from the decompiled pack layouts
  (docs/community/protocol/families/housing.md, docs/research/2026-10-11-housing.md).
  """
  use ExUnit.Case, async: true

  @moduletag :client_oracle

  alias BezgelorProtocol.{ClientOracle, PacketWriter}
  alias BezgelorProtocol.Packets.World.{ClientHousing, ServerEntityCreate}
  alias BezgelorProtocol.Packets.World.Housing, as: P

  defp cut(payload), do: binary_part(payload, 0, byte_size(payload) - 1)

  defp check(packet) do
    module = packet.__struct__
    payload = ClientOracle.encode(module, packet)
    assert :ok = ClientOracle.accepts?(module.opcode(), payload), "#{inspect(module)} rejected"

    if byte_size(payload) > 0,
      do: assert({:error, _} = ClientOracle.accepts?(module.opcode(), cut(payload)))

    payload
  end

  @residence %{
    id: 42,
    owner_id: 7,
    name: "Tester's House",
    property_info_id: 35,
    wallpaper: 2,
    entryway: 15,
    roof: 13,
    door: 26,
    sky: 0,
    music: 0,
    ground: 0,
    flags: 1,
    harvest_split: 2,
    garden_split: 3
  }

  @decor %{
    residence_id: 42,
    id: 1001,
    decor_type: 4,
    hook_index: 0,
    plot_index: 0x7FFF_FFFF,
    scale: 1.5,
    position: {10.0, -700.0, 20.0},
    rotation: {0.0, 0.7071, 0.0, 0.7071},
    decor_info_id: 4,
    parent_id: 0,
    colour_shift: 12
  }

  describe "server messages" do
    test "ServerHousingBasics (0x010E): residence id, neighbourhood, privacy flags" do
      payload =
        check(%P.ServerHousingBasics{residence_id: 42, neighbourhood_id: 0, privacy_flags: 2})

      assert <<42::little-64, 0::little-64, 2::little-32>> = payload
    end

    test "ServerHousingResidences (0x04DF): one residence, and a deleted one" do
      check(%P.ServerHousingResidences{residences: [@residence]})

      check(%P.ServerHousingResidences{
        residences: [@residence, Map.merge(@residence, %{id: 43, name: "", deleted: true})]
      })

      check(%P.ServerHousingResidences{residences: []})
    end

    test "ServerHousingResidences (0x04DF): a Cozy Cassian House's exterior (ResidenceInfoId 22 and its parts)" do
      cassian =
        Map.merge(@residence, %{residence_info_id: 22, wallpaper: 68, entryway: 634, roof: 636, door: 633})

      # The client reads (0x14009ccc0) PropertyInfoId, ResidenceInfoId, then
      # wallpaper, entryway, roof, door, sky, music, ground, flags as u32 each;
      # BezgelorWorld.HousingDecode reads the values back the same way.
      check(%P.ServerHousingResidences{residences: [cassian]})
    end

    test "ServerHousingPlots (0x04E1): the seven plots of the sky plot" do
      plots =
        for i <- 0..6,
            do: %{
              index: i,
              plug_item_id: if(i == 0, do: 531, else: 0),
              plug_facing: 2,
              plot_info_id: 165 + i,
              build_state: if(i == 0, do: 4, else: 0)
            }

      check(%P.ServerHousingPlots{residence_id: 42, plots: plots})
      check(%P.ServerHousingPlots{residence_id: 42, plots: []})
    end

    test "ServerHousingResidenceDecor (0x04DE): placed and crated decor, chunks of 100" do
      crated = %{
        @decor
        | id: 1002,
          decor_type: 0,
          scale: 0.0,
          position: {0.0, 0.0, 0.0},
          rotation: {0.0, 0.0, 0.0, 1.0}
      }

      payload = check(%P.ServerHousingResidenceDecor{decor: [@decor, crated], remaining: 0})
      # count, remaining, 2 x 700 bits
      assert byte_size(payload) == div(64 + 1400 + 7, 8)

      deleted = %{residence_id: 42, id: 1001, decor_info_id: 0}
      check(%P.ServerHousingResidenceDecor{decor: [deleted], remaining: 0})

      messages = P.decor_messages(for i <- 1..250, do: %{@decor | id: i})

      assert Enum.map(messages, &{length(&1.decor), &1.remaining}) == [
               {100, 2},
               {100, 1},
               {50, 0}
             ]

      Enum.each(messages, &check/1)
      # never a message without decor: the client looks the residence up from the first one
      assert P.decor_messages([]) == []
    end

    test "ServerHousingResult (0x0536): result 7 bits after the name" do
      check(%P.ServerHousingResult{residence_id: 42, player_name: "Tester", result: 26})
      check(%P.ServerHousingResult{residence_id: 0, player_name: "", result: 65})
    end

    test "ServerHousingNeighbours (0x0507) and ServerHousingNeighbourUpdate (0x0519, result 3 bits)" do
      n = %{character_id: 9, identity: {1, 9}, permissions: 1}
      check(%P.ServerHousingNeighbours{neighbours: []})

      check(%P.ServerHousingNeighbours{
        neighbours: [n, %{n | character_id: 10, identity: {1, 10}, permissions: 0}]
      })

      payload = check(%P.ServerHousingNeighbourUpdate{neighbour: n, result: 2})
      assert byte_size(payload) == div(238 + 3 + 7, 8)
    end

    test "ServerHousingNeighbourInviteReceived (0x0514)" do
      check(%P.ServerHousingNeighbourInviteReceived{residence_id: 42, inviter_name: "Tester"})
    end

    test "ServerHousingRandomResidenceList (0x0527)" do
      check(%P.ServerHousingRandomResidenceList{
        residences: [
          %{id: 7, owner_name: "Tester", name: "Tester's House"},
          %{id: 8, owner_name: "B", name: "Hut"}
        ]
      })

      check(%P.ServerHousingRandomResidenceList{residences: []})
    end

    test "ServerHousingRandomCommunityList (0x0526)" do
      check(%P.ServerHousingRandomCommunityList{communities: []})

      check(%P.ServerHousingRandomCommunityList{
        communities: [%{id: 9, name: "Thayd Gardens", leader: "Tester"}]
      })
    end

    test "ServerHousingVendorList (0x0508): plug items, ListType 0" do
      check(%P.ServerHousingVendorList{
        plugs: [%{plug_item_id: 80, cost: 0, flags: 0}, %{plug_item_id: 4, cost: 100, flags: 0}],
        list_type: 0
      })
    end

    test "ServerHousingBuildState (0x053B), ServerHousingOwnership (0x0533), ServerHousingCrateAllDecorOnPlot (0x051F)" do
      check(%P.ServerHousingBuildState{residence_id: 42, plot_index: 1, build_stage: 0, state: 4})
      check(%P.ServerHousingOwnership{residence_id: 42, ownership: 1})
      check(%P.ServerHousingCrateAllDecorOnPlot{residence_id: 42, plot_index: 3})
    end

    test "a house build on plot 0: Starting (3) in the plots and the build message, then 4 (the client's finished state)" do
      plot = fn state ->
        %{index: 0, plug_item_id: 293, plug_facing: 2, plot_info_id: 165, build_state: state, build_stage: 0, build_start_time: 0.0}
      end

      plots = for state <- [3, 4], do: check(%P.ServerHousingPlots{residence_id: 42, plots: [plot.(state)]})
      builds = for state <- [3, 4], do: check(%P.ServerHousingBuildState{residence_id: 42, plot_index: 0, build_stage: 0, state: state})

      # Same length, only the 3-bit state differs.
      assert [a, b] = plots
      assert byte_size(a) == byte_size(b) and a != b
      assert [c, d] = builds
      assert byte_size(c) == byte_size(d) and c != d
    end

    test "ServerHousingHarvestItemsSentToOwner (0x04FE): count, item ids, counts" do
      payload = check(%P.ServerHousingHarvestItemsSentToOwner{items: [{81_821, 2}, {81_822, 1}]})
      # u32 count, two u32 item ids, two u32 counts
      assert byte_size(payload) == 20
      check(%P.ServerHousingHarvestItemsSentToOwner{items: [{14_700, 5}]})
    end

    test "ServerHousingAttachUnitToDecorItem (0x053A): residence identity, decor id, unit id" do
      check(%P.ServerHousingAttachUnitToDecorItem{residence_id: 42, decor_id: 1001, unit_id: 0x2000_0007})
    end

    test "ServerHousingPlots (0x04E1) with upkeep: a plug that ran out and one with time left" do
      plots = [
        %{index: 0, plug_item_id: 25, plug_facing: 2, plot_info_id: 165, build_state: 4, upkeep_time: 0.0},
        %{index: 1, plug_item_id: 28, plug_facing: 0, plot_info_id: 166, build_state: 4, upkeep_time: 2_592_000.0}
      ]

      check(%P.ServerHousingPlots{residence_id: 42, plots: plots})
    end

    test "ServerShowActionBar (0x016C): the housing bar" do
      payload =
        check(%P.ServerShowActionBar{
          shortcut_set: 7,
          shortcut_set_id: 1553,
          unit_id: 0x2000_0007
        })

      assert byte_size(payload) == 7
    end

    test "a plug entity (EntityType 15): socket 14, plug world 15, flags 6" do
      packet = %ServerEntityCreate{
        guid: 0x6F00_0001,
        entity_type: ServerEntityCreate.plug_type(),
        socket_id: 1159,
        plug_id: 3281,
        plug_flags: 63,
        faction1: 0,
        faction2: 0
      }

      payload = ClientOracle.encode(ServerEntityCreate, packet)
      assert :ok = ClientOracle.accepts?(:server_entity_create, payload)

      assert {:error, _} =
               ClientOracle.accepts?(
                 :server_entity_create,
                 binary_part(payload, 0, byte_size(payload) - 4)
               )
    end
  end

  # -- client readers ------------------------------------------------------------------

  defp w, do: PacketWriter.new()
  defp bits(writer, v, n), do: PacketWriter.write_bits(writer, v, n)
  defp f(writer, v), do: PacketWriter.write_float32_bits(writer, v)
  defp id(writer, {realm, id}), do: writer |> bits(realm, 14) |> bits(id, 64)
  defp str(writer, s), do: PacketWriter.write_wide_string(writer, s)
  defp done(writer), do: PacketWriter.to_binary(writer)

  defp decor_entry(writer, d) do
    {px, py, pz} = d.position
    {qx, qy, qz, qw} = d.rotation

    writer
    |> id({1, d.residence_id})
    |> bits(d.id, 64)
    |> bits(d.decor_type, 32)
    |> bits(0, 32)
    |> bits(0, 32)
    |> bits(d.hook_index, 32)
    |> bits(d.plot_index, 32)
    |> f(d.scale)
    |> f(px)
    |> f(py)
    |> f(pz)
    |> f(qx)
    |> f(qy)
    |> f(qz)
    |> f(qw)
    |> bits(d.decor_info_id, 32)
    |> bits(0, 32)
    |> bits(d.parent_id, 64)
    |> bits(d.colour_shift, 14)
  end

  describe "client readers" do
    test "ClientHousingResidencePrivacyLevel (0x00C9): u32" do
      assert {:ok, %{privacy_level: 3}} =
               ClientHousing.read(:client_housing_residence_privacy_level, <<3::little-32>>)

      assert {:error, _} = ClientHousing.read(:client_housing_residence_privacy_level, <<3, 0>>)
    end

    test "ClientHousingDecorUpdate (0x050B): operation, count, decor, then the service-token bits" do
      payload =
        w()
        |> bits(1, 3)
        |> bits(2, 32)
        |> decor_entry(@decor)
        |> decor_entry(%{@decor | id: 1002, decor_type: 0})
        |> bits(1, 1)
        |> bits(0, 1)
        |> done()

      assert {:ok, %{operation: 1, decor: [a, b]}} =
               ClientHousing.read(:client_housing_decor_update, payload)

      assert %{
               residence: {1, 42},
               id: 1001,
               decor_type: 4,
               scale: 1.5,
               decor_info_id: 4,
               colour_shift: 12,
               use_service_token: true
             } = a

      assert {10.0, -700.0, 20.0} = a.position
      assert %{id: 1002, decor_type: 0, use_service_token: false} = b
      assert {:error, _} = ClientHousing.read(:client_housing_decor_update, cut(payload) |> cut())
    end

    test "ClientHousingAddItemToCrate (0x04E7), ClientHousingCrateAllDecor (0x04EC), ClientHousingDoorInteraction (0x052F)" do
      assert {:ok, %{item_guid: 77}} =
               ClientHousing.read(:client_housing_add_item_to_crate, <<77::little-64>>)

      payload = w() |> id({1, 42}) |> done()

      assert {:ok, %{residence: {1, 42}}} =
               ClientHousing.read(:client_housing_crate_all_decor, payload)

      assert {:ok, %{residence: {1, 42}}} =
               ClientHousing.read(:client_housing_door_interaction, payload)
    end

    test "ClientHousingRemodel (0x050A): wallpaper, roof, entryway, door, sky, music, ground, operation" do
      payload =
        Enum.reduce([2, 13, 15, 26, 40, 50, 60], w() |> id({1, 42}), &bits(&2, &1, 32))
        |> bits(1, 3)
        |> done()

      assert {:ok,
              %{
                residence: {1, 42},
                wallpaper: 2,
                roof: 13,
                entryway: 15,
                door: 26,
                sky: 40,
                music: 50,
                ground: 60,
                operation: 1
              }} =
               ClientHousing.read(:client_housing_remodel, payload)
    end

    test "ClientHousingChangeInteriorWallpaper (0x050D): six flags, six decor" do
      payload =
        Enum.reduce(1..6, w(), fn i, acc -> bits(acc, if(i == 2, do: 1, else: 0), 32) end)
        |> then(fn acc ->
          Enum.reduce(1..6, acc, fn i, acc ->
            decor_entry(acc, %{
              @decor
              | id: 0,
                decor_type: 3,
                hook_index: i,
                decor_info_id: if(i == 2, do: 700, else: 0)
            })
          end)
        end)
        |> done()

      assert {:ok, %{layers: [0, 1, 0, 0, 0, 0], decor: decor}} =
               ClientHousing.read(:client_housing_change_interior_wallpaper, payload)

      assert [%{hook_index: 2, decor_info_id: 700, decor_type: 3}] =
               Enum.filter(decor, &(&1.decor_info_id != 0))
    end

    test "ClientHousingFlagsUpdate (0x050E)" do
      payload = w() |> id({1, 42}) |> bits(3, 32) |> bits(2, 3) |> bits(5, 3) |> done()

      assert {:ok, %{flags: 3, harvest_split: 2, garden_split: 5}} =
               ClientHousing.read(:client_housing_flags_update, payload)
    end

    test "ClientHousingPlugUpdate (0x0510): plot info, plug, facing, flags, operation, 5 contributions" do
      payload =
        w()
        |> id({1, 42})
        |> bits(166, 32)
        |> bits(12, 32)
        |> bits(4, 32)
        |> bits(0, 32)
        |> bits(1, 3)
        |> then(fn acc -> Enum.reduce(1..25, acc, &bits(&2, &1, 32)) end)
        |> done()

      assert {:ok,
              %{
                plot_info_id: 166,
                plug_item_id: 12,
                plug_facing: 4,
                operation: 1,
                contributions: [c1 | _]
              }} =
               ClientHousing.read(:client_housing_plug_update, payload)

      assert c1 == [1, 2, 3, 4, 5]
    end

    test "neighbours: invite 0x0512 (identity, name), answer 0x0513 (1 bit), evict 0x0515, permission 0x0518" do
      assert {:ok, %{residence: {0, 0}, name: "Bob"}} =
               ClientHousing.read(
                 :client_housing_neighbour_invite,
                 w() |> id({0, 0}) |> str("Bob") |> done()
               )

      assert {:ok, %{residence: {1, 9}, name: ""}} =
               ClientHousing.read(
                 :client_housing_neighbour_invite,
                 w() |> id({1, 9}) |> str("") |> done()
               )

      assert {:ok, %{accept: true}} =
               ClientHousing.read(:client_housing_neighbour_invite_response, <<1>>)

      assert {:ok, %{accept: false}} =
               ClientHousing.read(:client_housing_neighbour_invite_response, <<0>>)

      assert {:ok, %{residence: {1, 9}, name: ""}} =
               ClientHousing.read(
                 :client_housing_neighbour_evict,
                 w() |> id({1, 9}) |> str("") |> done()
               )

      assert {:ok, %{residence: {1, 9}, name: "", permission: 1}} =
               ClientHousing.read(
                 :client_housing_neighbour_set_permission,
                 w() |> id({1, 9}) |> str("") |> bits(1, 32) |> done()
               )
    end

    test "ClientHousingVendorList (0x0525), ClientHousingRenameProperty (0x0529), ClientHousingEditMode (0x053C)" do
      assert {:ok, %{residence: {1, 42}, broker: 0}} =
               ClientHousing.read(
                 :client_housing_vendor_list,
                 w() |> id({1, 42}) |> bits(0, 2) |> done()
               )

      assert {:ok, %{residence: {1, 42}, name: "Sky Hut"}} =
               ClientHousing.read(
                 :client_housing_rename_property,
                 w() |> id({1, 42}) |> str("Sky Hut") |> done()
               )

      assert {:ok, %{residence: {1, 42}, enabled: true}} =
               ClientHousing.read(
                 :client_housing_edit_mode,
                 w() |> id({1, 42}) |> bits(1, 1) |> done()
               )
    end

    test "ClientHousingVisit (0x0531): u64, identity, name, community identity, community name" do
      payload =
        w() |> bits(0, 64) |> id({1, 7}) |> str("Tester") |> id({0, 0}) |> str("") |> done()

      assert {:ok,
              %{target: {1, 7}, player_name: "Tester", community: {0, 0}, community_name: ""}} =
               ClientHousing.read(:client_housing_visit, payload)
    end

    test "empty messages: the random lists, take me home" do
      assert {:ok, %{}} = ClientHousing.read(:client_housing_request_random_residence_list, <<>>)
      assert {:ok, %{}} = ClientHousing.read(:client_housing_request_random_community_list, <<>>)
      assert {:ok, %{}} = ClientHousing.read(:client_housing_take_me_home, <<>>)
    end
  end
end
