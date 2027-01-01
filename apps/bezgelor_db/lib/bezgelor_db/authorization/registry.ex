defmodule BezgelorDb.Authorization.Registry do
  @moduledoc """
  Every permission the server knows, in one place (docs/design/roles-and-permissions.md).

  Each permission declares a key (`"characters.teleport"`), a **domain** (the part of the game it
  touches) and a **risk tier** (how much harm it can do). Roles are rules over domains and tiers
  (`BezgelorDb.Authorization.Rules`), so a permission added here is given to every role whose rule
  matches it the next time the server boots or `BezgelorDb.Release.seed/0` runs, with no seed edits.

  The tiers, from least to most risk:

    * `read`: look only: accounts, reports, logs, positions
    * `assist`: help a player without changing game state: teleport, summon, unstick, revive
    * `character`: change one character: level, XP, quests, titles, reputation, paths
    * `economy`: create value: currency, items from nothing, the store, reward tracks
    * `world`: change everyone's world: spawns, events, scripts, instances, loot pinatas
    * `admin`: accounts, bans, roles, server settings

  A permission can also be `restricted`: tiers and domains never match it, only a rule that
  grants everything (Super Admin) or names the key in its `include` list:

    * `:super_admin`: role management and the server's most dangerous switches
    * `:entitlement`: not a staff power but an account feature (`account.signature`)
    * `:tester`: not a staff power: the tester tools on your own character (`tester.tools`), held
      through the Tester role (given to every account on the testing realm by its configuration,
      `BezgelorCore.Realm.default_roles/0`), and entry to the test world (`testing.enter`), held
      through the PTR Tester role
    * `:bots`: not a staff power: running bots of your own (`bots.run`, the Bot User role) and
      supplying companions (`bots.companions`, the Bot Companions role, the server's own program)

  Chat commands name their key in `BezgelorWorld.CommandPermissions`, admin pages in
  `BezgelorPortalWeb.AdminPages`; both are checked against this list by their tests.
  """

  @tiers ~w(read assist character economy world admin)

  @domains ~w(accounts characters quests items economy world housing guilds social mail server portal)

  @typedoc "A declared permission."
  @type permission :: %{
          key: String.t(),
          domain: String.t(),
          tier: String.t(),
          description: String.t(),
          restricted: nil | :super_admin | :entitlement | :tester | :bots
        }

  # {key, domain, tier, description} or {key, domain, tier, description, restricted}
  @permissions [
    # -- accounts --------------------------------------------------------------
    {"users.view", "accounts", "read", "Search and view account details"},
    {"users.view_login_history", "accounts", "read", "View IP addresses and login timestamps"},
    {"users.reset_password", "accounts", "admin",
     "Generate password reset or force new password"},
    {"users.reset_2fa", "accounts", "admin",
     "Turn off an account's two-factor authentication and forget its trusted IPs (lost authenticator)"},
    {"users.delete", "accounts", "admin", "Delete an account (soft delete, can be restored)"},
    {"users.restore", "accounts", "admin", "Restore a deleted account"},
    {"users.impersonate", "accounts", "admin", "View-only impersonation", :super_admin},
    {"accounts.grant_entitlements", "accounts", "economy",
     "Add to or set an account's or character's entitlements (/c account entitlement)"},
    {"account.signature", "accounts", "economy",
     "Signature tier account (premium features, extra slots)", :entitlement},

    # -- characters ------------------------------------------------------------
    {"characters.view", "characters", "read",
     "View character details, inventory, currency; the read-only forms of the chat commands"},
    {"characters.teleport", "characters", "assist",
     "Move a character to a location: teleport commands, a player's residence, the portal's teleport buttons"},
    {"characters.revive", "characters", "assist",
     "Revive your character where it lies and end its Wake Here cooldown"},
    {"characters.kill", "characters", "character",
     "Kill your own character, to try the death dialog"},
    {"characters.modify_level", "characters", "character", "Set level, add XP"},
    {"characters.set_resources", "characters", "character",
     "Add to or take from a character's class resources (Kinetic Energy, Focus, Suit Power and the rest)"},
    {"characters.modify_spells", "characters", "character", "Clear an online character's auras"},
    {"characters.modify_abilities", "characters", "character",
     "Reset a character's action sets, ability tiers and AMPs; grant action sets, AMP power and tier points"},
    {"characters.rename", "characters", "character", "Force name change"},
    {"characters.delete", "characters", "admin", "Soft delete characters"},
    {"characters.restore", "characters", "character", "Restore deleted characters"},
    {"characters.modify_reputation", "characters", "character",
     "Add, set or reset faction reputation"},
    {"characters.manage_durability", "characters", "character",
     "Repair a character's equipment for free"},
    {"characters.manage_bindpoint", "characters", "character",
     "Set or clear a character's bind point, end the recall cooldown"},
    {"characters.manage_paths", "characters", "character",
     "Complete or reset a character's path missions"},
    {"characters.modify_lore", "characters", "character",
     "Grant or revoke datacubes and archive entries, reveal or hide zone maps, send or reset tutorials"},
    {"characters.manage_tutorial", "characters", "character",
     "Skip or reset a character's New Player Experience (kicks it if online)"},
    {"characters.manage_tradeskills", "characters", "character",
     "Set a character's tradeskill XP, teach schematics, clear its relearn cooldown"},
    {"characters.manage_challenges", "characters", "character",
     "Unlock, start, abandon, advance a character's challenges and clear their cooldowns"},
    {"collections.grant_achievements", "characters", "character",
     "Grant or revoke achievements (character page)"},
    {"collections.grant_titles", "characters", "character",
     "Grant or revoke titles, set the active one (character page)"},

    # -- quests ----------------------------------------------------------------
    {"quests.modify", "quests", "character",
     "Give, prepare, complete, hand in and reset a character's quests"},
    {"tester.tools", "quests", "character",
     "Tester tools on your own character only: quest setup and shortcuts, teleport to a quest, level, XP, revive, kill your target creature (the Field Kit's tester forms); store coins for your own account on the testing server",
     :tester},
    {"testing.decide", "quests", "admin",
     "The owner's test verdict: settles a test plan case alone and sees escalated cases (/c test, the Field Kit's test plan)",
     :super_admin},
    {"testing.view", "quests", "read",
     "View the test plan on the portal: every case with its state and the testers' results (account ids, no emails)"},

    # -- items -----------------------------------------------------------------
    {"characters.modify_items", "items", "economy", "Add/remove items from inventory"},
    {"characters.manage_bank", "items", "economy",
     "Put items in a character's bank, move them to the bags, set the bank bag slots"},
    {"collections.grant_mounts", "items", "economy",
     "Add mounts, vanity pets and pet flair to collection, summon any mount or pet"},
    {"collections.grant_costumes", "items", "economy", "Unlock costume pieces and dyes"},

    # -- economy ---------------------------------------------------------------
    {"economy.grant_currency", "economy", "economy", "Gift gold or other currencies"},
    {"characters.modify_currency", "economy", "economy", "Add/subtract a character's currency (character page)"},
    {"economy.grant_items", "economy", "economy",
     "Send items via system mail, put materials in a supply satchel"},
    {"economy.grant_rewards", "economy", "economy",
     "Add reward track points; set, claim or reset daily login rewards"},
    {"economy.view_stats", "economy", "read", "View gold circulation, sinks/faucets"},
    {"economy.view_transactions", "economy", "read", "View gold transfers, sales"},
    {"economy.rollback_transactions", "economy", "economy", "Reverse specific transactions",
     :super_admin},
    {"characters.view_trades", "economy", "read", "View trade history"},
    {"trades.view", "economy", "read",
     "View the trade log (completed, cancelled and refused trades) and the trades in progress"},
    {"store.view", "economy", "read",
     "View the store catalog, the purchase log and the reward state of an account"},
    {"store.manage", "economy", "economy",
     "Switch store offers on or off and change their prices and flags (audited)"},
    {"market.view", "economy", "read",
     "View the commodity exchange and auction house: open orders and listings, volumes, prices, fees"},
    {"market.manage", "economy", "economy",
     "Cancel orders and listings with a refund, switch the commodity exchange and the auction house off and on"},
    {"loot.view", "economy", "read",
     "View loot tables, run the drop simulator, see recent drops"},

    # -- world -----------------------------------------------------------------
    {"loot.manage", "world", "world",
     "Set the realm loot multipliers and switch loot pinatas on or off"},
    {"loot.pinata", "world", "world", "Drop test loot pinatas and kill a target for its loot"},
    {"events.manage", "world", "world", "Start, stop and advance public events"},
    {"events.spawn_creatures", "world", "world", "Spawn creatures at location"},
    {"events.manage_world_bosses", "world", "world", "Force spawn, reset timers"},
    {"instances.view", "world", "read", "View active dungeon/raid instances"},
    {"instances.enter", "world", "assist",
     "Enter any instanced map or a given running instance, and leave it"},
    {"instances.close", "world", "world", "Force close instances and group finder matches"},
    {"instances.reset_lockouts", "world", "character", "Clear raid/dungeon lockouts"},
    {"matching.queue", "world", "assist",
     "Use the group finder from chat as a player would (queue, accept, leave)"},
    {"world.scripts", "world", "world",
     "Send signals to zone scripts, play cinematics, deal scripted damage to a target"},
    {"world.creatures", "world", "world", "Change how a creature fights (its attack spell)"},
    {"world.death_rules", "world", "world",
     "Switch the whole server between the gentle and the retail death values"},
    {"tradeskills.view", "world", "read", "Browse schematics and gathering node spawns"},

    # -- housing ---------------------------------------------------------------
    {"housing.view", "housing", "read", "View residences, their decor, plugs and neighbours"},
    {"housing.manage", "housing", "character",
     "Reset residences, set their privacy, add or remove decor and plugs"},

    # -- guilds ----------------------------------------------------------------
    {"guilds.view", "guilds", "read", "View guilds, rosters, banks and logs"},
    {"guilds.manage", "guilds", "world",
     "Create, disband and rename guilds, transfer leadership, kick members"},
    {"guilds.manage_bank", "guilds", "economy", "Edit a guild's bank, influence and perks"},

    # -- social ----------------------------------------------------------------
    {"chat.view_logs", "social", "read",
     "Search the chat log (whispers included); searches are audited"},
    {"chat.mute", "social", "character",
     "Silence and unsilence characters, close custom chat channels"},
    {"chat.whisper", "social", "assist", "Whisper to a player as a GM"},
    {"chat.delete_logs", "social", "admin",
     "Erase every logged chat line a character sent or received (audited)"},
    {"characters.manage_duels", "social", "assist",
     "End a duel in progress; turn a character's \"ignore duel requests\" setting on or off"},
    {"server.kick_players", "social", "assist", "Force disconnect players"},
    {"users.ban", "social", "admin", "Ban or suspend accounts"},
    {"users.unban", "social", "admin", "Lift bans and suspensions"},
    {"pvp.view_stats", "social", "read", "View arena teams, battleground stats"},
    {"pvp.reset_ratings", "social", "character", "Reset ratings for team or player"},
    {"pvp.ban", "social", "admin", "Temporary PvP ban"},
    {"events.broadcast_message", "social", "world",
     "Server-wide announcements and login notices"},
    {"bugs.view", "social", "read",
     "View player bug reports with the context the game captured (opening one is audited)"},
    {"bugs.manage", "social", "assist",
     "Run the bug report sync with the issue tracker now (audited)"},
    {"reports.view", "social", "read",
     "View the reports players sent about other players, with the reported text (opening one is audited)"},
    {"reports.handle", "social", "assist",
     "Decide a report about a player: action taken, no action, or open again, with a note (audited)"},
    {"ideas.view", "social", "read", "View the suggestions players sent with /c idea"},
    {"ideas.review", "social", "assist", "Change the status of a player's suggestion (audited)"},
    {"memories.view", "social", "read",
     "View the memories players recorded with !remember and the context the game captured (opening one is audited)"},
    {"memories.review", "social", "assist",
     "Mark a player memory reviewed, used or dismissed, with a note (audited)"},

    # -- mail ------------------------------------------------------------------
    {"mail.send_system", "mail", "character",
     "Send system mail to characters (credits need economy.grant_currency, items economy.grant_items)"},
    {"mail.send_broadcast", "mail", "world",
     "Send system mail to all characters or everyone online", :super_admin},
    {"mail.manage_templates", "mail", "assist", "Create and delete mail templates"},
    {"mail.view_log", "mail", "read", "Search the mail log (who sent what to whom)"},
    {"characters.view_mail", "mail", "read", "View sent/received mail"},
    {"mail.delete", "mail", "character",
     "Delete a character's mail, and restore what expired or was deleted"},

    # -- server ----------------------------------------------------------------
    {"testing.enter", "server", "read",
     "Enter the test world (Arboria, the PTR) from live: select it in Change Realm and be admitted. Required by the test world's realm row (realms.required_permission); held through the PTR Tester role and by Super Admin; no staff tier grants it",
     :tester},
    {"bots.run", "server", "read",
     "Create and run your own bots over Bot Link, with a key made on the website; held through the Bot User role",
     :bots},
    {"bots.companions", "server", "read",
     "Supply companions to players who ask for group fill: the server's own bot program only",
     :bots},
    {"bots.manage", "server", "admin",
     "Open the bots page: see every bot and key, log bots out, revoke a key, switch bots off"},
    {"server.view_logs", "server", "read",
     "View the server operations pages: recent errors, zone instances, scripts, public events, the group finder"},
    {"server.view_metrics", "server", "read",
     "View live metrics, alerts, health and LiveDashboard; Grafana as a viewer"},
    {"server.manage_monitoring", "server", "admin",
     "Grafana as an administrator: change dashboards, alert rules and data sources",
     :super_admin},
    {"server.set_log_levels", "server", "admin",
     "Change log levels per subsystem while the server runs"},
    {"server.reload_data", "server", "admin", "Hot-reload game data and zone scripts"},
    {"server.maintenance_mode", "server", "admin", "Enable/disable maintenance", :super_admin},
    {"server.restart_zones", "server", "admin", "Reload specific zone instances", :super_admin},
    {"events.schedule_maintenance", "server", "admin", "Set maintenance windows"},
    {"stream.view", "server", "read",
     "Explore the event stream, player timelines, dashboards and abuse alerts"},
    {"stream.export", "server", "admin", "Export event stream rows as CSV (audited)"},
    {"stream.debug", "server", "admin",
     "Switch debug recording on or off for a character or everyone (audited)"},

    # -- portal ----------------------------------------------------------------
    {"admin.view_audit_log", "portal", "read", "View admin action history, GM commands included"},
    {"admin.export_audit_log", "portal", "admin", "Download audit logs"},
    {"admin.manage_roles", "portal", "admin", "Open Role Management", :super_admin},
    {"roles.create", "portal", "admin", "Create roles on the Role Management page", :super_admin},
    {"roles.edit", "portal", "admin", "Change the rule and description of a role", :super_admin},
    {"roles.delete", "portal", "admin", "Delete roles that are not protected", :super_admin},
    {"admin.assign_roles", "portal", "admin", "Assign roles to users", :super_admin}
  ]

  @list Enum.map(@permissions, fn
          {key, domain, tier, description} ->
            %{key: key, domain: domain, tier: tier, description: description, restricted: nil}

          {key, domain, tier, description, restricted} ->
            %{
              key: key,
              domain: domain,
              tier: tier,
              description: description,
              restricted: restricted
            }
        end)

  for %{key: key, domain: domain, tier: tier} <- @list do
    unless domain in @domains, do: raise(ArgumentError, "#{key}: unknown domain #{domain}")
    unless tier in @tiers, do: raise(ArgumentError, "#{key}: unknown tier #{tier}")
  end

  duplicates = @list |> Enum.frequencies_by(& &1.key) |> Enum.filter(fn {_, n} -> n > 1 end)

  if duplicates != [],
    do: raise(ArgumentError, "duplicate permission keys: #{inspect(duplicates)}")

  @by_key Map.new(@list, &{&1.key, &1})

  @doc "The risk tiers, least risk first."
  @spec tiers() :: [String.t()]
  def tiers, do: @tiers

  @doc "The domains."
  @spec domains() :: [String.t()]
  def domains, do: @domains

  @doc "Every declared permission, in declaration order."
  @spec all() :: [permission()]
  def all, do: @list

  @doc "Every declared key."
  @spec keys() :: [String.t()]
  def keys, do: Enum.map(@list, & &1.key)

  @doc "The declaration of `key`, or nil."
  @spec get(String.t()) :: permission() | nil
  def get(key), do: Map.get(@by_key, key)

  @doc "The declaration of `key`; raises for a key that is not declared (use it at compile time)."
  @spec fetch!(String.t()) :: permission()
  def fetch!(key) do
    case get(key) do
      nil ->
        raise ArgumentError,
              "permission #{inspect(key)} is not declared in #{inspect(__MODULE__)}"

      permission ->
        permission
    end
  end

  @doc "Whether `key` is declared."
  @spec declared?(String.t()) :: boolean()
  def declared?(key), do: Map.has_key?(@by_key, key)

  @doc """
  The keys that make an account staff: every key that is not an entitlement, the tester tools or the bot keys.
  Holding any of them opens the admin panel (its pages each check their own key,
  `BezgelorPortalWeb.AdminPages`). A tester is not staff, nor is
  someone who runs bots.
  """
  @spec staff_keys() :: [String.t()]
  def staff_keys,
    do: for(%{restricted: r, key: k} <- @list, r not in [:entitlement, :tester, :bots], do: k)

  @doc "The number of declared permissions in each tier."
  @spec count_by_tier() :: %{String.t() => non_neg_integer()}
  def count_by_tier, do: Enum.frequencies_by(@list, & &1.tier)
end
