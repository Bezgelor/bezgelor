defmodule BezgelorProtocol.Packets.World.Housing.Macros do
  @moduledoc false

  # `packet Name, :opcode, fields do body end`: the body sees the struct as `p`
  # and the writer as `w` and returns the writer.
  defmacro packet(name, opcode, fields, do: body) do
    quote do
      defmodule unquote(name) do
        @moduledoc false
        @behaviour BezgelorProtocol.Packet.Writable
        alias BezgelorProtocol.Packets.World.Housing
        alias BezgelorProtocol.PacketWriter
        defstruct unquote(fields)

        @impl true
        def opcode, do: unquote(opcode)

        @impl true
        def write(var!(p), var!(w)), do: {:ok, unquote(body)}
      end
    end
  end
end

defmodule BezgelorProtocol.Packets.World.Housing do
  @moduledoc """
  The server's housing messages. Layouts are the client's own unpack functions
  (`docs/community/protocol/families/housing.md`); NexusForever's models agree
  except where noted (ServerHousingNeighbourUpdate's result is 3 bits, not 7).
  Every message is checked by the client oracle in
  `test/client_oracle/housing_packets_test.exs`.

  Shared shapes, as maps:

    * identity `{realm_id, id}` (14 + 64 bits): a residence's is `{realm_id, residence_id}` with this node's realm
    * residence (ServerHousingResidences): `%{id, neighbourhood_id, owner_id,
      guild_owner_id, type, tile_id, name, property_info_id, residence_info_id,
      wallpaper, entryway, roof, door, sky, music, ground, flags, harvest_split,
      garden_split, deleted}`
    * plot (ServerHousingPlots): `%{index, plug_item_id, plug_facing,
      plot_info_id, build_state, build_stage, build_bonus, build_start_time,
      contributions: [5], decay: [5], upkeep_charges, upkeep_time}`
    * decor (ServerHousingResidenceDecor): `%{residence_id, id, decor_type,
      mannequin, flags, hook_index, plot_index, scale, position: {x, y, z},
      rotation: {x, y, z, w}, decor_info_id, active_prop_unit_id, parent_id,
      colour_shift}`; `decor_info_id` 0 tells the client the decor is gone
      (NexusForever `DecorDelete`)
    * neighbour: `%{character_id, identity, permissions}`
  """

  import BezgelorProtocol.Packets.World.Housing.Macros

  alias BezgelorProtocol.PacketWriter

  # ServerHousingResidenceDecor: the client chokes on more than 100 decor per
  # message (NexusForever ResidenceMapInstance.SendResidenceDecor).
  @max_decor_per_message 100

  @doc "The realm id every identity carries."
  def realm_id, do: BezgelorCore.Realm.id()

  @doc "Decor per ServerHousingResidenceDecor message (100)."
  def max_decor_per_message, do: @max_decor_per_message

  @doc false
  def identity(writer, {realm_id, id}),
    do: writer |> PacketWriter.write_bits(realm_id, 14) |> PacketWriter.write_bits(id, 64)

  def identity(writer, id) when is_integer(id), do: identity(writer, {realm_id(), id})

  @doc false
  def u32(writer, value), do: PacketWriter.write_bits(writer, trunc(value || 0), 32)

  @doc false
  def f32(writer, value), do: PacketWriter.write_float32_bits(writer, (value || 0) / 1)

  @doc false
  def residence(w, r) do
    w
    |> identity(r.id)
    |> PacketWriter.write_bits(Map.get(r, :neighbourhood_id, 0), 64)
    |> PacketWriter.write_bits(Map.get(r, :owner_id) || 0, 64)
    |> PacketWriter.write_bits(Map.get(r, :guild_owner_id) || 0, 64)
    |> PacketWriter.write_bits(Map.get(r, :type, 1), 14)
    |> u32(Map.get(r, :tile_id, 0))
    |> PacketWriter.write_wide_string(r.name || "")
    |> u32(r.property_info_id)
    |> u32(Map.get(r, :residence_info_id, 0))
    |> u32(r.wallpaper)
    |> u32(r.entryway)
    |> u32(r.roof)
    |> u32(r.door)
    |> u32(r.sky)
    |> u32(r.music)
    |> u32(r.ground)
    |> u32(r.flags)
    |> u32(r.harvest_split)
    |> u32(r.garden_split)
    # 64 bytes: the residence's remodel unlock bits, one per HousingWallpaperInfo unlockIndex
    # (byte index >>> 3, bit index &&& 7); the client lists a row whose bit is set at cost 0
    # (`BezgelorWorld.Housing.Rules.unlock_bits/1`). All 0 when none is given.
    |> PacketWriter.write_bytes_bits(unlocks(r))
    |> PacketWriter.write_bits(if(Map.get(r, :deleted, false), do: 1, else: 0), 1)
  end

  defp unlocks(%{unlocks: <<_::binary-size(64)>> = bits}), do: bits
  defp unlocks(_r), do: :binary.copy(<<0>>, 64)

  @doc false
  def plot(w, p) do
    contributions = pad5(Map.get(p, :contributions, []))
    decay = pad5(Map.get(p, :decay, []))

    w =
      w
      |> u32(p.index)
      |> u32(p.plug_item_id)
      |> u32(p.plug_facing)
      |> u32(p.plot_info_id)

    w = Enum.reduce(contributions, w, &u32(&2, &1))
    w = Enum.reduce(decay, w, &u32(&2, &1))

    w
    |> u32(Map.get(p, :upkeep_charges, 0))
    |> f32(Map.get(p, :upkeep_time, 0.0))
    |> PacketWriter.write_bits(p.build_state, 3)
    |> u32(Map.get(p, :build_stage, 0))
    |> f32(Map.get(p, :build_bonus, 0.0))
    |> f32(Map.get(p, :build_start_time, 0.0))
  end

  defp pad5(list), do: Enum.take(list ++ [0, 0, 0, 0, 0], 5)

  @doc false
  def decor(w, d) do
    {px, py, pz} = Map.get(d, :position, {0.0, 0.0, 0.0})
    {qx, qy, qz, qw} = Map.get(d, :rotation, {0.0, 0.0, 0.0, 1.0})

    w
    |> identity(d.residence_id)
    |> PacketWriter.write_bits(d.id, 64)
    |> u32(Map.get(d, :decor_type, 0))
    |> u32(Map.get(d, :mannequin, 0))
    |> u32(Map.get(d, :flags, 0))
    |> u32(Map.get(d, :hook_index, 0))
    |> u32(Map.get(d, :plot_index, 0x7FFF_FFFF))
    |> f32(Map.get(d, :scale, 0.0))
    |> f32(px)
    |> f32(py)
    |> f32(pz)
    |> f32(qx)
    |> f32(qy)
    |> f32(qz)
    |> f32(qw)
    |> u32(Map.get(d, :decor_info_id, 0))
    |> u32(Map.get(d, :active_prop_unit_id, 0))
    |> PacketWriter.write_bits(Map.get(d, :parent_id, 0), 64)
    |> PacketWriter.write_bits(Map.get(d, :colour_shift, 0), 14)
  end

  @doc false
  def neighbour(w, n) do
    w
    |> PacketWriter.write_bits(n.character_id, 64)
    |> PacketWriter.write_bits(Map.get(n, :unused, 0), 64)
    |> identity(n.identity)
    |> u32(n.permissions)
  end

  @doc """
  ServerHousingResidenceDecor messages for `decor`, at most 100 decor each,
  with MessagesRemaining counting down to 0. None for no decor: the client
  looks the residence up from the first decor's identity, so a message with
  no decor must never be sent (handler 0x1404baad0); decor isn't needed to
  finish loading a residence.
  """
  @spec decor_messages([map()]) :: [struct()]
  def decor_messages([]), do: []

  def decor_messages(decor) do
    chunks = Enum.chunk_every(decor, @max_decor_per_message)
    n = length(chunks)

    chunks
    |> Enum.with_index()
    |> Enum.map(fn {chunk, i} ->
      struct(__MODULE__.ServerHousingResidenceDecor, decor: chunk, remaining: n - i - 1)
    end)
  end

  # -- messages ---------------------------------------------------------------------

  # 0x010E: the player's residence id (0 = none: HousingLib.IsResidenceOwner is
  # false), its neighbourhood and its privacy level as flags (NexusForever
  # ResidencePrivacyLevelFlags: 0 public, 1 private, 2 neighbours, 4 roommates).
  packet ServerHousingBasics, :server_housing_basics,
    residence_id: 0,
    neighbourhood_id: 0,
    privacy_flags: 0 do
    w
    |> PacketWriter.write_bits(p.residence_id, 64)
    |> PacketWriter.write_bits(p.neighbourhood_id, 64)
    |> Housing.u32(p.privacy_flags)
  end

  # 0x04DF: residences on the map (NexusForever SendResidences).
  packet ServerHousingResidences, :server_housing_residences, residences: [] do
    Enum.reduce(p.residences, Housing.u32(w, length(p.residences)), &Housing.residence(&2, &1))
  end

  # 0x04E1: a residence's plots.
  packet ServerHousingPlots, :server_housing_plots, residence_id: 0, plots: [] do
    w = w |> Housing.identity(p.residence_id) |> Housing.u32(length(p.plots))
    Enum.reduce(p.plots, w, &Housing.plot(&2, &1))
  end

  # 0x04DE: decor (crated and placed); count, then MessagesRemaining.
  packet ServerHousingResidenceDecor, :server_housing_residence_decor, decor: [], remaining: 0 do
    w = w |> Housing.u32(length(p.decor)) |> Housing.u32(p.remaining)
    Enum.reduce(p.decor, w, &Housing.decor(&2, &1))
  end

  # 0x0536: a housing result (an error, or a neighbour invite outcome).
  packet ServerHousingResult, :server_housing_result,
    residence_id: 0,
    player_name: "",
    result: 1 do
    w
    |> Housing.identity(p.residence_id)
    |> PacketWriter.write_character_name(p.player_name || "")
    |> PacketWriter.write_bits(p.result, 7)
  end

  # 0x0507: the player's neighbour list.
  packet ServerHousingNeighbours, :server_housing_neighbours, neighbours: [] do
    Enum.reduce(p.neighbours, Housing.u32(w, length(p.neighbours)), &Housing.neighbour(&2, &1))
  end

  # 0x0519: one neighbour added (0), its permissions changed (1), removed (2) or
  # reloaded (3). The client reads the result as 3 bits (NexusForever: 7).
  packet ServerHousingNeighbourUpdate, :server_housing_neighbour_update,
    neighbour: nil,
    result: 0 do
    w |> Housing.neighbour(p.neighbour) |> PacketWriter.write_bits(p.result, 3)
  end

  # 0x0514: an invitation to become neighbours (HousingNeighborInviteRecieved).
  packet ServerHousingNeighbourInviteReceived, :server_housing_neighbour_invite_received,
    residence_id: 0,
    inviter_name: "" do
    w
    |> Housing.identity(p.residence_id)
    |> PacketWriter.write_character_name(p.inviter_name || "")
  end

  # 0x0527: public residences to visit (HousingLib.RequestRandomResidenceList):
  # identity, then the owner's name, then the residence's name (NexusForever
  # order). The client sends the identity back in ClientHousingVisit
  # (RequestRandomVisit); `id` here is the owner's character id (designed: so a
  # visit identity is always a character's, as VisitNeighborResidence's is).
  packet ServerHousingRandomResidenceList, :server_housing_random_residence_list,
    residences: [] do
    Enum.reduce(p.residences, Housing.u32(w, length(p.residences)), fn r, w ->
      w
      |> Housing.identity(r.id)
      |> PacketWriter.write_character_name(r.owner_name || "")
      |> PacketWriter.write_wide_string(r.name || "")
    end)
  end

  # 0x0526: communities to visit (HousingLib.RequestRandomCommunityList): identity,
  # then the community's name, then its leader's name (Struct_14009cf80, which the
  # residence list above shares; docs/community/protocol/structs.md). No public
  # community listing is kept, so the server sends it empty
  # (`BezgelorWorld.Housing.random_community_list/0`).
  packet ServerHousingRandomCommunityList, :server_housing_random_community_list,
    communities: [] do
    Enum.reduce(p.communities, Housing.u32(w, length(p.communities)), fn c, w ->
      w
      |> Housing.identity(c.id)
      |> PacketWriter.write_wide_string(c.name || "")
      |> PacketWriter.write_wide_string(c.leader || "")
    end)
  end

  # 0x0508: the plug (FABkit) vendor list; ListType must be 0 or the client
  # ignores the contents (NexusForever).
  packet ServerHousingVendorList, :server_housing_vendor_list, plugs: [], list_type: 0 do
    w =
      Enum.reduce(p.plugs, Housing.u32(w, length(p.plugs)), fn plug, w ->
        w
        |> PacketWriter.write_bits(Map.get(plug, :source_id, 0), 64)
        |> Housing.u32(plug.plug_item_id)
        |> Housing.u32(Map.get(plug, :cost, 0))
        |> Housing.u32(Map.get(plug, :flags, 0))
      end)

    PacketWriter.write_bits(w, p.list_type, 2)
  end

  # 0x053B: a plot's plug build progress.
  packet ServerHousingBuildState, :server_housing_build_state,
    residence_id: 0,
    plot_index: 0,
    build_stage: 0,
    state: 0 do
    w
    |> Housing.identity(p.residence_id)
    |> Housing.u32(p.plot_index)
    |> Housing.u32(p.build_stage)
    |> PacketWriter.write_bits(p.state, 3)
  end

  # 0x04FE: shown to a neighbour who harvested on the owner's plot: these items
  # (the owner's share of the split) were sent to the owner. Count, then the
  # item ids, then the counts (NexusForever order).
  packet ServerHousingHarvestItemsSentToOwner, :server_housing_harvest_items_sent_to_owner,
    items: [] do
    w = Housing.u32(w, length(p.items))
    w = Enum.reduce(p.items, w, fn {item_id, _count}, w -> Housing.u32(w, item_id) end)
    Enum.reduce(p.items, w, fn {_item_id, count}, w -> Housing.u32(w, count) end)
  end

  # 0x053A: the unit (a u32 unit id; NexusForever writes 64 bits, the client reads 32)
  # a usable decor (HousingDecorInfo.creature2IdActiveProp)
  # spawned is attached to the decor item.
  packet ServerHousingAttachUnitToDecorItem, :server_housing_attach_unit_to_decor_item,
    residence_id: 0,
    decor_id: 0,
    unit_id: 0 do
    w
    |> Housing.identity(p.residence_id)
    |> PacketWriter.write_bits(p.decor_id, 64)
    |> Housing.u32(p.unit_id)
  end

  # 0x0533: what the player may do on this residence (0 cannot edit, 1 can
  # edit, 2 it is theirs; NexusForever OwnershipType).
  packet ServerHousingOwnership, :server_housing_ownership, residence_id: 0, ownership: 0 do
    w |> Housing.identity(p.residence_id) |> Housing.u32(p.ownership)
  end

  # 0x051F: every decor of a plot went to the crate.
  packet ServerHousingCrateAllDecorOnPlot, :server_housing_crate_all_decor_on_plot,
    residence_id: 0,
    plot_index: 0 do
    w |> Housing.identity(p.residence_id) |> Housing.u32(p.plot_index)
  end

  # 0x016C: show an action bar (housing: ShortcutSet FloatingSpellBar 7,
  # ActionBarShortcutSet 1553, NexusForever ResidenceMapInstance.AddEntity).
  packet ServerShowActionBar, :server_show_action_bar,
    shortcut_set: 7,
    shortcut_set_id: 1553,
    unit_id: 0 do
    w
    |> PacketWriter.write_bits(p.shortcut_set, 4)
    |> PacketWriter.write_bits(p.shortcut_set_id, 14)
    |> Housing.u32(p.unit_id)
  end
end
