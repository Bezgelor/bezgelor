defmodule BezgelorProtocol.Opcode do
  @moduledoc """
  WildStar game message opcodes.

  ## Overview

  Opcodes are 16-bit identifiers for packet types. Values come from
  `BezgelorProtocol.Opcode.Table`, which is generated from NexusForever's
  `GameMessageOpcode` enum by `tools/gen_opcodes.py`. Never hand-edit opcode
  values; regenerate the table instead.

  Canonical atoms are the snake_cased NexusForever names
  (`ServerSpellStart` -> `:server_spell_start`). A small set of legacy atom
  names used by existing packet modules are accepted as aliases.

  Where we named a message before NexusForever did, or kept a name it has
  since changed, our atom stays canonical and NexusForever's is an alias, so
  regenerating the table never changes the atom `from_integer/1` returns for
  a number. A number with two canonical atoms is a compile error until one
  is made an alias of the other (or listed in `@preferred`).

  Atoms that are neither canonical nor aliases are unknown: `fetch/1`
  returns `:error` and `to_integer/1` raises.

  ## Usage

      iex> Opcode.to_integer(:server_hello)
      3

      iex> Opcode.from_integer(0x0003)
      {:ok, :server_hello}
  """

  alias BezgelorProtocol.Opcode.Table

  # Legacy atom => canonical atom. Only names whose value already matched
  # NexusForever and whose packet is the same message belong here.
  @aliases %{
    client_state: :state,
    client_hello_auth_realm: :client_hello_auth,
    server_auth_accepted_realm: :server_auth_accepted,
    server_auth_denied_realm: :server_auth_denied,
    server_reward_property_set: :server_premium_rewards,
    server_account_currency_set: :server_account_currencies,
    client_unknown_0x0269: :client_credd_exchange_info_request,
    client_unknown_0x07CC: :client_reward_rotations_request_update,
    client_unknown_0x00D5: :client_combat_options,
    client_unknown_0x0635: :server0635,
    server_world_enter: :server_change_world,
    server_housing_neighbors: :server_housing_neighbours,
    client_group_mentoring_cancel: :client_group_cancel_mentoring,
    client_group_mentoring_accept: :client_group_mentor,
    client_close_mentoring_aoi_dialog: :client_group_close_mentoring_dialog,
    server_group_mentoring_result: :server_group_mentor,
    server_achievement_list: :server_achievement_init,
    server_quest_list: :server_quest_init,
    server_cinematic_actor_attach: :server_cinematic_camera_attach,
    server_cinematic_transition: :server_cinematic_camera,
    server_cinematic_visual_effect: :server_cinematic_visual_effect_add,
    server_cinematic_transition_duration_set: :server_cinematic_scale_transition,
    server_cinematic_scene: :server_cinematic_flags,
    server_cinematic_actor: :server_cinematic_actor_add,
    server_cinematic_show_animate: :server_cinematic_start,
    # NexusForever's names for messages we named first (@extra) or under a name it has
    # since changed (@renamed). Ours stay canonical: packets, handlers and tests use them.
    server_item_trade_partners: :server_item_modified,
    client_item_repair: :client_repair_items,
    server_item_repair_completed: :server_repair_completed,
    server_item_durability: :server_item_durability_update,
    server_unlock_mount_notification: :server_unlock_mount,
    client_item_loot: :client_item_use_loot_bag,
    bi0635: :server0635,
    # NexusForever's placeholders for the spline messages named in @extra.
    server081a: :server_spline_add,
    server081b: :server_spline_modify,
    server081c: :server_spline_remove
  }

  # Opcodes observed from the client that NexusForever doesn't name: {atom, value, name}.
  @extra [
    # One float, sent from the player's movement update (0x1403a62f1) when a value of the
    # movement state passes a threshold. The Genesis Prime server calls it impact_severity;
    # the client shows no more than that, so it keeps its placeholder name.
    {:client_unknown_0x00FB, 0x00FB, "ClientUnknown0x00FB"},
    # Flight-path taxis, from the client (docs/research/2026-10-10-taxis.md):
    # Unit:PurchaseFlightPath's message and the unlocked-node add/clear
    # messages next to ServerFlightPathUpdate (0x0188).
    {:client_purchase_flight_path, 0x00FF, "ClientPurchaseFlightPath"},
    {:server_flight_path_add, 0x0186, "ServerFlightPathAdd"},
    {:server_flight_path_clear, 0x0187, "ServerFlightPathClear"},
    # The taxi's landing sound (UnitVehicle.soundEventIdLanding of the player's taxi).
    {:server_taxi_landing, 0x083A, "ServerTaxiLanding"},
    # Boarding a vehicle unit: the client's "Vehicle" activation (0x14039e260) sends the unit
    # and a seat (BezgelorWorld.Zone.VehicleSeats).
    {:client_vehicle_board, 0x01B0, "ClientVehicleBoard"},
    # The characters an item may still be traded to, and for how long.
    {:server_item_modified, 0x007E, "ServerItemModified"},
    # Services (docs/research/2026-10-11-services.md), from the client's pack and
    # unpack functions: the repair request (Global RepairItemVendor /
    # RepairAllItemsVendor, three u64), its confirmation (RepairItemCompleted),
    # the bind point the player is bound to (sets GameLib.HasBindPoint) and an
    # item's new durability (ItemDurabilityUpdate).
    {:client_repair_items, 0x014C, "ClientRepairItems"},
    {:server_repair_completed, 0x014D, "ServerRepairCompleted"},
    {:server_bind_point, 0x016D, "ServerBindPoint"},
    # A unit's two flag words, sent right after its creation (docs/research/2026-10-21-dead-pose.md).
    {:server_unit_flags, 0x0889, "ServerUnitFlags"},
    {:server_item_durability_update, 0x01A7, "ServerItemDurabilityUpdate"},
    # A scheduled event starts or ends (the Bloodfeast's red sky): `ServerScheduledEvent` says where the client reads it.
    {:server_scheduled_event, 0x036F, "ServerScheduledEvent"},
    # The inlaid AMPs a character has unlocked (docs/research/2026-10-11-amps.md).
    {:server_unlocked_amps, 0x019C, "ServerUnlockedAmps"},
    # The client's "creature became aware" cue (ServerUnitAware).
    {:server_unit_aware, 0x0879, "ServerUnitAware"},
    # Housing neighbours (docs/research/2026-10-11-housing.md), from the client's
    # sender HousingLib.NeighborInviteByName (residence identity + name). The answer,
    # NeighborInviteAccept/Decline (1 bit), is NexusForever's
    # ClientHousingNeighbourInviteResponse at 0x0513.
    {:client_housing_neighbour_invite, 0x0512, "ClientHousingNeighbourInvite"},
    # Storefront (docs/research/2026-10-12-storefront.md), named from the shape of
    # the client's functions and the Lua events it raises: the history request
    # (StorefrontLib.RequestHistory), and the store error, purchase result and
    # purchase history messages.
    {:client_storefront_request_history, 0x082E, "ClientStorefrontRequestHistory"},
    {:server_store_error, 0x098A, "ServerStoreError"},
    {:server_store_purchase_offer_result, 0x098C, "ServerStorePurchaseOfferResult"},
    {:server_store_purchase_history, 0x098E, "ServerStorePurchaseHistory"},
    # A unit's stealth state (unit id, 1 bit): the client's handler calls the unit's SetStealth
    # (see Packets.World.ServerUnitStealth).
    {:server_unit_stealth, 0x08F5, "ServerUnitStealth"},
    # What is added to a unit's own value of a stat: the maximum of a player's interrupt armor
    # (see Packets.World.ServerUnitStatBonus).
    {:server_unit_stat_bonus, 0x093D, "ServerUnitStatBonus"},
    # A pet command button of a shown bar: the bar's slot and the button's index, two u32 (the
    # client's pack function 0x14007ec70 for both; the shortcut execution, 0x1405c9b90, sends
    # 0x068A for shortcut type 11 and 0x0073 for type 12). The names are ours.
    {:client_pet_command, 0x068A, "ClientPetCommand"},
    {:client_pet_bar_command, 0x0073, "ClientPetBarCommand"},
    # Zone map pings: the client's zone map sends the first (an identity and three floats; the
    # handler at 0x1406bfa00) and its handler string for the second is ZoneMapPing (identity,
    # position). The pull request that added these two relies on the names of #784; only these
    # two are taken here, and their provenance is the one that pull request records.
    {:client_zone_map_ping, 0x0459, "ClientZoneMapPing"},
    {:server_zone_map_ping, 0x045A, "ServerZoneMapPing"},
    # The sharer's chat line for a quest share: quest 15 bits, audience 3 bits, result 32, unit 32 (the
    # client's handler at 0x140603610; BezgelorWorld.Group.QuestShare).
    {:server_quest_share_result, 0x0461, "ServerQuestShareResult"},
    # Who tagged a unit (see Packets.World.ServerUnitTagOwner).
    {:server_unit_tag_owner, 0x093E, "ServerUnitTagOwner"},
    # Names from krakal's NexusForever work, not yet in its GameMessageOpcode: open pull
    # requests 514 (units), 515 (player), 537 (miscellaneous) and 540 (movement), and the
    # `groups` branch. Names only: nothing here is handled or sent. For each, the client's
    # own (de)serializer (docs/community/protocol/messages.json) has the shape of the upstream
    # model, and the comment gives what else the client shows: a string its handler uses,
    # the Lua function that sends it (docs/community/lua-api), or nothing ("layout only").
    # Where the client's widths differ from the upstream model, the client's are given.
    #
    # Map pings. The client's (layout only; it pairs with the server's): an identity and
    # three floats. The server's (handler string ZoneMapPing): identity, Vector3.
    {:client_zone_map_ping, 0x0459, "ClientZoneMapPing"},
    {:server_zone_map_ping, 0x045A, "ServerZoneMapPing"},
    # Quest 15, 3, 32, 32 (handler string "quest").
    {:server_quest_share_result, 0x0461, "ServerQuestShareResult"},
    # GroupLib.GotoGroupInstance (group 64) and SetInstanceDifficulty (group 64,
    # difficulty 2); the server's 64, 32, 2 (layout only).
    {:client_group_go_to_instance, 0x0411, "ClientGroupGoToInstance"},
    {:client_group_set_instance_difficulty, 0x0412, "ClientGroupSetInstanceDifficulty"},
    {:server_group_instance_difficulty, 0x0414, "ServerGroupInstanceDifficulty"},
    # Raid order: group 64, identity, index 32 and group 64, identity, identity (layout
    # only); the server's list (handler string Group_MemberOrderChanged).
    {:client_group_set_order, 0x045C, "ClientGroupSetOrder"},
    {:client_group_swap_order, 0x0463, "ClientGroupSwapOrder"},
    {:server_group_member_order_changed, 0x0438, "ServerGroupMemberOrderChanged"},
    # Group 64 and GroupMarkerInfo (handler string Group_SetMark).
    {:server_group_marks, 0x0431, "ServerGroupMarks"},
    # Handler strings MatchingPenaltyUpdated and GroupLeaderPhaseChanged.
    {:server_group_matching_penalty_updated, 0x0436, "ServerGroupMatchingPenaltyUpdated"},
    {:server_group_leader_phase_changed, 0x042A, "ServerGroupLeaderPhaseChanged"},
    # Group 64, identity, then (world 15, prime level 16) pairs (layout only).
    {:server_group_member_prime_level_update, 0x0468, "ServerGroupMemberPrimeLevelUpdate"},
    # GroupLib.AcceptMentoring, CancelMentoring and CloseMentoringAOIDialog; the result,
    # 64, 32, identity, identity, 1 (handler string "target").
    {:client_group_mentoring_accept, 0x043E, "ClientGroupMentoringAccept"},
    {:client_group_mentoring_cancel, 0x043B, "ClientGroupMentoringCancel"},
    {:client_close_mentoring_aoi_dialog, 0x0439, "ClientCloseMentoringAOIDialog"},
    {:server_group_mentoring_result, 0x0441, "ServerGroupMentoringResult"},
    # Empty (handler strings ForceResurrect and ScriptResurrect).
    {:server_force_resurrect, 0x0101, "ServerForceResurrect"},
    {:server_script_resurrect, 0x0160, "ServerScriptResurrect"},
    # Handler strings ElderPointsGained, ElderPointsLimitReached, PrimalMatrixUpdated,
    # UpdateGearScore and ShowActionBarShortcut. In the client, ServerPrimeLevelsAchieved
    # is a count and (world 15, level 16) pairs, not a 32-bit world (layout only), and
    # ServerActionBarSetDynamic starts set 4, unit 32, count 4, not a 32-bit count.
    {:server_elder_points, 0x01A4, "ServerElderPoints"},
    {:server_elder_points_limit_reached, 0x00EE, "ServerElderPointsLimitReached"},
    {:server_primal_matrix_update, 0x06DF, "ServerPrimalMatrixUpdate"},
    {:server_update_gear_score, 0x01A6, "ServerUpdateGearScore"},
    {:server_prime_levels_achieved, 0x01B2, "ServerPrimeLevelsAchieved"},
    {:server_action_bar_set_dynamic, 0x016B, "ServerActionBarSetDynamic"},
    # Splines, NexusForever's Server081A to Server081C (layout only). Add: id 32, world 15
    # (upstream 32), type 2 and nodes of a float, a Vector3, four floats, a float and a u32
    # (upstream has an integer for the first), the shape of a Spline2Node's time,
    # position, facing, delay and event. Modify: id, 32, Vector3 and a count of floats.
    # Remove: the id.
    {:server_spline_add, 0x081A, "ServerSplineAdd"},
    {:server_spline_modify, 0x081B, "ServerSplineModify"},
    {:server_spline_remove, 0x081C, "ServerSplineRemove"},
    # 1 bit and three floats, sent once from the player's movement update (0x1403a5f15) with
    # a position the update may have clamped: the player is below the map's ground, and with the
    # bit set the camera no longer follows them (`BezgelorProtocol.FixedCamera`). Both names fit,
    # the Genesis Prime server's (fell_below_floor) and this one.
    {:client_game_camera_constrained, 0x00FC, "ClientGameCameraConstrained"},
    # Minimap marker: unit 32 and a 14-bit marker, not 16 as upstream; hidden: unit 32 and
    # 1 bit (handler string UnitMiniMapMarkerChanged for both).
    {:server_unit_minimap_marker_changed, 0x088A, "ServerUnitMinimapMarkerChanged"},
    {:server_unit_minimap_marker_hidden, 0x08AC, "ServerUnitMinimapMarkerHidden"},
    # Unit 32 and a name; unit 32, title 14, creature 18 and a name (handler strings
    # UnitNameChanged, and UnitTitleChanged for the second).
    {:server_unit_name_change, 0x08CC, "ServerUnitNameChange"},
    {:server_unit_name_and_title_change, 0x0939, "ServerUnitNameAndTitleChange"},
    # Unit 32, 18, 17, 1, 1 and unit 32, 32, two floats, 32, 16 (layout only).
    {:server_unit_appearance, 0x08A8, "ServerUnitAppearance"},
    {:server_set_unit_in_model_sequence, 0x074A, "ServerSetUnitInModelSequence"},
    # Unit 32 and 32 (handler strings RefreshHealthCeiling and RefreshHealthFloor).
    {:server_refresh_health_ceiling, 0x093F, "ServerRefreshHealthCeiling"},
    {:server_refresh_health_floor, 0x0940, "ServerRefreshHealthFloor"},
    # Empty (handler string DatacubeUpdated).
    {:server_datacube_clear_all, 0x00DF, "ServerDatacubeClearAll"},
    # Three more from the client's own handlers (not from NexusForever's work); the shapes are
    # in messages.json. Unit 32, 18, 32 and an error code 8: the handler (case 0x1403ef0ab) acts
    # only when the unit is the local player and runs the error display ServerGenericError
    # (0x0106) runs, reading just the unit and the code ("EGenericError" in its text).
    {:server_unit_generic_error, 0x0110, "ServerUnitGenericError"},
    # Milliseconds 32 and a stopped bit (handler string Group_MentorLeftAOI: the client divides
    # the first by 1000 for nTimeUntilCanceled and passes the bit as bTimerStop).
    {:server_group_mentor_left_aoi, 0x043A, "ServerGroupMentorLeftAOI"},
    # Unit 32 and a reason 32 (handler string UnitEvaded). The handler fires the event, with
    # the unit, the local player, the reason and a floating text (text id 0x5F95D), only for a
    # known unit and reason 4; the event's docs list the reasons 2, 5 and 6, so which reasons
    # this message carries is not settled.
    {:server_unit_evaded, 0x0897, "ServerUnitEvaded"},
    # Empty (one unpack function with ServerPlayerEnteredWorld, 0x14007d8e0); the names are ours. The
    # handlers (0x3c9970, 0x3c9a70) play a random line of a voice bank, named by GameFormula 1076
    # (Holo-Crypt) and 1077 (Transmat Recall).
    {:server_holo_crypt_voice, 0x010D, "ServerHoloCryptVoice"},
    {:server_transmat_recall_voice, 0x00B7, "ServerTransmatRecallVoice"}
  ]

  # Names NexusForever has since changed, kept because our packets, handlers and tests
  # use them. Its newer name for each is an alias of ours (see @aliases).
  @renamed [
    {:server_unlock_mount, 0x0129, "ServerUnlockMount"},
    {:client_item_use_loot_bag, 0x015E, "ClientItemUseLootBag"},
    {:server0635, 0x0635, "Server0635"}
  ]

  # NexusForever has two names for 0x07DF; prefer the one our code uses.
  @preferred %{0x07DF => :client_realm_select}

  @entries Table.entries() ++ @extra ++ @renamed

  @opcode_map Map.new(@entries, fn {atom, value, _} -> {atom, value} end)
  @names Map.new(@entries, fn {atom, _, name} -> {atom, name} end)
  @reverse_map @entries
               |> Enum.reverse()
               |> Map.new(fn {atom, value, _} -> {value, Map.get(@aliases, atom, atom)} end)
               |> Map.merge(@preferred)
  @canonical @opcode_map |> Map.keys() |> Enum.reject(&Map.has_key?(@aliases, &1))

  for {legacy, canonical} <- @aliases do
    unless Map.has_key?(@opcode_map, canonical) do
      raise CompileError, description: "alias #{legacy} -> unknown opcode #{canonical}"
    end
  end

  # A number must have one canonical atom, or from_integer/1 would pick one by table order
  # (and a regenerated table could silently change it).
  for {value, entries} <- Enum.group_by(@entries, &elem(&1, 1)),
      atoms <- [entries |> Enum.map(&Map.get(@aliases, elem(&1, 0), elem(&1, 0))) |> Enum.uniq()],
      length(atoms) > 1 and not Map.has_key?(@preferred, value) do
    raise CompileError,
      description:
        "opcode 0x#{value |> Integer.to_string(16) |> String.pad_leading(4, "0")} has " <>
          "several names (#{Enum.join(atoms, ", ")}): make one an alias of the other in " <>
          "@aliases, or list the number in @preferred"
  end

  @type t :: atom()

  @doc "Resolve an alias to its canonical atom. Unknown atoms are returned unchanged."
  @spec canonical(t()) :: t()
  def canonical(opcode) when is_atom(opcode), do: Map.get(@aliases, opcode, opcode)

  @doc "Is this atom a real (NexusForever-known) opcode or alias?"
  @spec known?(t()) :: boolean()
  def known?(opcode) when is_atom(opcode), do: Map.has_key?(@opcode_map, canonical(opcode))

  @doc "Look up the integer value for an opcode atom."
  @spec fetch(t()) :: {:ok, non_neg_integer()} | :error
  def fetch(opcode) when is_atom(opcode), do: Map.fetch(@opcode_map, canonical(opcode))

  @doc "Convert opcode atom to integer value. Raises for unknown opcodes."
  @spec to_integer(t()) :: non_neg_integer()
  def to_integer(opcode) when is_atom(opcode) do
    case fetch(opcode) do
      {:ok, value} ->
        value

      :error ->
        raise ArgumentError, "unknown opcode #{inspect(opcode)} (not in NexusForever table)"
    end
  end

  @doc "Convert integer to canonical opcode atom."
  @spec from_integer(non_neg_integer()) :: {:ok, t()} | {:error, :unknown_opcode}
  def from_integer(value) when is_integer(value) do
    case Map.fetch(@reverse_map, value) do
      {:ok, opcode} -> {:ok, opcode}
      :error -> {:error, :unknown_opcode}
    end
  end

  @doc "Get human-readable name for an opcode atom or integer."
  @spec name(t() | non_neg_integer()) :: String.t()
  def name(opcode) when is_atom(opcode) do
    Map.get(@names, canonical(opcode), Atom.to_string(opcode))
  end

  def name(value) when is_integer(value) do
    case from_integer(value) do
      {:ok, atom} -> name(atom)
      _ -> "Unknown(0x#{value |> Integer.to_string(16) |> String.pad_leading(4, "0")})"
    end
  end

  @doc "List all canonical opcodes."
  @spec all() :: [t()]
  def all, do: @canonical
end
