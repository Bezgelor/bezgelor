defmodule BezgelorWorld.HandlerRegistration do
  @moduledoc """
  Registers world handlers with the packet registry at application startup.

  This module breaks the compile-time dependency between bezgelor_protocol
  and bezgelor_world by registering handlers at runtime instead of hardcoding
  them in PacketRegistry's default_handlers.

  ## Why This Exists

  The protocol layer shouldn't have compile-time knowledge of world handlers.
  This allows proper layering:
  - bezgelor_protocol depends on bezgelor_db (for auth)
  - bezgelor_world depends on bezgelor_protocol (for packets)
  - No reverse dependency from protocol to world

  ## Usage

  Called automatically from `BezgelorWorld.Application.start/2` before
  the supervision tree starts.
  """

  alias BezgelorProtocol.{Opcode, PacketRegistry}

  alias BezgelorWorld.Handler.{
    ActivityHandler,
    CinematicHandler,
    BindHandler,
    AccountHandler,
    ClientChatHandler,
    CostumeHandler,
    DuelHandler,
    FortuneHandler,
    GroupHandler,
    GuildHandler,
    ItemDeleteHandler,
    ItemMoveHandler,
    ItemSplitHandler,
    LeaderboardHandler,
    LootHandler,
    LoreHandler,
    MailHandler,
    NpcHandler,
    PetHandler,
    PlayerInfoHandler,
    QuestHandler,
    RapidTransportHandler,
    RepairHandler,
    RewardHandler,
    PathMissionHandler,
    SocialHandler,
    StorefrontHandler,
    StuckHandler,
    StylistHandler,
    SpecHandler,
    TaxiHandler,
    TradeHandler,
    TitleHandler,
    VendorBuybackHandler,
    VendorPurchaseHandler,
    VendorSellHandler,
    VendorSellJunkHandler
  }

  require Logger

  # Only handlers for messages the real client sends, with packet readers checked
  # against the client's layout. Systems still to be ported (friends, guilds,
  # ...) add their registrations here when they land.
  @registrations [
    # Chat (NexusForever ClientChatHandler: ! commands, local and zone channels;
    # emotes are BezgelorProtocol.Handler.EmoteHandler)
    {:client_chat, ClientChatHandler},
    # The client's own /c slash command (ClientCheat): the same commands as `!` in chat
    {:client_cheat, BezgelorWorld.Handler.ClientCheatHandler},
    # The client's Report a Bug and Report Player windows (BezgelorWorld.BugReport)
    {:client_report_bug, BezgelorWorld.Handler.BugReportHandler.Window},
    {:client_incident_report, BezgelorWorld.Handler.BugReportHandler.Incident},
    # Addon channels (ICComm): the Field Kit addon's private line (BezgelorWorld.FieldKit)
    {:client_ic_comm_channel_join, BezgelorWorld.Handler.FieldKitHandler.Join},
    {:client_ic_comm_message, BezgelorWorld.Handler.FieldKitHandler.Message},
    {:client_ic_comm_channel_not_joined, BezgelorWorld.Handler.FieldKitHandler.NotJoined},
    # Inventory (NexusForever Handler/Item)
    {:client_item_move, ItemMoveHandler},
    # Right-click moves an item between the bags and the bank (the client picks no slot)
    {:client_item_bank_operation, BezgelorWorld.Handler.ItemBankOperationHandler},
    {:client_item_split, ItemSplitHandler},
    {:client_item_delete, ItemDeleteHandler},
    {:client_item_use, BezgelorWorld.Handler.ItemUseHandler},
    # Vendors (NexusForever Handler/Vendor)
    {:client_vendor_purchase, VendorPurchaseHandler},
    {:client_sell_item_to_vendor, VendorSellHandler},
    # The Vendor window's Sell Junk button (from the client; not in NexusForever)
    {:client_sell_junk_to_vendor, VendorSellJunkHandler},
    {:client_buyback_item_from_vendor, VendorBuybackHandler},
    # The Convert window (from the client; not in NexusForever)
    {:client_convert_resource, BezgelorWorld.Handler.ConvertResourceHandler},
    # Repair at a vendor (from the client; not in NexusForever)
    {:client_repair_items, RepairHandler},
    # Bind points and recall (from the client; not in NexusForever)
    {:client_cast_bind_point_spell, BindHandler},
    # Inspecting another player (NexusForever ClientInspectPlayerRequestHandler)
    {:client_inspect_player_request, BezgelorWorld.Handler.InspectHandler},
    {:client_stuck, StuckHandler},
    # GameCommand buttons: the recall menu (bind point, house), the housing
    # bar's Escape (from the client; NexusForever: model only)
    {:client_game_command, BezgelorWorld.Handler.GameCommandHandler},
    # Housing (NexusForever Handler/Housing, completed; BezgelorWorld.Housing,
    # Zone.HousingHooks, Housing.Neighbours)
    {:client_housing_residence_privacy_level, BezgelorWorld.Handler.HousingHandler.Privacy},
    {:client_housing_decor_update, BezgelorWorld.Handler.HousingHandler.DecorUpdate},
    {:client_housing_add_item_to_crate, BezgelorWorld.Handler.HousingHandler.AddItemToCrate},
    {:client_housing_crate_all_decor, BezgelorWorld.Handler.HousingHandler.CrateAll},
    {:client_housing_remodel, BezgelorWorld.Handler.HousingHandler.Remodel},
    {:client_housing_change_interior_wallpaper,
     BezgelorWorld.Handler.HousingHandler.InteriorWallpaper},
    {:client_housing_flags_update, BezgelorWorld.Handler.HousingHandler.FlagsUpdate},
    {:client_housing_plug_update, BezgelorWorld.Handler.HousingHandler.PlugUpdate},
    {:client_housing_neighbour_invite, BezgelorWorld.Handler.HousingHandler.NeighbourInvite},
    {:client_housing_neighbour_invite_response,
     BezgelorWorld.Handler.HousingHandler.NeighbourInviteResponse},
    {:client_housing_neighbour_evict, BezgelorWorld.Handler.HousingHandler.NeighbourEvict},
    {:client_housing_neighbour_set_permission,
     BezgelorWorld.Handler.HousingHandler.NeighbourSetPermission},
    {:client_housing_vendor_list, BezgelorWorld.Handler.HousingHandler.VendorList},
    {:client_housing_rename_property, BezgelorWorld.Handler.HousingHandler.Rename},
    {:client_housing_request_random_residence_list,
     BezgelorWorld.Handler.HousingHandler.RandomList},
    {:client_housing_request_random_community_list,
     BezgelorWorld.Handler.HousingHandler.RandomCommunityList},
    {:client_housing_take_me_home, BezgelorWorld.Handler.HousingHandler.TakeMeHome},
    {:client_housing_visit, BezgelorWorld.Handler.HousingHandler.Visit},
    {:client_housing_edit_mode, BezgelorWorld.Handler.HousingHandler.EditMode},
    {:client_housing_door_interaction, BezgelorWorld.Handler.HousingHandler.DoorInteraction},
    {:client_housing_place_decor, BezgelorWorld.Handler.HousingHandler.PlaceDecor},
    # Travel (NexusForever ClientRapidTransportHandler)
    {:client_rapid_transport, RapidTransportHandler},
    # Flight-path taxis (from the client; not in NexusForever)
    {:client_purchase_flight_path, TaxiHandler},
    # Limited Action Sets: abilities, tiers, AMPs, specs, stance (NexusForever
    # Handler/Spell, with the rules it lacks; BezgelorWorld.Zone.SpecHooks)
    {:client_request_action_set_changes, SpecHandler.Changes},
    {:client_set_spec, SpecHandler.SetSpec},
    {:client_set_stance, SpecHandler.SetStance},
    {:client_respec_amps, SpecHandler.Respec},
    {:client_commit_amp_spec, SpecHandler.CommitAmps},
    {:client_non_spell_action_set_changes, SpecHandler.NonSpell},
    # Player-to-player trade (the client's messages; NexusForever has the models but no trade; BezgelorWorld.Trade)
    {:client_p2p_trading_initiate_trade, TradeHandler.Initiate},
    {:client_p2p_trading_accept_invite, TradeHandler.Accept},
    {:client_p2p_trading_decline_invite, TradeHandler.Decline},
    {:client_p2p_trading_add_item, TradeHandler.AddItem},
    {:client_p2p_trading_remove_item, TradeHandler.RemoveItem},
    {:client_p2p_trading_set_money, TradeHandler.SetMoney},
    {:client_p2p_trading_commit, TradeHandler.Commit},
    {:client_p2p_trading_cancel_trade, TradeHandler.Cancel},
    # Titles (NexusForever ClientTitleSetHandler)
    {:client_title_set, TitleHandler},
    # Galactic Archive (not handled by NexusForever; BezgelorWorld.Lore.Archive)
    {:client_galactic_archive_viewed, LoreHandler.ArchiveViewed},
    {:client_galactic_archive_unlock, LoreHandler.ArchiveUnlock},
    # Madame Fay's Fortunes: the scene opens and closes, the game is not built (#2870)
    {:client_fortune_notify_game, FortuneHandler.NotifyGame},
    {:client_fortune_start, FortuneHandler.Start},
    # Crowd control (the stunned player's directional input).
    {:client_cc_state_stun_update, BezgelorWorld.Handler.StunBreakoutHandler},
    # Unit interaction (NexusForever ClientEntityInteractionHandler)
    {:client_entity_interact, NpcHandler},
    # Chairs (NexusForever ClientEntityInteractChairHandler)
    {:client_entity_interact_chair, BezgelorWorld.Handler.ChairHandler},
    # Instanced maps (F4, BezgelorWorld.Instances): the instance settings dialog,
    # resets, /raidinfo, leaving a pending removal (NF: models, no handlers)
    {:client_set_instance_settings, BezgelorWorld.Handler.InstanceHandler.SetSettings},
    {:client_closed_instance_settings, BezgelorWorld.Handler.InstanceHandler.ClosedSettings},
    {:client_reset_single_instance, BezgelorWorld.Handler.InstanceHandler.ResetSingle},
    {:client_reset_instances, BezgelorWorld.Handler.InstanceHandler.ResetAll},
    {:client_raid_info_request, BezgelorWorld.Handler.InstanceHandler.RaidInfo},
    {:client_leave_pending_removal_instance, BezgelorWorld.Handler.InstanceHandler.LeavePending},
    # Quests (NexusForever Handler/Quest)
    {:client_quest_accept, QuestHandler.Accept},
    {:client_quest_abandon, QuestHandler.Abandon},
    {:client_quest_retry, QuestHandler.Retry},
    {:client_quest_complete, QuestHandler.Complete},
    {:client_quest_set_tracked, QuestHandler.SetTracked},
    {:client_quest_set_ignore, QuestHandler.SetIgnore},
    {:client_cast_objective_ability, QuestHandler.CastObjectiveAbility},
    {:client_quest_share, QuestHandler.Share},
    {:client_quest_share_result, QuestHandler.ShareResult},
    {:client_communicator_action, QuestHandler.CommunicatorAction},
    # Mail (NexusForever Handler/Mail; BezgelorWorld.Mail, Mail.Service)
    {:client_mail_send, MailHandler.Send},
    {:client_mail_open, MailHandler.Open},
    {:client_mail_delete, MailHandler.Delete},
    {:client_mail_pay_cod, MailHandler.PayCod},
    {:client_mail_return, MailHandler.Return},
    {:client_mail_take_attachment, MailHandler.TakeAttachment},
    {:client_mail_take_cash, MailHandler.TakeCash},
    {:client_mail_take_all_from_selection, MailHandler.TakeAll},
    # Who is this character identity? (a mail's sender, ...)
    {:client_player_info_request, PlayerInfoHandler},
    # Paths: ClientPathChangeRequest / ClientPathUnlockRequest are protocol
    # handlers (PacketRegistry) that call the zone instance. Path missions
    # (designed; not in NexusForever: BezgelorWorld.Zone.PathHooks)
    {:client_path_explorer_progress_report, PathMissionHandler.ProgressReport},
    {:client_path_explorer_power_map_progress, PathMissionHandler.PowerMapProgress},
    {:client_cast_path_explorer_searching, PathMissionHandler.Searching},
    {:client_path_scientist_request_scanbot, PathMissionHandler.RequestScanbot},
    {:client_path_scientist_dismiss_scanbot, PathMissionHandler.DismissScanbot},
    {:client_path_scientist_dismiss_scanbot_path_action,
     PathMissionHandler.DismissScanbotPathAction},
    {:client_path_mission_attempt_scientist_experimentation,
     PathMissionHandler.AttemptExperimentation},
    {:client_path_settler_improvement_build_tier, PathMissionHandler.BuildTier},
    # Groups (NexusForever Handler/Group -> GroupServer; BezgelorWorld.Group.Manager)
    {:client_group_invite, GroupHandler.Invite},
    {:client_group_invite_response, GroupHandler.InviteResponse},
    {:client_group_request_join, GroupHandler.RequestJoin},
    {:client_group_request_join_response, GroupHandler.RequestJoinResponse},
    {:client_group_leave, GroupHandler.Leave},
    {:client_group_kick, GroupHandler.Kick},
    {:client_group_promote, GroupHandler.Promote},
    {:client_group_set_role, GroupHandler.SetRole},
    {:client_group_flags_changed, GroupHandler.FlagsChanged},
    {:client_group_loot_rules_change, GroupHandler.LootRulesChange},
    {:client_group_send_ready_check, GroupHandler.SendReadyCheck},
    {:client_group_mark_unit, GroupHandler.MarkUnit},
    {:client_group_mentor, GroupHandler.Mentor},
    {:client_group_cancel_mentoring, GroupHandler.CancelMentoring},
    {:client_group_close_mentoring_dialog, GroupHandler.CloseMentoringDialog},
    # Zone map pings, relayed to the group (from the client; not in NexusForever)
    {:client_zone_map_ping, GroupHandler.MapPing},
    # The group finder (NexusForever Handler/Matching and what it lacks; BezgelorWorld.Matching)
    {:client_matching_queue, BezgelorWorld.Handler.MatchingHandler.Queue},
    {:client_matching_queue_party, BezgelorWorld.Handler.MatchingHandler.QueueParty},
    {:client_matching_queue_random, BezgelorWorld.Handler.MatchingHandler.QueueRandom},
    {:client_matching_queue_random_party, BezgelorWorld.Handler.MatchingHandler.QueueRandomParty},
    {:client_matching_queue_leave, BezgelorWorld.Handler.MatchingHandler.QueueLeave},
    {:client_matching_queue_leave_as_group,
     BezgelorWorld.Handler.MatchingHandler.QueueLeaveAsGroup},
    {:client_matching_queue_leave_all, BezgelorWorld.Handler.MatchingHandler.QueueLeaveAll},
    {:client_matching_role_check_response,
     BezgelorWorld.Handler.MatchingHandler.RoleCheckResponse},
    {:client_matching_match_ready_response, BezgelorWorld.Handler.MatchingHandler.ReadyResponse},
    {:client_matching_transfer_into_match,
     BezgelorWorld.Handler.MatchingHandler.TransferIntoMatch},
    {:client_matching_match_leave, BezgelorWorld.Handler.MatchingHandler.MatchLeave},
    {:client_matching_match_initiate_looking_for_replacements,
     BezgelorWorld.Handler.MatchingHandler.LookForReplacements},
    {:client_matching_stop_looking_for_replacements,
     BezgelorWorld.Handler.MatchingHandler.StopLookingForReplacements},
    {:client_matching_match_initiate_vote_to_kick,
     BezgelorWorld.Handler.MatchingHandler.InitiateVoteKick},
    {:client_matching_match_cast_vote_kick, BezgelorWorld.Handler.MatchingHandler.CastVoteKick},
    {:client_matching_match_initiate_vote_to_surrender,
     BezgelorWorld.Handler.MatchingHandler.InitiateVoteDisband},
    {:client_matching_match_cast_vote_surrender,
     BezgelorWorld.Handler.MatchingHandler.CastVoteDisband},
    # Duels (not in NexusForever; BezgelorWorld.Zone.Duels)
    {:client_duel_initate, DuelHandler.Initiate},
    {:client_duel_accept, DuelHandler.Accept},
    {:client_duel_decline, DuelHandler.Decline},
    {:client_duel_forfeit, DuelHandler.Forfeit},
    {:client_set_ignore_duel_requests, DuelHandler.SetIgnore},
    # Public events (NexusForever ClientPublicEventVoteHandler) and challenges
    # (not in NexusForever): BezgelorWorld.Zone.ActivityHooks
    {:client_public_event_vote, ActivityHandler.Vote},
    {:client_public_event_request_scoreboard, ActivityHandler.Scoreboard},
    {:client_challenge_choice, ActivityHandler.ChallengeChoice},
    # Friends, rivals, ignores, account friends
    # (NexusForever Handler/Friendship -> FriendshipServer; BezgelorWorld.Social.Friends)
    {:client_friendship_block, SocialHandler.Block},
    {:client_friendship_add_by_name, SocialHandler.AddByName},
    {:client_friendship_account_add_by_identity, SocialHandler.AddByIdentity},
    {:client_friendship_invite_response, SocialHandler.InviteResponse},
    {:client_friendship_invite_mark_seen, SocialHandler.InviteMarkSeen},
    {:client_friendship_remove_by_identity, SocialHandler.RemoveByIdentity},
    {:client_friendship_remove_by_name, SocialHandler.RemoveByName},
    {:client_friendship_set_note_by_identity, SocialHandler.SetNoteByIdentity},
    {:client_friendship_set_note_by_name, SocialHandler.SetNoteByName},
    {:client_friendship_get_locations, SocialHandler.GetLocations},
    {:client_friendship_set_auto_response_message, SocialHandler.SetAutoResponse},
    {:client_friendship_ignore_strangers_state, SocialHandler.IgnoreStrangers},
    {:client_friendship_account_personal_presence_change, SocialHandler.PresenceChange},
    {:client_friendship_account_add_by_email, SocialHandler.AccountAddByEmail},
    {:client_friendship_account_upgrade_from_friend, SocialHandler.AccountUpgrade},
    {:client_friendship_account_set_public_display_name, SocialHandler.AccountSetDisplayName},
    {:client_friendship_account_set_public_note, SocialHandler.AccountSetPublicNote},
    {:client_friendship_account_set_private_data, SocialHandler.AccountSetPrivateData},
    {:client_friendship_account_invite_response, SocialHandler.AccountInviteResponse},
    {:client_friendship_account_invite_mark_seen, SocialHandler.AccountInviteMarkSeen},
    {:client_friendship_account_remove, SocialHandler.AccountRemove},
    # Whispers and chat channels (NexusForever Handler/Chat -> ChatServer; BezgelorWorld.Social.Chat)
    {:client_chat_whisper, SocialHandler.Whisper},
    {:client_chat_join, SocialHandler.Join},
    {:client_chat_leave, SocialHandler.Leave},
    {:client_chat_list, SocialHandler.List},
    {:client_chat_kick, SocialHandler.Kick},
    {:client_chat_owner, SocialHandler.Owner},
    {:client_chat_moderator, SocialHandler.Moderator},
    {:client_chat_mute, SocialHandler.Mute},
    {:client_chat_password, SocialHandler.Password},
    # /who (NexusForever CharacterServer); who-is-this is PlayerInfoHandler (mail and social)
    {:client_who_request, SocialHandler.WhoRequest},
    # The Leaderboards window (not handled in NexusForever)
    {:client_leaderboard_pvp_request, LeaderboardHandler.Pvp},
    {:client_leaderboard_pve_request, LeaderboardHandler.Pve},
    # Cinematics (NexusForever ClientCinematicStateHandler; the queue is the zone's,
    # BezgelorWorld.Zone.ScriptHooks)
    {:client_cinematic_state, CinematicHandler},
    # Weapons drawn or sheathed (NexusForever ClientToggleWeaponsHandler)
    {:client_toggle_weapons, BezgelorWorld.Handler.ToggleWeaponsHandler},
    # GameLib.ReplayLevelUp (NexusForever ClientReplayLevelHandler)
    {:client_replay_level_request, BezgelorWorld.Handler.ReplayLevelHandler},
    # Loot (not handled in NexusForever; BezgelorWorld.Zone.Loot)
    {:client_loot_item, LootHandler.LootItem},
    {:client_loot_vacuum, LootHandler.Vacuum},
    {:client_loot_roll_action, LootHandler.RollAction},
    {:client_loot_assign_master, LootHandler.AssignMaster},
    # The character screen's Rename Character (NexusForever has the messages only)
    {:client_character_rename, BezgelorWorld.Handler.CharacterRenameHandler},
    # Account items and dye items (NexusForever has the messages only; BezgelorWorld.Account)
    {:client_account_item_take, AccountHandler.Take},
    {:client_pending_account_item_claim, AccountHandler.Claim},
    {:client_account_item_gift_return, AccountHandler.GiftReturn},
    {:client_account_item_gift_by_identity, AccountHandler.GiftByIdentity},
    {:client_account_item_gift_to_account_friend, AccountHandler.GiftToFriend},
    {:client_item_generic_unlock, AccountHandler.GenericUnlock},
    # The storefront (BezgelorWorld.Storefront); replaces the protocol layer's empty catalog
    {:client_storefront_request_catalog, StorefrontHandler.RequestCatalog},
    {:client_storefront_purchase_account, StorefrontHandler.PurchaseAccount},
    {:client_storefront_purchase_character, StorefrontHandler.PurchaseCharacter},
    {:client_storefront_request_history, StorefrontHandler.RequestHistory},
    # Reward tracks, rotations and the daily login reward (BezgelorWorld.Rewards)
    {:client_reward_track_claim_reward_point, RewardHandler.Claim},
    {:client_reward_track_choose_track, RewardHandler.Choose},
    {:client_reward_rotations_request_update, RewardHandler.RotationsRequest},
    {:client_daily_login_rewards_request, RewardHandler.DailyRequest},
    # Costumes (NexusForever Handler/Costume; BezgelorWorld.Appearance.Costumes)
    {:client_character_appearance_change, StylistHandler},
    {:client_costume_save, CostumeHandler.Save},
    {:client_costume_set, CostumeHandler.Set},
    {:client_costume_item_unlock, CostumeHandler.Unlock},
    {:client_costume_item_forget, CostumeHandler.Forget},
    # Vanity pets and pet flair (NexusForever Handler/Pet; BezgelorWorld.Appearance.Pets)
    {:client_pet_customisation, PetHandler.Customisation},
    {:client_path_scientist_set_scanner_name, PetHandler.Rename},
    {:client_summon_vanity_pet, PetHandler.Summon},
    # Class pet orders (designed, Zone.Pets)
    {:client_pet_command, PetHandler.Command},
    {:client_pet_bar_command, PetHandler.BarCommand},
    {:client_pet_set_stance, PetHandler.Stance},
    # Guilds, circles, communities, war parties, arena teams and the guild bank
    # (NexusForever Handler/Guild and what it lacks; BezgelorWorld.Guild.Manager, Guild.Bank)
    {:client_guild_operation, GuildHandler.Operation},
    {:client_guild_perk_activate, GuildHandler.PerkActivate},
    {:client_guild_bank_tab_rename, GuildHandler.BankTabRename},
    {:client_guild_register, GuildHandler.Register},
    {:client_guild_invite_response, GuildHandler.InviteResponse},
    {:client_guild_holomark_update, GuildHandler.HolomarkUpdate},
    {:client_guild_standard_modify, GuildHandler.StandardModify},
    {:client_guild_set_standard, GuildHandler.SetStandard},
    {:client_guild_bank_tab_open, GuildHandler.BankTabOpen},
    {:client_guild_bank_transaction, GuildHandler.BankTransaction},
    {:client_guild_bank_transaction2, GuildHandler.BankTransaction2},
    {:client_guild_bank_money_transaction, GuildHandler.BankMoney},
    {:client_recruitment_guild_subscribe, GuildHandler.RecruitmentSubscribe},
    {:client_war_party_boss_tokens_request, GuildHandler.BossTokens}
  ]

  @doc """
  Register all world handlers with the packet registry.

  Every registration must name an opcode the client has (see
  `BezgelorProtocol.Opcode`); one that doesn't is skipped with a warning, so a
  typo can't silently leave a handler dead.

  This must be called before any packets are dispatched.
  """
  @spec register_all() :: :ok
  def register_all do
    {live, unknown} =
      Enum.split_with(registrations(), fn {opcode, _} -> Opcode.known?(opcode) end)

    :ok = PacketRegistry.register_many(live)

    if unknown != [] do
      Logger.warning(
        "[Handlers] #{length(unknown)} world handler registrations skipped (unknown opcode): " <>
          Enum.map_join(unknown, ", ", fn {opcode, handler} ->
            "#{opcode}->#{inspect(handler)}"
          end)
      )
    end

    :ok
  end

  @doc "All declared `{opcode, handler}` registrations."
  # Tradeskills, crafting and the supply satchel (BezgelorWorld.Tradeskills,
  # Crafting, SupplySatchel; designed from the client, not in NexusForever
  # except the satchel moves).
  #
  # The commodity exchange and auction house (BezgelorWorld.Marketplace; designed
  # from the client, NexusForever has the models only).
  def registrations do
    @registrations ++
      BezgelorWorld.Handler.TradeskillHandler.registrations() ++
      BezgelorWorld.Handler.MarketplaceHandler.registrations()
  end
end
