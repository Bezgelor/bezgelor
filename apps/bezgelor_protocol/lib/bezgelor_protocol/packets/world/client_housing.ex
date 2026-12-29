defmodule BezgelorProtocol.Packets.World.ClientHousing do
  @moduledoc """
  Readers for the client's housing messages, from the client's own pack
  functions (`docs/community/protocol/families/housing.md`; the senders are
  described in `docs/research/2026-10-11-housing.md`). An identity is realm
  14 bits + id uint64; readers return `{realm_id, id}`.

  | Opcode | Message | Fields |
  |---|---|---|
  | 0x00C9 | ClientHousingResidencePrivacyLevel | privacy level u32 |
  | 0x04E6 | ClientHousingPlaceDecor | residence, decor id u64, decor info u32, operation 3, 4 floats, 3 floats |
  | 0x04E7 | ClientHousingAddItemToCrate | item guid u64 |
  | 0x04EC | ClientHousingCrateAllDecor | residence |
  | 0x050A | ClientHousingRemodel | residence, wallpaper, roof, entryway, door, sky, music, ground (u32), operation 3 |
  | 0x050B | ClientHousingDecorUpdate | operation 3, count u32, count x decor (700 bits), count x use service token (1) |
  | 0x050D | ClientHousingChangeInteriorWallpaper | 6 x u32 layer, 6 x decor |
  | 0x050E | ClientHousingFlagsUpdate | residence, flags u32, harvest split 3, garden split 3 |
  | 0x0510 | ClientHousingPlugUpdate | residence, plot info u32, plug item u32, facing u32, plot flags u32, operation 3, 5 x 5 u32 contributions |
  | 0x0512 | ClientHousingNeighbourInvite | residence, name |
  | 0x0513 | ClientHousingNeighbourInviteResponse | accept 1 |
  | 0x0515 | ClientHousingNeighbourEvict | residence, name |
  | 0x0518 | ClientHousingNeighbourSetPermission | residence, name, permission u32 |
  | 0x0525 | ClientHousingVendorList | residence, is broker 2 |
  | 0x0529 | ClientHousingRenameProperty | residence, name |
  | 0x052C | ClientHousingRequestRandomCommunityList | (empty) |
  | 0x052D | ClientHousingRequestRandomResidenceList | (empty) |
  | 0x052E | ClientHousingTakeMeHome | (empty) |
  | 0x052F | ClientHousingDoorInteraction | residence |
  | 0x0531 | ClientHousingVisit | u64 (0), identity, player name, community identity, community name |
  | 0x053C | ClientHousingEditMode | residence, enabled 1 |

  A decor entry (`Struct_14009d0a0`, 700 bits, the same shape as the server's
  decor): residence identity, decor id u64, decor type u32, mannequin u32 (the
  costume index in the low 16 bits, the pose above), flags u32, hook index u32,
  plot index u32, scale, position (3 floats), rotation quaternion (4 floats),
  decor info u32, active prop unit u32, parent decor id u64, colour shift 14.

  `read(opcode, payload)` returns `{:ok, map}` or `{:error, reason}`.
  """

  alias BezgelorProtocol.PacketReader

  @spec read(atom(), binary()) :: {:ok, map()} | {:error, term()}
  def read(opcode, payload), do: do_read(opcode, PacketReader.new(payload))

  defp do_read(:client_housing_residence_privacy_level, r) do
    with {:ok, level, _} <- PacketReader.read_bits(r, 32), do: {:ok, %{privacy_level: level}}
  end

  defp do_read(:client_housing_place_decor, r) do
    with {:ok, residence, r} <- identity(r),
         {:ok, decor_id, r} <- PacketReader.read_bits(r, 64),
         {:ok, decor_info_id, r} <- PacketReader.read_bits(r, 32),
         {:ok, operation, r} <- PacketReader.read_bits(r, 3),
         {:ok, floats, _} <- floats(r, 7) do
      {:ok,
       %{
         residence: residence,
         decor_id: decor_id,
         decor_info_id: decor_info_id,
         operation: operation,
         floats: floats
       }}
    end
  end

  defp do_read(:client_housing_add_item_to_crate, r) do
    with {:ok, guid, _} <- PacketReader.read_bits(r, 64), do: {:ok, %{item_guid: guid}}
  end

  defp do_read(op, r)
       when op in [:client_housing_crate_all_decor, :client_housing_door_interaction] do
    with {:ok, residence, _} <- identity(r), do: {:ok, %{residence: residence}}
  end

  defp do_read(:client_housing_remodel, r) do
    with {:ok, residence, r} <- identity(r),
         {:ok, [wallpaper, roof, entryway, door, sky, music, ground], r} <- uints(r, 7),
         {:ok, operation, _} <- PacketReader.read_bits(r, 3) do
      {:ok,
       %{
         residence: residence,
         wallpaper: wallpaper,
         roof: roof,
         entryway: entryway,
         door: door,
         sky: sky,
         music: music,
         ground: ground,
         operation: operation
       }}
    end
  end

  defp do_read(:client_housing_decor_update, r) do
    with {:ok, operation, r} <- PacketReader.read_bits(r, 3),
         {:ok, count, r} <- PacketReader.read_bits(r, 32),
         true <- count <= 10_000 || {:error, :too_many_decor},
         {:ok, decor, r} <- times(r, count, &decor/1),
         {:ok, tokens, _} <- times(r, count, &PacketReader.read_bits(&1, 1)) do
      decor = Enum.zip_with(decor, tokens, fn d, t -> Map.put(d, :use_service_token, t == 1) end)
      {:ok, %{operation: operation, decor: decor}}
    end
  end

  defp do_read(:client_housing_change_interior_wallpaper, r) do
    with {:ok, layers, r} <- uints(r, 6),
         {:ok, decor, _} <- times(r, 6, &decor/1) do
      {:ok, %{layers: layers, decor: decor}}
    end
  end

  defp do_read(:client_housing_flags_update, r) do
    with {:ok, residence, r} <- identity(r),
         {:ok, flags, r} <- PacketReader.read_bits(r, 32),
         {:ok, harvest, r} <- PacketReader.read_bits(r, 3),
         {:ok, garden, _} <- PacketReader.read_bits(r, 3) do
      {:ok, %{residence: residence, flags: flags, harvest_split: harvest, garden_split: garden}}
    end
  end

  defp do_read(:client_housing_plug_update, r) do
    with {:ok, residence, r} <- identity(r),
         {:ok, [plot_info_id, plug_item_id, facing, plot_flags], r} <- uints(r, 4),
         {:ok, operation, r} <- PacketReader.read_bits(r, 3),
         {:ok, contributions, _} <- times(r, 5, &uints(&1, 5)) do
      {:ok,
       %{
         residence: residence,
         plot_info_id: plot_info_id,
         plug_item_id: plug_item_id,
         plug_facing: facing,
         plot_flags: plot_flags,
         operation: operation,
         contributions: contributions
       }}
    end
  end

  defp do_read(op, r)
       when op in [
              :client_housing_neighbour_invite,
              :client_housing_neighbour_evict,
              :client_housing_rename_property
            ] do
    with {:ok, residence, r} <- identity(r),
         {:ok, name, _} <- PacketReader.read_wide_string(r) do
      {:ok, %{residence: residence, name: name}}
    end
  end

  defp do_read(:client_housing_neighbour_invite_response, r) do
    with {:ok, bit, _} <- PacketReader.read_bits(r, 1), do: {:ok, %{accept: bit == 1}}
  end

  defp do_read(:client_housing_neighbour_set_permission, r) do
    with {:ok, residence, r} <- identity(r),
         {:ok, name, r} <- PacketReader.read_wide_string(r),
         {:ok, permission, _} <- PacketReader.read_bits(r, 32) do
      {:ok, %{residence: residence, name: name, permission: permission}}
    end
  end

  defp do_read(:client_housing_vendor_list, r) do
    with {:ok, residence, r} <- identity(r),
         {:ok, broker, _} <- PacketReader.read_bits(r, 2) do
      {:ok, %{residence: residence, broker: broker}}
    end
  end

  defp do_read(op, _r)
       when op in [
              :client_housing_request_random_community_list,
              :client_housing_request_random_residence_list,
              :client_housing_take_me_home
            ],
       do: {:ok, %{}}

  defp do_read(:client_housing_visit, r) do
    with {:ok, unused, r} <- PacketReader.read_bits(r, 64),
         {:ok, target, r} <- identity(r),
         {:ok, player_name, r} <- PacketReader.read_wide_string(r),
         {:ok, community, r} <- identity(r),
         {:ok, community_name, _} <- PacketReader.read_wide_string(r) do
      {:ok,
       %{
         unused: unused,
         target: target,
         player_name: player_name,
         community: community,
         community_name: community_name
       }}
    end
  end

  defp do_read(:client_housing_edit_mode, r) do
    with {:ok, residence, r} <- identity(r),
         {:ok, bit, _} <- PacketReader.read_bits(r, 1) do
      {:ok, %{residence: residence, enabled: bit == 1}}
    end
  end

  defp do_read(op, _r), do: {:error, {:unknown_housing_message, op}}

  # -- shapes -------------------------------------------------------------------------

  @doc false
  def identity(r) do
    with {:ok, realm, r} <- PacketReader.read_bits(r, 14),
         {:ok, id, r} <- PacketReader.read_bits(r, 64) do
      {:ok, {realm, id}, r}
    end
  end

  @doc "Read one 700-bit decor entry."
  def decor(r) do
    with {:ok, residence, r} <- identity(r),
         {:ok, id, r} <- PacketReader.read_bits(r, 64),
         {:ok, [type, mannequin, flags, hook, plot], r} <- uints(r, 5),
         {:ok, [scale, px, py, pz, qx, qy, qz, qw], r} <- floats(r, 8),
         {:ok, [decor_info_id, prop], r} <- uints(r, 2),
         {:ok, parent, r} <- PacketReader.read_bits(r, 64),
         {:ok, colour, r} <- PacketReader.read_bits(r, 14) do
      {:ok,
       %{
         residence: residence,
         id: id,
         decor_type: type,
         mannequin: mannequin,
         flags: flags,
         hook_index: hook,
         plot_index: plot,
         scale: scale,
         position: {px, py, pz},
         rotation: {qx, qy, qz, qw},
         decor_info_id: decor_info_id,
         active_prop_unit_id: prop,
         parent_id: parent,
         colour_shift: colour
       }, r}
    end
  end

  defp uints(r, n), do: times(r, n, &PacketReader.read_bits(&1, 32))

  defp floats(r, n) do
    times(r, n, fn r ->
      with {:ok, bits, r} <- PacketReader.read_bits(r, 32) do
        <<f::little-float-32>> = <<bits::little-32>>
        {:ok, f, r}
      end
    end)
  rescue
    # NaN / infinity bit patterns don't decode as Erlang floats.
    MatchError -> {:error, :invalid_float}
  end

  defp times(r, n, fun), do: times(r, n, fun, [])
  defp times(r, 0, _fun, acc), do: {:ok, Enum.reverse(acc), r}

  defp times(r, n, fun, acc) do
    case fun.(r) do
      {:ok, value, r} -> times(r, n - 1, fun, [value | acc])
      {:error, _} = error -> error
    end
  end
end
